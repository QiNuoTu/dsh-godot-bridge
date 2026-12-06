/**
 * godot-bridge — 命令规格索引（按需切片）
 * ========================================
 * `godot_command` 的合法 action 与参数键都来自服务端源码，由
 * `scripts/gen-command-params.mjs` 提取成 `plugin/command-spec.json`。
 *
 * 为什么不直接把表塞进 skill 正文：整表约 14 KB（≈4500 token）。模型为了
 * 一次调用去读全表，等于把「按需加载」的收益又还回去了。所以这里只提供
 * **切片查询**——按命令拿动作清单，按命令+动作拿键名，每次返回几十到几百
 * 字节，只覆盖当前这一次调用。
 *
 * 本模块零依赖、无副作用（首次查询时才读文件），可以在工具定义层直接调用。
 */

import { readFileSync, statSync } from 'node:fs'
import { COMMANDS } from './constants.mjs'

const SPEC_URL = new URL('../command-spec.json', import.meta.url)

/**
 * 对外可调用的命令以 COMMANDS（godot_command 的 enum）为准，而不是索引里
 * 出现的每一条：服务端还有只供插件内部使用的命令（例如 get_instance_info
 * 用于探测实例身份）。把它们列出来会让模型以为可以调用，实际会被 enum 拒绝。
 */
const CALLABLE = new Set(COMMANDS)

/** undefined = 尚未尝试加载；null = 加载失败（文件缺失或损坏）。 */
let cache
/** 上次读入时的 mtime，用于在索引被重新生成后自动刷新。 */
let cacheMtime

/**
 * 读索引。**按 mtime 失效**：`npm run docs:params` 重新生成后，正在运行的
 * 进程也能立刻看到新表。早先只在首次读取时缓存，于是重新生成过索引的进程
 * 仍会继续宣称旧的分支和键——正是「文档说只有 get，运行时却接受 set」的
 * 那种不一致。
 */
function load() {
  try {
    const mtime = statSync(SPEC_URL).mtimeMs
    if (cache !== undefined && mtime === cacheMtime) return cache
    cache = JSON.parse(readFileSync(SPEC_URL, 'utf8'))
    cacheMtime = mtime
  } catch (e) {
    cache = null
    cacheMtime = undefined
  }
  return cache
}

/** 索引是否可用（打包缺失或未生成时为 false）。 */
export function specAvailable() {
  return load() !== null
}

const MISSING_HINT = 'command spec is unavailable (plugin/command-spec.json missing or unreadable). The bridge still works; regenerate it with `npm run docs:params` in a plugin checkout, or read the tool descriptions for the keys you need.'

/**
 * 列出声明的命令。只给名字，不给参数键——这一步是导航，不是数据。
 * 拆成「分派 action 的」与「不分派的」两组，比逐条带计数的对象数组省一半。
 *
 * @returns {object}
 */
export function listCommands() {
  const spec = load()
  if (spec === null) return { error: MISSING_HINT }
  const names = Object.keys(spec.commands).filter(function (name) { return CALLABLE.has(name) }).sort()
  const withActions = []
  const plain = []
  for (const name of names) {
    if (Object.keys(spec.commands[name].actions).length > 0) withActions.push(name)
    else plain.push(name)
  }
  return {
    total: names.length,
    withActions: withActions,
    plain: plain,
    hint: 'Pass command=<name> for its actions, top-level keys and enums; add action=<name> for that branch\'s keys.',
  }
}

/** 由近到远的候选命令，用于拼错时给出可执行建议。 */
function suggest(name, names) {
  const needle = String(name).toLowerCase()
  const scored = []
  for (const candidate of names) {
    if (candidate === needle) continue
    const hit = candidate.includes(needle) || needle.includes(candidate)
    // 前缀命中排前面，包含关系次之。
    const rank = candidate.startsWith(needle) ? 0 : (needle.startsWith(candidate) ? 1 : 2)
    if (hit) scored.push([rank, candidate])
  }
  scored.sort(function (a, b) { return a[0] - b[0] || a[1].localeCompare(b[1]) })
  return scored.slice(0, 5).map(function (pair) { return pair[1] })
}

/**
 * 查一条命令（可选再定位到某个 action）。
 *
 * @param {string} [command] 命令名；省略时返回命令清单
 * @param {string} [action]  动作名；仅在有 command 时有意义
 * @returns {object} 只包含当前这一步需要的切片
 */
export function lookupCommand(command, action) {
  const spec = load()
  if (spec === null) return { error: MISSING_HINT }
  if (command === undefined || command === null || command === '') return listCommands()

  const key = String(command).toLowerCase()
  const names = Object.keys(spec.commands).filter(function (name) { return CALLABLE.has(name) })
  const entry = spec.commands[key]
  if (!CALLABLE.has(key)) {
    return {
      error: 'unknown command "' + command + '"',
      suggestions: suggest(key, names),
      hint: 'Call godot_command_spec with no arguments to list every command.',
    }
  }
  if (entry === undefined) {
    return {
      command: key,
      keys: [],
      note: 'this command is callable but its parameter spec is missing from the bundled index; the tool description is authoritative for it. Regenerate with `npm run docs:params`.',
    }
  }

  const enums = spec.enums[key] || {}
  const actions = Object.keys(entry.actions)

  if (action === undefined || action === null || action === '') {
    return {
      command: key,
      actions: actions.length > 0 ? actions : null,
      keys: entry.keys,
      ...(Object.keys(enums).length > 0 ? { enums: enums } : {}),
      ...(entry.notes ? { notes: entry.notes } : {}),
      ...(actions.length > 0 ? { hint: 'This command dispatches on `action`; pass action=<name> for that branch\'s keys.' } : {}),
    }
  }

  const wanted = String(action).toLowerCase()
  if (actions.length === 0) {
    return {
      command: key,
      error: 'command "' + key + '" does not take an action',
      keys: entry.keys,
    }
  }
  if (!Object.hasOwn(entry.actions, wanted)) {
    return {
      command: key,
      error: 'unknown action "' + action + '" for command "' + key + '"',
      actions: actions,
      ...(entry.notes ? { notes: entry.notes } : {}),
    }
  }

  return {
    command: key,
    action: wanted,
    keys: entry.actions[wanted],
    ...(Object.keys(enums).length > 0 ? { enums: enums } : {}),
    ...(entry.notes ? { notes: entry.notes } : {}),
  }
}
