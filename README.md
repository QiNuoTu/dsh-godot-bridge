<img src="https://raw.githubusercontent.com/QiNuoTu/dsh-godot-bridge/main/assets/banner.jpg" width="100%" alt="dsh-godot-bridge — DeepSeek Harness 与运行中 Godot 游戏之间的桥">

# dsh-godot-bridge

[![version](https://img.shields.io/badge/version-0.1.6-58a6ff?style=flat-square)](https://github.com/QiNuoTu/dsh-godot-bridge/releases)
[![DSH](https://img.shields.io/badge/DSH-0.2.2%20~%200.3.0-1f6feb?style=flat-square)](https://github.com/deepseek-ai/deepseek-harness)
[![Godot](https://img.shields.io/badge/Godot-4.x-478cbf?style=flat-square&logo=godotengine&logoColor=white)](https://godotengine.org)
[![license](https://img.shields.io/badge/license-MIT-3fb950?style=flat-square)](LICENSE)
[![based on](https://img.shields.io/badge/based%20on-Smalldy%2Fgodot--bridge-8b949e?style=flat-square)](https://github.com/Smalldy/godot-bridge)

**[中文](README.md) · [English](README.en.md)**

DSH 插件：通过 TCP 交互服务器驱动Godot 4.x ；17 个工具，覆盖场景检视，场景搭建、输入注入、截图、eval、无头运行与项目文件编辑。

> **本仓库是 [Smalldy/godot-bridge](https://github.com/Smalldy/godot-bridge) 的修复版。** 与原作者无隶属关系。

## 环境要求

| | |
|---|---|
| DSH | **≥ 0.2.2（含 rc），< 0.3.0** |
| Godot | 4.x（在 4.7.2 上测试） |
| Node | ≥ 18 |

## 安装

```bash
dsh plugin --profile web add github:QiNuoTu/dsh-godot-bridge
```

重启 DSH 后设置一次引擎路径——插件页 → dsh-godot-bridge → **Godot 可执行文件路径**，或让模型调用 `godot_set_engine_path`。

## 工具

| 分组 | 工具 |
|---|---|
| 引擎与实例 | `godot_set_engine_path` · `godot_ping` · `godot_run_project` · `godot_stop_project` · `godot_get_debug_output` |
| 运行时交互 | `godot_command` · `godot_screenshot` |
| 无头执行 | `godot_run_headless` · `godot_headless_op` · `godot_validate_script` |
| 项目与导出 | `godot_set_project_setting` · `godot_manage_autoloads` · `godot_manage_input_map` · `godot_manage_export_presets` · `godot_create_script` · `godot_create_project` · `godot_export_project` |

`godot_command` 携带约 100 条游戏内命令（场景树、属性、输入、动画、物理、UI、音频、网络）。参数键名见 [`.agents/skills/godot-command-api/references/parameters.md`](.agents/skills/godot-command-api/references/parameters.md)，由服务端源码生成。

### 两条必须遵守的规则

**只用 `godot_*` 工具启动 Godot。** Godot 启动时写 `user://` 日志；文件沙箱会拦截 shell 派生进程的写入，引擎以 signal 11 崩溃。插件改为经不受沙箱约束的 subprocess 服务启动。

**不要自行终止 Godot 进程。** 从编辑器启动的实例与编辑器共用进程。`godot_run_project` 对运行中的同项目实例是接管而非重复启动，`godot_stop_project` 拒绝终止非本插件启动的实例。

## 相对上游的修复

- `godot_run_headless` 可用（上游报 `subprocess is not defined`）
- `await_signal` 改为非阻塞两段式（`await_signal` → `await_signal_poll`），并回传信号实参
- 参数类型不匹配返回可读错误，不再静默超时
- `viewport` / `environment` 无显式 `action` 时不再创建节点
- 协议版本握手：旧版游戏内 autoload 会被明确报错，而不是静默接管
- 无头运行不再尝试占用交互端口

## 开发

```bash
npm run check     # 插件契约检查
npm test          # 回归测试（协议守卫 + 参数封装）

# 需要本机 Godot 的实机回归（信号参数传递）
$GODOT --headless --path . --script scripts/test/signal_arity.gd
```

## 许可证

MIT
