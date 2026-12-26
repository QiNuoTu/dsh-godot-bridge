/**
 * godot-bridge — 运行日志诊断摘要
 * ==============================
 * 把 Godot 的 stdout/stderr 文本按「SCRIPT ERROR / ERROR / WARNING / 泄漏」归类，
 * 相同消息合并计数并带文件行号与调用栈，供 godot_get_debug_output(format:"summary")
 * 回给模型：不用把整段原始日志塞进上下文，也能看到有几个独立问题、分别出现多少次。
 *
 * 纯函数、零依赖。解析规则来自 Godot 4.x 实际输出（与 exit-report.mjs 一致）：
 *   - `SCRIPT ERROR: ...` / `USER ERROR:` / `ERROR:` / `FATAL:` / `WARNING:` / `USER WARNING:`
 *   - 紧随其后的缩进 `at: ...` / GDScript backtrace 行（最多取 stack_depth 层）
 *   - 退出时泄漏摘要与 verbose 明细（Leaked instance / Resource still in use / ObjectDB ...）
 */

const ANSI = /\u001b\[[0-9;]*[A-Za-z]/g
const leakage = /(?:objectdb instances (?:were )?leaked|resources? still in use(?: at exit|:)|(?:leaked|leaking|unfreed) .*(?:RID|instance|object|resource)|RID(?:s| allocations?)? .*leak|memory leak|orphan StringName)/i
const severityPrefix = /^(SCRIPT ERROR|USER ERROR|ERROR|FATAL(?: ERROR)?|USER WARNING|WARNING|\[ERROR\]|\[WARNING\])(?::|\s)\s*/i
const location = /((?:res|user|gdscript):\/\/[^()\n]+?|(?:[a-z]:[\\/])?[^()\n]*?\.(?:gd|cs|cpp|h|tscn|tres)):(\d+)(?=\)|\s|$)/i
const COUNT_KEYS = ['errors', 'warnings', 'script_errors', 'runtime_errors', 'leaks', 'info']

function stripAnsi(text) {
  return String(text || '').replace(ANSI, '')
}

function cap(value, max) {
  const text = String(value ?? '')
  return text.length > max ? text.slice(0, max) + '…' : text
}

class Bucket {
  constructor() {
    this.totals = Object.fromEntries(COUNT_KEYS.map((key) => [key, 0]))
    this.entries = new Map()
    this.tail = []
    this.dropped = 0
  }

  snapshot() {
    const copy = new Bucket()
    copy.totals = { ...this.totals }
    copy.entries = new Map([...this.entries].map(([key, value]) => [key, { ...value }]))
    copy.tail = [...this.tail]
    copy.dropped = this.dropped
    return copy
  }

  record(event) {
    if (event.kind === 'info') {
      this.totals.info++
      if (this.tail.length === 4) this.tail.shift()
      this.tail.push(event.message)
      return
    }
    this.totals[event.severity === 'error' ? 'errors' : 'warnings']++
    if (event.kind === 'script') this.totals.script_errors++
    if (event.kind === 'runtime') this.totals.runtime_errors++
    if (event.kind === 'leak') this.totals.leaks++
    const key = [event.kind, event.severity, event.message, event.file, event.line].join('\0')
    const existing = this.entries.get(key)
    if (existing) {
      existing.count++
      return
    }
    if (this.entries.size >= 256) {
      this.dropped++
      if (event.severity !== 'error') return
      const earlier = [...this.entries].find(([, row]) => row.severity !== 'error')
      if (!earlier) return
      this.entries.delete(earlier[0])
    }
    this.entries.set(key, { ...event, count: 1 })
  }

  report(options = {}) {
    const { severity = 'all', limit = 8, stack_depth = 3, offset = 0 } = options
    const rows = [...this.entries.values()].filter((row) => severity === 'all' || row.kind === severity || row.severity === severity)
    rows.sort((a, b) => Number(a.severity !== 'error') - Number(b.severity !== 'error') || b.count - a.count)
    const issues = rows.slice(offset, offset + limit).map(({ stack, ...row }) => {
      if (stack_depth && Array.isArray(stack) && stack.length > 0) return { ...row, stack: stack.slice(0, stack_depth) }
      return row
    })
    return {
      counts: { ...this.totals },
      issues,
      ...((severity === 'all' || severity === 'info') && this.tail.length > 0 ? { output_tail: this.tail.slice(-limit) } : {}),
      ...(rows.length > issues.length ? { omitted_groups: rows.length - issues.length } : {}),
      ...(offset > 0 || rows.length > limit ? { offset, total_groups: rows.length } : {}),
      ...(limit > 0 && rows.length > offset + limit ? { next_offset: offset + limit } : {}),
      ...(this.dropped > 0 ? { dropped_details: this.dropped } : {}),
    }
  }
}

