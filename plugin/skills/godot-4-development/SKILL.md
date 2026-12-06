---
name: godot-4-development
description: Godot Engine 4.x 全栈游戏开发技能（依据官方特性列表整理）。用于规划、搭建、编码、调试、优化并导出完整的 Godot 2D/3D 游戏项目，覆盖渲染器选择、2D/3D 图形与物理、GDScript/C# 脚本、着色器、音频、导入、输入、导航、网络、国际化、GUI、动画、文件格式、移动端/XR 与发布。遇到任务名称或描述匹配该技能时，先加载本技能再动手。
whenToUse: 当需要开发、修改或扩展 Godot 4 游戏项目，或需要编写 GDScript/C# 代码、搭建场景、实现玩法、UI、音效、动画、输入、网络、存档或导出游戏时。
---

# Godot 4 游戏开发技能

## 0. 技能来源与使用原则

- 本技能内容整理自 Godot 官方简体中文文档《特性列表》：<https://docs.godotengine.org/zh-cn/4.x/about/list_of_features.html>，并补充了实现这些特性所需的**节点 / 类 / API / 工作流**。
- 特性列表覆盖：平台、编辑器、渲染、2D 图形与工具与物理、3D 图形与工具与物理、着色器、脚本、音频、导入、输入、导航、网络、国际化、窗口与 OS、移动端、XR、GUI、动画、文件格式、杂项。
- 遇到本技能未展开的 API 细节时，查阅官方类参考：<https://docs.godotengine.org/zh-cn/4.x/classes/>；渲染器选择见 <https://docs.godotengine.org/zh-cn/4.x/tutorials/rendering/>；导出见 <https://docs.godotengine.org/zh-cn/4.x/tutorials/export/>。
- Godot 4 与 3.x 差异很大（渲染器、TileMap、GDScript 语法、Input 单例等），**不要**把 3.x 的代码或教程直接套用到 4.x。
- 开发流程总原则：**场景 = 节点树，玩法 = 脚本，资产 = 资源**。先用最小可玩原型验证核心玩法，再迭代内容与打磨。

## 1. Godot 核心概念（必须理解）

| 概念 | 说明 |
| --- | --- |
| 节点 (Node) | 场景树的基本元素，一切游戏对象都是节点（Node3D / Node2D / Control 三大体系） |
| 场景 (Scene) | 由节点组成的可复用、可嵌套的树；保存为 `.tscn`（文本）或 `.scn`（二进制）；文本格式对版本控制友好 |
| 资源 (Resource) | 可复用数据对象：Texture2D、Mesh、Material、AudioStream、Animation、Theme、Curve 等；由 `ResourceLoader.load()` 加载 |
| 信号 (Signal) | 节点间的发布/订阅通信机制，是解耦的核心 |
| 组 (Group) | 给节点打标签，通过 `get_tree().call_group()` 批量操作 |
| 主循环 | `SceneTree` 驱动 `_process()`（每帧）与 `_physics_process()`（固定步长，默认 60Hz） |
| 场景切换 | `get_tree().change_scene_to_file("res://scenes/level.tscn")` |

信号三种用法（推荐用 1）：
```gdscript
# 1) 声明并连接（推荐）
signal health_changed(new_health: int)
func _ready() -> void:
    health_changed.connect(_on_health_changed)
func _on_health_changed(value: int) -> void:
    print("HP = ", value)
# 2) 编辑器中在“节点”面板连接
# 3) 匿名 lambda（短逻辑时）
button.pressed.connect(func(): print("clicked"))
```

## 2. 标准项目结构

```
project.godot            # 项目配置文件（文本，含主场景、输入映射、渲染器、自动加载）
export_presets.cfg       # 导出预设（编辑器导出后生成）
icon.svg                 # 项目图标
assets/                  # 美术、音频、字体等原始素材
  images/  audio/  fonts/  models/  shaders/
scenes/                  # 场景文件 .tscn
scripts/                 # GDScript / C#
autoload/                # 单例脚本
src/ 或 addons/          # 插件
```

