## 领域模块：scene_tree
extends "04_ui_controls.gd"

# --- Get Scene Tree ---
## @note Optional filters: root_path (absolute node path from /root, default /root), max_depth (0 = root only; omit or -1 = unlimited in tree mode, default 8 in compact mode), type_filter (class name or array of names; matches subclasses via is_class, e.g. "Control" includes Button), name_filter (case-insensitive substring; * and ? are wildcards), summary:true returns only structural stats {total_nodes, matched_nodes, max_depth_reached, by_type} instead of the tree, changes_only:true returns flat {changes:{added, removed, type_changed}} lists of {path, type} diffed against the previous get_scene_tree call for the same root_path (first call is the baseline: baseline:true and every node is listed under added) instead of the tree. With type_filter/name_filter, ancestors of matching nodes are kept and branches without a match are pruned; nodes cut off by max_depth carry children_truncated:<n>.
## COMPACT MODE (any of format/properties/group/path/limit/offset/snapshot/compare_to/diff_limit/name/type is present): returns paged rows instead of a nested tree: columns ["path","type", ...properties], rows[[path,type,prop values...]], limit (default 60, max 500), offset, truncated, next_offset. Filters: name (wildcard), type (is_class), group (is_in_group), path (wildcard over full path), plus type_filter/name_filter. properties (max 12) shows small values: strings cut at 180, arrays/dicts as "<Type N>", nodes as path, resources as path/class. format:"objects" maps rows into objects; format:"summary" replaces rows with {total, by_type}. snapshot:"name" stores a complete filtered page (max 8, oldest evicted); compare_to:"name" with identical filters returns diff:{counts, added, removed, changed:[{path, changes:{column:[old,new]}}], truncated} (diff_limit default 12) instead of rows.
func _cmd_get_scene_tree(params: Dictionary) -> void:
	var root_path: String = str(params.get("root_path", "/root"))
	var max_depth_raw: int = int(params.get("max_depth", -1))
	var max_depth: int = max_depth_raw if max_depth_raw >= 0 else -1
	var type_raw: Variant = params.get("type_filter", null)
	var name_filter: String = str(params.get("name_filter", ""))
	var changes_only: bool = bool(params.get("changes_only", false))
	var summary: bool = bool(params.get("summary", false))
	var compact_props_raw: Variant = params.get("properties", null)
	var compact_group: String = str(params.get("group", ""))
	var compact_path: String = str(params.get("path", ""))
	var compact_format: String = str(params.get("format", "")).to_lower()
	var compact_limit_raw: Variant = params.get("limit", null)
	var compact_offset_raw: Variant = params.get("offset", null)
	var compact_snapshot: String = str(params.get("snapshot", ""))
	var compact_compare_to: String = str(params.get("compare_to", ""))
	var compact_diff_limit_raw: Variant = params.get("diff_limit", null)
	var compact_name: String = str(params.get("name", ""))
	var compact_type: String = str(params.get("type", ""))
	var compact_mode: bool = params.has("format") or params.has("properties") or params.has("group") or params.has("path") or params.has("limit") or params.has("offset") or params.has("snapshot") or params.has("compare_to") or params.has("diff_limit") or params.has("name") or params.has("type")
	if not root_path.begins_with("/"):
		_send_response({"error": "root_path must be an absolute node path from /root, got: %s" % root_path, "hint": "Examples: /root (whole tree), /root/Main, /root/Main/Player."})
		return
	var root: Node = get_tree().root.get_node_or_null(root_path)
	if root == null:
		_send_response({"error": "root_path not found: %s" % root_path, "hint": "Use an absolute path from /root (e.g. /root or /root/Main). Call get_scene_tree with no arguments to see the whole tree."})
		return
	if compact_mode:
		if compact_format == "":
			compact_format = "compact"
		if compact_format != "compact" and compact_format != "objects" and compact_format != "summary":
			_send_response({"error": "format must be compact, objects or summary", "accepted_values": ["compact", "objects", "summary"]})
			return
		var props: Array = []
		if compact_props_raw != null:
			if not (compact_props_raw is Array):
				_send_response({"error": "properties must be an array of property names (max 12)"})
				return
			if (compact_props_raw as Array).size() > 12:
				_send_response({"error": "properties has too many entries (max 12)"})
				return
			for pv in (compact_props_raw as Array):
				if not (pv is String) or str(pv).strip_edges() == "":
					_send_response({"error": "properties entries must be non-empty property names"})
					return
				var pname: String = str(pv)
				if pname == "path" or pname == "type" or pname == "__proto__" or pname == "constructor" or pname == "prototype":
					_send_response({"error": "Reserved scene column in properties: %s" % pname})
					return
				if props.has(pname):
					_send_response({"error": "Repeated property: %s" % pname})
					return
				props.append(pname)
		var compact_limit: int = int(compact_limit_raw) if compact_limit_raw != null else 60
		var compact_offset: int = int(compact_offset_raw) if compact_offset_raw != null else 0
		var compact_diff_limit: int = int(compact_diff_limit_raw) if compact_diff_limit_raw != null else 12
		if compact_limit < 1 or compact_limit > 500:
			_send_response({"error": "limit must be 1..500"})
			return
		if compact_offset < 0 or compact_offset > 50000:
			_send_response({"error": "offset must be 0..50000"})
			return
		if compact_diff_limit < 1 or compact_diff_limit > 40:
			_send_response({"error": "diff_limit must be 1..40"})
			return
		if compact_snapshot.length() > 96 or compact_compare_to.length() > 96:
			_send_response({"error": "snapshot/compare_to names must be at most 96 characters"})
			return
		if compact_compare_to != "" and not _tree_named_snapshots.has(compact_compare_to):
			_send_response({"error": "Unknown scene snapshot: %s" % compact_compare_to, "available_snapshots": _tree_named_snapshots.keys()})
			return
		var depth: int = max_depth_raw if (params.has("max_depth") and max_depth_raw >= 0) else 8
		depth = clampi(depth, 0, 128)
		var matcher: Dictionary = _make_tree_matcher(type_raw, name_filter)
		var columns: Array = ["path", "type"]
		columns.append_array(props)
		var rows: Array = []
		var matches: int = 0
		var visited: int = 0
		var more: bool = false
		var size_bytes: int = 0
		var work: Array = [[root, 0]]
		var name_regex: RegEx = null
		if compact_name != "" and (compact_name.contains("*") or compact_name.contains("?")):
			name_regex = RegEx.create_from_string("(?i)^" + _glob_to_regex(compact_name) + "$")
		while not work.is_empty():
			if visited >= 50000:
				more = true
				break
			var cur_item: Array = work.pop_back()
			var node: Node = cur_item[0]
			var level: int = int(cur_item[1])
			visited += 1
			if level < depth:
				for i in range(node.get_child_count() - 1, -1, -1):
					work.append([node.get_child(i), level + 1])
			if matcher.get("active", false) and not _tree_node_matches(node, matcher):
				continue
			if compact_name != "":
				if name_regex != null:
					if name_regex.search(str(node.name)) == null:
						continue
				elif not str(node.name).matchn(compact_name):
					continue
			if compact_type != "" and not node.is_class(compact_type):
				continue
			if compact_group != "" and not node.is_in_group(compact_group):
				continue
			var node_path_str: String = str(node.get_path())
			if compact_path != "" and not node_path_str.matchn(compact_path):
				continue
			matches += 1
			if matches <= compact_offset:
				continue
			if rows.size() >= compact_limit:
				more = true
				break
			var row: Array = [node_path_str, node.get_class()]
			for prop in props:
				row.append(_tree_small_value(node, str(prop)))
			var weight: int = JSON.stringify(row).length()
			if size_bytes + weight > 36000 and not rows.is_empty():
				more = true
				matches -= 1
				break
			rows.append(row)
			size_bytes += weight
		var result: Dictionary = {
			"success": true, "root_path": str(root.get_path()), "columns": columns, "rows": rows,
			"count": rows.size(), "visited": visited, "truncated": more, "max_depth": depth,
		}
		if compact_offset > 0:
			result["offset"] = compact_offset
		if more:
			result["next_offset"] = compact_offset + rows.size()
			if visited >= 50000:
				result["note"] = "Visit cap reached. Select a smaller subtree."
		# snapshot/diff（在 rows 被替换/删除前处理）
		if compact_snapshot != "" or compact_compare_to != "":
			if more or compact_offset != 0:
				_send_response({"success": false, "error": "Incomplete tree page. Narrow the subtree or raise limit before snapshot/diff."})
				return
			var snap_key: String = JSON.stringify([root_path, depth, compact_name, compact_type, compact_group, compact_path, type_raw, name_filter, columns])
			if compact_compare_to != "":
				var saved_snap: Dictionary = _tree_named_snapshots.get(compact_compare_to, {})
				if str(saved_snap.get("key", "")) != snap_key:
					_send_response({"success": false, "error": "Use the same project, filters, root, depth and properties as the saved snapshot."})
					return
				result["diff"] = _tree_diff_rows(saved_snap.get("rows", []), rows, columns, compact_diff_limit)
				result.erase("rows")
			if compact_snapshot != "":
				_tree_named_snapshots.erase(compact_snapshot)
				_tree_named_snapshots[compact_snapshot] = {"key": snap_key, "rows": rows.duplicate(true)}
				if _tree_named_snapshots.size() > 8:
					var oldest: Variant = _tree_named_snapshots.keys()[0]
					_tree_named_snapshots.erase(oldest)
				result["snapshot"] = compact_snapshot
		if compact_format == "objects" and result.has("rows"):
			var nodes_out: Array = []
			for row2 in (result["rows"] as Array):
				var obj: Dictionary = {}
				for ci in columns.size():
					obj[str(columns[ci])] = row2[ci] if ci < (row2 as Array).size() else null
				nodes_out.append(obj)
			result["nodes"] = nodes_out
			result.erase("rows")
		elif compact_format == "summary":
			var by_type: Dictionary = {}
			var by_type_names: Array = []
			for row3 in (result["rows"] as Array):
				var tname: String = str(row3[1])
				if not by_type.has(tname):
					by_type_names.append(tname)
				by_type[tname] = int(by_type.get(tname, 0)) + 1
			by_type_names.sort()
			var sorted_counts: Dictionary = {}
			for tn in by_type_names:
				sorted_counts[tn] = by_type[tn]
			result["summary"] = {"total": (result["rows"] as Array).size(), "by_type": sorted_counts}
			result.erase("rows")
		_send_response(result)
		return
	var matcher: Dictionary = _make_tree_matcher(type_raw, name_filter)
	if changes_only:
		var current: Dictionary = {}
		_collect_flat_tree(root, str(root.get_path()), 0, max_depth, matcher, current)
		var baseline: bool = not _tree_snapshots.has(root_path)
		var previous: Dictionary = _tree_snapshots.get(root_path, {})
		var added: Array = []
		var removed: Array = []
		var type_changed: Array = []
		if baseline:
			for path_key in current.keys():
				added.append({"path": path_key, "type": current[path_key]})
		else:
			for path_key in current.keys():
				if not previous.has(path_key):
					added.append({"path": path_key, "type": current[path_key]})
				elif previous[path_key] != current[path_key]:
					type_changed.append({"path": path_key, "from": previous[path_key], "to": current[path_key]})
			for path_key in previous.keys():
				if not current.has(path_key):
					removed.append({"path": path_key, "type": previous[path_key]})
		_tree_snapshots[root_path] = current
		var changes: Dictionary = {
			"changed": added.size() > 0 or removed.size() > 0 or type_changed.size() > 0,
			"added": added,
			"removed": removed,
			"type_changed": type_changed,
			"added_count": added.size(),
			"removed_count": removed.size(),
			"type_changed_count": type_changed.size(),
		}
		_send_response({
			"success": true,
			"root_path": root_path,
			"total_nodes": current.size(),
			"baseline": baseline,
			"changes": changes,
			"note": "changes_only diffs against the previous get_scene_tree call for this root_path. This call %s." % ("established the baseline (baseline:true; every node is listed as added)" if baseline else "returns only added / removed / type_changed nodes since the previous call"),
		})
		return
	if summary:
		_send_response({"success": true, "root_path": root_path, "summary": _summarize_tree(root, max_depth, matcher)})
		return
	var builder: Dictionary = {"returned": 0, "truncated": false}
	var total_nodes: int = _count_scope(root, 0, max_depth)
	var tree_node: Variant = _build_filtered_tree(root, 0, max_depth, matcher, builder, true)
	var payload: Dictionary = {
		"success": true,
		"root_path": root_path,
		"total_nodes": total_nodes,
		"returned_nodes": builder["returned"],
		"truncated": builder["truncated"],
		"tree": tree_node,
	}
	if matcher["active"]:
		payload["filtered"] = true
		payload["note"] = "Filtered view: ancestors of matching nodes are kept; branches without a match are pruned. Nodes cut by max_depth carry children_truncated."
	_send_response(payload)


