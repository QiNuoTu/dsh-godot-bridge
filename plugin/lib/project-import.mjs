/**
 * godot-bridge — 项目资源导入探测
 * =================================
 * 独立新建的 Godot 项目只有 project.godot，没有 `.godot/imported/`。此时直接
 * `godot --headless --path <p> --script ...` 加载贴图/模型/音频会报缺 `.ctex`
 * 等导入产物，必须先跑一次 `godot --headless --path <p> --import`。
 *
 * 这里只负责**判断**是否需要导入（纯文件系统探测，不启动 Godot）：
 *   - 项目里存在可导入资源（图片/模型/音频/字体/视频等）；
 *   - 且 `.godot/imported/` 不存在或为空。
 * 两个条件都满足才触发自动导入，空项目/纯脚本项目不会白白多跑一次引擎。
 */

import { existsSync, readdirSync, statSync } from 'node:fs'
import { extname, join, relative } from 'node:path'

/** Godot 需要导入产物的常见原始资源扩展名（小写，带点）。 */
export const IMPORTABLE_EXTENSIONS = new Set([
  // images / textures
  '.png', '.jpg', '.jpeg', '.webp', '.svg', '.bmp', '.tga', '.gif', '.exr', '.hdr',
  '.dds', '.ktx', '.ktx2', '.basis', '.psd', '.aseprite', '.ase', '.svgz',
  // 3D models
  '.glb', '.gltf', '.fbx', '.dae', '.obj', '.blend',
  // audio
  '.wav', '.ogg', '.mp3', '.flac', '.aac', '.m4a', '.opus',
  // fonts
  '.ttf', '.otf', '.woff', '.woff2',
  // video
  '.ogv', '.mp4', '.webm',
])

/** 递归时跳过的目录：隐藏目录（.godot/.git/...）与依赖目录。 */
function shouldSkipDirectory(name) {
  return name.startsWith('.') || name === 'node_modules'
}

/**
 * 在项目内寻找可导入资源（最多收集 limit 个样本后停止）。
 * 跳过 `.godot/` 等隐藏目录与 `node_modules/`，不跟随符号链接目录。
 *
 * @param {string} projectPath 项目根目录
 * @param {number} [limit=8]
 * @returns {string[]} 找到的资源文件（绝对路径，最多 limit 条）
 */
export function findImportableAssets(projectPath, limit = 8) {
  const found = []
  const max = Math.max(1, Number(limit) || 8)
  const stack = [String(projectPath)]
  while (stack.length > 0 && found.length < max) {
    const dir = stack.pop()
    let entries
    try {
      entries = readdirSync(dir, { withFileTypes: true })
    } catch (e) {
      continue
    }
    for (const entry of entries) {
      if (found.length >= max) break
      const name = String(entry.name)
      const full = join(dir, name)
      if (entry.isDirectory()) {
        if (!shouldSkipDirectory(name)) stack.push(full)
        continue
      }
      if (!entry.isFile()) continue
      if (/\.import$/i.test(name)) continue
      if (IMPORTABLE_EXTENSIONS.has(extname(name).toLowerCase())) found.push(full)
    }
  }
  return found
}

/**
 * 判断项目是否需要先执行 `godot --headless --import`。
 *
 * @param {string} projectPath 项目根目录
 * @returns {{ needed: boolean, reason: string, sample_assets?: string[] }}
 *   reason: no_project | already_imported | no_importable_assets |
 *           missing_imported_dir | empty_imported_dir
 */
export function inspectProjectImport(projectPath) {
  const root = String(projectPath || '')
  if (!root || !existsSync(join(root, 'project.godot'))) {
    return { needed: false, reason: 'no_project' }
  }
  const importedDir = join(root, '.godot', 'imported')
  let importedExists = false
  let importedCount = 0
  try {
    importedExists = statSync(importedDir).isDirectory()
    if (importedExists) importedCount = readdirSync(importedDir).length
  } catch (e) {
    importedExists = false
  }
  if (importedExists && importedCount > 0) {
    return { needed: false, reason: 'already_imported' }
  }
  const assets = findImportableAssets(root, 8)
  if (assets.length === 0) {
    return { needed: false, reason: 'no_importable_assets' }
  }
  return {
    needed: true,
    reason: importedExists ? 'empty_imported_dir' : 'missing_imported_dir',
    sample_assets: assets.map((file) => relative(root, file).replace(/\\/g, '/')),
  }
}

/**
 * 把自动导入的执行结果整理成工具回执字段（轻量，不塞整段 stdout）。
 *
 * @param {object|null} info ensureProjectImported 的返回值
 * @returns {object} 可直接展开进工具结果的字段
 */
export function autoImportResultFields(info) {
  if (!info || info.performed !== true) return {}
  const summary = {
    reason: String(info.reason || 'unknown'),
    success: info.success === true,
  }
  if (typeof info.exit_code === 'number' && Number.isFinite(info.exit_code)) {
    summary.exit_code = Object.is(info.exit_code, -0) ? 0 : info.exit_code
  }
  const out = { auto_import: summary }
  if (summary.success) {
    out.auto_imported = true
    out.auto_import_note = 'Ran `godot --headless --import` automatically because the project had importable assets but .godot/imported was missing or empty.'
  } else {
    out.auto_import_error = String(info.error || info.stderr || 'automatic resource import failed').slice(0, 500)
  }
  return out
}
