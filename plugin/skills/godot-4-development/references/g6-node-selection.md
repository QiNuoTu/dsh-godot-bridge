# 6. 速查：常见节点选型表

> `godot-4-development` 主技能的通用参考。主文件见 `../SKILL.md`。

| 需求 | 用这个 |
| --- | --- |
| 2D 角色控制 | `CharacterBody2D` + `move_and_slide()` |
| 3D 角色控制 | `CharacterBody3D`（+ `move_and_slide()`，含坡度/墙检测） |
| 刚体物理 | `RigidBody2D/3D` + `_integrate_forces` |
| 触发器/拾取/伤害区 | `Area2D/3D`（`body_entered` 信号） |
| 2D 关卡 | `TileMapLayer` + `TileSet`（4.3+） |
| 3D 关卡 | `GridMap` 或 CSG 或 `MultiMeshInstance3D` |
| 跟随路径移动 | `Path2D/3D` + `PathFollow2D/3D` |
| 寻路 | `NavigationRegion*` + `NavigationAgent*`（或 `AStar*` 纯逻辑） |
| UI 布局 | 容器 + 锚点，勿用绝对坐标 |
| 对话/日志 | `RichTextLabel`（BBCode） |
| 动画状态机 | `AnimationTree` + `AnimationNodeStateMachine` |
| 程序动画 | `Tween`（`create_tween()`） |
| 全局音效总线 | `AudioBusLayout` + `AudioStreamPlayer*` |
| 全局状态 | 自动加载单例（autoload） |
| 存档 | `ConfigFile` / `JSON` + `user://` |
| 联网 | `ENetMultiplayerPeer` + `@rpc` |
| 保存场景实例 | `PackedScene` + `instantiate()` |
| 定时器 | `Timer`（`timeout` 信号）或 `get_tree().create_timer()` |
| 背景/天空 | `WorldEnvironment`（2D 用 `CanvasModulate` 调色） |
