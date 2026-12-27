extends SceneTree

# 0.3.3 实机回归：不启动 TCP 服务，直接把 server 挂进 SceneTree 调用命令。
# 运行：GODOT_BRIDGE_NO_SERVER=1 godot --headless --path . --script res://scripts/test/fixes_033.gd
# 验证 click 发送完整的 press -> held motion(button_mask) -> release，
# 模拟只在按住后的鼠标移动里落笔的编辑器（如房间瓷砖绘制），press/release 本身不会触发绘制。

var failures: int = 0


class PaintSpy extends Node:
	var events: Array = []
	var held: bool = false
	var painted: int = 0

	func _input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb: InputEventMouseButton = event
			var kind: String = "press" if mb.pressed else "release"
			events.append(kind + ":" + str(mb.button_index))
			if mb.button_index == MOUSE_BUTTON_LEFT:
				held = mb.pressed
		elif event is InputEventMouseMotion:
			var mm: InputEventMouseMotion = event
			if held and (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
				painted += 1
				events.append("paint_motion")


func check(cond: bool, label: String) -> void:
	if cond:
		print("PASS: " + label)
	else:
		failures += 1
		print("FAIL: " + label)


func call_cmd(server: Node, command: String, params: Dictionary) -> Dictionary:
	server._current_command = command
	server._batch_depth = 1
	server._batch_results = []
	server._unknown_keys = []
	await server._dispatch_command(command, params)
	server._batch_depth = 0
	var got: Dictionary = {}
	if not server._batch_results.is_empty():
		got = server._batch_results[0]
	server._batch_results = []
	server._unknown_keys = []
	return got


func _init() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	var spy := PaintSpy.new()
	spy.name = "PaintSpy"
	root.add_child(spy)
	var server: Node = load("res://plugin/mcp_interaction_server.gd").new()
	server.name = "McpInteractionServer"
	root.add_child(server)

	# ---- click: press -> held motion -> release，回复前 release 已送达 ----
	var res: Dictionary = await call_cmd(server, "click", {"x": 40, "y": 60})
	check(res.get("success", false) == true, "click succeeds")
	check(spy.painted >= 1, "click produces a held mouse motion that paints: painted=" + str(spy.painted))
	check(spy.events == ["press:1", "paint_motion", "release:1"], "click event order is press -> paint_motion -> release: " + str(spy.events))
	check(spy.held == false, "release is delivered before click response returns")

	# ---- 1px mouse_drag 与 click 行为一致 ----
	spy.events.clear()
	spy.painted = 0
	spy.held = false
	var drag: Dictionary = await call_cmd(server, "mouse_drag", {"from_x": 40, "from_y": 60, "to_x": 41, "to_y": 60, "steps": 2})
	check(drag.get("success", false) == true, "1px mouse_drag succeeds")
	check(spy.painted >= 2, "mouse_drag sends held motions: painted=" + str(spy.painted))
	check(spy.events.size() == 4 and spy.events[0] == "press:1" and spy.events[3] == "release:1", "mouse_drag order press -> motions -> release: " + str(spy.events))
	check(spy.held == false, "mouse_drag release delivered")

	# ---- 右键 click 的 mask 也正确（不误用左键 mask） ----
	spy.events.clear()
	spy.painted = 0
	spy.held = false
	var right: Dictionary = await call_cmd(server, "click", {"x": 10, "y": 10, "button": MOUSE_BUTTON_RIGHT})
	check(right.get("success", false) == true, "right click succeeds")
	check(spy.events == ["press:2", "release:2"], "right click is press+release without left-button paint motion: " + str(spy.events))

	print("FIXES_033_RESULT: " + ("PASS" if failures == 0 else "FAIL " + str(failures)))
	quit(failures)
