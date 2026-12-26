/**
 * Pure helpers for the Godot debugger guards (issue #13).
 *
 * Kept dependency-free so unit tests can import them without the DSH tool
 * runtime. dsh-godot-bridge.mjs uses them for argv construction, debugger-trap
 * detection, debugger trace extraction, ping classification, eval timeouts and
 * the user:// log-size warning.
 */

/**
 * Normalize godot_run_project launch options and reject malformed values
 * before a process is spawned. Kept pure for unit tests.
 *
 * Supported: verbose, user_args (array or shell-ish string, passed after `--`),
 * resolution (WxH), position (X,Y), fixed_fps, max_fps, movie_path
 * (--write-movie), user_data_dir (isolated user:// root via environment).
 *
 * @param {object} input raw launch options
 * @returns {{ok: true, options: object} | {ok: false, error: string}}
 */
export function normalizeLaunchOptions(input) {
  const raw = input === undefined || input === null ? {} : input
  const out = { verbose: raw.verbose === true }
  if (raw.verbose !== undefined && raw.verbose !== null && typeof raw.verbose !== 'boolean') {
    return { ok: false, error: 'verbose must be true or false' }
  }
  if (raw.user_args !== undefined && raw.user_args !== null) {
    if (typeof raw.user_args === 'string') {
      out.user_args = splitUserArgs(raw.user_args)
    } else if (Array.isArray(raw.user_args)) {
      if (!raw.user_args.every((item) => typeof item === 'string' || typeof item === 'number' || typeof item === 'boolean')) {
        return { ok: false, error: 'user_args must be an array of strings' }
      }
      out.user_args = raw.user_args.map((item) => String(item))
    } else {
      return { ok: false, error: 'user_args must be an array of strings or a space-separated string' }
    }
  } else {
    out.user_args = []
  }
  if (raw.resolution !== undefined && raw.resolution !== null && String(raw.resolution).trim() !== '') {
    let width = 0
    let height = 0
    if (typeof raw.resolution === 'string') {
      const m = raw.resolution.trim().match(/^(\d+)\s*[xX×]\s*(\d+)$/)
      if (!m) return { ok: false, error: 'resolution must look like "1280x720" or {width, height}' }
      width = Number(m[1])
      height = Number(m[2])
    } else if (typeof raw.resolution === 'object' && !Array.isArray(raw.resolution)) {
      width = Number(raw.resolution.width)
      height = Number(raw.resolution.height)
    } else {
      return { ok: false, error: 'resolution must look like "1280x720" or {width, height}' }
    }
    if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || height < 1 || width > 32768 || height > 32768) {
      return { ok: false, error: 'resolution width and height must be positive integers (1..32768)' }
    }
    out.resolution = width + 'x' + height
  }
  if (raw.position !== undefined && raw.position !== null && String(raw.position).trim() !== '') {
    let px = null
    let py = null
    if (typeof raw.position === 'string') {
      const m = raw.position.trim().match(/^(-?\d+)\s*,\s*(-?\d+)$/)
      if (!m) return { ok: false, error: 'position must look like "100,50" or {x, y}' }
      px = Number(m[1])
      py = Number(m[2])
    } else if (typeof raw.position === 'object' && !Array.isArray(raw.position)) {
      px = Number(raw.position.x)
      py = Number(raw.position.y)
    } else {
      return { ok: false, error: 'position must look like "100,50" or {x, y}' }
    }
    if (!Number.isInteger(px) || !Number.isInteger(py)) {
      return { ok: false, error: 'position x and y must be integers' }
    }
    out.position = px + ',' + py
  }
  if (raw.fixed_fps !== undefined && raw.fixed_fps !== null && String(raw.fixed_fps).trim() !== '') {
    const fps = Number(raw.fixed_fps)
    if (!Number.isFinite(fps) || fps < 1 || fps > 100000) {
      return { ok: false, error: 'fixed_fps must be a positive number (1..100000)' }
    }
    out.fixed_fps = Math.round(fps)
  }
  if (raw.max_fps !== undefined && raw.max_fps !== null && String(raw.max_fps).trim() !== '') {
    const maxFps = Number(raw.max_fps)
    if (!Number.isFinite(maxFps) || maxFps < 0 || maxFps > 100000) {
      return { ok: false, error: 'max_fps must be a number >= 0 (0 disables the cap)' }
    }
    out.max_fps = Math.round(maxFps)
  }
  if (raw.movie_path !== undefined && raw.movie_path !== null && String(raw.movie_path).trim() !== '') {
    if (typeof raw.movie_path !== 'string') return { ok: false, error: 'movie_path must be a file path string (usually .avi or .png)' }
    out.movie_path = raw.movie_path.trim()
  }
  if (raw.user_data_dir !== undefined && raw.user_data_dir !== null && String(raw.user_data_dir).trim() !== '') {
    if (typeof raw.user_data_dir !== 'string') return { ok: false, error: 'user_data_dir must be a directory path string' }
    out.user_data_dir = raw.user_data_dir.trim()
  }
  if (raw.mute !== undefined && raw.mute !== null) {
    if (typeof raw.mute !== 'boolean') return { ok: false, error: 'mute must be true or false' }
    out.mute = raw.mute
  }
  const renderingMethods = ['forward_plus', 'mobile', 'gl_compatibility']
  if (raw.rendering_method !== undefined && raw.rendering_method !== null && String(raw.rendering_method).trim() !== '') {
    const value = String(raw.rendering_method).trim().toLowerCase()
    if (!renderingMethods.includes(value)) {
      return { ok: false, error: 'rendering_method must be one of: ' + renderingMethods.join(', ') }
    }
    out.rendering_method = value
  }
  const renderingDrivers = ['vulkan', 'd3d12', 'opengl3', 'opengl3_angle', 'metal']
  if (raw.rendering_driver !== undefined && raw.rendering_driver !== null && String(raw.rendering_driver).trim() !== '') {
    const value = String(raw.rendering_driver).trim().toLowerCase()
    if (!renderingDrivers.includes(value)) {
      return { ok: false, error: 'rendering_driver must be one of: ' + renderingDrivers.join(', ') }
    }
    out.rendering_driver = value
  }
  const windowModes = ['windowed', 'fullscreen', 'maximized']
  if (raw.window_mode !== undefined && raw.window_mode !== null && String(raw.window_mode).trim() !== '') {
    const value = String(raw.window_mode).trim().toLowerCase()
    if (!windowModes.includes(value)) {
      return { ok: false, error: 'window_mode must be one of: ' + windowModes.join(', ') }
    }
    out.window_mode = value
  }
  const audioDrivers = ['Dummy', 'WASAPI', 'PulseAudio', 'ALSA', 'CoreAudio', 'JACK']
  if (raw.audio_driver !== undefined && raw.audio_driver !== null && String(raw.audio_driver).trim() !== '') {
    const value = String(raw.audio_driver).trim()
    const match = audioDrivers.find((name) => name.toLowerCase() === value.toLowerCase())
    if (!match) return { ok: false, error: 'audio_driver must be one of: ' + audioDrivers.join(', ') }
    out.audio_driver = match
  }
  if (raw.disable_vsync !== undefined && raw.disable_vsync !== null) {
    if (typeof raw.disable_vsync !== 'boolean') return { ok: false, error: 'disable_vsync must be true or false' }
    out.disable_vsync = raw.disable_vsync
  }
  return { ok: true, options: out }
}

