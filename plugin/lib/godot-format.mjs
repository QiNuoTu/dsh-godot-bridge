/**
 * godot-bridge — Godot 配置文件格式层
 * ===================================
 * 纯文本操作：读写 project.godot / export_presets.cfg 的段与键，把 JSON 值
 * 序列化成 Godot 语法，以及生成 Godot 4 的 InputEventKey 描述。
 *
 * 这层不认识 DSH 服务、不碰文件系统——只吃字符串、吐字符串，因此可以
 * 独立测试（不需要 ctx / 不需要 Godot 进程）。
 */

import { GODOT_KEYCODES } from './constants.mjs'

/** 取出一个 `[section]` 块（到下个 `[section]` 或 EOF 为止）。 */
export function getSection(content, section) {
  const re = new RegExp('\\[' + section.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\]([\\s\\S]*?)(?=\\n\\[|$)')
  const m = content.match(re)
  return m ? m[1] : null
}

/** 在段内设置 `key=value`；段不存在时创建。 */
export function setSectionKey(content, section, key, value) {
  const header = '[' + section + ']'
  const keyLine = key + '=' + value
  const idx = content.indexOf(header)
  if (idx === -1) return content.replace(/\s*$/, '') + '\n\n' + header + '\n\n' + keyLine + '\n'
  const sectionEndRel = content.indexOf('\n[', idx + header.length)
  const sectionEnd = sectionEndRel === -1 ? content.length : sectionEndRel
  const block = content.slice(idx, sectionEnd)
  const keyRe = new RegExp('^' + key.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\s*=.*$', 'm')
  let newBlock
  if (keyRe.test(block)) newBlock = block.replace(keyRe, keyLine)
  else newBlock = block.replace(/\s*$/, '') + '\n' + keyLine
  return content.slice(0, idx) + newBlock + content.slice(sectionEnd)
}

/** 删除段内的 `key=` 行。 */
export function removeSectionKey(content, section, key) {
  const header = '[' + section + ']'
  const idx = content.indexOf(header)
  if (idx === -1) return content
  const sectionEndRel = content.indexOf('\n[', idx + header.length)
  const sectionEnd = sectionEndRel === -1 ? content.length : sectionEndRel
  const block = content.slice(idx, sectionEnd)
  const keyRe = new RegExp('\\n?' + key.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\s*=.*', 'g')
  const newBlock = block.replace(keyRe, '')
  return content.slice(0, idx) + newBlock + content.slice(sectionEnd)
}

/** 把 JSON 值序列化成 Godot 的 project.godot 值语法。 */
export function serializeGodotValue(value, type) {
  if (type === 'string' || (type === undefined && typeof value === 'string')) {
    return '"' + String(value).replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"'
  }
  if (type === 'string_array' || (type === undefined && Array.isArray(value))) {
    return 'PackedStringArray(' + value.map(function (s) { return '"' + String(s).replace(/"/g, '\\"') + '"' }).join(', ') + ')'
  }
  if (type === 'bool' || (type === undefined && typeof value === 'boolean')) return value ? 'true' : 'false'
  if (type === 'vector2i') {
    const p = value && typeof value === 'object' ? value : {}
    return 'Vector2i(' + (p.x || 0) + ', ' + (p.y || 0) + ')'
  }
  return String(value)
}

/** 引擎版本字符串（"4.8.stable.steam.6b1d9928d"）→ features 用的 "4.8"。 */
export function engineFeatureVersion(text) {
  if (!text) return null
  const m = String(text).match(/(\d+)\.(\d+)/)
  return m ? m[1] + '.' + m[2] : null
}

/** 生成 `PackedStringArray("a", "b")` 文本。 */
export function packedStringArray(items) {
  return 'PackedStringArray(' + items.map(function (s) {
    return '"' + String(s).replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"'
  }).join(', ') + ')'
}

/**
 * 把 features 参数归一成**永不为空**的 `PackedStringArray(...)` 文本。
 *
 * 背景：`create_project` 曾经直接拼 `'config/features=' + features`。一旦模型
 * 传的是数组（`[]` 或 `["4.7"]`），JS 的隐式字符串化分别给出 `""` 和 `"4.7"`
 * ——前者写出 `config/features=`（空值），后者写出裸的 `4.7`。两种都不是合法
 * 的 Godot 值：Godot 解析 project.godot 时会整文件放弃（"File might be
 * corrupted"），于是项目设置全部丢失，连 autoload 都不存在了——单文件校验里
 * 那一串 `Identifier "Game" not declared` 就是这么来的。
 *
 * 因此这里宁可回退到默认，也绝不返回空串；版本默认值由调用方从真实引擎
 * 版本取（取不到就返回 null，让调用方整行省略，交给 Godot 自己补）。
 *
 * @param {*} raw                    模型传入的 features
 * @param {{version?: string|null, dotnet?: boolean}} opts
 * @returns {{ value: string|null, notes: string[] }}
 */
export function normalizeFeatures(raw, opts) {
  const options = opts || {}
  const dotnet = options.dotnet === true
  // 传进来的可能是完整版本串（4.8.stable.steam.6b1d9928d），features 里只放 major.minor。
  const version = options.version ? engineFeatureVersion(String(options.version)) : null
  const notes = []

  const fallbackItems = version ? [version] : []
  if (dotnet) fallbackItems.push('C#')
  const fallback = fallbackItems.length > 0 ? packedStringArray(fallbackItems) : null

  function useFallback(why) {
    if (why) notes.push(why)
    if (fallback === null) {
      notes.push('engine version unknown, so config/features is omitted instead of guessed; Godot adds it on first open.')
      return { value: null, notes: notes }
    }
    notes.push('config/features set to ' + fallback + '.')
    return { value: fallback, notes: notes }
  }

  // 1) 缺省
  if (raw === undefined || raw === null) return useFallback(null)
  if (typeof raw === 'string' && raw.trim() === '') {
    return useFallback('empty features string rejected (an empty value makes Godot abandon the whole file).')
  }

  let items = []
  let source = ''

  // 2) 数组：直接按元素取值
  if (Array.isArray(raw)) {
    items = raw.map(function (v) { return String(v).trim() }).filter(function (v) { return v.length > 0 })
    source = 'array'
  } else if (typeof raw === 'string') {
    const text = raw.trim()
    const packed = text.match(/^PackedStringArray\s*\(([\s\S]*)\)$/i)
    const inner = packed ? packed[1] : text
    const quoted = Array.from(inner.matchAll(/"((?:[^"\\]|\\.)*)"/g), function (m) { return m[1] })
    items = quoted.length > 0
      ? quoted
      : inner.split(',').map(function (s) { return s.trim().replace(/^["']|["']$/g, '') })
    source = packed ? 'raw' : 'text'
  } else {
    return useFallback('unsupported features value (' + Object.prototype.toString.call(raw) + '); reverted to default.')
  }

  items = items.map(function (s) { return String(s).trim() }).filter(function (s) { return s.length > 0 })
  if (items.length === 0) {
    return useFallback(source === 'array'
      ? 'empty features array rejected (it serialized to config/features=, which Godot cannot parse).'
      : 'features contained no usable value; reverted to default.')
  }

  const value = packedStringArray(items)
  if (source !== 'raw') notes.push('features normalized to ' + value + '.')
  return { value: value, notes: notes }
}

/**
 * 静态检查一份 project.godot 是否会被 Godot 拒绝解析。
 *
 * 只抓「一定会让 Godot 整文件放弃」的形态，不做完整 Variant 语法校验：
 *   - 段头畸形（`[foo` / `[]`）
 *   - `key=` 后面没有值（就是 create_project 那个 bug）
 *   - 单行字符串值引号未闭合
 *
 * 多行数组/字典的续行没有 `=`，直接跳过，因此不会误报。
 *
 * @param {string} content
 * @returns {Array<{line: number, reason: string, text: string}>}
 */
export function findProjectFileDefects(content) {
  const defects = []
  const lines = String(content === undefined || content === null ? '' : content).split(/\r?\n/)
  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i]
    const text = raw.trim()
    if (text === '' || text.charAt(0) === ';' || text.charAt(0) === '#') continue
    if (text.charAt(0) === '[') {
      if (!/^\[[^\[\]]+\]$/.test(text)) {
        defects.push({ line: i + 1, reason: 'malformed section header', text: text.slice(0, 120) })
      }
      continue
    }
    const eq = text.indexOf('=')
    if (eq <= 0) continue // 续行（多行数组 / 字典的成员）
    const key = text.slice(0, eq).trim()
    const value = text.slice(eq + 1).trim()
    if (value === '') {
      defects.push({
        line: i + 1,
        reason: '"' + key + '" has no value; Godot abandons the whole project file here ("File might be corrupted")',
        text: text.slice(0, 120),
      })
      continue
    }
    if (value.charAt(0) === '"' && !/^"(?:[^"\\]|\\.)*"$/.test(value)) {
      defects.push({ line: i + 1, reason: 'unterminated string value', text: text.slice(0, 120) })
    }
  }
  return defects
}

/** 键名 → Godot 4 physical_keycode（未知键返回 0）。 */
export function keyToGodotKeycode(key) {
  if (!key) return 0
  const upper = String(key).toUpperCase()
  if (GODOT_KEYCODES[upper]) return GODOT_KEYCODES[upper]
  if (upper.length === 1) return upper.charCodeAt(0)
  return 0
}

/** 生成一个 physical_keycode 已设置的 InputEventKey 对象字面量。 */
export function inputEventObject(keycode) {
  return 'Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,'
    + '"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,'
    + '"keycode":0,"physical_keycode":' + keycode + ',"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)'
}
