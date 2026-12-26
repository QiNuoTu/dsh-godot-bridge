## 领域模块：state
extends "01_value_json.gd"

func _state_eligible(node: Node, prop: String) -> bool:
	if prop in STATE_RESERVED or prop.begins_with("metadata/") or not (prop in node):
		return false
	for info in node.get_property_list():
		if str(info.get("name", "")) == prop:
			var usage: int = int(info.get("usage", 0))
			return (usage & PROPERTY_USAGE_READ_ONLY) == 0 and ((usage & (PROPERTY_USAGE_SCRIPT_VARIABLE | PROPERTY_USAGE_STORAGE | PROPERTY_USAGE_EDITOR)) != 0 or prop == "global_position" or prop == "global_transform")
	return false


func _state_small(value: Variant) -> bool:
	var t: int = typeof(value)
	if not STATE_ALLOWED.has(t):
		return false
	if value is float and not is_finite(value):
		return false
	if value is String and (value as String).length() > 2048:
		return false
	return true


func _state_save(scene: Node, snap_name: String, watch_raw: Variant) -> Dictionary:
	if not (watch_raw is Array) or (watch_raw as Array).is_empty():
		return {"error": "state.save needs watch:[{node_path, property}, ...]"}
	if (watch_raw as Array).size() > 24:
		return {"error": "state watch has too many fields (max 24)"}
	var rows: Array = []
	var visited: Dictionary = {}
	var tree: SceneTree = get_tree()
	for pair in (watch_raw as Array):
		if not (pair is Dictionary) or not (pair as Dictionary).has("node_path") or not (pair as Dictionary).has("property"):
			return {"error": "each watch entry needs node_path and property", "target": pair}
		var pd: Dictionary = pair
		var node: Node = tree.root.get_node_or_null(str(pd["node_path"]))
		var prop: String = str(pd["property"])
		if node == null or not (node == scene or scene.is_ancestor_of(node)) or not _state_eligible(node, prop):
			return {"error": "Select a writable game-scene property", "target": pair}
		var key: String = str(node.get_instance_id()) + "/" + prop
		if visited.has(key):
			return {"error": "Repeated snapshot field", "target": pair}
		visited[key] = true
		var value: Variant = node.get(prop)
		if not _state_small(value):
			return {"error": "Snapshot accepts small scalars, vectors, colors and transforms only", "target": pair}
		rows.append({"node_path": str(node.get_path()), "ref": weakref(node), "property": prop, "value": value})
	_state_snapshots.erase(snap_name)
	_state_snapshots[snap_name] = {"scene": weakref(scene), "rows": rows}
	var result: Dictionary = {"success": true, "action": "save", "name": snap_name, "count": rows.size()}
	if _state_snapshots.size() > 8:
		var first_key: Variant = _state_snapshots.keys()[0]
		result["evicted"] = str(first_key)
		_state_snapshots.erase(first_key)
	return result


func _state_resolve(scene: Node, row: Dictionary) -> Node:
	if not is_instance_valid(scene) or not scene.is_inside_tree():
		return null
	var ref: Variant = row.get("ref", null)
	var node: Node = ref.get_ref() if ref != null else null
	if node == null or not is_instance_valid(node) or not node.is_inside_tree() or node.get_tree().current_scene != scene:
		return null
	if node != scene and not scene.is_ancestor_of(node):
		return null
	var prop: String = str(row["property"])
	if str(node.get_path()) != str(row["node_path"]) or not _state_eligible(node, prop):
		return null
	var current: Variant = node.get(prop)
	if typeof(current) != typeof(row["value"]) or not _state_small(current):
		return null
	return node


## @note Save up to 24 explicit scalar/vector/color/transform properties of this game scene with action:"save", name and watch:[{node_path, property}]. action:"diff" or "restore" compares/applies against a named snapshot (last 8 kept); action:"list" lists names; action:"drop" removes one. Only the same scene instance, nodes and property types are restored; all targets are validated before the first write. Setters can have side effects; use while normally paused (thaw a deep freeze first). Does not roll back physics, RNG, network or files.
func _cmd_state(params: Dictionary) -> void:
	var action: String = str(params.get("action", "")).to_lower()
	var snap_name: String = str(params.get("name", ""))
	var watch_raw: Variant = params.get("watch", null)
	if action == "":
		_send_response({"error": "action is required: save, diff, restore, list or drop", "actions": ["save", "diff", "restore", "list", "drop"]})
		return
	match action:
		"save", "diff", "restore", "list", "drop":
			pass
		_:
			_send_response({"error": "Unknown state action: %s" % action, "actions": ["save", "diff", "restore", "list", "drop"]})
			return
	if action == "list":
		_send_response({"success": true, "action": "list", "names": _state_snapshots.keys()})
		return
	if snap_name.is_empty():
		_send_response({"error": "name is required", "action": action})
		return
	if action == "drop":
		var removed: bool = _state_snapshots.has(snap_name)
		_state_snapshots.erase(snap_name)
		_send_response({"success": true, "action": "drop", "name": snap_name, "removed": removed})
		return
	var scene: Node = get_tree().current_scene
	if scene == null:
		_send_response({"error": "No active scene"})
		return
	if action == "save":
		if watch_raw == null:
			_send_response({"error": "Provide watch for state.save only"})
			return
		_send_response(_state_save(scene, snap_name, watch_raw))
		return
	if watch_raw != null:
		_send_response({"error": "watch is only valid with action:\"save\""})
		return
	var snapshot: Dictionary = _state_snapshots.get(snap_name, {})
	if snapshot.is_empty() or snapshot.get("scene", null) == null or snapshot["scene"].get_ref() != scene:
		_send_response({"error": "No snapshot for this scene instance", "name": snap_name})
		return
	var changes: Array = []
	var edits: Array = []
	for row in snapshot["rows"]:
		var node: Node = _state_resolve(scene, row)
		if node == null:
			_send_response({"error": "Target changed, was freed or has a different type. No writes made.", "node_path": row["node_path"], "property": row["property"], "restored": 0})
			return
		var current: Variant = node.get(str(row["property"]))
		if current != row["value"]:
			edits.append(row)
			changes.append({"node_path": row["node_path"], "property": row["property"], "saved": _variant_to_json(row["value"]), "current": _variant_to_json(current)})
	var result: Dictionary = {"success": true, "action": action, "name": snap_name, "count": snapshot["rows"].size(), "changed": edits.size(), "changes": changes.slice(0, 8), "truncated": changes.size() > 8}
	if action == "restore":
		if _freeze_active and not edits.is_empty():
			_send_response({"error": "Thaw before restoring properties. Use normal pause for a stable inspection.", "restored": 0})
			return
		result["restored"] = 0
		for row2 in edits:
			var node2: Node = _state_resolve(scene, row2)
			if node2 == null:
				break
			node2.set(str(row2["property"]), row2["value"])
			if not is_instance_valid(node2) or node2.get(str(row2["property"])) != row2["value"]:
				break
			result["restored"] = int(result["restored"]) + 1
		for row3 in snapshot["rows"]:
			var node3: Node = _state_resolve(scene, row3)
			if node3 == null or node3.get(str(row3["property"])) != row3["value"]:
				result["success"] = false
				result["error"] = "Restore incomplete. A setter changed the target. Inspect the live state."
				result["partial"] = true
				break
	_send_response(result)

