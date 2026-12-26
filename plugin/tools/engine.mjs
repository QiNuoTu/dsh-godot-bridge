/**
 * godot-bridge — 工具定义：引擎与实例工具（5 个）
 * ===============================================
 * 描述文本按原样保留（模型看到的能力说明不能变），这里只做聚合。
 * 所有横切关注点（参数形状转换、lossless-JSON 清洗、运行时前置检查、
 * 异常兜底）由 lib/tool-wrapper.mjs 的 defineTool 统一承担。
 */

import { existsSync } from 'node:fs'
import { classifyProbe, evalTimeoutResult } from '../debug-guard.mjs'
import { summarizeOutput } from '../lib/diagnostics.mjs'
import { COMMANDS, GODOT_PATH_GUIDANCE, HEADLESS_OPS, PORT } from '../lib/constants.mjs'
import {
  getSection,
  inputEventObject,
  keyToGodotKeycode,
  removeSectionKey,
  serializeGodotValue,
  setSectionKey,
} from '../lib/godot-format.mjs'
import { engineWriter, godot, lastExitReport, setGodot } from '../lib/state.mjs'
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
      description: 'Start the project (no local debugger by default, so godot_command eval works) and wait for the in-game interaction server; installs the McpInteractionServer autoload automatically. Relative project_path values (including ".") resolve against the workspace root. debug:true is DIAGNOSTIC only: the debugger is attached, eval is refused, and a script error ends the run with a debugger_trace instead of hanging in the debugger. Launch options (all validated): verbose (--verbose; needed to name leaked instances/resources in the exit report), user_args (after `--`, read by OS.get_cmdline_user_args()), resolution ("WxH"), position ("X,Y"), fixed_fps, max_fps, movie_path (Godot --write-movie .avi/.png recording), user_data_dir (isolated user:// root so tests never touch real saves; relative resolves against the workspace root), mute/audio_driver (Dummy for silent runs), rendering_method/rendering_driver, window_mode (windowed/fullscreen/maximized) and disable_vsync. An already-running instance of this project is ADOPTED (external:true) rather than duplicated; a port held by another project falls back to 9091+. Returns pid, ownership (managed/external), port, game_ready and launch_options. When the development round is finished, call godot_stop_project (graceful by default, returns an exit_report with errors/leaks/cleanup log) so no background Godot engine is left running (external instances: F8/quit). IMPORTANT: never launch Godot via the pwsh/bash shell tools - the file sandbox blocks its user:// writes and it dies with signal 11. For a non-interactive batch run use godot_run_headless; for stop and ownership rules see the godot-bridge skill.',
      properties: {
        project_path: { type: 'string', description: 'Path to the Godot project (default: current session workspace)' },
        scene: { type: 'string', description: 'Optional scene to run relative to the project, e.g. scenes/main/main_menu.tscn' },
        godot_path: { type: 'string', description: "Godot executable. Default: the plugin's Godot engine path setting, then the godot command on PATH. Use the REAL exe full path - never a shim." },
        debug: { type: 'boolean', description: 'Diagnostic mode: run with -d (local debugger). Default false. In this mode eval is disabled and script errors return debugger_trace; use godot_run_headless --script to run code.' },
        wait_ms: { type: 'number', description: 'How long to wait for the interaction server before giving up (default 20000)' },
        port: { type: 'number', description: 'Interaction-server port for the spawned instance (default 9090; auto-falls back to 9091+ when occupied by a different project)' },
        verbose: { type: 'boolean', description: 'Pass --verbose to Godot (engine verbose log; required to list leaked instance/resource names in the exit report).' },
        user_args: { type: 'array', items: { type: 'string' }, description: 'Game arguments passed after `--` (read by OS.get_cmdline_user_args()), e.g. ["--siege-sandbox", "--practice"].' },
        resolution: { type: 'string', description: 'Window resolution "WxH", e.g. "1280x720" (Godot --resolution).' },
        position: { type: 'string', description: 'Window position "X,Y", e.g. "100,50" (Godot --position).' },
        fixed_fps: { type: 'number', description: 'Fixed frame rate (Godot --fixed-fps); also used for deterministic recordings.' },
        max_fps: { type: 'number', description: 'Frame-rate cap (Godot --max-fps; 0 disables the cap).' },
        movie_path: { type: 'string', description: 'Write a movie with Godot --write-movie to this file (.avi, or .png for a frame sequence); fixed_fps is forced. Windowed renderer only — never use --write-movie in headless mode (Godot 4.8 dummy renderer crashes with signal 11). Stop with godot_stop_project to finalize it.' },
        user_data_dir: { type: 'string', description: 'Isolate user:// for this run by overriding the OS data root (APPDATA on Windows, XDG_DATA_HOME on Linux, HOME on macOS): test saves never touch the player\'s real saves. Relative values resolve against the workspace root; the directory is created.' },
        mute: { type: 'boolean', description: 'Run with the Dummy audio driver (--audio-driver Dummy): silent audio, useful for background runs and deterministic timing.' },
        audio_driver: { type: 'string', enum: ['Dummy', 'WASAPI', 'PulseAudio', 'ALSA', 'CoreAudio', 'JACK'], description: 'Audio driver override (--audio-driver). Use Dummy for silent runs; availability depends on the engine build.' },
        rendering_method: { type: 'string', enum: ['forward_plus', 'mobile', 'gl_compatibility'], description: 'Renderer override (--rendering-method). forward_plus is the default 3D renderer; gl_compatibility is the lightweight OpenGL path.' },
        rendering_driver: { type: 'string', enum: ['vulkan', 'd3d12', 'opengl3', 'opengl3_angle', 'metal'], description: 'Rendering driver override (--rendering-driver). Must be supported by the engine build and platform.' },
        window_mode: { type: 'string', enum: ['windowed', 'fullscreen', 'maximized'], description: 'Window mode flag (--windowed / --fullscreen / --maximized).' },
        disable_vsync: { type: 'boolean', description: 'Force vsync off (--disable-vsync) for uncapped frame rates; combine with max_fps to cap.' },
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
        // Only a managed (plugin-started) instance is stopped here. An
        // external/user instance is adopted by launchProject, never killed.
        if (godot && !godot.external && godot.handle) {
          if (typeof rt.stopManagedInstance === 'function') {
            try { await rt.stopManagedInstance(exec, { grace_ms: 1500 }) } catch (e) {}
          } else {
            try {
              godot.handle.terminate()
              await godot.handle.waitForExit(exec.signal)
            } catch (e) {}
            setGodot(null)
          }
        }
        const opts = {
          scene: args.scene,
          godot_path: args.godot_path,
          debug: args.debug,
          wait_ms: args.wait_ms,
          port: args.port,
          autoload: autoload,
          verbose: args.verbose,
          user_args: args.user_args,
          resolution: args.resolution,
          position: args.position,
          fixed_fps: args.fixed_fps,
          max_fps: args.max_fps,
          movie_path: args.movie_path,
          user_data_dir: args.user_data_dir,
          mute: args.mute,
          audio_driver: args.audio_driver,
          rendering_method: args.rendering_method,
          rendering_driver: args.rendering_driver,
          window_mode: args.window_mode,
          disable_vsync: args.disable_vsync,
        }
        return await rt.launchProject(projectPath, opts, exec)
      },
    }),

    defineTool({
      name: 'godot_stop_project',
      description: 'Stop the Godot process started by godot_run_project. graceful:true (default) first sends the in-game quit command, which propagates NOTIFICATION_WM_CLOSE_REQUEST (and Window.close_requested) so the game can stop audio / free resources and exit on its own; the plugin waits up to grace_ms (default 3000) and ONLY terminates if it did not exit. The reply carries exit_report: exit_method (graceful/forced/crashed/exited), runtime_seconds, avg_fps, exit_code, script_errors, engine_errors, warnings, orphan_nodes, leaked_objects, leaked_resources (with verbose), exit_phase log tail, clean_shutdown and hints. graceful:false skips the close request and terminates immediately. Only terminates plugin-managed instances; for user/editor-launched (external) instances it refuses and explains how to stop safely (F8 in the editor / quit in-game) — the plugin never kills processes it did not start.',
      properties: {
        graceful: { type: 'boolean', description: 'Default true: ask the game to close gracefully (NOTIFICATION_WM_CLOSE_REQUEST cleanup) before terminating. false = force terminate immediately.' },
        grace_ms: { type: 'number', description: 'Milliseconds to wait for the game to exit after the graceful close request before terminating it (default 3000, max 60000).' },
      },
      async execute(args, exec) {
        if (typeof rt.stopManagedInstance === 'function') {
          return await rt.stopManagedInstance(exec, { graceful: args.graceful, grace_ms: args.grace_ms })
        }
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
      description: 'Read stdout/stderr collected from the Godot process launched by godot_run_project. Incremental: returns only output new since the previous call. If the process has already exited it returns exited:true, exit_code and exit_report; after godot_stop_project the last exit_report is still available here with running:false. Pass format:"summary" to get grouped diagnostics instead of raw text: {healthy, counts:{errors, warnings, script_errors, runtime_errors, leaks, info}, issues:[{kind, severity, message, count, file?, line?, stack?}], output_tail?, next_offset?} — identical messages are merged with a count; severity filters groups; scope:"all" re-reads all captured output without moving the cursor (best after exit/stop), scope:"incremental" consumes only new output.',
      properties: {
        format: { type: 'string', enum: ['raw', 'summary'], description: 'raw (default) returns new stdout/stderr text; summary returns grouped diagnostics (counts + deduplicated issues with file:line and stacks).' },
        scope: { type: 'string', enum: ['incremental', 'all'], description: 'For format:"summary": incremental (default) consumes only new output; all re-reads everything captured so far without advancing the read cursor.' },
        severity: { type: 'string', enum: ['all', 'error', 'warning', 'script', 'runtime', 'leak', 'info'], description: 'For format:"summary": only list groups of this kind/severity (default all).' },
        limit: { type: 'number', description: 'For format:"summary": max groups to list (1-50, default 8).' },
        stack_depth: { type: 'number', description: 'For format:"summary": stack lines kept per group (0-12, default 3).' },
        offset: { type: 'number', description: 'For format:"summary": group offset for paging (use next_offset for the next page).' },
      },
      async execute(args, exec) {
        const format = args.format === 'summary' ? 'summary' : 'raw'
        if (!godot) {
          if (lastExitReport) {
            return { running: false, last_exit_report: lastExitReport, ...(format === 'summary' ? { format: 'summary', healthy: lastExitReport.clean_shutdown === true } : {}), note: 'No Godot process is running; this is the exit report of the last stopped instance.' }
          }
          return { running: false, reason: 'no Godot process started by this plugin' }
        }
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
        const readAll = format === 'summary' && args.scope === 'all'
        if (collected && collected.stdout) {
          if (readAll) {
            out = collected.stdout.readFrom(0).text || ''
          } else {
            const r = collected.stdout.readFrom(godot.outOffset)
            out = r.text
            godot.outOffset = r.nextOffset
          }
        }
        if (collected && collected.stderr) {
          if (readAll) {
            err = collected.stderr.readFrom(0).text || ''
          } else {
            const r = collected.stderr.readFrom(godot.errOffset)
            err = r.text
            godot.errOffset = r.nextOffset
          }
        }
        const exited = typeof rt.isHandleExited === 'function' ? rt.isHandleExited(godot.handle) : false
        let exitCode = null
        let report = null
        if (exited) {
          exitCode = typeof rt.exitCodeOfHandle === 'function' ? rt.exitCodeOfHandle(godot.handle) : null
          const crashed = typeof exitCode === 'number' && exitCode !== 0
          report = typeof rt.exitReportFor === 'function'
            ? rt.exitReportFor(godot, {
                exitMethod: crashed ? 'crashed' : 'exited',
                exitDetail: crashed
                  ? 'The Godot process exited with code ' + exitCode + ' before godot_get_debug_output was called.'
                  : 'The Godot process had already exited before godot_get_debug_output was called.',
                endedAt: Date.now(),
              })
            : null
        }
        if (format === 'summary') {
          const options = {
            scope: args.scope === 'all' ? 'all' : 'incremental',
            severity: typeof args.severity === 'string' ? args.severity : 'all',
            limit: Number.isFinite(Number(args.limit)) ? Math.min(50, Math.max(1, Math.round(Number(args.limit)))) : 8,
            stack_depth: Number.isFinite(Number(args.stack_depth)) ? Math.min(12, Math.max(0, Math.round(Number(args.stack_depth)))) : 3,
            offset: Number.isFinite(Number(args.offset)) ? Math.min(1000, Math.max(0, Math.round(Number(args.offset)))) : 0,
          }
          const summary = summarizeOutput(out, err, options)
          const payload = {
            running: !exited,
            pid: godot.handle.pid,
            format: 'summary',
            scope: options.scope,
            severity: options.severity,
            healthy: exited && typeof exitCode === 'number' && exitCode !== 0 ? false : summary.healthy,
            counts: summary.counts,
            issues: summary.issues,
          }
          if (summary.output_tail) payload.output_tail = summary.output_tail
          if (summary.omitted_groups) payload.omitted_groups = summary.omitted_groups
          if (summary.total_groups) {
            payload.total_groups = summary.total_groups
            payload.offset = summary.offset
          }
          if (summary.next_offset !== undefined) payload.next_offset = summary.next_offset
          if (summary.dropped_details) payload.dropped_details = summary.dropped_details
          if (exited) {
            payload.exited = true
            payload.exit_code = exitCode ?? null
            if (report) payload.exit_report = report
          }
          const crash = rt.diagnoseCrash(out, err)
          if (crash) Object.assign(payload, crash)
          return payload
        }
        if (exited) {
          return {
            running: false,
            exited: true,
            pid: godot.handle.pid,
            exit_code: exitCode ?? null,
            stdout: out,
            stderr: err,
            ...(report ? { exit_report: report } : {}),
            ...(rt.diagnoseCrash(out, err) || {}),
          }
        }
        return { running: true, pid: godot.handle.pid, stdout: out, stderr: err, ...(rt.diagnoseCrash(out, err) || {}) }
      },
    }),
  ]
}
