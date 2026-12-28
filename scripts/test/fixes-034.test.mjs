// 0.3.4 真实使用反馈修复：
//   1) eval 宽松预处理（:= → =、单行分号复合句拆行）+ 常见错误提示（冒号/括号等）；
//   2) 持久 scratch 字典跨 eval 共享（scratch / scratch_clear / scratch:{...} / scratch_keys）；
//   3) 精简工具与拆分短工具：godot_eval / godot_wait_frames，长描述收敛并指向 cheat sheet；
//   4) godot_command_spec({cheatsheet:true}) 返回 docs/cheatsheet.md 一页速查；
//   5) 截图前自动重置 Camera2D 平滑（reset_smoothing 默认 true；false 只提示）；
//   6) 默认超时自适应：eval 按代码规模、batch 按条目数、测试计划按步骤数。
//
// 运行：node --test scripts/test/fixes-034.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { createInteractionTools, evalFixHints, inferCommandTimeout } from '../../plugin/tools/interaction.mjs'
import {
  estimateBatchTimeoutMs,
  estimateEvalTimeoutMs,
  estimatePlanTimeoutMs,
} from '../../plugin/lib/timeouts.mjs'
import { readServerSource, extractFunction } from '../lib/server-source.mjs'

const GD = readServerSource().text
const SPEC = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
const ROOT = new URL('../../', import.meta.url)

function harness(reply, debugText = '') {
  const calls = []
  const rt = {
    async runGameCommand(command, params, timeoutMs) {
      calls.push({ command, params, timeoutMs })
      if (typeof reply === 'function') return reply(command, params, timeoutMs)
      if (reply !== undefined) return JSON.parse(JSON.stringify(reply))
      return { success: true, command, params }
    },
    async getWorkspaceRoot() { return '/workspace' },
    sleep() { return Promise.resolve() },
    debuggerTrapResult() { return null },
    peekDebugOutput() { return debugText },
  }
  const tools = createInteractionTools((o) => o, rt)
  return { tools, find: (name) => tools.find((t) => t.name === name), calls }
}

// ── 1. eval 宽松预处理与提示 ────────────────────────────────────────────────

