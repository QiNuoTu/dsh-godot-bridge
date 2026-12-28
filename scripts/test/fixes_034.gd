extends SceneTree

# 0.3.4 实机回归：不启动 TCP 服务，直接把 server 挂进 SceneTree 调用命令。
# 运行：GODOT_BRIDGE_NO_SERVER=1 godot --headless --path . --script res://scripts/test/fixes_034.gd
# 验证 eval 宽松预处理（:= on Variant、单行分号拆行）、严格模式保留、
# 持久 scratch 跨 eval 共享与清空、Camera2D 平滑检测/重置/提示字段。

var failures: int = 0


class GameScene extends Node:
	var hp: int = 7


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
	var scene := GameScene.new()
	scene.name = "Main"
	root.add_child(scene)
	current_scene = scene
	var cam := Camera2D.new()
	cam.name = "Cam"
	cam.position_smoothing_enabled = true
	cam.position_smoothing_speed = 5.0
	cam.position = Vector2(100, 100)
	scene.add_child(cam)
	cam.make_current()

	var server: Node = load("res://plugin/mcp_interaction_server.gd").new()
	server.name = "McpInteractionServer"
	root.add_child(server)

	# ---- eval 宽松预处理：Variant 上的 := 自动改为 = ----
	var ev: Dictionary = await call_cmd(server, "eval", {"code": "var d := {\"a\": 7}\nvar x := d.get(\"a\")\nreturn x"})
	check(ev.get("success", false) == true, "lenient eval with := on Variant succeeds: " + str(ev.get("error", "")))
	check(ev.get("result", 0) == 7, "lenient eval returns value: " + str(ev.get("result")))
	check(ev.get("auto_fixed", false) == true, "lenient eval reports auto_fixed")
	var fixes: Array = ev.get("auto_fixes", [])
	check(fixes.size() >= 1 and str(fixes[0]).contains(":="), "auto_fixes names := rewrite: " + str(fixes))

	# ---- eval 宽松预处理：单行 if 里 ';' 后语句拆到下一行，不再静默丢结果 ----
	ev = await call_cmd(server, "eval", {"code": "if self.hp < 0: return \"none\"; return \"other\""})
	check(ev.get("result", "") == "other", "lenient eval splits single-line if ';' returns intended value: " + str(ev.get("result")))
	check(ev.get("auto_fixed", false) == true, "single-line split reported as auto_fixed")
	check(str(ev.get("auto_fixed_code", "")).contains("return \"other\""), "auto_fixed_code shows split source: " + str(ev.get("auto_fixed_code")))
	check(not str(ev.get("auto_fixed_code", "")).contains(";"), "auto_fixed_code has no remaining ';'")

	# 字符串里的 := 与 ; 不被预处理破坏
	ev = await call_cmd(server, "eval", {"code": "var d := {\"a\": 1}\nvar label := \"x:=y\"\nvar v := d.get(\"a\")\nreturn [v, label]"})
	check(ev.get("result", []) == [1, "x:=y"], "string literal with := is preserved during rewrite: " + str(ev.get("result")))
	check(ev.get("auto_fixed", false) == true, "Variant := still rewrites when a string contains :=")
	ev = await call_cmd(server, "eval", {"code": "if self.hp < 0: return \"a;b\"; return \"other\""})
	check(ev.get("result", "") == "other" and str(ev.get("auto_fixed_code", "")).contains("\"a;b\""), "semicolon inside string literal is not split: " + str(ev.get("auto_fixed_code", "")))

	# ---- 严格模式仍保留旧拒绝 ----
	ev = await call_cmd(server, "eval", {"code": "if self.hp < 0: return \"none\"; return \"other\"", "lenient": false})
	check(ev.get("error_kind", "") == "single_line_compound", "lenient:false still rejects single-line compound: " + str(ev.get("error_kind")))

	# ---- 原本合法的代码不会乱改 ----
	ev = await call_cmd(server, "eval", {"code": "var n := 5\nreturn n + 1"})
	check(ev.get("result", 0) == 6, "valid original snippet still works")
	check(not ev.has("auto_fixed"), "valid original snippet is not flagged auto_fixed")

	# ---- 持久 scratch 跨 eval 共享 ----
	ev = await call_cmd(server, "eval", {"code": "scratch[\"step\"] = 3\nreturn scratch[\"step\"]"})
	check(ev.get("result", 0) == 3, "eval writes scratch: " + str(ev.get("result")))
	check(ev.get("scratch_keys", []).has("step"), "reply lists scratch_keys")
	ev = await call_cmd(server, "eval", {"code": "return scratch[\"step\"] * 2"})
	check(ev.get("result", 0) == 6, "scratch persists to next eval: " + str(ev.get("result")))
	ev = await call_cmd(server, "eval", {"code": "return scratch[\"hp\"] + scratch[\"step\"]", "scratch": {"hp": 10}})
	check(ev.get("result", 0) == 13, "scratch param merges before run: " + str(ev.get("result")))
	ev = await call_cmd(server, "eval", {"code": "return scratch.size()", "scratch_clear": true})
	check(ev.get("result", -1) == 0, "scratch_clear empties scratch: " + str(ev.get("result")))
	check(not ev.has("scratch_keys"), "empty scratch omits scratch_keys")
	ev = await call_cmd(server, "eval", {"code": "return 1", "scratch": "nope"})
	check(str(ev.get("error", "")).contains("scratch must be an object"), "non-object scratch rejected: " + str(ev.get("error")))

	# ---- 截图前 Camera2D 平滑处理（默认重置 / false 给提示） ----
	var active: Array = server._active_smoothing_cameras()
	check(active.size() == 1 and active[0] == cam, "detects active smoothed Camera2D")
	var info: Dictionary = server._apply_camera_smoothing_safe(null)
	check(info.get("camera_smoothing_reset", false) == true, "default resets smoothing")
	check(info.get("smoothing_cameras", []).has("/root/Main/Cam"), "reports reset camera path: " + str(info.get("smoothing_cameras")))
	var info_skip: Dictionary = server._apply_camera_smoothing_safe(false)
	check(not info_skip.has("camera_smoothing_reset"), "reset_smoothing:false does not reset")
	check(str(info_skip.get("camera_smoothing_hint", "")).contains("reset_smoothing()"), "false returns smoothing hint: " + str(info_skip.get("camera_smoothing_hint")))
	cam.position_smoothing_enabled = false
	var none: Dictionary = server._apply_camera_smoothing_safe(null)
	check(none.is_empty(), "no smoothing camera => no extra fields")

	if failures == 0:
		print("FIXES_034_RESULT: PASS")
	else:
		print("FIXES_034_RESULT: FAIL (failures=" + str(failures) + ")")
	quit(1 if failures > 0 else 0)
