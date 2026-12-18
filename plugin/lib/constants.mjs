/**
 * godot-bridge — 常量层
 * ======================
 * 零依赖、无副作用的静态值：端口、命名空间、指引文案、TCP 桥脚本、
 * 命令枚举、键码表与常驻 system-prompt 段落。
 *
 * 这一层被 runtime / tools / 入口共同引用，因此不允许 import 任何
 * 运行时服务（ctx / subprocess / fs），否则会破坏可测试性。
 */

/** 交互服务器默认端口。 */
export const PORT = 9090

/** 引擎路径缺失时返回给模型的统一指引。 */
export const GODOT_PATH_GUIDANCE = 'No Godot engine path is available. Ask the user where their Godot executable is and persist it with the godot_set_engine_path tool (it writes the profile patch and applies immediately), set it in the GUI (Plugins -> godot-bridge -> the "Godot engine path" field), add `godot` to PATH, pass the godot_path tool argument, or set `godotPath` by hand via a `config:` block on the `tool-godot-bridge` row of the profile\'s cordis.patch.yml.'

/**
 * 一次性 node 桥：连接游戏内 TCP 服务器，发一条换行分隔的 JSON 命令，
 * 打印第一条完整响应行。
 * 注意：`node -e <script> <cmd> <paramsJson> <timeoutMs> <port>` 的额外
 * 参数落在 process.argv[1..4]（argv[0] 是 node 自身）。
 */
export const BRIDGE = [
  "var NL=String.fromCharCode(10);",
  "var net=require('net');",
  "var cmd=process.argv[1]||'';",
  "var params={};",
  "try{params=JSON.parse(process.argv[2]||'{}');}catch(e){}",
  "var to=parseInt(process.argv[3]||'20000',10);if(!(to>0)){to=20000;}",
  "var prt=parseInt(process.argv[4]||'9090',10);if(!(prt>0&&prt<=65535)){prt=9090;}",
  "var sock=net.connect(prt,'127.0.0.1');",
  "var buf='',done=false;",
  "function fin(obj){if(done){return;}done=true;clearTimeout(t);try{sock.destroy();}catch(e){}process.stdout.write(JSON.stringify(obj));}",
  "var t=setTimeout(function(){fin({error:'bridge timeout'});},to);",
  "sock.on('connect',function(){sock.write(JSON.stringify({command:cmd,params:params,id:1})+NL);});",
  "sock.on('data',function(d){buf+=d.toString();for(;;){var i=buf.indexOf(NL);if(i<0){break;}var line=buf.slice(0,i).trim();buf=buf.slice(i+1);if(!line){continue;}try{fin(JSON.parse(line));return;}catch(e){}}});",
  "sock.on('error',function(e){fin({error:'tcp:'+e.message});});",
  "sock.on('close',function(){fin({error:'connection closed'});});",
].join('')

/** godot_command 的游戏内命令枚举（由 mcp_interaction_server.gd 的 match 语句生成）。 */
export const COMMANDS = [
  'batch', 'screenshot', 'click', 'key_press', 'eval', 'wait', 'mouse_move',
  'get_ui_elements', 'get_scene_tree', 'get_property', 'set_property',
  'call_method', 'get_node_info', 'instantiate_scene', 'remove_node',
  'change_scene', 'pause', 'get_performance', 'connect_signal',
  'disconnect_signal', 'emit_signal', 'play_animation', 'tween_property',
  'get_nodes_in_group', 'find_nodes_by_class', 'reparent_node', 'key_hold',
  'key_release', 'scroll', 'mouse_drag', 'gamepad', 'get_camera',
  'set_camera', 'raycast', 'get_audio', 'spawn_node', 'set_shader_param',
  'audio_play', 'audio_bus', 'navigate_path', 'tilemap', 'add_collision',
  'environment', 'manage_group', 'create_timer', 'set_particles',
  'create_animation', 'serialize_state', 'physics_body', 'create_joint',
  'bone_pose', 'ui_theme', 'viewport', 'debug_draw', 'http_request',
  'websocket', 'multiplayer', 'rpc', 'touch', 'input_state', 'input_action',
  'list_signals', 'await_signal', 'script', 'window', 'os_info', 'time_scale',
  'process_mode', 'world_settings', 'csg', 'multimesh', 'procedural_mesh',
  'light_3d', 'mesh_instance', 'gridmap', '3d_effects', 'gi', 'path_3d',
  'sky', 'camera_attributes', 'navigation_3d', 'physics_3d', 'canvas',
  'canvas_draw', 'light_2d', 'parallax', 'shape_2d', 'path_2d', 'physics_2d',
  'animation_tree', 'animation_control', 'skeleton_ik', 'audio_effect',
  'audio_bus_layout', 'audio_spatial', 'locale', 'ui_control', 'ui_text',
  'ui_popup', 'ui_tree', 'ui_item_list', 'ui_tabs', 'ui_menu', 'ui_range',
  'render_settings', 'resource', 'video', 'terrain',
  'await_signal_poll',
]

