## 领域模块：eval_script
extends "14_input_keys.gd"

# --- Eval: Execute arbitrary GDScript at runtime ---
## @note Code is wrapped in `func _run():` — write `return <expr>` to get a value; a bare expression only yields null. Dictionary keys must be quoted: return {"need": 1}, not {need: 1}. Lenient preprocessing (default; pass `lenient:false` to disable) compiles the snippet first and, if that fails, retries with `:=` rewritten to `=` (safe for Variant values such as dict.get()/array[i]) and Single-line `if/elif/else/for/while` with `;` split onto separate lines at the same indent (otherwise strict mode reports single_line_compound; use multiple lines or a ternary); applied fixes come back as `auto_fixed:true` plus `auto_fixes`. Variables declared inside if/for/while are block-scoped. Space-only indentation is normalized to tabs automatically; genuinely mixed space+tab indentation is rejected. A persistent `scratch` Dictionary lives on the game instance and is available in every eval as `scratch`: read/write `scratch["key"]` across evals; optional params `scratch:{...}` merge entries before running and `scratch_clear:true` empties it first; the reply lists non-empty `scratch_keys`. `$Path`, `self` and bare `get_node("...")` are resolved against current_scene (fallback /root); absolute `get_tree().root.get_node("/root/...")` also works. Runtime errors do not raise into eval; their backtrace appears in godot_get_debug_output (the plugin also attaches runtime_error when it captures it). Do not queue_free() a node while its _input/_process callback is still running — use call_deferred("queue_free") or free it afterward.
func _cmd_eval(params: Dictionary) -> void:
	if _local_debugger:
		_send_response({"error": EVAL_DEBUGGER_REFUSAL, "diagnosis": "debugger-trap", "next": "run the code with godot_run_headless --script, or restart the instance without debug:true"})
		return
	var code: String = str(params.get("code", ""))
	if code.is_empty():
		_send_response({"error": "No code provided"})
		return

	# 持久 scratch：先按需清空，再合并本次传入的键值（编译前处理，失败也保留合并结果）。
	if bool(params.get("scratch_clear", false)):
		_eval_scratch.clear()
	var scratch_raw: Variant = params.get("scratch", null)
	if scratch_raw != null:
		if not (scratch_raw is Dictionary):
			_send_response({"error": "scratch must be an object of key/value pairs", "accepted_type": "object"})
			return
		for scratch_key in (scratch_raw as Dictionary).keys():
			_eval_scratch[str(scratch_key)] = (scratch_raw as Dictionary)[scratch_key]
	var lenient: bool = bool(params.get("lenient", true))
	var context_code: String = _eval_rewrite_context(code)

	# 严格模式保留旧行为：单行复合语句里的分号会把后续语句全部吞进 if/for/while 体，
	# 直接明确拒绝（默认宽松模式会尝试拆行后再编译）。
	if not lenient:
		var inline_line: int = _eval_inline_compound_line(context_code)
		if inline_line > 0:
			var preview_source: String = EVAL_HEADER + _indent_code(context_code) + "\n"
			var inline_fix: String = "Split the statements onto separate lines (put the second return on its own line) or use a ternary expression: return \"a\" if cond else b."
			_send_response({
				"error": "Single-line compound statement with ';' on line %d cannot be used in eval" % inline_line,
				"error_kind": "single_line_compound",
				"line_in_your_code": inline_line,
				"user_code_start_line": _eval_user_start_line(preview_source),
				"source_code": preview_source,
				"eval_fix": inline_fix,
				"hint": "GDScript treats every ';'-separated statement after `if cond:` as part of the inline body, so `if cond: return \"none\"; return x` returns null when cond is false. " + inline_fix,
			})
			return

	# 宽松预处理：原文先编译；失败后再尝试把 := 改成 =、把单行分号复合句拆成多行。
	var original_source: String = EVAL_HEADER + _indent_code(context_code) + "\n"
	var script_source: String = original_source
	var lenient_res: Dictionary = {"code": context_code, "fixes": [], "split_lines": []}
	if lenient:
		lenient_res = _eval_lenient_source(code)
	var lenient_code: String = str(lenient_res.get("code", code))
	var lenient_context_code: String = _eval_rewrite_context(lenient_code)
	var lenient_source: String = EVAL_HEADER + _indent_code(lenient_context_code) + "\n"
	var fixes: Array = lenient_res.get("fixes", []) if lenient else []
	var slot: Dictionary = {}
	var auto_fixed: bool = false
	var split_lines: Array = lenient_res.get("split_lines", []) if lenient else []
	if lenient and not split_lines.is_empty():
		# 单行 ';' 复合句本身通常能编译，但语义会把后续语句吞进 if 体：
		# 直接采用拆行后的源码，避免运行出静默 null。
		slot = _eval_slot_for(lenient_source)
		script_source = lenient_source
		if not slot.is_empty() and bool(slot.get("compiled", false)):
			auto_fixed = true
	elif lenient_source != original_source:
		var original_slot: Dictionary = _eval_slot_for(original_source)
		if not original_slot.is_empty() and bool(original_slot.get("compiled", false)):
			slot = original_slot
			fixes = []
		else:
			var lenient_slot: Dictionary = _eval_slot_for(lenient_source)
			if not lenient_slot.is_empty() and bool(lenient_slot.get("compiled", false)):
				slot = lenient_slot
				script_source = lenient_source
				auto_fixed = true
			else:
				slot = lenient_slot if not lenient_slot.is_empty() else original_slot
				script_source = lenient_source
	else:
		slot = _eval_slot_for(original_source)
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
		causes.append("`$Path` / `self` / bare get_node(\"...\") resolve against current_scene (fallback /root); for autoloads use get_tree().root.get_node(\"/root/X\"), and prefer absolute paths when the current scene is unclear")
		causes.append("unbalanced brackets or quotes in the snippet")
		var hint: String = "Check these in order: "
		for i in causes.size():
			if i > 0:
				hint += "; "
			hint += "(%d) %s" % [i + 1, causes[i]]
		hint += ". Your code starts at line %d of source_code." % start_line
		var fail_payload: Dictionary = {
			"error": "Failed to compile GDScript (error %d)" % err,
			"error_code": err,
			"user_code_start_line": start_line,
			"source_code": script_source,
			"hint": hint,
		}
		if lenient and lenient_code != context_code:
			fail_payload["lenient_attempt"] = true
			fail_payload["lenient_fixes_tried"] = fixes
			fail_payload["lenient_code"] = lenient_code
		_send_response(fail_payload)
		return

	var temp_node: Node = Node.new()
	temp_node.set_script(slot["script"])
	# $Path / self / bare get_node(...) 都落到当前场景（没有 current_scene 时退回 root）。
	temp_node.set("__eval_scene", _eval_context_scene())
	# 同一个 scratch 字典按引用共享：用户代码里的写入在下次 eval 仍可见。
	temp_node.set("scratch", _eval_scratch)
	# Allow eval to work even when game is paused
	temp_node.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(temp_node)

	var result: Variant = null
	if temp_node.has_method("execute"):
		result = await temp_node.execute()

	if is_instance_valid(temp_node):
		temp_node.queue_free()
	var payload: Dictionary = {"success": true, "result": _variant_to_json(result)}
	if auto_fixed:
		payload["auto_fixed"] = true
		payload["auto_fixes"] = fixes
		payload["auto_fixed_code"] = lenient_code
	if not _eval_scratch.is_empty():
		var scratch_keys: Array = _eval_scratch.keys()
		scratch_keys.sort()
		payload["scratch_keys"] = scratch_keys.slice(0, 64)
	if result == null:
		# 静默的 null 最误导：分不清「本来就算出 null」和「运行时报错被吞了」。
		payload["note"] = "eval returned null. Either your code evaluated to null on purpose, or it hit a runtime error (null node path, missing property): GDScript errors do not propagate into eval, so the real backtrace is only in godot_get_debug_output. `$Path`, `self` and bare get_node(\"...\") target current_scene (fallback /root); for autoloads use get_tree().root.get_node(\"/root/...\")."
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


