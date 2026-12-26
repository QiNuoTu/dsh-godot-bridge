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
import { COMMANDS } from '../../plugin/lib/constants.mjs'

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

test('screenshot 支持 save_path 直接写盘并回路径（新参数在索引里）', () => {
  assert.match(GD, /func _cmd_screenshot\(params: Dictionary\)/, '需要接收 params')
  assert.match(GD, /save_path/, '需要 save_path 分支')
  assert.match(GD, /_save_image_file_sync/, '写盘走统一的编码/落盘 helper')
  assert.match(GD, /image\.save_png\(target_path\)/, 'PNG 仍直接写盘')
  assert.match(GD, /_prepare_output_path/, '路径归一/自动建目录 helper')
  assert.match(GD, /"path": save_path/, '返回写盘路径')
  assert.match(GD, /make_dir_recursive_absolute/, '缺失父目录要自动创建')
  assert.match(GD, /_error_name/, '失败要给出可读的 error_name 而不是只回 error 7')
  assert.match(GD, /directory_created/, '回执要说明是否创建了目录')
  assert.match(GD, /return_image/, 'return_image:false 只要文件不返回图片')
  // dispatch 必须把 params 传进去，否则 save_path 永远读不到
  assert.match(GD, /"screenshot":\s*\n\s*await _cmd_screenshot\(params\)/, 'dispatch 要传 params')
})

