// 能力激活：约束与工具可见性共用一个判断。
//
// 背景：插件曾把 4 段「怎么驱动 Godot」的约束常驻注入 system prompt，12 个
// 工具 schema 也始终挂在模型的每一步。两者在无关任务里都是纯开销。现在：
//
//   - 有 `skills` 服务 → 注册 runtime skill `godot-bridge`，撤销常驻小节，
//     并且 12 个工具只在 skill 加载成功后才对该 agent 可见。
//   - 没有该服务（或注册失败）→ 常驻小节 + 工具始终可见，行为与旧版一致。
//
// 0.3 起可见性不再是「每步问一次条件」（`register(tool, { when })` 已移除），
// 而是「状态变化时推一份名单」：`AgentToolRegistry.set(agent, names)`。因此
// 这里测的是**推送出去的名单**——对每个 agent 推了哪些名字、什么时候推。
// 推送漏一次，那个 agent 就一个工具都看不见，所以「兜底」测试比原来更要紧。
//
// 运行：node --test scripts/test/activation.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createActivation } from '../../plugin/lib/activation.mjs'
import { createRuntime } from '../../plugin/lib/runtime.mjs'
import { PROMPT_SECTIONS, SKILL } from '../../plugin/lib/constants.mjs'
import { bundledSkills } from '../../plugin/lib/skills.mjs'

const AGENT = { id: 'a1', name: 'agent-a', session: { requestHeader: () => undefined } }
const TOOL_NAMES = ['godot_run_project', 'godot_command']

/**
 * 最小 DSH 上下文：实现 runtime 与 activation 真正触碰到的服务。
 * 通过 options 切换「宿主有什么」的每种组合。
 */
function harness(options = {}) {
  const sections = []
  const warnings = []
  const registrations = []
  const handlers = new Map()
  const effects = []
  // 关键观测点：activation 推给注册表的名单（相当于 AgentToolRegistry.set）。
  const published = new Map()

  const skills = options.skills === false
    ? undefined
    : {
        register(skill) {
          if (options.registerThrows) throw new Error('registry unavailable')
          registrations.push(skill)
          return () => {}
        },
      }

  const agents = {
    get() { return options.agentForInvocation },
    list() { return options.liveAgents ?? [] },
  }

  const ctx = {
    subprocess: {
      async resolveExecutable() { return 'godot' },
      spawn() { throw new Error('spawn is not expected in these tests') },
    },
    timeout: () => Promise.resolve(),
    fs: {},
    sandboxPolicy: null,
    logger: { warn: (m) => warnings.push(String(m)) },
    skills,
    agents,
    tools: {
      get(name) {
        if (options.skillToolVisible === false) return undefined
        return name === 'skill' ? { name: 'skill' } : undefined
      },
    },
    systemPrompt: {
      section(entry) {
        sections.push(entry.name)
        return () => {
          const i = sections.indexOf(entry.name)
          if (i >= 0) sections.splice(i, 1)
        }
      },
    },
    effect(fn) {
      const disposer = fn()
      effects.push(disposer)
      return () => {
        if (typeof disposer === 'function') disposer()
      }
    },
    inject(deps, cb) {
      if (deps.includes('configEditor')) return
      // 真实 cordis 的子 ctx 继承所有方法（on / effect / inject），这里用
      // 原型链复现：子 ctx 多出的只是那一个服务。
      if (deps.includes('skills') && skills !== undefined) {
        const child = Object.create(ctx)
        child.skills = skills
        cb(child)
        return
      }
      if (deps.includes('agents') && options.withAgents) {
        const child = Object.create(ctx)
        child.agents = agents
        cb(child)
      }
    },
    on(event, handler) {
      const list = handlers.get(event) ?? []
      list.push(handler)
      handlers.set(event, list)
      return () => {}
    },
    emit(event, ...args) {
      for (const handler of handlers.get(event) ?? []) handler(...args)
    },
  }

  return { ctx, sections, warnings, registrations, handlers, effects, published }
}

function build(options = {}) {
  const h = harness(options)
  const rt = createRuntime(h.ctx, { godotPath: '' }, { assetDir: '.' })
  const dropped = { count: 0 }
  const restored = { count: 0 }
  const bundled = bundledSkills()
  const activation = createActivation(h.ctx, {
    skills: bundled,
    primarySkill: SKILL.name,
    dropResidentSections() {
      dropped.count += 1
      rt.dropResidentSections()
    },
    restoreResidentSections() {
      restored.count += 1
      rt.restoreResidentSections()
    },
    toolNames: TOOL_NAMES,
    publish(agent, names) {
      h.published.set(agent, names)
    },
  })
  const namesOf = (agent) => h.published.get(agent)
  return { ...h, rt, activation, dropped, restored, bundled, namesOf, emit: h.ctx.emit.bind(h.ctx) }
}

