## 领域模块：clip
extends "11_profile.gd"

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

