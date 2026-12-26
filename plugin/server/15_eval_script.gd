## 领域模块：eval_script
extends "14_input_keys.gd"

# --- Eval: Execute arbitrary GDScript at runtime ---
## @note Code is wrapped in `func _run():` — write `return <expr>` to get a value; a bare expression only yields null. Dictionary keys must be quoted: return {"need": 1}, not {need: 1}. Do not use `:=` on a Variant (dict.get(), array[i]): write `var x: Variant = ...` or plain `=`. Variables declared inside if/for/while are block-scoped. Space-only indentation is normalized to tabs automatically; genuinely mixed space+tab indentation is rejected. `$Path` and `self` refer to the detached eval Node, not your scene: use get_tree().root.get_node("/root/..."). Runtime errors do not raise into eval; their backtrace appears in godot_get_debug_output (the plugin also attaches runtime_error when it captures it). Do not queue_free() a node while its _input/_process callback is still running — use call_deferred("queue_free") or free it afterward.
func _cmd_eval(params: Dictionary) -> void:
	if _local_debugger:
		_send_response({"error": EVAL_DEBUGGER_REFUSAL, "diagnosis": "debugger-trap", "next": "run the code with godot_run_headless --script, or restart the instance without debug:true"})
		return
	var code: String = str(params.get("code", ""))
	if code.is_empty():
		_send_response({"error": "No code provided"})
		return

	# 包装壳固定用 tab 缩进；用户片段由 _indent_code 归一化缩进后接在 func _run(): 下。
	var script_source: String = "extends Node\n\nfunc execute():\n\tvar __result = null\n\t__result = await _run()\n\treturn __result\n\nfunc _run():\n" + _indent_code(code) + "\n"
	var slot: Dictionary = _eval_slot_for(script_source)
	if slot.is_empty():
		_send_response({"error": "All eval slots in use. Wait a frame, or release stored script references."})
		return
	var err: int = int(slot.get("error", 1))
	if not bool(slot.get("compiled", false)):
		# 只回一个错误码等于没说：ERR_PARSE_ERROR (43) 不指位置。Godot 也没有
		# 暴露 parse 消息的 API（get_error_line 在 4.x 上不存在），所以把包装后的
		# 源码、用户代码起始行和最常见的坑按序给出；插件还会把引擎原话附上。
		var start_line: int = _eval_user_start_line(script_source)
		var causes: PackedStringArray = PackedStringArray()
		if _mixed_indent(code):
			causes.append("mixed indentation: your snippet mixes tabs and spaces in code indentation — use one style (spaces-only is normalized automatically)")
		else:
			causes.append("indentation/line break: continuation lines of a multi-line string or bracket must keep their original indentation")
		causes.append("dictionary keys must be quoted: write {\"need\": value}, not {need: value} (unquoted keys are parsed as identifiers)")
		causes.append("do not use := when the right side is a Variant (dict.get(), array[i], a bare name from get_node()); write `var x: Variant = ...` or plain `var x = ...`")
		causes.append("variables declared inside if / for / while are block-scoped and invisible after the block; declare them before the block")
		causes.append("eval runs in a detached Node: `$Path` / `self` / scene node names are NOT in scope — use get_tree().root.get_node(\"/root/X\") or get_tree().current_scene")
		causes.append("unbalanced brackets or quotes in the snippet")
		var hint: String = "Check these in order: "
		for i in causes.size():
			if i > 0:
				hint += "; "
			hint += "(%d) %s" % [i + 1, causes[i]]
		hint += ". Your code starts at line %d of source_code." % start_line
		_send_response({
			"error": "Failed to compile GDScript (error %d)" % err,
			"error_code": err,
			"user_code_start_line": start_line,
			"source_code": script_source,
			"hint": hint,
		})
		return

	var temp_node: Node = Node.new()
	temp_node.set_script(slot["script"])
	# Allow eval to work even when game is paused
	temp_node.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(temp_node)

	var result: Variant = null
	if temp_node.has_method("execute"):
		result = await temp_node.execute()

	if is_instance_valid(temp_node):
		temp_node.queue_free()
	var payload: Dictionary = {"success": true, "result": _variant_to_json(result)}
	if result == null:
		# 静默的 null 最误导：分不清「本来就算出 null」和「运行时报错被吞了」。
		payload["note"] = "eval returned null. Either your code evaluated to null on purpose, or it hit a runtime error (null node path, missing property): GDScript errors do not propagate into eval, so the real backtrace is only in godot_get_debug_output. eval also runs in a detached Node — `$Path` and `self` do not refer to your scene; use get_tree().root.get_node(\"...\")."
	_send_response(payload)


## 用户片段在包装后源码里的起始行（1-based），用于对照 source_code。
func _eval_user_start_line(source: String) -> int:
	var lines: PackedStringArray = source.split("\n")
	for i in lines.size():
		if lines[i].begins_with("func _run():"):
			return i + 2
	return 0


## 编译槽复用：GDScript.new() + reload() 每次新建会在部分引擎构建上累计脚本
## 引用；这里复用编译槽，每次执行仍新建独立 Node（不复用执行态）。最多 96 槽。
func _eval_slot_references(slot: Dictionary) -> int:
	var script: GDScript = slot["script"]
	return script.get_reference_count()


func _eval_compile_slot(slot: Dictionary, source: String) -> void:
	var script: GDScript = slot["script"]
	script.source_code = source
	slot["source"] = source
	slot["error"] = script.reload()
	slot["compiled"] = int(slot["error"]) == OK


