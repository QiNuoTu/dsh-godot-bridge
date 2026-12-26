extends "server/20_dispatch_sequence.gd"

# MCP Interaction Server — TCP server for game interaction (modular entry).
# 领域实现拆分到 server/*.gd（基类继承链），本文件仅保留生命周期与 TCP 事件循环入口。


func _ready() -> void:
	# headless 批处理（godot_run_headless / validate_script / 导出）不需要交互
	# 服务器；在这里起监听只会往 stderr 刷 "Failed to listen on port 9090"
	# （上一次运行的实例可能还占着端口）。插件以 headless 方式拉起 Godot 时
	# 会注入 GODOT_BRIDGE_NO_SERVER=1。
	if OS.get_environment("GODOT_BRIDGE_NO_SERVER") == "1":
		set_process(false)
		set_physics_process(false)
		return
	# Ensure MCP server keeps processing even when game is paused
	process_mode = Node.PROCESS_MODE_ALWAYS
	_session_start_usec = Time.get_ticks_usec()
	_session_last_usec = _session_start_usec
	_init_key_map()
	# Detect the local debugger from the process command line. Godot accepts
	# both the short and the long form; either one enables the debugger.
	_local_debugger = is_local_debugger(OS.get_cmdline_args())
	# Port and ownership token are injected by the godot-bridge plugin when it
	# spawns this process (GODOT_BRIDGE_PORT / GODOT_BRIDGE_TOKEN). A plain
	# editor-launched run gets neither and stays on 9090 with an empty token,
	# which is how the plugin tells its own instances apart from user-started
	# ones (see get_instance_info).
	var env_port: String = OS.get_environment("GODOT_BRIDGE_PORT")
	if env_port != "":
		var parsed: int = int(env_port)
		if parsed > 0 and parsed <= 65535:
			_port = parsed
	_token = OS.get_environment("GODOT_BRIDGE_TOKEN")
	_server = TCPServer.new()
	var err: int = _server.listen(_port, "127.0.0.1")
	if err != OK:
		push_error("McpInteractionServer: Failed to listen on port %d, error: %d" % [_port, err])
		return
	print("McpInteractionServer: Listening on 127.0.0.1:%d" % _port)


func _process(_delta: float) -> void:
	if _server == null:
		return
	_frame_counter += 1
	_update_session_stats()
	_profile_on_process()
	_event_watchers_on_process()
	_reap_waiters()

	# Safety timeout: force-reset _busy if it's been stuck too long
	if _busy and _busy_since > 0.0:
		var elapsed: float = Time.get_ticks_msec() / 1000.0 - _busy_since
		if elapsed > BUSY_TIMEOUT:
			push_warning("McpInteractionServer: _busy flag stuck for %.1fs, force-resetting" % elapsed)
			_busy = false
			_busy_since = 0.0
			_current_id = null

	# Accept new connections
	if _server.is_connection_available():
		var new_client: StreamPeerTCP = _server.take_connection()
		if new_client != null:
			if _client != null:
				_client.disconnect_from_host()
			_client = new_client
			_buffer = ""
			print("McpInteractionServer: Client connected")

	# Read data from client
	if _client == null:
		return

	_client.poll()
	var status: int = _client.get_status()
	if status == StreamPeerTCP.STATUS_ERROR or status == StreamPeerTCP.STATUS_NONE:
		print("McpInteractionServer: Client disconnected")
		_client = null
		_buffer = ""
		_busy = false
		_busy_since = 0.0
		_current_id = null
		return

	if status != StreamPeerTCP.STATUS_CONNECTED:
		return

	var available: int = _client.get_available_bytes()
	if available > 0:
		var data: Array = _client.get_data(available)
		if data[0] == OK:
			var bytes: PackedByteArray = data[1]
			_buffer += bytes.get_string_from_utf8()

			# Process complete lines (newline-delimited JSON)
			while _buffer.find("\n") >= 0:
				var newline_pos: int = _buffer.find("\n")
				var line: String = _buffer.substr(0, newline_pos).strip_edges()
				_buffer = _buffer.substr(newline_pos + 1)
				if line.length() > 0:
					_handle_command(line)


func _physics_process(_delta: float) -> void:
	if _server == null:
		return
	_event_watchers_on_physics()


func _exit_tree() -> void:
	if _freeze_active:
		_freeze_release(false)
	if _clip_state != "idle" or _clip_source != null or RenderingServer.frame_post_draw.is_connected(_clip_on_post_draw):
		_clip_cancel()
	_state_snapshots.clear()
	_tree_named_snapshots.clear()
	_profile_events = []
	_profile_track_events = false
	_profile_names.clear()
	for token in _event_watchers.keys():
		_watcher_finish(_event_watchers[token], str(token), "shutdown")
	_event_watchers.clear()
	_profile_active = false
	_tree_snapshots.clear()
	_ui_regions.clear()
	_clear_debug_draw()
	if _websocket != null:
		_websocket.close()
		_websocket = null
	if _client != null:
		_client.disconnect_from_host()
		_client = null
	if _server != null:
		_server.stop()
		_server = null
	print("McpInteractionServer: Stopped")
