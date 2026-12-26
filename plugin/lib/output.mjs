// 输出整形、批量过滤、数组分页与体积截断（移植自 codex-godot-bridge output.mjs）。
import { randomUUID } from 'node:crypto'
import { select, fields } from './fields.mjs'

const choice = (...values) => ({ type: 'string', enum: values })
const int = (minimum, maximum) => ({ type: 'integer', minimum, maximum })

export const outputFields = path => ({
  detail: { ...choice('compact', 'summary', 'verbose'), description: 'Compact (default) shows recurring key guidance once. Summary shortens output. Verbose keeps all hints.' },
  results: { ...choice('all', 'failures', 'changes', 'essential'), description: 'Batch rows. Always retain failures and warnings. changes skips identical reads within this batch.' },
  keep_indices: { type: 'array', items: int(0, 63), maxItems: 64, uniqueItems: true, description: 'Zero-based extra rows to retain in filtered batches.' },
  page: { type: 'object', additionalProperties: false,
    properties: { path, cursor: { type: 'string', minLength: 1, maxLength: 64 }, offset: int(0, 100000000), limit: int(1, 500) },
    description: 'Select an array using path (e.g. result.units). Next request sends only page:{cursor,offset,limit}, never replays a command.' },
})

function tapHint(row) {
  return typeof row.note === 'string' && /^key (is a one-frame tap|is a one-frame tap:)/.test(row.note)
}

export function diagnostic(row) {
  if (!row || typeof row !== 'object') return false
  return !!(row.error || row.runtime_error || row.runtime_errors?.length ||
    row.warning || row.warnings?.length || row.ignored?.length || row.unknown_keys?.length || row.hint ||
    row.success === false || row.valid === false || row.timed_out || row.truncated || row.interrupted ||
    row.partial || row.released === false || row.events_dropped ||
    row.diagnostics?.counts?.leaks || row.diagnostics?.counts?.errors || row.diagnostics?.counts?.warnings ||
    row.check_errors?.passed === false || (row.note && !tapHint(row)))
}

export function failed(r) {
  return !!(r && (r.error || r.runtime_error || r.runtime_errors?.length || r.success === false || r.valid === false || r.check_errors?.passed === false))
}

const acknowledgements = new Set(['key_press', 'click', 'mouse_move', 'mouse_button', 'input_action', 'wait', 'type_text', 'input_sequence'])
const MAX_PAGE_BYTES = 4 * 1024 * 1024

export function validateOutput(a) {
  if (a.page?.cursor) {
    if (a.page.path || Object.keys(a).some(k => !['page', 'max_chars', 'detail'].includes(k))) {
      throw new Error('Read a cursor with page only. Never repeat the original command.')
    }
    return
  }
  if (a.page) {
    if (!a.page.path || !a.command || ['batch', 'screenshot', 'test'].includes(a.command)) {
      throw new Error('page.path selects an array from one command response')
    }
    fields(a.page.path)
  }
  if (a.results || a.keep_indices) {
    const list = a.commands ?? (a.command === 'batch' && a.params?.commands)
    if (!Array.isArray(list)) throw new Error('results and keep_indices are batch options')
    if (a.keep_indices?.some(i => i >= list.length)) throw new Error('keep_indices outside batch')
  }
}

// One instance per plugin runtime. Keep serialized data only, with fixed bounds
// even when a caller never asks for the rest of the array.
export class Output {
  hints = new Set()
  pages = new Map()

  expire(now = Date.now()) {
    for (const [key, p] of this.pages) if (now >= p.expires) this.pages.delete(key)
  }

  read({ cursor, offset = 0, limit = 50 }) {
    this.expire()
    const snapshot = this.pages.get(cursor)
    if (!snapshot) throw new Error('Unknown or expired page cursor. Cursors are local to one connection for 5 minutes.')
    const rows = JSON.parse(snapshot.json)
    const end = Math.min(offset + limit, rows.length)
    return { success: true, items: rows.slice(offset, end),
      page: { cursor, path: snapshot.path, offset, limit, total: rows.length, ...(end < rows.length && { next_offset: end }) } }
  }

  page(value, p) {
    const array = select(value, p.path)
    if (!Array.isArray(array)) throw new Error('page.path must select an array')
    const json = JSON.stringify(array)
    if (Buffer.byteLength(json) > MAX_PAGE_BYTES) throw new Error('Array too large to cache (4 MiB). Narrow the source query.')
    this.expire()
    if (this.pages.size >= 4) this.pages.delete(this.pages.keys().next().value)
    const cursor = randomUUID()
    this.pages.set(cursor, { json, path: p.path, expires: Date.now() + 300000 })
    const result = this.read({ ...p, cursor })
    for (const k of ['id', 'warnings', 'warning', 'note', 'hint', 'unknown_keys', 'accepted_keys', 'ignored', 'truncated', 'diagnostics', 'node_path', 'property', 'signal_name', 'token', 'paused', 'frozen', 'command']) {
      if (value[k] !== undefined) result[k] = value[k]
    }
    return result
  }

