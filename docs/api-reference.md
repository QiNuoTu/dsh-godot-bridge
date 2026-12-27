# dsh-godot-bridge API 参考

> 本文档由 `scripts/gen-docs.mjs` 从工具定义源码、`plugin/command-spec.json`、`plugin/lib/constants.mjs` 与 `plugin/godot_operations.gd` 自动生成，请勿手改。工具参数、动作分支或命令说明变更后，运行 `npm run docs:api` 重新生成。

- **当前版本**：`0.3.3`（0.x 系列，0.3.3 为补丁版）
- **DSH 兼容基线**：`dsh >=0.3.0-0 <0.4.0`，`@deepseek-ai/dsh-tools >=0.3.0-0 <0.4.0`，Node `^24.22.3 || >=26.13.1`
- **游戏内桥协议**：`protocol: 9`（TCP `127.0.0.1:9090` 起，换行分隔 JSON）
- 相关文档：[给其他 AI / Agent 的兼容接入说明](./agent-compatibility.md) · [文件与目录文档](./file-structure.md)

## 目录

- [1. 插件宿主接口](#1-插件宿主接口)
- [2. DSH 工具 API（14 个）](#2-dsh-工具-api14-个)
- [3. godot_command 游戏内命令参考（TCP / Protocol 9）](#3-godot_command-游戏内命令参考tcp--protocol-9)
- [4. 无头静态操作与工程文件分支](#4-无头静态操作与工程文件分支)

---

## 1. 插件宿主接口

### 1.1 Node 半（主入口 `plugin/dsh-godot-bridge.mjs`）

| 导出 | 值 / 类型 | 说明 |
| --- | --- | --- |
| `name` | `'godot-bridge'` | 插件名（Cordis 导出的命名导出，勿用 `export default`）。DSH bundle 组合行 id 是 `tool-dsh-godot-bridge`。 |
| `inject` | `['subprocess','timer','tools','fs','sandboxPolicy','systemPrompt']` | 宿主服务依赖。缺少 `subprocess`、`timer` 或 `tools` 时 `apply` 直接返回。 |
| `Config` | `Schema.object({ godotPath })` | `@deepseek-ai/schemastery` 配置 schema。`godotPath` 为字符串、默认 `""`，调用 `.volatile()` 后由宿主投影到设置文档。 |
| `apply(ctx, config)` | `(ctx, { godotPath? }) => void` | 创建 runtime、聚合四组共 14 个工具定义、注册进 `AgentToolRegistry` 并 `ctx.tools.include(registry)`，随后启动激活门禁。 |

辅助模块导出（供测试与外部脚本按需引用，非 DSH 入口契约）：

- `plugin/lib/version.mjs`：`INSTALLED_VERSION`（读 `package.json` 的 `version`，供 `godot_ping` 返回）。
- `plugin/lib/constants.mjs`（零副作用纯常量，可被外部 Node 脚本直接 import）：`PORT`（默认 9090）、`COMMANDS`（`godot_command` 合法命令白名单）、`HEADLESS_OPS`、`PROJECT_OPS`、`PROJECT_OP_KEYS`、`GODOT_KEYCODES`（Godot 4 物理键码）、`SKILL`、`PROMPT_SECTIONS`、`BRIDGE`（一次性 node TCP 桥脚本字符串）。
- `plugin/debug-guard.mjs`：启动参数校验 `normalizeLaunchOptions`、argv 构造 `buildLauncherArgv`、环境变量构造 `launchEnv`、调试器回溯解析等纯函数。

### 1.2 组合行与浏览器半（`client/client.js`）

`cordis.patch.yml` 与 profile 层补丁使用同一行 id：

```yaml
- insert:
    - id: tool-dsh-godot-bridge
      name: dsh-godot-bridge
      # 可选配置：
      # config:
      #   godotPath: "D:/path/to/godot.windows.opt.tools.64.exe"
```

浏览器半在 `package.json` 中以 `dsh.client = { platform: "web", immediately: true, inject: ["@deepseek-ai/dsh-client-locale"] }` 声明，通过 `exports["./client"]` 暴露。它调用 `window.__ModuleLoader__.load({ id: "dsh-godot-bridge", factory })` 注册槽位 `plugins.bundle.config`（字面量 key `"dsh-godot-bridge"`），在插件卡片内渲染 Godot 可执行文件路径输入框，经 `ctx.configForms.get("tool-dsh-godot-bridge")` + `ctx.configEditor.edit(...)` 写入 profile `cordis.patch.yml` 的同一 `godotPath` 字段（不重启即时生效）。

### 1.3 配置与 Godot 可执行文件路径解析优先级

1. 工具参数 `godot_path`（`godot_run_project` 等运行时/无头工具）。
2. 插件配置 `config.godotPath`（GUI 表单或 `godot_set_engine_path` 工具写入 profile `cordis.patch.yml` 后立即生效）。
3. 环境 `PATH` 中的 `godot` 命令。
4. 三者都没有时返回 `GODOT_PATH_GUIDANCE` 指引文本，不会自行全盘搜索 exe。

### 1.4 环境变量（游戏进程内）

| 环境变量 | 读取方 | 作用 |
| --- | --- | --- |
| `GODOT_BRIDGE_PORT` | `mcp_interaction_server.gd` | 覆盖 TCP 监听端口（1..65535），未设置时默认 `9090`。 |
| `GODOT_BRIDGE_TOKEN` | `mcp_interaction_server.gd` | 所有权令牌，通过 `get_instance_info.token` 上报；空字符串表示非插件注入（如编辑器 F5 运行）。 |
| `GODOT_BRIDGE_SERVER` | `launch.gd` | 交互服务器 `.gd` 路径覆盖；默认为 `launch.gd` 同目录的 `mcp_interaction_server.gd`。 |
| `GODOT_BRIDGE_SCENE` | `launch.gd` | 要切换到的 `res://` 场景路径；为空时读 `ProjectSettings` 的 `application/run/main_scene`，仍为空则 `quit(2)`。 |
| `GODOT_BRIDGE_NO_SERVER` | `mcp_interaction_server.gd` | 值为 `"1"` 时禁用 `_process` / `_physics_process`，不启动 TCP 监听（无头批处理用）。 |
| `GODOT_BRIDGE_DEBUGGER` | 服务端（配合 `launchEnv`） | `"1"` / `"0"` 告知服务端本进程以本地调试器（`-d`）启动，避免误判 `eval` 可用性。 |

### 1.5 随包 Skills 与工具可见性门禁

| Skill 名 | 来源 | 作用 |
| --- | --- | --- |
| `godot-bridge` | `plugin/lib/constants.mjs` 内联 `SKILL` | 工具操作契约主文档（启动通道、eval 边界、逐帧/截图/测试、所有权与退出）。门禁主技能。 |
| `godot-4-development` | `plugin/skills/godot-4-development/SKILL.md`（附 MIT LICENSE 与 24 份 `references/*.md`） | 上游合入的 Godot 4.x 领域知识库。加载它同样会放行工具；只有主技能加载失败才解除门禁。 |

- 宿主提供 `skills` 服务时：工具先注册进 `AgentToolRegistry`，但对尚未解锁的 agent 名单为空；agent 成功加载上述任一 skill 后，`registry.set(agent, names)` 向该 agent 推送全部 14 个工具名。
- 宿主无 `skills` 服务、skill 注册失败、`skill` 工具不可见或主 skill 加载失败时：解除门禁并恢复常驻提示词小节（`PROMPT_SECTIONS`），保证工具始终可用。
- runtime skill `godot-bridge` 的 rank 低于项目层 skill：在项目中放同名 skill 即可覆盖插件默认版本。

---

## 2. DSH 工具 API（14 个）

### 2.1 工具层通用约定

- 所有工具经 `plugin/lib/tool-wrapper.mjs` 的 `makeDefineTool` 包装后调用 `@deepseek-ai/dsh-tools` 的 `defineTool`。参数在作者侧写成 `{ properties, required: [...] }`，包装层把顶层 `required` 数组转成逐属性 `required: true` 后传给 DSH 编译为 `{ type: "object", properties, required }`。
- 返回值统一经 `normalizeResult` 做 lossless-JSON 规范化（清理 `undefined`/`NaN`/`-0`/非纯对象，或记录到 `json_formatted`），外层抛出的异常被捕获为 `{ error: String(e?.message || e) }`，不会把工具异常炸进 DSH 主循环。
- `output.schema` 为 `{ type: "object", additionalProperties: true }`；`output.render` 把结果渲染成 text ContentBlock，`godot_screenshot` 若已通过宿主附件服务拿到图片引用，会额外追加 image block。
- 运行时工具（表中标 `runtime: true`）在执行业务前经过 `rt.ensureGameService`：若当前实例未应答，会尝试连接现有实例或根据 `project_path` / workspace 自愈式拉起；`godot_command` 在 `command === "test"` 且无 `commands` 时跳过这一步（测试计划自行决定是否启动游戏）。
- 数值守卫：`checkNumbers` 拒绝非有限数值（`NaN` / `Infinity`）。

### 2.2 引擎配置、启动/停止与日志（5 个）

来源：`plugin/tools/engine.mjs`

#### `godot_set_engine_path`

前置游戏检查：`否`；顶层必填：`godot_path`

**描述（原样）**：

> Persist the Godot engine executable path into this plugin's configuration so subsequent godot_* tools can launch the project or run headless operations. Use this when the user tells you where their Godot executable is (or right after you asked them for it). The path must exist; it is written through the profile configuration service (applied immediately), and takes effect without a restart.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `godot_path` | string | 是 | — | Absolute path to the Godot executable (the real exe, never a version-manager shim) |

#### `godot_ping`

前置游戏检查：`否`；顶层必填：无（全部参数可选）

**描述（原样）**：

> Probe whether a Godot game is accepting commands on its in-game interaction server (default port 9090; routed to the port of the instance most recently launched/adopted by godot_run_project when one is active). Returns game_running plus the probe detail, the probed port, plugin version info, and - when nothing is running - a hint to start the game with godot_run_project. Startup performance readings are marked fps_provisional:true (with fps_source 1/frame_time) because the engine FPS monitor can read 1 during its first frames; trust frame_time or a later reading instead.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `timeout_ms` | number | 否 | — | Probe timeout in ms (default 5000) |

#### `godot_run_project`

声明超时 `timeoutMs: 60000` ms（仅供声明/外层参考，超时预算主要由参数与运行时装订逻辑决定）；前置游戏检查：`否`；顶层必填：无（全部参数可选）

**描述（原样）**：

> Start the project with no local debugger by default (so godot_command eval works) through a non-invasive external launcher: it never edits project.godot and never writes autoload files. Relative project_path values (including ".") resolve against the workspace root. debug:true is DIAGNOSTIC only: the debugger is attached, eval is refused, and script errors end the run with debugger_trace instead of hanging. Default false. LAYOUT: on Windows background defaults true - the game runs on a private non-input desktop (window_isolation:"private_desktop", cursor_isolation:"restricted_window_station"), muted, max_fps 60; background:false shows a visible window; headless:true runs without rendering. Saves: user_data "session" (default; isolated temp profile per project, kept across restarts in this session), "fresh" (new empty profile per launch, removed after stop) or "shared" (normal OS profile), or user_data_dir for an explicit persistent isolated root; real player saves are never touched unless shared. Options (validated): verbose (list leaked instances/resources), user_args or game_args (passed after --, read by OS.get_cmdline_user_args()), resolution "WxH" or {width,height}, position "X,Y", fixed_fps, max_fps, movie {path,fps,max_frames} or movie_path (Godot Movie Maker; parent dirs created; existing files never overwritten; AVI verified on stop) plus mute/audio_driver/audio_latency_ms, rendering_method/rendering_driver, window_mode, disable_vsync, restart:true (stop the managed instance first). An already-running instance of this project is ADOPTED (external:true) rather than duplicated. Returns pid, port, game_ready, launch_mode, background/window_isolation/cursor_isolation, user_data/user_data_dir, movie, launch_options. When the development round is finished, call godot_stop_project (graceful by default, returns exit_report and verified movie info). IMPORTANT: start Godot only through godot_* tools, never shell tools (the sandbox blocks user:// writes and a shell-launched engine dies with signal 11).

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `project_path` | string | 否 | — | Path to the Godot project (default: current session workspace) |
| `scene` | string | 否 | — | Optional scene to run relative to the project, e.g. scenes/main/main_menu.tscn |
| `godot_path` | string | 否 | — | Godot executable. Default: the plugin's Godot engine path setting, then the godot command on PATH. Use the REAL exe full path - never a shim. |
| `debug` | boolean | 否 | — | Diagnostic mode: run with -d (local debugger). Default false. In this mode eval is disabled and script errors return debugger_trace; use godot_run_headless --script to run code. |
| `wait_ms` | number | 否 | — | How long to wait for the interaction server before giving up (default 20000) |
| `port` | number | 否 | — | Interaction-server port for the spawned instance (default 9090; auto-falls back to 9091+ when occupied by a different project) |
| `verbose` | boolean | 否 | — | Pass --verbose to Godot (engine verbose log; required to list leaked instance/resource names in the exit report). |
| `user_args` | array<string> | 否 | — | Game arguments passed after `--` (read by OS.get_cmdline_user_args()), e.g. ["--siege-sandbox", "--practice"]. |
| `resolution` | string | 否 | — | Window resolution "WxH", e.g. "1280x720" (Godot --resolution). |
| `position` | string | 否 | — | Window position "X,Y", e.g. "100,50" (Godot --position). |
| `fixed_fps` | number | 否 | — | Fixed frame rate (Godot --fixed-fps); also used for deterministic recordings. |
| `max_fps` | number | 否 | — | Frame-rate cap (Godot --max-fps; 0 disables the cap). |
| `movie_path` | string | 否 | — | Write a movie with Godot --write-movie to this file (.avi, or .png for a frame sequence); fixed_fps is forced. Windowed renderer only — never use --write-movie in headless mode (Godot 4.8 dummy renderer crashes with signal 11). Stop with godot_stop_project to finalize it. |
| `user_data_dir` | string | 否 | — | Isolate user:// for this run by overriding the OS data root (APPDATA on Windows, XDG_DATA_HOME on Linux, HOME on macOS): test saves never touch the player's real saves. Relative values resolve against the workspace root; the directory is created. |
| `mute` | boolean | 否 | — | Run with the Dummy audio driver (--audio-driver Dummy): silent audio, useful for background runs and deterministic timing. |
| `audio_driver` | string | 否 | `Dummy` `WASAPI` `PulseAudio` `ALSA` `CoreAudio` `JACK` | Audio driver override (--audio-driver). Use Dummy for silent runs; availability depends on the engine build. |
| `rendering_method` | string | 否 | `forward_plus` `mobile` `gl_compatibility` | Renderer override (--rendering-method). forward_plus is the default 3D renderer; gl_compatibility is the lightweight OpenGL path. |
| `rendering_driver` | string | 否 | `vulkan` `d3d12` `opengl3` `opengl3_angle` `metal` | Rendering driver override (--rendering-driver). Must be supported by the engine build and platform. |
| `window_mode` | string | 否 | `windowed` `fullscreen` `maximized` | Window mode flag (--windowed / --fullscreen / --maximized). |
| `disable_vsync` | boolean | 否 | — | Force vsync off (--disable-vsync) for uncapped frame rates; combine with max_fps to cap. |
| `headless` | boolean | 否 | — | Run without rendering (--headless). For logic/headless tests; screenshots and clips need a rendered window. |
| `background` | boolean | 否 | — | Windows default true: run on a private non-input desktop with cursor writes restricted (window_isolation:"private_desktop"). Set false to show a visible window on the current desktop. |
| `user_data` | string | 否 | `session` `fresh` `shared` | user:// isolation mode. Default session: per-connection temp profile keyed by project (saves survive restarts, real saves untouched); fresh: new empty profile per launch; shared: the normal OS profile. |
| `audio_latency_ms` | number | 否 | — | Audio output latency in ms (--audio-output-latency, 1..1000). |
| `movie` | object | 否 | — | Record with Godot Movie Maker: {path: "artifacts/run.avi" (workspace-relative .avi, must not exist), fps?: 30, max_frames?: 300 (20..1800)}. Fixed FPS, auto-stops after max_frames; stop_project verifies the AVI (finalized/frames/width/height). |
| `game_args` | array<string> | 否 | — | Alias of user_args (passed after `--`, read by OS.get_cmdline_user_args()). |
| `restart` | boolean | 否 | — | Stop the running managed instance first, then relaunch (e.g. after script changes). |

#### `godot_stop_project`

前置游戏检查：`否`；顶层必填：无（全部参数可选）

**描述（原样）**：

> Stop the Godot process started by godot_run_project (managed instances only; external/editor-launched instances are refused). graceful:true (default) sends quit so the game receives NOTIFICATION_WM_CLOSE_REQUEST and can save/cleanup before exiting; it waits grace_ms/timeout_ms (default 3000) and only terminates if it did not exit. mode "request" (default) | "quit" (direct SceneTree.quit) | "force"; force_on_timeout:false leaves the game running and returns exit_method:"pending", timed_out:true. The reply carries exit_report (exit_method, runtime_seconds, avg_fps, exit_code, script_errors, engine_errors, warnings, orphan_nodes, leaked_objects/resources, exit_phase log, clean_shutdown, hints), diagnostics.counts and movie: {finalized, frames, width, height, actual_fps, bytes} when recording was requested. graceful:false forces termination immediately.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `graceful` | boolean | 否 | — | Default true: ask the game to close gracefully (NOTIFICATION_WM_CLOSE_REQUEST cleanup) before terminating. false = force terminate immediately. |
| `grace_ms` | number | 否 | — | Milliseconds to wait for the game to exit after the graceful close request before terminating it (default 3000, max 60000). |
| `mode` | string | 否 | `request` `quit` `force` | request (default): graceful window-close request; quit: direct SceneTree.quit; force: terminate immediately. |
| `timeout_ms` | number | 否 | — | Alias of grace_ms (0..60000): how long to wait before fallback. |
| `force_on_timeout` | boolean | 否 | — | Default true: terminate when the game does not exit within the timeout. false keeps it running and returns exit_method:"pending" with timed_out:true. |

#### `godot_get_debug_output`

前置游戏检查：`否`；顶层必填：无（全部参数可选）

**描述（原样）**：

> Read stdout/stderr collected from the Godot process launched by godot_run_project. Incremental: returns only output new since the previous call. If the process has already exited it returns exited:true, exit_code and exit_report; after godot_stop_project the last exit_report is still available here with running:false. format:"summary" returns grouped diagnostics {healthy, counts:{errors, warnings, script_errors, runtime_errors, leaks, info}, issues:[{kind, severity, message, count, file?, line?, stack?}], output_tail?, next_offset?} - identical messages merged with a count, severity filters groups; scope:"all" re-reads everything captured without consuming (best after exit/stop); format:"both" returns summary plus raw stdout/stderr. For raw output, max_chars caps each stream (default 12000, keeping the tail with an [Earlier output truncated] marker); scope:"all" + raw_offset paginates from a character offset into the retained raw text (returns raw_page stdout/stderr offset/total/next_offset) without consuming incremental reads.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `format` | string | 否 | `raw` `summary` `both` | raw (default) returns new stdout/stderr text; summary returns grouped diagnostics (counts + deduplicated issues with file:line and stacks); both returns summary plus raw text. |
| `scope` | string | 否 | `incremental` `all` | incremental (default) consumes only new output; all re-reads everything captured so far without advancing the read cursor (best after exit/stop; required for raw_offset). |
| `severity` | string | 否 | `all` `error` `warning` `script` `runtime` `leak` `info` | For summary/both: only list groups of this kind/severity (default all). |
| `limit` | number | 否 | — | For summary/both: max groups to list (1-50, default 8). |
| `stack_depth` | number | 否 | — | For summary/both: stack lines kept per group (0-12, default 3). |
| `offset` | number | 否 | — | For summary/both: group offset for paging (use next_offset for the next page). |
| `raw_offset` | number | 否 | — | For raw/both with scope:"all": character offset into stdout/stderr to page raw text (returns raw_page with next_offset). |
| `max_chars` | number | 否 | — | Raw text budget per stream in characters (128-524288, default 12000). |

### 2.3 运行时交互、截图、序列与性能（5 个）

来源：`plugin/tools/interaction.mjs`

#### `godot_command`

声明超时 `timeoutMs: 120000` ms（仅供声明/外层参考，超时预算主要由参数与运行时装订逻辑决定）；前置游戏检查：`是（runtime: true）`；顶层必填：无（全部参数可选）

**描述（原样）**：

> Send a command to the running game through its interaction server (auto-starts the derivable project when nothing answers, same as godot_run_project). Returns the game response JSON verbatim; relative project_path values resolve against the workspace root. BATCH: pass commands=[{command, params}, ...] (or command names) to run several commands in ONE tool call and ONE round trip; returns {success, count, failed_count, failed_indices, results:[{command, ...response}, ...]} in order; overall success is false when any row has error or success:false. `wait_frames` is accepted as an alias of `wait` (both take frames). For an unfamiliar command run godot_command_spec first: it gives that command's actions and parameter keys, and a misspelled key comes back with warnings plus accepted_keys. eval wraps your snippet in `func _run():` and returns its value - write `return expr` (a bare expression only produces null). In eval GDScript: quote dictionary keys ({"need": 1}, not {need: 1}); do not use `:=` on a Variant (dict.get()/array[i]) - write `var x: Variant = ...` or plain `=`; if/for/while declare block-scoped variables; `$Path`, `self` and bare get_node("...") resolve against current_scene (fallback /root), and absolute get_tree().root.get_node("/root/...") still works; do not put `;` after a single-line if/for/while (`if cond: return a; return b` puts both returns in the if body - split lines or use a ternary). eval runtime errors (including a null result) are scraped from engine stderr and attached as runtime_error(s) with a hint; do not queue_free() a node while its _input/_process callback is running - defer it. click accepts node_path (Control centre or Node3D unprojected position) or world_position instead of guessed 3D screen x/y; click sends a full press -> held mouse-motion (button_mask set) -> release sequence across frames so motion-based paint/drawing handlers fire, while mouse_drag interpolates press -> steps motions -> release for actual travel. key_press `key` is a one-frame tap (auto-released); to hold use `action` + pressed; if a UI handler ignores a key try route:"viewport" or the matching action. await_signal registers a listener and returns a token you poll with await_signal_poll - it does not block. FRAME/TIME CONTROL: pause_game freezes the tree; step_frames advances exact frames deterministically (physics:true for physics ticks); capture_sequence saves exact frame offsets (frames:[0,3,6] or count+every) to save_dir (auto-steps while paused); record_video saves frames as an image sequence + manifest; capture_on_event saves screenshots when a condition expression or node signal fires, then poll capture_on_event_poll; run_sequence executes a scripted test sequence with keys/waits/eval/click/assert/wait_until/capture_frames/check_errors in one call; screenshot defaults to disk-only output: when save_path is omitted it writes under <workspace>/.godot-bridge/shots/ and returns only lightweight {path,width,height,format,bytes} metadata (no base64, no inline image; return_image:false is the default; batch rows behave the same); pass return_image:true (optionally with max_width/max_height) to attach an inline image, and supports format:"jpg", quality, region, width/height/scale; get_scene_tree supports root_path, max_depth, type_filter, name_filter, summary and changes_only; profile samples per-frame performance and exports JSON/CSV (save_path); ui_regions registers/queries/clicks semantic UI regions for custom-drawn HUDs; quit asks the game to exit gracefully (NOTIFICATION_WM_CLOSE_REQUEST cleanup). Never launch Godot via pwsh/bash (signal 11); use godot_run_project, and call godot_stop_project when the development round is finished (it reports exit_report with leaks/errors). OUTPUT CONTROL: detail (compact|summary|verbose), results (batch: all|failures|changes|essential), keep_indices, max_chars (default 65536) and page ({path,limit,offset} then {cursor,offset,limit} to page arrays without re-running commands). TEST PLANS: command:"test" with params {steps|plan_path, parameters, blocks, launch, dry_run, failure_context, save_plan, report_path, artifacts_dir, timeout_ms} runs a Node-side regression plan (steps: command, assert, visual, validate_script, restart) and writes report.json plus artifacts; dry_run validates statically.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `command` | string | 否 | `batch` `screenshot` `capture_sequence` `record_video` `capture_on_event` `capture_on_event_poll` `run_sequence` `test` `profile` `ui_regions` `quit` `pause_game` `step_frames` `step` `wait_for` `state` `ui` `clip` `click` `key_press` `eval` `wait` `wait_frames` `mouse_move` `get_ui_elements` `get_scene_tree` `get_property` `set_property` `call_method` `get_node_info` `instantiate_scene` `remove_node` `change_scene` `pause` `get_performance` `connect_signal` `disconnect_signal` `emit_signal` `play_animation` `tween_property` `get_nodes_in_group` `find_nodes_by_class` `reparent_node` `key_hold` `key_release` `scroll` `mouse_drag` `gamepad` `get_camera` `set_camera` `raycast` `get_audio` `spawn_node` `set_shader_param` `audio_play` `audio_bus` `navigate_path` `tilemap` `add_collision` `environment` `manage_group` `create_timer` `set_particles` `create_animation` `serialize_state` `physics_body` `create_joint` `bone_pose` `ui_theme` `viewport` `debug_draw` `http_request` `websocket` `multiplayer` `rpc` `touch` `input_state` `input_action` `list_signals` `await_signal` `script` `window` `os_info` `time_scale` `process_mode` `world_settings` `csg` `multimesh` `procedural_mesh` `light_3d` `mesh_instance` `gridmap` `3d_effects` `gi` `path_3d` `sky` `camera_attributes` `navigation_3d` `physics_3d` `canvas` `canvas_draw` `light_2d` `parallax` `shape_2d` `path_2d` `physics_2d` `animation_tree` `animation_control` `skeleton_ik` `audio_effect` `audio_bus_layout` `audio_spatial` `locale` `ui_control` `ui_text` `ui_popup` `ui_tree` `ui_item_list` `ui_tabs` `ui_menu` `ui_range` `render_settings` `resource` `video` `terrain` `await_signal_poll` | Command to execute in the game (omit when using commands). command:"test" runs a Node-side test plan (params: steps or plan_path). |
| `params` | object（任意键值） | 否 | — | Command parameters as documented for that command (node_path, property, code, x/y, etc.). For command:"test": plan options {steps\|plan_path, parameters, blocks, launch, dry_run, failure_context, save_plan, report_path, artifacts_dir, timeout_ms}. |
| `commands` | array<object（任意键值）> | 否 | — | Batch: several {command, params} items run in order in one call (max 64). Each result is that command's normal response plus its command name. |
| `timeout_ms` | number | 否 | — | Timeout in ms for the whole call (default 15000; test plans default 50000; screenshot/eval/await_signal or a batch with slow steps may need more) |
| `project_path` | string | 否 | — | Godot project path to start when no game is running (default: session workspace if it holds project.godot; relative values resolve against it) |
| `detail` | string | 否 | `compact` `summary` `verbose` | Output detail: compact (default; recurring hints shown once), summary (shortens results and trims ids), verbose (keeps all hints). |
| `results` | string | 否 | `all` `failures` `changes` `essential` | Batch only: keep all rows (default), failures/warnings only, only changed get_* reads, or essential rows (failures + reads that changed). |
| `keep_indices` | array<number> | 否 | — | Batch only: zero-based result indices to keep even when results filters them out (max 64). |
| `page` | object | 否 | — | Array pagination without re-running: first {path:"result.items", limit, offset} caches the array for 5 minutes; next provide only {cursor, offset, limit}. |
| `max_chars` | number | 否 | — | Budget in characters for the JSON result (default 65536, min 1024). Oversized results return truncated:true with alerts and preview instead of flooding context. |

#### `godot_command_spec`

前置游戏检查：`否`；顶层必填：无（全部参数可选）

**描述（原样）**：

> Look up godot_command actions and parameter keys instead of guessing them. Static lookup - no game needed - and it returns only the slice you ask for. No arguments lists every command; command=<name> gives that command's actions, top-level keys and enums; add action=<name> for that branch's keys. Pass commands=[...] to resolve several in ONE call (max 12) instead of one round trip each.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `command` | string | 否 | — | Command name, e.g. get_scene_tree, click, play_animation. Omit to list all commands. |
| `action` | string | 否 | — | Action name, for commands that dispatch on `action` (e.g. play_animation with play/stop/pause). Omit for the command-level view. |
| `commands` | array<string> | 否 | — | Several command names at once (max 12). Returns { commands: { <name>: { actions, keys } } }. |

#### `godot_screenshot`

声明超时 `timeoutMs: 60000` ms（仅供声明/外层参考，超时预算主要由参数与运行时装订逻辑决定）；前置游戏检查：`是（runtime: true）`；顶层必填：无（全部参数可选）

**描述（原样）**：

> Capture the game viewport and save it to disk. DEFAULT IS DISK-ONLY: the image is written to a file and the result is lightweight metadata { success, path, resolved_path?, width, height, format, bytes, return_image:false, disk_only:true } - no base64 in the JSON and no inline image block, keeping long debugging runs inside the output budget. If save_path is omitted, a fresh path under <workspace>/.godot-bridge/shots/ is chosen automatically (user://shots/ when no workspace is available); missing parent directories are created automatically, and errors name the Godot error + hint instead of a bare error 7. Pass save_path (absolute OS path or user://) to choose the file. VISUAL INSPECTION IS OPT-IN: pass return_image:true to read the saved file back and attach it as an inline image block the model can look at (when the host attachment service is available; the JSON also carries an image ref) - with return_image:true the saved file is still read back and attached inline. Keep return_image:false (the default) when you only need the path: it keeps files on disk only and skips inline attachment/base64, which is what you want for large files or multi-step runs; pair return_image:true with max_width/max_height to bound context cost. Options: format "png" (default) or "jpg"/"jpeg"; quality 1-100; region {x,y,width,height} crops; width/height resize (one side preserves aspect) or scale; max_width/max_height bound the saved image (aspect preserved, useful with inline images); async (default true) writes on worker threads. Multi-frame: count 1-32 with interval_frames/step_frames/delay_frames (or interval_ms for wall-time spacing) saves a series (always disk-only files); layout:"sheet" combined with columns builds a contact sheet; compare:true compares first vs last; frames array lists every file. probes:[{x,y}] samples source RGBA8; compare_to compares against an earlier PNG/JPG (pixel_tolerance 0-255; returns changed_pixels/changed_ratio/mean_channel_delta/max_channel_delta). Relative project_path values resolve against the workspace root. If no game is answering, automatically starts the derivable Godot project first.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `save_path` | string | 否 | — | Absolute OS path or a user:// path for the image (e.g. C:/tmp/shots/shot.png). Optional: when omitted a path under <workspace>/.godot-bridge/shots/ is generated automatically (user://shots/ if no workspace). Missing parent directories are created by the game. With multi-frame captures this is the base path; series files are written next to it. |
| `format` | string | 否 | `png` `jpg` `jpeg` | Image format. Default png; inferred from save_path extension when given. jpg is much faster/smaller for sequences. |
| `quality` | number | 否 | — | JPEG quality 1-100 (default 90; ignored for png). |
| `region` | object（任意键值） | 否 | — | Crop rectangle in viewport pixels: {x, y, width, height}. |
| `width` | number | 否 | — | Resize captured image to this width (height keeps aspect unless both given). |
| `height` | number | 否 | — | Resize captured image to this height. |
| `scale` | number | 否 | — | Resize factor, e.g. 0.5 (cannot be combined with width/height). |
| `max_width` | number | 否 | — | Bound the saved image width (aspect preserved); cannot be combined with width/height/scale. Useful with return_image:true to bound inline image context cost. |
| `max_height` | number | 否 | — | Bound the saved image height (aspect preserved); cannot be combined with width/height/scale. |
| `return_image` | boolean | 否 | — | Default false = disk only: return path only, do not read back/attach/return image data (best for large files and long debugging runs). true = opt in to visual inspection: read the saved file back and attach an inline image block (pair with max_width/max_height to limit context cost). |
| `async` | boolean | 否 | — | Default true: encode/write on a worker thread so the game keeps rendering instead of stalling the main thread. |
| `probes` | array<object（任意键值）> | 否 | — | Read RGBA8 pixels at up to 24 source-viewport points [{x,y},...] before crop/resize; returns probes:[{x,y,rgba:[r,g,b,a]}]. |
| `compare_to` | string | 否 | — | Prior screenshot path (same size; absolute OS or user://) to diff against; returns comparison {changed_pixels, changed_ratio, mean_channel_delta, max_channel_delta}. With region, a full-viewport reference is cropped to the same rect automatically. |
| `pixel_tolerance` | number | 否 | — | Per-channel threshold 0-255 for compare_to/compare (default 0). |
| `count` | number | 否 | — | Multi-frame: number of screenshots (1-32). Requires save_path. |
| `interval_frames` | number | 否 | — | Multi-frame: frames to advance between captures (default 1). |
| `interval_ms` | number | 否 | — | Multi-frame: wall-clock milliseconds between captures (cannot combine with frame stepping). |
| `step_frames` | number | 否 | — | Multi-frame: advance this many game frames before the first capture and pause for deterministic stepping. |
| `delay_frames` | number | 否 | — | Multi-frame: wait this many frames before the first capture without pausing. |
| `layout` | string | 否 | `frames` `sheet` | Multi-frame layout: frames (individual files, default) or sheet (contact sheet PNG). |
| `columns` | number | 否 | — | Sheet columns (1-8). |
| `compare` | boolean | 否 | — | Multi-frame: compare first and last frame and return comparison. |
| `project_path` | string | 否 | — | Godot project path to start when no game is running (default: session workspace if it holds project.godot; relative values resolve against it) |

#### `godot_run_sequence`

声明超时 `timeoutMs: 300000` ms（仅供声明/外层参考，超时预算主要由参数与运行时装订逻辑决定）；前置游戏检查：`是（runtime: true）`；顶层必填：`steps`

**描述（原样）**：

> Run a scripted automation / regression sequence inside the running game in ONE tool call. steps is an ordered array of step objects (one kind per step): {"key":"Space"} / {"key_hold":"D"} / {"key_release":"D"} (key is a one-frame tap; optional route:"input"|"viewport" on key only); {"action":"jump","pressed":true|false}; {"wait_frames":30} / {"wait_physics_frames":10} / {"wait_ms":500} / {"wait_seconds":0.5}; {"wait_until":"<GDScript expr>","timeout_frames":120}; {"eval":"return ...","store":"name"} (same wrapper rules as eval, result stored in vars[name] and usable directly by name in later assert/wait_until expressions, e.g. {"assert":"hp > 0"}); {"assert":"destroyed_panels >= 5","base_path":"/root/Main","message":"..."} (GDScript expression evaluated against current_scene unless base_path; also works at any point, not only at the end; missing methods/properties are reported with their names and available_methods/available_properties); {"click":"/root/Main/Button"} or {"click":{"x":100,"y":200}}; {"capture":true} / {"capture_frames":[10,30,60]} (images saved under save_dir as <prefix>_s<step>_f<offset>.<ext>; frame offsets are relative to that step; while paused these advance exact frames); {"check_errors":true} (the plugin scans game stdout/stderr captured during the whole sequence and passes only when there are no script/engine errors); {"command":"ui","params":{"action":"click","text":"Fire"}} runs any other godot_command command (except batch/run_sequence) inline and reports its full result (works for ui, state, wait_for, pause_game, step_frames, clip, profile, screenshot, etc.). Reply returns {success, steps, assertions, captures, vars, errors, perf_start, perf_end, elapsed_ms} plus assertions totals, observed error counts, and check_errors verdict when requested; assertion failures/step errors make success:false but do not stop the sequence unless stop_on_fail:true. save_dir is required when any capture step is used. attach:"last" (default) attaches the last capture as an inline image block; "none" skips it. A non-zero elapsed is measured in the game; long waits/captures are covered by automatic timeout inference (override with timeout_ms).

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `steps` | array<object（任意键值）> | 是 | — | Ordered test steps; see the tool description for every step kind and its keys. |
| `save_dir` | string | 否 | — | Directory for capture steps: absolute OS path or user:// path (created if missing). Required when steps contain capture or capture_frames. |
| `prefix` | string | 否 | — | File name prefix for captures (default "seq"); files are <prefix>_s<step>_f<offset>.<ext>. |
| `format` | string | 否 | `jpg` `jpeg` `png` | Capture format (default "jpg", quality 85 for speed). |
| `quality` | number | 否 | — | JPEG quality 1-100 for captures. |
| `width` | number | 否 | — | Resize captured images to this width. |
| `height` | number | 否 | — | Resize captured images to this height. |
| `scale` | number | 否 | — | Resize captures by this factor (e.g. 0.5). |
| `region` | object（任意键值） | 否 | — | Crop captures to {x, y, width, height} in viewport pixels. |
| `stop_on_fail` | boolean | 否 | — | Default false: keep running remaining steps after a failed assertion/step so the whole report is collected. true aborts at the first failure. |
| `attach` | string | 否 | `last` `none` | Default "last": attach the last successful capture as an inline image block (when the host supports attachments). "none" returns paths only. |
| `timeout_ms` | number | 否 | — | Override the automatic socket timeout (default: estimated from waits/frames + 15s). |
| `project_path` | string | 否 | — | Godot project path to start when no game is running (default: session workspace if it holds project.godot). |

#### `godot_profile`

声明超时 `timeoutMs: 120000` ms（仅供声明/外层参考，超时预算主要由参数与运行时装订逻辑决定）；前置游戏检查：`是（runtime: true）`；顶层必填：`action`

**描述（原样）**：

> Collect per-frame performance statistics from the running game (in-engine sampling, not socket polling). action is required: "start" clears old samples and begins sampling (interval_frames default 1; max_samples default 18000; events:true also records a timeline of commands, watched await_signal hits and clip triggers); "mark" adds a named event (label) to that timeline while sampling; "stop" ends sampling and returns summary {frames, duration_ms, avg_fps, min_fps, max_fps, fps_1pct_low, fps_0p1pct_low, threshold_ms, slow_frames, frame_ms{avg,median,p95,p99,max}, cpu_process_ms{avg,max}, physics_ms{avg,max}, memory_static_bytes{start,end,delta,peak}, objects/nodes/orphan_nodes{start,end,delta}, draw_calls{avg,max}, primitives{avg,max}, video_mem_bytes{start,end,delta}} plus slowest_frames (threshold_ms default 33.333; top or top_slowest count default 10), events/event_count when present; pass save_path (".json" or ".csv", extension or output_format picks format, missing directories created) to write the full per-frame series (events included); include_series:true also returns it in series; snapshot:"name" stores this summary as a named baseline (last 8); compare_to:"name" adds delta against a compatible baseline; "status" gives active/samples/elapsed_ms; "reset" stops and clears. 1% / 0.1% lows average the slowest 1% / 0.1% frames (at least one frame). action "sample" runs one-shot sampling (start, wait duration_ms or frames, stop) and accepts warmup_frames.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `action` | string | 是 | `start` `stop` `status` `reset` `mark` `sample` | start sampling, stop + report, status, reset, mark a timeline event, or sample (one-shot: start, wait duration_ms or frames, stop + report). |
| `label` | string | 否 | — | For action "mark": event label (max 96 chars). |
| `events` | boolean | 否 | — | For action "start": record command/signal/clip events on the timeline (default false). |
| `snapshot` | string | 否 | — | For action "stop": store this report as a named baseline for later compare_to (max 96 chars, last 8 kept). |
| `compare_to` | string | 否 | — | For action "stop": compare against a named baseline and return delta (same render mode required). |
| `threshold_ms` | number | 否 | — | For action "stop": slow-frame threshold in ms (default 33.333). |
| `top` | number | 否 | — | For action "stop": number of slowest frames to list (alias of top_slowest, default 10, max 100). |
| `save_path` | string | 否 | — | For action "stop": absolute OS path or user:// path to write the full report (.json with summary+slowest+events+samples, or .csv per-frame rows). |
| `output_format` | string | 否 | `json` `csv` | Explicit save format (otherwise inferred from save_path extension; default json). |
| `include_series` | boolean | 否 | — | Include the full per-frame sample array in the stop reply (default false; still written to save_path). |
| `interval_frames` | number | 否 | — | For action "start": sample every N frames (default 1; 1 is required for accurate 1% lows). |
| `duration_ms` | number | 否 | — | For action "sample": wall-clock sampling duration in ms (default 1000, max 45000). |
| `frames` | number | 否 | — | For action "sample": sample this many frames instead of duration_ms. |
| `warmup_frames` | number | 否 | — | For action "sample": frames to wait before sampling starts (0..1200). |
| `max_samples` | number | 否 | — | For action "start": stop sampling automatically after this many samples (default 18000). |
| `top_slowest` | number | 否 | — | For action "stop": how many slowest frames to list (default 10, max 100). |
| `timeout_ms` | number | 否 | — | Socket timeout override (default 30000). |
| `project_path` | string | 否 | — | Godot project path to start when no game is running. |

### 2.4 无头批处理、静态操作与脚本校验（3 个）

来源：`plugin/tools/headless.mjs`

#### `godot_run_headless`

声明超时 `timeoutMs: 130000` ms（仅供声明/外层参考，超时预算主要由参数与运行时装订逻辑决定）；前置游戏检查：`否`；顶层必填：无（全部参数可选）

**描述（原样）**：

> Run the project, a scene or a test script headlessly as a NON-INTERACTIVE batch: `godot --headless --path <project> [--quit-after N] [--script <script.gd>]`, spawned through the unconfined subprocess service so user:// writes never hit the file sandbox (a shell-launched headless Godot dies with signal 11). AUTO-IMPORT: on a new project whose .godot/imported is missing or empty but which contains importable assets (PNG/GLB/audio/fonts/...), this automatically runs `godot --headless --path <project> --import` once before the run, so textures load instead of failing with missing .ctex; the reply then carries auto_imported:true and auto_import {reason, success}. Pass auto_import:false to skip that step. Relative project_path values (including ".") resolve against the workspace root before spawning, so res:// scripts are found. IMPORTANT: pass quit_after, or make the script call get_tree().quit() - otherwise a headless scene loops forever and this tool kills it on timeout. Returns stdout, stderr, exit code, and a sandbox-crash diagnosis when applicable.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `project_path` | string | 否 | — | Godot project path (default: current session workspace; relative values resolve against it) |
| `scene` | string | 否 | — | Optional scene to run relative to the project, e.g. scenes/main/main_menu.tscn |
| `script` | string | 否 | — | Optional GDScript (project-relative; with or without res:// prefix) to run instead of the project, e.g. tests/run_logic.gd. The script must call get_tree().quit() when done. |
| `quit_after` | number | 否 | — | Forward `--quit-after N` to Godot: quit after N frames (Godot 4.x). Use this for a bounded main-loop smoke test. |
| `auto_import` | boolean | 否 | — | Default true: when .godot/imported is missing/empty and the project has importable assets, run godot --headless --import first. Set false to skip the automatic import. |
| `timeout_ms` | number | 否 | — | How long to wait for the run before killing it (default 30000). |
| `godot_path` | string | 否 | — | Godot executable. Default: the godotPath setting, then the godot command on PATH. |

#### `godot_headless_op`

声明超时 `timeoutMs: 120000` ms（仅供声明/外层参考，超时预算主要由参数与运行时装订逻辑决定）；前置游戏检查：`否`；顶层必填：`operation`

**描述（原样）**：

> Run a headless Godot static operation (no running game needed): spawns `godot --headless --path <project> --script godot_operations.gd <operation> <paramsJson>`. Operations: create_scene, add_node, load_sprite, export_mesh_library, save_scene, get_uid, resave_resources, read_scene (parse a .tscn to JSON), modify_node, remove_node, attach_script, create_resource, manage_resource, manage_scene_signals, manage_theme_resource, manage_scene_structure. Also import_resources: runs `godot --headless --path <project> --import` so new PNG/GLB/audio files get their .import entries and become loadable by load_sprite / create_resource (run it after adding raw assets). AUTO-IMPORT: any other operation first checks whether .godot/imported is missing/empty while importable assets exist and, if so, runs --import automatically before the operation (reply carries auto_imported:true); pass auto_import:false to skip. Relative project_path values resolve against the workspace root.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `operation` | string | 是 | `import_resources` `create_scene` `add_node` `load_sprite` `export_mesh_library` `save_scene` `get_uid` `resave_resources` `read_scene` `modify_node` `remove_node` `attach_script` `create_resource` `manage_resource` `manage_scene_signals` `manage_theme_resource` `manage_scene_structure` | Operation to run |
| `params` | object（任意键值） | 否 | — | Operation parameters (project-relative paths; see godot_operations.gd) |
| `project_path` | string | 否 | — | Godot project path (default: current session workspace; relative values resolve against it) |
| `godot_path` | string | 否 | — | Godot executable (default: the godotPath setting, then the godot command on PATH) |
| `ops_script` | string | 否 | — | Override path to godot_operations.gd |
| `auto_import` | boolean | 否 | — | Default true: auto-run --import before non-import operations when .godot/imported is missing/empty and the project has importable assets. |

#### `godot_validate_script`

声明超时 `timeoutMs: 60000` ms（仅供声明/外层参考，超时预算主要由参数与运行时装订逻辑决定）；前置游戏检查：`否`；顶层必填：`script_path`

**描述（原样）**：

> Compile-check one GDScript file the way the engine does, with project autoloads visible: `godot --headless --path <project> --script validate_script.gd <res://path>`. It catches what a compile pass can catch - parse errors, unresolved identifiers, typed-assignment mistakes, Variant-inference warnings that are promoted to errors, and broken extends/preload paths. It compiles without running, so failures that need a live scene tree (null instance, wrong node path, bad signal arguments, wrong Variant at runtime) are not in scope - use godot_run_headless --script for those. Returns { valid, script_path, error_count, errors: [{message, file, line}] }, plus project_file_error when project.godot itself failed to parse (that alone makes every autoload identifier look undeclared - cascading:true) and engine_errors for engine-level noise.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `script_path` | string | 是 | — | GDScript path relative to project, e.g. scripts/player.gd |
| `project_path` | string | 否 | — | Godot project path (default: current session workspace; relative values resolve against it) |
| `godot_path` | string | 否 | — | Godot executable (default: the godotPath setting, then the godot command on PATH) |
| `validate_script` | string | 否 | — | Override path to validate_script.gd |
| `auto_import` | boolean | 否 | — | Default true: auto-run --import first when .godot/imported is missing/empty and the project has importable assets. |

### 2.5 工程文件操作与导出（1 个）

来源：`plugin/tools/project.mjs`

#### `godot_project_op`

声明超时 `timeoutMs: 130000` ms（仅供声明/外层参考，超时预算主要由参数与运行时装订逻辑决定）；前置游戏检查：`否`；顶层必填：`operation`

**描述（原样）**：

> One entry point for Godot project-file work; `operation` selects the branch and `params` carries that branch's keys (unknown keys are rejected, not ignored). Relative project_path values (including ".") resolve against the workspace root. create_project {project_name, directory?, dotnet?, features?} scaffolds a new project; when project_path is omitted it creates a new subfolder named after project_name under the workspace (e.g. Neon Shaker -> neon_shaker/) unless directory gives another relative subfolder, and returns the final project_path; pass project_path explicitly to target that exact folder. features accepts an array, a comma string or a raw PackedStringArray(...) and always lands as a valid non-empty value (the engine version is read from the real Godot binary, never hardcoded). create_script {script_path, extends?, class_name?, methods?, source?} writes a GDScript file from a template or explicit source. Every project.godot write is checked first and refused if Godot could not parse it. set_setting {section, key, value, value_type?} writes one project.godot key, creating the section when missing; value_type is auto|raw|string|bool|int|float|string_array|vector2i. manage_autoloads {action: list|add|remove, name?, script_path?, enabled?} edits autoload singletons. manage_input_map {action: list|add|remove, action_name?, key?, keycode?, deadzone?} edits input actions using Godot 4 physical_keycode. manage_export_presets {action: list|add|remove, name?, platform?, runnable?} edits export_presets.cfg. export {preset_name, output_path, debug?, godot_path?} runs the headless export.

| 参数 | 类型 | 必填 | 枚举值 | 说明 |
| --- | --- | --- | --- | --- |
| `operation` | string | 是 | `create_project` `create_script` `set_setting` `manage_autoloads` `manage_input_map` `manage_export_presets` `export` | Branch to run |
| `params` | object（任意键值） | 否 | — | Keys accepted by that operation (see the description) |
| `project_path` | string | 否 | — | Godot project path (default: current session workspace; relative values resolve against the workspace root) |

---

## 3. godot_command 游戏内命令参考（TCP / Protocol 9）

当前 `command-spec.json` 收录 **126** 个游戏内命令（含内部身份探测 `get_instance_info`）。

### 3.1 两条调用路径的区别

- **经 DSH `godot_command` 工具**：顶层参数为 `command`（单条字符串）、`commands`（批量数组，最多 64 条，对应 TCP `batch` 命令）或 `command: "test"`（Node 侧测试计划模式）。游戏命令自身的参数**必须放在 `params` 对象内**；`project_path`、`timeout_ms`、`detail`、`results`、`keep_indices`、`page`、`max_chars` 由插件工具层消费，不会作为游戏命令参数下发（`timeout_ms` 参与超时预算计算）。插件层还会做输出分页缓存（`page`/`cursor`）、截断（`max_chars`）、日志诊断附加（`parse_error` / `runtime_error` / `debugger_trace` 等）与结果整形。
- **直连 TCP（外部 Agent 不经 DSH）**：只发送 `{"command": "<name>", "params": {...}, "id": <n>}\n`。服务端**不做** `page`/`max_chars` 分页与截断，也不做 Node 侧的测试计划运行器（`command: "test"` 在纯 TCP 分发表中没有独立服务端分支；Node 测试计划请通过 DSH `godot_command` 调用，或自行实现测试循环发送 `run_sequence` / `eval` / `assert`）。可用 TCP 命令白名单见 `plugin/lib/constants.mjs` 的 `COMMANDS` 或下方一览。

### 3.2 通用值类型编码

| 场景 | 编码规则 |
| --- | --- |
| 请求基础结构 | `{"command": string, "params": object, "id": number\|string\|null}`，UTF-8 JSON 单行 + `\n` |
| 响应结构 | 单行 JSON 对象 + `\n`；顶层带 `id`（回显请求 `id`，非法 JSON / 非对象回包可能无 `id`）；成功一般含 `success: true`，失败含 `error` 字符串 |
| 64 位整数 | 输出：超出 ±(2^53-1) 的 `int` 编码为十进制字符串；输入：传 `{"$int64": "十进制字符串"}` 由 `_wire_decode` 还原为 Godot `int` |
| 向量/变换等返回值（`_variant_to_json`） | `Vector2`/`Vector2i`→`{x,y}`，`Vector3`/`Vector3i`→`{x,y,z}`，`Color`→`{r,g,b,a}`，`Quaternion`→`{x,y,z,w}`，`Rect2`/`AABB`→`{position,size}`，`Basis`→`{x,y,z}`（三个轴向量），`Transform2D`→`{x,y,origin}`，`Transform3D`→`{basis,origin}`，Packed 数组→JSON 数组，`NodePath`/`StringName`→字符串；其他未特化 Variant 回退为字符串描述 |
| 向量/颜色等写入值（`_json_to_variant` / `set_property`） | `set_property` 先按节点属性的 Godot 类型自动转换（无需 `type_hint`）；字典自动识别 `{x,y}`、`{x,y,z}`、`{r,g,b[,a]}`、`{position,size}`、`{basis,origin}` 等结构；`type_hint` 大小写不敏感，支持 `int`/`float`/`string`/`bool`/`Vector2`/`Vector2i`/`Vector3`/`Vector3i`/`Color`/`Quaternion`/`Rect2`/`AABB`/`Basis`/`Transform2D`/`Transform3D`；`type_hint` 非 String 且字符串以 `{`/`[` 开头时会先按 JSON 解析 |
| `color` 专用参数（`_parse_color_param`） | 接受 `{r,g,b,a?}`（0..1 浮点）、`[r,g,b]` 或 `[r,g,b,a]` 数组、`"#rrggbb"` / `"rrggbb"` / 8 位 hex 字符串；`null` 默认红色 `(1,0,0,1)` |
| 未知 `params` 键 | 服务端忽略该键并继续用默认值执行，但响应附带 `warnings`（列出未知键）与 `accepted_keys`（该命令在 `PARAM_SETS` 中声明的全部合法键） |

### 3.3 命令一览（126 条）

| 命令 | 实现模块 | 顶层读取键数 | action 分支 |
| --- | --- | --- | --- |
| [`3d_effects`](#3d_effects) | `19_render_env.gd` | 4 | — |
| [`add_collision`](#add_collision) | `07_physics_mesh.gd` | 16 | — |
| [`animation_control`](#animation_control) | `06_animation.gd` | 5 | `seek` `queue` `set_speed` `stop` `get_info` |
| [`animation_tree`](#animation_tree) | `06_animation.gd` | 5 | `travel` `set_param` `get_state` |
| [`audio_bus`](#audio_bus) | `08_audio_media.gd` | 4 | — |
| [`audio_bus_layout`](#audio_bus_layout) | `08_audio_media.gd` | 3 | `list` `add` `remove` `set_send` |
| [`audio_effect`](#audio_effect) | `08_audio_media.gd` | 6 | `list` `add` `remove` `configure` |
| [`audio_play`](#audio_play) | `08_audio_media.gd` | 7 | `play` `stop` `pause` `resume` |
| [`audio_spatial`](#audio_spatial) | `08_audio_media.gd` | 5 | `get_info` |
| [`await_signal`](#await_signal) | `13_freeze_frames_signals.gd` | 5 | — |
| [`await_signal_poll`](#await_signal_poll) | `13_freeze_frames_signals.gd` | 1 | — |
| [`batch`](#batch) | `20_dispatch_sequence.gd` | 1 | — |
| [`bone_pose`](#bone_pose) | `06_animation.gd` | 5 | `list` `get` `set` |
| [`call_method`](#call_method) | `18_scene_nodes.gd` | 3 | — |
| [`camera_attributes`](#camera_attributes) | `19_render_env.gd` | 5 | `get` |
| [`canvas`](#canvas) | `19_render_env.gd` | 8 | `create_layer` `create_modulate` `configure` |
| [`canvas_draw`](#canvas_draw) | `19_render_env.gd` | 3 | `clear` |
| [`capture_on_event`](#capture_on_event) | `17_event_capture.gd` | 18 | — |
| [`capture_on_event_poll`](#capture_on_event_poll) | `17_event_capture.gd` | 3 | — |
| [`capture_sequence`](#capture_sequence) | `16_capture_seq.gd` | 21 | — |
| [`change_scene`](#change_scene) | `18_scene_nodes.gd` | 1 | — |
| [`click`](#click) | `14_input_keys.gd` | 5 | — |
| [`clip`](#clip) | `12_clip.gd` | 15 | `status` `cancel` `trigger` `arm` `save` |
| [`connect_signal`](#connect_signal) | `13_freeze_frames_signals.gd` | 4 | — |
| [`create_animation`](#create_animation) | `06_animation.gd` | 6 | — |
| [`create_joint`](#create_joint) | `07_physics_mesh.gd` | 10 | — |
| [`create_timer`](#create_timer) | `18_scene_nodes.gd` | 5 | — |
| [`csg`](#csg) | `07_physics_mesh.gd` | 9 | `create` `configure` |
| [`debug_draw`](#debug_draw) | `19_render_env.gd` | 8 | `line` `sphere` `box` `clear` |
| [`disconnect_signal`](#disconnect_signal) | `13_freeze_frames_signals.gd` | 4 | — |
| [`emit_signal`](#emit_signal) | `13_freeze_frames_signals.gd` | 3 | — |
| [`environment`](#environment) | `19_render_env.gd` | 19 | `get` `set` |
| [`eval`](#eval) | `15_eval_script.gd` | 1 | — |
| [`find_nodes_by_class`](#find_nodes_by_class) | `18_scene_nodes.gd` | 3 | — |
| [`gamepad`](#gamepad) | `14_input_keys.gd` | 4 | — |
| [`get_audio`](#get_audio) | `08_audio_media.gd` | 0 | — |
| [`get_camera`](#get_camera) | `19_render_env.gd` | 0 | — |
| [`get_instance_info`](#get_instance_info) | `11_profile.gd` | 0 | — |
| [`get_node_info`](#get_node_info) | `18_scene_nodes.gd` | 1 | — |
| [`get_nodes_in_group`](#get_nodes_in_group) | `18_scene_nodes.gd` | 1 | — |
| [`get_performance`](#get_performance) | `11_profile.gd` | 0 | — |
| [`get_property`](#get_property) | `18_scene_nodes.gd` | 2 | — |
| [`get_scene_tree`](#get_scene_tree) | `05_scene_tree.gd` | 17 | — |
| [`get_ui_elements`](#get_ui_elements) | `04_ui_controls.gd` | 0 | — |
| [`gi`](#gi) | `19_render_env.gd` | 4 | — |
| [`gridmap`](#gridmap) | `07_physics_mesh.gd` | 7 | `set_cell` `get_cell` `clear` `get_used` |
| [`http_request`](#http_request) | `09_system_net.gd` | 5 | — |
| [`input_action`](#input_action) | `14_input_keys.gd` | 4 | `set_strength` `add_action` `remove_action` `list` |
| [`input_state`](#input_state) | `14_input_keys.gd` | 4 | `query` `warp_mouse` `set_mouse_mode` |
| [`instantiate_scene`](#instantiate_scene) | `18_scene_nodes.gd` | 2 | — |
| [`key_hold`](#key_hold) | `14_input_keys.gd` | 2 | — |
| [`key_press`](#key_press) | `14_input_keys.gd` | 11 | — |
| [`key_release`](#key_release) | `14_input_keys.gd` | 2 | — |
| [`light_2d`](#light_2d) | `19_render_env.gd` | 7 | `create_point` `create_directional` `create_occluder` |
| [`light_3d`](#light_3d) | `19_render_env.gd` | 10 | `create` `configure` |
| [`list_signals`](#list_signals) | `13_freeze_frames_signals.gd` | 1 | — |
| [`locale`](#locale) | `09_system_net.gd` | 3 | `get` `set` `translate` |
| [`manage_group`](#manage_group) | `18_scene_nodes.gd` | 3 | `add` `remove` `get_groups` `list` `clear_group` |
| [`mesh_instance`](#mesh_instance) | `07_physics_mesh.gd` | 7 | — |
| [`mouse_drag`](#mouse_drag) | `14_input_keys.gd` | 6 | — |
| [`mouse_move`](#mouse_move) | `14_input_keys.gd` | 4 | — |
| [`multimesh`](#multimesh) | `07_physics_mesh.gd` | 8 | `create` `set_instance` `get_info` |
| [`multiplayer`](#multiplayer) | `09_system_net.gd` | 4 | `create_server` `create_client` `disconnect` `status` |
| [`navigate_path`](#navigate_path) | `07_physics_mesh.gd` | 3 | — |
| [`navigation_3d`](#navigation_3d) | `07_physics_mesh.gd` | 7 | `create` `bake` |
| [`os_info`](#os_info) | `09_system_net.gd` | 0 | — |
| [`parallax`](#parallax) | `19_render_env.gd` | 9 | `create_background` `add_layer` `configure` |
| [`path_2d`](#path_2d) | `07_physics_mesh.gd` | 6 | `create` `add_point` `get_points` |
| [`path_3d`](#path_3d) | `07_physics_mesh.gd` | 6 | `create` `add_point` `get_points` `set_points` |
| [`pause`](#pause) | `13_freeze_frames_signals.gd` | 9 | `inspect` `freeze` `thaw` `resume` `pause` |
| [`pause_game`](#pause_game) | `13_freeze_frames_signals.gd` | 9 | `inspect` `freeze` `thaw` `resume` `pause` |
| [`physics_2d`](#physics_2d) | `07_physics_mesh.gd` | 13 | `ray` `overlap` `point_query` `shape_query` |
| [`physics_3d`](#physics_3d) | `07_physics_mesh.gd` | 5 | `ray` `overlap` |
| [`physics_body`](#physics_body) | `07_physics_mesh.gd` | 11 | — |
| [`play_animation`](#play_animation) | `06_animation.gd` | 3 | `play` `stop` `pause` `get_list` |
| [`procedural_mesh`](#procedural_mesh) | `07_physics_mesh.gd` | 6 | — |
| [`process_mode`](#process_mode) | `18_scene_nodes.gd` | 2 | — |
| [`profile`](#profile) | `11_profile.gd` | 13 | `mark` `start` `stop` `status` `reset` |
| [`quit`](#quit) | `11_profile.gd` | 4 | — |
| [`raycast`](#raycast) | `07_physics_mesh.gd` | 3 | — |
| [`record_video`](#record_video) | `16_capture_seq.gd` | 11 | — |
| [`remove_node`](#remove_node) | `18_scene_nodes.gd` | 1 | — |
| [`render_settings`](#render_settings) | `19_render_env.gd` | 7 | `get` |
| [`reparent_node`](#reparent_node) | `18_scene_nodes.gd` | 3 | — |
| [`resource`](#resource) | `09_system_net.gd` | 4 | `load` `save` `exists` |
| [`rpc`](#rpc) | `09_system_net.gd` | 7 | `call` `configure` |
| [`run_sequence`](#run_sequence) | `20_dispatch_sequence.gd` | 10 | — |
| [`screenshot`](#screenshot) | `10_screenshot.gd` | 14 | — |
| [`script`](#script) | `15_eval_script.gd` | 3 | `get_source` `attach` `detach` |
| [`scroll`](#scroll) | `14_input_keys.gd` | 4 | — |
| [`serialize_state`](#serialize_state) | `18_scene_nodes.gd` | 4 | `save` `load` |
| [`set_camera`](#set_camera) | `19_render_env.gd` | 4 | — |
| [`set_particles`](#set_particles) | `07_physics_mesh.gd` | 17 | — |
| [`set_property`](#set_property) | `18_scene_nodes.gd` | 4 | — |
| [`set_shader_param`](#set_shader_param) | `19_render_env.gd` | 4 | — |
| [`shape_2d`](#shape_2d) | `07_physics_mesh.gd` | 4 | `add_point` `set_points` `clear` `get_points` |
| [`skeleton_ik`](#skeleton_ik) | `06_animation.gd` | 3 | `start` `stop` `set_target` |
| [`sky`](#sky) | `19_render_env.gd` | 6 | `create` |
| [`spawn_node`](#spawn_node) | `18_scene_nodes.gd` | 4 | — |
| [`state`](#state) | `02_state.gd` | 3 | `save` `diff` `restore` `list` `drop` |
| [`step`](#step) | `13_freeze_frames_signals.gd` | 4 | — |
| [`step_frames`](#step_frames) | `13_freeze_frames_signals.gd` | 4 | — |
| [`terrain`](#terrain) | `07_physics_mesh.gd` | 13 | `get_height` `modify` `paint` `create` |
| [`tilemap`](#tilemap) | `07_physics_mesh.gd` | 6 | `set_cells` `get_cell` `erase_cells` `get_used_cells` |
| [`time_scale`](#time_scale) | `18_scene_nodes.gd` | 2 | `set` |
| [`touch`](#touch) | `14_input_keys.gd` | 7 | `press` `release` `drag` |
| [`tween_property`](#tween_property) | `06_animation.gd` | 6 | — |
| [`ui`](#ui) | `03_ui_semantic.gd` | 12 | `list` `click` `set_text` `set_value` `toggle` `select` |
| [`ui_control`](#ui_control) | `04_ui_controls.gd` | 6 | `grab_focus` `release_focus` `configure` `get_info` |
| [`ui_item_list`](#ui_item_list) | `04_ui_controls.gd` | 4 | `get_items` `select` `add` `remove` `clear` |
| [`ui_menu`](#ui_menu) | `04_ui_controls.gd` | 6 | `get_items` `add` `remove` `set_checked` `clear` |
| [`ui_popup`](#ui_popup) | `04_ui_controls.gd` | 3 | `popup_centered` `popup` `hide` `get_info` |
| [`ui_range`](#ui_range) | `04_ui_controls.gd` | 7 | `get` |
| [`ui_regions`](#ui_regions) | `03_ui_semantic.gd` | 19 | `register` `update` `unregister` `clear` `list` `get` `click` |
| [`ui_tabs`](#ui_tabs) | `04_ui_controls.gd` | 4 | `get_tabs` `set_current` `set_title` |
| [`ui_text`](#ui_text) | `04_ui_controls.gd` | 3 | `get` `set` `append` `clear` `bbcode` |
| [`ui_theme`](#ui_theme) | `04_ui_controls.gd` | 2 | — |
| [`ui_tree`](#ui_tree) | `04_ui_controls.gd` | 4 | `get_items` `add` |
| [`video`](#video) | `08_audio_media.gd` | 9 | `play` `pause` `resume` `stop` `seek` `get_status` `create` |
| [`viewport`](#viewport) | `19_render_env.gd` | 8 | `create` `configure` `get` |
| [`wait`](#wait) | `18_scene_nodes.gd` | 4 | — |
| [`wait_for`](#wait_for) | `13_freeze_frames_signals.gd` | 16 | — |
| [`wait_frames`](#wait_frames) | `18_scene_nodes.gd` | 4 | — |
| [`websocket`](#websocket) | `09_system_net.gd` | 4 | `connect` `disconnect` `send` `status` |
| [`window`](#window) | `09_system_net.gd` | 8 | `get` |
| [`world_settings`](#world_settings) | `19_render_env.gd` | 3 | `set` |

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `3d_effects`

- **顶层参数键（`params`）**：`parent_path` `effect_type` `size` `name`

枚举值：

- `effect_type`：`reflection_probe` `decal` `fog_volume`

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `add_collision`

- **顶层参数键（`params`）**：`parent_path` `shape_type` `shape_params` `size_x` `size_y` `size_z` `radius` `height` `length` `disabled` `collision_layer` `collision_mask` `a_x` `a_y` `b_x` `b_y`

枚举值：

- `shape_type`：`box` `circle` `capsule` `segment`

### 06 · animation（动画播放、补间与动画树）

#### `animation_control`

- **顶层参数键（`params`）**：`node_path` `action` `position` `animation_name` `speed`

| action | 该 action 读取的键 |
| --- | --- |
| `seek` | `position` |
| `queue` | `animation_name` |
| `set_speed` | `speed` |
| `stop` | — |
| `get_info` | — |

#### `animation_tree`

- **顶层参数键（`params`）**：`node_path` `action` `state_name` `param_name` `param_value`

| action | 该 action 读取的键 |
| --- | --- |
| `travel` | `state_name` |
| `set_param` | `param_name` `param_value` |
| `get_state` | — |

### 08 · audio_media（音频总线、播放器、特效与视频）

#### `audio_bus`

- **顶层参数键（`params`）**：`bus_name` `volume` `mute` `solo`

#### `audio_bus_layout`

- **顶层参数键（`params`）**：`action` `bus_name` `send_to`

| action | 该 action 读取的键 |
| --- | --- |
| `list` | — |
| `add` | `bus_name` |
| `remove` | `bus_name` |
| `set_send` | `bus_name` `send_to` |

#### `audio_effect`

- **顶层参数键（`params`）**：`bus_name` `action` `effect_type` `index` `properties` `enabled`

| action | 该 action 读取的键 |
| --- | --- |
| `list` | — |
| `add` | `effect_type` |
| `remove` | `index` |
| `configure` | `index` `properties` `enabled` |

枚举值：

- `effect_type`：`reverb` `delay` `chorus` `eq` `compressor` `limiter`

#### `audio_play`

- **顶层参数键（`params`）**：`node_path` `action` `stream` `volume` `pitch` `bus` `from_position`

| action | 该 action 读取的键 |
| --- | --- |
| `play` | `from_position` |
| `stop` | — |
| `pause` | — |
| `resume` | — |

#### `audio_spatial`

- **顶层参数键（`params`）**：`node_path` `action` `max_distance` `unit_size` `max_db`

| action | 该 action 读取的键 |
| --- | --- |
| `get_info` | — |

### 13 · freeze_frames_signals（冻结/逐帧推进与信号等待）

#### `await_signal`

- **顶层参数键（`params`）**：`node_path` `signal_name` `timeout` `pause_on_emit` `freeze`

语义说明（`@note`）：

- Two-step: this call registers a listener and returns {pending, token}; send whatever triggers the signal, then poll with await_signal_poll. It does not block. Optional pause_on_emit:true pauses the tree the moment the signal fires (before any poll), so step_frames/capture_sequence can freeze that exact frame; add freeze:{root_path:...} (or node_paths/particles/tweens, requires pause_on_emit) to also mask PROCESS_MODE_ALWAYS/WHEN_PAUSED nodes. Poll returns freeze:{success, overrides, ...} with the pause result; release with pause_game action:"resume".

#### `await_signal_poll`

- **顶层参数键（`params`）**：`token`

### 20 · dispatch_sequence（命令分发、batch 与 run_sequence）

#### `batch`

- **顶层参数键（`params`）**：`commands`

语义说明（`@note`）：

- Runs each {command, params} item in order inside one request and returns {success, count, failed_count, failed_indices, results}; each result is that command's normal response plus its command name. The top-level success is false when any item has an error field or success:false (check failed_indices / failed_count instead of scanning every row); later items still run. Nested batch is rejected. Prefer commands=[...] on the godot_command tool, which calls this for you.

### 06 · animation（动画播放、补间与动画树）

#### `bone_pose`

- **顶层参数键（`params`）**：`node_path` `action` `position` `rotation` `scale`

| action | 该 action 读取的键 |
| --- | --- |
| `list` | — |
| `get` | — |
| `set` | `position` `rotation` `scale` |

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `call_method`

- **顶层参数键（`params`）**：`node_path` `method` `args`

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `camera_attributes`

- **顶层参数键（`params`）**：`action` `dof_blur_far` `dof_blur_near` `dof_blur_amount` `auto_exposure`

| action | 该 action 读取的键 |
| --- | --- |
| `get` | — |

#### `canvas`

- **顶层参数键（`params`）**：`action` `parent_path` `layer` `name` `color` `node_path` `offset` `visible`

| action | 该 action 读取的键 |
| --- | --- |
| `create_layer` | `parent_path` `layer` `name` |
| `create_modulate` | `parent_path` `color` `name` |
| `configure` | `node_path` `layer` `offset` `visible` `color` |

#### `canvas_draw`

- **顶层参数键（`params`）**：`action` `parent_path` `color`

| action | 该 action 读取的键 |
| --- | --- |
| `clear` | — |

### 17 · event_capture（条件/信号触发捕获）

#### `capture_on_event`

- **顶层参数键（`params`）**：`condition` `node_path` `signal_name` `save_dir` `prefix` `format` `quality` `width` `height` `scale` `region` `post_frames` `max_captures` `cooldown_frames` `timeout_frames` `timeout_seconds` `base_path` `physics`

语义说明（`@note`）：

- Register a watcher that saves screenshots automatically when something happens. Exactly ONE trigger: condition — a GDScript expression evaluated every frame (or every physics frame with physics:true) against current_scene (or base_path), e.g. "destroyed_panels >= 5"; it fires whenever the expression is truthy. OR node_path + signal_name — fires when that signal is emitted. Captures are written to save_dir (required; absolute OS path or user://): <prefix>_t<trigger>_f<offset>.<ext>. post_frames (default [0]) are frame offsets after the trigger at which to capture, e.g. [0, 2, 5]; max_captures (default 1) limits total triggers; cooldown_frames separates repeated condition triggers; timeout_frames / timeout_seconds stop watching after a limit. format/quality/width/height/scale/region work like screenshot (format defaults to jpg). Returns {token} immediately — poll capture_on_event_poll with that token (cancel:true stops it early).

#### `capture_on_event_poll`

- **顶层参数键（`params`）**：`token` `cancel` `remove`

语义说明（`@note`）：

- Poll or stop a capture_on_event watcher. token is required. Returns {active, done, reason, trigger_count, captures:[...], pending_writes, elapsed_ms}; cancel:true stops the watcher early; remove:true deletes it once done. Capture entries carry {path, resolved_path?, width, height, format, bytes?, error?, trigger, frame_offset, capture_index}.

### 16 · capture_seq（连续抓帧序列与联系表）

#### `capture_sequence`

- **顶层参数键（`params`）**：`frames` `count` `every` `interval` `save_dir` `sheet_path` `prefix` `format` `quality` `width` `height` `scale` `max_width` `max_height` `region` `step` `physics` `layout` `columns` `compare` `pixel_tolerance`

语义说明（`@note`）：

- Capture several exact frames in ONE call and save them to save_dir (absolute OS path or user://; created if missing). Give frames:[0, 2, 5, ...] (frame offsets to advance before each capture; 0 = the frame being rendered now) or count + every (or interval) to capture at every, 2*every, ... count*every. format defaults to "jpg" (quality 1-100, default 85) for speed; png also accepted; width/height/scale/region work like screenshot. When the tree is paused (or step:true) frames are advanced deterministically one by one (tree stays paused); otherwise real render frames are awaited. Captures return file paths only (no base64); files are written on worker threads so frame cadence is preserved.

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `change_scene`

- **顶层参数键（`params`）**：`scene_path`

### 14 · input_keys（键鼠、手柄、触控与输入动作注入）

#### `click`

- **顶层参数键（`params`）**：`x` `y` `button` `world_position` `node_path`

语义说明（`@note`）：

- x/y are viewport pixels. Omit both to pass node_path (a Control clicks its on-screen centre; a Node3D clicks its unprojected global_position) or world_position {x,y,z}; 3D screen coordinates drift with camera/window size, so prefer these over guessing. click sends a complete physical-style click across successive frames: press at the point, a held mouse-motion event with button_mask set (so paint/draw tools that react to mouse motion while the button is held see the click), then release; the release is flushed before the response. Use mouse_drag when you need real travel or several motion steps (steps = number of motion events between press and release); click always emits one zero-distance held motion.

### 12 · clip（滚动帧缓存事件短片 MJPEG AVI）

#### `clip`

- **顶层参数键（`params`）**：`action` `node_path` `signal_name` `pre_frames` `post_frames` `interval_frames` `prime` `timeout_ms` `max_width` `max_height` `region` `save_path` `fps` `wait_ms` `quality`

| action | 该 action 读取的键 |
| --- | --- |
| `status` | — |
| `cancel` | — |
| `trigger` | — |
| `arm` | — |
| `save` | — |

语义说明（`@note`）：

- Record frames AROUND an event as a silent MJPEG AVI (rendered modes only). action:"arm" starts a rolling buffer of pre_frames (0-48, default 8) frames, capturing every interval_frames (1-120, default 2); trigger it automatically with node_path + signal_name (both or neither) or manually with action:"trigger"; post_frames (1-48, default 12) frames are then kept; prime:true waits until the pre-buffer is filled before returning. max_width/max_height (default 320x360) downscale, region crops; timeout_ms (default 15000) bounds arming. Buffer needs first: action:"status" reports state/count/readbacks/peak_capture; action:"save" (save_path .avi absolute or user://, must not exist; fps default 30; quality 0.1-1 default 0.85) encodes JPEG frames and writes the AVI (audio:false), then clears the buffer; action:"cancel" drops the buffer. A readback costs frame time: avoid recording during performance baselines.

### 13 · freeze_frames_signals（冻结/逐帧推进与信号等待）

#### `connect_signal`

- **顶层参数键（`params`）**：`node_path` `signal_name` `target_path` `method`

### 06 · animation（动画播放、补间与动画树）

#### `create_animation`

- **顶层参数键（`params`）**：`node_path` `animation_name` `length` `loop_mode` `tracks` `library`

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `create_joint`

- **顶层参数键（`params`）**：`parent_path` `joint_type` `node_a_path` `node_b_path` `softness` `length` `rest_length` `stiffness` `damping` `initial_offset`

枚举值：

- `joint_type`：`pin_2d` `spring_2d` `groove_2d` `pin_3d` `hinge_3d` `cone_3d` `slider_3d`

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `create_timer`

- **顶层参数键（`params`）**：`parent_path` `wait_time` `one_shot` `autostart` `name`

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `csg`

- **顶层参数键（`params`）**：`action` `parent_path` `csg_type` `operation` `name` `size` `radius` `height` `node_path`

| action | 该 action 读取的键 |
| --- | --- |
| `create` | `parent_path` `csg_type` `operation` `name` `size` `radius` `height` |
| `configure` | `node_path` `operation` |

枚举值：

- `csg_type`：`box` `sphere` `cylinder` `mesh` `combiner`

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `debug_draw`

- **顶层参数键（`params`）**：`action` `color` `duration` `from` `to` `center` `radius` `size`

| action | 该 action 读取的键 |
| --- | --- |
| `line` | `from` `to` |
| `sphere` | `center` `radius` |
| `box` | `center` `size` |
| `clear` | — |

### 13 · freeze_frames_signals（冻结/逐帧推进与信号等待）

#### `disconnect_signal`

- **顶层参数键（`params`）**：`node_path` `signal_name` `target_path` `method`

#### `emit_signal`

- **顶层参数键（`params`）**：`node_path` `signal_name` `args`

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `environment`

- **顶层参数键（`params`）**：`action` `background_mode` `background_color` `ambient_light_color` `ambient_light_energy` `fog_enabled` `fog_density` `fog_light_color` `glow_enabled` `glow_intensity` `glow_bloom` `tonemap_mode` `ssao_enabled` `ssao_radius` `ssao_intensity` `ssr_enabled` `brightness` `contrast` `saturation`

| action | 该 action 读取的键 |
| --- | --- |
| `get` | — |
| `set` | `background_mode` `background_color` `ambient_light_color` `ambient_light_energy` `fog_enabled` `fog_density` `fog_light_color` `glow_enabled` `glow_intensity` `glow_bloom` `tonemap_mode` `ssao_enabled` `ssao_radius` `ssao_intensity` `ssr_enabled` `brightness` `contrast` `saturation` |

语义说明（`@note`）：

- action is required: get (read-only) or set (writes). Parameter keys are only applied under action=set; sending them with get returns the unchanged state.

### 15 · eval_script（运行时 GDScript eval 与脚本执行）

#### `eval`

- **顶层参数键（`params`）**：`code`

语义说明（`@note`）：

- Code is wrapped in `func _run():` — write `return <expr>` to get a value; a bare expression only yields null. Dictionary keys must be quoted: return {"need": 1}, not {need: 1}. Do not use `:=` on a Variant (dict.get(), array[i]): write `var x: Variant = ...` or plain `=`. Variables declared inside if/for/while are block-scoped. Space-only indentation is normalized to tabs automatically; genuinely mixed space+tab indentation is rejected. Single-line compound statements cannot contain `;` in eval: `if cond: return "a"; return b` puts BOTH returns inside the if body, so cond=false silently returns null — split the statements across lines or use a ternary `return "a" if cond else b` (the same applies to else/for/while). `$Path`, `self` and bare `get_node("...")` are resolved against current_scene (fallback /root); absolute `get_tree().root.get_node("/root/...")` also works. Runtime errors do not raise into eval; their backtrace appears in godot_get_debug_output (the plugin also attaches runtime_error when it captures it). Do not queue_free() a node while its _input/_process callback is still running — use call_deferred("queue_free") or free it afterward.

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `find_nodes_by_class`

- **顶层参数键（`params`）**：`class_name` `class` `root_path`

### 14 · input_keys（键鼠、手柄、触控与输入动作注入）

#### `gamepad`

- **顶层参数键（`params`）**：`type` `index` `value` `device`

### 08 · audio_media（音频总线、播放器、特效与视频）

#### `get_audio`

- **顶层参数键（`params`）**：—

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `get_camera`

- **顶层参数键（`params`）**：—

### 11 · profile（性能采样、实例身份与性能标记）

#### `get_instance_info`

- **顶层参数键（`params`）**：—

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `get_node_info`

- **顶层参数键（`params`）**：`node_path`

#### `get_nodes_in_group`

- **顶层参数键（`params`）**：`group`

### 11 · profile（性能采样、实例身份与性能标记）

#### `get_performance`

- **顶层参数键（`params`）**：—

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `get_property`

- **顶层参数键（`params`）**：`node_path` `property`

### 05 · scene_tree（场景树查询、快照与增量 diff）

#### `get_scene_tree`

- **顶层参数键（`params`）**：`root_path` `max_depth` `type_filter` `name_filter` `changes_only` `summary` `properties` `group` `path` `format` `limit` `offset` `snapshot` `compare_to` `diff_limit` `name` `type`

语义说明（`@note`）：

- Optional filters: root_path (absolute node path from /root, default /root), max_depth (0 = root only; omit or -1 = unlimited in tree mode, default 8 in compact mode), type_filter (class name or array of names; matches subclasses via is_class, e.g. "Control" includes Button), name_filter (case-insensitive substring; * and ? are wildcards), summary:true returns only structural stats {total_nodes, matched_nodes, max_depth_reached, by_type} instead of the tree, changes_only:true returns flat {changes:{added, removed, type_changed}} lists of {path, type} diffed against the previous get_scene_tree call for the same root_path (first call is the baseline: baseline:true and every node is listed under added) instead of the tree. With type_filter/name_filter, ancestors of matching nodes are kept and branches without a match are pruned; nodes cut off by max_depth carry children_truncated:<n>. COMPACT MODE (any of format/properties/group/path/limit/offset/snapshot/compare_to/diff_limit/name/type is present): returns paged rows instead of a nested tree: columns ["path","type", ...properties], rows[[path,type,prop values...]], limit (default 60, max 500), offset, truncated, next_offset. Filters: name (wildcard), type (is_class), group (is_in_group), path (wildcard over full path), plus type_filter/name_filter. properties (max 12) shows small values: strings cut at 180, arrays/dicts as "<Type N>", nodes as path, resources as path/class. format:"objects" maps rows into objects; format:"summary" replaces rows with {total, by_type}. snapshot:"name" stores a complete filtered page (max 8, oldest evicted); compare_to:"name" with identical filters returns diff:{counts, added, removed, changed:[{path, changes:{column:[old,new]}}], truncated} (diff_limit default 12) instead of rows.

### 04 · ui_controls（UI 元素、主题与控件族）

#### `get_ui_elements`

- **顶层参数键（`params`）**：—

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `gi`

- **顶层参数键（`params`）**：`parent_path` `gi_type` `size` `name`

枚举值：

- `gi_type`：`voxel_gi` `lightmap_gi`

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `gridmap`

- **顶层参数键（`params`）**：`node_path` `action` `x` `y` `z` `item` `orientation`

| action | 该 action 读取的键 |
| --- | --- |
| `set_cell` | `x` `y` `z` `item` `orientation` |
| `get_cell` | `x` `y` `z` |
| `clear` | — |
| `get_used` | — |

### 09 · system_net（HTTP/WebSocket/多实例 RPC/窗口/系统/信号）

#### `http_request`

- **顶层参数键（`params`）**：`url` `method` `timeout` `headers` `body`

语义说明（`@note`）：

- status_code 0 means no response arrived (refused, DNS failure, timeout) and success is false; HTTP 4xx/5xx still return a positive status_code and success true.

### 14 · input_keys（键鼠、手柄、触控与输入动作注入）

#### `input_action`

- **顶层参数键（`params`）**：`action` `action_name` `strength` `key`

| action | 该 action 读取的键 |
| --- | --- |
| `set_strength` | `action_name` `strength` |
| `add_action` | `action_name` `key` |
| `remove_action` | `action_name` |
| `list` | — |

#### `input_state`

- **顶层参数键（`params`）**：`action` `x` `y` `mouse_mode`

| action | 该 action 读取的键 |
| --- | --- |
| `query` | — |
| `warp_mouse` | `x` `y` |
| `set_mouse_mode` | `mouse_mode` |

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `instantiate_scene`

- **顶层参数键（`params`）**：`scene_path` `parent_path`

### 14 · input_keys（键鼠、手柄、触控与输入动作注入）

#### `key_hold`

- **顶层参数键（`params`）**：`action` `key`

#### `key_press`

- **顶层参数键（`params`）**：`action` `key` `pressed` `route` `keys` `actions` `hold_frames` `look` `look_space` `step` `frame_type`

语义说明（`@note`）：

- key taps the key for one frame and auto-releases it (note: one-frame tap). To hold a key (walking, sprinting), use action + pressed instead of key. If a UI or _unhandled_input handler ignores an injected key, try route:"viewport" (Viewport.push_input instead of Input.parse_input_event) or send the matching action, e.g. {action:"ui_cancel", pressed:true}. CHORD MODE (keys / actions / look): hold one or more keys and/or InputMap actions for hold_frames (1-600, default 1) and optionally move the mouse by a total look delta {x,y} spread across those frames — for FPS/first-person input. keys:["Shift","W"] (1-8) or actions:["move_forward"]; look_space:"screen" (default, screen pixels added to event.relative AND screen_relative) or "viewport". Everything is released automatically on the last frame; cannot be mixed with pressed/route. frame_type:"render" (default) or "physics". step:true advances a paused game deterministically and pauses again (requires/leaves the tree paused); when the tree is already paused and step is false the call is rejected. Keys/actions already held are rejected.

#### `key_release`

- **顶层参数键（`params`）**：`action` `key`

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `light_2d`

- **顶层参数键（`params`）**：`action` `parent_path` `color` `energy` `range` `name` `points`

| action | 该 action 读取的键 |
| --- | --- |
| `create_point` | `color` `energy` `range` `name` |
| `create_directional` | `color` `energy` `name` |
| `create_occluder` | `points` `name` |

#### `light_3d`

- **顶层参数键（`params`）**：`action` `parent_path` `light_type` `color` `energy` `shadows` `range` `spot_angle` `name` `node_path`

| action | 该 action 读取的键 |
| --- | --- |
| `create` | `parent_path` `light_type` `color` `energy` `shadows` `range` `spot_angle` `name` |
| `configure` | `node_path` `color` `energy` `shadows` |

枚举值：

- `light_type`：`directional` `omni` `spot`

### 13 · freeze_frames_signals（冻结/逐帧推进与信号等待）

#### `list_signals`

- **顶层参数键（`params`）**：`node_path`

### 09 · system_net（HTTP/WebSocket/多实例 RPC/窗口/系统/信号）

#### `locale`

- **顶层参数键（`params`）**：`action` `locale` `key`

| action | 该 action 读取的键 |
| --- | --- |
| `get` | — |
| `set` | `locale` |
| `translate` | `key` |

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `manage_group`

- **顶层参数键（`params`）**：`action` `group` `node_path`

| action | 该 action 读取的键 |
| --- | --- |
| `add` | — |
| `remove` | — |
| `get_groups` | — |
| `list` | — |
| `clear_group` | — |

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `mesh_instance`

- **顶层参数键（`params`）**：`parent_path` `mesh_type` `size` `radius` `height` `material` `name`

枚举值：

- `mesh_type`：`box` `sphere` `cylinder` `capsule` `plane` `quad`

### 14 · input_keys（键鼠、手柄、触控与输入动作注入）

#### `mouse_drag`

- **顶层参数键（`params`）**：`from_x` `from_y` `to_x` `to_y` `button` `steps`

#### `mouse_move`

- **顶层参数键（`params`）**：`x` `y` `relative_x` `relative_y`

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `multimesh`

- **顶层参数键（`params`）**：`action` `parent_path` `count` `mesh_type` `name` `node_path` `index` `transform`

| action | 该 action 读取的键 |
| --- | --- |
| `create` | `parent_path` `count` `mesh_type` `name` |
| `set_instance` | `node_path` `index` `transform` |
| `get_info` | `node_path` |

枚举值：

- `mesh_type`：`box` `sphere` `cylinder`

### 09 · system_net（HTTP/WebSocket/多实例 RPC/窗口/系统/信号）

#### `multiplayer`

- **顶层参数键（`params`）**：`action` `port` `max_clients` `address`

| action | 该 action 读取的键 |
| --- | --- |
| `create_server` | `port` `max_clients` |
| `create_client` | `address` `port` |
| `disconnect` | — |
| `status` | — |

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `navigate_path`

- **顶层参数键（`params`）**：`start` `end` `optimize`

#### `navigation_3d`

- **顶层参数键（`params`）**：`action` `parent_path` `cell_size` `agent_radius` `agent_height` `name` `node_path`

| action | 该 action 读取的键 |
| --- | --- |
| `create` | `parent_path` `cell_size` `agent_radius` `agent_height` `name` |
| `bake` | `node_path` |

语义说明（`@note`）：

- bake reports polygon_count and vertex_count; success is false when it produced an empty mesh (the region had no geometry to bake from).

### 09 · system_net（HTTP/WebSocket/多实例 RPC/窗口/系统/信号）

#### `os_info`

- **顶层参数键（`params`）**：—

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `parallax`

- **顶层参数键（`params`）**：`action` `parent_path` `name` `motion_scale` `motion_offset` `mirroring` `node_path` `scroll_offset` `scroll_base_offset`

| action | 该 action 读取的键 |
| --- | --- |
| `create_background` | `parent_path` `name` |
| `add_layer` | `parent_path` `motion_scale` `motion_offset` `mirroring` `name` |
| `configure` | `node_path` `scroll_offset` `scroll_base_offset` `motion_scale` `motion_offset` `mirroring` |

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `path_2d`

- **顶层参数键（`params`）**：`action` `parent_path` `name` `points` `node_path` `point`

| action | 该 action 读取的键 |
| --- | --- |
| `create` | `parent_path` `name` `points` |
| `add_point` | `node_path` `point` |
| `get_points` | `node_path` |

#### `path_3d`

- **顶层参数键（`params`）**：`action` `parent_path` `name` `points` `node_path` `point`

| action | 该 action 读取的键 |
| --- | --- |
| `create` | `parent_path` `name` `points` |
| `add_point` | `node_path` `point` |
| `get_points` | `node_path` |
| `set_points` | `node_path` `points` |

### 13 · freeze_frames_signals（冻结/逐帧推进与信号等待）

#### `pause`

- **顶层参数键（`params`）**：`paused` `action` `root_path` `node_paths` `particles` `tweens` `limit` `watch` `observe_frames`

| action | 该 action 读取的键 |
| --- | --- |
| `inspect` | — |
| `freeze` | — |
| `thaw` | — |
| `resume` | — |
| `pause` | — |

#### `pause_game`

- **顶层参数键（`params`）**：`paused` `action` `root_path` `node_paths` `particles` `tweens` `limit` `watch` `observe_frames`

| action | 该 action 读取的键 |
| --- | --- |
| `inspect` | — |
| `freeze` | — |
| `thaw` | — |
| `resume` | — |
| `pause` | — |

语义说明（`@note`）：

- Freeze or resume the SceneTree. paused:true/false still works; or pass action:"pause"|"resume". action:"inspect" lists nodes that still process while paused (PROCESS_MODE_ALWAYS/WHEN_PAUSED) with their callbacks and systems; optional watch:[{node_path, property}] over observe_frames records before/after values. action:"freeze" pauses globally AND temporarily masks ALWAYS/WHEN_PAUSED nodes inside root_path (or node_paths [...]); particles:true holds GPU particle speed_scale; tweens:true requires explicit root_path:"/root" and pauses scene tweens. step_frames/capture_sequence temporarily restore the original modes, then re-freeze. action:"thaw" restores the pause state from before freeze; action:"resume" releases freeze and unpauses. step_frames is the deterministic way to advance while paused.

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `physics_2d`

- **顶层参数键（`params`）**：`action` `from` `to` `collision_mask` `node_path` `position` `point` `collide_with_areas` `collide_with_bodies` `max_results` `shape_type` `size` `radius`

| action | 该 action 读取的键 |
| --- | --- |
| `ray` | `from` `to` `collision_mask` |
| `overlap` | `node_path` |
| `point_query` | `position` `point` `collide_with_areas` `collide_with_bodies` `collision_mask` `max_results` |
| `shape_query` | `shape_type` `size` `radius` `position` `collide_with_areas` `collide_with_bodies` `collision_mask` `max_results` |

#### `physics_3d`

- **顶层参数键（`params`）**：`action` `from` `to` `collision_mask` `node_path`

| action | 该 action 读取的键 |
| --- | --- |
| `ray` | `from` `to` `collision_mask` |
| `overlap` | `node_path` |

#### `physics_body`

- **顶层参数键（`params`）**：`node_path` `gravity_scale` `mass` `freeze` `sleeping` `linear_damp` `angular_damp` `linear_velocity` `angular_velocity` `friction` `bounce`

### 06 · animation（动画播放、补间与动画树）

#### `play_animation`

- **顶层参数键（`params`）**：`node_path` `action` `animation`

| action | 该 action 读取的键 |
| --- | --- |
| `play` | `animation` |
| `stop` | — |
| `pause` | — |
| `get_list` | — |

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `procedural_mesh`

- **顶层参数键（`params`）**：`parent_path` `vertices` `normals` `uvs` `indices` `name`

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `process_mode`

- **顶层参数键（`params`）**：`node_path` `mode`

### 11 · profile（性能采样、实例身份与性能标记）

#### `profile`

- **顶层参数键（`params`）**：`action` `label` `events` `snapshot` `compare_to` `threshold_ms` `top` `interval_frames` `max_samples` `save_path` `output_format` `include_series` `top_slowest`

| action | 该 action 读取的键 |
| --- | --- |
| `mark` | — |
| `start` | — |
| `stop` | — |
| `status` | — |
| `reset` | — |

语义说明（`@note`）：

- Sample per-frame performance. action is required: start — clear old samples and start sampling (interval_frames: sample every N frames, default 1; max_samples default 18000, auto-stops when reached; events:true records command/signal/clip timeline events alongside manual marks). stop — stop and return summary {frames, duration_ms, avg_fps, min_fps, max_fps, fps_1pct_low, fps_0p1pct_low, threshold_ms, slow_frames, frame_ms {avg, median, p95, p99, max}, cpu_process_ms {avg, max}, physics_ms {avg, max}, memory_static_bytes {start, end, delta, peak}, objects / nodes / orphan_nodes {start, end, delta}, draw_calls {avg, max}, primitives {avg, max}, video_mem_bytes {start, end, delta}} and slowest_frames (top_slowest or top, default 10). threshold_ms (default 33.333) marks frames slower than that (slow_frames count). Pass save_path (.json or .csv; extension or output_format selects format) to write the full per-frame series (includes events when present); include_series:true also returns series in the reply. snapshot:"name" stores this report as a named baseline (last 8 kept); compare_to:"name" adds delta:{baseline, avg_fps, fps_1pct_low, fps_0p1pct_low, frame_ms_p95, frame_ms_p99, frame_ms_max, ...} against a compatible baseline (same render mode). mark — record a timeline event with label while sampling (label max 96 chars; works even without events:true). status — {active, samples, elapsed_ms}. reset — stop and clear samples/events (named baselines stay). 1% / 0.1% lows are average FPS of the slowest 1% / 0.1% frames (at least one frame). CPU/frame times are real wall-clock frame intervals; per-frame engine work is in cpu_process_ms / physics_ms (GPU time is not exposed by the engine).

#### `quit`

- **顶层参数键（`params`）**：`graceful` `delay_frames` `fallback_frames` `exit_code`

语义说明（`@note`）：

- Ask the game to exit. graceful:true (default) propagates NOTIFICATION_WM_CLOSE_REQUEST to every node and emits Window.close_requested, so a game that handles close requests can release audio/resources and call quit itself; graceful:false calls get_tree().quit() immediately. delay_frames waits before asking (default 1 so the reply flushes). fallback_frames > 0 makes the server call get_tree().quit() itself if the game has not exited after that many frames; 0 leaves termination to the plugin grace timeout. The reply is sent BEFORE exit and carries snapshot (runtime_seconds, frames, avg_fps, fps, object_count, node_count, orphan_nodes, memory_static, draw_calls, primitives, paused, scene, window) for the exit report.

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `raycast`

- **顶层参数键（`params`）**：`from` `to` `collision_mask`

### 16 · capture_seq（连续抓帧序列与联系表）

#### `record_video`

- **顶层参数键（`params`）**：`frames` `save_dir` `prefix` `format` `quality` `width` `height` `scale` `region` `step` `list_files`

语义说明（`@note`）：

- Record every rendered frame (or stepped frame when paused / step:true) as an image sequence into save_dir. frames is the number of frames to record (1-100000). Saves <prefix>_00000.jpg... plus <prefix>_manifest.json listing every file, and returns manifest_path / first_path / last_path / avg_fps / avg_frame_ms (files list only with list_files:true). format defaults to "jpg" (quality default 85); width/height/scale/region work like screenshot. Frames are captured at the end of each rendered frame and encoded on worker threads. For a real AVI use godot_run_project movie_path (Godot --write-movie) instead.

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `remove_node`

- **顶层参数键（`params`）**：`node_path`

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `render_settings`

- **顶层参数键（`params`）**：`action` `msaa_2d` `msaa_3d` `fxaa` `taa` `scaling_mode` `scaling_scale`

| action | 该 action 读取的键 |
| --- | --- |
| `get` | — |

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `reparent_node`

- **顶层参数键（`params`）**：`node_path` `new_parent_path` `keep_global_transform`

### 09 · system_net（HTTP/WebSocket/多实例 RPC/窗口/系统/信号）

#### `resource`

- **顶层参数键（`params`）**：`action` `path` `node_path` `property`

| action | 该 action 读取的键 |
| --- | --- |
| `load` | — |
| `save` | `node_path` `property` |
| `exists` | — |

#### `rpc`

- **顶层参数键（`params`）**：`node_path` `action` `method` `args` `mode` `sync` `channel`

| action | 该 action 读取的键 |
| --- | --- |
| `call` | `args` |
| `configure` | `mode` `sync` `channel` |

### 20 · dispatch_sequence（命令分发、batch 与 run_sequence）

#### `run_sequence`

- **顶层参数键（`params`）**：`steps` `save_dir` `prefix` `format` `quality` `width` `height` `scale` `region` `stop_on_fail`

语义说明（`@note`）：

- Run a scripted automation sequence inside the game in ONE call. steps is an ordered array of step objects (one kind per step): {"key": "Space"} / {"key_hold": "D"} / {"key_release": "D"} — inject a key (key is a one-frame tap); optional route:"input"|"viewport" on key only {"action": "jump", "pressed": true|false} — press/release an InputMap action {"wait_frames": 30} / {"wait_physics_frames": 10} / {"wait_ms": 500} / {"wait_seconds": 0.5} {"wait_until": "<GDScript expr>", "timeout_frames": 120} — poll expression until truthy; times out as a failed step {"eval": "return ...", "store": "name"} — run GDScript (same wrapper rules as eval; store must be a valid identifier); stores result in vars[name], usable directly in later assert/wait_until expressions {"assert": "destroyed_panels >= 5", "base_path": "/root/Game", "message": "..."} — evaluate a GDScript expression (base = current_scene unless base_path) and record pass/fail with value; earlier eval `store` variables are available directly by name (e.g. {"assert": "hp > 0"}), and a missing method/property is reported as `method not found`/`property not found` with error_kind plus available_methods/available_properties {"click": "/root/Main/Button"} or {"click": {"x": 100, "y": 200}} — same parameters as click {"capture": true} / {"capture_frames": [10, 30, 60]} — save images into save_dir as <prefix>_s<step>_f<offset>.<ext>; capture_frames offsets are relative to that step; when the tree is paused they advance exact frames while staying paused {"check_errors": true} — the plugin verifies no script/engine errors were captured during the whole sequence Expressions run with current_scene as base, so scene script properties/methods (e.g. destroyed_panels) resolve directly; use get_node("/root/Game").x for autoloads or pass base_path. Assertion failures and step errors make success:false but do not stop the sequence unless stop_on_fail:true. Returns {success, steps, assertions, captures, vars, errors, perf_start, perf_end, elapsed_ms}.

### 10 · screenshot（截图、裁剪、像素探针与对比）

#### `screenshot`

- **顶层参数键（`params`）**：`save_path` `return_image` `format` `quality` `width` `height` `scale` `max_width` `max_height` `region` `async` `probes` `compare_to` `pixel_tolerance`

语义说明（`@note`）：

- Pass save_path (absolute OS path or user://) to have the game write the image and return its path; missing parent directories are created. The godot_screenshot tool now defaults to disk-only output: it fills in a save_path (under <workspace>/.godot-bridge/shots/ when omitted) and return_image:false, returning only { success, path, width, height, format, bytes } with no base64/inline image; pass return_image:true explicitly to read the saved file back and attach an inline image block (max_width/max_height bound that image). Raw command calls without save_path still come back as base64 in data; return_image:false suppresses base64 and tells the plugin not to read the file back for inline display (requires save_path) — use it when a screenshot only needs to exist on disk. format: "png" (default) or "jpg"/"jpeg"; quality: 1-100 for jpg; region: {x, y, width, height} crops; width/height resize (one side keeps aspect), or scale: 0.5 etc.; async (default true) encodes/writes on a worker thread so the game keeps rendering instead of stalling the main thread. Captures at the end of the current rendered frame (no extra frozen frame). probes:[{x,y},...] (max 24) reads RGBA8 pixels from the source viewport image BEFORE crop/resize and returns probes:[{x,y,rgba:[r,g,b,a]}]. compare_to:"C:/path/ref.png" compares this capture against an earlier PNG/JPG and returns comparison:{changed_pixels, changed_ratio, mean_channel_delta, max_channel_delta}; pixel_tolerance (0-255, default 0) is the per-channel threshold above which a pixel counts as changed. With region, a full-viewport reference of the same source size is cropped to the same rectangle automatically.

### 15 · eval_script（运行时 GDScript eval 与脚本执行）

#### `script`

- **顶层参数键（`params`）**：`node_path` `action` `source`

| action | 该 action 读取的键 |
| --- | --- |
| `get_source` | — |
| `attach` | `source` |
| `detach` | — |

### 14 · input_keys（键鼠、手柄、触控与输入动作注入）

#### `scroll`

- **顶层参数键（`params`）**：`x` `y` `direction` `amount`

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `serialize_state`

- **顶层参数键（`params`）**：`node_path` `action` `max_depth` `data`

| action | 该 action 读取的键 |
| --- | --- |
| `save` | — |
| `load` | `data` |

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `set_camera`

- **顶层参数键（`params`）**：`position` `rotation` `zoom` `fov`

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `set_particles`

- **顶层参数键（`params`）**：`node_path` `emitting` `amount` `lifetime` `one_shot` `speed_scale` `explosiveness` `randomness` `process_material` `direction` `spread` `gravity` `initial_velocity_min` `initial_velocity_max` `color` `scale_min` `scale_max`

语义说明（`@note`）：

- Works on GPUParticles2D/3D and CPUParticles2D/3D. Top-level emitting/amount/lifetime/one_shot/speed_scale/explosiveness/randomness apply to all four. Particle-shape keys (direction, spread, gravity, initial_velocity_min/max, color, scale_min/max) can be passed either inside process_material:{...} or at the top level; on GPUParticles they configure a ParticleProcessMaterial, on CPUParticles the same values are applied to the node's direct properties (scale_min/max map to scale_amount_min/max).

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `set_property`

- **顶层参数键（`params`）**：`node_path` `property` `value` `type_hint`

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `set_shader_param`

- **顶层参数键（`params`）**：`node_path` `param_name` `value` `type_hint`

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `shape_2d`

- **顶层参数键（`params`）**：`node_path` `action` `point` `points`

| action | 该 action 读取的键 |
| --- | --- |
| `add_point` | `point` |
| `set_points` | `points` |
| `clear` | — |
| `get_points` | — |

### 06 · animation（动画播放、补间与动画树）

#### `skeleton_ik`

- **顶层参数键（`params`）**：`node_path` `action` `target`

| action | 该 action 读取的键 |
| --- | --- |
| `start` | — |
| `stop` | — |
| `set_target` | `target` |

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `sky`

- **顶层参数键（`params`）**：`action` `sky_type` `top_color` `bottom_color` `ground_color` `sun_energy`

| action | 该 action 读取的键 |
| --- | --- |
| `create` | — |

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `spawn_node`

- **顶层参数键（`params`）**：`type` `name` `parent_path` `properties`

语义说明（`@note`）：

- Pass `name` for any node you will address later: omitting it lets Godot assign an auto-generated name (e.g. @CanvasLayer@11) that makes later node_path values long and brittle. `type` must be a Node class; `properties` is validated against the class's property list.

### 02 · state（属性快照、diff 与恢复）

#### `state`

- **顶层参数键（`params`）**：`action` `name` `watch`

| action | 该 action 读取的键 |
| --- | --- |
| `save` | — |
| `diff` | — |
| `restore` | — |
| `list` | — |
| `drop` | — |

语义说明（`@note`）：

- Save up to 24 explicit scalar/vector/color/transform properties of this game scene with action:"save", name and watch:[{node_path, property}]. action:"diff" or "restore" compares/applies against a named snapshot (last 8 kept); action:"list" lists names; action:"drop" removes one. Only the same scene instance, nodes and property types are restored; all targets are validated before the first write. Setters can have side effects; use while normally paused (thaw a deep freeze first). Does not roll back physics, RNG, network or files.

### 13 · freeze_frames_signals（冻结/逐帧推进与信号等待）

#### `step`

- **顶层参数键（`params`）**：`frames` `frame_type` `physics` `pause_after`

#### `step_frames`

- **顶层参数键（`params`）**：`frames` `frame_type` `physics` `pause_after`

语义说明（`@note`）：

- Advance an exact number of frames while frozen. frames defaults to 1; physics:true or frame_type:"physics" steps physics ticks instead of render frames. The tree is paused first and left paused afterwards (pause_after:false resumes instead); one render step temporarily restores freezes/modes for exactly the requested frames and re-freezes, so results are deterministic regardless of FPS/time_scale. If the game (or a pause_on_emit signal) pauses early, interrupted:true and frames is the completed count. Reply reports before/after frame counters and wall time, not a screenshot.

### 07 · physics_mesh（射线、刚体、网格与物理形状）

#### `terrain`

- **顶层参数键（`params`）**：`action` `parent_path` `width` `depth` `max_height` `height_data` `name` `node_path` `x` `z` `radius` `height_delta` `color`

| action | 该 action 读取的键 |
| --- | --- |
| `get_height` | `x` `z` |
| `modify` | `x` `z` `radius` `height_delta` |
| `paint` | `x` `z` `radius` `color` |
| `create` | `parent_path` `width` `depth` `max_height` `height_data` `name` |

#### `tilemap`

- **顶层参数键（`params`）**：`node_path` `action` `cells` `x` `y` `source_id`

| action | 该 action 读取的键 |
| --- | --- |
| `set_cells` | `cells` |
| `get_cell` | `x` `y` |
| `erase_cells` | `cells` |
| `get_used_cells` | `source_id` |

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `time_scale`

- **顶层参数键（`params`）**：`action` `time_scale`

| action | 该 action 读取的键 |
| --- | --- |
| `set` | `time_scale` |

### 14 · input_keys（键鼠、手柄、触控与输入动作注入）

#### `touch`

- **顶层参数键（`params`）**：`action` `x` `y` `index` `to_x` `to_y` `steps`

| action | 该 action 读取的键 |
| --- | --- |
| `press` | — |
| `release` | — |
| `drag` | `to_x` `to_y` `steps` |

### 06 · animation（动画播放、补间与动画树）

#### `tween_property`

- **顶层参数键（`params`）**：`node_path` `property` `final_value` `duration` `trans_type` `ease_type`

### 03 · ui_semantic（语义 UI 区域与标准控件操作）

#### `ui`

- **顶层参数键（`params`）**：`action` `root_path` `type` `name` `node_path` `text` `exact` `uv` `value` `visible_only` `interactive_only` `limit`

| action | 该 action 读取的键 |
| --- | --- |
| `list` | — |
| `click` | — |
| `set_text` | — |
| `set_value` | — |
| `toggle` | — |
| `select` | — |

语义说明（`@note`）：

- Find and operate standard Godot Controls semantically. action:"list" (default) lists controls under root_path (default /root), visible only unless visible_only:false; interactive_only:true narrows to actionable ones (limit default 30, max 80). Filter by text (label/button text; exact:false allows case-insensitive substring), name (wildcard, case-insensitive), type (class/subclass) or node_path. To activate a unique control: click (verifies Godot's actual hover target first), set_text (LineEdit/TextEdit, emits text_changed), set_value (Range, numeric), toggle (toggle BaseButton, bool), select (OptionButton: item label or 0-based index). The payload key for set_text/set_value/toggle/select is `value` (not `text`); `text` only selects the target control — e.g. {"action":"set_text","text":"NameBox","value":"Hero"} or {"action":"select","name":"LevelSelect","value":"Hard"}. For a custom-drawn HUD without per-widget nodes use action:"click" with uv:{x,y} in [0,1) of the visible viewport (no other selector) — it injects a real click at that point. Returns {success, control:{path,type,text,center,visible,disabled,interactable,value?,checked?,options?}} or {error, matches:[...]} with candidates when no unique control matched. Custom HUDs can also register semantic regions via ui_regions.

### 04 · ui_controls（UI 元素、主题与控件族）

#### `ui_control`

- **顶层参数键（`params`）**：`node_path` `action` `tooltip` `mouse_filter` `min_size` `anchor_preset`

| action | 该 action 读取的键 |
| --- | --- |
| `grab_focus` | — |
| `release_focus` | — |
| `configure` | `tooltip` `mouse_filter` `min_size` `anchor_preset` |
| `get_info` | — |

#### `ui_item_list`

- **顶层参数键（`params`）**：`node_path` `action` `index` `text`

| action | 该 action 读取的键 |
| --- | --- |
| `get_items` | — |
| `select` | `index` |
| `add` | `text` |
| `remove` | `index` |
| `clear` | — |

#### `ui_menu`

- **顶层参数键（`params`）**：`node_path` `action` `text` `id` `index` `checked`

| action | 该 action 读取的键 |
| --- | --- |
| `get_items` | — |
| `add` | `text` `id` |
| `remove` | `index` |
| `set_checked` | `index` `checked` |
| `clear` | — |

#### `ui_popup`

- **顶层参数键（`params`）**：`node_path` `action` `size`

| action | 该 action 读取的键 |
| --- | --- |
| `popup_centered` | `size` |
| `popup` | — |
| `hide` | — |
| `get_info` | — |

#### `ui_range`

- **顶层参数键（`params`）**：`node_path` `action` `value` `min_value` `max_value` `step` `color`

| action | 该 action 读取的键 |
| --- | --- |
| `get` | — |

### 03 · ui_semantic（语义 UI 区域与标准控件操作）

#### `ui_regions`

- **顶层参数键（`params`）**：`action` `id` `name` `label` `node_path` `method` `signal_name` `group` `rect` `x` `y` `width` `height` `state` `enabled` `visible` `include_hidden` `mode` `button`

| action | 该 action 读取的键 |
| --- | --- |
| `register` | `id` `name` `label` `node_path` `method` `signal_name` `group` `rect` `x` `y` `width` `height` `state` `enabled` `visible` |
| `update` | `id` `name` `label` `node_path` `method` `signal_name` `group` `rect` `x` `y` `width` `height` `state` `enabled` `visible` |
| `unregister` | `id` `name` |
| `clear` | — |
| `list` | `include_hidden` |
| `get` | `id` `name` |
| `click` | `id` `name` `mode` `button` |

语义说明（`@note`）：

- Semantic UI regions for custom-drawn HUDs (a single Control with custom drawing has no per-button node to target). Register regions from game code with get_node("/root/McpInteractionServer").register_ui_region({id, label, rect:{x,y,width,height}, state:{...}, enabled, visible, node_path, method, signal_name, group}) — updates to state/rect are reflected live. action is required: register — create or replace a region (id or name required; label, rect or x/y/width/height, state, enabled, visible, node_path, method, signal_name, group optional). Omit rect when node_path is a Control to resolve its on-screen rect live. update — change fields of an existing region (same keys as register). unregister — remove by id. clear — remove all. list — all regions (include_hidden default true; false omits visible:false). get — one region by id. click — activate a region by id. mode:"click" (default) injects a real mouse press+release at the region centre (custom _gui_input/_input handlers see it); mode:"invoke" calls node_path.method or emits node_path.signal_name (id, region). Any activation also emits the server signal ui_region_activated(id, region). Returns rect/center/rect_source.

### 04 · ui_controls（UI 元素、主题与控件族）

#### `ui_tabs`

- **顶层参数键（`params`）**：`node_path` `action` `index` `title`

| action | 该 action 读取的键 |
| --- | --- |
| `get_tabs` | — |
| `set_current` | `index` |
| `set_title` | `index` `title` |

#### `ui_text`

- **顶层参数键（`params`）**：`node_path` `action` `text`

| action | 该 action 读取的键 |
| --- | --- |
| `get` | — |
| `set` | `text` |
| `append` | `text` |
| `clear` | — |
| `bbcode` | `text` |

#### `ui_theme`

- **顶层参数键（`params`）**：`node_path` `overrides`

#### `ui_tree`

- **顶层参数键（`params`）**：`node_path` `action` `text` `column`

| action | 该 action 读取的键 |
| --- | --- |
| `get_items` | — |
| `add` | `text` `column` |

### 08 · audio_media（音频总线、播放器、特效与视频）

#### `video`

- **顶层参数键（`params`）**：`action` `parent_path` `video_path` `volume` `autoplay` `loop` `name` `node_path` `position`

| action | 该 action 读取的键 |
| --- | --- |
| `play` | — |
| `pause` | — |
| `resume` | — |
| `stop` | — |
| `seek` | `position` |
| `get_status` | — |
| `create` | `parent_path` `video_path` `volume` `autoplay` `loop` `name` |

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `viewport`

- **顶层参数键（`params`）**：`action` `parent_path` `width` `height` `transparent_bg` `msaa` `name` `node_path`

| action | 该 action 读取的键 |
| --- | --- |
| `create` | `parent_path` `width` `height` `transparent_bg` `msaa` `name` |
| `configure` | `node_path` `width` `height` `transparent_bg` `msaa` |
| `get` | `node_path` |

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `wait`

- **顶层参数键（`params`）**：`frames` `wait_frames` `frame_type` `physics`

语义说明（`@note`）：

- Wait N frames. `wait` accepts frames (or wait_frames); the command name `wait_frames` is an alias for `wait`, matching the run_sequence step name. frame_type:"physics" or physics:true waits physics frames instead of render frames.

### 13 · freeze_frames_signals（冻结/逐帧推进与信号等待）

#### `wait_for`

- **顶层参数键（`params`）**：`token` `node_path` `property` `timeout_ms` `frame_type` `stable_frames` `pause_on_match` `freeze` `exists` `op` `value` `path` `min` `max` `tolerance` `relative_tolerance`

语义说明（`@note`）：

- Blocks until a condition is met or timeout_ms (default 3000, max 105000) expires. Mode A: node_path exists (exists:false waits for deletion) or node_path + property + op + value. ops: eq (default), ne, gt, gte, lt, lte, between (min/max inclusive), contains (array item / dict key / substring), changed (different from the first observation), approx (tolerance default 0.000001 plus relative_tolerance). path selects a nested field: "stats.hits.0" or ["stats","hits",0]. stable_frames (default 1) requires N consecutive matching observations. frame_type:"physics" checks on physics frames. pause_on_match:true pauses the tree when matched; freeze:{root_path,...} also masks ALWAYS/when-paused nodes (requires pause_on_match). Mode B: token from await_signal waits for that signal (consumes the token); args are returned. On timeout returns {error, timed_out:true, value}. Checked immediately once, then once per frame.

### 18 · scene_nodes（属性读写、方法调用与节点增删改）

#### `wait_frames`

- **顶层参数键（`params`）**：`frames` `wait_frames` `frame_type` `physics`

### 09 · system_net（HTTP/WebSocket/多实例 RPC/窗口/系统/信号）

#### `websocket`

- **顶层参数键（`params`）**：`action` `url` `timeout` `message`

| action | 该 action 读取的键 |
| --- | --- |
| `connect` | `url` `timeout` |
| `disconnect` | — |
| `send` | `message` |
| `status` | — |

语义说明（`@note`）：

- connect succeeds only once the handshake reaches OPEN; on failure it returns connected:false plus the state.

#### `window`

- **顶层参数键（`params`）**：`action` `width` `height` `fullscreen` `borderless` `title` `position` `vsync`

| action | 该 action 读取的键 |
| --- | --- |
| `get` | — |

### 19 · render_env（相机、环境、灯光、画布、渲染设置）

#### `world_settings`

- **顶层参数键（`params`）**：`action` `gravity` `physics_fps`

| action | 该 action 读取的键 |
| --- | --- |
| `set` | `gravity` `physics_fps` |

---

## 4. 无头静态操作与工程文件分支

### 4.1 `godot_headless_op`（`plugin/godot_operations.gd`）

通过 `godot --headless --path <project> --script godot_operations.gd <operation> <paramsJson>` 拉起一次性 Godot 进程（不需要游戏在跑）。工具参数为 `operation`（必填，17 个枚举之一）、`params`（对象）、`project_path`、`godot_path`、`timeout_ms`。下表“读取的 `params` 键”由脚本函数体静态提取（无 `params.get` 字面量读取的项请结合实现确认）：

| operation | 脚本函数读取的 `params` 键 |
| --- | --- |
| `import_resources` | — |
| `create_scene` | `scene_path` `root_node_type` |
| `add_node` | `scene_path` `parent_node_path` `node_type` `node_name` `properties` |
| `load_sprite` | `scene_path` `texture_path` `node_path` |
| `export_mesh_library` | `scene_path` `output_path` `mesh_item_names` |
| `save_scene` | `scene_path` `new_path` |
| `get_uid` | `file_path` |
| `resave_resources` | `project_path` |
| `read_scene` | `scene_path` |
| `modify_node` | `scene_path` `node_path` `properties` |
| `remove_node` | `scene_path` `node_path` |
| `attach_script` | `scene_path` `script_path` `node_path` |
| `create_resource` | `resource_type` `resource_path` `properties` |
| `manage_resource` | `resource_path` `action` `properties` |
| `manage_scene_signals` | `scene_path` `action` `signal_name` `source_path` `target_path` `method` |
| `manage_theme_resource` | `resource_path` `action` `properties` |
| `manage_scene_structure` | `scene_path` `action` `node_path` `new_name` `new_parent_path` |

> 注：`import_resources` 不走 `godot_operations.gd` 的 `match operation` 分支，而是插件层直接执行 `godot --headless --path <project> --import`，让新增原始资源生成 `.import` 文件。

### 4.2 `godot_project_op` 分支与键白名单

`godot_project_op` 工具顶层参数为 `operation`（必填）、`params`（该分支的参数对象）、`project_path`（公共项目路径，可选；`create_project` 省略时在 workspace 下新建以 `project_name` 命名的子文件夹）。`params` 内部键按 `PROJECT_OP_KEYS` 严格白名单校验，**拼错的键直接报错并列出合法键**，不会像游戏 TCP 命令那样静默忽略：

| operation | `params` 允许的键 | 补充说明 |
| --- | --- | --- |
| `create_project` | `project_name` `dotnet` `features` `directory` | 参数键：`project_name`（必填语义见工具描述）、`directory?`（相对子目录）、`dotnet?`、`features?`（数组 / 逗号串 / `PackedStringArray(...)`，引擎版本读真实二进制）。写入前保证 `project.godot` 可被 Godot 解析。 |
| `create_script` | `script_path` `extends` `class_name` `methods` `source` | `script_path`（必填）、`extends`、`class_name`、`methods`、`source`（显式源码优先于模板生成）。 |
| `set_setting` | `section` `key` `value` `value_type` | `section`、`key`、`value`、`value_type`（`auto\|raw\|string\|bool\|int\|float\|string_array\|vector2i`）。缺 section 自动建段。 |
| `manage_autoloads` | `action` `name` `script_path` `enabled` | `action`（`list\|add\|remove`）、`name`、`script_path`、`enabled`。 |
| `manage_input_map` | `action` `action_name` `key` `keycode` `deadzone` | `action`（`list\|add\|remove`）、`action_name`、`key`、`keycode`、`deadzone`，写入 Godot 4 `physical_keycode`。 |
| `manage_export_presets` | `action` `name` `platform` `runnable` | `action`（`list\|add\|remove`）、`name`、`platform`、`runnable`，编辑 `export_presets.cfg`。 |
| `export` | `preset_name` `output_path` `debug` `godot_path` | `preset_name`、`output_path`、`debug?`、`godot_path?`，走无头导出（`godot_run_headless` 同级的子进程通道）。 |