/** Split a user_args string on whitespace while honoring single/double quotes. */
export function splitUserArgs(text) {
  const out = []
  const re = /"([^"]*)"|'([^']*)'|(\S+)/g
  let m
  while ((m = re.exec(String(text || ''))) !== null) {
    const value = m[1] !== undefined ? m[1] : (m[2] !== undefined ? m[2] : m[3])
    if (value !== '') out.push(value)
  }
  return out
}

/**
 * Environment overrides that move Godot's user:// data root for one spawned
 * process (protects real player saves). Godot on Windows reads APPDATA, on
 * Linux XDG_DATA_HOME, and macOS resolves Application Support from HOME.
 */
export function userDataEnv(dir, platform) {
  if (dir === undefined || dir === null || String(dir).trim() === '') return {}
  const value = String(dir).trim().replace(/\\/g, '/')
  const plat = platform === undefined ? process.platform : platform
  if (plat === 'win32') return { APPDATA: value }
  if (plat === 'darwin') return { HOME: value }
  return { XDG_DATA_HOME: value }
}

/** Build the godot_run_project argv. -d is opt-in (diagnostic mode) only. */
export function buildLaunchArgv(godotPath, projectPath, opts) {
  const options = opts === undefined || opts === null ? {} : opts
  const norm = normalizeLaunchOptions(options)
  const launch = norm.ok ? norm.options : { verbose: false, user_args: [] }
  const argv = [String(godotPath)]
  if (options.debug === true) argv.push('-d')
  argv.push('--path', String(projectPath))
  if (launch.verbose) argv.push('--verbose')
  if (launch.resolution) argv.push('--resolution', launch.resolution)
  if (launch.position) argv.push('--position', launch.position)
  if (launch.fixed_fps !== undefined) argv.push('--fixed-fps', String(launch.fixed_fps))
  if (launch.max_fps !== undefined) argv.push('--max-fps', String(launch.max_fps))
  if (launch.movie_path) argv.push('--write-movie', launch.movie_path)
  if (launch.rendering_method) argv.push('--rendering-method', launch.rendering_method)
  if (launch.rendering_driver) argv.push('--rendering-driver', launch.rendering_driver)
  if (launch.window_mode === 'fullscreen') argv.push('--fullscreen')
  else if (launch.window_mode === 'maximized') argv.push('--maximized')
  else if (launch.window_mode === 'windowed') argv.push('--windowed')
  if (launch.disable_vsync === true) argv.push('--disable-vsync')
  if (launch.mute === true || launch.audio_driver === 'Dummy') argv.push('--audio-driver', 'Dummy')
  else if (launch.audio_driver) argv.push('--audio-driver', launch.audio_driver)
  if (options.scene) argv.push(String(options.scene))
  if (launch.user_args.length > 0) {
    // Godot stops parsing engine options at `--`; OS.get_cmdline_user_args() reads the rest.
    argv.push('--', ...launch.user_args)
  }
  return argv
}

