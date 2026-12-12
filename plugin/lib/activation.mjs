/**
 * godot-bridge — 能力激活层（DSH 0.3 版）
 * ========================================
 * 决定「Godot 相关内容何时进入上下文」。两件事放进同一个模块，因为它们是
 * 同一个判断的两面，必须共享同一份状态：
 *
 *   1. **约束与知识**：有 `skills` 服务就把随包技能注册成按需加载的 runtime
 *      skill——`godot-bridge`（工具操作契约）与 `godot-4-development`（上游
 *      知识包，见 lib/skills.mjs），并撤销 runtime 预注册的常驻小节；没有
 *      该服务则保持常驻（不退化）。
 *   2. **工具**：12 个 `godot_*` 工具只在技能加载成功之后才对模型可见。
 *      否则无关任务每轮都在为一整套工具 schema 付费——那是比提示词大一个
 *      量级的开销。
 *
 * 0.3 的可见性模型与 0.2 根本不同：`ctx.tools.register(tool, { when })` 里的
 * 单步激活条件已随 `ResolvedToolSet` / `ToolActivationContext` 一起移除
 * （见官方 docs/upgrade-guide/v0.2.3-alpha.2/tool-registry-roots）。替代写法是
 * `AgentToolRegistry`：把工具注册进这个独立注册表，再用 `set(agent, names)`
 * 逐个 agent 声明它当下能看到哪些工具；入口把它 `include()` 进 `ctx.tools`。
 * 于是「按 agent 收窄」这件事从「每步问一次条件」变成「状态变化时推一次
 * 名单」——本模块负责的正是那份状态。
 *
 * 安全底线：**宁可全量暴露，也绝不把插件锁死**。任何一项前置条件不成立
 * （skills 服务缺失、skill 注册失败、`skill` 工具不可见、skill 注册成功但
 * **加载**失败），名单一律回到「全部工具」，退回「工具始终可见」的老行为。
 * 门禁是优化，不是功能前提——这四条里最后一条最容易被忽略，因为目录里
 * 明明看得见那一行描述，只有真去加载才会暴露问题。
 *
 * 与官方 `@deepseek-ai/dsh-tool-web` 的 readiness 同一套做法：名单在
 * `agent/created`、会话事件、技能加载结果、服务就绪时各推一次，
 * 并对插件加载时已存在的 agent 补推一次（`ctx.agents.list()`）。
 */

/** 记录在请求头里的工具名，用于 resume/fork 后恢复激活状态。 */
const HEADER_TOOL_PREFIX = 'godot_'