/** godot_headless_op 的静态操作枚举（godot_operations.gd）。 */
export const HEADLESS_OPS = [
  'import_resources', 'create_scene', 'add_node', 'load_sprite', 'export_mesh_library',
  'save_scene', 'get_uid', 'resave_resources', 'read_scene',
  'modify_node', 'remove_node', 'attach_script', 'create_resource',
  'manage_resource', 'manage_scene_signals', 'manage_theme_resource',
  'manage_scene_structure',
]

/**
 * godot_project_op 的分支枚举。
 *
 * 这七个原本是各自独立的工具（合计约 580 token 的 schema，每轮常驻）。
 * 合并成一个分派工具后只剩一份描述，代价是参数不再有逐字段 schema——
 * 所以每条分支的合法键必须在工具层显式校验并回报，绝不能让拼错的键
 * 悄悄失效（那正是 get_property 静默返回 null 的同类问题）。
 */
export const PROJECT_OPS = [
  'create_project',
  'create_script',
  'set_setting',
  'manage_autoloads',
  'manage_input_map',
  'manage_export_presets',
  'export',
]

/** 每个分支接受的参数键。未知键在工具层直接报错并列出该分支的合法键。 */
export const PROJECT_OP_KEYS = {
  create_project: ['project_name', 'dotnet', 'features', 'directory'],
  create_script: ['script_path', 'extends', 'class_name', 'methods', 'source'],
  set_setting: ['section', 'key', 'value', 'value_type'],
  manage_autoloads: ['action', 'name', 'script_path', 'enabled'],
  manage_input_map: ['action', 'action_name', 'key', 'keycode', 'deadzone'],
  manage_export_presets: ['action', 'name', 'platform', 'runnable'],
  export: ['preset_name', 'output_path', 'debug', 'godot_path'],
}

/**
 * Godot 4 物理键码（KEY_SPECIAL = 4194304；ASCII 键即其 ASCII 值）。
 */
export const GODOT_KEYCODES = {
  'SPACE': 32, 'ENTER': 4194309, 'RETURN': 4194309, 'ESCAPE': 4194305, 'ESC': 4194305,
  'TAB': 4194306, 'CAPSLOCK': 4194307, 'CAPS_LOCK': 4194307, 'BACKSPACE': 4194308,
  'INSERT': 4194310, 'DELETE': 4194311, 'HOME': 4194312, 'END': 4194313,
  'PAGEUP': 4194314, 'PAGE_UP': 4194314, 'PAGEDOWN': 4194315, 'PAGE_DOWN': 4194315,
  'LEFT': 4194319, 'UP': 4194320, 'RIGHT': 4194321, 'DOWN': 4194322,
  'SHIFT': 4194325, 'CTRL': 4194326, 'CONTROL': 4194326, 'META': 4194327, 'ALT': 4194328,
  'F1': 4194332, 'F2': 4194333, 'F3': 4194334, 'F4': 4194335, 'F5': 4194336, 'F6': 4194337,
  'F7': 4194338, 'F8': 4194339, 'F9': 4194340, 'F10': 4194341, 'F11': 4194342, 'F12': 4194343,
}

/**
 * 按需加载的操作手册（skill）。
 *
 * 主路径：宿主提供 `skills` 服务时，注册为 runtime skill。catalog 里只留一行
 * description，正文只在模型真正开始做 Godot 工作时加载——于是无关任务不再
 * 每轮为这份约束付费。`description` 是 catalog 唯一可见的部分（默认上限 500
 * 字符），因此要写「何时该加载」，不是内容摘要。
 *
 * 名字是 kebab-case，runtime provider 的 rank 低于项目层：用户在自己项目里
 * 放同名 skill 可以覆盖插件版本，无需改动插件本体。
 *
 * `source` 必须显式给字符串：注册路径的校验（validateRuntimeSkill）只看
 * name / description / invocation，但**加载**路径的校验（validateDefinition）
 * 还要求 source 是字符串，缺了它会在 skill({name:"godot-bridge"}) 时抛
 * `loaded skill "..." source must be a string` —— 比注册失败更隐蔽，因为
 * 目录里明明看得见。
 */
