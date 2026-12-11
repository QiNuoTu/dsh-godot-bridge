/**
 * godot-bridge — 值与 JSON 卫生层
 * ================================
 * 纯函数：路径归一化、每次 spawn 的所有权令牌、以及 DSH 工具层要求的
 * "lossless JSON" 规范化。
 *
 * 为什么需要一个**规范化**而不只是"清洗"：
 *
 * DSH 的工具层（以及 run_code 这类宿主执行器）在把结果/程序完成值交给框架时，
 * 会逐属性遍历并要求"lossless JSON"——任何 `undefined`、非有限数字、`-0`、
 * 或根本不是 JSON 的值（Map / Set / Date / 函数 / 循环引用 / 类实例）都会被
 * 直接拒绝，报成 `code run failed (invalid-output): program completion must be
 * lossless JSON` / "value is not lossless JSON"。`JSON.stringify` 会静默丢掉
 * undefined、把 NaN 写成 null，所以"看起来正常"的对象照样可能过不了这道遍历。
 *
 * 于是这里做两件事，缺一不可：
 *   1. **转换成真正合法的 JSON 值**（不只是"发现并删除"），并且每次转换都记下
 *      路径与原因；
 *   2. **把改动回报给调用方**：工具结果里带上 `json_formatted`，说明"你的返回值
 *      已经被自动格式化成 lossless JSON，改了什么"。这样模型下一次就能自己写对，
 *      而不是反复撞同一个 invalid-output。
 */

/**
 * 内部实现里偶发的 camelCase 字段 → 对外统一的 snake_case。
 *
 * 约定：所有工具结果一律 snake_case（`exit_code` / `project_path` / `debugger_trace`）。
 * 但 runtime 的看门狗、进程 handle 等内部对象天然是 JS 风格（`exitCode`、
 * `debuggerTrace`），它们曾经直接漏进回执——调用方按 `exitCode` 读，实际字段是
 * `exit_code`，拿到 undefined 只能猜。与其逐个调用点记得改，不如在出口一次性
 * 归一，并把它当成一次可回报的改动。
 */
export const FIELD_ALIASES = {
  exitCode: 'exit_code',
  debuggerTrace: 'debugger_trace',
  quitWritten: 'quit_written',
  projectPath: 'project_path',
  scriptPath: 'script_path',
  godotPath: 'godot_path',
  errorCount: 'error_count',
  spawnError: 'spawn_error',
}

function typeName(value) {
  if (value === null) return 'null'
  const tag = Object.prototype.toString.call(value).slice(8, -1)
  return tag
}

/**
 * 把一个任意 JS 值转换成**保证** lossless 的 JSON 值，同时记录每一次修正。
 *
 * 语义对齐 JSON.stringify 在"能表达"时的行为，只在它表达不了的地方做显式决定：
 *   - `undefined` / 函数 / symbol：对象里丢弃该键，数组里写 null（同 stringify）
 *   - `NaN` / `Infinity` → null（同 stringify）
 *   - `-0` → 0（框架把它当非法值，而语义上它就是 0）
 *   - `BigInt` → 十进制字符串（stringify 会直接抛错）
 *   - Date → ISO 字符串；Map → 对象；Set → 数组；Error → { name, message }
 *   - Buffer / TypedArray → base64 / 数组
 *   - 循环引用 → "[circular]"
 *   - 类实例 → 只保留自有可枚举字段（附 `__class` 说明来源）
 *
 * @param {*} input
 * @returns {{ value: *, changes: string[] }} changes 形如 `exitCode → exit_code`
 */
