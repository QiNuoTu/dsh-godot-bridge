/**
 * godot-bridge — 工具定义：运行时交互工具（3 个）
 * ===============================================
 * 描述文本按原样保留（模型看到的能力说明不能变），这里只做聚合。
 * 所有横切关注点（参数形状转换、lossless-JSON 清洗、运行时前置检查、
 * 异常兜底）由 lib/tool-wrapper.mjs 的 defineTool 统一承担。
 */

import { existsSync } from 'node:fs'
import { basename, dirname, extname, isAbsolute, join } from 'node:path'
import { classifyProbe, evalTimeoutResult } from '../debug-guard.mjs'
import { lookupCommand } from '../lib/command-spec.mjs'
import { readCheatsheet } from '../lib/cheatsheet.mjs'
import { COMMANDS, GODOT_PATH_GUIDANCE, HEADLESS_OPS, PORT } from '../lib/constants.mjs'
import {
  getSection,
  inputEventObject,
  keyToGodotKeycode,
  removeSectionKey,
  serializeGodotValue,
  setSectionKey,
} from '../lib/godot-format.mjs'
import { Output, validateOutput, failed as resultFailed, truncate } from '../lib/output.mjs'
import { runPlan } from '../lib/plan-runner.mjs'
import { adaptiveTimeoutMs, estimateBatchTimeoutMs } from '../lib/timeouts.mjs'
import { clipText, parseValidateReport } from '../lib/validate-report.mjs'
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
 * 从调试输出里挑出**运行时** SCRIPT ERROR（排除 Parse Error——那是编译失败，
 * 已有 parse_error 字段）。每个错误保留首行与紧随的 `at:` / 回溯/帧行（最多
 * 6 行、总长 600 字符），足够定位而不会把整段日志灌进回执。
 */
function runtimeErrorsIn(text) {
  if (!text) return []
  const lines = String(text).split(/\r?\n/)
  const out = []
  for (let i = 0; i < lines.length; i++) {
    if (!/^\s*SCRIPT ERROR:/.test(lines[i])) continue
    if (/Parse Error:/.test(lines[i])) continue
    const block = [lines[i].trim()]
    for (let j = i + 1; j < lines.length && block.length < 6; j++) {
      const line = lines[j]
      if (!line.trim()) break
      if (/^\s*SCRIPT ERROR:/.test(line)) break
      if (!/^\s+/.test(line)) break
      block.push(line.trimEnd())
    }
    const formatted = block.join('\n').slice(0, 600)
    if (!out.includes(formatted)) out.push(formatted)
  }
  return out.slice(0, 5)
}

/** 读取 mark 之后的调试输出；没有 mark 支持的测试替身回退到 peekDebugOutput。 */
function readDebugSegment(rt, mark) {
  try {
    if (mark && typeof rt.debugOutputSince === 'function') return rt.debugOutputSince(mark) || ''
    if (typeof rt.peekDebugOutput === 'function') return rt.peekDebugOutput() || ''
  } catch (e) {}
  return ''
}

/** 记录当前调试输出末尾（不消费）；没有该能力的 mock 返回 null。 */
function markDebugOutput(rt) {
  try {
    if (typeof rt.debugMarkOutput === 'function') return rt.debugMarkOutput()
  } catch (e) {}
  return null
}

/**
 * 等 stderr 追上并取最近的 Parse Error。reload() 失败是同步打印的，但进程
 * stderr 经管道到这里的收集器有细微延迟，所以带短暂重试；拿不到就返回 null。
 */
async function readParseErrors(rt, minCount, mark) {
  if (typeof rt.peekDebugOutput !== 'function' && typeof rt.debugOutputSince !== 'function') return []
  const need = Math.max(1, Number(minCount) || 1)
  let latest = []
  for (let attempt = 0; attempt < 4; attempt++) {
    latest = parseErrorsIn(readDebugSegment(rt, mark || null))
    if (latest.length >= need) return latest
    if (attempt < 3) await rt.sleep(50)
  }
  return latest
}

async function readParseError(rt, mark) {
  const all = await readParseErrors(rt, 1, mark)
  return all.length > 0 ? all[all.length - 1] : null
}

/**
 * eval 的调试输出诊断：编译失败等 Parse Error；运行时错误（结果可能为 null、
 * 甚至带着非 null 返回值）也在同一次抓取里配对。waitForRuntime 为真（结果为
 * null / error）时多等几轮，避开 stderr 管道到插件的短暂延迟。
 */