export const SKILL = {
  name: 'godot-bridge',
  description: 'Drive Godot 4.x with the godot_* tools: launch or adopt an instance, inject input, inspect scenes, screenshot (inline image), eval, batch commands, headless runs, export. Load before any Godot work — Godot must start through these tools, never a shell, or it dies with signal 11.',
  source: 'dsh-godot-bridge',
  content: [
    '# Driving Godot 4.x with the godot_* tools',
    '',
    'Loading this unlocks the `godot_*` tools; each tool documents its own parameters. Look up an unfamiliar command with `godot_command_spec` first (add `action` for branching commands); a misspelled key comes back with warnings + `accepted_keys`.',
    '',
    '## Launch channel — the one thing that silently breaks',
    '',
    'ALWAYS start Godot through a `godot_*` tool, NEVER pwsh/bash. Godot writes `user://` logs at startup; the sandbox blocks shell-spawned writes, so it dies with signal 11. The tools spawn through the unconfined subprocess service.',
    '',
    '- interactive -> `godot_run_project` (ADOPTS a same-project instance instead of duplicating)',
    '- batch / headless -> `godot_run_headless` (pass quit_after or quit(), else killed on timeout)',
    '- static scene edits -> `godot_headless_op`; exports -> `godot_project_op` export',
    '',
    '`diagnosis: "sandbox-crash"` means the launch channel, not the project: re-run through a tool. Never terminate Godot yourself (taskkill / Stop-Process): an editor-launched instance shares the editor process; `godot_stop_project` refuses those. F8 in the editor or eval `get_tree().quit()` stops a user instance.',
    '',
    'No engine path configured? Do NOT search the filesystem. Ask the user, then persist with `godot_set_engine_path` (real exe, never a shim).',
    '',
    '## Debugger versus eval',
    '',
    '`godot_run_project` runs WITHOUT the local debugger by default, so `eval` works. `debug: true` is DIAGNOSTIC: debugger attached, eval refused, script errors end the run with a `debugger_trace` instead of hanging. Prefer `godot_run_headless --script` for running code.',
    '',
    '## eval — the wrapper and its sharp edges',
    '',
    '`eval` wraps your snippet in `func _run():` (a detached Node). Write `return expr`; a bare expression yields null. Quote dictionary keys: `return {"need": 1}`, never `{need: 1}`. Avoid `:=` on a Variant (`dict.get()`, `array[i]`): use `var x: Variant = ...` or plain `=`. if/for/while variables are block-scoped. `$Path` / `self` / scene names are out of scope: use `get_tree().root.get_node("/root/...")`. Runtime errors do not raise: they are attached as `runtime_error` (else in `godot_get_debug_output`); never `queue_free()` a node while its `_input`/`_process` runs — defer it. Compile failures return `parse_error`, `error_line_in_your_code`, `eval_fix`.',
    '',
    '## Batch commands — fewer round trips',
    '',
    '`godot_command({commands: [{command, params}, ...]})` runs several commands in ONE call, in order, returning `{results: [{command, ...response}]}`. `godot_command_spec({commands: [...]})` returns up to 12 slices at once.',
    '',
    '## Input injection — when an event seems missing',
    '',
    '`key_press` with `key` is a one-frame tap (auto-released); hold with `{action, pressed}`. If a UI handler ignores a key, retry with `route: "viewport"` (Viewport.push_input) or send the matching action (e.g. `ui_cancel`). For `click`, avoid guessing 3D coords: pass `node_path` (Control centre or Node3D unprojected) or `world_position: {x,y,z}`.',
    '',
    '## Result shape — why run_code says "invalid-output"',
    '',
    'Every result must be lossless JSON: strings, finite numbers, booleans, null, arrays, plain objects. NO `undefined`, `NaN`, `Infinity`, `-0`, Map/Set/Date, class instances or cycles. If the host answers `program completion must be lossless JSON`, guard optional fields with `?? null` (`{ value: maybe ?? null }`) or return `JSON.parse(JSON.stringify(x))`. godot_* results are snake_case; `json_formatted` means the bridge already normalized it (read what changed).',
    '',
    '## Usual flow',
    '',
    '1. `godot_run_project` (installs the autoload; stale ones are rejected — stop and rerun to rewrite `autoload/mcp_interaction_server.gd`)',
    '2. `godot_ping` to confirm; 3. `godot_command` batch for scene/property/input, `godot_screenshot` to look; 4. `godot_get_debug_output`; 5. `godot_validate_script` after edits.',
    '6. When the development round is done, call `godot_stop_project` so no background engine stays. `godot_screenshot` returns an inline image and creates missing save_path folders.',
  ].join('\n'),
}

