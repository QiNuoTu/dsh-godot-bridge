# 5. 完整开发工作流（AI 自主开发）

> `godot-4-development` 主技能的通用参考。主文件见 `../SKILL.md`。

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