## eval 的当前场景基准：优先 current_scene，未切场景时退回 /root。
func _eval_context_scene() -> Node:
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	if tree.current_scene != null:
		return tree.current_scene
	return tree.root


func _eval_is_ident_start(ch: String) -> bool:
	var u: int = ch.unicode_at(0)
	return (u >= 65 and u <= 90) or (u >= 97 and u <= 122) or u == 95


func _eval_is_ident_char(ch: String) -> bool:
	var u: int = ch.unicode_at(0)
	return _eval_is_ident_start(ch) or (u >= 48 and u <= 57)


func _eval_is_path_char(ch: String) -> bool:
	return _eval_is_ident_char(ch) or ch == "/" or ch == "@"


## 把用户片段里的 `$Path`、`self`、裸 `get_node("...")` 改写到当前场景：
## 包装 Node 是服务桥的子节点（游离于场景之外），不改写的话 `$Path`/`self`
## 会落在包装 Node 上，而不是游戏场景根节点。
func _eval_rewrite_context(code: String) -> String:
	var out: String = ""
	var i: int = 0
	var n: int = code.length()
	var prev_sig: String = ""
	while i < n:
		var c: String = code[i]
		if c == "#":
			var end_c: int = code.find("\n", i)
			if end_c < 0:
				out += code.substr(i)
				break
			out += code.substr(i, end_c - i)
			i = end_c
			continue
		if c == "\"" or c == "'":
			var q_start: int = i
			var q: String = c
			var triple: bool = code.substr(i, 3) == q.repeat(3)
			var j: int = i + (3 if triple else 1)
			if triple:
				while j < n:
					if code[j] == "\\":
						j += 2
						continue
					if code.substr(j, 3) == q.repeat(3):
						j += 3
						break
					j += 1
			else:
				while j < n:
					if code[j] == "\\":
						j += 2
						continue
					if code[j] == q:
						j += 1
						break
					if code[j] == "\n":
						break
					j += 1
			out += code.substr(q_start, j - q_start)
			i = j
			prev_sig = q
			continue
		if c == "$":
			if i + 1 < n and (code[i + 1] == "\"" or code[i + 1] == "'"):
				var q2: String = code[i + 1]
				var k: int = i + 2
				while k < n:
					if code[k] == "\\":
						k += 2
						continue
					if code[k] == q2:
						k += 1
						break
					k += 1
				out += "__eval_scene.get_node(" + code.substr(i + 1, k - (i + 1)) + ")"
				i = k
				prev_sig = ")"
				continue
			var p0: int = i + 1
			var p1: int = p0
			while p1 < n and _eval_is_path_char(code[p1]):
				p1 += 1
			if p1 == p0:
				out += c
				i += 1
				prev_sig = c
				continue
			var node_path: String = code.substr(p0, p1 - p0)
			out += "__eval_scene.get_node(\"" + node_path.replace("\\", "\\\\").replace("\"", "\\\"") + "\")"
			i = p1
			prev_sig = ")"
			continue
		if _eval_is_ident_start(c) and (i == 0 or not _eval_is_ident_char(code[i - 1])):
			var w0: int = i
			var w1: int = i + 1
			while w1 < n and _eval_is_ident_char(code[w1]):
				w1 += 1
			var word: String = code.substr(w0, w1 - w0)
			if word == "self":
				out += "__eval_scene"
			elif (word == "get_node" or word == "get_node_or_null") and prev_sig != ".":
				out += "__eval_scene." + word
			else:
				out += word
			prev_sig = word.substr(word.length() - 1, 1)
			i = w1
			continue
		out += c
		if c != " " and c != "\t" and c != "\n" and c != "\r":
			prev_sig = c
		i += 1
	return out


