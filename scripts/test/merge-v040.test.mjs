// 0.4.0 合并自 codex 下游的重要能力：源码契约 + 工具层参数转发。
//
// 运行：node --test scripts/test/merge-v040.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { COMMANDS } from '../../plugin/lib/constants.mjs'
import { createInteractionTools } from '../../plugin/tools/interaction.mjs'
import { createEngineTools } from '../../plugin/tools/engine.mjs'
import { setGodot } from '../../plugin/lib/state.mjs'

import { readServerSource, extractFunction } from '../lib/server-source.mjs'
const GD = readServerSource().text
const SPEC = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))

test('新命令进入索引与枚举：wait_for / state / ui / clip', () => {
  for (const name of ['wait_for', 'state', 'ui', 'clip']) {
    assert.ok(COMMANDS.includes(name), 'COMMANDS 缺: ' + name)
    assert.ok(SPEC.commands[name], 'command-spec 缺: ' + name)
  }
  assert.deepEqual(Object.keys(SPEC.commands.state.actions).sort(), ['diff', 'drop', 'list', 'restore', 'save'])
  assert.deepEqual(Object.keys(SPEC.commands.ui.actions).sort(), ['click', 'list', 'select', 'set_text', 'set_value', 'toggle'])
  assert.deepEqual(Object.keys(SPEC.commands.clip.actions).sort(), ['arm', 'cancel', 'save', 'status', 'trigger'])
  for (const key of ['token', 'node_path', 'property', 'op', 'value', 'exists', 'path', 'min', 'max', 'tolerance', 'relative_tolerance', 'stable_frames', 'timeout_ms', 'frame_type', 'pause_on_match', 'freeze']) {
    assert.ok(SPEC.commands.wait_for.keys.includes(key), 'wait_for 索引缺: ' + key)
  }
  for (const key of ['action', 'name', 'watch']) assert.ok(SPEC.commands.state.keys.includes(key), 'state 索引缺: ' + key)
  for (const key of ['action', 'text', 'name', 'node_path', 'type', 'uv', 'value', 'exact', 'visible_only', 'interactive_only', 'limit', 'root_path']) {
    assert.ok(SPEC.commands.ui.keys.includes(key), 'ui 索引缺: ' + key)
  }
  for (const key of ['action', 'node_path', 'signal_name', 'pre_frames', 'post_frames', 'interval_frames', 'prime', 'timeout_ms', 'max_width', 'max_height', 'region', 'save_path', 'fps', 'wait_ms', 'quality']) {
    assert.ok(SPEC.commands.clip.keys.includes(key), 'clip 索引缺: ' + key)
  }
  assert.match(SPEC.commands.clip.notes.join(' '), /MJPEG AVI/)
  assert.match(SPEC.commands.ui.notes.join(' '), /hover target/)
})

test('增强命令的新参数进入索引：冻结、按键和弦、截图对比、拼图、场景树紧凑模式', () => {
  assert.deepEqual(Object.keys(SPEC.commands.pause_game.actions).sort(), ['freeze', 'inspect', 'pause', 'resume', 'thaw'])
  for (const key of ['paused', 'action', 'root_path', 'node_paths', 'particles', 'tweens', 'limit', 'watch', 'observe_frames']) {
    assert.ok(SPEC.commands.pause_game.keys.includes(key), 'pause_game 索引缺: ' + key)
  }
  for (const key of ['pause_after', 'frame_type', 'physics']) assert.ok(SPEC.commands.step_frames.keys.includes(key), 'step_frames 索引缺: ' + key)
  for (const key of ['pause_on_emit', 'freeze']) assert.ok(SPEC.commands.await_signal.keys.includes(key), 'await_signal 索引缺: ' + key)
  for (const key of ['keys', 'actions', 'hold_frames', 'look', 'look_space', 'step', 'frame_type', 'route', 'key', 'action', 'pressed']) {
    assert.ok(SPEC.commands.key_press.keys.includes(key), 'key_press 索引缺: ' + key)
  }
  for (const key of ['probes', 'compare_to', 'pixel_tolerance', 'return_image', 'format', 'quality', 'region', 'async']) {
    assert.ok(SPEC.commands.screenshot.keys.includes(key), 'screenshot 索引缺: ' + key)
  }
  for (const key of ['layout', 'columns', 'compare', 'pixel_tolerance', 'frames', 'count', 'every', 'step', 'physics']) {
    assert.ok(SPEC.commands.capture_sequence.keys.includes(key), 'capture_sequence 索引缺: ' + key)
  }
  for (const key of ['properties', 'group', 'path', 'format', 'limit', 'offset', 'snapshot', 'compare_to', 'diff_limit', 'name', 'type']) {
    assert.ok(SPEC.commands.get_scene_tree.keys.includes(key), 'get_scene_tree 索引缺: ' + key)
  }
  for (const key of ['label', 'events', 'snapshot', 'compare_to', 'threshold_ms', 'top']) {
    assert.ok(SPEC.commands.profile.keys.includes(key), 'profile 索引缺: ' + key)
  }
  assert.ok(SPEC.commands.profile.actions.mark)
})