/**
 * 常驻 system-prompt 段落（四条）——**降级路径**。
 *
 * 只在宿主没有 `skills` 服务（未挂 @deepseek-ai/dsh-skill）时启用：此时没有
 * 按需加载的通道，为了不丢掉这些操作约束，只能退回常驻注入。宿主一旦提供
 * skills，runtime 会注册 SKILL 并撤销这些小节，避免同一份约束在两处重复。
 *
 * 定位：这些是「怎么正确驱动 Godot」的操作约束，不是「该对用户说什么」的
 * 宣传语。插件只应说明自己的工具怎么用；替作者向用户喊话属于 prompt
 * injection（已移除的更新提示就是反例）。
 */
export const PROMPT_SECTIONS = [
  {
    name: 'godot-bridge:config-guidance',
    order: 150,
    text: 'GODOT ENGINE PATH - if a godot_* tool reports that no engine path is configured, do NOT search the filesystem for Godot: ask the user where their executable is, then persist it with godot_set_engine_path.',
  },
  {
    name: 'godot-bridge:launch-channel',
    order: 151,
    text: 'GODOT LAUNCH CHANNEL - ALWAYS start Godot through the godot_* tools, never through pwsh/bash: the file sandbox blocks Godot\'s user:// log writes, so a shell-launched Godot dies with signal 11. If a result carries diagnosis:"sandbox-crash", the launch channel is the cause, not a project bug - re-run through a godot_* tool. godot_run_headless is the bounded batch runner (pass --quit-after or quit from the script).',
  },
  {
    name: 'godot-bridge:debug-eval',
    order: 153,
    text: 'GODOT DEBUGGER / EVAL - godot_run_project runs WITHOUT the local debugger by default, so eval works. debug:true is DIAGNOSTIC mode: the debugger is attached, eval is refused, and a script error ends that run with a debugger_trace instead of hanging; use godot_run_headless --script to run code. eval wraps code in `func _run():` in a detached Node: write return expr, quote dict keys ({"k": v}), avoid := on Variant values, remember if/for vars are block-scoped, and use get_tree().root.get_node(...) instead of $Path. eval runtime errors are returned as runtime_error; never queue_free() a node while its _input/_process callback runs - defer it. godot_command accepts commands=[{command, params}, ...] to run several commands in one call. key_press key is a one-frame tap; if a UI handler ignores it try route:"viewport" or action. click accepts node_path or world_position instead of guessed 3D screen coords. godot_screenshot returns an inline image block and creates missing save_path folders.',
  },
  {
    name: 'godot-bridge:result-shape',
    order: 154,
    text: 'RESULT SHAPE - tool and code results must be lossless JSON: strings, finite numbers, booleans, null, arrays, plain objects. No undefined, NaN, Infinity, -0, Map/Set/Date/Buffer, class instances or cycles - the host rejects them as "program completion must be lossless JSON", and the fix is the completion value, not the code\'s side effects: guard optional fields with `?? null` or return JSON.parse(JSON.stringify(x)). godot_* results are snake_case: the exit code is exit_code, never exitCode. A json_formatted field means the bridge already normalized that result and lists what it changed.',
  },
  {
    name: 'godot-bridge:instance-ownership',
    order: 152,
    text: 'GODOT INSTANCE OWNERSHIP - NEVER terminate Godot processes yourself (taskkill, Stop-Process, ...): a user/editor-launched instance shares the editor process, so killing it takes the whole editor down, which is why godot_stop_project refuses such instances. godot_run_project ADOPTS a running instance of the same project (external:true) instead of starting a duplicate. To stop a user instance, have the user press F8 in the editor or send eval get_tree().quit(); pass port=<free> for a fresh plugin-managed instance. When a development round is finished, call godot_stop_project so no background Godot engine is left running.',
  },
]
