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
