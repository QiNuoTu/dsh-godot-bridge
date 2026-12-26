## 领域模块：event_capture
extends "16_capture_seq.gd"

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

