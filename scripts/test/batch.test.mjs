// 批量 godot_command 与 eval 报错提示：一次工具调用跑多条命令，结果按序装饰。
//
// 运行：node --test scripts/test/batch.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createInteractionTools } from '../../plugin/tools/interaction.mjs'

function harness(reply, debugText) {
  const calls = []
  const rt = {
    async runGameCommand(command, params, timeoutMs) {
      calls.push({ command, params, timeoutMs })
      if (typeof reply === 'function') return reply(command, params, timeoutMs)
      if (reply !== undefined) return JSON.parse(JSON.stringify(reply))
      return { success: true, command, params }
    },
    sleep() { return Promise.resolve() },
    debuggerTrapResult() { return null },
    peekDebugOutput() { return debugText || '' },
  }
  const tools = createInteractionTools((o) => o, rt)
  return { tools, calls, find: (name) => tools.find((t) => t.name === name) }
}

test('godot_command 声明了 commands 并允许省略 command', () => {
  const { find } = harness()
  const tool = find('godot_command')
  assert.ok(tool.properties.commands, '缺少 commands 数组声明')
  assert.ok(tool.properties.command, '单条命令的 command 仍在')
  assert.ok(!Array.isArray(tool.required) || !tool.required.includes('command'), '批量调用时不该强制要求 command')
  assert.match(String(tool.description), /BATCH/, '描述要告诉模型可以批量')
  assert.match(String(tool.description), /accepted_keys/, '描述要说明拼错键会带可用键列表')
})

test('commands 批量只发一次 batch 请求，结果按序返回', async () => {
  const reply = {
    success: true,
    count: 2,
    results: [
      { command: 'eval', success: true, result: { a: 1 } },
      { command: 'click', success: true, clicked: { x: 180, y: 130 }, resolved_from: 'node_path:Control' },
    ],
  }
  const { find, calls } = harness(reply)
  const res = await find('godot_command').execute({
    commands: [
      { command: 'eval', params: { code: 'return {"a": 1}' } },
      { command: 'click', params: { node_path: '/root/Main/Button' } },
    ],
  }, { signal: undefined })

  assert.equal(calls.length, 1, '必须只发一次工具调用/一次桥请求')
  assert.equal(calls[0].command, 'batch')
  assert.deepEqual(calls[0].params.commands, [
    { command: 'eval', params: { code: 'return {"a": 1}' } },
    { command: 'click', params: { node_path: '/root/Main/Button' } },
  ])
  assert.equal(res.success, true)
  assert.equal(res.count, 2)
  assert.deepEqual(res.results.map((r) => r.command), ['eval', 'click'])
  assert.deepEqual(res.results[0].result, { a: 1 })
  assert.equal(res.results[1].resolved_from, 'node_path:Control')
})

test('批量接受字符串命令名并补空 params', async () => {
  const { find, calls } = harness({ success: true, count: 1, results: [{ command: 'wait', success: true }] })
  const res = await find('godot_command').execute({ commands: ['wait'] }, { signal: undefined })
  assert.equal(calls[0].params.commands[0].command, 'wait')
  assert.deepEqual(calls[0].params.commands[0].params, {})
  assert.equal(res.count, 1)
})

test('批量条目参数错误在本地拒绝，不浪费一次往返', async () => {
  const { find, calls } = harness()
  const empty = await find('godot_command').execute({ commands: [] }, { signal: undefined })
  assert.match(String(empty.error), /commands is empty/)
  const badShape = await find('godot_command').execute({ commands: [123] }, { signal: undefined })
  assert.match(String(badShape.error), /commands\[0\]/)
  const unknownKey = await find('godot_command').execute({
    commands: [{ command: 'click', params: {}, timeout_ms: 10 }],
  }, { signal: undefined })
  assert.match(String(unknownKey.error), /unknown key\(s\).*accepted keys: command, params/)
  assert.equal(calls.length, 0)
})

test('缺失 command 与 commands 时明确报错', async () => {
  const { find, calls } = harness()
  const res = await find('godot_command').execute({}, { signal: undefined })
  assert.match(String(res.error), /command or commands is required/)
  assert.equal(calls.length, 0)
})

test('批量里多条 eval 编译失败按 stderr 顺序配对，并给出可执行修正', async () => {
  const debugText = [
    'SCRIPT ERROR: Parse Error: Identifier "need" not declared in the current scope.',
    '   at: GDScript::reload (gdscript://a.gd:10)',
    'SCRIPT ERROR: Parse Error: The variable type is being inferred from a Variant value.',
    '   at: GDScript::reload (gdscript://b.gd:11)',
  ].join('\n')
  const reply = {
    success: true,
    count: 2,
    results: [
      { command: 'eval', error: 'Failed to compile GDScript (error 43)', error_code: 43, user_code_start_line: 9, hint: 'Check these in order: ...' },
      { command: 'eval', error: 'Failed to compile GDScript (error 43)', error_code: 43, user_code_start_line: 9, hint: 'Check these in order: ...' },
    ],
  }
  const { find } = harness(reply, debugText)
  const res = await find('godot_command').execute({
    commands: [
      { command: 'eval', params: { code: 'return {need: 1}' } },
      { command: 'eval', params: { code: 'var x := d.get("k")\nreturn x' } },
    ],
  }, { signal: undefined })

  assert.match(res.results[0].parse_error, /Identifier "need"/)
  assert.match(res.results[0].eval_fix, /Dictionary keys must be quoted/)
  assert.match(res.results[0].eval_fix, /"need":/)
  assert.equal(res.results[0].error_line_in_your_code, 2)
  assert.match(res.results[1].parse_error, /inferred from a Variant/)
  assert.match(res.results[1].eval_fix, /Do not use :=/)
})

test('批量里 await_signal 仍会补下一步提示', async () => {
  const reply = {
    success: true,
    count: 2,
    results: [
      { command: 'await_signal', success: true, pending: true, token: 't1' },
      { command: 'click', success: true },
    ],
  }
  const { find } = harness(reply)
  const res = await find('godot_command').execute({
    commands: [
      { command: 'await_signal', params: { node_path: '/root/B', signal_name: 'pressed', timeout: 5 } },
      { command: 'click', params: { x: 1, y: 2 } },
    ],
  }, { signal: undefined })
  assert.match(res.results[0].next, /await_signal_poll/)
  assert.match(res.results[0].next, /token: "t1"/)
})

test('单条 eval 遇到未加引号的字典键时附加 eval_fix', async () => {
  const reply = {
    error: 'Failed to compile GDScript (error 43)',
    error_code: 43,
    user_code_start_line: 9,
    hint: 'Check these in order: ...',
  }
  const stderr = [
    'SCRIPT ERROR: Parse Error: Identifier "need" not declared in the current scope.',
    '   at: GDScript::reload (gdscript://x.gd:10)',
  ].join('\n')
  const { find } = harness(reply, stderr)
  const res = await find('godot_command').execute({
    command: 'eval',
    params: { code: 'return {need: GameState.get_need()}' },
  }, { signal: undefined })
  assert.match(res.eval_fix, /Dictionary keys must be quoted/)
  assert.match(res.hint, /^Godot said: Parse Error:/)
  assert.match(res.hint, /Dictionary keys must be quoted/)
})