/**
 * 创建一个激活控制器。
 *
 * @param {object} ctx    DSH 插件上下文
 * @param {object} opts   {
 *   skills, primarySkill?, dropResidentSections, restoreResidentSections,
 *   toolNames, publish,
 * }
 *                        skills 是随包技能数组（见 lib/skills.mjs）；第一个（或
 *                        primarySkill 指定的那个）承载工具操作契约，门禁以它为
 *                        准——它加载失败就解除门禁，附加技能失败则不影响。
 *                        toolNames 是本插件注册进 AgentToolRegistry 的全部工具
 *                        名（顺序即名单顺序）；publish(agent, names) 由入口提供，
 *                        内部就是 `registry.set(agent, names)`。
 * @returns {{ visible: Function, isGated: Function, isUnlocked: Function, sync: Function, syncAll: Function }}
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
  const toolNames = Array.isArray(opts.toolNames) ? opts.toolNames.slice() : []
  const toolNameSet = new Set(toolNames)
  const publish = typeof opts.publish === 'function'
    ? opts.publish
    : function () {}

  // 已成功注册 skill：只有到这一步，「未加载就藏工具」才是安全的。
  let armed = false
  const marked = new WeakSet()
  // 已经推过名单的存活 agent。WeakSet 无法遍历，同步全体时需要这份强引用；
  // agent 销毁时（agent/disposed）移除，不会长期持有。
  const known = new Set()
  let closed = false

  function warn(message) {
    try { ctx.logger.warn('[dsh-godot-bridge] ' + message) } catch (e) {}
  }

  function unlock(agent) {
    if (agent) marked.add(agent)
  }

  /**
   * 该 agent 此刻应当看到哪些工具名。
   *
   * 空数组表示「门禁生效，且这个 agent 还没资格用工具」。任何一路前置判断
   * 拿不到答案都返回全量——这个方向的误判只多花 token，反方向会让插件变砖。
   */
  function visibleNames(agent) {
    if (!armed) return toolNames
    if (!agent) return toolNames
    if (!skillToolVisible(agent)) return toolNames
    if (marked.has(agent)) return toolNames
    if (recalledByHeader(agent)) return toolNames
    return []
  }

  /** 该 agent 现在是否看得到 godot 工具（诊断与测试用；生产路径走 publish）。 */
  function visible(agent) {
    return visibleNames(agent).length > 0
  }

  /** 把某个 agent 的名单推给注册表。幂等：同一状态重复推送无副作用。 */
  function sync(agent) {
    if (closed || !agent) return
    known.add(agent)
    try {
      publish(agent, visibleNames(agent))
    } catch (e) {
      warn('tool visibility update failed for agent ' + String((agent && agent.id) || '?') + ': ' + String((e && e.message) || e))
    }
  }

  /** 状态整体翻面（门禁启用/解除）后，给所有已知 agent 重推一次。 */
  function syncAll() {
    for (const agent of known) sync(agent)
  }

  /**
   * `skill` 工具此刻对模型可见吗？不可见就意味着模型没有任何办法加载
   * skill——此时必须解除门禁，否则工具永远不会出现。
   *
   * 探测双路：带 scope 的查询是官方写法（`ctx.tools.get(name, scope)`），
   * 不同版本对第二参数的接受形态不完全一致，因此再退回无 scope 查询。
   * 任一路看到即视为可见；都看不到就解除门禁——这个方向的误判只会少省
   * token，反方向会让插件变砖。
   *
   * 这一段**必须留在下面几处 `ctx.inject` 之前**：`ctx.inject` 是同步执行的，
   * 而 `let skillVisibleCache` 落在它后面就会在首次注入时砸进 TDZ。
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
        if (entry && toolNameSet.has(entry.name)) return true
        if (entry && typeof entry.name === 'string' && entry.name.startsWith(HEADER_TOOL_PREFIX)) return true
      }
      return false
    } catch (e) {
      return false
    }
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
      // 门禁刚启用：已存在的 agent 立刻按门禁收紧（此前的推送是「全量」）。
      syncAll()
    })
  } catch (e) {}

  // ── 2. skill 工具的加载结果 ──────────────────────────────────────────────
  try {
    ctx.on('tools/result', function (exec, result) {
      try {
        if (!exec || !exec.agent) return
        if (exec.name !== 'skill') {
          // 兜底：任何一次工具结果都把该 agent 的名单推进一次。若某个部署里
          // agent/created 没有被我们收到，这里能在首次工具调用前把状态对齐。
          sync(exec.agent)
          return
        }
        const args = exec.arguments
        if (!args || typeof args !== 'object' || typeof args.name !== 'string') return
        if (!gateNames.has(args.name)) return

        // 加载失败。**注册成功不代表能加载**：正文缺必填字段时，宿主在加载
        // 路径的校验里就抛错（例如 source 必须是字符串），catalog 里却照旧
        // 看得见这一行。主技能失败必须解除门禁——否则 12 个工具永远进不了
        // schema，而模型又加载不了能放行它们的东西，插件就此锁死。
        // 附加技能（纯知识）失败不解除门禁：工具的安全性不依赖它们。
        if (result && result.isError) {
          if (args.name === primary) {
            armed = false
            restoreResidentSections()
            syncAll()
          }
          return
        }

        unlock(exec.agent)
        sync(exec.agent)
      } catch (e) {
        warn('skill result handling failed: ' + String((e && e.message) || e))
      }
    })
  } catch (e) {}

  // ── 3. 会话事件：用户 `/godot-bridge` 直调，以及未创建时补同步 ───────────
  try {
    ctx.inject(['agents'], function (cctx) {
      try {
        cctx.on('session/event', function (session, event) {
          try {
            const agent = cctx.agents.get(session.id)
            if (!agent || agent.session !== session) return
            if (event && event.type === 'user/message') {
              const source = event.data && event.data.source
              if (source && source.kind === 'skill-invocation' && gateNames.has(source.name)) unlock(agent)
            }
            sync(agent)
          } catch (e) {}
        })
      } catch (e) {}
      // 插件加载时已经存在的 agent：官方 readiness 同款补推。
      try {
        const live = typeof cctx.agents.list === 'function' ? cctx.agents.list() : []
        for (const agent of live) sync(agent)
      } catch (e) {}
    })
  } catch (e) {}

  // ── 4. agent 生命周期：创建即推名单，销毁即释放 ────────────────────────
  // `AgentToolRegistry` 对每个 agent 只认 `set()` 声明过的名字：漏推一次，
  // 那个 agent 就一个工具都看不见。因此创建、销毁、以及上面几处事件都会推。
  try {
    ctx.on('agent/created', function (payload) {
      try {
        sync(payload && payload.agent)
      } catch (e) {}
    })
  } catch (e) {}
  try {
    ctx.on('agent/disposed', function (payload) {
      try {
        const agent = payload && payload.agent
        if (!agent) return
        known.delete(agent)
        marked.delete(agent)
      } catch (e) {}
    })
  } catch (e) {}

  return {
    /** 该 agent 此刻是否看得到工具（诊断与测试用）。 */
    visible: visible,
    /** 门禁是否真的生效（skills 可用）。未生效时工具始终可见。 */
    isGated: function () { return armed },
    /** 该 agent 是否已解锁（诊断用）。 */
    isUnlocked: function (agent) { return marked.has(agent) },
    /** 重推单个 agent 的名单（诊断/修复用）。 */
    sync: sync,
    /** 重推所有已知 agent 的名单。 */
    syncAll: syncAll,
    /** 插件卸载后停止推送。 */
    close: function () { closed = true; known.clear() },
  }
}
