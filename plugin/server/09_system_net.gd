## 领域模块：system_net
extends "08_audio_media.gd"

# ==========================================================================
# Batch 1: Networking + Input + System + Signals + Script
# ==========================================================================

## @note status_code 0 means no response arrived (refused, DNS failure, timeout) and success is false; HTTP 4xx/5xx still return a positive status_code and success true.
func _cmd_http_request(params: Dictionary) -> void:
	var url: String = params.get("url", "")
	if url.is_empty():
		_send_response({"error": "url is required"})
		return
	var method_str: String = params.get("method", "GET").to_upper()
	var http: HTTPRequest = HTTPRequest.new()
	http.timeout = float(params.get("timeout", 30))
	add_child(http)
	var headers: PackedStringArray = PackedStringArray()
	if params.has("headers"):
		var h: Dictionary = params["headers"]
		for k in h:
			headers.append("%s: %s" % [k, str(h[k])])
	var method_enum: int = HTTPClient.METHOD_GET
	match method_str:
		"POST": method_enum = HTTPClient.METHOD_POST
		"PUT": method_enum = HTTPClient.METHOD_PUT
		"DELETE": method_enum = HTTPClient.METHOD_DELETE
	var body: String = params.get("body", "")
	var err: int = http.request(url, headers, method_enum, body)
	if err != OK:
		http.queue_free()
		_send_response({"error": "HTTP request failed to start: %d" % err})
		return
	var result: Array = await http.request_completed
	http.queue_free()
	var result_code: int = int(result[0])
	var status_code: int = int(result[1])
	var body_text: String = result[3].get_string_from_utf8()
	var payload: Dictionary = {
		"status_code": status_code,
		"body": body_text,
		"request_result": _http_result_name(result_code),
	}
	if status_code > 0:
		payload["success"] = true
	else:
		# status_code 0 = 根本没拿到 HTTP 响应（连接被拒、DNS 失败、TLS 握手
		# 失败或超时）。旧实现照样回 success:true，调用方无法区分"200 但空体"
		# 和"压根没连上"。注意：HTTP 4xx/5xx 仍是正数状态码，属于"成功拿到
		# 了响应"，success 保持 true。
		payload["success"] = false
		payload["error"] = "No HTTP response: " + _http_result_name(result_code)
		payload["hint"] = "status_code 0 means the request never produced a response. Check the scheme, host and port, and network reachability. HTTP 4xx/5xx still return a positive status_code."
	_send_response(payload)


## HTTPRequest.Result 的可读名，用于把 status_code 0 的原因说清楚。
func _http_result_name(code: int) -> String:
	match code:
		HTTPRequest.RESULT_SUCCESS: return "success"
		HTTPRequest.RESULT_CHUNKED_BODY_SIZE_MISMATCH: return "chunked_body_size_mismatch"
		HTTPRequest.RESULT_CANT_CONNECT: return "cant_connect"
		HTTPRequest.RESULT_CANT_RESOLVE: return "cant_resolve"
		HTTPRequest.RESULT_CONNECTION_ERROR: return "connection_error"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR: return "tls_handshake_error"
		HTTPRequest.RESULT_NO_RESPONSE: return "no_response"
		HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED: return "body_size_limit_exceeded"
		HTTPRequest.RESULT_BODY_DECOMPRESS_FAILED: return "body_decompress_failed"
		HTTPRequest.RESULT_REQUEST_FAILED: return "request_failed"
		HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN: return "download_file_cant_open"
		HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR: return "download_file_write_error"
		HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED: return "redirect_limit_reached"
		HTTPRequest.RESULT_TIMEOUT: return "timeout"
		_: return "unknown(%d)" % code


