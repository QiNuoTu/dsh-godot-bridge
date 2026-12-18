/**
 * godot-bridge — 项目路径解析
 * ============================
 * 工具参数里的 `project_path` 常被写成相对值（`.` / `./game` / `neon_shaker`）。
 * Godot 子进程的 cwd 未必是 DSH 的 workspace 根，直接透传 `.` 会让 `--path .`
 * 指向宿主的启动目录，于是找不到 `res://` 脚本。这里统一约定：
 *
 *   - 空值 / `.`  → workspace 根（若有）
 *   - 相对路径    → 相对 workspace 根解析
 *   - 绝对路径    → 原样保留（只去掉尾部分隔符）
 *
 * 纯函数、无 I/O：Windows 路径与 POSIX 路径都按各自风格解析，且尽量保留调用方
 * 原本的斜杠风格（`E:/dsh/x` 仍用 `/`，`E:\dsh\x` 仍用 `\`），不制造混用路径。
 */

import { posix, win32 } from 'node:path'

/** 是否看起来像 Windows 路径（盘符或反斜杠）。 */
function looksWindows(value) {
  return /^[A-Za-z]:/.test(value) || value.indexOf('\\') >= 0
}

/** 是否绝对路径（POSIX `/...`、Windows `C:/...` 或 UNC `\\...`）。 */
export function isAbsoluteProjectPath(value) {
  const p = String(value || '')
  return p.startsWith('/') || /^[A-Za-z]:[\\/]/.test(p) || p.startsWith('\\\\')
}

/**
 * 把工具参数里的 project_path 解析成绝对路径（或没有 workspace 时的原值）。
 *
 * @param {string|undefined|null} raw 调用方传入的 project_path
 * @param {string|null|undefined} workspaceRoot DSH 会话工作区根（绝对路径）
 * @returns {string|null} 解析后的路径；两者都为空时返回 null
 */
export function resolveProjectPath(raw, workspaceRoot) {
  const input = raw === undefined || raw === null ? '' : String(raw).trim()
  const root = workspaceRoot === undefined || workspaceRoot === null ? '' : String(workspaceRoot).trim()
  if (input === '' || input === '.') return root || null
  if (isAbsoluteProjectPath(input)) {
    const trimmed = input.replace(/[\\/]+$/, '')
    return trimmed || input
  }
  if (!root) return input
  const win = looksWindows(root) || looksWindows(input)
  if (win) {
    const resolved = win32.resolve(root.replace(/\//g, '\\'), input.replace(/\//g, '\\'))
    return root.indexOf('\\') >= 0 ? resolved : resolved.replace(/\\/g, '/')
  }
  const resolved = posix.resolve(root, input)
  return resolved.length > 1 ? resolved.replace(/\/+$/, '') : resolved
}