## 返回第一条「单行 if/elif/else/for/while 里带分号且后面还有语句」的行号（1-based）。
## 这类写法在 GDScript 里会把分号后的语句全部算进内联体，条件不成立时直接落空。
func _eval_inline_compound_line(code: String) -> int:
	var lines: PackedStringArray = code.replace("\r\n", "\n").replace("\r", "\n").split("\n")
	var quote: String = ""
	var kw_re: RegEx = RegEx.new()
	kw_re.compile("^(?:if|elif|else|for|while)\\b")
	for li in lines.size():
		var line: String = lines[li]
		var code_line: String = ""
		var i: int = 0
		var entered_in_quote: bool = quote != ""
		while i < line.length():
			var c: String = line[i]
			if quote != "":
				if c == "\\":
					code_line += "  "
					i += 2
					continue
				if quote.length() == 3:
					if line.substr(i, 3) == quote:
						code_line += "   "
						i += 3
						quote = ""
						continue
				elif c == quote:
					code_line += " "
					i += 1
					quote = ""
					continue
				code_line += " "
				i += 1
				continue
			if c == "#":
				break
			if c == "\"" or c == "'":
				var triple: String = c.repeat(3)
				if line.substr(i, 3) == triple:
					quote = triple
					code_line += "   "
					i += 3
				else:
					quote = c
					code_line += " "
					i += 1
				continue
			code_line += c
			i += 1
		if entered_in_quote:
			continue
		var trimmed: String = code_line.strip_edges()
		if trimmed == "" or kw_re.search(trimmed) == null:
			continue
		var depth: int = 0
		var colon_at: int = -1
		for j in trimmed.length():
			var ch: String = trimmed[j]
			if ch == "(" or ch == "[" or ch == "{":
				depth += 1
			elif ch == ")" or ch == "]" or ch == "}":
				depth -= 1
			elif ch == ":" and depth == 0:
				colon_at = j
				break
		if colon_at < 0:
			continue
		if trimmed.substr(colon_at + 1).strip_edges() == "":
			continue
		depth = 0
		for k in range(colon_at + 1, trimmed.length()):
			var ch2: String = trimmed[k]
			if ch2 == "(" or ch2 == "[" or ch2 == "{":
				depth += 1
			elif ch2 == ")" or ch2 == "]" or ch2 == "}":
				depth -= 1
			elif ch2 == ";" and depth == 0:
				if trimmed.substr(k + 1).strip_edges() != "":
					return li + 1
	return -1