func _make_tree_matcher(type_raw: Variant, name_filter: String) -> Dictionary:
	var types: Array = []
	if type_raw is Array:
		for item in type_raw:
			var t: String = str(item).strip_edges()
			if t != "" and not types.has(t):
				types.append(t)
	elif type_raw != null:
		for part in str(type_raw).split(","):
			var t2: String = part.strip_edges()
			if t2 != "" and not types.has(t2):
				types.append(t2)
	var pattern: String = name_filter.strip_edges()
	var regex: RegEx = null
	var substring: String = ""
	if pattern != "":
		if pattern.contains("*") or pattern.contains("?"):
			regex = RegEx.create_from_string("(?i)^" + _glob_to_regex(pattern) + "$")
			if regex == null:
				substring = pattern.to_lower()
		else:
			substring = pattern.to_lower()
	return {"types": types, "regex": regex, "substring": substring, "name": pattern, "active": types.size() > 0 or pattern != ""}


func _glob_to_regex(pattern: String) -> String:
	var out: String = ""
	for i in pattern.length():
		var ch: String = pattern[i]
		if ch == "*":
			out += ".*"
		elif ch == "?":
			out += "."
		elif "\\^$.|+()[]{}".contains(ch):
			out += "\\" + ch
		else:
			out += ch
	return out


