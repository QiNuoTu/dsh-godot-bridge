## 领域模块：capture_seq
extends "15_eval_script.gd"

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
	var smoothing_info: Dictionary = _apply_camera_smoothing_safe(params.get("reset_smoothing", null))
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
	for smoothing_key in smoothing_info.keys():
		payload[smoothing_key] = smoothing_info[smoothing_key]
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