export class Diagnostics {
  constructor() {
    this.all = new Bucket()
    this.unread = new Bucket()
    this.streams = { out: { tail: '', event: null, consumed: false }, err: { tail: '', event: null, consumed: false } }
  }

  append(stream, chunk) {
    const state = this.streams[stream] || this.streams.err
    const parts = (state.tail + String(chunk || '')).split('\n')
    state.tail = parts.pop()
    for (const line of parts) this.line(state, line)
    if (state.tail.length > 65536) {
      this.line(state, state.tail.slice(0, 65536))
      state.tail = ''
    }
  }

  commit(state) {
    if (!state.event) return
    this.all.record(state.event)
    if (!state.consumed) this.unread.record(state.event)
    state.event = null
    state.consumed = false
  }

  line(state, input) {
    const raw = stripAnsi(input).trimEnd()
    const line = raw.trimStart()
    if (!line) return
    const match = severityPrefix.exec(line)
    const continuation = /^\s/.test(raw) || /^(?:at:|at |Backtrace|GDScript backtrace|\[\d+\])/.test(line)
    if (!match && state.event && continuation) {
      if (/backtrace.*:/i.test(line)) return
      const site = location.exec(line.slice(0, 1600))
      const event = state.event
      if (site && (!event.file || (site[1].startsWith('res://') && !event.file.startsWith('res://')))) {
        event.file = cap(site[1].split('(').at(-1).trim(), 300)
        event.line = Number(site[2])
      }
      if (event.stack.length < 12) event.stack.push(cap(line, 280))
      return
    }
    this.commit(state)
    const leak = leakage.test(line.slice(0, 1600)) && (!!match || /^(?:ObjectDB|Leaked |Resource still|Orphan StringName|\d+ resources? still|RID )/i.test(line))
    if (!match && !leak && !/^handle_crash:|^CrashHandler|^Program crashed/i.test(line)) {
      const entry = { kind: 'info', message: cap(line, 240) }
      this.unread.record(entry)
      this.all.record(entry)
      return
    }
    const warning = match ? /warning/i.test(match[1]) : leak
    const kind = leak ? 'leak' : warning ? 'warning' : /^script error/i.test(line) ? 'script' : 'runtime'
    const event = { kind, severity: warning ? 'warning' : 'error', message: cap(line.slice(match ? match[0].length : 0), 480), stack: [] }
    const site = location.exec(line.slice(0, 1600))
    if (site) {
      event.file = cap(site[1], 300)
      event.line = Number(site[2])
    }
    state.event = event
  }

  flush(final = false) {
    for (const state of Object.values(this.streams)) {
      if (final && state.tail) {
        this.line(state, state.tail)
        state.tail = ''
      }
      this.commit(state)
    }
  }

  report(options = {}) {
    const incremental = options.scope === 'incremental'
    const bucket = incremental ? this.unread : this.all
    const pending = Object.values(this.streams).filter((state) => state.event && (!incremental || !state.consumed))
    const view = pending.length > 0 ? bucket.snapshot() : bucket
    for (const state of pending) {
      view.record(state.event)
      if (incremental && options.consume) state.consumed = true
    }
    const result = view.report(options)
    if (incremental && options.consume) this.unread = new Bucket()
    return result
  }
}

/**
 * 一次性解析 stdout+stderr 文本并返回报告。
 * @param {string} out
 * @param {string} err
 * @param {object} options {severity, limit, stack_depth, offset, scope}
 * @returns {{counts: object, issues: Array, healthy: boolean}}
 */
export function summarizeOutput(out, err, options = {}) {
  const collector = new Diagnostics()
  collector.append('out', out || '')
  collector.append('err', err || '')
  collector.flush(true)
  const report = collector.report(options)
  const counts = report.counts || {}
  const healthy = !counts.errors && !counts.leaks
  return { ...report, healthy }
}