`project.godot` 关键区段示例：
```ini
config_version=5
[application]
config/name="My Game"
run/main_scene="res://scenes/main.tscn"
config/features=PackedStringArray("4.4", "Forward Plus")

[autoload]
Game="*res://autoload/game.gd"        # 自动加载单例（带 * 表示单例模式）

[input]
move_left={ "deadzone": 0.5, "events": [Object(InputEventKey,"physical_keycode":65) ] }

[rendering]
renderer/rendering_method="forward_plus"   # forward_plus | mobile | gl_compatibility
renderer/rendering_method.mobile="mobile"
renderer/rendering_method.web="gl_compatibility"
```

## 3. 渲染器选择（开工前先定）

| 渲染器 | 后端 | 平台默认 | 用途 |
| --- | --- | --- | --- |
| Forward+ | Vulkan / Direct3D 12 / Metal（RenderingDevice） | 桌面 | 功能最全：集群光照、PCSS 阴影、VoxelGI/SDFGI、反射探针无数量上限、贴花 |
| Mobile | Vulkan / D3D12 / Metal | 移动 | 特性少但简单场景更快；每网格最多 8 个 omni/spot/area 灯、8 个反射探针、8 个贴花，可用烘焙光照突破限制 |
| Compatibility (GL) | OpenGL | Web | 最低级，适合低端设备与 Web；不支持 SDFGI 等高级特性 |

- 选型建议：桌面 3D → Forward+；移动/简单 3D → Mobile；Web/低端 → Compatibility；纯 2D → Mobile 或 Compatibility 均可（2D 功能无差异）。
- 特性列表中的渲染功能（PBR、GI、阴影、雾、后期、抗锯齿、分辨率缩放等）均与渲染器能力挂钩，导出目标平台受限时应先确认渲染器。
- `Forward+` 使用深度预渲染减少 overdraw；支持可变速率着色（VRS，Forward+/Mobile 的受支持 GPU）。

## 4. 各领域特性 → 实现速查

20 个领域各自成文件，放在 `references/`。**只读你需要的那一个**——整读 20 个等于把拆掉的部分又拼回来。
路径相对本文件所在目录，例如 `references/4.4-2d-physics.md`。

| # | 领域 | 文件 | 一句话 |
|---|---|---|---|
| 4.1 | 平台与导出 | `references/4.1-platform-export.md` | 哪些平台能编辑/能导出，C# 与 Web 的限制，命令行导出 |
| 4.2 | 编辑器能力（AI 常用） | `references/4.2-editor.md` | 远程检查器、热重载、性能分析；哪些操作必须开编辑器 |
| 4.3 | 2D 图形与工具 | `references/4.3-2d-graphics.md` | 精灵/视差/2D 光照/字体/TileMap/相机/路径 |
| 4.4 | 2D 物理 | `references/4.4-2d-physics.md` | 物理体选型、碰撞形状、层与掩码、Area2D 信号 |
| 4.5 | 3D 图形 | `references/4.5-3d-graphics.md` | PBR 光照、阴影、GI（Lightmap/Voxel/SDF）、反射、雾、后期 |
| 4.6 | 3D 工具与物理 | `references/4.6-3d-physics.md` | 内置网格、CSG、程序式几何、物理体与关节、碰撞形状 |
| 4.7 | 着色器 | `references/4.7-shaders.md` | 五种 shader_type 与最小示例 |
| 4.8 | 脚本 | `references/4.8-scripting.md` | GDScript/C#/GDExtension 选型、GDScript 语法样板 |
| 4.9 | 音频 | `references/4.9-audio.md` | 播放器、总线与效果、复音、程序式音频、TTS/MIDI |
| 4.10 | 导入 | `references/4.10-import.md` | glTF/FBX/图片/音频导入与重导入 |
| 4.11 | 输入 | `references/4.11-input.md` | InputMap、键鼠手柄触控、推荐 API |
| 4.12 | 导航 | `references/4.12-navigation.md` | AStar/Region/Agent、烘焙与动态避障 |
| 4.13 | 网络 | `references/4.13-networking.md` | TCP/UDP/HTTP/ENet/WebSocket、RPC 与复制 |
| 4.14 | 国际化 | `references/4.14-i18n.md` | 翻译资源、tr()、RTL 与本地化形式 |
| 4.15 | 窗口与 OS 整合 | `references/4.15-os-window.md` | 多窗口、全屏、原生对话框、headless |
| 4.16 | 移动端与 XR | `references/4.16-mobile-xr.md` | 触控、内购、OpenXR 与支持的头显 |
| 4.17 | GUI 系统 | `references/4.17-gui.md` | Control、容器布局、主题与拉伸适配 |
| 4.18 | 动画 | `references/4.18-animation.md` | AnimationPlayer/Tree、骨骼、Tween |
| 4.19 | 文件与序列化 | `references/4.19-files.md` | FileAccess/JSON/ConfigFile、PCK 与 mod |
| 4.20 | 杂项能力 | `references/4.20-misc.md` | 视频、低层服务器、CI 与自定义模板 |
## 5. 完整开发工作流（AI 自主开发）

