extends SceneTree

# 0.3.2 实机回归：不启动 TCP 服务，直接把 server 挂进 SceneTree 调用命令。
# 运行：GODOT_BRIDGE_NO_SERVER=1 godot --headless --path . --script res://scripts/test/fixes_032.gd

var failures: int = 0

class GameScene extends Node:
	var hp: int = 7
	func alive() -> bool:
		return hp > 0
	func double_hp(a: int) -> int:
		return a * 2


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
	var child := Node.new()
	child.name = "Child"
	scene.add_child(child)
	var cpu2 := CPUParticles2D.new()
	cpu2.name = "Cpu2"
	scene.add_child(cpu2)
	var cpu3 := CPUParticles3D.new()
	cpu3.name = "Cpu3"
	scene.add_child(cpu3)
	var line := LineEdit.new()
	line.name = "NameBox"
	scene.add_child(line)

	var server: Node = load("res://plugin/mcp_interaction_server.gd").new()
	server.name = "McpInteractionServer"
	root.add_child(server)

	# ---- eval: $Path / self / bare get_node resolve against current_scene ----
	var ev: Dictionary = await call_cmd(server, "eval", {"code": "return [$Child.name, self.hp, get_node(\"Child\").name, self.get_node(\"Child\").name, get_tree().current_scene.name]"})
	check(ev.get("success", false) == true, "eval context result succeeds")
	check(ev.get("result", []) == ["Child", 7, "Child", "Child", "Main"], "eval $Path/self/get_node target current_scene: " + str(ev.get("result")))
	ev = await call_cmd(server, "eval", {"code": "return [self.alive(), self.double_hp(self.hp), $Child.get_path()]"})
	check(ev.get("result", []) == [true, 14, "/root/Main/Child"], "eval scene methods and $Path.get_path(): " + str(ev.get("result")))
	ev = await call_cmd(server, "eval", {"code": "return get_tree().root.get_node(\"/root/Main/Child\").name"})
	check(ev.get("result", "") == "Child", "eval absolute get_tree path still works")

	# ---- eval: single-line if + ';' returns explicit error instead of silent null ----
	ev = await call_cmd(server, "eval", {"code": "if self.hp < 0: return \"none\"; return \"other\"", "lenient": false})
	check(ev.get("error_kind", "") == "single_line_compound", "eval rejects single-line if with ';': " + str(ev.get("error")))
	check(str(ev.get("error", "")).contains("line 1"), "inline error names the offending line")
	check(str(ev.get("eval_fix", "")).contains("ternary"), "inline error gives split/ternary fix")
	ev = await call_cmd(server, "eval", {"code": "if self.hp < 0:\n\treturn \"none\"\nreturn \"other\""})
	check(ev.get("result", "") == "other", "eval multi-line if works: " + str(ev.get("result")))
	ev = await call_cmd(server, "eval", {"code": "return \"none\" if self.hp < 0 else \"other\""})
	check(ev.get("result", "") == "other", "eval ternary works")
	ev = await call_cmd(server, "eval", {"code": "if self.hp > 0: return \"yes\"  # ; in comment is fine"})
	check(ev.get("result", "") == "yes", "single-line if without extra ';' statement still works")

	# ---- run_sequence: stored vars usable in assert, rich missing-method error ----
	var seq: Dictionary = await call_cmd(server, "run_sequence", {"steps": [
		{"eval": "return self.hp", "store": "hp"},
		{"eval": "return \"Child\"", "store": "child_name"},
		{"assert": "hp == 7 and child_name == \"Child\" and alive()", "message": "stored vars in assert"},
		{"assert": "m_score_delta_ok(hp)"},
		{"wait_frames": 2},
	]})
	check(seq.get("success", true) == false, "sequence with a failed assertion is success:false")
	var assertions: Array = seq.get("assertions", [])
	check(assertions.size() == 2, "sequence ran two assertions")
	if assertions.size() == 2:
		check(assertions[0].get("passed", false) == true, "assert can read stored vars directly by name")
		var bad: Dictionary = assertions[1]
		check(bad.get("passed", true) == false, "missing method assertion fails")
		var err: String = str(bad.get("error", ""))
		check(err.contains("method not found") and err.contains("m_score_delta_ok"), "missing method error says method not found: " + err)
		check(err.contains("Node 'Main'"), "missing method error names the base node: " + err)
		check(bad.get("error_kind", "") == "method_not_found", "missing method error_kind field")
		check(bad.get("available_methods", []).has("alive"), "missing method error lists available_methods")
	var shadow_seq: Dictionary = await call_cmd(server, "run_sequence", {"steps": [
		{"eval": "return 99", "store": "hp"},
		{"wait_until": "hp == 99", "timeout_frames": 1},
		{"assert": "hp == 99"},
	]})
	check(shadow_seq.get("success", false) == true, "stored var shadows base property with same name in assert/wait_until: " + str(shadow_seq.get("assertions")))
	var bad_store: Dictionary = await call_cmd(server, "run_sequence", {"steps": [{"eval": "return 1", "store": "bad-name"}]})
	check(str(bad_store.get("error", "")).contains("valid GDScript identifier"), "invalid store name is rejected early")

	# ---- batch: wait_frames alias + overall success reflects failures ----
	var batch: Dictionary = await call_cmd(server, "batch", {"commands": [
		{"command": "wait_frames", "params": {"frames": 1}},
		{"command": "get_property", "params": {"node_path": "/root/Main", "property": "hp"}},
	]})
	check(batch.get("success", false) == true, "batch of successful commands stays success:true")
	check(batch.get("results", []).size() == 2 and batch["results"][0].get("waited_frames", 0) == 1, "wait_frames works as a batch command: " + str(batch.get("results", [{}])[0]))
	check(batch.get("results", [{}, {}])[1].get("value", 0) == 7, "batch get_property returns hp")
	batch = await call_cmd(server, "batch", {"commands": [
		{"command": "wait_frames", "params": {"frames": 1}},
		{"command": "m_score_delta_ok", "params": {}},
		{"command": "wait", "params": {"wait_frames": 1}},
	]})
	check(batch.get("success", true) == false, "batch overall success:false when one row errors")
	check(batch.get("failed_count", 0) == 1, "batch reports failed_count")
	check(batch.get("failed_indices", []) == [1], "batch reports failed_indices: " + str(batch.get("failed_indices")))
	check(batch.get("results", []).size() == 3, "batch still returned every row")
	var wait_alias: Dictionary = await call_cmd(server, "wait", {"wait_frames": 1})
	check(wait_alias.get("waited_frames", 0) == 1, "wait accepts wait_frames param")

	# ---- set_particles: CPUParticles2D / CPUParticles3D ----
	var sp: Dictionary = await call_cmd(server, "set_particles", {
		"node_path": "/root/Main/Cpu2",
		"emitting": true,
		"amount": 12,
		"lifetime": 2.0,
		"process_material": {
			"direction": {"x": 1, "y": 0},
			"gravity": {"x": 0, "y": 100},
			"spread": 30.0,
			"initial_velocity_min": 10.0,
			"initial_velocity_max": 20.0,
			"color": {"r": 1, "g": 0, "b": 0, "a": 1},
			"scale_min": 0.5,
			"scale_max": 2.0,
		},
	})
	check(sp.get("success", false) == true, "set_particles accepts CPUParticles2D: " + str(sp.get("error", "")))
	check(sp.get("particles", "") == "cpu" and sp.get("class", "") == "CPUParticles2D", "set_particles reports CPU class: " + str(sp.get("class", "")))
	check(cpu2.emitting == true and cpu2.amount == 12 and cpu2.lifetime == 2.0, "set_particles sets common CPU properties")
	check(cpu2.direction == Vector2(1, 0) and cpu2.gravity == Vector2(0, 100), "set_particles sets CPU2D direction/gravity: " + str(cpu2.direction) + " " + str(cpu2.gravity))
	check(cpu2.spread == 30.0 and cpu2.initial_velocity_min == 10.0 and cpu2.initial_velocity_max == 20.0, "set_particles sets CPU2D spread/velocity")
	check(cpu2.color == Color(1, 0, 0, 1) and cpu2.scale_amount_min == 0.5 and cpu2.scale_amount_max == 2.0, "set_particles sets CPU2D color/scale")
	var sp3: Dictionary = await call_cmd(server, "set_particles", {
		"node_path": "/root/Main/Cpu3",
		"emitting": true,
		"direction": {"x": 0, "y": 1, "z": 0},
		"gravity": {"x": 0, "y": -20, "z": 0},
		"color": {"r": 0, "g": 1, "b": 0, "a": 1},
		"scale_min": 1.5,
	})
	check(sp3.get("success", false) == true and sp3.get("class", "") == "CPUParticles3D", "set_particles accepts CPUParticles3D and top-level keys")
	check(cpu3.direction == Vector3(0, 1, 0) and cpu3.gravity == Vector3(0, -20, 0) and cpu3.color == Color(0, 1, 0, 1) and cpu3.scale_amount_min == 1.5, "set_particles applies top-level keys to CPU3D")
	var bad_sp: Dictionary = await call_cmd(server, "set_particles", {"node_path": "/root/Main/Child", "emitting": true})
	check(str(bad_sp.get("error", "")).contains("not a particles node") and str(bad_sp.get("hint", "")).contains("CPUParticles2D"), "set_particles unsupported node error lists supported classes")

	# ---- ui: text without value gets a value-not-text error ----
	var ui: Dictionary = await call_cmd(server, "ui", {"action": "set_text", "node_path": "/root/Main/NameBox", "text": "hero"})
	check(str(ui.get("error", "")).contains("`value`, not `text`") and ui.get("required_key", "") == "value", "ui set_text without value points at value not text: " + str(ui.get("error")))
	ui = await call_cmd(server, "ui", {"action": "set_text", "node_path": "/root/Main/NameBox", "value": "hero"})
	check(ui.get("success", false) == true and line.text == "hero", "ui set_text uses value key")

	# ---- spawn_node: unnamed spawn carries naming guidance ----
	var sp_auto: Dictionary = await call_cmd(server, "spawn_node", {"type": "Node2D", "parent_path": "/root/Main"})
	check(str(sp_auto.get("note", "")).contains("auto-generated"), "unnamed spawn_node warns about auto-generated name")
	var sp_named: Dictionary = await call_cmd(server, "spawn_node", {"type": "Node2D", "name": "KeyNode", "parent_path": "/root/Main"})
	check(sp_named.get("success", false) == true and sp_named.get("name", "") == "KeyNode" and not sp_named.has("note"), "named spawn_node has stable name and no warning")

	server.queue_free()
	await process_frame
	print("RESULT: %s (failures=%d)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)
