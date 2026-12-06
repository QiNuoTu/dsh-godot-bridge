/**
 * godot-bridge — 能力激活层
 * ==========================
 * 决定「Godot 相关内容何时进入上下文」。两件事放进同一个模块，因为它们是
 * 同一个判断的两面，必须共享同一份状态：
 *
 *   1. **约束与知识**：有 `skills` 服务就把随包技能注册成按需加载的 runtime
 *      skill——`godot-bridge`（工具操作契约）与 `godot-4-development`（上游
 *      知识包，见 lib/skills.mjs），并撤销 runtime 预注册的常驻小节；没有
 *      该服务则保持常驻（不退化）。
 *   2. **工具**：18 个 `godot_*` 工具只在技能加载成功之后才对模型可见
 *      （`ctx.tools.register(def, { when })`）。否则无关任务每轮都在为一整套
 *      工具 schema 付费——那是比提示词大一个量级的开销。
 *
 * 安全底线：**宁可全量暴露，也绝不把插件锁死**。任何一项前置条件不成立
 * （skills 服务缺失、skill 注册失败、`skill` 工具不可见、skill 注册成功但
 * **加载**失败），门禁一律解除并恢复常驻小节，回到「工具始终可见」的老行为。
 * 门禁是优化，不是功能前提——这四条里最后一条最容易被忽略，因为目录里
 * 明明看得见那一行描述，只有真去加载才会暴露问题。
 *
 * 与官方 `@deepseek-ai/dsh-tool-office` 同一套做法：加载 skill 才放工具，
 * 未加载时调用返回 UNKNOWN_TOOL。
 */

/** 记录在请求头里的工具名，用于 resume/fork 后恢复激活状态。 */
const HEADER_TOOL_PREFIX = 'godot_'

/**
 * 创建一个激活控制器。
 *
 * @param {object} ctx    DSH 插件上下文
 * @param {object} opts   { skills, primarySkill?, dropResidentSections, restoreResidentSections, toolNames }
 *                        skills 是随包技能数组（见 lib/skills.mjs）；第一个（或
 *                        primarySkill 指定的那个）承载工具操作契约，门禁以它为
 *                        准——它加载失败就解除门禁，附加技能失败则不影响。
 * @returns {{ when: Function, isGated: Function, isUnlocked: Function }}
 */