func _tree_node_matches(node: Node, matcher: Dictionary) -> bool:
	if not matcher["active"]:
		return true
	var types: Array = matcher["types"]
	if not types.is_empty():
		var ok: bool = false
		for t in types:
			if node.is_class(str(t)):
				ok = true
				break
		if not ok:
			return false
	if str(matcher["name"]) != "":
		var nm: String = str(node.name)
		var regex: RegEx = matcher["regex"]
		if regex != null:
			if regex.search(nm) == null:
				return false
		elif not nm.to_lower().contains(str(matcher["substring"])):
			return false
	return true


func _subtree_has_match(node: Node, depth: int, max_depth: int, matcher: Dictionary) -> bool:
	if _tree_node_matches(node, matcher):
		return true
	if max_depth >= 0 and depth >= max_depth:
		return false
	for child in node.get_children():
		if _subtree_has_match(child, depth + 1, max_depth, matcher):
			return true
	return false


func _count_scope(node: Node, depth: int, max_depth: int) -> int:
	var total: int = 1
	if max_depth >= 0 and depth >= max_depth:
		return total
	for child in node.get_children():
		total += _count_scope(child, depth + 1, max_depth)
	return total


func _collect_flat_tree(node: Node, path: String, depth: int, max_depth: int, matcher: Dictionary, out: Dictionary) -> void:
	if _tree_node_matches(node, matcher):
		out[path] = node.get_class()
	if max_depth >= 0 and depth >= max_depth:
		return
	for child in node.get_children():
		_collect_flat_tree(child, path + "/" + str(child.name), depth + 1, max_depth, matcher, out)


