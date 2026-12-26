/**
 * 从 mcp_interaction_server.gd 与 plugin/server/*.gd 生成两样东西，事实来源只有一个：
 *
 *   1. `.agents/skills/godot-command-api/references/parameters.md`
 *      —— 按 action 分组的参数索引 + 枚举值清单
 *   2. `plugin/server/base.gd` 里 `# BEGIN/END GENERATED ACTIONS`
 *      之间的 `ACTION_SETS` 常量
 *      —— 未知 action 报错时直接列出合法值
 *
 * 以前这两处各自失守：文档只有参数键（没有动作值），报错只有动作名（没有文档）。
 * 把两者接到同一份提取结果上，就不会再出现「照文档查还是查不到」。
 *
 * 用法：npm run docs:params
 */

import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { readServerSource } from './lib/server-source.mjs'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const chainSrc = readServerSource()
const GD = chainSrc.entry
const BASE_GD = chainSrc.base
const OUT = path.join(ROOT, '.agents', 'skills', 'godot-command-api', 'references', 'parameters.md')

const src = chainSrc.text
const baseSrc = fs.readFileSync(BASE_GD, 'utf8')
const lines = src.split('\n')

const indentOf = (l) => l.match(/^\t*/)[0].length
const isBlank = (l) => l.trim() === ''

// ---------------------------------------------------------------- dispatch
const startIdx = lines.findIndex((l) => l.includes('match command:'))
if (startIdx < 0) throw new Error('未找到 dispatch 的 `match command:`')
let endIdx = lines.length
for (let i = startIdx + 1; i < lines.length; i++) {
  if (/^\t\S/.test(lines[i]) || /^\S/.test(lines[i])) { endIdx = i; break }
}
const dispatch = lines.slice(startIdx + 1, endIdx)

