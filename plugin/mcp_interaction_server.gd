extends Node

# MCP Interaction Server - TCP server for game interaction
# Runs as an autoload inside the Godot game, accepting JSON commands over TCP.
# No class_name to avoid autoload conflict.

var _server: TCPServer
var _client: StreamPeerTCP
var _buffer: String = ""
var _busy: bool = false
var _busy_since: float = 0.0
var _current_id: Variant = null
# 本条命令里索引未声明的参数键。派发前算好，_send_response 时附进回执——
# 只警告不阻断：白名单来自源码提取，可能不全，但"以为设了其实没设"的排查
# 成本远高于一条提示。
var _unknown_keys: Array = []
# 当前正在执行的命令名（_send_response 用它补 accepted_keys），以及批处理状态：
# batch 执行子命令时 _batch_depth > 0，子命令的 _send_response 只把回执收进
# _batch_results，不动 _busy、不写 socket，最后由 batch 一次性回包。
var _current_command: String = ""
var _batch_depth: int = 0
var _batch_results: Array = []
const DEFAULT_PORT: int = 9090
var _port: int = DEFAULT_PORT
var _token: String = ""
const BUSY_TIMEOUT: float = 120.0

# 信号等待表：token -> {node, signal_name, deadline, done, received, cb}
#
# await_signal 不再在 handler 里阻塞等待。原因：本服务器是单连接、单请求串行
# 的，任何 await 都会让 _busy 一直为真（其他命令被拒），而新连接会把 _client
# 换成别的 peer，于是那条迟到响应会写到错误的连接上。
# 现在改为「注册回调 + 立刻返回 token」，信号在帧回调里落到 waiter 上，
# 客户端用 await_signal_poll 取结果；每条请求都是短连接，等待期间服务器空闲。
var _signal_waiters: Dictionary = {}
var _key_map: Dictionary
var _held_keys: Dictionary = {}
# True when this instance runs with Godot's LOCAL DEBUGGER (-d/--debug). The
# debugger turns a GDScript compile error into an interactive debug prompt;
# the plugin spawns Godot with stdin ignored/pipe, so eval would deadlock and
# flood the log (issue #13). eval is refused in that mode.
var _local_debugger: bool = false

const EVAL_DEBUGGER_REFUSAL: String = "eval is disabled because this instance runs with the local debugger (-d); use godot_run_headless --script, or start without debug"

# ── 会话统计 / 优雅退出 ─────────────────────────────────────────────────────
# 只服务端自己维护的最小运行统计：quit 回执与退出报告里的「平均帧率 / 运行
# 时长 / 帧数」不需要调用方再发一轮 get_performance。
var _session_start_usec: int = 0
var _session_last_usec: int = 0
var _session_frames: int = 0
var _quitting: bool = false

# ── 截图表 / 序列里的异步编码任务 ─────────────────────────────────────────
# 每帧的 worker 任务数上限；超过就同步等最旧的完成（阻塞主线程但不丢帧序）。
const CAPTURE_MAX_PENDING: int = 12

# ── 帧控制 ─────────────────────────────────────────────────────────────────
# 每帧递增；capture_on_event 的 timeout_frames / cooldown 用它计数。
var _frame_counter: int = 0

# ── 场景树变更基线：root_path -> { path -> type } ──────────────────────────
var _tree_snapshots: Dictionary = {}

# ── 事件捕获 watcher：token -> Dictionary ──────────────────────────────────
var _event_watchers: Dictionary = {}
var _event_seq: int = 0

# ── 性能采样（profile 命令） ───────────────────────────────────────────────
var _profile_active: bool = false
var _profile_samples: Array = []
var _profile_started_ms: int = 0
var _profile_start_usec: int = 0
var _profile_last_usec: int = 0
var _profile_interval: int = 1
var _profile_max_samples: int = 18000
var _profile_frame_seq: int = 0

# ── UI 语义区域注册表（ui_regions 命令 / 游戏代码可直接调 register_ui_region） ──
var _ui_regions: Dictionary = {}

# ── 深度冻结（pause_game action:freeze / await_signal.pause_on_emit） ────────
# 普通 tree.paused 只挡住 PAUSABLE 节点；PROCESS_MODE_ALWAYS / WHEN_PAUSED 的
# 节点（计时器、动画、粒子、常驻逻辑）仍会继续跑，精确截图就抓不准。freeze 在
# 指定范围内临时改写 process_mode（并可选压住 GPU 粒子 speed_scale 与 Tween），
# 只记录并恢复「桥自己改过的」节点，不碰根 Window 和桥服务自身。
var _freeze_active: bool = false
var _freeze_stepping: bool = false
var _freeze_roots: Array = []
var _freeze_stored: Dictionary = {}
var _freeze_tweens: Array = []
var _freeze_particles: bool = false
var _freeze_all_tweens: bool = false
var _freeze_was_paused: bool = false

# ── 属性快照（state 命令） ────────────────────────────────────────────────
var _state_snapshots: Dictionary = {}

# ── 场景树命名快照（get_scene_tree snapshot/compare_to） ────────────────────
var _tree_named_snapshots: Dictionary = {}

# ── 事件录像（clip 命令）：触发前后带帧缓存的静音 MJPEG AVI ─────────────────
var _clip_state: String = "idle"   # idle / armed / triggered / ready / failed
var _clip_source: Node = null
var _clip_signal: String = ""
var _clip_source_cb: Callable = Callable()
var _clip_opts: Dictionary = {}
var _clip_frames: Array = []       # [{image, frame, physics_frame, captured_us, readback_us, transform_us, width, height}]
var _clip_pre: int = 8
var _clip_post: int = 12
var _clip_spacing: int = 2
var _clip_limit: int = 8
var _clip_next_frame: int = 0
var _clip_deadline_ms: int = 0
var _clip_trigger_us: int = 0
var _clip_trigger_frame: int = 0
var _clip_trigger_index: int = 0
var _clip_readbacks: int = 0
var _clip_cost_us: int = 0
var _clip_peak: Dictionary = {}
var _clip_failure: String = ""
var _clip_discarded: int = 0

# ── 性能采样事件标记（profile events/mark） ────────────────────────────────
var _profile_events: Array = []
var _profile_events_dropped: int = 0
var _profile_track_events: bool = false
var _profile_names: Dictionary = {}  # 命名性能基线 snapshot -> {summary, headless}

# ── eval 编译槽复用（每次新建 GDScript 并 reload 会累计脚本引用） ────────────
const EVAL_MAX_SLOTS: int = 96
const EVAL_HEADER: String = "extends Node\n\nfunc execute():\n\tvar __result = null\n\t__result = await _run()\n\treturn __result\n\nfunc _run():\n"
var _eval_pool: Array = []
const FREEZE_MODES: Array = ["inherit", "pausable", "when_paused", "always", "disabled"]
const COND_SAFE_INT: int = 9007199254740991
const WIRE_SAFE_INT: int = 9007199254740991
const COND_OPS: Array = ["eq", "ne", "gt", "gte", "lt", "lte", "between", "contains", "changed", "approx"]

## 任意 UI 区域被激活（语义 click / invoke）时发出，参数为区域 id 与区域副本。
signal ui_region_activated(id: String, region: Dictionary)

# Pure predicate so the guard is testable without launching a game. Accepts the
# process command line (Array or PackedStringArray).
static func is_local_debugger(args, debugger_flag: String = "") -> bool:
	# The bridge sets GODOT_BRIDGE_DEBUGGER=1 because Godot consumes -d/--debug
	# itself: on a real spawn OS.get_cmdline_args() never contains them (measured
	# on 4.8 - same on 4.7.2: both launches report ["--script","args.gd"]). The
	# argv loop is kept only for callers that pass a synthetic command line.
	if debugger_flag == "":
		debugger_flag = OS.get_environment("GODOT_BRIDGE_DEBUGGER")
	if debugger_flag == "1" or debugger_flag == "true":
		return true
	for arg in args:
		if String(arg) == "-d" or String(arg) == "--debug":
			return true
	return false

func _ready() -> void:
	# headless 批处理（godot_run_headless / validate_script / 导出）不需要交互
	# 服务器；在这里起监听只会往 stderr 刷 "Failed to listen on port 9090"
	# （上一次运行的实例可能还占着端口）。插件以 headless 方式拉起 Godot 时
	# 会注入 GODOT_BRIDGE_NO_SERVER=1。
	if OS.get_environment("GODOT_BRIDGE_NO_SERVER") == "1":
		set_process(false)
		set_physics_process(false)
		return
	# Ensure MCP server keeps processing even when game is paused
	process_mode = Node.PROCESS_MODE_ALWAYS
	_session_start_usec = Time.get_ticks_usec()
	_session_last_usec = _session_start_usec
	_init_key_map()
	# Detect the local debugger from the process command line. Godot accepts
	# both the short and the long form; either one enables the debugger.
	_local_debugger = is_local_debugger(OS.get_cmdline_args())
	# Port and ownership token are injected by the godot-bridge plugin when it
	# spawns this process (GODOT_BRIDGE_PORT / GODOT_BRIDGE_TOKEN). A plain
	# editor-launched run gets neither and stays on 9090 with an empty token,
	# which is how the plugin tells its own instances apart from user-started
	# ones (see get_instance_info).
	var env_port: String = OS.get_environment("GODOT_BRIDGE_PORT")
	if env_port != "":
		var parsed: int = int(env_port)
		if parsed > 0 and parsed <= 65535:
			_port = parsed
	_token = OS.get_environment("GODOT_BRIDGE_TOKEN")
	_server = TCPServer.new()
	var err: int = _server.listen(_port, "127.0.0.1")
	if err != OK:
		push_error("McpInteractionServer: Failed to listen on port %d, error: %d" % [_port, err])
		return
	print("McpInteractionServer: Listening on 127.0.0.1:%d" % _port)


func _process(_delta: float) -> void:
	if _server == null:
		return
	_frame_counter += 1
	_update_session_stats()
	_profile_on_process()
	_event_watchers_on_process()
	_reap_waiters()

	# Safety timeout: force-reset _busy if it's been stuck too long
	if _busy and _busy_since > 0.0:
		var elapsed: float = Time.get_ticks_msec() / 1000.0 - _busy_since
		if elapsed > BUSY_TIMEOUT:
			push_warning("McpInteractionServer: _busy flag stuck for %.1fs, force-resetting" % elapsed)
			_busy = false
			_busy_since = 0.0
			_current_id = null

	# Accept new connections
	if _server.is_connection_available():
		var new_client: StreamPeerTCP = _server.take_connection()
		if new_client != null:
			if _client != null:
				_client.disconnect_from_host()
			_client = new_client
			_buffer = ""
			print("McpInteractionServer: Client connected")

	# Read data from client
	if _client == null:
		return

	_client.poll()
	var status: int = _client.get_status()
	if status == StreamPeerTCP.STATUS_ERROR or status == StreamPeerTCP.STATUS_NONE:
		print("McpInteractionServer: Client disconnected")
		_client = null
		_buffer = ""
		_busy = false
		_busy_since = 0.0
		_current_id = null
		return

	if status != StreamPeerTCP.STATUS_CONNECTED:
		return

	var available: int = _client.get_available_bytes()
	if available > 0:
		var data: Array = _client.get_data(available)
		if data[0] == OK:
			var bytes: PackedByteArray = data[1]
			_buffer += bytes.get_string_from_utf8()

			# Process complete lines (newline-delimited JSON)
			while _buffer.find("\n") >= 0:
				var newline_pos: int = _buffer.find("\n")
				var line: String = _buffer.substr(0, newline_pos).strip_edges()
				_buffer = _buffer.substr(newline_pos + 1)
				if line.length() > 0:
					_handle_command(line)


func _physics_process(_delta: float) -> void:
	if _server == null:
		return
	_event_watchers_on_physics()


func _handle_command(json_str: String) -> void:
	var json: JSON = JSON.new()
	var parse_err: int = json.parse(json_str)
	if parse_err != OK:
		_send_response_raw({"error": "Invalid JSON: %s" % json.get_error_message()})
		return

	var data: Variant = json.data
	if not data is Dictionary:
		_send_response_raw({"error": "Expected JSON object"})
		return

	var req_id: Variant = data.get("id", null)

	if _busy:
		_send_response_raw({"error": "Server busy processing another command. Try again.", "id": req_id})
		return
	_busy = true
	_busy_since = Time.get_ticks_msec() / 1000.0
	_current_id = req_id

	var command: String = data.get("command", "")
	var params: Dictionary = _wire_decode(data.get("params", {}))

	# 未知参数键在派发前计算；_send_response 时附进回执并带上该命令接受的键列表。
	_current_command = command
	_collect_unknown_keys(command, params)
	await _dispatch_command(command, params)


## 在 JSON 出口把超出 IEEE-754 安全范围的 64 位整数编码成十进制字符串，
## 避免 JavaScript 侧 JSON.parse 静默丢精度；只复制实际发生变化的容器。
func _wire_encode(value: Variant) -> Variant:
	match typeof(value):
		TYPE_INT:
			if int(value) < -WIRE_SAFE_INT or int(value) > WIRE_SAFE_INT:
				return str(int(value))
		TYPE_PACKED_INT64_ARRAY:
			var ints: Array = []
			for item in value:
				ints.append(_wire_encode(int(item)))
			return ints
		TYPE_ARRAY:
			var changed: bool = false
			var out: Array = value
			var arr: Array = value
			for i in arr.size():
				var converted: Variant = _wire_encode(arr[i])
				if not is_same(converted, arr[i]):
					if not changed:
						out = arr.duplicate()
						changed = true
					out[i] = converted
			if changed:
				return out
		TYPE_DICTIONARY:
			var changed_d: bool = false
			var dout: Dictionary = value
			var dict: Dictionary = value
			for key in dict:
				var converted_d: Variant = _wire_encode(dict[key])
				if not is_same(converted_d, dict[key]):
					if not changed_d:
						dout = dict.duplicate()
						changed_d = true
					dout[key] = converted_d
			if changed_d:
				return dout
	return value


## 仅在输入显式携带 {"$int64":"十进制串"} 时还原为 int；普通字符串属性不变。
func _wire_decode(value: Variant) -> Variant:
	if value is Dictionary:
		var dict: Dictionary = value
		if dict.size() == 1 and dict.has("$int64"):
			return str(dict["$int64"]).to_int()
		for key in dict.keys():
			dict[key] = _wire_decode(dict[key])
		return dict
	if value is Array:
		var arr: Array = value
		for i in arr.size():
			arr[i] = _wire_decode(arr[i])
		return arr
	return value


## 规范 64 位十进制字面量（不接受前导 + / 0 / 溢出）。
func _wire_integer_literal(value: Variant) -> bool:
	if not value is String:
		return false
	var text: String = value
	if text.length() > 20 or not text.is_valid_int():
		return false
	return str(text.to_int()) == text


## 收集本条命令里索引未声明的参数键（只对该命令在 PARAM_SETS 里有声明的生效）。
func _collect_unknown_keys(command: String, params: Dictionary) -> void:
	_unknown_keys = []
	if PARAM_SETS.has(command):
		var allowed: Array = PARAM_SETS[command]
		for raw_key in params.keys():
			var key: String = str(raw_key)
			if not allowed.has(key):
				_unknown_keys.append(key)


## 按 command 分派。独立成函数是为了让 batch 能顺序 await 子命令——
## 子命令的 _send_response 在批处理模式下只把回执收进数组，不写 socket。
func _dispatch_command(command: String, params: Dictionary) -> void:
	if _profile_active and _profile_track_events and command != "profile" and command != "batch" and command != "run_sequence":
		var ev_label: String = command
		if (command == "ui" or command == "state") and params.has("action"):
			ev_label += "." + str(params.get("action"))
		_profile_record_event("command", ev_label)
	match command:
		# Async commands (use await)
		"batch":
			await _cmd_batch(params)
		"screenshot":
			await _cmd_screenshot(params)
		"click":
			await _cmd_click(params)
		"key_press":
			await _cmd_key_press(params)
		"eval":
			await _cmd_eval(params)
		"wait":
			await _cmd_wait(params)
		"quit":
			_cmd_quit(params)
		"pause_game":
			await _cmd_pause_game(params)
		"step_frames":
			await _cmd_step_frames(params)
		"step":
			await _cmd_step_frames(params)
		"wait_for":
			await _cmd_wait_for(params)
		"state":
			_cmd_state(params)
		"ui":
			_cmd_ui(params)
		"clip":
			await _cmd_clip(params)
		"capture_sequence":
			await _cmd_capture_sequence(params)
		"record_video":
			await _cmd_record_video(params)
		"capture_on_event":
			_cmd_capture_on_event(params)
		"capture_on_event_poll":
			_cmd_capture_on_event_poll(params)
		"run_sequence":
			await _cmd_run_sequence(params)
		"profile":
			_cmd_profile(params)
		"ui_regions":
			await _cmd_ui_regions(params)
		# Sync commands
		"mouse_move":
			_cmd_mouse_move(params)
		"get_ui_elements":
			_cmd_get_ui_elements()
		"get_scene_tree":
			_cmd_get_scene_tree(params)
		"get_property":
			_cmd_get_property(params)
		"set_property":
			_cmd_set_property(params)
		"call_method":
			_cmd_call_method(params)
		"get_node_info":
			_cmd_get_node_info(params)
		"instantiate_scene":
			_cmd_instantiate_scene(params)
		"remove_node":
			_cmd_remove_node(params)
		"change_scene":
			_cmd_change_scene(params)
		"pause":
			await _cmd_pause_game(params)
		"get_performance":
			_cmd_get_performance(params)
		"get_instance_info":
			_cmd_get_instance_info()
		"connect_signal":
			_cmd_connect_signal(params)
		"disconnect_signal":
			_cmd_disconnect_signal(params)
		"emit_signal":
			_cmd_emit_signal(params)
		"play_animation":
			_cmd_play_animation(params)
		"tween_property":
			_cmd_tween_property(params)
		"get_nodes_in_group":
			_cmd_get_nodes_in_group(params)
		"find_nodes_by_class":
			_cmd_find_nodes_by_class(params)
		"reparent_node":
			_cmd_reparent_node(params)
		# Enhanced input commands
		"key_hold":
			_cmd_key_hold(params)
		"key_release":
			_cmd_key_release(params)
		"scroll":
			_cmd_scroll(params)
		"mouse_drag":
			await _cmd_mouse_drag(params)
		"gamepad":
			_cmd_gamepad(params)
		# Advanced runtime commands
		"get_camera":
			_cmd_get_camera()
		"set_camera":
			_cmd_set_camera(params)
		"raycast":
			await _cmd_raycast(params)
		"get_audio":
			_cmd_get_audio()
		"spawn_node":
			_cmd_spawn_node(params)
		"set_shader_param":
			_cmd_set_shader_param(params)
		"audio_play":
			_cmd_audio_play(params)
		"audio_bus":
			_cmd_audio_bus(params)
		"navigate_path":
			await _cmd_navigate_path(params)
		"tilemap":
			_cmd_tilemap(params)
		"add_collision":
			_cmd_add_collision(params)
		"environment":
			_cmd_environment(params)
		"manage_group":
			_cmd_manage_group(params)
		"create_timer":
			_cmd_create_timer(params)
		"set_particles":
			_cmd_set_particles(params)
		"create_animation":
			_cmd_create_animation(params)
		"serialize_state":
			_cmd_serialize_state(params)
		"physics_body":
			_cmd_physics_body(params)
		"create_joint":
			_cmd_create_joint(params)
		"bone_pose":
			_cmd_bone_pose(params)
		"ui_theme":
			_cmd_ui_theme(params)
		"viewport":
			_cmd_viewport(params)
		"debug_draw":
			_cmd_debug_draw(params)
		# Batch 1: Networking + Input + System + Signals + Script
		"http_request":
			await _cmd_http_request(params)
		"websocket":
			await _cmd_websocket(params)
		"multiplayer":
			_cmd_multiplayer(params)
		"rpc":
			_cmd_rpc(params)
		"touch":
			await _cmd_touch(params)
		"input_state":
			_cmd_input_state(params)
		"input_action":
			_cmd_input_action(params)
		"list_signals":
			_cmd_list_signals(params)
		"await_signal":
			_cmd_await_signal(params)
		"await_signal_poll":
			_cmd_await_signal_poll(params)
		"script":
			_cmd_script(params)
		"window":
			_cmd_window(params)
		"os_info":
			_cmd_os_info()
		"time_scale":
			_cmd_time_scale(params)
		"process_mode":
			_cmd_process_mode(params)
		"world_settings":
			_cmd_world_settings(params)
		# Batch 2: 3D Rendering + Lighting + Sky + Physics
		"csg":
			_cmd_csg(params)
		"multimesh":
			_cmd_multimesh(params)
		"procedural_mesh":
			_cmd_procedural_mesh(params)
		"light_3d":
			_cmd_light_3d(params)
		"mesh_instance":
			_cmd_mesh_instance(params)
		"gridmap":
			_cmd_gridmap(params)
		"3d_effects":
			_cmd_3d_effects(params)
		"gi":
			_cmd_gi(params)
		"path_3d":
			_cmd_path_3d(params)
		"sky":
			_cmd_sky(params)
		"camera_attributes":
			_cmd_camera_attributes(params)
		"navigation_3d":
			await _cmd_navigation_3d(params)
		"physics_3d":
			await _cmd_physics_3d(params)
		# Batch 3: 2D Systems + Animation + Audio
		"canvas":
			_cmd_canvas(params)
		"canvas_draw":
			_cmd_canvas_draw(params)
		"light_2d":
			_cmd_light_2d(params)
		"parallax":
			_cmd_parallax(params)
		"shape_2d":
			_cmd_shape_2d(params)
		"path_2d":
			_cmd_path_2d(params)
		"physics_2d":
			await _cmd_physics_2d(params)
		"animation_tree":
			_cmd_animation_tree(params)
		"animation_control":
			_cmd_animation_control(params)
		"skeleton_ik":
			_cmd_skeleton_ik(params)
		"audio_effect":
			_cmd_audio_effect(params)
		"audio_bus_layout":
			_cmd_audio_bus_layout(params)
		"audio_spatial":
			_cmd_audio_spatial(params)
		# Batch 4: Locale (runtime)
		"locale":
			_cmd_locale(params)
		# Batch 5: UI Controls + Rendering + Resource
		"ui_control":
			_cmd_ui_control(params)
		"ui_text":
			_cmd_ui_text(params)
		"ui_popup":
			_cmd_ui_popup(params)
		"ui_tree":
			_cmd_ui_tree(params)
		"ui_item_list":
			_cmd_ui_item_list(params)
		"ui_tabs":
			_cmd_ui_tabs(params)
		"ui_menu":
			_cmd_ui_menu(params)
		"ui_range":
			_cmd_ui_range(params)
		"render_settings":
			_cmd_render_settings(params)
		"resource":
			_cmd_resource(params)
		"video":
			_cmd_video(params)
		"terrain":
			_cmd_terrain(params)
		_:
			_send_response({"error": "Unknown command: %s" % command})


# Send response and clear busy flag
func _send_response(data: Dictionary) -> void:
	# 批处理子命令：只收进数组，交回给 _cmd_batch 统一回包。
	if _batch_depth > 0:
		_finalize_response(data, _current_command)
		_batch_results.append(data)
		return
	_busy = false
	_busy_since = 0.0
	_finalize_response(data, _current_command)
	if _current_id != null and not data.has("id"):
		data["id"] = _current_id
	_current_id = null
	_current_command = ""
	_send_response_raw(data)


## 未声明的参数键：附在回执里，并直接带上该命令实际接受的键名列表。
## 报错不该让调用方去猜字段名，也不用回头翻索引。
func _finalize_response(data: Dictionary, command: String) -> void:
	if not _unknown_keys.is_empty() and not data.has("warnings"):
		data["warnings"] = ["unknown parameter key(s): %s" % ", ".join(PackedStringArray(_unknown_keys))]
		if PARAM_SETS.has(command):
			data["accepted_keys"] = PARAM_SETS[command]
	_unknown_keys = []


# Send response without clearing busy flag (used when rejecting during busy state)
func _send_response_raw(data: Dictionary) -> void:
	if _client == null:
		return
	var json_str: String = JSON.stringify(_wire_encode(data)) + "\n"
	var bytes: PackedByteArray = json_str.to_utf8_buffer()
	_client.put_data(bytes)


# --- Unknown-action helper ---
# 各命令的合法 action 列表。报错时直接列出来，省得调用方翻 5000 行源码。
# 只收录已核实的命令；表里没有的命令会退化为"去查参数索引"的指引。
# BEGIN GENERATED ACTIONS — 由 npm run docs:params 生成，勿手改
# 每个命令的合法 action，用于 Unknown action 报错时直接列出来。
const ACTION_SETS: Dictionary = {
	"animation_control": ["seek", "queue", "set_speed", "stop", "get_info"],
	"animation_tree": ["travel", "set_param", "get_state"],
	"audio_bus_layout": ["list", "add", "remove", "set_send"],
	"audio_effect": ["list", "add", "remove", "configure"],
	"audio_play": ["play", "stop", "pause", "resume"],
	"audio_spatial": ["get_info"],
	"bone_pose": ["list", "get", "set"],
	"camera_attributes": ["get"],
	"canvas": ["create_layer", "create_modulate", "configure"],
	"canvas_draw": ["clear"],
	"clip": ["status", "cancel", "trigger", "arm", "save"],
	"csg": ["create", "configure"],
	"debug_draw": ["line", "sphere", "box", "clear"],
	"environment": ["get", "set"],
	"gridmap": ["set_cell", "get_cell", "clear", "get_used"],
	"input_action": ["set_strength", "add_action", "remove_action", "list"],
	"input_state": ["query", "warp_mouse", "set_mouse_mode"],
	"light_2d": ["create_point", "create_directional", "create_occluder"],
	"light_3d": ["create", "configure"],
	"locale": ["get", "set", "translate"],
	"manage_group": ["add", "remove", "get_groups", "list", "clear_group"],
	"multimesh": ["create", "set_instance", "get_info"],
	"multiplayer": ["create_server", "create_client", "disconnect", "status"],
	"navigation_3d": ["create", "bake"],
	"parallax": ["create_background", "add_layer", "configure"],
	"path_2d": ["create", "add_point", "get_points"],
	"path_3d": ["create", "add_point", "get_points", "set_points"],
	"pause": ["inspect", "freeze", "thaw", "resume", "pause"],
	"pause_game": ["inspect", "freeze", "thaw", "resume", "pause"],
	"physics_2d": ["ray", "overlap", "point_query", "shape_query"],
	"physics_3d": ["ray", "overlap"],
	"play_animation": ["play", "stop", "pause", "get_list"],
	"profile": ["mark", "start", "stop", "status", "reset"],
	"render_settings": ["get"],
	"resource": ["load", "save", "exists"],
	"rpc": ["call", "configure"],
	"script": ["get_source", "attach", "detach"],
	"serialize_state": ["save", "load"],
	"shape_2d": ["add_point", "set_points", "clear", "get_points"],
	"skeleton_ik": ["start", "stop", "set_target"],
	"sky": ["create"],
	"state": ["save", "diff", "restore", "list", "drop"],
	"terrain": ["get_height", "modify", "paint", "create"],
	"tilemap": ["set_cells", "get_cell", "erase_cells", "get_used_cells"],
	"time_scale": ["set"],
	"touch": ["press", "release", "drag"],
	"ui": ["list", "click", "set_text", "set_value", "toggle", "select"],
	"ui_control": ["grab_focus", "release_focus", "configure", "get_info"],
	"ui_item_list": ["get_items", "select", "add", "remove", "clear"],
	"ui_menu": ["get_items", "add", "remove", "set_checked", "clear"],
	"ui_popup": ["popup_centered", "popup", "hide", "get_info"],
	"ui_range": ["get"],
	"ui_regions": ["register", "update", "unregister", "clear", "list", "get", "click"],
	"ui_tabs": ["get_tabs", "set_current", "set_title"],
	"ui_text": ["get", "set", "append", "clear", "bbcode"],
	"ui_tree": ["get_items", "add"],
	"video": ["play", "pause", "resume", "stop", "seek", "get_status", "create"],
	"viewport": ["create", "configure", "get"],
	"websocket": ["connect", "disconnect", "send", "status"],
	"window": ["get"],
	"world_settings": ["set"],
}
# END GENERATED ACTIONS

# BEGIN GENERATED PARAMS — 由 npm run docs:params 生成，勿手改
# 每个命令读取的参数键；派发时比对该表，未列出的键以 warnings 回报。
const PARAM_SETS: Dictionary = {
	"3d_effects": ["effect_type", "name", "parent_path", "size"],
	"add_collision": ["a_x", "a_y", "b_x", "b_y", "collision_layer", "collision_mask", "disabled", "height", "length", "parent_path", "radius", "shape_params", "shape_type", "size_x", "size_y", "size_z"],
	"animation_control": ["action", "animation_name", "node_path", "position", "speed"],
	"animation_tree": ["action", "node_path", "param_name", "param_value", "state_name"],
	"audio_bus": ["bus_name", "mute", "solo", "volume"],
	"audio_bus_layout": ["action", "bus_name", "send_to"],
	"audio_effect": ["action", "bus_name", "effect_type", "enabled", "index", "properties"],
	"audio_play": ["action", "bus", "from_position", "node_path", "pitch", "stream", "volume"],
	"audio_spatial": ["action", "max_db", "max_distance", "node_path", "unit_size"],
	"await_signal": ["freeze", "node_path", "pause_on_emit", "signal_name", "timeout"],
	"await_signal_poll": ["token"],
	"batch": ["commands"],
	"bone_pose": ["action", "node_path", "position", "rotation", "scale"],
	"call_method": ["args", "method", "node_path"],
	"camera_attributes": ["action", "auto_exposure", "dof_blur_amount", "dof_blur_far", "dof_blur_near"],
	"canvas": ["action", "color", "layer", "name", "node_path", "offset", "parent_path", "visible"],
	"canvas_draw": ["action", "color", "parent_path"],
	"capture_on_event": ["base_path", "condition", "cooldown_frames", "format", "height", "max_captures", "node_path", "physics", "post_frames", "prefix", "quality", "region", "save_dir", "scale", "signal_name", "timeout_frames", "timeout_seconds", "width"],
	"capture_on_event_poll": ["cancel", "remove", "token"],
	"capture_sequence": ["columns", "compare", "count", "every", "format", "frames", "height", "interval", "layout", "max_height", "max_width", "physics", "pixel_tolerance", "prefix", "quality", "region", "save_dir", "scale", "sheet_path", "step", "width"],
	"change_scene": ["scene_path"],
	"click": ["button", "node_path", "world_position", "x", "y"],
	"clip": ["action", "fps", "interval_frames", "max_height", "max_width", "node_path", "post_frames", "pre_frames", "prime", "quality", "region", "save_path", "signal_name", "timeout_ms", "wait_ms"],
	"connect_signal": ["method", "node_path", "signal_name", "target_path"],
	"create_animation": ["animation_name", "length", "library", "loop_mode", "node_path", "tracks"],
	"create_joint": ["damping", "initial_offset", "joint_type", "length", "node_a_path", "node_b_path", "parent_path", "rest_length", "softness", "stiffness"],
	"create_timer": ["autostart", "name", "one_shot", "parent_path", "wait_time"],
	"csg": ["action", "csg_type", "height", "name", "node_path", "operation", "parent_path", "radius", "size"],
	"debug_draw": ["action", "center", "color", "duration", "from", "radius", "size", "to"],
	"disconnect_signal": ["method", "node_path", "signal_name", "target_path"],
	"emit_signal": ["args", "node_path", "signal_name"],
	"environment": ["action", "ambient_light_color", "ambient_light_energy", "background_color", "background_mode", "brightness", "contrast", "fog_density", "fog_enabled", "fog_light_color", "glow_bloom", "glow_enabled", "glow_intensity", "saturation", "ssao_enabled", "ssao_intensity", "ssao_radius", "ssr_enabled", "tonemap_mode"],
	"eval": ["code"],
	"find_nodes_by_class": ["class", "class_name", "root_path"],
	"gamepad": ["device", "index", "type", "value"],
	"get_node_info": ["node_path"],
	"get_nodes_in_group": ["group"],
	"get_property": ["node_path", "property"],
	"get_scene_tree": ["changes_only", "compare_to", "diff_limit", "format", "group", "limit", "max_depth", "name", "name_filter", "offset", "path", "properties", "root_path", "snapshot", "summary", "type", "type_filter"],
	"gi": ["gi_type", "name", "parent_path", "size"],
	"gridmap": ["action", "item", "node_path", "orientation", "x", "y", "z"],
	"http_request": ["body", "headers", "method", "timeout", "url"],
	"input_action": ["action", "action_name", "key", "strength"],
	"input_state": ["action", "mouse_mode", "x", "y"],
	"instantiate_scene": ["parent_path", "scene_path"],
	"key_hold": ["action", "key"],
	"key_press": ["action", "actions", "frame_type", "hold_frames", "key", "keys", "look", "look_space", "pressed", "route", "step"],
	"key_release": ["action", "key"],
	"light_2d": ["action", "color", "energy", "name", "parent_path", "points", "range"],
	"light_3d": ["action", "color", "energy", "light_type", "name", "node_path", "parent_path", "range", "shadows", "spot_angle"],
	"list_signals": ["node_path"],
	"locale": ["action", "key", "locale"],
	"manage_group": ["action", "group", "node_path"],
	"mesh_instance": ["height", "material", "mesh_type", "name", "parent_path", "radius", "size"],
	"mouse_drag": ["button", "from_x", "from_y", "steps", "to_x", "to_y"],
	"mouse_move": ["relative_x", "relative_y", "x", "y"],
	"multimesh": ["action", "count", "index", "mesh_type", "name", "node_path", "parent_path", "transform"],
	"multiplayer": ["action", "address", "max_clients", "port"],
	"navigate_path": ["end", "optimize", "start"],
	"navigation_3d": ["action", "agent_height", "agent_radius", "cell_size", "name", "node_path", "parent_path"],
	"parallax": ["action", "mirroring", "motion_offset", "motion_scale", "name", "node_path", "parent_path", "scroll_base_offset", "scroll_offset"],
	"path_2d": ["action", "name", "node_path", "parent_path", "point", "points"],
	"path_3d": ["action", "name", "node_path", "parent_path", "point", "points"],
	"pause": ["action", "limit", "node_paths", "observe_frames", "particles", "paused", "root_path", "tweens", "watch"],
	"pause_game": ["action", "limit", "node_paths", "observe_frames", "particles", "paused", "root_path", "tweens", "watch"],
	"physics_2d": ["action", "collide_with_areas", "collide_with_bodies", "collision_mask", "from", "max_results", "node_path", "point", "position", "radius", "shape_type", "size", "to"],
	"physics_3d": ["action", "collision_mask", "from", "node_path", "to"],
	"physics_body": ["angular_damp", "angular_velocity", "bounce", "freeze", "friction", "gravity_scale", "linear_damp", "linear_velocity", "mass", "node_path", "sleeping"],
	"play_animation": ["action", "animation", "node_path"],
	"procedural_mesh": ["indices", "name", "normals", "parent_path", "uvs", "vertices"],
	"process_mode": ["mode", "node_path"],
	"profile": ["action", "compare_to", "events", "include_series", "interval_frames", "label", "max_samples", "output_format", "save_path", "snapshot", "threshold_ms", "top", "top_slowest"],
	"quit": ["delay_frames", "exit_code", "fallback_frames", "graceful"],
	"raycast": ["collision_mask", "from", "to"],
	"record_video": ["format", "frames", "height", "list_files", "prefix", "quality", "region", "save_dir", "scale", "step", "width"],
	"remove_node": ["node_path"],
	"render_settings": ["action", "fxaa", "msaa_2d", "msaa_3d", "scaling_mode", "scaling_scale", "taa"],
	"reparent_node": ["keep_global_transform", "new_parent_path", "node_path"],
	"resource": ["action", "node_path", "path", "property"],
	"rpc": ["action", "args", "channel", "method", "mode", "node_path", "sync"],
	"run_sequence": ["format", "height", "prefix", "quality", "region", "save_dir", "scale", "steps", "stop_on_fail", "width"],
	"screenshot": ["async", "compare_to", "format", "height", "max_height", "max_width", "pixel_tolerance", "probes", "quality", "region", "return_image", "save_path", "scale", "width"],
	"script": ["action", "node_path", "source"],
	"scroll": ["amount", "direction", "x", "y"],
	"serialize_state": ["action", "data", "max_depth", "node_path"],
	"set_camera": ["fov", "position", "rotation", "zoom"],
	"set_particles": ["amount", "color", "direction", "emitting", "explosiveness", "gravity", "initial_velocity_max", "initial_velocity_min", "lifetime", "node_path", "one_shot", "process_material", "randomness", "scale_max", "scale_min", "speed_scale", "spread"],
	"set_property": ["node_path", "property", "type_hint", "value"],
	"set_shader_param": ["node_path", "param_name", "type_hint", "value"],
	"shape_2d": ["action", "node_path", "point", "points"],
	"skeleton_ik": ["action", "node_path", "target"],
	"sky": ["action", "bottom_color", "ground_color", "sky_type", "sun_energy", "top_color"],
	"spawn_node": ["name", "parent_path", "properties", "type"],
	"state": ["action", "name", "watch"],
	"step": ["frame_type", "frames", "pause_after", "physics"],
	"step_frames": ["frame_type", "frames", "pause_after", "physics"],
	"terrain": ["action", "color", "depth", "height_data", "height_delta", "max_height", "name", "node_path", "parent_path", "radius", "width", "x", "z"],
	"tilemap": ["action", "cells", "node_path", "source_id", "x", "y"],
	"time_scale": ["action", "time_scale"],
	"touch": ["action", "index", "steps", "to_x", "to_y", "x", "y"],
	"tween_property": ["duration", "ease_type", "final_value", "node_path", "property", "trans_type"],
	"ui": ["action", "exact", "interactive_only", "limit", "name", "node_path", "root_path", "text", "type", "uv", "value", "visible_only"],
	"ui_control": ["action", "anchor_preset", "min_size", "mouse_filter", "node_path", "tooltip"],
	"ui_item_list": ["action", "index", "node_path", "text"],
	"ui_menu": ["action", "checked", "id", "index", "node_path", "text"],
	"ui_popup": ["action", "node_path", "size"],
	"ui_range": ["action", "color", "max_value", "min_value", "node_path", "step", "value"],
	"ui_regions": ["action", "button", "enabled", "group", "height", "id", "include_hidden", "label", "method", "mode", "name", "node_path", "rect", "signal_name", "state", "visible", "width", "x", "y"],
	"ui_tabs": ["action", "index", "node_path", "title"],
	"ui_text": ["action", "node_path", "text"],
	"ui_theme": ["node_path", "overrides"],
	"ui_tree": ["action", "column", "node_path", "text"],
	"video": ["action", "autoplay", "loop", "name", "node_path", "parent_path", "position", "video_path", "volume"],
	"viewport": ["action", "color", "height", "msaa", "name", "node_path", "parent_path", "transparent_bg", "width"],
	"wait": ["frame_type", "frames", "physics"],
	"wait_for": ["exists", "frame_type", "freeze", "max", "min", "node_path", "op", "path", "pause_on_match", "property", "relative_tolerance", "stable_frames", "timeout_ms", "token", "tolerance", "value"],
	"websocket": ["action", "message", "timeout", "url"],
	"window": ["action", "borderless", "fullscreen", "height", "position", "title", "vsync", "width"],
	"world_settings": ["action", "gravity", "physics_fps"],
}
# END GENERATED PARAMS


func _unknown_action(command: String, action: String) -> void:
	var allowed: Array = ACTION_SETS.get(command, [])
	var payload: Dictionary = {"error": "Unknown %s action: %s" % [command, action]}
	if allowed.is_empty():
		payload["hint"] = "No action list is registered for this command. See .agents/skills/godot-command-api/references/parameters.md, or read _cmd_%s in plugin/mcp_interaction_server.gd." % command
	else:
		payload["actions"] = allowed
		payload["hint"] = "Pass one of: %s" % ", ".join(PackedStringArray(allowed))
	_send_response(payload)


# --- Batch ---
## @note Runs each {command, params} item in order inside one request and returns {success, count, results}; each result is that command's normal response plus its command name. Nested batch is rejected. Prefer commands=[...] on the godot_command tool, which calls this for you.
func _cmd_batch(params: Dictionary) -> void:
	var items: Variant = params.get("commands", null)
	if not items is Array:
		_send_response({"error": "commands is required: an array of {command, params} items", "accepted_keys": ["commands"]})
		return
	var list: Array = items
	if list.is_empty():
		_send_response({"error": "commands is empty: pass at least one {command, params} item"})
		return
	# 顶层 batch 自己的未知键不能被子命令的收集过程冲掉。
	var outer_unknown: Array = _unknown_keys.duplicate()
	var results: Array = []
	for i in list.size():
		var item: Variant = list[i]
		if not item is Dictionary:
			results.append({"command": "", "error": "batch item %d must be an object {command, params}" % i})
			continue
		var item_dict: Dictionary = item
		var extra_keys: Array = []
		for raw_key in item_dict.keys():
			var k: String = str(raw_key)
			if k != "command" and k != "params":
				extra_keys.append(k)
		var subcommand: String = str(item_dict.get("command", ""))
		if not extra_keys.is_empty():
			results.append({
				"command": subcommand,
				"error": "unknown key(s) in batch item %d: %s; accepted keys: command, params" % [i, ", ".join(PackedStringArray(extra_keys))],
				"accepted_keys": ["command", "params"],
			})
			continue
		var subparams: Variant = item_dict.get("params", {})
		if subcommand.is_empty() or not subparams is Dictionary:
			results.append({"command": subcommand, "error": "batch item %d needs a non-empty command string and an object params" % i})
			continue
		if subcommand == "batch":
			results.append({"command": "batch", "error": "nested batch is not allowed"})
			continue
		var sub_dict: Dictionary = subparams
		_current_command = subcommand
		_collect_unknown_keys(subcommand, sub_dict)
		_batch_results = []
		_batch_depth += 1
		await _dispatch_command(subcommand, sub_dict)
		_batch_depth -= 1
		var collected: Array = _batch_results
		_batch_results = []
		_current_command = "batch"
		_unknown_keys = []
		if collected.is_empty():
			results.append({"command": subcommand, "error": "command produced no response"})
		else:
			var raw: Dictionary = collected[0]
			var entry: Dictionary = {"command": subcommand}
			for raw_key in raw.keys():
				entry[raw_key] = raw[raw_key]
			results.append(entry)
	_current_command = "batch"
	_unknown_keys = outer_unknown
	_send_response({"success": true, "count": results.size(), "results": results})


# --- Screenshot ---
## @note Pass save_path (absolute OS path or user://) to have the game write the image and return its path; missing parent directories are created. Without save_path the image comes back as base64 in data. return_image:false suppresses base64 and tells the plugin not to read the file back for inline display (requires save_path) — use it when a screenshot only needs to exist on disk. format: "png" (default) or "jpg"/"jpeg"; quality: 1-100 for jpg; region: {x, y, width, height} crops; width/height resize (one side keeps aspect), or scale: 0.5 etc.; async (default true) encodes/writes on a worker thread so the game keeps rendering instead of stalling the main thread. Captures at the end of the current rendered frame (no extra frozen frame). probes:[{x,y},...] (max 24) reads RGBA8 pixels from the source viewport image BEFORE crop/resize and returns probes:[{x,y,rgba:[r,g,b,a]}]. compare_to:"C:/path/ref.png" compares this capture against an earlier PNG/JPG and returns comparison:{changed_pixels, changed_ratio, mean_channel_delta, max_channel_delta}; pixel_tolerance (0-255, default 0) is the per-channel threshold above which a pixel counts as changed. With region, a full-viewport reference of the same source size is cropped to the same rectangle automatically.
func _cmd_screenshot(params: Dictionary) -> void:
	var save_path: String = str(params.get("save_path", ""))
	var return_image: bool = bool(params.get("return_image", true))
	var format_raw: String = str(params.get("format", ""))
	var quality_raw: int = int(params.get("quality", 0))
	var width: int = int(params.get("width", 0))
	var height: int = int(params.get("height", 0))
	var scale: float = float(params.get("scale", 0.0))
	var max_width_raw: int = int(params.get("max_width", 0))
	var max_height_raw: int = int(params.get("max_height", 0))
	var region: Variant = params.get("region", null)
	var async_mode: bool = bool(params.get("async", true))
	var probes_raw: Variant = params.get("probes", null)
	var compare_to: String = str(params.get("compare_to", ""))
	var pixel_tolerance_raw: int = int(params.get("pixel_tolerance", 0))
	var pixel_tolerance: int = clampi(pixel_tolerance_raw, 0, 255)
	if max_width_raw < 0 or max_height_raw < 0 or max_width_raw > 16384 or max_height_raw > 16384:
		_send_response({"error": "max_width/max_height must be 0..16384 (0 = no bound)"})
		return
	if (max_width_raw > 0 or max_height_raw > 0) and (width > 0 or height > 0 or scale > 0.0):
		_send_response({"error": "Pass max_width/max_height or width/height/scale, not both"})
		return

	if not return_image and save_path.is_empty():
		_send_response({
			"error": "return_image:false requires save_path",
			"hint": "Pass save_path (absolute OS path or user://) so the image is written to disk, or leave return_image true to receive base64 data.",
		})
		return
	if pixel_tolerance_raw < 0 or pixel_tolerance_raw > 255:
		_send_response({"error": "pixel_tolerance must be 0..255"})
		return
	# 从扩展名推断格式（仅当调用方没显式指定 format）。
	var inferred_format: String = format_raw
	if inferred_format.strip_edges() == "" and not save_path.is_empty():
		var ext: String = save_path.get_extension().to_lower()
		if ext == "jpg" or ext == "jpeg":
			inferred_format = "jpg"
	var opt_res: Dictionary = _normalize_capture_options(inferred_format, quality_raw, width, height, scale, region, "png", 90)
	if not opt_res.get("ok", false):
		_send_response({"error": opt_res.get("error", "invalid capture options")})
		return
	var spec: Dictionary = opt_res
	if max_width_raw > 0:
		spec["grab"]["max_width"] = max_width_raw
	if max_height_raw > 0:
		spec["grab"]["max_height"] = max_height_raw
	var probes: Array = []
	if probes_raw != null:
		if not (probes_raw is Array) or (probes_raw as Array).is_empty() or (probes_raw as Array).size() > 24:
			_send_response({"error": "probes must be an array of 1-24 {x,y} points"})
			return
		for pv in (probes_raw as Array):
			if not (pv is Dictionary) or not (pv as Dictionary).has("x") or not (pv as Dictionary).has("y"):
				_send_response({"error": "each probe must be {x, y} in source viewport pixels"})
				return
			var pd: Dictionary = pv
			var px: int = int(pd["x"])
			var py: int = int(pd["y"])
			if px < 0 or py < 0:
				_send_response({"error": "probe coordinates must be >= 0"})
				return
			probes.append({"x": px, "y": py})
	if not probes.is_empty():
		spec["grab"]["probes"] = probes
	var ref_info: Dictionary = {}
	if compare_to != "":
		ref_info = _resolve_readable_image_path(compare_to, "compare_to")
		if not ref_info.get("ok", false):
			_send_response(ref_info.get("payload", {"error": "invalid compare_to path"}))
			return
	var prepare: Dictionary = {}
	if not save_path.is_empty():
		prepare = _prepare_output_path(save_path, "screenshot.png", "save_path")
		if not prepare.get("ok", false):
			_send_response(prepare.get("payload", {"error": "invalid save_path"}))
			return
	await _await_rendered_frame()
	var t0: int = Time.get_ticks_msec()
	var grabbed: Dictionary = _grab_viewport_image(spec["grab"])
	if not grabbed.get("ok", false):
		var err_payload: Dictionary = {"error": grabbed.get("error", "Failed to capture screenshot")}
		for key in ["hint", "viewport"]:
			if grabbed.has(key):
				err_payload[key] = grabbed[key]
		_send_response(err_payload)
		return
	var image: Image = grabbed["image"]
	var fmt: String = spec["format"]
	var quality: int = spec["quality"]
	var payload: Dictionary = {
		"success": true,
		"width": grabbed["width"],
		"height": grabbed["height"],
		"format": fmt,
		"async": async_mode,
		"media_type": "image/jpeg" if fmt == "jpg" else "image/png",
	}
	if fmt == "jpg":
		payload["quality"] = quality
	if grabbed.has("region"):
		payload["region"] = grabbed["region"]
	if grabbed.has("resized_from"):
		payload["resized_from"] = grabbed["resized_from"]
	if grabbed.has("probes"):
		payload["probes"] = grabbed["probes"]
	if not ref_info.is_empty():
		var comp: Dictionary = _compare_with_reference(image, str(ref_info["target"]), pixel_tolerance, grabbed)
		if comp.has("error"):
			_send_response({"success": false, "error": comp["error"], "width": grabbed["width"], "height": grabbed["height"]})
			return
		payload["comparison"] = comp
		payload["compared_to"] = compare_to
		if comp.has("reference_cropped"):
			payload["comparison"]["reference_cropped"] = true

	if not save_path.is_empty():
		var target_path: String = prepare["target"]
		var err: int = OK
		if async_mode:
			err = await _run_image_task(image, target_path, fmt, quality)
		else:
			err = _save_image_file_sync(image, target_path, fmt, quality)
		if err != OK:
			_send_response({
				"error": "Failed to save screenshot to %s (%s / error %d)" % [save_path, _error_name(err), err],
				"error_code": err,
				"error_name": _error_name(err),
				"path": save_path,
				"width": grabbed["width"],
				"height": grabbed["height"],
				"hint": "Pass a writable absolute OS path (e.g. C:/tmp/shots/shot.png) or a user:// path; missing parent directories are created automatically. res:// is read-only while the game runs. Check that the target is a file path, not an existing directory.",
			})
			return
		payload["path"] = save_path
		if prepare["resolved"] != "":
			payload["resolved_path"] = prepare["resolved"]
		if prepare["dir_created"]:
			payload["directory_created"] = true
		payload["bytes"] = _file_size(target_path)
		payload["encode_ms"] = Time.get_ticks_msec() - t0
		if return_image:
			payload["note"] = "Save_path was given, so the PNG/JPEG is on disk; the plugin reads it back for inline display. Pass return_image:false next time to skip that."
		_send_response(payload)
		return

	# 无 save_path：编码成 base64 返回（async=true 时编码也在 worker 线程完成，不卡主线程）。
	var encoded: Dictionary
	if async_mode:
		encoded = await _run_encode_task(image, fmt, quality)
	else:
		encoded = _encode_image_sync(image, fmt, quality)
	if not encoded.get("ok", false):
		_send_response({"error": encoded.get("error", "Failed to encode screenshot")})
		return
	payload["data"] = Marshalls.raw_to_base64(encoded["buffer"])
	payload["bytes"] = encoded["bytes"]
	payload["encode_ms"] = Time.get_ticks_msec() - t0
	payload["hint"] = "Pass save_path next time to have the game write the image itself instead of returning base64 (add return_image:false to only keep the file on disk)."
	_send_response(payload)


## 解析一个只读图片路径（compare_to）：绝对 OS 路径或 user://；res:// 不可读。
func _resolve_readable_image_path(raw: String, label: String) -> Dictionary:
	var p: String = raw.strip_edges()
	if p == "":
		return {"ok": false, "payload": {"error": "%s must not be empty" % label}}
	if p.begins_with("res://"):
		return {"ok": false, "payload": {"error": "%s must be an absolute OS path or a user:// path: %s" % [label, p], "hint": "Read-only comparison image; pass e.g. C:/tmp/shots/ref.png or user://shots/ref.png."}}
	var target: String = p
	if p.begins_with("user://"):
		target = ProjectSettings.globalize_path(p)
	elif not _is_os_absolute_path(p):
		return {"ok": false, "payload": {"error": "%s must be an absolute OS path or a user:// path: %s" % [label, p], "path": p, "hint": "Pass the full path of an earlier screenshot (e.g. C:/tmp/shots/before.png)."}}
	if not FileAccess.file_exists(target):
		return {"ok": false, "payload": {"error": "%s file not found: %s" % [label, p], "path": p}}
	return {"ok": true, "target": target, "display": p}


## 逐像素比较两张同尺寸图片（RGBA 任一通道差值 > tolerance 记为变化像素）。
func _image_difference(a: Image, b: Image, tolerance: int) -> Dictionary:
	var w: int = a.get_width()
	var h: int = a.get_height()
	var changed: int = 0
	var total_delta: float = 0.0
	var max_delta: int = 0
	for y in h:
		for x in w:
			var ca: Color = a.get_pixel(x, y)
			var cb: Color = b.get_pixel(x, y)
			var dr: int = absi(int(ca.r8) - int(cb.r8))
			var dg: int = absi(int(ca.g8) - int(cb.g8))
			var db: int = absi(int(ca.b8) - int(cb.b8))
			var da: int = absi(int(ca.a8) - int(cb.a8))
			var peak: int = maxi(maxi(dr, dg), maxi(db, da))
			if peak > tolerance:
				changed += 1
			if peak > max_delta:
				max_delta = peak
			total_delta += float(dr + dg + db + da)
	var pixels: float = float(maxi(w * h, 1))
	return {
		"changed_pixels": changed,
		"changed_ratio": snappedf(float(changed) / pixels, 0.000001),
		"mean_channel_delta": snappedf(total_delta / (pixels * 4.0), 0.0001),
		"max_channel_delta": max_delta,
	}


## 把当前截图与参考文件比较；region 裁剪且参考图为同源完整视口尺寸时自动裁剪参考图。
func _compare_with_reference(current: Image, ref_path: String, tolerance: int, grabbed: Dictionary) -> Dictionary:
	var ref: Image = Image.new()
	var load_err: int = ref.load(ref_path)
	if load_err != OK or ref.is_empty():
		return {"error": "Could not load compare_to image %s (%s)" % [ref_path, _error_name(load_err)]}
	var cur_w: int = current.get_width()
	var cur_h: int = current.get_height()
	if ref.get_width() == cur_w and ref.get_height() == cur_h:
		return _image_difference(current, ref, tolerance)
	if grabbed.has("region") and not grabbed.has("resized_from"):
		var region: Dictionary = grabbed["region"]
		if ref.get_width() == int(grabbed.get("source_width", 0)) and ref.get_height() == int(grabbed.get("source_height", 0)) and int(region["width"]) == cur_w and int(region["height"]) == cur_h:
			var cropped: Image = ref.get_region(Rect2i(int(region["x"]), int(region["y"]), cur_w, cur_h))
			if cropped != null:
				var diff: Dictionary = _image_difference(current, cropped, tolerance)
				diff["reference_cropped"] = true
				return diff
	return {"error": "Image sizes differ (%dx%d vs reference %dx%d). Use the same region/resize settings for both screenshots." % [cur_w, cur_h, ref.get_width(), ref.get_height()]}


## 把输出文件路径归一成可写绝对路径，并按需创建缺失的父目录。
## 返回 {ok:true, target, display, resolved, dir_created} 或 {ok:false, payload:{...}}。
func _prepare_output_path(raw: String, what: String, label: String) -> Dictionary:
	if raw.is_empty():
		return {"ok": false, "payload": {"error": "%s is required" % label}}
	var target: String = raw
	if raw.begins_with("res://"):
		return {"ok": false, "payload": {
			"error": "%s must be an absolute OS path or a user:// path: %s" % [label, raw],
			"path": raw,
			"hint": "res:// is read-only while the game runs. Use e.g. C:/tmp/out/%s or user://out/%s (missing parent directories are created automatically)." % [what, what],
		}}
	if raw.begins_with("user://"):
		target = ProjectSettings.globalize_path(raw)
	elif not _is_os_absolute_path(raw):
		return {"ok": false, "payload": {
			"error": "%s must be an absolute OS path or a user:// path: %s" % [label, raw],
			"path": raw,
			"hint": "Examples: C:/tmp/out/%s (missing folders are created automatically) or user://out/%s." % [what, what],
		}}
	var dir_created: bool = false
	var parent_dir: String = target.get_base_dir()
	if not parent_dir.is_empty() and not DirAccess.dir_exists_absolute(parent_dir):
		var mk_err: int = DirAccess.make_dir_recursive_absolute(parent_dir)
		if mk_err != OK:
			return {"ok": false, "payload": {
				"error": "Could not create output directory %s (%s / error %d)" % [parent_dir, _error_name(mk_err), mk_err],
				"error_code": mk_err,
				"error_name": _error_name(mk_err),
				"directory": parent_dir,
				"path": raw,
				"hint": "Use a writable absolute OS path (e.g. C:/tmp/out/%s) or a user:// path; missing parent directories are created automatically." % what,
			}}
		dir_created = true
	return {"ok": true, "target": target, "display": raw, "resolved": target if target != raw else "", "dir_created": dir_created}


## 把输出目录归一成可写绝对目录并创建缺失层级。
## 返回 {ok:true, target, display, dir_created} 或 {ok:false, payload:{...}}。
func _prepare_output_dir(raw: String, label: String = "save_dir") -> Dictionary:
	if raw.is_empty():
		return {"ok": false, "payload": {
			"error": "%s is required" % label,
			"hint": "Pass a directory: an absolute OS path (e.g. C:/tmp/frames) or a user:// path (e.g. user://frames). Missing directories are created automatically.",
		}}
	var target: String = raw
	if raw.begins_with("res://"):
		return {"ok": false, "payload": {
			"error": "%s must be an absolute OS directory or a user:// path: %s" % [label, raw],
			"path": raw,
			"hint": "res:// is read-only while the game runs; use e.g. C:/tmp/frames or user://frames.",
		}}
	if raw.begins_with("user://"):
		target = ProjectSettings.globalize_path(raw)
	elif not _is_os_absolute_path(raw):
		return {"ok": false, "payload": {
			"error": "%s must be an absolute OS directory or a user:// path: %s" % [label, raw],
			"path": raw,
			"hint": "Examples: C:/tmp/frames or user://frames.",
		}}
	var dir_created: bool = false
	if not DirAccess.dir_exists_absolute(target):
		var mk_err: int = DirAccess.make_dir_recursive_absolute(target)
		if mk_err != OK:
			return {"ok": false, "payload": {
				"error": "Could not create directory %s (%s / error %d)" % [target, _error_name(mk_err), mk_err],
				"error_code": mk_err,
				"error_name": _error_name(mk_err),
				"directory": target,
				"path": raw,
				"hint": "Use a writable absolute OS directory (e.g. C:/tmp/frames) or a user:// path.",
			}}
		dir_created = true
	if raw.ends_with("/") and raw.length() > 1 and target.length() > 1:
		target = target.substr(0, target.length() - 1)
	return {"ok": true, "target": target, "display": raw, "dir_created": dir_created}


## 归一化截图/序列/录制共用的抓图选项。
## 返回 {ok:true, format, quality, grab:{region?, width?, height?, scale?}} 或 {ok:false, error}。
func _normalize_capture_options(format_raw: String, quality_raw: int, width: int, height: int, scale: float, region: Variant, default_format: String, default_quality: int) -> Dictionary:
	var fmt: String = format_raw.strip_edges().to_lower()
	if fmt == "":
		fmt = default_format
	if fmt == "jpeg":
		fmt = "jpg"
	if fmt != "png" and fmt != "jpg":
		return {"ok": false, "error": "Unsupported image format: %s" % format_raw, "accepted_formats": ["png", "jpg", "jpeg"]}
	var quality: int = clampi(quality_raw if quality_raw > 0 else default_quality, 1, 100)
	if width < 0 or height < 0 or scale < 0.0:
		return {"ok": false, "error": "width, height and scale must be >= 0"}
	if scale > 8.0:
		return {"ok": false, "error": "scale is too large (max 8)"}
	if scale > 0.0 and (width > 0 or height > 0):
		return {"ok": false, "error": "Pass either scale or width/height, not both"}
	if width > 16384 or height > 16384:
		return {"ok": false, "error": "width/height is too large (max 16384)"}
	var grab: Dictionary = {}
	if region != null:
		if not region is Dictionary:
			return {"ok": false, "error": "region must be an object {x, y, width, height}"}
		var rd: Dictionary = region
		for raw_key in rd.keys():
			var rk: String = str(raw_key)
			if rk != "x" and rk != "y" and rk != "width" and rk != "height":
				return {"ok": false, "error": "region has unknown key(s): %s; accepted keys: x, y, width, height" % rk}
		var rx: int = int(rd.get("x", 0))
		var ry: int = int(rd.get("y", 0))
		var rw: int = int(rd.get("width", 0))
		var rh: int = int(rd.get("height", 0))
		if rx < 0 or ry < 0 or rw <= 0 or rh <= 0:
			return {"ok": false, "error": "region needs x >= 0, y >= 0, width > 0, height > 0"}
		grab["region"] = {"x": rx, "y": ry, "width": rw, "height": rh}
	if width > 0:
		grab["width"] = width
	if height > 0:
		grab["height"] = height
	if scale > 0.0:
		grab["scale"] = scale
	return {"ok": true, "format": fmt, "quality": quality, "grab": grab}


## 从当前视口抓图并按 grab 里的 region/width/height/scale 裁剪缩放。只能在主线程调用。
## 返回 {ok:true, image, width, height, source_width, source_height, region?, resized_from?} 或 {ok:false, error, ...}。
func _grab_viewport_image(grab: Dictionary) -> Dictionary:
	var image: Image = get_viewport().get_texture().get_image()
	if image == null:
		return {"ok": false, "error": "Failed to capture screenshot (viewport texture returned no image)"}
	var source_w: int = image.get_width()
	var source_h: int = image.get_height()
	if source_w <= 0 or source_h <= 0:
		return {"ok": false, "error": "Failed to capture screenshot: viewport image is empty"}
	var probe_out: Array = []
	var probes_req: Variant = grab.get("probes", null)
	if probes_req is Array:
		for pv in (probes_req as Array):
			if not (pv is Dictionary):
				continue
			var pd: Dictionary = pv
			var px: int = int(pd.get("x", 0))
			var py: int = int(pd.get("y", 0))
			if px < 0 or py < 0 or px >= source_w or py >= source_h:
				return {
					"ok": false,
					"error": "Probe (%d,%d) is outside the %dx%d viewport" % [px, py, source_w, source_h],
					"viewport": {"width": source_w, "height": source_h},
					"hint": "probes read the source viewport image before crop/resize; coordinates must be within the raw viewport size.",
				}
			var pc: Color = image.get_pixel(px, py)
			probe_out.append({"x": px, "y": py, "rgba": [int(pc.r8), int(pc.g8), int(pc.b8), int(pc.a8)]})
	var region_info: Dictionary = {}
	if grab.has("region"):
		var region: Dictionary = grab["region"]
		var rx: int = int(region.get("x", 0))
		var ry: int = int(region.get("y", 0))
		var rw: int = int(region.get("width", 0))
		var rh: int = int(region.get("height", 0))
		if rx < 0 or ry < 0 or rw <= 0 or rh <= 0 or rx + rw > source_w or ry + rh > source_h:
			return {
				"ok": false,
				"error": "region {x:%d, y:%d, width:%d, height:%d} is outside the %dx%d viewport" % [rx, ry, rw, rh, source_w, source_h],
				"viewport": {"width": source_w, "height": source_h},
				"hint": "region must fit inside the viewport; coordinates are viewport pixels.",
			}
		image = image.get_region(Rect2i(rx, ry, rw, rh))
		if image == null:
			return {"ok": false, "error": "Failed to crop region from the viewport image"}
		region_info = {"x": rx, "y": ry, "width": rw, "height": rh}
	var cur_w: int = image.get_width()
	var cur_h: int = image.get_height()
	var want_w: int = int(grab.get("width", 0))
	var want_h: int = int(grab.get("height", 0))
	var scale: float = float(grab.get("scale", 0.0))
	var target_w: int = 0
	var target_h: int = 0
	if scale > 0.0:
		target_w = int(round(float(cur_w) * scale))
		target_h = int(round(float(cur_h) * scale))
	elif want_w > 0 and want_h > 0:
		target_w = want_w
		target_h = want_h
	elif want_w > 0:
		target_w = want_w
		target_h = int(round(float(cur_h) * (float(want_w) / float(cur_w))))
	elif want_h > 0:
		target_h = want_h
		target_w = int(round(float(cur_w) * (float(want_h) / float(cur_h))))
	var resized_from: Dictionary = {}
	if target_w > 0 and target_h > 0:
		if target_w <= 0 or target_h <= 0:
			return {"ok": false, "error": "width/height/scale produced an invalid target size"}
		if target_w > 16384 or target_h > 16384:
			return {"ok": false, "error": "target size %dx%d is too large (max 16384)" % [target_w, target_h]}
		if target_w != cur_w or target_h != cur_h:
			resized_from = {"width": cur_w, "height": cur_h}
			image.resize(target_w, target_h, Image.INTERPOLATE_BILINEAR)
	elif scale <= 0.0:
		var bound_w: int = int(grab.get("max_width", 0))
		var bound_h: int = int(grab.get("max_height", 0))
		if bound_w < 0 or bound_h < 0:
			return {"ok": false, "error": "max_width/max_height must be >= 0"}
		if bound_w > 0 or bound_h > 0:
			var factor: float = 1.0
			if bound_w > 0:
				factor = minf(factor, float(bound_w) / float(cur_w))
			if bound_h > 0:
				factor = minf(factor, float(bound_h) / float(cur_h))
			if factor < 1.0:
				target_w = maxi(1, int(round(float(cur_w) * factor)))
				target_h = maxi(1, int(round(float(cur_h) * factor)))
				if target_w > 16384 or target_h > 16384:
					return {"ok": false, "error": "target size %dx%d is too large (max 16384)" % [target_w, target_h]}
				resized_from = {"width": cur_w, "height": cur_h}
				image.resize(target_w, target_h, Image.INTERPOLATE_BILINEAR)
	var out: Dictionary = {
		"ok": true,
		"image": image,
		"width": image.get_width(),
		"height": image.get_height(),
		"source_width": source_w,
		"source_height": source_h,
	}
	if not region_info.is_empty():
		out["region"] = region_info
	if not probe_out.is_empty():
		out["probes"] = probe_out
	if not resized_from.is_empty():
		out["resized_from"] = resized_from
	return out


## Godot 4 的 jpg 质量是 0.0-1.0；对外的 quality 统一为 1-100。
func _save_image_file_sync(image: Image, target_path: String, fmt: String, quality: int) -> int:
	if fmt == "jpg":
		return image.save_jpg(target_path, clampf(float(quality) / 100.0, 0.01, 1.0))
	return image.save_png(target_path)


func _encode_image_sync(image: Image, fmt: String, quality: int) -> Dictionary:
	var buffer: PackedByteArray
	if fmt == "jpg":
		buffer = image.save_jpg_to_buffer(clampf(float(quality) / 100.0, 0.01, 1.0))
	else:
		buffer = image.save_png_to_buffer()
	if buffer.is_empty():
		return {"ok": false, "error": "Failed to encode image as %s" % fmt}
	return {"ok": true, "buffer": buffer, "bytes": buffer.size()}


## 在 worker 线程写文件，await 期间主线程继续渲染（不卡帧）。
func _run_image_task(image: Image, target_path: String, fmt: String, quality: int) -> int:
	var box: Dictionary = {"err": -1}
	var task: Callable = func() -> void:
		box["err"] = _save_image_file_sync(image, target_path, fmt, quality)
	var task_id: int = WorkerThreadPool.add_task(task, false, "godot_bridge_save_image")
	while not WorkerThreadPool.is_task_completed(task_id):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task_id)
	return int(box.get("err", -1))


## 在 worker 线程编码内存图片（base64 在前面的主线程再转换）。
func _run_encode_task(image: Image, fmt: String, quality: int) -> Dictionary:
	var box: Dictionary = {"result": {"ok": false, "error": "encode task produced no result"}}
	var task: Callable = func() -> void:
		box["result"] = _encode_image_sync(image, fmt, quality)
	var task_id: int = WorkerThreadPool.add_task(task, false, "godot_bridge_encode_image")
	while not WorkerThreadPool.is_task_completed(task_id):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task_id)
	return box.get("result", {"ok": false, "error": "encode task produced no result"})


func _file_size(path: String) -> int:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return -1
	var n: int = int(f.get_length())
	return n


## 等待当前帧渲染完成（headless 没有渲染帧信号，退回 process_frame）。
func _await_rendered_frame() -> void:
	if DisplayServer.get_name() == "headless":
		await get_tree().process_frame
	else:
		await RenderingServer.frame_post_draw


## 精确推进一个渲染帧：在下一帧 process_frame 时解冻、post_draw 后再冻结，
## 因此无论帧率高低都恰好让游戏节点 _process 一次（暂停态也成立）。
func _step_one_render_frame(tree: SceneTree) -> void:
	await tree.process_frame
	_freeze_start_step()
	if DisplayServer.get_name() == "headless":
		await tree.process_frame
	else:
		await RenderingServer.frame_post_draw
	_freeze_finish_step(true)


## 精确推进一个物理帧（暂停态下仍会收到 physics_frame；解冻一整段物理 tick）。
func _step_one_physics_frame(tree: SceneTree) -> void:
	await tree.physics_frame
	_freeze_start_step()
	await tree.physics_frame
	_freeze_finish_step(true)


func _wait_ms(ms: float) -> void:
	if ms <= 0.0:
		return
	var deadline: int = Time.get_ticks_msec() + int(ceil(ms))
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


## 转录一步截图：抓图后把编码/落盘交给 worker 线程；返回记录由
## _finish_capture_record 在任务完成后补齐 bytes 或 error。
func _capture_and_queue(grab: Dictionary, spec: Dictionary, base_display: String, base_target: String, tasks: Array, extra: Dictionary = {}) -> Dictionary:
	var grabbed: Dictionary = _grab_viewport_image(grab)
	var fmt: String = spec["format"]
	var ext: String = "jpg" if fmt == "jpg" else "png"
	var display_path: String = base_display + "." + ext
	var target_path: String = base_target + "." + ext
	var rec: Dictionary = {
		"ok": true,
		"path": display_path,
		"width": grabbed.get("width", 0),
		"height": grabbed.get("height", 0),
		"format": fmt,
	}
	if display_path != target_path:
		rec["resolved_path"] = target_path
	for k in ["region", "resized_from"]:
		if grabbed.has(k):
			rec[k] = grabbed[k]
	for k in extra.keys():
		rec[k] = extra[k]
	if not grabbed.get("ok", false):
		rec["ok"] = false
		rec["error"] = grabbed.get("error", "capture failed")
		return rec
	var image: Image = grabbed["image"]
	var quality: int = spec["quality"]
	var box: Dictionary = {"err": -1}
	var task: Callable = func() -> void:
		box["err"] = _save_image_file_sync(image, target_path, fmt, quality)
	var task_id: int = WorkerThreadPool.add_task(task, false, "godot_bridge_capture")
	rec["task_id"] = task_id
	rec["box"] = box
	rec["_target_path"] = target_path
	tasks.append(rec)
	return rec


func _finish_capture_record(rec: Dictionary) -> void:
	if rec.has("task_id"):
		var tid: int = int(rec["task_id"])
		if tid >= 0 and not WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
		rec.erase("task_id")
	if rec.has("box"):
		var box: Dictionary = rec["box"]
		var err: int = int(box.get("err", -1))
		rec.erase("box")
		var target_path: String = str(rec.get("_target_path", rec.get("resolved_path", rec.get("path", ""))))
		rec.erase("_target_path")
		if err == OK:
			rec["bytes"] = _file_size(target_path)
		else:
			rec["ok"] = false
			rec["error"] = "Failed to save image to %s (%s / error %d)" % [target_path, _error_name(err), err]
			rec["error_code"] = err
			rec["error_name"] = _error_name(err)
	rec["finished"] = true


## 回收已完成的 worker 任务；返回仍未完成的截图数。
func _reap_capture_tasks(tasks: Array) -> int:
	for rec in tasks:
		if rec.get("finished", false):
			continue
		if rec.has("task_id") and WorkerThreadPool.is_task_completed(int(rec["task_id"])):
			_finish_capture_record(rec)
		elif not rec.has("task_id"):
			rec["finished"] = true
	var pending: int = 0
	for rec in tasks:
		if not rec.get("finished", false):
			pending += 1
	return pending


## 同步背压：待写任务太多时阻塞等待最旧的完成（不让内存无限涨，也不改变帧计数）。
func _apply_capture_backpressure(tasks: Array, max_pending: int) -> void:
	for rec in tasks:
		if _reap_capture_tasks(tasks) < max_pending:
			return
		if rec.get("finished", false) or not rec.has("task_id"):
			continue
		# wait_for_task_completion 会阻塞到该任务结束；这只在积压时发生。
		_finish_capture_record(rec)


## 等待所有截图任务落盘，并把每条记录补齐（finished/task_id/box 等内部键移除）。
func _finish_all_captures(tasks: Array) -> void:
	while true:
		var pending: int = _reap_capture_tasks(tasks)
		if pending == 0:
			break
		await get_tree().process_frame
	for rec in tasks:
		if rec.has("finished"):
			rec.erase("finished")
		if rec.has("_target_path"):
			rec.erase("_target_path")


## 是否是绝对文件系统路径（POSIX `/...`、Windows `C:/...` 或 `C:\...`、UNC）。
func _is_os_absolute_path(path: String) -> bool:
	if path.begins_with("/") or path.begins_with("\\\\"):
		return true
	if path.length() >= 3 and path[1] == ":" and (path[2] == "/" or path[2] == "\\"):
		return true
	return false


## 把 Godot Error 枚举翻成可读名字：只回 error 7 等于让人猜。
func _error_name(err: int) -> String:
	match err:
		OK: return "OK"
		ERR_UNAUTHORIZED: return "ERR_UNAUTHORIZED"
		ERR_FILE_NOT_FOUND: return "ERR_FILE_NOT_FOUND"
		ERR_FILE_BAD_PATH: return "ERR_FILE_BAD_PATH"
		ERR_FILE_NO_PERMISSION: return "ERR_FILE_NO_PERMISSION"
		ERR_FILE_ALREADY_IN_USE: return "ERR_FILE_ALREADY_IN_USE"
		ERR_FILE_CANT_OPEN: return "ERR_FILE_CANT_OPEN"
		ERR_FILE_CANT_WRITE: return "ERR_FILE_CANT_WRITE"
		ERR_FILE_UNRECOGNIZED: return "ERR_FILE_UNRECOGNIZED"
		ERR_INVALID_PARAMETER: return "ERR_INVALID_PARAMETER"
		ERR_PARAMETER_RANGE_ERROR: return "ERR_PARAMETER_RANGE_ERROR"
		ERR_OUT_OF_MEMORY: return "ERR_OUT_OF_MEMORY"
		_: return "error_" + str(err)


# --- Click ---
## @note x/y are viewport pixels. Omit both to pass node_path (a Control clicks its on-screen centre; a Node3D clicks its unprojected global_position) or world_position {x,y,z}; 3D screen coordinates drift with camera/window size, so prefer these over guessing.
func _cmd_click(params: Dictionary) -> void:
	var x: float = float(params.get("x", 0))
	var y: float = float(params.get("y", 0))
	var button: int = int(params.get("button", MOUSE_BUTTON_LEFT))
	var resolved_from: String = ""
	if not params.has("x") and not params.has("y"):
		var world_raw: Variant = params.get("world_position", null)
		var node_path: String = str(params.get("node_path", ""))
		if world_raw != null:
			var cam: Camera3D = get_viewport().get_camera_3d()
			if cam == null:
				_send_response({"error": "world_position needs an active Camera3D", "hint": "Use x/y pixels, or make sure a Camera3D is current (get_camera / set_camera)."})
				return
			var wp: Variant = _json_to_variant(world_raw, "Vector3")
			if not wp is Vector3:
				_send_response({"error": "world_position must be {x, y, z}", "hint": "Pass a Vector3 object: {\"x\": 0, \"y\": 0, \"z\": 0}"})
				return
			var wp3: Vector3 = wp as Vector3
			if cam.is_position_behind(wp3):
				_send_response({"error": "world_position is behind the active Camera3D"})
				return
			var wp_screen: Vector2 = cam.unproject_position(wp3)
			x = wp_screen.x
			y = wp_screen.y
			resolved_from = "world_position"
		elif not node_path.is_empty():
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null:
				_send_response({"error": "Node not found: %s" % node_path})
				return
			if node is Control:
				var ctrl: Control = node as Control
				var ctrl_center: Vector2 = ctrl.get_global_transform_with_canvas() * (ctrl.size * 0.5)
				x = ctrl_center.x
				y = ctrl_center.y
				resolved_from = "node_path:Control"
			elif node is Node3D:
				var cam: Camera3D = get_viewport().get_camera_3d()
				if cam == null:
					_send_response({"error": "node_path points at a Node3D but no Camera3D is active", "hint": "Use x/y pixels or world_position."})
					return
				var n3: Node3D = node as Node3D
				if cam.is_position_behind(n3.global_position):
					_send_response({"error": "Node3D is behind the active Camera3D: %s" % node_path})
					return
				var node_screen: Vector2 = cam.unproject_position(n3.global_position)
				x = node_screen.x
				y = node_screen.y
				resolved_from = "node_path:Node3D"
			else:
				_send_response({
					"error": "node_path must point at a Control or Node3D, got %s" % node.get_class(),
					"hint": "Pass x/y pixels, world_position {x,y,z}, a Control (clicks its centre), or a Node3D (clicks its unprojected global_position).",
				})
				return
		elif params.has("node_path") or params.has("world_position"):
			_send_response({"error": "node_path / world_position must not be empty"})
			return

	var pos: Vector2 = Vector2(x, y)

	# Mouse button press
	var press_event: InputEventMouseButton = InputEventMouseButton.new()
	press_event.position = pos
	press_event.global_position = pos
	press_event.button_index = button as MouseButton
	press_event.pressed = true
	Input.parse_input_event(press_event)

	# Wait a frame then release
	await get_tree().process_frame

	var release_event: InputEventMouseButton = InputEventMouseButton.new()
	release_event.position = pos
	release_event.global_position = pos
	release_event.button_index = button as MouseButton
	release_event.pressed = false
	Input.parse_input_event(release_event)

	var payload: Dictionary = {"success": true, "clicked": {"x": x, "y": y, "button": button}}
	if resolved_from != "":
		payload["resolved_from"] = resolved_from
	_send_response(payload)


# --- Key Press ---
## @note key taps the key for one frame and auto-releases it (note: one-frame tap). To hold a key (walking, sprinting), use action + pressed instead of key. If a UI or _unhandled_input handler ignores an injected key, try route:"viewport" (Viewport.push_input instead of Input.parse_input_event) or send the matching action, e.g. {action:"ui_cancel", pressed:true}.
## CHORD MODE (keys / actions / look): hold one or more keys and/or InputMap actions for hold_frames (1-600, default 1) and optionally move the mouse by a total look delta {x,y} spread across those frames — for FPS/first-person input. keys:["Shift","W"] (1-8) or actions:["move_forward"]; look_space:"screen" (default, screen pixels added to event.relative AND screen_relative) or "viewport". Everything is released automatically on the last frame; cannot be mixed with pressed/route. frame_type:"render" (default) or "physics". step:true advances a paused game deterministically and pauses again (requires/leaves the tree paused); when the tree is already paused and step is false the call is rejected. Keys/actions already held are rejected.
func _cmd_key_press(params: Dictionary) -> void:
	var action: String = params.get("action", "")
	var key: String = params.get("key", "")
	var pressed: bool = params.get("pressed", true)
	var route: String = str(params.get("route", "input")).to_lower()
	var keys_raw: Variant = params.get("keys", null)
	var actions_raw: Variant = params.get("actions", null)
	var hold_frames_raw: Variant = params.get("hold_frames", null)
	var look_raw: Variant = params.get("look", null)
	var look_space: String = str(params.get("look_space", "screen")).to_lower()
	var step: bool = bool(params.get("step", false))
	var frame_type: String = str(params.get("frame_type", "render")).to_lower()
	var chord_mode: bool = params.has("keys") or params.has("actions") or params.has("hold_frames") or params.has("look") or params.has("look_space") or params.has("step") or params.has("frame_type")
	if chord_mode:
		if params.has("pressed") or params.has("route"):
			_send_response({"error": "Chord mode (keys/actions/look/hold_frames) releases automatically; do not combine it with pressed or route"})
			return
		if params.has("key") and not params.has("keys") and key != "":
			keys_raw = [key]
		if params.has("action") and not params.has("actions") and action != "":
			actions_raw = [action]
		if frame_type != "render" and frame_type != "physics":
			_send_response({"error": "frame_type must be render or physics", "accepted_values": ["render", "physics"]})
			return
		if look_space != "screen" and look_space != "viewport":
			_send_response({"error": "look_space must be screen or viewport", "accepted_values": ["screen", "viewport"]})
			return
		var hold_frames: int = int(hold_frames_raw) if hold_frames_raw != null else 1
		if hold_frames < 1 or hold_frames > 600:
			_send_response({"error": "hold_frames must be 1..600"})
			return
		var key_names: Array = []
		if keys_raw != null:
			if not (keys_raw is Array):
				_send_response({"error": "keys must be an array of key names, e.g. [\"Shift\",\"W\"]"})
				return
			if (keys_raw as Array).is_empty() or (keys_raw as Array).size() > 8:
				_send_response({"error": "keys must have 1-8 entries"})
				return
			for kv in (keys_raw as Array):
				if not (kv is String) or str(kv).strip_edges() == "":
					_send_response({"error": "keys entries must be non-empty key names"})
					return
				key_names.append(str(kv))
		var action_names: Array = []
		if actions_raw != null:
			if not (actions_raw is Array):
				_send_response({"error": "actions must be an array of InputMap action names"})
				return
			if (actions_raw as Array).is_empty() or (actions_raw as Array).size() > 8:
				_send_response({"error": "actions must have 1-8 entries"})
				return
			for av in (actions_raw as Array):
				if not (av is String) or str(av).strip_edges() == "":
					_send_response({"error": "actions entries must be non-empty action names"})
					return
				if not InputMap.has_action(str(av)):
					_send_response({"error": "Unknown InputMap action: %s" % str(av)})
					return
				if action_names.has(str(av)):
					_send_response({"error": "Repeated action: %s" % str(av)})
					return
				action_names.append(str(av))
		var look_vec: Vector2 = Vector2.ZERO
		if look_raw != null:
			if not (look_raw is Dictionary) or not (look_raw as Dictionary).has("x") or not (look_raw as Dictionary).has("y"):
				_send_response({"error": "look must be an object {x, y} (total movement in screen pixels or viewport units)"})
				return
			var ld: Dictionary = look_raw
			look_vec = Vector2(float(ld["x"]), float(ld["y"]))
			if absf(look_vec.x) > 100000.0 or absf(look_vec.y) > 100000.0:
				_send_response({"error": "look x/y must be within -100000..100000"})
				return
		elif params.has("look_space"):
			_send_response({"error": "look_space requires look"})
			return
		if key_names.is_empty() and action_names.is_empty() and look_raw == null:
			_send_response({"error": "Provide keys, actions or look"})
			return
		var tree: SceneTree = get_tree()
		if tree.paused and not step:
			_send_response({"error": "Game paused. Use step:true for a held input step, or resume first."})
			return
		var ctx: Dictionary = {"keys": [], "actions": action_names, "held": [], "held_actions": [], "look": look_vec, "frames": hold_frames, "screen": look_space == "screen"}
		for kn in key_names:
			var code: int = _string_to_keycode(str(kn).to_upper())
			if code == KEY_NONE:
				_send_response({"error": "Unknown key: %s" % str(kn)})
				return
			if ctx["keys"].has(code):
				_send_response({"error": "Repeated key: %s" % str(kn)})
				return
			ctx["keys"].append(code)
		if not step:
			if frame_type == "physics":
				await tree.physics_frame
			else:
				await tree.process_frame
			if tree.paused:
				_send_response({"error": "Game paused before the input started"})
				return
		for code2 in ctx["keys"]:
			if Input.is_key_pressed(int(code2)) or Input.is_physical_key_pressed(int(code2)):
				_send_response({"error": "Key is already held: %s" % OS.get_keycode_string(int(code2))})
				return
		for an in action_names:
			if Input.is_action_pressed(str(an)):
				_send_response({"error": "Action is already held: %s" % str(an)})
				return
		Input.flush_buffered_events()
		var completed: int = 0
		var interrupted: bool = false
		if step:
			var was_paused: bool = tree.paused
			var step_res: Dictionary = await _advance_game_frames(hold_frames, frame_type, true, func(idx: int):
				_chord_tick(ctx, idx))
			completed = int(step_res.get("frames", 0))
			interrupted = bool(step_res.get("interrupted", false))
			_chord_release(ctx)
			var step_payload: Dictionary = {
				"success": true, "keys": key_names, "actions": action_names, "frames": completed,
				"requested_frames": hold_frames, "frame_type": frame_type, "released": true,
				"interrupted": interrupted, "paused": tree.paused, "frozen": _freeze_active, "stepped": true,
			}
			if not was_paused:
				step_payload["note"] = "step:true paused the tree and left it paused after the held input."
			_send_response(step_payload)
			return
		for i in hold_frames:
			_chord_tick(ctx, i)
			if frame_type == "physics":
				await tree.physics_frame
			else:
				await tree.process_frame
			completed += 1
			if tree.paused:
				interrupted = true
				break
		_chord_release(ctx)
		_send_response({
			"success": true, "keys": key_names, "actions": action_names, "frames": completed,
			"requested_frames": hold_frames, "frame_type": frame_type, "released": true,
			"interrupted": interrupted, "paused": tree.paused, "frozen": _freeze_active,
		})
		return

	if route != "input" and route != "viewport":
		_send_response({"error": "Unknown route: %s" % route, "accepted_keys": ["input", "viewport"]})
		return

	if action.length() > 0:
		# Simulate an action press/release
		if pressed:
			Input.action_press(action)
		else:
			Input.action_release(action)
		_send_response({"success": true, "action": action, "pressed": pressed})
		return

	if key.length() > 0:
		var keycode: int = _string_to_keycode(key)
		if keycode == KEY_NONE:
			var available: Array = _key_map.keys()
			available.sort()
			_send_response({"error": "Unknown key: %s" % key, "available_keys": available})
			return

		var event: InputEventKey = InputEventKey.new()
		event.keycode = keycode as Key
		event.physical_keycode = keycode as Key
		event.pressed = pressed
		if key.length() == 1:
			event.unicode = key.unicode_at(0)
		_push_key_event(event, route)

		if pressed:
			# Auto-release after a frame
			await get_tree().process_frame
			var release_event: InputEventKey = InputEventKey.new()
			release_event.keycode = keycode as Key
			release_event.physical_keycode = keycode as Key
			if key.length() == 1:
				release_event.unicode = key.unicode_at(0)
			release_event.pressed = false
			_push_key_event(release_event, route)

		# key 是「敲一下」：下一帧就松开，所以按住走位这类需求在它上面必然是
		# 假的（而且静默成功）。回执里直接点出另一条路，别让调用方自己发现。
		_send_response({
			"success": true,
			"key": key,
			"pressed": pressed,
			"route": route,
			"note": "key is a one-frame tap: it is released automatically on the next frame. To hold a key across frames use action + pressed (Input.action_press / action_release), e.g. {action: \"move_right\", pressed: true} then {action: \"move_right\", pressed: false}. If a UI handler ignores this key, retry with route: \"viewport\" or send the matching action (e.g. ui_cancel).",
		})
		return

	_send_response({"error": "Must provide 'key' or 'action' parameter"})


## 按键注入通道：input 走 Input.parse_input_event（默认），viewport 走
## Viewport.push_input（直接进视口输入管线，UI/快捷键处理能收到）。
func _push_key_event(event: InputEventKey, route: String) -> void:
	if route == "viewport":
		get_viewport().push_input(event)
	else:
		Input.parse_input_event(event)


func _chord_key_event(ctx: Dictionary, code: int, down: bool) -> void:
	var held: Array = ctx["held"]
	if down:
		held.append(code)
	else:
		held.erase(code)
	var event: InputEventKey = InputEventKey.new()
	event.keycode = code as Key
	event.physical_keycode = code as Key
	event.pressed = down
	event.shift_pressed = held.has(KEY_SHIFT)
	event.ctrl_pressed = held.has(KEY_CTRL)
	event.alt_pressed = held.has(KEY_ALT)
	event.meta_pressed = held.has(KEY_META)
	Input.parse_input_event(event)


func _chord_mouse_motion(viewport: Viewport, point: Vector2, delta: Vector2, screen: bool) -> void:
	var event: InputEventMouseMotion = InputEventMouseMotion.new()
	var xform: Transform2D = viewport.get_final_transform()
	event.position = xform * point
	event.global_position = event.position
	event.relative = delta if screen else xform.basis_xform(delta)
	event.screen_relative = event.relative
	Input.parse_input_event(event)


func _chord_tick(ctx: Dictionary, index: int) -> void:
	if index == 0:
		for code in ctx["keys"]:
			_chord_key_event(ctx, int(code), true)
		for action in ctx["actions"]:
			Input.action_press(str(action))
			(ctx["held_actions"] as Array).append(str(action))
	var look_vec: Vector2 = ctx["look"]
	if not look_vec.is_zero_approx():
		var viewport: Viewport = get_viewport()
		var center: Vector2 = viewport.get_visible_rect().get_center()
		_chord_mouse_motion(viewport, center, look_vec / float(ctx["frames"]), bool(ctx["screen"]))
	Input.flush_buffered_events()


func _chord_release(ctx: Dictionary) -> void:
	var held: Array = ctx["held"]
	for i in range(held.size() - 1, -1, -1):
		_chord_key_event(ctx, int(held[i]), false)
	for action in ctx["held_actions"]:
		if InputMap.has_action(str(action)):
			Input.action_release(str(action))
	(ctx["held_actions"] as Array).clear()
	Input.flush_buffered_events()


# --- Mouse Move ---
func _cmd_mouse_move(params: Dictionary) -> void:
	var x: float = float(params.get("x", 0))
	var y: float = float(params.get("y", 0))
	var relative_x: float = float(params.get("relative_x", 0))
	var relative_y: float = float(params.get("relative_y", 0))

	var event: InputEventMouseMotion = InputEventMouseMotion.new()
	event.position = Vector2(x, y)
	event.global_position = Vector2(x, y)
	event.relative = Vector2(relative_x, relative_y)
	event.screen_relative = event.relative
	Input.parse_input_event(event)

	_send_response({"success": true, "position": {"x": x, "y": y}})


# --- Get UI Elements ---
func _cmd_get_ui_elements() -> void:
	var elements: Array = []
	_collect_ui_elements(get_tree().root, elements)
	_send_response({"success": true, "elements": elements})


func _collect_ui_elements(node: Node, elements: Array) -> void:
	if node is Control:
		var ctrl: Control = node as Control
		if ctrl.visible and ctrl.get_global_rect().size.x > 0:
			var info: Dictionary = {
				"name": ctrl.name,
				"type": ctrl.get_class(),
				"path": str(ctrl.get_path()),
				"position": {"x": ctrl.global_position.x, "y": ctrl.global_position.y},
				"size": {"width": ctrl.size.x, "height": ctrl.size.y},
			}
			# Get text content for common text-bearing nodes
			if ctrl is Label:
				info["text"] = (ctrl as Label).text
			elif ctrl is Button:
				info["text"] = (ctrl as Button).text
			elif ctrl is LineEdit:
				info["text"] = (ctrl as LineEdit).text
			elif ctrl is RichTextLabel:
				info["text"] = (ctrl as RichTextLabel).get_parsed_text()

			elements.append(info)

	for child in node.get_children():
		_collect_ui_elements(child, elements)


# --- Get Scene Tree ---
## @note Optional filters: root_path (absolute node path from /root, default /root), max_depth (0 = root only; omit or -1 = unlimited in tree mode, default 8 in compact mode), type_filter (class name or array of names; matches subclasses via is_class, e.g. "Control" includes Button), name_filter (case-insensitive substring; * and ? are wildcards), summary:true returns only structural stats {total_nodes, matched_nodes, max_depth_reached, by_type} instead of the tree, changes_only:true returns flat {changes:{added, removed, type_changed}} lists of {path, type} diffed against the previous get_scene_tree call for the same root_path (first call is the baseline: baseline:true and every node is listed under added) instead of the tree. With type_filter/name_filter, ancestors of matching nodes are kept and branches without a match are pruned; nodes cut off by max_depth carry children_truncated:<n>.
## COMPACT MODE (any of format/properties/group/path/limit/offset/snapshot/compare_to/diff_limit/name/type is present): returns paged rows instead of a nested tree: columns ["path","type", ...properties], rows[[path,type,prop values...]], limit (default 60, max 500), offset, truncated, next_offset. Filters: name (wildcard), type (is_class), group (is_in_group), path (wildcard over full path), plus type_filter/name_filter. properties (max 12) shows small values: strings cut at 180, arrays/dicts as "<Type N>", nodes as path, resources as path/class. format:"objects" maps rows into objects; format:"summary" replaces rows with {total, by_type}. snapshot:"name" stores a complete filtered page (max 8, oldest evicted); compare_to:"name" with identical filters returns diff:{counts, added, removed, changed:[{path, changes:{column:[old,new]}}], truncated} (diff_limit default 12) instead of rows.
func _cmd_get_scene_tree(params: Dictionary) -> void:
	var root_path: String = str(params.get("root_path", "/root"))
	var max_depth_raw: int = int(params.get("max_depth", -1))
	var max_depth: int = max_depth_raw if max_depth_raw >= 0 else -1
	var type_raw: Variant = params.get("type_filter", null)
	var name_filter: String = str(params.get("name_filter", ""))
	var changes_only: bool = bool(params.get("changes_only", false))
	var summary: bool = bool(params.get("summary", false))
	var compact_props_raw: Variant = params.get("properties", null)
	var compact_group: String = str(params.get("group", ""))
	var compact_path: String = str(params.get("path", ""))
	var compact_format: String = str(params.get("format", "")).to_lower()
	var compact_limit_raw: Variant = params.get("limit", null)
	var compact_offset_raw: Variant = params.get("offset", null)
	var compact_snapshot: String = str(params.get("snapshot", ""))
	var compact_compare_to: String = str(params.get("compare_to", ""))
	var compact_diff_limit_raw: Variant = params.get("diff_limit", null)
	var compact_name: String = str(params.get("name", ""))
	var compact_type: String = str(params.get("type", ""))
	var compact_mode: bool = params.has("format") or params.has("properties") or params.has("group") or params.has("path") or params.has("limit") or params.has("offset") or params.has("snapshot") or params.has("compare_to") or params.has("diff_limit") or params.has("name") or params.has("type")
	if not root_path.begins_with("/"):
		_send_response({"error": "root_path must be an absolute node path from /root, got: %s" % root_path, "hint": "Examples: /root (whole tree), /root/Main, /root/Main/Player."})
		return
	var root: Node = get_tree().root.get_node_or_null(root_path)
	if root == null:
		_send_response({"error": "root_path not found: %s" % root_path, "hint": "Use an absolute path from /root (e.g. /root or /root/Main). Call get_scene_tree with no arguments to see the whole tree."})
		return
	if compact_mode:
		if compact_format == "":
			compact_format = "compact"
		if compact_format != "compact" and compact_format != "objects" and compact_format != "summary":
			_send_response({"error": "format must be compact, objects or summary", "accepted_values": ["compact", "objects", "summary"]})
			return
		var props: Array = []
		if compact_props_raw != null:
			if not (compact_props_raw is Array):
				_send_response({"error": "properties must be an array of property names (max 12)"})
				return
			if (compact_props_raw as Array).size() > 12:
				_send_response({"error": "properties has too many entries (max 12)"})
				return
			for pv in (compact_props_raw as Array):
				if not (pv is String) or str(pv).strip_edges() == "":
					_send_response({"error": "properties entries must be non-empty property names"})
					return
				var pname: String = str(pv)
				if pname == "path" or pname == "type" or pname == "__proto__" or pname == "constructor" or pname == "prototype":
					_send_response({"error": "Reserved scene column in properties: %s" % pname})
					return
				if props.has(pname):
					_send_response({"error": "Repeated property: %s" % pname})
					return
				props.append(pname)
		var compact_limit: int = int(compact_limit_raw) if compact_limit_raw != null else 60
		var compact_offset: int = int(compact_offset_raw) if compact_offset_raw != null else 0
		var compact_diff_limit: int = int(compact_diff_limit_raw) if compact_diff_limit_raw != null else 12
		if compact_limit < 1 or compact_limit > 500:
			_send_response({"error": "limit must be 1..500"})
			return
		if compact_offset < 0 or compact_offset > 50000:
			_send_response({"error": "offset must be 0..50000"})
			return
		if compact_diff_limit < 1 or compact_diff_limit > 40:
			_send_response({"error": "diff_limit must be 1..40"})
			return
		if compact_snapshot.length() > 96 or compact_compare_to.length() > 96:
			_send_response({"error": "snapshot/compare_to names must be at most 96 characters"})
			return
		if compact_compare_to != "" and not _tree_named_snapshots.has(compact_compare_to):
			_send_response({"error": "Unknown scene snapshot: %s" % compact_compare_to, "available_snapshots": _tree_named_snapshots.keys()})
			return
		var depth: int = max_depth_raw if (params.has("max_depth") and max_depth_raw >= 0) else 8
		depth = clampi(depth, 0, 128)
		var matcher: Dictionary = _make_tree_matcher(type_raw, name_filter)
		var columns: Array = ["path", "type"]
		columns.append_array(props)
		var rows: Array = []
		var matches: int = 0
		var visited: int = 0
		var more: bool = false
		var size_bytes: int = 0
		var work: Array = [[root, 0]]
		var name_regex: RegEx = null
		if compact_name != "" and (compact_name.contains("*") or compact_name.contains("?")):
			name_regex = RegEx.create_from_string("(?i)^" + _glob_to_regex(compact_name) + "$")
		while not work.is_empty():
			if visited >= 50000:
				more = true
				break
			var cur_item: Array = work.pop_back()
			var node: Node = cur_item[0]
			var level: int = int(cur_item[1])
			visited += 1
			if level < depth:
				for i in range(node.get_child_count() - 1, -1, -1):
					work.append([node.get_child(i), level + 1])
			if matcher.get("active", false) and not _tree_node_matches(node, matcher):
				continue
			if compact_name != "":
				if name_regex != null:
					if name_regex.search(str(node.name)) == null:
						continue
				elif not str(node.name).matchn(compact_name):
					continue
			if compact_type != "" and not node.is_class(compact_type):
				continue
			if compact_group != "" and not node.is_in_group(compact_group):
				continue
			var node_path_str: String = str(node.get_path())
			if compact_path != "" and not node_path_str.matchn(compact_path):
				continue
			matches += 1
			if matches <= compact_offset:
				continue
			if rows.size() >= compact_limit:
				more = true
				break
			var row: Array = [node_path_str, node.get_class()]
			for prop in props:
				row.append(_tree_small_value(node, str(prop)))
			var weight: int = JSON.stringify(row).length()
			if size_bytes + weight > 36000 and not rows.is_empty():
				more = true
				matches -= 1
				break
			rows.append(row)
			size_bytes += weight
		var result: Dictionary = {
			"success": true, "root_path": str(root.get_path()), "columns": columns, "rows": rows,
			"count": rows.size(), "visited": visited, "truncated": more, "max_depth": depth,
		}
		if compact_offset > 0:
			result["offset"] = compact_offset
		if more:
			result["next_offset"] = compact_offset + rows.size()
			if visited >= 50000:
				result["note"] = "Visit cap reached. Select a smaller subtree."
		# snapshot/diff（在 rows 被替换/删除前处理）
		if compact_snapshot != "" or compact_compare_to != "":
			if more or compact_offset != 0:
				_send_response({"success": false, "error": "Incomplete tree page. Narrow the subtree or raise limit before snapshot/diff."})
				return
			var snap_key: String = JSON.stringify([root_path, depth, compact_name, compact_type, compact_group, compact_path, type_raw, name_filter, columns])
			if compact_compare_to != "":
				var saved_snap: Dictionary = _tree_named_snapshots.get(compact_compare_to, {})
				if str(saved_snap.get("key", "")) != snap_key:
					_send_response({"success": false, "error": "Use the same project, filters, root, depth and properties as the saved snapshot."})
					return
				result["diff"] = _tree_diff_rows(saved_snap.get("rows", []), rows, columns, compact_diff_limit)
				result.erase("rows")
			if compact_snapshot != "":
				_tree_named_snapshots.erase(compact_snapshot)
				_tree_named_snapshots[compact_snapshot] = {"key": snap_key, "rows": rows.duplicate(true)}
				if _tree_named_snapshots.size() > 8:
					var oldest: Variant = _tree_named_snapshots.keys()[0]
					_tree_named_snapshots.erase(oldest)
				result["snapshot"] = compact_snapshot
		if compact_format == "objects" and result.has("rows"):
			var nodes_out: Array = []
			for row2 in (result["rows"] as Array):
				var obj: Dictionary = {}
				for ci in columns.size():
					obj[str(columns[ci])] = row2[ci] if ci < (row2 as Array).size() else null
				nodes_out.append(obj)
			result["nodes"] = nodes_out
			result.erase("rows")
		elif compact_format == "summary":
			var by_type: Dictionary = {}
			var by_type_names: Array = []
			for row3 in (result["rows"] as Array):
				var tname: String = str(row3[1])
				if not by_type.has(tname):
					by_type_names.append(tname)
				by_type[tname] = int(by_type.get(tname, 0)) + 1
			by_type_names.sort()
			var sorted_counts: Dictionary = {}
			for tn in by_type_names:
				sorted_counts[tn] = by_type[tn]
			result["summary"] = {"total": (result["rows"] as Array).size(), "by_type": sorted_counts}
			result.erase("rows")
		_send_response(result)
		return
	var matcher: Dictionary = _make_tree_matcher(type_raw, name_filter)
	if changes_only:
		var current: Dictionary = {}
		_collect_flat_tree(root, str(root.get_path()), 0, max_depth, matcher, current)
		var baseline: bool = not _tree_snapshots.has(root_path)
		var previous: Dictionary = _tree_snapshots.get(root_path, {})
		var added: Array = []
		var removed: Array = []
		var type_changed: Array = []
		if baseline:
			for path_key in current.keys():
				added.append({"path": path_key, "type": current[path_key]})
		else:
			for path_key in current.keys():
				if not previous.has(path_key):
					added.append({"path": path_key, "type": current[path_key]})
				elif previous[path_key] != current[path_key]:
					type_changed.append({"path": path_key, "from": previous[path_key], "to": current[path_key]})
			for path_key in previous.keys():
				if not current.has(path_key):
					removed.append({"path": path_key, "type": previous[path_key]})
		_tree_snapshots[root_path] = current
		var changes: Dictionary = {
			"changed": added.size() > 0 or removed.size() > 0 or type_changed.size() > 0,
			"added": added,
			"removed": removed,
			"type_changed": type_changed,
			"added_count": added.size(),
			"removed_count": removed.size(),
			"type_changed_count": type_changed.size(),
		}
		_send_response({
			"success": true,
			"root_path": root_path,
			"total_nodes": current.size(),
			"baseline": baseline,
			"changes": changes,
			"note": "changes_only diffs against the previous get_scene_tree call for this root_path. This call %s." % ("established the baseline (baseline:true; every node is listed as added)" if baseline else "returns only added / removed / type_changed nodes since the previous call"),
		})
		return
	if summary:
		_send_response({"success": true, "root_path": root_path, "summary": _summarize_tree(root, max_depth, matcher)})
		return
	var builder: Dictionary = {"returned": 0, "truncated": false}
	var total_nodes: int = _count_scope(root, 0, max_depth)
	var tree_node: Variant = _build_filtered_tree(root, 0, max_depth, matcher, builder, true)
	var payload: Dictionary = {
		"success": true,
		"root_path": root_path,
		"total_nodes": total_nodes,
		"returned_nodes": builder["returned"],
		"truncated": builder["truncated"],
		"tree": tree_node,
	}
	if matcher["active"]:
		payload["filtered"] = true
		payload["note"] = "Filtered view: ancestors of matching nodes are kept; branches without a match are pruned. Nodes cut by max_depth carry children_truncated."
	_send_response(payload)


func _make_tree_matcher(type_raw: Variant, name_filter: String) -> Dictionary:
	var types: Array = []
	if type_raw is Array:
		for item in type_raw:
			var t: String = str(item).strip_edges()
			if t != "" and not types.has(t):
				types.append(t)
	elif type_raw != null:
		for part in str(type_raw).split(","):
			var t2: String = part.strip_edges()
			if t2 != "" and not types.has(t2):
				types.append(t2)
	var pattern: String = name_filter.strip_edges()
	var regex: RegEx = null
	var substring: String = ""
	if pattern != "":
		if pattern.contains("*") or pattern.contains("?"):
			regex = RegEx.create_from_string("(?i)^" + _glob_to_regex(pattern) + "$")
			if regex == null:
				substring = pattern.to_lower()
		else:
			substring = pattern.to_lower()
	return {"types": types, "regex": regex, "substring": substring, "name": pattern, "active": types.size() > 0 or pattern != ""}


func _glob_to_regex(pattern: String) -> String:
	var out: String = ""
	for i in pattern.length():
		var ch: String = pattern[i]
		if ch == "*":
			out += ".*"
		elif ch == "?":
			out += "."
		elif "\\^$.|+()[]{}".contains(ch):
			out += "\\" + ch
		else:
			out += ch
	return out


func _tree_node_matches(node: Node, matcher: Dictionary) -> bool:
	if not matcher["active"]:
		return true
	var types: Array = matcher["types"]
	if not types.is_empty():
		var ok: bool = false
		for t in types:
			if node.is_class(str(t)):
				ok = true
				break
		if not ok:
			return false
	if str(matcher["name"]) != "":
		var nm: String = str(node.name)
		var regex: RegEx = matcher["regex"]
		if regex != null:
			if regex.search(nm) == null:
				return false
		elif not nm.to_lower().contains(str(matcher["substring"])):
			return false
	return true


func _subtree_has_match(node: Node, depth: int, max_depth: int, matcher: Dictionary) -> bool:
	if _tree_node_matches(node, matcher):
		return true
	if max_depth >= 0 and depth >= max_depth:
		return false
	for child in node.get_children():
		if _subtree_has_match(child, depth + 1, max_depth, matcher):
			return true
	return false


func _count_scope(node: Node, depth: int, max_depth: int) -> int:
	var total: int = 1
	if max_depth >= 0 and depth >= max_depth:
		return total
	for child in node.get_children():
		total += _count_scope(child, depth + 1, max_depth)
	return total


func _collect_flat_tree(node: Node, path: String, depth: int, max_depth: int, matcher: Dictionary, out: Dictionary) -> void:
	if _tree_node_matches(node, matcher):
		out[path] = node.get_class()
	if max_depth >= 0 and depth >= max_depth:
		return
	for child in node.get_children():
		_collect_flat_tree(child, path + "/" + str(child.name), depth + 1, max_depth, matcher, out)


func _summarize_tree(root: Node, max_depth: int, matcher: Dictionary) -> Dictionary:
	var out: Dictionary = {
		"root": str(root.get_path()),
		"root_type": root.get_class(),
		"total_nodes": 0,
		"matched_nodes": 0,
		"max_depth_reached": 0,
		"by_type": {},
	}
	_summarize_walk(root, 0, max_depth, matcher, out)
	var by_type_sorted: Dictionary = {}
	var type_names: Array = out["by_type"].keys()
	type_names.sort()
	for t in type_names:
		by_type_sorted[t] = out["by_type"][t]
	out["by_type"] = by_type_sorted
	if matcher["active"]:
		out["filters"] = {"type_filter": matcher["types"], "name_filter": matcher["name"]}
	return out


func _summarize_walk(node: Node, depth: int, max_depth: int, matcher: Dictionary, out: Dictionary) -> void:
	out["total_nodes"] = int(out["total_nodes"]) + 1
	if depth > int(out["max_depth_reached"]):
		out["max_depth_reached"] = depth
	if _tree_node_matches(node, matcher):
		out["matched_nodes"] = int(out["matched_nodes"]) + 1
		var by_type: Dictionary = out["by_type"]
		var t: String = node.get_class()
		by_type[t] = int(by_type.get(t, 0)) + 1
	if max_depth >= 0 and depth >= max_depth:
		return
	for child in node.get_children():
		_summarize_walk(child, depth + 1, max_depth, matcher, out)


func _build_filtered_tree(node: Node, depth: int, max_depth: int, matcher: Dictionary, builder: Dictionary, is_root: bool) -> Variant:
	var include_children: bool = max_depth < 0 or depth < max_depth
	var children_nodes: Array = []
	if include_children:
		for child in node.get_children():
			children_nodes.append(child)
	elif node.get_child_count() > 0:
		builder["truncated"] = true
	var kept: Array = []
	var pruned: int = 0
	if matcher["active"] and include_children:
		for child in children_nodes:
			if _tree_node_matches(child, matcher) or _subtree_has_match(child, depth + 1, max_depth, matcher):
				kept.append(child)
			else:
				pruned += 1
	else:
		kept = children_nodes
	if not is_root and matcher["active"] and not _tree_node_matches(node, matcher) and kept.is_empty():
		return null
	builder["returned"] = int(builder["returned"]) + 1
	var info: Dictionary = {"name": node.name, "type": node.get_class()}
	var children_arr: Array = []
	for child in kept:
		var sub: Variant = _build_filtered_tree(child, depth + 1, max_depth, matcher, builder, false)
		if sub != null:
			children_arr.append(sub)
	if children_arr.size() > 0:
		info["children"] = children_arr
	if node.get_child_count() > 0:
		if not include_children:
			info["children_truncated"] = node.get_child_count()
		elif matcher["active"] and pruned > 0:
			info["children_omitted"] = pruned
	return info


func _tree_small_value(node: Node, prop: String) -> Variant:
	if not (prop in node):
		return null
	var value: Variant = node.get(prop)
	if value is Object:
		if value is Node:
			var n: Node = value
			if is_instance_valid(n) and n.is_inside_tree():
				return str(n.get_path())
			return n.get_class() if is_instance_valid(n) else null
		if value is Resource:
			var r: Resource = value
			return r.resource_path if r.resource_path != "" else r.get_class()
		return value.get_class()
	if value is String or value is StringName:
		return str(value).left(180)
	if value is Dictionary or value is Array or typeof(value) >= TYPE_PACKED_BYTE_ARRAY:
		return "<%s %d>" % [type_string(typeof(value)), value.size()]
	return _variant_to_json(value)


func _tree_diff_rows(before_rows: Array, current_rows: Array, columns: Array, limit: int) -> Dictionary:
	var old_map: Dictionary = {}
	for row in before_rows:
		old_map[str(row[0])] = row
	var added: Array = []
	var removed: Array = []
	var changed: Array = []
	for row in current_rows:
		var p: String = str(row[0])
		if not old_map.has(p):
			added.append(row)
			continue
		var prev: Array = old_map[p]
		old_map.erase(p)
		var ch: Dictionary = {}
		for ci in range(1, columns.size()):
			var a: Variant = prev[ci] if ci < prev.size() else null
			var b: Variant = row[ci] if ci < row.size() else null
			if JSON.stringify(a) != JSON.stringify(b):
				ch[str(columns[ci])] = [a, b]
		if not ch.is_empty():
			changed.append({"path": p, "changes": ch})
	for p2 in old_map.keys():
		removed.append(str(p2))
	var total: int = added.size() + removed.size() + changed.size()
	return {
		"counts": {"added": added.size(), "removed": removed.size(), "changed": changed.size()},
		"added": added.slice(0, limit),
		"removed": removed.slice(0, limit),
		"changed": changed.slice(0, limit),
		"truncated": total > 0 and (added.size() > limit or removed.size() > limit or changed.size() > limit),
	}


# --- Key String to Keycode ---
func _init_key_map() -> void:
	_key_map = {
		"A": KEY_A, "B": KEY_B, "C": KEY_C, "D": KEY_D,
		"E": KEY_E, "F": KEY_F, "G": KEY_G, "H": KEY_H,
		"I": KEY_I, "J": KEY_J, "K": KEY_K, "L": KEY_L,
		"M": KEY_M, "N": KEY_N, "O": KEY_O, "P": KEY_P,
		"Q": KEY_Q, "R": KEY_R, "S": KEY_S, "T": KEY_T,
		"U": KEY_U, "V": KEY_V, "W": KEY_W, "X": KEY_X,
		"Y": KEY_Y, "Z": KEY_Z,
		"0": KEY_0, "1": KEY_1, "2": KEY_2, "3": KEY_3,
		"4": KEY_4, "5": KEY_5, "6": KEY_6, "7": KEY_7,
		"8": KEY_8, "9": KEY_9,
		"SPACE": KEY_SPACE, "ENTER": KEY_ENTER, "RETURN": KEY_ENTER,
		"ESCAPE": KEY_ESCAPE, "ESC": KEY_ESCAPE,
		"TAB": KEY_TAB, "BACKSPACE": KEY_BACKSPACE,
		"DELETE": KEY_DELETE, "INSERT": KEY_INSERT,
		"HOME": KEY_HOME, "END": KEY_END,
		"PAGEUP": KEY_PAGEUP, "PAGE_UP": KEY_PAGEUP,
		"PAGEDOWN": KEY_PAGEDOWN, "PAGE_DOWN": KEY_PAGEDOWN,
		"UP": KEY_UP, "DOWN": KEY_DOWN, "LEFT": KEY_LEFT, "RIGHT": KEY_RIGHT,
		"SHIFT": KEY_SHIFT, "CTRL": KEY_CTRL, "CONTROL": KEY_CTRL,
		"ALT": KEY_ALT, "CAPSLOCK": KEY_CAPSLOCK, "CAPS_LOCK": KEY_CAPSLOCK,
		"F1": KEY_F1, "F2": KEY_F2, "F3": KEY_F3, "F4": KEY_F4,
		"F5": KEY_F5, "F6": KEY_F6, "F7": KEY_F7, "F8": KEY_F8,
		"F9": KEY_F9, "F10": KEY_F10, "F11": KEY_F11, "F12": KEY_F12,
	}

func _string_to_keycode(key_str: String) -> int:
	var upper: String = key_str.to_upper()
	if _key_map.has(upper):
		return _key_map[upper]
	if key_str.length() == 1:
		return key_str.unicode_at(0)
	return KEY_NONE


# --- Eval: Execute arbitrary GDScript at runtime ---
## @note Code is wrapped in `func _run():` — write `return <expr>` to get a value; a bare expression only yields null. Dictionary keys must be quoted: return {"need": 1}, not {need: 1}. Do not use `:=` on a Variant (dict.get(), array[i]): write `var x: Variant = ...` or plain `=`. Variables declared inside if/for/while are block-scoped. Space-only indentation is normalized to tabs automatically; genuinely mixed space+tab indentation is rejected. `$Path` and `self` refer to the detached eval Node, not your scene: use get_tree().root.get_node("/root/..."). Runtime errors do not raise into eval; their backtrace appears in godot_get_debug_output (the plugin also attaches runtime_error when it captures it). Do not queue_free() a node while its _input/_process callback is still running — use call_deferred("queue_free") or free it afterward.
func _cmd_eval(params: Dictionary) -> void:
	if _local_debugger:
		_send_response({"error": EVAL_DEBUGGER_REFUSAL, "diagnosis": "debugger-trap", "next": "run the code with godot_run_headless --script, or restart the instance without debug:true"})
		return
	var code: String = str(params.get("code", ""))
	if code.is_empty():
		_send_response({"error": "No code provided"})
		return

	# 包装壳固定用 tab 缩进；用户片段由 _indent_code 归一化缩进后接在 func _run(): 下。
	var script_source: String = "extends Node\n\nfunc execute():\n\tvar __result = null\n\t__result = await _run()\n\treturn __result\n\nfunc _run():\n" + _indent_code(code) + "\n"
	var slot: Dictionary = _eval_slot_for(script_source)
	if slot.is_empty():
		_send_response({"error": "All eval slots in use. Wait a frame, or release stored script references."})
		return
	var err: int = int(slot.get("error", 1))
	if not bool(slot.get("compiled", false)):
		# 只回一个错误码等于没说：ERR_PARSE_ERROR (43) 不指位置。Godot 也没有
		# 暴露 parse 消息的 API（get_error_line 在 4.x 上不存在），所以把包装后的
		# 源码、用户代码起始行和最常见的坑按序给出；插件还会把引擎原话附上。
		var start_line: int = _eval_user_start_line(script_source)
		var causes: PackedStringArray = PackedStringArray()
		if _mixed_indent(code):
			causes.append("mixed indentation: your snippet mixes tabs and spaces in code indentation — use one style (spaces-only is normalized automatically)")
		else:
			causes.append("indentation/line break: continuation lines of a multi-line string or bracket must keep their original indentation")
		causes.append("dictionary keys must be quoted: write {\"need\": value}, not {need: value} (unquoted keys are parsed as identifiers)")
		causes.append("do not use := when the right side is a Variant (dict.get(), array[i], a bare name from get_node()); write `var x: Variant = ...` or plain `var x = ...`")
		causes.append("variables declared inside if / for / while are block-scoped and invisible after the block; declare them before the block")
		causes.append("eval runs in a detached Node: `$Path` / `self` / scene node names are NOT in scope — use get_tree().root.get_node(\"/root/X\") or get_tree().current_scene")
		causes.append("unbalanced brackets or quotes in the snippet")
		var hint: String = "Check these in order: "
		for i in causes.size():
			if i > 0:
				hint += "; "
			hint += "(%d) %s" % [i + 1, causes[i]]
		hint += ". Your code starts at line %d of source_code." % start_line
		_send_response({
			"error": "Failed to compile GDScript (error %d)" % err,
			"error_code": err,
			"user_code_start_line": start_line,
			"source_code": script_source,
			"hint": hint,
		})
		return

	var temp_node: Node = Node.new()
	temp_node.set_script(slot["script"])
	# Allow eval to work even when game is paused
	temp_node.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(temp_node)

	var result: Variant = null
	if temp_node.has_method("execute"):
		result = await temp_node.execute()

	if is_instance_valid(temp_node):
		temp_node.queue_free()
	var payload: Dictionary = {"success": true, "result": _variant_to_json(result)}
	if result == null:
		# 静默的 null 最误导：分不清「本来就算出 null」和「运行时报错被吞了」。
		payload["note"] = "eval returned null. Either your code evaluated to null on purpose, or it hit a runtime error (null node path, missing property): GDScript errors do not propagate into eval, so the real backtrace is only in godot_get_debug_output. eval also runs in a detached Node — `$Path` and `self` do not refer to your scene; use get_tree().root.get_node(\"...\")."
	_send_response(payload)


## 用户片段在包装后源码里的起始行（1-based），用于对照 source_code。
func _eval_user_start_line(source: String) -> int:
	var lines: PackedStringArray = source.split("\n")
	for i in lines.size():
		if lines[i].begins_with("func _run():"):
			return i + 2
	return 0


## 编译槽复用：GDScript.new() + reload() 每次新建会在部分引擎构建上累计脚本
## 引用；这里复用编译槽，每次执行仍新建独立 Node（不复用执行态）。最多 96 槽。
func _eval_slot_references(slot: Dictionary) -> int:
	var script: GDScript = slot["script"]
	return script.get_reference_count()


func _eval_compile_slot(slot: Dictionary, source: String) -> void:
	var script: GDScript = slot["script"]
	script.source_code = source
	slot["source"] = source
	slot["error"] = script.reload()
	slot["compiled"] = int(slot["error"]) == OK


func _eval_slot_for(source: String) -> Dictionary:
	var idle: Dictionary = {}
	for slot in _eval_pool:
		if str(slot.get("source", "")) == source and bool(slot.get("compiled", false)):
			return slot
		if idle.is_empty() and _eval_slot_references(slot) <= int(slot.get("baseline", 0)):
			idle = slot
	if idle.is_empty():
		if _eval_pool.size() >= EVAL_MAX_SLOTS:
			return {}
		idle = {"script": GDScript.new(), "baseline": 0, "compiled": false, "source": "", "error": OK}
		_eval_pool.append(idle)
	_eval_compile_slot(idle, source)
	idle["baseline"] = _eval_slot_references(idle)
	return idle


## 跟踪跨行字符串引号状态：续行里绝不能插入包装缩进（否则会改写字符串字面量）。
func _eval_scan_quote(line: String, quote: String) -> String:
	var i: int = 0
	while i < line.length():
		var c: String = line[i]
		if quote != "":
			if c == "\\":
				i += 2
				continue
			if c == quote[0] and line.substr(i, quote.length()) == quote:
				i += quote.length()
				quote = ""
				continue
		elif c == "#":
			break
		elif c == "'" or c == "\"":
			var triple: String = c.repeat(3)
			quote = triple if line.substr(i, 3) == triple else c
			i += quote.length()
			continue
		i += 1
	return quote


## 缩进归一化：把真实代码行的缩进映射到有序层级并统一成 tab；纯空格缩进可用，
## 真正混用空格和 tab 会标记 mixed（编译仍失败，并在 hint 里指出来）。
func _eval_normalize_indent(code: String) -> Dictionary:
	var lines: Array = code.replace("\r\n", "\n").replace("\r", "\n").split("\n")
	var indent_lines: Dictionary = {}
	var widths: Dictionary = {0: 0}
	var quote: String = ""
	var spaces: bool = false
	var tabs: bool = false
	for i in lines.size():
		var line: String = lines[i]
		if quote == "":
			var n: int = 0
			while n < line.length() and (line[n] == " " or line[n] == "\t"):
				n += 1
			if n < line.length() and line[n] != "#":
				indent_lines[i] = n
				widths[n] = 0
				var indent: String = line.left(n)
				spaces = spaces or " " in indent
				tabs = tabs or "\t" in indent
		quote = _eval_scan_quote(line, quote)
	var order: Array = widths.keys()
	order.sort()
	for level in order.size():
		widths[order[level]] = level
	for i in indent_lines:
		var n2: int = int(indent_lines[i])
		if spaces and not tabs:
			lines[i] = "\t".repeat(1 + int(widths[n2])) + str(lines[i]).substr(n2)
		else:
			lines[i] = "\t" + str(lines[i])
	return {"source": "\n".join(PackedStringArray(lines)) + "\n", "mixed": spaces and tabs}


## 用户片段是否真正混用空格与 tab 缩进（纯空格现在会被归一化，不再算混用）。
func _mixed_indent(code: String) -> bool:
	return bool(_eval_normalize_indent(code).get("mixed", false))


func _indent_code(code: String) -> String:
	return str(_eval_normalize_indent(code).get("source", ""))


# --- Property helpers ---
## 编辑器可见 / 脚本变量的属性名。属性不存在时用它给出可执行的候选，而不是
## 把 node.get() 的 null 当成「读到了空值」——两者无法从返回值上区分。
func _visible_property_names(node: Node) -> Array:
	var names: Array = []
	for prop in node.get_property_list():
		var usage: int = int(prop.get("usage", 0))
		if (usage & PROPERTY_USAGE_EDITOR) == 0 and (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
		var prop_name: String = str(prop.get("name", ""))
		if not prop_name.is_empty() and not names.has(prop_name):
			names.append(prop_name)
	return names


func _type_name_of(value: Variant) -> String:
	match typeof(value):
		TYPE_NIL: return "null"
		TYPE_BOOL: return "bool"
		TYPE_INT: return "int"
		TYPE_FLOAT: return "float"
		TYPE_STRING: return "string"
		TYPE_STRING_NAME: return "string_name"
		TYPE_VECTOR2: return "vector2"
		TYPE_VECTOR2I: return "vector2i"
		TYPE_VECTOR3: return "vector3"
		TYPE_VECTOR3I: return "vector3i"
		TYPE_COLOR: return "color"
		TYPE_ARRAY: return "array"
		TYPE_DICTIONARY: return "dictionary"
		TYPE_OBJECT: return "object"
		TYPE_PACKED_STRING_ARRAY: return "packed_string_array"
		_: return "variant"


## 写入前能否安全接受这个值：当前值为 null 时无从判断，放行；int/float 互转
## 安全；其余必须同类型。不匹配时 node.set() 会静默忽略或写入错值。
func _type_accepts(current: Variant, next: Variant) -> bool:
	var a: int = typeof(current)
	var b: int = typeof(next)
	if a == TYPE_NIL or a == b:
		return true
	if (a == TYPE_INT and b == TYPE_FLOAT) or (a == TYPE_FLOAT and b == TYPE_INT):
		return true
	return false


# --- Get Property ---
func _cmd_get_property(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var property: String = params.get("property", "")
	if node_path.is_empty() or property.is_empty():
		_send_response({"error": "node_path and property are required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	var names: Array = _visible_property_names(node)
	if not names.has(property):
		var shown: Array = names.slice(0, 24)
		var hint: String = "Property not found on %s." % node_path
		if shown.size() > 0:
			hint += " Available: %s." % ", ".join(PackedStringArray(shown))
			if names.size() > shown.size():
				hint += " (%d more; use get_node_info to widen.)" % (names.size() - shown.size())
		_send_response({
			"error": "Property not found: %s on %s" % [property, node_path],
			"hint": hint,
			"available_properties": shown,
		})
		return

	var value: Variant = node.get(property)
	_send_response({"success": true, "value": _variant_to_json(value), "property": property, "node_path": node_path})


# --- Set Property ---
func _cmd_set_property(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var property: String = params.get("property", "")
	if node_path.is_empty() or property.is_empty():
		_send_response({"error": "node_path and property are required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	var names: Array = _visible_property_names(node)
	if not names.has(property):
		var shown: Array = names.slice(0, 24)
		var hint: String = "Property not found on %s." % node_path
		if shown.size() > 0:
			hint += " Available: %s." % ", ".join(PackedStringArray(shown))
		_send_response({
			"error": "Property not found: %s on %s" % [property, node_path],
			"hint": hint,
			"available_properties": shown,
		})
		return

	var raw_value: Variant = params.get("value", null)
	var type_hint: String = params.get("type_hint", "")
	var current: Variant = node.get(property)
	# 大整数写入不接受会被 String.to_int 截断的越界/非规范字面量。
	if raw_value is String and (type_hint.to_lower() == "int" or (type_hint.is_empty() and current is int)):
		var literal: String = raw_value
		if literal.length() >= 19 and literal.is_valid_int() and not _wire_integer_literal(literal):
			_send_response({"error": "Expected a canonical signed 64-bit decimal integer", "property": property, "node_path": node_path})
			return
	var value: Variant
	if type_hint.is_empty():
		value = _json_to_variant_for_property(node, property, raw_value)
	else:
		value = _json_to_variant(raw_value, type_hint)
	if not _type_accepts(current, value):
		_send_response({
			"error": "Type mismatch for %s.%s: property is %s, value is %s" % [node_path, property, _type_name_of(current), _type_name_of(value)],
			"expected": _type_name_of(current),
			"actual": _type_name_of(value),
			"hint": "Pass the value in the property's own type, or set type_hint explicitly (int, float, string, bool, vector2, color, ...).",
			"available_type_hints": ["int", "float", "string", "bool", "vector2", "vector2i", "vector3", "vector3i", "color", "quaternion", "rect2", "aabb", "basis", "transform3d", "transform2d"],
		})
		return
	node.set(property, value)
	_send_response({"success": true, "node_path": node_path, "property": property, "value": _variant_to_json(node.get(property))})


# --- Call Method ---
func _cmd_call_method(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var method_name: String = params.get("method", "")
	if node_path.is_empty() or method_name.is_empty():
		_send_response({"error": "node_path and method are required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	if not node.has_method(method_name):
		_send_response({"error": "Method not found: %s on node %s" % [method_name, node_path]})
		return

	var args: Array = params.get("args", [])
	var result: Variant = node.callv(method_name, args)
	_send_response({"success": true, "result": _variant_to_json(result)})


# --- Get Node Info ---
func _cmd_get_node_info(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	if node_path.is_empty():
		_send_response({"error": "node_path is required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	var properties: Array = []
	for prop in node.get_property_list():
		var prop_dict: Dictionary = prop
		if prop_dict.get("usage", 0) & PROPERTY_USAGE_EDITOR:
			properties.append({
				"name": prop_dict.get("name", ""),
				"type": prop_dict.get("type", 0),
				"value": _variant_to_json(node.get(prop_dict.get("name", "")))
			})

	var signals: Array = []
	for sig in node.get_signal_list():
		var sig_dict: Dictionary = sig
		signals.append(sig_dict.get("name", ""))

	var methods: Array = []
	for m in node.get_method_list():
		var m_dict: Dictionary = m
		if not str(m_dict.get("name", "")).begins_with("_"):
			methods.append(m_dict.get("name", ""))

	var children: Array = []
	for child in node.get_children():
		children.append({
			"name": child.name,
			"type": child.get_class(),
			"path": str(child.get_path())
		})

	_send_response({
		"success": true,
		"class": node.get_class(),
		"name": node.name,
		"path": str(node.get_path()),
		"properties": properties,
		"signals": signals,
		"methods": methods,
		"children": children
	})


# --- Instantiate Scene ---
func _cmd_instantiate_scene(params: Dictionary) -> void:
	var scene_path: String = params.get("scene_path", "")
	var parent_path: String = params.get("parent_path", "/root")
	if scene_path.is_empty():
		_send_response({"error": "scene_path is required"})
		return

	var packed: PackedScene = load(scene_path) as PackedScene
	if packed == null:
		_send_response({"error": "Failed to load scene: %s" % scene_path})
		return

	var parent: Node = get_tree().root.get_node_or_null(parent_path)
	if parent == null:
		_send_response({"error": "Parent node not found: %s" % parent_path})
		return

	var instance: Node = packed.instantiate()
	parent.add_child(instance)
	_send_response({"success": true, "instance_name": instance.name, "instance_path": str(instance.get_path())})


# --- Remove Node ---
func _cmd_remove_node(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	if node_path.is_empty():
		_send_response({"error": "node_path is required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	var node_name: String = node.name
	node.queue_free()
	_send_response({"success": true, "removed": node_name})


# --- Change Scene ---
func _cmd_change_scene(params: Dictionary) -> void:
	var scene_path: String = params.get("scene_path", "")
	if scene_path.is_empty():
		_send_response({"error": "scene_path is required"})
		return

	var err: int = get_tree().change_scene_to_file(scene_path)
	if err != OK:
		_send_response({"error": "Failed to change scene. Error code: %d" % err})
		return

	_send_response({"success": true, "scene": scene_path})


# --- Pause ---
func _cmd_pause(params: Dictionary) -> void:
	var paused: bool = params.get("paused", true)
	get_tree().paused = paused
	_send_response({"success": true, "paused": paused})


# --- Get Performance ---
func _cmd_get_performance(_params: Dictionary) -> void:
	var raw_fps: float = Performance.get_monitor(Performance.TIME_FPS)
	var process_time: float = Performance.get_monitor(Performance.TIME_PROCESS)
	var physics_time: float = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)
	var process_frames: int = Engine.get_process_frames()
	var elapsed_ms: int = Time.get_ticks_msec()
	# 启动头几帧引擎的 FPS 监视器还没预热，常给出 1 这种失真读数。预热窗口内
	# 改用 1/frame_time；若监视器仍报个位数而帧时间正常，也按可疑处理。连帧
	# 时间都没出来时返回 null，不把 1 当成真实帧率让人误判。注意用
	# get_process_frames() 而不是 get_frames_drawn()：--headless 不渲染，
	# 后者可能永远停在 0。
	var provisional: bool = process_frames < 8 or elapsed_ms < 2000 or (elapsed_ms < 3000 and raw_fps < 10.0 and process_time > 0.000001)
	var fps_value: Variant = raw_fps
	var fps_source: String = "engine_monitor"
	if provisional:
		if process_time > 0.000001:
			fps_value = 1.0 / process_time
			fps_source = "1/frame_time"
		else:
			fps_value = null
			fps_source = "unavailable"
	var payload: Dictionary = {
		"success": true,
		"fps": fps_value,
		"fps_monitor": raw_fps,
		"fps_provisional": provisional,
		"fps_source": fps_source,
		"frame_time": process_time,
		"physics_frame_time": physics_time,
		"memory_static": Performance.get_monitor(Performance.MEMORY_STATIC),
		"memory_static_max": Performance.get_monitor(Performance.MEMORY_STATIC_MAX),
		"object_count": Performance.get_monitor(Performance.OBJECT_COUNT),
		"object_node_count": Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		"object_orphan_node_count": Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT),
		"render_total_objects": Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
		"render_total_draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	}
	if provisional:
		payload["fps_note"] = "Startup snapshot (process_frames < 8, first 2 s, or monitor still reading <10 fps): fps is provisional (fps_monitor is the raw engine value); prefer frame_time or a later reading."
	_send_response(payload)


# --- Get Instance Info (identity / ownership) ---
func _cmd_get_instance_info() -> void:
	# Identity the running process so the godot-bridge plugin can tell its own
	# spawned instances (injected GODOT_BRIDGE_TOKEN, non-default port) from
	# user-started ones (editor-launched, empty token, default port). This is
	# what lets the plugin adopt an already-running instance instead of
	# spawning a duplicate that would fail to bind the port.
	_send_response({
		"success": true,
		"pid": OS.get_process_id(),
		"port": _port,
		"token": _token,
		"project_abs": ProjectSettings.globalize_path("res://").replace("\\", "/"),
		"engine": Engine.get_version_info().get("string", ""),
		"user_dir": OS.get_user_data_dir(),
		"paused": get_tree().paused,
		# 协议版本：插件据此判断应答的实例是不是旧版 autoload。
		# 旧实例会应答 get_performance 等老命令，但新行为（get_property 报错而不是
		# 返回 null、set_property 类型校验、screenshot save_path、未知参数键的
		# warnings、bake/http/websocket 的失败不再折叠成 success）在它上面完全
		# 静默失效——没有这个字段，插件就只能"接管成功"却一条新行为都不生效。
		# 加新命令或改现有命令的返回契约时同步 +1。
		# 6: batch 命令；click 的 node_path/world_position；key_press 的 route；
		#    warnings 附带 accepted_keys；spawn_node 校验属性名。
		# 7: screenshot 自动建目录 / 错误名 + resolved_path；get_performance 的
		#    provisional fps（fps_provisional/fps_source/fps_note）。
		# 8: quit 优雅退出 + 退出快照；screenshot 的 format/quality/region/resize/
		#    return_image/async；pause_game / step_frames / capture_sequence /
		#    record_video / capture_on_event(_poll)；run_sequence；profile；
		#    ui_regions；get_scene_tree 过滤/摘要/增量；get_instance_info 的 user_dir。
		"protocol": 9,
	})


# --- Wait N Frames ---
func _cmd_wait(params: Dictionary) -> void:
	var frames: int = int(params.get("frames", 1))
	var frame_type: String = str(params.get("frame_type", "render")).to_lower()
	var use_physics: bool = frame_type == "physics" or bool(params.get("physics", false))
	for i in frames:
		if use_physics:
			await get_tree().physics_frame
		else:
			await get_tree().process_frame
	_send_response({"success": true, "waited_frames": frames, "frame_type": "physics" if use_physics else "render"})


# --- Helper: Convert Godot Variant to JSON-safe value ---
func _variant_to_json(value: Variant) -> Variant:
	if value == null:
		return null
	if value is bool or value is int or value is float or value is String:
		return value
	if value is Vector2:
		return {"x": value.x, "y": value.y}
	if value is Vector3:
		return {"x": value.x, "y": value.y, "z": value.z}
	if value is Vector2i:
		return {"x": value.x, "y": value.y}
	if value is Vector3i:
		return {"x": value.x, "y": value.y, "z": value.z}
	if value is Color:
		return {"r": value.r, "g": value.g, "b": value.b, "a": value.a}
	if value is Quaternion:
		return {"x": value.x, "y": value.y, "z": value.z, "w": value.w}
	if value is Basis:
		return {
			"x": _variant_to_json(value.x),
			"y": _variant_to_json(value.y),
			"z": _variant_to_json(value.z)
		}
	if value is Transform3D:
		return {
			"basis": _variant_to_json(value.basis),
			"origin": _variant_to_json(value.origin)
		}
	if value is Transform2D:
		return {
			"x": _variant_to_json(value.x),
			"y": _variant_to_json(value.y),
			"origin": _variant_to_json(value.origin)
		}
	if value is Rect2:
		return {"position": _variant_to_json(value.position), "size": _variant_to_json(value.size)}
	if value is AABB:
		return {"position": _variant_to_json(value.position), "size": _variant_to_json(value.size)}
	if value is NodePath:
		return str(value)
	if value is StringName:
		return str(value)
	# Packed arrays - serialize as JSON arrays instead of str() fallback
	if value is PackedByteArray:
		var arr: Array = []
		for item in value:
			arr.append(item)
		return arr
	if value is PackedInt32Array or value is PackedInt64Array:
		var arr: Array = []
		for item in value:
			arr.append(item)
		return arr
	if value is PackedFloat32Array or value is PackedFloat64Array:
		var arr: Array = []
		for item in value:
			arr.append(item)
		return arr
	if value is PackedStringArray:
		var arr: Array = []
		for item in value:
			arr.append(item)
		return arr
	if value is PackedVector2Array:
		var arr: Array = []
		for item in value:
			arr.append({"x": item.x, "y": item.y})
		return arr
	if value is PackedVector3Array:
		var arr: Array = []
		for item in value:
			arr.append({"x": item.x, "y": item.y, "z": item.z})
		return arr
	if value is PackedColorArray:
		var arr: Array = []
		for item in value:
			arr.append({"r": item.r, "g": item.g, "b": item.b, "a": item.a})
		return arr
	if value is Array:
		var arr: Array = []
		for item in value:
			arr.append(_variant_to_json(item))
		return arr
	if value is Dictionary:
		var dict: Dictionary = {}
		for key in value:
			dict[str(key)] = _variant_to_json(value[key])
		return dict
	if value is Object:
		if not is_instance_valid(value):
			return null
		if value is Node:
			var node_ref: Node = value
			return {"_type": "Node", "class": node_ref.get_class(), "name": node_ref.name, "id": node_ref.get_instance_id(), "path": str(node_ref.get_path()) if node_ref.is_inside_tree() else ""}
		if value is Resource:
			var res_ref: Resource = value
			return {"_type": "Resource", "class": res_ref.get_class(), "id": res_ref.get_instance_id(), "path": res_ref.resource_path}
		return {"_type": "Object", "class": value.get_class(), "id": value.get_instance_id()}
	# Fallback: convert to string
	return str(value)


# --- Helper: Convert JSON value back to Godot Variant ---
func _json_to_variant(value: Variant, type_hint: String = "") -> Variant:
	if value == null:
		return null
	if value is String and type_hint != "" and type_hint != "String":
		var trimmed: String = (value as String).strip_edges()
		if trimmed.begins_with("{") or trimmed.begins_with("["):
			var parser: JSON = JSON.new()
			if parser.parse(trimmed) == OK:
				value = parser.data
	# type_hint 大小写不敏感（提示里写的是 vector2/color，历史调用里也有 Vector2）。
	# 标量提示（int/float/string/bool）也在这里真正转换，而不是原样透传后
	# 在类型校验处报一句猜谜式的 mismatch。
	if type_hint != "" and not value is Dictionary and not value is Array:
		match type_hint.to_lower():
			"int":
				return int(value)
			"float":
				return float(value)
			"string", "str":
				return str(value)
			"bool", "boolean":
				if value is String:
					return (value as String).to_lower() == "true"
				return bool(value)
	var canonical: String = type_hint
	match type_hint.to_lower():
		"vector2": canonical = "Vector2"
		"vector2i": canonical = "Vector2i"
		"vector3": canonical = "Vector3"
		"vector3i": canonical = "Vector3i"
		"color": canonical = "Color"
		"quaternion": canonical = "Quaternion"
		"rect2": canonical = "Rect2"
		"aabb": canonical = "AABB"
		"basis": canonical = "Basis"
		"transform3d": canonical = "Transform3D"
		"transform2d": canonical = "Transform2D"
	if value is Dictionary:
		var dict: Dictionary = value
		# Explicit type hints take priority
		match canonical:
			"Vector2":
				return Vector2(float(dict.get("x", 0)), float(dict.get("y", 0)))
			"Vector2i":
				return Vector2i(int(dict.get("x", 0)), int(dict.get("y", 0)))
			"Vector3":
				return Vector3(float(dict.get("x", 0)), float(dict.get("y", 0)), float(dict.get("z", 0)))
			"Vector3i":
				return Vector3i(int(dict.get("x", 0)), int(dict.get("y", 0)), int(dict.get("z", 0)))
			"Color":
				return Color(float(dict.get("r", 0)), float(dict.get("g", 0)), float(dict.get("b", 0)), float(dict.get("a", 1)))
			"Quaternion":
				return Quaternion(float(dict.get("x", 0)), float(dict.get("y", 0)), float(dict.get("z", 0)), float(dict.get("w", 1)))
			"Rect2":
				var pos: Dictionary = dict.get("position", {"x": 0, "y": 0})
				var sz: Dictionary = dict.get("size", {"x": 0, "y": 0})
				return Rect2(float(pos.get("x", 0)), float(pos.get("y", 0)), float(sz.get("x", 0)), float(sz.get("y", 0)))
			"AABB":
				var aabb_pos: Dictionary = dict.get("position", {"x": 0, "y": 0, "z": 0})
				var aabb_sz: Dictionary = dict.get("size", {"x": 0, "y": 0, "z": 0})
				return AABB(
					Vector3(float(aabb_pos.get("x", 0)), float(aabb_pos.get("y", 0)), float(aabb_pos.get("z", 0))),
					Vector3(float(aabb_sz.get("x", 0)), float(aabb_sz.get("y", 0)), float(aabb_sz.get("z", 0)))
				)
			"Basis":
				var bx: Dictionary = dict.get("x", {"x": 1, "y": 0, "z": 0})
				var by: Dictionary = dict.get("y", {"x": 0, "y": 1, "z": 0})
				var bz: Dictionary = dict.get("z", {"x": 0, "y": 0, "z": 1})
				return Basis(
					Vector3(float(bx.get("x", 0)), float(bx.get("y", 0)), float(bx.get("z", 0))),
					Vector3(float(by.get("x", 0)), float(by.get("y", 0)), float(by.get("z", 0))),
					Vector3(float(bz.get("x", 0)), float(bz.get("y", 0)), float(bz.get("z", 0)))
				)
			"Transform3D":
				var basis_dict: Dictionary = dict.get("basis", {})
				var origin_dict: Dictionary = dict.get("origin", {"x": 0, "y": 0, "z": 0})
				var basis: Basis = _json_to_variant(basis_dict, "Basis") if basis_dict.size() > 0 else Basis.IDENTITY
				var origin: Vector3 = Vector3(float(origin_dict.get("x", 0)), float(origin_dict.get("y", 0)), float(origin_dict.get("z", 0)))
				return Transform3D(basis, origin)
			"Transform2D":
				var tx: Dictionary = dict.get("x", {"x": 1, "y": 0})
				var ty: Dictionary = dict.get("y", {"x": 0, "y": 1})
				var t_origin: Dictionary = dict.get("origin", {"x": 0, "y": 0})
				return Transform2D(
					Vector2(float(tx.get("x", 0)), float(tx.get("y", 0))),
					Vector2(float(ty.get("x", 0)), float(ty.get("y", 0))),
					Vector2(float(t_origin.get("x", 0)), float(t_origin.get("y", 0)))
				)
		# Auto-detect from dict keys
		if dict.has("basis") and dict.has("origin"):
			return _json_to_variant(dict, "Transform3D")
		if dict.has("r") and dict.has("g") and dict.has("b"):
			return Color(float(dict.get("r", 0)), float(dict.get("g", 0)), float(dict.get("b", 0)), float(dict.get("a", 1)))
		if dict.has("x") and dict.has("y") and dict.has("z") and dict.has("w"):
			return Quaternion(float(dict.get("x", 0)), float(dict.get("y", 0)), float(dict.get("z", 0)), float(dict.get("w", 1)))
		if dict.has("position") and dict.has("size"):
			var pos_dict: Dictionary = dict["position"]
			var size_dict: Dictionary = dict["size"]
			if pos_dict.has("z") or size_dict.has("z"):
				return _json_to_variant(dict, "AABB")
			return _json_to_variant(dict, "Rect2")
		if dict.has("x") and dict.has("y") and dict.has("z"):
			return Vector3(float(dict.get("x", 0)), float(dict.get("y", 0)), float(dict.get("z", 0)))
		if dict.has("x") and dict.has("y") and dict.size() == 2:
			return Vector2(float(dict.get("x", 0)), float(dict.get("y", 0)))
		return value
	return value


# --- Helper: Convert JSON value using node's property type info ---
func _json_to_variant_for_property(node: Node, property: String, value: Variant) -> Variant:
	for prop in node.get_property_list():
		if prop["name"] == property:
			var type_id: int = prop.get("type", 0)
			match type_id:
				TYPE_VECTOR2:
					return _json_to_variant(value, "Vector2")
				TYPE_VECTOR2I:
					return _json_to_variant(value, "Vector2i")
				TYPE_VECTOR3:
					return _json_to_variant(value, "Vector3")
				TYPE_VECTOR3I:
					return _json_to_variant(value, "Vector3i")
				TYPE_COLOR:
					return _json_to_variant(value, "Color")
				TYPE_QUATERNION:
					return _json_to_variant(value, "Quaternion")
				TYPE_RECT2:
					return _json_to_variant(value, "Rect2")
				TYPE_AABB:
					return _json_to_variant(value, "AABB")
				TYPE_BASIS:
					return _json_to_variant(value, "Basis")
				TYPE_TRANSFORM3D:
					return _json_to_variant(value, "Transform3D")
				TYPE_TRANSFORM2D:
					return _json_to_variant(value, "Transform2D")
				TYPE_BOOL:
					if value is String:
						return value.to_lower() == "true"
					return bool(value)
				TYPE_INT:
					return int(value)
				TYPE_FLOAT:
					return float(value)
			break
	# No type info found, use raw value or auto-detect
	return _json_to_variant(value)


# --- Connect Signal ---
func _cmd_connect_signal(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var signal_name: String = params.get("signal_name", "")
	var target_path: String = params.get("target_path", "")
	var method_name: String = params.get("method", "")
	if node_path.is_empty() or signal_name.is_empty() or target_path.is_empty() or method_name.is_empty():
		_send_response({"error": "node_path, signal_name, target_path, and method are required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Source node not found: %s" % node_path})
		return

	var target: Node = get_tree().root.get_node_or_null(target_path)
	if target == null:
		_send_response({"error": "Target node not found: %s" % target_path})
		return

	if not node.has_signal(signal_name):
		_send_response({"error": "Signal '%s' not found on node %s" % [signal_name, node_path]})
		return

	if not target.has_method(method_name):
		_send_response({"error": "Method '%s' not found on target %s" % [method_name, target_path]})
		return

	if node.is_connected(signal_name, Callable(target, method_name)):
		_send_response({"error": "Signal already connected"})
		return

	node.connect(signal_name, Callable(target, method_name))
	_send_response({"success": true, "signal": signal_name, "from": node_path, "to": target_path, "method": method_name})


# --- Disconnect Signal ---
func _cmd_disconnect_signal(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var signal_name: String = params.get("signal_name", "")
	var target_path: String = params.get("target_path", "")
	var method_name: String = params.get("method", "")
	if node_path.is_empty() or signal_name.is_empty() or target_path.is_empty() or method_name.is_empty():
		_send_response({"error": "node_path, signal_name, target_path, and method are required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Source node not found: %s" % node_path})
		return

	var target: Node = get_tree().root.get_node_or_null(target_path)
	if target == null:
		_send_response({"error": "Target node not found: %s" % target_path})
		return

	var callable: Callable = Callable(target, method_name)
	if not node.is_connected(signal_name, callable):
		_send_response({"error": "Signal is not connected"})
		return

	node.disconnect(signal_name, callable)
	_send_response({"success": true, "disconnected": signal_name, "from": node_path, "to": target_path, "method": method_name})


# --- Emit Signal ---
func _cmd_emit_signal(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var signal_name: String = params.get("signal_name", "")
	if node_path.is_empty() or signal_name.is_empty():
		_send_response({"error": "node_path and signal_name are required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	if not node.has_signal(signal_name):
		_send_response({"error": "Signal '%s' not found on node %s" % [signal_name, node_path]})
		return

	var args: Array = params.get("args", [])
	var call_args: Array = [signal_name]
	call_args.append_array(args)
	node.callv("emit_signal", call_args)
	_send_response({"success": true, "emitted": signal_name, "node": node_path, "arg_count": args.size()})


# --- Play Animation ---
func _cmd_play_animation(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	if node_path.is_empty():
		_send_response({"error": "node_path is required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	if not node is AnimationPlayer:
		_send_response({"error": "Node is not an AnimationPlayer: %s (is %s)" % [node_path, node.get_class()]})
		return

	var anim_player: AnimationPlayer = node as AnimationPlayer
	var action: String = params.get("action", "play")

	match action:
		"play":
			var animation: String = params.get("animation", "")
			if animation.is_empty():
				_send_response({"error": "animation name is required for play action"})
				return
			if not anim_player.has_animation(animation):
				_send_response({"error": "Animation '%s' not found. Available: %s" % [animation, str(anim_player.get_animation_list())]})
				return
			anim_player.play(animation)
			_send_response({"success": true, "action": "play", "animation": animation})
		"stop":
			anim_player.stop()
			_send_response({"success": true, "action": "stop"})
		"pause":
			anim_player.pause()
			_send_response({"success": true, "action": "pause"})
		"get_list":
			var anims: Array = []
			for anim_name in anim_player.get_animation_list():
				anims.append(str(anim_name))
			_send_response({"success": true, "animations": anims, "current": anim_player.current_animation, "playing": anim_player.is_playing()})
		_:
			_send_response({"error": "Unknown animation action: %s. Use play, stop, pause, or get_list" % action})


# --- Tween Property ---
func _cmd_tween_property(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var property: String = params.get("property", "")
	if node_path.is_empty() or property.is_empty():
		_send_response({"error": "node_path and property are required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	var final_value: Variant = _json_to_variant_for_property(node, property, params.get("final_value", null))
	var duration: float = float(params.get("duration", 1.0))
	var trans_type: int = int(params.get("trans_type", 0))  # Tween.TRANS_LINEAR
	var ease_type: int = int(params.get("ease_type", 2))  # Tween.EASE_IN_OUT

	var tween: Tween = create_tween()
	var tweener: PropertyTweener = tween.tween_property(node, property, final_value, duration)
	if tweener == null:
		tween.kill()
		_send_response({"error": "tween_property failed: value type does not match property '%s' on %s" % [property, node.get_class()]})
		return
	tweener.set_trans(trans_type).set_ease(ease_type)
	_send_response({"success": true, "node": node_path, "property": property, "duration": duration})


# --- Get Nodes In Group ---
func _cmd_get_nodes_in_group(params: Dictionary) -> void:
	var group_name: String = params.get("group", "")
	if group_name.is_empty():
		_send_response({"error": "group is required"})
		return

	var nodes: Array = get_tree().get_nodes_in_group(group_name)
	var result: Array = []
	for node in nodes:
		result.append({
			"name": node.name,
			"type": node.get_class(),
			"path": str(node.get_path())
		})
	_send_response({"success": true, "group": group_name, "count": result.size(), "nodes": result})


# --- Find Nodes By Class ---
func _cmd_find_nodes_by_class(params: Dictionary) -> void:
	# `class` 是常见误写（和 GDScript 关键字同名），两个名字都接受。
	var class_filter: String = str(params.get("class_name", params.get("class", "")))
	if class_filter.is_empty():
		_send_response({"error": "class_name is required (alias accepted: class)"})
		return

	var root_path: String = params.get("root_path", "/root")
	var root_node: Node = get_tree().root.get_node_or_null(root_path)
	if root_node == null:
		_send_response({"error": "Root node not found: %s" % root_path})
		return

	var found: Array = []
	_find_by_class_recursive(root_node, class_filter, found)
	_send_response({"success": true, "class_name": class_filter, "count": found.size(), "nodes": found})


func _find_by_class_recursive(node: Node, class_filter: String, results: Array) -> void:
	if node.get_class() == class_filter or node.is_class(class_filter):
		results.append({
			"name": node.name,
			"type": node.get_class(),
			"path": str(node.get_path())
		})
	for child in node.get_children():
		_find_by_class_recursive(child, class_filter, results)


# --- Reparent Node ---
func _cmd_reparent_node(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var new_parent_path: String = params.get("new_parent_path", "")
	if node_path.is_empty() or new_parent_path.is_empty():
		_send_response({"error": "node_path and new_parent_path are required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	var new_parent: Node = get_tree().root.get_node_or_null(new_parent_path)
	if new_parent == null:
		_send_response({"error": "New parent not found: %s" % new_parent_path})
		return

	var keep_global: bool = params.get("keep_global_transform", true)
	node.reparent(new_parent, keep_global)
	_send_response({"success": true, "node": node.name, "new_parent": new_parent_path, "new_path": str(node.get_path())})


# --- Key Hold (no auto-release) ---
func _cmd_key_hold(params: Dictionary) -> void:
	var action: String = params.get("action", "")
	var key: String = params.get("key", "")

	if action.length() > 0:
		Input.action_press(action)
		_held_keys["action:" + action] = true
		_send_response({"success": true, "held": action, "type": "action"})
		return

	if key.length() > 0:
		var keycode: int = _string_to_keycode(key)
		if keycode == KEY_NONE:
			_send_response({"error": "Unknown key: %s" % key})
			return
		var event: InputEventKey = InputEventKey.new()
		event.keycode = keycode as Key
		event.physical_keycode = keycode as Key
		event.pressed = true
		Input.parse_input_event(event)
		_held_keys["key:" + key.to_upper()] = keycode
		_send_response({"success": true, "held": key, "type": "key"})
		return

	_send_response({"error": "Must provide 'key' or 'action' parameter"})


# --- Key Release ---
func _cmd_key_release(params: Dictionary) -> void:
	var action: String = params.get("action", "")
	var key: String = params.get("key", "")

	if action.length() > 0:
		Input.action_release(action)
		_held_keys.erase("action:" + action)
		_send_response({"success": true, "released": action, "type": "action"})
		return

	if key.length() > 0:
		var keycode: int = _string_to_keycode(key)
		if keycode == KEY_NONE:
			_send_response({"error": "Unknown key: %s" % key})
			return
		var event: InputEventKey = InputEventKey.new()
		event.keycode = keycode as Key
		event.physical_keycode = keycode as Key
		event.pressed = false
		Input.parse_input_event(event)
		_held_keys.erase("key:" + key.to_upper())
		_send_response({"success": true, "released": key, "type": "key"})
		return

	_send_response({"error": "Must provide 'key' or 'action' parameter"})


# --- Scroll ---
func _cmd_scroll(params: Dictionary) -> void:
	var x: float = float(params.get("x", 0))
	var y: float = float(params.get("y", 0))
	var direction: String = params.get("direction", "up")
	var amount: int = int(params.get("amount", 1))

	var button_index: int = MOUSE_BUTTON_WHEEL_UP
	match direction:
		"down":
			button_index = MOUSE_BUTTON_WHEEL_DOWN
		"left":
			button_index = MOUSE_BUTTON_WHEEL_LEFT
		"right":
			button_index = MOUSE_BUTTON_WHEEL_RIGHT

	for i in amount:
		var press_event: InputEventMouseButton = InputEventMouseButton.new()
		press_event.position = Vector2(x, y)
		press_event.global_position = Vector2(x, y)
		press_event.button_index = button_index as MouseButton
		press_event.pressed = true
		press_event.factor = 1.0
		Input.parse_input_event(press_event)

		var release_event: InputEventMouseButton = InputEventMouseButton.new()
		release_event.position = Vector2(x, y)
		release_event.global_position = Vector2(x, y)
		release_event.button_index = button_index as MouseButton
		release_event.pressed = false
		Input.parse_input_event(release_event)

	_send_response({"success": true, "direction": direction, "amount": amount, "position": {"x": x, "y": y}})


# --- Mouse Drag ---
func _cmd_mouse_drag(params: Dictionary) -> void:
	var from_x: float = float(params.get("from_x", 0))
	var from_y: float = float(params.get("from_y", 0))
	var to_x: float = float(params.get("to_x", 0))
	var to_y: float = float(params.get("to_y", 0))
	var button: int = int(params.get("button", MOUSE_BUTTON_LEFT))
	var steps: int = int(params.get("steps", 10))
	if steps < 1:
		steps = 1

	var from_pos: Vector2 = Vector2(from_x, from_y)
	var to_pos: Vector2 = Vector2(to_x, to_y)

	# Press at start position
	var press_event: InputEventMouseButton = InputEventMouseButton.new()
	press_event.position = from_pos
	press_event.global_position = from_pos
	press_event.button_index = button as MouseButton
	press_event.pressed = true
	Input.parse_input_event(press_event)

	# Lerp position over steps frames
	for i in steps:
		await get_tree().process_frame
		var t: float = float(i + 1) / float(steps)
		var current_pos: Vector2 = from_pos.lerp(to_pos, t)
		var move_event: InputEventMouseMotion = InputEventMouseMotion.new()
		move_event.position = current_pos
		move_event.global_position = current_pos
		move_event.relative = (to_pos - from_pos) / float(steps)
		move_event.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else 0
		Input.parse_input_event(move_event)

	# Release at end position
	var release_event: InputEventMouseButton = InputEventMouseButton.new()
	release_event.position = to_pos
	release_event.global_position = to_pos
	release_event.button_index = button as MouseButton
	release_event.pressed = false
	Input.parse_input_event(release_event)

	_send_response({"success": true, "from": {"x": from_x, "y": from_y}, "to": {"x": to_x, "y": to_y}, "steps": steps})


# --- Gamepad ---
func _cmd_gamepad(params: Dictionary) -> void:
	var input_type: String = params.get("type", "button")
	var index: int = int(params.get("index", 0))
	var value: float = float(params.get("value", 0))
	var device: int = int(params.get("device", 0))

	if input_type == "button":
		var event: InputEventJoypadButton = InputEventJoypadButton.new()
		event.device = device
		event.button_index = index as JoyButton
		event.pressed = value > 0.5
		event.pressure = value
		Input.parse_input_event(event)
		_send_response({"success": true, "type": "button", "index": index, "pressed": event.pressed, "device": device})
	elif input_type == "axis":
		var event: InputEventJoypadMotion = InputEventJoypadMotion.new()
		event.device = device
		event.axis = index as JoyAxis
		event.axis_value = value
		Input.parse_input_event(event)
		_send_response({"success": true, "type": "axis", "index": index, "value": value, "device": device})
	else:
		_send_response({"error": "Invalid type: %s. Use 'button' or 'axis'" % input_type})


# --- Get Camera ---
func _cmd_get_camera() -> void:
	var result: Dictionary = {"success": true}

	var cam2d: Camera2D = get_viewport().get_camera_2d()
	if cam2d != null:
		result["camera_2d"] = {
			"position": {"x": cam2d.global_position.x, "y": cam2d.global_position.y},
			"rotation": cam2d.global_rotation,
			"zoom": {"x": cam2d.zoom.x, "y": cam2d.zoom.y},
			"path": str(cam2d.get_path())
		}

	var cam3d: Camera3D = get_viewport().get_camera_3d()
	if cam3d != null:
		result["camera_3d"] = {
			"position": {"x": cam3d.global_position.x, "y": cam3d.global_position.y, "z": cam3d.global_position.z},
			"rotation": {"x": rad_to_deg(cam3d.global_rotation.x), "y": rad_to_deg(cam3d.global_rotation.y), "z": rad_to_deg(cam3d.global_rotation.z)},
			"fov": cam3d.fov,
			"path": str(cam3d.get_path())
		}

	if cam2d == null and cam3d == null:
		result["error"] = "No active camera found"
		result["success"] = false

	_send_response(result)


# --- Set Camera ---
func _cmd_set_camera(params: Dictionary) -> void:
	var cam2d: Camera2D = get_viewport().get_camera_2d()
	var cam3d: Camera3D = get_viewport().get_camera_3d()

	if cam2d == null and cam3d == null:
		_send_response({"error": "No active camera found"})
		return

	if cam2d != null:
		if params.has("position"):
			var pos: Dictionary = params["position"]
			cam2d.global_position = Vector2(float(pos.get("x", cam2d.global_position.x)), float(pos.get("y", cam2d.global_position.y)))
		if params.has("rotation"):
			var rot: Dictionary = params["rotation"]
			cam2d.global_rotation = deg_to_rad(float(rot.get("z", rad_to_deg(cam2d.global_rotation))))
		if params.has("zoom"):
			var z: Dictionary = params["zoom"]
			cam2d.zoom = Vector2(float(z.get("x", cam2d.zoom.x)), float(z.get("y", cam2d.zoom.y)))
		_send_response({"success": true, "camera": "2d", "position": _variant_to_json(cam2d.global_position), "zoom": _variant_to_json(cam2d.zoom)})
		return

	if cam3d != null:
		if params.has("position"):
			var pos: Dictionary = params["position"]
			cam3d.global_position = Vector3(float(pos.get("x", cam3d.global_position.x)), float(pos.get("y", cam3d.global_position.y)), float(pos.get("z", cam3d.global_position.z)))
		if params.has("rotation"):
			var rot: Dictionary = params["rotation"]
			cam3d.global_rotation = Vector3(deg_to_rad(float(rot.get("x", rad_to_deg(cam3d.global_rotation.x)))), deg_to_rad(float(rot.get("y", rad_to_deg(cam3d.global_rotation.y)))), deg_to_rad(float(rot.get("z", rad_to_deg(cam3d.global_rotation.z)))))
		if params.has("fov"):
			cam3d.fov = float(params["fov"])
		_send_response({"success": true, "camera": "3d", "position": _variant_to_json(cam3d.global_position), "rotation": _variant_to_json(cam3d.global_rotation)})
		return


# --- Raycast ---
func _cmd_raycast(params: Dictionary) -> void:
	var from_dict: Dictionary = params.get("from", {})
	var to_dict: Dictionary = params.get("to", {})
	var collision_mask: int = int(params.get("collision_mask", 0xFFFFFFFF))

	# Determine 2D vs 3D based on whether z is present
	var is_3d: bool = from_dict.has("z") or to_dict.has("z")

	if is_3d:
		var from_pos: Vector3 = Vector3(float(from_dict.get("x", 0)), float(from_dict.get("y", 0)), float(from_dict.get("z", 0)))
		var to_pos: Vector3 = Vector3(float(to_dict.get("x", 0)), float(to_dict.get("y", 0)), float(to_dict.get("z", 0)))

		# Wait a frame to ensure physics state is available
		await get_tree().process_frame

		var space_state: PhysicsDirectSpaceState3D = get_viewport().world_3d.direct_space_state
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from_pos, to_pos, collision_mask)
		var result: Dictionary = space_state.intersect_ray(query)

		if result.is_empty():
			_send_response({"success": true, "hit": false, "mode": "3d"})
		else:
			_send_response({
				"success": true, "hit": true, "mode": "3d",
				"position": _variant_to_json(result["position"]),
				"normal": _variant_to_json(result["normal"]),
				"collider_path": str(result["collider"].get_path()) if result.has("collider") and result["collider"] is Node else "",
				"collider_class": result["collider"].get_class() if result.has("collider") else "",
			})
	else:
		var from_pos: Vector2 = Vector2(float(from_dict.get("x", 0)), float(from_dict.get("y", 0)))
		var to_pos: Vector2 = Vector2(float(to_dict.get("x", 0)), float(to_dict.get("y", 0)))

		await get_tree().process_frame

		var space_state: PhysicsDirectSpaceState2D = get_viewport().world_2d.direct_space_state
		var query: PhysicsRayQueryParameters2D = PhysicsRayQueryParameters2D.create(from_pos, to_pos, collision_mask)
		var result: Dictionary = space_state.intersect_ray(query)

		if result.is_empty():
			_send_response({"success": true, "hit": false, "mode": "2d"})
		else:
			_send_response({
				"success": true, "hit": true, "mode": "2d",
				"position": _variant_to_json(result["position"]),
				"normal": _variant_to_json(result["normal"]),
				"collider_path": str(result["collider"].get_path()) if result.has("collider") and result["collider"] is Node else "",
				"collider_class": result["collider"].get_class() if result.has("collider") else "",
			})


# --- Get Audio ---
func _cmd_get_audio() -> void:
	var buses: Array = []
	for i in AudioServer.bus_count:
		buses.append({
			"name": AudioServer.get_bus_name(i),
			"volume_db": AudioServer.get_bus_volume_db(i),
			"mute": AudioServer.is_bus_mute(i),
			"solo": AudioServer.is_bus_solo(i),
		})

	var players: Array = []
	_find_audio_players(get_tree().root, players)

	_send_response({"success": true, "buses": buses, "players": players})


func _find_audio_players(node: Node, results: Array) -> void:
	if node is AudioStreamPlayer:
		var p: AudioStreamPlayer = node as AudioStreamPlayer
		results.append({"path": str(p.get_path()), "type": "AudioStreamPlayer", "playing": p.playing, "bus": p.bus})
	elif node is AudioStreamPlayer2D:
		var p: AudioStreamPlayer2D = node as AudioStreamPlayer2D
		results.append({"path": str(p.get_path()), "type": "AudioStreamPlayer2D", "playing": p.playing, "bus": p.bus})
	elif node is AudioStreamPlayer3D:
		var p: AudioStreamPlayer3D = node as AudioStreamPlayer3D
		results.append({"path": str(p.get_path()), "type": "AudioStreamPlayer3D", "playing": p.playing, "bus": p.bus})
	for child in node.get_children():
		_find_audio_players(child, results)


# --- Spawn Node ---
func _cmd_spawn_node(params: Dictionary) -> void:
	var type_name: String = params.get("type", "")
	var node_name: String = params.get("name", "")
	var parent_path: String = params.get("parent_path", "/root")

	if type_name.is_empty():
		_send_response({"error": "type is required"})
		return

	if not ClassDB.class_exists(type_name):
		_send_response({"error": "Unknown class: %s" % type_name})
		return

	if not ClassDB.is_parent_class(type_name, "Node") and type_name != "Node":
		_send_response({"error": "Class '%s' is not a Node type" % type_name})
		return

	var parent: Node = get_tree().root.get_node_or_null(parent_path)
	if parent == null:
		_send_response({"error": "Parent node not found: %s" % parent_path})
		return

	var instance: Node = ClassDB.instantiate(type_name) as Node
	if instance == null:
		_send_response({"error": "Failed to instantiate: %s" % type_name})
		return

	if node_name.length() > 0:
		instance.name = node_name

	# Apply properties if provided; unknown names are rejected with the real
	# property list instead of being handed to Object.set() (which silently
	# does nothing and leaves callers guessing field names).
	var raw_properties: Variant = params.get("properties", {})
	if not raw_properties is Dictionary:
		instance.free()
		_send_response({"error": "properties must be an object of {property_name: value}"})
		return
	var properties: Dictionary = raw_properties
	if not properties.is_empty():
		var known: Array = _object_property_names(instance)
		var missing: Array = []
		for raw_prop in properties.keys():
			var prop_key: String = str(raw_prop)
			if not known.has(prop_key):
				missing.append(prop_key)
		if not missing.is_empty():
			var shown: Array = _visible_property_names(instance)
			if shown.is_empty():
				shown = known.slice(0, 24)
			else:
				shown = shown.slice(0, 24)
			instance.free()
			_send_response({
				"error": "Unknown property(ies) for %s: %s" % [type_name, ", ".join(PackedStringArray(missing))],
				"available_properties": shown,
				"hint": "Use one of available_properties; get_node_info on an existing node lists all editor-visible properties.",
			})
			return
		for prop_name in properties:
			var raw_value: Variant = properties[prop_name]
			var value: Variant = _json_to_variant_for_property(instance, prop_name, raw_value)
			instance.set(prop_name, value)

	parent.add_child(instance)
	_send_response({"success": true, "name": instance.name, "type": type_name, "path": str(instance.get_path())})


## 对象声明的全部属性名（含不可见但可 set 的），用于校验用户传入的属性键。
func _object_property_names(obj: Object) -> Array:
	var names: Array = []
	for prop in obj.get_property_list():
		var prop_name: String = str(prop.get("name", ""))
		if not prop_name.is_empty() and not names.has(prop_name):
			names.append(prop_name)
	return names


# --- Set Shader Parameter ---
func _cmd_set_shader_param(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var param_name: String = params.get("param_name", "")
	if node_path.is_empty() or param_name.is_empty():
		_send_response({"error": "node_path and param_name are required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	var material: Material = null
	# Try material_override first (MeshInstance3D/2D)
	if node.get("material_override") != null:
		material = node.get("material_override")
	# Try surface override material (MeshInstance3D)
	elif node.has_method("get_surface_override_material"):
		material = node.get_surface_override_material(0)
	# Try material property (CanvasItem, e.g. Sprite2D)
	elif node.get("material") != null:
		material = node.get("material")

	if material == null or not material is ShaderMaterial:
		_send_response({"error": "No ShaderMaterial found on node: %s" % node_path})
		return

	var shader_mat: ShaderMaterial = material as ShaderMaterial
	if shader_mat.shader != null:
		var available_params: Array = []
		for uniform in shader_mat.shader.get_shader_uniform_list():
			available_params.append(str(uniform.get("name", "")))
		if not available_params.is_empty() and not available_params.has(param_name):
			_send_response({
				"error": "Unknown shader parameter: %s" % param_name,
				"available_parameters": available_params,
				"hint": "Use one of available_parameters (the uniform names declared in the shader).",
			})
			return
	var raw_value: Variant = params.get("value", null)
	var type_hint: String = params.get("type_hint", "")
	var value: Variant = _json_to_variant(raw_value, type_hint)
	shader_mat.set_shader_parameter(param_name, value)
	_send_response({"success": true, "node_path": node_path, "param_name": param_name, "value": _variant_to_json(shader_mat.get_shader_parameter(param_name))})


# --- Audio Play ---
func _cmd_audio_play(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var action: String = params.get("action", "play")
	if node_path.is_empty():
		_send_response({"error": "node_path is required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	if not (node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D):
		_send_response({"error": "Node is not an AudioStreamPlayer: %s (is %s)" % [node_path, node.get_class()]})
		return

	# Optionally load a new stream
	if params.has("stream"):
		var stream_path: String = params["stream"]
		var stream: AudioStream = load(stream_path) as AudioStream
		if stream == null:
			_send_response({"error": "Failed to load audio stream: %s" % stream_path})
			return
		node.set("stream", stream)

	# Set optional properties
	if params.has("volume"):
		var linear_vol: float = float(params["volume"])
		node.set("volume_db", linear_to_db(clampf(linear_vol, 0.0, 1.0)))
	if params.has("pitch"):
		node.set("pitch_scale", float(params["pitch"]))
	if params.has("bus"):
		node.set("bus", params["bus"])

	match action:
		"play":
			var from_pos: float = float(params.get("from_position", 0.0))
			node.call("play", from_pos)
			_send_response({"success": true, "action": "play", "node_path": node_path})
		"stop":
			node.call("stop")
			_send_response({"success": true, "action": "stop", "node_path": node_path})
		"pause":
			node.set("stream_paused", true)
			_send_response({"success": true, "action": "pause", "node_path": node_path})
		"resume":
			node.set("stream_paused", false)
			_send_response({"success": true, "action": "resume", "node_path": node_path})
		_:
			_send_response({"error": "Unknown audio action: %s. Use play, stop, pause, or resume" % action})


# --- Audio Bus ---
func _cmd_audio_bus(params: Dictionary) -> void:
	var bus_name: String = params.get("bus_name", "Master")
	var bus_idx: int = AudioServer.get_bus_index(bus_name)
	if bus_idx == -1:
		_send_response({"error": "Audio bus not found: %s" % bus_name})
		return

	if params.has("volume"):
		var linear_vol: float = float(params["volume"])
		AudioServer.set_bus_volume_db(bus_idx, linear_to_db(clampf(linear_vol, 0.0, 1.0)))
	if params.has("mute"):
		AudioServer.set_bus_mute(bus_idx, bool(params["mute"]))
	if params.has("solo"):
		AudioServer.set_bus_solo(bus_idx, bool(params["solo"]))

	_send_response({
		"success": true,
		"bus_name": bus_name,
		"volume_db": AudioServer.get_bus_volume_db(bus_idx),
		"mute": AudioServer.is_bus_mute(bus_idx),
		"solo": AudioServer.is_bus_solo(bus_idx)
	})


# --- Navigate Path ---
func _cmd_navigate_path(params: Dictionary) -> void:
	var start_dict: Dictionary = params.get("start", {})
	var end_dict: Dictionary = params.get("end", {})
	var optimize: bool = params.get("optimize", true)

	if start_dict.is_empty() or end_dict.is_empty():
		_send_response({"error": "start and end are required"})
		return

	# Wait a frame to ensure navigation map is ready
	await get_tree().process_frame

	var is_3d: bool = start_dict.has("z") or end_dict.has("z")

	if is_3d:
		var start_pos: Vector3 = Vector3(float(start_dict.get("x", 0)), float(start_dict.get("y", 0)), float(start_dict.get("z", 0)))
		var end_pos: Vector3 = Vector3(float(end_dict.get("x", 0)), float(end_dict.get("y", 0)), float(end_dict.get("z", 0)))
		var map_rid: RID = get_tree().root.get_world_3d().get_navigation_map()
		var path: PackedVector3Array = NavigationServer3D.map_get_path(map_rid, start_pos, end_pos, optimize)
		var total_length: float = 0.0
		for i in range(1, path.size()):
			total_length += path[i - 1].distance_to(path[i])
		_send_response({"success": true, "mode": "3d", "path": _variant_to_json(path), "point_count": path.size(), "total_length": total_length})
	else:
		var start_pos: Vector2 = Vector2(float(start_dict.get("x", 0)), float(start_dict.get("y", 0)))
		var end_pos: Vector2 = Vector2(float(end_dict.get("x", 0)), float(end_dict.get("y", 0)))
		var map_rid: RID = get_tree().root.get_world_2d().get_navigation_map()
		var path: PackedVector2Array = NavigationServer2D.map_get_path(map_rid, start_pos, end_pos, optimize)
		var total_length: float = 0.0
		for i in range(1, path.size()):
			total_length += path[i - 1].distance_to(path[i])
		_send_response({"success": true, "mode": "2d", "path": _variant_to_json(path), "point_count": path.size(), "total_length": total_length})


# --- TileMap ---
func _cmd_tilemap(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var action: String = params.get("action", "get_cell")
	if node_path.is_empty():
		_send_response({"error": "node_path is required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	if not node is TileMapLayer:
		_send_response({"error": "Node is not a TileMapLayer: %s (is %s)" % [node_path, node.get_class()]})
		return

	var tilemap: TileMapLayer = node as TileMapLayer

	match action:
		"set_cells":
			var cells: Array = params.get("cells", [])
			var count: int = 0
			for cell in cells:
				var pos: Vector2i = Vector2i(int(cell.get("x", 0)), int(cell.get("y", 0)))
				var source_id: int = int(cell.get("source_id", 0))
				var atlas_coords: Vector2i = Vector2i(int(cell.get("atlas_x", 0)), int(cell.get("atlas_y", 0)))
				var alt_tile: int = int(cell.get("alt_tile", 0))
				tilemap.set_cell(pos, source_id, atlas_coords, alt_tile)
				count += 1
			_send_response({"success": true, "action": "set_cells", "count": count})
		"get_cell":
			var x: int = int(params.get("x", 0))
			var y: int = int(params.get("y", 0))
			var pos: Vector2i = Vector2i(x, y)
			_send_response({
				"success": true, "action": "get_cell",
				"x": x, "y": y,
				"source_id": tilemap.get_cell_source_id(pos),
				"atlas_coords": _variant_to_json(tilemap.get_cell_atlas_coords(pos)),
				"alt_tile": tilemap.get_cell_alternative_tile(pos)
			})
		"erase_cells":
			var cells: Array = params.get("cells", [])
			var count: int = 0
			for cell in cells:
				tilemap.erase_cell(Vector2i(int(cell.get("x", 0)), int(cell.get("y", 0))))
				count += 1
			_send_response({"success": true, "action": "erase_cells", "count": count})
		"get_used_cells":
			var source_filter: int = int(params.get("source_id", -1))
			var used: Array
			if source_filter >= 0:
				used = tilemap.get_used_cells_by_id(source_filter)
			else:
				used = tilemap.get_used_cells()
			_send_response({"success": true, "action": "get_used_cells", "cells": _variant_to_json(used), "count": used.size()})
		_:
			_send_response({"error": "Unknown tilemap action: %s. Use set_cells, get_cell, erase_cells, or get_used_cells" % action})


# --- Add Collision Shape ---
func _cmd_add_collision(params: Dictionary) -> void:
	var parent_path: String = params.get("parent_path", "")
	var shape_type: String = params.get("shape_type", "")
	if parent_path.is_empty() or shape_type.is_empty():
		_send_response({"error": "parent_path and shape_type are required"})
		return

	var parent: Node = get_tree().root.get_node_or_null(parent_path)
	if parent == null:
		_send_response({"error": "Parent node not found: %s" % parent_path})
		return

	var is_3d: bool = parent.get_class().ends_with("3D") or parent is PhysicsBody3D or parent is Area3D
	var shape_params: Dictionary = params.get("shape_params", {})
	var shape: Resource = null

	if is_3d:
		match shape_type:
			"box":
				var s: BoxShape3D = BoxShape3D.new()
				s.size = Vector3(float(shape_params.get("size_x", 1)), float(shape_params.get("size_y", 1)), float(shape_params.get("size_z", 1)))
				shape = s
			"sphere":
				var s: SphereShape3D = SphereShape3D.new()
				s.radius = float(shape_params.get("radius", 0.5))
				shape = s
			"capsule":
				var s: CapsuleShape3D = CapsuleShape3D.new()
				s.radius = float(shape_params.get("radius", 0.5))
				s.height = float(shape_params.get("height", 2.0))
				shape = s
			"cylinder":
				var s: CylinderShape3D = CylinderShape3D.new()
				s.radius = float(shape_params.get("radius", 0.5))
				s.height = float(shape_params.get("height", 2.0))
				shape = s
			"ray":
				var s: SeparationRayShape3D = SeparationRayShape3D.new()
				s.length = float(shape_params.get("length", 1.0))
				shape = s
			_:
				_send_response({"error": "Unknown 3D shape type: %s. Use box, sphere, capsule, cylinder, or ray" % shape_type})
				return
		var col_shape: CollisionShape3D = CollisionShape3D.new()
		col_shape.shape = shape as Shape3D
		if params.has("disabled"):
			col_shape.disabled = bool(params["disabled"])
		parent.add_child(col_shape)
		col_shape.owner = get_tree().edited_scene_root if get_tree().edited_scene_root else get_tree().root
		if params.has("collision_layer"):
			parent.set("collision_layer", int(params["collision_layer"]))
		if params.has("collision_mask"):
			parent.set("collision_mask", int(params["collision_mask"]))
		_send_response({"success": true, "name": col_shape.name, "path": str(col_shape.get_path()), "shape_type": shape_type, "mode": "3d"})
	else:
		match shape_type:
			"box":
				var s: RectangleShape2D = RectangleShape2D.new()
				s.size = Vector2(float(shape_params.get("size_x", 1)), float(shape_params.get("size_y", 1)))
				shape = s
			"circle":
				var s: CircleShape2D = CircleShape2D.new()
				s.radius = float(shape_params.get("radius", 0.5))
				shape = s
			"capsule":
				var s: CapsuleShape2D = CapsuleShape2D.new()
				s.radius = float(shape_params.get("radius", 0.5))
				s.height = float(shape_params.get("height", 2.0))
				shape = s
			"segment":
				var s: SegmentShape2D = SegmentShape2D.new()
				s.a = Vector2(float(shape_params.get("a_x", 0)), float(shape_params.get("a_y", 0)))
				s.b = Vector2(float(shape_params.get("b_x", 1)), float(shape_params.get("b_y", 0)))
				shape = s
			_:
				_send_response({"error": "Unknown 2D shape type: %s. Use box, circle, capsule, or segment" % shape_type})
				return
		var col_shape: CollisionShape2D = CollisionShape2D.new()
		col_shape.shape = shape as Shape2D
		if params.has("disabled"):
			col_shape.disabled = bool(params["disabled"])
		parent.add_child(col_shape)
		col_shape.owner = get_tree().edited_scene_root if get_tree().edited_scene_root else get_tree().root
		if params.has("collision_layer"):
			parent.set("collision_layer", int(params["collision_layer"]))
		if params.has("collision_mask"):
			parent.set("collision_mask", int(params["collision_mask"]))
		_send_response({"success": true, "name": col_shape.name, "path": str(col_shape.get_path()), "shape_type": shape_type, "mode": "2d"})


# --- Environment / Post-Processing ---
## @note action is required: get (read-only) or set (writes). Parameter keys are only applied under action=set; sending them with get returns the unchanged state.
func _cmd_environment(params: Dictionary) -> void:
	# 同上：缺 action 时不再默认 set（会凭空造出 WorldEnvironment 节点）。
	var action: String = params.get("action", "")
	if action.is_empty():
		_send_response({"error": "action is required: get or set", "actions": ["get", "set"]})
		return

	# Find existing WorldEnvironment or Camera3D environment
	var env: Environment = null
	var world_env: Node = null

	# Search for WorldEnvironment node
	var found: Array = []
	_find_by_class_recursive(get_tree().root, "WorldEnvironment", found)
	if found.size() > 0:
		world_env = get_tree().root.get_node_or_null(found[0]["path"])
		if world_env != null:
			env = world_env.get("environment") as Environment

	# Fallback: check Camera3D
	if env == null:
		var cam3d: Camera3D = get_viewport().get_camera_3d()
		if cam3d != null and cam3d.get("environment") != null:
			env = cam3d.get("environment") as Environment

	if action == "get":
		if env == null:
			_send_response({"error": "No Environment resource found"})
			return
		_send_response(_get_environment_state(env))
		return

	if action == "set":
		# 创建（缺失时）并应用全部设置；分支显式写出来，生成脚本才能看见
		# set，否则 spec 只声明 get，调用方按 spec 传 get 就静默无变化。
		if env == null:
			env = Environment.new()
			var we: WorldEnvironment = WorldEnvironment.new()
			we.environment = env
			get_tree().root.add_child(we)

		# Apply settings
		if params.has("background_mode"):
			env.background_mode = int(params["background_mode"]) as Environment.BGMode
		if params.has("background_color"):
			var c: Dictionary = params["background_color"]
			env.background_color = Color(float(c.get("r", 0)), float(c.get("g", 0)), float(c.get("b", 0)), float(c.get("a", 1)))
		if params.has("ambient_light_color"):
			var c: Dictionary = params["ambient_light_color"]
			env.ambient_light_color = Color(float(c.get("r", 0)), float(c.get("g", 0)), float(c.get("b", 0)), float(c.get("a", 1)))
		if params.has("ambient_light_energy"):
			env.ambient_light_energy = float(params["ambient_light_energy"])
		if params.has("fog_enabled"):
			env.fog_enabled = bool(params["fog_enabled"])
		if params.has("fog_density"):
			env.fog_density = float(params["fog_density"])
		if params.has("fog_light_color"):
			var c: Dictionary = params["fog_light_color"]
			env.fog_light_color = Color(float(c.get("r", 0)), float(c.get("g", 0)), float(c.get("b", 0)), float(c.get("a", 1)))
		if params.has("glow_enabled"):
			env.glow_enabled = bool(params["glow_enabled"])
		if params.has("glow_intensity"):
			env.glow_intensity = float(params["glow_intensity"])
		if params.has("glow_bloom"):
			env.glow_bloom = float(params["glow_bloom"])
		if params.has("tonemap_mode"):
			env.tonemap_mode = int(params["tonemap_mode"]) as Environment.ToneMapper
		if params.has("ssao_enabled"):
			env.ssao_enabled = bool(params["ssao_enabled"])
		if params.has("ssao_radius"):
			env.ssao_radius = float(params["ssao_radius"])
		if params.has("ssao_intensity"):
			env.ssao_intensity = float(params["ssao_intensity"])
		if params.has("ssr_enabled"):
			env.ssr_enabled = bool(params["ssr_enabled"])
		if params.has("brightness"):
			env.adjustment_enabled = true
			env.adjustment_brightness = float(params["brightness"])
		if params.has("contrast"):
			env.adjustment_enabled = true
			env.adjustment_contrast = float(params["contrast"])
		if params.has("saturation"):
			env.adjustment_enabled = true
			env.adjustment_saturation = float(params["saturation"])

		_send_response(_get_environment_state(env))
		return

	_unknown_action("environment", action)


func _get_environment_state(env: Environment) -> Dictionary:
	return {
		"success": true,
		"background_mode": env.background_mode,
		"background_color": _variant_to_json(env.background_color),
		"ambient_light_color": _variant_to_json(env.ambient_light_color),
		"ambient_light_energy": env.ambient_light_energy,
		"fog_enabled": env.fog_enabled,
		"fog_density": env.fog_density,
		"fog_light_color": _variant_to_json(env.fog_light_color),
		"glow_enabled": env.glow_enabled,
		"glow_intensity": env.glow_intensity,
		"glow_bloom": env.glow_bloom,
		"tonemap_mode": env.tonemap_mode,
		"ssao_enabled": env.ssao_enabled,
		"ssao_radius": env.ssao_radius,
		"ssao_intensity": env.ssao_intensity,
		"ssr_enabled": env.ssr_enabled,
		"brightness": env.adjustment_brightness,
		"contrast": env.adjustment_contrast,
		"saturation": env.adjustment_saturation
	}


# --- Manage Group ---
func _cmd_manage_group(params: Dictionary) -> void:
	var action: String = params.get("action", "")
	var group_name: String = params.get("group", "")

	# list 是全局查询，不需要 node_path（以前它和 add/remove 共用同一道
	# node_path 校验，导致 list 也被强制要求传节点）。
	if action == "list":
		var groups: Dictionary = {}
		for node in get_tree().root.find_children("*", "", true, false):
			for g in node.get_groups():
				if not groups.has(g):
					groups[g] = []
				if groups[g].size() < 200:
					groups[g].append(str(node.get_path()))
		_send_response({"success": true, "action": "list", "groups": groups})
		return

	if action == "clear_group":
		if group_name.is_empty():
			_send_response({"error": "group is required for clear_group"})
			return
		var nodes: Array = get_tree().get_nodes_in_group(group_name)
		for node in nodes:
			node.remove_from_group(group_name)
		_send_response({"success": true, "action": "clear_group", "group": group_name, "removed_count": nodes.size()})
		return

	var node_path: String = params.get("node_path", "")
	if node_path.is_empty():
		_send_response({"error": "node_path is required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	match action:
		"add":
			if group_name.is_empty():
				_send_response({"error": "group is required for add"})
				return
			node.add_to_group(group_name)
			_send_response({"success": true, "action": "add", "node_path": node_path, "group": group_name})
		"remove":
			if group_name.is_empty():
				_send_response({"error": "group is required for remove"})
				return
			node.remove_from_group(group_name)
			_send_response({"success": true, "action": "remove", "node_path": node_path, "group": group_name})
		"get_groups":
			var groups: Array = []
			for g in node.get_groups():
				groups.append(str(g))
			_send_response({"success": true, "action": "get_groups", "node_path": node_path, "groups": groups})
		_:
			_send_response({"error": "Unknown group action: %s. Use add, remove, get_groups (single node), list (all groups), or clear_group" % action})


# --- Create Timer ---
func _cmd_create_timer(params: Dictionary) -> void:
	var parent_path: String = params.get("parent_path", "/root")
	var wait_time: float = float(params.get("wait_time", 1.0))
	var one_shot: bool = params.get("one_shot", false)
	var autostart: bool = params.get("autostart", false)

	var parent: Node = get_tree().root.get_node_or_null(parent_path)
	if parent == null:
		_send_response({"error": "Parent node not found: %s" % parent_path})
		return

	var timer: Timer = Timer.new()
	timer.wait_time = wait_time
	timer.one_shot = one_shot
	timer.autostart = autostart
	if params.has("name") and params["name"] is String and not (params["name"] as String).is_empty():
		timer.name = params["name"]
	parent.add_child(timer)
	if autostart:
		timer.start()
	_send_response({"success": true, "path": str(timer.get_path()), "name": timer.name, "wait_time": timer.wait_time, "one_shot": timer.one_shot, "autostart": autostart})


# --- Set Particles ---
func _cmd_set_particles(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	if node_path.is_empty():
		_send_response({"error": "node_path is required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	if not (node is GPUParticles2D or node is GPUParticles3D):
		_send_response({"error": "Node is not a GPUParticles node: %s (is %s)" % [node_path, node.get_class()]})
		return

	# Set direct particle properties
	if params.has("emitting"):
		node.set("emitting", bool(params["emitting"]))
	if params.has("amount"):
		node.set("amount", int(params["amount"]))
	if params.has("lifetime"):
		node.set("lifetime", float(params["lifetime"]))
	if params.has("one_shot"):
		node.set("one_shot", bool(params["one_shot"]))
	if params.has("speed_scale"):
		node.set("speed_scale", float(params["speed_scale"]))
	if params.has("explosiveness"):
		node.set("explosiveness", float(params["explosiveness"]))
	if params.has("randomness"):
		node.set("randomness", float(params["randomness"]))

	# Configure process material
	if params.has("process_material"):
		var mat_params: Dictionary = params["process_material"]
		var mat: ParticleProcessMaterial = node.get("process_material") as ParticleProcessMaterial
		if mat == null:
			mat = ParticleProcessMaterial.new()
			node.set("process_material", mat)
		if mat_params.has("direction"):
			var d: Dictionary = mat_params["direction"]
			mat.direction = Vector3(float(d.get("x", 0)), float(d.get("y", -1)), float(d.get("z", 0)))
		if mat_params.has("spread"):
			mat.spread = float(mat_params["spread"])
		if mat_params.has("gravity"):
			var g: Dictionary = mat_params["gravity"]
			mat.gravity = Vector3(float(g.get("x", 0)), float(g.get("y", -9.8)), float(g.get("z", 0)))
		if mat_params.has("initial_velocity_min"):
			mat.initial_velocity_min = float(mat_params["initial_velocity_min"])
		if mat_params.has("initial_velocity_max"):
			mat.initial_velocity_max = float(mat_params["initial_velocity_max"])
		if mat_params.has("color"):
			var c: Dictionary = mat_params["color"]
			mat.color = Color(float(c.get("r", 1)), float(c.get("g", 1)), float(c.get("b", 1)), float(c.get("a", 1)))
		if mat_params.has("scale_min"):
			mat.scale_min = float(mat_params["scale_min"])
		if mat_params.has("scale_max"):
			mat.scale_max = float(mat_params["scale_max"])

	_send_response({
		"success": true, "node_path": node_path,
		"emitting": node.get("emitting"), "amount": node.get("amount"),
		"lifetime": node.get("lifetime"), "one_shot": node.get("one_shot"),
		"speed_scale": node.get("speed_scale")
	})


# --- Create Animation ---
func _cmd_create_animation(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var anim_name: String = params.get("animation_name", "")
	if node_path.is_empty() or anim_name.is_empty():
		_send_response({"error": "node_path and animation_name are required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	if not node is AnimationPlayer:
		_send_response({"error": "Node is not an AnimationPlayer: %s (is %s)" % [node_path, node.get_class()]})
		return

	var anim_player: AnimationPlayer = node as AnimationPlayer
	var anim: Animation = Animation.new()
	anim.length = float(params.get("length", 1.0))
	var loop_mode: int = int(params.get("loop_mode", 0))
	anim.loop_mode = loop_mode as Animation.LoopMode

	var tracks: Array = params.get("tracks", [])
	var track_count: int = 0
	for track_data in tracks:
		var track_type_str: String = track_data.get("type", "value")
		var track_path: String = track_data.get("path", "")
		if track_path.is_empty():
			continue

		var track_type: int = Animation.TYPE_VALUE
		match track_type_str:
			"value":
				track_type = Animation.TYPE_VALUE
			"method":
				track_type = Animation.TYPE_METHOD
			"bezier":
				track_type = Animation.TYPE_BEZIER
			"audio":
				track_type = Animation.TYPE_AUDIO

		var idx: int = anim.add_track(track_type)
		anim.track_set_path(idx, NodePath(track_path))

		var keys: Array = track_data.get("keys", [])
		for key_data in keys:
			var time: float = float(key_data.get("time", 0.0))
			match track_type:
				Animation.TYPE_VALUE:
					var value: Variant = _json_to_variant(key_data.get("value", null), key_data.get("type_hint", ""))
					anim.track_insert_key(idx, time, value)
					if key_data.has("transition"):
						var key_idx: int = anim.track_find_key(idx, time, Animation.FIND_MODE_APPROX)
						if key_idx >= 0:
							anim.track_set_key_transition(idx, key_idx, float(key_data["transition"]))
				Animation.TYPE_METHOD:
					var method_name: String = key_data.get("method", "")
					var args: Array = key_data.get("args", [])
					anim.track_insert_key(idx, time, {"method": method_name, "args": args})
				Animation.TYPE_BEZIER:
					var value: float = float(key_data.get("value", 0.0))
					anim.bezier_track_insert_key(idx, time, value)
				Animation.TYPE_AUDIO:
					var stream_path: String = key_data.get("stream", "")
					if not stream_path.is_empty():
						var stream: AudioStream = load(stream_path) as AudioStream
						if stream != null:
							anim.audio_track_insert_key(idx, time, stream)
		track_count += 1

	# Add to library (use default "" library if it exists, otherwise create it)
	var lib_name: String = params.get("library", "")
	var lib: AnimationLibrary = null
	if anim_player.has_animation_library(lib_name):
		lib = anim_player.get_animation_library(lib_name)
	else:
		lib = AnimationLibrary.new()
		anim_player.add_animation_library(lib_name, lib)
	lib.add_animation(anim_name, anim)

	_send_response({"success": true, "animation_name": anim_name, "length": anim.length, "loop_mode": loop_mode, "track_count": track_count})


# --- Serialize State ---
func _cmd_serialize_state(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "/root")
	var action: String = params.get("action", "save")
	var max_depth: int = int(params.get("max_depth", 5))

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	match action:
		"save":
			var state: Dictionary = _serialize_node(node, max_depth, 0)
			_send_response({"success": true, "action": "save", "state": state})
		"load":
			var data: Dictionary = params.get("data", {})
			if data.is_empty():
				_send_response({"error": "data is required for load action"})
				return
			var count: int = _deserialize_node(node, data)
			_send_response({"success": true, "action": "load", "restored_count": count})
		_:
			_send_response({"error": "Unknown serialize action: %s. Use save or load" % action})


func _serialize_node(node: Node, max_depth: int, depth: int) -> Dictionary:
	var result: Dictionary = {
		"class": node.get_class(),
		"name": node.name,
		"path": str(node.get_path()),
	}
	# Capture editor-visible properties
	var props: Dictionary = {}
	for prop in node.get_property_list():
		var prop_dict: Dictionary = prop
		if prop_dict.get("usage", 0) & PROPERTY_USAGE_STORAGE:
			var prop_name: String = prop_dict.get("name", "")
			if prop_name.is_empty() or prop_name.begins_with("_"):
				continue
			props[prop_name] = _variant_to_json(node.get(prop_name))
	result["properties"] = props

	if depth < max_depth:
		var children: Array = []
		for child in node.get_children():
			# Skip the MCP interaction server itself
			if child == self:
				continue
			children.append(_serialize_node(child, max_depth, depth + 1))
		result["children"] = children

	return result


func _deserialize_node(node: Node, data: Dictionary) -> int:
	var count: int = 0
	# Restore properties
	var props: Dictionary = data.get("properties", {})
	for prop_name in props:
		var value: Variant = _json_to_variant_for_property(node, prop_name, props[prop_name])
		node.set(prop_name, value)
	count += 1

	# Restore children
	var children_data: Array = data.get("children", [])
	for child_data in children_data:
		var child_name: String = child_data.get("name", "")
		var child: Node = null
		for c in node.get_children():
			if c.name == child_name:
				child = c
				break
		if child != null:
			count += _deserialize_node(child, child_data)
	return count


# --- Physics Body ---
func _cmd_physics_body(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	if node_path.is_empty():
		_send_response({"error": "node_path is required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	if not (node is PhysicsBody2D or node is PhysicsBody3D):
		_send_response({"error": "Node is not a PhysicsBody: %s (is %s)" % [node_path, node.get_class()]})
		return

	# Set common physics properties
	if params.has("gravity_scale") and node.get("gravity_scale") != null:
		node.set("gravity_scale", float(params["gravity_scale"]))
	if params.has("mass") and node.get("mass") != null:
		node.set("mass", float(params["mass"]))
	if params.has("freeze") and node.get("freeze") != null:
		node.set("freeze", bool(params["freeze"]))
	if params.has("sleeping") and node.get("sleeping") != null:
		node.set("sleeping", bool(params["sleeping"]))
	if params.has("linear_damp") and node.get("linear_damp") != null:
		node.set("linear_damp", float(params["linear_damp"]))
	if params.has("angular_damp") and node.get("angular_damp") != null:
		node.set("angular_damp", float(params["angular_damp"]))

	# Velocity (2D vs 3D)
	if params.has("linear_velocity"):
		var lv: Dictionary = params["linear_velocity"]
		if node is PhysicsBody3D:
			node.set("linear_velocity", Vector3(float(lv.get("x", 0)), float(lv.get("y", 0)), float(lv.get("z", 0))))
		else:
			node.set("linear_velocity", Vector2(float(lv.get("x", 0)), float(lv.get("y", 0))))
	if params.has("angular_velocity"):
		var av: Variant = params["angular_velocity"]
		if node is PhysicsBody3D and av is Dictionary:
			node.set("angular_velocity", Vector3(float(av.get("x", 0)), float(av.get("y", 0)), float(av.get("z", 0))))
		else:
			node.set("angular_velocity", float(av))

	# Physics material (friction, bounce)
	if params.has("friction") or params.has("bounce"):
		var phys_mat: PhysicsMaterial = node.get("physics_material_override") as PhysicsMaterial
		if phys_mat == null:
			phys_mat = PhysicsMaterial.new()
			node.set("physics_material_override", phys_mat)
		if params.has("friction"):
			phys_mat.friction = float(params["friction"])
		if params.has("bounce"):
			phys_mat.bounce = float(params["bounce"])

	# Build response
	var result: Dictionary = {"success": true, "node_path": node_path, "class": node.get_class()}
	if node.get("mass") != null:
		result["mass"] = node.get("mass")
	if node.get("gravity_scale") != null:
		result["gravity_scale"] = node.get("gravity_scale")
	if node.get("linear_velocity") != null:
		result["linear_velocity"] = _variant_to_json(node.get("linear_velocity"))
	if node.get("angular_velocity") != null:
		result["angular_velocity"] = _variant_to_json(node.get("angular_velocity"))
	_send_response(result)


# --- Create Joint ---
func _cmd_create_joint(params: Dictionary) -> void:
	var parent_path: String = params.get("parent_path", "")
	var joint_type: String = params.get("joint_type", "")
	if parent_path.is_empty() or joint_type.is_empty():
		_send_response({"error": "parent_path and joint_type are required"})
		return

	var parent: Node = get_tree().root.get_node_or_null(parent_path)
	if parent == null:
		_send_response({"error": "Parent node not found: %s" % parent_path})
		return

	var node_a: String = params.get("node_a_path", "")
	var node_b: String = params.get("node_b_path", "")
	var joint: Node = null

	match joint_type:
		"pin_2d":
			var j: PinJoint2D = PinJoint2D.new()
			if not node_a.is_empty():
				j.node_a = NodePath(node_a)
			if not node_b.is_empty():
				j.node_b = NodePath(node_b)
			if params.has("softness"):
				j.softness = float(params["softness"])
			joint = j
		"spring_2d":
			var j: DampedSpringJoint2D = DampedSpringJoint2D.new()
			if not node_a.is_empty():
				j.node_a = NodePath(node_a)
			if not node_b.is_empty():
				j.node_b = NodePath(node_b)
			if params.has("length"):
				j.length = float(params["length"])
			if params.has("rest_length"):
				j.rest_length = float(params["rest_length"])
			if params.has("stiffness"):
				j.stiffness = float(params["stiffness"])
			if params.has("damping"):
				j.damping = float(params["damping"])
			joint = j
		"groove_2d":
			var j: GrooveJoint2D = GrooveJoint2D.new()
			if not node_a.is_empty():
				j.node_a = NodePath(node_a)
			if not node_b.is_empty():
				j.node_b = NodePath(node_b)
			if params.has("length"):
				j.length = float(params["length"])
			if params.has("initial_offset"):
				j.initial_offset = float(params["initial_offset"])
			joint = j
		"pin_3d":
			var j: PinJoint3D = PinJoint3D.new()
			if not node_a.is_empty():
				j.node_a = NodePath(node_a)
			if not node_b.is_empty():
				j.node_b = NodePath(node_b)
			joint = j
		"hinge_3d":
			var j: HingeJoint3D = HingeJoint3D.new()
			if not node_a.is_empty():
				j.node_a = NodePath(node_a)
			if not node_b.is_empty():
				j.node_b = NodePath(node_b)
			joint = j
		"cone_3d":
			var j: ConeTwistJoint3D = ConeTwistJoint3D.new()
			if not node_a.is_empty():
				j.node_a = NodePath(node_a)
			if not node_b.is_empty():
				j.node_b = NodePath(node_b)
			joint = j
		"slider_3d":
			var j: SliderJoint3D = SliderJoint3D.new()
			if not node_a.is_empty():
				j.node_a = NodePath(node_a)
			if not node_b.is_empty():
				j.node_b = NodePath(node_b)
			joint = j
		_:
			_send_response({"error": "Unknown joint type: %s. Use pin_2d, spring_2d, groove_2d, pin_3d, hinge_3d, cone_3d, or slider_3d" % joint_type})
			return

	parent.add_child(joint)
	_send_response({"success": true, "joint_type": joint_type, "name": joint.name, "path": str(joint.get_path())})


# --- Bone Pose ---
func _cmd_bone_pose(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var action: String = params.get("action", "list")
	if node_path.is_empty():
		_send_response({"error": "node_path is required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	if not node is Skeleton3D:
		_send_response({"error": "Node is not a Skeleton3D: %s (is %s)" % [node_path, node.get_class()]})
		return

	var skel: Skeleton3D = node as Skeleton3D

	match action:
		"list":
			var bones: Array = []
			for i in skel.get_bone_count():
				bones.append({"index": i, "name": skel.get_bone_name(i), "parent": skel.get_bone_parent(i)})
			_send_response({"success": true, "action": "list", "bone_count": skel.get_bone_count(), "bones": bones})
		"get":
			var bone_idx: int = _resolve_bone_index(skel, params)
			if bone_idx < 0:
				_send_response({"error": "Bone not found"})
				return
			_send_response({
				"success": true, "action": "get", "bone_index": bone_idx,
				"bone_name": skel.get_bone_name(bone_idx),
				"position": _variant_to_json(skel.get_bone_pose_position(bone_idx)),
				"rotation": _variant_to_json(skel.get_bone_pose_rotation(bone_idx)),
				"scale": _variant_to_json(skel.get_bone_pose_scale(bone_idx))
			})
		"set":
			var bone_idx: int = _resolve_bone_index(skel, params)
			if bone_idx < 0:
				_send_response({"error": "Bone not found"})
				return
			if params.has("position"):
				var p: Dictionary = params["position"]
				skel.set_bone_pose_position(bone_idx, Vector3(float(p.get("x", 0)), float(p.get("y", 0)), float(p.get("z", 0))))
			if params.has("rotation"):
				var r: Dictionary = params["rotation"]
				skel.set_bone_pose_rotation(bone_idx, Quaternion(float(r.get("x", 0)), float(r.get("y", 0)), float(r.get("z", 0)), float(r.get("w", 1))))
			if params.has("scale"):
				var s: Dictionary = params["scale"]
				skel.set_bone_pose_scale(bone_idx, Vector3(float(s.get("x", 1)), float(s.get("y", 1)), float(s.get("z", 1))))
			_send_response({"success": true, "action": "set", "bone_index": bone_idx, "bone_name": skel.get_bone_name(bone_idx)})
		_:
			_send_response({"error": "Unknown bone action: %s. Use list, get, or set" % action})


func _resolve_bone_index(skel: Skeleton3D, params: Dictionary) -> int:
	if params.has("bone_index"):
		return int(params["bone_index"])
	if params.has("bone_name"):
		return skel.find_bone(params["bone_name"])
	return -1


# --- UI Theme ---
func _cmd_ui_theme(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	if node_path.is_empty():
		_send_response({"error": "node_path is required"})
		return

	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return

	if not node is Control:
		_send_response({"error": "Node is not a Control: %s (is %s)" % [node_path, node.get_class()]})
		return

	var ctrl: Control = node as Control
	var overrides: Dictionary = params.get("overrides", {})
	var applied: Array = []
	# overrides 是**分组**字典，不是扁平的「属性名: 值」。传 {"font_size": 28}
	# 这种扁平写法过去会被三个分组全部漏掉，却仍然返回 success:true——和
	# eval 静默返回 null 是同一类问题。现在记录被忽略的顶层键，且空 applied
	# 一律视为失败。
	var known_groups: Array = ["colors", "constants", "fontSizes", "font_sizes"]
	var ignored: Array = []
	for key in overrides.keys():
		if not known_groups.has(str(key)):
			ignored.append(str(key))

	# Color overrides
	var colors: Dictionary = overrides.get("colors", {})
	for name in colors:
		var c: Dictionary = colors[name]
		ctrl.add_theme_color_override(name, Color(float(c.get("r", 0)), float(c.get("g", 0)), float(c.get("b", 0)), float(c.get("a", 1))))
		applied.append("color:" + name)

	# Constant overrides
	var constants: Dictionary = overrides.get("constants", {})
	for name in constants:
		ctrl.add_theme_constant_override(name, int(constants[name]))
		applied.append("constant:" + name)

	# Font size overrides
	var font_sizes: Dictionary = overrides.get("fontSizes", overrides.get("font_sizes", {}))
	for name in font_sizes:
		ctrl.add_theme_font_size_override(name, int(font_sizes[name]))
		applied.append("font_size:" + name)

	if applied.is_empty():
		_send_response({
			"success": false,
			"node_path": node_path,
			"applied": applied,
			"ignored": ignored,
			"error": "No theme override was applied.",
			"hint": "overrides takes named groups, not flat properties: {\"colors\": {name: {r,g,b,a}}}, {\"constants\": {name: int}}, {\"fontSizes\": {name: int}}. To set a label's size use {\"fontSizes\": {\"font_size\": 28}}, not {\"font_size\": 28}.",
			"groups": known_groups,
		})
		return
	var payload: Dictionary = {"success": true, "node_path": node_path, "applied": applied}
	if not ignored.is_empty():
		payload["ignored"] = ignored
		payload["note"] = "The keys in `ignored` are not override groups and were skipped; see `groups`."
		payload["groups"] = known_groups
	_send_response(payload)


# --- Viewport ---
func _cmd_viewport(params: Dictionary) -> void:
	# 没有显式 action 时**绝不**默认创建：曾经默认 create，导致不带参数的
	# 一次探测就在场景树里留下一个 @SubViewportContainer 节点。
	var action: String = params.get("action", "")
	if action.is_empty():
		_send_response({"error": "action is required: create, configure, or get", "actions": ["create", "configure", "get"]})
		return

	match action:
		"create":
			var parent_path: String = params.get("parent_path", "/root")
			var parent: Node = get_tree().root.get_node_or_null(parent_path)
			if parent == null:
				_send_response({"error": "Parent node not found: %s" % parent_path})
				return
			var viewport: SubViewport = SubViewport.new()
			if params.has("width") and params.has("height"):
				viewport.size = Vector2i(int(params["width"]), int(params["height"]))
			if params.has("transparent_bg"):
				viewport.transparent_bg = bool(params["transparent_bg"])
			if params.has("msaa"):
				viewport.msaa_2d = int(params["msaa"]) as Viewport.MSAA
				viewport.msaa_3d = int(params["msaa"]) as Viewport.MSAA
			if params.has("name") and params["name"] is String and not (params["name"] as String).is_empty():
				viewport.name = params["name"]
			var container: SubViewportContainer = SubViewportContainer.new()
			container.add_child(viewport)
			parent.add_child(container)
			_send_response({"success": true, "action": "create", "viewport_path": str(viewport.get_path()), "container_path": str(container.get_path()), "size": _variant_to_json(viewport.size)})
		"configure":
			var node_path: String = params.get("node_path", "")
			if node_path.is_empty():
				_send_response({"error": "node_path is required for configure"})
				return
			var vp: Node = get_tree().root.get_node_or_null(node_path)
			if vp == null or not vp is SubViewport:
				_send_response({"error": "SubViewport not found: %s" % node_path})
				return
			var sv: SubViewport = vp as SubViewport
			if params.has("width") and params.has("height"):
				sv.size = Vector2i(int(params["width"]), int(params["height"]))
			if params.has("transparent_bg"):
				sv.transparent_bg = bool(params["transparent_bg"])
			if params.has("msaa"):
				sv.msaa_2d = int(params["msaa"]) as Viewport.MSAA
				sv.msaa_3d = int(params["msaa"]) as Viewport.MSAA
			_send_response({"success": true, "action": "configure", "size": _variant_to_json(sv.size), "transparent_bg": sv.transparent_bg})
		"get":
			var node_path: String = params.get("node_path", "")
			if node_path.is_empty():
				_send_response({"error": "node_path is required for get"})
				return
			var vp: Node = get_tree().root.get_node_or_null(node_path)
			if vp == null or not vp is SubViewport:
				_send_response({"error": "SubViewport not found: %s" % node_path})
				return
			var sv: SubViewport = vp as SubViewport
			_send_response({"success": true, "action": "get", "size": _variant_to_json(sv.size), "transparent_bg": sv.transparent_bg, "msaa_2d": sv.msaa_2d, "msaa_3d": sv.msaa_3d})
		_:
			_send_response({"error": "Unknown viewport action: %s. Use create, configure, or get" % action})


# --- Debug Draw ---
var _debug_draw_node: Node = null
var _debug_meshes: Array = []

# --- Color parameter parsing ---
# 接受 {"r","g","b","a"}（0..1）、[r,g,b] 数组，或 "#rrggbb"/"rrggbb" 字符串。
# 返回 {"ok": true, "color": Color} 或 {"ok": false, "error": String}。
# 存在的理由：以前直接把 params["color"] 赋给 Dictionary，传字符串会触发
# 类型断言错误、函数在 _send_response 之前中止，客户端只看到 timeout。
func _parse_color_param(value: Variant) -> Dictionary:
	if value == null:
		return {"ok": true, "color": Color(1, 0, 0, 1)}
	if value is Color:
		return {"ok": true, "color": value}
	if value is Dictionary:
		var d: Dictionary = value
		return {"ok": true, "color": Color(float(d.get("r", 1)), float(d.get("g", 0)), float(d.get("b", 0)), float(d.get("a", 1)))}
	if value is Array:
		var a: Array = value
		if a.size() < 3:
			return {"ok": false, "error": "color array needs at least [r, g, b]"}
		return {"ok": true, "color": Color(float(a[0]), float(a[1]), float(a[2]), float(a[3]) if a.size() > 3 else 1.0)}
	if value is String:
		var s: String = (value as String).strip_edges().trim_prefix("#")
		if s.length() != 6 and s.length() != 8:
			return {"ok": false, "error": "color string must be 6 or 8 hex digits, got \"%s\"" % value}
		return {"ok": true, "color": Color.html(s)}
	return {"ok": false, "error": "unsupported color type: %s" % type_string(typeof(value))}


func _cmd_debug_draw(params: Dictionary) -> void:
	var action: String = params.get("action", "line")
	# 显式解析并给出可读错误，绝不静默超时。
	var parsed_color: Dictionary = _parse_color_param(params.get("color", null))
	if not parsed_color["ok"]:
		_send_response({"error": parsed_color["error"], "hint": "color accepts {\"r\",\"g\",\"b\",\"a\"} in 0..1, [r,g,b], or a hex string like \"#ff0000\""})
		return
	var color: Color = parsed_color["color"]
	var duration: int = int(params.get("duration", 0))

	if action == "clear":
		_clear_debug_draw()
		_send_response({"success": true, "action": "clear"})
		return

	# Ensure we have a debug draw parent
	if _debug_draw_node == null or not is_instance_valid(_debug_draw_node):
		_debug_draw_node = Node3D.new()
		_debug_draw_node.name = "_McpDebugDraw"
		get_tree().root.add_child(_debug_draw_node)

	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if color.a < 1.0 else BaseMaterial3D.TRANSPARENCY_DISABLED

	match action:
		"line":
			var from_dict: Dictionary = params.get("from", {})
			var to_dict: Dictionary = params.get("to", {})
			var from_pos: Vector3 = Vector3(float(from_dict.get("x", 0)), float(from_dict.get("y", 0)), float(from_dict.get("z", 0)))
			var to_pos: Vector3 = Vector3(float(to_dict.get("x", 0)), float(to_dict.get("y", 0)), float(to_dict.get("z", 0)))
			var im: ImmediateMesh = ImmediateMesh.new()
			im.surface_begin(Mesh.PRIMITIVE_LINES, mat)
			im.surface_add_vertex(from_pos)
			im.surface_add_vertex(to_pos)
			im.surface_end()
			var mi: MeshInstance3D = MeshInstance3D.new()
			mi.mesh = im
			_debug_draw_node.add_child(mi)
			_debug_meshes.append({"node": mi, "frames_left": duration})
			_send_response({"success": true, "action": "line"})
		"sphere":
			var center_dict: Dictionary = params.get("center", {})
			var center: Vector3 = Vector3(float(center_dict.get("x", 0)), float(center_dict.get("y", 0)), float(center_dict.get("z", 0)))
			var radius: float = float(params.get("radius", 0.5))
			var sphere_mesh: SphereMesh = SphereMesh.new()
			sphere_mesh.radius = radius
			sphere_mesh.height = radius * 2.0
			sphere_mesh.material = mat
			var mi: MeshInstance3D = MeshInstance3D.new()
			mi.mesh = sphere_mesh
			mi.global_position = center
			_debug_draw_node.add_child(mi)
			_debug_meshes.append({"node": mi, "frames_left": duration})
			_send_response({"success": true, "action": "sphere"})
		"box":
			var center_dict: Dictionary = params.get("center", {})
			var center: Vector3 = Vector3(float(center_dict.get("x", 0)), float(center_dict.get("y", 0)), float(center_dict.get("z", 0)))
			var size_dict: Dictionary = params.get("size", {"x": 1, "y": 1, "z": 1})
			var box_size: Vector3 = Vector3(float(size_dict.get("x", 1)), float(size_dict.get("y", 1)), float(size_dict.get("z", 1)))
			var box_mesh: BoxMesh = BoxMesh.new()
			box_mesh.size = box_size
			box_mesh.material = mat
			var mi: MeshInstance3D = MeshInstance3D.new()
			mi.mesh = box_mesh
			mi.global_position = center
			_debug_draw_node.add_child(mi)
			_debug_meshes.append({"node": mi, "frames_left": duration})
			_send_response({"success": true, "action": "box"})
		_:
			_send_response({"error": "Unknown debug draw action: %s. Use line, sphere, box, or clear" % action})


func _clear_debug_draw() -> void:
	for entry in _debug_meshes:
		if is_instance_valid(entry["node"]):
			entry["node"].queue_free()
	_debug_meshes.clear()
	if _debug_draw_node != null and is_instance_valid(_debug_draw_node):
		_debug_draw_node.queue_free()
		_debug_draw_node = null


# ==========================================================================
# Batch 1: Networking + Input + System + Signals + Script
# ==========================================================================

## @note status_code 0 means no response arrived (refused, DNS failure, timeout) and success is false; HTTP 4xx/5xx still return a positive status_code and success true.
func _cmd_http_request(params: Dictionary) -> void:
	var url: String = params.get("url", "")
	if url.is_empty():
		_send_response({"error": "url is required"})
		return
	var method_str: String = params.get("method", "GET").to_upper()
	var http: HTTPRequest = HTTPRequest.new()
	http.timeout = float(params.get("timeout", 30))
	add_child(http)
	var headers: PackedStringArray = PackedStringArray()
	if params.has("headers"):
		var h: Dictionary = params["headers"]
		for k in h:
			headers.append("%s: %s" % [k, str(h[k])])
	var method_enum: int = HTTPClient.METHOD_GET
	match method_str:
		"POST": method_enum = HTTPClient.METHOD_POST
		"PUT": method_enum = HTTPClient.METHOD_PUT
		"DELETE": method_enum = HTTPClient.METHOD_DELETE
	var body: String = params.get("body", "")
	var err: int = http.request(url, headers, method_enum, body)
	if err != OK:
		http.queue_free()
		_send_response({"error": "HTTP request failed to start: %d" % err})
		return
	var result: Array = await http.request_completed
	http.queue_free()
	var result_code: int = int(result[0])
	var status_code: int = int(result[1])
	var body_text: String = result[3].get_string_from_utf8()
	var payload: Dictionary = {
		"status_code": status_code,
		"body": body_text,
		"request_result": _http_result_name(result_code),
	}
	if status_code > 0:
		payload["success"] = true
	else:
		# status_code 0 = 根本没拿到 HTTP 响应（连接被拒、DNS 失败、TLS 握手
		# 失败或超时）。旧实现照样回 success:true，调用方无法区分"200 但空体"
		# 和"压根没连上"。注意：HTTP 4xx/5xx 仍是正数状态码，属于"成功拿到
		# 了响应"，success 保持 true。
		payload["success"] = false
		payload["error"] = "No HTTP response: " + _http_result_name(result_code)
		payload["hint"] = "status_code 0 means the request never produced a response. Check the scheme, host and port, and network reachability. HTTP 4xx/5xx still return a positive status_code."
	_send_response(payload)


## HTTPRequest.Result 的可读名，用于把 status_code 0 的原因说清楚。
func _http_result_name(code: int) -> String:
	match code:
		HTTPRequest.RESULT_SUCCESS: return "success"
		HTTPRequest.RESULT_CHUNKED_BODY_SIZE_MISMATCH: return "chunked_body_size_mismatch"
		HTTPRequest.RESULT_CANT_CONNECT: return "cant_connect"
		HTTPRequest.RESULT_CANT_RESOLVE: return "cant_resolve"
		HTTPRequest.RESULT_CONNECTION_ERROR: return "connection_error"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR: return "tls_handshake_error"
		HTTPRequest.RESULT_NO_RESPONSE: return "no_response"
		HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED: return "body_size_limit_exceeded"
		HTTPRequest.RESULT_BODY_DECOMPRESS_FAILED: return "body_decompress_failed"
		HTTPRequest.RESULT_REQUEST_FAILED: return "request_failed"
		HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN: return "download_file_cant_open"
		HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR: return "download_file_write_error"
		HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED: return "redirect_limit_reached"
		HTTPRequest.RESULT_TIMEOUT: return "timeout"
		_: return "unknown(%d)" % code


var _websocket: WebSocketPeer = null

## @note connect succeeds only once the handshake reaches OPEN; on failure it returns connected:false plus the state.
func _cmd_websocket(params: Dictionary) -> void:
	var action: String = params.get("action", "")
	match action:
		"connect":
			var url: String = params.get("url", "")
			if url.is_empty():
				_send_response({"error": "url is required for connect"})
				return
			_websocket = WebSocketPeer.new()
			var err: int = _websocket.connect_to_url(url)
			if err != OK:
				_send_response({"success": false, "connected": false, "action": "connect", "url": url, "error": "WebSocket connect failed to start: %d" % err})
				_websocket = null
				return
			# connect_to_url 返回 OK 只表示**开始**握手。必须 poll 到 OPEN 才算
			# 连上——旧实现直接回 success:true，连接被拒时也如此，调用方还得再
			# 查一次 status 才发现是 CLOSED。
			var timeout_ms: int = int(float(params.get("timeout", 5)) * 1000.0)
			var deadline: int = Time.get_ticks_msec() + timeout_ms
			var state: int = _websocket.get_ready_state()
			while state == WebSocketPeer.STATE_CONNECTING and Time.get_ticks_msec() < deadline:
				await get_tree().process_frame
				_websocket.poll()
				state = _websocket.get_ready_state()
			if state != WebSocketPeer.STATE_OPEN:
				_send_response({
					"success": false,
					"action": "connect",
					"url": url,
					"connected": false,
					"state": _websocket_state_name(state),
					"error": "WebSocket handshake did not reach OPEN within %d ms" % timeout_ms,
					"hint": "The peer never opened. Check that a server is listening on that host/port and that it speaks WebSocket (not plain HTTP).",
				})
				_websocket = null
				return
			_send_response({"success": true, "action": "connect", "url": url, "connected": true, "state": "open"})
		"disconnect":
			if _websocket != null:
				_websocket.close()
				_websocket = null
			_send_response({"success": true, "action": "disconnect"})
		"send":
			if _websocket == null:
				_send_response({"error": "No WebSocket connection"})
				return
			_websocket.poll()
			var msg: String = params.get("message", "")
			_websocket.send_text(msg)
			_send_response({"success": true, "action": "send"})
		"status":
			if _websocket == null:
				_send_response({"success": true, "status": "disconnected", "connected": false})
				return
			_websocket.poll()
			var st: int = _websocket.get_ready_state()
			_send_response({
				"success": true,
				"status": st,
				"state": _websocket_state_name(st),
				"connected": st == WebSocketPeer.STATE_OPEN,
			})
		_:
			_unknown_action("websocket", action)


## WebSocketPeer.ReadyState 的可读名。
func _websocket_state_name(state: int) -> String:
	match state:
		WebSocketPeer.STATE_OPEN: return "open"
		WebSocketPeer.STATE_CONNECTING: return "connecting"
		WebSocketPeer.STATE_CLOSING: return "closing"
		WebSocketPeer.STATE_CLOSED: return "closed"
		_: return "unknown(%d)" % state


func _cmd_multiplayer(params: Dictionary) -> void:
	var action: String = params.get("action", "")
	match action:
		"create_server":
			var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
			var port: int = int(params.get("port", 7000))
			var max_cl: int = int(params.get("max_clients", 32))
			var err: int = peer.create_server(port, max_cl)
			if err != OK:
				_send_response({"error": "Failed to create server: %d" % err})
				return
			multiplayer.multiplayer_peer = peer
			_send_response({"success": true, "action": "create_server", "port": port})
		"create_client":
			var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
			var address: String = params.get("address", "127.0.0.1")
			var port: int = int(params.get("port", 7000))
			var err: int = peer.create_client(address, port)
			if err != OK:
				_send_response({"error": "Failed to create client: %d" % err})
				return
			multiplayer.multiplayer_peer = peer
			_send_response({"success": true, "action": "create_client", "address": address, "port": port})
		"disconnect":
			multiplayer.multiplayer_peer = null
			_send_response({"success": true, "action": "disconnect"})
		"status":
			var peer = multiplayer.multiplayer_peer
			if peer == null:
				_send_response({"success": true, "connected": false})
				return
			_send_response({"success": true, "connected": true, "unique_id": multiplayer.get_unique_id(), "is_server": multiplayer.is_server()})
		_:
			_unknown_action("multiplayer", action)


func _cmd_rpc(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	var action: String = params.get("action", "call")
	var method: String = params.get("method", "")
	if method.is_empty():
		_send_response({"error": "method is required"})
		return
	if action == "call":
		var args: Array = params.get("args", [])
		node.rpc(method, args)
		_send_response({"success": true, "action": "call", "method": method})
	elif action == "configure":
		var config: Dictionary = {}
		if params.has("mode"):
			var m: Variant = params["mode"]
			if m is String:
				match (m as String).to_lower():
					"any_peer": config["rpc_mode"] = MultiplayerAPI.RPC_MODE_ANY_PEER
					"authority": config["rpc_mode"] = MultiplayerAPI.RPC_MODE_AUTHORITY
			else:
				config["rpc_mode"] = int(m)
		if params.has("sync"):
			var sync_val: Variant = params["sync"]
			if sync_val is String:
				config["call_local"] = (sync_val as String).to_lower() == "call_local"
			else:
				config["call_local"] = bool(sync_val)
		if params.has("channel"):
			config["channel"] = int(params["channel"])
		node.rpc_config(method, config)
		_send_response({"success": true, "action": "configure", "method": method, "config": config})
	else:
		_unknown_action("rpc", action)


func _cmd_touch(params: Dictionary) -> void:
	var action: String = params.get("action", "press")
	var x: float = float(params.get("x", 0))
	var y: float = float(params.get("y", 0))
	var idx: int = int(params.get("index", 0))
	match action:
		"press":
			var ev: InputEventScreenTouch = InputEventScreenTouch.new()
			ev.index = idx
			ev.position = Vector2(x, y)
			ev.pressed = true
			Input.parse_input_event(ev)
			await get_tree().process_frame
			_send_response({"success": true, "action": "press", "x": x, "y": y})
		"release":
			var ev: InputEventScreenTouch = InputEventScreenTouch.new()
			ev.index = idx
			ev.position = Vector2(x, y)
			ev.pressed = false
			Input.parse_input_event(ev)
			await get_tree().process_frame
			_send_response({"success": true, "action": "release", "x": x, "y": y})
		"drag":
			var to_x: float = float(params.get("to_x", x))
			var to_y: float = float(params.get("to_y", y))
			var steps: int = int(params.get("steps", 10))
			var press_ev: InputEventScreenTouch = InputEventScreenTouch.new()
			press_ev.index = idx
			press_ev.position = Vector2(x, y)
			press_ev.pressed = true
			Input.parse_input_event(press_ev)
			for i in range(steps):
				var t: float = float(i + 1) / float(steps)
				var drag_ev: InputEventScreenDrag = InputEventScreenDrag.new()
				drag_ev.index = idx
				drag_ev.position = Vector2(lerp(x, to_x, t), lerp(y, to_y, t))
				Input.parse_input_event(drag_ev)
				await get_tree().process_frame
			var rel_ev: InputEventScreenTouch = InputEventScreenTouch.new()
			rel_ev.index = idx
			rel_ev.position = Vector2(to_x, to_y)
			rel_ev.pressed = false
			Input.parse_input_event(rel_ev)
			await get_tree().process_frame
			_send_response({"success": true, "action": "drag", "from": {"x": x, "y": y}, "to": {"x": to_x, "y": to_y}})
		_:
			_unknown_action("touch", action)


func _cmd_input_state(params: Dictionary) -> void:
	var action: String = params.get("action", "query")
	match action:
		"query":
			var mouse_pos: Vector2 = get_viewport().get_mouse_position()
			var joypads: Array = Input.get_connected_joypads()
			_send_response({"success": true, "mouse_position": {"x": mouse_pos.x, "y": mouse_pos.y}, "connected_joypads": joypads.size()})
		"warp_mouse":
			var pos: Vector2 = Vector2(float(params.get("x", 0)), float(params.get("y", 0)))
			Input.warp_mouse(pos)
			_send_response({"success": true, "action": "warp_mouse", "position": {"x": pos.x, "y": pos.y}})
		"set_mouse_mode":
			var mode_str: String = params.get("mouse_mode", "visible")
			var mode_val: int = Input.MOUSE_MODE_VISIBLE
			match mode_str:
				"hidden": mode_val = Input.MOUSE_MODE_HIDDEN
				"captured": mode_val = Input.MOUSE_MODE_CAPTURED
				"confined": mode_val = Input.MOUSE_MODE_CONFINED
			Input.mouse_mode = mode_val
			_send_response({"success": true, "action": "set_mouse_mode", "mode": mode_str})
		_:
			_unknown_action("input_state", action)


func _cmd_input_action(params: Dictionary) -> void:
	var action: String = params.get("action", "")
	match action:
		"set_strength":
			var action_name: String = params.get("action_name", "")
			var strength: float = float(params.get("strength", 1.0))
			Input.action_press(action_name, strength)
			_send_response({"success": true, "action": "set_strength", "action_name": action_name, "strength": strength})
		"add_action":
			var action_name: String = params.get("action_name", "")
			if not InputMap.has_action(action_name):
				InputMap.add_action(action_name)
			if params.has("key"):
				var ev: InputEventKey = InputEventKey.new()
				ev.keycode = OS.find_keycode_from_string(params["key"])
				InputMap.action_add_event(action_name, ev)
			_send_response({"success": true, "action": "add_action", "action_name": action_name})
		"remove_action":
			var action_name: String = params.get("action_name", "")
			if InputMap.has_action(action_name):
				InputMap.erase_action(action_name)
			_send_response({"success": true, "action": "remove_action", "action_name": action_name})
		"list":
			var actions: Array = InputMap.get_actions()
			_send_response({"success": true, "actions": actions})
		_:
			_unknown_action("input_action", action)


func _cmd_list_signals(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	var signals: Array = []
	for sig in node.get_signal_list():
		var connections: Array = []
		for conn in node.get_signal_connection_list(sig["name"]):
			connections.append({"callable": str(conn["callable"]), "flags": conn["flags"]})
		signals.append({"name": sig["name"], "args": str(sig["args"]), "connections": connections})
	_send_response({"success": true, "node_path": node_path, "signals": signals})


## @note Two-step: this call registers a listener and returns {pending, token}; send whatever triggers the signal, then poll with await_signal_poll. It does not block. Optional pause_on_emit:true pauses the tree the moment the signal fires (before any poll), so step_frames/capture_sequence can freeze that exact frame; add freeze:{root_path:...} (or node_paths/particles/tweens, requires pause_on_emit) to also mask PROCESS_MODE_ALWAYS/WHEN_PAUSED nodes. Poll returns freeze:{success, overrides, ...} with the pause result; release with pause_game action:"resume".
func _cmd_await_signal(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var signal_name: String = params.get("signal_name", "")
	var timeout: float = float(params.get("timeout", 10))
	var pause_on_emit: bool = bool(params.get("pause_on_emit", false))
	var freeze_raw: Variant = params.get("freeze", null)
	if freeze_raw != null:
		if not pause_on_emit or not (freeze_raw is Dictionary):
			_send_response({"error": "Use pause_on_emit:true and a valid freeze scope object"})
			return
		var fcfg: Dictionary = freeze_raw
		if _freeze_active:
			_send_response({"error": "A freeze is already active"})
			return
		if not fcfg.is_empty():
			var fr_reason: String = _freeze_validate(fcfg)
			if fr_reason != "":
				_send_response({"error": fr_reason})
				return
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	if not node.has_signal(signal_name):
		_send_response({"error": "Signal not found: %s on %s" % [signal_name, node_path]})
		return

	# 注册后立即返回，绝不在这里等待（见 _signal_waiters 的说明）。
	var token: String = "ws%d" % Time.get_ticks_usec()
	var waiter: Dictionary = {
		"node": node,
		"signal_name": signal_name,
		"deadline": Time.get_ticks_msec() / 1000.0 + maxf(timeout, 0.05),
		"done": false,
		"received": false,
		"args": [],
		"pause_on_emit": pause_on_emit,
	}
	# 回调必须**接受任意个实参**：用 `func()`（arity 0）连接带参信号时，
	# Godot 在 emit 期按实参个数匹配不到可调用体，回调整体不执行——而且
	# 这个错误在 emit 期被吞掉，表现只是 poll 永远 pending，极难排查。
	# 给形参默认值即可吃掉 0..4 个实参（超过 4 个的信号会触发但只带回前 4 个）。
	# 注：GDScript 的 lambda 不支持 `func(...args)` 可变参数，只能这样写。
	var freeze_cfg: Dictionary = freeze_raw if freeze_raw is Dictionary else {}
	var cb: Callable = func(_a = null, _b = null, _c = null, _d = null):
		waiter["done"] = true
		waiter["received"] = true
		var raw: Array = [_a, _b, _c, _d]
		# 裁掉尾部填充的 null，让 1 参信号回 [6] 而不是 [6, null, null, null]。
		# 代价：信号本身传 null 作最后一个实参时会被裁掉。
		while raw.size() > 0 and raw[raw.size() - 1] == null:
			raw.pop_back()
		waiter["args"] = raw
		_profile_record_event("signal", signal_name)
		if pause_on_emit:
			if not freeze_cfg.is_empty() and not _freeze_active:
				var fres: Dictionary = _freeze_begin(freeze_cfg)
				waiter["freeze"] = fres
				if fres.has("error"):
					get_tree().paused = true
			else:
				get_tree().paused = true
	node.connect(signal_name, cb, CONNECT_ONE_SHOT)
	waiter["cb"] = cb
	_signal_waiters[token] = waiter
	_send_response({
		"success": true,
		"signal_name": signal_name,
		"pending": true,
		"token": token,
		"timeout": timeout,
		"pause_on_emit": pause_on_emit,
	})


func _cmd_await_signal_poll(params: Dictionary) -> void:
	var token: String = params.get("token", "")
	if token.is_empty():
		_send_response({"error": "token is required"})
		return
	if not _signal_waiters.has(token):
		# 已取回、已清理，或 token 从来没存在过——都不是错误。
		_send_response({"success": true, "pending": false, "received": false, "expired": true,
			"note": "unknown or already-collected token; start a new await_signal if you still need the signal"})
		return
	var waiter: Dictionary = _signal_waiters[token]
	var now: float = Time.get_ticks_msec() / 1000.0
	if waiter["done"]:
		var received: bool = waiter["received"]
		var sname: String = waiter["signal_name"]
		# 把信号实参一并回给调用方：拿不到参数的话 await_signal 只能当存在性
		# 探测器用，价值大打折扣。
		var json_args: Array = []
		for one in waiter.get("args", []):
			json_args.append(_variant_to_json(one))
		var poll_payload: Dictionary = {"success": true, "pending": false, "received": received, "signal_name": sname, "args": json_args}
		if waiter.has("freeze"):
			poll_payload["freeze"] = waiter["freeze"]
			if waiter["freeze"] is Dictionary and (waiter["freeze"] as Dictionary).has("error"):
				poll_payload["success"] = false
				poll_payload["error"] = (waiter["freeze"] as Dictionary)["error"]
		_finish_waiter(token, waiter)
		_send_response(poll_payload)
		return
	if now >= float(waiter["deadline"]):
		var sname2: String = waiter["signal_name"]
		_finish_waiter(token, waiter)
		_send_response({"success": true, "pending": false, "received": false, "timeout": true, "signal_name": sname2})
		return
	_send_response({"success": true, "pending": true, "received": false})


# 断开信号并丢弃 waiter。节点已被 free、信号已触发、或已超时都走这里。
func _finish_waiter(token: String, waiter: Dictionary) -> void:
	var node: Node = waiter.get("node", null)
	var cb: Callable = waiter.get("cb", Callable())
	if node != null and is_instance_valid(node) and cb.is_valid():
		var sname: String = waiter["signal_name"]
		if node.is_connected(sname, cb):
			node.disconnect(sname, cb)
	_signal_waiters.erase(token)


# 兜底清理：客户端可能注册后就放弃轮询（超时/取消/断线），
# 这时只能靠这里回收，否则回调与节点引用会一直挂着。
func _reap_waiters() -> void:
	if _signal_waiters.is_empty():
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	for tk in _signal_waiters.keys():
		var w: Dictionary = _signal_waiters[tk]
		var node: Node = w.get("node", null)
		var alive: bool = node != null and is_instance_valid(node)
		if not alive or now >= float(w["deadline"]):
			_finish_waiter(tk, w)


func _cmd_script(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	var action: String = params.get("action", "get_source")
	match action:
		"get_source":
			var s = node.get_script()
			if s == null:
				_send_response({"success": true, "has_script": false})
				return
			_send_response({"success": true, "has_script": true, "source": s.source_code if s is GDScript else "", "path": s.resource_path})
		"attach":
			var source: String = params.get("source", "")
			if source.is_empty():
				_send_response({"error": "source is required for attach"})
				return
			if _local_debugger:
				_send_response({"error": EVAL_DEBUGGER_REFUSAL, "diagnosis": "debugger-trap", "next": "restart without debug:true, or run a script with godot_run_headless --script"})
				return
			var s: GDScript = GDScript.new()
			s.source_code = source
			var err: int = s.reload()
			if err != OK:
				_send_response({"error": "Script compile error: %d" % err})
				return
			node.set_script(s)
			_send_response({"success": true, "action": "attach", "node_path": node_path})
		"detach":
			node.set_script(null)
			_send_response({"success": true, "action": "detach", "node_path": node_path})
		_:
			_unknown_action("script", action)


func _cmd_window(params: Dictionary) -> void:
	var action: String = params.get("action", "get")
	var win: Window = get_tree().root
	if action == "get":
		_send_response({"success": true, "size": {"x": win.size.x, "y": win.size.y}, "position": {"x": win.position.x, "y": win.position.y}, "fullscreen": win.mode == Window.MODE_FULLSCREEN, "borderless": win.borderless, "title": win.title})
		return
	if params.has("width") and params.has("height"):
		win.size = Vector2i(int(params["width"]), int(params["height"]))
	if params.has("fullscreen"):
		win.mode = Window.MODE_FULLSCREEN if bool(params["fullscreen"]) else Window.MODE_WINDOWED
	if params.has("borderless"):
		win.borderless = bool(params["borderless"])
	if params.has("title"):
		win.title = str(params["title"])
	if params.has("position"):
		var p: Dictionary = params["position"]
		win.position = Vector2i(int(p.get("x", 0)), int(p.get("y", 0)))
	if params.has("vsync"):
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if bool(params["vsync"]) else DisplayServer.VSYNC_DISABLED)
	_send_response({"success": true, "action": "set", "size": {"x": win.size.x, "y": win.size.y}})


func _cmd_os_info() -> void:
	var screen_size: Vector2i = DisplayServer.screen_get_size()
	_send_response({"success": true, "os_name": OS.get_name(), "locale": OS.get_locale(), "screen_size": {"x": screen_size.x, "y": screen_size.y}, "video_adapter": RenderingServer.get_video_adapter_name(), "processor_count": OS.get_processor_count()})


func _cmd_time_scale(params: Dictionary) -> void:
	var action: String = params.get("action", "get")
	if action == "set":
		Engine.time_scale = float(params.get("time_scale", 1.0))
	_send_response({"success": true, "time_scale": Engine.time_scale, "ticks_msec": Time.get_ticks_msec(), "fps": Engine.get_frames_per_second()})


func _cmd_process_mode(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	var mode_str: String = params.get("mode", "inherit")
	var mode_val: int = Node.PROCESS_MODE_INHERIT
	match mode_str:
		"pausable": mode_val = Node.PROCESS_MODE_PAUSABLE
		"when_paused": mode_val = Node.PROCESS_MODE_WHEN_PAUSED
		"always": mode_val = Node.PROCESS_MODE_ALWAYS
		"disabled": mode_val = Node.PROCESS_MODE_DISABLED
	node.process_mode = mode_val
	_send_response({"success": true, "node_path": node_path, "mode": mode_str})


func _cmd_world_settings(params: Dictionary) -> void:
	var action: String = params.get("action", "get")
	if action == "set":
		if params.has("gravity"):
			ProjectSettings.set_setting("physics/3d/default_gravity", float(params["gravity"]))
		if params.has("physics_fps"):
			Engine.physics_ticks_per_second = int(params["physics_fps"])
	_send_response({"success": true, "gravity": ProjectSettings.get_setting("physics/3d/default_gravity"), "physics_fps": Engine.physics_ticks_per_second})


# ==========================================================================
# Batch 2: 3D Rendering + Lighting + Sky + Physics
# ==========================================================================

func _cmd_csg(params: Dictionary) -> void:
	var action: String = params.get("action", "create")
	if action == "create":
		var parent_path: String = params.get("parent_path", "/root")
		var parent: Node = get_tree().root.get_node_or_null(parent_path)
		if parent == null:
			_send_response({"error": "Parent not found: %s" % parent_path})
			return
		var csg_type: String = params.get("csg_type", "box")
		var node: CSGShape3D
		match csg_type:
			"box": node = CSGBox3D.new()
			"sphere": node = CSGSphere3D.new()
			"cylinder": node = CSGCylinder3D.new()
			"mesh": node = CSGMesh3D.new()
			"combiner": node = CSGCombiner3D.new()
			_:
				_send_response({"error": "Unknown CSG type: %s. Use box, sphere, cylinder, mesh, or combiner" % csg_type})
				return
		if params.has("operation"):
			match params["operation"]:
				"union": node.operation = CSGShape3D.OPERATION_UNION
				"intersection": node.operation = CSGShape3D.OPERATION_INTERSECTION
				"subtraction": node.operation = CSGShape3D.OPERATION_SUBTRACTION
		if params.has("name") and not (params["name"] as String).is_empty():
			node.name = params["name"]
		if node is CSGBox3D and params.has("size"):
			var box_size: Variant = _json_to_variant(params["size"], "Vector3")
			if box_size is Vector3:
				(node as CSGBox3D).size = box_size
		if node is CSGSphere3D and params.has("radius"):
			(node as CSGSphere3D).radius = float(params["radius"])
		if node is CSGCylinder3D:
			if params.has("radius"):
				(node as CSGCylinder3D).radius = float(params["radius"])
			if params.has("height"):
				(node as CSGCylinder3D).height = float(params["height"])
		parent.add_child(node)
		node.owner = get_tree().edited_scene_root if get_tree().edited_scene_root else get_tree().root
		_send_response({"success": true, "action": "create", "path": str(node.get_path()), "type": csg_type})
	elif action == "configure":
		var node_path: String = params.get("node_path", "")
		var node: Node = get_tree().root.get_node_or_null(node_path)
		if node == null or not node is CSGShape3D:
			_send_response({"error": "CSGShape3D not found: %s" % node_path})
			return
		if params.has("operation"):
			match params["operation"]:
				"union": (node as CSGShape3D).operation = CSGShape3D.OPERATION_UNION
				"intersection": (node as CSGShape3D).operation = CSGShape3D.OPERATION_INTERSECTION
				"subtraction": (node as CSGShape3D).operation = CSGShape3D.OPERATION_SUBTRACTION
		_send_response({"success": true, "action": "configure", "path": str(node.get_path())})
	else:
		_unknown_action("csg", action)


func _cmd_multimesh(params: Dictionary) -> void:
	var action: String = params.get("action", "create")
	match action:
		"create":
			var parent_path: String = params.get("parent_path", "/root")
			var parent: Node = get_tree().root.get_node_or_null(parent_path)
			if parent == null:
				_send_response({"error": "Parent not found: %s" % parent_path})
				return
			var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
			var mm: MultiMesh = MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.instance_count = int(params.get("count", 1))
			var mesh_type: String = params.get("mesh_type", "box")
			match mesh_type:
				"box": mm.mesh = BoxMesh.new()
				"sphere": mm.mesh = SphereMesh.new()
				"cylinder": mm.mesh = CylinderMesh.new()
				_: mm.mesh = BoxMesh.new()
			mmi.multimesh = mm
			if params.has("name") and not (params["name"] as String).is_empty():
				mmi.name = params["name"]
			parent.add_child(mmi)
			_send_response({"success": true, "action": "create", "path": str(mmi.get_path()), "count": mm.instance_count})
		"set_instance":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null or not node is MultiMeshInstance3D:
				_send_response({"error": "MultiMeshInstance3D not found: %s" % node_path})
				return
			var idx: int = int(params.get("index", 0))
			var tf: Dictionary = params.get("transform", {})
			var origin: Dictionary = tf.get("origin", {})
			var xform: Transform3D = Transform3D.IDENTITY
			xform.origin = Vector3(float(origin.get("x", 0)), float(origin.get("y", 0)), float(origin.get("z", 0)))
			(node as MultiMeshInstance3D).multimesh.set_instance_transform(idx, xform)
			_send_response({"success": true, "action": "set_instance", "index": idx})
		"get_info":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null or not node is MultiMeshInstance3D:
				_send_response({"error": "MultiMeshInstance3D not found: %s" % node_path})
				return
			var mm = (node as MultiMeshInstance3D).multimesh
			_send_response({"success": true, "count": mm.instance_count if mm else 0, "visible_count": mm.visible_instance_count if mm else 0})
		_:
			_unknown_action("multimesh", action)


func _cmd_procedural_mesh(params: Dictionary) -> void:
	var parent_path: String = params.get("parent_path", "/root")
	var parent: Node = get_tree().root.get_node_or_null(parent_path)
	if parent == null:
		_send_response({"error": "Parent not found: %s" % parent_path})
		return
	var verts_arr: Array = params.get("vertices", [])
	var verts: PackedVector3Array = PackedVector3Array()
	for v in verts_arr:
		verts.append(Vector3(float(v[0]), float(v[1]), float(v[2])))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	if params.has("normals"):
		var norms: PackedVector3Array = PackedVector3Array()
		for n in params["normals"]:
			norms.append(Vector3(float(n[0]), float(n[1]), float(n[2])))
		arrays[Mesh.ARRAY_NORMAL] = norms
	if params.has("uvs"):
		var uvs: PackedVector2Array = PackedVector2Array()
		for uv in params["uvs"]:
			uvs.append(Vector2(float(uv[0]), float(uv[1])))
		arrays[Mesh.ARRAY_TEX_UV] = uvs
	if params.has("indices"):
		var indices: PackedInt32Array = PackedInt32Array()
		for idx in params["indices"]:
			indices.append(int(idx))
		arrays[Mesh.ARRAY_INDEX] = indices
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	if params.has("name") and not (params["name"] as String).is_empty():
		mi.name = params["name"]
	parent.add_child(mi)
	_send_response({"success": true, "path": str(mi.get_path()), "vertex_count": verts.size()})


func _cmd_light_3d(params: Dictionary) -> void:
	var action: String = params.get("action", "create")
	if action == "create":
		var parent_path: String = params.get("parent_path", "/root")
		var parent: Node = get_tree().root.get_node_or_null(parent_path)
		if parent == null:
			_send_response({"error": "Parent not found: %s" % parent_path})
			return
		var light_type: String = params.get("light_type", "omni")
		var light: Light3D
		match light_type:
			"directional": light = DirectionalLight3D.new()
			"omni": light = OmniLight3D.new()
			"spot": light = SpotLight3D.new()
			_:
				_send_response({"error": "Unknown light type: %s. Use directional, omni, or spot" % light_type})
				return
		if params.has("color"):
			var c: Dictionary = params["color"]
			light.light_color = Color(float(c.get("r", 1)), float(c.get("g", 1)), float(c.get("b", 1)))
		if params.has("energy"):
			light.light_energy = float(params["energy"])
		if params.has("shadows"):
			light.shadow_enabled = bool(params["shadows"])
		if light is OmniLight3D and params.has("range"):
			(light as OmniLight3D).omni_range = float(params["range"])
		if light is SpotLight3D:
			if params.has("range"):
				(light as SpotLight3D).spot_range = float(params["range"])
			if params.has("spot_angle"):
				(light as SpotLight3D).spot_angle = float(params["spot_angle"])
		if params.has("name") and not (params["name"] as String).is_empty():
			light.name = params["name"]
		parent.add_child(light)
		_send_response({"success": true, "action": "create", "path": str(light.get_path()), "type": light_type})
	elif action == "configure":
		var node_path: String = params.get("node_path", "")
		var node: Node = get_tree().root.get_node_or_null(node_path)
		if node == null or not node is Light3D:
			_send_response({"error": "Light3D not found: %s" % node_path})
			return
		var light: Light3D = node as Light3D
		if params.has("color"):
			var c: Dictionary = params["color"]
			light.light_color = Color(float(c.get("r", 1)), float(c.get("g", 1)), float(c.get("b", 1)))
		if params.has("energy"):
			light.light_energy = float(params["energy"])
		if params.has("shadows"):
			light.shadow_enabled = bool(params["shadows"])
		_send_response({"success": true, "action": "configure", "path": str(node.get_path())})
	else:
		_unknown_action("light_3d", action)


func _cmd_mesh_instance(params: Dictionary) -> void:
	var parent_path: String = params.get("parent_path", "/root")
	var parent: Node = get_tree().root.get_node_or_null(parent_path)
	if parent == null:
		_send_response({"error": "Parent not found: %s" % parent_path})
		return
	var mesh_type: String = params.get("mesh_type", "box")
	var mesh: Mesh
	match mesh_type:
		"box": mesh = BoxMesh.new()
		"sphere": mesh = SphereMesh.new()
		"cylinder": mesh = CylinderMesh.new()
		"capsule": mesh = CapsuleMesh.new()
		"plane": mesh = PlaneMesh.new()
		"quad": mesh = QuadMesh.new()
		_:
			_send_response({"error": "Unknown mesh type: %s. Use box, sphere, or cylinder" % mesh_type})
			return
	if params.has("size") and mesh is BoxMesh:
		var s: Dictionary = params["size"]
		(mesh as BoxMesh).size = Vector3(float(s.get("x", 1)), float(s.get("y", 1)), float(s.get("z", 1)))
	if params.has("radius"):
		if mesh is SphereMesh: (mesh as SphereMesh).radius = float(params["radius"])
		elif mesh is CylinderMesh: (mesh as CylinderMesh).top_radius = float(params["radius"])
		elif mesh is CapsuleMesh: (mesh as CapsuleMesh).radius = float(params["radius"])
	if params.has("height"):
		if mesh is CylinderMesh: (mesh as CylinderMesh).height = float(params["height"])
		elif mesh is CapsuleMesh: (mesh as CapsuleMesh).height = float(params["height"])
		elif mesh is SphereMesh: (mesh as SphereMesh).height = float(params["height"])
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	if params.has("material") and params["material"] is String:
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		var hex: String = params["material"]
		if hex.begins_with("#") or hex.length() == 6 or hex.length() == 8:
			mat.albedo_color = Color.from_string(hex, Color.WHITE)
		mi.material_override = mat
	if params.has("name") and not (params["name"] as String).is_empty():
		mi.name = params["name"]
	parent.add_child(mi)
	_send_response({"success": true, "path": str(mi.get_path()), "mesh_type": mesh_type})


func _cmd_gridmap(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node is GridMap:
		_send_response({"error": "GridMap not found: %s" % node_path})
		return
	var gm: GridMap = node as GridMap
	var action: String = params.get("action", "get_used")
	match action:
		"set_cell":
			gm.set_cell_item(Vector3i(int(params.get("x", 0)), int(params.get("y", 0)), int(params.get("z", 0))), int(params.get("item", 0)), int(params.get("orientation", 0)))
			_send_response({"success": true, "action": "set_cell"})
		"get_cell":
			var item: int = gm.get_cell_item(Vector3i(int(params.get("x", 0)), int(params.get("y", 0)), int(params.get("z", 0))))
			_send_response({"success": true, "action": "get_cell", "item": item})
		"clear":
			gm.clear()
			_send_response({"success": true, "action": "clear"})
		"get_used":
			var cells: Array = gm.get_used_cells()
			var result: Array = []
			for c in cells.slice(0, 100):
				result.append({"x": c.x, "y": c.y, "z": c.z})
			_send_response({"success": true, "action": "get_used", "cells": result, "total": cells.size()})
		_:
			_unknown_action("gridmap", action)


func _cmd_3d_effects(params: Dictionary) -> void:
	var parent_path: String = params.get("parent_path", "/root")
	var parent: Node = get_tree().root.get_node_or_null(parent_path)
	if parent == null:
		_send_response({"error": "Parent not found: %s" % parent_path})
		return
	var effect_type: String = params.get("effect_type", "")
	var node: Node3D
	match effect_type:
		"reflection_probe": node = ReflectionProbe.new()
		"decal": node = Decal.new()
		"fog_volume": node = FogVolume.new()
		_:
			_send_response({"error": "Unknown effect type: %s. Use reflection_probe, decal, or fog_volume" % effect_type})
			return
	if params.has("size"):
		var s: Dictionary = params["size"]
		var size_v: Vector3 = Vector3(float(s.get("x", 1)), float(s.get("y", 1)), float(s.get("z", 1)))
		if node is ReflectionProbe: (node as ReflectionProbe).size = size_v
		elif node is Decal: (node as Decal).size = size_v
		elif node is FogVolume: (node as FogVolume).size = size_v
	if params.has("name") and not (params["name"] as String).is_empty():
		node.name = params["name"]
	parent.add_child(node)
	_send_response({"success": true, "path": str(node.get_path()), "effect_type": effect_type})


func _cmd_gi(params: Dictionary) -> void:
	var parent_path: String = params.get("parent_path", "/root")
	var parent: Node = get_tree().root.get_node_or_null(parent_path)
	if parent == null:
		_send_response({"error": "Parent not found: %s" % parent_path})
		return
	var gi_type: String = params.get("gi_type", "voxel_gi")
	var node: VisualInstance3D
	match gi_type:
		"voxel_gi": node = VoxelGI.new()
		"lightmap_gi": node = LightmapGI.new()
		_:
			_send_response({"error": "Unknown GI type: %s. Use voxel_gi or lightmap_gi" % gi_type})
			return
	if params.has("size") and node is VoxelGI:
		var s: Dictionary = params["size"]
		(node as VoxelGI).size = Vector3(float(s.get("x", 10)), float(s.get("y", 10)), float(s.get("z", 10)))
	if params.has("name") and not (params["name"] as String).is_empty():
		node.name = params["name"]
	parent.add_child(node)
	_send_response({"success": true, "path": str(node.get_path()), "gi_type": gi_type})


func _cmd_path_3d(params: Dictionary) -> void:
	var action: String = params.get("action", "create")
	match action:
		"create":
			var parent_path: String = params.get("parent_path", "/root")
			var parent: Node = get_tree().root.get_node_or_null(parent_path)
			if parent == null:
				_send_response({"error": "Parent not found: %s" % parent_path})
				return
			var path_node: Path3D = Path3D.new()
			path_node.curve = Curve3D.new()
			if params.has("name") and not (params["name"] as String).is_empty():
				path_node.name = params["name"]
			if params.has("points"):
				for p in params["points"]:
					path_node.curve.add_point(Vector3(float(p.get("x", 0)), float(p.get("y", 0)), float(p.get("z", 0))))
			parent.add_child(path_node)
			_send_response({"success": true, "action": "create", "path": str(path_node.get_path()), "point_count": path_node.curve.point_count})
		"add_point":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null or not node is Path3D:
				_send_response({"error": "Path3D not found: %s" % node_path})
				return
			var p: Dictionary = params.get("point", {})
			(node as Path3D).curve.add_point(Vector3(float(p.get("x", 0)), float(p.get("y", 0)), float(p.get("z", 0))))
			_send_response({"success": true, "action": "add_point", "point_count": (node as Path3D).curve.point_count})
		"get_points":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null or not node is Path3D:
				_send_response({"error": "Path3D not found: %s" % node_path})
				return
			var pts: Array = []
			for i in (node as Path3D).curve.point_count:
				var pt: Vector3 = (node as Path3D).curve.get_point_position(i)
				pts.append({"x": pt.x, "y": pt.y, "z": pt.z})
			_send_response({"success": true, "action": "get_points", "points": pts})
		"set_points":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null or not node is Path3D:
				_send_response({"error": "Path3D not found: %s" % node_path})
				return
			var curve: Curve3D = (node as Path3D).curve
			if curve == null:
				curve = Curve3D.new()
				(node as Path3D).curve = curve
			curve.clear_points()
			for p in params.get("points", []):
				curve.add_point(Vector3(float(p.get("x", 0)), float(p.get("y", 0)), float(p.get("z", 0))))
			_send_response({"success": true, "action": "set_points", "point_count": curve.point_count})
		_:
			_unknown_action("path_3d", action)


func _cmd_sky(params: Dictionary) -> void:
	var action: String = params.get("action", "create")
	var env: Environment = _get_or_create_environment()
	if env == null:
		_send_response({"error": "Could not get or create environment"})
		return
	var sky_type: String = params.get("sky_type", "procedural")
	if action == "create" or env.sky == null:
		env.sky = Sky.new()
		env.background_mode = Environment.BG_SKY
	var sky_mat: ProceduralSkyMaterial = env.sky.sky_material as ProceduralSkyMaterial
	if sky_mat == null:
		sky_mat = ProceduralSkyMaterial.new()
	if params.has("top_color"):
		var c: Dictionary = params["top_color"]
		sky_mat.sky_top_color = Color(float(c.get("r", 0.4)), float(c.get("g", 0.6)), float(c.get("b", 1.0)))
	if params.has("bottom_color"):
		var c: Dictionary = params["bottom_color"]
		sky_mat.sky_horizon_color = Color(float(c.get("r", 0.7)), float(c.get("g", 0.8)), float(c.get("b", 0.9)))
	if params.has("ground_color"):
		var c: Dictionary = params["ground_color"]
		sky_mat.ground_bottom_color = Color(float(c.get("r", 0.1)), float(c.get("g", 0.1)), float(c.get("b", 0.1)))
	if params.has("sun_energy"):
		sky_mat.sun_curve = float(params["sun_energy"])
	env.sky.sky_material = sky_mat
	_send_response({"success": true, "action": action, "sky_type": sky_type})


func _get_or_create_environment() -> Environment:
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam != null and cam.get_environment() != null:
		return cam.get_environment()
	var we: WorldEnvironment = null
	for child in get_tree().root.get_children():
		if child is WorldEnvironment:
			we = child as WorldEnvironment
			break
	if we != null and we.environment != null:
		return we.environment
	# Create one
	we = WorldEnvironment.new()
	we.environment = Environment.new()
	get_tree().root.add_child(we)
	return we.environment


func _cmd_camera_attributes(params: Dictionary) -> void:
	var action: String = params.get("action", "get")
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		_send_response({"error": "No Camera3D found in viewport"})
		return
	if action == "get":
		var info: Dictionary = {"success": true, "action": "get"}
		if cam.attributes != null:
			info["has_attributes"] = true
		else:
			info["has_attributes"] = false
		_send_response(info)
		return
	# set
	if cam.attributes == null:
		cam.attributes = CameraAttributesPractical.new()
	var attr: CameraAttributesPractical = cam.attributes as CameraAttributesPractical
	if attr == null:
		_send_response({"error": "Camera attributes is not CameraAttributesPractical"})
		return
	if params.has("dof_blur_far"):
		attr.dof_blur_far_enabled = true
		attr.dof_blur_far_distance = float(params["dof_blur_far"])
	if params.has("dof_blur_near"):
		attr.dof_blur_near_enabled = true
		attr.dof_blur_near_distance = float(params["dof_blur_near"])
	if params.has("dof_blur_amount"):
		attr.dof_blur_amount = float(params["dof_blur_amount"])
	if params.has("auto_exposure"):
		attr.auto_exposure_enabled = bool(params["auto_exposure"])
	_send_response({"success": true, "action": "set"})


## NavigationRegion3D.bake_finished 的落点。
##
## 不能用局部变量 + lambda：GDScript 的 lambda 按**值**捕获外层局部变量，
## 在回调里赋值改不到外面那份，循环会一直等到帧数上限才发现结果。
var _nav_bake_done: bool = false


func _mark_nav_bake_done() -> void:
	_nav_bake_done = true


## @note bake reports polygon_count and vertex_count; success is false when it produced an empty mesh (the region had no geometry to bake from).
func _cmd_navigation_3d(params: Dictionary) -> void:
	var action: String = params.get("action", "create")
	match action:
		"create":
			var parent_path: String = params.get("parent_path", "/root")
			var parent: Node = get_tree().root.get_node_or_null(parent_path)
			if parent == null:
				_send_response({"error": "Parent not found: %s" % parent_path})
				return
			var region: NavigationRegion3D = NavigationRegion3D.new()
			region.navigation_mesh = NavigationMesh.new()
			if params.has("cell_size"):
				region.navigation_mesh.cell_size = float(params["cell_size"])
			if params.has("agent_radius"):
				region.navigation_mesh.agent_radius = float(params["agent_radius"])
			if params.has("agent_height"):
				region.navigation_mesh.agent_height = float(params["agent_height"])
			if params.has("name") and not (params["name"] as String).is_empty():
				region.name = params["name"]
			parent.add_child(region)
			_send_response({"success": true, "action": "create", "path": str(region.get_path())})
		"bake":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null or not node is NavigationRegion3D:
				_send_response({"error": "NavigationRegion3D not found: %s" % node_path})
				return
			var region: NavigationRegion3D = node as NavigationRegion3D
			# bake_navigation_mesh 是异步的，且**空区域也会"成功"**：没有可烘的
			# 几何体时产出一张 0 多边形的网格。旧实现固定回 success:true，调用方
			# 以为导航就绪，接着 navigate_path 拿到空路径继续往下走。
			# 这里等烘焙真正落地，并把多边形/顶点数写进回执。
			var finished_signal: bool = region.has_signal("bake_finished")
			_nav_bake_done = false
			if finished_signal:
				region.bake_finished.connect(_mark_nav_bake_done, CONNECT_ONE_SHOT)
			region.bake_navigation_mesh()
			var waited: int = 0
			while waited < 600:
				await get_tree().process_frame
				waited += 1
				if _nav_bake_done:
					break
				if region.navigation_mesh != null and region.navigation_mesh.get_polygon_count() > 0:
					break
			if finished_signal:
				region.bake_finished.disconnect(_mark_nav_bake_done)
			var polygons: int = 0
			var vertices: int = 0
			if region.navigation_mesh != null:
				polygons = region.navigation_mesh.get_polygon_count()
				vertices = region.navigation_mesh.get_vertices().size()
			var payload: Dictionary = {
				"action": "bake",
				"success": polygons > 0,
				"polygon_count": polygons,
				"vertex_count": vertices,
				"frames_waited": waited,
			}
			if polygons == 0:
				payload["error"] = "Bake produced an empty navigation mesh"
				payload["hint"] = "The region had no geometry to bake from. Put MeshInstance3D children under it (with parsed geometry or collision), then bake again. navigate_path returns an empty path until the mesh has polygons."
			_send_response(payload)
		_:
			_unknown_action("navigation_3d", action)


func _cmd_physics_3d(params: Dictionary) -> void:
	var action: String = params.get("action", "ray")
	await get_tree().physics_frame
	var space: PhysicsDirectSpaceState3D = get_viewport().world_3d.direct_space_state
	match action:
		"ray":
			var from_d: Dictionary = params.get("from", {})
			var to_d: Dictionary = params.get("to", {})
			var from: Vector3 = Vector3(float(from_d.get("x", 0)), float(from_d.get("y", 0)), float(from_d.get("z", 0)))
			var to: Vector3 = Vector3(float(to_d.get("x", 0)), float(to_d.get("y", 0)), float(to_d.get("z", 0)))
			var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, to)
			if params.has("collision_mask"):
				query.collision_mask = int(params["collision_mask"])
			var result: Dictionary = space.intersect_ray(query)
			if result.is_empty():
				_send_response({"success": true, "action": "ray", "hit": false})
			else:
				_send_response({"success": true, "action": "ray", "hit": true, "position": _variant_to_json(result["position"]), "normal": _variant_to_json(result["normal"]), "collider": str(result.get("collider", ""))})
		"overlap":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null or not node is Area3D:
				_send_response({"error": "Area3D not found: %s" % node_path})
				return
			var bodies: Array = (node as Area3D).get_overlapping_bodies()
			var result: Array = []
			for b in bodies:
				result.append({"name": b.name, "path": str(b.get_path())})
			_send_response({"success": true, "action": "overlap", "bodies": result})
		_:
			_unknown_action("physics_3d", action)


# ==========================================================================
# Batch 3: 2D Systems + Animation Advanced + Audio Effects
# ==========================================================================

func _cmd_canvas(params: Dictionary) -> void:
	var action: String = params.get("action", "create_layer")
	match action:
		"create_layer":
			var parent_path: String = params.get("parent_path", "/root")
			var parent: Node = get_tree().root.get_node_or_null(parent_path)
			if parent == null:
				_send_response({"error": "Parent not found: %s" % parent_path})
				return
			var cl: CanvasLayer = CanvasLayer.new()
			if params.has("layer"):
				cl.layer = int(params["layer"])
			if params.has("name") and not (params["name"] as String).is_empty():
				cl.name = params["name"]
			parent.add_child(cl)
			_send_response({"success": true, "action": "create_layer", "path": str(cl.get_path())})
		"create_modulate":
			var parent_path: String = params.get("parent_path", "/root")
			var parent: Node = get_tree().root.get_node_or_null(parent_path)
			if parent == null:
				_send_response({"error": "Parent not found: %s" % parent_path})
				return
			var cm: CanvasModulate = CanvasModulate.new()
			if params.has("color"):
				var c: Dictionary = params["color"]
				cm.color = Color(float(c.get("r", 1)), float(c.get("g", 1)), float(c.get("b", 1)), float(c.get("a", 1)))
			if params.has("name") and not (params["name"] as String).is_empty():
				cm.name = params["name"]
			parent.add_child(cm)
			_send_response({"success": true, "action": "create_modulate", "path": str(cm.get_path())})
		"configure":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null:
				_send_response({"error": "Node not found: %s" % node_path})
				return
			var applied: Array = []
			if node is CanvasLayer:
				var cl2: CanvasLayer = node as CanvasLayer
				if params.has("layer"):
					cl2.layer = int(params["layer"])
					applied.append("layer")
				if params.has("offset"):
					var o: Dictionary = params["offset"]
					cl2.offset = Vector2(float(o.get("x", 0)), float(o.get("y", 0)))
					applied.append("offset")
				if params.has("visible"):
					cl2.visible = bool(params["visible"])
					applied.append("visible")
			elif node is CanvasModulate:
				if params.has("color"):
					var c: Dictionary = params["color"]
					(node as CanvasModulate).color = Color(float(c.get("r", 1)), float(c.get("g", 1)), float(c.get("b", 1)), float(c.get("a", 1)))
					applied.append("color")
			else:
				_send_response({"error": "Node is not a CanvasLayer or CanvasModulate: %s" % node.get_class()})
				return
			_send_response({"success": true, "action": "configure", "applied": applied})
		_:
			_unknown_action("canvas", action)


var _canvas_draw_node: Node2D = null
var _draw_commands: Array = []

func _cmd_canvas_draw(params: Dictionary) -> void:
	var action: String = params.get("action", "line")
	if action == "clear":
		_draw_commands.clear()
		if _canvas_draw_node != null and is_instance_valid(_canvas_draw_node):
			_canvas_draw_node.queue_redraw()
		_send_response({"success": true, "action": "clear"})
		return
	if not action in ["line", "rect", "circle", "polygon", "text"]:
		_unknown_action("canvas_draw", action)
		return
	# Ensure draw node
	if _canvas_draw_node == null or not is_instance_valid(_canvas_draw_node):
		var parent_path: String = params.get("parent_path", "/root")
		var parent: Node = get_tree().root.get_node_or_null(parent_path)
		if parent == null:
			_send_response({"error": "Parent not found: %s" % parent_path})
			return
		var draw_script: GDScript = _create_draw_script()
		if draw_script == null:
			_send_response({"error": EVAL_DEBUGGER_REFUSAL, "diagnosis": "debugger-trap", "next": "restart without debug:true, or run a script with godot_run_headless --script"})
			return
		_canvas_draw_node = Node2D.new()
		_canvas_draw_node.name = "_McpCanvasDraw"
		_canvas_draw_node.set_script(draw_script)
		parent.add_child(_canvas_draw_node)
		_canvas_draw_node.set("draw_commands", _draw_commands)
	var color_d: Dictionary = params.get("color", {"r": 1.0, "g": 1.0, "b": 1.0, "a": 1.0})
	var color: Color = Color(float(color_d.get("r", 1)), float(color_d.get("g", 1)), float(color_d.get("b", 1)), float(color_d.get("a", 1)))
	_draw_commands.append({"action": action, "params": params, "color": color})
	_canvas_draw_node.set("draw_commands", _draw_commands)
	_canvas_draw_node.queue_redraw()
	_send_response({"success": true, "action": action})

func _create_draw_script() -> GDScript:
	# Compiling a script under the local debugger can enter the interactive debug
	# prompt (issue #13); the caller reports the refusal instead.
	if _local_debugger:
		return null
	var s: GDScript = GDScript.new()
	s.source_code = """extends Node2D
var draw_commands: Array = []
func _draw():
	for cmd in draw_commands:
		var p = cmd.params
		var c = cmd.color
		match cmd.action:
			"line":
				var f = p.get("from", {})
				var t = p.get("to", {})
				draw_line(Vector2(float(f.get("x",0)),float(f.get("y",0))),Vector2(float(t.get("x",0)),float(t.get("y",0))),c,float(p.get("width",2)))
			"rect":
				var r = p.get("rect", {})
				draw_rect(Rect2(float(r.get("x",0)),float(r.get("y",0)),float(r.get("w",10)),float(r.get("h",10))),c,bool(p.get("filled",true)))
			"circle":
				var ct = p.get("center", {})
				draw_circle(Vector2(float(ct.get("x",0)),float(ct.get("y",0))),float(p.get("radius",10)),c)
			"polygon":
				var pts = p.get("points", [])
				var pv = PackedVector2Array()
				for pt in pts:
					pv.append(Vector2(float(pt.get("x",0)),float(pt.get("y",0))))
				if pv.size() >= 3:
					draw_colored_polygon(pv, c)
			"text":
				var pos = p.get("position", p.get("pos", {}))
				draw_string(ThemeDB.fallback_font, Vector2(float(pos.get("x",0)),float(pos.get("y",0))), str(p.get("text","")), HORIZONTAL_ALIGNMENT_LEFT, -1, int(p.get("font_size",16)), c)
"""
	s.reload()
	return s


func _cmd_light_2d(params: Dictionary) -> void:
	var action: String = params.get("action", "create_point")
	var parent_path: String = params.get("parent_path", "/root")
	var parent: Node = get_tree().root.get_node_or_null(parent_path)
	if parent == null:
		_send_response({"error": "Parent not found: %s" % parent_path})
		return
	match action:
		"create_point":
			var light: PointLight2D = PointLight2D.new()
			if params.has("color"):
				var c: Dictionary = params["color"]
				light.color = Color(float(c.get("r", 1)), float(c.get("g", 1)), float(c.get("b", 1)), float(c.get("a", 1)))
			if params.has("energy"):
				light.energy = float(params["energy"])
			# Create a simple gradient texture for the light
			var tex: GradientTexture2D = GradientTexture2D.new()
			tex.width = 128
			tex.height = 128
			tex.fill = GradientTexture2D.FILL_RADIAL
			tex.gradient = Gradient.new()
			light.texture = tex
			if params.has("range"):
				light.texture_scale = float(params["range"])
			if params.has("name") and not (params["name"] as String).is_empty():
				light.name = params["name"]
			parent.add_child(light)
			_send_response({"success": true, "action": "create_point", "path": str(light.get_path())})
		"create_directional":
			var light: DirectionalLight2D = DirectionalLight2D.new()
			if params.has("color"):
				var c: Dictionary = params["color"]
				light.color = Color(float(c.get("r", 1)), float(c.get("g", 1)), float(c.get("b", 1)), float(c.get("a", 1)))
			if params.has("energy"):
				light.energy = float(params["energy"])
			if params.has("name") and not (params["name"] as String).is_empty():
				light.name = params["name"]
			parent.add_child(light)
			_send_response({"success": true, "action": "create_directional", "path": str(light.get_path())})
		"create_occluder":
			var occ: LightOccluder2D = LightOccluder2D.new()
			var poly: OccluderPolygon2D = OccluderPolygon2D.new()
			var packed: PackedVector2Array = PackedVector2Array()
			for p in params.get("points", []):
				packed.append(Vector2(float(p.get("x", 0)), float(p.get("y", 0))))
			poly.polygon = packed
			occ.occluder = poly
			if params.has("name") and not (params["name"] as String).is_empty():
				occ.name = params["name"]
			parent.add_child(occ)
			_send_response({"success": true, "action": "create_occluder", "path": str(occ.get_path()), "point_count": packed.size()})
		_:
			_unknown_action("light_2d", action)


func _cmd_parallax(params: Dictionary) -> void:
	var action: String = params.get("action", "create_background")
	match action:
		"create_background":
			var parent_path: String = params.get("parent_path", "/root")
			var parent: Node = get_tree().root.get_node_or_null(parent_path)
			if parent == null:
				_send_response({"error": "Parent not found: %s" % parent_path})
				return
			var bg: ParallaxBackground = ParallaxBackground.new()
			if params.has("name") and not (params["name"] as String).is_empty():
				bg.name = params["name"]
			parent.add_child(bg)
			_send_response({"success": true, "action": "create_background", "path": str(bg.get_path())})
		"add_layer":
			var parent_path: String = params.get("parent_path", "")
			var parent: Node = get_tree().root.get_node_or_null(parent_path)
			if parent == null or not parent is ParallaxBackground:
				_send_response({"error": "ParallaxBackground not found: %s" % parent_path})
				return
			var layer: ParallaxLayer = ParallaxLayer.new()
			if params.has("motion_scale"):
				var ms: Dictionary = params["motion_scale"]
				layer.motion_scale = Vector2(float(ms.get("x", 1)), float(ms.get("y", 1)))
			if params.has("motion_offset"):
				var mo: Dictionary = params["motion_offset"]
				layer.motion_offset = Vector2(float(mo.get("x", 0)), float(mo.get("y", 0)))
			if params.has("mirroring"):
				var mi: Dictionary = params["mirroring"]
				layer.motion_mirroring = Vector2(float(mi.get("x", 0)), float(mi.get("y", 0)))
			if params.has("name") and not (params["name"] as String).is_empty():
				layer.name = params["name"]
			parent.add_child(layer)
			_send_response({"success": true, "action": "add_layer", "path": str(layer.get_path())})
		"configure":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null:
				_send_response({"error": "Node not found: %s" % node_path})
				return
			var applied: Array = []
			if node is ParallaxBackground:
				var pbg: ParallaxBackground = node as ParallaxBackground
				if params.has("scroll_offset"):
					var so: Dictionary = params["scroll_offset"]
					pbg.scroll_offset = Vector2(float(so.get("x", 0)), float(so.get("y", 0)))
					applied.append("scroll_offset")
				if params.has("scroll_base_offset"):
					var sbo: Dictionary = params["scroll_base_offset"]
					pbg.scroll_base_offset = Vector2(float(sbo.get("x", 0)), float(sbo.get("y", 0)))
					applied.append("scroll_base_offset")
			elif node is ParallaxLayer:
				var pl: ParallaxLayer = node as ParallaxLayer
				if params.has("motion_scale"):
					var ms2: Dictionary = params["motion_scale"]
					pl.motion_scale = Vector2(float(ms2.get("x", 1)), float(ms2.get("y", 1)))
					applied.append("motion_scale")
				if params.has("motion_offset"):
					var mo2: Dictionary = params["motion_offset"]
					pl.motion_offset = Vector2(float(mo2.get("x", 0)), float(mo2.get("y", 0)))
					applied.append("motion_offset")
				if params.has("mirroring"):
					var mi2: Dictionary = params["mirroring"]
					pl.motion_mirroring = Vector2(float(mi2.get("x", 0)), float(mi2.get("y", 0)))
					applied.append("mirroring")
			else:
				_send_response({"error": "Node is not a ParallaxBackground or ParallaxLayer: %s" % node.get_class()})
				return
			_send_response({"success": true, "action": "configure", "applied": applied})
		_:
			_unknown_action("parallax", action)


func _cmd_shape_2d(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	var action: String = params.get("action", "get_points")
	match action:
		"add_point":
			var p: Dictionary = params.get("point", {})
			var pt: Vector2 = Vector2(float(p.get("x", 0)), float(p.get("y", 0)))
			if node is Line2D:
				(node as Line2D).add_point(pt)
			elif node is Polygon2D:
				var polygon: PackedVector2Array = (node as Polygon2D).polygon
				polygon.append(pt)
				(node as Polygon2D).polygon = polygon
			_send_response({"success": true, "action": "add_point"})
		"set_points":
			var pts: Array = params.get("points", [])
			var packed: PackedVector2Array = PackedVector2Array()
			for p in pts:
				packed.append(Vector2(float(p.get("x", 0)), float(p.get("y", 0))))
			if node is Line2D:
				(node as Line2D).points = packed
			elif node is Polygon2D:
				(node as Polygon2D).polygon = packed
			_send_response({"success": true, "action": "set_points", "count": packed.size()})
		"clear":
			if node is Line2D:
				(node as Line2D).clear_points()
			elif node is Polygon2D:
				(node as Polygon2D).polygon = PackedVector2Array()
			_send_response({"success": true, "action": "clear"})
		"get_points":
			var pts: PackedVector2Array
			if node is Line2D:
				pts = (node as Line2D).points
			elif node is Polygon2D:
				pts = (node as Polygon2D).polygon
			else:
				_send_response({"error": "Node is not Line2D or Polygon2D"})
				return
			var result: Array = []
			for p in pts:
				result.append({"x": p.x, "y": p.y})
			_send_response({"success": true, "action": "get_points", "points": result})
		_:
			_unknown_action("shape_2d", action)


func _cmd_path_2d(params: Dictionary) -> void:
	var action: String = params.get("action", "create")
	match action:
		"create":
			var parent_path: String = params.get("parent_path", "/root")
			var parent: Node = get_tree().root.get_node_or_null(parent_path)
			if parent == null:
				_send_response({"error": "Parent not found: %s" % parent_path})
				return
			var path_node: Path2D = Path2D.new()
			path_node.curve = Curve2D.new()
			if params.has("name") and not (params["name"] as String).is_empty():
				path_node.name = params["name"]
			if params.has("points"):
				for p in params["points"]:
					path_node.curve.add_point(Vector2(float(p.get("x", 0)), float(p.get("y", 0))))
			parent.add_child(path_node)
			_send_response({"success": true, "action": "create", "path": str(path_node.get_path()), "point_count": path_node.curve.point_count})
		"add_point":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null or not node is Path2D:
				_send_response({"error": "Path2D not found: %s" % node_path})
				return
			var p: Dictionary = params.get("point", {})
			(node as Path2D).curve.add_point(Vector2(float(p.get("x", 0)), float(p.get("y", 0))))
			_send_response({"success": true, "action": "add_point", "point_count": (node as Path2D).curve.point_count})
		"get_points":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null or not node is Path2D:
				_send_response({"error": "Path2D not found: %s" % node_path})
				return
			var pts: Array = []
			for i in (node as Path2D).curve.point_count:
				var pt: Vector2 = (node as Path2D).curve.get_point_position(i)
				pts.append({"x": pt.x, "y": pt.y})
			_send_response({"success": true, "action": "get_points", "points": pts})
		_:
			_unknown_action("path_2d", action)


func _cmd_physics_2d(params: Dictionary) -> void:
	var action: String = params.get("action", "ray")
	await get_tree().physics_frame
	var space: PhysicsDirectSpaceState2D = get_viewport().world_2d.direct_space_state
	match action:
		"ray":
			var from_d: Dictionary = params.get("from", {})
			var to_d: Dictionary = params.get("to", {})
			var from: Vector2 = Vector2(float(from_d.get("x", 0)), float(from_d.get("y", 0)))
			var to: Vector2 = Vector2(float(to_d.get("x", 0)), float(to_d.get("y", 0)))
			var query: PhysicsRayQueryParameters2D = PhysicsRayQueryParameters2D.create(from, to)
			if params.has("collision_mask"):
				query.collision_mask = int(params["collision_mask"])
			var result: Dictionary = space.intersect_ray(query)
			if result.is_empty():
				_send_response({"success": true, "action": "ray", "hit": false})
			else:
				_send_response({"success": true, "action": "ray", "hit": true, "position": _variant_to_json(result["position"]), "normal": _variant_to_json(result["normal"]), "collider": str(result.get("collider", ""))})
		"overlap":
			var node_path: String = params.get("node_path", "")
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null or not node is Area2D:
				_send_response({"error": "Area2D not found: %s" % node_path})
				return
			var bodies: Array = (node as Area2D).get_overlapping_bodies()
			var result: Array = []
			for b in bodies:
				result.append({"name": b.name, "path": str(b.get_path())})
			_send_response({"success": true, "action": "overlap", "bodies": result})
		"point_query":
			var pos_d: Dictionary = params.get("position", params.get("point", {}))
			var query: PhysicsPointQueryParameters2D = PhysicsPointQueryParameters2D.new()
			query.position = Vector2(float(pos_d.get("x", 0)), float(pos_d.get("y", 0)))
			query.collide_with_areas = bool(params.get("collide_with_areas", true))
			query.collide_with_bodies = bool(params.get("collide_with_bodies", true))
			if params.has("collision_mask"):
				query.collision_mask = int(params["collision_mask"])
			var hits: Array = space.intersect_point(query, int(params.get("max_results", 32)))
			var out: Array = []
			for h in hits:
				out.append({"collider": str(h.get("collider", "")), "rid": str(h.get("rid", ""))})
			_send_response({"success": true, "action": "point_query", "count": out.size(), "results": out})
		"shape_query":
			var shape_type: String = params.get("shape_type", "circle")
			var shape: Shape2D = null
			if shape_type == "rectangle":
				var rect: RectangleShape2D = RectangleShape2D.new()
				var sz: Dictionary = params.get("size", {"x": 10, "y": 10})
				rect.size = Vector2(float(sz.get("x", 10)), float(sz.get("y", 10)))
				shape = rect
			else:
				var circ: CircleShape2D = CircleShape2D.new()
				circ.radius = float(params.get("radius", 10.0))
				shape = circ
			var sq: PhysicsShapeQueryParameters2D = PhysicsShapeQueryParameters2D.new()
			sq.shape = shape
			var spos_d: Dictionary = params.get("position", {})
			var xf: Transform2D = Transform2D.IDENTITY
			xf.origin = Vector2(float(spos_d.get("x", 0)), float(spos_d.get("y", 0)))
			sq.transform = xf
			sq.collide_with_areas = bool(params.get("collide_with_areas", true))
			sq.collide_with_bodies = bool(params.get("collide_with_bodies", true))
			if params.has("collision_mask"):
				sq.collision_mask = int(params["collision_mask"])
			var shits: Array = space.intersect_shape(sq, int(params.get("max_results", 32)))
			var sout: Array = []
			for h in shits:
				sout.append({"collider": str(h.get("collider", "")), "rid": str(h.get("rid", ""))})
			_send_response({"success": true, "action": "shape_query", "count": sout.size(), "results": sout})
		_:
			_unknown_action("physics_2d", action)


func _cmd_animation_tree(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node is AnimationTree:
		_send_response({"error": "AnimationTree not found: %s" % node_path})
		return
	var tree: AnimationTree = node as AnimationTree
	var action: String = params.get("action", "get_state")
	match action:
		"travel":
			var state_name: String = params.get("state_name", "")
			var playback = tree.get("parameters/playback")
			if playback != null:
				playback.travel(state_name)
			_send_response({"success": true, "action": "travel", "state": state_name})
		"set_param":
			var param_name: String = params.get("param_name", "")
			var param_value = params.get("param_value", 0)
			tree.set("parameters/" + param_name, param_value)
			_send_response({"success": true, "action": "set_param", "param": param_name})
		"get_state":
			var playback = tree.get("parameters/playback")
			var current: String = ""
			if playback != null:
				current = playback.get_current_node()
			_send_response({"success": true, "action": "get_state", "current": current})
		_:
			_unknown_action("animation_tree", action)


func _cmd_animation_control(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node is AnimationPlayer:
		_send_response({"error": "AnimationPlayer not found: %s" % node_path})
		return
	var player: AnimationPlayer = node as AnimationPlayer
	var action: String = params.get("action", "get_info")
	match action:
		"seek":
			var pos: float = float(params.get("position", 0))
			player.seek(pos)
			_send_response({"success": true, "action": "seek", "position": pos})
		"queue":
			var anim: String = params.get("animation_name", "")
			player.queue(anim)
			_send_response({"success": true, "action": "queue", "animation": anim})
		"set_speed":
			player.speed_scale = float(params.get("speed", 1.0))
			_send_response({"success": true, "action": "set_speed", "speed": player.speed_scale})
		"stop":
			player.stop()
			_send_response({"success": true, "action": "stop"})
		"get_info":
			var anims: PackedStringArray = player.get_animation_list()
			_send_response({"success": true, "action": "get_info", "current": player.current_animation, "playing": player.is_playing(), "animations": Array(anims), "speed_scale": player.speed_scale, "position": player.current_animation_position})
		_:
			_unknown_action("animation_control", action)


func _cmd_skeleton_ik(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node is SkeletonIK3D:
		_send_response({"error": "SkeletonIK3D not found: %s" % node_path})
		return
	var ik: SkeletonIK3D = node as SkeletonIK3D
	var action: String = params.get("action", "start")
	match action:
		"start":
			ik.start()
			_send_response({"success": true, "action": "start"})
		"stop":
			ik.stop()
			_send_response({"success": true, "action": "stop"})
		"set_target":
			var t: Dictionary = params.get("target", {})
			var target_tf: Transform3D = Transform3D.IDENTITY
			target_tf.origin = Vector3(float(t.get("x", 0)), float(t.get("y", 0)), float(t.get("z", 0)))
			ik.target = target_tf
			_send_response({"success": true, "action": "set_target"})
		_:
			_unknown_action("skeleton_ik", action)


func _cmd_audio_effect(params: Dictionary) -> void:
	var bus_name: String = params.get("bus_name", "Master")
	var bus_idx: int = AudioServer.get_bus_index(bus_name)
	if bus_idx < 0:
		_send_response({"error": "Audio bus not found: %s" % bus_name})
		return
	var action: String = params.get("action", "list")
	match action:
		"list":
			var effects: Array = []
			for i in AudioServer.get_bus_effect_count(bus_idx):
				var eff: AudioEffect = AudioServer.get_bus_effect(bus_idx, i)
				effects.append({"index": i, "type": eff.get_class(), "enabled": AudioServer.is_bus_effect_enabled(bus_idx, i)})
			_send_response({"success": true, "action": "list", "bus": bus_name, "effects": effects})
		"add":
			var effect_type: String = params.get("effect_type", "reverb")
			var effect: AudioEffect
			match effect_type:
				"reverb": effect = AudioEffectReverb.new()
				"delay": effect = AudioEffectDelay.new()
				"chorus": effect = AudioEffectChorus.new()
				"eq": effect = AudioEffectEQ6.new()
				"compressor": effect = AudioEffectCompressor.new()
				"limiter": effect = AudioEffectLimiter.new()
				_:
					_send_response({"error": "Unknown effect type: %s" % effect_type})
					return
			AudioServer.add_bus_effect(bus_idx, effect)
			_send_response({"success": true, "action": "add", "effect_type": effect_type, "index": AudioServer.get_bus_effect_count(bus_idx) - 1})
		"remove":
			var idx: int = int(params.get("index", 0))
			AudioServer.remove_bus_effect(bus_idx, idx)
			_send_response({"success": true, "action": "remove", "index": idx})
		"configure":
			var idx: int = int(params.get("index", 0))
			if idx < 0 or idx >= AudioServer.get_bus_effect_count(bus_idx):
				_send_response({"error": "Effect index out of range: %d" % idx})
				return
			var eff: AudioEffect = AudioServer.get_bus_effect(bus_idx, idx)
			var applied: Array = []
			var props: Dictionary = params.get("properties", {})
			for key in props:
				eff.set(key, props[key])
				applied.append(str(key))
			if params.has("enabled"):
				AudioServer.set_bus_effect_enabled(bus_idx, idx, bool(params["enabled"]))
				applied.append("enabled")
			_send_response({"success": true, "action": "configure", "index": idx, "applied": applied})
		_:
			_unknown_action("audio_effect", action)


func _cmd_audio_bus_layout(params: Dictionary) -> void:
	var action: String = params.get("action", "list")
	match action:
		"list":
			var buses: Array = []
			for i in AudioServer.bus_count:
				buses.append({"index": i, "name": AudioServer.get_bus_name(i), "volume": AudioServer.get_bus_volume_db(i), "mute": AudioServer.is_bus_mute(i), "solo": AudioServer.is_bus_solo(i), "send": AudioServer.get_bus_send(i), "effect_count": AudioServer.get_bus_effect_count(i)})
			_send_response({"success": true, "action": "list", "buses": buses})
		"add":
			var bus_name: String = params.get("bus_name", "New Bus")
			AudioServer.add_bus()
			var idx: int = AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, bus_name)
			_send_response({"success": true, "action": "add", "bus_name": bus_name, "index": idx})
		"remove":
			var bus_name: String = params.get("bus_name", "")
			var idx: int = AudioServer.get_bus_index(bus_name)
			if idx <= 0:
				_send_response({"error": "Cannot remove bus: %s" % bus_name})
				return
			AudioServer.remove_bus(idx)
			_send_response({"success": true, "action": "remove", "bus_name": bus_name})
		"set_send":
			var bus_name: String = params.get("bus_name", "")
			var send_to: String = params.get("send_to", "Master")
			var idx: int = AudioServer.get_bus_index(bus_name)
			if idx < 0:
				_send_response({"error": "Bus not found: %s" % bus_name})
				return
			AudioServer.set_bus_send(idx, send_to)
			_send_response({"success": true, "action": "set_send", "bus": bus_name, "send_to": send_to})
		_:
			_unknown_action("audio_bus_layout", action)


func _cmd_audio_spatial(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node is AudioStreamPlayer3D:
		_send_response({"error": "AudioStreamPlayer3D not found: %s" % node_path})
		return
	var player: AudioStreamPlayer3D = node as AudioStreamPlayer3D
	var action: String = params.get("action", "get_info")
	if action == "get_info":
		_send_response({"success": true, "max_distance": player.max_distance, "unit_size": player.unit_size, "max_db": player.max_db, "playing": player.playing})
		return
	if params.has("max_distance"):
		player.max_distance = float(params["max_distance"])
	if params.has("unit_size"):
		player.unit_size = float(params["unit_size"])
	if params.has("max_db"):
		player.max_db = float(params["max_db"])
	_send_response({"success": true, "action": "configure"})


# ==========================================================================
# Batch 4: Locale (runtime)
# ==========================================================================

func _cmd_locale(params: Dictionary) -> void:
	var action: String = params.get("action", "get")
	match action:
		"get":
			_send_response({"success": true, "locale": TranslationServer.get_locale()})
		"set":
			var locale: String = params.get("locale", "en")
			TranslationServer.set_locale(locale)
			_send_response({"success": true, "action": "set", "locale": locale})
		"translate":
			var key: String = params.get("key", "")
			var translated: String = tr(key)
			_send_response({"success": true, "key": key, "translated": translated})
		_:
			_unknown_action("locale", action)


# ==========================================================================
# Batch 5: UI Controls + Rendering + Resource Runtime
# ==========================================================================

func _cmd_ui_control(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node is Control:
		_send_response({"error": "Control not found: %s" % node_path})
		return
	var ctrl: Control = node as Control
	var action: String = params.get("action", "get_info")
	match action:
		"grab_focus":
			ctrl.grab_focus()
			_send_response({"success": true, "action": "grab_focus"})
		"release_focus":
			ctrl.release_focus()
			_send_response({"success": true, "action": "release_focus"})
		"configure":
			var applied: Array = []
			if params.has("tooltip"):
				ctrl.tooltip_text = str(params["tooltip"])
				applied.append("tooltip")
			if params.has("mouse_filter"):
				match params["mouse_filter"]:
					"stop": ctrl.mouse_filter = Control.MOUSE_FILTER_STOP
					"pass": ctrl.mouse_filter = Control.MOUSE_FILTER_PASS
					"ignore": ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
				applied.append("mouse_filter")
			if params.has("min_size"):
				var s: Dictionary = params["min_size"]
				ctrl.custom_minimum_size = Vector2(float(s.get("x", 0)), float(s.get("y", 0)))
				applied.append("min_size")
			if params.has("anchor_preset"):
				var preset: int = _resolve_anchor_preset(params["anchor_preset"])
				if preset < 0:
					_send_response({"error": "Invalid anchor_preset: %s" % str(params["anchor_preset"])})
					return
				ctrl.set_anchors_and_offsets_preset(preset as Control.LayoutPreset)
				applied.append("anchor_preset")
			_send_response({"success": true, "action": "configure", "applied": applied})
		"get_info":
			_send_response({"success": true, "size": _variant_to_json(ctrl.size), "position": _variant_to_json(ctrl.position), "has_focus": ctrl.has_focus(), "visible": ctrl.visible, "tooltip": ctrl.tooltip_text, "mouse_filter": ctrl.mouse_filter})
		_:
			_unknown_action("ui_control", action)


func _resolve_anchor_preset(value: Variant) -> int:
	if value is int or value is float:
		return int(value)
	if value is String:
		var names: Dictionary = {
			"top_left": Control.PRESET_TOP_LEFT,
			"top_right": Control.PRESET_TOP_RIGHT,
			"bottom_left": Control.PRESET_BOTTOM_LEFT,
			"bottom_right": Control.PRESET_BOTTOM_RIGHT,
			"center_left": Control.PRESET_CENTER_LEFT,
			"center_top": Control.PRESET_CENTER_TOP,
			"center_right": Control.PRESET_CENTER_RIGHT,
			"center_bottom": Control.PRESET_CENTER_BOTTOM,
			"center": Control.PRESET_CENTER,
			"left_wide": Control.PRESET_LEFT_WIDE,
			"top_wide": Control.PRESET_TOP_WIDE,
			"right_wide": Control.PRESET_RIGHT_WIDE,
			"bottom_wide": Control.PRESET_BOTTOM_WIDE,
			"vcenter_wide": Control.PRESET_VCENTER_WIDE,
			"hcenter_wide": Control.PRESET_HCENTER_WIDE,
			"full_rect": Control.PRESET_FULL_RECT,
		}
		var key: String = (value as String).to_lower()
		if names.has(key):
			return names[key]
	return -1


func _cmd_ui_text(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	var action: String = params.get("action", "get")
	match action:
		"get":
			var text: String = ""
			if node is LineEdit: text = (node as LineEdit).text
			elif node is TextEdit: text = (node as TextEdit).text
			elif node is RichTextLabel: text = (node as RichTextLabel).text
			elif node is Label: text = (node as Label).text
			elif node is Button: text = (node as Button).text
			else:
				_send_response({"error": "Node is not a text control (supported: LineEdit, TextEdit, RichTextLabel, Label, Button): %s" % node.get_class()})
				return
			_send_response({"success": true, "text": text})
		"set":
			var text: String = str(params.get("text", ""))
			if node is LineEdit: (node as LineEdit).text = text
			elif node is TextEdit: (node as TextEdit).text = text
			elif node is RichTextLabel: (node as RichTextLabel).text = text
			elif node is Label: (node as Label).text = text
			elif node is Button: (node as Button).text = text
			else:
				_send_response({"error": "Node is not a text control (supported: LineEdit, TextEdit, RichTextLabel, Label, Button): %s" % node.get_class()})
				return
			_send_response({"success": true, "action": "set"})
		"append":
			var text: String = str(params.get("text", ""))
			if node is TextEdit: (node as TextEdit).text += text
			elif node is RichTextLabel: (node as RichTextLabel).append_text(text)
			elif node is LineEdit: (node as LineEdit).text += text
			elif node is Label: (node as Label).text += text
			elif node is Button: (node as Button).text += text
			else:
				_send_response({"error": "Node is not a text control (supported: LineEdit, TextEdit, RichTextLabel, Label, Button): %s" % node.get_class()})
				return
			_send_response({"success": true, "action": "append"})
		"clear":
			if node is LineEdit: (node as LineEdit).text = ""
			elif node is TextEdit: (node as TextEdit).text = ""
			elif node is RichTextLabel: (node as RichTextLabel).clear()
			else:
				_send_response({"error": "Node is not a text control (LineEdit/TextEdit/RichTextLabel): %s" % node.get_class()})
				return
			_send_response({"success": true, "action": "clear"})
		"bbcode":
			if node is RichTextLabel:
				(node as RichTextLabel).bbcode_enabled = true
				(node as RichTextLabel).text = str(params.get("text", ""))
			else:
				_send_response({"error": "Node is not a RichTextLabel: %s" % node.get_class()})
				return
			_send_response({"success": true, "action": "bbcode"})
		_:
			_unknown_action("ui_text", action)


func _cmd_ui_popup(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node is Window:
		_send_response({"error": "Window/Popup not found: %s" % node_path})
		return
	var win: Window = node as Window
	var action: String = params.get("action", "popup_centered")
	match action:
		"popup_centered":
			if params.has("size"):
				var s: Dictionary = params["size"]
				win.popup_centered(Vector2i(int(s.get("x", 200)), int(s.get("y", 100))))
			else:
				win.popup_centered()
			_send_response({"success": true, "action": "popup_centered"})
		"popup":
			win.popup()
			_send_response({"success": true, "action": "popup"})
		"hide":
			win.hide()
			_send_response({"success": true, "action": "hide"})
		"get_info":
			_send_response({"success": true, "visible": win.visible, "title": win.title, "size": _variant_to_json(win.size)})
		_:
			_unknown_action("ui_popup", action)


func _cmd_ui_tree(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node is Tree:
		_send_response({"error": "Tree not found: %s" % node_path})
		return
	var tree: Tree = node as Tree
	var action: String = params.get("action", "get_items")
	match action:
		"get_items":
			var items: Array = []
			var root: TreeItem = tree.get_root()
			if root != null:
				_collect_tree_items(root, items, 0)
			_send_response({"success": true, "action": "get_items", "items": items})
		"add":
			var text: String = str(params.get("text", "Item"))
			var root: TreeItem = tree.get_root()
			if root == null:
				root = tree.create_item()
			var item: TreeItem = tree.create_item(root)
			item.set_text(int(params.get("column", 0)), text)
			_send_response({"success": true, "action": "add", "text": text})
		_:
			_unknown_action("ui_tree", action)

func _collect_tree_items(item: TreeItem, result: Array, depth: int) -> void:
	var col: int = 0
	result.append({"text": item.get_text(col), "depth": depth, "collapsed": item.collapsed})
	var child: TreeItem = item.get_first_child()
	while child != null:
		_collect_tree_items(child, result, depth + 1)
		child = child.get_next()


func _cmd_ui_item_list(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	var action: String = params.get("action", "get_items")
	if node is ItemList:
		var il: ItemList = node as ItemList
		match action:
			"get_items":
				var items: Array = []
				for i in il.item_count:
					items.append({"index": i, "text": il.get_item_text(i), "selected": il.is_selected(i)})
				_send_response({"success": true, "items": items})
			"select":
				il.select(int(params.get("index", 0)))
				_send_response({"success": true, "action": "select"})
			"add":
				il.add_item(str(params.get("text", "Item")))
				_send_response({"success": true, "action": "add"})
			"remove":
				il.remove_item(int(params.get("index", 0)))
				_send_response({"success": true, "action": "remove"})
			"clear":
				il.clear()
				_send_response({"success": true, "action": "clear"})
			_:
				_unknown_action("ui_item_list", action)
	elif node is OptionButton:
		var ob: OptionButton = node as OptionButton
		match action:
			"get_items":
				var items: Array = []
				for i in ob.item_count:
					items.append({"index": i, "text": ob.get_item_text(i)})
				_send_response({"success": true, "items": items, "selected": ob.selected})
			"select":
				ob.select(int(params.get("index", 0)))
				_send_response({"success": true, "action": "select"})
			"add":
				ob.add_item(str(params.get("text", "Item")))
				_send_response({"success": true, "action": "add"})
			_:
				_send_response({"error": "Unknown action for OptionButton: %s" % action})
	else:
		_send_response({"error": "Node is not ItemList or OptionButton"})


func _cmd_ui_tabs(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	var action: String = params.get("action", "get_tabs")
	if node is TabContainer:
		var tc: TabContainer = node as TabContainer
		match action:
			"get_tabs":
				var tabs: Array = []
				for i in tc.get_tab_count():
					tabs.append({"index": i, "title": tc.get_tab_title(i)})
				_send_response({"success": true, "tabs": tabs, "current": tc.current_tab})
			"set_current":
				tc.current_tab = int(params.get("index", 0))
				_send_response({"success": true, "action": "set_current"})
			"set_title":
				tc.set_tab_title(int(params.get("index", 0)), str(params.get("title", "")))
				_send_response({"success": true, "action": "set_title"})
			_:
				_unknown_action("ui_tabs", action)
	elif node is TabBar:
		var tb: TabBar = node as TabBar
		match action:
			"get_tabs":
				var tabs: Array = []
				for i in tb.tab_count:
					tabs.append({"index": i, "title": tb.get_tab_title(i)})
				_send_response({"success": true, "tabs": tabs, "current": tb.current_tab})
			"set_current":
				tb.current_tab = int(params.get("index", 0))
				_send_response({"success": true, "action": "set_current"})
			_:
				_unknown_action("ui_tabs", action)
	else:
		_send_response({"error": "Node is not TabContainer or TabBar"})


func _cmd_ui_menu(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node is PopupMenu:
		_send_response({"error": "PopupMenu not found: %s" % node_path})
		return
	var menu: PopupMenu = node as PopupMenu
	var action: String = params.get("action", "get_items")
	match action:
		"get_items":
			var items: Array = []
			for i in menu.item_count:
				items.append({"index": i, "text": menu.get_item_text(i), "checked": menu.is_item_checked(i), "disabled": menu.is_item_disabled(i), "id": menu.get_item_id(i)})
			_send_response({"success": true, "items": items})
		"add":
			var text: String = str(params.get("text", "Item"))
			var id: int = int(params.get("id", -1))
			menu.add_item(text, id)
			_send_response({"success": true, "action": "add"})
		"remove":
			menu.remove_item(int(params.get("index", 0)))
			_send_response({"success": true, "action": "remove"})
		"set_checked":
			menu.set_item_checked(int(params.get("index", 0)), bool(params.get("checked", true)))
			_send_response({"success": true, "action": "set_checked"})
		"clear":
			menu.clear()
			_send_response({"success": true, "action": "clear"})
		_:
			_unknown_action("ui_menu", action)


func _cmd_ui_range(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	var action: String = params.get("action", "get")
	if node is Range:
		var r: Range = node as Range
		if action == "get":
			_send_response({"success": true, "value": r.value, "min": r.min_value, "max": r.max_value, "step": r.step})
			return
		if params.has("value"): r.value = float(params["value"])
		if params.has("min_value"): r.min_value = float(params["min_value"])
		if params.has("max_value"): r.max_value = float(params["max_value"])
		if params.has("step"): r.step = float(params["step"])
		_send_response({"success": true, "action": "set", "value": r.value})
	elif node is ColorPicker:
		var cp: ColorPicker = node as ColorPicker
		if action == "get":
			var c: Color = cp.color
			_send_response({"success": true, "color": {"r": c.r, "g": c.g, "b": c.b, "a": c.a}})
			return
		if params.has("color"):
			var cd: Dictionary = params["color"]
			cp.color = Color(float(cd.get("r", 0)), float(cd.get("g", 0)), float(cd.get("b", 0)), float(cd.get("a", 1)))
		_send_response({"success": true, "action": "set"})
	else:
		_send_response({"error": "Node is not Range or ColorPicker"})


func _cmd_render_settings(params: Dictionary) -> void:
	var vp: Viewport = get_viewport()
	var action: String = params.get("action", "get")
	if action == "get":
		_send_response({"success": true, "msaa_2d": vp.msaa_2d, "msaa_3d": vp.msaa_3d, "screen_space_aa": vp.screen_space_aa, "use_taa": vp.use_taa, "scaling_3d_mode": vp.scaling_3d_mode, "scaling_3d_scale": vp.scaling_3d_scale})
		return
	if params.has("msaa_2d"):
		vp.msaa_2d = int(params["msaa_2d"]) as Viewport.MSAA
	if params.has("msaa_3d"):
		vp.msaa_3d = int(params["msaa_3d"]) as Viewport.MSAA
	if params.has("fxaa"):
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if bool(params["fxaa"]) else Viewport.SCREEN_SPACE_AA_DISABLED
	if params.has("taa"):
		vp.use_taa = bool(params["taa"])
	if params.has("scaling_mode"):
		vp.scaling_3d_mode = int(params["scaling_mode"]) as Viewport.Scaling3DMode
	if params.has("scaling_scale"):
		vp.scaling_3d_scale = float(params["scaling_scale"])
	_send_response({"success": true, "action": "set"})


func _cmd_resource(params: Dictionary) -> void:
	var action: String = params.get("action", "load")
	var res_path: String = params.get("path", "")
	match action:
		"load":
			if not ResourceLoader.exists(res_path):
				_send_response({"error": "Resource not found: %s" % res_path})
				return
			var res: Resource = ResourceLoader.load(res_path)
			if res == null:
				_send_response({"error": "Failed to load resource: %s" % res_path})
				return
			_send_response({"success": true, "action": "load", "path": res_path, "type": res.get_class()})
		"save":
			var node_path: String = params.get("node_path", "")
			var prop: String = params.get("property", "")
			if node_path.is_empty():
				_send_response({"error": "node_path is required for save"})
				return
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null:
				_send_response({"error": "Node not found: %s" % node_path})
				return
			var res = node.get(prop) if not prop.is_empty() else null
			if res is Resource:
				var err: int = ResourceSaver.save(res, res_path)
				_send_response({"success": err == OK, "action": "save", "path": res_path})
			else:
				_send_response({"error": "Property is not a Resource"})
		"exists":
			_send_response({"success": true, "action": "exists", "path": res_path, "exists": ResourceLoader.exists(res_path)})
		_:
			_unknown_action("resource", action)


func _cmd_video(params: Dictionary) -> void:
	var action: String = params.get("action", "play")
	if action == "create":
		var parent_path: String = params.get("parent_path", "/root")
		var parent: Node = get_tree().root.get_node_or_null(parent_path)
		if parent == null:
			_send_response({"error": "Parent not found: %s" % parent_path})
			return
		var vp: VideoStreamPlayer = VideoStreamPlayer.new()
		var video_path: String = params.get("video_path", "")
		if not video_path.is_empty():
			if not ResourceLoader.exists(video_path):
				_send_response({"error": "Video resource not found: %s" % video_path})
				return
			var stream: Resource = ResourceLoader.load(video_path)
			if not stream is VideoStream:
				_send_response({"error": "Resource is not a VideoStream: %s" % video_path})
				return
			vp.stream = stream
		if params.has("volume"):
			vp.volume = float(params["volume"])
		if params.has("autoplay"):
			vp.autoplay = bool(params["autoplay"])
		if params.has("loop") and "loop" in vp:
			vp.set("loop", bool(params["loop"]))
		if params.has("name") and not (params["name"] as String).is_empty():
			vp.name = params["name"]
		parent.add_child(vp)
		if vp.autoplay:
			vp.play()
		_send_response({"success": true, "action": "create", "path": str(vp.get_path())})
		return
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node is VideoStreamPlayer:
		_send_response({"error": "VideoStreamPlayer not found: %s" % node_path})
		return
	var player: VideoStreamPlayer = node as VideoStreamPlayer
	match action:
		"play":
			player.play()
			_send_response({"success": true, "action": "play"})
		"pause":
			player.paused = true
			_send_response({"success": true, "action": "pause"})
		"resume":
			player.paused = false
			_send_response({"success": true, "action": "resume"})
		"stop":
			player.stop()
			_send_response({"success": true, "action": "stop"})
		"seek":
			player.stream_position = float(params.get("position", 0.0))
			_send_response({"success": true, "action": "seek", "position": player.stream_position})
		"get_status":
			_send_response({"success": true, "action": "get_status", "is_playing": player.is_playing(), "paused": player.paused, "position": player.stream_position, "length": player.get_stream_length()})
		_:
			_unknown_action("video", action)


func _cmd_terrain(params: Dictionary) -> void:
	var action: String = params.get("action", "create")
	if action == "create":
		var parent_path: String = params.get("parent_path", "/root")
		var parent: Node = get_tree().root.get_node_or_null(parent_path)
		if parent == null:
			_send_response({"error": "Parent not found: %s" % parent_path})
			return
		var width: int = max(2, int(params.get("width", 16)))
		var depth: int = max(2, int(params.get("depth", 16)))
		var max_height: float = float(params.get("max_height", 1.0))
		var height_data: Array = params.get("height_data", [])
		var heights: Array = []
		for i in range(width * depth):
			var h: float = float(height_data[i]) * max_height if i < height_data.size() else 0.0
			heights.append(h)
		var colors: Array = []
		for i in range(width * depth):
			colors.append(Color.WHITE)
		var mi: MeshInstance3D = MeshInstance3D.new()
		if params.has("name") and not (params["name"] as String).is_empty():
			mi.name = params["name"]
		mi.set_meta("terrain_width", width)
		mi.set_meta("terrain_depth", depth)
		mi.set_meta("terrain_heights", heights)
		mi.set_meta("terrain_colors", colors)
		parent.add_child(mi)
		_terrain_rebuild(mi)
		_send_response({"success": true, "action": "create", "path": str(mi.get_path()), "width": width, "depth": depth})
		return
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node is MeshInstance3D or not node.has_meta("terrain_width"):
		_send_response({"error": "Terrain node not found: %s" % node_path})
		return
	var mesh_node: MeshInstance3D = node as MeshInstance3D
	var t_width: int = mesh_node.get_meta("terrain_width")
	var t_depth: int = mesh_node.get_meta("terrain_depth")
	var t_heights: Array = mesh_node.get_meta("terrain_heights")
	var t_colors: Array = mesh_node.get_meta("terrain_colors")
	match action:
		"get_height":
			var gx: int = int(params.get("x", 0))
			var gz: int = int(params.get("z", 0))
			if gx < 0 or gx >= t_width or gz < 0 or gz >= t_depth:
				_send_response({"error": "Coordinate out of bounds"})
				return
			_send_response({"success": true, "action": "get_height", "x": gx, "z": gz, "height": t_heights[gz * t_width + gx]})
		"modify":
			var cx: float = float(params.get("x", 0))
			var cz: float = float(params.get("z", 0))
			var radius: float = float(params.get("radius", 1.0))
			var delta: float = float(params.get("height_delta", 0.0))
			for z in range(t_depth):
				for x in range(t_width):
					var d: float = Vector2(x - cx, z - cz).length()
					if d <= radius:
						var falloff: float = 1.0 - (d / radius) if radius > 0.0 else 1.0
						t_heights[z * t_width + x] += delta * falloff
			mesh_node.set_meta("terrain_heights", t_heights)
			_terrain_rebuild(mesh_node)
			_send_response({"success": true, "action": "modify"})
		"paint":
			var cx: float = float(params.get("x", 0))
			var cz: float = float(params.get("z", 0))
			var radius: float = float(params.get("radius", 1.0))
			var col_d: Dictionary = params.get("color", {"r": 1, "g": 1, "b": 1, "a": 1})
			var col: Color = Color(float(col_d.get("r", 1)), float(col_d.get("g", 1)), float(col_d.get("b", 1)), float(col_d.get("a", 1)))
			for z in range(t_depth):
				for x in range(t_width):
					if Vector2(x - cx, z - cz).length() <= radius:
						t_colors[z * t_width + x] = col
			mesh_node.set_meta("terrain_colors", t_colors)
			_terrain_rebuild(mesh_node)
			_send_response({"success": true, "action": "paint"})
		_:
			_unknown_action("terrain", action)


func _terrain_rebuild(mi: MeshInstance3D) -> void:
	var width: int = mi.get_meta("terrain_width")
	var depth: int = mi.get_meta("terrain_depth")
	var heights: Array = mi.get_meta("terrain_heights")
	var colors: Array = mi.get_meta("terrain_colors")
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for z in range(depth - 1):
		for x in range(width - 1):
			var i00: int = z * width + x
			var i10: int = z * width + (x + 1)
			var i01: int = (z + 1) * width + x
			var i11: int = (z + 1) * width + (x + 1)
			var v00: Vector3 = Vector3(x, heights[i00], z)
			var v10: Vector3 = Vector3(x + 1, heights[i10], z)
			var v01: Vector3 = Vector3(x, heights[i01], z + 1)
			var v11: Vector3 = Vector3(x + 1, heights[i11], z + 1)
			for tri in [[i00, v00], [i10, v10], [i01, v01], [i10, v10], [i11, v11], [i01, v01]]:
				st.set_color(colors[tri[0]])
				st.add_vertex(tri[1])
	st.generate_normals()
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	st.set_material(mat)
	mi.mesh = st.commit()


# ══════════════════════════════════════════════════════════════════════════
# 会话统计 / 优雅退出 / 精确帧控制 / 连续截图 / 视频帧录制
# ══════════════════════════════════════════════════════════════════════════

func _update_session_stats() -> void:
	var now: int = Time.get_ticks_usec()
	if _session_start_usec == 0:
		_session_start_usec = now
	_session_last_usec = now
	_session_frames += 1


func _quick_perf_snapshot() -> Dictionary:
	return {
		"fps": snappedf(Engine.get_frames_per_second(), 0.1),
		"frame_time": snappedf(Performance.get_monitor(Performance.TIME_PROCESS), 0.0001),
		"physics_frame_time": snappedf(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS), 0.0001),
		"memory_static": int(Performance.get_monitor(Performance.MEMORY_STATIC)),
		"object_count": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"node_count": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"orphan_nodes": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		"draw_calls": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"primitives": int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
	}


func _session_snapshot() -> Dictionary:
	var now_usec: int = Time.get_ticks_usec()
	var elapsed: float = 0.0
	if _session_start_usec > 0:
		elapsed = float(now_usec - _session_start_usec) / 1000000.0
	var avg_fps: float = 0.0
	if elapsed > 0.0:
		avg_fps = float(_session_frames) / elapsed
	var out: Dictionary = _quick_perf_snapshot()
	out["frames"] = _session_frames
	out["runtime_seconds"] = snappedf(elapsed, 0.01)
	out["avg_fps"] = snappedf(avg_fps, 0.1)
	out["paused"] = get_tree().paused
	var scene: Node = get_tree().current_scene
	out["scene"] = str(scene.scene_file_path) if scene != null and scene.scene_file_path != "" else ""
	var vsize: Vector2 = get_viewport().get_visible_rect().size
	out["window"] = {"width": vsize.x, "height": vsize.y}
	return out


# --- Graceful quit ---
## @note Ask the game to exit. graceful:true (default) propagates NOTIFICATION_WM_CLOSE_REQUEST to every node and emits Window.close_requested, so a game that handles close requests can release audio/resources and call quit itself; graceful:false calls get_tree().quit() immediately. delay_frames waits before asking (default 1 so the reply flushes). fallback_frames > 0 makes the server call get_tree().quit() itself if the game has not exited after that many frames; 0 leaves termination to the plugin grace timeout. The reply is sent BEFORE exit and carries snapshot (runtime_seconds, frames, avg_fps, fps, object_count, node_count, orphan_nodes, memory_static, draw_calls, primitives, paused, scene, window) for the exit report.
func _cmd_quit(params: Dictionary) -> void:
	var graceful: bool = bool(params.get("graceful", true))
	var delay_frames: int = max(0, int(params.get("delay_frames", 1)))
	var fallback_frames: int = max(0, int(params.get("fallback_frames", 0)))
	var exit_code: int = int(params.get("exit_code", 0))
	if _quitting:
		_send_response({"success": true, "quit_requested": true, "already_quitting": true, "graceful": graceful})
		return
	_quitting = true
	var snapshot: Dictionary = _session_snapshot()
	_send_response({
		"success": true,
		"quit_requested": true,
		"graceful": graceful,
		"delay_frames": delay_frames,
		"fallback_frames": fallback_frames,
		"snapshot": snapshot,
		"note": "Reply sent before exit. graceful:true propagates NOTIFICATION_WM_CLOSE_REQUEST so the game can clean up and quit itself; the plugin waits and then terminates if needed.",
	})
	_do_quit(graceful, delay_frames, fallback_frames, exit_code)


func _do_quit(graceful: bool, delay_frames: int, fallback_frames: int, exit_code: int) -> void:
	var tree: SceneTree = get_tree()
	for i in delay_frames:
		await tree.process_frame
	if not graceful:
		tree.quit(exit_code)
		return
	# 模拟玩家的窗口关闭请求：通知整棵树（设了 auto_accept_quit=false 并处理
	# NOTIFICATION_WM_CLOSE_REQUEST 的游戏会在这里释放音频/资源后自行 quit），
	# 再发 Window.close_requested 信号（给用信号而不是 _notification 的写法）。
	tree.root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
	tree.root.close_requested.emit()
	if fallback_frames <= 0:
		return
	for i in fallback_frames:
		await tree.process_frame
	tree.quit(exit_code)


# --- Pause game (alias with readable name) ---
## @note Freeze or resume the SceneTree. paused:true/false still works; or pass action:"pause"|"resume". action:"inspect" lists nodes that still process while paused (PROCESS_MODE_ALWAYS/WHEN_PAUSED) with their callbacks and systems; optional watch:[{node_path, property}] over observe_frames records before/after values. action:"freeze" pauses globally AND temporarily masks ALWAYS/WHEN_PAUSED nodes inside root_path (or node_paths [...]); particles:true holds GPU particle speed_scale; tweens:true requires explicit root_path:"/root" and pauses scene tweens. step_frames/capture_sequence temporarily restore the original modes, then re-freeze. action:"thaw" restores the pause state from before freeze; action:"resume" releases freeze and unpauses. step_frames is the deterministic way to advance while paused.
func _cmd_pause_game(params: Dictionary) -> void:
	var paused: bool = bool(params.get("paused", true))
	var action: String = str(params.get("action", "")).to_lower()
	var scope: Dictionary = {
		"root_path": params.get("root_path", null),
		"node_paths": params.get("node_paths", null),
		"particles": bool(params.get("particles", false)),
		"tweens": bool(params.get("tweens", false)),
	}
	var limit: int = clampi(int(params.get("limit", 12)), 1, 80)
	var watch_raw: Variant = params.get("watch", null)
	var observe_frames: int = clampi(int(params.get("observe_frames", 1)), 1, 300)
	if action == "":
		action = "pause" if paused else "resume"
	if action != "pause" and action != "resume" and action != "inspect" and action != "freeze" and action != "thaw":
		_send_response({"error": "Unknown pause_game action: %s" % action, "actions": ["pause", "resume", "inspect", "freeze", "thaw"]})
		return
	if params.has("action") and params.has("paused"):
		_send_response({"error": "Choose pause_game paused:true/false or action, not both"})
		return
	if params.has("node_paths") and params.has("root_path") and params.get("node_paths") != null and params.get("root_path") != null:
		_send_response({"error": "Select root_path or node_paths, not both"})
		return
	var tree: SceneTree = get_tree()
	match action:
		"inspect":
			var result: Dictionary = _freeze_inspect(scope, limit)
			if not result.has("error") and watch_raw != null:
				if not (watch_raw is Array) or (watch_raw as Array).is_empty():
					result = {"error": "watch must be a non-empty array of {node_path, property}"}
				elif (watch_raw as Array).size() > 24:
					result = {"error": "watch has too many entries (max 24)"}
				else:
					var wres: Dictionary = await _freeze_watch_rows(watch_raw, observe_frames)
					if wres.has("error"):
						result = {"error": wres["error"]}
					else:
						result["watch"] = wres["rows"]
						result["observed_frames"] = wres["observed_frames"]
			_send_response(result)
		"freeze":
			var fres: Dictionary = _freeze_begin(scope)
			if fres.has("error"):
				fres = {"success": false, "action": "freeze", "error": fres["error"], "paused": tree.paused, "frozen": _freeze_active}
			else:
				fres["action"] = "freeze"
			_send_response(fres)
		"thaw":
			var tres: Dictionary = _freeze_release(true)
			tres["action"] = "thaw"
			_send_response(tres)
		"resume":
			var rres: Dictionary
			if _freeze_active:
				rres = _freeze_release(false)
			else:
				tree.paused = false
				rres = {"success": true, "paused": false, "frozen": false}
			rres["action"] = "resume"
			_send_response(rres)
		"pause":
			tree.paused = true
			_send_response({"success": true, "action": "pause", "paused": true, "frozen": _freeze_active, "note": "Tree paused. The interaction server keeps answering; step_frames advances exact frames, pause_game(paused:false) resumes."})


# --- 深度冻结 helpers（pause_game action:freeze） ---
func _freeze_owned(node: Node) -> bool:
	return node == self or is_ancestor_of(node)


func _freeze_select(p: Dictionary) -> Array:
	var tree: SceneTree = get_tree()
	var targets: Array = []
	var paths: Array = []
	if p.get("node_paths", null) is Array:
		paths = p.get("node_paths")
	elif p.get("root_path", null) != null and str(p.get("root_path", "")) != "":
		paths = [str(p.get("root_path"))]
	else:
		var paths_none: Array = [""]
		paths = paths_none
	for raw_path in paths:
		var path: String = str(raw_path)
		var node: Node = tree.current_scene if path == "" else tree.root.get_node_or_null(path)
		if node == null or _freeze_owned(node):
			return []
		if not targets.has(node):
			targets.append(node)
	return targets


func _freeze_nodes(roots: Array) -> Array:
	var todo: Array = roots.duplicate()
	var seen: Dictionary = {}
	var result: Array = []
	var tree: SceneTree = get_tree()
	while not todo.is_empty() and result.size() <= 50000:
		var node: Node = todo.pop_back()
		if not is_instance_valid(node) or _freeze_owned(node) or seen.has(node):
			continue
		seen[node] = true
		if node != tree.root:
			result.append(node)
		for i in range(node.get_child_count() - 1, -1, -1):
			todo.append(node.get_child(i))
	return result


func _freeze_effective(node: Node) -> int:
	var parent: Node = node
	while parent != null and parent.process_mode == Node.PROCESS_MODE_INHERIT:
		parent = parent.get_parent()
	return parent.process_mode if parent != null else Node.PROCESS_MODE_PAUSABLE


func _freeze_validate(p: Dictionary) -> String:
	var roots: Array = _freeze_select(p)
	if roots.is_empty():
		return "Select a valid game node, excluding the bridge"
	if bool(p.get("tweens", false)) and (roots.size() != 1 or roots[0] != get_tree().root):
		return "Tween ownership is not exposed. Set root_path:/root explicitly for scene-wide tween pause."
	return ""


func _freeze_inspect(p: Dictionary, limit: int) -> Dictionary:
	var tree: SceneTree = get_tree()
	var roots: Array = _freeze_select(p)
	if roots.is_empty():
		return {"error": "Select a valid game node, excluding the bridge"}
	var list: Array = _freeze_nodes(roots)
	var candidates: int = 0
	var shown: Array = []
	var callbacks_count: int = 0
	var systems: Dictionary = {"timers": 0, "animations": 0, "gpu_particles": 0, "physics_bodies": 0, "scene_tweens": tree.get_processed_tweens().size()}
	for node in list:
		if node is Timer:
			systems["timers"] = int(systems["timers"]) + 1
		if node is AnimationPlayer or node is AnimationTree:
			systems["animations"] = int(systems["animations"]) + 1
		if node is GPUParticles2D or node is GPUParticles3D:
			systems["gpu_particles"] = int(systems["gpu_particles"]) + 1
		if node is PhysicsBody2D or node is PhysicsBody3D:
			systems["physics_bodies"] = int(systems["physics_bodies"]) + 1
		var mode: int = _freeze_effective(node)
		if mode != Node.PROCESS_MODE_ALWAYS and mode != Node.PROCESS_MODE_WHEN_PAUSED:
			continue
		candidates += 1
		var callbacks: Array = []
		if node.is_processing():
			callbacks.append("process")
		if node.is_physics_processing():
			callbacks.append("physics")
		if node.is_processing_internal() or node.is_physics_processing_internal():
			callbacks.append("internal")
		if node.is_processing_input() or node.is_processing_unhandled_input():
			callbacks.append("input")
		if callbacks.is_empty():
			continue
		callbacks_count += 1
		if shown.size() >= limit:
			continue
		shown.append({
			"path": str(node.get_path()), "type": node.get_class(),
			"mode": FREEZE_MODES[node.process_mode], "effective": FREEZE_MODES[mode],
			"can_process": node.can_process(), "callbacks": callbacks,
		})
	return {
		"success": true, "action": "inspect", "paused": tree.paused, "frozen": _freeze_active,
		"scanned": list.size(), "eligible_when_paused": candidates, "with_callbacks": callbacks_count,
		"nodes": shown, "truncated": callbacks_count > shown.size() or list.size() > 50000,
		"systems": systems, "overrides": _freeze_stored.size(), "held_tweens": _freeze_tweens.size(),
		"limits": "Eligibility, not measured activity. Signals, deferred work, SceneTreeTimers and threads can run. Physics pauses globally. GPU particles and scene-wide Tweens need explicit controls.",
	}


func _freeze_watch_read(entry: Dictionary) -> Variant:
	var tree: SceneTree = get_tree()
	var node: Node = tree.root.get_node_or_null(str(entry.get("node_path", "")))
	var prop: String = str(entry.get("property", ""))
	if node == null or not (prop in node):
		return {"missing": true}
	var item: Variant = _variant_to_json(node.get(prop))
	var json_str: String = JSON.stringify(item)
	return item if json_str.length() <= 280 else {"size": json_str.length(), "digest": json_str.sha256_text()}


func _freeze_watch_rows(watch_raw: Variant, observe_frames: int) -> Dictionary:
	var rows: Array = []
	var arr: Array = watch_raw
	for entry in arr:
		if not (entry is Dictionary) or not (entry as Dictionary).has("node_path") or not (entry as Dictionary).has("property"):
			return {"error": "each watch entry needs node_path and property"}
		var ed: Dictionary = entry
		rows.append({"node_path": str(ed["node_path"]), "property": str(ed["property"]), "before": _freeze_watch_read(ed)})
	for i in observe_frames:
		await get_tree().process_frame
	for i in rows.size():
		var ed2: Dictionary = arr[i]
		var row: Dictionary = rows[i]
		row["after"] = _freeze_watch_read(ed2)
		row["changed"] = JSON.stringify(row["before"]) != JSON.stringify(row["after"])
	return {"rows": rows, "observed_frames": observe_frames}


func _freeze_hold(node: Node) -> void:
	var tree: SceneTree = get_tree()
	if not is_instance_valid(node) or node == tree.root or _freeze_owned(node) or not node.is_inside_tree():
		return
	var id: int = node.get_instance_id()
	var entry: Dictionary = _freeze_stored.get(id, {})
	if node.can_process():
		if not entry.has("mode"):
			entry["mode"] = node.process_mode
		node.process_mode = Node.PROCESS_MODE_PAUSABLE
	if _freeze_particles and (node is GPUParticles2D or node is GPUParticles3D) and node.speed_scale != 0.0:
		if not entry.has("speed"):
			entry["speed"] = node.speed_scale
		node.speed_scale = 0.0
	if not entry.is_empty():
		entry["ref"] = weakref(node)
		_freeze_stored[id] = entry


func _freeze_hold_tweens() -> void:
	if not _freeze_active or _freeze_stepping or not _freeze_all_tweens:
		return
	for tween in get_tree().get_processed_tweens():
		if tween != null and tween.is_valid() and tween.is_running():
			tween.pause()
			_freeze_tweens.append(weakref(tween))


func _freeze_on_node_added(node: Node) -> void:
	if not _freeze_active or _freeze_stepping or _freeze_owned(node):
		return
	for ref in _freeze_roots:
		var root: Node = ref.get_ref()
		if root != null and (root == node or root.is_ancestor_of(node)):
			_freeze_hold(node)
			if not node.is_node_ready():
				node.ready.connect(_freeze_after_ready.bind(weakref(node)), CONNECT_ONE_SHOT)
			return


func _freeze_after_ready(ref: WeakRef) -> void:
	var node: Node = ref.get_ref()
	if node == null or not _freeze_active or _freeze_stepping or not node.is_inside_tree():
		return
	for root_ref in _freeze_roots:
		var root: Node = root_ref.get_ref()
		if root != null and (root == node or root.is_ancestor_of(node)):
			_freeze_hold(node)
			return


func _freeze_restore_one(id: int) -> void:
	if not _freeze_stored.has(id):
		return
	var entry: Dictionary = _freeze_stored[id]
	_freeze_stored.erase(id)
	var node: Node = entry.get("ref", null).get_ref() if entry.get("ref", null) != null else null
	if node != null and is_instance_valid(node):
		if entry.has("mode"):
			node.process_mode = int(entry["mode"])
		if entry.has("speed"):
			node.speed_scale = float(entry["speed"])


func _freeze_on_node_removed(node: Node) -> void:
	_freeze_restore_one(node.get_instance_id())


func _freeze_restore_all() -> void:
	for id in _freeze_stored.keys():
		_freeze_restore_one(int(id))
	for ref in _freeze_tweens:
		var tween: Tween = ref.get_ref()
		if tween != null and tween.is_valid() and not tween.is_running():
			tween.play()
	_freeze_tweens.clear()


func _freeze_begin(p: Dictionary) -> Dictionary:
	if _freeze_active:
		return {"error": "A freeze is active. Resume before changing its scope."}
	var reason: String = _freeze_validate(p)
	if reason != "":
		return {"error": reason}
	var roots: Array = _freeze_select(p)
	var list: Array = _freeze_nodes(roots)
	if list.size() > 50000:
		return {"error": "Freeze scope exceeds 50000 nodes. Choose a smaller subtree."}
	var tree: SceneTree = get_tree()
	_freeze_was_paused = tree.paused
	_freeze_particles = bool(p.get("particles", false))
	_freeze_all_tweens = bool(p.get("tweens", false))
	for root in roots:
		_freeze_roots.append(weakref(root))
	_freeze_active = true
	tree.paused = true
	tree.node_added.connect(_freeze_on_node_added)
	tree.node_removed.connect(_freeze_on_node_removed)
	for node in list:
		_freeze_hold(node)
	_freeze_hold_tweens()
	if _freeze_all_tweens:
		tree.process_frame.connect(_freeze_hold_tweens)
	return {"success": true, "paused": true, "frozen": true, "scanned": list.size(), "overrides": _freeze_stored.size(), "held_tweens": _freeze_tweens.size(), "previous_paused": _freeze_was_paused}


func _freeze_release(restore_pause: bool = false) -> Dictionary:
	var tree: SceneTree = get_tree()
	var count: int = _freeze_stored.size()
	if _freeze_active:
		_freeze_active = false
		_freeze_stepping = false
		if tree.node_added.is_connected(_freeze_on_node_added):
			tree.node_added.disconnect(_freeze_on_node_added)
		if tree.node_removed.is_connected(_freeze_on_node_removed):
			tree.node_removed.disconnect(_freeze_on_node_removed)
		if tree.process_frame.is_connected(_freeze_hold_tweens):
			tree.process_frame.disconnect(_freeze_hold_tweens)
		_freeze_restore_all()
		_freeze_roots.clear()
		tree.paused = _freeze_was_paused if restore_pause else false
	return {"success": true, "paused": tree.paused, "frozen": false, "restored": count}


func _freeze_start_step() -> void:
	if _freeze_active:
		_freeze_stepping = true
		_freeze_restore_all()
	get_tree().paused = false


func _freeze_finish_step(paused: bool) -> void:
	var tree: SceneTree = get_tree()
	tree.paused = paused
	if not _freeze_active:
		return
	if not paused:
		_freeze_release(false)
		return
	_freeze_stepping = false
	var targets: Array = []
	for ref in _freeze_roots:
		var node: Node = ref.get_ref()
		if node != null and is_instance_valid(node) and node.is_inside_tree():
			targets.append(node)
	for node2 in _freeze_nodes(targets):
		_freeze_hold(node2)
	_freeze_hold_tweens()


# --- Step exact frames ---
## @note Advance an exact number of frames while frozen. frames defaults to 1; physics:true or frame_type:"physics" steps physics ticks instead of render frames. The tree is paused first and left paused afterwards (pause_after:false resumes instead); one render step temporarily restores freezes/modes for exactly the requested frames and re-freezes, so results are deterministic regardless of FPS/time_scale. If the game (or a pause_on_emit signal) pauses early, interrupted:true and frames is the completed count. Reply reports before/after frame counters and wall time, not a screenshot.
func _cmd_step_frames(params: Dictionary) -> void:
	var frames: int = int(params.get("frames", 1))
	var frame_type: String = str(params.get("frame_type", "render")).to_lower()
	var physics: bool = bool(params.get("physics", false)) or frame_type == "physics"
	var pause_after: bool = bool(params.get("pause_after", true))
	if frame_type != "render" and frame_type != "physics":
		_send_response({"error": "Unknown frame_type: %s" % frame_type, "accepted_values": ["render", "physics"]})
		return
	if frames < 1:
		_send_response({"error": "frames must be >= 1"})
		return
	if frames > 100000:
		_send_response({"error": "frames is too large (max 100000)"})
		return
	var tree: SceneTree = get_tree()
	var was_paused: bool = tree.paused
	var t0: int = Time.get_ticks_msec()
	var res: Dictionary = await _advance_game_frames(frames, "physics" if physics else "render", pause_after, Callable())
	res["physics"] = physics
	res["was_paused"] = was_paused
	res["step_ms"] = Time.get_ticks_msec() - t0
	if res.get("interrupted", false):
		res["note"] = "The tree was paused before all requested frames completed (interrupted:true); frames is the completed count."
	elif not pause_after and not res.get("paused", false):
		res["note"] = "Stepped without re-pausing (pause_after:false)."
	else:
		res["note"] = "The tree is paused after stepping; call pause_game(paused:false) to resume normal play."
	_send_response(res)


func _frame_stamp() -> Dictionary:
	return {"process_frame": Engine.get_process_frames(), "physics_frame": Engine.get_physics_frames(), "drawn": Engine.get_frames_drawn()}


## 精确推进 frames 帧并保持暂停（或按 pause_after）。tick 可选，每帧开始时调用一次。
func _advance_game_frames(frames: int, kind: String, pause_after: bool, tick: Callable) -> Dictionary:
	var tree: SceneTree = get_tree()
	var start_usec: int = Time.get_ticks_usec()
	var before: Dictionary = _frame_stamp()
	var completed: int = frames
	tree.paused = true
	if kind == "physics":
		await tree.physics_frame
		_freeze_start_step()
		for i in frames:
			if tick.is_valid():
				tick.call(i)
			await tree.physics_frame
			if tree.paused:
				completed = i + 1
				break
	else:
		await tree.process_frame
		_freeze_start_step()
		if tick.is_valid():
			tick.call(0)
		for i in range(1, frames):
			await tree.process_frame
			if tree.paused:
				completed = i
				break
			if tick.is_valid():
				tick.call(i)
		if not tree.paused:
			if DisplayServer.get_name() == "headless":
				await tree.process_frame
			else:
				await RenderingServer.frame_post_draw
	var interrupted: bool = tree.paused
	_freeze_finish_step(interrupted or pause_after)
	return {
		"success": true,
		"frames": completed,
		"requested_frames": frames,
		"interrupted": interrupted,
		"frame_type": kind,
		"paused": tree.paused,
		"frozen": _freeze_active,
		"before": before,
		"after": _frame_stamp(),
		"elapsed_us": Time.get_ticks_usec() - start_usec,
	}


# --- Condition helpers (wait_for) ---
func _cond_numeric(v: Variant) -> Variant:
	if v is int or v is float:
		return v
	if v is String and v.length() <= 20 and v.is_valid_int():
		return v.to_int()
	return null


func _cond_bound(x: Variant, actual: Variant) -> Variant:
	if actual is int:
		if x is String and x.length() <= 20 and x.is_valid_int() and str(x.to_int()) == x:
			return x.to_int()
		if x is float and floor(x) == x and absf(x) <= 9007199254740991.0:
			return int(x)
	return x


func _cond_equal(a: Variant, b: Variant) -> bool:
	if typeof(a) != typeof(b):
		if not ((a is int or a is float) and (b is int or b is float)):
			return false
		var whole: Variant = a if a is int else b
		return absf(float(whole)) <= 9007199254740991.0 and float(a) == float(b)
	if a is Array:
		if (a as Array).size() != (b as Array).size():
			return false
		for i in (a as Array).size():
			if not _cond_equal((a as Array)[i], (b as Array)[i]):
				return false
		return true
	if a is Dictionary:
		if (a as Dictionary).size() != (b as Dictionary).size():
			return false
		for k in (a as Dictionary):
			if not (b as Dictionary).has(k) or not _cond_equal((a as Dictionary)[k], (b as Dictionary)[k]):
				return false
		return true
	return a == b


func _cond_matches(value: Variant, op: String, expected_raw: Variant, min_raw: Variant, max_raw: Variant, tolerance: float, relative_tolerance: float, initial: Variant) -> bool:
	var expected: Variant = _cond_bound(expected_raw, value)
	if op == "changed":
		if typeof(value) != typeof(initial) and not ((value is int or value is float) and (initial is int or initial is float)):
			return true
		return not _cond_equal(value, initial)
	if op == "contains":
		if value is String:
			return str(expected) in (value as String)
		if value is Array:
			for item in (value as Array):
				if _cond_equal(item, expected):
					return true
			return false
		if value is Dictionary:
			return (value as Dictionary).has(expected) or (value as Dictionary).has(str(expected))
		return false
	if op == "eq" or op == "ne":
		var equal: bool = _cond_equal(value, expected)
		return equal if op == "eq" else not equal
	if not (value is int or value is float):
		return false
	var expected_num: Variant = _cond_numeric(expected_raw)
	if op == "approx":
		if expected_num == null or not (expected_num is int or expected_num is float):
			return false
		if value is int and (float(value) > 9007199254740991.0 or float(value) < -9007199254740991.0):
			return false
		var tol: float = maxf(tolerance, absf(float(expected_num)) * relative_tolerance)
		return absf(float(value) - float(expected_num)) <= tol
	if op == "between":
		var low: Variant = _cond_numeric(min_raw)
		var high: Variant = _cond_numeric(max_raw)
		if low == null or high == null:
			return false
		return float(value) >= float(low) and float(value) <= float(high)
	if expected_num == null:
		return false
	match op:
		"gt":
			return float(value) > float(expected_num)
		"gte":
			return float(value) >= float(expected_num)
		"lt":
			return float(value) < float(expected_num)
		"lte":
			return float(value) <= float(expected_num)
	return false


# --- Wait for a property condition or a signal token ---
## @note Blocks until a condition is met or timeout_ms (default 3000, max 105000) expires. Mode A: node_path exists (exists:false waits for deletion) or node_path + property + op + value. ops: eq (default), ne, gt, gte, lt, lte, between (min/max inclusive), contains (array item / dict key / substring), changed (different from the first observation), approx (tolerance default 0.000001 plus relative_tolerance). path selects a nested field: "stats.hits.0" or ["stats","hits",0]. stable_frames (default 1) requires N consecutive matching observations. frame_type:"physics" checks on physics frames. pause_on_match:true pauses the tree when matched; freeze:{root_path,...} also masks ALWAYS/when-paused nodes (requires pause_on_match). Mode B: token from await_signal waits for that signal (consumes the token); args are returned. On timeout returns {error, timed_out:true, value}. Checked immediately once, then once per frame.
func _cmd_wait_for(params: Dictionary) -> void:
	var token: String = str(params.get("token", ""))
	var node_path: String = str(params.get("node_path", ""))
	var prop: String = str(params.get("property", ""))
	var timeout_ms: int = clampi(int(params.get("timeout_ms", 3000)), 1, 105000)
	var frame_type: String = str(params.get("frame_type", "render")).to_lower()
	var stable_frames: int = clampi(int(params.get("stable_frames", 1)), 1, 600)
	var pause_on_match: bool = bool(params.get("pause_on_match", false))
	var freeze_raw: Variant = params.get("freeze", null)
	var exists: bool = bool(params.get("exists", true))
	var op: String = str(params.get("op", "eq")).to_lower()
	var value: Variant = params.get("value", null)
	var path_raw: Variant = params.get("path", null)
	var min_v: Variant = params.get("min", null)
	var max_v: Variant = params.get("max", null)
	var tolerance: float = float(params.get("tolerance", 0.000001))
	var relative_tolerance: float = float(params.get("relative_tolerance", 0.0))
	if frame_type != "render" and frame_type != "physics":
		_send_response({"error": "frame_type must be render or physics", "accepted_values": ["render", "physics"]})
		return
	if op != "eq" and op != "ne" and op != "gt" and op != "gte" and op != "lt" and op != "lte" and op != "between" and op != "contains" and op != "changed" and op != "approx":
		_send_response({"error": "Unknown op: %s" % op, "accepted_ops": COND_OPS})
		return
	if freeze_raw != null:
		if not (freeze_raw is Dictionary):
			_send_response({"error": "freeze must be an object like {root_path:\"/root/Game\"}"})
			return
		if not pause_on_match or token != "":
			_send_response({"error": "Set freeze on await_signal or use a node condition with pause_on_match:true"})
			return
		var fr: Dictionary = freeze_raw
		if _freeze_active:
			_send_response({"error": "A freeze is already active"})
			return
		if not fr.is_empty():
			var freason: String = _freeze_validate(fr)
			if freason != "":
				_send_response({"error": freason})
				return
	if token == "":
		if node_path == "":
			_send_response({"error": "Provide node_path (condition wait) or token (from await_signal)"})
			return
		if prop == "":
			if params.has("op") or params.has("value") or params.has("path") or params.has("min") or params.has("max") or params.has("tolerance") or params.has("relative_tolerance"):
				_send_response({"error": "A property comparison requires property"})
				return
			if params.has("exists") and not (params.get("exists") is bool):
				_send_response({"error": "exists must be true or false"})
				return
		else:
			if params.has("exists"):
				_send_response({"error": "exists checks a node without a property"})
				return
			if op == "between":
				var low_n: Variant = _cond_numeric(min_v)
				var high_n: Variant = _cond_numeric(max_v)
				if low_n == null or high_n == null or float(low_n) > float(high_n):
					_send_response({"error": "between requires numeric min <= max"})
					return
			elif op != "changed" and not params.has("value"):
				_send_response({"error": "Specify a comparison value"})
				return
			if (op == "gt" or op == "gte" or op == "lt" or op == "lte") and _cond_numeric(value) == null:
				_send_response({"error": "Numeric comparison requires a number or decimal integer"})
				return
			if op == "approx" and _cond_numeric(value) == null:
				_send_response({"error": "approx requires a numeric value"})
				return
			if op != "approx" and (params.has("tolerance") or params.has("relative_tolerance")):
				_send_response({"error": "Tolerances require op:\"approx\""})
				return
	var tree: SceneTree = get_tree()
	var start_ms: int = Time.get_ticks_msec()
	var deadline_ms: int = start_ms + timeout_ms
	var fields: Array = []
	if path_raw is String and str(path_raw) != "":
		fields = (path_raw as String).split(".", false)
	elif path_raw is Array:
		fields = path_raw
	var consecutive: int = 0
	var initial: Variant = null
	var initialized: bool = false
	var last: Variant = null
	while true:
		if token != "":
			var waiter: Dictionary = _signal_waiters.get(token, {})
			if waiter.is_empty():
				_send_response({"error": "Unknown or expired signal token", "token": token})
				return
			if waiter.get("done", false):
				var values: Array = []
				for arg in waiter.get("args", []):
					values.append(_variant_to_json(arg))
				var sname: String = str(waiter.get("signal_name", ""))
				var fz: Variant = waiter.get("freeze", null)
				_finish_waiter(token, waiter)
				if fz == null and pause_on_match:
					tree.paused = true
				var res: Dictionary = {"success": true, "received": true, "args": values, "signal_name": sname, "at": _frame_stamp()}
				if fz is Dictionary:
					res["freeze"] = fz
					if (fz as Dictionary).has("error"):
						res["success"] = false
						res["error"] = (fz as Dictionary)["error"]
				_send_response(res)
				return
			if Time.get_ticks_msec() / 1000.0 >= float(waiter.get("deadline", 0.0)):
				_finish_waiter(token, waiter)
				_send_response({"error": "Signal expired", "timed_out": true})
				return
		else:
			var hit: bool = false
			var node: Node = tree.root.get_node_or_null(node_path)
			if prop == "":
				last = node != null
				hit = bool(last) == exists
			elif node == null:
				hit = false
			elif not (prop in node):
				_send_response({"error": "Unknown property %s on %s" % [prop, node_path]})
				return
			else:
				var cur: Variant = _variant_to_json(node.get(prop))
				var available: bool = true
				for field in fields:
					var key: String = str(int(field)) if (field is int or field is float) else str(field)
					if cur is Dictionary and (cur as Dictionary).has(key):
						cur = (cur as Dictionary)[key]
					elif cur is Array and key.length() <= 8 and key.is_valid_int() and key == str(key.to_int()) and key.to_int() >= 0 and key.to_int() < (cur as Array).size():
						cur = (cur as Array)[key.to_int()]
					else:
						available = false
						cur = null
						break
				last = cur
				if available and not initialized:
					initial = cur
					initialized = true
				hit = available and _cond_matches(cur, op, value, min_v, max_v, tolerance, relative_tolerance, initial)
			consecutive = consecutive + 1 if hit else 0
			if consecutive >= stable_frames:
				var out: Dictionary = {"success": true, "matched": true, "value": last, "at": _frame_stamp(), "elapsed_ms": Time.get_ticks_msec() - start_ms}
				if freeze_raw is Dictionary and not (freeze_raw as Dictionary).is_empty():
					var fres: Dictionary = _freeze_begin(freeze_raw)
					out["freeze"] = fres
					if fres.has("error"):
						out["success"] = false
						out["error"] = fres["error"]
				elif pause_on_match:
					tree.paused = true
				_send_response(out)
				return
		if Time.get_ticks_msec() >= deadline_ms:
			_send_response({"error": "Condition timed out", "timed_out": true, "value": last, "at": _frame_stamp(), "elapsed_ms": Time.get_ticks_msec() - start_ms})
			return
		if frame_type == "physics":
			await tree.physics_frame
		else:
			await tree.process_frame


func _safe_file_prefix(raw: String, default_prefix: String) -> String:
	var p: String = raw.strip_edges()
	if p == "":
		return default_prefix
	var out: String = ""
	for i in p.length():
		var ch: String = p[i]
		if "/\\:*?\"<>|".contains(ch) or ch == " ":
			out += "_"
		else:
			out += ch
	if out == "":
		return default_prefix
	return out


## 依次在指定帧偏移处抓图（连续/精确捕获与 run_sequence 的 capture/capture_frames 共用）。
## targets 为升序的非负整数偏移，表示「再前进多少帧后抓取」。
## step=true 时按暂停态逐帧推进（tree.paused 保持 true），否则按真实渲染帧等待；
## physics=true 时按物理帧等待/步进。结果记录追加进 captures，worker 任务进 tasks。
func _run_capture_targets(targets: Array, dir_info: Dictionary, spec: Dictionary, prefix: String, step_mode: bool, physics: bool, captures: Array, tasks: Array, extra_fields: Dictionary = {}) -> void:
	var tree: SceneTree = get_tree()
	var dir_display: String = str(dir_info["display"])
	if dir_display.ends_with("/") and dir_display.length() > 1:
		dir_display = dir_display.substr(0, dir_display.length() - 1)
	var dir_target: String = str(dir_info["target"])
	var base_display_prefix: String = dir_display + "/" + prefix
	var base_target_prefix: String = dir_target + "/" + prefix
	if step_mode:
		var stepped: int = 0
		for target in targets:
			while stepped < int(target):
				if physics:
					await _step_one_physics_frame(tree)
				else:
					await _step_one_render_frame(tree)
				stepped += 1
			var extra: Dictionary = {"frame": int(target), "index": captures.size(), "stepped": true}
			for ek in extra_fields.keys():
				extra[ek] = extra_fields[ek]
			var rec: Dictionary = _capture_and_queue(spec["grab"], spec, base_display_prefix + "_f%05d" % int(target), base_target_prefix + "_f%05d" % int(target), tasks, extra)
			captures.append(rec)
			_apply_capture_backpressure(tasks, CAPTURE_MAX_PENDING)
		return
	if physics:
		var phys_elapsed: int = 0
		for target in targets:
			while phys_elapsed < int(target):
				await tree.physics_frame
				phys_elapsed += 1
			await _await_rendered_frame()
			var extra_p: Dictionary = {"frame": int(target), "index": captures.size()}
			for ek2 in extra_fields.keys():
				extra_p[ek2] = extra_fields[ek2]
			var rec_p: Dictionary = _capture_and_queue(spec["grab"], spec, base_display_prefix + "_f%05d" % int(target), base_target_prefix + "_f%05d" % int(target), tasks, extra_p)
			captures.append(rec_p)
			_apply_capture_backpressure(tasks, CAPTURE_MAX_PENDING)
		return
	# 非步进、渲染帧：偏移 0 对应当前正在渲染的这一帧（本次命令处理帧），
	# 偏移 N 再额外前进 N 帧；等待次数 = 偏移 + 1。
	var elapsed: int = -1
	for target in targets:
		if elapsed == -1:
			await _await_rendered_frame()
			elapsed = 0
		while elapsed < int(target):
			await _await_rendered_frame()
			elapsed += 1
		var extra_r: Dictionary = {"frame": int(target), "index": captures.size()}
		for ek3 in extra_fields.keys():
			extra_r[ek3] = extra_fields[ek3]
		var rec_r: Dictionary = _capture_and_queue(spec["grab"], spec, base_display_prefix + "_f%05d" % int(target), base_target_prefix + "_f%05d" % int(target), tasks, extra_r)
		captures.append(rec_r)
		_apply_capture_backpressure(tasks, CAPTURE_MAX_PENDING)


## @note Capture several exact frames in ONE call and save them to save_dir (absolute OS path or user://; created if missing). Give frames:[0, 2, 5, ...] (frame offsets to advance before each capture; 0 = the frame being rendered now) or count + every (or interval) to capture at every, 2*every, ... count*every. format defaults to "jpg" (quality 1-100, default 85) for speed; png also accepted; width/height/scale/region work like screenshot. When the tree is paused (or step:true) frames are advanced deterministically one by one (tree stays paused); otherwise real render frames are awaited. Captures return file paths only (no base64); files are written on worker threads so frame cadence is preserved.
func _cmd_capture_sequence(params: Dictionary) -> void:
	var frames_raw: Variant = params.get("frames", null)
	var count: int = int(params.get("count", 0))
	var every: int = int(params.get("every", 1))
	var interval: int = int(params.get("interval", 0))
	var save_dir_raw: String = str(params.get("save_dir", ""))
	var sheet_path_raw: String = str(params.get("sheet_path", ""))
	var prefix_raw: String = str(params.get("prefix", "frame"))
	var format_raw: String = str(params.get("format", ""))
	var quality_raw: int = int(params.get("quality", 0))
	var width: int = int(params.get("width", 0))
	var height: int = int(params.get("height", 0))
	var scale: float = float(params.get("scale", 0.0))
	var max_width_raw: int = int(params.get("max_width", 0))
	var max_height_raw: int = int(params.get("max_height", 0))
	var region: Variant = params.get("region", null)
	var step_raw: Variant = params.get("step", null)
	var physics: bool = bool(params.get("physics", false))
	var layout: String = str(params.get("layout", "frames")).to_lower()
	var columns: int = int(params.get("columns", 0))
	var compare: bool = bool(params.get("compare", false))
	var pixel_tolerance_raw: int = int(params.get("pixel_tolerance", 0))
	var pixel_tolerance: int = clampi(pixel_tolerance_raw, 0, 255)
	if layout != "frames" and layout != "sheet":
		_send_response({"error": "layout must be \"frames\" or \"sheet\"", "accepted_values": ["frames", "sheet"]})
		return
	if max_width_raw < 0 or max_height_raw < 0 or max_width_raw > 16384 or max_height_raw > 16384:
		_send_response({"error": "max_width/max_height must be 0..16384 (0 = no bound)"})
		return
	if (max_width_raw > 0 or max_height_raw > 0) and (width > 0 or height > 0 or scale > 0.0):
		_send_response({"error": "Pass max_width/max_height or width/height/scale, not both"})
		return
	if columns != 0 and (columns < 1 or columns > 8):
		_send_response({"error": "columns must be 1..8"})
		return
	if pixel_tolerance_raw < 0 or pixel_tolerance_raw > 255:
		_send_response({"error": "pixel_tolerance must be 0..255"})
		return
	if interval > 0:
		every = interval
	var targets: Array = []
	if frames_raw is Array:
		for v in (frames_raw as Array):
			var off: int = int(v)
			if off < 0:
				_send_response({"error": "frames must contain non-negative frame offsets", "frames": str(frames_raw)})
				return
			if not targets.has(off):
				targets.append(off)
		targets.sort()
	elif count > 0:
		if every < 1:
			_send_response({"error": "every/interval must be >= 1"})
			return
		if count > 1000:
			_send_response({"error": "count is too large (max 1000)"})
			return
		for i in count:
			targets.append(every * (i + 1))
	else:
		_send_response({
			"error": "frames array or count is required",
			"hint": "Pass frames:[0, 3, 6] (offsets to advance before each capture) or count:10 with every:2.",
		})
		return
	if targets.is_empty():
		_send_response({"error": "frames is empty: pass at least one frame offset"})
		return
	if targets.size() > 1000:
		_send_response({"error": "too many frames (max 1000 per call)"})
		return
	if layout == "sheet" and targets.size() < 2:
		_send_response({"error": "layout:\"sheet\" needs at least 2 frames"})
		return
	if compare and targets.size() < 2:
		_send_response({"error": "compare needs at least 2 frames (use screenshot compare_to for a single earlier PNG)"})
		return
	var dir_info: Dictionary = _prepare_output_dir(save_dir_raw, "save_dir")
	if not dir_info.get("ok", false):
		_send_response(dir_info.get("payload", {"error": "invalid save_dir"}))
		return
	var opt_res: Dictionary = _normalize_capture_options(format_raw, quality_raw, width, height, scale, region, "jpg", 85)
	if not opt_res.get("ok", false):
		_send_response({"error": opt_res.get("error", "invalid capture options")})
		return
	if max_width_raw > 0:
		opt_res["grab"]["max_width"] = max_width_raw
	if max_height_raw > 0:
		opt_res["grab"]["max_height"] = max_height_raw
	var tree: SceneTree = get_tree()
	var step_mode: bool = bool(step_raw) if step_raw != null else tree.paused
	var auto_paused: bool = false
	if step_mode and not tree.paused:
		tree.paused = true
		auto_paused = true
	var prefix: String = _safe_file_prefix(prefix_raw, "frame")
	var tasks: Array = []
	var captures: Array = []
	var t0: int = Time.get_ticks_msec()
	await _run_capture_targets(targets, dir_info, opt_res, prefix, step_mode, physics, captures, tasks)
	await _finish_all_captures(tasks)
	var ok_count: int = 0
	var failures: Array = []
	for rec in captures:
		if rec.get("ok", true):
			ok_count += 1
		else:
			failures.append({"frame": rec.get("frame", null), "path": rec.get("path", ""), "error": rec.get("error", "capture failed")})
	var payload: Dictionary = {
		"success": ok_count == captures.size(),
		"save_dir": dir_info["display"],
		"count": captures.size(),
		"ok_count": ok_count,
		"failed_count": failures.size(),
		"frames": targets,
		"step": step_mode,
		"physics": physics,
		"format": opt_res["format"],
		"quality": opt_res["quality"],
		"layout": "frames",
		"captures": captures,
		"total_ms": Time.get_ticks_msec() - t0,
	}
	if str(dir_info["target"]) != str(dir_info["display"]):
		payload["resolved_dir"] = dir_info["target"]
	if dir_info.get("dir_created", false):
		payload["directory_created"] = true
	if auto_paused:
		payload["note"] = "step:true paused the game so frames could advance deterministically; the tree is left paused."
	if failures.size() > 0:
		payload["failures"] = failures.slice(0, 10)
	if layout == "sheet" and ok_count == captures.size():
		var sheet_res: Dictionary = _build_capture_sheet(captures, columns, dir_info, prefix, sheet_path_raw)
		if sheet_res.has("error"):
			payload["success"] = false
			payload["error"] = sheet_res["error"]
			payload["sheet_error"] = sheet_res["error"]
		else:
			payload["layout"] = "sheet"
			payload["sheet"] = sheet_res
	if compare and ok_count == captures.size():
		var first_img: Dictionary = _load_rgba_image(_capture_target_path(captures[0]))
		var last_img: Dictionary = _load_rgba_image(_capture_target_path(captures[captures.size() - 1]))
		if not first_img.get("ok", false) or not last_img.get("ok", false):
			payload["success"] = false
			payload["comparison_error"] = str(first_img.get("error", last_img.get("error", "could not load captures")))
		else:
			var a_img: Image = first_img["image"]
			var b_img: Image = last_img["image"]
			if a_img.get_width() != b_img.get_width() or a_img.get_height() != b_img.get_height():
				payload["success"] = false
				payload["comparison_error"] = "First and last capture sizes differ (%dx%d vs %dx%d)" % [a_img.get_width(), a_img.get_height(), b_img.get_width(), b_img.get_height()]
			else:
				payload["comparison"] = _image_difference(a_img, b_img, pixel_tolerance)
				payload["pixel_tolerance"] = pixel_tolerance
	_send_response(payload)


func _capture_target_path(rec: Dictionary) -> String:
	if rec.has("resolved_path") and str(rec["resolved_path"]) != "":
		return str(rec["resolved_path"])
	return str(rec.get("path", ""))


func _load_rgba_image(path: String) -> Dictionary:
	if path == "" or not FileAccess.file_exists(path):
		return {"ok": false, "error": "Capture image file not found: %s" % path}
	var img: Image = Image.new()
	var err: int = img.load(path)
	if err != OK or img.is_empty():
		return {"ok": false, "error": "Could not load capture image %s (%s)" % [path, _error_name(err)]}
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	return {"ok": true, "image": img}


## 把一组同尺寸截图拼成一张联系表（PNG）：默认每格最大 480 宽，总画布上限 1920x1440。
func _build_capture_sheet(recs: Array, columns: int, dir_info: Dictionary, prefix: String, sheet_path_raw: String = "") -> Dictionary:
	var n: int = recs.size()
	var first_res: Dictionary = _load_rgba_image(_capture_target_path(recs[0]))
	if not first_res.get("ok", false):
		return {"error": first_res.get("error", "could not load first capture")}
	var first: Image = first_res["image"]
	var w0: int = first.get_width()
	var h0: int = first.get_height()
	if w0 <= 0 or h0 <= 0 or w0 > 8192 or h0 > 8192:
		return {"error": "Capture size %dx%d cannot be used for a sheet" % [w0, h0]}
	var cols: int = columns if columns > 0 else int(ceil(sqrt(float(n))))
	cols = clampi(cols, 1, mini(8, n))
	var rows: int = int(ceil(float(n) / float(cols)))
	var scale: float = minf(1.0, minf(1920.0 / float(w0 * cols), 1440.0 / float(h0 * rows)))
	var cell_w: int = maxi(1, int(floor(float(w0) * scale)))
	var cell_h: int = maxi(1, int(floor(float(h0) * scale)))
	var sheet: Image = Image.create(cols * cell_w, rows * cell_h, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.0, 0.0, 0.0, 1.0))
	for i in n:
		var rec: Dictionary = recs[i]
		if not rec.get("ok", true):
			return {"error": "Capture %d failed; no sheet built" % i}
		var one_res: Dictionary = _load_rgba_image(_capture_target_path(rec)) if i > 0 else {"ok": true, "image": first}
		if not one_res.get("ok", false):
			return {"error": one_res.get("error", "could not load capture")}
		var img: Image = one_res["image"]
		if img.get_width() != w0 or img.get_height() != h0:
			return {"error": "Capture frames have different sizes; cannot build a sheet"}
		var dx: int = (i % cols) * cell_w
		var dy: int = int(i / cols) * cell_h
		if cell_w == w0 and cell_h == h0:
			sheet.blit_rect(img, Rect2i(0, 0, w0, h0), Vector2i(dx, dy))
		else:
			var small: Image = img.duplicate()
			small.resize(cell_w, cell_h, Image.INTERPOLATE_BILINEAR)
			sheet.blit_rect(small, Rect2i(0, 0, cell_w, cell_h), Vector2i(dx, dy))
	var display_dir: String = str(dir_info["display"])
	if display_dir.ends_with("/") and display_dir.length() > 1:
		display_dir = display_dir.substr(0, display_dir.length() - 1)
	var target_dir: String = str(dir_info["target"])
	var display_path: String = display_dir + "/" + prefix + "_sheet.png"
	var target_path: String = target_dir + "/" + prefix + "_sheet.png"
	var extra_out: Dictionary = {}
	if sheet_path_raw != "":
		var sprep: Dictionary = _prepare_output_path(sheet_path_raw, "sheet.png", "sheet_path")
		if not sprep.get("ok", false):
			return {"error": str(sprep.get("payload", {}).get("error", "invalid sheet_path"))}
		display_path = str(sprep["display"])
		target_path = str(sprep["target"])
		if str(sprep["resolved"]) != "":
			extra_out["resolved_path"] = str(sprep["resolved"])
		if sprep.get("dir_created", false):
			extra_out["directory_created"] = true
	var save_err: int = sheet.save_png(target_path)
	if save_err != OK:
		return {"error": "Failed to save sheet to %s (%s)" % [display_path, _error_name(save_err)]}
	var out: Dictionary = {"path": display_path, "width": sheet.get_width(), "height": sheet.get_height(), "columns": cols, "rows": rows, "format": "png", "bytes": _file_size(target_path)}
	for ek in extra_out.keys():
		out[ek] = extra_out[ek]
	if display_path != target_path and not out.has("resolved_path"):
		out["resolved_path"] = target_path
	return out


## @note Record every rendered frame (or stepped frame when paused / step:true) as an image sequence into save_dir. frames is the number of frames to record (1-100000). Saves <prefix>_00000.jpg... plus <prefix>_manifest.json listing every file, and returns manifest_path / first_path / last_path / avg_fps / avg_frame_ms (files list only with list_files:true). format defaults to "jpg" (quality default 85); width/height/scale/region work like screenshot. Frames are captured at the end of each rendered frame and encoded on worker threads. For a real AVI use godot_run_project movie_path (Godot --write-movie) instead.
func _cmd_record_video(params: Dictionary) -> void:
	var frames: int = int(params.get("frames", 0))
	var save_dir_raw: String = str(params.get("save_dir", ""))
	var prefix_raw: String = str(params.get("prefix", "rec"))
	var format_raw: String = str(params.get("format", ""))
	var quality_raw: int = int(params.get("quality", 0))
	var width: int = int(params.get("width", 0))
	var height: int = int(params.get("height", 0))
	var scale: float = float(params.get("scale", 0.0))
	var region: Variant = params.get("region", null)
	var step_raw: Variant = params.get("step", null)
	var list_files: bool = bool(params.get("list_files", false))
	if frames < 1:
		_send_response({"error": "frames must be >= 1 (number of frames to record)"})
		return
	if frames > 100000:
		_send_response({"error": "frames is too large (max 100000)"})
		return
	var dir_info: Dictionary = _prepare_output_dir(save_dir_raw, "save_dir")
	if not dir_info.get("ok", false):
		_send_response(dir_info.get("payload", {"error": "invalid save_dir"}))
		return
	var opt_res: Dictionary = _normalize_capture_options(format_raw, quality_raw, width, height, scale, region, "jpg", 85)
	if not opt_res.get("ok", false):
		_send_response({"error": opt_res.get("error", "invalid capture options")})
		return
	var tree: SceneTree = get_tree()
	var step_mode: bool = bool(step_raw) if step_raw != null else tree.paused
	if step_mode and not tree.paused:
		tree.paused = true
	var dir_display: String = str(dir_info["display"])
	if dir_display.ends_with("/") and dir_display.length() > 1:
		dir_display = dir_display.substr(0, dir_display.length() - 1)
	var dir_target: String = str(dir_info["target"])
	var prefix: String = _safe_file_prefix(prefix_raw, "rec")
	var tasks: Array = []
	var captures: Array = []
	var intervals: Array = []
	var t0: int = Time.get_ticks_msec()
	var last_usec: int = 0
	for i in frames:
		if step_mode:
			# 第一帧记录当前暂停画面；之后每帧先精确推进一步再抓。
			if i > 0:
				await _step_one_render_frame(tree)
		else:
			await _await_rendered_frame()
		var base_disp: String = dir_display + "/" + prefix + "_%05d" % i
		var base_targ: String = dir_target + "/" + prefix + "_%05d" % i
		var rec: Dictionary = _capture_and_queue(opt_res["grab"], opt_res, base_disp, base_targ, tasks, {"frame_index": i})
		captures.append(rec)
		_apply_capture_backpressure(tasks, CAPTURE_MAX_PENDING)
		var now_u: int = Time.get_ticks_usec()
		if last_usec > 0:
			intervals.append(float(now_u - last_usec) / 1000.0)
		last_usec = now_u
	await _finish_all_captures(tasks)
	var total_ms: int = Time.get_ticks_msec() - t0
	var ok_count: int = 0
	var failures: Array = []
	var file_list: Array = []
	for rec2 in captures:
		if rec2.get("ok", true):
			ok_count += 1
		else:
			failures.append({"frame_index": rec2.get("frame_index", null), "path": rec2.get("path", ""), "error": rec2.get("error", "capture failed")})
		if list_files:
			file_list.append(rec2.get("path", ""))
	var avg_frame_ms: float = 0.0
	if intervals.size() > 0:
		var sum_ms: float = 0.0
		for v in intervals:
			sum_ms += float(v)
		avg_frame_ms = sum_ms / float(intervals.size())
	var avg_fps: float = (1000.0 / avg_frame_ms) if avg_frame_ms > 0.0 else 0.0
	var first_rec: Dictionary = captures[0] if captures.size() > 0 else {}
	var manifest: Dictionary = {
		"frames": frames,
		"ok_count": ok_count,
		"format": opt_res["format"],
		"quality": opt_res["quality"],
		"width": first_rec.get("width", 0),
		"height": first_rec.get("height", 0),
		"step": step_mode,
		"avg_frame_ms": snappedf(avg_frame_ms, 0.01),
		"avg_fps": snappedf(avg_fps, 0.1),
		"total_ms": total_ms,
		"files": [],
	}
	for rec3 in captures:
		manifest["files"].append(rec3.get("path", ""))
	var manifest_display: String = dir_display + "/" + prefix + "_manifest.json"
	var manifest_target: String = dir_target + "/" + prefix + "_manifest.json"
	var manifest_error: String = ""
	var file: FileAccess = FileAccess.open(manifest_target, FileAccess.WRITE)
	if file == null:
		manifest_error = "Could not open %s for writing (%s / error %d)" % [manifest_target, _error_name(FileAccess.get_open_error()), FileAccess.get_open_error()]
	else:
		file.store_string(JSON.stringify(manifest, "  "))
		file.close()
	var payload: Dictionary = {
		"success": ok_count == captures.size() and manifest_error == "",
		"save_dir": dir_info["display"],
		"frames": frames,
		"count": captures.size(),
		"ok_count": ok_count,
		"failed_count": failures.size(),
		"step": step_mode,
		"format": opt_res["format"],
		"quality": opt_res["quality"],
		"width": first_rec.get("width", 0),
		"height": first_rec.get("height", 0),
		"avg_frame_ms": snappedf(avg_frame_ms, 0.01),
		"avg_fps": snappedf(avg_fps, 0.1),
		"total_ms": total_ms,
		"manifest_path": manifest_display,
		"first_path": first_rec.get("path", ""),
		"last_path": captures[captures.size() - 1].get("path", "") if captures.size() > 0 else "",
		"note": "Image sequence recording: frames are <prefix>_00000.<ext> ... and the manifest lists them. For a real AVI use godot_run_project(movie_path=...).",
	}
	if str(dir_info["target"]) != str(dir_info["display"]):
		payload["resolved_dir"] = dir_info["target"]
	if dir_info.get("dir_created", false):
		payload["directory_created"] = true
	if manifest_error != "":
		payload["manifest_error"] = manifest_error
	if failures.size() > 0:
		payload["failures"] = failures.slice(0, 10)
	if list_files:
		payload["files"] = file_list
	_send_response(payload)


# ══════════════════════════════════════════════════════════════════════════
# 表达式求值 / 事件触发捕获 / 自动化测试序列
# ══════════════════════════════════════════════════════════════════════════

func _trim_trailing_slash(value: String) -> String:
	var out: String = value
	while out.length() > 1 and out.ends_with("/"):
		out = out.substr(0, out.length() - 1)
	return out


## 解析表达式求值的基础对象：显式 base_path（绝对路径），否则 current_scene（回退 /root）。
func _resolve_expression_base(base_path: String) -> Dictionary:
	if base_path != "":
		if not base_path.begins_with("/"):
			return {"ok": false, "error": "base_path must be an absolute node path from /root, got: %s" % base_path}
		var node: Node = get_tree().root.get_node_or_null(base_path)
		if node == null:
			return {"ok": false, "error": "base_path not found: %s" % base_path}
		return {"ok": true, "base": node}
	var scene: Node = get_tree().current_scene
	if scene != null:
		return {"ok": true, "base": scene}
	return {"ok": true, "base": get_tree().root}


## 用 Expression 求值一条 GDScript 表达式（base 上解析属性/方法）。
## 返回 {ok:true, value, json} 或 {ok:false, error, error_line?, value?}。
func _eval_expression(expr: String, base: Object) -> Dictionary:
	var e: Expression = Expression.new()
	var perr: int = e.parse(expr, PackedStringArray())
	if perr != OK:
		return {"ok": false, "error": "expression parse error: %s" % e.get_error_text()}
	var value: Variant = e.execute([], base, false)
	if e.has_execute_failed():
		return {"ok": false, "error": "expression evaluation failed: %s" % e.get_error_text(), "value": _variant_to_json(value)}
	return {"ok": true, "value": value, "json": _variant_to_json(value)}


func _signal_arg_count(node: Object, signal_name: String) -> int:
	for sig in node.get_signal_list():
		if str(sig.get("name", "")) == signal_name:
			var args: Variant = sig.get("args", [])
			if args is Array:
				return (args as Array).size()
			return 0
	return 0


## 捕获所有可能的信号实参：GDScript 不支持可变参数，用默认值吸收 0..9 个信号参数；
## 绑定的 marker 字典被追加在最后，这样任何参数个数的信号都能找回 watcher token。
func _on_event_signal_any(_a: Variant = null, _b: Variant = null, _c: Variant = null, _d: Variant = null, _e: Variant = null, _f: Variant = null, _g: Variant = null, _h: Variant = null, _i: Variant = null, _j: Variant = null) -> void:
	for arg in [_a, _b, _c, _d, _e, _f, _g, _h, _i, _j]:
		if arg is Dictionary and (arg as Dictionary).has("__gdb_watcher_marker__"):
			_on_event_trigger(str((arg as Dictionary)["__gdb_watcher_marker__"]))
			return


## @note Register a watcher that saves screenshots automatically when something happens. Exactly ONE trigger: condition — a GDScript expression evaluated every frame (or every physics frame with physics:true) against current_scene (or base_path), e.g. "destroyed_panels >= 5"; it fires whenever the expression is truthy. OR node_path + signal_name — fires when that signal is emitted. Captures are written to save_dir (required; absolute OS path or user://): <prefix>_t<trigger>_f<offset>.<ext>. post_frames (default [0]) are frame offsets after the trigger at which to capture, e.g. [0, 2, 5]; max_captures (default 1) limits total triggers; cooldown_frames separates repeated condition triggers; timeout_frames / timeout_seconds stop watching after a limit. format/quality/width/height/scale/region work like screenshot (format defaults to jpg). Returns {token} immediately — poll capture_on_event_poll with that token (cancel:true stops it early).
func _cmd_capture_on_event(params: Dictionary) -> void:
	var condition: String = str(params.get("condition", "")).strip_edges()
	var node_path: String = str(params.get("node_path", ""))
	var signal_name: String = str(params.get("signal_name", ""))
	var save_dir_raw: String = str(params.get("save_dir", ""))
	var prefix_raw: String = str(params.get("prefix", "event"))
	var format_raw: String = str(params.get("format", ""))
	var quality_raw: int = int(params.get("quality", 0))
	var width: int = int(params.get("width", 0))
	var height: int = int(params.get("height", 0))
	var scale: float = float(params.get("scale", 0.0))
	var region: Variant = params.get("region", null)
	var post_raw: Variant = params.get("post_frames", null)
	var max_captures: int = int(params.get("max_captures", 1))
	var cooldown_frames: int = int(params.get("cooldown_frames", 0))
	var timeout_frames: int = int(params.get("timeout_frames", 0))
	var timeout_seconds: float = float(params.get("timeout_seconds", 0.0))
	var base_path: String = str(params.get("base_path", ""))
	var physics: bool = bool(params.get("physics", false))
	var has_signal_trigger: bool = node_path != "" or signal_name != ""
	if condition != "" and has_signal_trigger:
		_send_response({"error": "Pass either condition OR node_path+signal_name, not both"})
		return
	if condition == "" and not has_signal_trigger:
		_send_response({
			"error": "A trigger is required: condition OR node_path + signal_name",
			"hint": "Examples: {condition: \"destroyed_panels >= 5\", save_dir: \"C:/tmp/events\"} or {node_path: \"/root/Main/Button\", signal_name: \"pressed\", save_dir: \"C:/tmp/events\"}.",
		})
		return
	if has_signal_trigger and (node_path == "" or signal_name == ""):
		_send_response({"error": "Signal trigger needs both node_path and signal_name"})
		return
	if max_captures < 1 or max_captures > 100:
		_send_response({"error": "max_captures must be between 1 and 100"})
		return
	if cooldown_frames < 0 or timeout_frames < 0 or timeout_seconds < 0.0:
		_send_response({"error": "cooldown_frames, timeout_frames and timeout_seconds must be >= 0"})
		return
	var post_frames: Array = [0]
	if post_raw != null:
		post_frames = []
		if post_raw is Array:
			for v in (post_raw as Array):
				if not (v is int or v is float) or int(v) < 0:
					_send_response({"error": "post_frames must contain non-negative integers"})
					return
				var off: int = int(v)
				if not post_frames.has(off):
					post_frames.append(off)
		elif post_raw is int or post_raw is float:
			var n_off: int = int(post_raw)
			if n_off < 0:
				_send_response({"error": "post_frames must be >= 0"})
				return
			post_frames = [0, n_off] if n_off > 0 else [0]
		else:
			_send_response({"error": "post_frames must be an array of frame offsets (or a single non-negative integer)"})
			return
		if post_frames.is_empty():
			post_frames = [0]
		post_frames.sort()
	if post_frames.size() > 50:
		_send_response({"error": "post_frames has too many offsets (max 50)"})
		return
	var dir_info: Dictionary = _prepare_output_dir(save_dir_raw, "save_dir")
	if not dir_info.get("ok", false):
		_send_response(dir_info.get("payload", {"error": "invalid save_dir"}))
		return
	var opt_res: Dictionary = _normalize_capture_options(format_raw, quality_raw, width, height, scale, region, "jpg", 85)
	if not opt_res.get("ok", false):
		_send_response({"error": opt_res.get("error", "invalid capture options")})
		return
	if condition != "":
		if base_path != "":
			var base_res: Dictionary = _resolve_expression_base(base_path)
			if not base_res.get("ok", false):
				_send_response({"error": base_res.get("error", "invalid base_path")})
				return
		var probe_expr: Expression = Expression.new()
		var perr: int = probe_expr.parse(condition, PackedStringArray())
		if perr != OK:
			_send_response({
				"error": "condition parse error: %s" % probe_expr.get_error_text(),
				"condition": condition,
			})
			return
	var signal_node: Node = null
	if has_signal_trigger:
		if not node_path.begins_with("/"):
			_send_response({"error": "node_path must be an absolute path from /root, got: %s" % node_path})
			return
		signal_node = get_tree().root.get_node_or_null(node_path)
		if signal_node == null:
			_send_response({"error": "Node not found: %s" % node_path})
			return
		if not signal_node.has_signal(signal_name):
			var avail: Array = []
			for sig in signal_node.get_signal_list():
				avail.append(str(sig.get("name", "")))
			avail.sort()
			_send_response({"error": "Signal not found: %s on %s" % [signal_name, node_path], "available_signals": avail.slice(0, 80)})
			return
		var sig_argc: int = _signal_arg_count(signal_node, signal_name)
		if sig_argc > 9:
			_send_response({"error": "Signal %s has %d arguments; capture_on_event supports up to 9" % [signal_name, sig_argc]})
			return
	_event_seq += 1
	var token: String = "ev" + str(_event_seq)
	var w: Dictionary = {
		"token": token,
		"kind": "condition" if condition != "" else "signal",
		"condition": condition,
		"base_path": base_path,
		"physics": physics,
		"node_path": node_path,
		"signal_name": signal_name,
		"dir_display": _trim_trailing_slash(str(dir_info["display"])),
		"dir_target": _trim_trailing_slash(str(dir_info["target"])),
		"prefix": _safe_file_prefix(prefix_raw, "event"),
		"spec": opt_res,
		"grab": opt_res["grab"],
		"post_frames": post_frames,
		"max_captures": max_captures,
		"cooldown_frames": cooldown_frames,
		"timeout_frames": timeout_frames,
		"timeout_ms": timeout_seconds * 1000.0,
		"start_frame": _frame_counter,
		"start_ms": Time.get_ticks_msec(),
		"trigger_count": 0,
		"cooldown_until": 0,
		"dues": [],
		"captures": [],
		"tasks": [],
		"capture_seq": 0,
		"done": false,
		"done_reason": "",
		"done_at_ms": 0,
		"last_error": "",
		"error_count": 0,
		"signal_conn": {},
	}
	if signal_node != null:
		var marker: Dictionary = {"__gdb_watcher_marker__": token}
		var cb: Callable = Callable(self, "_on_event_signal_any").bind(marker)
		var conn_err: int = signal_node.connect(signal_name, cb)
		if conn_err != OK:
			_send_response({"error": "Failed to connect %s.%s (error %d)" % [node_path, signal_name, conn_err]})
			return
		w["signal_conn"] = {"node": signal_node, "signal_name": signal_name, "callable": cb}
	_event_watchers[token] = w
	var payload: Dictionary = {
		"success": true,
		"token": token,
		"active": true,
		"trigger": "condition" if condition != "" else "signal",
		"save_dir": dir_info["display"],
		"post_frames": post_frames,
		"max_captures": max_captures,
		"note": "Watcher registered. Poll capture_on_event_poll({token}) for captures/status; pass cancel:true to stop it early.",
	}
	if str(dir_info["target"]) != str(dir_info["display"]):
		payload["resolved_dir"] = dir_info["target"]
	if dir_info.get("dir_created", false):
		payload["directory_created"] = true
	_send_response(payload)


## @note Poll or stop a capture_on_event watcher. token is required. Returns {active, done, reason, trigger_count, captures:[...], pending_writes, elapsed_ms}; cancel:true stops the watcher early; remove:true deletes it once done. Capture entries carry {path, resolved_path?, width, height, format, bytes?, error?, trigger, frame_offset, capture_index}.
func _cmd_capture_on_event_poll(params: Dictionary) -> void:
	var token: String = str(params.get("token", ""))
	var cancel: bool = bool(params.get("cancel", false))
	var remove: bool = bool(params.get("remove", false))
	if token == "":
		_send_response({"error": "token is required"})
		return
	if not _event_watchers.has(token):
		_send_response({"success": true, "token": token, "active": false, "done": true, "expired": true, "capture_count": 0, "captures": [], "note": "unknown or already-removed token"})
		return
	var w: Dictionary = _event_watchers[token]
	if cancel and not w.get("done", false):
		_watcher_finish(w, token, "cancelled")
	_reap_capture_tasks(w["tasks"])
	var caps: Array = []
	for rec in w["captures"]:
		caps.append(_public_capture(rec))
	var pending: int = 0
	for rec2 in w["tasks"]:
		if not rec2.get("finished", false):
			pending += 1
	var done: bool = w.get("done", false)
	var payload: Dictionary = {
		"success": true,
		"token": token,
		"active": not done,
		"done": done,
		"reason": str(w.get("done_reason", "")) if done else "",
		"trigger_count": int(w.get("trigger_count", 0)),
		"capture_count": caps.size(),
		"captures": caps,
		"pending_writes": pending,
		"elapsed_ms": Time.get_ticks_msec() - int(w.get("start_ms", 0)),
		"max_captures": int(w.get("max_captures", 1)),
	}
	if str(w.get("last_error", "")) != "":
		payload["last_error"] = w["last_error"]
		payload["error_count"] = int(w.get("error_count", 0))
	if remove and done and pending == 0:
		_event_watchers.erase(token)
	_send_response(payload)


func _public_capture(rec: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for key in ["ok", "path", "resolved_path", "width", "height", "format", "bytes", "error", "error_code", "error_name", "frame", "index", "frame_index", "step", "stepped", "trigger", "frame_offset", "capture_index", "region", "resized_from"]:
		if rec.has(key):
			out[key] = rec[key]
	if not out.has("ok"):
		out["ok"] = true
	return out


func _on_event_trigger(token: String) -> void:
	if not _event_watchers.has(token):
		return
	var w: Dictionary = _event_watchers[token]
	if w.get("done", false):
		return
	if _frame_counter < int(w.get("cooldown_until", 0)):
		return
	if int(w.get("trigger_count", 0)) >= int(w.get("max_captures", 1)):
		return
	w["trigger_count"] = int(w.get("trigger_count", 0)) + 1
	var trig: int = int(w["trigger_count"])
	w["cooldown_until"] = _frame_counter + int(w.get("cooldown_frames", 0))
	var offsets: Array = w["post_frames"]
	for off in offsets:
		(w["dues"] as Array).append({
			"trigger": trig,
			"offset": int(off),
			"target_frame": _frame_counter + int(off),
			"started": false,
			"completed": false,
			"cancelled": false,
		})
	_watcher_start_due_captures(w, token)
	_watcher_check_done(w, token)


func _watcher_start_due_captures(w: Dictionary, token: String) -> void:
	var dues: Array = w["dues"]
	for due in dues:
		if due.get("started", false) or due.get("cancelled", false):
			continue
		if _frame_counter < int(due.get("target_frame", 0)):
			continue
		due["started"] = true
		_event_capture_worker(token, due)


func _event_capture_worker(token: String, due: Dictionary) -> void:
	await _await_rendered_frame()
	if not _event_watchers.has(token):
		due["completed"] = true
		return
	var w: Dictionary = _event_watchers[token]
	if w.get("done", false) and str(w.get("done_reason", "")) == "cancelled":
		due["completed"] = true
		return
	var suffix: String = "_t%02d_f%05d" % [int(due.get("trigger", 1)), int(due.get("offset", 0))]
	var base_disp: String = str(w["dir_display"]) + "/" + str(w["prefix"]) + suffix
	var base_targ: String = str(w["dir_target"]) + "/" + str(w["prefix"]) + suffix
	var rec: Dictionary = _capture_and_queue(w["grab"], w["spec"], base_disp, base_targ, w["tasks"], {
		"trigger": int(due.get("trigger", 1)),
		"frame_offset": int(due.get("offset", 0)),
		"capture_index": int(w.get("capture_seq", 0)),
	})
	w["capture_seq"] = int(w.get("capture_seq", 0)) + 1
	w["captures"].append(rec)
	due["capture"] = rec
	due["completed"] = true
	_reap_capture_tasks(w["tasks"])
	_watcher_check_done(w, token)


func _watcher_eval_condition(w: Dictionary) -> Dictionary:
	var base_res: Dictionary = _resolve_expression_base(str(w.get("base_path", "")))
	if not base_res.get("ok", false):
		return base_res
	return _eval_expression(str(w.get("condition", "")), base_res["base"])


func _watcher_check_done(w: Dictionary, token: String) -> void:
	if w.get("done", false):
		return
	var all_completed: bool = true
	for due in w["dues"]:
		if due.get("cancelled", false):
			continue
		if not due.get("completed", false):
			all_completed = false
			break
	if int(w.get("trigger_count", 0)) >= int(w.get("max_captures", 1)) and all_completed:
		if _reap_capture_tasks(w["tasks"]) == 0:
			_watcher_finish(w, token, "max_captures")


func _watcher_finish(w: Dictionary, token: String, reason: String) -> void:
	if w.get("done", false):
		return
	w["done"] = true
	w["done_reason"] = reason
	w["done_at_ms"] = Time.get_ticks_msec()
	var conn: Dictionary = w.get("signal_conn", {})
	if not conn.is_empty():
		var node_obj: Object = conn.get("node", null)
		if node_obj != null and is_instance_valid(node_obj):
			var cb: Callable = conn["callable"]
			if node_obj.is_connected(str(conn["signal_name"]), cb):
				node_obj.disconnect(str(conn["signal_name"]), cb)
		w["signal_conn"] = {}
	for due in w["dues"]:
		if not due.get("started", false) and not due.get("completed", false):
			due["cancelled"] = true
			due["completed"] = true


func _event_watchers_on_process() -> void:
	_event_watchers_tick(false)


func _event_watchers_on_physics() -> void:
	_event_watchers_tick(true)


func _event_watchers_tick(is_physics: bool) -> void:
	if _event_watchers.is_empty():
		return
	for token in _event_watchers.keys():
		if not _event_watchers.has(token):
			continue
		var w: Dictionary = _event_watchers[token]
		_watcher_tick(w, str(token), is_physics)
	_prune_event_watchers()


func _watcher_tick(w: Dictionary, token: String, is_physics: bool) -> void:
	_reap_capture_tasks(w["tasks"])
	if w.get("done", false):
		return
	var now_ms: int = Time.get_ticks_msec()
	var watch_physics: bool = bool(w.get("physics", false))
	if watch_physics == is_physics:
		var timed_out: bool = false
		var tf: int = int(w.get("timeout_frames", 0))
		if tf > 0 and (_frame_counter - int(w.get("start_frame", _frame_counter))) >= tf:
			timed_out = true
		var tm: float = float(w.get("timeout_ms", 0.0))
		if tm > 0.0 and float(now_ms - int(w.get("start_ms", now_ms))) >= tm:
			timed_out = true
		if timed_out:
			_watcher_finish(w, token, "timeout")
			return
		if str(w.get("condition", "")) != "":
			if _frame_counter >= int(w.get("cooldown_until", 0)) and int(w.get("trigger_count", 0)) < int(w.get("max_captures", 1)):
				var ev: Dictionary = _watcher_eval_condition(w)
				if ev.get("ok", false):
					if bool(ev.get("value", false)):
						_on_event_trigger(token)
				else:
					var msg: String = str(ev.get("error", "expression error"))
					if str(w.get("last_error", "")) != msg:
						w["last_error"] = msg
						w["error_count"] = int(w.get("error_count", 0)) + 1
	_watcher_start_due_captures(w, token)
	_reap_capture_tasks(w["tasks"])
	_watcher_check_done(w, token)


func _prune_event_watchers() -> void:
	var now_ms: int = Time.get_ticks_msec()
	for token in _event_watchers.keys():
		var w: Dictionary = _event_watchers[token]
		if w.get("done", false) and int(w.get("done_at_ms", 0)) > 0 and now_ms - int(w.get("done_at_ms", 0)) > 300000:
			if _reap_capture_tasks(w["tasks"]) == 0:
				_event_watchers.erase(token)


# --- Automation test sequence ---
func _sequence_step_kind(step: Dictionary) -> Dictionary:
	var kinds: Array = ["key", "key_hold", "key_release", "action", "wait_frames", "wait_physics_frames", "wait_ms", "wait_seconds", "wait_until", "eval", "assert", "click", "capture", "capture_frames", "check_errors", "command"]
	var found: Array = []
	for k in kinds:
		if step.has(k):
			found.append(k)
	if found.is_empty():
		return {"ok": false, "error": "empty or unknown step; accepted step keys: %s" % ", ".join(PackedStringArray(kinds))}
	if found.size() > 1:
		return {"ok": false, "error": "step mixes several step kinds: %s (use one kind per step)" % ", ".join(PackedStringArray(found))}
	var kind: String = str(found[0])
	var allowed: Array = [kind]
	if kind == "key":
		allowed = ["key", "route"]
	elif kind == "wait_until":
		allowed = ["wait_until", "timeout_frames", "base_path"]
	elif kind == "eval":
		allowed = ["eval", "store"]
	elif kind == "assert":
		allowed = ["assert", "base_path", "message"]
	elif kind == "capture_frames":
		allowed = ["capture_frames", "physics"]
	elif kind == "action":
		allowed = ["action", "pressed"]
	elif kind == "command":
		allowed = ["command", "params"]
	for raw_key in step.keys():
		var key: String = str(raw_key)
		if not allowed.has(key):
			return {"ok": false, "error": "step has unknown key(s): %s; accepted keys for kind '%s': %s" % [key, kind, ", ".join(PackedStringArray(allowed))]}
	return {"ok": true, "kind": kind, "allowed": allowed}


func _validate_sequence_step(step: Dictionary, kind: String) -> String:
	match kind:
		"key", "key_hold", "key_release":
			if not (step[kind] is String) or str(step[kind]).strip_edges() == "":
				return "%s must be a non-empty key name, e.g. \"Space\" or \"T\"" % kind
			if step.has("route"):
				var route: String = str(step["route"]).to_lower()
				if route != "input" and route != "viewport":
					return "route must be \"input\" or \"viewport\""
		"action":
			if not (step["action"] is String) or str(step["action"]).strip_edges() == "":
				return "action must be a non-empty input action name"
			if step.has("pressed") and not (step["pressed"] is bool):
				return "pressed must be true or false"
		"wait_frames", "wait_physics_frames":
			if not (step[kind] is int or step[kind] is float):
				return "%s must be a non-negative integer" % kind
			if float(step[kind]) < 0.0:
				return "%s must be >= 0" % kind
		"wait_ms", "wait_seconds":
			if not (step[kind] is int or step[kind] is float):
				return "%s must be a non-negative number" % kind
			if float(step[kind]) < 0.0:
				return "%s must be >= 0" % kind
		"wait_until":
			if not (step["wait_until"] is String) or str(step["wait_until"]).strip_edges() == "":
				return "wait_until must be a non-empty GDScript expression string"
			if step.has("timeout_frames"):
				if not (step["timeout_frames"] is int or step["timeout_frames"] is float) or int(step["timeout_frames"]) < 0:
					return "timeout_frames must be a non-negative integer"
			if step.has("base_path") and not (step["base_path"] is String):
				return "base_path must be a node path string"
		"eval":
			if not (step["eval"] is String) or str(step["eval"]).strip_edges() == "":
				return "eval must be a non-empty GDScript snippet string"
			if step.has("store") and (not (step["store"] is String) or str(step["store"]).strip_edges() == ""):
				return "store must be a non-empty variable name string"
		"assert":
			if not (step["assert"] is String) or str(step["assert"]).strip_edges() == "":
				return "assert must be a non-empty GDScript expression string"
			if step.has("base_path") and not (step["base_path"] is String):
				return "base_path must be a node path string"
			if step.has("message") and not (step["message"] is String):
				return "message must be a string"
		"click":
			var c: Variant = step["click"]
			if c is String:
				if str(c).strip_edges() == "":
					return "click node path must not be empty"
			elif c is Dictionary:
				if (c as Dictionary).is_empty():
					return "click object must contain at least one click parameter (node_path, x/y, world_position)"
			else:
				return "click must be a node path string or an object of click parameters"
		"capture":
			if not (step["capture"] is bool) or step["capture"] != true:
				return "capture must be true"
		"capture_frames":
			var arr: Variant = step["capture_frames"]
			if not (arr is Array) or (arr as Array).is_empty():
				return "capture_frames must be a non-empty array of frame offsets"
			if (arr as Array).size() > 500:
				return "capture_frames has too many offsets (max 500)"
			for v in (arr as Array):
				if not (v is int or v is float) or int(v) < 0:
					return "capture_frames offsets must be non-negative integers"
			if step.has("physics") and not (step["physics"] is bool):
				return "physics must be true or false"
		"check_errors":
			if not (step["check_errors"] is bool):
				return "check_errors must be true or false"
		"command":
			if not (step["command"] is String) or str(step["command"]).strip_edges() == "":
				return "command must be a non-empty command name"
			var cmd_name: String = str(step["command"]).strip_edges()
			if cmd_name == "batch" or cmd_name == "run_sequence":
				return "%s cannot be nested inside run_sequence" % cmd_name
			if step.has("params") and not (step["params"] is Dictionary):
				return "params must be an object of that command's parameters"
	return ""


## 在 batch 的收集机制上执行一条子命令并拿到回执（供 run_sequence 复用所有已有命令）。
func _invoke_sequence_command(command: String, params: Dictionary) -> Dictionary:
	var saved_command: String = _current_command
	var saved_unknown: Array = _unknown_keys
	var saved_results: Array = _batch_results
	var saved_depth: int = _batch_depth
	_batch_results = []
	_batch_depth = saved_depth + 1
	_current_command = command
	_collect_unknown_keys(command, params)
	await _dispatch_command(command, params)
	_batch_depth = saved_depth
	var collected: Array = _batch_results
	_batch_results = saved_results
	_current_command = saved_command
	_unknown_keys = saved_unknown
	if collected.is_empty():
		return {"error": "command produced no response"}
	return collected[0]


## @note Run a scripted automation sequence inside the game in ONE call. steps is an ordered array of step objects (one kind per step):
##   {"key": "Space"} / {"key_hold": "D"} / {"key_release": "D"} — inject a key (key is a one-frame tap); optional route:"input"|"viewport" on key only
##   {"action": "jump", "pressed": true|false} — press/release an InputMap action
##   {"wait_frames": 30} / {"wait_physics_frames": 10} / {"wait_ms": 500} / {"wait_seconds": 0.5}
##   {"wait_until": "<GDScript expr>", "timeout_frames": 120} — poll expression until truthy; times out as a failed step
##   {"eval": "return ...", "store": "name"} — run GDScript (same wrapper rules as eval); stores result in vars[name]
##   {"assert": "destroyed_panels >= 5", "base_path": "/root/Game", "message": "..."} — evaluate a GDScript expression (base = current_scene unless base_path) and record pass/fail with value
##   {"click": "/root/Main/Button"} or {"click": {"x": 100, "y": 200}} — same parameters as click
##   {"capture": true} / {"capture_frames": [10, 30, 60]} — save images into save_dir as <prefix>_s<step>_f<offset>.<ext>; capture_frames offsets are relative to that step; when the tree is paused they advance exact frames while staying paused
##   {"check_errors": true} — the plugin verifies no script/engine errors were captured during the whole sequence
## Expressions run with current_scene as base, so scene script properties/methods (e.g. destroyed_panels) resolve directly; use get_node("/root/Game").x for autoloads or pass base_path. Assertion failures and step errors make success:false but do not stop the sequence unless stop_on_fail:true. Returns {success, steps, assertions, captures, vars, errors, perf_start, perf_end, elapsed_ms}.
func _cmd_run_sequence(params: Dictionary) -> void:
	var steps_raw: Variant = params.get("steps", null)
	var save_dir_raw: String = str(params.get("save_dir", ""))
	var prefix_raw: String = str(params.get("prefix", "seq"))
	var format_raw: String = str(params.get("format", ""))
	var quality_raw: int = int(params.get("quality", 0))
	var width: int = int(params.get("width", 0))
	var height: int = int(params.get("height", 0))
	var scale: float = float(params.get("scale", 0.0))
	var region: Variant = params.get("region", null)
	var stop_on_fail: bool = bool(params.get("stop_on_fail", false))
	if not (steps_raw is Array):
		_send_response({"error": "steps is required: an array of step objects"})
		return
	var steps: Array = steps_raw
	if steps.is_empty():
		_send_response({"error": "steps is empty: pass at least one step object"})
		return
	if steps.size() > 1000:
		_send_response({"error": "steps is too large (max 1000)"})
		return
	var kinds: Array = []
	var needs_dir: bool = false
	for i in steps.size():
		if not (steps[i] is Dictionary):
			_send_response({"error": "steps[%d] must be an object" % i, "step_index": i})
			return
		var st: Dictionary = steps[i]
		var kind_res: Dictionary = _sequence_step_kind(st)
		if not kind_res.get("ok", false):
			_send_response({"error": "steps[%d]: %s" % [i, kind_res.get("error", "invalid step")], "step_index": i})
			return
		var kind: String = str(kind_res["kind"])
		var verr: String = _validate_sequence_step(st, kind)
		if verr != "":
			_send_response({"error": "steps[%d] (%s): %s" % [i, kind, verr], "step_index": i})
			return
		kinds.append(kind)
		if kind == "capture" or kind == "capture_frames":
			needs_dir = true
	var dir_info: Dictionary = {}
	if needs_dir:
		dir_info = _prepare_output_dir(save_dir_raw, "save_dir")
		if not dir_info.get("ok", false):
			_send_response(dir_info.get("payload", {"error": "invalid save_dir"}))
			return
	var opt_res: Dictionary = _normalize_capture_options(format_raw, quality_raw, width, height, scale, region, "jpg", 85)
	if not opt_res.get("ok", false):
		_send_response({"error": opt_res.get("error", "invalid capture options")})
		return
	var tree: SceneTree = get_tree()
	var prefix: String = _safe_file_prefix(prefix_raw, "seq")
	var t0_ms: int = Time.get_ticks_msec()
	var frame_start: int = Engine.get_process_frames()
	var perf_start: Dictionary = _quick_perf_snapshot()
	var captures: Array = []
	var capture_tasks: Array = []
	var assertions: Array = []
	var steps_out: Array = []
	var vars: Dictionary = {}
	var sequence_errors: Array = []
	var success: bool = true
	for i in steps.size():
		var step: Dictionary = steps[i]
		var kind2: String = str(kinds[i])
		var entry: Dictionary = {"index": i, "kind": kind2}
		match kind2:
			"key", "key_hold", "key_release":
				var cmd: String = "key_press" if kind2 == "key" else kind2
				var kp: Dictionary = {"key": str(step[kind2])}
				if step.has("route") and kind2 == "key":
					kp["route"] = str(step["route"])
				var r_key: Dictionary = await _invoke_sequence_command(cmd, kp)
				entry["ok"] = not r_key.has("error")
				if r_key.has("error"):
					entry["error"] = r_key["error"]
					success = false
					sequence_errors.append({"index": i, "kind": kind2, "error": r_key["error"]})
			"action":
				var r_act: Dictionary = await _invoke_sequence_command("key_press", {"action": str(step["action"]), "pressed": bool(step.get("pressed", true))})
				entry["ok"] = not r_act.has("error")
				if r_act.has("error"):
					entry["error"] = r_act["error"]
					success = false
					sequence_errors.append({"index": i, "kind": kind2, "error": r_act["error"]})
			"wait_frames":
				var n_frames: int = int(step["wait_frames"])
				entry["frames"] = n_frames
				for f in n_frames:
					await tree.process_frame
				entry["ok"] = true
			"wait_physics_frames":
				var n_pframes: int = int(step["wait_physics_frames"])
				entry["frames"] = n_pframes
				for f2 in n_pframes:
					await tree.physics_frame
				entry["ok"] = true
			"wait_ms":
				var ms_val: float = float(step["wait_ms"])
				await _wait_ms(ms_val)
				entry["ms"] = ms_val
				entry["ok"] = true
			"wait_seconds":
				var sec_val: float = float(step["wait_seconds"])
				await _wait_ms(sec_val * 1000.0)
				entry["ms"] = sec_val * 1000.0
				entry["ok"] = true
			"wait_until":
				var wu_expr: String = str(step["wait_until"])
				var wu_timeout: int = int(step.get("timeout_frames", 120))
				var wu_base_path: String = str(step.get("base_path", ""))
				var wu_waited: int = 0
				var wu_passed: bool = false
				var wu_value: Variant = null
				var wu_error: String = ""
				while true:
					var wu_base_res: Dictionary = _resolve_expression_base(wu_base_path)
					if not wu_base_res.get("ok", false):
						wu_error = str(wu_base_res.get("error", "invalid base_path"))
						break
					var wu_ev: Dictionary = _eval_expression(wu_expr, wu_base_res["base"])
					if not wu_ev.get("ok", false):
						wu_error = str(wu_ev.get("error", "expression error"))
						break
					wu_value = wu_ev.get("json", null)
					if bool(wu_ev.get("value", false)):
						wu_passed = true
						break
					if wu_waited >= wu_timeout:
						break
					await tree.process_frame
					wu_waited += 1
				entry["passed"] = wu_passed
				entry["frames_waited"] = wu_waited
				entry["value"] = wu_value
				if wu_error != "":
					entry["error"] = wu_error
				entry["ok"] = wu_passed and wu_error == ""
				if not wu_passed:
					success = false
					sequence_errors.append({"index": i, "kind": kind2, "error": wu_error if wu_error != "" else "condition not met within %d frames" % wu_timeout})
			"eval":
				var r_eval: Dictionary = await _invoke_sequence_command("eval", {"code": str(step["eval"])})
				entry["ok"] = not r_eval.has("error")
				entry["result"] = r_eval.get("result", null)
				if r_eval.has("error"):
					entry["error"] = r_eval["error"]
					if r_eval.has("hint"):
						entry["hint"] = r_eval["hint"]
					success = false
					sequence_errors.append({"index": i, "kind": kind2, "error": r_eval["error"]})
				elif step.has("store"):
					vars[str(step["store"])] = r_eval.get("result", null)
			"assert":
				var a_expr: String = str(step["assert"])
				var a_base_path: String = str(step.get("base_path", ""))
				var a_base_res: Dictionary = _resolve_expression_base(a_base_path)
				var a_passed: bool = false
				var a_entry: Dictionary = {"index": i, "expression": a_expr, "passed": false, "value": null}
				if not a_base_res.get("ok", false):
					a_entry["error"] = str(a_base_res.get("error", "invalid base_path"))
				else:
					var a_ev: Dictionary = _eval_expression(a_expr, a_base_res["base"])
					a_entry["value"] = a_ev.get("json", null)
					if not a_ev.get("ok", false):
						a_entry["error"] = str(a_ev.get("error", "expression error"))
					elif bool(a_ev.get("value", false)):
						a_passed = true
				a_entry["passed"] = a_passed
				if step.has("message"):
					a_entry["message"] = str(step["message"])
				if not a_passed:
					a_entry["ok"] = false
					success = false
					sequence_errors.append({"index": i, "kind": kind2, "error": str(a_entry.get("error", "assertion failed: " + a_expr))})
				assertions.append(a_entry)
				entry["ok"] = a_passed
				entry["passed"] = a_passed
				entry["value"] = a_entry["value"]
				if a_entry.has("error"):
					entry["error"] = a_entry["error"]
			"click":
				var c_raw: Variant = step["click"]
				var cp: Dictionary = {}
				if c_raw is String:
					cp["node_path"] = str(c_raw)
				elif c_raw is Dictionary:
					cp = (c_raw as Dictionary).duplicate()
				var r_click: Dictionary = await _invoke_sequence_command("click", cp)
				entry["ok"] = not r_click.has("error")
				if r_click.has("error"):
					entry["error"] = r_click["error"]
					success = false
					sequence_errors.append({"index": i, "kind": kind2, "error": r_click["error"]})
				if r_click.has("clicked"):
					entry["clicked"] = r_click["clicked"]
				if r_click.has("resolved_from"):
					entry["resolved_from"] = r_click["resolved_from"]
			"capture", "capture_frames":
				var targets: Array = [0]
				var cap_physics: bool = false
				if kind2 == "capture_frames":
					targets = []
					var raw_targets: Array = step["capture_frames"]
					for tv in raw_targets:
						var toff: int = int(tv)
						if not targets.has(toff):
							targets.append(toff)
					targets.sort()
					cap_physics = bool(step.get("physics", false))
				var start_cap_idx: int = captures.size()
				var step_prefix: String = prefix + "_s%02d" % i
				await _run_capture_targets(targets, dir_info, opt_res, step_prefix, tree.paused, cap_physics, captures, capture_tasks)
				entry["captures"] = captures.slice(start_cap_idx)
				entry["ok"] = true
			"command":
				var sub_cmd: String = str(step["command"]).strip_edges()
				var sub_params: Dictionary = {}
				if step.has("params") and step["params"] is Dictionary:
					sub_params = (step["params"] as Dictionary).duplicate(true)
				var r_sub: Dictionary = await _invoke_sequence_command(sub_cmd, sub_params)
				entry["command"] = sub_cmd
				entry["ok"] = not r_sub.has("error")
				entry["result"] = r_sub
				if r_sub.has("error"):
					entry["error"] = r_sub["error"]
					success = false
					sequence_errors.append({"index": i, "kind": "command", "command": sub_cmd, "error": r_sub["error"]})
			"check_errors":
				entry["ok"] = true
				entry["deferred"] = "checked by the plugin after the sequence (passes only when no script/engine errors were captured)"
		steps_out.append(entry)
		if not bool(entry.get("ok", true)) and stop_on_fail:
			break
	await _finish_all_captures(capture_tasks)
	for step_entry in steps_out:
		if step_entry.has("captures"):
			var all_caps_ok: bool = true
			for rec_cap in step_entry["captures"]:
				if not rec_cap.get("ok", true):
					all_caps_ok = false
			if not all_caps_ok:
				step_entry["ok"] = false
				success = false
				sequence_errors.append({"index": step_entry.get("index", -1), "kind": step_entry.get("kind", "capture"), "error": "one or more captures failed"})
	var ok_caps: int = 0
	for rec in captures:
		if rec.get("ok", true):
			ok_caps += 1
	var perf_end: Dictionary = _quick_perf_snapshot()
	var payload: Dictionary = {
		"success": success,
		"steps_total": steps.size(),
		"steps_executed": steps_out.size(),
		"stopped_early": steps_out.size() < steps.size(),
		"steps": steps_out,
		"assertions": assertions,
		"captures": captures,
		"capture_count": captures.size(),
		"capture_ok_count": ok_caps,
		"vars": vars,
		"errors": sequence_errors,
		"started_frame": frame_start,
		"elapsed_ms": Time.get_ticks_msec() - t0_ms,
		"perf_start": perf_start,
		"perf_end": perf_end,
		"paused": tree.paused,
		"format": opt_res["format"],
		"quality": opt_res["quality"],
	}
	if needs_dir:
		payload["save_dir"] = dir_info["display"]
		if str(dir_info["target"]) != str(dir_info["display"]):
			payload["resolved_dir"] = dir_info["target"]
		if dir_info.get("dir_created", false):
			payload["directory_created"] = true
	if captures.size() > 0:
		payload["note"] = "Captures are image files; path entries keep the save_dir prefix you passed (user:// paths also carry resolved_path)."
	_send_response(payload)


# ══════════════════════════════════════════════════════════════════════════
# 性能采样报告（profile） / UI 语义区域注册表（ui_regions）
# ══════════════════════════════════════════════════════════════════════════

## 记录一条采样事件（手动 mark 始终记录；命令/信号/clip 仅在 events:true 时记录）。
func _profile_record_event(kind: String, label: String) -> void:
	if not _profile_active:
		return
	if kind != "mark" and not _profile_track_events:
		return
	if _profile_events.size() >= 128:
		_profile_events_dropped += 1
		return
	_profile_events.append({"at_us": Time.get_ticks_usec(), "frame": Engine.get_process_frames(), "kind": kind, "label": label.left(96)})


func _profile_on_process() -> void:
	if not _profile_active:
		return
	_profile_frame_seq += 1
	var now_usec: int = Time.get_ticks_usec()
	if _profile_last_usec == 0:
		_profile_last_usec = now_usec
		return
	if _profile_interval > 1 and (_profile_frame_seq % _profile_interval) != 0:
		return
	var dt_ms: float = float(now_usec - _profile_last_usec) / 1000.0
	_profile_last_usec = now_usec
	if dt_ms <= 0.0:
		return
	var elapsed_ms: float = float(now_usec - _profile_start_usec) / 1000.0
	_profile_samples.append({
		"t": snappedf(elapsed_ms, 0.01),
		"dt": snappedf(dt_ms, 0.001),
		"cpu": snappedf(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, 0.001),
		"phys": snappedf(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, 0.001),
		"fps": snappedf(1000.0 / dt_ms, 0.01),
		"mem": int(Performance.get_monitor(Performance.MEMORY_STATIC)),
		"obj": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"orphans": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		"dc": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"prim": int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		"vmem": int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)),
		"tmem": int(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)),
	})
	if _profile_samples.size() >= _profile_max_samples:
		_profile_active = false


func _profile_summary(samples: Array, top_n: int, threshold_ms: float = 33.333) -> Dictionary:
	var n: int = samples.size()
	if n == 0:
		return {"summary": {"frames": 0, "threshold_ms": snappedf(threshold_ms, 0.001), "slow_frames": 0, "note": "no samples were collected (profile may have been stopped immediately)"}, "slowest_frames": []}
	var dts: Array = []
	var sum_dt: float = 0.0
	var sum_cpu: float = 0.0
	var max_cpu: float = 0.0
	var sum_phys: float = 0.0
	var max_phys: float = 0.0
	var sum_dc: float = 0.0
	var max_dc: int = 0
	var sum_prim: float = 0.0
	var max_prim: int = 0
	var slow_frames: int = 0
	var first: Dictionary = samples[0]
	var last: Dictionary = samples[n - 1]
	var mem_start: int = int(first["mem"])
	var mem_end: int = int(last["mem"])
	var mem_peak: int = mem_start
	var obj_start: int = int(first["obj"])
	var obj_end: int = int(last["obj"])
	var nodes_start: int = int(first["nodes"])
	var nodes_end: int = int(last["nodes"])
	var orphans_start: int = int(first["orphans"])
	var orphans_end: int = int(last["orphans"])
	var video_start: int = int(first["vmem"])
	var video_end: int = int(last["vmem"])
	for i in n:
		var s: Dictionary = samples[i]
		var dt: float = float(s["dt"])
		dts.append(dt)
		sum_dt += dt
		if dt > threshold_ms:
			slow_frames += 1
		var cpu: float = float(s["cpu"])
		sum_cpu += cpu
		if cpu > max_cpu:
			max_cpu = cpu
		var phys: float = float(s["phys"])
		sum_phys += phys
		if phys > max_phys:
			max_phys = phys
		var dc: int = int(s["dc"])
		sum_dc += float(dc)
		if dc > max_dc:
			max_dc = dc
		var prim: int = int(s["prim"])
		sum_prim += float(prim)
		if prim > max_prim:
			max_prim = prim
		var mem: int = int(s["mem"])
		if mem > mem_peak:
			mem_peak = mem
	dts.sort()
	var avg_dt: float = sum_dt / float(n)
	var count_1pct: int = max(1, int(ceil(float(n) * 0.01)))
	var count_01pct: int = max(1, int(ceil(float(n) * 0.001)))
	var sum_worst1: float = 0.0
	for j in range(n - count_1pct, n):
		sum_worst1 += float(dts[j])
	var sum_worst01: float = 0.0
	for j2 in range(n - count_01pct, n):
		sum_worst01 += float(dts[j2])
	var p50: float = float(dts[clampi(int(ceil(0.50 * float(n))) - 1, 0, n - 1)])
	var p95: float = float(dts[clampi(int(ceil(0.95 * float(n))) - 1, 0, n - 1)])
	var p99: float = float(dts[clampi(int(ceil(0.99 * float(n))) - 1, 0, n - 1)])
	var order: Array = []
	for idx in n:
		order.append(idx)
	order.sort_custom(func(a: int, b: int) -> bool:
		return float(samples[a]["dt"]) > float(samples[b]["dt"])
	)
	var slowest: Array = []
	var take: int = clampi(top_n, 0, n)
	for k in take:
		var oi: int = int(order[k])
		var os: Dictionary = samples[oi]
		slowest.append({"sample_index": oi, "t_ms": os["t"], "frame_ms": os["dt"], "fps": os["fps"]})
	var summary: Dictionary = {
		"frames": n,
		"duration_ms": snappedf(sum_dt, 0.01),
		"avg_fps": snappedf(1000.0 / maxf(avg_dt, 0.001), 0.1),
		"min_fps": snappedf(1000.0 / maxf(float(dts[n - 1]), 0.001), 0.1),
		"max_fps": snappedf(1000.0 / maxf(float(dts[0]), 0.001), 0.1),
		"fps_1pct_low": snappedf(1000.0 / maxf(sum_worst1 / float(count_1pct), 0.001), 0.1),
		"fps_0p1pct_low": snappedf(1000.0 / maxf(sum_worst01 / float(count_01pct), 0.001), 0.1),
		"threshold_ms": snappedf(threshold_ms, 0.001),
		"slow_frames": slow_frames,
		"low_fps_basis": {"samples": n, "worst_1pct_frames": count_1pct, "worst_0p1pct_frames": count_01pct, "note": "1%/0.1% lows average the slowest frames (at least one frame); small sample counts make them equal the single slowest frame."},
		"frame_ms": {
			"avg": snappedf(avg_dt, 0.001),
			"median": snappedf(p50, 0.001),
			"p95": snappedf(p95, 0.001),
			"p99": snappedf(p99, 0.001),
			"max": snappedf(float(dts[n - 1]), 0.001),
		},
		"cpu_process_ms": {"avg": snappedf(sum_cpu / float(n), 0.001), "max": snappedf(max_cpu, 0.001)},
		"physics_ms": {"avg": snappedf(sum_phys / float(n), 0.001), "max": snappedf(max_phys, 0.001)},
		"memory_static_bytes": {"start": mem_start, "end": mem_end, "delta": mem_end - mem_start, "peak": mem_peak},
		"objects": {"start": obj_start, "end": obj_end, "delta": obj_end - obj_start},
		"nodes": {"start": nodes_start, "end": nodes_end, "delta": nodes_end - nodes_start},
		"orphan_nodes": {"start": orphans_start, "end": orphans_end, "delta": orphans_end - orphans_start},
		"draw_calls": {"avg": snappedf(sum_dc / float(n), 0.1), "max": max_dc},
		"primitives": {"avg": snappedf(sum_prim / float(n), 0.1), "max": max_prim},
		"video_mem_bytes": {"start": video_start, "end": video_end, "delta": video_end - video_start},
	}
	return {"summary": summary, "slowest_frames": slowest}




func _profile_write_json(target_path: String, report: Dictionary, samples: Array, events: Array = [], events_dropped: int = 0) -> Dictionary:
	var f: FileAccess = FileAccess.open(target_path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": FileAccess.get_open_error()}
	var doc: Dictionary = {
		"generated_at_ms": int(Time.get_unix_time_from_system() * 1000.0),
		"summary": report["summary"],
		"slowest_frames": report["slowest_frames"],
		"events": events,
		"events_dropped": events_dropped,
		"samples": samples,
	}
	f.store_string(JSON.stringify(doc, "  "))
	f.close()
	return {"ok": true}


func _profile_write_csv(target_path: String, samples: Array, events: Array = []) -> Dictionary:
	var f: FileAccess = FileAccess.open(target_path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": FileAccess.get_open_error()}
	var has_events: bool = not events.is_empty()
	var header: String = "sample,t_ms,frame_ms,fps,cpu_ms,physics_ms,memory_static,object_count,node_count,orphan_nodes,draw_calls,primitives,video_mem,texture_mem"
	if has_events:
		header += ",events"
	f.store_line(header)
	for i in samples.size():
		var s: Dictionary = samples[i]
		var line: String = "%d,%.3f,%.3f,%.2f,%.3f,%.3f,%d,%d,%d,%d,%d,%d,%d,%d" % [i, float(s["t"]), float(s["dt"]), float(s["fps"]), float(s["cpu"]), float(s["phys"]), int(s["mem"]), int(s["obj"]), int(s["nodes"]), int(s["orphans"]), int(s["dc"]), int(s["prim"]), int(s["vmem"]), int(s["tmem"])]
		if has_events:
			var start_t: float = float(samples[i - 1]["t"]) if i > 0 else 0.0
			var end_t: float = float(s["t"])
			var labels: Array = []
			for ev in events:
				var et: float = float(ev.get("elapsed_ms", 0.0))
				if et > start_t and et <= end_t:
					var label_clean: String = str(ev.get("label", "")).replace("\r", " ").replace("\n", " ")
					labels.append("%s@%.1fms %s" % [str(ev.get("kind", "")), et, label_clean])
			if labels.is_empty():
				line += ","
			else:
				line += ',"' + " | ".join(PackedStringArray(labels)).replace('"', '""') + '"'
		f.store_line(line)
	f.close()
	return {"ok": true}


func _profile_delta(base_sum: Dictionary, cur_sum: Dictionary, baseline: String) -> Dictionary:
	var delta: Dictionary = {"baseline": baseline}
	for key in ["avg_fps", "fps_1pct_low", "fps_0p1pct_low"]:
		if base_sum.has(key) and cur_sum.has(key):
			delta[key] = snappedf(float(cur_sum[key]) - float(base_sum[key]), 0.1)
	for pair in [["frame_ms", "p95"], ["frame_ms", "p99"], ["frame_ms", "max"], ["cpu_process_ms", "avg"], ["physics_ms", "avg"], ["draw_calls", "avg"]]:
		var outer: String = str(pair[0])
		var inner: String = str(pair[1])
		var b_outer: Variant = base_sum.get(outer, null)
		var c_outer: Variant = cur_sum.get(outer, null)
		if b_outer is Dictionary and c_outer is Dictionary and (b_outer as Dictionary).has(inner) and (c_outer as Dictionary).has(inner):
			delta[outer + "_" + inner] = snappedf(float(c_outer[inner]) - float(b_outer[inner]), 0.01)
	var b_mem: Variant = base_sum.get("memory_static_bytes", null)
	var c_mem: Variant = cur_sum.get("memory_static_bytes", null)
	if b_mem is Dictionary and c_mem is Dictionary and (b_mem as Dictionary).has("peak") and (c_mem as Dictionary).has("peak"):
		delta["memory_static_peak_bytes"] = int(c_mem["peak"]) - int(b_mem["peak"])
	return delta


## @note Sample per-frame performance. action is required:
##   start — clear old samples and start sampling (interval_frames: sample every N frames, default 1; max_samples default 18000, auto-stops when reached; events:true records command/signal/clip timeline events alongside manual marks).
##   stop — stop and return summary {frames, duration_ms, avg_fps, min_fps, max_fps, fps_1pct_low, fps_0p1pct_low, threshold_ms, slow_frames, frame_ms {avg, median, p95, p99, max}, cpu_process_ms {avg, max}, physics_ms {avg, max}, memory_static_bytes {start, end, delta, peak}, objects / nodes / orphan_nodes {start, end, delta}, draw_calls {avg, max}, primitives {avg, max}, video_mem_bytes {start, end, delta}} and slowest_frames (top_slowest or top, default 10). threshold_ms (default 33.333) marks frames slower than that (slow_frames count). Pass save_path (.json or .csv; extension or output_format selects format) to write the full per-frame series (includes events when present); include_series:true also returns series in the reply. snapshot:"name" stores this report as a named baseline (last 8 kept); compare_to:"name" adds delta:{baseline, avg_fps, fps_1pct_low, fps_0p1pct_low, frame_ms_p95, frame_ms_p99, frame_ms_max, ...} against a compatible baseline (same render mode).
##   mark — record a timeline event with label while sampling (label max 96 chars; works even without events:true).
##   status — {active, samples, elapsed_ms}. reset — stop and clear samples/events (named baselines stay).
## 1% / 0.1% lows are average FPS of the slowest 1% / 0.1% frames (at least one frame). CPU/frame times are real wall-clock frame intervals; per-frame engine work is in cpu_process_ms / physics_ms (GPU time is not exposed by the engine).
func _cmd_profile(params: Dictionary) -> void:
	var action: String = str(params.get("action", "")).to_lower()
	var mark_label: String = str(params.get("label", ""))
	var events_flag: bool = bool(params.get("events", false))
	var snapshot_name: String = str(params.get("snapshot", ""))
	var compare_to: String = str(params.get("compare_to", ""))
	var threshold_raw: float = float(params.get("threshold_ms", 33.333))
	var top_raw: Variant = params.get("top", null)
	var interval_frames: int = clampi(int(params.get("interval_frames", 1)), 1, 1000)
	var max_samples: int = clampi(int(params.get("max_samples", 18000)), 1, 200000)
	var save_path: String = str(params.get("save_path", ""))
	var output_format: String = str(params.get("output_format", "")).to_lower()
	var include_series: bool = bool(params.get("include_series", false))
	var top_slowest: int = clampi(int(params.get("top_slowest", 10)), 0, 100)
	if action == "":
		_send_response({"error": "action is required: start, stop, status, reset or mark", "actions": ["start", "stop", "status", "reset", "mark"]})
		return
	if action != "start" and action != "stop" and action != "status" and action != "reset" and action != "mark":
		_send_response({"error": "Unknown profile action: %s" % action, "actions": ["start", "stop", "status", "reset", "mark"]})
		return
	if snapshot_name.length() > 96:
		_send_response({"error": "snapshot name must be at most 96 characters"})
		return
	if compare_to.length() > 96:
		_send_response({"error": "compare_to name must be at most 96 characters"})
		return
	match action:
		"mark":
			if not _profile_active:
				_send_response({"error": "Start a profile before marking an event"})
				return
			if mark_label.strip_edges() == "":
				_send_response({"error": "label is required for profile mark"})
				return
			_profile_record_event("mark", mark_label)
			_send_response({"success": true, "action": "mark", "events": _profile_events.size(), "dropped": _profile_events_dropped})
		"start":
			_profile_samples = []
			_profile_interval = interval_frames
			_profile_max_samples = max_samples
			_profile_active = true
			_profile_started_ms = Time.get_ticks_msec()
			_profile_start_usec = Time.get_ticks_usec()
			_profile_last_usec = 0
			_profile_frame_seq = 0
			_profile_events = []
			_profile_events_dropped = 0
			_profile_track_events = events_flag
			_send_response({
				"success": true,
				"action": "start",
				"active": true,
				"interval_frames": _profile_interval,
				"max_samples": _profile_max_samples,
				"events": events_flag,
				"note": "Profiling started; call profile with action:\"stop\" (optionally save_path) to collect the report. Use action:\"mark\" with label to tag timeline events.",
			})
		"stop":
			if not _profile_active and _profile_samples.is_empty():
				_send_response({"error": "profile is not running (call profile with action:\"start\" first)"})
				return
			if threshold_raw < 0.1 or threshold_raw > 10000.0:
				_send_response({"error": "threshold_ms must be 0.1..10000"})
				return
			var top_count: int = clampi(int(top_raw) if top_raw != null else top_slowest, 0, 100)
			if compare_to != "" and not _profile_names.has(compare_to):
				_send_response({"error": "Unknown performance snapshot: %s" % compare_to, "available": _profile_names.keys()})
				return
			_profile_active = false
			var samples_copy: Array = _profile_samples
			var report: Dictionary = _profile_summary(samples_copy, top_count, threshold_raw)
			var is_headless: bool = DisplayServer.get_name() == "headless"
			if compare_to != "":
				var base_entry: Dictionary = _profile_names[compare_to]
				if bool(base_entry.get("headless", false)) != is_headless:
					_send_response({"error": "Incompatible profile project or render mode for compare_to (headless vs rendered)"})
					return
			var events_out: Array = []
			for ev in _profile_events:
				events_out.append({"kind": str(ev.get("kind", "")), "label": str(ev.get("label", "")), "frame": int(ev.get("frame", 0)), "elapsed_ms": snappedf(float(int(ev["at_us"]) - _profile_start_usec) / 1000.0, 0.01)})
			var events_dropped: int = _profile_events_dropped
			var had_tracking: bool = _profile_track_events
			var payload: Dictionary = {
				"success": true,
				"action": "stop",
				"active": false,
				"summary": report["summary"],
				"slowest_frames": report["slowest_frames"],
				"samples": samples_copy.size(),
			}
			if had_tracking or events_dropped > 0 or not events_out.is_empty():
				payload["event_count"] = events_out.size()
				payload["events_dropped"] = events_dropped
				if not events_out.is_empty():
					payload["events"] = events_out
			if compare_to != "":
				payload["delta"] = _profile_delta(_profile_names[compare_to]["summary"], report["summary"], compare_to)
			if snapshot_name != "":
				_profile_names.erase(snapshot_name)
				_profile_names[snapshot_name] = {"summary": report["summary"].duplicate(true), "headless": is_headless}
				if _profile_names.size() > 8:
					var oldest: Variant = _profile_names.keys()[0]
					_profile_names.erase(oldest)
				payload["snapshot"] = snapshot_name
			if save_path != "":
				var prepare: Dictionary = _prepare_output_path(save_path, "profile.json", "save_path")
				if not prepare.get("ok", false):
					_send_response(prepare.get("payload", {"error": "invalid save_path"}))
					return
				var fmt: String = output_format
				if fmt == "":
					fmt = "csv" if save_path.get_extension().to_lower() == "csv" else "json"
				if fmt != "json" and fmt != "csv":
					_send_response({"error": "output_format must be json or csv", "accepted_values": ["json", "csv"]})
					return
				var t0: int = Time.get_ticks_msec()
				var write_res: Dictionary
				if fmt == "csv":
					write_res = _profile_write_csv(str(prepare["target"]), samples_copy, events_out)
				else:
					write_res = _profile_write_json(str(prepare["target"]), report, samples_copy, events_out, events_dropped)
				if not write_res.get("ok", false):
					var werr: int = int(write_res.get("error", -1))
					_send_response({
						"error": "Failed to save profile report to %s (%s / error %d)" % [save_path, _error_name(werr), werr],
						"error_code": werr,
						"error_name": _error_name(werr),
						"path": save_path,
					})
					return
				var file_info: Dictionary = {
					"path": save_path,
					"format": fmt,
					"bytes": _file_size(str(prepare["target"])),
					"write_ms": Time.get_ticks_msec() - t0,
				}
				if str(prepare["resolved"]) != "":
					file_info["resolved_path"] = prepare["resolved"]
				if prepare.get("dir_created", false):
					file_info["directory_created"] = true
				payload["file"] = file_info
				payload["path"] = save_path
				if str(prepare["resolved"]) != "":
					payload["resolved_path"] = str(prepare["resolved"])
			if include_series:
				payload["series"] = samples_copy
			_profile_events = []
			_profile_events_dropped = 0
			_profile_track_events = false
			_send_response(payload)
		"status":
			var elapsed_ms: int = 0
			if _profile_active:
				elapsed_ms = Time.get_ticks_msec() - _profile_started_ms
			elif _profile_samples.size() > 0:
				elapsed_ms = int(float(_profile_samples[_profile_samples.size() - 1]["t"]))
			_send_response({
				"success": true,
				"action": "status",
				"active": _profile_active,
				"samples": _profile_samples.size(),
				"elapsed_ms": elapsed_ms,
				"interval_frames": _profile_interval,
				"max_samples": _profile_max_samples,
				"events": _profile_events.size(),
				"events_tracking": _profile_track_events,
			})
		"reset":
			_profile_active = false
			_profile_samples = []
			_profile_events = []
			_profile_events_dropped = 0
			_profile_track_events = false
			_profile_started_ms = 0
			_profile_start_usec = 0
			_profile_last_usec = 0
			_profile_frame_seq = 0
			_send_response({"success": true, "action": "reset", "active": false, "samples": 0})


# --- UI semantic regions ---
func _ui_sorted_ids() -> Array:
	var ids: Array = _ui_regions.keys()
	ids.sort()
	return ids


func _ui_rect_from_any(raw: Variant) -> Dictionary:
	if raw is Dictionary:
		var d: Dictionary = raw
		var w: float = float(d.get("width", d.get("w", 0)))
		var h: float = float(d.get("height", d.get("h", 0)))
		if w <= 0.0 or h <= 0.0:
			return {"ok": false, "error": "rect needs width > 0 and height > 0"}
		return {"ok": true, "rect": {"x": float(d.get("x", 0)), "y": float(d.get("y", 0)), "width": w, "height": h}}
	if raw is Array and (raw as Array).size() == 4:
		var arr: Array = raw
		var aw: float = float(arr[2])
		var ah: float = float(arr[3])
		if aw <= 0.0 or ah <= 0.0:
			return {"ok": false, "error": "rect needs width > 0 and height > 0"}
		return {"ok": true, "rect": {"x": float(arr[0]), "y": float(arr[1]), "width": aw, "height": ah}}
	return {"ok": false, "error": "rect must be an object {x, y, width, height} or [x, y, width, height]"}


func _ui_region_resolve_rect(region: Dictionary) -> Dictionary:
	var rv: Variant = region.get("rect", null)
	if rv is Dictionary:
		var r: Dictionary = rv
		return {"ok": true, "rect": {"x": float(r.get("x", 0)), "y": float(r.get("y", 0)), "width": float(r.get("width", 0)), "height": float(r.get("height", 0))}, "source": "registered"}
	var np: String = str(region.get("node_path", ""))
	if np != "":
		var node: Node = get_tree().root.get_node_or_null(np)
		if node is Control:
			var ctrl: Control = node as Control
			var xf: Transform2D = ctrl.get_global_transform_with_canvas()
			var tl: Vector2 = xf * Vector2.ZERO
			var br: Vector2 = xf * ctrl.size
			return {
				"ok": true,
				"rect": {"x": tl.x, "y": tl.y, "width": br.x - tl.x, "height": br.y - tl.y},
				"source": "node_control",
			}
	return {"ok": false, "error": "region has no rect and node_path is not a Control with a layout rect"}


func _ui_region_public(region: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for key in ["id", "label", "group", "enabled", "visible", "node_path", "method", "signal_name"]:
		if region.has(key):
			out[key] = region[key]
	out["state"] = (region.get("state", {}) as Dictionary).duplicate(true)
	var rect_res: Dictionary = _ui_region_resolve_rect(region)
	if rect_res.get("ok", false):
		out["rect"] = rect_res["rect"]
		out["rect_source"] = rect_res.get("source", "")
	elif region.get("rect") != null:
		out["rect"] = (region["rect"] as Dictionary).duplicate(true)
	else:
		out["rect_error"] = rect_res.get("error", "rect unavailable")
	return out


func _ui_region_upsert(fields: Dictionary, must_exist: bool) -> Dictionary:
	var id: String = str(fields.get("id", "")).strip_edges()
	if id == "":
		return {"error": "id is required (a semantic name such as \"upgrade_button\")"}
	var existing: Dictionary = _ui_regions.get(id, {})
	if must_exist and existing.is_empty():
		return {"error": "Unknown ui region: %s" % id, "available_ids": _ui_sorted_ids()}
	var region: Dictionary = existing.duplicate(true) if not existing.is_empty() else {
		"id": id, "label": "", "group": "", "rect": null, "state": {}, "enabled": true, "visible": true,
		"node_path": "", "method": "", "signal_name": "",
	}
	region["id"] = id
	for key in ["label", "group", "node_path", "method", "signal_name"]:
		if fields.has(key):
			region[key] = str(fields[key])
	if fields.has("rect"):
		region["rect"] = fields["rect"]
	if fields.has("state"):
		region["state"] = (fields["state"] as Dictionary).duplicate(true)
	if fields.has("enabled"):
		region["enabled"] = bool(fields["enabled"])
	if fields.has("visible"):
		region["visible"] = bool(fields["visible"])
	_ui_regions[id] = region
	return {"success": true, "region": _ui_region_public(region)}


## 游戏代码可直接调用：get_node("/root/McpInteractionServer").register_ui_region({...})。
## entry 支持 id（或 name）、label、group、rect {x,y,width,height} 或 [x,y,w,h]、
## state Dictionary、enabled、visible、node_path、method、signal_name。
func register_ui_region(entry: Dictionary) -> Dictionary:
	var fields: Dictionary = {}
	var entry_id: Variant = entry.get("id", entry.get("name", ""))
	if entry_id != null:
		fields["id"] = str(entry_id)
	for key in ["label", "group", "node_path", "method", "signal_name"]:
		if entry.has(key) and entry[key] != null:
			fields[key] = str(entry[key])
	for bool_key in ["enabled", "visible"]:
		if entry.has(bool_key) and entry[bool_key] != null:
			fields[bool_key] = bool(entry[bool_key])
	if entry.has("state"):
		if not entry["state"] is Dictionary:
			return {"error": "state must be a Dictionary"}
		fields["state"] = entry["state"]
	if entry.has("rect") and entry["rect"] != null:
		var pr: Dictionary = _ui_rect_from_any(entry["rect"])
		if not pr.get("ok", false):
			return {"error": pr.get("error", "invalid rect")}
		fields["rect"] = pr["rect"]
	elif entry.has("x") or entry.has("y") or entry.has("width") or entry.has("height"):
		var pr2: Dictionary = _ui_rect_from_any({"x": entry.get("x", 0), "y": entry.get("y", 0), "width": entry.get("width", 0), "height": entry.get("height", 0)})
		if not pr2.get("ok", false):
			return {"error": pr2.get("error", "invalid rect")}
		fields["rect"] = pr2["rect"]
	return _ui_region_upsert(fields, false)


func unregister_ui_region(id: String) -> bool:
	if not _ui_regions.has(id):
		return false
	_ui_regions.erase(id)
	return true


func clear_ui_regions() -> void:
	_ui_regions.clear()


func get_ui_region(id: String) -> Dictionary:
	if not _ui_regions.has(id):
		return {}
	return _ui_region_public(_ui_regions[id])


func get_ui_regions() -> Array:
	var out: Array = []
	for rid in _ui_sorted_ids():
		out.append(_ui_region_public(_ui_regions[rid]))
	return out


## @note Semantic UI regions for custom-drawn HUDs (a single Control with custom drawing has no per-button node to target). Register regions from game code with get_node("/root/McpInteractionServer").register_ui_region({id, label, rect:{x,y,width,height}, state:{...}, enabled, visible, node_path, method, signal_name, group}) — updates to state/rect are reflected live. action is required:
##   register — create or replace a region (id or name required; label, rect or x/y/width/height, state, enabled, visible, node_path, method, signal_name, group optional). Omit rect when node_path is a Control to resolve its on-screen rect live.
##   update — change fields of an existing region (same keys as register).
##   unregister — remove by id. clear — remove all.
##   list — all regions (include_hidden default true; false omits visible:false).
##   get — one region by id.
##   click — activate a region by id. mode:"click" (default) injects a real mouse press+release at the region centre (custom _gui_input/_input handlers see it); mode:"invoke" calls node_path.method or emits node_path.signal_name (id, region). Any activation also emits the server signal ui_region_activated(id, region). Returns rect/center/rect_source.
func _cmd_ui_regions(params: Dictionary) -> void:
	var action: String = str(params.get("action", "")).to_lower()
	if action == "":
		_send_response({"error": "action is required: register, update, unregister, clear, list, get or click", "actions": ["register", "update", "unregister", "clear", "list", "get", "click"]})
		return
	match action:
		"register", "update":
			var id: String = str(params.get("id", params.get("name", ""))).strip_edges()
			if id == "":
				_send_response({"error": "id is required (or pass name)", "action": action})
				return
			var fields: Dictionary = {"id": id}
			if params.has("label"):
				fields["label"] = str(params.get("label", ""))
			if params.has("node_path"):
				fields["node_path"] = str(params.get("node_path", ""))
			if params.has("method"):
				fields["method"] = str(params.get("method", ""))
			if params.has("signal_name"):
				fields["signal_name"] = str(params.get("signal_name", ""))
			if params.has("group"):
				fields["group"] = str(params.get("group", ""))
			if params.has("rect"):
				var pr: Dictionary = _ui_rect_from_any(params.get("rect", null))
				if not pr.get("ok", false):
					_send_response({"error": pr.get("error", "invalid rect"), "action": action})
					return
				fields["rect"] = pr["rect"]
			if params.has("x") or params.has("y") or params.has("width") or params.has("height"):
				var existing_region: Dictionary = _ui_regions.get(id, {})
				var er: Dictionary = {"x": 0.0, "y": 0.0, "width": 0.0, "height": 0.0}
				if existing_region.get("rect") is Dictionary:
					er = existing_region["rect"]
				var nr: Dictionary = {
					"x": float(params.get("x", er.get("x", 0.0))),
					"y": float(params.get("y", er.get("y", 0.0))),
					"width": float(params.get("width", er.get("width", 0.0))),
					"height": float(params.get("height", er.get("height", 0.0))),
				}
				if nr["width"] <= 0.0 or nr["height"] <= 0.0:
					_send_response({"error": "rect needs width > 0 and height > 0", "rect": nr, "action": action})
					return
				fields["rect"] = nr
			if params.has("state"):
				var st: Variant = params.get("state", {})
				if not st is Dictionary:
					_send_response({"error": "state must be an object", "action": action})
					return
				fields["state"] = (st as Dictionary).duplicate(true)
			if params.has("enabled"):
				fields["enabled"] = bool(params.get("enabled", true))
			if params.has("visible"):
				fields["visible"] = bool(params.get("visible", true))
			var up: Dictionary = _ui_region_upsert(fields, action == "update")
			if up.has("error"):
				var e_payload: Dictionary = {"success": false, "action": action, "error": up["error"]}
				if up.has("available_ids"):
					e_payload["available_ids"] = up["available_ids"]
				_send_response(e_payload)
				return
			_send_response({"success": true, "action": action, "region": up["region"]})
		"unregister":
			var uid: String = str(params.get("id", params.get("name", ""))).strip_edges()
			if uid == "":
				_send_response({"error": "id is required", "action": "unregister"})
				return
			if not _ui_regions.has(uid):
				_send_response({"success": false, "action": "unregister", "error": "Unknown ui region: %s" % uid, "available_ids": _ui_sorted_ids()})
				return
			_ui_regions.erase(uid)
			_send_response({"success": true, "action": "unregister", "region_id": uid})
		"clear":
			var cleared: int = _ui_regions.size()
			_ui_regions.clear()
			_send_response({"success": true, "action": "clear", "cleared": cleared})
		"list":
			var include_hidden: bool = bool(params.get("include_hidden", true))
			var list_out: Array = []
			for rid in _ui_sorted_ids():
				var reg: Dictionary = _ui_regions[rid]
				if not include_hidden and not bool(reg.get("visible", true)):
					continue
				list_out.append(_ui_region_public(reg))
			_send_response({"success": true, "action": "list", "count": list_out.size(), "regions": list_out})
		"get":
			var gid: String = str(params.get("id", params.get("name", ""))).strip_edges()
			if gid == "":
				_send_response({"error": "id is required", "action": "get"})
				return
			if not _ui_regions.has(gid):
				_send_response({"success": false, "action": "get", "error": "Unknown ui region: %s" % gid, "available_ids": _ui_sorted_ids()})
				return
			_send_response({"success": true, "action": "get", "region": _ui_region_public(_ui_regions[gid])})
		"click":
			var cid: String = str(params.get("id", params.get("name", ""))).strip_edges()
			if cid == "":
				_send_response({"error": "id is required", "action": "click"})
				return
			if not _ui_regions.has(cid):
				_send_response({"success": false, "action": "click", "error": "Unknown ui region: %s" % cid, "available_ids": _ui_sorted_ids()})
				return
			var region: Dictionary = _ui_regions[cid]
			if not bool(region.get("enabled", true)):
				_send_response({"success": false, "action": "click", "region_id": cid, "error": "UI region is disabled: %s" % cid, "region": _ui_region_public(region)})
				return
			var mode: String = str(params.get("mode", "click")).to_lower()
			if mode != "click" and mode != "invoke":
				_send_response({"error": "mode must be \"click\" or \"invoke\"", "accepted_values": ["click", "invoke"]})
				return
			var rect_res: Dictionary = _ui_region_resolve_rect(region)
			var region_pub: Dictionary = _ui_region_public(region)
			var node_obj: Node = null
			var np: String = str(region.get("node_path", ""))
			if np != "":
				node_obj = get_tree().root.get_node_or_null(np)
			var payload: Dictionary = {"success": true, "action": "click", "region_id": cid, "mode": mode, "region": region_pub}
			if mode == "click":
				if not rect_res.get("ok", false):
					_send_response({
						"success": false, "action": "click", "region_id": cid, "mode": mode,
						"error": rect_res.get("error", "region has no usable rect"),
						"hint": "Register rect {x,y,width,height} or node_path of a Control, or use mode:\"invoke\" with method/signal_name.",
					})
					return
				var rr: Dictionary = rect_res["rect"]
				var center: Vector2 = Vector2(float(rr["x"]) + float(rr["width"]) * 0.5, float(rr["y"]) + float(rr["height"]) * 0.5)
				var btn: int = int(params.get("button", MOUSE_BUTTON_LEFT))
				var press_event: InputEventMouseButton = InputEventMouseButton.new()
				press_event.position = center
				press_event.global_position = center
				press_event.button_index = btn as MouseButton
				press_event.pressed = true
				Input.parse_input_event(press_event)
				await get_tree().process_frame
				var release_event: InputEventMouseButton = InputEventMouseButton.new()
				release_event.position = center
				release_event.global_position = center
				release_event.button_index = btn as MouseButton
				release_event.pressed = false
				Input.parse_input_event(release_event)
				payload["rect"] = rr
				payload["center"] = {"x": center.x, "y": center.y}
				payload["rect_source"] = rect_res.get("source", "")
				payload["button"] = btn
				payload["clicked"] = {"x": center.x, "y": center.y, "button": btn}
			else:
				var method: String = str(region.get("method", ""))
				var sig_name: String = str(region.get("signal_name", ""))
				if node_obj == null:
					_send_response({"success": false, "action": "click", "region_id": cid, "mode": "invoke", "error": "mode:\"invoke\" needs a resolved node_path (region node_path is empty or not found: %s)" % np})
					return
				if method != "":
					if not node_obj.has_method(method):
						_send_response({"success": false, "action": "click", "region_id": cid, "mode": "invoke", "error": "Node %s has no method %s" % [np, method]})
						return
					node_obj.call(method)
					payload["invoked"] = {"kind": "method", "node_path": np, "method": method}
				elif sig_name != "":
					if not node_obj.has_signal(sig_name):
						_send_response({"success": false, "action": "click", "region_id": cid, "mode": "invoke", "error": "Node %s has no signal %s" % [np, sig_name]})
						return
					node_obj.emit_signal(sig_name, cid, region_pub)
					payload["invoked"] = {"kind": "signal", "node_path": np, "signal_name": sig_name}
				else:
					_send_response({"success": false, "action": "click", "region_id": cid, "mode": "invoke", "error": "mode:\"invoke\" needs the region to register method or signal_name"})
					return
			ui_region_activated.emit(cid, region_pub)
			_send_response(payload)
		_:
			_send_response({"error": "Unknown ui_regions action: %s" % action, "actions": ["register", "update", "unregister", "clear", "list", "get", "click"]})


# ══════════════════════════════════════════════════════════════════════════
# 属性快照（state）——保存/对比/恢复少量显式属性
# ══════════════════════════════════════════════════════════════════════════

const STATE_ALLOWED: Array = [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_VECTOR2, TYPE_VECTOR2I, TYPE_VECTOR3, TYPE_VECTOR3I, TYPE_COLOR, TYPE_QUATERNION, TYPE_RECT2, TYPE_TRANSFORM2D, TYPE_TRANSFORM3D]
const STATE_RESERVED: Array = ["name", "owner", "script", "process_mode", "scene_file_path", "unique_name_in_owner", "process_thread_group", "process_thread_group_order", "process_thread_messages", "multiplayer"]


func _state_eligible(node: Node, prop: String) -> bool:
	if prop in STATE_RESERVED or prop.begins_with("metadata/") or not (prop in node):
		return false
	for info in node.get_property_list():
		if str(info.get("name", "")) == prop:
			var usage: int = int(info.get("usage", 0))
			return (usage & PROPERTY_USAGE_READ_ONLY) == 0 and ((usage & (PROPERTY_USAGE_SCRIPT_VARIABLE | PROPERTY_USAGE_STORAGE | PROPERTY_USAGE_EDITOR)) != 0 or prop == "global_position" or prop == "global_transform")
	return false


func _state_small(value: Variant) -> bool:
	var t: int = typeof(value)
	if not STATE_ALLOWED.has(t):
		return false
	if value is float and not is_finite(value):
		return false
	if value is String and (value as String).length() > 2048:
		return false
	return true


func _state_save(scene: Node, snap_name: String, watch_raw: Variant) -> Dictionary:
	if not (watch_raw is Array) or (watch_raw as Array).is_empty():
		return {"error": "state.save needs watch:[{node_path, property}, ...]"}
	if (watch_raw as Array).size() > 24:
		return {"error": "state watch has too many fields (max 24)"}
	var rows: Array = []
	var visited: Dictionary = {}
	var tree: SceneTree = get_tree()
	for pair in (watch_raw as Array):
		if not (pair is Dictionary) or not (pair as Dictionary).has("node_path") or not (pair as Dictionary).has("property"):
			return {"error": "each watch entry needs node_path and property", "target": pair}
		var pd: Dictionary = pair
		var node: Node = tree.root.get_node_or_null(str(pd["node_path"]))
		var prop: String = str(pd["property"])
		if node == null or not (node == scene or scene.is_ancestor_of(node)) or not _state_eligible(node, prop):
			return {"error": "Select a writable game-scene property", "target": pair}
		var key: String = str(node.get_instance_id()) + "/" + prop
		if visited.has(key):
			return {"error": "Repeated snapshot field", "target": pair}
		visited[key] = true
		var value: Variant = node.get(prop)
		if not _state_small(value):
			return {"error": "Snapshot accepts small scalars, vectors, colors and transforms only", "target": pair}
		rows.append({"node_path": str(node.get_path()), "ref": weakref(node), "property": prop, "value": value})
	_state_snapshots.erase(snap_name)
	_state_snapshots[snap_name] = {"scene": weakref(scene), "rows": rows}
	var result: Dictionary = {"success": true, "action": "save", "name": snap_name, "count": rows.size()}
	if _state_snapshots.size() > 8:
		var first_key: Variant = _state_snapshots.keys()[0]
		result["evicted"] = str(first_key)
		_state_snapshots.erase(first_key)
	return result


func _state_resolve(scene: Node, row: Dictionary) -> Node:
	if not is_instance_valid(scene) or not scene.is_inside_tree():
		return null
	var ref: Variant = row.get("ref", null)
	var node: Node = ref.get_ref() if ref != null else null
	if node == null or not is_instance_valid(node) or not node.is_inside_tree() or node.get_tree().current_scene != scene:
		return null
	if node != scene and not scene.is_ancestor_of(node):
		return null
	var prop: String = str(row["property"])
	if str(node.get_path()) != str(row["node_path"]) or not _state_eligible(node, prop):
		return null
	var current: Variant = node.get(prop)
	if typeof(current) != typeof(row["value"]) or not _state_small(current):
		return null
	return node


## @note Save up to 24 explicit scalar/vector/color/transform properties of this game scene with action:"save", name and watch:[{node_path, property}]. action:"diff" or "restore" compares/applies against a named snapshot (last 8 kept); action:"list" lists names; action:"drop" removes one. Only the same scene instance, nodes and property types are restored; all targets are validated before the first write. Setters can have side effects; use while normally paused (thaw a deep freeze first). Does not roll back physics, RNG, network or files.
func _cmd_state(params: Dictionary) -> void:
	var action: String = str(params.get("action", "")).to_lower()
	var snap_name: String = str(params.get("name", ""))
	var watch_raw: Variant = params.get("watch", null)
	if action == "":
		_send_response({"error": "action is required: save, diff, restore, list or drop", "actions": ["save", "diff", "restore", "list", "drop"]})
		return
	match action:
		"save", "diff", "restore", "list", "drop":
			pass
		_:
			_send_response({"error": "Unknown state action: %s" % action, "actions": ["save", "diff", "restore", "list", "drop"]})
			return
	if action == "list":
		_send_response({"success": true, "action": "list", "names": _state_snapshots.keys()})
		return
	if snap_name.is_empty():
		_send_response({"error": "name is required", "action": action})
		return
	if action == "drop":
		var removed: bool = _state_snapshots.has(snap_name)
		_state_snapshots.erase(snap_name)
		_send_response({"success": true, "action": "drop", "name": snap_name, "removed": removed})
		return
	var scene: Node = get_tree().current_scene
	if scene == null:
		_send_response({"error": "No active scene"})
		return
	if action == "save":
		if watch_raw == null:
			_send_response({"error": "Provide watch for state.save only"})
			return
		_send_response(_state_save(scene, snap_name, watch_raw))
		return
	if watch_raw != null:
		_send_response({"error": "watch is only valid with action:\"save\""})
		return
	var snapshot: Dictionary = _state_snapshots.get(snap_name, {})
	if snapshot.is_empty() or snapshot.get("scene", null) == null or snapshot["scene"].get_ref() != scene:
		_send_response({"error": "No snapshot for this scene instance", "name": snap_name})
		return
	var changes: Array = []
	var edits: Array = []
	for row in snapshot["rows"]:
		var node: Node = _state_resolve(scene, row)
		if node == null:
			_send_response({"error": "Target changed, was freed or has a different type. No writes made.", "node_path": row["node_path"], "property": row["property"], "restored": 0})
			return
		var current: Variant = node.get(str(row["property"]))
		if current != row["value"]:
			edits.append(row)
			changes.append({"node_path": row["node_path"], "property": row["property"], "saved": _variant_to_json(row["value"]), "current": _variant_to_json(current)})
	var result: Dictionary = {"success": true, "action": action, "name": snap_name, "count": snapshot["rows"].size(), "changed": edits.size(), "changes": changes.slice(0, 8), "truncated": changes.size() > 8}
	if action == "restore":
		if _freeze_active and not edits.is_empty():
			_send_response({"error": "Thaw before restoring properties. Use normal pause for a stable inspection.", "restored": 0})
			return
		result["restored"] = 0
		for row2 in edits:
			var node2: Node = _state_resolve(scene, row2)
			if node2 == null:
				break
			node2.set(str(row2["property"]), row2["value"])
			if not is_instance_valid(node2) or node2.get(str(row2["property"])) != row2["value"]:
				break
			result["restored"] = int(result["restored"]) + 1
		for row3 in snapshot["rows"]:
			var node3: Node = _state_resolve(scene, row3)
			if node3 == null or node3.get(str(row3["property"])) != row3["value"]:
				result["success"] = false
				result["error"] = "Restore incomplete. A setter changed the target. Inspect the live state."
				result["partial"] = true
				break
	_send_response(result)


# ══════════════════════════════════════════════════════════════════════════
# 标准 Control 的语义 UI 操作（ui 命令）：按文字/名称/路径查找与操作
# ══════════════════════════════════════════════════════════════════════════

func _ui_label(c: Control) -> String:
	if c is LineEdit and (c as LineEdit).secret:
		return ""
	if c is RichTextLabel:
		return (c as RichTextLabel).get_parsed_text().left(160)
	if c is LineEdit or c is BaseButton or c is Label or c is TextEdit:
		if "text" in c:
			return str(c.get("text")).left(160)
	return ""


func _ui_contains(c: Control, point: Vector2) -> bool:
	var transform: Transform2D = c.get_global_transform_with_canvas()
	if is_zero_approx(transform.determinant()):
		return false
	return Rect2(Vector2.ZERO, c.size).has_point(transform.affine_inverse() * point)


func _ui_clipped(c: Control, pos: Vector2) -> bool:
	if not c.get_viewport_rect().has_point(pos):
		return true
	var parent: Node = c.get_parent()
	while parent != null and not (parent is Viewport):
		if parent is Control and (parent as Control).clip_contents and not _ui_contains(parent as Control, pos):
			return true
		parent = parent.get_parent()
	return false


func _ui_blocked(c: Control, pos: Vector2, controls: Array) -> String:
	var layer: CanvasLayer = c.get_canvas_layer_node()
	var z: int = int(layer.layer) if layer != null else 0
	for i in range(controls.size() - 1, -1, -1):
		var other: Control = controls[i]
		if other == c or other.is_ancestor_of(c) or not other.is_visible_in_tree():
			continue
		if other.mouse_filter == Control.MOUSE_FILTER_IGNORE:
			continue
		var ol: CanvasLayer = other.get_canvas_layer_node()
		var oz: int = int(ol.layer) if ol != null else 0
		if oz < z or (oz == z and not other.is_greater_than(c)):
			continue
		if c.is_ancestor_of(other) and other.mouse_filter == Control.MOUSE_FILTER_PASS:
			continue
		if _ui_contains(other, pos) and not _ui_clipped(other, pos):
			return str(other.get_path())
	return ""


func _ui_inspect(c: Control, controls: Array) -> Dictionary:
	var pos: Vector2 = c.get_global_transform_with_canvas() * (c.size * 0.5)
	var is_visible: bool = c.is_visible_in_tree() and c.size.x > 0.0 and c.size.y > 0.0 and not _ui_clipped(c, pos)
	var disabled: bool = not c.can_process() or c.mouse_filter == Control.MOUSE_FILTER_IGNORE
	if c is BaseButton:
		disabled = disabled or (c as BaseButton).disabled
	if c is LineEdit or c is TextEdit or c is Slider or c is SpinBox:
		var editable_val: Variant = c.get("editable")
		if editable_val != null and not bool(editable_val):
			disabled = true
	var actionable: bool = c is BaseButton or c is Range or c is LineEdit or c is TextEdit or c is Tree or c is ItemList or c.focus_mode != Control.FOCUS_NONE or not c.gui_input.get_connections().is_empty()
	var block: String = _ui_blocked(c, pos, controls) if is_visible else ""
	var result: Dictionary = {
		"path": str(c.get_path()), "type": c.get_class(), "text": _ui_label(c),
		"center": [snappedf(pos.x, 0.1), snappedf(pos.y, 0.1)],
		"visible": is_visible, "disabled": disabled,
		"interactable": actionable and is_visible and not disabled and block == "",
	}
	if block != "":
		result["blocked_by"] = block
	if c is Range:
		result["value"] = (c as Range).value
	if c is BaseButton and (c as BaseButton).toggle_mode:
		result["checked"] = (c as BaseButton).button_pressed
	if c is OptionButton:
		var ob: OptionButton = c as OptionButton
		result["selected"] = ob.selected
		var options: Array = []
		for i in mini(ob.item_count, 30):
			options.append(ob.get_item_text(i).left(96))
		result["options"] = options
	return result


func _ui_matches(c: Control, root: Node, params: Dictionary) -> bool:
	if c != root and not root.is_ancestor_of(c):
		return false
	if params.has("node_path") and str(c.get_path()) != str(params["node_path"]):
		return false
	if params.has("name") and not str(c.name).matchn(str(params["name"])):
		return false
	if params.has("type") and not c.is_class(str(params["type"])):
		return false
	if params.has("text"):
		var label: String = _ui_label(c)
		if bool(params.get("exact", true)):
			return label == str(params["text"])
		return label.containsn(str(params["text"]))
	return true


func _ui_click_deliver(point: Vector2, resolved_from: String) -> Dictionary:
	var viewport: Viewport = get_viewport()
	var position: Vector2 = viewport.get_final_transform() * point
	for pressed in [true, false]:
		var event: InputEventMouseButton = InputEventMouseButton.new()
		event.position = position
		event.global_position = position
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		Input.parse_input_event(event)
		Input.flush_buffered_events()
	return {"success": true, "clicked": {"x": point.x, "y": point.y, "button": MOUSE_BUTTON_LEFT}, "resolved_from": resolved_from}


func _ui_run(params: Dictionary) -> Dictionary:
	var viewport: Viewport = get_viewport()
	var root: Node = viewport.get_node_or_null(str(params.get("root_path", "/root")))
	if root == null:
		return {"error": "UI root not found"}
	var action: String = str(params.get("action", "list")).to_lower()
	var controls: Array = []
	for child in viewport.find_children("*", "Control", true, false):
		if child.get_viewport() == viewport:
			controls.append(child)
	var candidates: Array = []
	var data: Array = []
	var unavailable: Array = []
	var limit: int = clampi(int(params.get("limit", 30)), 1, 80)
	var visible_only: bool = bool(params.get("visible_only", true))
	var interactive_only: bool = bool(params.get("interactive_only", false))
	for child2 in controls:
		var c: Control = child2
		if not _ui_matches(c, root, params):
			continue
		var item: Dictionary = _ui_inspect(c, controls)
		if action == "list" and ((visible_only and not bool(item["visible"])) or (interactive_only and not bool(item["interactable"]))):
			continue
		if action == "click" and not params.has("node_path") and not (c is BaseButton) and params.has("text"):
			continue
		if action != "list" and not bool(item["interactable"]) and not params.has("node_path"):
			if unavailable.size() < 2:
				unavailable.append(item)
			continue
		candidates.append(c)
		data.append(item)
		if candidates.size() > limit or (action != "list" and candidates.size() > 1):
			break
	if action == "list":
		return {"success": true, "action": "list", "controls": data.slice(0, limit), "truncated": data.size() > limit}
	if candidates.is_empty() and not unavailable.is_empty():
		return {"success": false, "action": action, "error": "Matching control is hidden, disabled, clipped or covered.", "matches": unavailable}
	if candidates.size() != 1:
		return {"success": false, "action": action, "error": "Expected one interactive control. Refine text, type or node_path.", "matches": data.slice(0, 2)}
	var ctrl: Control = candidates[0]
	var info: Dictionary = data[0]
	if not bool(info["interactable"]):
		return {"success": false, "action": action, "error": "Control is hidden, disabled, clipped or covered.", "control": info}
	var value: Variant = params.get("value", null)
	match action:
		"click":
			var motion: InputEventMouseMotion = InputEventMouseMotion.new()
			motion.position = ctrl.get_global_transform_with_canvas() * (ctrl.size * 0.5)
			motion.global_position = motion.position
			viewport.push_input(motion, true)
			if not is_instance_valid(ctrl) or not ctrl.is_inside_tree():
				return {"success": false, "action": "click", "error": "Control left the scene on hover"}
			var hovered: Control = viewport.gui_get_hovered_control()
			if hovered != ctrl and (hovered == null or not ctrl.is_ancestor_of(hovered)):
				return {"success": false, "action": "click", "error": "Godot's hover target does not match the control", "control": info, "hovered": str(hovered.get_path()) if hovered != null else null}
			return {"action": "click", "point": motion.position, "resolved_from": "node_path:Control", "control": info}
		"set_text":
			if not (ctrl is LineEdit or ctrl is TextEdit) or not (value is String):
				return {"success": false, "action": action, "error": "set_text requires a LineEdit or TextEdit and a string value"}
			if ctrl is LineEdit and (ctrl as LineEdit).secret:
				return {"success": false, "action": action, "error": "Secret fields are not supported by semantic UI tests"}
			if str(ctrl.get("text")) != str(value):
				ctrl.set("text", value)
				if is_instance_valid(ctrl) and ctrl.is_inside_tree():
					if ctrl is LineEdit:
						(ctrl as LineEdit).text_changed.emit((ctrl as LineEdit).text)
					elif ctrl is TextEdit:
						(ctrl as TextEdit).text_changed.emit()
		"set_value":
			if not (ctrl is Range) or not ((value is float) or (value is int)):
				return {"success": false, "action": action, "error": "set_value requires a Range and a numeric value"}
			var rng: Range = ctrl as Range
			if float(value) < rng.min_value or float(value) > rng.max_value:
				return {"success": false, "action": action, "error": "Value outside control range", "min": rng.min_value, "max": rng.max_value}
			rng.value = float(value)
		"toggle":
			if not (ctrl is BaseButton) or not (ctrl as BaseButton).toggle_mode or not (value is bool):
				return {"success": false, "action": action, "error": "toggle requires a toggle button and a boolean value"}
			(ctrl as BaseButton).button_pressed = bool(value)
		"select":
			if not (ctrl is OptionButton):
				return {"success": false, "action": action, "error": "select requires an OptionButton"}
			var ob: OptionButton = ctrl as OptionButton
			var index: int = -1
			if value is String:
				for i in ob.item_count:
					if ob.get_item_text(i) == str(value):
						if index >= 0:
							return {"success": false, "action": action, "error": "Duplicate option text. Use an index."}
						index = i
			elif value is float or value is int:
				index = int(value)
			if index < 0 or index >= ob.item_count or ob.is_item_disabled(index) or ob.is_item_separator(index):
				return {"success": false, "action": action, "error": "Unknown or disabled option"}
			if ob.selected != index:
				ob.select(index)
				ob.item_selected.emit(index)
		_:
			return {"error": "Unsupported UI action: %s" % action, "actions": ["list", "click", "set_text", "set_value", "toggle", "select"]}
	var final_control: Dictionary = _ui_inspect(ctrl, controls) if is_instance_valid(ctrl) and ctrl.is_inside_tree() else info
	return {"success": true, "action": action, "control": final_control}


## @note Find and operate standard Godot Controls semantically. action:"list" (default) lists controls under root_path (default /root), visible only unless visible_only:false; interactive_only:true narrows to actionable ones (limit default 30, max 80). Filter by text (label/button text; exact:false allows case-insensitive substring), name (wildcard, case-insensitive), type (class/subclass) or node_path. To activate a unique control: click (verifies Godot's actual hover target first), set_text (LineEdit/TextEdit, emits text_changed), set_value (Range, numeric), toggle (toggle BaseButton, bool), select (OptionButton: item label or 0-based index). For a custom-drawn HUD without per-widget nodes use action:"click" with uv:{x,y} in [0,1) of the visible viewport (no other selector) — it injects a real click at that point. Returns {success, control:{path,type,text,center,visible,disabled,interactable,value?,checked?,options?}} or {error, matches:[...]} with candidates when no unique control matched. Custom HUDs can also register semantic regions via ui_regions.
func _cmd_ui(params: Dictionary) -> void:
	var action: String = str(params.get("action", "list")).to_lower()
	var root_path: String = str(params.get("root_path", "/root"))
	var type_filter: String = str(params.get("type", ""))
	var name_filter: String = str(params.get("name", ""))
	var node_path: String = str(params.get("node_path", ""))
	var text_filter: String = str(params.get("text", ""))
	var exact: bool = bool(params.get("exact", true))
	var uv_raw: Variant = params.get("uv", null)
	var value: Variant = params.get("value", null)
	var visible_only: bool = bool(params.get("visible_only", true))
	var interactive_only: bool = bool(params.get("interactive_only", false))
	var limit: int = clampi(int(params.get("limit", 30)), 1, 80)
	match action:
		"list", "click", "set_text", "set_value", "toggle", "select":
			pass
		_:
			_send_response({"error": "Unknown ui action: %s" % action, "actions": ["list", "click", "set_text", "set_value", "toggle", "select"]})
			return
	var viewport: Viewport = get_viewport()
	if uv_raw != null:
		if action != "click":
			_send_response({"error": "uv is only valid with action:\"click\""})
			return
		if not (uv_raw is Dictionary) or not (uv_raw as Dictionary).has("x") or not (uv_raw as Dictionary).has("y"):
			_send_response({"error": "uv must be an object {x, y} in [0,1) of the visible viewport"})
			return
		for raw_key in params.keys():
			var k: String = str(raw_key)
			if k != "action" and k != "uv":
				_send_response({"error": "Custom UI clicks take only action:\"click\" and uv:{x,y} (got extra key: %s)" % k})
				return
		var uv: Dictionary = uv_raw
		var ux: float = float(uv["x"])
		var uy: float = float(uv["y"])
		if ux < 0.0 or ux >= 1.0 or uy < 0.0 or uy >= 1.0:
			_send_response({"error": "uv.x and uv.y must be in [0, 1)"})
			return
		var rect: Rect2 = viewport.get_visible_rect()
		var point: Vector2 = rect.position + Vector2(ux, uy) * rect.size
		var motion: InputEventMouseMotion = InputEventMouseMotion.new()
		motion.position = point
		motion.global_position = point
		viewport.push_input(motion, true)
		var res_uv: Dictionary = _ui_click_deliver(point, "uv")
		res_uv["action"] = "click"
		res_uv["point"] = {"x": point.x, "y": point.y}
		_send_response(res_uv)
		return
	# 语义分支：把显式读到的键放进规范字典，避免未知键混入 _ui_run。
	var norm: Dictionary = {"action": action, "root_path": root_path, "exact": exact, "limit": limit, "visible_only": visible_only, "interactive_only": interactive_only}
	if type_filter != "":
		norm["type"] = type_filter
	if name_filter != "":
		norm["name"] = name_filter
	if node_path != "":
		norm["node_path"] = node_path
	if text_filter != "":
		norm["text"] = text_filter
	if value != null:
		norm["value"] = value
	if action != "list" and value == null and not (action == "click"):
		_send_response({"error": "ui action %s requires value (text/number/bool/label or index)" % action})
		return
	var result: Dictionary = _ui_run(norm)
	if result.has("point") and not result.has("error"):
		var info_ctrl: Variant = result.get("control", null)
		var delivered: Dictionary = _ui_click_deliver(result["point"], str(result.get("resolved_from", "node_path:Control")))
		delivered["action"] = "click"
		if info_ctrl is Dictionary:
			delivered["control"] = info_ctrl
		delivered["point"] = {"x": float(result["point"].x), "y": float(result["point"].y)}
		result = delivered
	_send_response(result)


# ══════════════════════════════════════════════════════════════════════════
# 事件录像（clip）：滚动帧缓存 + 触发前后帧 → 静音 MJPEG AVI
# ══════════════════════════════════════════════════════════════════════════

func _clip_disconnect_trigger() -> void:
	if _clip_source != null and is_instance_valid(_clip_source) and _clip_source_cb.is_valid():
		if _clip_source.is_connected(_clip_signal, _clip_source_cb):
			_clip_source.disconnect(_clip_signal, _clip_source_cb)
	_clip_source = null
	_clip_signal = ""
	_clip_source_cb = Callable()


func _clip_detach() -> void:
	if RenderingServer.frame_post_draw.is_connected(_clip_on_post_draw):
		RenderingServer.frame_post_draw.disconnect(_clip_on_post_draw)
	_clip_disconnect_trigger()


func _clip_clear_buffer() -> void:
	_clip_frames.clear()
	_clip_opts = {}
	_clip_state = "idle"
	_clip_failure = ""
	_clip_discarded = 0
	_clip_next_frame = 0
	_clip_trigger_us = 0
	_clip_trigger_frame = 0
	_clip_trigger_index = 0
	_clip_readbacks = 0
	_clip_cost_us = 0
	_clip_peak = {}


func _clip_cancel() -> void:
	_clip_detach()
	_clip_clear_buffer()


func _clip_status() -> Dictionary:
	if _clip_state == "idle":
		return {"success": true, "action": "status", "state": "idle"}
	var r: Dictionary = {
		"success": true, "action": "status", "state": _clip_state,
		"count": _clip_frames.size(), "readbacks": _clip_readbacks,
		"requested_pre": _clip_limit, "requested_post": _clip_post,
		"interval_frames": _clip_spacing,
		"mean_capture_us": int(float(_clip_cost_us) / float(maxi(_clip_readbacks, 1))),
	}
	if not _clip_peak.is_empty():
		r["peak_capture"] = _clip_peak
	if not _clip_frames.is_empty():
		var f: Dictionary = _clip_frames[0]
		r["width"] = int(f["width"])
		r["height"] = int(f["height"])
	if _clip_trigger_us > 0:
		r["trigger_frame"] = _clip_trigger_frame
		if _clip_state != "failed":
			r["trigger_index"] = _clip_trigger_index
			r["pre_frames"] = _clip_trigger_index
			r["post_frames"] = _clip_frames.size() - _clip_trigger_index
		else:
			r["pre_frames"] = 0
			r["post_frames"] = 0
		r["trigger_us"] = _clip_trigger_us
	if _clip_state == "failed":
		r["success"] = false
		r["error"] = _clip_failure
		r["discarded_frames"] = _clip_discarded
	return r


func _clip_fail(reason: String) -> void:
	_clip_detach()
	_clip_discarded = _clip_frames.size()
	_clip_frames.clear()
	_clip_state = "failed"
	_clip_failure = reason


func _clip_trigger() -> void:
	if _clip_state != "armed":
		return
	_clip_state = "triggered"
	_clip_trigger_us = Time.get_ticks_usec()
	_clip_trigger_frame = Engine.get_process_frames()
	_clip_trigger_index = _clip_frames.size()
	_clip_next_frame = 0
	_profile_record_event("clip", _clip_signal if _clip_signal != "" else "trigger")


func _clip_arm_signal(node_path: String, signal_name: String) -> String:
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null or not node.has_signal(signal_name):
		return "Unknown clip signal or node: %s.%s" % [node_path, signal_name]
	_clip_source = node
	_clip_signal = signal_name
	var cb: Callable = func(_a = null, _b = null, _c = null, _d = null):
		_clip_trigger()
	_clip_source_cb = cb
	if node.connect(signal_name, cb, CONNECT_ONE_SHOT) != OK:
		_clip_disconnect_trigger()
		return "Could not attach clip signal trigger"
	return ""


func _clip_frame_grab(opts: Dictionary) -> Dictionary:
	var image: Image = get_viewport().get_texture().get_image()
	if image == null or image.is_empty():
		return {"ok": false, "error": "No rendered viewport texture"}
	if opts.has("region"):
		var region: Dictionary = opts["region"]
		var area: Rect2i = Rect2i(int(region["x"]), int(region["y"]), int(region["width"]), int(region["height"]))
		if not Rect2i(Vector2i.ZERO, image.get_size()).encloses(area):
			return {"ok": false, "error": "Clip region is outside the rendered viewport"}
		image = image.get_region(area)
	var max_w: int = int(opts.get("max_width", 320))
	var max_h: int = int(opts.get("max_height", 360))
	var scale: float = minf(1.0, minf(float(max_w) / float(image.get_width()), float(max_h) / float(image.get_height())))
	if scale < 1.0:
		image.resize(maxi(1, roundi(float(image.get_width()) * scale)), maxi(1, roundi(float(image.get_height()) * scale)), Image.INTERPOLATE_BILINEAR)
	return {"ok": true, "image": image, "width": image.get_width(), "height": image.get_height()}


func _clip_on_post_draw() -> void:
	if _clip_state != "armed" and _clip_state != "triggered":
		return
	if Time.get_ticks_msec() >= _clip_deadline_ms:
		_clip_fail("Clip timed out before all frames were collected")
		return
	if _clip_state == "armed" and _clip_source != null and (not is_instance_valid(_clip_source) or not _clip_source.is_inside_tree()):
		_clip_fail("Clip signal source disappeared before the event")
		return
	if (_clip_state == "armed" and _clip_limit == 0) or Engine.get_process_frames() < _clip_next_frame:
		return
	var t0: int = Time.get_ticks_usec()
	var grabbed: Dictionary = _clip_frame_grab(_clip_opts)
	if not grabbed.get("ok", false):
		_clip_fail(str(grabbed.get("error", "Clip capture failed")))
		return
	var read_us: int = Time.get_ticks_usec() - t0
	var width: int = int(grabbed["width"])
	var height: int = int(grabbed["height"])
	if width * height * (_clip_limit + _clip_post) > 12582912:
		_clip_fail("Clip exceeds 12 megapixels. Reduce the frame count or resolution.")
		return
	if not _clip_frames.is_empty():
		var prev: Dictionary = _clip_frames[0]
		if int(prev["width"]) != width or int(prev["height"]) != height:
			_clip_fail("Viewport dimensions changed while capturing a clip")
			return
	_clip_readbacks += 1
	_clip_cost_us += read_us
	if _clip_peak.is_empty() or read_us > int(_clip_peak.get("total_us", 0)):
		_clip_peak = {"total_us": read_us, "frame": Engine.get_process_frames()}
	_clip_next_frame = Engine.get_process_frames() + _clip_spacing
	if _clip_state == "armed" and _clip_frames.size() == _clip_limit:
		_clip_frames.pop_front()
	_clip_frames.append({"image": grabbed["image"], "frame": Engine.get_process_frames(), "physics_frame": Engine.get_physics_frames(), "captured_us": Time.get_ticks_usec(), "width": width, "height": height})
	if _clip_state == "triggered" and _clip_frames.size() >= _clip_trigger_index + _clip_post:
		_clip_state = "ready"
		_clip_detach()


func _avi_chunk(id: String, data: PackedByteArray) -> PackedByteArray:
	var out: PackedByteArray = id.to_ascii_buffer().slice(0, 4)
	out.resize(8)
	out.encode_u32(4, data.size())
	out.append_array(data)
	if (data.size() & 1) == 1:
		out.append(0)
	return out


func _avi_list(id: String, parts: Array) -> PackedByteArray:
	var body: PackedByteArray = id.to_ascii_buffer().slice(0, 4)
	for part in parts:
		body.append_array(part)
	return _avi_chunk("LIST", body)


## 把一组 JPEG 封装成单视频流静音 RIFF AVI（MJPEG）。返回空数组表示参数/帧无效。
func _avi_mjpeg(frames: Array, width: int, height: int, fps: int) -> PackedByteArray:
	var count: int = frames.size()
	if count == 0 or count > 96 or fps < 1 or fps > 120 or width <= 0 or height <= 0 or width > 1280 or height > 1280:
		return PackedByteArray()
	var max_size: int = 0
	for f in frames:
		var jpg: PackedByteArray = f
		if jpg.size() < 4 or jpg[0] != 0xFF or jpg[1] != 0xD8 or jpg[jpg.size() - 2] != 0xFF or jpg[jpg.size() - 1] != 0xD9:
			return PackedByteArray()
		if jpg.size() > max_size:
			max_size = jpg.size()
	var main: PackedByteArray = PackedByteArray()
	main.resize(56)
	main.encode_u32(0, int(round(1000000.0 / float(fps))))
	main.encode_u32(4, (max_size + 8) * fps)
	main.encode_u32(12, 0x10)
	main.encode_u32(16, count)
	main.encode_u32(24, 1)
	main.encode_u32(28, max_size)
	main.encode_u32(32, width)
	main.encode_u32(36, height)
	var stream: PackedByteArray = "vidsMJPG".to_ascii_buffer()
	stream.resize(56)
	stream.encode_u32(20, 1)
	stream.encode_u32(24, fps)
	stream.encode_u32(32, count)
	stream.encode_u32(36, max_size)
	stream.encode_u32(40, 0xffffffff)
	stream.encode_u16(52, width)
	stream.encode_u16(54, height)
	var bitmap: PackedByteArray = PackedByteArray()
	bitmap.resize(40)
	bitmap.encode_u32(0, 40)
	bitmap.encode_s32(4, width)
	bitmap.encode_s32(8, height)
	bitmap.encode_u16(12, 1)
	bitmap.encode_u16(14, 24)
	var mjpg: PackedByteArray = "MJPG".to_ascii_buffer()
	for i in 4:
		bitmap[16 + i] = mjpg[i]
	bitmap.encode_u32(20, width * height * 3)
	var header: PackedByteArray = _avi_list("hdrl", [_avi_chunk("avih", main), _avi_list("strl", [_avi_chunk("strh", stream), _avi_chunk("strf", bitmap)])])
	var movi_parts: Array = []
	var index: PackedByteArray = PackedByteArray()
	index.resize(16 * count)
	var offset: int = 4
	for i in count:
		var jpeg: PackedByteArray = frames[i]
		var part: PackedByteArray = _avi_chunk("00dc", jpeg)
		movi_parts.append(part)
		var id_bytes: PackedByteArray = "00dc".to_ascii_buffer()
		for j in 4:
			index[16 * i + j] = id_bytes[j]
		index.encode_u32(16 * i + 4, 0x10)
		index.encode_u32(16 * i + 8, offset)
		index.encode_u32(16 * i + 12, jpeg.size())
		offset += part.size()
	var movi: PackedByteArray = _avi_list("movi", movi_parts)
	var body: PackedByteArray = "AVI ".to_ascii_buffer()
	body.append_array(header)
	body.append_array(movi)
	body.append_array(_avi_chunk("idx1", index))
	return _avi_chunk("RIFF", body)


## @note Record frames AROUND an event as a silent MJPEG AVI (rendered modes only). action:"arm" starts a rolling buffer of pre_frames (0-48, default 8) frames, capturing every interval_frames (1-120, default 2); trigger it automatically with node_path + signal_name (both or neither) or manually with action:"trigger"; post_frames (1-48, default 12) frames are then kept; prime:true waits until the pre-buffer is filled before returning. max_width/max_height (default 320x360) downscale, region crops; timeout_ms (default 15000) bounds arming. Buffer needs first: action:"status" reports state/count/readbacks/peak_capture; action:"save" (save_path .avi absolute or user://, must not exist; fps default 30; quality 0.1-1 default 0.85) encodes JPEG frames and writes the AVI (audio:false), then clears the buffer; action:"cancel" drops the buffer. A readback costs frame time: avoid recording during performance baselines.
func _cmd_clip(params: Dictionary) -> void:
	var action: String = str(params.get("action", "")).to_lower()
	var node_path: String = str(params.get("node_path", ""))
	var signal_name: String = str(params.get("signal_name", ""))
	var pre_frames: int = int(params.get("pre_frames", 8))
	var post_frames: int = int(params.get("post_frames", 12))
	var interval_frames: int = int(params.get("interval_frames", 2))
	var prime: bool = bool(params.get("prime", false))
	var timeout_ms: int = int(params.get("timeout_ms", 15000))
	var max_width: int = int(params.get("max_width", 320))
	var max_height: int = int(params.get("max_height", 360))
	var region_raw: Variant = params.get("region", null)
	var save_path: String = str(params.get("save_path", ""))
	var fps: int = int(params.get("fps", 30))
	var wait_ms: int = int(params.get("wait_ms", 3000))
	var quality: float = float(params.get("quality", 0.85))
	if action != "arm" and action != "trigger" and action != "status" and action != "save" and action != "cancel":
		_send_response({"error": "action is required: arm, trigger, status, save or cancel", "actions": ["arm", "trigger", "status", "save", "cancel"]})
		return
	match action:
		"status":
			_send_response(_clip_status())
			return
		"cancel":
			_clip_cancel()
			_send_response({"success": true, "action": "cancel", "state": "idle"})
			return
		"trigger":
			if _clip_state != "armed":
				_send_response({"error": "Arm a clip before triggering", "state": _clip_state})
				return
			_clip_disconnect_trigger()
			_clip_trigger()
			_send_response(_clip_status())
			return
		"arm":
			if _clip_state == "ready" or _clip_state == "armed" or _clip_state == "triggered":
				_send_response({"error": "Save or cancel the previous clip before arming another.", "state": _clip_state})
				return
			if DisplayServer.get_name() == "headless":
				_send_response({"error": "A clip needs rendering. Start the game without headless."})
				return
			if (node_path != "") != (signal_name != ""):
				_send_response({"error": "Signal trigger needs node_path and signal_name together"})
				return
			if pre_frames < 0 or pre_frames > 48:
				_send_response({"error": "pre_frames must be 0..48"})
				return
			if post_frames < 1 or post_frames > 48:
				_send_response({"error": "post_frames must be 1..48"})
				return
			if interval_frames < 1 or interval_frames > 120:
				_send_response({"error": "interval_frames must be 1..120"})
				return
			if timeout_ms < 100 or timeout_ms > 90000:
				_send_response({"error": "timeout_ms must be 100..90000"})
				return
			if max_width < 16 or max_width > 1280 or max_height < 16 or max_height > 720:
				_send_response({"error": "max_width must be 16..1280 and max_height 16..720"})
				return
			var opts: Dictionary = {"max_width": max_width, "max_height": max_height}
			if region_raw != null:
				if not (region_raw is Dictionary):
					_send_response({"error": "region must be an object {x, y, width, height}"})
					return
				var rd: Dictionary = region_raw
				var rx: int = int(rd.get("x", 0))
				var ry: int = int(rd.get("y", 0))
				var rw: int = int(rd.get("width", 0))
				var rh: int = int(rd.get("height", 0))
				if rx < 0 or ry < 0 or rw <= 0 or rh <= 0:
					_send_response({"error": "region needs x >= 0, y >= 0, width > 0, height > 0"})
					return
				opts["region"] = {"x": rx, "y": ry, "width": rw, "height": rh}
			_clip_cancel()
			_clip_opts = opts
			_clip_limit = pre_frames
			_clip_post = post_frames
			_clip_spacing = interval_frames
			_clip_deadline_ms = Time.get_ticks_msec() + timeout_ms
			if signal_name != "":
				var arm_err: String = _clip_arm_signal(node_path, signal_name)
				if arm_err != "":
					_clip_cancel()
					_send_response({"error": arm_err})
					return
			_clip_state = "armed"
			_clip_next_frame = 0
			RenderingServer.frame_post_draw.connect(_clip_on_post_draw)
			if prime:
				while _clip_state == "armed" and _clip_frames.size() < _clip_limit:
					await get_tree().process_frame
					if Time.get_ticks_msec() >= _clip_deadline_ms and _clip_state == "armed":
						_clip_fail("Clip timed out while priming the buffer")
			_send_response(_clip_status())
			return
		"save":
			if save_path == "":
				_send_response({"error": "save_path is required (a new .avi path, absolute OS path or user://)"})
				return
			if save_path.to_lower().ends_with(".png") or not save_path.to_lower().ends_with(".avi"):
				_send_response({"error": "save_path must end with .avi"})
				return
			if fps < 1 or fps > 120:
				_send_response({"error": "fps must be 1..120"})
				return
			if quality < 0.1 or quality > 1.0:
				_send_response({"error": "quality must be 0.1..1.0"})
				return
			if wait_ms < 0 or wait_ms > 30000:
				_send_response({"error": "wait_ms must be 0..30000"})
				return
			var deadline: int = Time.get_ticks_msec() + wait_ms
			while (_clip_state == "armed" or _clip_state == "triggered") and Time.get_ticks_msec() < deadline:
				await get_tree().process_frame
			if _clip_state == "failed":
				_send_response(_clip_status())
				return
			if _clip_state != "ready":
				_send_response({"success": false, "error": "Clip is not ready. Check status or trigger, then retry save.", "state": _clip_state, "count": _clip_frames.size()})
				return
			var prep: Dictionary = _prepare_output_path(save_path, "clip.avi", "save_path")
			if not prep.get("ok", false):
				_send_response(prep.get("payload", {"error": "invalid save_path"}))
				return
			var target_path: String = str(prep["target"])
			if FileAccess.file_exists(target_path):
				_send_response({"error": "Clip destination exists. Choose a new .avi file.", "path": save_path})
				return
			var status: Dictionary = _clip_status()
			var jpgs: Array = []
			var frame_meta: Array = []
			var enc_start: int = Time.get_ticks_usec()
			var qt: float = clampf(quality, 0.1, 1.0)
			for i in _clip_frames.size():
				var fr: Dictionary = _clip_frames[i]
				var img: Image = fr["image"]
				var jpg: PackedByteArray = img.save_jpg_to_buffer(qt)
				if jpg.is_empty():
					_send_response({"success": false, "error": "JPEG encoding failed for clip frame %d" % i})
					return
				jpgs.append(jpg)
				var rel_ms: float = 0.0
				if _clip_trigger_us > 0:
					rel_ms = float(int(fr["captured_us"]) - _clip_trigger_us) / 1000.0
				frame_meta.append({"index": i, "frame": int(fr["frame"]), "bytes": jpg.size(), "offset_ms": snappedf(rel_ms, 0.01)})
			var w: int = int(status.get("width", 0))
			var h: int = int(status.get("height", 0))
			var avi: PackedByteArray = _avi_mjpeg(jpgs, w, h, fps)
			if avi.is_empty():
				_send_response({"success": false, "error": "Could not assemble AVI (invalid JPEG size or frame parameters)"})
				return
			var file: FileAccess = FileAccess.open(target_path, FileAccess.WRITE)
			if file == null:
				_send_response({"success": false, "error": "Failed to open %s for writing (%s)" % [save_path, error_string(FileAccess.get_open_error())]})
				return
			file.store_buffer(avi)
			var werr: int = file.get_error()
			file.close()
			if werr != OK:
				_send_response({"success": false, "error": "Failed to write clip AVI (%s)" % error_string(werr)})
				return
			var metadata: Dictionary = status
			metadata["action"] = "save"
			metadata["state"] = "saved"
			metadata["path"] = save_path
			if str(prep["resolved"]) != "":
				metadata["resolved_path"] = str(prep["resolved"])
			if prep.get("dir_created", false):
				metadata["directory_created"] = true
			metadata["bytes"] = avi.size()
			metadata["format"] = "MJPEG AVI"
			metadata["audio"] = false
			metadata["fps"] = fps
			metadata["quality"] = qt
			metadata["frames"] = frame_meta
			metadata["encoding_us"] = Time.get_ticks_usec() - enc_start
			metadata["discarded_frames"] = _clip_discarded
			metadata.erase("requested_pre")
			metadata.erase("requested_post")
			metadata.erase("trigger_us")
			_clip_cancel()
			_send_response(metadata)
			return


func _exit_tree() -> void:
	if _freeze_active:
		_freeze_release(false)
	if _clip_state != "idle" or _clip_source != null or RenderingServer.frame_post_draw.is_connected(_clip_on_post_draw):
		_clip_cancel()
	_state_snapshots.clear()
	_tree_named_snapshots.clear()
	_profile_events = []
	_profile_track_events = false
	_profile_names.clear()
	for token in _event_watchers.keys():
		_watcher_finish(_event_watchers[token], str(token), "shutdown")
	_event_watchers.clear()
	_profile_active = false
	_tree_snapshots.clear()
	_ui_regions.clear()
	_clear_debug_draw()
	if _websocket != null:
		_websocket.close()
		_websocket = null
	if _client != null:
		_client.disconnect_from_host()
		_client = null
	if _server != null:
		_server.stop()
		_server = null
	print("McpInteractionServer: Stopped")
