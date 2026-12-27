# 给其他 AI / Agent 的兼容接入说明

> 适用对象：想与本插件协作或兼容的其他 AI / Agent——包括 **Codex、Claude Code、Cursor、自研 Python/Node Agent、MCP 包装器、其他 DSH 插件作者**。
>
> 目标：让你在不破坏用户工程、不抢占连接、不杀错进程、不绕过宿主沙盒的前提下，稳定驱动 Godot 4.x。
>
> 版本与协议基准：插件 **`0.3.x`**（`0.3.0` 为模块化基线，`0.3.1` 修复参数 schema 兼容性，`0.3.2` 修复使用反馈并新增 `wait_frames` 别名，`0.3.3` 补齐 `click` 的按住 motion 事件、自动导入新项目资源、截图默认落盘只回轻量路径） · 游戏内桥协议 **`protocol: 9`** · DSH 基线 **`>=0.3.0-0 <0.4.0`**。

- 完整工具与命令参数表见 [API 参考](./api-reference.md)，仓库文件职责见 [文件文档](./file-structure.md)。
- 本文按接入路径分四章：**A. 在 DSH 中通过 `godot_*` 工具使用**（最省心） → **B. 外部 Agent 直连游戏内 TCP 桥（不经 DSH）** → **C. 在 DSH 内与其他插件/agent 并存互操作** → **D. 协议字段、类型编码与排错手册**。任何接入方式都建议先读第 D 章的“铁律”。

---

## 0. 一页速览（English quick contract for agents）

For agents that prefer English instructions, this block summarizes the non-negotiable rules:

- **Never launch Godot via a shell inside DSH** (`pwsh`/`bash`): DSH's file sandbox blocks `user://` log writes and Godot dies with `signal 11` (`diagnosis: "sandbox-crash"`). In DSH, always start through `godot_run_project` / `godot_run_headless` (backed by `ctx.subprocess`).
- **Outside DSH**, launch non-intrusively without editing `project.godot` or writing autoloads:
  `godot --path <project_dir> --script "<abs_path_to>/plugin/launch.gd"`, with env `GODOT_BRIDGE_PORT` (default `9090`) and optional `GODOT_BRIDGE_TOKEN`. Ready line on stdout: `GODOTTCP_READY <pid>`.
- **Wire protocol**: TCP `127.0.0.1:<port>`, UTF-8 **newline-delimited JSON** (`\n`). Request: `{"command": "...", "params": {...}, "id": 1}`. Response: one JSON line with echoed `id`.
- **Single client, single in-flight**: a new TCP connection **disconnects the previous client**. Server handles one command at a time (`_busy`); concurrent requests get `{"error": "Server busy processing another command. Try again.", "id": ...}`. Use `batch` (`{commands: [{command, params}, ...]}`) for multi-step sequences, and do not hold competing long-lived sockets from multiple agents.
- **Handshake**: send `get_instance_info` with `{}`. Compatible when `protocol >= 9` (this build reports `9`). `token === ""` means user/editor-launched; non-empty token is the plugin/launcher ownership token. `project_abs` uses forward slashes.
- **Never kill Godot processes yourself** (`taskkill`/`kill`/`Stop-Process`): editor-run instances belong to the editor. For plugin-managed instances use `godot_stop_project` (or TCP `quit` with `graceful: true`); for user instances ask for F8 or run `get_tree().quit()` via `eval`.
- **Parameter keys**: game commands read keys strictly from `params` and **silently ignore unknown keys**, returning `warnings` + `accepted_keys`. Always verify `accepted_keys` or query `godot_command_spec` / `plugin/command-spec.json`.
- **64-bit integers**: integers outside `±9007199254740991` are serialized as decimal strings. To send an exact 64-bit int back to Godot, pass `{"$int64": "1234567890123456789"}`.

---

## A. 在 DSH 中通过 `godot_*` 工具使用（推荐）

### A.1 安装、基线与组合行

- 包名：`dsh-godot-bridge`（GitHub `QiNuoTu/dsh-godot-bridge`）。安装：`dsh plugin --profile <profile> add github:QiNuoTu/dsh-godot-bridge`（或 `dsh plugin add ...`）。
- DSH 引擎基线：`>=0.3.0-0 <0.4.0`（即 DSH 0.3 工具注册表 `AgentToolRegistry` 体系；不再支持 0.2.2 的 `ctx.tools.register(tool, { when })`）。
- Node 引擎要求：`^24.22.3 || >=26.13.1`。
- Peer 依赖：`@deepseek-ai/dsh-tools`（`>=0.3.0-0 <0.4.0`）与 `@deepseek-ai/schemastery`（`^3.18.0`）。
  - **特别注意 linked 安装的 peer 声明**：如果通过符号链接 / `link:` 挂载本仓库（其真实路径在 profile `node_modules` 之外），宿主 `routeLinked` 只从插件自己的 `peerDependencies` 解析 `@deepseek-ai/*`。本插件已在 `package.json` 声明这两个 peer；**不要删 `peerDependencies` 里的声明**。可运行 `npm run check`（`scripts/check-plugin-contract.mjs`）静态验证。