// ── 约束的投递路径 ─────────────────────────────────────────────────────────

test('有 skills：注册两个随包技能，并撤销 4 段常驻小节', () => {
  const { sections, registrations, activation, dropped } = build()

  assert.equal(registrations.length, 2, '应注册工具契约与上游知识两个技能')
  assert.deepEqual(registrations.map((s) => s.name), ['godot-bridge', 'godot-4-development'])
  for (const skill of registrations) {
    assert.match(skill.name, /^[a-z0-9]+(?:-[a-z0-9]+)*$/, 'name 必须是 kebab-case')
    assert.equal(typeof skill.source, 'string', '加载路径的校验要求 source 是字符串')
    assert.ok(skill.description.length > 0, 'catalog 依赖 description')
  }
  assert.ok(registrations[0].content.length > 2000, '工具契约要完整（含四条硬规则）')
  assert.ok(registrations[0].content.length < 4000, '工具契约不该反过来膨胀')
  // 知识包已拆成「主文件 + references」，主文件只留必读章节与索引。
  assert.ok(registrations[1].content.length > 3000, '主文件仍要含核心概念与渲染器选型')
  assert.ok(registrations[1].content.length < 6000, '20 个领域与阶段性章节应已移出主文件')
  assert.deepEqual(sections, [], 'skill 接管后不应再有常驻小节')
  assert.equal(dropped.count, 1)
  assert.equal(activation.isGated(), true)
})

test('没有 skills：保留 4 段常驻小节，且门禁不启用', () => {
  const { sections, registrations, activation, emit, namesOf } = build({ skills: false })

  assert.equal(registrations.length, 0)
  assert.deepEqual(sections, PROMPT_SECTIONS.map((s) => s.name))
  assert.equal(activation.isGated(), false)
  assert.equal(activation.visible(AGENT), true, '门禁未启用时工具必须可见')
  emit('agent/created', { agent: AGENT })
  assert.deepEqual(namesOf(AGENT), TOOL_NAMES, '没有门禁时推送的必须是全量名单')
})

test('skill 注册失败：回退到常驻小节、门禁不启用、留下可诊断告警', () => {
  const { sections, registrations, warnings, activation } = build({ registerThrows: true })

  assert.equal(registrations.length, 0)
  assert.deepEqual(sections, PROMPT_SECTIONS.map((s) => s.name), '注册失败时必须保住常驻小节')
  assert.equal(activation.isGated(), false)
  assert.equal(activation.visible(AGENT), true)
  assert.ok(warnings.some((w) => w.includes('skill registration failed')), '失败要有可诊断的告警')
})

// ── 工具门禁 ───────────────────────────────────────────────────────────────

test('skill 未加载：agent 拿到空名单，godot_* 工具对它不可见', () => {
  const { activation, emit, namesOf } = build()

  emit('agent/created', { agent: AGENT })
  assert.deepEqual(namesOf(AGENT), [], '门禁生效且未解锁 → 空名单')
  assert.equal(activation.visible(AGENT), false)
})

test('模型成功加载 skill：该 agent 的名单立刻恢复全量', () => {
  const { activation, emit, namesOf } = build()

  emit('agent/created', { agent: AGENT })
  emit('tools/result', { agent: AGENT, name: 'skill', arguments: { name: 'godot-bridge' } }, { isError: false })
  assert.equal(activation.isUnlocked(AGENT), true)
  assert.deepEqual(namesOf(AGENT), TOOL_NAMES, '解锁后必须把工具推回名单')
  assert.equal(activation.visible(AGENT), true)
})

test('加载别的 skill：不解锁', () => {
  const { activation, emit, namesOf } = build()

  emit('agent/created', { agent: AGENT })
  emit('tools/result', { agent: AGENT, name: 'skill', arguments: { name: 'office-docx' } }, { isError: false })
  assert.deepEqual(namesOf(AGENT), [], '别的 skill 不解锁 godot 工具')

  emit('tools/result', { agent: AGENT, name: 'godot_run_project', arguments: {} }, { isError: false })
  assert.deepEqual(namesOf(AGENT), [], '非 skill 工具的结果不解锁')
  assert.equal(activation.visible(AGENT), false)
})

