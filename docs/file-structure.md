# 文件与目录文档

> 本文档说明 `dsh-godot-bridge`（版本 `0.3.6`）仓库各目录与文件的职责、相互依赖关系、发布时哪些文件会被打包，以及修改时应该去哪个文件。
>
> 工具与命令 API 见 [API 参考](./api-reference.md)，其他 Agent 接入见 [兼容接入说明](./agent-compatibility.md)。

## 1. 仓库顶层结构总览

```text
dsh-godot-bridge/
├── package.json                 # npm 包 / DSH bundle 元数据：入口、exports、files、scripts、dsh 声明、依赖基线
├── cordis.patch.yml             # DSH bundle 补丁：插入 tool-dsh-godot-bridge 行
├── icon.svg                     # 插件图标（36×36 原始矢量，随 npm 包发布）
├── locale/                      # 插件管理器显示元数据（随 npm 包发布）
│   ├── en.json                  # 英文标题与简介
│   └── zh.json                  # 中文标题与简介
├── project.godot                # 把本插件目录本身声明为一个最小 Godot 项目（用于 .gd 编译校验与资源 UID/导入）
├── client/
│   └── client.js                # 浏览器半（DSH web 设置表单）：在插件卡片里渲染 Godot 路径输入框
├── plugin/                      # ★ 插件核心代码（Node 半 + Godot GDScript 服务端），全部随 npm 包发布
│   ├── dsh-godot-bridge.mjs     # Node 半入口：导出 name/inject/Config/apply，组装并注册 16 个工具
│   ├── mcp_interaction_server.gd# 游戏内桥入口：生命周期 + TCP 监听/换行 JSON 收发循环（叶子类）
│   ├── launch.gd                # 非侵入外部启动器（extends SceneTree）：不修改 project.godot / autoload
│   ├── godot_operations.gd      # 无头静态操作脚本（godot_headless_op 的 17 个操作）
│   ├── validate_script.gd       # 单脚本编译校验脚本（配合 --check-only）
│   ├── debug-guard.mjs          # 启动参数校验/组装、调试器检测与回溯解析等纯函数
│   ├── command-spec.json        # 自动生成的 126 条游戏内命令键/action/notes/enums 索引
│   ├── tools/                   # 16 个 DSH 工具的定义（按 4 个域分组）
│   ├── lib/                     # 31 个运行时与辅助模块（进程/TCP 桥/诊断/测试计划/输出/资源导入探测/技能等）
│   ├── server/                  # 游戏内服务端领域模块（base.gd + 20 个逐级 extends 的领域基类）
│   ├── windows/                 # Windows 私有桌面与光标隔离辅助（desktop.ps1 + desktop.cs）
│   └── skills/                  # 随包发布的上游知识技能 godot-4-development（含 LICENSE 与 references）
├── docs/                        # 本文档所在目录（随 npm 包发布）
│   ├── agent-compatibility.md   # 给其他 AI / Agent 的兼容接入说明（手写维护）
│   ├── api-reference.md         # API 参考（由 scripts/gen-docs.mjs 自动生成）
│   ├── cheatsheet.md            # 一页速查表（godot_command_spec({cheatsheet:true}) 读取）
│   └── file-structure.md        # 本文档：文件与目录说明（手写维护）
├── scripts/                     # 开发/检查/文档生成/测试脚本（不随 npm 包发布）
│   ├── check-plugin-contract.mjs# npm run check：插件静态契约检查
│   ├── gen-command-params.mjs   # npm run docs:params：生成参数索引、command-spec.json、ACTION_SETS
│   ├── gen-docs.mjs             # npm run docs:api：生成 docs/api-reference.md（支持 --check）
│   ├── diagnose-dsh-resolution.mjs # 诊断 profile bundle 为何找不到 @deepseek-ai/* 依赖
│   ├── lib/                     # 脚本共用库（服务端源码合并读取、模块解析探针 worker）
│   └── test/                    # node --test 测试套件与 GDScript 测试夹具
├── assets/                      # README 头图等仓库展示资源（不进 npm files 白名单，但随 Git 发布）
│   ├── banner.jpg               # README 头图成品（带文字标注）
│   └── banner_plain.jpg         # 无文字底图（.gitignore 忽略，仅在本地生成头图时保留）
├── .agents/
│   └── skills/godot-command-api/# 给仓库维护者/Agent 的 Godot 命令参数技能与 references/parameters.md
├── README.md                    # 中文主说明
├── README.en.md                 # 英文说明
└── LICENSE                      # MIT 许可证
```

**npm 包 `files` 白名单**（见 `package.json`）：`plugin/`、`client/`、`docs/`、`locale/*.json`、`icon.svg`、`cordis.patch.yml`、`README.md`、`README.en.md`、`LICENSE`。
因此：外部 Agent 从 npm 安装或下载 Release 的 `.tgz` 包后，**本地就有 `plugin/launch.gd`、`plugin/server/*.gd`、`plugin/command-spec.json`、`docs/*.md`**，可以直接读取或调用；而 `scripts/`、`assets/`、`.agents/` 不会出现在 npm 包内（GitHub 源码与 Release 自动打包的仓库源码仍包含它们）。

---

## 2. 根目录文件与配置

