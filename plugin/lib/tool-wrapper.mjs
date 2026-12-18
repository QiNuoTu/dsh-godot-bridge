/**
 * godot-bridge — 工具定义包装层
 * =============================
 * 把遗留的 `{ type:'object', properties, required:[] }` 参数形状转换成官方
 * 的逐属性 map（`{ prop: { ..., required: true } }`），交给
 * @deepseek-ai/dsh-tools 的 defineTool 生成注册就绪的定义。
 *
 * 这层同时承担三件横切关注点，因此所有工具自动获得、无需各自重复：
 *   1. lossless-JSON 规范化 + **把改动回报给模型**（normalizeResult）
 *   2. 运行时工具的公共前置检查（ensureGameService）
 *   3. 异常兜底：任何工具抛错都变成 { error } 返回，不炸整个插件
 */

import { defineTool as defineToolOfficial } from '@deepseek-ai/dsh-tools'
import { normalizeResult } from './json.mjs'
import { renderResultBlocks } from './tool-output.mjs'

/**
 * 用给定运行时能力构造 defineTool。
 *
 * @param {object} rt createRuntime() 的返回值
 * @returns {Function} defineTool(opt) -> 官方工具定义
 */
export function makeDefineTool(rt) {
  return function defineTool(opt) {
    const parameters = {}
    const required = opt.required || []
    for (const key of Object.keys(opt.properties || {})) {
      const spec = Object.assign({}, opt.properties[key])
      if (required.includes(key)) spec.required = true
      parameters[key] = spec
    }
    const def = {
      name: opt.name,
      description: opt.description,
      parameters: parameters,
      output: {
        schema: { type: 'object', additionalProperties: true },
        render: function (_args, value) {
          return renderResultBlocks(value, { imageOutput: opt.imageOutput === true })
        },
      },
    }
    if (opt.timeoutMs) def.timeoutMs = opt.timeoutMs
    if (opt.runtime) {
      // 运行时工具（godot_command / godot_screenshot）共享一个公共前置：
      // 确保 9090 上有游戏应答，没有在跑时自愈式启动可推导的项目。
      // 静态/无头工具不选这一档——它们从不需要游戏进程。
      def.execute = async function (args, exec) {
        try {
          const guard = await rt.ensureGameService(args, exec)
          if (guard && guard.error) return normalizeResult(guard)
          return normalizeResult(await opt.execute(args, exec))
        } catch (e) {
          return { error: String((e && e.message) || e) }
        }
      }
    } else {
      def.execute = async function (args, exec) {
        try {
          return normalizeResult(await opt.execute(args, exec))
        } catch (e) {
          return { error: String((e && e.message) || e) }
        }
      }
    }
    return defineToolOfficial(def)
  }
}