test('加载失败：立刻解除门禁并恢复常驻小节（注册成功 ≠ 能加载）', () => {
  const { sections, activation, emit, restored, namesOf } = build()

  assert.deepEqual(sections, [], '注册成功后常驻小节已撤离')
  emit('agent/created', { agent: AGENT })
  assert.deepEqual(namesOf(AGENT), [], '加载前工具不可见')

  // 真实宿主在加载路径的校验里抛错，工具结果带回这个错误。
  emit(
    'tools/result',
    { agent: AGENT, name: 'skill', arguments: { name: 'godot-bridge' } },
    { isError: true, content: [{ type: 'text', text: 'loaded skill "godot-bridge" source must be a string' }] },
  )

  assert.equal(activation.isGated(), false, '加载失败必须解除门禁，否则插件锁死')
  assert.deepEqual(namesOf(AGENT), TOOL_NAMES, '工具必须立刻回到名单')
  assert.equal(activation.visible(AGENT), true)
  assert.deepEqual(sections, PROMPT_SECTIONS.map((s) => s.name), '常驻小节必须回来，约束不能凭空消失')
  assert.equal(restored.count, 1)
})

test('skill 定义必须带字符串 source：缺了它注册能过、加载必挂', () => {
  assert.equal(typeof SKILL.source, 'string', 'validateDefinition 要求 source 是字符串')
  assert.ok(SKILL.source.length > 0)
})

// ── 两个技能的协作 ─────────────────────────────────────────────────────────

test('加载上游知识技能同样放行工具，不必先加载工具契约', () => {
  const { activation, emit, namesOf } = build()

  emit('agent/created', { agent: AGENT })
  emit('tools/result', { agent: AGENT, name: 'skill', arguments: { name: 'godot-4-development' } }, { isError: false })
  assert.equal(activation.isUnlocked(AGENT), true)
  assert.deepEqual(namesOf(AGENT), TOOL_NAMES)
})

test('上游知识技能加载失败不解除门禁：工具安全性不依赖它', () => {
  const { activation, emit, sections, namesOf } = build()

  emit('agent/created', { agent: AGENT })
  emit('tools/result', { agent: AGENT, name: 'skill', arguments: { name: 'godot-4-development' } }, { isError: true })

  assert.equal(activation.isGated(), true, '主技能没失败，门禁应继续生效')
  assert.deepEqual(namesOf(AGENT), [], '工具仍不可见')
  assert.deepEqual(sections, [], '不该恢复常驻小节')
})

test('用户直调上游知识技能也放行', () => {
  const session = { id: 's2', requestHeader: () => undefined }
  const agent = { name: 'agent-c', session }
  const { activation, emit } = build({ withAgents: true, agentForInvocation: agent })

  emit('session/event', session, {
    type: 'user/message',
    data: { source: { kind: 'skill-invocation', name: 'godot-4-development' } },
  })

  assert.equal(activation.isUnlocked(agent), true)
})

test('合入的上游技能：来源、许可证、原文都随包保留', async () => {
  const { bundled } = build()
  const dev = bundled.find((s) => s.name === 'godot-4-development')
  assert.ok(dev, '应随包提供 godot-4-development')
  assert.equal(dev.source, 'dsh-godot-skill', 'source 应标明上游项目')
  assert.match(dev.metadata.upstream, /akira399\/dsh-godot-skill/)
  assert.equal(dev.metadata.license, 'MIT')
  assert.equal(typeof dev.whenToUse, 'string', 'frontmatter 的 whenToUse 应被解析出来')
  assert.ok(dev.content.includes('# Godot 4 游戏开发技能'), '上游原文必须完整保留')
  assert.ok(dev.content.startsWith('>'), '本插件追加的适配说明在正文之前')

  // MIT 要求随分发保留版权声明与许可文本。
  const licenseUrl = new URL('../../plugin/skills/godot-4-development/LICENSE', import.meta.url)
  const { readFileSync, existsSync } = await import('node:fs')
  assert.ok(existsSync(licenseUrl), '许可证必须随目录一起分发')
  assert.match(readFileSync(licenseUrl, 'utf8'), /Copyright \(c\) 2026 akira399/)
})

