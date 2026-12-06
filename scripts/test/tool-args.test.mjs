// 工具参数必须真的到达命令里。
//
// `godot_screenshot` 曾经声明漏了 save_path、execute 又固定传空 params，于是
// 服务端回「下次传 save_path」——而这个专用工具根本传不进去，提示与能力自相
// 矛盾。这类「声明了但没接线」的缺口在小工具层最容易被忽略，所以单独测。
//
// 运行：node --test scripts/test/tool-args.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createInteractionTools } from '../../plugin/tools/interaction.mjs'

function harness(reply) {
  const calls = []
  const rt = {
    async runGameCommand(command, params, timeoutMs) {
      calls.push({ command, params, timeoutMs })
      if (reply !== undefined) return reply
      return { success: true, command, params }
    },
    sleep() { return Promise.resolve() },
    debuggerTrapResult() { return null },
  }
  const tools = createInteractionTools((o) => o, rt)
  return { tools, calls, find: (name) => tools.find((t) => t.name === name) }
}

test('godot_screenshot 声明了 save_path', () => {
  const { find } = harness()
  const tool = find('godot_screenshot')
  assert.ok(tool.properties.save_path, '缺少声明时传了也会被丢掉')
  assert.match(String(tool.properties.save_path.description), /path/i)
  assert.match(String(tool.description), /save_path/, '描述要说明这条路省掉 base64')
})

test('godot_screenshot 把 save_path 透传到命令 params', async () => {
  const { find, calls } = harness()
  const tool = find('godot_screenshot')
  const res = await tool.execute({ save_path: 'C:/tmp/shot.png' }, { signal: undefined })

  assert.equal(calls.length, 1)
  assert.equal(calls[0].command, 'screenshot')
  assert.equal(calls[0].params.save_path, 'C:/tmp/shot.png', '必须原样送到服务端')
  assert.equal(res.success, true)
})

test('godot_screenshot 不传 save_path 时不塞空键', async () => {
  const { find, calls } = harness()
  await find('godot_screenshot').execute({}, { signal: undefined })
  assert.deepEqual(calls[0].params, {}, '空字符串或未传都不应产生 save_path 键')
})

test('project_path 属于启动参数，不进命令 params', async () => {
  const { find, calls } = harness()
  await find('godot_screenshot').execute({ project_path: 'C:/proj', save_path: 'C:/tmp/a.png' }, { signal: undefined })
  assert.equal(calls[0].params.project_path, undefined, 'project_path 由运行时前置检查消费，不该下发')
  assert.equal(calls[0].params.save_path, 'C:/tmp/a.png')
})

// ── 业务超时 vs 传输超时 ────────────────────────────────────────────────────
// 服务端会用 "timeout" 描述业务结果（HTTP 没拿到响应、等信号超时……）。那些
// 是**已经收到的正常回包**，绝不能被当成「桥卡死」重新包装。

test('业务超时原样透传，不被误判成桥超时', async () => {
  const serverReply = {
    error: 'No HTTP response: timeout',
    status_code: 0,
    body: '',
    request_result: 'timeout',
    hint: 'status_code 0 means the request never produced a response.',
  }
  const { find } = harness(serverReply)
  const res = await find('godot_command').execute(
    { command: 'http_request', params: { url: 'http://127.0.0.1:1/', timeout: 5 } },
    { signal: undefined },
  )

  assert.equal(res.error, 'No HTTP response: timeout', '错误文本必须原样保留')
  assert.equal(res.status_code, 0, '业务字段不能丢')
  assert.equal(res.request_result, 'timeout')
  assert.ok(res.hint, '服务端给的修复指引要留着')
  assert.equal(res.diagnosis, undefined, '不能套上 unresponsive 诊断')
})

test('真正的传输超时才走通用诊断', async () => {
  const { find } = harness({ error: 'bridge timeout' })
  const res = await find('godot_command').execute({ command: 'eval', params: { code: '1' } }, { signal: undefined })

  assert.equal(res.error, 'bridge timeout')
  assert.equal(res.diagnosis, 'unresponsive')
  assert.ok(res.next, '要给出下一步')
})

test('工具层超时为游戏侧超时留出回包余量', async () => {
  const { find, calls } = harness()
  await find('godot_command').execute(
    { command: 'http_request', params: { url: 'http://x/', timeout: 20 } },
    { signal: undefined },
  )
  assert.equal(calls[0].timeoutMs, 23000, '应为 20s 游戏侧超时 + 3s 回包余量')
})

// ── 命令索引的批量查询 ──────────────────────────────────────────────────────
// 一轮里查七八个命令就七八个来回，实际会逼调用方去读源码。commands 数组
// 让一次调用取回多条。

test('godot_command_spec 支持一次查多个命令', () => {
  const { find } = harness()
  return find('godot_command_spec').execute({ commands: ['click', 'key_press', 'eval'] }).then((res) => {
    assert.ok(res.commands, '批量查询返回 commands 映射')
    assert.deepEqual(Object.keys(res.commands).sort(), ['click', 'eval', 'key_press'])
    assert.ok(Array.isArray(res.commands.key_press.keys), '每条仍是完整的 spec 切片')
  })
})

test('godot_command_spec 单查仍保持原样', () => {
  const { find } = harness()
  return find('godot_command_spec').execute({ command: 'environment' }).then((res) => {
    assert.equal(res.command, 'environment')
    assert.deepEqual(res.actions.sort(), ['get', 'set'])
  })
})
