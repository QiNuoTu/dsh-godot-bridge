// 工作区路径边界与项目资源路径校验（移植自 codex paths.mjs 的最小集）。
import { lstatSync, realpathSync } from 'node:fs'
import path from 'node:path'

export const portable = value => String(value).replaceAll('\\', '/')

export function isWithin(root, candidate) {
  const p = path.relative(root, candidate)
  return !path.isAbsolute(p) && p !== '..' && !p.startsWith('..' + path.sep)
}

export function inside(root, target = '.') {
  const base = path.resolve(root)
  const full = path.resolve(base, String(target))
  if (!isWithin(base, full)) throw new Error('Path leaves the workspace: ' + target)
  let ancestor = full
  while (!lstatSync(ancestor, { throwIfNoEntry: false })) {
    const parent = path.dirname(ancestor)
    if (parent === ancestor) throw new Error('Cannot resolve ' + full)
    ancestor = parent
  }
  if (!isWithin(realpathSync(base), realpathSync(ancestor))) throw new Error('Link leaves the workspace: ' + target)
  return full
}

export function relativeResource(name) {
  const s = portable(name).replace(/^res:\/\//, '')
  if (!s || s.startsWith('/') || s.startsWith('-') || /[:\x00-\x1f]/.test(s) || s.split('/').includes('..')) {
    throw new Error('Expected a project-relative resource path: ' + name)
  }
  return s
}
