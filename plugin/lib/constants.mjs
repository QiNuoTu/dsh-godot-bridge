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
  'screenshot', 'click', 'key_press', 'eval', 'wait', 'mouse_move',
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
  'create_scene', 'add_node', 'load_sprite', 'export_mesh_library',
  'save_scene', 'get_uid', 'resave_resources', 'read_scene',
  'modify_node', 'remove_node', 'attach_script', 'create_resource',
  'manage_resource', 'manage_scene_signals', 'manage_theme_resource',
  'manage_scene_structure',
]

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
 * 常驻 system-prompt 段落（四条）。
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
    text: 'GODOT DEBUGGER / EVAL - godot_run_project runs WITHOUT the local debugger by default, so eval works. debug:true is DIAGNOSTIC mode: the debugger is attached, eval is refused, and a script error ends that run with a debuggerTrace instead of hanging. Read the captured errors first; use godot_run_headless --script to run code.',
  },
  {
    name: 'godot-bridge:instance-ownership',
    order: 152,
    text: 'GODOT INSTANCE OWNERSHIP - NEVER terminate Godot processes yourself (taskkill, Stop-Process, ...): a user/editor-launched instance shares the editor process, so killing it takes the whole editor down, which is why godot_stop_project refuses such instances. godot_run_project ADOPTS a running instance of the same project (external:true) instead of starting a duplicate. To stop a user instance, have the user press F8 in the editor or send eval get_tree().quit(); pass port=<free> for a fresh plugin-managed instance.',
  },
]