| 文件 / 目录 | 职责与注意事项 |
| --- | --- |
| `package.json` | `"type": "module"`（插件 Node 半全部 ESM）；`main` / `exports["."]` 指向 `./plugin/dsh-godot-bridge.mjs`；`exports["./client"]` 指向 `./client/client.js`；另导出 `./icon`、`./locale/*.json`、`./package.json` 供插件管理器读取图标与中英文简介。`icon` 指向 `./icon.svg`，`files` 包含 `locale/*.json` 与 `icon.svg`。`dsh.bundle.patch = "./cordis.patch.yml"`，`dsh.client = { platform: "web", immediately: true, inject: ["@deepseek-ai/dsh-client-locale"] }`。`engines.dsh` 为 `>=0.4.0-rc.1 <0.6.0`（覆盖 DSH 0.4.x 与 0.5.x，不再兼容 DSH 0.3），`engines.node` 为 `^24.22.3 \|\| >=26.13.1`。依赖：`ajv`（测试计划 schema 校验）；peer：`@deepseek-ai/dsh-tools`（`>=0.4.0-rc.1 <0.6.0`）与 `@deepseek-ai/schemastery`（`^3.21.0`）。脚本：`check`、`test`、`docs:params`、`docs:api`。 |
| `cordis.patch.yml` | 插件 bundle 被 DSH 加载时合并的补丁层，只有一条 `insert: [{ id: tool-dsh-godot-bridge, name: dsh-godot-bridge }]`。`check-plugin-contract.mjs` 会校验它引用了包名 `dsh-godot-bridge`。 |
| `project.godot` | 最小 Godot 工程描述（`config/name="godot-bridge tests"`，`config/features=PackedStringArray("4.8")`）。它让插件目录自身可被 Godot 识别为工程，便于对 `.gd` 做编译检查、让 `assets/` 图片产生 `.import` 与 `.gd.uid` 元数据。**插件运行不需要用户工程引用它**。 |
| `.gitignore` | 忽略 `node_modules/`、`.godot/`、`*.tgz`、`.investigate/`（本地诊断草稿、打包产物与 Release notes 草稿）、`assets/banner_plain.jpg` 等。 |
| `.gitattributes` | 换行符规范化配置（避免 Windows CRLF 影响跨平台脚本字节级比对与契约测试）。 |
| `LICENSE` | MIT 许可证，随包分发。 |
| `README.md` / `README.en.md` | 中英文项目说明、能力演进记录与安装使用指引；含版本徽章与三份 `docs/` 文档的链接入口。 |
| `assets/` | `banner.jpg` 为 README 引用的头图成品。`.import` 文件由 Godot 导入自动生成（通常处于未跟踪状态）。重新生成头图时由 `banner_plain.jpg`（未跟踪底图）合成文字。 |

---

## 3. `client/` —— 浏览器半

| 文件 | 说明 |
| --- | --- |
| `client/client.js` | 不是 ESM，而是**通过 `window.__ModuleLoader__.load({ id: 'dsh-godot-bridge', factory(require) })` 加载的经典脚本**。`id` 必须等于包名 `dsh-godot-bridge`。只 `require` 平台种子模块（如 `react`、`@deepseek-ai/dsh-client-ui-*`），不直接加载 Harness client 包。通过 `ctx.inject(['configForms'], ...)` 注册槽位 `plugins.bundle.config`（key 为字面量 `'dsh-godot-bridge'`），用 `ctx.configForms.get('tool-dsh-godot-bridge')` 读写 `godotPath` 字段，保存走 `ctx.configEditor.edit` 落到 profile `cordis.patch.yml`。样式使用宿主 `--dsw-alias-*` CSS 变量。 |

---

## 4. `plugin/` —— 插件核心

### 4.1 `plugin/` 顶层文件

| 文件 | 类型 | 职责 |
| --- | --- | --- |
| `dsh-godot-bridge.mjs` | Node ESM | **插件主入口**。导出 `name`（`'godot-bridge'`）、`inject`（6 个宿主服务名）、`Config`（`godotPath` volatile 字段的 Schemastery schema）、`apply(ctx, config)`。`apply` 内创建 `rt = createRuntime(...)`、`defineTool = makeDefineTool(rt)`，聚合 `tools/` 四组工具，逐个 `registry.register(def)` 进 `new AgentToolRegistry()`（单个注册失败仅 `ctx.logger.warn`），再 `ctx.tools.include(registry)`，最后交给 `createActivation` 管理技能与工具名单。 |
| `mcp_interaction_server.gd` | GDScript | **游戏内桥入口**（继承链最末端的叶子类，`extends "server/20_dispatch_sequence.gd"`）。`_ready` 处理 `GODOT_BRIDGE_NO_SERVER=1`、设置 `process_mode = PROCESS_MODE_ALWAYS`、初始化键映射与调试器检测，从 `GODOT_BRIDGE_PORT`（默认 9090）/`GODOT_BRIDGE_TOKEN` 读取端口与令牌并监听 `127.0.0.1`（**只绑回环地址，不对公网开放**）。`_process` 负责接受连接（新连接替换旧 `_client`）、按 `\n` 切分缓冲行并调 `_handle_command(line)`；`_physics_process` 驱动事件监听器物理步进；`_exit_tree` 清理冻结、短片、快照、watchers、WebSocket 并关闭 socket。 |
| `launch.gd` | GDScript | **非侵入外部启动器（`extends SceneTree`）**。经 `godot --path <proj> --script <abs>/launch.gd` 运行，从环境变量 `GODOT_BRIDGE_SERVER` / `GODOT_BRIDGE_SCENE` 读取桥脚本路径和目标场景；若 root 下已有旧 `McpInteractionServer` 节点（历史 autoload 残留），仅在内存中释放后替换为随包新版；挂载服务节点后 `change_scene_to_file(scene)`，await `scene_changed` 后打印 `GODOTTCP_READY <pid>`。不读写磁盘 `project.godot`。 |
| `godot_operations.gd` | GDScript | 无头一次性脚本（`godot_headless_op` 的后端，配合 `--script godot_operations.gd <operation> <paramsJson>` 调用）。实现 `create_scene`、`add_node`、`load_sprite`、`read_scene`（解析 `.tscn` 为 JSON）、`modify_node`、`attach_script`、`create_resource`、`manage_scene_structure` 等 16 个文件/场景/资源操作（第 17 个 `import_resources` 由 Node 侧直接跑 `--import`）。完成后 `quit()`。 |
| `validate_script.gd` | GDScript | 脚本编译检查辅助脚本，配合 `godot --headless --check-only` 校验目标 `.gd` 文件，把编译结果打到 stdout/stderr，由 `lib/validate-report.mjs` 解析归类。 |
| `debug-guard.mjs` | Node ESM | 纯函数层（无 DSH `ctx` 依赖）：`normalizeLaunchOptions`（`resolution`、`position`、`fixed_fps`、`max_fps`、`movie_path`、`movie`、`user_args`、`background`/`headless` 互斥、像素预算等校验）、`buildLauncherArgv`（生成 `--path <p> --script <launcher> ...` 参数）、`launchEnv`（注入 `GODOT_BRIDGE_DEBUGGER`）、`detectDebuggerTrap` / `parseDebuggerTrace` / `buildExitReport` 相关调试信息解析。 |
| `command-spec.json` | JSON | **自动生成的命令规格文件**（`scripts/gen-command-params.mjs` 产出，勿手改）。含 `generator`、`commands`（126 个命令的 `{ keys, actions: { [action]: keys[] }, notes }`）与 `enums`（命令枚举参数可选值）。被 `plugin/lib/command-spec.mjs` 读取用于 `godot_command_spec` 查询和运行时未知键告警。 |
| `*.gd.uid` | 文本 | Godot 4 为脚本生成的稳定资源 UID 文件。保留在版本库中可保证 `extends` 与 `load` 引用稳定；`files` 白名单 `plugin/` 会把它们一并打包。 |

