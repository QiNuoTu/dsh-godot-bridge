/**
 * godot-bridge — 工具定义：运行时交互工具（3 个）
 * ===============================================
 * 描述文本按原样保留（模型看到的能力说明不能变），这里只做聚合。
 * 所有横切关注点（参数形状转换、lossless-JSON 清洗、运行时前置检查、
 * 异常兜底）由 lib/tool-wrapper.mjs 的 defineTool 统一承担。
 */

import { existsSync } from 'node:fs'
import { classifyProbe, evalTimeoutResult } from '../debug-guard.mjs'
import { lookupCommand } from '../lib/command-spec.mjs'
import { COMMANDS, GODOT_PATH_GUIDANCE, HEADLESS_OPS, PORT } from '../lib/constants.mjs'
import {
  getSection,
  inputEventObject,
  keyToGodotKeycode,
  removeSectionKey,
  serializeGodotValue,
  setSectionKey,
} from '../lib/godot-format.mjs'
import { engineWriter, godot, setGodot } from '../lib/state.mjs'

/**
 * 是不是**传输层**没拿到回应（桥自身超时 / 进程无输出）。
 *
 * 不能按错误文本里出现 "timeout" 来判断：服务端很多命令会用 timeout 描述业务
 * 结果（`No HTTP response: timeout`、等待信号超时、导航查询超时）。那些是**已经
 * 收到的正常回包**，套上通用超时诊断会把 `status_code` / `request_result` /
 * `hint` 全丢掉，调用方只看到「bridge timeout / unresponsive」，误以为整个桥卡死。
 *
 * @param {object} resp 命令返回
 * @returns {boolean}
 */
function isTransportTimeout(resp) {
  if (!resp || typeof resp.error !== 'string') return false
  return resp.error === 'bridge timeout' || resp.error.indexOf('no response from bridge') === 0
}

/**
 * 从捕获的 stdout/stderr 里取出全部 Godot Parse Error（按出现顺序）。
 *
 * Godot 的原始输出形如：
 *   SCRIPT ERROR: Parse Error: Mixed use of tabs and spaces for indentation.
 *      at: GDScript::reload (gdscript://-9223372010145446447.gd:10)
 * 第二行里的行号有用（能换算成用户片段的行号），那个 `gdscript://-9223...`
 * 是每次编译临时生成的路径，对调用方毫无意义，所以只取行号、不把路径带出去。
 * 批处理里一条 batch 可能触发多个 eval 编译失败，所以这里保留全部，按序对应。
 *
 * @returns {Array<{ message: string, wrappedLine: number|null }>}
 */
function parseErrorsIn(text) {
  if (!text) return []
  const lines = String(text).split(/\r?\n/)
  const found = []
  for (let i = 0; i < lines.length; i++) {
    if (lines[i].indexOf('Parse Error:') < 0) continue
    const message = lines[i].replace(/^.*?Parse Error:/, 'Parse Error:').trim()
    let wrappedLine = null
    const next = lines[i + 1]
    if (next && /^\s+at:/.test(next)) {
      const lineMatch = next.match(/:(\d+)\)?\s*$/)
      if (lineMatch) {
        const parsed = Number(lineMatch[1])
        if (Number.isFinite(parsed)) wrappedLine = parsed
      }
    }
    found.push({ message: message.slice(0, 300), wrappedLine })
  }
  return found
}

function lastParseError(text) {
  const all = parseErrorsIn(text)
  return all.length > 0 ? all[all.length - 1] : null
}

/**
 * 等 stderr 追上并取最近的 Parse Error。reload() 失败是同步打印的，但进程
 * stderr 经管道到这里的收集器有细微延迟，所以带短暂重试；拿不到就返回 null。
 */
async function readParseErrors(rt, minCount) {
  if (typeof rt.peekDebugOutput !== 'function') return []
  const need = Math.max(1, Number(minCount) || 1)
  let latest = []
  for (let attempt = 0; attempt < 4; attempt++) {
    let text = ''
    try {
      text = rt.peekDebugOutput() || ''
    } catch (e) {
      return []
    }
    latest = parseErrorsIn(text)
    if (latest.length >= need) return latest
    if (attempt < 3) await rt.sleep(60)
  }
  return latest
}

async function readParseError(rt) {
  const all = await readParseErrors(rt, 1)
  return all.length > 0 ? all[all.length - 1] : null
}

/**
 * 把包装行号换算成用户片段的行号。
 * 返回 null 表示这条 parse 错误没有行号可换算。
 */