test('引擎实现存在：深度冻结、wait_for、state、ui、clip/AVI、场景树 diff、profile 事件、eval 池', () => {
  for (const fn of [
    'func _freeze_begin(', 'func _freeze_release(', 'func _freeze_inspect(', 'func _freeze_start_step(', 'func _freeze_finish_step(',
    'func _cmd_wait_for(', 'func _cond_matches(', 'func _cmd_state(', 'func _state_save(', 'func _cmd_ui(', 'func _ui_run(',
    'func _cmd_clip(', 'func _clip_on_post_draw(', 'func _avi_mjpeg(', 'func _tree_diff_rows(', 'func _tree_small_value(',
    'func _profile_record_event(', 'func _profile_delta(', 'func _eval_slot_for(', 'func _eval_normalize_indent(',
    'func _advance_game_frames(', 'func _chord_tick(',
  ]) {
    assert.ok(GD.includes(fn), '缺少实现: ' + fn)
  }
  assert.match(GD, /_freeze_particles/)
  assert.match(GD, /Tween ownership is not exposed/)
  assert.match(GD, /RenderingServer\.frame_post_draw\.disconnect\(_clip_on_post_draw\)/)
  assert.match(GD, /oneshot|CONNECT_ONE_SHOT/)
  const evalBlock = extractFunction(GD, '_cmd_eval') + '\n' + extractFunction(GD, '_eval_slot_for') + '\n' + extractFunction(GD, '_indent_code')
  assert.match(evalBlock, /_eval_slot_for\(/, 'eval 应复用编译槽')
  assert.match(evalBlock, /_eval_normalize_indent/, 'eval 应归一化空格缩进')
  const clipFn = GD.slice(GD.indexOf('func _cmd_clip'), GD.indexOf('func _exit_tree'))
  assert.match(clipFn, /"format"\] = "MJPEG AVI"/)
  assert.match(clipFn, /FileAccess\.file_exists\(target_path\)/, 'clip.save 不允许覆盖已有 AVI')
})

function harness(reply) {
  const calls = []
  const rt = {
    async runGameCommand(command, params, timeoutMs) {
      calls.push({ command, params, timeoutMs })
      return typeof reply === 'function' ? reply(command, params, timeoutMs) : reply
    },
    async saveImageAttachment() { return { ok: false, error: 'disabled' } },
    debuggerTrapResult() { return null },
    peekDebugOutput() { return '' },
  }
  const tools = createInteractionTools((o) => o, rt)
  return { calls, find: (name) => tools.find((t) => t.name === name) }
}

test('godot_screenshot 透传 probes / compare_to / pixel_tolerance', async () => {
  const { calls, find } = harness({ success: true, width: 64, height: 64, format: 'png', probes: [{ x: 1, y: 2, rgba: [1, 2, 3, 255] }], comparison: { changed_pixels: 0 } })
  const tool = find('godot_screenshot')
  assert.ok(tool.properties.probes)
  assert.ok(tool.properties.compare_to)
  assert.ok(tool.properties.pixel_tolerance)
  const res = await tool.execute({ probes: [{ x: 1, y: 2 }], compare_to: 'C:/tmp/ref.png', pixel_tolerance: 3, return_image: false, save_path: 'C:/tmp/a.png' }, { signal: undefined })
  assert.equal(calls.length, 1)
  assert.equal(calls[0].command, 'screenshot')
  assert.deepEqual(calls[0].params.probes, [{ x: 1, y: 2 }])
  assert.equal(calls[0].params.compare_to, 'C:/tmp/ref.png')
  assert.equal(calls[0].params.pixel_tolerance, 3)
  assert.equal(calls[0].params.return_image, false)
  assert.equal(res.success, true)
  assert.ok(res.probes)
  assert.ok(res.comparison)
})

