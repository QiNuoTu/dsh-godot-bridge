<img src="https://raw.githubusercontent.com/QiNuoTu/dsh-godot-bridge/main/assets/banner.jpg" width="100%" alt="dsh-godot-bridge — a bridge between DeepSeek Harness and a running Godot game">

# dsh-godot-bridge

[![version](https://img.shields.io/badge/version-0.1.6-58a6ff?style=flat-square)](https://github.com/QiNuoTu/dsh-godot-bridge/releases)
[![DSH](https://img.shields.io/badge/DSH-0.2.2%20~%200.3.0-1f6feb?style=flat-square)](https://github.com/deepseek-ai/deepseek-harness)
[![Godot](https://img.shields.io/badge/Godot-4.x-478cbf?style=flat-square&logo=godotengine&logoColor=white)](https://godotengine.org)
[![license](https://img.shields.io/badge/license-MIT-3fb950?style=flat-square)](LICENSE)
[![based on](https://img.shields.io/badge/based%20on-Smalldy%2Fgodot--bridge-8b949e?style=flat-square)](https://github.com/Smalldy/godot-bridge)

**[中文](README.md) · [English](README.en.md)**

DSH Plugin: Enables interaction with Godot 4.x through TCP server; 17 tools covering scene inspection, scene building, input injection, screenshotting, eval, headless running, and project file editing.

> **This is a fix fork of [Smalldy/godot-bridge](https://github.com/Smalldy/godot-bridge).** Not affiliated with the upstream author.

## Requirements

| | |
|---|---|
| DSH | **≥ 0.2.2 incl. rc, < 0.3.0** |
| Godot | 4.x (tested on 4.7.2) |
| Node | ≥ 18 |

## Install

```bash
dsh plugin --profile web add github:QiNuoTu/dsh-godot-bridge
```

Restart DSH, then set the engine path once — Plugins → dsh-godot-bridge → **Godot engine path**, or let the model call `godot_set_engine_path`.

## Tools

| Group | Tools |
|---|---|
| Engine & instance | `godot_set_engine_path` · `godot_ping` · `godot_run_project` · `godot_stop_project` · `godot_get_debug_output` |
| Runtime interaction | `godot_command` · `godot_screenshot` |
| Headless | `godot_run_headless` · `godot_headless_op` · `godot_validate_script` |
| Project & export | `godot_set_project_setting` · `godot_manage_autoloads` · `godot_manage_input_map` · `godot_manage_export_presets` · `godot_create_script` · `godot_create_project` · `godot_export_project` |

`godot_command` carries ~100 in-game commands (scene tree, properties, input, animation, physics, UI, audio, networking). Parameter keys are documented in [`.agents/skills/godot-command-api/references/parameters.md`](.agents/skills/godot-command-api/references/parameters.md), generated from the server source.

### Two rules that matter

**Start Godot only through `godot_*` tools.** Godot writes `user://` logs at startup; the file sandbox blocks those writes for shell-spawned processes and the engine dies with signal 11. The plugin spawns Godot via the unconfined subprocess service.

**Never kill a Godot process yourself.** An editor-launched instance shares the editor process. `godot_run_project` adopts a running instance instead of duplicating it, and `godot_stop_project` refuses instances it did not start.

## Fixes over upstream

- `godot_run_headless` works (upstream: `subprocess is not defined`)
- `await_signal` is non-blocking two-phase (`await_signal` → `await_signal_poll`) and carries signal arguments
- Type-mismatched parameters return readable errors instead of silent timeouts
- `viewport` / `environment` no longer create nodes without an explicit `action`
- Protocol version handshake: stale in-game autoloads are reported, not silently adopted
- Headless runs no longer attempt to bind the interaction port

## Development

```bash
npm run check     # plugin contract
npm test          # regression suite (protocol guards + param wrapping)

# on-machine regression that needs a Godot binary (signal argument passing)
$GODOT --headless --path . --script scripts/test/signal_arity.gd
```

## License

MIT