`cordis.patch.yml`（bundle 自带）插入的行是：

```yaml
- insert:
    - id: tool-dsh-godot-bridge
      name: dsh-godot-bridge
```

**行 id 是 `tool-dsh-godot-bridge`**（不是个别提示文案里出现的 `tool-godot-bridge`）。如果你在 profile 的 `cordis.patch.yml` 里写 `config.godotPath` 覆盖，请以 `- id: tool-dsh-godot-bridge` 匹配：

```yaml
- id: tool-dsh-godot-bridge
  name: dsh-godot-bridge
  config:
    godotPath: "D:/SteamLibrary/steamapps/common/Godot Engine/godot.windows.opt.tools.64.exe"
```

### A.2 为什么其他 Agent 在 DSH 里“看不到工具”？——工具可见性门禁

这是第三方 Agent 最容易误判的一点：

1. 插件激活时会把 14 个 `godot_*` 工具全部注册进独立的 `AgentToolRegistry`，并调用 `ctx.tools.include(registry)` 纳入 `ctx.tools`。
2. **当宿主有 `skills` 服务时**，插件默认对该 agent 推送**空名单**（`registry.set(agent, [])`）——工具已注册，但对模型隐藏，直到 agent 成功加载以下任一 skill：
   - `godot-bridge`（主技能，插件内联的工具操作契约；推荐加载它）
   - `godot-4-development`（随包附带的 Godot 4.x 领域知识包）
3. 加载成功后，门禁把全部 14 个工具名通过 `registry.set(agent, names)` 推给该 agent。**门禁是 per-agent 的**：一个 agent 解锁不会自动替另一个 agent 解锁。
4. 兜底放开条件（以下任一成立即恢复全量工具可见 + 常驻提示词小节）：
   - 宿主没有 `skills` 服务（未装/未挂 `@deepseek-ai/dsh-skill`）；
   - skill 注册失败、`skill` 工具对该 agent 不可见；
   - 主技能 `godot-bridge` 加载失败（附加技能 `godot-4-development` 单独失败不解门禁）。

**给其他 Agent 的操作指引**：
- 如果你在 DSH 里发现 `godot_*` 工具不在工具列表中，先调用宿主的 `skill` 工具加载 `godot-bridge`，再看工具列表。
- 如果你是 DSH 插件作者，想程序化判断：工具已经 `include` 进 `ctx.tools`（`ctx.tools.get(name)` 可查到定义），只是对目标 agent 的名单未包含它；走 `skill` 加载流程即可解锁，不要尝试绕过插件改它的注册表。
- 项目里可以放一个同名 `godot-bridge` skill 覆盖插件内置版本（插件 runtime skill 的 rank 低于项目层），无需修改插件源码。

### A.3 Godot 可执行文件路径

优先级：**工具参数 `godot_path` > 插件配置 `config.godotPath`（GUI 设置表单或 `godot_set_engine_path` 工具写入） > `PATH` 上的 `godot`**。

未配置时工具会返回 `GODOT_PATH_GUIDANCE`，要求用户给出路径。**其他 Agent 不要全盘扫描硬盘找 `godot.exe`**——按提示问用户路径后调用 `godot_set_engine_path` 持久化即可。

### A.4 14 个工具与职责速查