test('参数索引随源码同步（screenshot 能查到全部新键）', () => {
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  assert.ok(spec.commands.screenshot, '索引里应有 screenshot')
  for (const key of ['save_path', 'return_image', 'format', 'quality', 'width', 'height', 'scale', 'region', 'async']) {
    assert.ok(spec.commands.screenshot.keys.includes(key), '索引缺 screenshot 键: ' + key)
  }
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

test('batch：dispatch 抽取成函数，子命令回执收进数组统一回包', () => {
  assert.match(GD, /func _dispatch_command\(command: String, params: Dictionary\)/, 'dispatch 必须独立，batch 才能顺序 await 子命令')
  assert.match(GD, /"batch":\s*\n\s*await _cmd_batch\(params\)/, 'dispatch 要挂上 batch')
  assert.match(GD, /func _cmd_batch\(params: Dictionary\)/, '需要 batch 处理函数')
  assert.match(GD, /_batch_depth/, '需要批处理标记，子命令响应不写 socket')
  assert.match(GD, /_batch_results/, '子命令回执暂存数组')
  assert.match(GD, /nested batch is not allowed/, '嵌套 batch 要明确拒绝')
  assert.match(GD, /"result[s]?": results|"results": results/, 'batch 回执带 results')
  assert.match(GD, /protocol":\s*8/, '改契约后协议升到 8')
  const runtime = readFileSync(new URL('../../plugin/lib/runtime.mjs', import.meta.url), 'utf8')
  assert.match(runtime, /const PROTOCOL = 8/)

  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  assert.deepEqual(spec.commands.batch.keys, ['commands'], '索引里 batch 只读 commands')
  assert.ok(Array.isArray(spec.commands.batch.notes) && spec.commands.batch.notes.length > 0, 'batch 要有语义说明')
})

test('未知参数键的回执附 accepted_keys（实际可用键名列表）', () => {
  assert.match(GD, /func _finalize_response\(data: Dictionary, command: String\)/, '统一补 warnings/accepted_keys')
  assert.match(GD, /data\["accepted_keys"\] = PARAM_SETS\[command\]/, '把该命令实际接受的键名列表带回去')
  assert.match(GD, /_current_command/, '需要记录当前命令名以查 PARAM_SETS')
  const dispatch = GD.indexOf('match command:')
  assert.ok(GD.indexOf('_collect_unknown_keys(command, params)') < dispatch, '未知键收集要在派发前')
})

test('click 支持 node_path / world_position，避免硬猜 3D 屏幕坐标', () => {
  const body = GD.slice(GD.indexOf('func _cmd_click'), GD.indexOf('func _cmd_key_press'))
  assert.match(body, /params\.get\("node_path"/)
  assert.match(body, /params\.get\("world_position"/)
  assert.match(body, /unproject_position/)
  assert.match(body, /get_global_transform_with_canvas/)
  assert.match(body, /resolved_from/)
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  for (const key of ['x', 'y', 'button', 'node_path', 'world_position']) {
    assert.ok(spec.commands.click.keys.includes(key), 'click 索引缺键: ' + key)
  }
})

test('key_press 支持 route:"viewport"，未知键回执列出 available_keys', () => {
  const body = GD.slice(GD.indexOf('func _cmd_key_press'), GD.indexOf('func _cmd_mouse_move'))
  assert.match(body, /params\.get\("route"/)
  assert.match(body, /push_input/)
  assert.match(body, /available_keys/)
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  assert.ok(spec.commands.key_press.keys.includes('route'), 'key_press 索引缺 route')
})

test('spawn_node 与 headless operations 对未知属性给出实际可用属性列表', () => {
  const spawn = GD.slice(GD.indexOf('func _cmd_spawn_node'), GD.indexOf('func _cmd_set_shader_param'))
  assert.match(spawn, /_object_property_names/)
  assert.match(spawn, /Unknown property\(ies\)/)
  assert.match(spawn, /available_properties/)

  const ops = readFileSync(new URL('../../plugin/godot_operations.gd', import.meta.url), 'utf8')
  assert.match(ops, /func _is_known_property/)
  assert.match(ops, /func _report_unknown_properties/)
  assert.match(ops, /Available properties:/)
  for (const fn of ['modify_node', 'create_resource', 'manage_resource']) {
    const start = ops.indexOf('func ' + fn + '(')
    assert.ok(start >= 0, '缺少函数 ' + fn)
    const next = ops.indexOf('\nfunc ', start + 5)
    const body = ops.slice(start, next < 0 ? ops.length : next)
    assert.match(body, /_is_known_property/, fn + ' 要校验属性名')
  }
})

test('set_shader_param 未知 uniform 时列出 available_parameters', () => {
  const body = GD.slice(GD.indexOf('func _cmd_set_shader_param'), GD.indexOf('func _cmd_audio_play'))
  assert.match(body, /get_shader_uniform_list/)
  assert.match(body, /available_parameters/)
  assert.match(body, /Unknown shader parameter/)
})

test('eval 编译失败提示覆盖字典键加引号 / := Variant / 块作用域 / 脱离场景', () => {
  const body = GD.slice(GD.indexOf('func _cmd_eval'), GD.indexOf('func _indent_code'))
  assert.match(body, /dictionary keys must be quoted/)
  assert.match(body, /Variant/)
  assert.match(body, /block-scoped/)
  assert.match(body, /detached Node/)
  const note = GD.slice(GD.indexOf('## @note Code is wrapped in `func _run():`'), GD.indexOf('func _cmd_eval'))
  assert.match(note, /quoted/)
  assert.match(note, /block-scoped/)
  assert.match(note, /queue_free/)
})

test('get_performance 启动瞬间不报误导性的 fps=1', () => {
  const body = GD.slice(GD.indexOf('func _cmd_get_performance'), GD.indexOf('func _cmd_get_instance_info'))
  assert.match(body, /fps_provisional/)
  assert.match(body, /fps_source/)
  assert.match(body, /fps_monitor/)
  assert.match(body, /1\.0 \/ process_time/, '预热期用 1/frame_time 计算')
  assert.match(body, /Engine\.get_process_frames\(\)/, '必须用 process frames：headless 下 frames_drawn 可能恒为 0')
  assert.match(body, /get_frames_drawn/, '注释里说明为何不用 frames_drawn')
  assert.match(body, /process_frames < 8/)
  assert.match(body, /elapsed_ms < 2000/)
})

test('godot_operations 在纹理缺导入时给出 import_resources 提示', () => {
  const ops = readFileSync(new URL('../../plugin/godot_operations.gd', import.meta.url), 'utf8')
  const body = ops.slice(ops.indexOf('func load_sprite'), ops.indexOf('func export_mesh_library'))
  assert.match(body, /FileAccess\.file_exists\(full_texture_path\)/)
  assert.match(body, /import_resources/)
})

// ── 0.3.0 新增契约：优雅退出、帧控制、序列、采样、UI 语义、场景树过滤 ──────

test('新增命令同时进入 COMMANDS enum 与 dispatch', () => {
  const added = ['quit', 'pause_game', 'step_frames', 'capture_sequence', 'record_video', 'capture_on_event', 'capture_on_event_poll', 'run_sequence', 'profile', 'ui_regions']
  for (const name of added) {
    assert.ok(COMMANDS.includes(name), 'COMMANDS 缺命令: ' + name + '（schema enum 会先拒绝它）')
    assert.match(GD, new RegExp('"' + name + '":\\s*\\n\\s*(?:await\\s+)?_cmd_' + name + '\\('), 'dispatch 缺命令: ' + name)
  }
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  for (const name of added) assert.ok(spec.commands[name], '命令索引缺: ' + name)
})

test('quit 优雅退出：传播 WM_CLOSE_REQUEST 并在退出前回带快照', () => {
  assert.match(GD, /NOTIFICATION_WM_CLOSE_REQUEST/)
  const body = GD.slice(GD.indexOf('func _cmd_quit'), GD.indexOf('func _do_quit'))
  assert.match(body, /_session_snapshot\(\)/, '退出前快照')
  assert.match(body, /_send_response\(/, '先回包再退出')
  assert.match(body, /_do_quit\(graceful, delay_frames, fallback_frames, exit_code\)/)
  assert.match(body, /"success": true[\s\S]*"quit_requested": true/)
  const doQuit = GD.slice(GD.indexOf('func _do_quit'), GD.indexOf('func _cmd_pause_game'))
  assert.match(doQuit, /tree\.root\.propagate_notification\(NOTIFICATION_WM_CLOSE_REQUEST\)/)
  assert.match(doQuit, /close_requested\.emit\(\)/)
  assert.match(doQuit, /tree\.quit\(exit_code\)/)
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  for (const key of ['graceful', 'delay_frames', 'fallback_frames', 'exit_code']) {
    assert.ok(spec.commands.quit.keys.includes(key), 'quit 索引缺: ' + key)
  }
})

test('精确帧控制：pause_game / step_frames 单帧推进并在 post_draw 重新冻结', () => {
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  assert.ok(spec.commands.pause_game.keys.includes('paused'))
  for (const key of ['frames', 'physics', 'frame_type', 'pause_after']) assert.ok(spec.commands.step_frames.keys.includes(key), 'step_frames 索引缺: ' + key)
  const step = GD.slice(GD.indexOf('func _step_one_render_frame'), GD.indexOf('func _step_one_physics_frame'))
  assert.match(step, /await tree\.process_frame/, '在 process_frame 时解冻')
  assert.match(step, /_freeze_start_step\(\)/)
  assert.match(step, /frame_post_draw/, '渲染完成后重新冻结')
  assert.match(step, /DisplayServer\.get_name\(\) == "headless"/, 'headless 退回 process_frame')
  assert.match(step, /_freeze_finish_step\(true\)/)
  const advance = GD.slice(GD.indexOf('func _advance_game_frames'), GD.indexOf('# --- Condition helpers'))
  assert.match(advance, /tree\.paused = true/, '步进前先冻结')
  assert.match(advance, /"paused": tree\.paused/, '结束后报告暂停状态')
  assert.match(advance, /"interrupted": interrupted/, '提前暂停要报告 interrupted')
  assert.match(advance, /_freeze_start_step\(\)/)
  assert.match(advance, /_freeze_finish_step\(interrupted or pause_after\)/)
})

test('capture_sequence / record_video：连续帧捕获、选择器与 manifest', () => {
  const seq = GD.slice(GD.indexOf('func _cmd_capture_sequence'), GD.indexOf('func _cmd_record_video'))
  assert.match(seq, /frames_raw is Array/)
  assert.match(seq, /count > 0/)
  assert.match(seq, /every/)
  assert.match(seq, /interval/)
  assert.match(seq, /step_mode/)
  assert.match(seq, /_run_capture_targets\(/)
  assert.match(seq, /"captures": captures/)
  const rec = GD.slice(GD.indexOf('func _cmd_record_video'), GD.indexOf('# ══════════════════════════════════════════════════════════════════════════\n# 表达式求值'))
  assert.match(rec, /_capture_and_queue\(/)
  assert.match(rec, /_manifest\.json/)
  assert.match(rec, /JSON\.stringify\(manifest/)
  assert.match(rec, /"manifest_path": manifest_display/)
  assert.match(rec, /avg_fps/)
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  for (const key of ['frames', 'save_dir', 'prefix', 'format', 'quality', 'width', 'height', 'scale', 'region', 'step', 'physics']) {
    assert.ok(spec.commands.capture_sequence.keys.includes(key), 'capture_sequence 索引缺: ' + key)
  }
  for (const key of ['frames', 'save_dir', 'list_files', 'step']) assert.ok(spec.commands.record_video.keys.includes(key), 'record_video 索引缺: ' + key)
})

test('截图增强：format/quality/region/resize/return_image/async 与 worker 编码', () => {
  const body = GD.slice(GD.indexOf('func _cmd_screenshot'), GD.indexOf('func _prepare_output_path'))
  for (const key of ['return_image', 'format', 'quality', 'width', 'height', 'scale', 'region', 'async']) {
    assert.ok(body.includes('params.get("' + key + '"'), 'screenshot 未读取参数: ' + key)
  }
  assert.match(body, /return_image:false requires save_path/)
  assert.match(body, /_normalize_capture_options\(/)
  assert.match(body, /_grab_viewport_image\(/)
  const helpers = GD.slice(GD.indexOf('func _normalize_capture_options'), GD.indexOf('func _grab_viewport_image'))
  assert.match(helpers, /region has unknown key/)
  assert.match(helpers, /scale/)
  const grab = GD.slice(GD.indexOf('func _grab_viewport_image'), GD.indexOf('func _save_image_file_sync'))
  assert.match(grab, /get_region\(Rect2i/)
  assert.match(grab, /image\.resize\(/, '自定义分辨率')
  assert.match(grab, /INTERPOLATE_BILINEAR/)
  const save = GD.slice(GD.indexOf('func _save_image_file_sync'), GD.indexOf('func _await_rendered_frame'))
  assert.match(save, /save_jpg\(target_path, clampf\(float\(quality\) \/ 100\.0/, 'JPEG 质量 1-100 映射到引擎 0..1')
  assert.match(save, /save_png\(target_path\)/)
  assert.match(save, /WorkerThreadPool\.add_task/, '异步编码/写盘')
  assert.match(save, /save_jpg_to_buffer/)
  assert.match(GD, /"media_type": "image\/jpeg" if fmt == "jpg" else "image\/png"/)
})

test('capture_on_event：condition / signal 两种触发、post_frames 与轮询', () => {
  const reg = GD.slice(GD.indexOf('func _cmd_capture_on_event'), GD.indexOf('func _cmd_capture_on_event_poll'))
  assert.match(reg, /condition/)
  assert.match(reg, /signal_name/)
  assert.match(reg, /Pass either condition OR node_path\+signal_name/)
  assert.match(reg, /available_signals/)
  assert.match(reg, /_event_watchers\[token\] = w/)
  assert.match(reg, /fails to connect|Failed to connect/, 'connect 失败要明确报错')
  const anyHandler = GD.slice(GD.indexOf('func _on_event_signal_any'), GD.indexOf('func _cmd_capture_on_event'))
  assert.match(anyHandler, /__gdb_watcher_marker__/, '绑定 marker 识别 token，兼容任意参数个数的信号')
  const trigger = GD.slice(GD.indexOf('func _on_event_trigger'), GD.indexOf('func _cmd_run_sequence'))
  assert.match(trigger, /cooldown_until/)
  assert.match(trigger, /target_frame/)
  assert.match(trigger, /post_frames/)
  for (const fn of ['_watcher_tick', '_watcher_finish', '_watcher_check_done', '_event_watchers_on_physics']) {
    assert.match(GD, new RegExp('func ' + fn + '\\('), '缺少 ' + fn)
  }
  const poll = GD.slice(GD.indexOf('func _cmd_capture_on_event_poll'), GD.indexOf('func _public_capture'))
  assert.match(poll, /cancel/)
  assert.match(poll, /remove/)
  assert.match(poll, /"captures": caps/)
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  for (const key of ['condition', 'node_path', 'signal_name', 'save_dir', 'post_frames', 'max_captures', 'cooldown_frames', 'timeout_frames', 'timeout_seconds', 'base_path', 'physics']) {
    assert.ok(spec.commands.capture_on_event.keys.includes(key), 'capture_on_event 索引缺: ' + key)
  }
  for (const key of ['token', 'cancel', 'remove']) assert.ok(spec.commands.capture_on_event_poll.keys.includes(key))
})

test('run_sequence：步骤校验、断言、等待、捕获与子命令复用', () => {
  const seqStart = GD.indexOf('func _sequence_step_kind')
  const seq = GD.slice(seqStart, GD.indexOf('func _exit_tree', seqStart))
  for (const kind of ['"key"', '"wait_frames"', '"wait_until"', '"eval"', '"assert"', '"click"', '"capture"', '"capture_frames"', '"check_errors"']) {
    assert.ok(seq.includes(kind), 'run_sequence 缺步骤类型: ' + kind)
  }
  assert.match(seq, /_sequence_step_kind\(st\)/)
  assert.match(seq, /step mixes several step kinds/)
  assert.match(seq, /accepted step keys/)
  assert.match(seq, /_eval_expression\(a_expr, a_base_res\["base"\]\)/, 'assert 用 Expression 在当前场景上求值')
  assert.match(seq, /"assertions": assertions/)
  assert.match(seq, /"vars": vars/)
  assert.match(seq, /stop_on_fail/)
  assert.match(seq, /_run_capture_targets\(/)
  assert.match(seq, /"check_errors"/)
  assert.match(GD, /func _invoke_sequence_command\(/, '子命令复用 batch 收集机制')
  assert.match(seq, /"perf_start": perf_start/)
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  for (const key of ['steps', 'save_dir', 'prefix', 'format', 'quality', 'width', 'height', 'scale', 'region', 'stop_on_fail']) {
    assert.ok(spec.commands.run_sequence.keys.includes(key), 'run_sequence 索引缺: ' + key)
  }
})

test('profile：逐帧采样、百分位/1% low、CSV/JSON 导出', () => {
  const body = GD.slice(GD.indexOf('func _profile_on_process'), GD.indexOf('func _cmd_profile'))
  assert.match(body, /_profile_samples\.append/)
  assert.match(body, /fps_1pct_low/)
  assert.match(body, /fps_0p1pct_low/)
  assert.match(body, /frame_ms/)
  assert.match(body, /cpu_process_ms/)
  assert.match(body, /physics_ms/)
  assert.match(body, /memory_static_bytes/)
  assert.match(body, /draw_calls/)
  assert.match(body, /primitives/)
  assert.match(body, /slowest_frames/)
  assert.match(GD, /func _profile_write_csv\(/)
  assert.match(GD, /func _profile_write_json\(/)
  assert.match(GD, /_profile_on_process\(\)/, '_process 里要调用采样')
  const cmd = GD.slice(GD.indexOf('func _cmd_profile'), GD.indexOf('# --- UI semantic regions ---'))
  for (const action of ['"start"', '"stop"', '"status"', '"reset"', '"mark"']) assert.ok(cmd.includes(action), 'profile 缺 action: ' + action)
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  assert.deepEqual(Object.keys(spec.commands.profile.actions).sort(), ['mark', 'reset', 'start', 'status', 'stop'])
  for (const key of ['save_path', 'output_format', 'include_series', 'interval_frames', 'max_samples', 'top_slowest', 'label', 'events', 'snapshot', 'compare_to', 'threshold_ms', 'top']) {
    assert.ok(spec.commands.profile.keys.includes(key), 'profile 索引缺: ' + key)
  }
})

test('ui_regions：注册表、节点派生区域、点击/调用与响应不占用协议 id', () => {
  const reg = GD.slice(GD.indexOf('# --- UI semantic regions ---'), GD.indexOf('func _exit_tree'))
  assert.match(reg, /func register_ui_region\(entry: Dictionary\) -> Dictionary/)
  assert.match(reg, /func unregister_ui_region\(id: String\) -> bool/)
  assert.match(reg, /func clear_ui_regions\(\) -> void/)
  assert.match(reg, /func get_ui_region\(id: String\) -> Dictionary/)
  assert.match(reg, /func get_ui_regions\(\) -> Array/)
  assert.match(GD, /signal ui_region_activated\(id: String, region: Dictionary\)/)
  assert.match(reg, /ui_region_activated\.emit\(cid, region_pub\)/)
  assert.match(reg, /get_global_transform_with_canvas\(\)/, 'node_path 派生 Control 的屏幕矩形')
  assert.match(reg, /Input\.parse_input_event\(press_event\)/, 'click 模式注入真实鼠标按下')
  assert.match(reg, /node_obj\.call\(method\)/, 'invoke 模式调用方法')
  assert.match(reg, /emit_signal\(sig_name, cid, region_pub\)/)
  const cmd = GD.slice(GD.indexOf('func _cmd_ui_regions'), GD.indexOf('func _exit_tree'))
  assert.ok(!/"id": cid/.test(cmd), '响应顶层不能用 id：会被桥当成请求 id 回显而丢弃响包')
  assert.match(cmd, /"region_id": cid/)
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  assert.deepEqual(Object.keys(spec.commands.ui_regions.actions).sort(), ['clear', 'click', 'get', 'list', 'register', 'unregister', 'update'])
  for (const key of ['action', 'id', 'name', 'label', 'rect', 'x', 'y', 'width', 'height', 'state', 'enabled', 'visible', 'node_path', 'method', 'signal_name', 'group', 'include_hidden', 'mode', 'button']) {
    assert.ok(spec.commands.ui_regions.keys.includes(key), 'ui_regions 索引缺: ' + key)
  }
})

test('get_scene_tree：过滤、摘要与增量对比参数进入索引并实现', () => {
  const treeStart = GD.indexOf('func _cmd_get_scene_tree')
  const treeCode = GD.slice(treeStart, GD.indexOf('func _make_tree_matcher', treeStart))
  for (const key of ['root_path', 'max_depth', 'type_filter', 'name_filter', 'changes_only', 'summary']) {
    assert.ok(treeCode.includes('params.get("' + key + '"'), 'get_scene_tree 未读取: ' + key)
  }
  assert.match(treeCode, /summary/)
  assert.match(treeCode, /changes_only/)
  assert.match(treeCode, /baseline/)
  assert.match(treeCode, /type_changed/)
  assert.match(treeCode, /children_truncated/)
  assert.match(GD, /_tree_node_matches/)
  const spec = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))
  for (const key of ['root_path', 'max_depth', 'type_filter', 'name_filter', 'changes_only', 'summary']) {
    assert.ok(spec.commands.get_scene_tree.keys.includes(key), 'get_scene_tree 索引缺: ' + key)
  }
})

test('get_instance_info 报协议 8 与 user_dir', () => {
  const info = GD.slice(GD.indexOf('func _cmd_get_instance_info'), GD.indexOf('# --- Wait N Frames ---'))
  assert.match(info, /"protocol": 8/)
  assert.match(info, /"user_dir": OS\.get_user_data_dir\(\)/)
})
