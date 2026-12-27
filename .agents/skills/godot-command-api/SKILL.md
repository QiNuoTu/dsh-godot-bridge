---
name: godot-command-api
description: dsh-godot-bridge 的 godot_command 参数参考与失败处置——每个游戏内命令实际读取哪些参数键、参数类型约定（颜色/向量/节点路径）、哪些默认值会改场景、哪些失败是静默的。当你需要发出 godot_command、被 Unknown action / bridge timeout / result:null 卡住、或不确定某个命令该传什么键时使用。
whenToUse: 调用 godot_command 前后；遇到命令无响应、参数被忽略、场景里多出意料之外的节点、eval 返回 null、Unknown XXX action 报错时。不用于 godot_run_headless / godot_headless_op 的用法（那是另一条通道，见文末「通道选择」）。
---

# godot_command 参数参考

> 0.3.0 起服务端脚本拆分为模块：`plugin/mcp_interaction_server.gd` 是叶子入口（生命周期与 TCP 循环），领域实现位于 `plugin/server/*.gd`（`base.gd` 持有全部共享变量/常量与 `ACTION_SETS`/`PARAM_SETS`，其余模块按依赖顺序以 `extends` 串联）。修改命令后照常执行 `npm run docs:params`（它沿 `extends` 链读取全部模块并更新 `server/base.gd` 的生成表）。

`godot_command` 是一条 **socket 命令通道**，不是 RPC 框架：服务端在游戏进程里解析 JSON，
按 `command` 分发，从 `params` 字典里按键取值。**键名错了不会报错，只会被当成没传**，
于是命令带着默认值执行——这是本插件绝大多数「诡异行为」的来源。

## 用法

1. 先查 `references/parameters.md` 找到命令，确认**服务端实际读取的键名**（或调 `godot_command_spec`，支持 `commands=[...]` 一次查多条）。
2. 按「参数类型约定」组装值，不要凭直觉传字符串。
3. 发出后用返回值判断：`{"error": ...}` 是明确失败；`{"success": true, "result": null}` 要当作可疑。
4. 成组动作（`eval` → `key_press` → `wait` → `click`）用 `godot_command({commands: [{command, params}, ...]})` 一次发完：顺序执行、一次往返，返回 `{success, count, failed_count, failed_indices, results: [{command, ...response}]}`。单个条目出错不会中断后续条目，但只要有任意一行带 `error` 或 `success:false`，顶层 `success` 就是 `false`，并给出 `failed_indices`。`wait_frames` 是 `wait` 的命令别名（批量里两者都可用，`wait` 也接受 `wait_frames` 参数）。

拼错参数键时回执会给 `warnings` 和该命令实际接受的 `accepted_keys`；节点属性写错时给 `available_properties`，shader uniform 写错给 `available_parameters`，按键名写错给 `available_keys`——直接看列表，不要靠猜或靠 `_cmd_*` 源码。

## eval 的写法边界

`eval` 把片段包进 `func _run():`，运行在服务桥的子 Node 里；`$Path`、`self` 和裸 `get_node("...")` 会自动改写到 `current_scene`（没有当前场景时退回 `/root`），绝对路径 `get_tree().root.get_node("/root/...")` 仍然可用：

