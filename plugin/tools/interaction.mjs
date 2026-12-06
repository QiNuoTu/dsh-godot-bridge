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
 * 从捕获的 stdout/stderr 里取最后一条 Godot 的 Parse Error。
 *
 * Godot 的原始输出形如：
 *   SCRIPT ERROR: Parse Error: Mixed use of tabs and spaces for indentation.
 *      at: GDScript::reload (gdscript://-9223372010145446447.gd:10)
 * 第二行里的行号有用（能换算成用户片段的行号），但那个 `gdscript://-9223...`
 * 是每次编译临时生成的路径，对调用方毫无意义，所以只取行号、不把路径带出去。
 *
 * @returns {{ message: string, wrappedLine: number|null }|null}
 */
function lastParseError(text) {
  if (!text) return null
  const lines = String(text).split(/\r?\n/)
  let found = null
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
    found = { message: message.slice(0, 300), wrappedLine }
  }
  return found
}

/**
 * 等 stderr 追上。reload() 失败是同步打印的，但进程 stderr 经管道到这里的
 * 收集器有细微延迟，所以带短暂重试；拿不到就返回 null，回执里那些通用
 * 排查项仍然有效。
 */
async function readParseError(rt) {
  if (typeof rt.peekDebugOutput !== 'function') return null
  for (let attempt = 0; attempt < 4; attempt++) {
    let text = ''
    try {
      text = rt.peekDebugOutput() || ''
    } catch (e) {
      return null
    }
    const parsed = lastParseError(text)
    if (parsed) return parsed
    if (attempt < 3) await rt.sleep(60)
  }
  return null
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
 * @param {Function} defineTool 由 makeDefineTool(rt) 生成
 * @param {object}   rt         createRuntime() 的能力集合
 * @returns {Array}  官方工具定义数组
 */
export function createInteractionTools(defineTool, rt) {
  return [
    defineTool({
      name: 'godot_command',
      description: 'Send one command to the running game through its interaction server (auto-starts the derivable project when nothing answers, same as godot_run_project). Returns the game response JSON verbatim. For an unfamiliar command run godot_command_spec first: it gives that command\'s actions and parameter keys, and a misspelled or omitted key silently does nothing. eval wraps your snippet in `func _run():` and returns its value - write `return expr`, since a bare expression only produces null - and its runtime errors surface only in godot_get_debug_output. In key_press, `key` is a one-frame tap (auto-released); to hold a key use `action` + pressed. await_signal registers a listener and returns a token you poll with await_signal_poll - it does not block. Never launch Godot via pwsh/bash (signal 11); use godot_run_project.',
      required: ['command'],
      properties: {
        command: { type: 'string', enum: COMMANDS, description: 'Command to execute in the game' },
        params: { type: 'object', additionalProperties: true, description: 'Command parameters as documented for that command (node_path, property, code, x/y, etc.)' },
        timeout_ms: { type: 'number', description: 'Timeout in ms (default 15000; async commands like screenshot/eval/await_signal may need more)' },
        project_path: { type: 'string', description: 'Godot project path to start when no game is running (default: session workspace if it holds project.godot)' },
      },
      timeoutMs: 60000,
      runtime: true,
      async execute(args, exec) {
        const command = String(args.command)
        const params = args.params || {}
        // 工具层超时兜底：http_request / websocket 的 params.timeout 是**游戏侧**
        // 上限。客户端上限若不比它大，两边会几乎同时到点，客户端先放弃——
        // 服务端已经明确回报的业务超时（status_code 0 + 原因）就被掩盖成
        // 传输超时。留 3 秒回包余量。
        let timeoutMs = args.timeout_ms || 15000
        const innerTimeout = Number(params.timeout)
        if (Number.isFinite(innerTimeout) && innerTimeout > 0) {
          timeoutMs = Math.max(timeoutMs, Math.round(innerTimeout * 1000) + 3000)
        }

        // await_signal 是两段式的，且**由调用方决定何时取结果**：
        //   1) godot_command(await_signal, {node_path, signal_name, timeout})
        //        -> { pending: true, token }
        //   2) 施加动作（另一条命令，可以是并发的）
        //   3) godot_command(await_signal_poll, {token})
        //        -> { pending: false, received: true|false, timeout? }
        // 客户端**不**自动轮询：那样会把工具调用整个占住，并发触发的命令
        // 反而会被单连接服务器互相踢掉，最后拿到 expired。等待权交给调用方。
        const resp = await rt.runGameCommand(command, params, timeoutMs, exec.signal)
        if (isTransportTimeout(resp)) {
          const trapped = rt.debuggerTrapResult(command)
          if (trapped !== null) return trapped
          return evalTimeoutResult(command, timeoutMs)
        }

        // eval 编译失败：源码、行号都在 autoload 那侧拿不到——引擎把真正的
        // "Parse Error: ..." 打到游戏进程的 stderr。插件这侧捕获得到，于是
        // 顺手抓最后一条拼进回执，省掉「再调一次 godot_get_debug_output」。
        if (command === 'eval' && resp && Number(resp.error_code) > 0) {
          const parseError = await readParseError(rt)
          if (parseError) {
            // 只回 Godot 的原话；gdscript:// 那个临时路径每次编译都不同，
            // 带出去只是噪音，行号已经单独给出。
            resp.parse_error = parseError.message
            const userLine = userLineFromParseError(parseError, resp.user_code_start_line)
            if (userLine !== null) resp.error_line_in_your_code = userLine
            resp.hint = 'Godot said: ' + parseError.message
              + (userLine !== null ? ' (line ' + userLine + ' of your snippet)' : '')
              + '. ' + (resp.hint || '')
          } else if (resp.hint) {
            // 拿不到就明说，别让 hint 读起来像引用了上文却没有上文。
            resp.hint = 'Godot printed no parse message for this failure. ' + resp.hint
          }
        }
        if (command === 'eval' && resp && resp.diagnosis === 'debugger-trap') {
          resp.next = 'eval is disabled on an instance started with debug:true; use godot_run_headless --script, or restart without debug:true.'
        }
        if (command === 'await_signal' && resp && resp.pending === true) {
          resp.next = 'Listener registered. Trigger the action with another godot_command, then read the result with godot_command(await_signal_poll, {token: "' + resp.token + '"}). Poll before the timeout elapses.'
        }
        return resp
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
