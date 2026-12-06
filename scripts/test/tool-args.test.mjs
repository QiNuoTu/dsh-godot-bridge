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

function harness() {
  const calls = []
  const rt = {
    async runGameCommand(command, params) {
      calls.push({ command, params })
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