export function toLosslessJSON(input) {
  const changes = []
  const active = new Set()

  function note(path, detail) {
    changes.push((path === '' ? '<result>' : path) + ' = ' + detail)
  }

  /** 容器内部使用：undefined 在容器里没有合法表示，统一写 null。 */
  function convertIn(value, path) {
    const c = convert(value, path)
    return c === undefined ? null : c
  }

  function convert(value, path) {
    if (value === null) return null
    const type = typeof value
    if (type === 'string' || type === 'boolean') return value
    if (type === 'number') {
      if (!Number.isFinite(value)) { note(path, String(value) + ' → null'); return null }
      if (Object.is(value, -0)) { note(path, '-0 → 0'); return 0 }
      return value
    }
    if (type === 'undefined') { note(path, 'undefined → dropped'); return undefined }
    if (type === 'bigint') { note(path, 'bigint → decimal string'); return value.toString() }
    if (type === 'function') { note(path, 'function → dropped'); return undefined }
    if (type === 'symbol') { note(path, 'symbol → dropped'); return undefined }
    if (type !== 'object') { note(path, type + ' → null'); return null }

    if (active.has(value)) { note(path, 'circular reference → "[circular]"'); return '[circular]' }
    active.add(value)
    try {
      if (value instanceof Date) {
        const ms = value.getTime()
        if (!Number.isFinite(ms)) { note(path, 'invalid Date → null'); return null }
        note(path, 'Date → ISO string')
        return value.toISOString()
      }
      if (value instanceof Map) {
        note(path, 'Map → object')
        const out = {}
        for (const [k, v] of value) out[String(k)] = convertIn(v, path + '.' + String(k))
        return out
      }
      if (value instanceof Set) {
        note(path, 'Set → array')
        return Array.from(value, function (v, i) { return convertIn(v, path + '[' + i + ']') })
      }
      if (value instanceof Error) {
        note(path, 'Error → { name, message }')
        return { name: String(value.name || 'Error'), message: String(value.message || '') }
      }
      if (typeof Buffer !== 'undefined' && Buffer.isBuffer(value)) {
        note(path, 'Buffer → base64 string')
        return value.toString('base64')
      }
      if (ArrayBuffer.isView(value)) {
        note(path, typeName(value) + ' → number[]')
        return Array.from(value, function (v, i) { return convertIn(v, path + '[' + i + ']') })
      }
      if (value instanceof ArrayBuffer) {
        note(path, 'ArrayBuffer → number[]')
        return Array.from(new Uint8Array(value), function (v, i) { return convertIn(v, path + '[' + i + ']') })
      }
      if (Array.isArray(value)) {
        return value.map(function (v, i) { return convertIn(v, path + '[' + i + ']') })
      }

      const proto = Object.getPrototypeOf(value)
      const isPlain = proto === Object.prototype || proto === null
      const out = {}
      for (const key of Object.keys(value)) {
        const target = Object.prototype.hasOwnProperty.call(FIELD_ALIASES, key)
          && !Object.prototype.hasOwnProperty.call(value, FIELD_ALIASES[key])
          ? FIELD_ALIASES[key]
          : key
        if (target !== key) changes.push((path === '' ? '' : path + '.') + key + ' → ' + target)
        const c = convert(value[key], path === '' ? key : path + '.' + key)
        if (c === undefined) continue
        out[target] = c
      }
      if (!isPlain) {
        const cls = (value.constructor && value.constructor.name) || typeName(value)
        out.__class = String(cls)
        note(path, typeName(value) + ' instance → plain object (fields only)')
      }
      return out
    } finally {
      active.delete(value)
    }
  }

  const value = convert(input, '')
  if (value === undefined) return { value: null, changes: changes }
  return { value: value, changes: changes }
}

/**
 * 兼容入口：把结果就地规范成 lossless，并打印被修正的字段路径。
 * 返回规范化后的值（调用方应使用返回值，而不是原对象）。
 */
export function sanitizeLossless(root) {
  const normalized = toLosslessJSON(root)
  if (normalized.changes.length > 0) {
    try {
      console.error('[godot-bridge] normalized non-lossless return fields: ' + normalized.changes.join(' | '))
    } catch (e) {}
  }
  return normalized.value
}

/** 一次回报最多列几条改动——再多就只是噪音。 */
const MAX_REPORTED_CHANGES = 10

/**
 * 规范化工具结果，并在真的改动过时补一份自我说明。
 *
 * 这份说明是给**模型**看的，不是给用户看的：`json_formatted.note` 明确说"这不是
 * 错误，你的结果已经被自动改成合法 JSON"，并列出改了什么，模型下一轮就能照着
 * 写对（不要返回 undefined / NaN / -0 / Map / Set / Date / 循环引用），而不是反复
 * 撞宿主的 `invalid-output: program completion must be lossless JSON`。
 *
 * 没有任何改动时不加字段——干净的返回保持原样，不制造每轮都出现的空报告。
 *
 * @param {*} value 工具 execute 的返回值
 * @returns {*} 规范化后的返回值
 */
export function normalizeResult(value) {
  const normalized = toLosslessJSON(value)
  const out = normalized.value
  if (normalized.changes.length === 0) return out
  if (out === null || typeof out !== 'object' || Array.isArray(out)) return out
  out.json_formatted = {
    changed: normalized.changes.length,
    changes: normalized.changes.slice(0, MAX_REPORTED_CHANGES),
    note: 'Your result was not lossless JSON, so it was normalized before returning - this is not an error, '
      + 'the values above are already the fixed ones. DSH rejects undefined, NaN, Infinity, -0, Map, Set, Date, '
      + 'class instances and circular references with "invalid-output: program completion must be lossless JSON". '
      + 'Return plain data next time: strings, finite numbers, booleans, null, arrays and plain objects. '
      + 'Results are snake_case (exit_code, project_path, ...).',
  }
  return out
}

/** 把 Windows 反斜杠与尾部斜杠统一成正斜杠形式，便于跨平台比较路径。 */
export function normalizeAbs(p) {
  if (!p) return ''
  return String(p).replace(/\\/g, '/').replace(/\/+$/, '')
}

/**
 * 每次 spawn 生成的所有权令牌：让插件能分辨自己启动的实例与用户/编辑器
 * 启动的实例（后者的 autoload 上报空字符串）。
 */
export function newToken() {
  return 'dsb' + Date.now().toString(36) + Math.random().toString(36).slice(2, 10)
}