- 取返回值必须写 `return expr`；裸表达式只得到 `null`。
- 字典字面量的键必须加引号：`return {"need": GameState.get_need()}`；写 `{need: ...}` 会报 `Identifier "need" not declared`。
- 不要对 Variant 用 `:=`（`dict.get("k")`、`array[i]`）：写 `var x: Variant = ...` 或普通 `var x = ...`。
- `if` / `for` / `while` 里声明的变量是块作用域，块外不可见；需要后续使用时在块外先声明。
- `$NodePath` 与 `self` 现在指向当前场景（`current_scene`，回退 `/root`）；自动加载单例仍写 `get_tree().root.get_node("/root/X")`。
- 单行复合语句里不要用 `;`：`if cond: return "none"; return x` 在 GDScript 里会把两个 `return` 都算进 if 体，条件不成立时静默返回 `null`。现在 eval 会直接报 `single_line_compound` 并指到行号；拆成多行，或写三元表达式 `return "none" if cond else x`（`else` / `for` / `while` 同理）。
- 运行时错误不会抛进 eval：返回值是 `null`，插件会把本次命令产生的 `SCRIPT ERROR` 抓进回执的 `runtime_error` / `runtime_errors`（完整回溯仍在 `godot_get_debug_output`）。编译失败时回执带 `parse_error`（Godot 原话）、`error_line_in_your_code`，命中常见坑时还有 `eval_fix`。
- 调试态不要在节点正在执行 `_input` / `_process` 时 `queue_free()` 它，否则后续访问容易触发 `previously freed`；用 `call_deferred("queue_free")`，或等回调返回后再释放。回执遇到这类 freed 错误会直接给出这条建议。
- `project_path` 可以传相对路径（`.` / `./game` / `neon_shaker`）：所有工具都按 workspace 根解析成绝对路径，不再把 `.` 原样交给 Godot。
- 截图 `godot_screenshot` 默认落盘只回轻量路径：未传 `save_path` 时自动写入 `<workspace>/.godot-bridge/shots/`（无工作区退回 `user://shots/`），默认 `return_image:false`，只回 `path` 等元数据、不含 base64 也不附加 image block；需要看图时才显式传 `return_image:true`（可配 `max_width`/`max_height`）。缺省路径/父目录由游戏自动创建，写失败会翻译成 `ERR_FILE_*` + `hint`。新建项目有可导入资源但缺 `.godot/imported` 时，`godot_run_headless` / `godot_headless_op` / `godot_validate_script` / 启动会自动先跑一次 `--import`（回执 `auto_imported:true`），仍可显式调用 `godot_headless_op(operation: "import_resources")`。
- 一轮开发完成后调用 `godot_stop_project` 关闭插件启动的后台引擎（外部接入的实例用编辑器 F8 或游戏内退出）。`godot_ping` 的 `fps` 在启动瞬间会标 `fps_provisional: true` 并改用 `1/frame_time`，别把首读的 1 当真实帧率。

## 0.3.0 新增命令（参数细节查 `references/parameters.md` 或 `godot_command_spec`）

- **逐帧控制**：`pause_game` 冻结/恢复；`step_frames` 精确推进；`capture_sequence` 在指定帧偏移（`frames` 或 `count`+`every`）落盘；`record_video` 录逐帧图片序列 + manifest；`capture_on_event`（条件表达式或节点信号触发，`post_frames` / `max_captures` / `cooldown_frames` / 超时）返回 `token`，用 `capture_on_event_poll` 轮询或 `cancel:true` 取消。暂停态下这些捕获会自动逐帧步进。
- **自动化测试**：`run_sequence` 的 `steps` 支持 `key` / `key_hold` / `key_release` / `action` / `wait_frames` / `wait_physics_frames` / `wait_ms` / `wait_seconds` / `wait_until` / `eval`+`store` / `click` / `assert` / `capture` / `capture_frames` / `check_errors`；断言在 `current_scene` 上求值（自动加载用 `get_node("/root/X").prop` 或 `base_path`）。前面 `eval` 的 `store` 变量（合法标识符名）可以直接按名字写进后面的 `assert` / `wait_until` 表达式（例如 `{"assert": "hp > 0"}`）；断言调用不存在的函数/属性时，报错会明确写 `method not found` / `property not found`，并附 `available_methods` / `available_properties`。插件工具 `godot_run_sequence` 还会抓取本次命令新增的 SCRIPT ERROR/ERROR 执行 `check_errors`，默认附带最后一张截图。
- **截图**：`screenshot` 支持 `format`（png/jpg）/`quality`/`region`/`width`/`height`/`scale`/`max_width`/`max_height`/`return_image:false`（只落盘不回图）/`async`（默认 true，worker 线程编码）。插件工具层（`godot_screenshot` 与 `godot_command` 的 `screenshot`）默认自动补 `save_path` 并设 `return_image:false`，只回轻量路径；只有显式 `return_image:true` 才回读并附加内联图片（大文件建议仍用 `return_image:false`）。`click` 会依次发送 press → 按住状态的 mouse-motion（带 `button_mask`）→ release，依赖 motion 落笔的绘制器也会触发；需要真实位移或多步移动时用 `mouse_drag`。
- **场景树**：`get_scene_tree` 支持 `root_path` / `max_depth` / `type_filter`（`is_class`，含子类）/ `name_filter`（子串或 `*`/`?`）/ `summary` / `changes_only`（与上次同 `root_path` 的增量 diff）。
- **性能**：`profile` 的 action 为 `start` / `stop` / `status` / `reset`；`stop` 可给 `save_path` 导出 `.json` 或 `.csv`（全量逐帧序列），`include_series:true` 把序列一并回传。
- **UI 语义区域**：`ui_regions`（register / update / unregister / clear / list / get / click）。`click` 默认在区域中心注入真实鼠标点击，`mode:"invoke"` 调用 `method` 或发 `signal_name`；游戏侧也可直接调用 `get_node("/root/McpInteractionServer").register_ui_region({...})` 动态更新。
- **退出**：`quit`（`graceful:true` 传播 `NOTIFICATION_WM_CLOSE_REQUEST` 并发出 `Window.close_requested`）；`godot_stop_project` 默认优雅退出并返回 `exit_report`（泄漏/错误/退出阶段日志）。
- **响应顶层 `id` 保留给协议请求回显**：命令自己的标识放在 `region_id` / `token` 等字段，避免与协议 id 冲突。

