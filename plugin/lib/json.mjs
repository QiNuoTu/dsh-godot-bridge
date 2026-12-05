/**
 * godot-bridge — 值与 JSON 卫生层
 * ================================
 * 纯函数：路径归一化、每次 spawn 的所有权令牌、以及 DSH 工具层要求的
 * "lossless JSON" 防御性清洗。
 */

/**
 * 防御性 lossless-JSON 守卫。DSH 工具层会拒绝返回值中任意 `undefined`、
 * 非有限数字或 -0（"value is not lossless JSON"），且不会指出是哪个字段；
 * JSON.stringify 会静默丢弃 undefined，所以一个"看起来正常"的对象仍可能
 * 过不了框架的严格遍历。这个 walker 就地中和违规值，并打印确切路径，
 * 让协议漂移不再无声发生。
 */
export function sanitizeLossless(root) {
  const bad = []
  const seen = new Set()
  function walk(o, path) {
    if (o === null || typeof o !== 'object') return
    if (seen.has(o)) return
    seen.add(o)
    for (const k of Object.keys(o)) {
      const v = o[k]
      const p = path + k
      if (v === undefined) { bad.push(p + ' = undefined'); delete o[k] }
      else if (typeof v === 'number') {
        if (!Number.isFinite(v) || Object.is(v, -0)) { bad.push(p + ' = ' + v); o[k] = null }
      } else if (typeof v === 'object' && v !== null) walk(v, p + '.')
    }
  }
  walk(root, '')
  if (bad.length > 0) {
    try { console.error('[godot-bridge] sanitized non-lossless return fields: ' + bad.join(' | ')) } catch (e) {}
  }
  return root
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
