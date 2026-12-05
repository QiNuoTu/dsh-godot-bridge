extends SceneTree

# 验证 await_signal 的回调形态：带默认值的 lambda 能否接住带参信号。
# 这是 _cmd_await_signal 里 `func(_a = null, ...)` 的最小复现。
# 对照组用 arity 0 的 lambda，证明它确实不会触发（用户实测的那种症状）。

func _init() -> void:
	var target: Node = Node.new()
	target.name = "TestHolder"
	root.add_child(target)

	# 0 参信号
	var got_zero: Array = [false, []]
	var cb_zero: Callable = func(_a = null, _b = null, _c = null, _d = null):
		got_zero[0] = true
		got_zero[1] = _trim([_a, _b, _c, _d])
	target.connect("ready", cb_zero, CONNECT_ONE_SHOT)
	target.emit_signal("ready")
	print("zero-arg  -> fired=", got_zero[0], " args=", got_zero[1])
	target.disconnect("ready", cb_zero)

	# 1 参 int 信号（score_changed(new_score: int)）
	target.add_user_signal("score_changed", [{"name": "new_score", "type": TYPE_INT}])
	var got_one: Array = [false, []]
	var cb_one: Callable = func(_a = null, _b = null, _c = null, _d = null):
		got_one[0] = true
		got_one[1] = _trim([_a, _b, _c, _d])
	target.connect("score_changed", cb_one, CONNECT_ONE_SHOT)
	target.emit_signal("score_changed", 6)
	print("one-arg   -> fired=", got_one[0], " args=", got_one[1])
	target.disconnect("score_changed", cb_one)

	# 对照：arity 0 的 lambda 连带参信号，不应触发
	var got_ctl: Array = [false]
	var cb_ctl: Callable = func():
		got_ctl[0] = true
	target.connect("score_changed", cb_ctl, CONNECT_ONE_SHOT)
	target.emit_signal("score_changed", 99)
	print("control   -> fired=", got_ctl[0], "  (expected false)")
	target.disconnect("score_changed", cb_ctl)

	var ok: bool = got_zero[0] and got_zero[1].is_empty() \
		and got_one[0] and got_one[1] == [6] \
		and not got_ctl[0]
	print("RESULT=", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _trim(raw: Array) -> Array:
	while raw.size() > 0 and raw[raw.size() - 1] == null:
		raw.pop_back()
	return raw
