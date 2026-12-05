/**
 * 从 mcp_interaction_server.gd 生成 godot_command 参数索引。
 *
 * 事实来源是服务端的 dispatch（`match command:`）与各 `_cmd_*` 函数体里
 * 实际读取的 `params.get(...)` / `params.has(...)` / `params[...]`，
 * 而不是任何人工维护的文档——键名错了命令不会报错、只会走默认值，
 * 所以这份索引必须能随源码重新生成。
 *
 * 用法：node scripts/gen-command-params.mjs   （或 npm run docs:params）
 * 输出：.agents/skills/godot-command-api/references/parameters.md
 */

import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const GD = path.join(ROOT, 'plugin', 'mcp_interaction_server.gd')
const OUT = path.join(ROOT, '.agents', 'skills', 'godot-command-api', 'references', 'parameters.md')

const src = fs.readFileSync(GD, 'utf8')
const lines = src.split('\n')

// 1. dispatch 的 match command 块
const startIdx = lines.findIndex(function (l) { return l.includes('match command:') })
if (startIdx < 0) {
  console.error('未找到 dispatch 的 `match command:`，服务端结构可能变了')
  process.exit(1)
}
let endIdx = lines.length
for (let i = startIdx + 1; i < lines.length; i++) {
  if (/^\t\S/.test(lines[i]) || /^\S/.test(lines[i])) { endIdx = i; break }
}
const dispatch = lines.slice(startIdx + 1, endIdx)

// 2. 命令 -> 处理函数
const routes = []
for (let i = 0; i < dispatch.length; i++) {
  const m = dispatch[i].match(/^\t\t"([a-z_0-9]+)":\s*$/)
  if (!m) continue
  for (let j = i + 1; j < Math.min(i + 4, dispatch.length); j++) {
    const c = dispatch[j].match(/(?:await\s+)?(\w+)\(params\)/)
    if (c) { routes.push({ command: m[1], fn: c[1] }); break }
    if (/^\t\t\S/.test(dispatch[j])) break
  }
}

// 3. 函数体里的参数键
function bodyOf(fn) {
  const s = lines.findIndex(function (l) { return l.startsWith('func ' + fn + '(') })
  if (s < 0) return ''
  let e = lines.length
  for (let i = s + 1; i < lines.length; i++) if (lines[i].startsWith('func ')) { e = i; break }
  return lines.slice(s, e).join('\n')
}

const KEY = /params\.(?:get|has)\(\s*"([a-z_0-9]+)"|params\[\s*"([a-z_0-9]+)"\s*\]/g
const rows = routes.map(function (r) {
  const body = bodyOf(r.fn)
  const keys = []
  const re = new RegExp(KEY.source, 'g')
  let m
  while ((m = re.exec(body)) !== null) {
    const k = m[1] || m[2]
    if (k && !keys.includes(k)) keys.push(k)
  }
  return { command: r.command, fn: r.fn, keys: keys }
})

// 4. 输出
const table = rows.map(function (r) {
  return '| `' + r.command + '` | ' + (r.keys.length ? r.keys.map(function (k) { return '`' + k + '`' }).join(' · ') : '—') + ' |'
})

const md = [
  '# godot_command 参数索引（自动生成，勿手改）',
  '',
  '> 由 `scripts/gen-command-params.mjs` 从 `plugin/mcp_interaction_server.gd` 的',
  '> dispatch 与各 `_cmd_*` 函数体提取，反映**服务端实际读取的键名**。',
  '> 服务端改动后运行 `npm run docs:params` 重新生成。',
  '',
  '| command | 服务端读取的参数键 |',
  '| --- | --- |',
  ...table,
  '',
].join('\n')

fs.mkdirSync(path.dirname(OUT), { recursive: true })
fs.writeFileSync(OUT, md, 'utf8')
console.log('命令数: ' + rows.length + '，已写入 ' + path.relative(ROOT, OUT))