func _summarize_tree(root: Node, max_depth: int, matcher: Dictionary) -> Dictionary:
	var out: Dictionary = {
		"root": str(root.get_path()),
		"root_type": root.get_class(),
		"total_nodes": 0,
		"matched_nodes": 0,
		"max_depth_reached": 0,
		"by_type": {},
	}
	_summarize_walk(root, 0, max_depth, matcher, out)
	var by_type_sorted: Dictionary = {}
	var type_names: Array = out["by_type"].keys()
	type_names.sort()
	for t in type_names:
		by_type_sorted[t] = out["by_type"][t]
	out["by_type"] = by_type_sorted
	if matcher["active"]:
		out["filters"] = {"type_filter": matcher["types"], "name_filter": matcher["name"]}
	return out


func _summarize_walk(node: Node, depth: int, max_depth: int, matcher: Dictionary, out: Dictionary) -> void:
	out["total_nodes"] = int(out["total_nodes"]) + 1
	if depth > int(out["max_depth_reached"]):
		out["max_depth_reached"] = depth
	if _tree_node_matches(node, matcher):
		out["matched_nodes"] = int(out["matched_nodes"]) + 1
		var by_type: Dictionary = out["by_type"]
		var t: String = node.get_class()
		by_type[t] = int(by_type.get(t, 0)) + 1
	if max_depth >= 0 and depth >= max_depth:
		return
	for child in node.get_children():
		_summarize_walk(child, depth + 1, max_depth, matcher, out)


