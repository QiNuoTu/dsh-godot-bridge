// 自动化测试序列 / 性能报告 / 截图新参数的工具层接线。
//
// 运行：node --test scripts/test/sequence-tool.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createInteractionTools, estimateSequenceMs, inferCommandTimeout } from '../../plugin/tools/interaction.mjs'

const IMAGE = {
  attachmentId: 'att-seq',
  mediaType: 'image/jpeg',
  bytes: 2048,
  width: 640,
  height: 360,
  name: 'sequence-last.jpg',
}

function harness(reply, opts = {}) {
  const calls = []
  const attachCalls = []
  const rt = {
    async runGameCommand(command, params, timeoutMs) {
      calls.push({ command, params, timeoutMs })
      if (typeof reply === 'function') return reply(command, params, timeoutMs)
      if (reply !== undefined) return JSON.parse(JSON.stringify(reply))
      return { success: true }
    },
    async saveImageAttachment(input, signal) {
      attachCalls.push({ input, signal })
      return { ok: true, image: IMAGE }
    },
    sleep() { return Promise.resolve() },
    debuggerTrapResult() { return null },
    peekDebugOutput() { return opts.debugText || '' },
  }
  const tools = createInteractionTools((o) => o, rt)
  return { tools, calls, attachCalls, find: (name) => tools.find((t) => t.name === name) }
}

const CLEAN_SEQ = {
  success: true,
  steps_total: 3,
  steps_executed: 3,
  steps: [{ index: 0, kind: 'check_errors', ok: true, deferred: 'checked by plugin' }],
  assertions: [
    { index: 1, expression: 'a > 0', passed: true, value: true },
    { index: 2, expression: 'a < 0', passed: false, value: false },
  ],
  captures: [
    { ok: true, path: 'C:/tmp/out/seq_s0_f00000.jpg', width: 640, height: 360, format: 'jpg', bytes: 100 },
  ],
  vars: { a: 1 },
  errors: [{ index: 2, kind: 'assert', error: 'assertion failed: a < 0' }],
  elapsed_ms: 120,
}

test('新工具已注册：godot_run_sequence / godot_profile 及声明', () => {
  const { find } = harness()
  const seq = find('godot_run_sequence')
  assert.ok(seq, '缺少 godot_run_sequence')
  assert.ok(seq.properties.steps, '需要 steps 参数')
  assert.ok(seq.properties.save_dir)
  assert.ok(seq.properties.attach)
  assert.match(String(seq.description), /check_errors/)
  assert.match(String(seq.description), /assert/)
  assert.match(String(seq.description), /capture_frames/)
  const prof = find('godot_profile')
  assert.ok(prof, '缺少 godot_profile')
  assert.ok(prof.properties.action)
  assert.ok(prof.properties.save_path)
  assert.deepEqual(prof.properties.action.enum, ['start', 'stop', 'status', 'reset', 'mark', 'sample'])
  for (const key of ['label', 'events', 'snapshot', 'compare_to', 'threshold_ms', 'top']) {
    assert.ok(prof.properties[key], 'godot_profile 缺少参数: ' + key)
  }
  assert.match(String(prof.description), /fps_1pct_low/)
})

test('godot_run_sequence：steps 透传、字段转发、自动按帧数放宽超时', async () => {
  const { find, calls } = harness(CLEAN_SEQ)
  const steps = [
    { key: 'Space' },
    { wait_frames: 100 },
    { assert: 'destroyed_panels >= 5' },
    { capture_frames: [10, 30, 60] },
  ]
  const res = await find('godot_run_sequence').execute({
    steps,
    save_dir: 'C:/tmp/out',
    prefix: 'demo',
    format: 'jpg',
    quality: 80,
    width: 640,
    stop_on_fail: true,
    attach: 'none',
  }, { signal: 'sig' })
  assert.equal(calls.length, 1)
  assert.equal(calls[0].command, 'run_sequence')
  assert.deepEqual(calls[0].params.steps, steps)
  assert.equal(calls[0].params.save_dir, 'C:/tmp/out')
  assert.equal(calls[0].params.prefix, 'demo')
  assert.equal(calls[0].params.format, 'jpg')
  assert.equal(calls[0].params.quality, 80)
  assert.equal(calls[0].params.width, 640)
  assert.equal(calls[0].params.stop_on_fail, true)
  assert.ok(calls[0].timeoutMs >= 60 * 40 + 15000, '长 capture_frames 要放宽超时，实际 ' + calls[0].timeoutMs)
  assert.equal(res.assertions_total, 2)
  assert.equal(res.assertions_passed, 1)
  assert.equal(res.assertions_failed, 1)
  assert.equal(res.success, true, '服务端 success 保持，除非有 check_errors 失败')
})