## 0.4.0 新增与增强

- **冻结与条件等待**：`pause_game` 支持 `action:"inspect"`（列出暂停时仍在运行的 ALWAYS/WHEN_PAUSED 节点，可带 `watch`）、`action:"freeze"`（在 `root_path`/`node_paths` 内临时屏蔽这些节点，`particles`/`tweens` 可选）、`action:"thaw"`、`action:"resume"`；`step_frames` 在冻结态下精确推进并报告 `interrupted`/`pause_after`。`await_signal` 支持 `pause_on_emit:true` + `freeze:{...}`；`wait_for` 支持节点存在性、属性比较（`eq/ne/gt/gte/lt/lte/between/contains/changed/approx`、`path`、`stable_frames`、`timeout_ms`、`pause_on_match`/`freeze`）或 await_signal token。
- **状态快照**：`state` 的 `save`/`diff`/`restore`/`list`/`drop`，按 `watch:[{node_path, property}]` 保存最多 24 个显式属性（仅同一场景实例；不保护物理/RNG/文件）。
- **标准 UI 操作**：`ui` 的 `list`/`click`/`set_text`/`set_value`/`toggle`/`select`，按文字/名称/类型/路径定位，点击前校验 hover；自绘 HUD 用 `action:"click"` + `uv:{x,y}`（无其他选择器）。**`set_text` / `set_value` / `toggle` / `select` 的输入键是 `value` 而不是 `text`**（`text` 只是用来选控件的过滤器）——例如 `{"action":"set_text","text":"NameBox","value":"Hero"}`。
- **组合输入**：`key_press` 的 `keys`/`actions`/`look`/`look_space`/`hold_frames`/`step`/`frame_type`；不能与 `pressed`/`route` 混用。
- **事件短片**：`clip` 的 `arm`/`trigger`/`status`/`save`/`cancel`，`save` 生成静音 MJPEG `.avi`（需要渲染模式；不覆盖已有文件）。
- **截图对比/探针**：`screenshot` 的 `probes`、`compare_to`、`pixel_tolerance`；`capture_sequence` 的 `layout:"sheet"`/`columns`/`compare`/`pixel_tolerance`。
- **场景树紧凑模式**：`get_scene_tree` 的 `format`/`properties`/`group`/`path`/`limit`/`offset`/`snapshot`/`compare_to`/`diff_limit`/`name`/`type`（与旧嵌套树参数互不影响）。
- **性能时间线**：`profile` 的 `mark`/`events`/`snapshot`/`compare_to`/`threshold_ms`/`top`。
- **序列复用**：`run_sequence` 步骤支持 `{"command": "...", "params": {...}}`（禁止嵌套 `batch`/`run_sequence`）。
- **粒子**：`set_particles` 同时支持 `GPUParticles2D/3D` 与 `CPUParticles2D/3D`（CPU 粒子把同样的 `process_material` 键/顶层键写到节点自身属性，`scale_min/max` 映射到 `scale_amount_min/max`）。
- **节点命名**：`spawn_node` 不给 `name` 时 Godot 会生成 `@CanvasLayer@11` 这类名字，后续 `node_path` 又长又脆；关键节点请显式命名，标准 Control 优先用 `ui` 按文字点击。
- **eval**：纯空格缩进会自动归一化成 tab，真正混用 tab+空格才报错；编译槽复用（最多 96 个）。注意 eval 里连接的 lambda 在 eval Node 被释放后仍可能触发：不要在 lambda 里调用 `get_tree()` 或依赖 `self`，先把 `get_tree().current_scene` 存进局部变量。
- **日志摘要**：`godot_get_debug_output(format:"summary")` 返回 `counts` + 去重合并的 `issues`（含文件/行号/截断栈），支持 `severity`/`limit`/`stack_depth`/`offset` 与 `scope:"all"`。

