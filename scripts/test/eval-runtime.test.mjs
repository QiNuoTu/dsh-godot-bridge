// eval 运行时错误回传：结果 null 或源码里出错时，本次命令产生的 SCRIPT ERROR
// 从 stderr 抓进 runtime_error / runtime_errors，不再只藏在 godot_get_debug_output。
//
// 运行：node --test scripts/test/eval-runtime.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createInteractionTools } from '../../plugin/tools/interaction.mjs'

function harness(reply, debugText, markMode = false) {
  const calls = []
  let buffer = debugText || ''
  const rt = {
    async runGameCommand(command, params, timeoutMs) {
      calls.push({ command, params, timeoutMs })
      const out = typeof reply === 'function' ? reply(command, params) : reply
      if (markMode && out && typeof out.pushDebug === 'string') buffer += out.pushDebug
      return out
    },
    sleep() { return Promise.resolve() },
    debuggerTrapResult() { return null },
    peekDebugOutput() { return buffer },
  }
  if (markMode) {
    rt.debugMarkOutput = () => ({ pos: buffer.length })
    rt.debugOutputSince = (mark) => buffer.slice(mark.pos)
  }
  const tools = createInteractionTools((o) => o, rt)
  return { find: (n) => tools.find((t) => t.name === n), calls }
}

const RUNTIME_ERR = [
  'SCRIPT ERROR: Invalid access to property or key \'need\' on a base object of type \'Node\'.',
  '   at: _run (res://autoload/mcp_interaction_server.gd:77)',
  '   GDScript backtrace (most recent call first):',
  '       [0] execute (res://autoload/mcp_interaction_server.gd:40)',
].join('\n') + '\n'

test('eval 结果 null 且产生运行时错误：挂上 runtime_error / runtime_errors / hint / note', async () => {
  const { find } = harness(
    { success: true, result: null, note: 'eval returned null. Either your code evaluated to null on purpose, or it hit a runtime error...' },
    RUNTIME_ERR,
  )
  const res = await find('godot_command').execute({
    command: 'eval',
    params: { code: 'return get_tree().root.get_node("/root/Main").need' },
  }, { signal: undefined })

  assert.equal(res.success, true)
  assert.equal(res.result, null)
  assert.match(res.runtime_error, /Invalid access to property or key 'need'/)
  assert.equal(res.runtime_errors.length, 1)
  assert.match(res.hint, /Runtime error captured from Godot stderr/)
  assert.match(res.note, /runtime error was captured/)
  assert.doesNotMatch(res.hint, /printed no parse message/, '运行时错误不能走编译失败的提示')
})

test('eval 返回非 null 但内部有 SCRIPT ERROR 时同样回传', async () => {
  const { find } = harness({ success: true, result: 3 }, RUNTIME_ERR)
  const res = await find('godot_command').execute({ command: 'eval', params: { code: 'return 3' } }, { signal: undefined })
  assert.equal(res.result, 3)
  assert.match(res.runtime_error, /Invalid access/)
  assert.match(res.hint, /Runtime error captured/)
})

test('freed / queue_free 运行时错误附带 call_deferred 建议', async () => {
  const err = [
    'SCRIPT ERROR: Attempt to call function \'queue_free\' in base \'previously freed\' on a previously freed instance.',
    '   at: _run (res://x.gd:3)',
  ].join('\n') + '\n'
  const { find } = harness({ success: true, result: null, note: 'eval returned null.' }, err)
  const res = await find('godot_command').execute({ command: 'eval', params: { code: 'that.queue_free()' } }, { signal: undefined })
  assert.match(res.runtime_error, /previously freed/)
  assert.match(res.hint, /call_deferred\("queue_free"\)/)
})

test('debug mark 隔离旧错误：只回本次 eval 新增的 SCRIPT ERROR', async () => {
  const oldErr = 'SCRIPT ERROR: old stale error from an earlier command.\n   at: old (res://old.gd:1)\n'
  const newErr = 'SCRIPT ERROR: fresh error from this eval.\n   at: _run (res://new.gd:2)\n'
  const { find } = harness(
    () => ({ success: true, result: null, note: 'eval returned null.', pushDebug: newErr }),
    oldErr,
    true,
  )
  const res = await find('godot_command').execute({ command: 'eval', params: { code: 'return bad' } }, { signal: undefined })
  assert.match(res.runtime_error, /fresh error from this eval/)
  assert.doesNotMatch(JSON.stringify(res.runtime_errors), /old stale error/)
})

test('无运行时错误时 eval 不凭空增加字段', async () => {
  const { find } = harness({ success: true, result: 7 }, '')
  const res = await find('godot_command').execute({ command: 'eval', params: { code: 'return 7' } }, { signal: undefined })
  assert.equal(res.result, 7)
  assert.equal(res.runtime_error, undefined)
  assert.equal(res.hint, undefined)
})

test('批量里 eval 返回 null 且产生运行时错误时挂到对应条目', async () => {
  const reply = {
    success: true,
    count: 1,
    results: [{ command: 'eval', success: true, result: null, note: 'eval returned null.' }],
  }
  const { find } = harness(reply, RUNTIME_ERR)
  const res = await find('godot_command').execute({
    commands: [{ command: 'eval', params: { code: 'return bad' } }],
  }, { signal: undefined })
  assert.match(res.results[0].runtime_error, /Invalid access/)
  assert.match(res.results[0].hint, /Runtime error captured/)
})

test('批量里 eval 非 null 但有运行时错误时把错误提到顶层 runtime_errors', async () => {
  const reply = {
    success: true,
    count: 1,
    results: [{ command: 'eval', success: true, result: 1 }],
  }
  const { find } = harness(reply, RUNTIME_ERR)
  const res = await find('godot_command').execute({
    commands: [{ command: 'eval', params: { code: 'return 1' } }],
  }, { signal: undefined })
  assert.equal(res.runtime_errors.length, 1)
  assert.match(res.runtime_errors[0], /Invalid access/)
})
