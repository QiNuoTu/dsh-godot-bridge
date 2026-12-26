## 领域模块：value_json
extends "base.gd"

func _wait_ms(ms: float) -> void:
	if ms <= 0.0:
		return
	var deadline: int = Time.get_ticks_msec() + int(ceil(ms))
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


# --- Property helpers ---
## 编辑器可见 / 脚本变量的属性名。属性不存在时用它给出可执行的候选，而不是
## 把 node.get() 的 null 当成「读到了空值」——两者无法从返回值上区分。
func _visible_property_names(node: Node) -> Array:
	var names: Array = []
	for prop in node.get_property_list():
		var usage: int = int(prop.get("usage", 0))
		if (usage & PROPERTY_USAGE_EDITOR) == 0 and (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
		var prop_name: String = str(prop.get("name", ""))
		if not prop_name.is_empty() and not names.has(prop_name):
			names.append(prop_name)
	return names


func _type_name_of(value: Variant) -> String:
	match typeof(value):
		TYPE_NIL: return "null"
		TYPE_BOOL: return "bool"
		TYPE_INT: return "int"
		TYPE_FLOAT: return "float"
		TYPE_STRING: return "string"
		TYPE_STRING_NAME: return "string_name"
		TYPE_VECTOR2: return "vector2"
		TYPE_VECTOR2I: return "vector2i"
		TYPE_VECTOR3: return "vector3"
		TYPE_VECTOR3I: return "vector3i"
		TYPE_COLOR: return "color"
		TYPE_ARRAY: return "array"
		TYPE_DICTIONARY: return "dictionary"
		TYPE_OBJECT: return "object"
		TYPE_PACKED_STRING_ARRAY: return "packed_string_array"
		_: return "variant"


## 写入前能否安全接受这个值：当前值为 null 时无从判断，放行；int/float 互转
## 安全；其余必须同类型。不匹配时 node.set() 会静默忽略或写入错值。
func _type_accepts(current: Variant, next: Variant) -> bool:
	var a: int = typeof(current)
	var b: int = typeof(next)
	if a == TYPE_NIL or a == b:
		return true
	if (a == TYPE_INT and b == TYPE_FLOAT) or (a == TYPE_FLOAT and b == TYPE_INT):
		return true
	return false


# --- Helper: Convert Godot Variant to JSON-safe value ---
func _variant_to_json(value: Variant) -> Variant:
	if value == null:
		return null
	if value is bool or value is int or value is float or value is String:
		return value
	if value is Vector2:
		return {"x": value.x, "y": value.y}
	if value is Vector3:
		return {"x": value.x, "y": value.y, "z": value.z}
	if value is Vector2i:
		return {"x": value.x, "y": value.y}
	if value is Vector3i:
		return {"x": value.x, "y": value.y, "z": value.z}
	if value is Color:
		return {"r": value.r, "g": value.g, "b": value.b, "a": value.a}
	if value is Quaternion:
		return {"x": value.x, "y": value.y, "z": value.z, "w": value.w}
	if value is Basis:
		return {
			"x": _variant_to_json(value.x),
			"y": _variant_to_json(value.y),
			"z": _variant_to_json(value.z)
		}
	if value is Transform3D:
		return {
			"basis": _variant_to_json(value.basis),
			"origin": _variant_to_json(value.origin)
		}
	if value is Transform2D:
		return {
			"x": _variant_to_json(value.x),
			"y": _variant_to_json(value.y),
			"origin": _variant_to_json(value.origin)
		}
	if value is Rect2:
		return {"position": _variant_to_json(value.position), "size": _variant_to_json(value.size)}
	if value is AABB:
		return {"position": _variant_to_json(value.position), "size": _variant_to_json(value.size)}
	if value is NodePath:
		return str(value)
	if value is StringName:
		return str(value)
	# Packed arrays - serialize as JSON arrays instead of str() fallback
	if value is PackedByteArray:
		var arr: Array = []
		for item in value:
			arr.append(item)
		return arr
	if value is PackedInt32Array or value is PackedInt64Array:
		var arr: Array = []
		for item in value:
			arr.append(item)
		return arr
	if value is PackedFloat32Array or value is PackedFloat64Array:
		var arr: Array = []
		for item in value:
			arr.append(item)
		return arr
	if value is PackedStringArray:
		var arr: Array = []
		for item in value:
			arr.append(item)
		return arr
	if value is PackedVector2Array:
		var arr: Array = []
		for item in value:
			arr.append({"x": item.x, "y": item.y})
		return arr
	if value is PackedVector3Array:
		var arr: Array = []
		for item in value:
			arr.append({"x": item.x, "y": item.y, "z": item.z})
		return arr
	if value is PackedColorArray:
		var arr: Array = []
		for item in value:
			arr.append({"r": item.r, "g": item.g, "b": item.b, "a": item.a})
		return arr
	if value is Array:
		var arr: Array = []
		for item in value:
			arr.append(_variant_to_json(item))
		return arr
	if value is Dictionary:
		var dict: Dictionary = {}
		for key in value:
			dict[str(key)] = _variant_to_json(value[key])
		return dict
	if value is Object:
		if not is_instance_valid(value):
			return null
		if value is Node:
			var node_ref: Node = value
			return {"_type": "Node", "class": node_ref.get_class(), "name": node_ref.name, "id": node_ref.get_instance_id(), "path": str(node_ref.get_path()) if node_ref.is_inside_tree() else ""}
		if value is Resource:
			var res_ref: Resource = value
			return {"_type": "Resource", "class": res_ref.get_class(), "id": res_ref.get_instance_id(), "path": res_ref.resource_path}
		return {"_type": "Object", "class": value.get_class(), "id": value.get_instance_id()}
	# Fallback: convert to string
	return str(value)


# --- Helper: Convert JSON value back to Godot Variant ---
func _json_to_variant(value: Variant, type_hint: String = "") -> Variant:
	if value == null:
		return null
	if value is String and type_hint != "" and type_hint != "String":
		var trimmed: String = (value as String).strip_edges()
		if trimmed.begins_with("{") or trimmed.begins_with("["):
			var parser: JSON = JSON.new()
			if parser.parse(trimmed) == OK:
				value = parser.data
	# type_hint 大小写不敏感（提示里写的是 vector2/color，历史调用里也有 Vector2）。
	# 标量提示（int/float/string/bool）也在这里真正转换，而不是原样透传后
	# 在类型校验处报一句猜谜式的 mismatch。
	if type_hint != "" and not value is Dictionary and not value is Array:
		match type_hint.to_lower():
			"int":
				return int(value)
			"float":
				return float(value)
			"string", "str":
				return str(value)
			"bool", "boolean":
				if value is String:
					return (value as String).to_lower() == "true"
				return bool(value)
	var canonical: String = type_hint
	match type_hint.to_lower():
		"vector2": canonical = "Vector2"
		"vector2i": canonical = "Vector2i"
		"vector3": canonical = "Vector3"
		"vector3i": canonical = "Vector3i"
		"color": canonical = "Color"
		"quaternion": canonical = "Quaternion"
		"rect2": canonical = "Rect2"
		"aabb": canonical = "AABB"
		"basis": canonical = "Basis"
		"transform3d": canonical = "Transform3D"
		"transform2d": canonical = "Transform2D"
	if value is Dictionary:
		var dict: Dictionary = value
		# Explicit type hints take priority
		match canonical:
			"Vector2":
				return Vector2(float(dict.get("x", 0)), float(dict.get("y", 0)))
			"Vector2i":
				return Vector2i(int(dict.get("x", 0)), int(dict.get("y", 0)))
			"Vector3":
				return Vector3(float(dict.get("x", 0)), float(dict.get("y", 0)), float(dict.get("z", 0)))
			"Vector3i":
				return Vector3i(int(dict.get("x", 0)), int(dict.get("y", 0)), int(dict.get("z", 0)))
			"Color":
				return Color(float(dict.get("r", 0)), float(dict.get("g", 0)), float(dict.get("b", 0)), float(dict.get("a", 1)))
			"Quaternion":
				return Quaternion(float(dict.get("x", 0)), float(dict.get("y", 0)), float(dict.get("z", 0)), float(dict.get("w", 1)))
			"Rect2":
				var pos: Dictionary = dict.get("position", {"x": 0, "y": 0})
				var sz: Dictionary = dict.get("size", {"x": 0, "y": 0})
				return Rect2(float(pos.get("x", 0)), float(pos.get("y", 0)), float(sz.get("x", 0)), float(sz.get("y", 0)))
			"AABB":
				var aabb_pos: Dictionary = dict.get("position", {"x": 0, "y": 0, "z": 0})
				var aabb_sz: Dictionary = dict.get("size", {"x": 0, "y": 0, "z": 0})
				return AABB(
					Vector3(float(aabb_pos.get("x", 0)), float(aabb_pos.get("y", 0)), float(aabb_pos.get("z", 0))),
					Vector3(float(aabb_sz.get("x", 0)), float(aabb_sz.get("y", 0)), float(aabb_sz.get("z", 0)))
				)
			"Basis":
				var bx: Dictionary = dict.get("x", {"x": 1, "y": 0, "z": 0})
				var by: Dictionary = dict.get("y", {"x": 0, "y": 1, "z": 0})
				var bz: Dictionary = dict.get("z", {"x": 0, "y": 0, "z": 1})
				return Basis(
					Vector3(float(bx.get("x", 0)), float(bx.get("y", 0)), float(bx.get("z", 0))),
					Vector3(float(by.get("x", 0)), float(by.get("y", 0)), float(by.get("z", 0))),
					Vector3(float(bz.get("x", 0)), float(bz.get("y", 0)), float(bz.get("z", 0)))
				)
			"Transform3D":
				var basis_dict: Dictionary = dict.get("basis", {})
				var origin_dict: Dictionary = dict.get("origin", {"x": 0, "y": 0, "z": 0})
				var basis: Basis = _json_to_variant(basis_dict, "Basis") if basis_dict.size() > 0 else Basis.IDENTITY
				var origin: Vector3 = Vector3(float(origin_dict.get("x", 0)), float(origin_dict.get("y", 0)), float(origin_dict.get("z", 0)))
				return Transform3D(basis, origin)
			"Transform2D":
				var tx: Dictionary = dict.get("x", {"x": 1, "y": 0})
				var ty: Dictionary = dict.get("y", {"x": 0, "y": 1})
				var t_origin: Dictionary = dict.get("origin", {"x": 0, "y": 0})
				return Transform2D(
					Vector2(float(tx.get("x", 0)), float(tx.get("y", 0))),
					Vector2(float(ty.get("x", 0)), float(ty.get("y", 0))),
					Vector2(float(t_origin.get("x", 0)), float(t_origin.get("y", 0)))
				)
		# Auto-detect from dict keys
		if dict.has("basis") and dict.has("origin"):
			return _json_to_variant(dict, "Transform3D")
		if dict.has("r") and dict.has("g") and dict.has("b"):
			return Color(float(dict.get("r", 0)), float(dict.get("g", 0)), float(dict.get("b", 0)), float(dict.get("a", 1)))
		if dict.has("x") and dict.has("y") and dict.has("z") and dict.has("w"):
			return Quaternion(float(dict.get("x", 0)), float(dict.get("y", 0)), float(dict.get("z", 0)), float(dict.get("w", 1)))
		if dict.has("position") and dict.has("size"):
			var pos_dict: Dictionary = dict["position"]
			var size_dict: Dictionary = dict["size"]
			if pos_dict.has("z") or size_dict.has("z"):
				return _json_to_variant(dict, "AABB")
			return _json_to_variant(dict, "Rect2")
		if dict.has("x") and dict.has("y") and dict.has("z"):
			return Vector3(float(dict.get("x", 0)), float(dict.get("y", 0)), float(dict.get("z", 0)))
		if dict.has("x") and dict.has("y") and dict.size() == 2:
			return Vector2(float(dict.get("x", 0)), float(dict.get("y", 0)))
		return value
	return value


# --- Helper: Convert JSON value using node's property type info ---
func _json_to_variant_for_property(node: Node, property: String, value: Variant) -> Variant:
	for prop in node.get_property_list():
		if prop["name"] == property:
			var type_id: int = prop.get("type", 0)
			match type_id:
				TYPE_VECTOR2:
					return _json_to_variant(value, "Vector2")
				TYPE_VECTOR2I:
					return _json_to_variant(value, "Vector2i")
				TYPE_VECTOR3:
					return _json_to_variant(value, "Vector3")
				TYPE_VECTOR3I:
					return _json_to_variant(value, "Vector3i")
				TYPE_COLOR:
					return _json_to_variant(value, "Color")
				TYPE_QUATERNION:
					return _json_to_variant(value, "Quaternion")
				TYPE_RECT2:
					return _json_to_variant(value, "Rect2")
				TYPE_AABB:
					return _json_to_variant(value, "AABB")
				TYPE_BASIS:
					return _json_to_variant(value, "Basis")
				TYPE_TRANSFORM3D:
					return _json_to_variant(value, "Transform3D")
				TYPE_TRANSFORM2D:
					return _json_to_variant(value, "Transform2D")
				TYPE_BOOL:
					if value is String:
						return value.to_lower() == "true"
					return bool(value)
				TYPE_INT:
					return int(value)
				TYPE_FLOAT:
					return float(value)
			break
	# No type info found, use raw value or auto-detect
	return _json_to_variant(value)


## 对象声明的全部属性名（含不可见但可 set 的），用于校验用户传入的属性键。
func _object_property_names(obj: Object) -> Array:
	var names: Array = []
	for prop in obj.get_property_list():
		var prop_name: String = str(prop.get("name", ""))
		if not prop_name.is_empty() and not names.has(prop_name):
			names.append(prop_name)
	return names


# --- Color parameter parsing ---
# 接受 {"r","g","b","a"}（0..1）、[r,g,b] 数组，或 "#rrggbb"/"rrggbb" 字符串。
# 返回 {"ok": true, "color": Color} 或 {"ok": false, "error": String}。
# 存在的理由：以前直接把 params["color"] 赋给 Dictionary，传字符串会触发
# 类型断言错误、函数在 _send_response 之前中止，客户端只看到 timeout。
func _parse_color_param(value: Variant) -> Dictionary:
	if value == null:
		return {"ok": true, "color": Color(1, 0, 0, 1)}
	if value is Color:
		return {"ok": true, "color": value}
	if value is Dictionary:
		var d: Dictionary = value
		return {"ok": true, "color": Color(float(d.get("r", 1)), float(d.get("g", 0)), float(d.get("b", 0)), float(d.get("a", 1)))}
	if value is Array:
		var a: Array = value
		if a.size() < 3:
			return {"ok": false, "error": "color array needs at least [r, g, b]"}
		return {"ok": true, "color": Color(float(a[0]), float(a[1]), float(a[2]), float(a[3]) if a.size() > 3 else 1.0)}
	if value is String:
		var s: String = (value as String).strip_edges().trim_prefix("#")
		if s.length() != 6 and s.length() != 8:
			return {"ok": false, "error": "color string must be 6 or 8 hex digits, got \"%s\"" % value}
		return {"ok": true, "color": Color.html(s)}
	return {"ok": false, "error": "unsupported color type: %s" % type_string(typeof(value))}


# --- Condition helpers (wait_for) ---
func _cond_numeric(v: Variant) -> Variant:
	if v is int or v is float:
		return v
	if v is String and v.length() <= 20 and v.is_valid_int():
		return v.to_int()
	return null


func _cond_bound(x: Variant, actual: Variant) -> Variant:
	if actual is int:
		if x is String and x.length() <= 20 and x.is_valid_int() and str(x.to_int()) == x:
			return x.to_int()
		if x is float and floor(x) == x and absf(x) <= 9007199254740991.0:
			return int(x)
	return x


func _cond_equal(a: Variant, b: Variant) -> bool:
	if typeof(a) != typeof(b):
		if not ((a is int or a is float) and (b is int or b is float)):
			return false
		var whole: Variant = a if a is int else b
		return absf(float(whole)) <= 9007199254740991.0 and float(a) == float(b)
	if a is Array:
		if (a as Array).size() != (b as Array).size():
			return false
		for i in (a as Array).size():
			if not _cond_equal((a as Array)[i], (b as Array)[i]):
				return false
		return true
	if a is Dictionary:
		if (a as Dictionary).size() != (b as Dictionary).size():
			return false
		for k in (a as Dictionary):
			if not (b as Dictionary).has(k) or not _cond_equal((a as Dictionary)[k], (b as Dictionary)[k]):
				return false
		return true
	return a == b


func _cond_matches(value: Variant, op: String, expected_raw: Variant, min_raw: Variant, max_raw: Variant, tolerance: float, relative_tolerance: float, initial: Variant) -> bool:
	var expected: Variant = _cond_bound(expected_raw, value)
	if op == "changed":
		if typeof(value) != typeof(initial) and not ((value is int or value is float) and (initial is int or initial is float)):
			return true
		return not _cond_equal(value, initial)
	if op == "contains":
		if value is String:
			return str(expected) in (value as String)
		if value is Array:
			for item in (value as Array):
				if _cond_equal(item, expected):
					return true
			return false
		if value is Dictionary:
			return (value as Dictionary).has(expected) or (value as Dictionary).has(str(expected))
		return false
	if op == "eq" or op == "ne":
		var equal: bool = _cond_equal(value, expected)
		return equal if op == "eq" else not equal
	if not (value is int or value is float):
		return false
	var expected_num: Variant = _cond_numeric(expected_raw)
	if op == "approx":
		if expected_num == null or not (expected_num is int or expected_num is float):
			return false
		if value is int and (float(value) > 9007199254740991.0 or float(value) < -9007199254740991.0):
			return false
		var tol: float = maxf(tolerance, absf(float(expected_num)) * relative_tolerance)
		return absf(float(value) - float(expected_num)) <= tol
	if op == "between":
		var low: Variant = _cond_numeric(min_raw)
		var high: Variant = _cond_numeric(max_raw)
		if low == null or high == null:
			return false
		return float(value) >= float(low) and float(value) <= float(high)
	if expected_num == null:
		return false
	match op:
		"gt":
			return float(value) > float(expected_num)
		"gte":
			return float(value) >= float(expected_num)
		"lt":
			return float(value) < float(expected_num)
		"lte":
			return float(value) <= float(expected_num)
	return false