test('godot_profile 透传 mark / events / snapshot / compare_to / threshold_ms / top', async () => {
  const { calls, find } = harness({ success: true, action: 'mark' })
  const tool = find('godot_profile')
  await tool.execute({ action: 'start', events: true }, { signal: undefined })
  assert.equal(calls[0].params.events, true)
  await tool.execute({ action: 'mark', label: 'mid' }, { signal: undefined })
  assert.equal(calls[1].params.action, 'mark')
  assert.equal(calls[1].params.label, 'mid')
  await tool.execute({ action: 'stop', compare_to: 'base', snapshot: 'fire', threshold_ms: 20, top: 4, save_path: 'C:/tmp/p.csv' }, { signal: undefined })
  const last = calls[2].params
  assert.equal(last.compare_to, 'base')
  assert.equal(last.snapshot, 'fire')
  assert.equal(last.threshold_ms, 20)
  assert.equal(last.top, 4)
  assert.equal(last.save_path, 'C:/tmp/p.csv')
  assert.match(String(tool.description), /mark/)
  assert.match(String(tool.description), /compare_to/)
})

test('godot_run_sequence 文档说明通用 command 步骤', () => {
  const { find } = harness({ success: true })
  const seq = find('godot_run_sequence')
  assert.match(String(seq.description), /"command":"ui"/)
  assert.match(String(seq.description), /any other godot_command command/)
})

test('godot_get_debug_output(format:"summary") 归类日志、保留 raw 默认行为', async () => {
  const stdout = 'SCRIPT ERROR: boom\n   at: _run (res://main.gd:3)\nhello info line\n'
  const stderr = 'WARNING: mild\n'
  const rt = {
    isHandleExited() { return false },
    exitCodeOfHandle() { return null },
    diagnoseCrash() { return null },
    exitReportFor() { return null },
  }
  const tools = createEngineTools((o) => o, rt)
  const tool = tools.find((t) => t.name === 'godot_get_debug_output')
  for (const key of ['format', 'scope', 'severity', 'limit', 'stack_depth', 'offset']) assert.ok(tool.properties[key], '缺声明: ' + key)
  try {
    setGodot({
      handle: {
        pid: 42,
        collected: {
          stdout: { readFrom(offset) { return { text: stdout.slice(offset), nextOffset: stdout.length } } },
          stderr: { readFrom(offset) { return { text: stderr.slice(offset), nextOffset: stderr.length } } },
        },
      },
      outOffset: 0,
      errOffset: 0,
      external: false,
    })
    const summary = await tool.execute({ format: 'summary', limit: 5 }, { signal: undefined })
    assert.equal(summary.running, true)
    assert.equal(summary.format, 'summary')
    assert.equal(summary.healthy, false)
    assert.equal(summary.counts.script_errors, 1)
    assert.equal(summary.counts.warnings, 1)
    assert.ok(summary.issues.some((issue) => issue.kind === 'script' && issue.file === 'res://main.gd' && issue.line === 3))
    // incremental 已消费：再读 all 仍能看到整段（不推进游标）
    const all = await tool.execute({ format: 'summary', scope: 'all' }, { signal: undefined })
    assert.equal(all.counts.script_errors, 1)
    assert.equal(all.healthy, false)
    // 默认 raw：同样读不到已消费内容，但结构保持旧字段
    const raw = await tool.execute({}, { signal: undefined })
    assert.equal(raw.running, true)
    assert.equal(raw.stdout, '')
    assert.equal(raw.stderr, '')
  } finally {
    setGodot(null)
  }
})