func _build_filtered_tree(node: Node, depth: int, max_depth: int, matcher: Dictionary, builder: Dictionary, is_root: bool) -> Variant:
	var include_children: bool = max_depth < 0 or depth < max_depth
	var children_nodes: Array = []
	if include_children:
		for child in node.get_children():
			children_nodes.append(child)
	elif node.get_child_count() > 0:
		builder["truncated"] = true
	var kept: Array = []
	var pruned: int = 0
	if matcher["active"] and include_children:
		for child in children_nodes:
			if _tree_node_matches(child, matcher) or _subtree_has_match(child, depth + 1, max_depth, matcher):
				kept.append(child)
			else:
				pruned += 1
	else:
		kept = children_nodes
	if not is_root and matcher["active"] and not _tree_node_matches(node, matcher) and kept.is_empty():
		return null
	builder["returned"] = int(builder["returned"]) + 1
	var info: Dictionary = {"name": node.name, "type": node.get_class()}
	var children_arr: Array = []
	for child in kept:
		var sub: Variant = _build_filtered_tree(child, depth + 1, max_depth, matcher, builder, false)
		if sub != null:
			children_arr.append(sub)
	if children_arr.size() > 0:
		info["children"] = children_arr
	if node.get_child_count() > 0:
		if not include_children:
			info["children_truncated"] = node.get_child_count()
		elif matcher["active"] and pruned > 0:
			info["children_omitted"] = pruned
	return info


func _tree_small_value(node: Node, prop: String) -> Variant:
	if not (prop in node):
		return null
	var value: Variant = node.get(prop)
	if value is Object:
		if value is Node:
			var n: Node = value
			if is_instance_valid(n) and n.is_inside_tree():
				return str(n.get_path())
			return n.get_class() if is_instance_valid(n) else null
		if value is Resource:
			var r: Resource = value
			return r.resource_path if r.resource_path != "" else r.get_class()
		return value.get_class()
	if value is String or value is StringName:
		return str(value).left(180)
	if value is Dictionary or value is Array or typeof(value) >= TYPE_PACKED_BYTE_ARRAY:
		return "<%s %d>" % [type_string(typeof(value)), value.size()]
	return _variant_to_json(value)


func _tree_diff_rows(before_rows: Array, current_rows: Array, columns: Array, limit: int) -> Dictionary:
	var old_map: Dictionary = {}
	for row in before_rows:
		old_map[str(row[0])] = row
	var added: Array = []
	var removed: Array = []
	var changed: Array = []
	for row in current_rows:
		var p: String = str(row[0])
		if not old_map.has(p):
			added.append(row)
			continue
		var prev: Array = old_map[p]
		old_map.erase(p)
		var ch: Dictionary = {}
		for ci in range(1, columns.size()):
			var a: Variant = prev[ci] if ci < prev.size() else null
			var b: Variant = row[ci] if ci < row.size() else null
			if JSON.stringify(a) != JSON.stringify(b):
				ch[str(columns[ci])] = [a, b]
		if not ch.is_empty():
			changed.append({"path": p, "changes": ch})
	for p2 in old_map.keys():
		removed.append(str(p2))
	var total: int = added.size() + removed.size() + changed.size()
	return {
		"counts": {"added": added.size(), "removed": removed.size(), "changed": changed.size()},
		"added": added.slice(0, limit),
		"removed": removed.slice(0, limit),
		"changed": changed.slice(0, limit),
		"truncated": total > 0 and (added.size() > limit or removed.size() > limit or changed.size() > limit),
	}

