#!/usr/bin/env node
/**
 * Generate docs/api-reference.md from the live tool definitions, command-spec.json,
 * constants and GDScript operation bodies, so the API reference never drifts from code.
 *
 * Usage:
 *   node scripts/gen-docs.mjs          # write docs/api-reference.md
 *   node scripts/gen-docs.mjs --check  # exit 1 if docs/api-reference.md is out of date
 */
import { readFileSync, writeFileSync, existsSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createEngineTools } from '../plugin/tools/engine.mjs'
import { createInteractionTools } from '../plugin/tools/interaction.mjs'
import { createHeadlessTools } from '../plugin/tools/headless.mjs'
import { createProjectTools } from '../plugin/tools/project.mjs'
import { PORT, PROJECT_OPS, PROJECT_OP_KEYS, HEADLESS_OPS, SKILL } from '../plugin/lib/constants.mjs'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const pkg = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8'))
const spec = JSON.parse(readFileSync(join(root, 'plugin/command-spec.json'), 'utf8'))

// ---------------------------------------------------------------- helpers
function cell(text) {
  return String(text ?? '')
    .replace(/\r?\n/g, ' ')
    .replace(/\|/g, '\\|')
}

function codeList(arr) {
  if (!Array.isArray(arr) || arr.length === 0) return '—'
  return arr.map((x) => '`' + String(x).replace(/`/g, '') + '`').join(' ')
}

function typeOfSchema(prop) {
  if (!prop || typeof prop !== 'object') return '—'
  if (Array.isArray(prop.oneOf)) return prop.oneOf.map(typeOfSchema).join(' | ')
  switch (prop.type) {
    case 'array':
      return prop.items ? `array<${typeOfSchema(prop.items)}>` : 'array'
    case 'object':
      if (prop.additionalProperties === true && !prop.properties) return 'object（任意键值）'
      return 'object'
    case 'integer':
      return 'integer'
    default:
      return prop.type || 'any'
  }
}

// ------------------------------------------------------- map commands to modules
const serverDir = join(root, 'plugin/server')

function readdirNames() {
  // deterministic sorted listing of domain modules
  return [
    '01_value_json.gd', '02_state.gd', '03_ui_semantic.gd', '04_ui_controls.gd',
    '05_scene_tree.gd', '06_animation.gd', '07_physics_mesh.gd', '08_audio_media.gd',
    '09_system_net.gd', '10_screenshot.gd', '11_profile.gd', '12_clip.gd',
    '13_freeze_frames_signals.gd', '14_input_keys.gd', '15_eval_script.gd',
    '16_capture_seq.gd', '17_event_capture.gd', '18_scene_nodes.gd',
    '19_render_env.gd', '20_dispatch_sequence.gd',
  ]
}

const funcFile = new Map()
for (const name of readdirNames()) {
  const txt = readFileSync(join(serverDir, name), 'utf8')
  for (const m of txt.matchAll(/^func (_cmd_\w+)\(/gm)) {
    if (!funcFile.has(m[1])) funcFile.set(m[1], name)
  }
}
const dispatchTxt = readFileSync(join(serverDir, '20_dispatch_sequence.gd'), 'utf8')
const cmdHandler = new Map()
for (const m of dispatchTxt.matchAll(/^\s*"([^"]+)":\s*\r?\n\s*(?:await )?(_cmd_\w+)\(/gm)) {
  if (!cmdHandler.has(m[1])) cmdHandler.set(m[1], m[2])
}
function moduleForCommand(cmd) {
  const fn = cmdHandler.get(cmd)
  if (fn && funcFile.has(fn)) return funcFile.get(fn)
  return '20_dispatch_sequence.gd'
}

const MODULE_TITLES = {
  '01_value_json.gd': '01 · value_json（值编解码与类型/条件辅助）',
  '02_state.gd': '02 · state（属性快照、diff 与恢复）',
  '03_ui_semantic.gd': '03 · ui_semantic（语义 UI 区域与标准控件操作）',
  '04_ui_controls.gd': '04 · ui_controls（UI 元素、主题与控件族）',
  '05_scene_tree.gd': '05 · scene_tree（场景树查询、快照与增量 diff）',
  '06_animation.gd': '06 · animation（动画播放、补间与动画树）',
  '07_physics_mesh.gd': '07 · physics_mesh（射线、刚体、网格与物理形状）',
  '08_audio_media.gd': '08 · audio_media（音频总线、播放器、特效与视频）',
  '09_system_net.gd': '09 · system_net（HTTP/WebSocket/多实例 RPC/窗口/系统/信号）',
  '10_screenshot.gd': '10 · screenshot（截图、裁剪、像素探针与对比）',
  '11_profile.gd': '11 · profile（性能采样、实例身份与性能标记）',
  '12_clip.gd': '12 · clip（滚动帧缓存事件短片 MJPEG AVI）',
  '13_freeze_frames_signals.gd': '13 · freeze_frames_signals（冻结/逐帧推进与信号等待）',
  '14_input_keys.gd': '14 · input_keys（键鼠、手柄、触控与输入动作注入）',
  '15_eval_script.gd': '15 · eval_script（运行时 GDScript eval 与脚本执行）',
  '16_capture_seq.gd': '16 · capture_seq（连续抓帧序列与联系表）',
  '17_event_capture.gd': '17 · event_capture（条件/信号触发捕获）',
  '18_scene_nodes.gd': '18 · scene_nodes（属性读写、方法调用与节点增删改）',
  '19_render_env.gd': '19 · render_env（相机、环境、灯光、画布、渲染设置）',
  '20_dispatch_sequence.gd': '20 · dispatch_sequence（命令分发、batch 与 run_sequence）',
}

// ------------------------------------------- headless operation param extraction
const opsTxt = readFileSync(join(root, 'plugin/godot_operations.gd'), 'utf8')
const opFunctions = new Map()
const funcMatches = [...opsTxt.matchAll(/^func (\w+)\(([^)]*)\)/gm)]
for (let i = 0; i < funcMatches.length; i++) {
  const m = funcMatches[i]
  const start = m.index + m[0].length
  const end = i + 1 < funcMatches.length ? funcMatches[i + 1].index : opsTxt.length
  if (m[2].includes('params')) opFunctions.set(m[1], opsTxt.slice(start, end))
}
function headlessOpKeys(op) {
  const body = opFunctions.get(op)
  if (!body) return []
  const keys = new Set()
  for (const m of body.matchAll(/params\.get\(\s*"([^"]+)"/g)) keys.add(m[1])
  for (const m of body.matchAll(/params\[["']([^"']+)["']\]/g)) keys.add(m[1])
  for (const m of body.matchAll(/\bparams\.([A-Za-z_]\w*)/g)) {
    if (!['get', 'has', 'keys', 'values', 'size', 'is_empty', 'duplicate', 'erase', 'merge'].includes(m[1])) keys.add(m[1])
  }
  return [...keys]
}

// ---------------------------------------------------------------- build tools
const rt = new Proxy({}, { get: () => () => {} })
const toolGroups = [
  ['engine', 'plugin/tools/engine.mjs', '引擎配置、启动/停止与日志（5 个）', createEngineTools((o) => o, rt)],
  ['interaction', 'plugin/tools/interaction.mjs', '运行时交互、截图、序列与性能（5 个）', createInteractionTools((o) => o, rt)],
  ['headless', 'plugin/tools/headless.mjs', '无头批处理、静态操作与脚本校验（3 个）', createHeadlessTools((o) => o, rt)],
  ['project', 'plugin/tools/project.mjs', '工程文件操作与导出（1 个）', createProjectTools((o) => o, rt)],
]

const lines = []
const push = (s = '') => lines.push(s)

push('# dsh-godot-bridge API 参考')
push()
push(`> 本文档由 \`scripts/gen-docs.mjs\` 从工具定义源码、\`plugin/command-spec.json\`、\`plugin/lib/constants.mjs\` 与 \`plugin/godot_operations.gd\` 自动生成，请勿手改。工具参数、动作分支或命令说明变更后，运行 \`npm run docs:api\` 重新生成。`)
push()
push(`- **当前版本**：\`${pkg.version}\`（0.x 系列，${pkg.version} 为补丁版）`)
push(`- **DSH 兼容基线**：\`dsh ${pkg.engines.dsh}\`，\`@deepseek-ai/dsh-tools ${pkg.peerDependencies['@deepseek-ai/dsh-tools']}\`，Node \`${pkg.engines.node}\``)
push(`- **游戏内桥协议**：\`protocol: 9\`（TCP \`127.0.0.1:${PORT}\` 起，换行分隔 JSON）`)
push('- 相关文档：[给其他 AI / Agent 的兼容接入说明](./agent-compatibility.md) · [文件与目录文档](./file-structure.md)')
push()
push('## 目录')
push()
push('- [1. 插件宿主接口](#1-插件宿主接口)')
push('- [2. DSH 工具 API（14 个）](#2-dsh-工具-api14-个)')
push('- [3. godot_command 游戏内命令参考（TCP / Protocol 9）](#3-godot_command-游戏内命令参考tcp--protocol-9)')
push('- [4. 无头静态操作与工程文件分支](#4-无头静态操作与工程文件分支)')
push()
push('---')
push()
push('## 1. 插件宿主接口')
push()
push('### 1.1 Node 半（主入口 `plugin/dsh-godot-bridge.mjs`）')
push()
push('| 导出 | 值 / 类型 | 说明 |')
push('| --- | --- | --- |')
push('| `name` | `\'godot-bridge\'` | 插件名（Cordis 导出的命名导出，勿用 `export default`）。DSH bundle 组合行 id 是 `tool-dsh-godot-bridge`。 |')
push(`| \`inject\` | \`${JSON.stringify(['subprocess', 'timer', 'tools', 'fs', 'sandboxPolicy', 'systemPrompt']).replace(/"/g, "'")}\` | 宿主服务依赖。缺少 \`subprocess\`、\`timer\` 或 \`tools\` 时 \`apply\` 直接返回。 |`)
push('| `Config` | `Schema.object({ godotPath })` | `@deepseek-ai/schemastery` 配置 schema。`godotPath` 为字符串、默认 `""`，调用 `.volatile()` 后由宿主投影到设置文档。 |')
push('| `apply(ctx, config)` | `(ctx, { godotPath? }) => void` | 创建 runtime、聚合四组共 14 个工具定义、注册进 `AgentToolRegistry` 并 `ctx.tools.include(registry)`，随后启动激活门禁。 |')
push()
push('辅助模块导出（供测试与外部脚本按需引用，非 DSH 入口契约）：')
push()
push('- `plugin/lib/version.mjs`：`INSTALLED_VERSION`（读 `package.json` 的 `version`，供 `godot_ping` 返回）。')
push(`- \`plugin/lib/constants.mjs\`（零副作用纯常量，可被外部 Node 脚本直接 import）：\`PORT\`（默认 ${PORT}）、\`COMMANDS\`（\`godot_command\` 合法命令白名单）、\`HEADLESS_OPS\`、\`PROJECT_OPS\`、\`PROJECT_OP_KEYS\`、\`GODOT_KEYCODES\`（Godot 4 物理键码）、\`SKILL\`、\`PROMPT_SECTIONS\`、\`BRIDGE\`（一次性 node TCP 桥脚本字符串）。`)
push('- `plugin/debug-guard.mjs`：启动参数校验 `normalizeLaunchOptions`、argv 构造 `buildLauncherArgv`、环境变量构造 `launchEnv`、调试器回溯解析等纯函数。')
push()
push('### 1.2 组合行与浏览器半（`client/client.js`）')
push()
push('`cordis.patch.yml` 与 profile 层补丁使用同一行 id：')
push()
push('```yaml')
push('- insert:')
push('    - id: tool-dsh-godot-bridge')
push('      name: dsh-godot-bridge')
push('      # 可选配置：')
push('      # config:')
push('      #   godotPath: "D:/path/to/godot.windows.opt.tools.64.exe"')
push('```')
push()
push('浏览器半在 `package.json` 中以 `dsh.client = { platform: "web", immediately: true, inject: ["@deepseek-ai/dsh-client-locale"] }` 声明，通过 `exports["./client"]` 暴露。它调用 `window.__ModuleLoader__.load({ id: "dsh-godot-bridge", factory })` 注册槽位 `plugins.bundle.config`（字面量 key `"dsh-godot-bridge"`），在插件卡片内渲染 Godot 可执行文件路径输入框，经 `ctx.configForms.get("tool-dsh-godot-bridge")` + `ctx.configEditor.edit(...)` 写入 profile `cordis.patch.yml` 的同一 `godotPath` 字段（不重启即时生效）。')
push()
push('### 1.3 配置与 Godot 可执行文件路径解析优先级')
push()
push('1. 工具参数 `godot_path`（`godot_run_project` 等运行时/无头工具）。')
push('2. 插件配置 `config.godotPath`（GUI 表单或 `godot_set_engine_path` 工具写入 profile `cordis.patch.yml` 后立即生效）。')
push('3. 环境 `PATH` 中的 `godot` 命令。')
push('4. 三者都没有时返回 `GODOT_PATH_GUIDANCE` 指引文本，不会自行全盘搜索 exe。')
push()
push('### 1.4 环境变量（游戏进程内）')
push()
push('| 环境变量 | 读取方 | 作用 |')
push('| --- | --- | --- |')
push(`| \`GODOT_BRIDGE_PORT\` | \`mcp_interaction_server.gd\` | 覆盖 TCP 监听端口（1..65535），未设置时默认 \`${PORT}\`。 |`)
push('| `GODOT_BRIDGE_TOKEN` | `mcp_interaction_server.gd` | 所有权令牌，通过 `get_instance_info.token` 上报；空字符串表示非插件注入（如编辑器 F5 运行）。 |')
push('| `GODOT_BRIDGE_SERVER` | `launch.gd` | 交互服务器 `.gd` 路径覆盖；默认为 `launch.gd` 同目录的 `mcp_interaction_server.gd`。 |')
push('| `GODOT_BRIDGE_SCENE` | `launch.gd` | 要切换到的 `res://` 场景路径；为空时读 `ProjectSettings` 的 `application/run/main_scene`，仍为空则 `quit(2)`。 |')
push('| `GODOT_BRIDGE_NO_SERVER` | `mcp_interaction_server.gd` | 值为 `"1"` 时禁用 `_process` / `_physics_process`，不启动 TCP 监听（无头批处理用）。 |')
push('| `GODOT_BRIDGE_DEBUGGER` | 服务端（配合 `launchEnv`） | `"1"` / `"0"` 告知服务端本进程以本地调试器（`-d`）启动，避免误判 `eval` 可用性。 |')
push()
push('### 1.5 随包 Skills 与工具可见性门禁')
push()
push('| Skill 名 | 来源 | 作用 |')
push('| --- | --- | --- |')
push(`| \`${SKILL.name}\` | \`plugin/lib/constants.mjs\` 内联 \`SKILL\` | 工具操作契约主文档（启动通道、eval 边界、逐帧/截图/测试、所有权与退出）。门禁主技能。 |`)
push('| `godot-4-development` | `plugin/skills/godot-4-development/SKILL.md`（附 MIT LICENSE 与 24 份 `references/*.md`） | 上游合入的 Godot 4.x 领域知识库。加载它同样会放行工具；只有主技能加载失败才解除门禁。 |')
push()
push('- 宿主提供 `skills` 服务时：工具先注册进 `AgentToolRegistry`，但对尚未解锁的 agent 名单为空；agent 成功加载上述任一 skill 后，`registry.set(agent, names)` 向该 agent 推送全部 14 个工具名。')
push('- 宿主无 `skills` 服务、skill 注册失败、`skill` 工具不可见或主 skill 加载失败时：解除门禁并恢复常驻提示词小节（`PROMPT_SECTIONS`），保证工具始终可用。')
push('- runtime skill `godot-bridge` 的 rank 低于项目层 skill：在项目中放同名 skill 即可覆盖插件默认版本。')
push()
push('---')
push()
push('## 2. DSH 工具 API（14 个）')
push()
push('### 2.1 工具层通用约定')
push()
push('- 所有工具经 `plugin/lib/tool-wrapper.mjs` 的 `makeDefineTool` 包装后调用 `@deepseek-ai/dsh-tools` 的 `defineTool`。参数在作者侧写成 `{ properties, required: [...] }`，包装层把顶层 `required` 数组转成逐属性 `required: true` 后传给 DSH 编译为 `{ type: "object", properties, required }`。')
push('- 返回值统一经 `normalizeResult` 做 lossless-JSON 规范化（清理 `undefined`/`NaN`/`-0`/非纯对象，或记录到 `json_formatted`），外层抛出的异常被捕获为 `{ error: String(e?.message || e) }`，不会把工具异常炸进 DSH 主循环。')
push('- `output.schema` 为 `{ type: "object", additionalProperties: true }`；`output.render` 把结果渲染成 text ContentBlock，`godot_screenshot` 若已通过宿主附件服务拿到图片引用，会额外追加 image block。')
push('- 运行时工具（表中标 `runtime: true`）在执行业务前经过 `rt.ensureGameService`：若当前实例未应答，会尝试连接现有实例或根据 `project_path` / workspace 自愈式拉起；`godot_command` 在 `command === "test"` 且无 `commands` 时跳过这一步（测试计划自行决定是否启动游戏）。')
push('- 数值守卫：`checkNumbers` 拒绝非有限数值（`NaN` / `Infinity`）。')
push()

for (const [, file, title, tools] of toolGroups) {
  push(`### 2.${toolGroups.findIndex((g) => g[1] === file) + 2} ${title}`)
  push()
  push(`来源：\`${file}\``)
  push()
  for (const t of tools) {
    const req = t.required || []
    push(`#### \`${t.name}\``)
    push()
    const meta = []
    if (t.timeoutMs !== undefined) meta.push(`声明超时 \`timeoutMs: ${t.timeoutMs}\` ms（仅供声明/外层参考，超时预算主要由参数与运行时装订逻辑决定）`)
    meta.push(`前置游戏检查：\`${t.runtime ? '是（runtime: true）' : '否'}\``)
    meta.push(`顶层必填：${req.length ? codeList(req) : '无（全部参数可选）'}`)
    push(meta.join('；'))
    push()
    push('**描述（原样）**：')
    push()
    push('> ' + t.description.replace(/\r?\n/g, '\n> '))
    push()
    const keys = Object.keys(t.properties || {})
    if (keys.length === 0) {
      push('参数：无。')
    } else {
      push('| 参数 | 类型 | 必填 | 枚举值 | 说明 |')
      push('| --- | --- | --- | --- | --- |')
      for (const k of keys) {
        const p = t.properties[k] || {}
        push(`| \`${k}\` | ${typeOfSchema(p).replace(/\|/g, '\\|')} | ${req.includes(k) || p.required === true ? '是' : '否'} | ${p.enum ? codeList(p.enum) : '—'} | ${cell(p.description || '')} |`)
      }
    }
    push()
  }
}

push('---')
push()
push('## 3. godot_command 游戏内命令参考（TCP / Protocol 9）')
push()

const allCmds = Object.keys(spec.commands).sort()
push(`当前 \`command-spec.json\` 收录 **${allCmds.length}** 个游戏内命令（含内部身份探测 \`get_instance_info\`）。`)
push()
push('### 3.1 两条调用路径的区别')
push()
push('- **经 DSH `godot_command` 工具**：顶层参数为 `command`（单条字符串）、`commands`（批量数组，最多 64 条，对应 TCP `batch` 命令）或 `command: "test"`（Node 侧测试计划模式）。游戏命令自身的参数**必须放在 `params` 对象内**；`project_path`、`timeout_ms`、`detail`、`results`、`keep_indices`、`page`、`max_chars` 由插件工具层消费，不会作为游戏命令参数下发（`timeout_ms` 参与超时预算计算）。插件层还会做输出分页缓存（`page`/`cursor`）、截断（`max_chars`）、日志诊断附加（`parse_error` / `runtime_error` / `debugger_trace` 等）与结果整形。')
push('- **直连 TCP（外部 Agent 不经 DSH）**：只发送 `{"command": "<name>", "params": {...}, "id": <n>}\\n`。服务端**不做** `page`/`max_chars` 分页与截断，也不做 Node 侧的测试计划运行器（`command: "test"` 在纯 TCP 分发表中没有独立服务端分支；Node 测试计划请通过 DSH `godot_command` 调用，或自行实现测试循环发送 `run_sequence` / `eval` / `assert`）。可用 TCP 命令白名单见 `plugin/lib/constants.mjs` 的 `COMMANDS` 或下方一览。')
push()
push('### 3.2 通用值类型编码')
push()
push('| 场景 | 编码规则 |')
push('| --- | --- |')
push('| 请求基础结构 | `{"command": string, "params": object, "id": number\\|string\\|null}`，UTF-8 JSON 单行 + `\\n` |')
push('| 响应结构 | 单行 JSON 对象 + `\\n`；顶层带 `id`（回显请求 `id`，非法 JSON / 非对象回包可能无 `id`）；成功一般含 `success: true`，失败含 `error` 字符串 |')
push('| 64 位整数 | 输出：超出 ±(2^53-1) 的 `int` 编码为十进制字符串；输入：传 `{"$int64": "十进制字符串"}` 由 `_wire_decode` 还原为 Godot `int` |')
push('| 向量/变换等返回值（`_variant_to_json`） | `Vector2`/`Vector2i`→`{x,y}`，`Vector3`/`Vector3i`→`{x,y,z}`，`Color`→`{r,g,b,a}`，`Quaternion`→`{x,y,z,w}`，`Rect2`/`AABB`→`{position,size}`，`Basis`→`{x,y,z}`（三个轴向量），`Transform2D`→`{x,y,origin}`，`Transform3D`→`{basis,origin}`，Packed 数组→JSON 数组，`NodePath`/`StringName`→字符串；其他未特化 Variant 回退为字符串描述 |')
push('| 向量/颜色等写入值（`_json_to_variant` / `set_property`） | `set_property` 先按节点属性的 Godot 类型自动转换（无需 `type_hint`）；字典自动识别 `{x,y}`、`{x,y,z}`、`{r,g,b[,a]}`、`{position,size}`、`{basis,origin}` 等结构；`type_hint` 大小写不敏感，支持 `int`/`float`/`string`/`bool`/`Vector2`/`Vector2i`/`Vector3`/`Vector3i`/`Color`/`Quaternion`/`Rect2`/`AABB`/`Basis`/`Transform2D`/`Transform3D`；`type_hint` 非 String 且字符串以 `{`/`[` 开头时会先按 JSON 解析 |')
push('| `color` 专用参数（`_parse_color_param`） | 接受 `{r,g,b,a?}`（0..1 浮点）、`[r,g,b]` 或 `[r,g,b,a]` 数组、`"#rrggbb"` / `"rrggbb"` / 8 位 hex 字符串；`null` 默认红色 `(1,0,0,1)` |')
push('| 未知 `params` 键 | 服务端忽略该键并继续用默认值执行，但响应附带 `warnings`（列出未知键）与 `accepted_keys`（该命令在 `PARAM_SETS` 中声明的全部合法键） |')
push()
push('### 3.3 命令一览（' + allCmds.length + ' 条）')
push()
push('| 命令 | 实现模块 | 顶层读取键数 | action 分支 |')
push('| --- | --- | --- | --- |')
for (const name of allCmds) {
  const c = spec.commands[name]
  const actions = Object.keys(c.actions || {})
  push(`| [\`${name}\`](#${name}) | \`${moduleForCommand(name)}\` | ${(c.keys || []).length} | ${actions.length ? codeList(actions.slice(0, 8)) + (actions.length > 8 ? ` …共 ${actions.length} 个` : '') : '—'} |`)
}
push()

let currentModule = null
for (const name of allCmds) {
  const mod = moduleForCommand(name)
  if (mod !== currentModule) {
    currentModule = mod
    push(`### ${MODULE_TITLES[mod] || mod}`)
    push()
  }
  const c = spec.commands[name]
  push(`#### \`${name}\``)
  push()
  push(`- **顶层参数键（\`params\`）**：${codeList(c.keys)}`)
  const actions = Object.entries(c.actions || {})
  if (actions.length > 0) {
    push()
    push('| action | 该 action 读取的键 |')
    push('| --- | --- |')
    for (const [act, keys] of actions) {
      push(`| \`${act}\` | ${codeList(keys)} |`)
    }
  }
  const cmdEnums = (spec.enums && spec.enums[name]) || null
  if (cmdEnums && Object.keys(cmdEnums).length > 0) {
    push()
    push('枚举值：')
    push()
    for (const [k, vals] of Object.entries(cmdEnums)) {
      push(`- \`${k}\`：${codeList(vals)}`)
    }
  }
  if (Array.isArray(c.notes) && c.notes.length > 0) {
    push()
    push('语义说明（`@note`）：')
    push()
    for (const n of c.notes) push(`- ${String(n).replace(/\r?\n/g, ' ')}`)
  }
  push()
}

push('---')
push()
push('## 4. 无头静态操作与工程文件分支')
push()
push('### 4.1 `godot_headless_op`（`plugin/godot_operations.gd`）')
push()
push(`通过 \`godot --headless --path <project> --script godot_operations.gd <operation> <paramsJson>\` 拉起一次性 Godot 进程（不需要游戏在跑）。工具参数为 \`operation\`（必填，17 个枚举之一）、\`params\`（对象）、\`project_path\`、\`godot_path\`、\`timeout_ms\`。下表“读取的 \`params\` 键”由脚本函数体静态提取（无 \`params.get\` 字面量读取的项请结合实现确认）：`)
push()
push('| operation | 脚本函数读取的 `params` 键 |')
push('| --- | --- |')
for (const op of HEADLESS_OPS) {
  push(`| \`${op}\` | ${codeList(headlessOpKeys(op))} |`)
}
push()
push('> 注：`import_resources` 不走 `godot_operations.gd` 的 `match operation` 分支，而是插件层直接执行 `godot --headless --path <project> --import`，让新增原始资源生成 `.import` 文件。')
push()
push('### 4.2 `godot_project_op` 分支与键白名单')
push()
push('`godot_project_op` 工具顶层参数为 `operation`（必填）、`params`（该分支的参数对象）、`project_path`（公共项目路径，可选；`create_project` 省略时在 workspace 下新建以 `project_name` 命名的子文件夹）。`params` 内部键按 `PROJECT_OP_KEYS` 严格白名单校验，**拼错的键直接报错并列出合法键**，不会像游戏 TCP 命令那样静默忽略：')
push()
push('| operation | `params` 允许的键 | 补充说明 |')
push('| --- | --- | --- |')
const opNotes = {
  create_project: '参数键：`project_name`（必填语义见工具描述）、`directory?`（相对子目录）、`dotnet?`、`features?`（数组 / 逗号串 / `PackedStringArray(...)`，引擎版本读真实二进制）。写入前保证 `project.godot` 可被 Godot 解析。',
  create_script: '`script_path`（必填）、`extends`、`class_name`、`methods`、`source`（显式源码优先于模板生成）。',
  set_setting: '`section`、`key`、`value`、`value_type`（`auto|raw|string|bool|int|float|string_array|vector2i`）。缺 section 自动建段。',
  manage_autoloads: '`action`（`list|add|remove`）、`name`、`script_path`、`enabled`。',
  manage_input_map: '`action`（`list|add|remove`）、`action_name`、`key`、`keycode`、`deadzone`，写入 Godot 4 `physical_keycode`。',
  manage_export_presets: '`action`（`list|add|remove`）、`name`、`platform`、`runnable`，编辑 `export_presets.cfg`。',
  export: '`preset_name`、`output_path`、`debug?`、`godot_path?`，走无头导出（`godot_run_headless` 同级的子进程通道）。',
}
for (const op of PROJECT_OPS) {
  push(`| \`${op}\` | ${codeList(PROJECT_OP_KEYS[op])} | ${cell(opNotes[op] || '')} |`)
}
push()

const outPath = join(root, 'docs/api-reference.md')
const content = lines.join('\n').replace(/\n{3,}/g, '\n\n')
if (process.argv.includes('--check')) {
  const current = existsSync(outPath) ? readFileSync(outPath, 'utf8') : ''
  if (current !== content) {
    console.error('docs/api-reference.md is out of date. Run `npm run docs:api`.')
    process.exit(1)
  }
  console.log('docs/api-reference.md is up to date')
} else {
  writeFileSync(outPath, content)
  console.log(`Wrote ${outPath} (${Buffer.byteLength(content, 'utf8')} bytes)`)
}
