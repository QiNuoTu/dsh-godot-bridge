// 服务端契约：插件与游戏内 autoload 必须说同一个协议版本。
//
// 协议号两边各写一份（runtime.mjs 的 PROTOCOL、mcp_interaction_server.gd 的
// get_instance_info），最容易漂移：改了服务端行为忘了升号，插件就会去接管
// 一个缺新行为的旧实例，表面"接管成功"、实际一条新行为都不生效。
//
// 这条测试是静态的：不需要 Godot，也不启动游戏。
//
// 运行：node --test scripts/test/server-contract.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const GD = readFileSync(new URL('../../plugin/mcp_interaction_server.gd', import.meta.url), 'utf8')
const RUNTIME = readFileSync(new URL('../../plugin/lib/runtime.mjs', import.meta.url), 'utf8')

function protocolOf(source, pattern) {
  const match = source.match(pattern)
  assert.ok(match, '未找到协议版本声明')
  return Number(match[1])
}

test('插件要求的协议版本与 autoload 上报的一致', () => {
  const client = protocolOf(RUNTIME, /const PROTOCOL = (\d+)/)
  const server = protocolOf(GD, /"protocol":\s*(\d+)/)
  assert.equal(client, server, '改了一边就必须同步另一边: runtime=' + client + ', autoload=' + server)
  assert.ok(client >= 5, '本次新增了 bake / http_request / websocket 的失败语义')
})

