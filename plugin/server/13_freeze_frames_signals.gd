## 领域模块：freeze_frames_signals
extends "12_clip.gd"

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


func _signal_arg_count(node: Object, signal_name: String) -> int:
	for sig in node.get_signal_list():
		if str(sig.get("name", "")) == signal_name:
			var args: Variant = sig.get("args", [])
			if args is Array:
				return (args as Array).size()
			return 0
	return 0