## 三条硬规则

**① 不要给未知键。** 服务端只读它认识的名字。多传的键被静默忽略，少传的键走默认值。
如果命令行为与预期不符，第一件事是核对键名拼写，而不是重启实例。

**② 会改场景的命令必须显式给 action。** `viewport` 和 `environment` 曾经默认
`action=create` / `action=set`，一次不带参数的探测就会在场景树里留下
`@SubViewportContainer@N` / `@WorldEnvironment@N`。现在两者缺 action 会直接返回
`action is required` 并列出可用动作——**看到这个错误不要去重试**，那是设计如此。

**③ timeout 不等于实例死了。** 服务端单连接、单请求串行。超时前先区分：
- 返回 `diagnosis: "sandbox-crash"` → 启动通道错了（用了 shell），换 `godot_*` 工具重跑
- 返回 `diagnosis: "unresponsive"` → 端口有人应答但不应答协议，实例可能卡在某个 handler
- 返回 `diagnosis: "debugger-trap"` → 脚本错误进了本地调试器
- 什么都没返回 → 可能只是命令真的慢（`screenshot` / `eval` / `await_signal` 天然慢），
  先调大 `timeout_ms` 再判断

## 参数类型约定

| 类型 | 正确写法 | 会被静默拒绝的写法 |
| --- | --- | --- |
| 颜色 | `{"r":1,"g":0,"b":0,"a":1}`（0..1）· `[1,0,0]` · `"#ff0000"` 或 `"ff0000"` | `{"r":255,...}`（0..255 会被当成 0..1） |
| 向量 | `{"x":1,"y":2,"z":0}` | `[1,2,0]`（除非该命令专门支持数组） |
| 节点路径 | `/root/Main/Player`（绝对路径，从 `get_tree().root` 起算） | `Main/Player`、`res://...` |
| 布尔 | `true` / `false` | `"true"`（字符串真值） |

颜色问题以前更严重：`debug_draw` 收到 `color: "ff0000"` 时会在类型断言处中止，
`_send_response` 根本没执行，客户端只看到 timeout——现在改为显式解析并返回可读错误。

## 已知限制

**`await_signal` 是三段式，客户端不替你轮询。**

1. `godot_command(await_signal, {node_path, signal_name, timeout})`
   → 立刻返回 `{pending: true, token: "ws..."}`
2. 施加动作——可以是另一条命令，也可以与第 1 步并发发出
3. `godot_command(await_signal_poll, {token})`
   → `{pending: false, received: true, args: [6]}` 或 `{pending: false, timeout: true}`

`args` 是信号触发时携带的实参（按位置），所以带参信号也能拿到值，不只是
"响了一声"。上限 4 个参数；尾部填充的 null 会被裁掉，因此 `pressed()` 返回
`args: []`，`score_changed(6)` 返回 `args: [6]`。

轮询必须由你发起，且要在 `timeout` 秒内完成：等待项由服务端按 deadline 回收，
超时后再 poll 会得到 `{success: true, expired: true}`——那不是错误，是告诉你
这个 token 已经作废了，需要重新注册。

**升级插件后，正在运行的旧实例不会自动更新。** 服务端在 `get_instance_info`
里上报 `protocol`；插件连到协议过低的实例时会**明确报错**，而不是假装接管成功。
遇到它：在编辑器按 F8 停掉运行中的项目（或游戏内退出），再 `godot_run_project`
一次即可。0.2.3 起新实例通过随包 `launch.gd`（`--script`）非侵入启动：不修改
`project.godot`、不写工程 `autoload`，直接挂载随包最新交互脚本为
`/root/McpInteractionServer`（若工程曾留有旧 autoload 节点也会在同次运行里替换，
不碰磁盘文件）。

## 0.2.3 全量合并补充