## @note connect succeeds only once the handshake reaches OPEN; on failure it returns connected:false plus the state.
func _cmd_websocket(params: Dictionary) -> void:
	var action: String = params.get("action", "")
	match action:
		"connect":
			var url: String = params.get("url", "")
			if url.is_empty():
				_send_response({"error": "url is required for connect"})
				return
			_websocket = WebSocketPeer.new()
			var err: int = _websocket.connect_to_url(url)
			if err != OK:
				_send_response({"success": false, "connected": false, "action": "connect", "url": url, "error": "WebSocket connect failed to start: %d" % err})
				_websocket = null
				return
			# connect_to_url 返回 OK 只表示**开始**握手。必须 poll 到 OPEN 才算
			# 连上——旧实现直接回 success:true，连接被拒时也如此，调用方还得再
			# 查一次 status 才发现是 CLOSED。
			var timeout_ms: int = int(float(params.get("timeout", 5)) * 1000.0)
			var deadline: int = Time.get_ticks_msec() + timeout_ms
			var state: int = _websocket.get_ready_state()
			while state == WebSocketPeer.STATE_CONNECTING and Time.get_ticks_msec() < deadline:
				await get_tree().process_frame
				_websocket.poll()
				state = _websocket.get_ready_state()
			if state != WebSocketPeer.STATE_OPEN:
				_send_response({
					"success": false,
					"action": "connect",
					"url": url,
					"connected": false,
					"state": _websocket_state_name(state),
					"error": "WebSocket handshake did not reach OPEN within %d ms" % timeout_ms,
					"hint": "The peer never opened. Check that a server is listening on that host/port and that it speaks WebSocket (not plain HTTP).",
				})
				_websocket = null
				return
			_send_response({"success": true, "action": "connect", "url": url, "connected": true, "state": "open"})
		"disconnect":
			if _websocket != null:
				_websocket.close()
				_websocket = null
			_send_response({"success": true, "action": "disconnect"})
		"send":
			if _websocket == null:
				_send_response({"error": "No WebSocket connection"})
				return
			_websocket.poll()
			var msg: String = params.get("message", "")
			_websocket.send_text(msg)
			_send_response({"success": true, "action": "send"})
		"status":
			if _websocket == null:
				_send_response({"success": true, "status": "disconnected", "connected": false})
				return
			_websocket.poll()
			var st: int = _websocket.get_ready_state()
			_send_response({
				"success": true,
				"status": st,
				"state": _websocket_state_name(st),
				"connected": st == WebSocketPeer.STATE_OPEN,
			})
		_:
			_unknown_action("websocket", action)


## WebSocketPeer.ReadyState 的可读名。
func _websocket_state_name(state: int) -> String:
	match state:
		WebSocketPeer.STATE_OPEN: return "open"
		WebSocketPeer.STATE_CONNECTING: return "connecting"
		WebSocketPeer.STATE_CLOSING: return "closing"
		WebSocketPeer.STATE_CLOSED: return "closed"
		_: return "unknown(%d)" % state


func _cmd_multiplayer(params: Dictionary) -> void:
	var action: String = params.get("action", "")
	match action:
		"create_server":
			var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
			var port: int = int(params.get("port", 7000))
			var max_cl: int = int(params.get("max_clients", 32))
			var err: int = peer.create_server(port, max_cl)
			if err != OK:
				_send_response({"error": "Failed to create server: %d" % err})
				return
			multiplayer.multiplayer_peer = peer
			_send_response({"success": true, "action": "create_server", "port": port})
		"create_client":
			var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
			var address: String = params.get("address", "127.0.0.1")
			var port: int = int(params.get("port", 7000))
			var err: int = peer.create_client(address, port)
			if err != OK:
				_send_response({"error": "Failed to create client: %d" % err})
				return
			multiplayer.multiplayer_peer = peer
			_send_response({"success": true, "action": "create_client", "address": address, "port": port})
		"disconnect":
			multiplayer.multiplayer_peer = null
			_send_response({"success": true, "action": "disconnect"})
		"status":
			var peer = multiplayer.multiplayer_peer
			if peer == null:
				_send_response({"success": true, "connected": false})
				return
			_send_response({"success": true, "connected": true, "unique_id": multiplayer.get_unique_id(), "is_server": multiplayer.is_server()})
		_:
			_unknown_action("multiplayer", action)


