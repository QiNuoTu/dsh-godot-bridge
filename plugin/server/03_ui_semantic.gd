## 领域模块：ui_semantic
extends "02_state.gd"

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


## @note Find and operate standard Godot Controls semantically. action:"list" (default) lists controls under root_path (default /root), visible only unless visible_only:false; interactive_only:true narrows to actionable ones (limit default 30, max 80). Filter by text (label/button text; exact:false allows case-insensitive substring), name (wildcard, case-insensitive), type (class/subclass) or node_path. To activate a unique control: click (verifies Godot's actual hover target first), set_text (LineEdit/TextEdit, emits text_changed), set_value (Range, numeric), toggle (toggle BaseButton, bool), select (OptionButton: item label or 0-based index). The payload key for set_text/set_value/toggle/select is `value` (not `text`); `text` only selects the target control — e.g. {"action":"set_text","text":"NameBox","value":"Hero"} or {"action":"select","name":"LevelSelect","value":"Hard"}. For a custom-drawn HUD without per-widget nodes use action:"click" with uv:{x,y} in [0,1) of the visible viewport (no other selector) — it injects a real click at that point. Returns {success, control:{path,type,text,center,visible,disabled,interactable,value?,checked?,options?}} or {error, matches:[...]} with candidates when no unique control matched. Custom HUDs can also register semantic regions via ui_regions.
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
		var needs_payload: String = "ui action %s requires `value` (string/number/bool/option label or index)" % action
		if text_filter != "":
			needs_payload = "ui action %s requires `value`, not `text` (got text but no value)" % action
		_send_response({
			"error": needs_payload,
			"action": action,
			"required_key": "value",
			"hint": "`text` only selects the target control; put the input text/value/bool/index in `value`.",
		})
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