async function readEvalDiagnostics(rt, mark, waitForRuntime) {
  let latest = { parseErrors: [], runtimeErrors: [] }
  for (let attempt = 0; attempt < 4; attempt++) {
    const text = readDebugSegment(rt, mark || null)
    latest = { parseErrors: parseErrorsIn(text), runtimeErrors: runtimeErrorsIn(text) }
    if (latest.parseErrors.length > 0) return latest
    if (!waitForRuntime || latest.runtimeErrors.length > 0) return latest
    if (attempt < 3) await rt.sleep(50)
  }
  return latest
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
export function evalFixHints(code, message) {
  const fixes = []
  const src = String(code || '')
  const msg = String(message || '')
  const declaredMatch = msg.match(/Identifier\s+"?([A-Za-z_]\w*)"?\s+not declared/i)
  const declared = declaredMatch ? declaredMatch[1] : ''
  const unquoted = []
  const re = /([{,}\s]*)([A-Za-z_]\w*)\s*:/g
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
    fixes.push('Do not use := when the right side is a Variant (dict.get(), array[i]): write `var x: Variant = ...` or plain `var x = ...` (lenient preprocessing also retries with := rewritten to =).')
  }
  if (/Expected\s+['"]?:['"]?/i.test(msg) || /expected colon/i.test(msg)) {
    fixes.push("Missing ':' after an if/elif/else/for/while/function header or match branch.")
  }
  if (/Unclosed\s*["'`]?[\(\[\{]|Expected closing|Expected '\\?[\)\]\}]'|Unmatched/i.test(msg)) {
    fixes.push('Unbalanced brackets/parentheses/quotes: check that every ( [ { has its matching ) ] } and every string is closed.')
  }
  if (/Expected end of statement/i.test(msg) && !/Expected\s+['"]?:['"]?/i.test(msg)) {
    fixes.push("Check for a missing ':' or a misplaced operator before the end of the line.")
  }
  if (/Mixed use of tabs and spaces/i.test(msg)) {
    fixes.push('Indentation mixes tabs and spaces; use spaces-only (normalized automatically) or tabs-only consistently.')
  }
  return fixes
}

/**
 * 单条命令回执的公共后处理：传输超时诊断、eval 编译错误抓取与提示、
 * await_signal 的下一步说明。单条与批量共用同一份逻辑，避免批量里漏掉。
 */
function decorateResponse(rt, command, params, resp, parseError, timeoutMs, runtimeErrors) {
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
  // eval 运行时错误：以前只在 godot_get_debug_output 里，eval 看起来只是
  // 返回 null。现在把本次命令产生的 SCRIPT ERROR 直接挂到回执上。
  if (command === 'eval' && Array.isArray(runtimeErrors) && runtimeErrors.length > 0) {
    resp.runtime_errors = runtimeErrors.slice(0, 5)
    const first = runtimeErrors[0]
    resp.runtime_error = first
    const freed = /previously freed|freed instance|Nonexistent instance|was freed|already freed/i.test(first)
    const advice = freed
      ? ' Do not queue_free() a node while its _input/_process callback is still executing; use call_deferred("queue_free") or free it after the callback returns.'
      : ''
    resp.hint = 'Runtime error captured from Godot stderr: ' + first + '.' + advice
      + (resp.hint ? ' ' + resp.hint : '')
    if (resp.result === null) {
      resp.note = 'eval returned null and a runtime error was captured: ' + first + '.' + advice
        + ' Full backtrace: godot_get_debug_output.'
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

/**
 * 单条命令的超时：显式 timeout_ms 优先；未传时按命令类型自适应
 * （eval 按片段规模/await/循环，batch 按条目数），普通命令 15s 基线。
 * params.timeout 是游戏侧上限，客户端再留 3 秒回包余量。
 */
function effectiveTimeout(params, baseTimeout, command) {
  let timeoutMs = Number(baseTimeout) > 0 ? Number(baseTimeout) : adaptiveTimeoutMs(command, params)
  const innerTimeout = Number(params && params.timeout)
  if (Number.isFinite(innerTimeout) && innerTimeout > 0) {
    timeoutMs = Math.max(timeoutMs, Math.round(innerTimeout * 1000) + 3000)
  }
  return timeoutMs
}

/**
 * 估算 run_sequence 的等待时间（毫秒），给 socket 超时留足余量：
 * 帧类步骤按 40ms/帧（比 60fps 宽裕），等待类按字面值，每步加一点开销。
 * 估算只用于放宽超时，不限制实际执行。
 */
export function estimateSequenceMs(steps) {
  let ms = 0
  if (!Array.isArray(steps)) return ms
  for (const step of steps) {
    if (!step || typeof step !== 'object') continue
    ms += 100
    if (Number.isFinite(Number(step.wait_ms))) ms += Math.max(0, Number(step.wait_ms))
    if (Number.isFinite(Number(step.wait_seconds))) ms += Math.max(0, Number(step.wait_seconds)) * 1000
    ms += Math.max(0, Number(step.wait_frames) || 0) * 40
    ms += Math.max(0, Number(step.wait_physics_frames) || 0) * 40
    if (Number.isFinite(Number(step.timeout_frames))) ms += Math.max(0, Number(step.timeout_frames)) * 40
    if (Array.isArray(step.capture_frames)) {
      let maxOffset = 0
      for (const v of step.capture_frames) {
        const n = Number(v)
        if (Number.isFinite(n)) maxOffset = Math.max(maxOffset, n)
      }
      ms += maxOffset * 40 + 500
    }
    if (step.capture) ms += 400
  }
  return ms
}

/**
 * 新增长耗时命令（capture_sequence / record_video / step_frames / run_sequence）
 * 按帧数自动放宽超时，避免默认 15s 把正常的长序列提前判成 bridge timeout。
 * 其他命令返回 0（不改变既有超时）。
 */
export function inferCommandTimeout(command, params) {
  const p = params && typeof params === 'object' ? params : {}
  if (command === 'capture_sequence') {
    let maxFrame = 0
    if (Array.isArray(p.frames)) {
      for (const v of p.frames) maxFrame = Math.max(maxFrame, Number(v) || 0)
    } else {
      maxFrame = Math.max(0, Number(p.count) || 0) * Math.max(1, Number(p.every) || Number(p.interval) || 1)
    }
    return maxFrame * 40 + 12000
  }
  if (command === 'record_video') {
    return Math.max(0, Number(p.frames) || 0) * 60 + 15000
  }
  if (command === 'step_frames') {
    return Math.max(0, Number(p.frames) || 1) * 40 + 10000
  }
  if (command === 'wait' || command === 'wait_frames') {
    const frameCount = Math.max(1, Number(p.frames ?? p.wait_frames) || 1)
    return frameCount * 40 + 10000
  }
  if (command === 'run_sequence') {
    return estimateSequenceMs(p.steps) + 15000
  }
  return 0
}

/** 去掉 ANSI 颜色码。 */
function stripAnsiCodes(text) {
  return String(text || '').replace(/\u001b\[[0-9;]*[A-Za-z]/g, '')
}

/** 从本次命令新增的调试输出里扫出 script / engine 错误与警告首行。 */
function scanDebugErrors(text) {
  const lines = stripAnsiCodes(text).split(/\r?\n/)
  const scriptErrors = []
  const engineErrors = []
  const warnings = []
  for (const raw of lines) {
    const line = raw.trimEnd()
    if (line.trim() === '') continue
    if (/^(?:USER )?SCRIPT ERROR:/.test(line)) {
      scriptErrors.push(line.trim().slice(0, 300))
    } else if (/^(?:USER )?ERROR:/.test(line)) {
      engineErrors.push(line.trim().slice(0, 300))
    } else if (/^(?:USER )?WARNING:/.test(line)) {
      warnings.push(line.trim().slice(0, 300))
    }
  }
  return { scriptErrors, engineErrors, warnings }
}

/** 把运行中的中止诊断统一成 transport timeout 的样子。 */
function timeoutForCommand(rt, command, timeoutMs) {
  if (typeof rt.debuggerTrapResult === 'function') {
    const trapped = rt.debuggerTrapResult(command)
    if (trapped !== null && trapped !== undefined) return trapped
  }
  return evalTimeoutResult(command, timeoutMs)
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

function sleepAbortable(ms, signal) {
  return new Promise((resolve) => {
    if (signal && signal.aborted) return resolve()
    let timer = null
    const done = () => { if (timer) clearTimeout(timer); if (signal && signal.removeEventListener) signal.removeEventListener('abort', done); resolve() }
    timer = setTimeout(done, Math.max(0, Number(ms) || 0))
    if (signal && signal.addEventListener) signal.addEventListener('abort', done, { once: true })
  })
}

async function executeSingleCommand(rt, command, params, timeoutMs, signal) {
  const mark = markDebugOutput(rt)
  const resp = await rt.runGameCommand(command, params, timeoutMs, signal)
  let parseError = null
  let runtimeErrors = []
  if (command === 'eval' && resp && typeof resp === 'object') {
    const waitForRuntime = resp.result === null || resp.error !== undefined
    const diag = await readEvalDiagnostics(rt, mark, waitForRuntime)
    parseError = diag.parseErrors.length > 0 ? diag.parseErrors[diag.parseErrors.length - 1] : null
    runtimeErrors = diag.runtimeErrors
  }
  return decorateResponse(rt, command, params, resp, parseError, timeoutMs, runtimeErrors)
}

let screenshotCounter = 0

function screenshotStamp() {
  const d = new Date()
  const pad = (n, width = 2) => String(n).padStart(width, '0')
  return `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}-${pad(d.getHours())}${pad(d.getMinutes())}${pad(d.getSeconds())}-${pad(d.getMilliseconds(), 3)}`
}

/**
 * 默认截图落盘路径：工作区下 .godot-bridge/shots/，拿不到工作区时退回 user://shots/。
 * 服务端会自动创建缺失目录，所以这里不需要提前建文件夹。
 */
async function defaultScreenshotPath(rt, exec, params) {
  const fmt = String((params && params.format) || '').toLowerCase()
  const ext = (fmt === 'jpg' || fmt === 'jpeg') ? '.jpg' : '.png'
  screenshotCounter = (screenshotCounter + 1) % 1000
  const name = 'shot-' + screenshotStamp() + '-' + String(screenshotCounter).padStart(3, '0') + ext
  let root = null
  try {
    if (rt && typeof rt.getWorkspaceRoot === 'function') root = await rt.getWorkspaceRoot(exec)
  } catch (e) {}
  if (typeof root === 'string' && root.trim() !== '') {
    return join(root, '.godot-bridge', 'shots', name).replace(/\\/g, '/')
  }
  return 'user://shots/' + name
}

/** 把“截图默认落盘”的约束补进参数：缺 save_path 自动给一个，return_image 默认 false。 */
async function applyScreenshotDefaults(rt, params, exec) {
  const p = { ...(params || {}) }
  let autoSavePath = false
  if (typeof p.save_path !== 'string' || p.save_path.trim() === '') {
    p.save_path = await defaultScreenshotPath(rt, exec, p)
    autoSavePath = true
  }
  if (p.return_image === undefined || p.return_image === null) p.return_image = false
  return { params: p, autoSavePath }
}

function finalizeScreenshotResult(resp, p, autoSavePath) {
  if (!resp || typeof resp !== 'object' || Array.isArray(resp)) return resp
  if (resp.error || resp.success === false) return resp
  if (p.return_image !== true) {
    resp.return_image = false
    resp.disk_only = true
    if (!resp.note) {
      resp.note = 'Saved to disk only: no base64 data and no inline image were returned. Pass return_image:true to attach an inline image block (use max_width/max_height to bound it).'
    }
  }
  if (autoSavePath) resp.auto_save_path = true
  return resp
}

async function screenshotSeriesByTime(rt, p, count, savePath, timeoutMs, signal) {
  const ext = extname(savePath).toLowerCase() || '.png'
  const base = savePath.slice(0, savePath.length - ext.length)
  const interval = Math.max(1, Math.floor(Number(p.interval_ms) || 1))
  const frames = []
  for (let i = 0; i < count; i++) {
    if (i > 0) await sleepAbortable(interval, signal)
    const file = base + '-' + String(i + 1).padStart(3, '0') + ext
    const single = { save_path: file, return_image: false }
    for (const k of ['format', 'quality', 'region', 'width', 'height', 'scale', 'max_width', 'max_height', 'probes', 'pixel_tolerance', 'reset_smoothing']) {
      if (p[k] !== undefined) single[k] = p[k]
    }
    const r = await executeSingleCommand(rt, 'screenshot', single, timeoutMs, signal)
    if (!r || r.error || r.success === false) return r || { error: 'screenshot failed' }
    frames.push({ ...r, index: i, frame: i })
  }
  const result = { success: true, count: frames.length, frames, layout: 'frames', format: p.format || 'png', return_image: p.return_image === true }
  if (p.compare && frames.length >= 2) {
    const last = frames[frames.length - 1]
    const compare = await executeSingleCommand(rt, 'screenshot', { save_path: savePath, return_image: false, format: p.format, compare_to: frames[0].resolved_path || frames[0].path, region: p.region, pixel_tolerance: p.pixel_tolerance, width: p.width, height: p.height, max_width: p.max_width, max_height: p.max_height }, timeoutMs, signal)
    if (compare && compare.comparison) { result.comparison = compare.comparison; result.pixel_tolerance = p.pixel_tolerance; result.path = compare.path; result.resolved_path = compare.resolved_path; result.last = last }
  }
  return result
}

async function executeScreenshotCommand(rt, params, timeoutMs, signal, exec) {
  const prepared = await applyScreenshotDefaults(rt, params, exec)
  const p = prepared.params
  const autoSavePath = prepared.autoSavePath
  const countRaw = p.count
  if (countRaw !== undefined && (!Number.isInteger(Number(countRaw)) || Number(countRaw) < 1 || Number(countRaw) > 32)) {
    return { error: 'count must be an integer 1..32' }
  }
  const count = countRaw === undefined ? 1 : Number(countRaw)
  if (p.interval_ms !== undefined && (!Number.isFinite(Number(p.interval_ms)) || Number(p.interval_ms) < 1 || Number(p.interval_ms) > 60000)) {
    return { error: 'interval_ms must be 1..60000' }
  }
  if (p.interval_ms && (p.interval_frames || p.step_frames || p.frame_type === 'physics')) {
    return { error: 'interval_ms uses wall time. Omit interval_frames, physics and step_frames.' }
  }
  if (p.step_frames !== undefined && p.delay_frames !== undefined) return { error: 'Choose step_frames or delay_frames' }
  if (p.layout !== undefined && p.layout !== 'frames' && p.layout !== 'sheet') return { error: 'layout must be "frames" or "sheet"' }
  if (p.max_width !== undefined && p.max_height !== undefined && p.max_width !== null && p.max_height !== null) {
    // allowed both
  }
  if ((Number(p.max_width) > 0 || Number(p.max_height) > 0) && (Number(p.width) > 0 || Number(p.height) > 0 || Number(p.scale) > 0)) {
    return { error: 'Pass max_width/max_height or width/height/scale, not both' }
  }
  const savePath = typeof p.save_path === 'string' ? p.save_path : ''
  const isSeries = count > 1 || p.layout === 'sheet' || p.compare === true
  if (isSeries) {
    if (!savePath) return { error: 'save_path is required for multi-frame screenshots (a base path such as shots/step-1.png)' }
    if (p.layout === 'sheet' && count < 2) return { error: 'A sheet needs at least 2 frames' }
    if (p.compare && count < 2) return { error: 'compare needs a series (use compare_to for a single earlier PNG)' }
    if (p.compare && p.compare_to) return { error: 'compare needs a series. Use compare_to for a single earlier PNG.' }
    const ext = extname(savePath)
    if (!ext || ext === '.') return { error: 'save_path must include a .png or .jpg extension' }
    let dir = dirname(savePath)
    if (dir === '.' || dir === '') return { error: 'save_path must include a directory (absolute OS path or user:// path)' }
    const prefix = basename(savePath).slice(0, -ext.length) || 'shot'
    const format = typeof p.format === 'string' && p.format.length > 0 ? p.format : ((ext.toLowerCase() === '.jpg' || ext.toLowerCase() === '.jpeg') ? 'jpg' : 'png')
    if (p.interval_ms && p.interval_ms > 0) {
      if (p.layout === 'sheet') return { error: 'interval_ms series does not support layout:"sheet"; use interval_frames or step_frames' }
      return finalizeScreenshotResult(await screenshotSeriesByTime(rt, p, count, savePath, timeoutMs, signal), p, autoSavePath)
    }
    const spacingRaw = p.interval_frames === undefined ? 1 : Number(p.interval_frames)
    if (!Number.isInteger(spacingRaw) || spacingRaw < 1 || spacingRaw > 3600) return { error: 'interval_frames must be an integer 1..3600' }
    const spacing = spacingRaw
    const initial = Number(p.step_frames) > 0 ? Math.floor(Number(p.step_frames)) : (Number(p.delay_frames) > 0 ? Math.floor(Number(p.delay_frames)) : 0)
    const targets = []
    for (let i = 0; i < count; i++) targets.push(initial + spacing * i)
    const cap = {
      save_dir: dir,
      prefix,
      format,
      layout: p.layout === 'sheet' ? 'sheet' : 'frames',
      compare: p.compare === true,
      frames: targets,
    }
    for (const k of ['quality', 'region', 'width', 'height', 'scale', 'max_width', 'max_height', 'columns', 'pixel_tolerance', 'reset_smoothing']) {
      if (p[k] !== undefined) cap[k] = p[k]
    }
    if (Number(p.step_frames) > 0) cap.step = true
    if (p.frame_type === 'physics') cap.physics = true
    if (p.layout === 'sheet') cap.sheet_path = savePath
    const cs = await rt.runGameCommand('capture_sequence', cap, timeoutMs, signal)
    if (!cs || typeof cs !== 'object') return cs || { error: 'capture_sequence failed' }
    if (cs.error) return cs
    const frames = (cs.captures || []).map((rec, i) => ({
      success: rec.ok !== false,
      ok: rec.ok !== false,
      path: rec.path,
      resolved_path: rec.resolved_path,
      frame: rec.frame !== undefined ? rec.frame : i,
      physics_frame: rec.physics_frame,
      index: rec.index !== undefined ? rec.index : i,
      width: rec.width,
      height: rec.height,
      format: cs.format,
      bytes: rec.bytes,
      ...(rec.error ? { error: rec.error } : {}),
      ...(rec.probes ? { probes: rec.probes } : {}),
    }))
    const result = {
      success: cs.success !== false,
      count: frames.length,
      frames,
      layout: cs.layout || 'frames',
      return_image: p.return_image === true,
      format: cs.format,
      quality: cs.quality,
      ...(cs.sheet ? { sheet: cs.sheet } : {}),
      ...(cs.comparison ? { comparison: cs.comparison } : {}),
      ...(cs.pixel_tolerance !== undefined ? { pixel_tolerance: cs.pixel_tolerance } : {}),
      ...(cs.total_ms !== undefined ? { total_ms: cs.total_ms } : {}),
      ...(cs.interrupted ? { interrupted: cs.interrupted } : {}),
      ...(cs.error ? { error: cs.error } : {}),
    }
    const target = cs.sheet || frames[frames.length - 1]
    if (target) {
      result.path = target.path
      if (target.resolved_path) result.resolved_path = target.resolved_path
      result.width = target.width
      result.height = target.height
      if (target.bytes !== undefined) result.bytes = target.bytes
    }
    if (cs.sheet) {
      result.columns = cs.sheet.columns
      result.rows = cs.sheet.rows
    }
    return finalizeScreenshotResult(result, p, autoSavePath)
  }

  // 单帧：直接透传我们的 screenshot 命令（支持 format/quality/region/width/height/scale/probes/compare_to）。
  const single = {}
  for (const k of ['save_path', 'return_image', 'format', 'quality', 'region', 'width', 'height', 'scale', 'max_width', 'max_height', 'async', 'reset_smoothing', 'probes', 'compare_to', 'pixel_tolerance']) {
    if (p[k] !== undefined) single[k] = p[k]
  }
  const ext = typeof single.save_path === 'string' ? extname(single.save_path).toLowerCase() : ''
  if (single.format === undefined && (ext === '.jpg' || ext === '.jpeg')) single.format = 'jpg'
  const step = Number(p.step_frames)
  if (Number.isFinite(step) && step > 0) {
    const r = await executeSingleCommand(rt, 'step_frames', { frames: Math.min(3600, Math.floor(step)), frame_type: p.frame_type || 'render' }, timeoutMs, signal)
    if (r && (r.error || r.success === false)) return r
  }
  const delay = Number(p.delay_frames)
  if (Number.isFinite(delay) && delay > 0) {
    const r = await executeSingleCommand(rt, 'wait', { frames: Math.min(3600, Math.floor(delay)) }, timeoutMs, signal)
    if (r && (r.error || r.success === false)) return r
  }
  const shotResp = await executeSingleCommand(rt, 'screenshot', single, timeoutMs, signal)
  return finalizeScreenshotResult(shotResp, p, autoSavePath)
}

async function executeProfileCommand(rt, params, timeoutMs, signal) {
  const action = params && params.action
  if (action !== 'sample' && action !== undefined) {
    return await executeSingleCommand(rt, 'profile', params || {}, timeoutMs, signal)
  }
  const p = { ...(params || {}) }
  const warmup = Math.max(0, Math.min(1200, Math.floor(Number(p.warmup_frames) || 0)))
  if (warmup > 0) {
    const wr = await executeSingleCommand(rt, 'wait', { frames: warmup }, timeoutMs, signal)
    if (wr && (wr.error || wr.success === false)) return wr
  }
  const start = { action: 'start' }
  for (const k of ['events', 'interval_frames', 'max_samples']) if (p[k] !== undefined) start[k] = p[k]
  const started = await executeSingleCommand(rt, 'profile', start, timeoutMs, signal)
  if (!started || started.error || started.success === false) return started || { error: 'profile start failed' }
  const frames = Number(p.frames)
  if (Number.isFinite(frames) && frames > 0) {
    const wr = await executeSingleCommand(rt, 'wait', { frames: Math.min(100000, Math.floor(frames)) }, Math.max(timeoutMs, frames * 60 + 5000), signal)
    if (wr && (wr.error || wr.success === false)) { try { await executeSingleCommand(rt, 'profile', { action: 'stop' }, 5000, signal) } catch (e) {} return wr }
  } else {
    const ms = Math.max(1, Math.min(45000, Math.floor(Number(p.duration_ms) || 1000)))
    await sleepAbortable(ms, signal)
  }
  const stop = { ...p, action: 'stop' }
  delete stop.duration_ms
  delete stop.frames
  delete stop.warmup_frames
  delete stop.event_window_ms
  delete stop.action // re-add
  stop.action = 'stop'
  return await executeSingleCommand(rt, 'profile', stop, timeoutMs, signal)
}

async function executeValidateScript(rt, args, exec, signal) {
  const projectPath = args.project_path
    ? (isAbsolute(String(args.project_path)) ? String(args.project_path) : await rt.resolveProjectPath(args.project_path, exec))
    : await rt.getWorkspaceRoot(exec)
  if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
  const scriptPath = String(args.script_path || '')
  if (!/\.gd$/i.test(scriptPath)) return { error: 'validate_script only checks GDScript (.gd) files' }
  const gp = await rt.resolveGodotPath()
  if (!gp) return { error: GODOT_PATH_GUIDANCE }
  const vs = await rt.resolveScriptFile('validate_script.gd', args.validate_script)
  const res = await rt.runHeadless(gp, projectPath, vs, ['res://' + scriptPath.replace(/^res:\/\//, '')], signal)
  if (res.spawnError) return { error: 'headless spawn failed: ' + res.spawnError }
  const report = parseValidateReport({ stderr: res.err, stdout: res.out, exitCode: res.exitCode, script_path: scriptPath })
  const exitCode = typeof res.exitCode === 'number' && Number.isFinite(res.exitCode) ? (Object.is(res.exitCode, -0) ? 0 : res.exitCode) : null
  return { ...report, exit_code: exitCode, stderr: clipText(res.err), ...(rt.diagnoseCrash(res.out, res.err) || {}) }
}

function makePlanHooks(rt, exec, workspace) {
  const wrapExec = (signal) => ({ agent: exec && exec.agent, signal })
  return {
    workspace,
    resolveProjectPath: async (input) => (typeof rt.resolveProjectPath === 'function' ? await rt.resolveProjectPath(input, exec) : input),
    getCurrent: () => (typeof rt.getCurrentInfo === 'function' ? rt.getCurrentInfo() : null),
    diagnosticsCounts: () => (typeof rt.diagnosticsCounts === 'function' ? rt.diagnosticsCounts() : { errors: 0, leaks: 0, warnings: 0 }),
    launch: async (args, signal) => {
      if (typeof rt.launchFromArgs === 'function') return await rt.launchFromArgs(args, wrapExec(signal))
      const project = await rt.resolveProjectPath(args.project_path, exec)
      return await rt.launchProject(project, args, wrapExec(signal))
    },
    stop: async (options, signal) => {
      if (typeof rt.stopManagedInstance !== 'function') return { stopped: false, error: 'stop unavailable' }
      return await rt.stopManagedInstance(wrapExec(signal), options)
    },
    command: async (command, params, timeoutMs, signal) => {
      if (command === 'profile' && (params.action === 'sample' || params.action === undefined)) return executeProfileCommand(rt, params, timeoutMs, signal)
      if (command === 'screenshot') return executeScreenshotCommand(rt, params, timeoutMs, signal, exec)
      return executeSingleCommand(rt, command, params, timeoutMs, signal)
    },
    screenshot: async (params, timeoutMs, signal) => executeScreenshotCommand(rt, params, timeoutMs, signal, exec),
    validateScript: async (args, signal) => executeValidateScript(rt, args, wrapExec(signal), signal),
  }
}

async function executeSingleMode(rt, args, exec) {
  if (typeof args.command !== 'string' || args.command.length === 0) return { error: 'command or commands is required' }
  const command = args.command
  const params = args.params || {}
  if (command !== 'test' && !COMMANDS.includes(command)) {
    return { error: 'Unknown command: ' + command + '. Run godot_command_spec.' }
  }
  const timeoutMs = Math.max(effectiveTimeout(params, args.timeout_ms, command), inferCommandTimeout(command, params))
  if (command === 'profile' && (params.action === 'sample' || params.action === undefined)) {
    return await executeProfileCommand(rt, params, timeoutMs, exec.signal)
  }
  if (command === 'screenshot') return await executeScreenshotCommand(rt, params, timeoutMs, exec.signal, exec)
  return await executeSingleCommand(rt, command, params, timeoutMs, exec.signal)
}

async function executeBatchMode(rt, args, exec) {
  const normalized = normalizeBatch(args.commands)
  if (normalized.error) return { error: normalized.error }
  const items = normalized.items
  if (items.length > 64) return { error: 'A batch allows at most 64 commands. Split into separate calls.' }
  let timeoutMs = Number(args.timeout_ms) > 0 ? Number(args.timeout_ms) : estimateBatchTimeoutMs(items)
  for (const item of items) {
    timeoutMs = Math.max(timeoutMs, effectiveTimeout(item.params, 0, item.command), inferCommandTimeout(item.command, item.params))
  }
  // 批量里的 screenshot 也按默认落盘处理：否则每一行都会把 base64 塞进同一个回包。
  for (const item of items) {
    if (item.command !== 'screenshot') continue
    const prepared = await applyScreenshotDefaults(rt, item.params, exec)
    item.params = prepared.params
  }
  const mark = markDebugOutput(rt)
  const resp = await rt.runGameCommand('batch', { commands: items }, timeoutMs, exec.signal)
  if (isTransportTimeout(resp)) {
    const trapped = rt.debuggerTrapResult('batch')
    if (trapped !== null) return trapped
    return evalTimeoutResult('batch', timeoutMs)
  }
  if (!resp || !Array.isArray(resp.results)) return resp
  const failedEvals = resp.results.filter((r) => r && r.command === 'eval' && Number(r.error_code) > 0).length
  const hasEval = resp.results.some((r) => r && r.command === 'eval')
  const hasNullEval = resp.results.some((r) => r && r.command === 'eval' && (r.result === null || r.error !== undefined))
  const evalDebug = hasEval ? await readEvalDiagnostics(rt, mark, hasNullEval) : { parseErrors: [], runtimeErrors: [] }
  const parseErrors = evalDebug.parseErrors
  const runtimeErrors = evalDebug.runtimeErrors
  let parseIndex = 0
  let runtimeUsed = false
  const decorated = resp.results.map((row, i) => {
    const item = items[i] || { command: row && row.command, params: {} }
    const command = (row && row.command) || item.command
    let parseError = null
    let rowRuntime = []
    if (command === 'eval' && row && Number(row.error_code) > 0) {
      parseError = parseIndex < parseErrors.length ? parseErrors[parseIndex] : (parseErrors.length > 0 ? parseErrors[parseErrors.length - 1] : null)
      parseIndex++
    }
    if (command === 'eval' && runtimeErrors.length > 0 && !runtimeUsed && row && (row.result === null || row.error !== undefined)) {
      rowRuntime = runtimeErrors
      runtimeUsed = true
    }
    return decorateResponse(rt, command, item.params, row, parseError, timeoutMs, rowRuntime)
  })
  // 整体 success 必须反映子命令失败：旧服务端或单条命令出错时，调用方不必
  // 逐行扫 error 才发现 batch 其实失败了。
  const failedIndices = []
  for (let i = 0; i < decorated.length; i++) {
    if (resultFailed(decorated[i])) failedIndices.push(i)
  }
  const top = {
    ...resp,
    results: decorated,
    success: resp.success !== false && failedIndices.length === 0,
    failed_count: failedIndices.length,
    failed_indices: failedIndices,
  }
  if (runtimeErrors.length > 0 && !runtimeUsed) top.runtime_errors = runtimeErrors
  return top
}

/**
 * @param {Function} defineTool 由 makeDefineTool(rt) 生成
 * @param {object}   rt         createRuntime() 的能力集合
 * @returns {Array}  官方工具定义数组
 */
export function createInteractionTools(defineTool, rt) {
  const output = new Output()
  return [
    defineTool({
      name: 'godot_command',
      description: "Send a game command through the interaction server (auto-starts the project when nothing answers). BATCH: commands=[{command, params}, ...] (or command names) runs several commands in ONE tool call and ONE round trip, returning {success, count, failed_count, failed_indices, results}; overall success is false when any row has error or success:false. wait_frames is an alias of wait. For an unfamiliar command call godot_command_spec first: it returns that command's actions, keys and enums, and a misspelled key comes back with warnings plus accepted_keys; godot_command_spec({cheatsheet:true}) returns the compact cheat sheet. Shortcuts: godot_eval (GDScript with persistent scratch), godot_wait_frames, godot_screenshot. eval wraps code in `func _run()`: write `return expr`; lenient preprocessing auto-fixes `:=` on Variant values and single-line `if cond: a; b`; quote dict keys; $Path/self/get_node resolve to current_scene. Output control: detail, results (batch: all|failures|changes|essential), keep_indices, max_chars, page. command:\"test\" runs a Node-side test plan. timeout_ms defaults adapt to eval size, batch length and test steps.",
      properties: {
        command: { type: 'string', enum: COMMANDS, description: 'Command to execute in the game (omit when using commands). command:"test" runs a Node-side test plan (params: steps or plan_path).' },
        params: { type: 'object', additionalProperties: true, description: 'Command parameters as documented for that command (node_path, property, code, x/y, etc.). For command:"test": plan options {steps|plan_path, parameters, blocks, launch, dry_run, failure_context, save_plan, report_path, artifacts_dir, timeout_ms}.' },
        commands: {
          type: 'array',
          items: { type: 'object', additionalProperties: true },
          description: 'Batch: several {command, params} items run in order in one call (max 64). Each result is that command\'s normal response plus its command name.',
        },
        timeout_ms: { type: 'number', description: 'Optional socket timeout in ms for the whole call. Default is adaptive: eval scales with snippet size/awaits, batch with command count, test plans with step count; plain commands use 15000.' },
        project_path: { type: 'string', description: 'Godot project path to start when no game is running (default: session workspace if it holds project.godot; relative values resolve against it)' },
        detail: { type: 'string', enum: ['compact', 'summary', 'verbose'], description: 'Output detail: compact (default; recurring hints shown once), summary (shortens results and trims ids), verbose (keeps all hints).' },
        results: { type: 'string', enum: ['all', 'failures', 'changes', 'essential'], description: 'Batch only: keep all rows (default), failures/warnings only, only changed get_* reads, or essential rows (failures + reads that changed).' },
        keep_indices: { type: 'array', items: { type: 'number' }, description: 'Batch only: zero-based result indices to keep even when results filters them out (max 64).' },
        page: { type: 'object', additionalProperties: false, description: 'Array pagination without re-running: first {path:"result.items", limit, offset} caches the array for 5 minutes; next provide only {cursor, offset, limit}.', properties: { path: { description: 'Array location as a path string like "result.items" or an array of keys/indices like ["result", "items", 0].', oneOf: [{ type: 'string' }, { type: 'array', items: { oneOf: [{ type: 'string' }, { type: 'number' }] } }] }, cursor: { type: 'string' }, offset: { type: 'number' }, limit: { type: 'number' } } },
        max_chars: { type: 'number', description: 'Budget in characters for the JSON result (default 65536, min 1024). Oversized results return truncated:true with alerts and preview instead of flooding context.' },
      },
      timeoutMs: 300000,
      runtime: true,
      runtimeCheck: (args) => !(args && args.command === 'test' && args.commands === undefined),
      async execute(args, exec) {
        if (args.command !== undefined && args.commands !== undefined) return { error: 'Specify one command or one commands array' }
        try { validateOutput(args) } catch (e) { return { error: String((e && e.message) || e) } }
        if (args.page && args.page.cursor) {
          try { return output.read(args.page) } catch (e) { return { error: String((e && e.message) || e) } }
        }
        let result
        if (args.commands !== undefined) {
          result = await executeBatchMode(rt, args, exec)
        } else if (args.command === 'test') {
          let workspace = null
          try { workspace = await rt.getWorkspaceRoot(exec) } catch (e) {}
          if (!workspace) return { error: 'workspace root unavailable for test plan' }
          const hooks = makePlanHooks(rt, exec, workspace)
          result = await runPlan(hooks, args.params || {}, {
            projectPath: args.project_path,
            signal: exec.signal,
            timeout_ms: Number(args.timeout_ms) > 0 ? Number(args.timeout_ms) : undefined,
          })
        } else {
          result = await executeSingleMode(rt, args, exec)
        }
        if (!result || typeof result !== 'object') return result
        let shaped
        try { shaped = output.shape(result, args) } catch (e) { return { error: String((e && e.message) || e) } }
        const budgetRaw = Number(args.max_chars)
        const budget = Number.isFinite(budgetRaw) && budgetRaw >= 1024 ? Math.min(Math.floor(budgetRaw), 2097152) : 65536
        let text = ''
        try { text = JSON.stringify(shaped) } catch (e) { return shaped }
        if (text.length > budget) return truncate(shaped, text, budget, resultFailed(shaped))
        return shaped
      },
    }),

    defineTool({
      name: 'godot_eval',
      description: 'Run a GDScript snippet inside the running game (shortcut for godot_command eval). Wrapped in `func _run()`: write `return expr` for the result. Lenient preprocessing auto-fixes `:=` on Variant values and single-line `if cond: a; b` (reply `auto_fixed`). `$Path`/`self`/bare get_node resolve to current_scene. Persistent `scratch` Dictionary survives across evals: `scratch["key"] = value` / `return scratch["key"]`; pass `scratch:{...}` to merge keys or `scratch_clear:true` to empty it. Compile/runtime errors return parse_error/runtime_error plus hints.',
      required: ['code'],
      properties: {
        code: { type: 'string', description: 'GDScript snippet; use `return expr` to return a value. Dictionary keys must be quoted.' },
        scratch: { type: 'object', additionalProperties: true, description: 'Optional key/value pairs merged into the persistent `scratch` dictionary before running.' },
        scratch_clear: { type: 'boolean', description: 'Clear the persistent scratch dictionary before merging scratch/running.' },
        lenient: { type: 'boolean', description: 'Default true: retry with `:=`→`=` and single-line `;` statements split onto lines if the snippet fails to compile. false keeps strict rejection.' },
        timeout_ms: { type: 'number', description: 'Optional timeout override in ms; default scales with snippet size, awaits and loops (base 15s).' },
        project_path: { type: 'string', description: 'Godot project path to start when no game is running (default: session workspace if it holds project.godot).' },
      },
      timeoutMs: 300000,
      runtime: true,
      async execute(args, exec) {
        if (typeof args.code !== 'string' || args.code.trim() === '') return { error: 'code is required: pass a GDScript snippet such as "return 1"' }
        if (args.scratch !== undefined && args.scratch !== null && (typeof args.scratch !== 'object' || Array.isArray(args.scratch))) {
          return { error: 'scratch must be an object of key/value pairs' }
        }
        const params = { code: args.code }
        if (args.scratch && typeof args.scratch === 'object' && !Array.isArray(args.scratch)) params.scratch = args.scratch
        if (typeof args.scratch_clear === 'boolean') params.scratch_clear = args.scratch_clear
        if (args.lenient === false) params.lenient = false
        return await executeSingleMode(rt, { command: 'eval', params, project_path: args.project_path, timeout_ms: args.timeout_ms }, exec)
      },
    }),

    defineTool({
      name: 'godot_wait_frames',
      description: 'Advance N frames in the running game (shortcut for godot_command wait_frames). Default render frames; pass frame_type:"physics" (or physics:true) for physics ticks. Useful between eval that changes state/camera and godot_screenshot.',
      required: ['frames'],
      properties: {
        frames: { type: 'number', description: 'Number of frames to wait (0..100000).' },
        frame_type: { type: 'string', enum: ['render', 'physics'], description: 'render (default) waits process frames; physics waits physics frames.' },
        physics: { type: 'boolean', description: 'Alias for frame_type:"physics".' },
        timeout_ms: { type: 'number', description: 'Optional timeout override in ms; default scales with frames.' },
        project_path: { type: 'string', description: 'Godot project path to start when no game is running (default: session workspace if it holds project.godot).' },
      },
      timeoutMs: 180000,
      runtime: true,
      async execute(args, exec) {
        const frames = Number(args.frames)
        if (!Number.isFinite(frames) || frames < 0 || frames > 100000) return { error: 'frames must be a number 0..100000' }
        const params = { frames: Math.floor(frames) }
        if (args.frame_type === 'physics' || args.frame_type === 'render') params.frame_type = args.frame_type
        if (typeof args.physics === 'boolean') params.physics = args.physics
        return await executeSingleMode(rt, { command: 'wait_frames', params, project_path: args.project_path, timeout_ms: args.timeout_ms }, exec)
      },
    }),

    defineTool({
      name: 'godot_command_spec',
      description: "Look up godot_command actions, parameter keys and enums instead of guessing. Static lookup - no game needed - returning only the slice you ask for. No arguments lists every command; command=<name> gives that command's actions, top-level keys, enums and notes; add action=<name> for that branch's keys. Pass commands=[...] to resolve up to 12 in ONE call. cheatsheet:true returns the compact one-page cheat sheet (common loop, eval/scratch, screenshots, timeouts).",
      properties: {
        command: { type: 'string', description: 'Command name, e.g. get_scene_tree, click, play_animation. Omit to list all commands.' },
        action: { type: 'string', description: 'Action name, for commands that dispatch on `action` (e.g. play_animation with play/stop/pause). Omit for the command-level view.' },
        commands: { type: 'array', items: { type: 'string' }, description: 'Several command names at once (max 12). Returns { commands: { <name>: { actions, keys } } }.' },
        cheatsheet: { type: 'boolean', description: 'Return the compact one-page cheat sheet (markdown) instead of command slices.' },
      },
      async execute(args) {
        if (args.cheatsheet === true) return { cheatsheet: readCheatsheet() }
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
      description: "Capture the game viewport to disk. DEFAULT IS DISK-ONLY: returns lightweight metadata {success, path, resolved_path?, width, height, format, bytes, return_image:false, disk_only:true}; no base64 and no inline image block. If save_path is omitted a fresh path under <workspace>/.godot-bridge/shots/ is chosen (user://shots/ fallback); missing directories are created. VISUAL INSPECTION IS OPT-IN: pass return_image:true to read the saved file back and attach it as an inline image block (with return_image:true the saved file is still read back and attached inline) - pair with max_width/max_height to bound context cost. Keep return_image:false (default) for large files and multi-step runs: path only, no inline attachment. Options: save_path, format png/jpg, quality, region, width/height/scale, max_width/max_height, async, probes, compare_to, pixel_tolerance; multi-frame count/interval_frames/step_frames/delay_frames/interval_ms/layout:\"sheet\"/columns/compare; reset_smoothing (default true) resets active Camera2D smoothing before capture so teleports are not lagged (false returns a hint). Relative project_path resolves against the workspace; starts the project if none answers. Full keys: godot_command_spec({command:\"screenshot\"}).",
      imageOutput: true,
      properties: {
        save_path: { type: 'string', description: 'Absolute OS path or a user:// path for the image (e.g. C:/tmp/shots/shot.png). Optional: when omitted a path under <workspace>/.godot-bridge/shots/ is generated automatically (user://shots/ if no workspace). Missing parent directories are created by the game. With multi-frame captures this is the base path; series files are written next to it.' },
        format: { type: 'string', enum: ['png', 'jpg', 'jpeg'], description: 'Image format. Default png; inferred from save_path extension when given. jpg is much faster/smaller for sequences.' },
        quality: { type: 'number', description: 'JPEG quality 1-100 (default 90; ignored for png).' },
        region: { type: 'object', additionalProperties: true, description: 'Crop rectangle in viewport pixels: {x, y, width, height}.' },
        width: { type: 'number', description: 'Resize captured image to this width (height keeps aspect unless both given).' },
        height: { type: 'number', description: 'Resize captured image to this height.' },
        scale: { type: 'number', description: 'Resize factor, e.g. 0.5 (cannot be combined with width/height).' },
        max_width: { type: 'number', description: 'Bound the saved image width (aspect preserved); cannot be combined with width/height/scale. Useful with return_image:true to bound inline image context cost.' },
        max_height: { type: 'number', description: 'Bound the saved image height (aspect preserved); cannot be combined with width/height/scale.' },
        return_image: { type: 'boolean', description: 'Default false = disk only: return path only, do not read back/attach/return image data (best for large files and long debugging runs). true = opt in to visual inspection: read the saved file back and attach an inline image block (pair with max_width/max_height to limit context cost).' },
        async: { type: 'boolean', description: 'Default true: encode/write on a worker thread so the game keeps rendering instead of stalling the main thread.' },
        reset_smoothing: { type: 'boolean', description: 'Default true: if the active Camera2D has position/rotation smoothing enabled, call reset_smoothing() before capture so a teleported camera is not lagged (reply camera_smoothing_reset:true). false skips it and returns camera_smoothing_hint.' },
        probes: { type: 'array', items: { type: 'object', additionalProperties: true }, description: 'Read RGBA8 pixels at up to 24 source-viewport points [{x,y},...] before crop/resize; returns probes:[{x,y,rgba:[r,g,b,a]}].' },
        compare_to: { type: 'string', description: 'Prior screenshot path (same size; absolute OS or user://) to diff against; returns comparison {changed_pixels, changed_ratio, mean_channel_delta, max_channel_delta}. With region, a full-viewport reference is cropped to the same rect automatically.' },
        pixel_tolerance: { type: 'number', description: 'Per-channel threshold 0-255 for compare_to/compare (default 0).' },
        count: { type: 'number', description: 'Multi-frame: number of screenshots (1-32). Requires save_path.' },
        interval_frames: { type: 'number', description: 'Multi-frame: frames to advance between captures (default 1).' },
        interval_ms: { type: 'number', description: 'Multi-frame: wall-clock milliseconds between captures (cannot combine with frame stepping).' },
        step_frames: { type: 'number', description: 'Multi-frame: advance this many game frames before the first capture and pause for deterministic stepping.' },
        delay_frames: { type: 'number', description: 'Multi-frame: wait this many frames before the first capture without pausing.' },
        layout: { type: 'string', enum: ['frames', 'sheet'], description: 'Multi-frame layout: frames (individual files, default) or sheet (contact sheet PNG).' },
        columns: { type: 'number', description: 'Sheet columns (1-8).' },
        compare: { type: 'boolean', description: 'Multi-frame: compare first and last frame and return comparison.' },
        project_path: { type: 'string', description: 'Godot project path to start when no game is running (default: session workspace if it holds project.godot; relative values resolve against it)' },
      },
      timeoutMs: 60000,
      runtime: true,
      async execute(args, exec) {
        const params = {}
        for (const key of ['save_path', 'format', 'quality', 'width', 'height', 'scale', 'max_width', 'max_height', 'region', 'return_image', 'async', 'reset_smoothing', 'probes', 'compare_to', 'pixel_tolerance', 'count', 'interval_frames', 'interval_ms', 'step_frames', 'delay_frames', 'frame_type', 'layout', 'columns', 'compare', 'timings']) {
          if (args[key] !== undefined && args[key] !== null) params[key] = args[key]
        }
        if (args.save_path !== undefined && args.save_path !== null) params.save_path = String(args.save_path)
        if (Array.isArray(params.probes)) params.probes = params.probes.slice(0, 24)
        const timeoutMs = Math.max(20000, inferCommandTimeout('capture_sequence', { frames: Array.from({ length: Number(args.count) || 1 }, (_, i) => (Number(args.step_frames) || 0) + i * (Number(args.interval_frames) || 1)) }), Number(args.count) > 1 ? 30000 : 0)
        const resp = await executeScreenshotCommand(rt, params, timeoutMs, exec.signal, exec)
        if (!resp || resp.error || resp.success === false) return resp || { error: 'screenshot failed' }
        if (params.return_image !== true) return resp
        if (typeof rt.saveImageAttachment === 'function') {
          const isJpg = resp.format === 'jpg' || params.format === 'jpg' || params.format === 'jpeg' || /\.jpe?g$/i.test(String(resp.path || ''))
          const mediaType = isJpg ? 'image/jpeg' : 'image/png'
          const name = isJpg ? 'screenshot.jpg' : 'screenshot.png'
          let attached = null
          if (typeof resp.path === 'string' && resp.path.length > 0) {
            attached = await rt.saveImageAttachment({
              path: typeof resp.resolved_path === 'string' && resp.resolved_path.length > 0 ? resp.resolved_path : resp.path,
              mediaType: mediaType,
              name: name,
            }, exec.signal)
          } else if (typeof resp.data === 'string' && resp.data.length > 0) {
            attached = await rt.saveImageAttachment({ base64: resp.data, mediaType: mediaType, name: name }, exec.signal)
          }
          if (attached && attached.ok && attached.image) resp.image = attached.image
          else if (attached && attached.error) resp.image_note = 'inline image unavailable: ' + attached.error + ' (use save_path and open the image, or read_image on it)'
        }
        return resp
      },
    }),

    defineTool({
      name: 'godot_run_sequence',
      description: "Run a scripted automation / regression sequence in the running game in ONE call. steps is an ordered array of step objects: {\"key\":\"Space\"} / {\"key_hold\":\"D\"} / {\"key_release\":\"D\"}; {\"action\":\"jump\",\"pressed\":true}; {\"wait_frames\":30} / {\"wait_physics_frames\":10} / {\"wait_ms\":500} / {\"wait_seconds\":0.5}; {\"wait_until\":\"<expr>\",\"timeout_frames\":120}; {\"eval\":\"return ...\",\"store\":\"name\"} (same wrapper/lenient rules as eval; stored vars usable by name in later assert/wait_until); {\"assert\":\"hp > 0\",\"base_path\":\"/root/Main\",\"message\":\"...\"} (GDScript expression on current_scene; missing methods/properties reported with available_methods/available_properties); {\"click\":\"/root/Main/Button\"} or {\"click\":{\"x\":100,\"y\":200}}; {\"capture\":true} / {\"capture_frames\":[10,30,60]} (saved under save_dir as <prefix>_s<step>_f<offset>.<ext>); {\"check_errors\":true} (passes only when no script/engine errors were captured); {\"command\":\"ui\",\"params\":{\"action\":\"click\",\"text\":\"Fire\"}} runs any other godot_command command inline (except batch/run_sequence). Reply: {success, steps, assertions, captures, vars, errors, perf_start, perf_end, elapsed_ms} plus assertion totals and check_errors verdict; step failures make success:false but continue unless stop_on_fail:true. save_dir is required for capture steps; attach:\"last\" attaches the last capture inline (\"none\" skips); timeout_ms defaults to estimated waits + 15s.",
      required: ['steps'],
      properties: {
        steps: { type: 'array', items: { type: 'object', additionalProperties: true }, description: 'Ordered test steps; see the tool description for every step kind and its keys.' },
        save_dir: { type: 'string', description: 'Directory for capture steps: absolute OS path or user:// path (created if missing). Required when steps contain capture or capture_frames.' },
        prefix: { type: 'string', description: 'File name prefix for captures (default "seq"); files are <prefix>_s<step>_f<offset>.<ext>.' },
        format: { type: 'string', enum: ['jpg', 'jpeg', 'png'], description: 'Capture format (default "jpg", quality 85 for speed).' },
        quality: { type: 'number', description: 'JPEG quality 1-100 for captures.' },
        width: { type: 'number', description: 'Resize captured images to this width.' },
        height: { type: 'number', description: 'Resize captured images to this height.' },
        scale: { type: 'number', description: 'Resize captures by this factor (e.g. 0.5).' },
        region: { type: 'object', additionalProperties: true, description: 'Crop captures to {x, y, width, height} in viewport pixels.' },
        stop_on_fail: { type: 'boolean', description: 'Default false: keep running remaining steps after a failed assertion/step so the whole report is collected. true aborts at the first failure.' },
        attach: { type: 'string', enum: ['last', 'none'], description: 'Default "last": attach the last successful capture as an inline image block (when the host supports attachments). "none" returns paths only.' },
        timeout_ms: { type: 'number', description: 'Override the automatic socket timeout (default: estimated from waits/frames + 15s).' },
        project_path: { type: 'string', description: 'Godot project path to start when no game is running (default: session workspace if it holds project.godot).' },
      },
      timeoutMs: 300000,
      runtime: true,
      async execute(args, exec) {
        const steps = Array.isArray(args.steps) ? args.steps : null
        if (!steps || steps.length === 0) {
          return { error: 'steps is required: a non-empty array of step objects' }
        }
        const params = { steps: steps }
        if (typeof args.save_dir === 'string' && args.save_dir.length > 0) params.save_dir = args.save_dir
        if (typeof args.prefix === 'string' && args.prefix.length > 0) params.prefix = args.prefix
        if (typeof args.format === 'string' && args.format.length > 0) params.format = args.format
        if (Number.isFinite(Number(args.quality)) && Number(args.quality) > 0) params.quality = Number(args.quality)
        if (Number.isFinite(Number(args.width)) && Number(args.width) > 0) params.width = Number(args.width)
        if (Number.isFinite(Number(args.height)) && Number(args.height) > 0) params.height = Number(args.height)
        if (Number.isFinite(Number(args.scale)) && Number(args.scale) > 0) params.scale = Number(args.scale)
        if (args.region && typeof args.region === 'object' && !Array.isArray(args.region)) params.region = args.region
        if (typeof args.stop_on_fail === 'boolean') params.stop_on_fail = args.stop_on_fail
        const timeoutMs = Math.max(
          inferCommandTimeout('run_sequence', params) + 5000,
          Number(args.timeout_ms) > 0 ? Number(args.timeout_ms) : 20000,
        )
        const mark = markDebugOutput(rt)
        const resp = await rt.runGameCommand('run_sequence', params, timeoutMs, exec.signal)
        if (isTransportTimeout(resp)) return timeoutForCommand(rt, 'run_sequence', timeoutMs)
        if (!resp || typeof resp !== 'object') return resp
        if (resp.error) return resp
        const scan = scanDebugErrors(readDebugSegment(rt, mark))
        const wantsErrorCheck = steps.some(function (s) { return s && typeof s === 'object' && s.check_errors === true })
        let success = resp.success !== false
        if (wantsErrorCheck) {
          const passed = scan.scriptErrors.length === 0 && scan.engineErrors.length === 0
          const check = {
            passed: passed,
            script_errors: scan.scriptErrors.length,
            engine_errors: scan.engineErrors.length,
            warnings: scan.warnings.length,
          }
          if (scan.scriptErrors.length > 0) check.script_error_samples = scan.scriptErrors.slice(0, 5)
          if (scan.engineErrors.length > 0) check.engine_error_samples = scan.engineErrors.slice(0, 5)
          resp.check_errors = check
          if (Array.isArray(resp.steps)) {
            for (const entry of resp.steps) {
              if (entry && entry.kind === 'check_errors') {
                entry.passed = passed
                entry.ok = passed
              }
            }
          }
          if (!passed) {
            success = false
            if (!resp.error) {
              resp.error = 'check_errors failed: ' + scan.scriptErrors.length + ' script error(s), '
                + scan.engineErrors.length + ' engine error(s) captured during the sequence'
            }
          }
        } else if (scan.scriptErrors.length > 0 || scan.engineErrors.length > 0) {
          resp.observed_errors = {
            script_errors: scan.scriptErrors.length,
            engine_errors: scan.engineErrors.length,
            samples: scan.scriptErrors.concat(scan.engineErrors).slice(0, 5),
          }
        }
        resp.success = success
        if (Array.isArray(resp.assertions)) {
          const total = resp.assertions.length
          let passedCount = 0
          for (const a of resp.assertions) {
            if (a && a.passed === true) passedCount++
          }
          resp.assertions_total = total
          resp.assertions_passed = passedCount
          resp.assertions_failed = total - passedCount
        }
        if (args.attach !== 'none' && typeof rt.saveImageAttachment === 'function' && Array.isArray(resp.captures) && resp.captures.length > 0) {
          let last = null
          for (let i = resp.captures.length - 1; i >= 0; i--) {
            const c = resp.captures[i]
            if (c && c.ok !== false && typeof c.path === 'string' && c.path.length > 0) { last = c; break }
          }
          if (last) {
            const isJpg = last.format === 'jpg' || /\.jpe?g$/i.test(last.path)
            const attached = await rt.saveImageAttachment({
              path: typeof last.resolved_path === 'string' && last.resolved_path.length > 0 ? last.resolved_path : last.path,
              mediaType: isJpg ? 'image/jpeg' : 'image/png',
              name: isJpg ? 'sequence-last.jpg' : 'sequence-last.png',
            }, exec.signal)
            if (attached && attached.ok && attached.image) {
              resp.image = attached.image
            } else if (attached && attached.error) {
              resp.image_note = 'inline image unavailable: ' + attached.error + ' (capture files are still on disk; open their paths)'
            }
          }
        }
        return resp
      },
    }),

    defineTool({
      name: 'godot_profile',
      description: "Collect per-frame performance statistics from the running game. action is required: \"start\" clears old samples and begins sampling (interval_frames default 1; max_samples default 18000; events:true records a command/signal/clip timeline; mark adds a named event with label); \"stop\" returns summary {frames, duration_ms, avg_fps, min_fps, max_fps, fps_1pct_low, fps_0p1pct_low, threshold_ms, slow_frames, frame_ms{avg,median,p95,p99,max}, cpu_process_ms{avg,max}, physics_ms{avg,max}, memory/objects/nodes/draw_calls/primitives/video_mem_bytes}, slowest_frames (top/top_slowest, threshold_ms default 33.333), events/event_count; save_path writes .json/.csv, include_series:true returns series, snapshot stores a named baseline, compare_to adds delta, \"status\"/\"reset\" inspect or clear; \"sample\" is one-shot sampling with duration_ms or frames and warmup_frames. Full keys: godot_command_spec({command:\"profile\"}).",
      required: ['action'],
      properties: {
        action: { type: 'string', enum: ['start', 'stop', 'status', 'reset', 'mark', 'sample'], description: 'start sampling, stop + report, status, reset, mark a timeline event, or sample (one-shot: start, wait duration_ms or frames, stop + report).' },
        label: { type: 'string', description: 'For action "mark": event label (max 96 chars).' },
        events: { type: 'boolean', description: 'For action "start": record command/signal/clip events on the timeline (default false).' },
        snapshot: { type: 'string', description: 'For action "stop": store this report as a named baseline for later compare_to (max 96 chars, last 8 kept).' },
        compare_to: { type: 'string', description: 'For action "stop": compare against a named baseline and return delta (same render mode required).' },
        threshold_ms: { type: 'number', description: 'For action "stop": slow-frame threshold in ms (default 33.333).' },
        top: { type: 'number', description: 'For action "stop": number of slowest frames to list (alias of top_slowest, default 10, max 100).' },
        save_path: { type: 'string', description: 'For action "stop": absolute OS path or user:// path to write the full report (.json with summary+slowest+events+samples, or .csv per-frame rows).' },
        output_format: { type: 'string', enum: ['json', 'csv'], description: 'Explicit save format (otherwise inferred from save_path extension; default json).' },
        include_series: { type: 'boolean', description: 'Include the full per-frame sample array in the stop reply (default false; still written to save_path).' },
        interval_frames: { type: 'number', description: 'For action "start": sample every N frames (default 1; 1 is required for accurate 1% lows).' },
        duration_ms: { type: 'number', description: 'For action "sample": wall-clock sampling duration in ms (default 1000, max 45000).' },
        frames: { type: 'number', description: 'For action "sample": sample this many frames instead of duration_ms.' },
        warmup_frames: { type: 'number', description: 'For action "sample": frames to wait before sampling starts (0..1200).' },
        max_samples: { type: 'number', description: 'For action "start": stop sampling automatically after this many samples (default 18000).' },
        top_slowest: { type: 'number', description: 'For action "stop": how many slowest frames to list (default 10, max 100).' },
        timeout_ms: { type: 'number', description: 'Socket timeout override (default 30000).' },
        project_path: { type: 'string', description: 'Godot project path to start when no game is running.' },
      },
      timeoutMs: 120000,
      runtime: true,
      async execute(args, exec) {
        const params = { action: args.action }
        if (typeof args.label === 'string' && args.label.length > 0) params.label = args.label
        if (typeof args.events === 'boolean') params.events = args.events
        if (typeof args.snapshot === 'string' && args.snapshot.length > 0) params.snapshot = args.snapshot
        if (typeof args.compare_to === 'string' && args.compare_to.length > 0) params.compare_to = args.compare_to
        if (Number.isFinite(Number(args.threshold_ms)) && Number(args.threshold_ms) > 0) params.threshold_ms = Number(args.threshold_ms)
        if (Number.isFinite(Number(args.top)) && Number(args.top) >= 0) params.top = Number(args.top)
        if (typeof args.save_path === 'string' && args.save_path.length > 0) params.save_path = args.save_path
        if (typeof args.output_format === 'string' && args.output_format.length > 0) params.output_format = args.output_format
        if (typeof args.include_series === 'boolean') params.include_series = args.include_series
        if (Number.isFinite(Number(args.interval_frames)) && Number(args.interval_frames) >= 1) params.interval_frames = Number(args.interval_frames)
        if (Number.isFinite(Number(args.duration_ms)) && Number(args.duration_ms) > 0) params.duration_ms = Number(args.duration_ms)
        if (Number.isFinite(Number(args.frames)) && Number(args.frames) > 0) params.frames = Number(args.frames)
        if (Number.isFinite(Number(args.warmup_frames)) && Number(args.warmup_frames) >= 0) params.warmup_frames = Number(args.warmup_frames)
        if (Number.isFinite(Number(args.max_samples)) && Number(args.max_samples) >= 1) params.max_samples = Number(args.max_samples)
        if (Number.isFinite(Number(args.top_slowest)) && Number(args.top_slowest) >= 0) params.top_slowest = Number(args.top_slowest)
        const extraMs = params.duration_ms ? params.duration_ms + 10000 : (params.frames ? params.frames * 60 + 10000 : 0)
        const timeoutMs = Math.max(Number(args.timeout_ms) > 0 ? Number(args.timeout_ms) : 30000, extraMs)
        const resp = params.action === 'sample'
          ? await executeProfileCommand(rt, params, timeoutMs, exec.signal)
          : await rt.runGameCommand('profile', params, timeoutMs, exec.signal)
        if (isTransportTimeout(resp)) return timeoutForCommand(rt, 'profile', timeoutMs)
        return resp
      },
    }),
  ]
}