func _cmd_rpc(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	var action: String = params.get("action", "call")
	var method: String = params.get("method", "")
	if method.is_empty():
		_send_response({"error": "method is required"})
		return
	if action == "call":
		var args: Array = params.get("args", [])
		node.rpc(method, args)
		_send_response({"success": true, "action": "call", "method": method})
	elif action == "configure":
		var config: Dictionary = {}
		if params.has("mode"):
			var m: Variant = params["mode"]
			if m is String:
				match (m as String).to_lower():
					"any_peer": config["rpc_mode"] = MultiplayerAPI.RPC_MODE_ANY_PEER
					"authority": config["rpc_mode"] = MultiplayerAPI.RPC_MODE_AUTHORITY
			else:
				config["rpc_mode"] = int(m)
		if params.has("sync"):
			var sync_val: Variant = params["sync"]
			if sync_val is String:
				config["call_local"] = (sync_val as String).to_lower() == "call_local"
			else:
				config["call_local"] = bool(sync_val)
		if params.has("channel"):
			config["channel"] = int(params["channel"])
		node.rpc_config(method, config)
		_send_response({"success": true, "action": "configure", "method": method, "config": config})
	else:
		_unknown_action("rpc", action)


func _cmd_window(params: Dictionary) -> void:
	var action: String = params.get("action", "get")
	var win: Window = get_tree().root
	if action == "get":
		_send_response({"success": true, "size": {"x": win.size.x, "y": win.size.y}, "position": {"x": win.position.x, "y": win.position.y}, "fullscreen": win.mode == Window.MODE_FULLSCREEN, "borderless": win.borderless, "title": win.title})
		return
	if params.has("width") and params.has("height"):
		win.size = Vector2i(int(params["width"]), int(params["height"]))
	if params.has("fullscreen"):
		win.mode = Window.MODE_FULLSCREEN if bool(params["fullscreen"]) else Window.MODE_WINDOWED
	if params.has("borderless"):
		win.borderless = bool(params["borderless"])
	if params.has("title"):
		win.title = str(params["title"])
	if params.has("position"):
		var p: Dictionary = params["position"]
		win.position = Vector2i(int(p.get("x", 0)), int(p.get("y", 0)))
	if params.has("vsync"):
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if bool(params["vsync"]) else DisplayServer.VSYNC_DISABLED)
	_send_response({"success": true, "action": "set", "size": {"x": win.size.x, "y": win.size.y}})


func _cmd_os_info() -> void:
	var screen_size: Vector2i = DisplayServer.screen_get_size()
	_send_response({"success": true, "os_name": OS.get_name(), "locale": OS.get_locale(), "screen_size": {"x": screen_size.x, "y": screen_size.y}, "video_adapter": RenderingServer.get_video_adapter_name(), "processor_count": OS.get_processor_count()})


# ==========================================================================
# Batch 4: Locale (runtime)
# ==========================================================================
func _cmd_locale(params: Dictionary) -> void:
	var action: String = params.get("action", "get")
	match action:
		"get":
			_send_response({"success": true, "locale": TranslationServer.get_locale()})
		"set":
			var locale: String = params.get("locale", "en")
			TranslationServer.set_locale(locale)
			_send_response({"success": true, "action": "set", "locale": locale})
		"translate":
			var key: String = params.get("key", "")
			var translated: String = tr(key)
			_send_response({"success": true, "key": key, "translated": translated})
		_:
			_unknown_action("locale", action)


func _cmd_resource(params: Dictionary) -> void:
	var action: String = params.get("action", "load")
	var res_path: String = params.get("path", "")
	match action:
		"load":
			if not ResourceLoader.exists(res_path):
				_send_response({"error": "Resource not found: %s" % res_path})
				return
			var res: Resource = ResourceLoader.load(res_path)
			if res == null:
				_send_response({"error": "Failed to load resource: %s" % res_path})
				return
			_send_response({"success": true, "action": "load", "path": res_path, "type": res.get_class()})
		"save":
			var node_path: String = params.get("node_path", "")
			var prop: String = params.get("property", "")
			if node_path.is_empty():
				_send_response({"error": "node_path is required for save"})
				return
			var node: Node = get_tree().root.get_node_or_null(node_path)
			if node == null:
				_send_response({"error": "Node not found: %s" % node_path})
				return
			var res = node.get(prop) if not prop.is_empty() else null
			if res is Resource:
				var err: int = ResourceSaver.save(res, res_path)
				_send_response({"success": err == OK, "action": "save", "path": res_path})
			else:
				_send_response({"error": "Property is not a Resource"})
		"exists":
			_send_response({"success": true, "action": "exists", "path": res_path, "exists": ResourceLoader.exists(res_path)})
		_:
			_unknown_action("resource", action)

