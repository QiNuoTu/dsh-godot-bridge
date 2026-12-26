## 领域模块：profile
extends "10_screenshot.gd"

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

