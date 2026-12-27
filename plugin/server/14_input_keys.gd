## 领域模块：input_keys
extends "13_freeze_frames_signals.gd"

## 把鼠标按键映射到 InputEventMouseMotion.button_mask，click / mouse_drag 共用。
func _mouse_button_mask_for(button: int) -> int:
	match button:
		MOUSE_BUTTON_LEFT:
			return MOUSE_BUTTON_MASK_LEFT
		MOUSE_BUTTON_RIGHT:
			return MOUSE_BUTTON_MASK_RIGHT
		MOUSE_BUTTON_MIDDLE:
			return MOUSE_BUTTON_MASK_MIDDLE
	return 0


# --- Click ---
## @note x/y are viewport pixels. Omit both to pass node_path (a Control clicks its on-screen centre; a Node3D clicks its unprojected global_position) or world_position {x,y,z}; 3D screen coordinates drift with camera/window size, so prefer these over guessing. click sends a complete physical-style click across successive frames: press at the point, a held mouse-motion event with button_mask set (so paint/draw tools that react to mouse motion while the button is held see the click), then release; the release is flushed before the response. Use mouse_drag when you need real travel or several motion steps (steps = number of motion events between press and release); click always emits one zero-distance held motion.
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
	var mask: int = _mouse_button_mask_for(button)

	# 完整的一次物理点击：press -> 按住状态下的 motion(button_mask) -> release。
	# 有些编辑器（如瓷砖绘制）只在按住时的鼠标移动事件里落笔，纯 press/release
	# 看起来就像没点到。补一条零位移的 held motion，与真实鼠标按下时的事件序列一致；
	# 每一段都 flush，并在 release 后等一帧，确保回包前按下/移动/松开都已送达。
	var press_event: InputEventMouseButton = InputEventMouseButton.new()
	press_event.position = pos
	press_event.global_position = pos
	press_event.button_index = button as MouseButton
	press_event.pressed = true
	press_event.button_mask = mask
	Input.parse_input_event(press_event)
	Input.flush_buffered_events()

	await get_tree().process_frame

	var held_motion: InputEventMouseMotion = InputEventMouseMotion.new()
	held_motion.position = pos
	held_motion.global_position = pos
	held_motion.relative = Vector2.ZERO
	held_motion.button_mask = mask
	Input.parse_input_event(held_motion)
	Input.flush_buffered_events()

	await get_tree().process_frame

	var release_event: InputEventMouseButton = InputEventMouseButton.new()
	release_event.position = pos
	release_event.global_position = pos
	release_event.button_index = button as MouseButton
	release_event.pressed = false
	release_event.button_mask = 0
	Input.parse_input_event(release_event)
	Input.flush_buffered_events()

	await get_tree().process_frame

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
	var mask: int = _mouse_button_mask_for(button)

	# Press at start position
	var press_event: InputEventMouseButton = InputEventMouseButton.new()
	press_event.position = from_pos
	press_event.global_position = from_pos
	press_event.button_index = button as MouseButton
	press_event.pressed = true
	press_event.button_mask = mask
	Input.parse_input_event(press_event)
	Input.flush_buffered_events()

	await get_tree().process_frame

	# Lerp position over steps frames
	for i in steps:
		await get_tree().process_frame
		var t: float = float(i + 1) / float(steps)
		var current_pos: Vector2 = from_pos.lerp(to_pos, t)
		var move_event: InputEventMouseMotion = InputEventMouseMotion.new()
		move_event.position = current_pos
		move_event.global_position = current_pos
		move_event.relative = (to_pos - from_pos) / float(steps)
		move_event.button_mask = mask
		Input.parse_input_event(move_event)
		Input.flush_buffered_events()

	# Release at end position
	var release_event: InputEventMouseButton = InputEventMouseButton.new()
	release_event.position = to_pos
	release_event.global_position = to_pos
	release_event.button_index = button as MouseButton
	release_event.pressed = false
	release_event.button_mask = 0
	Input.parse_input_event(release_event)
	Input.flush_buffered_events()

	await get_tree().process_frame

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

