/**
 * godot-bridge — 工具定义：引擎与实例工具（5 个）
 * ===============================================
 * 描述文本按原样保留（模型看到的能力说明不能变），这里只做聚合。
 * 所有横切关注点（参数形状转换、lossless-JSON 清洗、运行时前置检查、
 * 异常兜底）由 lib/tool-wrapper.mjs 的 defineTool 统一承担。
 */

import { existsSync } from 'node:fs'
import { classifyProbe, evalTimeoutResult } from '../debug-guard.mjs'
import { COMMANDS, GODOT_PATH_GUIDANCE, HEADLESS_OPS, PORT } from '../lib/constants.mjs'
import {
  getSection,
  inputEventObject,
  keyToGodotKeycode,
  removeSectionKey,
  serializeGodotValue,
  setSectionKey,
} from '../lib/godot-format.mjs'
import { engineWriter, godot, setGodot } from '../lib/state.mjs'
import { INSTALLED_VERSION } from '../lib/version.mjs'

/**
 * @param {Function} defineTool 由 makeDefineTool(rt) 生成
 * @param {object}   rt         createRuntime() 的能力集合
 * @returns {Array}  官方工具定义数组
 */
export function createEngineTools(defineTool, rt) {
  return [
    defineTool({
      name: 'godot_set_engine_path',
      description: 'Persist the Godot engine executable path into this plugin\'s configuration so subsequent godot_* tools can launch the project or run headless operations. Use this when the user tells you where their Godot executable is (or right after you asked them for it). The path must exist; it is written through the profile configuration service (applied immediately), and takes effect without a restart.',
      required: ['godot_path'],
      properties: {
        godot_path: { type: 'string', description: 'Absolute path to the Godot executable (the real exe, never a version-manager shim)' },
      },
      async execute(args, exec) {
        const p = String(args.godot_path || '').trim()
        if (!p) return { error: 'godot_path is required' }
        if (!existsSync(p)) return { error: 'godot_path does not exist: "' + p + '". Ask the user for the correct path to their Godot executable.' }
        if (engineWriter) {
          try {
            await engineWriter(p)
          } catch (e) {
            return { error: 'failed to save engine path: ' + String((e && e.message) || e) }
          }
          return { success: true, godot_path: p, persisted: 'profile-patch', note: 'Engine path saved to this profile\'s plugin configuration (applied immediately; no restart needed).' }
        }
        return { error: 'no configuration service is available in this session, so the engine path cannot be persisted. Ask the user to set it in the GUI (Plugins -> godot-bridge -> the "Godot engine path" field on that card\'s page) or by hand on the `tool-godot-bridge` row of the profile\'s cordis.patch.yml, or to pass godot_path per call.' }
      },
    }),

    defineTool({
      name: 'godot_ping',
      description: 'Probe whether a Godot game is accepting commands on its in-game interaction server (default port 9090; routed to the port of the instance most recently launched/adopted by godot_run_project when one is active). Returns game_running plus the probe detail, the probed port, plugin version info, and - when nothing is running - a hint to start the game with godot_run_project. Startup performance readings are marked fps_provisional:true (with fps_source 1/frame_time) because the engine FPS monitor can read 1 during its first frames; trust frame_time or a later reading instead.',
      properties: {
        timeout_ms: { type: 'number', description: 'Probe timeout in ms (default 5000)' },
      },
      async execute(args, exec) {
        const resp = await rt.runGameCommand('get_performance', {}, args.timeout_ms || 5000, exec.signal)
        const classified = classifyProbe(resp)
        const probePort = (godot && Number.isInteger(godot.port)) ? godot.port : PORT
        return {
          game_running: classified.game_running,
          responsive: classified.responsive,
          port: probePort,
          plugin_version: INSTALLED_VERSION,
          detail: resp,
          ...(classified.diagnosis ? { diagnosis: classified.diagnosis } : {}),
          ...(classified.note ? { note: classified.note } : {}),
          ...(classified.game_running ? {} : {
            note: 'No game is answering on 127.0.0.1:' + probePort + '. Call godot_run_project with the project path to start it (it auto-installs the McpInteractionServer autoload when missing).',
          }),
        }
      },
    }),

    defineTool({
      name: 'godot_run_project',
      description: 'Start the project (no local debugger by default, so godot_command eval works) and wait for the in-game interaction server; installs the McpInteractionServer autoload automatically. Relative project_path values (including ".") resolve against the workspace root. debug:true is DIAGNOSTIC only: the debugger is attached, eval is refused, and a script error ends the run with a debugger_trace instead of hanging in the debugger. An already-running instance of this project is ADOPTED (external:true) rather than duplicated; a port held by another project falls back to 9091+. Returns pid, ownership (managed/external), port and game_ready. When the development round is finished, call godot_stop_project so no background Godot engine is left running (external instances: F8/quit). IMPORTANT: never launch Godot via the pwsh/bash shell tools - the file sandbox blocks its user:// writes and it dies with signal 11. For a non-interactive batch run use godot_run_headless; for stop and ownership rules see the godot-bridge skill.',
      properties: {
        project_path: { type: 'string', description: 'Path to the Godot project (default: current session workspace)' },
        scene: { type: 'string', description: 'Optional scene to run relative to the project, e.g. scenes/main/main_menu.tscn' },
        godot_path: { type: 'string', description: "Godot executable. Default: the plugin's Godot engine path setting, then the godot command on PATH. Use the REAL exe full path - never a shim." },
        debug: { type: 'boolean', description: 'Diagnostic mode: run with -d (local debugger). Default false. In this mode eval is disabled and script errors return debugger_trace; use godot_run_headless --script to run code.' },
        wait_ms: { type: 'number', description: 'How long to wait for the interaction server before giving up (default 20000)' },
        port: { type: 'number', description: 'Interaction-server port for the spawned instance (default 9090; auto-falls back to 9091+ when occupied by a different project)' },
      },
      timeoutMs: 60000,
      async execute(args, exec) {
        const projectPath = typeof rt.resolveProjectPath === 'function'
          ? await rt.resolveProjectPath(args.project_path, exec)
          : (args.project_path || await rt.getWorkspaceRoot(exec))
        if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
        const autoload = await rt.ensureInteractionAutoload(projectPath)
        if (autoload.status === 'error') {
          return { error: 'autoload setup failed: ' + autoload.reason }
        }
        // Only a managed (plugin-started) instance is terminated here. An
        // external/user instance is adopted by launchProject, never killed.
        if (godot && !godot.external && godot.handle) {
          try {
            godot.handle.terminate()
            await godot.handle.waitForExit(exec.signal)
          } catch (e) {}
          setGodot(null)
        }
        return await rt.launchProject(projectPath, {
          scene: args.scene,
          godot_path: args.godot_path,
          debug: args.debug,
          wait_ms: args.wait_ms,
          port: args.port,
          autoload: autoload,
        }, exec)
      },
    }),

    defineTool({
      name: 'godot_stop_project',
      description: 'Terminate the Godot process started by godot_run_project (tree-scoped kill, like MCP stop_project). Call it when a development round is finished so no background Godot engine is left running. Only terminates plugin-managed instances; for user/editor-launched (external) instances it refuses and explains how to stop safely (F8 in the editor / quit in-game) — the plugin never kills processes it did not start.',
      properties: {},
      async execute(args, exec) {
        if (!godot) return { stopped: false, reason: 'no Godot process was started by this plugin' }
        if (godot.external) {
          return {
            stopped: false,
            external: true,
            pid: godot.externalPid,
            reason: 'This instance was launched by you (in the editor) or by another session — the plugin did NOT start it and will NOT terminate it; killing it could take down your Godot editor. To stop the running project, press F8 in the Godot editor, or quit the game in-game. If you want a plugin-managed instance instead, use godot_run_project with a different port.',
          }
        }
        const pid = godot.handle ? godot.handle.pid : godot.externalPid
        const projectPath = godot.projectPath
        try {
          if (godot.handle) {
            godot.handle.terminate()
            await godot.handle.waitForExit(exec.signal)
          }
        } catch (e) {}
        setGodot(null)
        return { stopped: true, pid: pid, project_path: projectPath, managed: true }
      },
    }),

    defineTool({
      name: 'godot_get_debug_output',
      description: 'Read stdout/stderr collected from the Godot process launched by godot_run_project. Incremental: returns only output new since the previous call.',
      properties: {},
      async execute(args, exec) {
        if (!godot) return { running: false, reason: 'no Godot process started by this plugin' }
        if (godot.external || !godot.handle) {
          return {
            running: true,
            external: true,
            pid: godot.externalPid,
            reason: 'This instance was adopted (user/editor-launched), so the plugin has no captured stdout/stderr for it; drive it with godot_command.',
          }
        }
        let out = ''
        let err = ''
        const collected = godot.handle.collected
        if (collected && collected.stdout) {
          const r = collected.stdout.readFrom(godot.outOffset)
          out = r.text
          godot.outOffset = r.nextOffset
        }
        if (collected && collected.stderr) {
          const r = collected.stderr.readFrom(godot.errOffset)
          err = r.text
          godot.errOffset = r.nextOffset
        }
        return { running: true, pid: godot.handle.pid, stdout: out, stderr: err, ...(rt.diagnoseCrash(out, err) || {}) }
      },
    }),
  ]
}
