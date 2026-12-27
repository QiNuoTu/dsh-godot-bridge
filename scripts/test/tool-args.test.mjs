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

function harness(reply, debugText) {
  const calls = []
  const rt = {
    async runGameCommand(command, params, timeoutMs) {
      calls.push({ command, params, timeoutMs })
      if (reply !== undefined) return { ...reply }
      return { success: true, command, params }
    },
    sleep() { return Promise.resolve() },
    debuggerTrapResult() { return null },
    peekDebugOutput() { return debugText || '' },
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

test('godot_screenshot 不传 save_path 时自动给落盘路径，默认只回轻量路径', async () => {
  const { find, calls } = harness()
  const res = await find('godot_screenshot').execute({}, { signal: undefined })
  assert.ok(calls[0].params.save_path.startsWith('user://shots/shot-'), '缺 save_path 时由插件生成默认落盘路径')
  assert.ok(calls[0].params.save_path.endsWith('.png'))
  assert.equal(calls[0].params.return_image, false, '默认不内联图片')
  assert.equal(res.disk_only, true)
  assert.equal(res.return_image, false)
  assert.equal(res.auto_save_path, true)
  assert.equal(res.image, undefined)
  assert.equal(res.data, undefined)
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

// ── eval 编译失败：把引擎的 Parse Error 抓进回执 ───────────────────────────
// autoload 拿不到 reload() 的返回值，真正的 parse 消息只在游戏进程 stderr。
// 插件这侧捕获得到，于是不必再让调用方去 godot_get_debug_output 跑一趟。

const COMPILE_FAIL = {
  error: 'Failed to compile GDScript (error 43)',
  error_code: 43,
  user_code_start_line: 9,
  source_code: '...',
  hint: 'Godot does not expose the parse message, so check these in order: (1) ...',
}

const GODOT_STDERR = [
  'McpInteractionServer: Client connected',
  'SCRIPT ERROR: Parse Error: Mixed use of tabs and spaces for indentation.',
  '   at: GDScript::reload (gdscript://-9223372010145446447.gd:10)',
  '',
].join('\n')

test('eval 编译失败时把 Godot 的 Parse Error 与行号拼进回执', async () => {
  const { find } = harness(COMPILE_FAIL, GODOT_STDERR)
  const res = await find('godot_command').execute(
    { command: 'eval', params: { code: 'if true:\n    return 1' } },
    { signal: undefined },
  )

  assert.match(res.parse_error, /Mixed use of tabs and spaces/)
  assert.doesNotMatch(res.parse_error, /gdscript:\/\//, '临时虚拟路径是噪音，不该外泄')
  assert.doesNotMatch(res.hint, /gdscript:\/\//, 'hint 里也不带路径')
  assert.equal(res.error_line_in_your_code, 2, '包装行 10 − 起始行 9 + 1 = 用户第 2 行（第 9 行才是第 1 行）')
  assert.match(res.hint, /^Godot said: Parse Error: /, 'hint 必须把引擎原话放在最前面')
  assert.match(res.hint, /line 2 of your snippet/)
})

test('拿不到 stderr 时保持原样，不乱加字段', async () => {
  const { find } = harness(COMPILE_FAIL, '')
  const res = await find('godot_command').execute({ command: 'eval', params: { code: 'x' } }, { signal: undefined })
  assert.equal(res.parse_error, undefined)
  assert.equal(res.error_line_in_your_code, undefined)
  assert.match(res.hint, /check these in order/, '原有排查清单仍在')
})

test('parse 错误没有 at 行时只回消息，不编造行号', async () => {
  const { find } = harness(COMPILE_FAIL, 'SCRIPT ERROR: Parse Error: Unexpected token "=".')
  const res = await find('godot_command').execute({ command: 'eval', params: { code: 'x' } }, { signal: undefined })
  assert.match(res.parse_error, /Unexpected token/)
  assert.equal(res.error_line_in_your_code, undefined)
})

test('齐聚多条 Parse Error 时取最后一条', async () => {
  const multi = [
    'Parse Error: first problem.',
    '   at: GDScript::reload (gdscript://a.gd:10)',
    'Parse Error: second problem.',
    '   at: GDScript::reload (gdscript://a.gd:11)',
  ].join('\n')
  const { find } = harness(COMPILE_FAIL, multi)
  const res = await find('godot_command').execute({ command: 'eval', params: { code: 'x' } }, { signal: undefined })
  assert.match(res.parse_error, /second problem/)
  assert.equal(res.error_line_in_your_code, 3, '11 − 9 + 1')
})

test('非 eval 命令不会去翻调试输出', async () => {
  const { find } = harness({ success: true }, GODOT_STDERR)
  const res = await find('godot_command').execute({ command: 'get_property', params: {} }, { signal: undefined })
  assert.equal(res.parse_error, undefined)
})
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
