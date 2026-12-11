<img src="https://raw.githubusercontent.com/QiNuoTu/dsh-godot-bridge/main/assets/banner.jpg" width="100%" alt="dsh-godot-bridge — DeepSeek Harness 与运行中 Godot 游戏之间的桥">

# dsh-godot-bridge

[![version](https://img.shields.io/badge/version-0.1.17-58a6ff?style=flat-square)](https://github.com/QiNuoTu/dsh-godot-bridge/releases)
[![DSH](https://img.shields.io/badge/DSH-0.2.2%20~%200.3.0-1f6feb?style=flat-square)](https://github.com/deepseek-ai/deepseek-harness)
[![Godot](https://img.shields.io/badge/Godot-4.x-478cbf?style=flat-square&logo=godotengine&logoColor=white)](https://godotengine.org)
[![license](https://img.shields.io/badge/license-MIT-3fb950?style=flat-square)](LICENSE)
[![based on](https://img.shields.io/badge/based%20on-Smalldy%2Fgodot--bridge-8b949e?style=flat-square)](https://github.com/Smalldy/godot-bridge)

**[中文](README.md) · [English](README.en.md)**

DSH 插件：**Godot 4.x 全栈游戏开发**。12 个工具通过 TCP 交互服务器驱动引擎——场景检视、场景搭建、输入注入、截图、`eval`、无头运行、项目文件编辑与导出。

不必先打开编辑器，也不必手动起引擎：工具会自己在后台拉起实例——`godot_run_project` 起一个可交互实例，`godot_run_headless` 跑无头批次；实例生命周期也由插件管：同项目已在跑就接管而不是重复启动，只停自己起的进程。

随包还提供两个按需加载技能：`godot-bridge`（工具操作契约）与 `godot-4-development`（全栈开发知识，覆盖渲染器选型、2D/3D 图形与物理、GDScript/C#、着色器、音频、动画、UI、国际化与导出）。

从规划、写代码、搭场景，到调试、截图复核、导出发布，一个插件覆盖整条流程——不是只有一堆远程控制命令。

> **本仓库基于 [Smalldy/godot-bridge](https://github.com/Smalldy/godot-bridge) 修复而来。** 游戏内 TCP 交互服务器、命令集与全部 Godot 端 GDScript 都出自该项目——感谢原作者 [Smalldy](https://github.com/Smalldy) 打下的底子。本仓库与原作者无隶属关系。
>
> 同样感谢 [akira399/dsh-godot-skill](https://github.com/akira399/dsh-godot-skill)（`godot-4-development` 技能，MIT）与 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)（宿主框架）。完整致谢见[文末](#致谢)。

## 环境要求

| | |
|---|---|
| DSH | **≥ 0.2.2（含 rc），< 0.3.0** |
| Godot | 4.x（在 4.7.2 上测试） |
| Node | ≥ 18 |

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

重启 DSH 后设置一次引擎路径——插件页 → dsh-godot-bridge → **Godot 可执行文件路径**，或让模型调用 `godot_set_engine_path`。

> 升级到 0.1.7 之后请重启 DSH 并重新 `godot_run_project`：游戏内 autoload 协议升到了 4，旧实例会被明确拒绝而不是静默接管。

## 工具

| 分组 | 工具 |
|---|---|
| 引擎与实例 | `godot_set_engine_path` · `godot_ping` · `godot_run_project` · `godot_stop_project` · `godot_get_debug_output` |
| 运行时交互 | `godot_command` · `godot_screenshot` · `godot_command_spec` |
| 无头执行 | `godot_run_headless` · `godot_headless_op` · `godot_validate_script` |
| 项目与导出 | `godot_project_op` —— 一个入口七个分支：`create_project` · `create_script` · `set_setting` · `manage_autoloads` · `manage_input_map` · `manage_export_presets` · `export` |

`godot_project_op` 的参数按分支校验：拼错或多余的键会被拒绝并列出该分支的合法键，不会静默失效。

`godot_command` 携带约 100 条游戏内命令（场景树、属性、输入、动画、物理、UI、音频、网络）。每条命令的参数键与合法 action 由服务端源码提取：运行 `npm run docs:params`，输出 `.agents/skills/godot-command-api/references/parameters.md`（该文件是生成物，不随仓库提交）。

`godot_command_spec` 用来按需查这些键：不带参数列命令，带 `command` 给出该命令的 action 与顶层键，再加 `action` 给出该分支的键。每次只返回当前这一条切片，不会把整表读进上下文。它读的索引同时生成到 `plugin/command-spec.json`，随包发布。

### 按需加载（skill + 工具门禁）

宿主提供 `skills` 服务（即挂了 `@deepseek-ai/dsh-skill` 与 `dsh-tool-skill`）时，插件进入按需加载模式，无关任务不再每轮为 Godot 付费。随包提供**两个**技能：

| 技能 | 内容 | 何时加载 | 来源 |
|---|---|---|---|
| `godot-bridge` | 工具操作契约：启动通道、实例所有权、调试器与 eval、端口与协议 | 用 `godot_*` 工具之前 | 本仓库 |
| `godot-4-development` | Godot 4 全栈开发知识：渲染器、2D/3D、GDScript/C#、着色器、动画、UI、导出 | 写脚本、搭场景、做玩法时 | 合自 [akira399/dsh-godot-skill](https://github.com/akira399/dsh-godot-skill)（MIT） |

`godot-4-development` 拆成「主文件 + 24 份参考」：主文件只留必读部分（核心概念、渲染器选型）与两张索引，加载约 1,365 token；20 个领域（平台导出、编辑器、2D/3D 图形与物理、着色器、脚本、音频、导入、输入、导航、网络、国际化、窗口、移动端/XR、GUI、动画、文件、杂项）各一份，加上项目结构、工作流、节点选型、代码模板四份通用参考，都在 `references/` 下（每份 0.5–1.5 KB），用到哪个读哪个。

- **12 个 `godot_*` 工具**只在任一技能加载成功后才进入模型 schema。加载方式有两种：模型按描述自行调用 `skill`，或用户直接输入 `/godot-bridge` 或 `/godot-4-development`。`resume` / `fork` 之后靠请求头里保留的 `godot_*` 声明恢复，不需要重新加载。
- 约束与工具由同一份状态驱动。宿主没有该服务时自动退回常驻提示词小节 + 工具始终可见，行为与旧版一致。`skills` 是可选依赖，不在入口的 `inject` 数组里——缺少它不会让插件整行静默不加载。

> `godot-4-development` 已合入本仓库（`plugin/skills/godot-4-development/`），**不需要**再单独安装 `dsh-godot-skill`——两者同名注册，同时装只会在 catalog 里产生一条被遮蔽的重复项。

### 两条必须遵守的规则

**只用 `godot_*` 工具启动 Godot。** Godot 启动时写 `user://` 日志；文件沙箱会拦截 shell 派生进程的写入，引擎以 signal 11 崩溃。插件改为经不受沙箱约束的 subprocess 服务启动。

**不要自行终止 Godot 进程。** 从编辑器启动的实例与编辑器共用进程。`godot_run_project` 对运行中的同项目实例是接管而非重复启动，`godot_stop_project` 拒绝终止非本插件启动的实例。

## 实测

独立测试工程（Godot 4.7.2 stable、Forward+、RTX 3060），全程只用 `godot_*` 工具驱动，不打开编辑器、不手改工程文件。验证方式是「改一次值 → 截一张图 → 看图确认」——回执说 success 不算数，画面变了才算。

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

命令总量 108 条（54 条带 action 分支 + 54 条直连），按域验证：

**2D**：场景树 / UI / 性能查询、键盘与鼠标注入、触屏、属性读写、方法调用、`eval`、场景实例化与切换、物理帧步进、信号、组与类搜索。

**3D**：渲染与截图、材质热替换、运行时建物体、相机控制、RigidBody3D 落体（理论 0.2 停在 0.190）、射线、粒子、环境雾与辉光。

**I/O 与系统**：音频播放与总线（Master=0.5 折算 `-6.02 dB`，换算正确）、导航网格创建与路径求解（`total_length 11.3137` = √128，精确）、`http_request`、`websocket`、无头批处理（`HEADLESS_OK total=4950 engine=4.7.2-stable`）、异步信号（`await_signal` → 触发 → `await_signal_poll` 拿到 `args: [1]`）、手柄轴。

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

验证方式：本机 Godot **4.8.stable** 实跑。空 `config/features=` 的工程、新生成的工程、Variant 推断、语法错误、目标文件不存在五种输入各跑一遍，解析结果与引擎原始输出逐条对上；测试套件从 90 条增到 117 条（新增 `project-create` / `json-lossless` / `validate-report` 三组，fixture 全部取自真实引擎输出）。

### 未覆盖

`multiplayer` 的完整双向互通（服务端 ↔ 客户端）、`rpc`、导出分支、XR 与移动端、长时间稳定性（单轮最长约 50 分钟）、编辑器内运行与独立运行的行为差异。

## 相对上游的修复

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

## 开发

```bash
npm run check     # 插件契约检查
npm test          # 回归测试（参数封装 + await_signal + 激活门禁）
npm run docs:params   # 从服务端源码重新生成命令/动作索引

# 需要本机 Godot 的实机回归（信号参数传递）
$GODOT --headless --path . --script scripts/test/signal_arity.gd
```

## 致谢

本插件基于上下游项目的工作：

- **[Smalldy/godot-bridge](https://github.com/Smalldy/godot-bridge)** —— 游戏内 TCP 交互服务器、命令集以及全部 Godot 端 GDScript 的上游实现。本仓库是在它基础上的修复版，与原作者无隶属关系。
- **[akira399/dsh-godot-skill](https://github.com/akira399/dsh-godot-skill)** —— `godot-4-development` 技能的上游实现（MIT，© 2026 akira399）。技能正文逐字合入本仓库的 `plugin/skills/godot-4-development/`，许可文本随目录一起分发；本插件只在其前追加一段工具配合说明，不改动原文。
- **[Godot Engine 文档](https://docs.godotengine.org/zh-cn/4.x/about/list_of_features.html)** —— `godot-4-development` 技能依据官方《特性列表》整理，类参考与教程链接均指向官方文档。
- **[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)** —— 插件所依赖的宿主框架，以及 `skills` / `tools` / `systemPrompt` 的服务契约。

## 许可证

MIT
