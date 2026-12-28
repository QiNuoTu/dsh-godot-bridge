/**
 * godot-bridge — 精简速查表（cheat sheet）
 * =========================================
 * 一页覆盖高频命令、eval/scratch、截图与收尾流程。正文在 docs/cheatsheet.md
 *（随 npm 包发布），这里只负责读取并按 mtime 缓存，方便 godot_command_spec 直接返回。
 */

import { readFileSync, statSync } from 'node:fs'

const CHEATSHEET_URL = new URL('../../docs/cheatsheet.md', import.meta.url)

let cachedText
let cachedMtime

/**
 * 读取速查表正文；文件缺失时返回一条可执行的替代提示而不是抛错。
 * @returns {string}
 */
export function readCheatsheet() {
  try {
    const mtime = statSync(CHEATSHEET_URL).mtimeMs
    if (cachedText === undefined || mtime !== cachedMtime) {
      cachedText = readFileSync(CHEATSHEET_URL, 'utf8')
      cachedMtime = mtime
    }
    return cachedText
  } catch (e) {
    return '# Godot Bridge Cheat Sheet\n\n(cheatsheet unavailable; call godot_command_spec({command}) for parameters and see the godot-bridge skill.)'
  }
}