export function createActivation(ctx, opts) {
  // 允许单技能调用：{ skill } 是只装一个技能时的简写。
  const skillList = Array.isArray(opts.skills) ? opts.skills : [opts.skill]
  const primary = opts.primarySkill !== undefined
    ? opts.primarySkill
    : (skillList[0] ? skillList[0].name : undefined)
  const gateNames = new Set()
  for (const entry of skillList) {
    if (entry && typeof entry.name === 'string') gateNames.add(entry.name)
  }

  const dropResidentSections = typeof opts.dropResidentSections === 'function'
    ? opts.dropResidentSections
    : function () {}
  const restoreResidentSections = typeof opts.restoreResidentSections === 'function'
    ? opts.restoreResidentSections
    : function () {}
  const toolNames = new Set(opts.toolNames || [])

  // 已成功注册 skill：只有到这一步，「未加载就藏工具」才是安全的。
  let armed = false
  const marked = new WeakSet()

  function warn(message) {
    try { ctx.logger.warn('[dsh-godot-bridge] ' + message) } catch (e) {}
  }

  function unlock(agent) {
    if (agent) marked.add(agent)
  }

  // ── 1. 注册按需 skill（可选注入：服务缺失时保留常驻小节）──────────────
  // `skills` 绝不能写进入口的 inject 数组：硬依赖会让未挂
  // @deepseek-ai/dsh-skill 的部署整行插件静默不加载。
  try {
    ctx.inject(['skills'], function (cctx) {
      const skills = cctx.skills
      if (!skills || typeof skills.register !== 'function') return
      let primaryRegistered = false
      for (const entry of skillList) {
        if (!entry || typeof entry.name !== 'string' || entry.name.length === 0) continue
        try {
          ctx.effect(function () {
            return skills.register(entry)
          })
          if (entry.name === primary) primaryRegistered = true
        } catch (e) {
          warn('skill registration failed for "' + entry.name + '": ' + String((e && e.message) || e))
        }
      }
      // 只有承载工具契约的主技能注册成功，才敢撤掉常驻小节并启用门禁。
      if (primaryRegistered) {
        armed = true
        dropResidentSections()
      }
    })
  } catch (e) {}

  // ── 2. skill 工具的加载结果 ──────────────────────────────────────────────
  try {
    ctx.on('tools/result', function (exec, result) {
      if (!exec || exec.name !== 'skill') return
      const args = exec.arguments
      if (!args || typeof args !== 'object' || typeof args.name !== 'string') return
      if (!gateNames.has(args.name)) return

      // 加载失败。**注册成功不代表能加载**：正文缺必填字段时，宿主在加载
      // 路径的校验里就抛错（例如 source 必须是字符串），catalog 里却照旧
      // 看得见这一行。主技能失败必须解除门禁——否则 17 个工具永远进不了
      // schema，而模型又加载不了能放行它们的东西，插件就此锁死。
      // 附加技能（纯知识）失败不解除门禁：工具的安全性不依赖它们。
      if (result && result.isError) {
        if (args.name === primary) {
          armed = false
          restoreResidentSections()
        }
        return
      }

      if (exec.agent) unlock(exec.agent)
    })
  } catch (e) {}

  // ── 3. 用户 `/godot-bridge` 直调 → 同样解锁（不经过 skill 工具）─────────
  try {
    ctx.inject(['agents'], function (cctx) {
      try {
        cctx.on('session/event', function (session, event) {
          if (!event || event.type !== 'user/message') return
          const source = event.data && event.data.source
          if (!source || source.kind !== 'skill-invocation' || !gateNames.has(source.name)) return
          const agent = cctx.agents.get(session.id)
          if (agent && agent.session === session) unlock(agent)
        })
      } catch (e) {}
    })
  } catch (e) {}

  // ── 4. agent 销毁 → 释放标记 ────────────────────────────────────────────
  try {
    ctx.on('agent/disposed', function (payload) {
      if (payload && payload.agent) marked.delete(payload.agent)
    })
  } catch (e) {}

  /**
   * `skill` 工具此刻对模型可见吗？不可见就意味着模型没有任何办法加载
   * skill——此时必须解除门禁，否则工具永远不会出现。
   *
   * 探测双路：带 scope 的查询是官方写法（`ctx.tools.get(name, scope, toolSet)`
   * 用于条件提示词），不同版本对第二参数的接受形态不完全一致，因此再退回
   * 无 scope 查询。任一路看到即视为可见；都看不到就解除门禁——这个方向的
   * 误判只会少省 token，反方向会让插件变砖。
   */
  let skillVisibleCache = null
  function skillToolVisible(agent) {
    if (skillVisibleCache === true) return true
    const seen = probeSkillTool(agent)
    if (seen) skillVisibleCache = true
    return seen
  }

  function probeSkillTool(agent) {
    if (!ctx.tools || typeof ctx.tools.get !== 'function') return false
    try {
      if (ctx.tools.get('skill', agent) !== undefined) return true
    } catch (e) {}
    try {
      return ctx.tools.get('skill') !== undefined
    } catch (e) {
      return false
    }
  }

  /**
   * resume / fork 后内存标记已丢，但原生请求头保留了此前的工具声明。
   * 照着它恢复激活状态，避免跨会话恢复时工具凭空消失。
   */
  function recalledByHeader(agent) {
    try {
      const session = agent.session
      if (!session || typeof session.requestHeader !== 'function') return false
      const header = session.requestHeader()
      const tools = header && header.tools
      if (!tools || typeof tools.some !== 'function') return false
      for (const entry of tools) {
        if (entry && toolNames.has(entry.name)) return true
        if (entry && typeof entry.name === 'string' && entry.name.startsWith(HEADER_TOOL_PREFIX)) return true
      }
      return false
    } catch (e) {
      return false
    }
  }

  /**
   * 单步激活条件。返回 true 时工具进入本步的 schema。
   *
   * @param {object} context ToolActivationContext（agent / modelSelection / signal）
   * @returns {boolean}
   */
  function when(context) {
    if (!armed) return true
    const agent = context && context.agent
    // 诊断装配没有 agent；无从判断归属时不做限制。
    if (!agent) return true
    if (!skillToolVisible(agent)) return true
    if (marked.has(agent)) return true
    if (recalledByHeader(agent)) return true
    return false
  }

  return {
    when: when,
    /** 门禁是否真的生效（skills 可用）。未生效时工具始终可见。 */
    isGated: function () { return armed },
    /** 该 agent 是否已解锁（诊断用）。 */
    isUnlocked: function (agent) { return marked.has(agent) },
  }
}