- **非侵入与隔离启动**：`godot_run_project` 新增 `background`（Windows 默认 `true`，私有非输入桌面 + 光标隔离守卫）、`headless`、`user_data`（`session` 默认 / `fresh` / `shared`）、`user_data_dir`、`game_args`（`user_args` 别名）、`movie:{path,fps,max_frames}` 与 `restart:true`；停止支持 `mode`（`request`/`quit`/`force`）与 `force_on_timeout:false`（返回 `pending`）。
- **测试计划**：`godot_command({command:"test", params:{steps|plan_path, parameters, blocks, dry_run, failure_context, ...}})` 支持模板展开、`dry_run` 预检、强类型 `assert` 与 `visual` 阈值断言、`restart` 场景重启、失败取证与 `report.json`/产物目录。
- **上下文预算与精度**：`godot_command` 支持 `detail`、`results`（批量）、`keep_indices`、`max_chars` 截断与 `page` 游标分页（`{path,limit,offset}` 首次，`{cursor,offset,limit}` 续读不重放）。64 位整数输出为十进制字符串，写入可传 `{"$int64":"…"}`。
- **其它**：`godot_screenshot` 支持 `max_width`/`max_height` 与 `count` 多帧序列/联系表；`godot_profile` 支持 `action:"sample"`（`duration_ms`/`frames`）；命令 `pause`/`step` 为 `pause_game`/`step_frames` 别名。

排查这类"命令发了但服务端没反应"的问题时，注意区分：`await_signal` 的回调
如果 arity 不足会**静默不触发**（Godot 在 emit 期按参数个数匹配），表现为
poll 永远 pending。回归脚本 `scripts/test/signal_arity.gd` 覆盖了这个形态。

**`eval` 的 `$Path` / `self` 现在解析到当前场景。** eval 代码仍包在服务桥旁的一个辅助 Node 里，但 `$Player.name`、`self`、裸 `get_node("Player")` 会自动改写到 `current_scene`（无当前场景时退回 `/root`）；绝对写法同样有效：

```gdscript
get_tree().root.get_node("/root/Main/Player").name
```

单行 `if cond: return "a"; return b` 仍是 GDScript 语法坑（两个 `return` 都属于 if 体），现在会在编译前直接报错并提示拆行或用三元表达式。

**输入注入的盲区。**

- `key_press` 的 `key` 是**一帧敲击**，按下后下一帧自动松开；要按住走位用 `action` + `pressed`。
- 某些 UI / `_unhandled_input` 收不到 `Input.parse_input_event` 注入的键（例如 ESC）：加 `route: "viewport"` 改走 `Viewport.push_input`，或直接发对应 action（如 `{action: "ui_cancel", pressed: true}`）；再不行用 eval 直接调处理函数兜底。
- 3D 控件/物体的屏幕坐标随相机与窗口变化，不要硬猜 x/y：`click` 传 `node_path`（Control 点屏幕中心；Node3D 自动用当前 Camera3D 的 `unproject_position`）或 `world_position: {x,y,z}`，回执里的 `resolved_from` 会说明坐标怎么算出来的。

**`manage_group` 有两个查询动词，别混用。**
`get_groups` 要 `node_path`（查单个节点属于哪些组）；
`list` 不要 `node_path`（列出全局所有组及成员）。

**`ui_text` 支持可编辑控件与只读标签**：`LineEdit` / `TextEdit` / `RichTextLabel` /
`Label` / `Button`。`append` 对 `RichTextLabel` 走 `append_text`，对其他走文本拼接。

**`find_nodes_by_class` 的主键是 `class_name`。** `class` 作为别名也接受（因为直觉上会这么拼），
但两者同时给时以 `class_name` 为准。

## 通道选择（别用错工具）

| 目标 | 工具 | 代价 |
| --- | --- | --- |
| 持续驱动一个跑起来的游戏 | `godot_run_project` + `godot_command` | 有窗口，占用端口 |
| 跑一次场景/逻辑/测试并拿 stdout | `godot_run_headless` | 无窗口，**必须有退出机制**（`--quit-after` 或 `quit()`） |
| 一次性改 .tscn / 资源 | `godot_headless_op` | 无需运行游戏 |

`godot_run_headless` 不传 `--quit-after` 又没脚本退出，会跑满 `timeout_ms` 后被强杀，
返回 `timed_out: true`，这不是崩溃。

## 参考

- `references/parameters.md` — 102 个命令的索引：**按 action 分组**列出各自的键，另附枚举值表（由服务端源码机械提取，与报错里的 `actions` 同源）
- 源码即事实：`plugin/mcp_interaction_server.gd` 的 dispatch 与各 `_cmd_*` 函数
