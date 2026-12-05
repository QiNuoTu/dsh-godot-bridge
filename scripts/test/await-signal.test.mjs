// await_signal 的客户端语义：**不自动轮询**。
//
// 服务端注册监听后立即返回 token（见 mcp_interaction_server.gd 的
// _signal_waiters 说明）。轮询由调用方自己发起：
//   1) godot_command(await_signal, {...})       -> { pending, token }
//   2) 施加动作
//   3) godot_command(await_signal_poll, {token}) -> { pending:false, received }
//
// 这条测试锁的是「客户端只发一次、绝不自己转圈」——上一版在这里自动轮询，
// 结果把工具调用整个占住，并发触发的命令反而被挤掉。
//
// 运行：node --test scripts/test/await-signal.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createInteractionTools } from '../../plugin/tools/interaction.mjs'
import { COMMANDS } from '../../plugin/lib/constants.mjs'

function toolWith(handler) {
  const calls = []
  const rt = {
    async runGameCommand(command, params) {
      calls.push({ command, params })
      return handler(command, params)
    },
    sleep() { return Promise.resolve() },
    debuggerTrapResult() { return null },
  }
  const tools = createInteractionTools((o) => o, rt)
  return { tool: tools.find(t => t.name === 'godot_command'), calls }
}

test('await_signal 只发一次请求，立即返回 token', async () => {
  const { tool, calls } = toolWith(() => ({
    success: true, signal_name: 'finished', pending: true, token: 'ws42',
  }))
  const res = await tool.execute(
    { command: 'await_signal', params: { node_path: '/root/Main', signal_name: 'finished', timeout: 5 } },
    { signal: undefined },
  )
  assert.equal(res.pending, true)
  assert.equal(res.token, 'ws42')
  // 关键：没有第二次调用（不自动轮询）
  assert.equal(calls.length, 1)
  assert.equal(calls[0].command, 'await_signal')
})

test('await_signal 的返回里带上下一步指引（含 token）', async () => {
  const { tool } = toolWith(() => ({ success: true, pending: true, token: 'ws7', signal_name: 'x' }))
  const res = await tool.execute({ command: 'await_signal', params: { node_path: '/root/A', signal_name: 'x' } }, { signal: undefined })
  assert.match(res.next, /await_signal_poll/)
  assert.match(res.next, /ws7/)
})

test('await_signal_poll 在命令枚举里，可直接下发', () => {
  assert.ok(COMMANDS.includes('await_signal_poll'), 'COMMANDS 必须包含 await_signal_poll，否则 schema 校验会先拒绝它')
})

test('await_signal_poll 的结果原样透传', async () => {
  const { tool, calls } = toolWith(() => ({
    success: true, pending: false, received: true, signal_name: 'finished',
  }))
  const res = await tool.execute(
    { command: 'await_signal_poll', params: { token: 'ws42' } },
    { signal: undefined },
  )
  assert.equal(res.received, true)
  assert.equal(res.pending, false)
  assert.equal(calls[0].params.token, 'ws42')
})

test('其他命令仍是单次调用，没被特判影响', async () => {
  const { tool, calls } = toolWith((cmd) => ({ success: true, ok: cmd }))
  const res = await tool.execute({ command: 'get_performance', params: {} }, { signal: undefined })
  assert.equal(res.ok, 'get_performance')
  assert.equal(calls.length, 1)
})
