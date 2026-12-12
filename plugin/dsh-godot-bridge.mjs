/**
 * godot-bridge — DSH ↔ Godot 运行时控制桥
 * ========================================
 * 标准 DSH 插件：命名导出 name / inject / apply，工具经
 * @deepseek-ai/dsh-tools 的 defineTool 构造。通过 `dsh plugin add` 安装
 * （bundle 装进 profile 的 node_modules）。
 *
 * 组合行（bundle cordis.patch.yml）：
 *   - id: tool-dsh-godot-bridge
 *     name: dsh-godot-bridge
 *
 * 结构：本文件只做组装——创建 runtime、聚合四组工具、注册。
 *   lib/    能力层（进程 / 端口 / TCP 桥 / 无头操作 / 项目文件 / 配置 / 激活）
 *   tools/  工具定义（按域分组）
 *
 * 注册：工具进的是 `AgentToolRegistry`，不是 `ctx.tools` 本身。
 *   0.3 移除了 `ctx.tools.register(tool, { when })` 的单步激活条件，改为
 *   「每个 agent 一份可见名单」（见 tool-registry-roots 迁移指南第 3 步）：
 *   注册表自己持有定义，`set(agent, names)` 声明某个 agent 当下能看到哪些，
 *   入口再把它 include 进 `ctx.tools`。名单由 lib/activation.mjs 决定。
 *
 * 激活：宿主有 `skills` 服务时，「怎么驱动 Godot」的约束按需加载，12 个工具
 *   也只在 skill 加载后才对该 agent 可见；没有该服务时退回常驻提示词 +
 *   工具对每个 agent 始终可见。
 *
 * 配置：godotPath —— Godot 可执行文件完整路径，可选、面向用户。Godot 是便携
 *   exe，可能位于任意位置，因此插件作者不预设该路径。字段为 volatile，由 DSH
 *   投影到设置文档，浏览器半注册组合包页上的配置区。未设置时 Godot 相关工具
 *   回退到从 PATH 解析 `godot`。工具参数 godot_path 优先级最高。
 */

import Schema from '@deepseek-ai/schemastery'
import { AgentToolRegistry } from '@deepseek-ai/dsh-tools/pipeline'
import { fileURLToPath } from 'node:url'
import { createActivation } from './lib/activation.mjs'
import { SKILL } from './lib/constants.mjs'
import { createRuntime } from './lib/runtime.mjs'
import { bundledSkills } from './lib/skills.mjs'
import { makeDefineTool } from './lib/tool-wrapper.mjs'
import { createEngineTools } from './tools/engine.mjs'
import { createHeadlessTools } from './tools/headless.mjs'
import { createProjectTools } from './tools/project.mjs'
import { createInteractionTools } from './tools/interaction.mjs'

export const name = 'godot-bridge'

export const inject = ['subprocess', 'timer', 'tools', 'fs', 'sandboxPolicy', 'systemPrompt']

/**
 * 运行时配置（官方 cordis Config）。
 * `godotPath` 面向用户、可选：Godot 是便携 exe，可能位于任意位置，插件作者
 * 从不预设。该字段为 volatile，DSH 会把它投影到设置文档，浏览器半
 * (client/client.js) 注册组合包页上的配置区，于是插件页上直接出现引擎路径
 * 字段。表单保存经设置服务写入与本插件 godot_set_engine_path 相同的 profile
 * cordis.patch.yml 层，立即生效。未设置时回退到 PATH 上的 `godot`。
 */
// `godotPath` 是 volatile 字段：表单会投影它，且该字段就地更新而无需重挂载
// （解析值是冻结的 `{ get() }` 引用），因此必须通过该引用读取实时值。
// 不支持 `.volatile()` 的旧 schemastery 保留普通字段，仍可经 cordis 配置编辑。
const godotPathField = Schema.string().default('')
export const Config = Schema.object({
  godotPath: typeof godotPathField.volatile === 'function' ? godotPathField.volatile() : godotPathField,
})

export function apply(ctx, config) {
  const subprocess = ctx.subprocess
  const timer = ctx.timer
  const tools = ctx.tools
  if (subprocess === undefined || timer === undefined || tools === undefined) return

  // 能力层：所有有状态的 helper 都在 runtime 里；入口只负责组装与注册。
  const assetDir = fileURLToPath(new URL('.', import.meta.url))
  const rt = createRuntime(ctx, config, { assetDir })
  const defineTool = makeDefineTool(rt)

  // 工具定义按域拆到 tools/，入口只做聚合与注册。
  const defs = [
    ...createEngineTools(defineTool, rt),
    ...createInteractionTools(defineTool, rt),
    ...createHeadlessTools(defineTool, rt),
    ...createProjectTools(defineTool, rt),
  ]

  // ── 注册：一个 agent 一份名单 ────────────────────────────────────────────
  // 0.3 的 `ctx.tools.register()` 不再接受 `{ when }`：可见性改由
  // `AgentToolRegistry` 按 agent 声明。定义全部先注册进这个独立注册表，
  // 再整体 include；某个 agent 看不到某个工具，只是它的名单里没有那个名字，
  // 定义本身仍然在，`ctx.tools.get(name)` 这类目录查询照旧能列出来。
  //
  // 一个工具注册失败不能带走整个插件：包一层 try，坏的那个只留告警，并且
  // 不进名单——`registry.set()` 对未注册的名字会抛错，名字列表必须只含真的
  // 注册成功的那些，否则那个 agent 连其余工具都拿不到。
  const registry = new AgentToolRegistry()
  const registeredNames = []
  for (let i = 0; i < defs.length; i++) {
    const def = defs[i]
    try {
      ctx.effect(function () {
        return registry.register(def)
      })
      registeredNames.push(def.name)
    } catch (e) {
      try { ctx.logger.warn('[dsh-godot-bridge] tool registration failed for ' + def.name + ': ' + String((e && e.message) || e)) } catch (e2) {}
    }
  }
  try {
    ctx.tools.include(registry)
  } catch (e) {
    // 与定义同名之类的组合失败：注册表拿不到，插件等于没有工具，必须显式报出。
    try { ctx.logger.warn('[dsh-godot-bridge] tool registry inclusion failed: ' + String((e && e.message) || e)) } catch (e2) {}
  }

  // 激活控制：约束（skill）与工具可见性共享同一份状态，因此两件事都在
  // lib/activation.mjs 里决定。这里把工具名与「怎么推名单」一起交过去——
  // 推送就是 `registry.set(agent, names)`，空名单表示该 agent 暂时看不到。
  //
  // 随包技能有两个（见 lib/skills.mjs）：`godot-bridge` 是工具契约，加载它
  // 才能安全使用工具；`godot-4-development` 是合入的上游知识包（MIT）。加载
  // 任一都会放行工具，但只有前者的加载失败会解除门禁。
  const bundled = bundledSkills()
  createActivation(ctx, {
    skills: bundled,
    primarySkill: SKILL.name,
    dropResidentSections: rt.dropResidentSections,
    restoreResidentSections: rt.restoreResidentSections,
    toolNames: registeredNames,
    publish: function (agent, names) {
      registry.set(agent, names)
    },
  })
}