| 分组 | 工具名 | 用途 |
| --- | --- | --- |
| 引擎生命周期 | `godot_set_engine_path` | 持久化并即时更新 `godotPath` 到 profile `cordis.patch.yml` |
| | `godot_ping` | 探测当前实例连通性、版本（`INSTALLED_VERSION`）、`fps`（首读可能带 `fps_provisional`） |
| | `godot_run_project` | 启动/复用/接管 Godot 实例（非侵入 `launch.gd`），支持窗口/分辨率/录像 `movie`/`user_data` 隔离等 27 个参数 |
| | `godot_stop_project` | 优雅停止**插件受管**实例并返回 `exit_report`；拒绝杀 `external`/编辑器实例 |
| | `godot_get_debug_output` | 增量或全量读 stdout/stderr，`format:"summary"` 返回去重分组的错误诊断 |
| 运行时交互 | `godot_command` | 万能命令通道（126 个游戏内命令 + `command:"test"` 测试计划 + 批量/分页/截断整形） |
| | `godot_command_spec` | 静态查命令合法键、`action` 分支与枚举，支持 `commands=[...]`（最多 12 个）一次查 |
| | `godot_screenshot` | 默认落盘只回轻量路径（无 `save_path` 自动写 `.godot-bridge/shots/`，`return_image:false` 默认；显式 `return_image:true` 才回读并内联图片），支持 `save_path`/`max_width`/`region`/`scale`/`probes`/`compare_to`/多帧 |
| | `godot_run_sequence` | 一次调用跑带断言、抓帧、错误检查（`check_errors`）的步骤序列 |
| | `godot_profile` | 性能采样（`action:"sample"` 一次采样、`start/stop` 等）与逐帧时间线 |
| 无头与校验 | `godot_run_headless` | 有界无头批处理（自动注入 `GODOT_BRIDGE_NO_SERVER=1` 避免抢端口）；新项目有可导入资源但缺 `.godot/imported` 时自动先跑 `--import`（`auto_imported:true`） |
| | `godot_headless_op` | 17 个无头静态操作（建场景、改节点、读 `.tscn`、导入资源等），不需要运行中的游戏；非导入操作前同样自动补导入 |
| | `godot_validate_script` | 用 Godot `--check-only` 校验脚本编译，区分语法错误、项目文件损坏与级联未声明标识符 |
| 工程文件 | `godot_project_op` | 7 个分支（建工程、写脚本、`project.godot` 设置、autoload、输入映射、导出预设、导出），键白名单严格报错 |