/**
 * Environment the bridge must pass to a spawned Godot so the in-game server can
 * tell it runs under the local debugger.
 *
 * The argv heuristic inside the server cannot work on a real spawn: Godot
 * consumes -d/--debug itself, so OS.get_cmdline_args() never contains them
 * (measured on 4.8 — same as 4.7.2: both launches report
 * ["--script","args.gd"]). The environment variable is the reliable channel.
 */
export function launchEnv(debug) {
  return { GODOT_BRIDGE_DEBUGGER: debug === true ? '1' : '0' }
}

/** True when captured stdout shows the interactive local debugger. */
export function detectDebuggerTrap(text) {
  const value = typeof text === 'string' ? text : ''
  return /(^|\n)\s*debug>\s*$/m.test(value) || /Debugger Break, Reason:/.test(value)
}

/**
 * Extract the debugger trace: the most recent "Debugger Break, Reason: ..."
 * line is the title, the immediately following "*Frame N - ..." lines are
 * frames (a <file>:<line> location is parsed out), and the raw tail (<=4KB) is
 * kept for reference.
 */
export function parseDebuggerTrace(text) {
  const value = typeof text === 'string' ? text : ''
  const lines = value.split(/\r?\n/)
  let titleIndex = -1
  for (let index = lines.length - 1; index >= 0; index--) {
    if (/Debugger Break, Reason:/.test(lines[index])) {
      titleIndex = index
      break
    }
  }
  const frames = []
  if (titleIndex >= 0) {
    for (let index = titleIndex + 1; index < lines.length; index++) {
      const line = lines[index]
      if (!/^\s*\*Frame \d+/.test(line)) {
        if (frames.length > 0) break
        continue
      }
      const location = /([A-Za-z]:[\\/][^\s()]+|res:\/\/[^\s():]+|[^\s():]+\.gd):(\d+)/.exec(line)
      frames.push({
        text: line.trim(),
        frame: Number((/\*Frame (\d+)/.exec(line) || [])[1]),
        file: location === null ? null : location[1],
        line: location === null ? null : Number(location[2]),
      })
    }
  }
  return {
    title: titleIndex >= 0 ? lines[titleIndex].trim() : null,
    frames: frames,
    tail: value.slice(-4096),
  }
}

