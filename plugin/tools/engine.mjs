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
      description: 'Start the project with no local debugger by default (so godot_command eval works) through a non-invasive external launcher: it never edits project.godot and never writes autoload files. Relative project_path values (including ".") resolve against the workspace root. debug:true is DIAGNOSTIC only: the debugger is attached, eval is refused, and script errors end the run with debugger_trace instead of hanging. Default false. LAYOUT: on Windows background defaults true - the game runs on a private non-input desktop (window_isolation:"private_desktop", cursor_isolation:"restricted_window_station"), muted, max_fps 60; background:false shows a visible window; headless:true runs without rendering. Saves: user_data "session" (default; isolated temp profile per project, kept across restarts in this session), "fresh" (new empty profile per launch, removed after stop) or "shared" (normal OS profile), or user_data_dir for an explicit persistent isolated root; real player saves are never touched unless shared. Options (validated): verbose (list leaked instances/resources), user_args or game_args (passed after --, read by OS.get_cmdline_user_args()), resolution "WxH" or {width,height}, position "X,Y", fixed_fps, max_fps, movie {path,fps,max_frames} or movie_path (Godot Movie Maker; parent dirs created; existing files never overwritten; AVI verified on stop) plus mute/audio_driver/audio_latency_ms, rendering_method/rendering_driver, window_mode, disable_vsync, restart:true (stop the managed instance first). An already-running instance of this project is ADOPTED (external:true) rather than duplicated. Returns pid, port, game_ready, launch_mode, background/window_isolation/cursor_isolation, user_data/user_data_dir, movie, launch_options. When the development round is finished, call godot_stop_project (graceful by default, returns exit_report and verified movie info). IMPORTANT: start Godot only through godot_* tools, never shell tools (the sandbox blocks user:// writes and a shell-launched engine dies with signal 11).',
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
        headless: { type: 'boolean', description: 'Run without rendering (--headless). For logic/headless tests; screenshots and clips need a rendered window.' },
        background: { type: 'boolean', description: 'Windows default true: run on a private non-input desktop with cursor writes restricted (window_isolation:"private_desktop"). Set false to show a visible window on the current desktop.' },
        user_data: { type: 'string', enum: ['session', 'fresh', 'shared'], description: 'user:// isolation mode. Default session: per-connection temp profile keyed by project (saves survive restarts, real saves untouched); fresh: new empty profile per launch; shared: the normal OS profile.' },
        audio_latency_ms: { type: 'number', description: 'Audio output latency in ms (--audio-output-latency, 1..1000).' },
        movie: { type: 'object', additionalProperties: false, description: 'Record with Godot Movie Maker: {path: "artifacts/run.avi" (workspace-relative .avi, must not exist), fps?: 30, max_frames?: 300 (20..1800)}. Fixed FPS, auto-stops after max_frames; stop_project verifies the AVI (finalized/frames/width/height).', properties: { path: { type: 'string', required: true }, fps: { type: 'number' }, max_frames: { type: 'number' } } },
        game_args: { type: 'array', items: { type: 'string' }, description: 'Alias of user_args (passed after `--`, read by OS.get_cmdline_user_args()).' },
        restart: { type: 'boolean', description: 'Stop the running managed instance first, then relaunch (e.g. after script changes).' },
      },
      timeoutMs: 60000,
      async execute(args, exec) {
        if (typeof rt.launchFromArgs === 'function') {
          return await rt.launchFromArgs(args, exec)
        }
        const projectPath = typeof rt.resolveProjectPath === 'function'
          ? await rt.resolveProjectPath(args.project_path, exec)
          : (args.project_path || await rt.getWorkspaceRoot(exec))
        if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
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
          verbose: args.verbose,
          user_args: args.user_args,
          game_args: args.game_args,
          resolution: args.resolution,
          position: args.position,
          fixed_fps: args.fixed_fps,
          max_fps: args.max_fps,
          movie_path: args.movie_path,
          movie: args.movie,
          user_data: args.user_data,
          user_data_dir: args.user_data_dir,
          mute: args.mute,
          background: args.background,
          headless: args.headless,
          audio_driver: args.audio_driver,
          audio_latency_ms: args.audio_latency_ms,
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
      description: 'Stop the Godot process started by godot_run_project (managed instances only; external/editor-launched instances are refused). graceful:true (default) sends quit so the game receives NOTIFICATION_WM_CLOSE_REQUEST and can save/cleanup before exiting; it waits grace_ms/timeout_ms (default 3000) and only terminates if it did not exit. mode "request" (default) | "quit" (direct SceneTree.quit) | "force"; force_on_timeout:false leaves the game running and returns exit_method:"pending", timed_out:true. The reply carries exit_report (exit_method, runtime_seconds, avg_fps, exit_code, script_errors, engine_errors, warnings, orphan_nodes, leaked_objects/resources, exit_phase log, clean_shutdown, hints), diagnostics.counts and movie: {finalized, frames, width, height, actual_fps, bytes} when recording was requested. graceful:false forces termination immediately.',
      properties: {
        graceful: { type: 'boolean', description: 'Default true: ask the game to close gracefully (NOTIFICATION_WM_CLOSE_REQUEST cleanup) before terminating. false = force terminate immediately.' },
        grace_ms: { type: 'number', description: 'Milliseconds to wait for the game to exit after the graceful close request before terminating it (default 3000, max 60000).' },
        mode: { type: 'string', enum: ['request', 'quit', 'force'], description: 'request (default): graceful window-close request; quit: direct SceneTree.quit; force: terminate immediately.' },
        timeout_ms: { type: 'number', description: 'Alias of grace_ms (0..60000): how long to wait before fallback.' },
        force_on_timeout: { type: 'boolean', description: 'Default true: terminate when the game does not exit within the timeout. false keeps it running and returns exit_method:"pending" with timed_out:true.' },
      },
      async execute(args, exec) {
        if (typeof rt.stopManagedInstance === 'function') {
          const stopOpts = { graceful: args.graceful, grace_ms: args.grace_ms }
          if (args.mode !== undefined) stopOpts.mode = args.mode
          if (args.timeout_ms !== undefined) stopOpts.timeout_ms = args.timeout_ms
          if (args.force_on_timeout !== undefined) stopOpts.force_on_timeout = args.force_on_timeout
          return await rt.stopManagedInstance(exec, stopOpts)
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
      description: 'Read stdout/stderr collected from the Godot process launched by godot_run_project. Incremental: returns only output new since the previous call. If the process has already exited it returns exited:true, exit_code and exit_report; after godot_stop_project the last exit_report is still available here with running:false. format:"summary" returns grouped diagnostics {healthy, counts:{errors, warnings, script_errors, runtime_errors, leaks, info}, issues:[{kind, severity, message, count, file?, line?, stack?}], output_tail?, next_offset?} - identical messages merged with a count, severity filters groups; scope:"all" re-reads everything captured without consuming (best after exit/stop); format:"both" returns summary plus raw stdout/stderr. For raw output, max_chars caps each stream (default 12000, keeping the tail with an [Earlier output truncated] marker); scope:"all" + raw_offset paginates from a character offset into the retained raw text (returns raw_page stdout/stderr offset/total/next_offset) without consuming incremental reads.',
      properties: {
        format: { type: 'string', enum: ['raw', 'summary', 'both'], description: 'raw (default) returns new stdout/stderr text; summary returns grouped diagnostics (counts + deduplicated issues with file:line and stacks); both returns summary plus raw text.' },
        scope: { type: 'string', enum: ['incremental', 'all'], description: 'incremental (default) consumes only new output; all re-reads everything captured so far without advancing the read cursor (best after exit/stop; required for raw_offset).' },
        severity: { type: 'string', enum: ['all', 'error', 'warning', 'script', 'runtime', 'leak', 'info'], description: 'For summary/both: only list groups of this kind/severity (default all).' },
        limit: { type: 'number', description: 'For summary/both: max groups to list (1-50, default 8).' },
        stack_depth: { type: 'number', description: 'For summary/both: stack lines kept per group (0-12, default 3).' },
        offset: { type: 'number', description: 'For summary/both: group offset for paging (use next_offset for the next page).' },
        raw_offset: { type: 'number', description: 'For raw/both with scope:"all": character offset into stdout/stderr to page raw text (returns raw_page with next_offset).' },
        max_chars: { type: 'number', description: 'Raw text budget per stream in characters (128-524288, default 12000).' },
      },
      async execute(args, exec) {
        const requestFormat = args.format === 'summary' ? 'summary' : (args.format === 'both' ? 'both' : 'raw')
        const scope = args.scope === 'all' ? 'all' : 'incremental'
        const maxCharsRaw = Number(args.max_chars)
        const maxChars = Number.isFinite(maxCharsRaw) ? Math.min(524288, Math.max(128, Math.round(maxCharsRaw))) : 12000
        const rawOffsetRaw = args.raw_offset
        let rawOffset = null
        if (rawOffsetRaw !== undefined && rawOffsetRaw !== null) {
          if (!Number.isFinite(Number(rawOffsetRaw)) || Number(rawOffsetRaw) < 0 || Number(rawOffsetRaw) > 524288) return { error: 'raw_offset must be 0..524288' }
          if (scope !== 'all') return { error: 'raw_offset requires scope:"all"' }
          if (requestFormat === 'summary') return { error: 'raw_offset requires format raw or both' }
          if (args.severity && args.severity !== 'all') return { error: 'raw_offset requires unfiltered raw logs (omit severity or use all)' }
          rawOffset = Math.floor(Number(rawOffsetRaw))
        }
        if (!godot) {
          if (lastExitReport) {
            return { running: false, last_exit_report: lastExitReport, ...(requestFormat !== 'raw' ? { format: requestFormat === 'both' ? 'both' : 'summary', healthy: lastExitReport.clean_shutdown === true } : {}), note: 'No Godot process is running; this is the exit report of the last stopped instance.' }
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
        const readAll = scope === 'all'
        if (collected && collected.stdout) {
          if (readAll) out = collected.stdout.readFrom(0).text || ''
          else {
            const r = collected.stdout.readFrom(godot.outOffset)
            out = r.text
            godot.outOffset = r.nextOffset
          }
        }
        if (collected && collected.stderr) {
          if (readAll) err = collected.stderr.readFrom(0).text || ''
          else {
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
        const rawSlice = () => {
          if (rawOffset === null) {
            const truncateTail = (text) => text.length > maxChars ? '[Earlier output truncated]\n' + text.slice(-maxChars) : text
            return { stdout: truncateTail(out), stderr: truncateTail(err) }
          }
          const cut = (text) => {
            const total = text.length
            const end = Math.min(total, rawOffset + maxChars)
            return {
              text: text.slice(Math.min(rawOffset, total), end),
              meta: { offset: rawOffset, total, ...(end < total ? { next_offset: end } : {}) },
            }
          }
          const so = cut(out)
          const se = cut(err)
          return { stdout: so.text, stderr: se.text, raw_page: { stdout: so.meta, stderr: se.meta } }
        }
        if (requestFormat === 'raw') {
          const raw = rawSlice()
          const pid = godot.handle.pid
          if (exited) {
            return {
              running: false,
              exited: true,
              pid,
              exit_code: exitCode ?? null,
              stdout: raw.stdout,
              stderr: raw.stderr,
              ...(raw.raw_page ? { raw_page: raw.raw_page } : {}),
              ...(report ? { exit_report: report } : {}),
              ...(rt.diagnoseCrash(out, err) || {}),
            }
          }
          return { running: true, pid, stdout: raw.stdout, stderr: raw.stderr, ...(raw.raw_page ? { raw_page: raw.raw_page } : {}), ...(rt.diagnoseCrash(out, err) || {}) }
        }
        const options = {
          scope,
          severity: typeof args.severity === 'string' ? args.severity : 'all',
          limit: Number.isFinite(Number(args.limit)) ? Math.min(50, Math.max(1, Math.round(Number(args.limit)))) : 8,
          stack_depth: Number.isFinite(Number(args.stack_depth)) ? Math.min(12, Math.max(0, Math.round(Number(args.stack_depth)))) : 3,
          offset: Number.isFinite(Number(args.offset)) ? Math.min(1000, Math.max(0, Math.round(Number(args.offset)))) : 0,
        }
        const summary = summarizeOutput(out, err, options)
        const payload = {
          running: !exited,
          pid: godot.handle.pid,
          format: requestFormat,
          scope,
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
        if (requestFormat === 'both') {
          const raw = rawSlice()
          payload.stdout = raw.stdout
          payload.stderr = raw.stderr
          if (raw.raw_page) payload.raw_page = raw.raw_page
        }
        if (exited) {
          payload.exited = true
          payload.exit_code = exitCode ?? null
          if (report) payload.exit_report = report
        }
        const crash = rt.diagnoseCrash(out, err)
        if (crash) Object.assign(payload, crash)
        return payload
      },
    }),

  ]
}
