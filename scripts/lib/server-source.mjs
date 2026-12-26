// 读取拆分后的交互服务器源码：从入口 plugin/mcp_interaction_server.gd 沿 extends 链
// 追溯到基类 server/base.gd，返回按基类 → 叶子入口顺序排列的文件列表与合并源码。
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
export const SERVER_ENTRY = path.join(ROOT, 'plugin', 'mcp_interaction_server.gd')

export function serverChainPaths() {
  const chain = [SERVER_ENTRY]
  let current = SERVER_ENTRY
  const seen = new Set(chain)
  for (;;) {
    const text = fs.readFileSync(current, 'utf8')
    const m = text.match(/^extends\s+"([^"]+)"/m)
    if (!m) break
    const next = path.resolve(path.dirname(current), m[1])
    if (seen.has(next)) throw new Error('server extends cycle at ' + next)
    seen.add(next)
    chain.unshift(next)
    current = next
  }
  return chain
}

export function readServerSource() {
  const paths = serverChainPaths()
  const text = paths.map((p) => fs.readFileSync(p, 'utf8')).join('\n\n')
  return { paths, text, entry: paths[paths.length - 1], base: paths[0] }
}

/** Extract one top-level function body (with its directly attached comment lines) by function name. */
export function extractFunction(source, name) {
  const lines = source.split('\n')
  const headerRe = new RegExp('^(?:static\\s+)?func\\s+' + name + '\\s*\\(')
  let headerIdx = -1
  for (let i = 0; i < lines.length; i++) {
    if (headerRe.test(lines[i])) { headerIdx = i; break }
  }
  if (headerIdx < 0) return ''
  let start = headerIdx
  while (start > 0 && lines[start - 1].startsWith('#')) start--
  let end = lines.length
  for (let j = headerIdx + 1; j < lines.length; j++) {
    if (/^(?:func\s|static\s+func\s|const\s|var\s|signal\s|extends\s)/.test(lines[j])) { end = j; break }
  }
  while (end > headerIdx && (lines[end - 1].trim() === '' || lines[end - 1].startsWith('#'))) end--
  return lines.slice(start, end).join('\n')
}