func _eval_slot_for(source: String) -> Dictionary:
	var idle: Dictionary = {}
	for slot in _eval_pool:
		if str(slot.get("source", "")) == source and bool(slot.get("compiled", false)):
			return slot
		if idle.is_empty() and _eval_slot_references(slot) <= int(slot.get("baseline", 0)):
			idle = slot
	if idle.is_empty():
		if _eval_pool.size() >= EVAL_MAX_SLOTS:
			return {}
		idle = {"script": GDScript.new(), "baseline": 0, "compiled": false, "source": "", "error": OK}
		_eval_pool.append(idle)
	_eval_compile_slot(idle, source)
	idle["baseline"] = _eval_slot_references(idle)
	return idle


## 跟踪跨行字符串引号状态：续行里绝不能插入包装缩进（否则会改写字符串字面量）。
func _eval_scan_quote(line: String, quote: String) -> String:
	var i: int = 0
	while i < line.length():
		var c: String = line[i]
		if quote != "":
			if c == "\\":
				i += 2
				continue
			if c == quote[0] and line.substr(i, quote.length()) == quote:
				i += quote.length()
				quote = ""
				continue
		elif c == "#":
			break
		elif c == "'" or c == "\"":
			var triple: String = c.repeat(3)
			quote = triple if line.substr(i, 3) == triple else c
			i += quote.length()
			continue
		i += 1
	return quote


## 缩进归一化：把真实代码行的缩进映射到有序层级并统一成 tab；纯空格缩进可用，
## 真正混用空格和 tab 会标记 mixed（编译仍失败，并在 hint 里指出来）。
func _eval_normalize_indent(code: String) -> Dictionary:
	var lines: Array = code.replace("\r\n", "\n").replace("\r", "\n").split("\n")
	var indent_lines: Dictionary = {}
	var widths: Dictionary = {0: 0}
	var quote: String = ""
	var spaces: bool = false
	var tabs: bool = false
	for i in lines.size():
		var line: String = lines[i]
		if quote == "":
			var n: int = 0
			while n < line.length() and (line[n] == " " or line[n] == "\t"):
				n += 1
			if n < line.length() and line[n] != "#":
				indent_lines[i] = n
				widths[n] = 0
				var indent: String = line.left(n)
				spaces = spaces or " " in indent
				tabs = tabs or "\t" in indent
		quote = _eval_scan_quote(line, quote)
	var order: Array = widths.keys()
	order.sort()
	for level in order.size():
		widths[order[level]] = level
	for i in indent_lines:
		var n2: int = int(indent_lines[i])
		if spaces and not tabs:
			lines[i] = "\t".repeat(1 + int(widths[n2])) + str(lines[i]).substr(n2)
		else:
			lines[i] = "\t" + str(lines[i])
	return {"source": "\n".join(PackedStringArray(lines)) + "\n", "mixed": spaces and tabs}


## 用户片段是否真正混用空格与 tab 缩进（纯空格现在会被归一化，不再算混用）。
func _mixed_indent(code: String) -> bool:
	return bool(_eval_normalize_indent(code).get("mixed", false))


func _indent_code(code: String) -> String:
	return str(_eval_normalize_indent(code).get("source", ""))


func _cmd_script(params: Dictionary) -> void:
	var node_path: String = params.get("node_path", "")
	var node: Node = get_tree().root.get_node_or_null(node_path)
	if node == null:
		_send_response({"error": "Node not found: %s" % node_path})
		return
	var action: String = params.get("action", "get_source")
	match action:
		"get_source":
			var s = node.get_script()
			if s == null:
				_send_response({"success": true, "has_script": false})
				return
			_send_response({"success": true, "has_script": true, "source": s.source_code if s is GDScript else "", "path": s.resource_path})
		"attach":
			var source: String = params.get("source", "")
			if source.is_empty():
				_send_response({"error": "source is required for attach"})
				return
			if _local_debugger:
				_send_response({"error": EVAL_DEBUGGER_REFUSAL, "diagnosis": "debugger-trap", "next": "restart without debug:true, or run a script with godot_run_headless --script"})
				return
			var s: GDScript = GDScript.new()
			s.source_code = source
			var err: int = s.reload()
			if err != OK:
				_send_response({"error": "Script compile error: %d" % err})
				return
			node.set_script(s)
			_send_response({"success": true, "action": "attach", "node_path": node_path})
		"detach":
			node.set_script(null)
			_send_response({"success": true, "action": "detach", "node_path": node_path})
		_:
			_unknown_action("script", action)


## 解析表达式求值的基础对象：显式 base_path（绝对路径），否则 current_scene（回退 /root）。
func _resolve_expression_base(base_path: String) -> Dictionary:
	if base_path != "":
		if not base_path.begins_with("/"):
			return {"ok": false, "error": "base_path must be an absolute node path from /root, got: %s" % base_path}
		var node: Node = get_tree().root.get_node_or_null(base_path)
		if node == null:
			return {"ok": false, "error": "base_path not found: %s" % base_path}
		return {"ok": true, "base": node}
	var scene: Node = get_tree().current_scene
	if scene != null:
		return {"ok": true, "base": scene}
	return {"ok": true, "base": get_tree().root}


## 用 Expression 求值一条 GDScript 表达式（base 上解析属性/方法）。
## 返回 {ok:true, value, json} 或 {ok:false, error, error_line?, value?}。
func _eval_expression(expr: String, base: Object) -> Dictionary:
	var e: Expression = Expression.new()
	var perr: int = e.parse(expr, PackedStringArray())
	if perr != OK:
		return {"ok": false, "error": "expression parse error: %s" % e.get_error_text()}
	var value: Variant = e.execute([], base, false)
	if e.has_execute_failed():
		return {"ok": false, "error": "expression evaluation failed: %s" % e.get_error_text(), "value": _variant_to_json(value)}
	return {"ok": true, "value": value, "json": _variant_to_json(value)}