### 4.2 `plugin/server/` —— 服务端领域模块继承链（`base.gd` + 20 个模块）

`mcp_interaction_server.gd` 原本是一个 11,291 行的单文件，0.3.0 基线（原误标 3.0.0）将其拆为 **1 个叶子入口 + 20 个领域模块 + 1 个共享根类 `base.gd`**：

- **为什么用逐级 `extends` 而不是组合对象**：每个模块的函数仍是同一个 `McpInteractionServer` 实例上的方法，跨模块调用直接以同名方法互调，无需改调用签名或传 `this` 上下文；所有成员变量、常量、信号集中在根类 `base.gd`，任意子类都能直接访问。
- **继承链顺序**（`scripts/lib/server-source.mjs` 从入口沿 `extends` 向上追溯并做环检测，输出从根到叶的顺序）：

  ```text
  mcp_interaction_server.gd (叶子入口：_ready / _process / _physics_process / _exit_tree)
    └─ server/20_dispatch_sequence.gd
        └─ server/19_render_env.gd
            └─ server/18_scene_nodes.gd
                └─ server/17_event_capture.gd
                    └─ server/16_capture_seq.gd
                        └─ server/15_eval_script.gd
                            └─ server/14_input_keys.gd
                                └─ server/13_freeze_frames_signals.gd
                                    └─ server/12_clip.gd
                                        └─ server/11_profile.gd
                                            └─ server/10_screenshot.gd
                                                └─ server/09_system_net.gd
                                                    └─ server/08_audio_media.gd
                                                        └─ server/07_physics_mesh.gd
                                                            └─ server/06_animation.gd
                                                                └─ server/05_scene_tree.gd
                                                                    └─ server/04_ui_controls.gd
                                                                        └─ server/03_ui_semantic.gd
                                                                            └─ server/02_state.gd
                                                                                └─ server/01_value_json.gd
                                                                                    └─ server/base.gd (extends Node)
  ```

- **相对 `extends "xx.gd"` 的意义**：兄弟模块间用同目录相对路径 `extends`（子目录模块通过相对上一层解析），非侵入 `launch.gd` 从游戏工程外部用绝对文件路径 `load()` 时，Godot 按脚本所在物理目录解析继承链，不需要脚本位于用户 `res://` 下。
- **依赖方向铁律**：领域模块只能调用**祖先模块或同模块**中的函数（通过函数/桶依赖图 + Tarjan SCC 合并 + 拓扑排序保证无环），所以改代码加函数时不能反过来让子模块依赖父模块尚未定义的符号，否则继承链需要重排。`scripts/test/server-contract.test.mjs` 用 `extractFunction` 按函数名跨文件提取函数体做契约测试，不依赖物理相邻顺序。

各模块职责与承载命令数（126 条分发命令按处理函数归属统计）：

