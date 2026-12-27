// 0.3.2 真实使用反馈修复：wait_frames 别名、batch 整体成功、断言与方法报错、
// eval 场景上下文与单行分号、store 变量进 assert、ui value 键、CPUParticles、命名提示。
//
// 运行：node --test scripts/test/fixes-032.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { COMMANDS } from '../../plugin/lib/constants.mjs'
import { createInteractionTools } from '../../plugin/tools/interaction.mjs'
import { readServerSource, extractFunction } from '../lib/server-source.mjs'

const GD = readServerSource().text
const SPEC = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))

function harness(reply) {
  const calls = []
  const rt = {
    async runGameCommand(command, params, timeoutMs) {
      calls.push({ command, params, timeoutMs })
      return typeof reply === 'function' ? reply(command, params, timeoutMs) : JSON.parse(JSON.stringify(reply))
    },
    sleep() { return Promise.resolve() },
    debuggerTrapResult() { return null },
    peekDebugOutput() { return '' },
  }
  const tools = createInteractionTools((o) => o, rt)
  return { calls, find: (name) => tools.find((t) => t.name === name) }
}

test('wait_frames 同时是 godot_command 的命令别名与 run_sequence 步骤', () => {
  assert.ok(COMMANDS.includes('wait_frames'), 'COMMANDS 缺 wait_frames')
  assert.match(GD, /"wait_frames":\s*\n\s*await _cmd_wait\(params\)/, 'dispatch 缺 wait_frames 别名')
  assert.ok(SPEC.commands.wait_frames, 'command-spec 缺 wait_frames')
  assert.deepEqual(SPEC.commands.wait_frames.keys, ['frames', 'wait_frames', 'frame_type', 'physics'])
  const wait = extractFunction(GD, '_cmd_wait')
  assert.match(wait, /params\.get\("frames", params\.get\("wait_frames", 1\)\)/, 'wait 同时接受 frames 与 wait_frames')
  assert.match(SPEC.commands.wait.notes.join(' '), /alias/)
  const body = SPEC.commands.run_sequence.notes.join(' ')
  assert.match(body, /wait_frames/)
})

test('batch 顶层 success 反映子命令失败并给出 failed_indices', async () => {
  const batch = extractFunction(GD, '_cmd_batch')
  assert.match(batch, /failed_indices/)
  assert.match(batch, /failed_count/)
  assert.match(batch, /"success": failed_indices\.is_empty\(\)/)
  assert.match(SPEC.commands.batch.notes.join(' '), /failed_indices/)

  const { find } = harness({
    success: true,
    count: 2,
    results: [
      { command: 'wait_frames', success: true, waited_frames: 1 },
      { command: 'get_property', error: 'Node not found: /root/X' },
    ],
  })
  const res = await find('godot_command').execute({
    commands: [
      { command: 'wait_frames', params: { frames: 1 } },
      { command: 'get_property', params: { node_path: '/root/X', property: 'hp' } },
    ],
  }, { signal: undefined })
  assert.equal(res.success, false, '单条失败时工具层整体 success 必须为 false')
  assert.equal(res.failed_count, 1)
  assert.deepEqual(res.failed_indices, [1])
  assert.equal(res.results.length, 2)
  assert.match(String(res.results[1].error), /Node not found/)

  const ok = await harness({ success: true, count: 1, results: [{ command: 'wait', success: true }] })
    .find('godot_command').execute({ commands: ['wait'] }, { signal: undefined })
  assert.equal(ok.success, true)
  assert.equal(ok.failed_count, 0)
  assert.deepEqual(ok.failed_indices, [])
})