## 宽松预处理：把 := 改为 =（对 Variant 安全），并把单行 if/for/while 里的 ';' 拆成多行。
## 只在原文编译失败后作为候选尝试，返回实际应用的 fixes 供回执说明。
func _eval_lenient_source(code: String) -> Dictionary:
	var fixes: Array = []
	var out: String = code.replace("\r\n", "\n").replace("\r", "\n")
	var replaced: String = _eval_rewrite_colon_assign(out)
	if replaced != out:
		fixes.append("replaced ':=' with '=' (safe when the right side is a Variant such as dict.get()/array[i])")
		out = replaced
	var split_res: Dictionary = _eval_split_inline_compounds(out)
	var split_lines: Array = split_res.get("lines", [])
	if not split_lines.is_empty():
		out = str(split_res.get("code", out))
		var line_text: String = ""
		for i in split_lines.size():
			if i > 0:
				line_text += ", "
			line_text += str(split_lines[i])
		fixes.append("split single-line compound statement(s) with ';' on line(s) %s into separate lines (statements after ';' now run outside the inline body)" % line_text)
	return {"code": out, "fixes": fixes, "split_lines": split_lines}


## 把字符串/注释之外的 `:=` 改成 `=`。字符串与注释逐字保留，不碰三元表达式或字典冒号。
func _eval_rewrite_colon_assign(code: String) -> String:
	var out: String = ""
	var i: int = 0
	var n: int = code.length()
	var quote: String = ""
	while i < n:
		var c: String = code[i]
		if quote != "":
			if c == "\\" and i + 1 < n:
				out += code.substr(i, 2)
				i += 2
				continue
			if quote.length() == 3:
				if code.substr(i, 3) == quote:
					out += quote
					i += 3
					quote = ""
					continue
			elif c == quote:
				quote = ""
			out += c
			i += 1
			continue
		if c == "#":
			var end_i: int = code.find("\n", i)
			if end_i < 0:
				out += code.substr(i)
				break
			out += code.substr(i, end_i - i)
			i = end_i
			continue
		if c == "\"" or c == "'":
			var triple: String = c.repeat(3)
			if code.substr(i, 3) == triple:
				quote = triple
				out += triple
				i += 3
			else:
				quote = c
				out += c
				i += 1
			continue
		if c == ":" and i + 1 < n and code[i + 1] == "=":
			out += "="
			i += 2
			continue
		out += c
		i += 1
	return out


## 把一行里的字符串与注释替换成等长空白，保留原字符下标，供分号/冒号扫描使用。
func _eval_mask_line(line: String, quote_in: String) -> Dictionary:
	var quote: String = quote_in
	var masked: String = ""
	var i: int = 0
	var n: int = line.length()
	while i < n:
		var c: String = line[i]
		if quote != "":
			if c == "\\":
				masked += "  "
				i += 2
				continue
			if quote.length() == 3:
				if line.substr(i, 3) == quote:
					masked += "   "
					i += 3
					quote = ""
					continue
			elif c == quote:
				masked += " "
				i += 1
				quote = ""
				continue
			masked += " "
			i += 1
			continue
		if c == "#":
			masked += " ".repeat(n - i)
			break
		if c == "\"" or c == "'":
			var triple: String = c.repeat(3)
			if line.substr(i, 3) == triple:
				quote = triple
				masked += "   "
				i += 3
			else:
				quote = c
				masked += " "
				i += 1
			continue
		masked += c
		i += 1
	return {"masked": masked, "quote": quote, "entered": quote_in != ""}