| 文件 | 承载命令数 | 职责说明与承载命令 |
| --- | --- | --- |
| `server/base.gd` | —（根类） | `extends Node`。全部信号（如 `ui_region_activated`）、常量（`BUSY_TIMEOUT=120`、`WIRE_SAFE_INT=9007199254740991`、`DEFAULT_PORT`）、成员变量（`_client`、`_server`、`_busy`、`_token`、`_port`、各状态字典），以及自动生成的 `ACTION_SETS` / `PARAM_SETS` 常量（生成标记之间由脚本写回）；提供 `_send_response`、`_send_response_raw`、`_finalize_response`（附 `warnings`/`accepted_keys`）、`_wire_encode`/`_wire_decode`、`_collect_unknown_keys` 等基础辅助。不要单独实例化它作为入口。 |
| `server/01_value_json.gd` | —（基础辅助层） | `_variant_to_json`（Vector/Color/Transform/Packed 数组转 JSON）、`_json_to_variant` / `_json_to_variant_for_property`（按提示或属性类型转换）、`_type_accepts`（写入类型检查）、`_parse_color_param`（字典/数组/hex 颜色解析）、`_visible_property_names` 与 `_cond_matches` 条件比较辅助、`_wait_ms`。不直接注册顶层 `command` 分支，被全链各模块调用。 |
| `server/02_state.gd` | 1 | 属性快照与恢复：`state`（`save`/`diff`/`restore`/`list`/`drop`，按显式 `watch` 列表保存最多 24 个属性，仅限当前场景实例，不保护物理/RNG/文件状态）。 承载命令：`state` |
| `server/03_ui_semantic.gd` | 2 | 语义 UI：`ui_regions`（为自绘 HUD 注册/更新/查询/点击区域，`click` 支持真实鼠标注入或 `mode:"invoke"` 调方法/发信号）与 `ui`（标准控件 `list`/`click`/`set_text`/`set_value`/`toggle`/`select` 或 `uv` 坐标点击）。 承载命令：`ui`、`ui_regions` |
| `server/04_ui_controls.gd` | 10 | UI 控件族与元素查询：承载下方列出的 10 条命令（包括 `get_ui_elements`、各类 `ui_*` 控件分支命令与 `ui_theme`/`ui_tree`）。 承载命令：`get_ui_elements`、`ui_control`、`ui_item_list`、`ui_menu`、`ui_popup`、`ui_range`、`ui_tabs`、`ui_text`、`ui_theme`、`ui_tree` |
| `server/05_scene_tree.gd` | 1 | 场景树：`get_scene_tree`（嵌套树支持 `root_path`/`max_depth`/`type_filter`/`name_filter`/`summary`/`changes_only`；紧凑行模式支持 `format`/`properties`/`limit`/`offset`/`snapshot`/`compare_to`/`diff_limit` 等）。 承载命令：`get_scene_tree` |
| `server/06_animation.gd` | 7 | 动画与骨骼播放、补间、动画资源构建与骨骼 IK。承载命令：`animation_control`、`animation_tree`、`bone_pose`、`create_animation`、`play_animation`、`skeleton_ik`、`tween_property` |
| `server/07_physics_mesh.gd` | 19 | 物理、网格、导航与 2D/地形节点：覆盖射线/刚体/关节/碰撞体/粒子、CSG/MultiMesh/程序化网格、GridMap/TileMap/地形与导航路径命令。承载命令：`add_collision`、`create_joint`、`csg`、`gridmap`、`mesh_instance`、`multimesh`、`navigate_path`、`navigation_3d`、`path_2d`、`path_3d`、`physics_2d`、`physics_3d`、`physics_body`、`procedural_mesh`、`raycast`、`set_particles`、`shape_2d`、`terrain`、`tilemap` |
| `server/08_audio_media.gd` | 7 | 音频与视频：音频播放、总线（`audio_bus`/`audio_bus_layout`/`audio_spatial`/`audio_effect`/`get_audio`）与视频 `video`。 承载命令：`audio_bus`、`audio_bus_layout`、`audio_effect`、`audio_play`、`audio_spatial`、`get_audio`、`video` |
| `server/09_system_net.gd` | 8 | 网络、系统、窗口与资源：HTTP/WebSocket/RPC/多人联机、窗口设置、本地化与资源加载（`resource`）及系统信息（`os_info`/`locale`）。 承载命令：`http_request`、`locale`、`multiplayer`、`os_info`、`resource`、`rpc`、`websocket`、`window` |
| `server/10_screenshot.gd` | 1 | 截图：`screenshot`（落盘或 base64、`png`/`jpg`/`quality`、`region` 裁剪、`width/height/scale` 缩放、`return_image:false`、`async` worker 编码、`probes` RGBA8 像素读取与 `compare_to` 参考图对比）。 承载命令：`screenshot` |
| `server/11_profile.gd` | 4 | 性能、实例身份与退出：`get_instance_info`（握手与 `protocol: 9`）、`get_performance`（首读 `fps_provisional`）、`profile`（采样/时间线导出）与 `quit`（优雅退出）。 承载命令：`get_instance_info`、`get_performance`、`profile`、`quit` |
| `server/12_clip.gd` | 1 | 事件短片：`clip`（滚动帧环形缓存 + 触发前后帧 → 静音 MJPEG `.avi`，`arm`/`trigger`/`status`/`save`/`cancel`，不覆盖已有文件，需渲染模式）。 承载命令：`clip` |
| `server/13_freeze_frames_signals.gd` | 11 | 时间控制、冻结与信号：精确逐帧 `step_frames`（含别名 `step`）、`pause_game`（含别名 `pause`，支持 `inspect`/`freeze`/`thaw`/`resume`/`pause`）、条件等待 `wait_for`、信号监听/轮询与信号连接/发射命令。承载命令：`await_signal`、`await_signal_poll`、`connect_signal`、`disconnect_signal`、`emit_signal`、`list_signals`、`pause`、`pause_game`、`step`、`step_frames`、`wait_for` |
| `server/14_input_keys.gd` | 11 | 键鼠/手柄/触控输入注入：支持单帧 `key` tap、`pressed` 保持、组合键/视角/按住帧数与 `route` 选择等。承载命令：`click`、`gamepad`、`input_action`、`input_state`、`key_hold`、`key_press`、`key_release`、`mouse_drag`、`mouse_move`、`scroll`、`touch` |
| `server/15_eval_script.gd` | 2 | 运行时脚本执行：`eval`（包进辅助 Node 的 `func _run():`，`$Path`/`self`/裸 `get_node` 改写到 `current_scene`，单行复合语句分号报错，空格缩进转 tab，编译槽缓存，Expression 求值诊断）与 `script`。 承载命令：`eval`、`script` |
| `server/16_capture_seq.gd` | 2 | 连续抓帧与录像序列：`capture_sequence`（精确帧偏移抓帧、`layout:"sheet"` 联系表与 `compare`）与 `record_video`（图片序列 + manifest）。 承载命令：`capture_sequence`、`record_video` |
| `server/17_event_capture.gd` | 2 | 触发式捕获：`capture_on_event`（条件或信号触发抓帧，`post_frames`/冷却/超时）与 `capture_on_event_poll`（轮询或 `cancel`）。 承载命令：`capture_on_event`、`capture_on_event_poll` |
| `server/18_scene_nodes.gd` | 18 | 场景与节点核心操作：属性读写校验（`get_property`/`set_property`/`serialize_state`）、方法调用、节点增删/实例化/重挂/分组、场景切换、计时器、`process_mode`/`time_scale`/`wait`（含别名 `wait_frames`）。承载命令：`call_method`、`change_scene`、`create_timer`、`find_nodes_by_class`、`get_node_info`、`get_nodes_in_group`、`get_property`、`instantiate_scene`、`manage_group`、`process_mode`、`remove_node`、`reparent_node`、`serialize_state`、`set_property`、`spawn_node`、`time_scale`、`wait`、`wait_frames` |
| `server/19_render_env.gd` | 17 | 渲染、相机、画布与环境：相机与环境、2D 灯光/画布/Parallax、渲染参数与调试绘制、3D 光效/GI/Sky/视口等。承载命令：`3d_effects`、`camera_attributes`、`canvas`、`canvas_draw`、`debug_draw`、`environment`、`get_camera`、`gi`、`light_2d`、`light_3d`、`parallax`、`render_settings`、`set_camera`、`set_shader_param`、`sky`、`viewport`、`world_settings` |
| `server/20_dispatch_sequence.gd` | 2 | 总调度与批量编排：`_handle_command`（JSON 解析、`_busy` 锁、`_wire_decode`、未知键收集与 await 派发）与 `_dispatch_command`（`match` 总表）；业务上承载 `batch`（顺序执行多条子命令并统一回包，禁止嵌套）与 `run_sequence`（测试序列步骤执行）。 承载命令：`batch`、`run_sequence` |

