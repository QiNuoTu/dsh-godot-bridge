<img src="https://raw.githubusercontent.com/QiNuoTu/dsh-godot-bridge/main/assets/banner.jpg" width="100%" alt="dsh-godot-bridge — a bridge between DeepSeek Harness and a running Godot game">

# dsh-godot-bridge

[![version](https://img.shields.io/badge/version-0.3.0-58a6ff?style=flat-square)](https://github.com/QiNuoTu/dsh-godot-bridge/releases)
[![DSH](https://img.shields.io/badge/DSH-0.3.0%20~%200.4.0-1f6feb?style=flat-square)](https://github.com/deepseek-ai/deepseek-harness)
[![Godot](https://img.shields.io/badge/Godot-4.8-478cbf?style=flat-square&logo=godotengine&logoColor=white)](https://godotengine.org)
[![license](https://img.shields.io/badge/license-MIT-3fb950?style=flat-square)](LICENSE)
[![based on](https://img.shields.io/badge/based%20on-Smalldy%2Fgodot--bridge-8b949e?style=flat-square)](https://github.com/Smalldy/godot-bridge)

**[中文](README.md) · [English](README.en.md)**

DSH plugin for **full-stack Godot 4.x game development**. AI drives the engine through its in-game TCP interaction server: inspect and build scenes, inject input, look at screenshots, edit project files, export.

No editor and no hand-started engine required: the tools bring it up themselves — `godot_run_project` for an interactive instance, `godot_run_headless` for a headless batch — and manage the lifecycle too: an instance already running the same project is adopted rather than duplicated, and only processes this plugin started are ever stopped.

Two on-demand skills ship alongside: `godot-bridge` (the tool operating contract) and `godot-4-development` (full-stack development knowledge covering renderer choice, 2D/3D graphics and physics, GDScript/C#, shaders, audio, animation, UI, i18n and export).

Planning, coding, scene assembly, debugging, screenshot verification and releasing — one plugin covers the whole loop, not just a set of remote-control commands.

> **This repository is a fix fork of [Smalldy/godot-bridge](https://github.com/Smalldy/godot-bridge).** The in-game TCP interaction server, the command set and all Godot-side GDScript come from that project — thanks to [Smalldy](https://github.com/Smalldy) for the foundation. Not affiliated with the upstream author.
>
> Thanks also to [akira399/dsh-godot-skill](https://github.com/akira399/dsh-godot-skill) (the `godot-4-development` skill, MIT) and [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) (the host framework). Full credits [below](#credits).
>
> 🤖 **If you are using Codex (OpenAI Codex CLI / Codex desktop), please use the dedicated Codex-native version instead: [KKqqCat/codex-godot-bridge](https://github.com/KKqqCat/codex-godot-bridge)**. Go to that repository and follow its README for Codex setup (its stdio MCP channel, `install.ps1` registration and usage guide are maintained there). This repository targets the **DeepSeek Harness (DSH)** plugin ecosystem. Special thanks to `codex-godot-bridge`: many of our capabilities — deep freeze and frame stepping, `wait_for`, semantic `ui`, state snapshots, event clips, screenshot comparison, non-invasive launch and save/desktop isolation, test plans, output shaping and 64-bit integer handling — were adopted or merged from it. The two are sibling projects serving different hosts and borrowing from each other.

## Requirements

| | |
|---|---|
| DSH | **≥ 0.3.0 incl. rc, < 0.4.0** |
| Godot | 4.x (tested on **4.8.stable**) |
| Node | ≥ 24.22.3 (or ≥ 26.13.1) — DSH 0.3's own requirement |

> **From 0.2.0 on, the DSH 0.2.2 baseline is no longer supported.** DSH 0.3 replaced the tool-visibility model: the
> step-time condition in `ctx.tools.register(tool, { when })`, `ResolvedToolSet` and `ToolActivationContext` are gone,
> and per-agent declaration through `AgentToolRegistry` took over. The plugin had to follow, so `engines.dsh` now says
> `>=0.3.0-0 <0.4.0`: installing it on 0.2.x is refused outright instead of half-working. Deployments that must stay on
> 0.2.2 / 0.2.3 should stay on **0.1.18** (`npm i dsh-godot-bridge@0.1.18`); that line only gets safety fixes.

## Install

From npm (recommended):

```bash
dsh plugin --profile desktop add dsh-godot-bridge
```

Or install the package directly and inspect it first:

```bash
npm install -D dsh-godot-bridge
npx -p @deepseek-ai/dsh dsh plugin --profile desktop add dsh-godot-bridge
```

From GitHub source:

```bash
dsh plugin --profile web add github:QiNuoTu/dsh-godot-bridge
```

Restart DSH, then set the engine path once — Plugins → dsh-godot-bridge → **Godot engine path**, or let the model call `godot_set_engine_path`. This project tests against the Steam build of 4.8: `D:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe`.

> After upgrading to 0.1.7, restart DSH and re-run `godot_run_project`: the in-game autoload protocol moved to 4, and older instances are now rejected explicitly instead of being silently adopted.
>
> Going from 0.1.x to 0.2.0 also needs a DSH restart: DSH itself moves from 0.2.2/0.2.3 to 0.3.0 and the plugin registers its tools a different way (see the note above). Tool names, parameters and results are unchanged, and so is skill/gating behaviour.
>
> Upgrading from 0.2.x to 0.3.0: restart DSH and call `godot_run_project` again — the protocol bumps to 8, stale instances are rejected explicitly and `autoload/mcp_interaction_server.gd` is rewritten. The two new tools `godot_run_sequence` / `godot_profile` are gated by the skills like every other `godot_*` tool; existing tools and commands stay compatible.
>
> Upgrading from 0.3.0 to 0.4.0: restart DSH and call `godot_run_project` again so the autoload is rewritten; the protocol stays 8 and existing tools/parameters remain compatible. `godot_command` gains `wait_for`, `state`, `ui` and `clip`, and `pause_game`/`step_frames`/`await_signal`/`key_press`/`screenshot`/`capture_sequence`/`get_scene_tree`/`profile`/`run_sequence` gain optional parameters while keeping old call shapes working.
>
> 0.2.3 (back on the 2.0 baseline with only the patch version bumped; full merge of codex fork value): protocol rises to **9**. `godot_run_project` now uses a **non-invasive external launcher** (`--script launch.gd`) — it never writes `autoload/mcp_interaction_server.gd` into your project and never edits `project.godot`. `user://` is isolated by default (`session` mode); on Windows `background:true` (default) runs on a private non-input desktop with a cursor guard. Pass `background:false` / `user_data:"shared"` for a visible window or the normal save directory. Restart DSH and re-run `godot_run_project` after upgrading (instances below protocol 9 are rejected explicitly).

## Tools

| Group | Tools |
|---|---|
| Engine & instance | `godot_set_engine_path` · `godot_ping` · `godot_run_project` · `godot_stop_project` · `godot_get_debug_output` |
| Runtime interaction | `godot_command` · `godot_screenshot` · `godot_command_spec` · `godot_run_sequence` · `godot_profile` |
| Headless | `godot_run_headless` · `godot_headless_op` · `godot_validate_script` |
| Project & export | `godot_project_op` — one entry point, seven branches: `create_project` · `create_script` · `set_setting` · `manage_autoloads` · `manage_input_map` · `manage_export_presets` · `export` |

`godot_project_op` validates parameters per branch: a misspelled or extra key is rejected with that branch's accepted keys instead of silently doing nothing.

`godot_command` carries ~100 in-game commands (scene tree, properties, input, animation, physics, UI, audio, networking) and accepts **`commands=[{command, params}, ...]`** to run several commands in ONE call and ONE round trip, returning `{success, count, results: [{command, ...response}]}` in order. Each command's parameter keys and valid actions are extracted from the server source: run `npm run docs:params`, which writes `.agents/skills/godot-command-api/references/parameters.md` and `plugin/command-spec.json`.

`godot_command_spec` looks those keys up on demand: no arguments lists the commands, `command` gives that command's actions and top-level keys, and adding `action` narrows it to that branch. Every call returns only the current slice, never the whole table. The index it reads is also generated to `plugin/command-spec.json` and ships with the package.

### Loaded on demand (skill + tool gating)

When the host provides the `skills` service (`@deepseek-ai/dsh-skill` plus `dsh-tool-skill`), the plugin switches to on-demand mode, and unrelated tasks stop paying for Godot every turn. Two skills ship with the package:

| Skill | Content | Load it when | Origin |
|---|---|---|---|
| `godot-bridge` | Tool operating contract: launch channel, instance ownership, debugger vs eval, ports and protocol | Before using any `godot_*` tool | This repository |
| `godot-4-development` | Godot 4 full-stack development knowledge: renderers, 2D/3D, GDScript/C#, shaders, animation, UI, export | Writing scripts, building scenes, implementing gameplay | Merged from [akira399/dsh-godot-skill](https://github.com/akira399/dsh-godot-skill) (MIT) |

`godot-4-development` is split into a main file plus 24 references: the main file keeps only the must-read parts (core concepts, renderer choice) and two indexes, about 1,365 tokens on load. The 20 domains (platform/export, editor, 2D/3D graphics and physics, shaders, scripting, audio, import, input, navigation, networking, i18n, window/OS, mobile/XR, GUI, animation, files, misc) each get a file, alongside four general references (project layout, workflow, node selection, code templates) — all under `references/`, 0.5–1.5 KB each, read on demand.

- The **14 `godot_*` tools** are visible only to an agent that loaded either skill. Two ways to load one: the model calls `skill` on its own from the description, or the user types `/godot-bridge` or `/godot-4-development`. After a `resume` or `fork`, the `godot_*` declarations retained in the request header restore the state — no reload needed.
- The mechanism is DSH 0.3's: the definitions live in a standalone `AgentToolRegistry`, and `set(agent, names)` declares which of them one agent currently sees (0.2's `register(tool, { when })` step-time condition was removed by DSH). Gating is therefore **per agent**: a session that never loaded a skill does not see these tools and does not pay for their schemas.
- Contract and tools are driven by one state. Without that service the plugin falls back to resident prompt sections plus always-visible tools, so behavior never regresses. `skills` is an optional dependency and is deliberately absent from the entry's `inject` array — a host without it must still load the plugin.
- Four safety nets — no `skills` service, skill registration failure, the `skill` tool itself being invisible, and a skill that registers but fails to load — each restore the full list. Spend a few extra tokens rather than brick the plugin.

> `godot-4-development` now ships in this repository (`plugin/skills/godot-4-development/`), so **you no longer need** to install `dsh-godot-skill` separately — both register the same name, and installing both only adds a shadowed duplicate to the catalog.

### Two rules that matter

**Start Godot only through `godot_*` tools.** Godot writes `user://` logs at startup; the file sandbox blocks those writes for shell-spawned processes and the engine dies with signal 11. The plugin spawns Godot via the unconfined subprocess service.

**Never kill a Godot process yourself.** An editor-launched instance shares the editor process. `godot_run_project` adopts a running instance instead of duplicating it, and `godot_stop_project` refuses instances it did not start.

**Stop the background engine when a development round is done.** Call `godot_stop_project` once runtime verification is finished instead of leaving the plugin-managed Godot process running; for adopted external instances, press F8 in the editor or quit in-game.

## Tested

A dedicated test project (**Godot 4.8.stable** — the Steam build, `godot.windows.opt.tools.64.exe` — Forward+, RTX 3060), driven entirely through `godot_*` tools — no editor, no hand-edited project files. Every change was verified as "set a value → take a screenshot → look at it": a `success` receipt does not count, a changed frame does.

> 4.8 is the test baseline from 0.2.0 on (the 0.1.x numbers were first taken on 4.7.2). Re-run on 4.8 this round and passing: real-engine signal arity (`RESULT=PASS`), a headless batch (`HEADLESS_OK total=4950 engine=4.8-stable (steam)`), the `-d`-is-consumed command-line fact, and the signal 11 crash when writing `quit` inside the local debugger — the last two behave exactly as on 4.7.2, and the tests follow.

### Performance

| Metric | Before | After | Gain |
|---|---|---|---|
| Ordinary command (get_property / scene tree / eval) | 790–824 ms | **26–29 ms** | ~28× |
| Screenshot | 942 ms | **73–94 ms** | ~11× |
| 8-command batch | — | 224 ms | — |
| 100 consecutive commands | — | 2668 ms (**27 ms each**) | — |

The diagnosis: a raw TCP client sending 6 commands on one connection took about **1 ms each** — of those 800 ms, the engine accounted for 1 ms and the rest was the plugin spawning a `node` process per command. Moving to an in-process long-lived connection brought it back to milliseconds.

Commands travel over one long-lived socket inside the plugin process (responses matched by `id`, serialized per port — the server rejects concurrent requests with `_busy`). If the connection cannot be established it falls back to the spawn path, matching the old behavior. A timeout **after** a request was sent is never retried, so a command with side effects cannot run twice. Eight concurrent commands take the same time as eight serial ones — the server still handles them one at a time, which is not a bottleneck at 26 ms a call.

After 100 consecutive commands, object count (1528), node count (10) and orphan count (0) showed no drift, with 5 bytes of memory growth — no sign of a leak.

### Coverage

124 callable game commands in total (61 with action branches, 63 direct; the server index has 125 including the internal `get_instance_info`; plus the Node-side `command:"test"` test-plan mode in `godot_command`), verified by domain:

**2D**: scene tree / UI / performance queries, keyboard and mouse injection, touch, property reads and writes, method calls, `eval`, scene instantiation and switching, physics frame stepping, signals, group and class search.

**3D**: rendering and screenshots, material hot-swapping, runtime object creation, camera control, RigidBody3D free fall (theoretical 0.2, stopped at 0.190), raycasts, particles, environment fog and glow.

**I/O and system**: audio playback and buses (Master=0.5 resolves to `-6.02 dB`, correct), navigation mesh creation and path solving (`total_length 11.3137` = √128, exact), `http_request`, `websocket`, headless batches (`HEADLESS_OK total=4950 engine=4.8-stable (steam)`), asynchronous signals (`await_signal` → trigger → `await_signal_poll` returns `args: [1]`), and gamepad axes.

One cross-process detail: a headless instance prints `McpInteractionServer: Stopped` and releases the port, and the interactive instance stays `responsive: true` afterwards — the two do not interfere.

### Fixed in this round (all re-verified)

| Problem | Fix |
|---|---|
| 800 ms per-command latency | In-process long-lived connection, 26–29 ms |
| `get_property` returned `success/null` for a missing property | Reports an error with `available_properties` |
| Screenshots only came back as base64 | `save_path` writes the PNG and returns `path` |
| `environment` declared only `get` but accepted `set` | Branch made explicit, `actions` is `["get","set"]` |
| Missing action behaved ambiguously | Explicit `action is required: get or set` |
| Unknown parameter keys were dropped silently | Response carries `warnings`, valid keys still apply |
| `navigation_3d bake` reported success on an empty mesh | Response carries `polygon_count` / `vertex_count`; 0 means `success:false` |
| `http_request` reported success with no response at all | `status_code 0` → `success:false`, with a `request_result` reason |
| `websocket connect` reported success when the handshake failed | Only `OPEN` counts; response carries `connected` / `state` |
| Business timeouts were mislabelled `bridge timeout / unresponsive` | Only real transport silence gets the generic diagnosis; `http_request` and friends pass their own timeout result through |
| `eval` compile failure returned just an error 43 | The plugin scrapes Godot's `Parse Error:` from the process stderr and maps it to your snippet's line; the per-compile `gdscript://` pseudo-path is dropped |
| `key_press` with `key` released after one frame without saying so | The response states it is a one-frame tap and points at `action` + `pressed` for held keys |
| `godot_command_spec` looked up one command per round trip | New `commands` array resolves up to 12 in one call |
| The spec had keys but no semantics | `## @note` above a command function now ships with the index: `godot_command_spec` returns `notes`, and `parameters.md` gains a "semantic notes" section |

The first six are "documented contract vs actual behavior"; the next three are the same root cause on the I/O side — **failure folded into success**. The last one is the reverse: **a success receipt folded into a failure** — the server had already answered with `status_code 0` and a reason, but the client matched the word "timeout" in the error text and overwrote it with a "bridge is stuck" diagnosis, dropping `request_result` and `hint`.

### Round two: the file that Godot refused to parse, the false pass, and "results must be lossless JSON"

Four issues found on a real project. The first two are one causal chain:

| Problem | Fix |
|---|---|
| `create_project` wrote `config/features=` with an empty value, and Godot abandoned the whole file | `features` now accepts an array, a comma string or a raw `PackedStringArray(...)` and always normalizes to a non-empty value; the version is read from the real engine (`godot --version`) instead of a hardcoded `"4.7"`, and the line is omitted when detection fails; every write is statically checked and **refused** if Godot could not parse the result |
| Fallout: `godot_validate_script` reported every autoload reference as `Identifier "Game" not declared`, hiding the real error (Variant inference) | An empty value makes Godot drop the **entire** project.godot, so autoloads do not exist and those errors are cascades. The report now carries `project_file_error` + `cascading: true` and says "fix project.godot first — these are not N script bugs" |
| Validation only understood `SCRIPT ERROR:`, so an unopenable/unloadable target returned `valid: true` | Parsing moved into `lib/validate-report.mjs`: prefix-less failures (`Attempt to open script`, `Failed loading resource`) now fail with `load_error`, and engine noise that survives a clean compile lands in `engine_errors` instead of a fake all-green |
| Result field names drifted: `exit_code` vs `exitCode`, so reading the other one returns `undefined` | Every result leaves through one snake_case normalizer; internal `exitCode` / `debuggerTrace` are caught by `FIELD_ALIASES` and can no longer leak |
| `run_code` failing with `code run failed (invalid-output): program completion must be lossless JSON` | Results are now normalized to lossless JSON (`undefined`, `NaN`, `Infinity`, `-0`, `Map`, `Set`, `Date`, class instances, cycles), and when anything was changed the result carries `json_formatted` explaining what was fixed and what to return next time. Clean results get no extra field |

Verified against a real Godot **4.8.stable**: an empty `config/features=`, a freshly generated project, Variant inference, a syntax error and a missing target — five inputs, each compared line by line with the raw engine output. The suite grew from 90 to 117 tests (`project-create`, `json-lossless`, `validate-report`; fixtures taken from real engine output). The 0.2.0 migration added 2 more activation cases; 0.2.1 added the `batch` group and create_project subfolder/safety cases; 0.2.2 adds `project-path` / `screenshot-output` / `eval-runtime` groups, for **163 tests** today.

### Round three: eight rough edges reported from a real project (0.2.1)

| Problem | Fix |
|---|---|
| One tool call per command felt heavy | `godot_command` accepts `commands=[{command, params}, ...]`; the server adds a `batch` command that runs them in order in ONE call and ONE round trip, returning `results` positionally. A failing item does not stop the rest (protocol bumped to 6) |
| A returned `undefined` triggers `invalid-output` | The skill and resident prompt put the lossless-JSON rule up front and give the two direct fixes: guard optional fields with `?? null` (`{ value: maybe ?? null }`) or return `JSON.parse(JSON.stringify(x))`; tool output is still normalized automatically with `json_formatted` |
| An unquoted eval dict key only said `Identifier need not declared` | The skill, `@note` and compile-failure checklist now say `{"need": ...}`; the plugin recognizes the identifier in Godot\'s parse error and adds `eval_fix`: `Dictionary keys must be quoted...` |
| Eval wrapper `func _run():` pitfalls | The checklist names `:=` on a Variant (use `var x: Variant = ...` or plain `=`), block-scoped if/for/while variables, and `$Path`/`self` pointing at a detached Node (use `get_tree().root.get_node("/root/...")`); Variant-inference failures also get `eval_fix` |
| Never launch Godot via shell (signal 11) | Launch channel is the first section of the skill, stating Godot must start through `godot_*` tools; `sandbox-crash` diagnosis says the channel, not the project, is the cause |
| `create_project` put the project at the workspace root | When `project_path` is omitted it now creates a subfolder named after `project_name` (`Neon Shaker` → `neon_shaker/`) and returns the final `project_path`; a new `directory` picks another relative subfolder (`..`, drive letters and absolute paths are rejected); an explicit `project_path` keeps the old exact-folder behavior |
| Input injection blind spots: ESC missing some UI, unstable 3D coords | `key_press` adds `route: "viewport"` (Viewport.push_input) and unknown-key errors list `available_keys`; `click` adds `node_path` (Control centre, or Node3D unprojected through the active camera) and `world_position: {x,y,z}`, with `resolved_from` in the response |
| Cryptic errors naming fields that do not exist in 4.8 | Unknown parameter keys return `accepted_keys`; `spawn_node` validates properties and returns `available_properties`; `set_shader_param` returns `available_parameters` for unknown uniforms; headless `modify_node` / `create_resource` / `manage_resource` fail on unknown properties and print `Available properties: ...` |

Verified: **138 tests pass** (new `batch` group plus create_project subfolder/safety cases); on a live Godot 4.8.stable (Steam build) headless project we checked ordered `batch` execution and nested-batch rejection, `click` coordinate resolution for Control / Node3D / `world_position`, both `key_press` routes, unknown-key `accepted_keys`, `spawn_node` property lists, eval compile hints, and `modify_node` printing the real property list for an unknown property.

### Round four: relative paths, inline screenshots, eval runtime errors and cleanup (0.2.2)

| Problem | Fix |
|---|---|
| `project_path: "."` could not find scripts unless an absolute workspace path was given | New `lib/project-path.mjs`: relative paths resolve against the workspace root (`.` is the workspace root) in `godot_run_project` / `godot_run_headless` / `godot_headless_op` / `godot_validate_script` / `godot_project_op` / `godot_command` / `godot_screenshot`, preserving Windows/POSIX separator style |
| Screenshot to a missing directory only said error 7; viewing the image needed CUA or an extra tool | `screenshot` creates missing parent directories (absolute / `user://`, returning `directory_created` / `resolved_path`) and maps failures to `ERR_FILE_*` + `error_name` + `hint`; `godot_screenshot` saves the PNG as a DSH attachment and returns it as an inline image block the model can actually look at (falls back to plain JSON without an attachment service; the model-facing text copy omits duplicate base64) |
| New assets failed in `load_sprite` because they were not imported | `godot_headless_op` adds `import_resources` (runs `godot --headless --path <project> --import`); `load_sprite` now detects an existing file missing its `.import` and points at that operation |
| First fps reading from `godot_run_project` showed 1 | `get_performance` marks startup readings `fps_provisional: true` and computes `1/frame_time` (`fps_source`, raw `fps_monitor` kept); returns null if frame time is not ready instead of reporting 1; warm-up uses process frames because `frames_drawn` can stay 0 in headless mode |
| eval runtime errors only appeared in debug output and a null result looked mysterious | A read-only debug mark captures only stderr produced by this command (without advancing the `godot_get_debug_output` cursor); eval responses carry `runtime_error` / `runtime_errors` + `hint`, and a null `note` names the captured error; `previously freed` errors suggest `call_deferred("queue_free")` |
| Calling `queue_free()` on a node while its `_input` callback runs caused freed-access errors in debug mode | Skill, eval `@note` and tool descriptions state the lifecycle rule: defer freeing a node that is executing a callback; runtime errors of that shape also carry the fix suggestion |
| Plugin-launched background engine left running after a development round | Skill, resident prompt and the `godot_run_project` response (`cleanup_hint`) all tell the model to finish with `godot_stop_project`; adopted external instances use F8 / quit in-game |

Verified: **163 tests pass** (new `project-path` / `screenshot-output` / `eval-runtime` groups); live Godot 4.8.stable (Steam build) runs checked windowed screenshots creating deep missing folders and resolving `user://`, readable errors for relative and `res://` paths, `--import` actually producing `.import`, no bogus 1 for the first fps reading, and the captured `SCRIPT ERROR` runtime format.

### Round five: nine enhancements from real-project feedback (0.3.0)

| Problem | Fix |
|---|---|
| `godot_stop_project` killed the process outright, bypassing the game's own cleanup; leaked resources still exited with code 0 and looked like a project bug | New `quit` command: propagates `NOTIFICATION_WM_CLOSE_REQUEST` to the whole tree and emits `Window.close_requested`, so the game releases audio/resources and quits through its own close path. `godot_stop_project` is graceful by default (waits `grace_ms`=3000, terminates only on timeout) and returns `exit_report`: `exit_method`, `exit_code`, `runtime_seconds`, `avg_fps`, script/engine errors, warnings, `orphan_nodes`, `leaked_objects`, `leaked_resources` (named under verbose), exit-phase log excerpt, `clean_shutdown`, `hint` |
| Continuous screenshots dragged FPS down; screenshots only came back as base64 | `screenshot` adds `format` (png/jpg), `quality` 1-100, `region` crop, `width`/`height`/`scale` resize, `return_image:false` (write the file only: no base64 / no inline image), `async` (default true: encode/save on worker threads while the game keeps rendering); captures at `RenderingServer.frame_post_draw` without waiting an extra frame |
| No precise time control — a 0.8 s explosion is easy to miss | New `pause_game`, `step_frames` (unfreezes for exactly one frame then pauses again), `capture_sequence` (exact frame offsets or count/every saved to disk), `record_video` (frame image sequence + manifest; launch `movie_path` for a real AVI via Godot `--write-movie`), `capture_on_event` + `capture_on_event_poll` (condition expression or node signal triggers, `post_frames`, cooldown, timeout, cancel) |
| A 206-node scene tree already cost ~10.8k characters | `get_scene_tree` adds `root_path`, `max_depth`, `type_filter` (subclass matching), `name_filter` (`*`/`?` wildcards), `summary` (structural stats only) and `changes_only` (incremental added/removed/type_changed flat diff against the previous call for the same `root_path`) |
| No scripted test sequence / assertions | New `run_sequence` command and `godot_run_sequence` tool: `key`, `key_hold`, `key_release`, `action`, `wait_frames`, `wait_physics_frames`, `wait_ms`, `wait_seconds`, `wait_until`, `eval`+`store`, `click`, `assert`, `capture`, `capture_frames`, `check_errors` in one call; returns assertions, captures, vars, errors, perf_start/end and elapsed; the plugin scans SCRIPT ERROR/ERROR output from the call for `check_errors` |
| Launch options could not pass `--verbose`, game args, resolution, fixed FPS or an isolated save dir | `godot_run_project` adds `verbose`, `user_args` (after `--`, readable by `OS.get_cmdline_user_args()`), `resolution`, `position`, `fixed_fps`, `max_fps`, `movie_path` and `user_data_dir` (overrides APPDATA/XDG_DATA_HOME/HOME to isolate `user://` from real player saves); all validated before spawn and echoed in `launch_options` |
| Performance only had snapshots | New `profile` command and `godot_profile` tool (`start`/`stop`/`status`/`reset`): in-engine per-frame sampling returns avg/min/max FPS, 1% low, 0.1% low, frame time avg/median/p95/p99/max, CPU/physics time, memory/object/node/orphan trends, draw calls/primitives, video memory and the slowest frames; exports the full per-frame series as `.json` or `.csv` |
| Custom-drawn HUDs have no clickable nodes | New `ui_regions` command and game-side API `McpInteractionServer.register_ui_region / unregister_ui_region / clear_ui_regions / get_ui_region(s)`: register `id`, `label`, `rect` (or a Control `node_path` resolved live), `state`, `enabled`, `visible`, `method`/`signal_name`; `click` mode injects a real mouse press/release at the centre (custom `_input`/`_gui_input` sees it), `invoke` calls the method or emits the signal, and the server emits `ui_region_activated` |
| New capabilities lacked a parameter contract | Every new command is in `godot_command_spec` and the `references/parameters.md` index; protocol bumps to 8 (stale instances are rejected explicitly); `COMMANDS` now lists 119 commands |

Verified: **203 tests pass** (new `launch-options`, `exit-report` and `sequence-tool` groups); `npm run check` passes; live Godot 4.8.stable runs verified graceful exit (the game's `NOTIFICATION_WM_CLOSE_REQUEST` cleanup log appears in `exit_report`), leaked object/resource names and exit-phase logs under verbose, forced termination when `grace_ms` expires, launch with `leak` user args plus `resolution`/`verbose`, `user_data_dir` isolation (`get_instance_info.user_dir` inside the isolated root), `step_frames` advancing exactly 5 frames, paused `capture_sequence`, `record_video` + manifest, `profile` JSON/CSV, `ui_regions` real mouse clicks reaching custom `_input`, `run_sequence` assertions/captures/runtime `SCRIPT ERROR` checks, `capture_on_event` conditions/arg-bearing signals/timeout/cancel, and `--write-movie` producing an AVI (note `--write-movie` needs the windowed renderer; Godot's headless dummy renderer crashes on it).

### Round six: merging useful capabilities from the codex downstream fork (0.4.0)

Selected the improvements from our sibling project [`KKqqCat/codex-godot-bridge`](https://github.com/KKqqCat/codex-godot-bridge) that matter most for driving and testing games and fit this plugin's architecture (the Codex/stdio transport is never merged; its non-invasive launcher and desktop isolation were later adopted in 0.2.3 — full [credits](#credits) below):

| Capability | Implementation |
|---|---|
| Freeze nodes that keep running while paused | `pause_game` adds `action:"inspect"` (lists ALWAYS/WHEN_PAUSED nodes, callbacks, system counts; optional `watch` before/after), `action:"freeze"` (temporarily sets processable nodes inside `root_path`/`node_paths` to `PAUSABLE`; optional `particles` zeroes GPU particle `speed_scale`, `tweens` pauses scene tweens; bridge and root Window are never modified), `action:"thaw"` (restores the pre-freeze pause state) and `action:"resume"`. `step_frames` temporarily restores modes, advances exact frames and re-freezes, reporting `interrupted`/`pause_after` |
| Pause on the signal frame + condition waits | `await_signal` adds `pause_on_emit:true` and `freeze:{...}`: pauses on the emitting frame (optionally deep-freezing); `await_signal_poll` returns the freeze result. New `wait_for` command waits on node existence, property comparisons (`eq/ne/gt/gte/lt/lte/between/contains/changed/approx`, nested `path`, `stable_frames`, `timeout_ms`, `pause_on_match`/`freeze`) or an `await_signal` token |
| Property snapshots and restore | New `state` command: `save` records up to 24 explicit scene properties (scalars/vectors/colors/transforms), `diff`/`restore` compare and write back (same scene instance, validate all targets before writing, re-read to detect setter side effects), `list`/`drop` manage up to 8 snapshots |
| Semantic operations on standard Controls | New `ui` command: `list`/`click`/`set_text`/`set_value`/`toggle`/`select`; targets by text/name/type/node_path, verifies the real hover target before clicking, or clicks `uv:{x,y}` on custom-drawn HUDs; returns centre, visible/disabled/interactable state and blocking source |
| First-person chord input | `key_press` adds chord mode: `keys`/`actions` combinations, `look:{x,y}` total movement, `look_space`, `hold_frames`, `frame_type` and `step:true` (paused stepping); releases automatically and rejects repeated/already-held input |
| Pre/post-event clips | New `clip` command (`arm`/`trigger`/`status`/`save`/`cancel`): rolling buffer of `pre_frames`, signal or manual trigger, keeps `post_frames`, `prime:true` fills the buffer first; `save` encodes JPEG in-engine and writes a silent MJPEG AVI (never overwrites; `fps`/`quality`/`max_width`/`max_height`/`region`) |
| Screenshot diff and pixel probes | `screenshot` adds `probes:[{x,y}]` (source RGBA8 before crop/resize), `compare_to` and `pixel_tolerance` (changed pixels/ratio, mean/max channel delta; auto-crops a full-viewport reference when `region` is used); `capture_sequence` adds `layout:"sheet"` + `columns` contact sheets and `compare` first/last diff |
| Compact scene tree and snapshots | `get_scene_tree` adds compact mode (`format:"compact"/"objects"/"summary"`, `properties` up to 12 columns, `group`/`path`/`name`/`type` filters, `limit`/`offset` paging, `truncated`/`next_offset`) plus named `snapshot` and row-level `compare_to` diff (added/removed/changed columns, `diff_limit`) |
| Performance timeline | `profile` adds `mark` and `events:true` (command, watched signal and clip-trigger events), `threshold_ms`/`slow_frames`, `top` alias, `snapshot`/`compare_to` baseline deltas, and events in JSON/CSV exports |
| Reuse any command inside sequences | `run_sequence` adds a generic `{command, params}` step to chain `ui`/`state`/`wait_for`/`pause_game`/`step_frames`/`clip`/`profile` (nested `batch`/`run_sequence` rejected) |
| Eval stability and indentation | Eval now reuses a 96-slot compile pool (still an isolated Node per execution) and normalizes space-only indentation to tabs, rejecting only truly mixed tabs+spaces |
| Launch flags and log diagnostics | `godot_run_project` adds `mute`/`audio_driver`, `rendering_method`/`rendering_driver`, `window_mode`, `disable_vsync`; `godot_get_debug_output(format:"summary")` groups raw output into counted issues with file:line and stacks (`severity`/`limit`/`stack_depth`/`offset`, `scope:"incremental"|"all"`) |

Verified: **217 tests pass** (new `diagnostics` / `merge-v040` groups and expanded `launch-options`); `npm run check` passes; live Godot 4.8.stable runs verified deep freeze blocking an ALWAYS node and exact `step_frames` under freeze, `wait_for` conditions/nested path/timeout/freeze, `await_signal` freeze-on-emit, `ui` text click/typing/slider/toggle/select/`uv` click, `key_press` chords and look delta, `state` save/diff/restore, compact `get_scene_tree` paging/filters/snapshot diff, screenshot probes/compare/region, `capture_sequence` sheet and compare, `clip` signal trigger saving a structurally valid MJPEG AVI, `profile` events/mark/baseline delta/JSON/CSV, generic `run_sequence` command steps, and eval space vs mixed indentation.

### Round seven: full merge of valuable items, patch version on the 2.0 baseline (0.2.3)

On top of round six's engine-side capabilities, **all valuable Node-layer and launcher items** from the codex fork are merged into the DSH plugin, without any Codex/stdio MCP transport:

- **Non-invasive launch**: bundled `plugin/launch.gd` (`--script`) starts the bridge outside the project, loads the scene and prints `GODOTTCP_READY`. It never edits `project.godot` or writes `autoload/mcp_interaction_server.gd` (`launch_mode:"launcher"` for new instances, `"adopted"` for existing ones).
- **Save isolation (`user_data`)**: `session` (default, isolated temp profile per project kept across restarts in this session), `fresh` (new empty profile per launch, deleted after stop), or `shared` (normal OS saves), plus explicit `user_data_dir`; applied via isolated `APPDATA`/`LOCALAPPDATA` (`XDG_*`/`HOME` on other OSes).
- **Windows private desktop + cursor guard**: `background` defaults to `true` on Windows, launching via PowerShell + C# (`plugin/windows/desktop.ps1` / `desktop.cs`) on a private non-input desktop with a restricted-window-station cursor guard; muted and capped at 60 FPS unless overridden; `background:false` restores a normal visible window.
- **Test plans (`command:"test"`)**: `plan_path` or inline `steps`, `parameters`/`blocks`/`use`/`repeat` templates, `dry_run` preflight, typed `assert` (`delta`/`increased`/`decreased`/`approx`/`between`) and pixel `visual` thresholds, `validate_script`, `restart` regression, `failure_context` (tree diff + watch properties + perf + screenshot), `save_plan`, `report.json` and `artifacts_dir`. The upstream `impact` / `observe` / `regression` example plans run unmodified and pass.
- **Output shaping & pagination**: `detail` (`compact`/`summary`/`verbose`), batch `results` (`all`/`failures`/`changes`/`essential`), `keep_indices`, `max_chars` (default 65536; oversized replies return `truncated:true` + alerts + preview), and `page` (`{path,limit,offset}` first, then `{cursor,offset,limit}` — 5-minute cache, **never re-runs commands**).
- **64-bit integer precision**: ints beyond ±2^53 serialize as decimal strings on output and `{"$int64":"…"}` markers on input; plan files use `parseExact`.
- **Screenshot & profile extras**: `max_width`/`max_height` aspect bounds, multi-frame `godot_screenshot` (`count` + `interval_frames`/`interval_ms`/`step_frames`/`delay_frames`, `layout:"sheet"`, `compare`), `godot_profile` `action:"sample"` (`duration_ms`/`frames` + `warmup_frames`), `pause`/`step` command aliases, `game_args` alias for `user_args`.
- **Movie object & AVI verification**: `movie:{path,fps,max_frames}` (auto `--write-movie` + `--fixed-fps` + `--quit-after`, pixel budget guard, never overwrites existing files); stop parses RIFF/AVI `avih`/`idx1` and returns `movie:{finalized, frames, width, height, actual_fps, bytes}`.
- **Stop modes & raw log paging**: `godot_stop_project` accepts `mode` (`request`/`quit`/`force`), `timeout_ms`, `force_on_timeout:false` (`pending`/`timed_out:true`), and returns `diagnostics.counts` + `healthy`. `godot_get_debug_output` adds `format:"both"`, `raw_offset` (with `scope:"all"`) and `max_chars`.

Dependency note: `ajv` is declared as a dependency and loaded tolerantly (`createRequire` with fallback validation) so missing `node_modules` can never break screenshot/click/eval tools. Protocol is **9**; server index has 125 entries (including `get_instance_info`), 124 callable game commands (61 with actions, 63 direct) plus `command:"test"`. Duplicate/overlapping implementations were benchmarked on real Godot 4.8: for 12 consecutive 1920×1080 PNG screenshots, worker-thread async encoding (default `async:true`) sustained **113.8 FPS avg** with **17.0 ms p95** frame time vs **43.5 FPS** and **74.0 ms p95** for main-thread sync encoding — 2.6× the FPS and 4.3× lower p95 — so worker async stays the default. On a 2,000-node scene, full nested tree cost ~69 KB (26 ms), a 500-row compact page ~21 KB (14.5 ms), `changes_only` ~381 B (16 ms) and `summary` ~272 B (11 ms), so all tree modes remain available by parameter.

Verified: `npm test` **224 tests pass** (including new `output-shape` suites); `npm run check` passes; live Godot 4.8.stable runs verified zero project file edits, private desktop/cursor launch and graceful stop, session/fresh profile persistence and cleanup, `pending` stop on timeout, unmodified codex `impact`/`observe`/`regression` plans, `$int64` round trips, output paging/truncation/batch filtering, multi-frame sheet screenshots, `profile sample`, and verified AVI output (`finalized:true`, exact frame count and `actual_fps`).

### Round eight: TCP interaction server modular split (3.0.0)

Splits the former 11,291-line monolith `plugin/mcp_interaction_server.gd` into **one thin entry + 21 domain base modules** under `plugin/server/` (150–1,115 lines each, ~520 average). This is the **3.0.0** structural major release.

- **Inheritance chain topology**: `mcp_interaction_server.gd` (137 lines: `extends` + `_ready`/`_process`/`_physics_process`/`_exit_tree`) → `server/20_dispatch_sequence.gd` (batch, `_handle_command`, `_dispatch_command`, `run_sequence`) → domain modules (`render_env`, `scene_nodes`, …) → `server/01_value_json.gd` → `server/base.gd` (`extends Node`, holding every `signal`, `const`, member `var` including generated `ACTION_SETS`/`PARAM_SETS`, plus response and int64 wire helpers).
- **Zero behavior drift**: all 308 function bodies (with doc comments and `@note`) are byte-identical to the original file. Module order comes from a function/bucket dependency graph with Tarjan SCC merging and topological sort, guaranteeing **every cross-module call targets an ancestor or same-module function** (static check: 0 violations). Keeping all member state in `base.gd` means no variable reference needed rewriting.
- **Works outside `res://`**: modules use relative `extends "xx.gd"` resolved per script directory, so the external launcher (`--script launch.gd`) still loads everything without touching the user's `project.godot` or `autoload/`.
- **Protocol stays 9**: commands, parameters and responses are unchanged from 0.2.3, so a 3.0.0 plugin can adopt a running 0.2.3 instance (and vice versa).
- **Tooling and tests**: new `scripts/lib/server-source.mjs` follows the `extends` chain to produce ordered sources; `npm run docs:params` extracts from the combined chain and writes generated tables into `server/base.gd`; contract tests use `extractFunction` instead of positional slices. Removed the dead legacy `ensureInteractionAutoload` copy helper from `runtime.mjs`.

Verified: **224 unit tests pass**, `npm run check` passes, Godot 4.8 `--check-only` compiles the whole chain (exit 0), live external-launcher launch and graceful quit succeed, unmodified codex `impact`/`observe`/`regression` plans all pass, and 28 representative command checks across all 20 domain modules pass end to end.

### Not covered

Full bidirectional `multiplayer` (server ↔ client), `rpc`, the export branch, XR and mobile, long-run stability (longest single session about 50 minutes), and differences between editor-run and standalone runs.

## Fixes over upstream

- `godot_run_headless` works (upstream: `subprocess is not defined`)
- `await_signal` is non-blocking two-phase (`await_signal` → `await_signal_poll`) and carries signal arguments
- Type-mismatched parameters return readable errors instead of silent timeouts
- `viewport` / `environment` no longer create nodes without an explicit `action`
- Protocol version handshake: stale in-game autoloads are reported, not silently adopted
- Headless runs no longer attempt to bind the interaction port
- `get_property` reports an error with the available property names instead of returning `success:true, value:null`
- `set_property` checks that the property exists and that the type matches before writing, reporting expected vs actual
- `screenshot` accepts `save_path` and lets the game write the PNG itself, instead of returning base64 only
- Commands use a long-lived in-process connection instead of spawning a `node` child process per command (measured 126.8ms → 6.9ms)
- `environment` declares its `set` action (previously only `get` was listed, so following the spec called `get` and silently changed nothing); a misspelled action is now rejected instead of being treated as `set`
- Unknown parameter keys are reported as `warnings` in the response (they used to be silently skipped by `params.has()`, and `success: true` made it look like the setting applied)

## Migrating from DSH 0.2 (what 0.2.0 breaks)

Handled against the official `docs/upgrade-guide/v0.2.3-alpha.2/tool-registry-roots` and `v0.2.3-alpha.1/node-24-22-3` guides, item by item:

| Guide item | How this plugin did it | How it does it now |
|---|---|---|
| Tool executors become root registries (`setExecutor` → `setRoot`) | Never used a custom executor; relied on the host default | No change needed |
| **`register(tool, { when })` removed** | One `ctx.tools.register(def, { when })` per tool, visibility decided per step | Definitions registered in an `AgentToolRegistry`, `ctx.tools.include(registry)`, then `set(agent, names)` per agent |
| `ResolvedToolSet` / `ToolActivationContext` removed | The gate read the agent out of `when(context)` | List-driven: push on `agent/created`, `tools/result`, `session/event`, `agents.list()` |
| `ToolDefinition.guidance` carries prompt sections | Its own four resident sections via `ctx.systemPrompt.section()` | Kept (resident sections are still the fallback, used only without a `skills` service) |
| Node.js minimum 24.22.3 / 26.13.1 | Undeclared | Declared in `engines.node`; DSH and npm both say so before anything loads |
| Client slots and style contract | Ships its own `<style data-plugin>`, registers only `plugins.bundle.config` | No `hoc` layers, no direct-child/sibling selectors — no change needed |

Only one user-visible change: **0.2.0 requires DSH ≥ 0.3.0**. Tool names, parameters, result fields, skill names and the `godotPath` config are unchanged.

## Development

```bash
npm run check     # plugin contract
npm test          # regression tests (parameter wrapper, await_signal, activation gate, batch, paths/screenshots/eval runtime, launch options/exit report/sequence tool, diagnostics/merge, output shaping and test plans, JSON/validation/project generation — 224 tests)
npm run docs:params   # regenerate the command/action index from the server source

# on-machine regression that needs a Godot binary (signal argument passing; this project verifies on 4.8)
$GODOT --headless --path . --script scripts/test/signal_arity.gd
```

## Credits

This plugin builds on work from projects upstream and downstream of it:

- **[Smalldy/godot-bridge](https://github.com/Smalldy/godot-bridge)** — the upstream in-game TCP interaction server, command set and all Godot-side GDScript. This repository is a fixed fork of it, not affiliated with the original author.
- **[akira399/dsh-godot-skill](https://github.com/akira399/dsh-godot-skill)** — the upstream implementation of the `godot-4-development` skill (MIT, © 2026 akira399). Its body is merged verbatim into `plugin/skills/godot-4-development/` with the license text distributed alongside; this plugin only prepends a short note about working with the tools and does not alter the original.
- **[Godot Engine documentation](https://docs.godotengine.org/en/4.x/about/list_of_features.html)** — the `godot-4-development` skill is organized around the official feature list, and its class-reference and tutorial links point at the official docs.
- **[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)** — the host framework the plugin runs on, and the `skills` / `tools` / `systemPrompt` service contracts.
- **[KKqqCat/codex-godot-bridge](https://github.com/KKqqCat/codex-godot-bridge)** — a Codex-focused sibling project derived from this repo (also built on [Smalldy/godot-bridge](https://github.com/Smalldy/godot-bridge)). We adopted and merged a great deal of its work: deep freeze/`inspect` on `pause_game` and frozen `step_frames`, `await_signal` pause-on-emit and `wait_for` conditions, `state` property snapshots/restore, semantic `ui` control actions and `uv` clicks, `key_press` chords, rolling-buffer `clip` silent MJPEG AVI clips, screenshot `probes`/`compare_to` and `capture_sequence` contact sheets, compact row `get_scene_tree` with snapshot diffs, `profile` events/mark/baseline comparison, `eval` slot pooling and indentation normalization; plus — merged in **0.2.3** — its non-invasive `--script` external launcher, `user_data` save isolation, Windows private desktop and cursor guard, test plans (templates/`dry_run`/typed and visual assertions/failure context/`report.json`), output shaping and cursor pagination, 64-bit integer precision handling, and AVI container verification. Sincere thanks to **KKqqCat** for all of it.
  - **Which repo should you use?** **Codex users: please go directly to [KKqqCat/codex-godot-bridge](https://github.com/KKqqCat/codex-godot-bridge)** and follow its README for Codex MCP registration and installation (it natively maintains the Codex stdio server and setup scripts). **DSH users: keep using this repository.** Each project fits its own host's native tooling best.

## License

MIT
