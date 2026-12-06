---
name: godot-4-development
description: Godot Engine 4.x 全栈游戏开发技能（依据官方特性列表整理）。用于规划、搭建、编码、调试、优化并导出完整的 Godot 2D/3D 游戏项目，覆盖渲染器选择、2D/3D 图形与物理、GDScript/C# 脚本、着色器、音频、导入、输入、导航、网络、国际化、GUI、动画、文件格式、移动端/XR 与发布。遇到任务名称或描述匹配该技能时，先加载本技能再动手。
whenToUse: 当需要开发、修改或扩展 Godot 4 游戏项目，或需要编写 GDScript/C# 代码、搭建场景、实现玩法、UI、音效、动画、输入、网络、存档或导出游戏时。
---

# Godot 4 游戏开发技能

## 0. 来源与原则

内容整理自 Godot 官方简体中文《特性列表》与类参考（<https://docs.godotengine.org/zh-cn/4.x/>）；上游包装来自 [akira399/dsh-godot-skill](https://github.com/akira399/dsh-godot-skill)（MIT）。**Godot 4 与 3.x 差异很大**：渲染器、TileMap、GDScript 语法、Input 单例都变了，不要把 3.x 的代码或教程直接套用。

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

正文见 `references/g2-project-layout.md`（建项目、加目录之前）。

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

正文见 `references/g5-workflow.md`（规划一整轮开发时）。

## 6. 速查：常见节点选型表

正文见 `references/g6-node-selection.md`（决定用哪个节点时）。

## 7. 常用代码模板

正文见 `references/g7-templates.md`（写常见样板代码时）。

## 8. 参考资料
- 特性列表（本文档来源）：<https://docs.godotengine.org/zh-cn/4.x/about/list_of_features.html>
- 类参考（API 权威）：<https://docs.godotengine.org/zh-cn/4.x/classes/>
- 教程索引：<https://docs.godotengine.org/zh-cn/4.x/tutorials/index.html>
- 渲染器概述：<https://docs.godotengine.org/zh-cn/4.x/tutorials/rendering/>
- 导出：<https://docs.godotengine.org/zh-cn/4.x/tutorials/export/>
- 系统需求：<https://docs.godotengine.org/zh-cn/4.x/about/system_requirements.html>