test('20 个领域 + 4 份通用参考拆进 references/，主文件只留索引', async () => {
  const { bundled } = build()
  const dev = bundled.find((s) => s.name === 'godot-4-development')
  assert.match(dev.content, /references\/4\.4-2d-physics\.md/, '主文件应给出领域文件路径')
  assert.match(dev.content, /references\/4\.20-misc\.md/)
  assert.match(dev.content, /references\/g5-workflow\.md/, '阶段性章节也要有指引')

  const { readdirSync, readFileSync } = await import('node:fs')
  const refDir = new URL('../../plugin/skills/godot-4-development/references/', import.meta.url)
  const files = readdirSync(refDir).filter((f) => f.endsWith('.md')).sort()

  const domains = files.filter((f) => /^4\.\d+-/.test(f))
  const general = files.filter((f) => /^g\d+-/.test(f))
  assert.equal(domains.length, 20, '应有 20 个领域文件，实际 ' + domains.length)
  assert.deepEqual(general, ['g2-project-layout.md', 'g5-workflow.md', 'g6-node-selection.md', 'g7-templates.md'])

  let total = 0
  for (const f of files) {
    const text = readFileSync(new URL(f, refDir), 'utf8')
    assert.match(text, /^# (\d|g?\d)\.?/m, f + ' 缺少标题')
    assert.ok(text.length > 200, f + ' 内容过短（' + text.length + ' 字符）')
    assert.ok(text.length < 4000, f + ' 单文件过大（' + text.length + ' 字符），应再拆')
    total += text.length
  }
  assert.ok(total > 16000, '参考正文总量不该比拆分前少，实际 ' + total)
})

test('skill 工具本身不可见：门禁必须解除，否则插件变砖', () => {
  const { activation, emit, namesOf } = build({ skillToolVisible: false })

  assert.equal(activation.isGated(), true, 'skill 注册成功，门禁逻辑是启用的')
  emit('agent/created', { agent: AGENT })
  assert.deepEqual(namesOf(AGENT), TOOL_NAMES, '但模型无法加载 skill，工具必须直接可见')
})

test('诊断装配没有 agent：不做限制', () => {
  const { activation } = build()
  assert.equal(activation.visible(undefined), true)
  assert.equal(activation.visible(null), true)
})

test('resume / fork 后内存标记丢失：靠请求头里的 godot_* 声明恢复', () => {
  const { activation, emit, namesOf } = build()
  const resumed = {
    id: 'a9',
    session: {
      requestHeader: () => ({ tools: [{ name: 'godot_run_project' }, { name: 'read' }] }),
    },
  }
  emit('agent/created', { agent: resumed })
  assert.deepEqual(namesOf(resumed), TOOL_NAMES, '请求头里已有 godot_* 声明 → 名单恢复全量')
})

test('请求头只有非 godot 工具：不恢复激活', () => {
  const { activation, emit, namesOf } = build()
  const resumed = {
    id: 'a10',
    session: { requestHeader: () => ({ tools: [{ name: 'read' }, { name: 'shell' }] }) },
  }
  emit('agent/created', { agent: resumed })
  assert.deepEqual(namesOf(resumed), [])
  assert.equal(activation.visible(resumed), false)
})

test('用户 /godot-bridge 直调：不经过 skill 工具也解锁', () => {
  const session = { id: 's1', requestHeader: () => undefined }
  const agent = { id: 'b1', name: 'agent-b', session }
  const { activation, emit, namesOf } = build({ withAgents: true, agentForInvocation: agent })

  emit('agent/created', { agent })
  emit('session/event', session, {
    type: 'user/message',
    data: { source: { kind: 'skill-invocation', name: 'godot-bridge' } },
  })

  assert.equal(activation.isUnlocked(agent), true)
  assert.deepEqual(namesOf(agent), TOOL_NAMES)
})

test('agent 销毁后标记释放：新 agent 不会被旧状态带过门禁', () => {
  const { activation, emit, namesOf } = build()

  emit('agent/created', { agent: AGENT })
  emit('tools/result', { agent: AGENT, name: 'skill', arguments: { name: 'godot-bridge' } }, { isError: false })
  assert.equal(activation.visible(AGENT), true)

  emit('agent/disposed', { agent: AGENT })
  assert.equal(activation.visible(AGENT), false)
})

test('插件加载时已存在的 agent：靠 agents.list() 补推名单', () => {
  const existing = { id: 'c1', session: { requestHeader: () => undefined } }
  const { emit, namesOf } = build({ withAgents: true, liveAgents: [existing] })

  // 加载即补推：门禁生效且未解锁 → 空名单（若漏推，这个 agent 会永远没有工具）。
  assert.deepEqual(namesOf(existing), [])
  emit('tools/result', { agent: existing, name: 'skill', arguments: { name: 'godot-bridge' } }, { isError: false })
  assert.deepEqual(namesOf(existing), TOOL_NAMES)
})

test('未收到 agent/created 时，首次工具结果也能把名单推出去（兜底）', () => {
  const { emit, namesOf } = build()

  emit('tools/result', { agent: AGENT, name: 'skill', arguments: { name: 'godot-bridge' } }, { isError: false })
  assert.deepEqual(namesOf(AGENT), TOOL_NAMES, '解锁必须立刻推送，不依赖之前是否收到过 created')
})

// ── 正文内容 ───────────────────────────────────────────────────────────────

test('skill 正文覆盖四条约束，且不替作者向用户喊话', () => {
  const text = SKILL.content
  for (const needle of ['signal 11', 'godot_set_engine_path', 'debugger_trace', 'taskkill']) {
    assert.ok(text.includes(needle), `正文缺关键约束: ${needle}`)
  }
  assert.ok(!/update is available|new version|changelog/i.test(text), '正文不应替作者向用户喊话')
})