### 阶段 0：设计决策
1. 明确：游戏类型、核心玩法循环、目标平台、视角（2D/3D）、美术风格、单机/联机。
2. 据此确定渲染器（见 §3）、输入方案、UI 布局策略。
3. 列出最小可玩原型（MVP）范围：一个可玩关卡 + 核心机制 + 胜负条件。

### 阶段 1：项目脚手架
1. 创建目录结构与 `project.godot`（主场景、渲染器、窗口尺寸、输入映射、自动加载单例）。
2. 创建自动加载单例（如 `Game`、`Audio`、`Save`），存放全局状态与服务。
3. 创建主场景 `main.tscn`（可先用脚本生成或手写 tscn，或用 `PackedScene` 节点从零构建）。
4. 确保 `godot --headless --path . --quit` 能无错误启动。

### 阶段 2：核心玩法原型
1. 玩家角色：`CharacterBody2D/3D` + 移动脚本（`Input.get_vector` + `move_and_slide` / `move_and_slide()`）+ 相机跟随。
2. 关卡搭建：`TileMapLayer`/`GridMap`/`StaticBody*` + `CollisionShape*`。
3. 交互：`Area*` 触发（拾取、伤害区、检查点）；信号连接。
4. 敌人/AI：`CharacterBody*` + `NavigationAgent*` 或状态机（`match` 或 `AnimationTree` 状态机）。
5. 游戏流程：生成（`Timer` + 随机位置）、死亡/重生（`queue_free` / `get_tree().reload_current_scene`）、得分/血量 UI。

### 阶段 3：内容实现
- UI（`CanvasLayer` + Control）：主菜单、HUD、暂停、设置（音量/画质/键位重映射）、结算界面；`get_tree().paused` + 处理节点 `process_mode`。
- 音频：背景音乐（`AudioStreamPlayer`，总线“Music”）、音效（总线“SFX”）、`AudioStreamRandomizer` 变化。
- 动画：`AnimationPlayer`（UI/场景/角色动作）、`Tween`（程序式动效）、粒子（死亡/命中/环境）。
- 存档：`ConfigFile`/`JSON` 到 `user://`；设置持久化。
- 网络（如联机）：`MultiplayerSpawner/Synchronizer` + `@rpc`（见 §4.13）。
- 国际化：所有用户可见文本走 `tr()` + CSV/PO 翻译。

### 阶段 4：打磨与性能
- 世界环境：`WorldEnvironment`（雾、辉光、SSAO、色调映射、体积雾）。
- 性能：合并静态网格、`LightmapGI`/`VoxelGI` 烘焙、粒子数量、`remote transform`、LOD、`Profiler` 检查 CPU/GPU 热点。
- 输入细节：手柄支持、死区、UI 导航（`focus_neighbor_*`）、触屏虚拟按键。