## 把单行复合语句 `if cond: a; b` 拆成 `if cond: a` 与下一行同缩进的 `b`。
## 只在宽松模式下使用；返回新代码与实际拆分的原始行号（1-based）。
func _eval_split_inline_compounds(code: String) -> Dictionary:
	var lines: PackedStringArray = code.split("\n")
	var out_lines: Array = []
	var changed_lines: Array = []
	var quote: String = ""
	var kw_re: RegEx = RegEx.new()
	kw_re.compile("^(?:if|elif|else|for|while)\\b")
	for li in lines.size():
		var line: String = lines[li]
		var mask_res: Dictionary = _eval_mask_line(line, quote)
		var masked: String = str(mask_res.get("masked", ""))
		var entered_in_quote: bool = bool(mask_res.get("entered", false))
		quote = str(mask_res.get("quote", ""))
		if entered_in_quote:
			out_lines.append(line)
			continue
		var indent_len: int = 0
		while indent_len < line.length() and (line[indent_len] == " " or line[indent_len] == "\t"):
			indent_len += 1
		var trimmed: String = masked.substr(indent_len).strip_edges()
		if trimmed == "" or kw_re.search(trimmed) == null:
			out_lines.append(line)
			continue
		var depth: int = 0
		var colon_at: int = -1
		for j in range(indent_len, masked.length()):
			var ch: String = masked[j]
			if ch == "(" or ch == "[" or ch == "{":
				depth += 1
			elif ch == ")" or ch == "]" or ch == "}":
				depth -= 1
			elif ch == ":" and depth == 0:
				colon_at = j
				break
		if colon_at < 0 or masked.substr(colon_at + 1).strip_edges() == "":
			out_lines.append(line)
			continue
		var cuts: Array = []
		depth = 0
		for k in range(colon_at + 1, masked.length()):
			var ch2: String = masked[k]
			if ch2 == "(" or ch2 == "[" or ch2 == "{":
				depth += 1
			elif ch2 == ")" or ch2 == "]" or ch2 == "}":
				depth -= 1
			elif ch2 == ";" and depth == 0:
				if masked.substr(k + 1).strip_edges() != "":
					cuts.append(k)
		if cuts.is_empty():
			out_lines.append(line)
			continue
		var indent: String = line.left(indent_len)
		var first: String = line.substr(0, int(cuts[0])).strip_edges(false, true)
		out_lines.append(first)
		var prev: int = int(cuts[0]) + 1
		for ci in cuts.size():
			var cut_end: int = int(cuts[ci + 1]) if ci + 1 < cuts.size() else line.length()
			var segment: String = line.substr(prev, cut_end - prev).strip_edges()
			if segment != "":
				out_lines.append(indent + segment)
			prev = cut_end + 1
		changed_lines.append(li + 1)
	return {"code": "\n".join(PackedStringArray(out_lines)), "lines": changed_lines}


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
## variables：run_sequence 里 store 的变量，按名字注入为 Expression 输入变量，
## 于是 assert 里可以直接写 `hp > 0`，不必再拼完整节点路径。
## 返回 {ok:true, value, json} 或 {ok:false, error, error_kind, hint?, value?}。
func _eval_expression(expr: String, base: Object, variables: Dictionary = {}) -> Dictionary:
	var input_names: PackedStringArray = PackedStringArray()
	var input_values: Array = []
	for raw_key in variables.keys():
		var vname: String = str(raw_key)
		if vname.is_empty() or not _eval_is_ident_start(vname[0]):
			continue
		var valid_name: bool = true
		for ci in range(1, vname.length()):
			if not _eval_is_ident_char(vname[ci]):
				valid_name = false
				break
		if not valid_name:
			continue
		input_names.append(vname)
		input_values.append(variables[raw_key])
	var e: Expression = Expression.new()
	var perr: int = e.parse(expr, input_names)
	if perr != OK:
		var parse_err: String = e.get_error_text()
		var var_list: String = ", ".join(input_names) if not input_names.is_empty() else "(none)"
		return {
			"ok": false,
			"error_kind": "parse",
			"error": "expression parse error: %s (expression: %s)" % [parse_err, expr],
			"hint": "Check GDScript expression syntax. Stored vars available by name: %s." % var_list,
		}
	var value: Variant = e.execute(input_values, base, false)
	if e.has_execute_failed():
		return _eval_expression_failed(expr, base, e.get_error_text(), value)
	return {"ok": true, "value": value, "json": _variant_to_json(value)}


