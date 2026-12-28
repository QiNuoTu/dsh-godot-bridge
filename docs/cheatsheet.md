# Godot Bridge Cheat Sheet

> 一页速查。完整命令键/action/枚举用 `godot_command_spec({command, action})`；也可 `godot_command_spec({cheatsheet:true})` 直接取本文。

## 1. Golden loop / 常用循环（推荐）

```
godot_run_project({project_path})                    # 拉起（或接管）游戏
godot_eval({code:"..."})                             # 摆状态/改视角，return 结果
godot_wait_frames({frames:2})                        # 等画面稳定
godot_screenshot({return_image:true, max_width:960}) # 看图（默认只落盘回路径）
godot_eval({code:"return ..."})                      # 抽查数值
godot_stop_project()                                 # 收尾；看 exit_report
```

- 批量几步用 `godot_command({commands:[{command,params},...]})`：一次往返顺序执行，整体 `success` 反映任意一行失败，`failed_indices` 指出位置。
- 不熟悉参数先 `godot_command_spec({command})`（加 `action` 看分支键；可 `commands:[...]` 一次查 12 条）。
- 引擎只能经 `godot_*` 启动，别用 shell（会 signal 11）；别手动 taskkill（编辑器共用进程）。

## 2. 短工具按需选

| 需求 | 工具 |
|---|---|
| 单条/批量游戏命令 | `godot_command` |
| 运行 GDScript（持久 scratch） | `godot_eval`（=`godot_command` 的 eval） |
| 等 N 帧（render/physics） | `godot_wait_frames` |
| 截图/对照/裁剪 | `godot_screenshot` |
| 脚本化步骤+断言+截图 | `godot_run_sequence` |
| 逐帧性能采样 | `godot_profile` |
| 查命令键/action/速查表 | `godot_command_spec` |
| 无头跑脚本/批处理/导出 | `godot_run_headless` · `godot_headless_op` · `godot_validate_script` · `godot_project_op` |

## 3. eval 速查

- 代码包在 `func _run():` 里；结果用 `return 表达式`。`$Path` / `self` / 裸 `get_node("...")` 指向 `current_scene`（没有则 `/root`）；autoload 写 `get_tree().root.get_node("/root/X")`。
- 宽松预处理（默认开，`lenient:false` 关闭）：原文编译失败时会自动重试——把 `:=` 改为 `=`（Variant 安全：`dict.get()` / `arr[i]`），把单行 `if/elif/else/for/while ... ; ...` 拆成多行；成功时回执带 `auto_fixed:true` + `auto_fixes` + `auto_fixed_code`。
- 字典键必须加引号：`{"need": 1}`。`if/for/while` 里声明的变量块作用域。单行 `if c: return a; return b` 在严格模式会报 `single_line_compound`（用多行或三元 `return a if c else b`）。
- **持久 scratch 字典**：同一游戏实例的所有 eval 共享 `scratch`。写 `scratch["hp"] = 7`，下次直接 `return scratch["hp"]`；也可 `godot_eval({code:"...", scratch:{player:"/root/Main/Player"}})` 预置键，或 `scratch_clear:true` 清空。回执带非空 `scratch_keys`。
- 运行时错误不会抛进 eval：插件把本次新增的 SCRIPT ERROR 挂成 `runtime_error(s)`；编译错误带 `parse_error`、`error_line_in_your_code`、`eval_fix`。
- 不要在节点自己的 `_input`/`_process` 回调里 `queue_free()` 它：用 `call_deferred("queue_free")`。

## 4. 常用游戏命令

- 查/改/调：`get_property{node_path, property}` · `set_property{node_path, property, value}` · `call_method{node_path, method, args}` · `get_node_info` · `get_scene_tree{root_path, max_depth, summary:true}`。
- 节点/场景：`spawn_node`（显式 `name`）· `instantiate_scene` · `remove_node` · `change_scene` · `find_nodes_by_class` · `get_nodes_in_group`。
- 输入：`click{node_path|world_position|x,y}`（完整 press→held motion→release）· `key_press{key|keys|action}`（单帧 tap；长按用 `action`+`pressed`/`key_hold`）· `mouse_drag` · `scroll` · `key_release`。
- UI：`ui{action, text|name|node_path, value}`（标准 Control 用文字点；输入载荷键是 `value` 不是 `text`）· `ui_regions`（自绘 HUD）。
- 帧/时间：`wait_frames{frames}` · `pause_game{action:"freeze"}` · `step_frames{frames}` · `capture_sequence{frames:[0,3,6], save_dir}` · `run_sequence` · `state{action:"save"|"diff"|"restore"}`。
- 其它高频：`await_signal{node_path, signal_name}` → `await_signal_poll{token}` · `play_animation` · `tween_property` · `set_particles` · `raycast` · `environment` · `profile`。

## 5. 截图速查

- 默认**落盘只回轻量路径**（没给 `save_path` 自动写 `<workspace>/.godot-bridge/shots/`，`return_image:false`）。要模型看图传 `return_image:true`（建议配 `max_width`）。
- 常用参数：`region:{x,y,width,height}` 裁切 · `width/height/scale` 缩放 · `probes:[{x,y}]` 读像素 · `compare_to:"旧图.png"` 对比变化 · `count/step_frames/layout:"sheet"` 多帧。
- **相机平滑**：截图默认 `reset_smoothing:true`，若当前 Camera2D 开了位置/旋转平滑会先 `reset_smoothing()` 再抓帧（回执 `camera_smoothing_reset:true`），瞬移角色后不会再拍到滞后的镜头；传 `reset_smoothing:false` 保留平滑并得到 `camera_smoothing_hint`。

## 6. 超时

- 默认不是死值：eval 按代码行数/await/循环估算，batch 按条目数放宽，测试计划按步骤数放宽（小计划仍 50s）；`godot_run_sequence` 按等待帧数估算。需要时仍可显式传 `timeout_ms`。
- 普通单条命令基线 15s；命令参数里的 `timeout`（秒）会自动换算成更大的 socket 超时。

## 7. 收尾与诊断

- 一轮结束调 `godot_stop_project`：默认优雅退出，回执 `exit_report`（`clean_shutdown`、errors/warnings、leaks）；`exit 0` 不等于无泄漏。
- 看日志：`godot_get_debug_output({format:"summary", scope:"all"})`。诊断模式 `debug:true` 会挂调试器并禁用 eval（会返回 `debugger_trace`），正常运行不要开。