test('godot_run_sequence：空 steps 本地拒绝，不浪费往返', async () => {
  const { find, calls } = harness()
  const res = await find('godot_run_sequence').execute({ steps: [] }, { signal: undefined })
  assert.match(String(res.error), /steps is required/)
  assert.equal(calls.length, 0)
})

test('godot_run_sequence：check_errors 抓到脚本/引擎错误 → 失败并回传样本', async () => {
  const debugText = [
    'GAME READY',
    'SCRIPT ERROR: Invalid call. Nonexistent function \'boom\' in base \'Node\'.',
    '   at: _ready (res://x.gd:2)',
    'ERROR: Condition "!is_inside_tree()" is true.',
    'WARNING: harmless',
    'GODOT: some line that is not an error',
  ].join('\n')
  const reply = {
    ...CLEAN_SEQ,
    steps: [{ index: 0, kind: 'check_errors', ok: true, deferred: 'checked by plugin' }],
  }
  const { find } = harness(reply, { debugText })
  const res = await find('godot_run_sequence').execute({
    steps: [{ key: 'Space' }, { check_errors: true }],
    attach: 'none',
  }, { signal: undefined })
  assert.equal(res.check_errors.passed, false)
  assert.equal(res.check_errors.script_errors, 1)
  assert.equal(res.check_errors.engine_errors, 1)
  assert.equal(res.check_errors.warnings, 1)
  assert.match(res.check_errors.script_error_samples[0], /Nonexistent function 'boom'/)
  assert.equal(res.steps[0].ok, false, 'check_errors 步骤回填为失败')
  assert.equal(res.steps[0].passed, false)
  assert.equal(res.success, false)
  assert.match(String(res.error), /check_errors failed: 1 script error\(s\), 1 engine error\(s\)/)
})

test('godot_run_sequence：check_errors 在干净输出上通过', async () => {
  const cleanReply = {
    ...CLEAN_SEQ,
    steps: [{ index: 0, kind: 'check_errors', ok: true }],
  }
  const { find } = harness(cleanReply, { debugText: 'GAME READY\nMcpInteractionServer: Client connected\n' })
  const res = await find('godot_run_sequence').execute({
    steps: [{ wait_frames: 1 }, { check_errors: true }],
    attach: 'none',
  }, { signal: undefined })
  assert.equal(res.check_errors.passed, true)
  assert.equal(res.check_errors.script_errors, 0)
  assert.equal(res.check_errors.engine_errors, 0)
  assert.equal(res.steps[0].ok, true)
  assert.equal(res.success, true)
})

test('godot_run_sequence：未要求 check_errors 时仍在有错时附带 observed_errors', async () => {
  const { find } = harness(CLEAN_SEQ, { debugText: 'ERROR: Something broke.' })
  const res = await find('godot_run_sequence').execute({ steps: [{ wait_frames: 1 }], attach: 'none' }, { signal: undefined })
  assert.equal(res.check_errors, undefined)
  assert.equal(res.observed_errors.engine_errors, 1)
  assert.equal(res.observed_errors.script_errors, 0)
  assert.equal(res.success, true, '没要求 check_errors 不改变 success')
})