> 注：各模块命令归属按实现其 `_cmd_*` 处理函数所在的 `.gd` 文件统计，合计 126 条，与 `command-spec.json` 一致。另外，`godot_command` 的 `command:"test"` 在 Node 侧 `plugin/lib/plan-runner.mjs` 运行测试计划（不走游戏内 `match command`）；`profile` 未给 `action` 或 `action:"sample"` 时由 `interaction.mjs` 在插件层先跑采样循环再按需发 TCP 命令。

### 4.3 `plugin/tools/` —— 四组工具定义

每个文件导出 `create*Tools(defineTool, rt)`，返回工具对象数组；`defineTool` 来自 `lib/tool-wrapper.mjs` 的 `makeDefineTool`。

| 文件 | 导出函数 | 定义的工具 | 说明 |
| --- | --- | --- | --- |
| `plugin/tools/engine.mjs` | `createEngineTools` | `godot_set_engine_path`、`godot_ping`、`godot_run_project`、`godot_stop_project`、`godot_get_debug_output` | 引擎路径配置、实例生命周期（启动参数透传、movie 录像选项组装、接管/复用逻辑调用）与日志读取。 |
| `plugin/tools/interaction.mjs` | `createInteractionTools` | `godot_command`、`godot_command_spec`、`godot_screenshot`、`godot_run_sequence`、`godot_profile` | 运行时交互主战场。含 `executeSingleMode`/`executeBatchMode`（最多 64 条批量、eval 诊断附加）、`page`/`max_chars` 分页截断、`profile` 默认采样循环、`screenshot` 落盘后读回图片交宿主附件服务等适配逻辑。 |
| `plugin/tools/headless.mjs` | `createHeadlessTools` | `godot_run_headless`、`godot_headless_op`、`godot_validate_script` | 无头一次性子进程调用（注入 `GODOT_BRIDGE_NO_SERVER=1` 和 `--quit-after` 等保护），静态操作白名单校验与单脚本编译校验。 |
| `plugin/tools/project.mjs` | `createProjectTools` | `godot_project_op` | 7 个工程文件分支的参数白名单校验（`PROJECT_OP_KEYS`）、`project_path` 解析与错误格式化。 |

### 4.4 `plugin/lib/` —— 29 个运行时与辅助模块

按职责分六组（全部 ESM）：

**① 运行时主控、状态与 TCP 桥**
- `runtime.mjs`（最大核心模块）：`createRuntime(ctx, config, { assetDir })`。负责引擎路径解析与持久化（`configEditor` 写 profile patch）、`launchProject`（端口探测、`get_instance_info` 握手、协议 9 闸门 `requireCurrentProtocol`、token 复用/同项目接管/异端口避让 `port+1..+5`）、`spawnOwnInstance`（构造 env：token、端口、`user_data` 隔离 `APPDATA`/`HOME` 覆盖、后台私有桌面启动、录像路径与像素预算保护）、`waitForGame`（主动 TCP 探测就绪）、`ensureGameService`（运行时工具自愈式启动前置）、`runGameCommand`、stdout/stderr 增量缓冲读取与 `diagnoseCrash`。
- `state.mjs`：插件当前被驱动实例的可变单例状态（进程句柄、pid、端口、token、projectPath、`external` 标记、输出读取偏移、最近一次 `exit_report` 等）。用 ES module live binding 导出访问器。
- `bridge.mjs`：进程内 TCP 长连接客户端 `createBridge`（每条连接单在途 + 队列，`id` 递增匹配并丢弃迟到响应、超时后不重发非幂等命令、AbortSignal 取消队列/停止等待、缓存上限 `MAX_PORTS = 4`）。相对旧的每条命令 spawn `node -e` 方案把往返延迟降到毫秒级。
- `constants.mjs`：零副作用静态常量（`PORT=9090`、`COMMANDS` 白名单、`HEADLESS_OPS`、`PROJECT_OPS`、`PROJECT_OP_KEYS`、`GODOT_KEYCODES`、`SKILL`、`PROMPT_SECTIONS`、兼容降级用一次性 node 桥字符串 `BRIDGE`）。

