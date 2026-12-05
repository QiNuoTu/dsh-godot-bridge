/**
 * godot-bridge — DSH ↔ Godot 运行时控制桥
 * ========================================
 * 标准 DSH 插件：命名导出 name / inject / apply，工具经
 * @deepseek-ai/dsh-tools 的 defineTool 构造，通过 ctx.tools.register 注册。
 * 通过 `dsh plugin add` 安装（bundle 装进 profile 的 node_modules）。
 *
 * 组合行（bundle cordis.patch.yml）：
 *   - id: tool-godot-bridge
 *     name: godot-bridge
 *
 * 结构：本文件只做组装——创建 runtime、聚合四组工具、注册。
 *   lib/    能力层（进程 / 端口 / TCP 桥 / 无头操作 / 项目文件 / 配置）
 *   tools/  工具定义（按域分组）
 *
 * 配置：godotPath —— Godot 可执行文件完整路径，可选、面向用户。Godot 是便携
 *   exe，可能位于任意位置，因此插件作者不预设该路径。字段为 volatile，由 DSH
 *   投影到设置文档，浏览器半注册组合包页上的配置区。未设置时 Godot 相关工具
 *   回退到从 PATH 解析 `godot`。工具参数 godot_path 优先级最高。
 */

import Schema from '@deepseek-ai/schemastery'
import { fileURLToPath } from 'node:url'
import { createRuntime } from './lib/runtime.mjs'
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


  for (let i = 0; i < defs.length; i++) {
    const def = defs[i]
    ctx.effect(function () {
      try {
        return tools.register(def)
      } catch (e) {
        // One tool failing to register must not take the whole plugin down.
        try { ctx.logger.warn('[dsh-godot-bridge] tool registration failed for ' + def.name + ': ' + String((e && e.message) || e)) } catch (e2) {}
        return function () {}
      }
    })
  }
}