每个工具的完整参数表、类型、枚举值和原始描述见 [API 参考 第 2 章](./api-reference.md#2-dsh-工具-api14-个)。

---

## B. 外部 Agent 直连游戏内 TCP 桥（不经 DSH）

适用于 **Claude Code / Codex CLI / 自研 Python 或 Node 脚本**：你可以不用 DSH，直接让 Godot 运行桥服务器并连接它。

### B.1 非侵入启动（推荐，绝不改 `project.godot`）

本插件随包的 `plugin/launch.gd` 是一个 `extends SceneTree` 的外部启动脚本，通过 Godot 原生的 `--script` 参数在工程外运行：

- 它把桥服务节点 `McpInteractionServer` 挂到运行时 `SceneTree.root` 下，然后 `change_scene_to_file` 切到主场景（或 `GODOT_BRIDGE_SCENE` 指定的场景）；
- 它**不修改磁盘上的 `project.godot`，也不往工程目录写任何 `autoload` 或脚本文件**；
- 如果工程以前被旧版本写入过 `autoload`（root 下已有名为 `McpInteractionServer` 的节点），它只在**当前内存进程里**释放旧节点、挂载插件随包的最新脚本，避免端口和协议漂移；
- 场景切换完成后向 stdout 打印一行 `GODOTTCP_READY <pid>`。

启动命令示例（把 `<plugin_dir>` 换成本插件所在目录的绝对路径，如 `E:/dsh/插件/godot-bridge-main/godot-bridge-main/plugin`）：

**Windows PowerShell：**

```powershell
$env:GODOT_BRIDGE_PORT = "19090"
$env:GODOT_BRIDGE_TOKEN = "myagent-$(Get-Random)"
& "D:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe" `
  --path "D:\path\to\your_godot_project" `
  --script "<plugin_dir>\launch.gd"
```

**bash / Linux / macOS：**

```bash
GODOT_BRIDGE_PORT=19090 \
GODOT_BRIDGE_TOKEN="myagent-$(date +%s)" \
godot --path /path/to/your_godot_project \
      --script "/abs/path/to/<plugin_dir>/launch.gd"
```

可选环境变量：
- `GODOT_BRIDGE_SERVER`：覆盖要加载的桥服务器 `.gd` 绝对路径（默认取 `launch.gd` 同目录的 `mcp_interaction_server.gd`）。
- `GODOT_BRIDGE_SCENE`：覆盖主场景（例如 `"res://scenes/test_level.tscn"`）。未指定且工程没设主场景时，`launch.gd` 打印错误并以退出码 `2` 退出。
- `GODOT_BRIDGE_NO_SERVER=1`：禁用桥监听（仅在跑无头批处理、不需要 TCP 桥时设置；批处理跑完用 `--quit-after N` 或脚本内 `get_tree().quit()` 结束，否则无头场景会死循环）。
- `GODOT_BRIDGE_DEBUGGER=1`：仅在你用 `-d` 调试器参数启动时设置，让服务端知道本地调试器已连接（此时不要用 `eval`，会进入调试器交互提示符 `debug>` 卡死命令）。

> 注意：非 DSH 环境下你自己 `subprocess` 拉起的 Godot 是普通子进程，不会有 DSH 文件沙盒问题；但在 **Windows 高 DPI / 杀毒软件 / 独占端口** 环境下，请给启动留最多 20 秒宽限期，并以后台管道读取 stdout/stderr 防止缓冲区塞满阻塞引擎。

### B.2 TCP 连接规范

- 地址：`127.0.0.1:<port>`（默认 `9090`，即 `GODOT_BRIDGE_PORT`）。
- 编码：**UTF-8**，**换行分隔 JSON（NDJSON）**——每条请求一行 JSON 加一个换行符 `\n`，每条响应也是一行 JSON 加一个 `\n`。消息内部不要出现未转义的换行（标准 `JSON.stringify` / `json.dumps` 输出即可，字符串里的换行会被转义成 `\\n`）。
- 请求格式：

  ```json
  {"command": "get_scene_tree", "params": {"max_depth": 3}, "id": 1}
  ```

- 响应格式：一行 JSON 对象，正常处理完的回执会带上 `id: 1`（请求没带 `id` 时响应也无 `id`）。解析失败的请求回 `{"error": "Invalid JSON: ..."}`，非字典 JSON 回 `{"error": "Expected JSON object"}`。

**Python 最小客户端示例（标准库，开箱即用）：**

```python
import json, socket

class GodotBridgeClient:
    def __init__(self, port=9090, timeout=30.0):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=5.0)
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.sock.settimeout(timeout)
        self.buf = b""
        self.seq = 0

    def call(self, command, params=None, timeout=None):
        self.seq += 1
        req_id = self.seq
        line = json.dumps({"command": command, "params": params or {}, "id": req_id},
                          ensure_ascii=False).encode("utf-8") + b"\n"
        self.sock.sendall(line)
        if timeout is not None:
            self.sock.settimeout(timeout)
        while b"\n" not in self.buf:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise ConnectionError("bridge connection closed")
            self.buf += chunk
        raw_line, self.buf = self.buf.split(b"\n", 1)
        # 大整数：Godot 侧超出 2^53-1 的整数已经编码为十进制字符串，普通 json.loads 不会丢精度
        resp = json.loads(raw_line.decode("utf-8"))
        if resp.get("id", req_id) != req_id:
            # 迟到响应（上一次超时留下的回包），按 id 丢弃并继续等自己的响应
            return self._read_until(req_id)
        return resp

    def _read_until(self, req_id):
        while True:
            while b"\n" in self.buf:
                raw_line, self.buf = self.buf.split(b"\n", 1)
                if not raw_line.strip():
                    continue
                resp = json.loads(raw_line.decode("utf-8"))
                if resp.get("id") == req_id or "id" not in resp:
                    return resp
            chunk = self.sock.recv(65536)
            if not chunk:
                raise ConnectionError("bridge connection closed")
            self.buf += chunk

    def close(self):
        self.sock.close()

# 用法：先握手确认协议，再驱动
if __name__ == "__main__":
    c = GodotBridgeClient(port=19090, timeout=20.0)
    info = c.call("get_instance_info")
    assert info.get("protocol", 0) >= 9, f"桥协议过旧，不兼容 protocol 9：{info}"
    print(c.call("eval", {"code": 'return {"fps": Engine.get_frames_per_second()}'})["result"])
    c.close()
```

**Node.js 客户端示例：**

```js
import net from 'node:net'

export function callTcp(port, command, params = {}, timeoutMs = 20000) {
  return new Promise((resolve, reject) => {
    const sock = net.connect(port, '127.0.0.1')
    let buf = ''
    const timer = setTimeout(() => { sock.destroy(); reject(new Error('bridge timeout')) }, timeoutMs)
    sock.on('connect', () => sock.write(JSON.stringify({ command, params, id: 1 }) + '\n'))
    sock.on('data', (chunk) => {
      buf += chunk.toString('utf8')
      const idx = buf.indexOf('\n')
      if (idx < 0) return
      clearTimeout(timer)
      try { resolve(JSON.parse(buf.slice(0, idx).trim())) }
      catch (e) { reject(e) }
      finally { sock.destroy() }
    })
    sock.on('error', (e) => { clearTimeout(timer); reject(e) })
  })
}

// 注意：短连接每次新建 TCP 会顶掉旧连接（见下文单客户端规则），频繁调用请复用一条 socket 并串行 await。
const info = await callTcp(19090, 'get_instance_info', {})
console.log(info.protocol) // 9
```

### B.3 单客户端、单在途与忙碌语义（多 Agent 必读）

读 `mcp_interaction_server.gd` 和 `plugin/server/20_dispatch_sequence.gd` 后必须知道的服务端行为：

1. **单客户端抢占**：服务端只保存一个 `_client` 引用。只要有一个新的 TCP 连接接入，服务端会立即 `disconnect_from_host()` 断开旧连接，用新连接替换。
   - **后果**：如果 Agent A 持有长连接，Agent B 也连上同一端口，A 的 socket 会被服务端主动断开，正在跑的请求会以连接断开告终。
   - **兼容做法**：
     - 同一实例同一时刻**只让一个协调者**连接；或者
     - 每次调用使用**短连接**（连上 → 发一条命令 → 收对应回包 → 关闭），用完即走；或者
     - 多个 Agent 共用一个本地转发服务（队列串行化），由它独占到游戏的 TCP 连接（本插件在 DSH 里就是这么做的：`plugin/lib/bridge.mjs` 在插件进程内维持一条 socket 并维护队列）。
2. **单在途 `_busy` 锁**：服务端收到命令先置 `_busy = true`，`await _dispatch_command(...)` 完成后 `_send_response` 才清 `_busy`。如果在上一条命令还没回包时又发来一条（比如在上一条超时后盲目立刻重发），服务端直接拒绝：

   ```json
   {"error": "Server busy processing another command. Try again.", "id": 2}
   ```

   - 收到 `Server busy` 表示**上一条命令仍在执行**，不要继续猛发请求；等待上一条回包或间隔 100–200ms 重试。
   - 兜底保护：`_busy` 卡住超过 `BUSY_TIMEOUT = 120.0` 秒，服务端会打警告并强制清掉 `_busy`（`push_warning` 到 stderr）。
3. **不要在不幂等的命令上盲目重发**：客户端超时只代表“你停止等待”，不代表服务端已停止执行。若你本地超时后又重发 `spawn_node` / `eval`（含写文件逻辑）等命令，可能导致执行两次。重连后先查状态（`get_scene_tree` / `get_property`）再决定下一步。
4. **客户端 `bridge.mjs` 的匹配规则**（可直接借鉴）：维护递增 `seq` 作为 `id`；只接受 `payload.id === current.id`（或回包无 `id` 时按兼容逻辑）的回包；超时的请求直接结算 `{error: 'bridge timeout'}`，之后到达的同 `id` 迟到回包会被丢弃。

### B.4 端口分配与实例识别（避免和 DSH 插件或编辑器实例打架）

**身份探测命令**（任何兼容 Agent 都应该先用它握手）：

请求：`{"command":"get_instance_info","params":{},"id":1}`

响应示例：

```json
{
  "success": true,
  "pid": 12345,
  "port": 19090,
  "token": "dsbmk...",
  "project_abs": "D:/path/to/project/",
  "engine": "4.8-stable (steam)",
  "user_dir": "C:/Users/.../AppData/Roaming/Godot/app_userdata/...",
  "paused": false,
  "protocol": 9
}
```

字段约定：
- `protocol`：整数。**本插件要求 `protocol >= 9`**（当前恒为 `9`）。若 `protocol < 9` 或没有该字段，说明端口上是旧版 autoload 桥，**不要接管或混用**：`get_property` 不报错、`set_property` 不校验类型、`screenshot` 不落地盘、`warnings` 缺失、64 位整数丢精度等旧行为都会静默发生。正确处理是提示对方停止旧实例并用新 `launch.gd` 重新拉起。
- `token`：非空字符串是插件/启动器注入的所有权令牌（由插件 `newToken()` 生成，形如 `dsb<时间戳><随机>`）；空字符串表示该实例不是插件 spawn 的（例如用户在 Godot 编辑器里按 F5 启动，或你自己手动 `--script launch.gd` 时没设 `GODOT_BRIDGE_TOKEN`）。
- `project_abs`：Godot `res://` 全局化后的绝对路径（`/` 分隔，带尾部 `/`）。外部比较两个路径是否同一项目时，先做与 `normalizeAbs` 一致的规范化：反斜杠替换为 `/`，去掉末尾多余 `/`。

**DSH 插件的端口与接管策略（外部 Agent 也建议遵守同样规则）：**
- 目标端口默认 `9090`（工具参数 `port` 可指定任意 1..65535）。
- 探测请求端口已有实例时：
  - 命中自己管理的 `token` 且 `protocol >= 9` → 直接复用（`managed: true`）。
  - 同项目（`project_abs` 规范化后相等）的其他实例 → **接管（adopt）**：不另起进程，标记 `external: true`；后续 `godot_stop_project` 拒绝终止它。
  - 别的项目占用该端口，或端口上是不报身份的旧桥 → 自动依次尝试 `wantPort+1` 到 `wantPort+5` 找空闲端口启动（可通过 `allowAltPort: false` 关闭），并在结果里带 `conflictNote`。
- **给多 Agent 并行开发的建议**：不同项目显式指定不同的固定端口（例如项目 A 用 `19100`、项目 B 用 `19200`），不要都挤默认 `9090` 互相接管/互踢。

### B.5 游戏内直接调用桥节点（仅游戏自身代码集成时）

如果游戏代码想主动向桥注册 UI 区域或配合桥行为，桥节点挂在运行时根节点下，节点名固定为 `McpInteractionServer`：

```gdscript
var bridge := get_node_or_null("/root/McpInteractionServer")
if bridge and bridge.has_method("register_ui_region"):
    bridge.register_ui_region({
        "id": "skill_fire", "label": "释放技能",
        "rect": Rect2(1200, 900, 120, 120),
        "signal_name": "pressed",
    })
```

注意：
- 不要自己再 `preload("res://autoload/mcp_interaction_server.gd")` 起第二个实例（会报 `Failed to listen on port 9090`）。`launch.gd` 每次启动只保证 root 下有一个最新 `McpInteractionServer`。
- 查询当前场景树/属性时，节点路径从 `/root` 开始（例如 `/root/Main/Player`），`current_scene` 才是当前加载的主场景根；而桥服务本身在 `/root/McpInteractionServer`。
- 游戏代码也可发出 `ui_region_activated(region_id, region_dict)` 信号（定义在 `server/base.gd`）供桥监听，一般通过 `ui_regions` 命令自动管理即可。

---

## C. 在 DSH 内与其他插件 / Agent 并存互操作

如果你是另一个 DSH 插件作者，或另一个也在同一 DSH 实例里运行的 Agent：

1. **工具定义与调用通道**：
   - 插件工具经 `ctx.tools.include(registry)` 进入宿主工具系统。其他插件不要向宿主注册与 `godot_*` 同名的工具，避免命名冲突（`registry.register` 同名会失败并只留告警）。
   - 如果你在 DSH 中需要运行 Godot 子进程（例如你自己写了一个辅助工具），**必须走宿主 `ctx.subprocess` 服务**，不要直接调用 Node `child_process.spawn` 拉起 Godot：DSH 的文件沙盒只豁免宿主 `subprocess` 通道。
2. **不要直接抢插件管理的 socket 端口**：
   - 插件在 `plugin/lib/bridge.mjs` 中维护到 `godot.port` 的长连接队列（缓存最多 4 个端口的连接，`MAX_PORTS = 4`）。如果你的插件另起一个 TCP 客户端连同一个端口，服务端会断开插件的连接（反之亦然），导致双方随机出现 `bridge connection lost`。
   - 正确做法：优先通过宿主工具管线调用 `godot_command` 发送你要执行的游戏命令；或在其他 Agent 场景下约定独占某一端口（`godot_run_project(port=19100)` 起专用实例），不让两个客户端同时连同一端口。
3. **Skill 命名与覆盖**：内置工具契约 skill 叫 `godot-bridge`，上游知识 skill 叫 `godot-4-development`。你若在项目中放置同名 skill，宿主会优先用你的项目层 skill——请保留其中“非 DSH 沙盒/非受管子进程启动通道、不杀编辑器实例、`eval` 写法边界”等安全约束。
4. **配置编辑**：修改 `godotPath` 请调用 `godot_set_engine_path` 工具或通过设置表单（`ctx.configEditor`），不要并发手改同一个 profile `cordis.patch.yml` 文件以免与其他插件（如皮肤、MCP 配置管理器）的写入互相覆盖。

---

## D. 协议字段、类型编码与排错手册

### D.1 返回值编码与 Variant 类型

- **64 位整数精度保护（双向）**：
  - Godot → Agent：服务端 `_wire_encode` 把超出 `±WIRE_SAFE_INT`（`9007199254740991`，即 `2^53 - 1`）的整数转成十进制字符串。因此你的客户端解析 JSON 时**不要把纯数字字符串一律 `Number()`**，只有明确知道字段是整数时才转（而且大整数请保留字符串或用 Python `int` / JS `BigInt`）。
  - Agent → Godot：传 `{"$int64": "9223372036854775807"}`（字典**只有一个键** `$int64`）会被 `_wire_decode` 递归还原为 Godot `int`；普通字符串不会被误转。写入 `set_property` 时 `_json_to_variant_for_property` 会按目标属性类型 `int(...)` 处理。
- **Godot Variant ↔ JSON**：
  - 返回值侧 `_variant_to_json`：`Vector2`→`{x,y}`、`Vector3`→`{x,y,z}`、`Color`→`{r,g,b,a}`、`Quaternion`→`{x,y,z,w}`、`Rect2`/`AABB`→`{position,size}`、`Transform3D`→`{basis:{x,y,z},origin}`、Packed 数组→普通 JSON 数组。
  - 参数写入侧：传 `{x,y}` / `{x,y,z}` / `{r,g,b,a}` 字典即可（`set_property` 会按目标属性 Godot 类型自动识别；`call_method` 的 `args` 也走类型转换，`type_hint` 可选支持 `Vector2`、`Color` 等）。
  - `color` 参数（粒子、灯光等）还支持 `[r,g,b,a]` 数组或 `"#rrggbb"` 十六进制字符串（`_parse_color_param`）。
- **Lossless JSON（DSH 工具层）**：经 DSH 工具调用时，返回结果须是 lossless JSON；插件已自动规范化并在修改过时返回 `json_formatted` 字段说明改动内容。所有工具返回值字段采用 **snake_case**（如 `exit_code`，不是 `exitCode`）。

### D.2 `eval` 运行边界（直连 TCP 同样适用）

`eval` 会把你的 `code` 包进一个游离 `Node` 的 `func _run():` 函数体执行：

1. 必须写 `return <expr>` 才能拿到值，裸写表达式只会得到 `result: null`。
2. 字典字面量的键**必须加引号**：`return {"need": 1}`，不要写 `{need: 1}`。
3. 不要对 Variant（`dict.get(...)`、数组下标取值）使用类型推断 `:=`，写 `var x = ...` 或 `var x: Variant = ...`。
4. 缩进建议全用空格（服务端会自动转 tab），真正混用 tab 和空格会被拒绝。
5. `$NodePath` 和 `self` 指向游离的 eval Node，**不是你的场景**。用 `get_tree().root.get_node("/root/...")` 或 `get_tree().current_scene.get_node(...)`。块（`if`/`for`/`while`）内声明的变量在块外不可见。
6. 错误回执：
   - 编译失败：`parse_error`（Godot 原始报错）、`error_line_in_your_code`（行号）、常见坑命中时还有 `eval_fix`。
   - 运行时错误：返回 `result: null`（脚本错误不会作为异常抛出），插件层会从 stderr 抓 `SCRIPT ERROR` 附进 `runtime_error` / `runtime_errors`；直连 TCP 时插件层不在链路上，需自己通过日志（stdout/stderr 或后续扩展）或先 `validate_script` 排查。
7. 生命周期陷阱：
   - 不要在节点自己的 `_input`/`_process` 回调里 `queue_free()` 它（容易触发 `previously freed`）；用 `call_deferred("queue_free")`。
   - 在 eval 里 `signal.connect(lambda ...)` 建立的 lambda 在 eval Node 释放后仍可能触发：**不要在 lambda 里调用 `get_tree()` 或依赖 `self`**；先把 `get_tree().current_scene` 或目标节点存进局部变量捕获。

### D.3 参数与错误处理铁律

1. **键名拼错不会报错，但会附警告**：服务端只读 `PARAM_SETS` 认识的键。拼错的键被忽略、该键走默认值，响应里附：
   - `warnings: ["unknown parameter key(s): ..."]`
   - `accepted_keys: [...]`（该命令接受的所有合法键）
   **Agent 逻辑应主动检查 `warnings`**，发现 `warnings` 时立刻用 `accepted_keys` 修正参数，不要当成成功继续。
2. **属性/Uniform/按键写错有候选列表**：节点属性名写错给 `available_properties`（且 `get_property` 在属性不存在时返回 `error` 而不是 `success:null`）、shader uniform 给 `available_parameters`、按键名给 `available_keys`。
3. **会改场景的探测命令必须显式给 `action`**：例如 `viewport`、`environment` 等命令缺 `action` 会直接报 `action is required`（防止一次空参数探测在场景里留下 `@SubViewportContainer@N`）。看到此错误请补 `action`，**不要重试原参数**。
4. **显式动作类示例**：
   - `pause_game`：`action` 支持 `inspect` / `freeze` / `thaw` / `resume` / `pause`。
   - `ui`：`action` 支持 `list` / `click` / `set_text` / `set_value` / `toggle` / `select`。
   - `profile`：直连 TCP 时 `action` 为 `start|stop|status|reset|mark|events...`；注意 DSH 工具 `godot_profile` / `godot_command` 在 `profile` 未给 `action` 或 `action === "sample"` 时会走插件层的采样包装，与裸 TCP `profile` 不同。
5. **命令分发中的特殊参数键 `id` 保留**：协议顶层的 `id` 用于请求回显，业务自己的标识请放在 `region_id`、`token` 等字段，不要把业务 id 放到协议顶层 `id` 里当业务参数用。

### D.4 超时与故障诊断对照表

| 现象 / 返回特征 | 含义 | 正确处理 |
| --- | --- | --- |
| `{error: "bridge timeout"}` 或 Python socket `TimeoutError` | 本地等待超时。服务端可能仍在执行长任务（`screenshot`/`eval`/`await_signal`/`batch`） | 增大超时；不要在未确认状态前重发非幂等命令；先发轻量只读命令或检查调试输出 |
| `{error: "Server busy processing another command. Try again.", id: ...}` | 上一条命令还在 `_busy` | 退避 100–200ms 再试，或等原请求完成；切勿连环轰炸 |
| 连接被对端关闭（`connection closed` / 主动断开） | 另一个客户端连上同一端口把本连接踢下线，或游戏进程退出 | 检查是否有其他 Agent 连同一端口；确认游戏是否已 `quit` 或崩溃 |
| `diagnosis: "sandbox-crash"`（DSH 工具回执） | 用了普通 shell（pwsh/bash）拉起 Godot，触发 DSH 文件沙盒写 `user://` 拦截，signal 11 | 停止用 shell 启动，改用 `godot_run_project` |
| `diagnosis: "debugger-trap"` 或 stdout 出现 `debug>` | 脚本错误进入本地调试器交互提示符（`debug: true` 模式） | `debug: true` 是诊断专用模式，`eval` 会被拒绝；读回执里的 `debugger_trace` 修脚本后用默认（无调试器）模式重跑 |
| `diagnosis: "unresponsive"` | 端口有活进程应答但不符合桥协议 | 检查端口是否被其他软件占用（换 `port`） |
| 结果带 `warnings` + `accepted_keys` | 传了服务端不认识的参数键 | 按 `accepted_keys` 修正键名 |
| `success: true, result: null`（`eval`） | 没写 `return` 或运行时错误返回了 `null` | 检查代码是否写 `return`；查看插件层附带的 `runtime_error` 或 `godot_get_debug_output` |
| `action is required` | 场景修改类命令未给动作名 | 按提示补上 `action`，不要原样重试 |

### D.5 优雅退出与进程生命周期铁律

- **永远不要主动 `taskkill` / `kill -9` / `Stop-Process` Godot**：尤其是编辑器 F5 启动的实例与编辑器关联紧密，强杀会连带或破坏编辑器状态；杀进程还会导致用户存档/场景修改丢失、`_exit_tree` 不执行、录像 AVI 的 RIFF 头不封口（`movie` 未 `finalized`）。
- **关闭受管实例**：在 DSH 中用 `godot_stop_project`（默认 `graceful: true`，先发送窗口关闭请求传播 `NOTIFICATION_WM_CLOSE_REQUEST`，给游戏最多 `grace_ms`（默认 3000）保存和清理，超时后才兜底强杀；可用 `force_on_timeout: false` 让它超时不强杀而返回 `pending`）。它返回 `exit_report`（`clean_shutdown`、错误/警告/泄漏统计、平均帧率、录像 AVI 校验结果 `movie.finalized/frames/width/height/actual_fps`）。
- **纯 TCP / 外部直连关闭实例**：发送 `{"command":"quit","params":{"graceful":true},"id":...}`（对应 `SceneTree` 优雅退出传播；也可在 `eval` 里执行 `get_tree().quit()`）。发送 `quit` 后游戏进程很快退出，socket 断开属于正常现象。
- **外部/编辑器实例（`external: true` / `token == ""`）**：插件故意**拒绝**终止它们。请让用户在 Godot 编辑器按 **F8** 停止，或由你发送 `quit`（若对方允许）/ 在游戏内退出。

### D.6 独立复用本仓库纯模块（无 DSH 环境）

以下文件不依赖 `@deepseek-ai/*`，其他 Agent 的 Node 脚本可以直接 `import` 复用，避免手抄列表：

- `plugin/lib/constants.mjs`：`PORT`、`COMMANDS`（注意：`COMMANDS` 是 `godot_command` 工具白名单，包含 `test`、不含内部 `get_instance_info` 等差异；查全量 126 条请以 `plugin/command-spec.json` 或 TCP 服务端 `_dispatch_command` 为准）、`HEADLESS_OPS`、`PROJECT_OPS`、`PROJECT_OP_KEYS`、`GODOT_KEYCODES`、`SKILL`、`PROMPT_SECTIONS`、`BRIDGE`（一次性子进程 TCP 桥脚本，适合没有长连接的极简场景）。
- `plugin/command-spec.json`：完整的 126 条命令 `keys` / `actions`（每个 action 对应的键数组）/ `notes`（`## @note` 语义约定）/ `enums`（枚举值表），以及顶层 `enums`。可直接读 JSON 做本地参数预检或代码补全。
- `plugin/debug-guard.mjs`：`normalizeLaunchOptions`（启动参数校验与默认值）、`buildLauncherArgv`、`launchEnv`、`normalizeMovie` 等纯函数（同样只依赖 Node 内置模块）。