const routes = []
for (let i = 0; i < dispatch.length; i++) {
  const m = dispatch[i].match(/^\t\t"([a-z_0-9]+)":\s*$/)
  if (!m) continue
  for (let j = i + 1; j < Math.min(i + 4, dispatch.length); j++) {
    // 处理函数可以不带 params（例如 _cmd_screenshot()、_cmd_get_performance()），
    // 早先只认 `(params)` 会把这类命令整条漏掉——查询工具于是告诉模型
    // "没有这个命令"，比不查更糟。
    const c = dispatch[j].match(/(?:await\s+)?([A-Za-z_]\w*)\(/)
    if (c) { routes.push({ command: m[1], fn: c[1] }); break }
    if (/^\t\t\S/.test(dispatch[j])) break
  }
}

function bodyOf(fn) {
  const s = lines.findIndex((l) => l.startsWith('func ' + fn + '('))
  if (s < 0) return null
  let e = lines.length
  for (let i = s + 1; i < lines.length; i++) if (lines[i].startsWith('func ')) { e = i; break }
  return lines.slice(s, e)
}

const KEY_RE = /params\.(?:get|has)\(\s*"([a-z_0-9]+)"|params\[\s*"([a-z_0-9]+)"\s*\]/g
function keysIn(block) {
  const out = []
  const text = block.join('\n')
  const re = new RegExp(KEY_RE.source, 'g')
  let m
  while ((m = re.exec(text)) !== null) {
    const k = m[1] || m[2]
    if (k && !out.includes(k)) out.push(k)
  }
  return out
}

// 按 action 切分：match 块 + if action == 链
function splitActions(body) {
  const result = []
  const mi = body.findIndex((l) => /^\t+match\s+action\s*:/.test(l))
  if (mi >= 0) {
    const base = indentOf(body[mi])
    let cur = null
    for (let i = mi + 1; i < body.length; i++) {
      const l = body[i]
      if (isBlank(l)) { if (cur) cur.push(l); continue }
      const ind = indentOf(l)
      if (ind <= base) break
      // 支持多个标签共用同一分支：`"register", "update":`。
      const m = l.match(/^\t+((?:"[a-z_0-9]+"\s*,\s*)*"[a-z_0-9]+")\s*:/)
      if (m && ind === base + 1) {
        const names = [...m[1].matchAll(/"([a-z_0-9]+)"/g)].map((x) => x[1])
        const block = [l]
        cur = block
        for (const name of names) result.push({ name, block })
        continue
      }
      if (cur) cur.push(l)
    }
  }
  for (let i = 0; i < body.length; i++) {
    const m = body[i].match(/^\t+(?:if|elif)\s+action\s*==\s*"([a-z_0-9]+)"/)
    if (m && !result.some((r) => r.name === m[1])) {
      const base = indentOf(body[i])
      const block = [body[i]]
      for (let j = i + 1; j < body.length; j++) {
        if (isBlank(body[j])) { block.push(body[j]); continue }
        if (indentOf(body[j]) <= base) break
        block.push(body[j])
      }
      result.push({ name: m[1], block })
    }
  }
  return result.map((r) => ({ name: r.name, keys: keysIn(r.block) }))
}

// 枚举：match gi_type: / match effect_type: 之类（排除 action）
function extractEnums(body) {
  const out = []
  for (let i = 0; i < body.length; i++) {
    const m = body[i].match(/^\t+match\s+(\w+)\s*:/)
    if (!m) continue
    const v = m[1]
    if (v === 'action') continue
    if (!/(type|kind|mode|flag)$/.test(v)) continue
    const base = indentOf(body[i])
    const values = []
    for (let j = i + 1; j < body.length; j++) {
      const l = body[j]
      if (isBlank(l)) continue
      if (indentOf(l) <= base) break
      const vm = l.match(/^\t+"([a-z_0-9]+)"\s*:/)
      if (vm) values.push(vm[1])
    }
    if (values.length >= 2) out.push({ name: v, values })
  }
  return out
}

// ---------------------------------------------------------------- 采集
const schema = []
for (const r of routes) {
  const body = bodyOf(r.fn)
  if (!body) continue
  schema.push({
    command: r.command,
    actions: splitActions(body),
    topKeys: keysIn(body),
    enums: extractEnums(body),
  })
}

// ---------------------------------------------------------------- 文档
const md = []
md.push('# godot_command 参数与动作索引（自动生成，勿手改）')
md.push('')
md.push('> 由 `scripts/gen-command-params.mjs` 从 `plugin/mcp_interaction_server.gd` 与 `plugin/server/*.gd` 提取：')
md.push('> dispatch 决定命令，`match action:` / `if action ==` 决定合法动作，')
md.push('> 各分支内实际读取的 `params.get(...)` 决定键名。服务端改动后运行 `npm run docs:params`。')
md.push('')
md.push('报错里的 `actions` 数组与本文档同源，所以「文档写什么、报错就说什么」。')
md.push('')

const withActions = schema.filter((s) => s.actions.length > 0)
const plain = schema.filter((s) => s.actions.length === 0)

md.push('## 带 action 的命令')
md.push('')
for (const s of withActions) {
  md.push('### `' + s.command + '`')
  md.push('')
  md.push('| action | 该动作读取的键 |')
  md.push('| --- | --- |')
  for (const a of s.actions) {
    md.push('| `' + a.name + '` | ' + (a.keys.length ? a.keys.map((k) => '`' + k + '`').join(' · ') : '—') + ' |')
  }
  md.push('')
}

md.push('## 不带 action 的命令')
md.push('')
md.push('| command | 读取的键 |')
md.push('| --- | --- |')
for (const s of plain) {
  md.push('| `' + s.command + '` | ' + (s.topKeys.length ? s.topKeys.map((k) => '`' + k + '`').join(' · ') : '—') + ' |')
}
md.push('')

const notedEntries = schema
  .map((s) => ({ name: s.command, notes: notesFor(src, s.command) }))
  .filter((e) => e.notes.length > 0)
  .sort((a, b) => (a.name < b.name ? -1 : 1))
if (notedEntries.length > 0) {
  md.push('## 语义约定')
  md.push('')
  md.push('键名看不出来、但会决定成败的约定。摘自各命令函数上方的 `## @note`，与 `godot_command_spec` 返回的 `notes` 同源：')
  md.push('')
  for (const entry of notedEntries) {
    for (const note of entry.notes) md.push('- `' + entry.name + '` — ' + note)
  }
  md.push('')
}

const withEnums = schema.filter((s) => s.enums.length > 0)
if (withEnums.length > 0) {
  md.push('## 枚举值')
  md.push('')
  md.push('这些参数只接受下列值，拼错会得到 `Unknown ... type` 之类的报错：')
  md.push('')
  md.push('| command | 参数 | 合法值 |')
  md.push('| --- | --- | --- |')
  for (const s of withEnums) {
    for (const e of s.enums) {
      md.push('| `' + s.command + '` | `' + e.name + '` | ' + e.values.map((v) => '`' + v + '`').join(' · ') + ' |')
    }
  }
  md.push('')
}

// ---------------------------------------------------------------- GDScript
const map = {}
for (const s of withActions) map[s.command] = s.actions.map((a) => a.name)
const sortedCmds = Object.keys(map).sort()

const gdLines = ['const ACTION_SETS: Dictionary = {']
for (const cmd of sortedCmds) {
  gdLines.push('\t"' + cmd + '": [' + map[cmd].map((a) => '"' + a + '"').join(', ') + '],')
}
gdLines.push('}')

// ---------------------------------------------------------------- 写入
fs.mkdirSync(path.dirname(OUT), { recursive: true })
fs.writeFileSync(OUT, md.join('\n'), 'utf8')

// 机器可读索引：给 godot_command_spec 按需切片用。md 是给人读的全文，
// JSON 是给模型查单条的——整表 14 KB，一次读进去不划算，所以只读这个文件
// 的对应切片。它随包发布（在 plugin/ 下），生成物不进 .gitignore。
const spec = { generator: 'scripts/gen-command-params.mjs', commands: {}, enums: {} }
/**
 * 函数上方紧邻的 `## @note ...` 行。
 *
 * 有些约定只存在于实现里，键名提取抓不到——例如 key_press 的 `key` 一帧就
 * 自动松开、eval 会把片段包进 `func _run():`。这些恰恰是调用方最容易踩的
 * 坑，所以在命令函数上方写 `## @note`，生成器把它带进索引，让 spec 自己
 * 说明语义，而不是逼调用方去读源码。
 */
function notesFor(source, command) {
  const at = source.indexOf('func _cmd_' + command + '(')
  if (at < 0) return []
  const lines = source.slice(0, at).split('\n')
  const collected = []
  for (let i = lines.length - 1; i >= 0; i--) {
    const line = lines[i].trim()
    if (line === '') {
      if (collected.length === 0) continue
      break
    }
    if (!line.startsWith('##')) break
    collected.unshift(line)
  }
  if (collected.length === 0) return []
  if (!/^##\s*@note\s+/.test(collected[0])) return []
  // `## @note` 后紧跟的多行 `## ...` 合并成一条（长约定要能写全，而不是只留首行）。
  const joined = collected
    .map((line) => line.replace(/^##\s?/, '').trim())
    .filter((line) => line.length > 0)
    .join(' ')
    .replace(/^@note\s+/, '')
    .trim()
  return joined === '' ? [] : [joined]
}
for (const s of schema) {
  const actions = {}
  for (const a of s.actions) actions[a.name] = a.keys
  spec.commands[s.command] = { actions, keys: s.topKeys }
  const notes = notesFor(src, s.command)
  if (notes.length > 0) spec.commands[s.command].notes = notes
  if (s.enums.length > 0) {
    const enums = {}
    for (const e of s.enums) enums[e.name] = e.values
    spec.enums[s.command] = enums
  }
}
const SPEC_OUT = path.join(ROOT, 'plugin', 'command-spec.json')
fs.writeFileSync(SPEC_OUT, JSON.stringify(spec), 'utf8')

const BEGIN = '# BEGIN GENERATED ACTIONS'
const END = '# END GENERATED ACTIONS'
const PARAMS_END = '# END GENERATED PARAMS'
const bi = baseSrc.indexOf(BEGIN)
const ei = baseSrc.indexOf(END)
if (bi < 0 || ei < 0) throw new Error('server/base.gd 里缺少 GENERATED ACTIONS 标记区')

// 幂等：上一轮生成的 PARAMS 块也在替换区间内。否则每次运行都会把 PARAM_SETS
// 再追加一份，第二次就成了重复的 const 定义，游戏直接编译失败。
const pi = baseSrc.indexOf(PARAMS_END)
const cutEnd = pi >= 0 && pi > ei ? pi + PARAMS_END.length : ei + END.length

// 参数键白名单：命令体级键 ∪ 各 action 分支键。服务端拿它做未知键检查，
// 拼错的键不再被 params.has() 静默跳过。
const paramMap = {}
for (const s of schema) {
  const keys = new Set(s.topKeys)
  for (const a of s.actions) for (const k of a.keys) keys.add(k)
  if (keys.size > 0) paramMap[s.command] = Array.from(keys).sort()
}
const paramLines = ['const PARAM_SETS: Dictionary = {']
for (const cmd of Object.keys(paramMap).sort()) {
  paramLines.push('\t"' + cmd + '": [' + paramMap[cmd].map((k) => '"' + k + '"').join(', ') + '],')
}
paramLines.push('}')

const head = baseSrc.slice(0, bi)
const tail = baseSrc.slice(cutEnd)
const block = BEGIN + ' — 由 npm run docs:params 生成，勿手改\n'
  + '# 每个命令的合法 action，用于 Unknown action 报错时直接列出来。\n'
  + gdLines.join('\n') + '\n'
  + END + '\n\n'
  + '# BEGIN GENERATED PARAMS — 由 npm run docs:params 生成，勿手改\n'
  + '# 每个命令读取的参数键；派发时比对该表，未列出的键以 warnings 回报。\n'
  + paramLines.join('\n') + '\n'
  + PARAMS_END
fs.writeFileSync(BASE_GD, head + block + tail, 'utf8')

console.log('命令: ' + schema.length + '（带 action: ' + withActions.length + '，无 action: ' + plain.length + '）')
console.log('ACTION_SETS: ' + sortedCmds.length + ' 条')
console.log('枚举表: ' + withEnums.reduce((n, s) => n + s.enums.length, 0) + ' 项')
console.log('写入 ' + path.relative(ROOT, OUT))
console.log('写入 ' + path.relative(ROOT, SPEC_OUT))