/** The advisory returned when godot_run_project starts with debug:true. */
export function debuggerNote(debugEnabled) {
  if (debugEnabled !== true) return null
  return {
    warning: 'This instance runs with the local debugger (-d): eval is disabled, and a script error ends this run with a debugger_trace.',
    next: 'Use godot_run_headless --script to run code; restart without debug:true for interactive eval.',
  }
}

/**
 * Classify a godot_ping probe. A connection that is accepted but never answers
 * is a LIVE but unresponsive instance, not "no game".
 */
export function classifyProbe(response) {
  if (response !== null && response !== undefined && !response.error) return { game_running: true, responsive: true, diagnosis: null }
  const detail = response !== null && response !== undefined && typeof response.error === 'string' ? response.error : ''
  if (/timeout|timed out|unresponsive|no response/i.test(detail)) {
    return {
      game_running: true,
      responsive: false,
      diagnosis: 'unresponsive',
      note: 'The port accepted the connection but the instance did not answer in time; it may be stuck in the debugger or busy. Check godot_get_debug_output, then godot_stop_project and restart without debug:true.',
    }
  }
  return { game_running: false, responsive: false, diagnosis: null }
}

/** The eval timeout answer: a stuck instance is reported, never queued silently. */
export function evalTimeoutResult(command, timeoutMs) {
  const isEval = String(command) === 'eval'
  return {
    error: 'bridge timeout',
    diagnosis: 'unresponsive',
    command: String(command),
    timeout_ms: Number(timeoutMs) || null,
    next: isEval
      ? 'The instance may be stuck (a local-debugger trap is the usual cause). Check godot_get_debug_output; if it shows debug> or Debugger Break, godot_stop_project and restart without debug:true, or run the code with godot_run_headless --script.'
      : 'The instance did not answer; check godot_get_debug_output and restart it if needed.',
  }
}

/** Warn when the user:// log grew past the threshold; never deletes anything. */
export function logSizeWarning(bytes, threshold) {
  const size = Number(bytes)
  const limit = Number.isFinite(threshold) ? threshold : 256 * 1024 * 1024
  if (!Number.isFinite(size) || size < limit) return null
  return 'user://logs/godot.log is ' + Math.round(size / (1024 * 1024)) + ' MB; consider disabling debug/file_logging in project.godot and clearing the log by hand (the plugin never deletes user files).'
}

/**
 * How to leave the interactive debugger safely. NEVER send "continue": a syntax
 * error breaks again immediately (the same error), only "quit" really exits.
 */
export function debuggerRecoveryPlan() {
  return { action: 'quit', input: 'quit\n', waitMs: 3000, forbidden: ['continue'] }
}

/**
 * Classify how the diagnostic instance ended. Godot 4.8 exits with an
 * ACCESS_VIOLATION (3221225477 / 0xC0000005) after we write "quit" under the
 * local debugger — reproduced on the 4.8 Steam build, same as 4.7.2 — so a fast
 * exit is NOT a clean exit: only exit code 0 may be called "debugger-quit";
 * every other code is a crash trap, and a still-running process we had to
 * terminate is a killed trap.
 */
export function classifyDebuggerExit(input) {
  const value = input === undefined || input === null ? {} : input
  const exitCode = Number.isFinite(value.exitCode) ? value.exitCode : null
  if (value.killed === true) return { diagnosis: 'debugger-trap', exitCode: exitCode, crash: false, killed: true }
  if (value.exited !== true) return { diagnosis: 'debugger-trap', exitCode: exitCode, crash: false, killed: true }
  if (exitCode === 0) return { diagnosis: 'debugger-quit', exitCode: 0, crash: false, killed: false }
  return { diagnosis: 'debugger-trap', exitCode: exitCode, crash: true, killed: false }
}