test('eval 服务端有宽松预处理：:= 改 =、单行分号拆行、保留 strict 旧拒绝', () => {
  const body = extractFunction(GD, '_cmd_eval')
  assert.match(body, /_eval_lenient_source\(/)
  assert.match(body, /_eval_inline_compound_line\(/)
  assert.match(body, /single_line_compound/)
  assert.match(body, /auto_fixed/)
  assert.match(body, /auto_fixes/)
  assert.match(body, /scratch_clear/)
  assert.match(body, /_eval_scratch/)
  assert.match(body, /scratch_keys/)
  assert.match(body, /lenient/)

  const lenient = extractFunction(GD, '_eval_lenient_source')
  assert.match(lenient, /_eval_rewrite_colon_assign/)
  assert.match(lenient, /_eval_split_inline_compounds/)
  assert.match(lenient, /replaced ':=' with '='/)

  const rewrite = extractFunction(GD, '_eval_rewrite_colon_assign')
  assert.match(rewrite, /code\[i \+ 1\] == "="/)
  assert.match(rewrite, /quote/)
  assert.match(rewrite, /#/)

  const split = extractFunction(GD, '_eval_split_inline_compounds')
  assert.match(split, /kw_re\.compile/)
  assert.match(split, /elif ch2 == ";" and depth == 0/)
  assert.match(split, /out_lines\.append\(indent \+ segment\)/)

  const note = SPEC.commands.eval.notes.join(' ')
  assert.match(note, /auto_fixed/)
  assert.match(note, /scratch/)
  assert.match(note, /lenient:false/)
  assert.match(SPEC.commands.eval.keys.join(','), /scratch_clear/)
  assert.ok(SPEC.commands.eval.keys.includes('scratch'))
  assert.ok(SPEC.commands.eval.keys.includes('lenient'))
})

test('evalFixHints 覆盖冒号、括号/引号、:= Variant 与缩进错误', () => {
  assert.ok(evalFixHints('if x\n\treturn 1', 'Parse Error: Expected ":" after "if" condition.').some((s) => /Missing ':'/.test(s)))
  assert.ok(evalFixHints('return foo(1', 'Parse Error: Unclosed "(". ').some((s) => /Unbalanced brackets/.test(s)))
  assert.ok(evalFixHints('return [1, 2', 'Parse Error: Expected closing "]". ').some((s) => /Unbalanced brackets/.test(s)))
  assert.ok(evalFixHints('var x := d.get("k")', 'Parse Error: The variable type is being inferred from a Variant value.').some((s) => /Do not use :=/.test(s)))
  assert.ok(evalFixHints('if x:\n\treturn 1', 'Parse Error: Mixed use of tabs and spaces for indentation.').some((s) => /Indentation mixes/.test(s)))
})

test('eval 回执装饰：编译失败仍保留 parse_error 与 eval_fix，宽松失败附带 lenient_code', () => {
  const reply = {
    error: 'Failed to compile GDScript (error 43)',
    error_code: 43,
    user_code_start_line: 9,
    hint: 'Check these in order: ...',
    lenient_attempt: true,
    lenient_code: 'var x = d.get("k")',
  }
  const stderr = [
    'SCRIPT ERROR: Parse Error: The variable type is being inferred from a Variant value.',
    '   at: GDScript::reload (gdscript://x.gd:10)',
  ].join('\n')
  const h = harness(reply, stderr)
  h.find('godot_command') // ensure interaction tools available
  const rtTool = h.find('godot_eval')
  assert.ok(rtTool.properties.lenient, 'godot_eval 暴露 lenient')
  // 直接走 godot_command，避免 mock 缺少 debugOutputSince 时无法捕获 stderr；这里只验证 eval_fix 文本
  return h.find('godot_command').execute({ command: 'eval', params: { code: 'var x := d.get("k")' } }, { signal: undefined }).then((res) => {
    assert.match(String(res.eval_fix), /Do not use :=/)
    assert.match(String(res.hint), /Godot said: Parse Error:/)
    assert.equal(res.parse_error !== undefined, true)
    assert.ok(stderr.length > 0)
  })
})

// ── 2. 持久 scratch 字典 ────────────────────────────────────────────────────

test('godot_eval 透传 code/scratch/scratch_clear/lenient，并要求 code 非空', async () => {
  const h = harness({ success: true, result: 1, scratch_keys: ['hp'] })
  const tool = h.find('godot_eval')
  assert.ok(tool, '缺少 godot_eval 短工具')
  assert.ok(tool.properties.scratch, 'godot_eval 需要 scratch 参数')
  const bad = await tool.execute({ code: '   ' }, { signal: undefined })
  assert.match(String(bad.error), /code is required/)
  assert.equal(h.calls.length, 0)

  const res = await tool.execute({
    code: 'return scratch["hp"]',
    scratch: { hp: 7 },
    scratch_clear: true,
    lenient: false,
  }, { signal: undefined })
  assert.equal(h.calls.length, 1)
  assert.equal(h.calls[0].command, 'eval')
  assert.deepEqual(h.calls[0].params, { code: 'return scratch["hp"]', scratch: { hp: 7 }, scratch_clear: true, lenient: false })
  assert.equal(res.result, 1)
  assert.deepEqual(res.scratch_keys, ['hp'])

  const badScratch = await tool.execute({ code: 'return 1', scratch: [1, 2] }, { signal: undefined })
  assert.match(String(badScratch.error), /scratch must be an object/)
})

test('服务端把共享的 _eval_scratch 挂到 eval 包装节点并回传 scratch_keys', () => {
  assert.match(GD, /var scratch: Dictionary = \{\}/, 'EVAL_HEADER 提供 scratch 成员')
  assert.match(GD, /var _eval_scratch: Dictionary = \{\}/)
  assert.match(GD, /temp_node\.set\("scratch", _eval_scratch\)/, '同一字典按引用共享，写入跨 eval 保留')
  assert.match(GD, /scratch_keys/)
  const reset = extractFunction(GD, '_cmd_eval')
  assert.match(reset, /params\.get\("scratch_clear", false\)/)
  assert.match(reset, /not \(scratch_raw is Dictionary\)/)
})

// ── 3. 精简工具与短工具拆分 ──────────────────────────────────────────────────

test('短工具注册：godot_eval / godot_wait_frames 描述短、参数到位', async () => {
  const h = harness({ success: true, waited_frames: 2 })
  const ev = h.find('godot_eval')
  const wf = h.find('godot_wait_frames')
  assert.ok(ev && wf, '缺少短工具')
  assert.ok(ev.description.length < 700, 'godot_eval 描述应短')
  assert.ok(wf.description.length < 400, 'godot_wait_frames 描述应短')
  assert.match(ev.description, /scratch/)
  assert.match(wf.description, /frames/)
  assert.deepEqual(wf.properties.frame_type.enum, ['render', 'physics'])

  const bad = await wf.execute({ frames: -1 }, { signal: undefined })
  assert.match(String(bad.error), /frames must be/)
  const ok = await wf.execute({ frames: 120, frame_type: 'physics' }, { signal: undefined })
  assert.equal(h.calls[0].command, 'wait_frames')
  assert.deepEqual(h.calls[0].params, { frames: 120, frame_type: 'physics' })
  assert.ok(h.calls[0].timeoutMs >= 120 * 40 + 10000, '等待帧数大时自动放宽超时: ' + h.calls[0].timeoutMs)
  assert.equal(ok.success, true)
})

test('密集工具描述收敛：godot_command 等显著变短，总描述量下降', () => {
  const h = harness()
  const tools = h.tools
  const byName = (n) => tools.find((t) => t.name === n)
  assert.ok(byName('godot_command').description.length < 1500)
  assert.ok(byName('godot_screenshot').description.length < 1600)
  assert.ok(byName('godot_run_sequence').description.length < 1700)
  assert.ok(byName('godot_profile').description.length < 1100)
  const total = tools.reduce((n, t) => n + String(t.description).length, 0)
  assert.ok(total < 6500, '交互工具描述总量应明显收敛（现约 ' + total + ' 字符）')
  // 必保留的契约提示（既有测试依赖这些关键词）
  assert.match(String(byName('godot_command').description), /BATCH/)
  assert.match(String(byName('godot_command').description), /accepted_keys/)
  assert.match(String(byName('godot_command').description), /cheatsheet/)
  assert.match(String(byName('godot_screenshot').description), /DEFAULT IS DISK-ONLY/)
  assert.match(String(byName('godot_screenshot').description), /OPT-IN/)
  assert.match(String(byName('godot_screenshot').description), /reset_smoothing/)
  assert.match(String(byName('godot_run_sequence').description), /check_errors/)
  assert.match(String(byName('godot_run_sequence').description), /any other godot_command command/)
})

// ── 4. cheat sheet ──────────────────────────────────────────────────────────

test('cheat sheet 文档存在、README 可直达、godot_command_spec 可直接返回', async () => {
  const file = new URL('docs/cheatsheet.md', ROOT)
  assert.equal(existsSync(file), true, '缺少 docs/cheatsheet.md')
  const md = readFileSync(file, 'utf8')
  for (const needle of ['golden', 'godot_eval', 'scratch', 'reset_smoothing', 'timeout_ms', 'godot_stop_project']) {
    assert.ok(md.toLowerCase().includes(String(needle).toLowerCase()), '速查表缺内容: ' + needle)
  }
  const readme = readFileSync(new URL('README.md', ROOT), 'utf8')
  assert.ok(readme.includes('docs/cheatsheet.md'), 'README 应链接 docs/cheatsheet.md')
  const h = harness()
  const specTool = h.find('godot_command_spec')
  assert.ok(specTool.properties.cheatsheet, 'godot_command_spec 需要 cheatsheet 参数')
  const res = await specTool.execute({ cheatsheet: true }, { signal: undefined })
  assert.match(String(res.cheatsheet), /Godot Bridge Cheat Sheet/)
  assert.match(String(res.cheatsheet), /scratch/)
})

// ── 5. 截图前重置 Camera2D 平滑 ──────────────────────────────────────────────

test('截图服务端默认重置 Camera2D 平滑，false 时给提示字段', () => {
  const shot = extractFunction(GD, '_cmd_screenshot')
  assert.match(shot, /_apply_camera_smoothing_safe\(params\.get\("reset_smoothing", null\)\)/)
  const helper = extractFunction(GD, '_apply_camera_smoothing_safe')
  assert.match(helper, /position_smoothing_enabled/)
  assert.match(helper, /rotation_smoothing_enabled/)
  assert.match(helper, /cam\.reset_smoothing\(\)/)
  assert.match(helper, /camera_smoothing_reset/)
  assert.match(helper, /camera_smoothing_hint/)
  const cams = extractFunction(GD, '_active_smoothing_cameras')
  assert.match(cams, /get_camera_2d\(\)/)
  assert.match(GD, /_apply_camera_smoothing_safe\(params\.get\("reset_smoothing", null\)\)[\s\S]*?_run_capture_targets/, 'capture_sequence 也要在抓帧前处理平滑')

  const note = SPEC.commands.screenshot.notes.join(' ')
  assert.match(note, /reset_smoothing/)
  assert.match(note, /Camera2D/)
  assert.ok(SPEC.commands.screenshot.keys.includes('reset_smoothing'))
  assert.ok(SPEC.commands.capture_sequence.keys.includes('reset_smoothing'))
})

test('godot_screenshot 透传 reset_smoothing:false（默认不发则服务端按 true）', async () => {
  const h = harness((command, params) => ({ success: true, path: params.save_path, width: 4, height: 4 }))
  const tool = h.find('godot_screenshot')
  assert.ok(tool.properties.reset_smoothing, 'godot_screenshot 需要 reset_smoothing 参数')
  await tool.execute({ save_path: 'C:/tmp/a.png', reset_smoothing: false }, { signal: undefined })
  assert.equal(h.calls[0].params.reset_smoothing, false)
  const dflt = await tool.execute({ save_path: 'C:/tmp/b.png' }, { signal: undefined })
  assert.equal(dflt.success, true)
  assert.equal(h.calls[1].params.reset_smoothing, undefined, '未传时由服务端默认 true')
})

// ── 6. 自适应默认超时 ────────────────────────────────────────────────────────

test('自适应超时估算：eval 随规模/await/循环增长，batch 随条目数增长，计划随步骤增长', () => {
  const small = estimateEvalTimeoutMs('return 1')
  assert.equal(small, 15000)
  const bigCode = 'await get_tree().process_frame\n'.repeat(6) + 'for i in 10:\n\treturn i\n'.repeat(12)
  const big = estimateEvalTimeoutMs(bigCode)
  assert.ok(big > small + 10000, '大 eval 片段应获得更长默认超时: ' + big)
  assert.ok(big <= 180000)

  assert.equal(estimateBatchTimeoutMs(['wait']), 16500)
  assert.ok(estimateBatchTimeoutMs(new Array(30).fill('wait')) >= 15000 + 30 * 1500)

  assert.equal(estimatePlanTimeoutMs({ steps: [{ command: 'wait' }] }), 50000)
  const manySteps = { steps: new Array(40).fill({ command: 'wait_frames', params: { frames: 60 } }) }
  assert.ok(estimatePlanTimeoutMs(manySteps) > 50000)
  assert.equal(estimatePlanTimeoutMs({ timeout_ms: 999999, steps: [] }), 600000)
})

test('godot_command 自适应超时实际接到运行时：eval 与 batch 大调用不再卡 15s', async () => {
  const h = harness({ success: true, result: 1 })
  const tool = h.find('godot_command')
  await tool.execute({ command: 'eval', params: { code: 'return 1' } }, { signal: undefined })
  assert.equal(h.calls[0].timeoutMs, 15000)

  const longCode = 'await get_tree().process_frame\n'.repeat(5) + 'return 1'
  await tool.execute({ command: 'eval', params: { code: longCode } }, { signal: undefined })
  assert.ok(h.calls[1].timeoutMs > 20000, '复杂 eval 默认超时应放大: ' + h.calls[1].timeoutMs)

  await tool.execute({ commands: new Array(20).fill('wait') }, { signal: undefined })
  assert.equal(h.calls[2].command, 'batch')
  assert.ok(h.calls[2].timeoutMs >= 15000 + 20 * 1500 - 1, '批量条目多时默认超时应放宽: ' + h.calls[2].timeoutMs)

  // 显式 timeout_ms 仍优先（普通命令保持原口径）
  await tool.execute({ command: 'http_request', params: { url: 'http://x/', timeout: 20 } }, { signal: undefined })
  assert.equal(h.calls[3].timeoutMs, 23000)
  assert.ok(inferCommandTimeout('wait_frames', { frames: 100 }) >= 100 * 40 + 10000)
})
