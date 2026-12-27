## 领域模块：dispatch_sequence
extends "19_render_env.gd"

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
		"wait_frames":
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


# --- Batch ---
## @note Runs each {command, params} item in order inside one request and returns {success, count, failed_count, failed_indices, results}; each result is that command's normal response plus its command name. The top-level success is false when any item has an error field or success:false (check failed_indices / failed_count instead of scanning every row); later items still run. Nested batch is rejected. Prefer commands=[...] on the godot_command tool, which calls this for you.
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
	var failed_indices: Array = []
	for ri in results.size():
		var rr: Variant = results[ri]
		if not (rr is Dictionary):
			continue
		var row: Dictionary = rr
		var row_err: Variant = row.get("error", null)
		var row_failed: bool = row_err != null and str(row_err) != ""
		if not row_failed and row.get("success", true) == false:
			row_failed = true
		if row_failed:
			failed_indices.append(ri)
	_send_response({
		"success": failed_indices.is_empty(),
		"count": results.size(),
		"failed_count": failed_indices.size(),
		"failed_indices": failed_indices,
		"results": results,
	})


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
			if step.has("store"):
				if not (step["store"] is String) or str(step["store"]).strip_edges() == "":
					return "store must be a non-empty variable name string"
				var store_name: String = str(step["store"])
				var store_ok: bool = _eval_is_ident_start(store_name[0])
				if store_ok:
					for si in range(1, store_name.length()):
						if not _eval_is_ident_char(store_name[si]):
							store_ok = false
							break
				if not store_ok:
					return "store must be a valid GDScript identifier (letters/digits/underscore, not starting with a digit), so assert/wait_until can reference it directly: %s" % store_name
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
##   {"eval": "return ...", "store": "name"} — run GDScript (same wrapper rules as eval; store must be a valid identifier); stores result in vars[name], usable directly in later assert/wait_until expressions
##   {"assert": "destroyed_panels >= 5", "base_path": "/root/Game", "message": "..."} — evaluate a GDScript expression (base = current_scene unless base_path) and record pass/fail with value; earlier eval `store` variables are available directly by name (e.g. {"assert": "hp > 0"}), and a missing method/property is reported as `method not found`/`property not found` with error_kind plus available_methods/available_properties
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
					var wu_ev: Dictionary = _eval_expression(wu_expr, wu_base_res["base"], vars)
					if not wu_ev.get("ok", false):
						wu_error = str(wu_ev.get("error", "expression error"))
						if wu_ev.has("hint"):
							entry["hint"] = wu_ev["hint"]
						for extra_wu in ["error_kind", "method", "property", "available_methods", "available_properties"]:
							if wu_ev.has(extra_wu):
								entry[extra_wu] = wu_ev[extra_wu]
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
					var a_ev: Dictionary = _eval_expression(a_expr, a_base_res["base"], vars)
					a_entry["value"] = a_ev.get("json", null)
					if not a_ev.get("ok", false):
						a_entry["error"] = str(a_ev.get("error", "expression error"))
						for extra_a in ["hint", "error_kind", "method", "property", "parameter_count", "available_methods", "available_properties"]:
							if a_ev.has(extra_a):
								a_entry[extra_a] = a_ev[extra_a]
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
				if a_entry.has("hint"):
					entry["hint"] = a_entry["hint"]
				if a_entry.has("error_kind"):
					entry["error_kind"] = a_entry["error_kind"]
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

