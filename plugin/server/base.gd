## 模块根类：持有全部信号、常量、成员变量与网络回包/编码等基础辅助。
## 由 mcp_interaction_server.gd 通过继承链自动挂载，不要单独实例化。
extends Node

## 任意 UI 区域被激活（语义 click / invoke）时发出，参数为区域 id 与区域副本。
signal ui_region_activated(id: String, region: Dictionary)


const DEFAULT_PORT: int = 9090


const BUSY_TIMEOUT: float = 120.0


const EVAL_DEBUGGER_REFUSAL: String = "eval is disabled because this instance runs with the local debugger (-d); use godot_run_headless --script, or start without debug"


# ── 截图表 / 序列里的异步编码任务 ─────────────────────────────────────────
# 每帧的 worker 任务数上限；超过就同步等最旧的完成（阻塞主线程但不丢帧序）。
const CAPTURE_MAX_PENDING: int = 12


# ── eval 编译槽复用（每次新建 GDScript 并 reload 会累计脚本引用） ────────────
const EVAL_MAX_SLOTS: int = 96


const EVAL_HEADER: String = "extends Node\n\nvar __eval_scene: Node = null\n\nvar scratch: Dictionary = {}\n\nfunc execute():\n\tvar __result = null\n\t__result = await _run()\n\treturn __result\n\nfunc _run():\n"


const FREEZE_MODES: Array = ["inherit", "pausable", "when_paused", "always", "disabled"]


const COND_SAFE_INT: int = 9007199254740991


const WIRE_SAFE_INT: int = 9007199254740991


const COND_OPS: Array = ["eq", "ne", "gt", "gte", "lt", "lte", "between", "contains", "changed", "approx"]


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
	"capture_sequence": ["columns", "compare", "count", "every", "format", "frames", "height", "interval", "layout", "max_height", "max_width", "physics", "pixel_tolerance", "prefix", "quality", "region", "reset_smoothing", "save_dir", "scale", "sheet_path", "step", "width"],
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
	"eval": ["code", "lenient", "scratch", "scratch_clear"],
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
	"screenshot": ["async", "compare_to", "format", "height", "max_height", "max_width", "pixel_tolerance", "probes", "quality", "region", "reset_smoothing", "return_image", "save_path", "scale", "width"],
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
	"viewport": ["action", "height", "msaa", "name", "node_path", "parent_path", "transparent_bg", "width"],
	"wait": ["frame_type", "frames", "physics", "wait_frames"],
	"wait_for": ["exists", "frame_type", "freeze", "max", "min", "node_path", "op", "path", "pause_on_match", "property", "relative_tolerance", "stable_frames", "timeout_ms", "token", "tolerance", "value"],
	"wait_frames": ["frame_type", "frames", "physics", "wait_frames"],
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


# ══════════════════════════════════════════════════════════════════════════
# 属性快照（state）——保存/对比/恢复少量显式属性
# ══════════════════════════════════════════════════════════════════════════
const STATE_ALLOWED: Array = [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_VECTOR2, TYPE_VECTOR2I, TYPE_VECTOR3, TYPE_VECTOR3I, TYPE_COLOR, TYPE_QUATERNION, TYPE_RECT2, TYPE_TRANSFORM2D, TYPE_TRANSFORM3D]


const STATE_RESERVED: Array = ["name", "owner", "script", "process_mode", "scene_file_path", "unique_name_in_owner", "process_thread_group", "process_thread_group_order", "process_thread_messages", "multiplayer"]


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


var _port: int = DEFAULT_PORT


var _token: String = ""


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


# ── 会话统计 / 优雅退出 ─────────────────────────────────────────────────────
# 只服务端自己维护的最小运行统计：quit 回执与退出报告里的「平均帧率 / 运行
# 时长 / 帧数」不需要调用方再发一轮 get_performance。
var _session_start_usec: int = 0


var _session_last_usec: int = 0


var _session_frames: int = 0


var _quitting: bool = false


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


var _eval_pool: Array = []


## eval 的持久 scratch 字典：每次 eval 都挂在包装节点上（按引用共享），
## 用户代码里直接读写 `scratch["key"]`，跨 eval 保留；新实例自动清空。
var _eval_scratch: Dictionary = {}


# --- Debug Draw ---
var _debug_draw_node: Node = null


var _debug_meshes: Array = []


var _websocket: WebSocketPeer = null


## NavigationRegion3D.bake_finished 的落点。
##
## 不能用局部变量 + lambda：GDScript 的 lambda 按**值**捕获外层局部变量，
## 在回调里赋值改不到外面那份，循环会一直等到帧数上限才发现结果。
var _nav_bake_done: bool = false


var _canvas_draw_node: Node2D = null


var _draw_commands: Array = []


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


func _file_size(path: String) -> int:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return -1
	var n: int = int(f.get_length())
	return n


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


# ══════════════════════════════════════════════════════════════════════════
# 表达式求值 / 事件触发捕获 / 自动化测试序列
# ══════════════════════════════════════════════════════════════════════════
func _trim_trailing_slash(value: String) -> String:
	var out: String = value
	while out.length() > 1 and out.ends_with("/"):
		out = out.substr(0, out.length() - 1)
	return out