  shape(value, args) {
    if (args.page?.cursor) return value
    const detail = args.detail ?? 'compact'
    const shorten = row => {
      if (!row || typeof row !== 'object') return
      if (diagnostic(row)) return
      if (tapHint(row)) {
        if (detail === 'summary' || (detail === 'compact' && this.hints.has(row.note))) delete row.note
        else if (this.hints.size < 32) this.hints.add(row.note)
      }
      if (detail === 'summary') delete row.id
    }
    shorten(value)
    const list = args.commands ?? (args.command === 'batch' && args.params?.commands)
    if (list && Array.isArray(value.results)) {
      const filter = args.results ?? (detail === 'summary' ? 'essential' : 'all')
      const seen = new Map()
      const total = value.results.length
      value.results = value.results.flatMap((row, index) => {
        const command = row.command ?? list[index]?.command
        const keep = filter === 'all' || diagnostic(row) || args.keep_indices?.includes(index)
        let same = false
        if (filter === 'changes' && /^get_/.test(command) && !diagnostic(row)) {
          const key = JSON.stringify(list[index])
          const { id, ...rest } = row
          const state = JSON.stringify(rest)
          same = seen.get(key) === state
          seen.set(key, state)
        }
        const receipt = acknowledgements.has(command) && row.requested_frames == null && row.released == null &&
          row.paused == null && row.frozen == null
        if (!keep && (filter === 'failures' || same || (filter === 'essential' && receipt))) return []
        shorten(row)
        if (filter !== 'all') row.index = index
        return [row]
      })
      if (filter !== 'all') Object.assign(value, { total, omitted: total - value.results.length })
    }
    if (value.success !== false && !value.error) {
      let page = args.page
      if (!page && detail === 'summary' && !diagnostic(value)) {
        const key = ['result', 'value'].find(k => Array.isArray(value[k]) && value[k].length > 16)
        if (key) page = { path: key, limit: 8 }
      }
      if (page) {
        try { return this.page(value, page) }
        catch (error) {
          if (args.page) return { ...value, success: false, error: error.message + ' Command already executed. Do not repeat mutations.' }
        }
      }
    }
    return value
  }
}

export function truncate(value, text, budget, isError) {
  const out = { success: !isError, truncated: true, total_chars: text.length,
    hint: value.page ? 'Use this page.cursor with a smaller limit or larger max_chars.' :
      'Narrow the query or raise max_chars. For arrays use page.path. Do not repeat mutations.' }
  const fits = () => JSON.stringify(out).length <= budget
  const add = (k, v) => {
    if (v === undefined) return
    out[k] = v
    if (!fits()) delete out[k]
  }
  for (const k of ['failed_indices', 'healthy', 'timed_out', 'interrupted', 'released', 'partial', 'paused', 'frozen', 'exit_code', 'new_errors', 'new_leaks', 'total', 'omitted', 'report_path', 'failed_step']) add(k, value[k])
  if (value.page) add('page', { cursor: value.page.cursor, offset: value.page.offset, total: value.page.total })
  const alerts = [value, ...(Array.isArray(value.results) ? value.results : [])].flatMap((row, i) => {
    if (!row || !diagnostic(row)) return []
    const msg = row.error || row.runtime_error || (row.runtime_errors?.length && row.runtime_errors) || row.warning ||
      (row.warnings?.length && row.warnings) || row.hint || (row.unknown_keys?.length && row.unknown_keys) ||
      (row.ignored?.length && row.ignored) || row.note ||
      (row.interrupted && 'Interrupted') || (row.released === false && 'Input not released') || (row.partial && 'Partial result') ||
      (row.events_dropped && 'Dropped events: ' + row.events_dropped) || row.diagnostics?.counts
    if (!msg) return []
    return [{ ...(i && { index: row.index ?? i - 1 }), message: (typeof msg === 'string' ? msg : JSON.stringify(msg)).slice(0, 180) }]
  })
  if (value.error) add('error', String(value.error).slice(0, 240))
  if (alerts.length) {
    add('alert_count', alerts.length)
    out.alerts = []
    for (const alert of alerts) {
      out.alerts.push(alert)
      if (!fits()) { out.alerts.pop(); break }
    }
    if (!out.alerts.length) delete out.alerts
  }
  add('preview', text.slice(0, Math.min(4096, budget >> 2)))
  return out
}
