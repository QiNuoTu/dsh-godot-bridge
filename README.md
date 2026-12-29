<img src="https://raw.githubusercontent.com/QiNuoTu/dsh-godot-bridge/main/assets/banner.jpg" width="100%" alt="dsh-godot-bridge — DeepSeek Harness 与运行中 Godot 游戏之间的桥">

# dsh-godot-bridge

[![version](https://img.shields.io/badge/version-0.3.6-58a6ff?style=flat-square)](https://github.com/QiNuoTu/dsh-godot-bridge/releases)
[![DSH](https://img.shields.io/badge/DSH-0.4.0%20~%200.5.0-1f6feb?style=flat-square)](https://github.com/deepseek-ai/deepseek-harness)
[![Godot](https://img.shields.io/badge/Godot-4.8-478cbf?style=flat-square&logo=godotengine&logoColor=white)](https://godotengine.org)
[![license](https://img.shields.io/badge/license-MIT-3fb950?style=flat-square)](LICENSE)
[![based on](https://img.shields.io/badge/based%20on-Smalldy%2Fgodot--bridge-8b949e?style=flat-square)](https://github.com/Smalldy/godot-bridge)

**[中文](README.md) · [English](README.en.md)**

DSH 插件：**Godot 4.x 全栈游戏开发**。让 AI 通过 TCP 交互服务器操作引擎：场景检视、场景搭建、输入注入、截图查看、项目文件编辑与导出。

不必先打开编辑器，也不必手动起引擎：工具会自己在后台拉起实例——`godot_run_project` 起一个可交互实例，`godot_run_headless` 跑无头批次；实例生命周期也由插件管：同项目已在跑就接管而不是重复启动，只停自己起的进程。

随包还提供两个按需加载技能：`godot-bridge`（工具操作契约）与 `godot-4-development`（全栈开发知识，覆盖渲染器选型、2D/3D 图形与物理、GDScript/C#、着色器、音频、动画、UI、国际化与导出）。

### 文档与版本线

- **[给其他 AI / Agent 的兼容接入说明](docs/agent-compatibility.md)**：面向其他 AI / Agent（Codex、Claude Code、Python/Node 脚本、其他 DSH 插件）的接入契约——DSH 技能门禁、非侵入 `launch.gd` 外部启动、TCP 换行 JSON 协议（protocol 9）、单客户端/单在途并发规则、端口接管与进程所有权、Variant 与 64 位整数编码、排错手册，附 Python 与 Node 客户端示例。
- **[一页速查表](docs/cheatsheet.md)**：常用循环（eval → wait_frames → 截图 → 抽查 → stop）、短工具选型、eval/scratch 规则、截图与相机平滑、超时与收尾。也可以直接 `godot_command_spec({cheatsheet:true})` 取回。
- **[API 文档](docs/api-reference.md)**：插件导出与宿主接口、环境变量、16 个 `godot_*` 工具的完整参数表与说明、126 条游戏内 TCP 命令的键/action/枚举/语义约定、无头静态操作与工程分支白名单（由 `npm run docs:api` 自动生成）。
- **[文件文档](docs/file-structure.md)**：仓库目录与文件职责、服务端 `base.gd` + 20 个领域模块的继承链与命令归属、npm 打包白名单、生成脚本与测试套件说明。

> 版本线：插件保持 **0.x** 系列，**`0.3.0`** 为 TCP 服务端模块化基线，当前 **`0.3.6`**（DSH 兼容 `>=0.4.0-rc.1 <0.6.0`，游戏内协议 `protocol: 9` 不变）。

<details>
<summary>完整版本演进（0.3.0 → 0.3.6）</summary>

- **0.3.0**：TCP 服务端模块化拆分基线（此前误标为 `3.0.0`）。
- **0.3.1**：修复 DSH 0.3 参数 schema 校验导致的插件启用失败并补齐三份文档。
- **0.3.2**：修复真实使用反馈（`wait_frames` 别名、batch 整体 `success`、断言报错与 `store` 变量、eval 场景上下文与单行分号、`CPUParticles` 等）。
- **0.3.3**：修复使用反馈（`click` 补齐按住状态的 motion 事件、新建项目自动 `--import`、`godot_screenshot` 默认落盘只回轻量路径）。
- **0.3.4**：继续吸收使用反馈（eval 宽松预处理与常见错误提示、持久 `scratch` 字典、精简工具描述并拆出 `godot_eval` / `godot_wait_frames` 短工具、cheat sheet、截图前自动重置 Camera2D 平滑、默认超时自适应）。
- **0.3.5**：按 DSH 0.4 更新指南迁移到 DSH 0.4 基线（`^0.4.0-rc.1`，不再兼容 0.3）、修复 `package.json` 显示元数据导出、补齐图标与中英文简介。
- **0.3.6**：将 DSH 兼容范围放宽到 `>=0.4.0-rc.1 <0.6.0`（覆盖 0.4.x 与 0.5.x），重制 README 头图，并折叠 README 长章节。

</details>

从规划、写代码、搭场景，到调试、截图复核、导出发布，一个插件覆盖整条流程——不是只有一堆远程控制命令。

> **本仓库基于 [Smalldy/godot-bridge](https://github.com/Smalldy/godot-bridge) 修复而来。** 游戏内 TCP 交互服务器、命令集与全部 Godot 端 GDScript 都出自该项目——感谢原作者 [Smalldy](https://github.com/Smalldy) 打下的底子。本仓库与原作者无隶属关系。
>
> 同样感谢 [akira399/dsh-godot-skill](https://github.com/akira399/dsh-godot-skill)（`godot-4-development` 技能，MIT）与 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)（宿主框架）。完整致谢见[文末](#致谢)。
>
> 🤖 **如果你使用的是 Codex（OpenAI Codex CLI / Codex 桌面端），请直接使用专为 Codex 适配的版本：[KKqqCat/codex-godot-bridge](https://github.com/KKqqCat/codex-godot-bridge)**。请前往该仓库并按其 README 的 Codex 接入说明安装（stdio MCP 通道、`install.ps1` 注册与使用指南都在那里维护）；本仓库面向 **DeepSeek Harness（DSH）** 插件生态。我们特别感谢 `codex-godot-bridge`：本项目的深度冻结与帧控制、`wait_for`、语义 `ui`、状态快照、事件短片、截图对比、非侵入启动与存档/桌面隔离、测试计划、输出整形与 64 位整数等大量能力都吸收/合并自它，二者是面向不同宿主、互相借鉴的姊妹版本。

## 环境要求

| | |
|---|---|
| DSH | **≥ 0.4.0-rc.1，< 0.6.0** |
| Godot | 4.x（在 **4.8.stable** 上测试） |
| Node | ≥ 24.22.3（或 ≥ 26.13.1）——DSH 0.4 自身的要求 |

> **插件 0.3.5 起只支持 DSH 0.4 基线；0.3.6 进一步放宽到 `>=0.4.0-rc.1 <0.6.0`（覆盖 0.4.x 与 0.5.x），仍不再兼容 DSH 0.3 及更早版本。** DSH 0.4 将官方服务迁入 `std` 命名空间（`timer` → `std:timer`，本插件已移除未使用的 timer 注入）并延续按 agent 声明的 `AgentToolRegistry`。
> `engines.dsh` 声明为 `>=0.4.0-rc.1 <0.6.0`——装到 0.3.x 或更早版本上会被 DSH 明确拒绝，而不是半残地跑起来；0.4.x / 0.5.x 均可加载。
> 仍使用 DSH 0.3 的部署请留在 **0.3.4**（`npm i dsh-godot-bridge@0.3.4`）。

## 安装

npm（推荐）：

```bash
dsh plugin --profile desktop add dsh-godot-bridge
```

直接装 npm 包再看依赖：

```bash
npm install -D dsh-godot-bridge
npx -p @deepseek-ai/dsh dsh plugin --profile desktop add dsh-godot-bridge
```

从 GitHub 装最新源码：

```bash
dsh plugin --profile web add github:QiNuoTu/dsh-godot-bridge
```

重启 DSH 后设置一次引擎路径——插件页 → dsh-godot-bridge → **Godot 可执行文件路径**，或让模型调用 `godot_set_engine_path`。本项目测试用的就是 Steam 版 4.8：`D:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe`。

<details>
<summary>历史升级须知（0.1.x → 0.3.0）</summary>

> 升级到 0.1.7 之后请重启 DSH 并重新 `godot_run_project`：游戏内 autoload 协议升到了 4，旧实例会被明确拒绝而不是静默接管。
>
> 从 0.1.x 升到 0.2.0 时同样要重启 DSH：DSH 侧要从 0.2.2/0.2.3 升到 0.3.0，插件的注册方式也换了一套（见上面的黄色说明）。工具名、参数、返回值都没变，技能与开关行为也没变。
>
> 从 0.2.x 升到 0.3.0 后重启 DSH 并重新 `godot_run_project`：协议升到 8，旧实例会被明确拒绝并重写 `autoload/mcp_interaction_server.gd`。新增的 `godot_run_sequence` / `godot_profile` 两个工具与其他既有工具一样受技能门禁管理；既有工具与命令保持兼容。
>
> 0.3.0 升到 0.4.0：重启 DSH 并重新 `godot_run_project` 重写 autoload 即可；协议仍是 8，工具名与既有参数不变。`godot_command` 新增 `wait_for` / `state` / `ui` / `clip` 四条命令，并在 `pause_game` / `step_frames` / `await_signal` / `key_press` / `screenshot` / `capture_sequence` / `get_scene_tree` / `profile` / `run_sequence` 上增加可选参数（旧的调用方式与回执字段保持兼容）。
>
> 0.2.3（回到 2.0 基线的小版本号，全量合并 codex 分支能力）：协议升到 **9**。`godot_run_project` 改为**非侵入外部启动器**（`--script launch.gd`），不再向你的工程写入 `autoload/mcp_interaction_server.gd` 或修改 `project.godot`；`user://` 默认隔离为 `session` 模式（Windows 默认 `background:true` 在私有非输入桌面运行并隔离光标，不抢鼠标、静音、限 60 FPS）。若需沿用可见窗口或共享真实存档，传 `background:false` / `user_data:"shared"`。升级后重启 DSH 并重新 `godot_run_project`（协议低于 9 的旧实例会被明确拒绝）。

</details>

## 工具

| 分组 | 工具 |
|---|---|
| 引擎与实例 | `godot_set_engine_path` · `godot_ping` · `godot_run_project` · `godot_stop_project` · `godot_get_debug_output` |
| 运行时交互 | `godot_command` · `godot_eval` · `godot_wait_frames` · `godot_screenshot` · `godot_command_spec` · `godot_run_sequence` · `godot_profile` |
| 无头执行 | `godot_run_headless` · `godot_headless_op` · `godot_validate_script` |
| 项目与导出 | `godot_project_op` —— 一个入口七个分支：`create_project` · `create_script` · `set_setting` · `manage_autoloads` · `manage_input_map` · `manage_export_presets` · `export` |

`godot_project_op` 的参数按分支校验：拼错或多余的键会被拒绝并列出该分支的合法键，不会静默失效。

`godot_command` 携带约 100 条游戏内命令（场景树、属性、输入、动画、物理、UI、音频、网络）。它支持 **`commands=[{command, params}, ...]` 批量调用**：一次工具调用、一次往返顺序执行多条命令，返回 `{success, count, results: [{command, ...response}]}`。每条命令的参数键与合法 action 由服务端源码提取：运行 `npm run docs:params`，输出 `.agents/skills/godot-command-api/references/parameters.md` 与 `plugin/command-spec.json`。

`godot_command_spec` 用来按需查这些键：不带参数列命令，带 `command` 给出该命令的 action 与顶层键，再加 `action` 给出该分支的键。每次只返回当前这一条切片，不会把整表读进上下文；`cheatsheet:true` 直接返回一页速查表。它读的索引同时生成到 `plugin/command-spec.json`，随包发布。

高频路径已经拆成短工具：`godot_eval`（GDScript 求值 + 持久 `scratch` 字典）、`godot_wait_frames`（等渲染/物理帧）与 `godot_screenshot`，模型不必先读 `godot_command` 的长说明。`godot_command` 的说明已从约 4.3 KB 收敛到约 1.1 KB，其余细节按需从 `godot_command_spec`、速查表与技能文档获取。

### 按需加载（skill + 工具门禁）

宿主提供 `skills` 服务（即挂了 `@deepseek-ai/dsh-skill` 与 `dsh-tool-skill`）时，插件进入按需加载模式，无关任务不再每轮为 Godot 付费。随包提供**两个**技能：

| 技能 | 内容 | 何时加载 | 来源 |
|---|---|---|---|
| `godot-bridge` | 工具操作契约：启动通道、实例所有权、调试器与 eval、端口与协议 | 用 `godot_*` 工具之前 | 本仓库 |
| `godot-4-development` | Godot 4 全栈开发知识：渲染器、2D/3D、GDScript/C#、着色器、动画、UI、导出 | 写脚本、搭场景、做玩法时 | 合自 [akira399/dsh-godot-skill](https://github.com/akira399/dsh-godot-skill)（MIT） |

`godot-4-development` 拆成「主文件 + 24 份参考」：主文件只留必读部分（核心概念、渲染器选型）与两张索引，加载约 1,365 token；20 个领域（平台导出、编辑器、2D/3D 图形与物理、着色器、脚本、音频、导入、输入、导航、网络、国际化、窗口、移动端/XR、GUI、动画、文件、杂项）各一份，加上项目结构、工作流、节点选型、代码模板四份通用参考，都在 `references/` 下（每份 0.5–1.5 KB），用到哪个读哪个。

- **16 个 `godot_*` 工具**只对「加载过任一技能」的 agent 可见。加载方式有两种：模型按描述自行调用 `skill`，或用户直接输入 `/godot-bridge` 或 `/godot-4-development`。`resume` / `fork` 之后靠请求头里保留的 `godot_*` 声明恢复，不需要重新加载。
- 机制换成了 0.4 的写法：工具注册进独立的 `AgentToolRegistry`，再按 agent 用 `set(agent, names)` 声明它当下能看到哪些名字（0.2 的 `register(tool, { when })` 单步条件已被 DSH 移除）。因此门禁是**按 agent 生效**的：模型在别的会话里没加载过技能，那个会话就看不到这些工具，也不为它们付 token。
- 约束与工具由同一份状态驱动。宿主没有 `skills` 服务时自动退回常驻提示词小节 + 工具始终可见，行为与旧版一致。`skills` 是可选依赖，不在入口的 `inject` 数组里——缺少它不会让插件整行静默不加载。
- 兜底四条：`skills` 服务缺失、技能注册失败、`skill` 工具本身不可见、技能注册成功但加载失败——任何一条都会把名单恢复成「全部工具」。宁可多花钱，也不让插件变砖。

> `godot-4-development` 已合入本仓库（`plugin/skills/godot-4-development/`），**不需要**再单独安装 `dsh-godot-skill`——两者同名注册，同时装只会在 catalog 里产生一条被遮蔽的重复项。

### 两条必须遵守的规则

**只用 `godot_*` 工具启动 Godot。** Godot 启动时写 `user://` 日志；文件沙箱会拦截 shell 派生进程的写入，引擎以 signal 11 崩溃。插件改为经不受沙箱约束的 subprocess 服务启动。

**不要自行终止 Godot 进程。** 从编辑器启动的实例与编辑器共用进程。`godot_run_project` 对运行中的同项目实例是接管而非重复启动，`godot_stop_project` 拒绝终止非本插件启动的实例。

**一轮开发完成后关闭后台引擎。** 不再需要运行时验证时调用 `godot_stop_project`，别把插件启动的 Godot 留在后台；接管的外部实例由用户在编辑器按 F8 或游戏内退出。

## 实测与版本演进

最新 **`0.3.6`**：DSH 兼容范围放宽到 `>=0.4.0-rc.1 <0.6.0`（0.4.x / 0.5.x）；`0.3.5` 完成 DSH 0.4 迁移、图标与显示元数据修复。

<details>
<summary>展开全部实测、性能数据与 0.1–0.3.6 版本演进</summary>

独立测试工程（**Godot 4.8.stable**（Steam 版 `godot.windows.opt.tools.64.exe`）、Forward+、RTX 3060），全程只用 `godot_*` 工具驱动，不打开编辑器、不手改工程文件。验证方式是「改一次值 → 截一张图 → 看图确认」——回执说 success 不算数，画面变了才算。

> 4.8 是 0.2.0 起的测试基线（0.1.x 阶段的数字最初取自 4.7.2）。本轮在 4.8 上复跑并通过：实机信号参数（`RESULT=PASS`）、无头批处理（`HEADLESS_OK total=4950 engine=4.8-stable (steam)`）、`-d` 被引擎吞掉的命令行事实、以及调试器里写 `quit` 导致的 signal 11 崩溃——最后两项与 4.7.2 表现一致，测试也据此处跟着改。

### 性能

| 指标 | 修复前 | 修复后 | 提升 |
|---|---|---|---|
| 普通命令（get_property / 场景树 / eval） | 790–824 ms | **26–29 ms** | ~28× |
| 截图 | 942 ms | **73–94 ms** | ~11× |
| 8 条命令批量 | — | 224 ms | — |
| 100 条连续命令 | — | 2668 ms（**27 ms/条**） | — |

关键定位：裸 TCP 客户端在同一连接上连发 6 条，每条约 **1 ms**——那 800 ms 里引擎只占 1 ms，其余全是插件层每条命令启动一个 `node` 进程的固定开销。改成进程内长连接后回到毫秒级。

命令走插件进程内的一条长连接（按 `id` 匹配响应，同一端口串行——服务端用 `_busy` 拒绝并发）。连接建不起来时自动退回 spawn 一次性进程，行为与旧版一致；但请求**已经发出**之后的超时不会重发，避免一条有副作用的命令被执行两次。并发 8 条与串行 8 条耗时相同，服务端仍是逐条处理，单条已是 26 ms 量级，这个限制暂时不构成瓶颈。

100 条连续命令跑完，对象 1528 / 节点 10 / 孤儿 0 全部零漂移，内存增长 5 字节——没有泄漏迹象。

### 覆盖范围

命令总量 125 条可调用游戏命令（61 条带 action 分支 + 64 条直连；服务端索引共 126 条，另含内部 `get_instance_info`；此外 `godot_command` 还提供 Node 侧 `command:"test"` 测试计划模式），按域验证：

**2D**：场景树 / UI / 性能查询、键盘与鼠标注入、触屏、属性读写、方法调用、`eval`、场景实例化与切换、物理帧步进、信号、组与类搜索。

**3D**：渲染与截图、材质热替换、运行时建物体、相机控制、RigidBody3D 落体（理论 0.2 停在 0.190）、射线、粒子、环境雾与辉光。

**I/O 与系统**：音频播放与总线（Master=0.5 折算 `-6.02 dB`，换算正确）、导航网格创建与路径求解（`total_length 11.3137` = √128，精确）、`http_request`、`websocket`、无头批处理（`HEADLESS_OK total=4950 engine=4.8-stable (steam)`）、异步信号（`await_signal` → 触发 → `await_signal_poll` 拿到 `args: [1]`）、手柄轴。

另有一个跨进程细节：无头实例运行时会打印 `McpInteractionServer: Stopped` 并让出端口，跑完交互实例仍然 `responsive: true`——两个实例互不干扰。

### 本轮修复（均已复测）

| 问题 | 修复 |
|---|---|
| 命令延迟 800 ms 级 | 进程内长连接，26–29 ms |
| `get_property` 读不存在的属性返回 `success/null` | 报错并附带 `available_properties` 候选 |
| 截图只能拿 base64 | `save_path` 直接落盘并返回 `path` |
| `environment` 只声明 `get`，实际支持 `set` | 分支显式化，`actions` 补全为 `["get","set"]` |
| 不传 action 时行为不明 | 明确报错 `action is required: get or set` |
| 未知参数键被静默丢弃 | 回执带 `warnings`，合法键照常生效 |
| `navigation_3d bake` 烘出空网格仍报成功 | 回执带 `polygon_count` / `vertex_count`，为 0 即 `success:false` |
| `http_request` 完全没响应仍报成功 | `status_code 0` → `success:false`，并给出 `request_result` 原因 |
| `websocket connect` 握手失败仍报成功 | 等到 `OPEN` 才算成功，回执带 `connected` / `state` |
| 业务超时被误报成 `bridge timeout / unresponsive` | 只有桥自身无回应才走通用诊断；HTTP 无响应等业务超时原样透传 |
| `eval` 编译失败只回一个 error 43 | 插件侧抓取引擎 stderr 的 `Parse Error:`，换算成你片段的行号；只取行号，每次编译都变的 `gdscript://` 临时路径不外泄 |
| `key_press` 的 `key` 一帧就松开，回执不说 | 回执注明 one-frame tap，并指向 `action` + `pressed` 的按住写法 |
| `godot_command_spec` 一次只能查一条命令 | 新增 `commands` 数组，一次最多 12 条 |
| spec 只有键名，语义约定看不到 | 命令函数上方的 `## @note` 随索引发布：`godot_command_spec` 返回 `notes`，`parameters.md` 多一节「语义约定」 |

前六条是"参数与文档不一致"，后三条是同一个病根的 I/O 版本：**失败被折叠进成功**。最后一条相反——**成功回包被折叠成失败**：服务端已经明确回了 `status_code 0` 和原因，客户端却按错误文本里的 "timeout" 把它当成桥卡死，把 `request_result` / `hint` 全丢了。

### 第二轮：写文件的坑、假通过的结果、以及"结果必须是 lossless JSON"

这一轮的四个问题是在真实项目上踩出来的，其中前两个是**同一条因果链**：

| 问题 | 修复 |
|---|---|
| `create_project` 写出的 `project.godot` 里 `config/features=` 是空的，Godot 直接放弃整个文件 | `features` 接受数组 / 逗号串 / 原始 `PackedStringArray(...)`，永远归一成非空值；版本号不再硬编码 `"4.7"`，取自真实引擎（`godot --version`，探测失败就整行省略，交给 Godot 自己补）；落盘前跑静态检查，写不出能被解析的文件就**拒绝写** |
| 空 `config/features=` 的连锁反应：`godot_validate_script` 把每条 autoload 引用都报成 `Identifier "Game" not declared`，真正的问题（Variant 推断）反而被掩掉 | `Godot` 解析到空值会丢掉**整个** project.godot——autoload 压根不存在，所以那些"未声明"全是级联。校验层现在识别 `Error parsing '...project.godot' at line N`，返回 `project_file_error` + `cascading: true` + 一句"先修工程文件，上面这些不是 N 个脚本 bug" |
| 校验只认 `SCRIPT ERROR:` 前缀，目标文件打不开 / 加载失败时返回 `valid: true` | 解析层独立成 `lib/validate-report.mjs`：识别 `Attempt to open script` / `Failed loading resource` 等无前缀失败，判 `valid: false` 并给 `load_error`；能编译但引擎另有错误时给 `engine_errors`，不再假装全绿 |
| 回执字段命名不统一：`exit_code` 与 `exitCode` 混着来，按另一个读拿到 `undefined` | 结果出口统一 snake_case；内部 `exitCode` / `debuggerTrace` 由 `FIELD_ALIASES` 兜住，不会再漏到回执里 |
| `run_code` 报 `code run failed (invalid-output): program completion must be lossless JSON` | 结果出口加一道 lossless 规范化：`undefined` / `NaN` / `Infinity` / `-0` / `Map` / `Set` / `Date` / 类实例 / 循环引用全部转成合法 JSON；**真的改过**就回一个 `json_formatted`，说明改了什么、下次该怎么写（干净的结果不加字段，不制造每轮噪音） |

验证方式：本机 Godot **4.8.stable** 实跑。空 `config/features=` 的工程、新生成的工程、Variant 推断、语法错误、目标文件不存在五种输入各跑一遍，解析结果与引擎原始输出逐条对上；测试套件从 90 条增到 117 条（新增 `project-create` / `json-lossless` / `validate-report` 三组，fixture 全部取自真实引擎输出）。0.2.0 迁移又加 2 条激活层用例；0.2.1 新增 `batch` 组与 create_project 子目录/安全校验用例；0.2.2 新增 `project-path` / `screenshot-output` / `eval-runtime` 三组，现共 **163 条**。

### 第三轮：真实项目反馈的八个坑（0.2.1）

| 问题 | 修复 |
|---|---|
| 每条命令一个工具调用太重 | `godot_command` 支持 `commands=[{command, params}, ...]`，服务端新增 `batch`：一次调用、一次往返顺序执行，`results` 逐条对应；单条出错不影响后续条目（协议升到 6） |
| 返回里有 `undefined` 就报 `invalid-output` | 技能与常驻提示把 lossless JSON 规则前置，并直接给出两种写法：可选字段用 `?? null`（`{ value: maybe ?? null }`）或 `JSON.parse(JSON.stringify(x))`；工具出口仍会自动规范化并回报 `json_formatted` |
| eval 字典键忘了引号只报 `Identifier need not declared` | 技能、`@note` 与编译失败清单都写明 `{"need": ...}`；插件识别报错里的标识符并回报 `eval_fix`：`Dictionary keys must be quoted...` |
| eval 被包进 `func _run():` 的暗坑 | 编译失败清单列出 `:=` 对 Variant 报错（改 `var x: Variant = ...` 或普通 `=`）、`if/for/while` 块作用域、`$Path`/`self` 是脱离场景的游离 Node（用 `get_tree().root.get_node("/root/...")`）；识别到 Variant 推断失败同样给 `eval_fix` |
| 不能用 shell 启动 Godot（signal 11） | 技能把启动通道放在第一节并强调「永远只用 `godot_*` 工具」；`sandbox-crash` 诊断直接说明是启动通道问题，不是项目 bug |
| `create_project` 把项目直接建在 workspace 根目录 | 省略 `project_path` 时默认在 workspace 下按项目名建子目录（`Neon Shaker` → `neon_shaker/`），返回最终 `project_path`；新增 `directory` 可显式指定相对子目录（拒绝 `..`、盘符与绝对路径）；显式 `project_path` 保持旧行为，直接写在该目录 |
| 输入注入盲区：ESC 到不了部分 UI、3D 控件坐标不稳 | `key_press` 新增 `route: "viewport"`（改走 `Viewport.push_input`），未知键回执列出 `available_keys`；`click` 新增 `node_path`（Control 自动点屏幕中心，Node3D 用当前相机 `unproject_position`）与 `world_position: {x,y,z}`，回执带 `resolved_from` |
| 报错像猜谜，指向 4.8 里不存在的字段名 | 未知参数键回执带 `accepted_keys`；`spawn_node` 校验属性并返回 `available_properties`；`set_shader_param` 未知 uniform 返回 `available_parameters`；无头 `modify_node` / `create_resource` / `manage_resource` 遇到未知属性直接失败并打印 `Available properties: ...` |

验证：**138 条测试通过**（新增 `batch` 组与 create_project 子目录用例）；实机 Godot 4.8.stable（Steam 构建）headless 项目验证了 `batch` 顺序执行与嵌套拒绝、`click` 的 Control / Node3D / `world_position` 坐标反算、`key_press` 两条路由、未知键回执 `accepted_keys`、`spawn_node` 属性列表、eval 编译失败提示，以及 `modify_node` 未知属性打印真实属性表。

### 第四轮：相对路径、截图直视、eval 运行时错误与收尾（0.2.2）

| 问题 | 修复 |
|---|---|
| `project_path: "."` 找不到脚本，必须给绝对工作区路径 | 新增 `lib/project-path.mjs`：相对路径统一按 workspace 根解析成绝对路径（`.` 即 workspace 根），`godot_run_project` / `godot_run_headless` / `godot_headless_op` / `godot_validate_script` / `godot_project_op` / `godot_command` / `godot_screenshot` 全部接入；Windows 与 POSIX 风格各自保留 |
| 截图目录不存在只报 error 7；看不到图只能靠 CUA | `screenshot` 自动创建缺失父目录（绝对路径 / `user://`，返回 `directory_created` / `resolved_path`），错误翻成 `ERR_FILE_*` + `error_name` + `hint`；`godot_screenshot` 把 PNG 存进 DSH 附件服务并把 image block 直接回传，模型可看图（无附件服务时退回纯 JSON；给模型的文本副本省掉重复 base64） |
| 新资源未导入导致 `load_sprite` 失败，提示不明确 | `godot_headless_op` 新增 `import_resources`（跑 `godot --headless --path <project> --import`）；`load_sprite` 发现文件存在但缺 `.import` 时提示先导入 |
| `godot_run_project` 首次 fps 显示 1 | `get_performance` 在启动窗口内把 `fps_provisional` 标真并改用 `1/frame_time`（`fps_source` 注明来源、`fps_monitor` 保留原值）；帧时间尚未就绪时 `fps` 为 null，不把 1 当真实帧率；预热判定用 process frames（headless 下 `frames_drawn` 可能恒为 0） |
| eval 运行时错误只在 debug output；结果 null 像谜 | 新增调试输出 mark（只读本次命令新增的 stderr，不推进 `godot_get_debug_output` 游标），eval 回执直接带 `runtime_error` / `runtime_errors` + `hint`；结果 null 时 `note` 改成实际捕获的错误；`previously freed` 附 `call_deferred("queue_free")` 建议 |
| 调试态对正在执行 `_input` 的节点 `queue_free()` 触发 freed 访问 | 技能、eval `@note`、工具描述写明生命周期规则：正在执行回调的节点延迟释放；同类运行时错误也会得到修正建议 |
| 一轮开发完成后后台引擎还开着 | 技能、常驻提示与 `godot_run_project` 回执（`cleanup_hint`）都要求收尾调用 `godot_stop_project`；外部接入实例用 F8 或游戏内退出 |

验证：**163 条测试通过**（新增 `project-path` / `screenshot-output` / `eval-runtime` 三组）；本机 Godot 4.8.stable（Steam 构建）实跑验证了窗口态截图自动建深层目录与 `user://` 解析、相对路径与 `res://` 的可读错误、`--import` 真正生成 `.import`、fps 首读不再为 1，以及 `SCRIPT ERROR` 运行时输出格式。

### 第五轮：真实项目反馈的九项增强（0.3.0）

| 问题 | 修复 |
|---|---|
| `godot_stop_project` 直接终止进程，绕过游戏自己的关闭清理；资源泄漏时退出码仍为 0，容易误判 | 新增 `quit` 命令：先向整棵树发 `NOTIFICATION_WM_CLOSE_REQUEST` 并发出 `Window.close_requested`，游戏按自己的关闭流程释放音频/资源后自行退出；`godot_stop_project` 默认 graceful（等待 `grace_ms`=3000，超时才 terminate），并返回 `exit_report`：`exit_method` / `exit_code` / `runtime_seconds` / `avg_fps` / 脚本与引擎错误 / 警告 / `orphan_nodes` / `leaked_objects` / `leaked_resources`（verbose 下带资源名）/ 退出阶段日志摘录 / `clean_shutdown` / `hint` |
| 连续截图拖低 FPS；只能回 base64 | `screenshot` 新增 `format`（png/jpg）、`quality` 1-100、`region` 裁剪、`width`/`height`/`scale` 缩放、`return_image:false`（只落盘，不返回/不回传图片）、`async`（默认 true，编码与写盘在 worker 线程，主线程继续渲染）；捕获点改为 `RenderingServer.frame_post_draw`，不再多等一帧 |
| 缺少精确时间控制，爆炸只持续 0.8s 很容易错过 | 新增 `pause_game`、`step_frames`（解冻恰好一帧后重新暂停，逐帧确定）、`capture_sequence`（指定帧偏移/步长连续落盘）、`record_video`（逐帧图片序列 + manifest；另有启动参数 `movie_path` 走 Godot `--write-movie` 录 AVI）、`capture_on_event` + `capture_on_event_poll`（条件表达式或节点信号触发，按 `post_frames` 抓帧，支持冷却/超时/取消） |
| 场景树 206 个节点就 1.08 万字符 | `get_scene_tree` 支持 `root_path`、`max_depth`、`type_filter`（子类匹配）、`name_filter`（`*`/`?` 通配）、`summary`（只回结构与类型统计）、`changes_only`（与上次同 `root_path` 结果增量 diff：added/removed/type_changed） |
| 缺少自动化测试序列与断言 | 新增 `run_sequence` 命令与 `godot_run_sequence` 工具：`key` / `key_hold` / `key_release` / `action` / `wait_frames` / `wait_physics_frames` / `wait_ms` / `wait_seconds` / `wait_until` / `eval`+`store` / `click` / `assert` / `capture` / `capture_frames` / `check_errors` 一次提交；返回 assertions、captures、vars、errors、perf_start/end 与 elapsed；插件侧抓取本次命令新增的 SCRIPT ERROR/ERROR 供 `check_errors` 断言 |
| 启动参数不能带 `--verbose` / 游戏自定义参数 / 分辨率 / 固定帧率 / 独立存档 | `godot_run_project` 新增 `verbose`、`user_args`（经 `--` 传入，`OS.get_cmdline_user_args()` 可读）、`resolution`、`position`、`fixed_fps`、`max_fps`、`movie_path`、`user_data_dir`（覆盖 APPDATA/XDG_DATA_HOME/HOME 隔离 `user://`，不碰玩家真实存档）；全部在启动前校验并在回执 `launch_options` 里确认 |
| 性能只能看瞬时快照 | 新增 `profile` 命令与 `godot_profile` 工具：`start` / `stop` / `status` / `reset`，引擎内逐帧采样，返回平均/最低/最高 FPS、1% Low、0.1% Low、帧时间 avg/median/p95/p99/max、CPU/物理耗时、内存/对象/节点/孤立节点趋势、Draw Calls/三角面、显存，附最慢帧列表；可导出 `.json` 或 `.csv` 全量逐帧序列 |
| 自定义绘制的 HUD 没有可点击节点 | 新增 `ui_regions` 命令与游戏侧 API `McpInteractionServer.register_ui_region / unregister_ui_region / clear_ui_regions / get_ui_region(s)`：注册 `id`、`label`、`rect`（或 Control `node_path` 自动取屏幕矩形）、`state`、`enabled`、`visible`、`method`/`signal_name`；`click` 模式在中心注入真实鼠标按下/抬起（自定义 `_input`/`_gui_input` 能收到），`invoke` 模式调用方法或发信号，并触发服务器 `ui_region_activated` 信号 |
| 新能力查不到参数契约 | 所有新命令进入 `godot_command_spec` 与 `references/parameters.md` 索引；协议升到 8，旧实例被明确拒绝；`COMMANDS` 枚举同步到 119 条 |

验证：`npm test` **203 条全部通过**（新增 `launch-options` / `exit-report` / `sequence-tool` 三组）；`npm run check` 通过；本机 **Godot 4.8.stable** 实跑验证了：优雅退出（游戏 `NOTIFICATION_WM_CLOSE_REQUEST` 清理日志进入 `exit_report`）、verbose 下泄漏对象/资源名与退出阶段日志、`grace_ms` 超时强制终止、带 `leak` 用户参数与 `resolution` / `verbose` 启动、`user_data_dir` 隔离（`get_instance_info.user_dir` 落在隔离根内）、`step_frames` 5 帧恰好推进 5 帧、暂停态 `capture_sequence`、`record_video` + manifest、`profile` JSON/CSV、`ui_regions` 真实鼠标点击落到自定义 `_input`、`run_sequence` 断言/捕获/运行时 `SCRIPT ERROR` 检查、`capture_on_event` 条件/带参信号/超时/取消，以及 `--write-movie` 录出 AVI（注意 `--write-movie` 需要窗口渲染，`--headless` 下 Godot 的 dummy 渲染器会崩溃）。

### 第六轮：合并 codex 下游分支的重要能力（0.4.0）

从独立姊妹仓库 [`KKqqCat/codex-godot-bridge`](https://github.com/KKqqCat/codex-godot-bridge) 中筛选出对 AI 驱动游戏测试价值最高、且能落在本插件架构里的改进（Codex/stdio 传输层始终不并入；其非侵入启动与桌面隔离后来在 0.2.3 也已吸收，完整致谢见[文末](#致谢)）：

| 能力 | 实现 |
|---|---|
| 冻结仍会动的常驻节点 | `pause_game` 新增 `action:"inspect"`（列出 `ALWAYS/WHEN_PAUSED` 节点、回调与系统统计，可带 `watch` 观察前后值）、`action:"freeze"`（在 `root_path`/`node_paths` 范围内临时把可处理节点改为 `PAUSABLE`，可选 `particles` 压住 GPU 粒子 `speed_scale`、`tweens` 暂停场景 Tween；桥服务与根 Window 永不被改）、`action:"thaw"`（恢复冻结前的暂停状态）与 `action:"resume"`；`step_frames` 在冻结态下临时还原处理模式、推进精确帧后重新冻结，并报告 `interrupted`/`pause_after` |
| 信号当帧暂停与条件等待 | `await_signal` 新增 `pause_on_emit:true` 与 `freeze:{...}`：信号发出当帧暂停（并可选深度冻结），`await_signal_poll` 回传冻结结果；新命令 `wait_for` 支持节点存在性、属性比较（`eq/ne/gt/gte/lt/lte/between/contains/changed/approx`、嵌套 `path`、`stable_frames`、`timeout_ms`、`pause_on_match`/`freeze`）以及等待 `await_signal` token |
| 属性快照与恢复 | 新命令 `state`：`save` 保存最多 24 个显式场景属性（标量/向量/颜色/变换），`diff`/`restore` 对比与写回（仅同一场景实例、先全量校验再写入、写后复读检测 setter 副作用），`list`/`drop` 管理（最多保留 8 份） |
| 标准 Control 语义操作 | 新命令 `ui`：`list`/`click`/`set_text`/`set_value`/`toggle`/`select`；按文字/名称/类型/路径定位，点击前用真实 hover 校验目标，或传 `uv:{x,y}` 点击自绘 HUD；返回控件中心、可见/禁用/可交互状态与遮挡来源 |
| 第一人称组合输入 | `key_press` 新增和弦模式：`keys`/`actions` 多键组合、`look:{x,y}` 整段视角位移、`look_space`、`hold_frames`、`frame_type` 与 `step:true`（暂停态步进注入）；自动释放并拒绝重复/已按住的输入 |
| 事件前后短片 | 新命令 `clip`（`arm`/`trigger`/`status`/`save`/`cancel`）：滚动缓存 `pre_frames` 帧，信号或手动触发后保留 `post_frames` 帧，`prime:true` 先填满前帧；`save` 在引擎内编码 JPEG 并封装为静音 MJPEG AVI（不覆盖已有文件，支持 `fps`/`quality`、`max_width`/`max_height`/`region`） |
| 截图对比与像素探针 | `screenshot` 新增 `probes:[{x,y}]`（裁剪/缩放前读取源像素 RGBA8）、`compare_to` 与 `pixel_tolerance`（输出变化像素数/比例、平均与最大通道差；`region` 裁剪时自动裁剪同源参考图）；`capture_sequence` 新增 `layout:"sheet"` + `columns` 生成联系表及 `compare` 首尾帧对比 |
| 场景树紧凑视图与快照 | `get_scene_tree` 新增紧凑模式（`format:"compact"/"objects"/"summary"`、`properties` 最多 12 列、`group`/`path`/`name`/`type` 过滤、`limit`/`offset` 分页、`truncated`/`next_offset`），并支持 `snapshot` 命名快照与 `compare_to` 行级差异（新增/删除/列变化，`diff_limit`） |
| 性能时间线 | `profile` 新增 `mark` 事件与 `events:true`（记录命令、监听到的信号与 clip 触发）；`threshold_ms`/`slow_frames`；`top` 别名；`snapshot`/`compare_to` 基线差值；JSON/CSV 导出包含事件 |
| 序列内复用任意命令 | `run_sequence` 新增 `{command, params}` 通用步骤，可直接串联 `ui`/`state`/`wait_for`/`pause_game`/`step_frames`/`clip`/`profile` 等命令（禁止嵌套 `batch`/`run_sequence`） |
| eval 稳定性与缩进 | eval 改为 96 槽编译池复用（每次执行仍新建独立 Node，避免重复编译累积脚本引用）；纯空格缩进自动归一化为 tab，真正混用 tab+空格才拒绝 |
| 启动选项与日志诊断 | `godot_run_project` 新增 `mute`/`audio_driver`、`rendering_method`/`rendering_driver`、`window_mode`、`disable_vsync`；`godot_get_debug_output(format:"summary")` 把原始日志归类为带计数、文件行号与调用栈的 issues（支持 `severity`/`limit`/`stack_depth`/`offset` 与 `scope:"incremental"|"all"`） |

验证：`npm test` **217 条全部通过**（新增 `diagnostics` / `merge-v040` 两组，并扩充 `launch-options`）；`npm run check` 通过；本机 **Godot 4.8.stable** 实跑验证了：深度冻结阻止 `ALWAYS` 节点并在 `step_frames` 下精确推进、`wait_for` 条件/嵌套路径/超时/冻结、`await_signal` 信号当帧冻结、`ui` 文字点击/输入/滑块/开关/下拉/`uv` 点击、`key_press` 和弦与视角位移、`state` 保存-对比-恢复、`get_scene_tree` 紧凑视图/分页/过滤/快照差异、`screenshot` 探针/对比/裁剪、`capture_sequence` 拼图与对比、`clip` 信号触发并保存可解析的 MJPEG AVI、`profile` 事件/标记/基线差值/JSON/CSV、`run_sequence` 通用命令步骤、`eval` 空格缩进与混用拒绝。

### 第七轮：全量合并有价值能力并回到小版本号（0.2.3）

在第六轮引擎侧能力之上，把 codex 分支 Node 层与非侵入启动层的价值项**全部并入 DSH 插件**，不引入 Codex/stdio MCP 传输：

| 能力 | 实现 |
|---|---|
| 非侵入启动 | 新增随包 `plugin/launch.gd`（`--script` 从工程外启动并挂载桥服务、切换场景、打印 `GODOTTCP_READY`），**不再写用户工程 `project.godot` 或 `autoload/mcp_interaction_server.gd`**；新拉起实例返回 `launch_mode:"launcher"`，接管的已有实例返回 `launch_mode:"adopted"` |
| 存档隔离 `user_data` | `session`（默认，每个工程独立的会话临时存档根，重启保留，插件卸载清理）/ `fresh`（每次启动全新空存档，停止后删除目录）/ `shared`（正常 OS 存档），或显式 `user_data_dir`；通过隔离 `APPDATA`/`LOCALAPPDATA`（Linux/macOS 为 `XDG_*`/`HOME`）生效 |
| Windows 私有桌面与光标隔离 | `background` 在 Windows 默认 `true`：通过 PowerShell + C# 私有非输入桌面（`CreateDesktop`/`SetThreadDesktop`）+ 受限窗口站光标守卫启动游戏（`plugin/windows/desktop.ps1` / `desktop.cs`），回执带 `window_isolation:"private_desktop"` 与 `cursor_isolation:"restricted_window_station"`，默认静音与 `max_fps:60`；`background:false` 恢复普通可见窗口 |
| 测试计划 `command:"test"` | `godot_command` 支持 `command:"test"`：计划文件 `plan_path` 或内联 `steps`、`parameters` / `blocks` / `use` / `repeat` 模板、`dry_run` 静态预检、强类型 `assert`（含 `delta`/`increased`/`decreased`/`approx`/`between`）与像素级 `visual` 阈值断言、`validate_script`、`restart` 场景重启回归、`failure_context`（失败时树 diff + watch 属性 + 性能 + 截图）、`save_plan`、`report.json` 与 `artifacts_dir` 产物目录；可直接运行上游示例 `impact` / `observe` / `regression` 三份计划 |
| 输出整形、截断与游标分页 | `godot_command` 新增 `detail`（`compact`/`summary`/`verbose`）、`results`（批量 `all`/`failures`/`changes`/`essential`）、`keep_indices`、`max_chars`（默认 65536，超限返回 `truncated:true` + alerts 与预览）与 `page`（首次 `{path,limit,offset}`，后续 `{cursor,offset,limit}`，5 分钟缓存，**不重放命令**） |
| 64 位整数精确性 | 游戏端与插件端双向处理超 2^53 整数：输出为十进制字符串（对象实例 ID 带 `instance_id`），输入 `set_property` 等接受 `{"$int64":"…"}` 十进制标记；计划文件用 `parseExact` 读取避免精度丢失 |
| 截图与采样增强 | `godot_screenshot` 支持 `max_width`/`max_height` 等比边界缩放，以及 `count` + `interval_frames`/`interval_ms`/`step_frames`/`delay_frames` 多帧连续截图（自动路由 `capture_sequence`，支持 `layout:"sheet"` 联系表与 `compare`）；`godot_profile` 新增 `action:"sample"`（`duration_ms`/`frames` 一次性采样 + `warmup_frames`）；命令 `pause`/`step` 作为 `pause_game`/`step_frames` 别名 |
| 录像对象与 AVI 校验 | `godot_run_project` 支持 `movie:{path, fps, max_frames}`（自动生成 `--write-movie` + `--fixed-fps` + `--quit-after`，像素预算保护，绝不覆盖已有文件）；停止时解析 RIFF/AVI `avih`/`idx1` 返回 `movie:{finalized, frames, width, height, actual_fps, bytes}` |
| 停止模式扩展 | `godot_stop_project` 兼容 `mode`（`request`/`quit`/`force`）、`timeout_ms` 与 `force_on_timeout:false`（超时不强杀，返回 `pending`/`timed_out:true`），并返回 `diagnostics.counts` 与 `healthy` |
| 原始日志分页 | `godot_get_debug_output` 新增 `format:"both"`、`raw_offset`（配合 `scope:"all"` 按字符偏移分页读原始 stdout/stderr）与 `max_chars` 截断保护 |
| 外部参数兼容 | 兼容 codex 侧 `game_args` 别名（与 `user_args` 二选一）、`resolution:{width,height}` / `position:{x,y}`、`headless:true` 启动 |

依赖与兼容：新增 `ajv`（仅测试计划 schema 校验，采用容错加载，缺失时不影响其余工具）。协议升到 **9**，服务端命令索引 125 条（含内部 `get_instance_info`；其中 61 条带 action 分支），另有 124 条可调用游戏命令与 Node 侧 `command:"test"` 计划模式。重复实现按实机基准保留更优者：在 1920×1080 PNG 连续 12 张截图测试中，worker 线程异步编码（默认 `async:true`）平均 **113.8 FPS**、p95 帧耗时 **17.0ms**，而主线程同步编码仅 **43.5 FPS**、p95 **74.0ms**（帧率 2.6 倍、p95 低 4.3 倍），故默认保留 worker 异步编码；2000 节点场景下嵌套全树约 69 KB（26ms），紧凑分页 500 行约 21 KB（14.5ms）、`changes_only` 增量约 381 B（16ms）、`summary` 约 272 B（11ms），因此 `get_scene_tree` 同时保留四种模式供按需取用。

验证：`npm test` **224 条全部通过**（新增 `output-shape` 等回归组）；`npm run check` 通过；本机 **Godot 4.8.stable** 实跑验证：外部启动器零工程文件改动、私有桌面/光标隔离启动与优雅退出、会话/全新存档隔离与自动清理、`pending` 不超时强杀、codex 原版 `impact` / `observe` / `regression` 三份测试计划（含重启、视觉断言、产物与 AVI 短片）全部通过、`$int64` 读写与精度保护、输出分页/截断/批量过滤、多帧联系表截图、`profile sample` 与录像 AVI 自动校验（`finalized:true`、帧数与 `actual_fps` 准确）。

### 第八轮：TCP 交互服务器模块化拆分（0.3.0 基线，原误标 3.0.0）

将原先 11,291 行的单文件 `plugin/mcp_interaction_server.gd` 拆分为 **1 个薄入口 + 21 个领域基类模块**（`plugin/server/`，单模块 150–1115 行，平均约 520 行）。正式基线版本定为 **0.3.0**（0.x 系列；曾一度误标为 `3.0.0`，后统一纠正）。

```text
mcp_interaction_server.gd (137 行：extends、_ready / _process / _physics_process / _exit_tree)
  └─ server/20_dispatch_sequence.gd   batch / _handle_command / _dispatch_command / run_sequence
      └─ server/19_render_env.gd      环境/相机/灯光/画布/调试绘制/shader
          └─ server/18_scene_nodes.gd 属性读写/调用方法/节点创建删除/场景切换/分组
              └─ … 共 21 级领域模块，逐级 extends 上一级 …
                  └─ server/01_value_json.gd  JSON/Variant 与类型兼容辅助
                      └─ server/base.gd      extends Node：全部信号/常量/成员变量（含生成的 ACTION_SETS、PARAM_SETS）+ 回包与 int64 编解码
```

- **纯结构重构、零行为漂移**：全部 308 个函数（含文档注释与 `@note`）的字节级内容与原文件一致；通过依赖图 + Tarjan SCC 强连通合并 + 拓扑排序排定继承链，保证**所有跨模块函数调用只指向祖先模块或同模块函数**（静态校验 0 冲突）。所有成员变量与常量集中在 `base.gd`，因此任意模块访问共享状态都无需修改一行引用代码。
- **外部加载兼容**：每个模块使用相对 `extends "xx.gd"` / `"base.gd"`，在非侵入启动器（`--script launch.gd`）从工程外部加载插件目录时，相对路径按各 `.gd` 文件所在目录解析——**依旧不修改用户工程 `project.godot`、不写工程 `autoload`**。
- **协议保持 9**：命令、参数、返回值与 0.2.3 完全一致，因此 0.3.0 插件可直接接管 0.2.3（协议 9）运行中的实例；0.3.0 新拉起的实例行为与 0.2.3 字节级一致。
- **索引与测试适配**：新增 `scripts/lib/server-source.mjs`，沿入口 `extends` 链解析模块顺序并合并源码；`npm run docs:params` 从合并源码提取索引、把生成的 `ACTION_SETS`/`PARAM_SETS` 写回 `server/base.gd`；契约测试改为按函数名精确提取函数体（`extractFunction`），不再依赖函数在单文件里的物理相邻顺序。
- **清理死代码**：移除 `runtime.mjs` 中已无调用方、且会把单文件拷进用户工程 `autoload/` 的旧安装器 `ensureInteractionAutoload`（非侵入 `launch.gd` 已全面取代它）。

验证：`npm test` **224 条全部通过**、`npm run check` 通过；Godot 4.8 `--check-only` 对整条模块继承链编译 exit 0；实机验证：外部启动器拉起与优雅退出、原版 `impact` / `observe` / `regression` 三份测试计划全部通过，以及覆盖全部 20 个领域模块的 28 项代表命令回归（输入/场景树/属性/信号/状态/冻结步进/动画/物理/环境渲染/截图/序列/事件短片/profile/音频/系统/UI/语义区域/批量/测试序列/退出）全部通过。

### 第九轮：真实使用反馈修复（0.3.2）

`0.3.2` 是在 **`0.3.0` 基线**之上的补丁小版本，DSH 基线 `>=0.3.0-0 <0.4.0` 与游戏内协议 **`protocol: 9`** 均保持不变。

| 问题 | 修复 |
|---|---|
| `wait_frames` 只存在于 `run_sequence` 步骤，在 `godot_command` 批量里报 `Unknown command: wait_frames` | `wait` 命令新增 `wait_frames` 别名：批量/单条里可直接写 `command:"wait_frames"`，`wait` 命令也接受 `wait_frames` 参数；命令索引升到 126 条 |
| 断言报错偏弱：表达式调用不存在的函数只回 `On call to 'x':` | `Expression` 求值失败时对照 base 的真实方法/属性表：分别返回 `method not found` / `call_failed` / `property not found`，附 `error_kind`、`method`/`property`、`available_methods`/`available_properties` 与 base 节点名 |
| `batch` 单条命令失败时整体仍是 `success:true`，容易漏看每行 `error` | 服务端与工具层都按「任一行有 `error` 或 `success:false`」判定整体失败：顶层 `success:false`，并给 `failed_count` / `failed_indices`；后续条目仍继续执行 |
| `eval` 挂在游离节点上，`$Path` / `self` 不能用 | eval 自动把 `$Path`、`self` 与裸 `get_node("...")` 改写到 `current_scene`（无当前场景回退 `/root`）；`get_tree().root.get_node("/root/...")` 绝对写法继续可用 |
| `run_sequence` 里 eval `store` 的变量不能在 `assert` 表达式里直接引用 | `assert` / `wait_until` 的 `Expression` 注入前面 `store` 的变量（按名字直接写，如 `{"assert":"hp > 0"}`）；`store` 校验为合法 GDScript 标识符 |
| eval 单行 `if cond: return "none"; return x` 整体被当成 if 体，条件不成立时静默返回 null | eval 在编译前检测单行 `if/elif/else/for/while` 中 `;` 后仍有语句，直接返回 `error_kind:"single_line_compound"` + 行号 + 拆行/三元表达式修正建议 |
| `ui set_text` / `ui select` 的入参键是 `value` 而不是 `text` | `ui` 的 `@note`、技能文档与命令说明写明 `value` 才是输入载荷、`text` 只用于筛选控件；漏传 `value` 但传了 `text` 时错误明确写 `` `value`, not `text` `` 并带 `required_key:"value"` |
| `set_particles` 只支持 `GPUParticles`，对 `CPUParticles2D` 报 `is CPUParticles2D` | 同时支持 `GPUParticles2D/3D` 与 `CPUParticles2D/3D`：CPU 粒子把相同设置写到节点自身属性（`direction`/`gravity` 按 2D/3D 取向量，`scale_min/max` 映射 `scale_amount_min/max`）；顶层键与 `process_material:{...}` 都可传；不支持的节点报错列出可用类 |
| 截图带 `save_path` 仍会回读整张图做内联，大文件想只看路径必须记得传 `return_image:false` | 工具描述、`@note` 与技能文档明确：`save_path` + 默认 `return_image:true` 仍会回读并附加内联图片，只要路径/大文件请传 `return_image:false`（只落盘、不回读/不附加） |
| 自动节点名（`@CanvasLayer@11`）让 `node_path` 又长又脆 | `spawn_node` 未传 `name` 时回执直接提示自动生成名并建议显式命名；技能与命令说明建议关键节点显式命名、标准 Control 优先用 `ui` 按文字点击 |

验证：`npm test` **237 条全部通过**（新增 `fixes-032.test.mjs` 8 条）；`npm run check` 通过；Godot 4.8.stable `--check-only` 编译整条模块链通过；实机脚本 `scripts/test/fixes_032.gd` 在不启 TCP 的情况下直接挂载服务端，验证 eval 场景改写/单行分号拒绝、`store` 变量断言与缺失方法诊断、`wait_frames` 与 batch 整体失败、`CPUParticles2D/3D`、`ui` 的 `value` 报错与命名提示全部 PASS；顺带修复 `scripts/test/eval_guard.gd` 在 0.3.0 模块化拆分后仍从入口脚本常量表找 `EVAL_DEBUGGER_REFUSAL` 的误报（现从 `server/base.gd` 读取，PASS），`signal_arity.gd` 通过。

### 第十轮：真实使用反馈修复（0.3.3）

`0.3.3` 仍是在 **`0.3.0` 基线**之上的补丁小版本，DSH 基线 `>=0.3.0-0 <0.4.0` 与游戏内协议 **`protocol: 9`** 均保持不变。

| 问题 | 修复 |
|---|---|
| `click` 在房间图块编辑器里点了不触发绘制，1 像素 `mouse_drag` 反而正常——纯 press/release 缺少按住状态下的鼠标移动事件 | `click` 改为发送完整的一次物理点击序列：press（带 `button_mask`）→ 按住状态下的零位移 mouse-motion（带 `button_mask`）→ release；每步 `flush_buffered_events()`，并在 release 后等一帧确保松开事件已送达再回包。`mouse_drag` 同样补上 flush 与结束帧等待，两者共用 `_mouse_button_mask_for()` 映射左/右/中键；`click` 的 `@note` 写明与 `mouse_drag` 的差异（需要真实位移或多步移动时用 `mouse_drag`） |
| 新建独立项目后直接 headless 跑，贴图/模型/音频加载报缺 `.ctex`，必须先手动 `godot_headless_op(import_resources)` | 新增 `plugin/lib/project-import.mjs`：检测项目内是否存在可导入资源且 `.godot/imported` 缺失或为空；`godot_run_headless`、`godot_headless_op` 非导入操作、`godot_validate_script`、`godot_project_op(export)` 以及 `godot_run_project` 启动前都会自动执行一次 `godot --headless --import`，回执带 `auto_imported:true` 与 `auto_import{reason,success,exit_code}`，失败时给 `auto_import_error` 且不吞掉原始运行结果；可用 `auto_import:false` 跳过；空项目/纯脚本项目不会多跑引擎 |
| `godot_screenshot` 默认把大段 base64 或内联图片塞进结果，长时间调试很快吃满输出预算 | 截图默认改为**落盘只回轻量路径**：未传 `save_path` 时自动写到 `<workspace>/.godot-bridge/shots/shot-<时间戳>.png`（无工作区退回 `user://shots/`），默认 `return_image:false`，回执只带 `{success,path,width,height,format,bytes,return_image:false,disk_only:true}`，不含 `data` 也不附加 image block；`godot_command` 单条与 batch 里的 `screenshot` 同样默认落盘。需要看图时显式传 `return_image:true`（可配 `max_width`/`max_height` 限制上下文），此时才回读文件并附加内联图片；渲染给模型的文本仍会省略 `data` |

验证：`npm test` **250 条全部通过**（新增 `fixes-033.test.mjs` 13 条）；`npm run check` 通过；Godot 4.8.stable 实机脚本 `scripts/test/fixes_033.gd` 验证 `click` 事件序列 `press:1 → paint_motion → release:1`（模拟只在按住移动里落笔的绘制器，绘制计数 1）、1px `mouse_drag` 发送 `press → 2×paint_motion → release`、右键点击不误用左键 mask，全部 PASS；真实新建项目实机验证：导入前 headless 运行失败，自动 `--import` 后 `.godot/imported` 出现且加载 `icon.png` 输出 `TEX_OK=true`、exit 0；`scripts/test/fixes_032.gd` 原有实机回归全部 PASS。

### 第十一轮：真实使用反馈修复（0.3.4）

`0.3.4` 仍是在 **`0.3.0` 基线**之上的补丁小版本，DSH 基线 `>=0.3.0-0 <0.4.0` 与游戏内协议 **`protocol: 9`** 均保持不变。

| 问题 | 修复 |
|---|---|
| eval 的 GDScript 包装限制多：不能对 Variant 用 `:=`、单行 `if` 后不能跟 `; return`、括号/冒号写错要等一轮才知道 | 新增宽松预处理（默认开启，`lenient:false` 关闭）：先编译原文，失败或检测到单行复合分号时自动重试——字符串/注释之外的 `:=` 改写为 `=`，单行 `if/elif/else/for/while` 中 `;` 后的语句按原缩进拆到下一行（并主动采用拆行版，避免原写法编译通过却静默返回 null）；成功回执带 `auto_fixed:true`、`auto_fixes` 与 `auto_fixed_code`。插件侧 `evalFixHints` 补充缺失冒号、括号/引号不闭合、`Expected end of statement`、混用缩进等由引擎原话触发的明确提示 |
| 每次 eval 都重新查节点/搭状态，变量不能在 eval 之间保留 | 服务端实例持有持久 `scratch` 字典并按引用挂到每次 eval 包装节点：`scratch["key"] = value` 写入后下次 eval 仍可读；支持 `scratch:{...}` 预置合并、`scratch_clear:true` 清空，回执在非空时列出 `scratch_keys`；新起游戏实例自动清空 |
| 工具说明过长（`godot_command` 一个工具 ~4.3 KB，列出几十种命令与大量 eval 细节），初用成本高 | 收敛密集工具描述：`godot_command` 约 1.1 KB、`godot_screenshot` 约 1.2 KB、`godot_run_sequence` 约 1.4 KB、`godot_profile` 约 0.9 KB，细节按需从 `godot_command_spec` 查；新增 `docs/cheatsheet.md` 一页速查（常用循环、eval/scratch、截图、超时、收尾），`godot_command_spec({cheatsheet:true})` 直接返回，README 与技能均提供入口 |
| `godot_command` 承载太多常用路径，模型需要反复看长说明 | 拆分短工具：`godot_eval`（独立 eval + `scratch`/`scratch_clear`/`lenient`）与 `godot_wait_frames`（render/physics 帧等待），与 `godot_screenshot` 一起覆盖 eval → 等帧 → 截图 → 抽查的循环；既有 `godot_command` 调用保持兼容 |
| 截图默认不重置 Camera2D 平滑：瞬移玩家后立刻截图会拍到滞后镜头 | 截图命令新增 `reset_smoothing`（默认 `true`）：抓帧前若当前 Camera2D 开启位置/旋转平滑，自动调用 `reset_smoothing()` 并回 `camera_smoothing_reset:true` + `smoothing_cameras`；传 `false` 不改动相机，回 `camera_smoothing_hint` 提示手动 `reset_smoothing()`。`capture_sequence` 与 `godot_screenshot` 多帧同样接入 |
| 默认超时偏短：大一点的 eval/批量/测试计划常要手动传 `timeout_ms` | 新增 `plugin/lib/timeouts.mjs`：eval 按代码行数、`await`、循环、`create_timer` 估算（15s 起，最高 180s）；batch 按条目数每条 +1.5s（最高 180s）且批内 eval/等待帧各自放宽；`wait`/`wait_frames` 按帧数放宽；测试计划按步骤数与显式等待估算（小计划仍 50s，最高 600s）。显式 `timeout_ms` 仍优先，普通单条命令保持 15s 基线 |

验证：`npm test` **262 条全部通过**（新增 `fixes-034.test.mjs` 12 条）；`npm run check` 通过；Godot 4.8.stable 实机脚本 `scripts/test/fixes_034.gd` 验证 `:=` on Variant 自动修正并返回 7、单行分号自动拆行返回预期值且 `lenient:false` 仍报 `single_line_compound`、无 `auto_fixed_code` 残留分号、原合法片段不误标自动修复、`scratch` 跨 eval 保留/合并/清空、Camera2D 平滑检测/默认重置/`false` 提示全部 PASS；`scripts/test/fixes_032.gd`（单行分号用例改传 `lenient:false` 验证严格模式）与 `scripts/test/fixes_033.gd` 原有实机回归全部 PASS。

### 第十二轮：DSH 0.4 迁移与插件显示元数据（0.3.5）

`0.3.5` 仍是在 **`0.3.0` 基线**之上的补丁小版本，但 DSH 基线升到 **`^0.4.0-rc.1`**（不再兼容 DSH 0.3），游戏内协议 **`protocol: 9`** 不变。

- **DSH 0.4 更新指南迁移**：入口 `inject` 移除已迁到 `std:timer` 的未使用 `timer` 服务，`Config.godotPath` 直接使用 schemastery 3.21 的 `.volatile()`；`@deepseek-ai/dsh-tools` peer 改为 `^0.4.0-rc.1`、`@deepseek-ai/schemastery` 改为 `^3.21.0`；`ctx.tools.include(registry)` 经 `ctx.effect` 持有 disposer；`user://` 日志体积告警按 0.4 的 `fs.resolve()` + `fs.stat(target)` 调用。
- **package.json 与显示元数据修复**：`exports` 补齐 `./icon`、`./locale/*.json`、`./package.json`，`files` 加入 `icon.svg` 与 `locale/*.json`，新增 `icon` 字段；插件页不再回退为空描述或默认图标。
- **图标与简介**：新增原创 36×36 透明矢量图标 `icon.svg`（拱桥 + 播放三角形，表达 DSH ↔ Godot 桥接），以及 `locale/en.json`、`locale/zh.json` 中的 `meta.title` / `meta.description`。

验证：`npm test` **267 条全部通过**（新增 `dsh040-upgrade.test.mjs` 5 条；`docs.test.mjs` 的 `gen-docs --check` 子进程在受限沙箱中无法 spawn，已直接运行 `node scripts/gen-docs.mjs --check` 验证一致）；`npm run check` 通过；用 DSH 0.4.0-rc.1 自带 `evaluatePluginCompatibility` 校验无未满足要求，`readPluginMeta` 正确读出中英文标题/简介与图标；临时 profile 安装并启动 DSH 0.4.0-rc.1 无插件禁用/跳过告警，组合配置包含 `tool-dsh-godot-bridge` 行。

### 第十三轮：兼容范围放宽、头图重制与 README 折叠（0.3.6）

`0.3.6` 仍是在 **`0.3.0` 基线**之上的补丁小版本：DSH 兼容范围由 `^0.4.0-rc.1` 放宽为 `>=0.4.0-rc.1 <0.6.0`（覆盖 0.4.x 与 0.5.x），peer `@deepseek-ai/dsh-tools` 同步放宽；重制 README 头图并更新图标、版本与兼容范围标注；将 README 中的历史升级须知、实测与版本演进、上游修复与迁移对照折叠为 `<details>`，常用安装、工具与规则保持可见。游戏内协议 **`protocol: 9`** 不变。

验证：`npm run check` 通过；267 条单元测试全部通过（`dsh040-upgrade.test.mjs` 断言同步更新为 `>=0.4.0-rc.1 <0.6.0`）；`node scripts/gen-docs.mjs --check` 一致。

### 未覆盖

`multiplayer` 的完整双向互通（服务端 ↔ 客户端）、`rpc`、导出分支、XR 与移动端、长时间稳定性（单轮最长约 50 分钟）、编辑器内运行与独立运行的行为差异。

</details>

## 相对上游的修复

<details>
<summary>展开完整修复列表</summary>

- `godot_run_headless` 可用（上游报 `subprocess is not defined`）
- `await_signal` 改为非阻塞两段式（`await_signal` → `await_signal_poll`），并回传信号实参
- 参数类型不匹配返回可读错误，不再静默超时
- `viewport` / `environment` 无显式 `action` 时不再创建节点
- 协议版本握手：旧版游戏内 autoload 会被明确报错，而不是静默接管
- 无头运行不再尝试占用交互端口
- `get_property` 读到不存在的属性时报错并列出可用属性，不再返回 `success:true, value:null`
- `set_property` 写入前校验属性是否存在与类型是否匹配，报出期望类型与实际类型
- `screenshot` 支持 `save_path`，由游戏直接写 PNG 并回路径，不再只回 base64
- 命令改走进程内长连接，不再为每条命令 spawn 一个 `node` 子进程（实测 126.8ms → 6.9ms）
- `environment` 的 `set` 分支写进 actions（此前只声明 `get`，按 spec 传 `get` 带参数会静默无变化）；拼错的 action 现在明确报错，不再被当成 `set`
- 未知参数键在回执里以 `warnings` 报出（此前被 `params.has()` 静默跳过，`success: true` 让人以为设上了）

</details>

## 从 DSH 0.2 迁移过来（0.2.0 的破坏性变更）

<details>
<summary>展开迁移对照表</summary>

按官方 `docs/upgrade-guide/v0.2.3-alpha.2/tool-registry-roots` 与 `v0.2.3-alpha.1/node-24-22-3` 两条指南处理，逐条对照如下：

| 指南条目 | 本插件原来的写法 | 现在的写法 |
|---|---|---|
| 工具执行器变根注册表（`setExecutor` → `setRoot`） | 未用自定义执行器，靠宿主默认 | 无需改动 |
| **移除 `register(tool, { when })`** | 逐个 `ctx.tools.register(def, { when })`，按步判断可见性 | 定义注册进 `AgentToolRegistry`，`ctx.tools.include(registry)`，再用 `set(agent, names)` 按 agent 推名单 |
| `ResolvedToolSet` / `ToolActivationContext` 移除 | 门禁依赖 `when(context)` 的 agent 参数 | 名单驱动：`agent/created`、`tools/result`、`session/event`、`agents.list()` 各推一次 |
| `ToolDefinition.guidance` 承载提示词小节 | 用 `ctx.systemPrompt.section()` 自管四段常驻小节 | 保留（常驻小节仍是降级路径，只在没有 `skills` 服务时用） |
| Node.js 最低 24.22.3 / 26.13.1 | 未声明 | `engines.node` 声明，版本不符时 DSH 与 npm 都会先说清楚 |
| 前端插槽与样式契约 | 自带 `<style data-plugin>`，只注册 `plugins.bundle.config` | 未用 `hoc` 层，也没有直接子代/兄弟选择器，无需改动 |

对使用者可见的变化只有一条：**0.2.0 要求 DSH ≥ 0.3.0**。工具名、参数、回执字段、技能名、配置项（`godotPath`）全部不变。

</details>

## 开发

```bash
npm run check     # 插件契约检查
npm test          # 回归测试（参数封装 + await_signal + 激活门禁 + 批量命令 + 路径/截图/eval 运行时 + 启动参数/退出报告/序列工具 + 日志诊断/合并 + 输出整形与测试计划 + JSON/校验/工程生成 + 0.3.2/0.3.3/0.3.4 反馈修复 + DSH 0.4 迁移与 0.4~0.5 兼容范围契约，共 267 条）
npm run docs:params   # 从服务端源码重新生成命令/动作索引

# 需要本机 Godot 的实机回归（信号参数传递；本项目在 4.8 上验证）
$GODOT --headless --path . --script scripts/test/signal_arity.gd
```

## 致谢

<details>
<summary>展开完整致谢</summary>

本插件基于上下游项目的工作：

- **[Smalldy/godot-bridge](https://github.com/Smalldy/godot-bridge)** —— 游戏内 TCP 交互服务器、命令集以及全部 Godot 端 GDScript 的上游实现。本仓库是在它基础上的修复版，与原作者无隶属关系。
- **[akira399/dsh-godot-skill](https://github.com/akira399/dsh-godot-skill)** —— `godot-4-development` 技能的上游实现（MIT，© 2026 akira399）。技能正文逐字合入本仓库的 `plugin/skills/godot-4-development/`，许可文本随目录一起分发；本插件只在其前追加一段工具配合说明，不改动原文。
- **[Godot Engine 文档](https://docs.godotengine.org/zh-cn/4.x/about/list_of_features.html)** —— `godot-4-development` 技能依据官方《特性列表》整理，类参考与教程链接均指向官方文档。
- **[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)** —— 插件所依赖的宿主框架，以及 `skills` / `tools` / `systemPrompt` 的服务契约。
- **[KKqqCat/codex-godot-bridge](https://github.com/KKqqCat/codex-godot-bridge)** —— 基于本项目衍生的 Codex 专用姊妹版本（同样在 [Smalldy/godot-bridge](https://github.com/Smalldy/godot-bridge) 之上演进）。本项目先后从它那里吸收合并了大量关键设计：`pause_game` 深度冻结/`inspect` 与冻结态 `step_frames`、`await_signal` 当帧暂停与 `wait_for` 条件等待、`state` 属性快照与恢复、`ui` 标准控件语义操作与 `uv` 点击、`key_press` 和弦输入、`clip` 前后帧滚动缓存与静音 MJPEG AVI、`screenshot` 像素探针/`compare_to` 与 `capture_sequence` 联系表、`get_scene_tree` 紧凑行视图与快照差异、`profile` 事件时间线/标记/基线对比、`eval` 编译槽复用与缩进归一化；以及 **0.2.3** 并入的非侵入 `--script` 外部启动器、`user_data` 存档隔离、Windows 私有桌面与光标隔离守卫、测试计划（模板/`dry_run`/强类型与视觉断言/失败取证/`report.json`）、输出整形与游标分页、64 位整数精确处理与录像 AVI 封装校验。在此向作者 **KKqqCat** 致以诚挚谢意。
  - **宿主选择引导**：**Codex 用户请直接前往 [KKqqCat/codex-godot-bridge](https://github.com/KKqqCat/codex-godot-bridge)**，按其 README 完成 Codex 的 MCP 注册与安装（它原生维护 Codex stdio 服务与接入脚本）；**DSH 用户继续使用本仓库**。两边都在各自宿主的原生工具链里发挥最佳效果，无需互相替代。

</details>

## 许可证

MIT
