/**
 * godot-bridge — 随包技能装配
 * ============================
 * 本插件提供两个按需加载的 skill，职责不同、互不替代：
 *
 *   - `godot-bridge`（内联在 constants.mjs）：**工具操作契约**。加载它是
 *     使用 godot_* 工具的前提——工具门禁只认它和下面那个名字。
 *   - `godot-4-development`（plugin/skills/ 下的 Markdown）：Godot 4 全栈
 *     开发知识。合自上游 `akira399/dsh-godot-skill`（MIT，© 2026 akira399），
 *     正文保持原样，许可证随目录一起分发。
 *
 * 文件型技能只在真的注册时才读盘：宿主没有 `skills` 服务时，本模块不会被
 * 调用，也就不碰磁盘。
 */

import { readFileSync, statSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { SKILL } from './constants.mjs'

/** 上游技能目录（随包发布，见 package.json 的 files 白名单 plugin/）。 */
const DEV_SKILL_NAME = 'godot-4-development'
const DEV_SKILL_DIR = join(dirname(fileURLToPath(import.meta.url)), '..', 'skills', DEV_SKILL_NAME)

/**
 * 上游正文是通用知识，不含本插件的工具用法；而工具门禁放开后，模型必须先
 * 知道「别用 shell 启动 Godot」。这段适配说明由本插件追加，正文本身不改，
 * 以便和上游保持逐字可对照。
 */
const ADAPTER_NOTE = [
  '> 本技能随 `dsh-godot-bridge` 一起提供（上游：akira399/dsh-godot-skill，MIT）。',
  '> 若要用 `godot_*` 工具驱动本机 Godot 进程（启动实例、无头运行、场景检视、',
  '> 输入注入、截图、导出），请同时加载 `godot-bridge` 技能——启动通道、实例',
  '> 所有权与调试器/eval 的约束都在那里。绝不要用 shell 启动 Godot。',
  '',
].join('\n')

/**
 * 最小 YAML frontmatter 解析器。只取注册表认识的三个标量字段，其余原样留在
 * 正文之前不解析（上游正文里没有依赖它们的语义）。
 *
 * @param {string} text SKILL.md 原文
 * @returns {{ data: object, body: string }}
 */
function parseFrontmatter(text) {
  const normalized = text.replace(/^\uFEFF/, '')
  const firstLineEnd = normalized.indexOf('\n')
  const isFenced = firstLineEnd >= 0 && normalized.slice(0, firstLineEnd).replace(/\r$/, '') === '---'
  if (!isFenced) return { data: {}, body: normalized.trim() }

  const end = normalized.indexOf('\n---', firstLineEnd + 1)
  const body = end === -1 ? '' : normalized.slice(end + 4).trim()
  const header = normalized.slice(firstLineEnd + 1, end === -1 ? normalized.length : end)
  const data = {}
  for (const rawLine of header.split('\n')) {
    const line = rawLine.trim()
    const match = line.match(/^([A-Za-z][A-Za-z0-9_-]*):\s*(.*)$/)
    if (!match) continue
    const key = match[1]
    if (key !== 'name' && key !== 'description' && key !== 'whenToUse') continue
    let value = match[2].trim()
    if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
      value = value.slice(1, -1)
    }
    if (value.length > 0) data[key] = value
  }
  return { data, body }
}

/** 读取并装配文件型技能；缺失或损坏时返回 null（插件照常工作）。 */
function loadDevelopmentSkill() {
  const file = join(DEV_SKILL_DIR, 'SKILL.md')
  try {
    statSync(file)
    const { data, body } = parseFrontmatter(readFileSync(file, 'utf8'))
    if (body.length === 0) return null
    const description = data.description
    if (typeof description !== 'string' || description.length === 0) return null
    return {
      name: data.name && /^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(data.name) ? data.name : DEV_SKILL_NAME,
      description: description,
      ...(data.whenToUse ? { whenToUse: data.whenToUse } : {}),
      // 上游 source 保留，catalog / 诊断里能看出这一条来自哪个项目。
      source: 'dsh-godot-skill',
      content: ADAPTER_NOTE + body,
      metadata: {
        version: '1.0.0',
        upstream: 'https://github.com/akira399/dsh-godot-skill',
        license: 'MIT',
        docs: 'https://docs.godotengine.org/zh-cn/4.x/about/list_of_features.html',
        mergedInto: 'dsh-godot-bridge',
      },
      resourceBase: { kind: 'directory', path: DEV_SKILL_DIR },
    }
  } catch (e) {
    return null
  }
}

/**
 * 装配随包技能。第一个是主技能——它承载工具操作契约，门禁以它为准。
 *
 * @returns {Array<object>} skill 定义数组，至少含一个
 */
export function bundledSkills() {
  const list = [SKILL]
  const development = loadDevelopmentSkill()
  if (development !== null) list.push(development)
  return list
}

/** 是否成功装上了上游知识技能（诊断用）。 */
export function developmentSkillAvailable() {
  return loadDevelopmentSkill() !== null
}