test('godot_run_sequence：attach:last 把最后一张成功截图作为 image 附件', async () => {
  const reply = {
    ...CLEAN_SEQ,
    captures: [
      { ok: true, path: 'C:/tmp/out/seq_s0_f00000.jpg', format: 'jpg', width: 640, height: 360 },
      { ok: false, path: 'C:/tmp/out/bad.jpg', error: 'disk full' },
      { ok: true, path: 'C:/tmp/out/seq_s1_f00001.jpg', format: 'jpg', width: 640, height: 360 },
    ],
  }
  const { find, attachCalls } = harness(reply)
  const res = await find('godot_run_sequence').execute({
    steps: [{ capture_frames: [1] }],
    save_dir: 'C:/tmp/out',
  }, { signal: 'sig' })
  assert.equal(attachCalls.length, 1)
  assert.equal(attachCalls[0].input.path, 'C:/tmp/out/seq_s1_f00001.jpg')
  assert.equal(attachCalls[0].input.mediaType, 'image/jpeg')
  assert.equal(attachCalls[0].signal, 'sig')
  assert.deepEqual(res.image, IMAGE)
})

test('godot_run_sequence：attach:none 不调用附件服务，用户截图仍可带 resolved_path', async () => {
  const reply = {
    ...CLEAN_SEQ,
    captures: [{ ok: true, path: 'user://seq/a.png', resolved_path: 'C:/Users/x/AppData/Godot/app_userdata/P/seq/a.png', format: 'png' }],
  }
  let { find, attachCalls } = harness(reply)
  await find('godot_run_sequence').execute({ steps: [{ capture: true }], save_dir: 'user://seq', attach: 'none' }, { signal: undefined })
  assert.equal(attachCalls.length, 0)
  ;({ find, attachCalls } = harness(reply))
  const res = await find('godot_run_sequence').execute({ steps: [{ capture: true }], save_dir: 'user://seq' }, { signal: undefined })
  assert.equal(attachCalls[0].input.path, 'C:/Users/x/AppData/Godot/app_userdata/P/seq/a.png')
  assert.equal(attachCalls[0].input.mediaType, 'image/png')
  assert.deepEqual(res.image, IMAGE)
})

test('godot_run_sequence：服务端校验错误原样返回，不误判成桥超时', async () => {
  const errReply = { error: 'steps[0]: empty or unknown step; accepted step keys: key, wait_frames' }
  const { find, attachCalls } = harness(errReply)
  const res = await find('godot_run_sequence').execute({ steps: [{ bogus: 1 }] }, { signal: undefined })
  assert.match(String(res.error), /accepted step keys/)
  assert.equal(res.success, undefined)
  assert.equal(attachCalls.length, 0)
})

test('estimateSequenceMs / inferCommandTimeout：按帧数与等待时间放宽超时', () => {
  const ms = estimateSequenceMs([
    { wait_frames: 30 },
    { wait_ms: 500 },
    { capture_frames: [10, 30, 60] },
    { wait_until: 'x', timeout_frames: 50 },
  ])
  assert.ok(ms >= 30 * 40 + 500 + 60 * 40 + 50 * 40, '估算偏小: ' + ms)
  assert.equal(inferCommandTimeout('get_property', {}), 0)
  assert.ok(inferCommandTimeout('capture_sequence', { frames: [0, 60] }) >= 60 * 40 + 12000)
  assert.ok(inferCommandTimeout('record_video', { frames: 120 }) >= 120 * 60 + 15000)
  assert.ok(inferCommandTimeout('step_frames', { frames: 100 }) >= 100 * 40 + 10000)
  assert.ok(inferCommandTimeout('run_sequence', { steps: [{ wait_frames: 100 }] }) >= 100 * 40 + 15000)
})