**② 启动、路径、JSON 与数值卫生**
- `debug-guard.mjs`（位于 `plugin/` 根而非 `lib/`）：启动参数规范化、互斥校验（`movie` vs `movie_path`、`headless` vs `resolution/movie` 等）、argv/env 构造、调试器回溯提取。
- `project-path.mjs`：把 `.` / `./game` 等相对 `project_path` 统一按 workspace 根解析成绝对路径，并处理相对当前工程目录的资源路径转换。
- `project-import.mjs`：新项目资源导入探测——`inspectProjectImport` 只读检查项目里是否有可导入资源（图片/SVG/模型/音频/字体/视频）且 `.godot/imported` 缺失或为空，`autoImportResultFields` 把自动导入的轻量摘要（`auto_imported` / `auto_import` / `auto_import_error`）整理为工具回执字段；`runtime.ensureProjectImported` 据此在 headless 运行或启动前自动跑一次 `godot --headless --import`。
- `workspace-paths.mjs`：路径边界检查 `isWithin` / `inside`（防 `..` 越界）、`portable` 分隔符统一与资源相对路径生成。
- `json.mjs`：路径规范化 `normalizeAbs`、所有权令牌 `newToken()`（`'dsb'` 前缀）、工具返回值 `normalizeResult`（lossless JSON 清洗并回报 `json_formatted`）。
- `numbers.mjs`：整数/精度保护（`parseExact` 读取计划文件避免 JSON 数字先四舍五入、`int64` 标记处理、`checkNumbers` 拒绝 `NaN`/`Infinity`）。

**③ 工具包装、参数索引与输出渲染**
- `tool-wrapper.mjs`：`makeDefineTool(rt)` 把作者侧 `{ properties, required }` 转成 DSH 0.4 `defineTool` 需要的逐属性 map，并包装 `checkNumbers` 数值守卫、`ensureGameService` 运行时前置检查与异常兜底（返回 `{ error }`）。**注意**：它只自动转换顶层 `required` 数组；嵌套 object 的 `additionalProperties`、嵌套 `required: true` 和 `oneOf` 必须在工具定义本身写对（`0.3.1` 的 `scripts/test/tool-schema.test.mjs` 专门锁死这些约束）。
- `tool-output.mjs`：`renderResultBlocks` 把工具结果渲染为 DSH `ContentBlock[]`，截图结果附加 image block 供模型直接看图。
- `command-spec.mjs`：读取 `command-spec.json` 并按 `command`/`action` 切片查询（`lookupCommand`），供 `godot_command_spec` 使用。
- `output.mjs`：`godot_command` 输出整形（`detail`/`results`/`keep_indices`）、`page` 数组缓存与 `cursor` 分页（内存保留 5 分钟，读 `cursor` 不重放命令）、`validateOutput` 校验与 `truncate` 体积截断保护。
- `fields.mjs`：安全路径解析 `fields(path)` 与 `select(value, path)`（路径分段不遍历原型、不触发方法，支持带点的字典字面量键）。

**④ 测试计划、序列与状态断言（部分移植自 codex-godot-bridge）**
- `plan-runner.mjs`：`runPlan(hooks, params, options)` 执行 Node 侧测试计划（`command:"test"`），支持 `steps`/`plan_path`、`parameters`/`blocks`/`use`/`repeat` 模板、`dry_run` 静态预检、`assert`/`visual` 断言、`validate_script`/`restart` 步骤、失败 `failure_context` 取证、`save_plan`、`report.json` 与 `artifacts_dir` 产物落盘。
- `plan-actions.mjs`：测试计划与动作参数的 JSON Schema 片段与静态预检（在触碰游戏或写计划前校验）。
- `templates.mjs`：计划参数/块模板展开（纯数据展开，不含表达式解释器）。
- `assertions.mjs`：`checkAssertion` / `matches` / `assertValue` 实现 `eq/ne/gt/gte/lt/lte/between/contains/approx/increased/decreased/delta` 等断言比较。
- `failure-context.mjs`：测试失败上下文采集（运行前 baseline、失败时对比 before 收集场景树 diff / 关键属性 / 性能 / 截图，支持 `shortenContext` 压缩）。
- `tree.mjs`：场景树 diff `diff(before, current, limit)` 与紧凑树后处理 `finishTree`。

**⑤ 诊断、校验与收尾报告**
- `diagnostics.mjs`：`summarizeOutput` 把 Godot stdout/stderr 按 `SCRIPT ERROR`/`ERROR`/`WARNING`/泄漏归类去重计数（带 `file:line` 与截断栈），供 `godot_get_debug_output(format:"summary")`。
- `exit-report.mjs`：`buildExitReport` 根据退出日志与快照生成优雅退出报告（错误/警告计数、孤儿节点、泄漏对象/资源、退出阶段、`clean_shutdown` 与建议提示）。
- `validate-report.mjs`：把 `validate_script.gd` 的 stdout/stderr 解析成结构化结果（`valid`、脚本语法错误、项目 `project.godot` 损坏 `project_file_error`、Variant 推断告警当错误、引擎级非致命错误 `engine_errors` 等纯函数）。
- `schema-validator.mjs`：用 `createRequire` 容错加载 CJS 依赖 `ajv`（避免顶层 `import` 失败拖垮整个插件；无 `ajv` 时回退内置 JSON Schema 子集校验器），供测试计划预检使用。
- `movie.mjs`：`inspectMovie` 解析 Godot `--write-movie` 生成的 AVI 文件 RIFF `avih` 与尾部 `idx1` 索引，确认录像真正封口并返回 `{ finalized, frames, width, height, actual_fps, bytes }`。