func _eval_base_label(base: Object) -> String:
	var label: String = base.get_class()
	if base is Node and str(base.name) != "":
		label = "%s '%s'" % [label, str(base.name)]
	var scr: Variant = base.get_script()
	if scr is GDScript:
		var gname: String = str((scr as GDScript).get_global_name())
		if gname != "":
			label += " (class_name %s)" % gname
	return label


func _eval_script_method_names(base: Object) -> Array:
	var names: Array = []
	var scr: Variant = base.get_script()
	if scr is GDScript:
		for m in (scr as GDScript).get_script_method_list():
			var mname: String = str(m.get("name", ""))
			if not mname.is_empty() and not names.has(mname):
				names.append(mname)
	names.sort()
	return names.slice(0, 40)


func _eval_script_property_names(base: Object) -> Array:
	var names: Array = []
	for prop in base.get_property_list():
		var usage: int = int(prop.get("usage", 0))
		if (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
		var pname: String = str(prop.get("name", ""))
		if not pname.is_empty() and not names.has(pname):
			names.append(pname)
	names.sort()
	return names.slice(0, 40)


func _eval_method_argc(base: Object, method_name: String) -> int:
	for m in base.get_method_list():
		if str(m.get("name", "")) == method_name:
			var args: Variant = m.get("args", [])
			if args is Array:
				return (args as Array).size()
			return -1
	return -1


## Expression 的 execute 失败时 Godot 只给 "On call to 'x':" 这种半句话。
## 这里对照 base 的真实方法/属性表还原成可执行的报错：方法不存在 / 参数不对 /
## 属性不存在，并附上 name 或 available_methods，避免只看到一截冒号。
func _eval_expression_failed(expr: String, base: Object, raw_text: String, value: Variant) -> Dictionary:
	var detail: String = str(raw_text).strip_edges()
	var base_label: String = _eval_base_label(base)
	var out: Dictionary = {"ok": false, "value": _variant_to_json(value), "error_kind": "execute"}
	var call_re: RegEx = RegEx.new()
	call_re.compile("On call to '([^']+)'")
	var cm: RegExMatch = call_re.search(detail)
	if cm != null:
		var method_name: String = cm.get_string(1)
		out["method"] = method_name
		if not base.has_method(method_name):
			var available: Array = _eval_script_method_names(base)
			out["error_kind"] = "method_not_found"
			out["available_methods"] = available
			var list_text: String = "none" if available.is_empty() else ", ".join(PackedStringArray(available))
			out["error"] = "expression evaluation failed: method not found: '%s' does not exist on %s (expression: %s)" % [method_name, base_label, expr]
			out["hint"] = "Unknown method '%s' on %s. Methods defined by the base's script: %s. Check the spelling, or pass base_path to the node that defines it." % [method_name, base_label, list_text]
			return out
		var argc: int = _eval_method_argc(base, method_name)
		var arg_note: String = ""
		if argc >= 0:
			arg_note = ", takes %d parameter(s)" % argc
			out["parameter_count"] = argc
		out["error_kind"] = "call_failed"
		var shown_detail: String = detail if detail != "" else "Godot reported no detail"
		out["error"] = "expression evaluation failed: call to method '%s' on %s failed (check argument count/types%s; expression: %s; Godot said: %s)" % [method_name, base_label, arg_note, expr, shown_detail]
		out["hint"] = "Method '%s' exists on %s but this call failed; verify the number and types of arguments." % [method_name, base_label]
		return out
	var prop_re: RegEx = RegEx.new()
	prop_re.compile("Invalid named index '([^']+)' for base type")
	var pm: RegExMatch = prop_re.search(detail)
	if pm != null:
		var prop_name: String = pm.get_string(1)
		var props: Array = _eval_script_property_names(base)
		out["error_kind"] = "property_not_found"
		out["property"] = prop_name
		out["available_properties"] = props
		var plist: String = "none" if props.is_empty() else ", ".join(PackedStringArray(props))
		out["error"] = "expression evaluation failed: property not found: '%s' does not exist on %s (expression: %s)" % [prop_name, base_label, expr]
		out["hint"] = "Unknown property '%s' on %s. Script properties: %s. Check the spelling, or pass base_path to the node that defines it." % [prop_name, base_label, plist]
		return out
	var generic_detail: String = detail if detail != "" else "Godot reported no detail"
	out["error"] = "expression evaluation failed: %s (expression: %s; base: %s)" % [generic_detail, expr, base_label]
	out["hint"] = "Check method/property names and argument types on %s; set base_path to the node that defines them (default: current_scene)." % base_label
	return out
