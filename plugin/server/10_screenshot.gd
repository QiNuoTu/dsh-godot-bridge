## 领域模块：screenshot
extends "09_system_net.gd"

# --- Screenshot ---
## @note Pass save_path (absolute OS path or user://) to have the game write the image and return its path; missing parent directories are created. CAMERA SMOOTHING: reset_smoothing (default true) calls reset_smoothing() on the active Camera2D when position/rotation smoothing is enabled before the frame is captured, so teleporting the player/camera does not yield a lagged frame; the reply flags camera_smoothing_reset:true (pass reset_smoothing:false to skip and get camera_smoothing_hint instead). The godot_screenshot tool now defaults to disk-only output: it fills in a save_path (under <workspace>/.godot-bridge/shots/ when omitted) and return_image:false, returning only { success, path, width, height, format, bytes } with no base64/inline image; pass return_image:true explicitly to read the saved file back and attach an inline image block (max_width/max_height bound that image). Raw command calls without save_path still come back as base64 in data; return_image:false suppresses base64 and tells the plugin not to read the file back for inline display (requires save_path) — use it when a screenshot only needs to exist on disk. format: "png" (default) or "jpg"/"jpeg"; quality: 1-100 for jpg; region: {x, y, width, height} crops; width/height resize (one side keeps aspect), or scale: 0.5 etc.; async (default true) encodes/writes on a worker thread so the game keeps rendering instead of stalling the main thread. Captures at the end of the current rendered frame (no extra frozen frame). probes:[{x,y},...] (max 24) reads RGBA8 pixels from the source viewport image BEFORE crop/resize and returns probes:[{x,y,rgba:[r,g,b,a]}]. compare_to:"C:/path/ref.png" compares this capture against an earlier PNG/JPG and returns comparison:{changed_pixels, changed_ratio, mean_channel_delta, max_channel_delta}; pixel_tolerance (0-255, default 0) is the per-channel threshold above which a pixel counts as changed. With region, a full-viewport reference of the same source size is cropped to the same rectangle automatically.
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
	var smoothing_info: Dictionary = _apply_camera_smoothing_safe(params.get("reset_smoothing", null))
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
	for smoothing_key in smoothing_info.keys():
		payload[smoothing_key] = smoothing_info[smoothing_key]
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
			payload["note"] = "Save_path was given, so the PNG/JPEG is on disk; return_image:true was requested explicitly, so the plugin reads it back for inline display. Omit return_image (default false) for a path-only lightweight result."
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


## 等待当前帧渲染完成（headless 没有渲染帧信号，退回 process_frame）。
func _await_rendered_frame() -> void:
	if DisplayServer.get_name() == "headless":
		await get_tree().process_frame
	else:
		await RenderingServer.frame_post_draw


## 当前 viewport 上启用了位置/旋转平滑的 Camera2D 列表（通常 0 或 1 个）。
func _active_smoothing_cameras() -> Array:
	var cams: Array = []
	var vp: Viewport = get_viewport()
	if vp == null:
		return cams
	var cam: Camera2D = vp.get_camera_2d()
	if cam != null and (cam.position_smoothing_enabled or cam.rotation_smoothing_enabled):
		cams.append(cam)
	return cams


## 截图前处理相机平滑：默认重置，避免“瞬移玩家/相机后立刻截图”拿到滞后的平滑位置。
## reset_smoothing:false 时不改动相机，只回 camera_smoothing_hint 提醒调用 reset_smoothing()。
func _apply_camera_smoothing_safe(reset_raw: Variant = null) -> Dictionary:
	var cams: Array = _active_smoothing_cameras()
	if cams.is_empty():
		return {}
	var do_reset: bool = true if reset_raw == null else bool(reset_raw)
	var paths: Array = []
	for cam in cams:
		paths.append(str(cam.get_path()))
	if do_reset:
		for cam in cams:
			cam.reset_smoothing()
		return {"camera_smoothing_reset": true, "smoothing_cameras": paths}
	return {
		"camera_smoothing_hint": "Camera2D smoothing was active (position_smoothing_enabled/rotation_smoothing_enabled); the capture may lag behind a teleported camera. Pass reset_smoothing:true (default) or call cam.reset_smoothing() before capturing.",
		"smoothing_cameras": paths,
	}