### 阶段 5：测试与调试
- `godot --path . --debug` 或直接运行；用 `print()`、`print_rich()`、`push_error()` 诊断。
- 远程调试：从编辑器运行项目 + 远程检查器（改动不回写，仅查看）；热重载/热编辑用于迭代。
- 常见错误与修法：
  | 症状 | 原因/修法 |
  | --- | --- |
  | 空引用崩溃 | 节点路径写错；`@onready` 引用不存在的节点；改用 `get_node_or_null()` 或 `is_instance_valid()` |
  | 无碰撞/穿透 | `collision_layer/mask` 位不匹配；子级 CollisionShape 未启用；物理体类型选错 |
  | 信号不触发 | 未 `connect`；在 `_ready` 前发射；对象已释放（自动断开需 `CONNECT_REFERENCE_COUNTED` 或绑定） |
  | 场景切换报错 | 路径写错（`res://` 开头、.tscn 后缀）；场景未保存 |
  | 导入后黑屏/紫 | 资源未导入（跑一次 `--import`）；渲染器不支持的功能（如 Web 用 Forward+） |
  | C# 无法导出 Web | Godot 4 限制，改 GDScript 或用 3.x |
  | 手柄无反应 | InputMap 未映射；死区太大 |

### 阶段 6：导出与发布
1. `项目 → 导出` 创建预设，或手写 `export_presets.cfg`；配置图标、包名、权限、架构。
2. 命令行：`godot --headless --path . --export-release "Windows Desktop" build/game.exe`（先确保导入完成：`godot --headless --path . --import`）。
3. Web：`--export-release "Web" build/index.html`（注意 C# 不支持）。
4. 内容更新：额外 PCK 支持 mod/DLC；`--main-pack` 指定 PCK。
5. CI：GitHub Actions 等跑上述命令自动出包。

## 6. 速查：常见节点选型表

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

## 7. 常用代码模板

```gdscript
# --- 2D 玩家（CharacterBody2D）---
extends CharacterBody2D
@export var speed := 300.0
@export var jump_velocity := -400.0
func _physics_process(delta: float) -> void:
    if not is_on_floor():
        velocity += get_gravity() * delta
    if Input.is_action_just_pressed("jump") and is_on_floor():
        velocity.y = jump_velocity
    var dir := Input.get_axis("move_left", "move_right")
    velocity.x = dir * speed
    move_and_slide()

# --- 摄像机跟随 ---
extends Camera2D
@export var target_path: NodePath
@onready var target := get_node(target_path)
func _process(delta: float) -> void:
    if target: global_position = target.global_position
# 开启 position_smoothing_enabled 可获得平滑跟随

# --- 生成敌人 ---
@export var enemy_scene: PackedScene
func _on_timer_timeout() -> void:
    var e := enemy_scene.instantiate()
    e.global_position = Vector2(randf_range(0, 480), randf_range(0, 270))
    add_child(e)

# --- HTTP 请求 ---
func fetch(url: String) -> void:
    var http := HTTPRequest.new()
    add_child(http)
    http.request_completed.connect(func(_r, code, _h, body):
        if code == 200:
            var data = JSON.parse_string(body.get_string_from_utf8())
            print(data)
    )
    http.request(url)

# --- 场景切换 ---
get_tree().change_scene_to_file("res://scenes/game.tscn")

# --- 暂停 ---
get_tree().paused = true   # 暂停节点需 process_mode = PROCESS_MODE_ALWAYS / WHEN_PAUSED
```

## 8. 参考资料
- 特性列表（本文档来源）：<https://docs.godotengine.org/zh-cn/4.x/about/list_of_features.html>
- 类参考（API 权威）：<https://docs.godotengine.org/zh-cn/4.x/classes/>
- 教程索引：<https://docs.godotengine.org/zh-cn/4.x/tutorials/index.html>
- 渲染器概述：<https://docs.godotengine.org/zh-cn/4.x/tutorials/rendering/>
- 导出：<https://docs.godotengine.org/zh-cn/4.x/tutorials/export/>
- 系统需求：<https://docs.godotengine.org/zh-cn/4.x/about/system_requirements.html>