test('get_property 对不存在的属性报错，而不是返回 success/null', () => {
  assert.match(GD, /func _visible_property_names\(/, '需要有属性名清单用于报错时给出候选')
  const body = GD.slice(GD.indexOf('func _cmd_get_property'), GD.indexOf('func _cmd_set_property'))
  assert.match(body, /if not names\.has\(property\)/, '读取前必须检查属性是否存在')
  assert.match(body, /"error": "Property not found/, '缺失时返回 error')
  assert.match(body, /available_properties/, '附上可用的属性名')
  assert.ok(!/success.*value.*_variant_to_json\(node\.get\(property\)\)/s.test(body.slice(0, body.indexOf('if not names.has'))),
    '检查必须发生在取值之前')
})

test('set_property 写入前做类型校验并报期望/实际类型', () => {
  assert.match(GD, /func _type_accepts\(/, '需要类型兼容判断')
  assert.match(GD, /func _type_name_of\(/, '报错要能说出类型名')
  const body = GD.slice(GD.indexOf('func _cmd_set_property'), GD.indexOf('func _cmd_call_method'))
  assert.match(body, /if not names\.has\(property\)/, '写入前必须检查属性是否存在')
  assert.match(body, /Type mismatch for %s\.%s/, '类型不匹配要明确报错')
  assert.match(body, /"expected":/, '"expected" 与 "actual" 都要回传')
  assert.match(body, /"actual":/)
  // 校验必须早于写入
  assert.ok(body.indexOf('_type_accepts') < body.indexOf('node.set(property, value)'),
    '类型校验必须发生在 node.set 之前')
})

test('screenshot 支持 save_path，直接写盘并回路径', () => {
  assert.match(GD, /func _cmd_screenshot\(params: Dictionary\)/, '需要接收 params')
  assert.match(GD, /save_path/, '需要 save_path 分支')
  assert.match(GD, /image\.save_png\(save_path\)/, '应直接写盘而不是先编码 base64')
  assert.match(GD, /"path": save_path/, '返回写盘路径')
  // dispatch 必须把 params 传进去，否则 save_path 永远读不到
  assert.match(GD, /"screenshot":\s*\n\s*await _cmd_screenshot\(params\)/, 'dispatch 要传 params')
})

test('参数索引随源码同步（screenshot 能查到 save_path）', () => {
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  assert.ok(spec.commands.screenshot, '索引里应有 screenshot')
  assert.deepEqual(spec.commands.screenshot.keys, ['save_path'], '索引应由源码重新生成')
})

test('environment 必须声明 set 分支（隐式 fallthrough 曾让 spec 只写 get）', () => {
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  const entry = spec.commands.environment
  assert.ok(entry, '索引里应有 environment')
  assert.deepEqual(Object.keys(entry.actions).sort(), ['get', 'set'],
    'set 是唯一的写入分支；只声明 get 会让调用方按 spec 传 get 而静默无变化')
  assert.ok(entry.keys.length >= 15, '写入参数键也要留在索引里，实际 ' + entry.keys.length)
  const sets = GD.slice(GD.indexOf("if action == \"set\""))
  assert.ok(sets.length > 0, '源码里必须显式出现 action == "set"，生成脚本才看得见')
})

test('每个命令：源码里出现的 action 字面量都已在索引中声明', () => {
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  const problems = []
  for (const [name, entry] of Object.entries(spec.commands)) {
    const declared = Object.keys(entry.actions)
    const start = GD.indexOf('func _cmd_' + name + '(')
    if (start < 0) continue
    const next = GD.indexOf('\nfunc ', start + 5)
    const body = GD.slice(start, next < 0 ? GD.length : next)
    const literals = [...body.matchAll(/action\s*==\s*"([a-z_0-9]+)"/g)].map((m) => m[1])
    for (const literal of new Set(literals)) {
      if (!declared.includes(literal)) problems.push(name + ': 源码有 "' + literal + '"，索引只有 ' + JSON.stringify(declared))
    }
  }
  assert.deepEqual(problems, [], '改了分支就要 npm run docs:params 重新生成索引')
})

test('服务端用生成的 PARAM_SETS 检查未知参数键', () => {
  assert.match(GD, /const PARAM_SETS: Dictionary/, '缺少生成的参数白名单')
  assert.match(GD, /_unknown_keys/, '需要记录本条的未知键')
  assert.match(GD, /unknown parameter key\(s\)/, '回执要说明哪些键没生效')
  // 校验必须发生在派发之前，否则命令已经执行完了才警告
  const dispatch = GD.indexOf('match command:')
  assert.ok(GD.indexOf('_unknown_keys = []') < dispatch, '未知键计算要在派发前')
})

test('I/O 类命令不再把失败折叠成 success', () => {
  const nav = GD.slice(GD.indexOf('func _cmd_navigation_3d'), GD.indexOf('func _cmd_physics_3d'))
  assert.match(nav, /polygon_count/, 'bake 回执要报多边形数')
  assert.match(nav, /"success": polygons > 0/, '空网格必须是 success:false')
  assert.match(nav, /_mark_nav_bake_done/, '要等烘焙真正结束，而不是固定等两帧')
  assert.match(nav, /_nav_bake_done/, 'bake_finished 的落点必须是成员变量——lambda 按值捕获改不到局部变量')

  const http = GD.slice(GD.indexOf('func _cmd_http_request'), GD.indexOf('func _cmd_websocket'))
  assert.match(http, /status_code > 0/, '只有拿到响应才算 success')
  assert.match(http, /No HTTP response/, 'status_code 0 要给出原因')
  assert.match(http, /_http_result_name/, '要把 Result 枚举翻译成可读原因')

  const ws = GD.slice(GD.indexOf('func _cmd_websocket'), GD.indexOf('func _cmd_multiplayer'))
  assert.match(ws, /WebSocketPeer\.STATE_OPEN/, 'connect 必须等到 OPEN 才报成功')
  assert.match(ws, /"connected": false/, '失败要明确 connected:false')
  assert.match(GD, /"websocket":\s*\n\s*await _cmd_websocket\(params\)/, 'dispatch 必须 await，否则等不到握手结果')
})

test('eval 编译失败要回传源码与起始行，而不是只给一个错误码', () => {
  const body = GD.slice(GD.indexOf('func _cmd_eval'), GD.indexOf('func _indent_code'))
  assert.match(body, /"source_code": script_source/, '要把包装后的源码回传，调用方才能自己数行')
  assert.match(body, /user_code_start_line/, '要说明用户代码从第几行开始')
  // hint 必须中性：拼上 "Godot said: <原话>" 之后不能再说一句「拿不到消息」自我否定。
  assert.match(body, /Check these in order/, '排查清单保留')
  assert.doesNotMatch(body, /does not expose the parse message/, '引用了原话就别再说拿不到原话')
  assert.match(body, /_mixed_indent/, '要检测空格缩进（最常见原因）')
  assert.match(body, /unbalanced brackets/, '要有括号/引号排查项')
  // 运行时 null 必须指路到 debug output，否则调用方以为代码没执行
  assert.match(body, /runtime error/)
  assert.match(body, /godot_get_debug_output/)
})

test('key_press 的 key 模式在回执里自己说明是一帧敲击', () => {
  const body = GD.slice(GD.indexOf('func _cmd_key_press'), GD.indexOf('func _cmd_mouse_move'))
  assert.match(body, /one-frame tap/, 'key 会自动松开，回执必须讲清楚')
  assert.match(body, /Input\.action_press/, '要指向按住键的正确做法')
  assert.match(body, /auto-release|released automatically/)
})

test('PARAM_SETS 覆盖 environment 的 get/set 参数，与索引同源', () => {
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  const entry = spec.commands.environment
  const declared = new Set(entry.keys)
  for (const action of Object.keys(entry.actions)) {
    for (const key of entry.actions[action]) declared.add(key)
  }
  // 只在 PARAM_SETS 块里找：ACTION_SETS 也有同名条目，直接 match 会命中它。
  const paramsBlock = GD.slice(GD.indexOf('# BEGIN GENERATED PARAMS'), GD.indexOf('# END GENERATED PARAMS'))
  const line = paramsBlock.match(/"environment":\s*\[([^\]]+)\]/)
  assert.ok(line, 'PARAM_SETS 里应有 environment')
  const inServer = new Set([...line[1].matchAll(/"([a-z_0-9]+)"/g)].map((m) => m[1]))
  for (const key of declared) {
    assert.ok(inServer.has(key), '索引有、服务端白名单没有: ' + key + '（两边要一起重新生成）')
  }
  assert.ok(inServer.has('fog_enabled'))
  assert.ok(inServer.has('action'))
})