function userLineFromParseError(parseError, userCodeStartLine) {
  const wrapped = Number(parseError && parseError.wrappedLine)
  const start = Number(userCodeStartLine)
  if (!Number.isFinite(wrapped) || !Number.isFinite(start) || start <= 0) return null
  const userLine = wrapped - start + 1
  if (!Number.isFinite(userLine) || userLine < 1) return null
  return userLine
}

/**
 * 根据 Parse Error 原话猜测最可能的写法坑，返回可执行的修正建议（不是替用户
 * 改代码，而是把「猜谜」变成一句明确的话）。只覆盖最高频的两类：
 *   - 字典字面量键没加引号：{need: 1} → {"need": 1}
 *   - 对 Variant 用 := 推断类型：var x := dict.get("k")
 */
function evalFixHints(code, message) {
  const fixes = []
  const src = String(code || '')
  const msg = String(message || '')
  const declaredMatch = msg.match(/Identifier\s+"?([A-Za-z_]\w*)"?\s+not declared/i)
  const declared = declaredMatch ? declaredMatch[1] : ''
  const unquoted = []
  const re = /([{,]\s*)([A-Za-z_]\w*)\s*:/g
  let hit
  while ((hit = re.exec(src)) !== null) {
    if (!unquoted.includes(hit[2])) unquoted.push(hit[2])
  }
  if (declared && unquoted.includes(declared)) {
    fixes.push('Dictionary keys must be quoted: write {"' + declared + '": ...} instead of {' + declared + ': ...}.')
  } else if (declared && unquoted.length > 0) {
    fixes.push('If that identifier is a dictionary key, quote it: {"' + unquoted[0] + '": ...}.')
  }
  if (/infer|Variant/i.test(msg) && /:=/.test(src)) {
    fixes.push('Do not use := when the right side is a Variant (dict.get(), array[i]): write `var x: Variant = ...` or plain `var x = ...`.')
  }
  return fixes
}

/**
 * 单条命令回执的公共后处理：传输超时诊断、eval 编译错误抓取与提示、
 * await_signal 的下一步说明。单条与批量共用同一份逻辑，避免批量里漏掉。
 */
function decorateResponse(rt, command, params, resp, parseError, timeoutMs) {
  if (isTransportTimeout(resp)) {
    const trapped = rt.debuggerTrapResult(command)
    if (trapped !== null) return trapped
    return evalTimeoutResult(command, timeoutMs)
  }
  if (!resp || typeof resp !== 'object') return resp

  // eval 编译失败：源码、行号都在 autoload 那侧拿不到——引擎把真正的
  // "Parse Error: ..." 打到游戏进程的 stderr。插件这侧捕获得到，于是
  // 顺手抓最后一条拼进回执，省掉「再调一次 godot_get_debug_output」。
  if (command === 'eval' && Number(resp.error_code) > 0) {
    if (parseError) {
      // 只回 Godot 的原话；gdscript:// 那个临时路径每次编译都不同，
      // 带出去只是噪音，行号已经单独给出。
      resp.parse_error = parseError.message
      const userLine = userLineFromParseError(parseError, resp.user_code_start_line)
      if (userLine !== null) resp.error_line_in_your_code = userLine
      const fixes = evalFixHints(params && params.code, parseError.message)
      if (fixes.length > 0) resp.eval_fix = fixes.join(' ')
      resp.hint = 'Godot said: ' + parseError.message
        + (userLine !== null ? ' (line ' + userLine + ' of your snippet)' : '')
        + '. ' + (fixes.length > 0 ? fixes.join(' ') + ' ' : '') + (resp.hint || '')
    } else if (resp.hint) {
      // 拿不到就明说，别让 hint 读起来像引用了上文却没有上文。
      resp.hint = 'Godot printed no parse message for this failure. ' + resp.hint
    }
  }
  if (command === 'eval' && resp.diagnosis === 'debugger-trap') {
    resp.next = 'eval is disabled on an instance started with debug:true; use godot_run_headless --script, or restart without debug:true.'
  }
  if (command === 'await_signal' && resp.pending === true) {
    resp.next = 'Listener registered. Trigger the action with another godot_command, then read the result with godot_command(await_signal_poll, {token: "' + resp.token + '"}). Poll before the timeout elapses.'
  }
  return resp
}

/** 单条命令的超时：params.timeout 是游戏侧上限，客户端留 3 秒回包余量。 */
function effectiveTimeout(params, baseTimeout) {
  let timeoutMs = Number(baseTimeout) > 0 ? Number(baseTimeout) : 15000
  const innerTimeout = Number(params && params.timeout)
  if (Number.isFinite(innerTimeout) && innerTimeout > 0) {
    timeoutMs = Math.max(timeoutMs, Math.round(innerTimeout * 1000) + 3000)
  }
  return timeoutMs
}

/** 校验并归一化 commands 数组，错误在发请求前就返回，不浪费一次往返。 */
function normalizeBatch(items) {
  if (!Array.isArray(items)) return { error: 'commands must be an array of {command, params} items' }
  if (items.length === 0) return { error: 'commands is empty: pass at least one {command, params} item' }
  const out = []
  for (let i = 0; i < items.length; i++) {
    const item = items[i]
    if (typeof item === 'string') {
      if (item.length === 0) return { error: 'commands[' + i + '] is an empty command name' }
      out.push({ command: item, params: {} })
      continue
    }
    if (!item || typeof item !== 'object' || Array.isArray(item)) {
      return { error: 'commands[' + i + '] must be {command, params} or a command name string' }
    }
    const extra = Object.keys(item).filter(function (k) { return k !== 'command' && k !== 'params' })
    if (extra.length > 0) {
      return { error: 'commands[' + i + '] has unknown key(s): ' + extra.join(', ') + '; accepted keys: command, params' }
    }
    if (typeof item.command !== 'string' || item.command.length === 0) {
      return { error: 'commands[' + i + '].command is required' }
    }
    const params = item.params === undefined || item.params === null ? {} : item.params
    if (typeof params !== 'object' || Array.isArray(params)) {
      return { error: 'commands[' + i + '].params must be an object' }
    }
    out.push({ command: item.command, params: params })
  }
  return { items: out }
}

/**
 * @param {Function} defineTool 由 makeDefineTool(rt) 生成
 * @param {object}   rt         createRuntime() 的能力集合
 * @returns {Array}  官方工具定义数组
 */
export function createInteractionTools(defineTool, rt) {
  return [
    defineTool({
      name: 'godot_command',
      description: 'Send a command to the running game through its interaction server (auto-starts the derivable project when nothing answers, same as godot_run_project). Returns the game response JSON verbatim. BATCH: pass commands=[{command, params}, ...] (or command names) to run several commands in ONE tool call and ONE round trip; returns {success, count, results:[{command, ...response}, ...]} in order. For an unfamiliar command run godot_command_spec first: it gives that command\'s actions and parameter keys, and a misspelled key comes back with warnings plus accepted_keys. eval wraps your snippet in `func _run():` and returns its value - write `return expr` (a bare expression only produces null). In eval GDScript: quote dictionary keys ({"need": 1}, not {need: 1}); do not use `:=` on a Variant (dict.get()/array[i]) - write `var x: Variant = ...` or plain `=`; if/for/while declare block-scoped variables; `$Path`/`self` refer to a detached Node, use get_tree().root.get_node("/root/..."); runtime errors surface only in godot_get_debug_output. click accepts node_path (Control centre or Node3D unprojected position) or world_position instead of guessed 3D screen x/y. key_press `key` is a one-frame tap (auto-released); to hold use `action` + pressed; if a UI handler ignores a key try route:"viewport" or the matching action. await_signal registers a listener and returns a token you poll with await_signal_poll - it does not block. Never launch Godot via pwsh/bash (signal 11); use godot_run_project.',
      properties: {
        command: { type: 'string', enum: COMMANDS, description: 'Command to execute in the game (omit when using commands)' },
        params: { type: 'object', additionalProperties: true, description: 'Command parameters as documented for that command (node_path, property, code, x/y, etc.)' },
        commands: {
          type: 'array',
          items: { type: 'object', additionalProperties: true },
          description: 'Batch: several {command, params} items run in order in one call (max recommended ~20). Each result is that command\'s normal response plus its command name.',
        },
        timeout_ms: { type: 'number', description: 'Timeout in ms for the whole call (default 15000; screenshot/eval/await_signal or a batch with slow steps may need more)' },
        project_path: { type: 'string', description: 'Godot project path to start when no game is running (default: session workspace if it holds project.godot)' },
      },
      timeoutMs: 60000,
      runtime: true,
      async execute(args, exec) {
        if (args.commands !== undefined) {
          const normalized = normalizeBatch(args.commands)
          if (normalized.error) return { error: normalized.error }
          const items = normalized.items
          let timeoutMs = Number(args.timeout_ms) > 0 ? Number(args.timeout_ms) : 15000
          for (const item of items) timeoutMs = Math.max(timeoutMs, effectiveTimeout(item.params, timeoutMs))
          const resp = await rt.runGameCommand('batch', { commands: items }, timeoutMs, exec.signal)
          if (isTransportTimeout(resp)) {
            const trapped = rt.debuggerTrapResult('batch')
            if (trapped !== null) return trapped
            return evalTimeoutResult('batch', timeoutMs)
          }
          if (!resp || !Array.isArray(resp.results)) return resp
          // 批处理里失败的 eval 可能有多个：Parse Error 按 stderr 出现顺序对应。
          const failedEvals = resp.results.filter(function (r) { return r && r.command === 'eval' && Number(r.error_code) > 0 }).length
          const parseErrors = failedEvals > 0 ? await readParseErrors(rt, failedEvals) : []
          let parseIndex = 0
          const decorated = resp.results.map(function (row, i) {
            const item = items[i] || { command: row && row.command, params: {} }
            const command = (row && row.command) || item.command
            let parseError = null
            if (command === 'eval' && row && Number(row.error_code) > 0) {
              // 若多条错误只抓到一部分，优先按序匹配；多出来的用最后一条兜底。
              parseError = parseIndex < parseErrors.length
                ? parseErrors[parseIndex]
                : (parseErrors.length > 0 ? parseErrors[parseErrors.length - 1] : null)
              parseIndex++
            }
            return decorateResponse(rt, command, item.params, row, parseError, timeoutMs)
          })
          return { ...resp, results: decorated }
        }

        if (typeof args.command !== 'string' || args.command.length === 0) {
          return { error: 'command or commands is required' }
        }
        const command = args.command
        const params = args.params || {}
        const timeoutMs = effectiveTimeout(params, args.timeout_ms)
        const resp = await rt.runGameCommand(command, params, timeoutMs, exec.signal)

        // eval 编译失败时去抓 stderr；非 eval 失败不翻调试输出。
        let parseError = null
        if (command === 'eval' && resp && Number(resp.error_code) > 0) {
          parseError = await readParseError(rt)
        }
        return decorateResponse(rt, command, params, resp, parseError, timeoutMs)
      },
    }),

    defineTool({
      name: 'godot_command_spec',
      description: 'Look up godot_command actions and parameter keys instead of guessing them. Static lookup - no game needed - and it returns only the slice you ask for. No arguments lists every command; command=<name> gives that command\'s actions, top-level keys and enums; add action=<name> for that branch\'s keys. Pass commands=[...] to resolve several in ONE call (max 12) instead of one round trip each.',
      properties: {
        command: { type: 'string', description: 'Command name, e.g. get_scene_tree, click, play_animation. Omit to list all commands.' },
        action: { type: 'string', description: 'Action name, for commands that dispatch on `action` (e.g. play_animation with play/stop/pause). Omit for the command-level view.' },
        commands: { type: 'array', items: { type: 'string' }, description: 'Several command names at once (max 12). Returns { commands: { <name>: { actions, keys } } }.' },
      },
      async execute(args) {
        const list = Array.isArray(args.commands)
          ? args.commands.filter((c) => typeof c === 'string' && c.length > 0)
          : []
        if (list.length > 0) {
          const out = {}
          for (const name of list.slice(0, 12)) out[name] = lookupCommand(name)
          return { commands: out }
        }
        return lookupCommand(args.command, args.action)
      },
    }),

    defineTool({
      name: 'godot_screenshot',
      description: 'Capture the current game viewport as a PNG. Pass save_path to have the game write the file itself and return { success, path, width, height } - preferred, because the image never travels through base64 or the tool result. Without save_path it returns { success, width, height, data } where data is the base64 PNG you would have to decode and write yourself. If no game is answering, automatically starts the derivable Godot project first (same behavior as godot_command).',
      properties: {
        save_path: { type: 'string', description: 'Absolute OS path or a user:// path for the PNG (e.g. C:/tmp/shot.png). Preferred: the game writes it directly and returns the path. res:// is read-only while the game runs.' },
        project_path: { type: 'string', description: 'Godot project path to start when no game is running (default: session workspace if it holds project.godot)' },
      },
      timeoutMs: 60000,
      runtime: true,
      async execute(args, exec) {
        // 工具层的参数必须真的送到命令里：save_path 曾被声明漏掉、execute 又
        // 固定传空对象，于是服务端回"下次传 save_path"，而这个工具根本传不进去。
        const params = {}
        if (args.save_path !== undefined && args.save_path !== null && String(args.save_path).length > 0) {
          params.save_path = String(args.save_path)
        }
        const resp = await rt.runGameCommand('screenshot', params, 20000, exec.signal)
        if (resp && resp.success) return resp
        return { error: (resp && resp.error) || 'screenshot failed' }
      },
    }),
  ]
}