**⑥ 技能装配与激活门禁**
- `skills.mjs`：`bundledSkills()` 装配随包技能列表——内联 `SKILL`（`godot-bridge` 契约）与从磁盘读取 `plugin/skills/godot-4-development/SKILL.md` 及其 `references` 的路径映射。
- `activation.mjs`：`createActivation(ctx, opts)` 实现按 agent 的工具可见性门禁（详见 [兼容说明 A.2](./agent-compatibility.md#a2-为什么其他-agent-在-dsh-里看不到工具——工具可见性门禁)）：跟踪 `agent/created`、`agent/disposed`、会话事件与 skill 加载结果，维护 `known` agent 集合并向 `publish(agent, names)` 推送 `registry.set`，内置“宁可全量暴露也绝不锁死”的安全降级逻辑。

### 4.5 `plugin/windows/` —— Windows 私有桌面与光标隔离

当 `godot_run_project` 在 Windows 上 `background` 未显式设为 `false` 时，`runtime.mjs` 用私有桌面方式启动游戏，让后台渲染与输入注入不干扰用户当前桌面和鼠标：

- `desktop.ps1`：启动包装脚本，调用/嵌入 C# 逻辑在独立非输入桌面（`CreateDesktop`）上拉起 Godot 子进程，生成临时票据目录与配置，并回传窗口句柄/状态。
- `desktop.cs`：内联/预置的 C# P/Invoke 辅助（Win32 桌面与窗口站 API），负责创建私有桌面、设置线程桌面、限制窗口站光标写入（`cursor_isolation: "restricted_window_station"`），避免游戏鼠标锁定/隐藏污染用户主桌面光标。

这两个文件随 `plugin/` 进入 npm 包；只在 Windows 且 `background` 生效时使用（非 Windows 设 `background: true` 会被明确拒绝并提示改用 `background: false` 或 `headless: true`）。

### 4.6 `plugin/skills/` —— 随包发布的知识技能

- `plugin/skills/godot-4-development/SKILL.md` + `references/`（24 份 Markdown 参考资料）+ `LICENSE`：上游 Godot 4.x 开发知识包（MIT），按领域拆分为平台/导出、编辑器、2D/3D 图形、物理、渲染、UI、音频、网络、本地化等分册，避免主文件臃肿。
- 它在运行时被 `lib/skills.mjs` 包装成 runtime skill，与 `godot-bridge` 契约 skill 一起在宿主的 `skills` 目录/服务中注册；加载任一都会解锁工具。

---

## 5. `docs/` —— 项目文档（随 npm 包分发）

| 文件 | 生成方式 | 维护说明 |
| --- | --- | --- |
| `agent-compatibility.md` | 手写 | 面向外部 AI / Agent 的接入契约：DSH 工具路径（含 skills 门禁）、外部直连 TCP 启动器/协议/代码示例、单客户端与 `_busy` 并发规则、端口接管与进程所有权、Variant/64 位整数编码、排错手册。协议或行为契约变更时同步修改。 |
| `api-reference.md` | 自动（`npm run docs:api` → `scripts/gen-docs.mjs`） | 从活的工具定义源码、`command-spec.json`、`constants.mjs` 和 `godot_operations.gd` 生成，覆盖插件导出、环境变量、14 个工具完整参数表与描述、126 条游戏命令的键/action/枚举/notes 以及无头/工程分支。请勿手改；`npm test` 中的 `scripts/test/docs.test.mjs` 会执行 `--check` 检查它是否与代码同步。 |
| `file-structure.md` | 手写 | 本文件。新增/删除/重命名目录或核心文件时请同步更新。 |

---

## 6. `scripts/` —— 构建、生成、诊断与测试

| 文件 / 目录 | 说明 |
| --- | --- |
| `scripts/check-plugin-contract.mjs` | `npm run check`（或 `node scripts/check-plugin-contract.mjs --root <dir>`）。纯静态检查，无需 DSH 安装：验证 `package.json` 的 `main`/`exports`/`dsh.bundle.patch` 存在且在 `files` 白名单内；`dsh.client` 声明字段合法、`client/client.js` 用 `__ModuleLoader__.load` 注册正确 `id`、只 require 平台种子模块、注册槽位 key 匹配；扫描 `plugin/` 中所有 `@deepseek-ai/*` import 是否都在 `peerDependencies` 声明（防止 symlink/linked 根路径报 `ERR_MODULE_NOT_FOUND`）；验证入口导出 `name`/`apply` 且无 `export default`。 |
| `scripts/gen-command-params.mjs` | `npm run docs:params`。通过 `scripts/lib/server-source.mjs` 读取完整继承链合并源码，从 `match command` 提取命令、从 `match action` / `if action ==` 提取合法 action、从 `params.get(...)` 等提取实际读取的参数键、`## @note` 提取语义约定，写回三处：`.agents/skills/godot-command-api/references/parameters.md`、`plugin/command-spec.json`、`plugin/server/base.gd` 中生成标记之间的 `ACTION_SETS`。**改完服务端命令或参数后必须运行它**，再运行 `npm run docs:api` 同步 API 文档。 |
| `scripts/gen-docs.mjs` | `npm run docs:api`。调用四组 `create*Tools` 拿到活的工具参数 schema（用脚本生成 16 个工具的参数表），读取 `command-spec.json` 与 `constants.mjs` 生成 126 条命令详情与索引，解析 `godot_operations.gd` 各函数体的 `params` 键，输出 `docs/api-reference.md`。加 `--check` 时只比较文件内容是否一致（供测试调用）。 |
| `scripts/diagnose-dsh-resolution.mjs` | 诊断插件在 DSH profile 中为何解析不到 `@deepseek-ai/*` 包（典型于升级 DSH 后工具消失）。会自动以 DSH 桌面端 Electron 的 Node 模式（`ELECTRON_RUN_AS_NODE=1`）重新执行自身，加载 `@deepseek-ai/dsh-app-boot` 的真实运行时解析配置，并在 worker（`scripts/lib/resolution-probe-worker.mjs`）中按 launcher 同等方式 import 插件入口。支持 `--dsh-app`、`--home`、`--profile`、`--repo`（模拟 linked 根目录）、`--target`、`--expect ok\|fail`。 |
| `scripts/lib/server-source.mjs` | 导出 `SERVER_ENTRY` 与 `serverChainPaths()`，沿 `mcp_interaction_server.gd` 的相对 `extends "..."` 链追溯到 `base.gd`（带循环检测），返回从基类到叶子入口排序的文件列表和合并源码文本。 |
| `scripts/lib/resolution-probe-worker.mjs` | 被 `diagnose-dsh-resolution.mjs` 在 worker 中加载的探针模块，执行实际的模块解析与入口导入测试并回传结果。 |

### `scripts/test/` —— 测试套件

`package.json` 的 `npm test` 通过 `node --test <显式文件列表>` 运行（新增测试文件需手动加进该列表）。分三组：

1. **工具与参数层测试**：
   - `tool-schema.test.mjs`：按 DSH 0.4 `ParameterSchemaSpec` 编译规则检查全部 16 个工具参数 schema（防 `required` 数组、`anyOf`、缺 `additionalProperties` 回归），并锁定 `movie` 和 `page.path` 编译结果。
   - `dsh040-upgrade.test.mjs`：锁定 DSH 0.4 迁移与 0.4~0.5 兼容范围——`engines.dsh`/peer 基线、入口不再注入已迁移的 `timer` 服务、`package.json` 导出 `./icon`/`./locale/*.json`/`./package.json`、图标与中英文简介文件存在且可读。
   - `docs.test.mjs`：运行 `gen-docs.mjs --check` 确保 API 文档同步；检查三份 `docs/` 文档存在且 `README.md` 链接可达、`package.json` `files` 含 `docs/`。
   - `tool-args.test.mjs`：验证工具声明的参数确实传到了游戏命令 `params`（防声明了 `save_path` 却没接线）。
   - `command-spec.test.mjs`、`project-op.test.mjs`、`launch-options.test.mjs`、`project-path.test.mjs`、`project-create.test.mjs`、`sequence-tool.test.mjs`、`screenshot-output.test.mjs`、`output-shape.test.mjs`、`diagnostics.test.mjs`。
2. **运行时桥、生命周期与激活测试**：
   - `bridge.test.mjs`：进程内 TCP 长连接队列、`id` 匹配、超时与断线行为。
   - `activation.test.mjs`：skills 门禁解锁与降级逻辑。
   - `batch.test.mjs`、`await-signal.test.mjs`、`eval-guard.test.mjs`、`eval-runtime.test.mjs`、`exit-report.test.mjs`、`json-lossless.test.mjs`、`validate-report.test.mjs`。
   - `server-contract.test.mjs`：跨 20 个领域模块检查服务端函数/协议契约（使用 `extractFunction` 提取函数体）。
   - `merge-v040.test.mjs`：保障后续合并进来的特性（冻结/快照/UI 操作/clip/紧凑树/性能时间线等）的参数与语义不回归。
   - `fixes-032.test.mjs`：锁定 0.3.2 使用反馈修复——`wait_frames` 别名、batch 整体 `success`/`failed_indices`、断言 `store` 变量与缺失方法/属性诊断、eval 场景改写与单行分号拒绝、`ui` 的 `value` 键、`CPUParticles` 与节点命名/截图提示。
   - `fixes-033.test.mjs`：锁定 0.3.3 使用反馈修复——`click` 发送完整 press → held motion(`button_mask`) → release 与 `mouse_drag` 的 flush/等待/mask 对齐、`.godot/imported` 探测与 `autoImportResultFields`、`godot_run_headless` / `godot_headless_op` / `godot_validate_script` 自动导入 hook、`godot_screenshot`（单条、批量、缺省路径、`return_image:true` 显式回读）默认落盘只回轻量路径。
   - `fixes-034.test.mjs`：锁定 0.3.4 使用反馈修复——eval 宽松预处理（`:=`→`=`、单行分号拆行、`lenient:false` 保留严格拒绝）与 `evalFixHints` 冒号/括号/缩进提示、持久 `scratch` 参数与回执、`godot_eval` / `godot_wait_frames` 短工具与描述收敛、`docs/cheatsheet.md` + `godot_command_spec({cheatsheet:true})`、截图 `reset_smoothing` 默认重置与 `false` 提示、eval/batch/plan 自适应默认超时估算。
3. **GDScript 测试夹具**（非 `node --test` 直接运行，由对应测试读取内容或交给 Godot 校验）：
   - `scripts/test/eval_guard.gd`、`scripts/test/signal_arity.gd`（及对应 `.gd.uid`）与 `scripts/test/fixes_032.gd`（0.3.2 实机回归：不启 TCP 直接挂服务端跑 eval/sequence/batch/particles/ui/spawn_node）、`scripts/test/fixes_033.gd`（0.3.3 实机回归：不启 TCP 挂服务端验证 `click` / `mouse_drag` 的事件序列、按住 motion 触发绘制与右键 mask）、`scripts/test/fixes_034.gd`（0.3.4 实机回归：eval 宽松预处理与 strict、持久 scratch、Camera2D 平滑重置/提示）。

运行方式：在符合 `engines.node` 的 Node 版本（如 DSH 自带 Node `24.22.3`）下执行 `npm test` 与 `npm run check`。

---

## 7. `.agents/` —— 仓库维护者/Agent 技能目录

- `.agents/skills/godot-command-api/SKILL.md`：面向维护者与其他编程 Agent 的“`godot_command` 参数参考与失败处置”说明——总结为什么键名写错不会报错、`eval` 边界、`batch`/`accepted_keys`/`warnings` 用法、`timeout` 不等于实例死亡等三条硬规则。
- `.agents/skills/godot-command-api/references/parameters.md`：由 `npm run docs:params`（`scripts/gen-command-params.mjs`）自动生成的参数与动作索引（分“带 action 的命令”、“不带 action 的命令”、“语义约定（@note）”、“枚举值”四部分），内容源自服务端代码，报错里的 `accepted_keys`/`actions` 与它同源。

与 `plugin/skills/` 的区别：
- `plugin/skills/godot-4-development/` 是**随包分发给终端用户 Agent** 的 Godot 4 通识知识库（进 npm 包，运行时会作为 runtime skill 注册）。
- `.agents/skills/godot-command-api/` 是**随源码仓库分发给代码维护者/编程 Agent** 的参数速查技能（不进 npm `files` 白名单），对应参数的真源是服务端源码生成的 `plugin/command-spec.json` 与 `references/parameters.md`。
