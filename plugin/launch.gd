extends SceneTree
## 非侵入启动器：从工程外部以 --script 运行，不修改 project.godot，也不往
## 工程里写 autoload。先确保根下挂载的是本次插件随包的最新交互服务器脚本
## （旧 autoload 若存在则同步替换，避免端口/协议漂移），再切到目标场景，
## 场景就绪后打印 GODOTTCP_READY 供插件确认。

func _initialize() -> void:
	_start.call_deferred()


func _start() -> void:
	var server_path: String = OS.get_environment("GODOT_BRIDGE_SERVER")
	if server_path.is_empty():
		var here: String = get_script().resource_path.get_base_dir()
		server_path = here.path_join("mcp_interaction_server.gd")
	var scene: String = OS.get_environment("GODOT_BRIDGE_SCENE")
	if scene.is_empty():
		scene = str(ProjectSettings.get_setting("application/run/main_scene", ""))
	if scene.is_empty():
		printerr("GodotBridge: no main scene. Pass scene or set application/run/main_scene.")
		quit(2)
		return
	var existing: Node = root.get_node_or_null("McpInteractionServer")
	if existing != null:
		var existing_script: Script = existing.get_script()
		if existing_script == null or existing_script.resource_path != server_path:
			# 旧工程里可能有早期插件写入的 res://autoload/mcp_interaction_server.gd。
			# 本次启动必须跑随包最新实现；旧节点同步释放（_exit_tree 停止监听）后
			# 再挂新脚本，不修改磁盘上的 project.godot。
			existing.free()
			existing = null
	if existing == null:
		var script: GDScript = load(server_path) as GDScript
		if script == null or not script.can_instantiate():
			printerr("GodotBridge: bridge script failed to load: ", server_path)
			quit(2)
			return
		var service: Node = script.new()
		service.name = "McpInteractionServer"
		root.add_child(service)
	var err: int = change_scene_to_file(scene)
	if err != OK:
		printerr("GodotBridge: could not start ", scene, " (", error_string(err), ")")
		quit(2)
		return
	await scene_changed
	print("GODOTTCP_READY ", OS.get_process_id())