test('godot_command 对长时新命令自动放宽 socket 超时，普通命令不变', async () => {
  const { find, calls } = harness()
  await find('godot_command').execute({ command: 'capture_sequence', params: { frames: [0, 100], save_dir: 'C:/tmp/s' } }, { signal: undefined })
  assert.ok(calls[0].timeoutMs >= 100 * 40 + 12000, 'capture_sequence 超时应被放宽: ' + calls[0].timeoutMs)
  calls.length = 0
  await find('godot_command').execute({ command: 'http_request', params: { url: 'http://x/', timeout: 20 } }, { signal: undefined })
  assert.equal(calls[0].timeoutMs, 23000, '普通命令超时逻辑不变')
  calls.length = 0
  await find('godot_command').execute({
    commands: [{ command: 'run_sequence', params: { steps: [{ wait_frames: 100 }] } }],
  }, { signal: undefined })
  assert.equal(calls[0].command, 'batch')
  assert.ok(calls[0].timeoutMs >= 100 * 40 + 15000, 'batch 内的长序列也要放宽: ' + calls[0].timeoutMs)
})

test('godot_profile：透传 action 与报告参数，默认超时 30s', async () => {
  const report = { success: true, action: 'stop', summary: { frames: 60, avg_fps: 60 }, slowest_frames: [] }
  const { find, calls } = harness(report)
  const tool = find('godot_profile')
  const res = await tool.execute({
    action: 'stop',
    save_path: 'C:/tmp/prof.json',
    output_format: 'json',
    include_series: true,
    top_slowest: 20,
  }, { signal: undefined })
  assert.equal(calls[0].command, 'profile')
  assert.equal(calls[0].timeoutMs, 30000)
  assert.deepEqual(calls[0].params, {
    action: 'stop',
    save_path: 'C:/tmp/prof.json',
    output_format: 'json',
    include_series: true,
    top_slowest: 20,
  })
  assert.deepEqual(res, report)
  await tool.execute({ action: 'start', interval_frames: 2, max_samples: 500 }, { signal: undefined })
  assert.deepEqual(calls[1].params, { action: 'start', interval_frames: 2, max_samples: 500 })
})

test('godot_screenshot：新参数透传，return_image:false 不读附件，jpg 用 image/jpeg', async () => {
  const { find, calls, attachCalls } = harness({ success: true, path: 'C:/tmp/a.jpg', format: 'jpg', width: 320, height: 180, media_type: 'image/jpeg' })
  const tool = find('godot_screenshot')
  for (const key of ['format', 'quality', 'region', 'width', 'height', 'scale', 'return_image', 'async']) {
    assert.ok(tool.properties[key], 'screenshot 缺声明: ' + key)
  }
  await tool.execute({
    save_path: 'C:/tmp/a.jpg',
    format: 'jpg',
    quality: 75,
    region: { x: 1, y: 2, width: 30, height: 40 },
    width: 320,
    async: true,
    return_image: false,
  }, { signal: undefined })
  assert.deepEqual(calls[0].params, {
    save_path: 'C:/tmp/a.jpg',
    format: 'jpg',
    quality: 75,
    width: 320,
    region: { x: 1, y: 2, width: 30, height: 40 },
    return_image: false,
    async: true,
  })
  assert.equal(attachCalls.length, 0, 'return_image:false 时不能读回/附加图片')

  const second = harness({ success: true, path: 'C:/tmp/a.jpg', format: 'jpg', width: 320, height: 180 })
  const res = await second.find('godot_screenshot').execute({ save_path: 'C:/tmp/a.jpg', format: 'jpg', return_image: true }, { signal: 'sig' })
  assert.equal(second.attachCalls.length, 1, '只有显式 return_image:true 才回读附件')
  assert.equal(second.attachCalls[0].input.mediaType, 'image/jpeg')
  assert.equal(second.attachCalls[0].input.name, 'screenshot.jpg')
  assert.deepEqual(res.image, IMAGE)
})

test('godot_screenshot：未传 save_path/return_image 时默认落盘且不内联', async () => {
  const { find, calls, attachCalls } = harness({ success: true, width: 2, height: 2 })
  const res = await find('godot_screenshot').execute({}, { signal: undefined })
  assert.ok(calls[0].params.save_path.startsWith('user://shots/shot-'))
  assert.ok(calls[0].params.save_path.endsWith('.png'))
  assert.equal(calls[0].params.return_image, false)
  assert.equal(attachCalls.length, 0)
  assert.equal(res.disk_only, true)
  assert.equal(res.image, undefined)
})