test('eval 把 $Path / self / 裸 get_node 改写到当前场景，并拒绝单行复合分号', () => {
  const evalBody = extractFunction(GD, '_cmd_eval')
  assert.match(evalBody, /_eval_rewrite_context\(/)
  assert.match(evalBody, /_eval_inline_compound_line\(/)
  assert.match(evalBody, /single_line_compound/)
  assert.match(evalBody, /eval_fix/)
  assert.match(evalBody, /__eval_scene/)
  const rewrite = extractFunction(GD, '_eval_rewrite_context')
  assert.match(rewrite, /__eval_scene\.get_node/)
  assert.match(rewrite, /word == "self"/)
  assert.match(rewrite, /get_node_or_null/)
  const inline = extractFunction(GD, '_eval_inline_compound_line')
  assert.match(inline, /elif\|else\|for\|while/)
  assert.match(inline, /";"/)
  assert.match(SPEC.commands.eval.notes.join(' '), /Single-line/)
  assert.match(SPEC.commands.eval.notes.join(' '), /current_scene/)
  assert.match(SPEC.commands.eval.notes.join(' '), /ternary/)
})

test('run_sequence store 变量注入 assert / wait_until，断言报错指出方法/属性不存在', () => {
  const seq = GD.slice(GD.indexOf('func _cmd_run_sequence('), GD.indexOf('func _ready()'))
  assert.match(seq, /_eval_expression\(a_expr, a_base_res\["base"\], vars\)/)
  assert.match(seq, /_eval_expression\(wu_expr, wu_base_res\["base"\], vars\)/)
  assert.match(seq, /available_methods/)
  assert.match(seq, /available_properties/)
  assert.match(seq, /available_methods/)
  assert.match(SPEC.commands.run_sequence.notes.join(' '), /store/)
  assert.match(SPEC.commands.run_sequence.notes.join(' '), /available_methods/)
  const validate = extractFunction(GD, '_validate_sequence_step')
  assert.match(validate, /valid GDScript identifier/)

  const expr = extractFunction(GD, '_eval_expression')
  assert.match(expr, /variables: Dictionary = \{\}/)
  assert.match(expr, /e\.parse\(expr, input_names\)/)
  assert.match(expr, /e\.execute\(input_values, base, false\)/)
  assert.match(expr, /_eval_expression_failed\(/)
  const diag = extractFunction(GD, '_eval_expression_failed')
  assert.match(diag, /method_not_found/)
  assert.match(diag, /property_not_found/)
  assert.match(diag, /method not found/)
  assert.match(diag, /available_methods/)
  assert.match(diag, /available_properties/)
  assert.match(diag, /call_failed/)
})

test('ui 的 set_text/select 等动作在说明和报错里写明入参键是 value 不是 text', () => {
  const note = SPEC.commands.ui.notes.join(' ')
  assert.match(note, /`value`/)
  assert.match(note, /not `text`/)
  const ui = extractFunction(GD, '_cmd_ui')
  assert.match(ui, /requires `value`, not `text`/)
  assert.match(ui, /"required_key": "value"/)
})

test('set_particles 支持 CPUParticles2D/3D 并校验粒子节点类型', () => {
  const body = extractFunction(GD, '_cmd_set_particles')
  assert.match(body, /node is CPUParticles2D/)
  assert.match(body, /node is CPUParticles3D/)
  assert.match(body, /node is GPUParticles2D or node is GPUParticles3D/)
  assert.match(body, /scale_amount_min/)
  assert.match(body, /scale_amount_max/)
  assert.match(body, /Supported particle classes/)
  assert.match(body, /"particles": "gpu" if is_gpu else "cpu"/)
  assert.match(SPEC.commands.set_particles.notes.join(' '), /CPUParticles2D/)
  assert.match(SPEC.commands.set_particles.notes.join(' '), /GPUParticles2D/)
})

test('spawn_node 未命名时提示自动名，skill 写明命名与截图 return_image 约定', () => {
  const spawn = extractFunction(GD, '_cmd_spawn_node')
  assert.match(spawn, /auto-generated name/)
  assert.match(spawn, /node_path short and stable/)
  const tool = readFileSync(new URL('../../plugin/lib/constants.mjs', import.meta.url), 'utf8')
  assert.match(tool, /@CanvasLayer@11/)
  assert.match(tool, /return_image:false/)
})

test('截图工具说明写明 save_path 仍会回读内联，return_image:false 只看路径', () => {
  const { find } = harness({ success: true })
  const shot = find('godot_screenshot')
  assert.match(String(shot.description), /still read back and attached inline/)
  assert.match(String(shot.description), /large files/)
  assert.match(String(shot.properties.return_image.description), /path only/)
})
