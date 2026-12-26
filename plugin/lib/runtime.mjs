/**
 * godot-bridge — 运行时能力层
 * ===========================
 * 把原先全部内联在 `apply()` 里的有状态 helper 收拢到这里，按职责分块：
 *
 *   1. 引擎路径配置（configEditor → profile patch）
 *   2. 0.2 之前的存量配置回填
 *   3. 更新提示（best-effort 版本检查）
 *   4. 进程与端口管理（探测 / 接管 / 启动 / 看门狗）
 *   5. 游戏内 TCP 桥通信
 *   6. 无头与静态操作
 *   7. 项目文件读写与 autoload 安装
 *   8. 运行时工具的前置检查
 *   9. 激活：按需 skill（宿主支持时）、常驻小节降级、停时清理
 *
 * 约定：本模块只暴露 `createRuntime()`，返回的 rt 对象是工具层唯一入口。
 * 可变状态全部来自 state.mjs 的 live binding，因此跨模块读取永远是最新值。
 */

import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { randomUUID } from 'node:crypto'
import { tmpdir } from 'node:os'
import { dirname, isAbsolute, join, resolve as resolvePath } from 'node:path'
import { summarizeOutput } from './diagnostics.mjs'
import { inspectMovie } from './movie.mjs'
import {
  buildLauncherArgv,
  classifyDebuggerExit,
  debuggerNote,
  debuggerRecoveryPlan,
  detectDebuggerTrap,
  launchEnv,
  logSizeWarning,
  normalizeLaunchOptions,
  parseDebuggerTrace,
  userDataEnv,
} from '../debug-guard.mjs'
import { BRIDGE, PORT, PROMPT_SECTIONS } from './constants.mjs'
import { createBridge } from './bridge.mjs'
import { buildExitReport } from './exit-report.mjs'
import { getSection, setSectionKey } from './godot-format.mjs'
import { newToken, normalizeAbs } from './json.mjs'
import { resolveProjectPath as resolveProjectPathValue } from './project-path.mjs'
import {
  engineWriter,
  godot,
  setEngineWriter,
  setGodot,
  setLastExitReport,
} from './state.mjs'

/**
 * 创建一个运行时能力对象。
 *
 * @param {object} ctx      DSH 插件上下文（提供 subprocess / timer / fs / effects）
 * @param {object} config   本插件的 live 配置（volatile 字段是引用）
 * @param {object} opts     { assetDir } —— plugin/ 目录的绝对路径
 * @returns {object} rt     工具层使用的能力集合
 */
export function createRuntime(ctx, config, opts) {
  const subprocess = ctx.subprocess
  const assetDir = opts && opts.assetDir ? opts.assetDir : '.'

  let nodePath = null
  let sessionWorkspace = null
  // 宿主挂载了附件服务时（DSH 默认有），godot_screenshot 把截图变成模型可直接
  // 看的 image block；没有该服务时退回纯 JSON（不影响工具可用性）。
  let attachments = null
  if (typeof ctx.inject === 'function') {
    try {
      ctx.inject(['attachments'], function (cctx) {
        if (cctx && cctx.attachments) attachments = cctx.attachments
      })
    } catch (e) {}
  }

  // ── 1. 引擎路径配置（DSH 0.2 起的单栈设置服务，0.3 仍在用；用户所有）──────
  // godotPath 是可选的用户字段：Godot 是便携 exe，可能位于任意位置，因此
  // 插件作者与部署层都不预设路径。配置由 Config 承载，经 configEditor 写回
  // profile patch 并立即生效；服务缺失时只降级为指引，绝不从 apply 抛错，
  // 也绝不因此禁用纯文件类工具。未设置时 Godot 相关工具回退到 PATH 解析。
  //
  // volatile 字段解析为冻结的 `{ get() }` 引用，其值会就地更新而无需重挂载；
  // 普通字段则是值本身。
  function readField(value) {
    return value && typeof value.get === 'function' ? value.get() : value
  }

  ctx.inject(['configEditor'], function (cctx) {
    try {
      const editor = cctx.configEditor
      if (!editor || typeof editor.edit !== 'function') return
      setEngineWriter(async function (p) {
        const own = ctx.fiber && ctx.fiber.entry ? ctx.fiber.entry : null
        const rows = typeof editor.entries === 'function' ? editor.entries() : []
        const entry = rows.find(function (row) { return row === own })
          || rows.find(function (row) { return row && row.options && row.options.name === 'godot-bridge' })
        if (!entry) {
          throw new Error('cannot locate this plugin\'s configuration entry (a home patch or command-line overlay may own it); set `godotPath` by hand in the `tool-godot-bridge` row config of the profile\'s cordis.patch.yml instead')
        }
        await editor.edit(entry, function (previous) {
          return Object.assign({}, previous, { godotPath: p })
        })
      })
    } catch (e) {
      try { ctx.logger.warn('[dsh-godot-bridge] configEditor wiring skipped: ' + String((e && e.message) || e)) } catch (e2) {}
    }
  })


  // ── 3. node 可执行文件解析 ──────────────────────────────────────────────
  async function getNodePath() {
    if (nodePath) return nodePath
    try {
      nodePath = await subprocess.resolveExecutable('node')
    } catch (e) {
      nodePath = 'node'
    }
    return nodePath
  }

  // ── 4. 进程与端口管理 ────────────────────────────────────────────────────
  async function waitForGame(signal, maxMs, port) {
    const start = Date.now()
    let markerSeen = false
    while (Date.now() - start < maxMs) {
      if (signal && signal.aborted) return false
      const state = godot
      if (!state || !state.handle) return false
      if (handleExited(state.handle)) return false
      let text = ''
      try {
        if (state.handle.collected && state.handle.collected.stdout) text = state.handle.collected.stdout.readFrom(0).text || ''
      } catch (e) {}
      if (/^GODOTTCP_READY \d+\r?$/m.test(text)) { markerSeen = true; break }
      await ctx.timeout(40)
    }
    if (!markerSeen) return false
    for (let attempt = 0; attempt < 3; attempt++) {
      try {
        const resp = await runGameCommand('get_performance', {}, 4000, signal, port)
        if (resp && !resp.error) return true
      } catch (e) {}
      await ctx.timeout(120)
    }
    return false
  }

  // 扫描 Godot 的 stdout/stderr，找文件沙箱崩溃特征。经沙箱 shell（pwsh/
  // bash）启动时，Godot 的 user:// 日志写入被拒并以 signal 11 死亡；经本
  // 插件的非受限 subprocess 启动则永不触发。识别该特征，让模型直接拿到
  // 根因而非埋头翻日志。
  //
  // 两档置信度：*confident*（明确的权限/信号标记）与 *suspect*（Godot 遇到
  // I/O 失败但尚无硬信号文本）。两者都返回可执行的 `hint`，差别只影响模型
  // 对该根因的信任强度。
  function diagnoseCrash(out, err) {
    const text = String(out || '') + '\n' + String(err || '')
    if (!text.trim()) return null
    const confident = /user:\/\/|Permission denied|access denied|EPERM|error\s+13|EACCES|signal\s*11|SIGSEGV|segmentation fault|could not (open|create|write) .*log/i
    const suspect = /Failed to open|Failed to write|Cannot (open|create|write)|not permission|Operation not permitted|read-only file system/i
    if (confident.test(text)) {
      return {
        diagnosis: 'sandbox-crash',
        confidence: 'high',
        hint: 'Godot crashed because its user:// log/config writes were denied by the file sandbox (typical signal 11 / segmentation fault). You almost certainly launched Godot via pwsh/bash, which file-sandboxes child processes. Re-run through the godot_* tools instead: godot_run_project for an interactive run, godot_run_headless for a headless scene/logic run, godot_headless_op for static operations, or godot_export_project for exports — those all spawn Godot through the unconfined subprocess service and never hit this. Do NOT keep retrying the shell command.',
      }
    }
    if (suspect.test(text)) {
      return {
        diagnosis: 'sandbox-crash',
        confidence: 'low',
        hint: 'Godot reported an I/O failure that is consistent with a file-sandbox denial (its user:// log/config writes are blocked when launched through pwsh/bash). Prefer the godot_* tools (godot_run_project / godot_run_headless / godot_headless_op / godot_export_project), which spawn Godot through the unconfined subprocess service, before assuming a project bug.',
      }
    }
    return null
  }

  /** 写 stdin：适配不同 handle 实现暴露的写入 API。 */
  function writeStdinTo(handle, text) {
    if (!handle) return false
    try {
      if (handle.stdin && typeof handle.stdin.write === 'function') {
        handle.stdin.write(text)
        return true
      }
      if (typeof handle.write === 'function') {
        handle.write(text)
        return true
      }
      if (typeof handle.writeStdin === 'function') {
        handle.writeStdin(text)
        return true
      }
    } catch (e) {}
    return false
  }

  /** 进程退出码（handle 暴露时）。 */
  function exitCodeOf(handle) {
    if (!handle) return null
    if (Number.isFinite(handle.exitCode)) return handle.exitCode
    if (Number.isFinite(handle.code)) return handle.code
    if (handle.result && Number.isFinite(handle.result.exitCode)) return handle.result.exitCode
    return null
  }

  /** handle 是否报告进程已退出。 */
  function handleExited(handle) {
    if (!handle) return true
    if (handle.exited === true) return true
    if (typeof handle.exitCode === 'number') return true
    return false
  }

  /**
   * 诊断模式看门狗：盯 stdout 等交互式调试器，只写一次 "quit"（绝不
   * "continue"——语法错误会再次中断），最多等 3 秒，然后终止我们自己的
   * 实例。返回捕获的栈，避免栈信息丢失。
   */
  async function watchForDebugger(handle, exec, timeoutMs) {
    const plan = debuggerRecoveryPlan()
    const deadline = Date.now() + (Number.isFinite(timeoutMs) ? timeoutMs : 20000)
    let trapText = ''
    while (Date.now() < deadline) {
      let out = ''
      try {
        if (handle.collected && handle.collected.stdout) out = handle.collected.stdout.readFrom(0).text || ''
      } catch (e) {}
      if (detectDebuggerTrap(out)) {
        trapText = out
        break
      }
      if (handleExited(handle)) return null
      await ctx.timeout(250)
    }
    if (trapText === '') return null
    const trace = parseDebuggerTrace(trapText)
    const wroteQuit = writeStdinTo(handle, plan.input)
    const exited = await Promise.race([
      Promise.resolve(handle.waitForExit(exec.signal)).then(function () { return true }).catch(function () { return true }),
      ctx.timeout(plan.waitMs).then(function () { return false }),
    ])
    if (exited !== true) {
      try { handle.terminate() } catch (e) {}
      try { await handle.waitForExit(exec.signal) } catch (e) {}
    }
    return {
      trace: trace,
      wroteQuit: wroteQuit,
      quitInput: plan.input,
      exited: exited === true,
      killed: exited !== true,
      exitCode: exitCodeOf(handle),
    }
  }

  /**
   * 描述一个停在本地调试器里的受管实例。命令超时时调用，让调试器中断
   * 读起来就是中断，而不是干巴巴的 "bridge timeout"。尽力而为：写入
   * quit、停掉我们自己的实例、保留解析出的栈。
   */
  function debuggerTrapResult(command) {
    if (!godot || godot.external || !godot.handle) return null
    let text = ''
    try {
      if (godot.handle.collected && godot.handle.collected.stdout) text = godot.handle.collected.stdout.readFrom(0).text || ''
    } catch (e) {
      return null
    }
    if (text === '' || !detectDebuggerTrap(text)) return null
    const plan = debuggerRecoveryPlan()
    const wroteQuit = writeStdinTo(godot.handle, plan.input)
    try { godot.handle.terminate() } catch (e) {}
    return {
      error: 'bridge timeout',
      diagnosis: 'debugger-trap',
      command: String(command),
      debugger_trace: parseDebuggerTrace(text),
      quit_written: wroteQuit,
      next: 'The instance entered the local debugger (a script error) and was stopped; the stack is in debugger_trace. Restart without debug:true, or run code with godot_run_headless --script.',
    }
  }

  /** 尽力而为的 user:// 日志体积告警；绝不删除任何东西。 */
  async function userLogWarning(projectPath) {
    try {
      if (!ctx.fs || typeof ctx.fs.stat !== 'function') return null
      const appData = process.env.APPDATA
      if (!appData) return null
      const name = String(projectPath).split(/[\\/]/).filter(Boolean).slice(-1)[0]
      const path = join(appData, 'Godot', 'app_userdata', name, 'logs', 'godot.log')
      const info = await ctx.fs.stat(path)
      if (!info || typeof info.size !== 'number') return null
      return logSizeWarning(info.size)
    } catch (e) {
      return null
    }
  }

  // ── 启动辅助：非侵入 launcher / 独立存档目录 / Windows 私有桌面 ────────
  let profileRoot = null
  const sessionProfileDirs = new Map()
  const tempProfileDirs = new Set()

  function dataRootEnv(root) {
    mkdirSync(root, { recursive: true })
    const env = {}
    const sub = (name) => { const dir = join(root, name); mkdirSync(dir, { recursive: true }); return dir }
    if (process.platform === 'win32') {
      env.APPDATA = sub('roaming')
      env.LOCALAPPDATA = sub('local')
    } else if (process.platform === 'darwin') {
      env.HOME = root
    } else {
      env.XDG_CACHE_HOME = sub('cache')
      env.XDG_DATA_HOME = sub('data')
      env.XDG_CONFIG_HOME = sub('config')
    }
    return env
  }

  async function resolveUserProfile(launch, projectPath, exec) {
    if (launch.user_data === 'shared') return { env: {}, mode: 'shared', dir: null, cleanupOnExit: null }
    if (launch.user_data_dir) {
      let raw = String(launch.user_data_dir)
      if (!isAbsolute(raw)) {
        const resolved = await resolveProjectPath(raw, exec)
        if (resolved) raw = resolved
      }
      const root = resolvePath(raw)
      mkdirSync(root, { recursive: true })
      return { env: dataRootEnv(root), mode: 'persistent', dir: root, cleanupOnExit: null }
    }
    if (!profileRoot) profileRoot = mkdtempSync(join(tmpdir(), 'godottcp-profile-'))
    if (launch.user_data === 'fresh') {
      const root = mkdtempSync(join(profileRoot, 'run-'))
      tempProfileDirs.add(root)
      return { env: dataRootEnv(root), mode: 'fresh', dir: root, cleanupOnExit: root }
    }
    const key = normalizeAbs(projectPath) || projectPath
    if (!sessionProfileDirs.has(key)) sessionProfileDirs.set(key, mkdtempSync(join(profileRoot, 'session-')))
    const root = sessionProfileDirs.get(key)
    return { env: dataRootEnv(root), mode: 'session', dir: root, cleanupOnExit: null }
  }

  function cleanupProfileDir(dir) {
    if (!dir) return
    try { rmSync(dir, { recursive: true, force: true }) } catch (e) {}
    tempProfileDirs.delete(dir)
  }

  ctx.effect(function () {
    return function () {
      for (const dir of tempProfileDirs) cleanupProfileDir(dir)
      if (profileRoot) {
        try { rmSync(profileRoot, { recursive: true, force: true }) } catch (e) {}
        profileRoot = null
      }
      sessionProfileDirs.clear()
    }
  })

  function windowsArgument(value) {
    return '"' + String(value).replace(/(\\*)"/g, '$1$1\\"').replace(/\\+$/g, (tail) => tail + tail) + '"'
  }

  function normalizeScenePath(scene) {
    if (!scene) return ''
    const raw = String(scene).trim()
    if (!raw) return ''
    if (/^(res|uid):\/\//.test(raw)) return raw
    return 'res://' + raw.replace(/^\.?[\\/]/, '').replace(/\\/g, '/')
  }

  // 在具体端口上启动一个 Godot 进程（受管、归我们所有）。不修改工程文件：
  // 通过外部 launch.gd（--script）挂载随包交互服务器并切换场景。
  async function spawnOwnInstance(gp, projectPath, port, opts, exec, extra) {
    const norm = normalizeLaunchOptions(opts)
    if (!norm.ok) return { error: norm.error }
    const launch = norm.options
    const token = newToken()
    const debugMode = opts.debug === true
    const headless = launch.headless === true
    const background = !headless && (launch.background ?? (process.platform === 'win32'))
    if (background && process.platform !== 'win32') {
      return { error: 'background mode requires Windows. Set background:false or headless:true.' }
    }
    if (launch.background === true && headless) return { error: 'headless runs cannot use background:true' }
    const mute = headless || launch.mute === true || launch.audio_driver === 'Dummy' || (background && !launch.audio_driver && launch.mute !== false)
    let maxFps = launch.max_fps
    if (maxFps === undefined && (background || headless)) maxFps = 60

    // 录像：解析工作区相对路径、建父目录、拒绝覆盖已有文件。
    let movie = null
    const builderOpts = { ...opts }
    const rawMoviePath = launch.movie ? launch.movie.path : launch.movie_path
    if (rawMoviePath) {
      let moviePath = String(rawMoviePath)
      if (!isAbsolute(moviePath)) {
        const root = (await getWorkspaceRoot(exec)) || projectPath
        moviePath = resolvePath(root, moviePath)
      } else moviePath = resolvePath(moviePath)
      if (existsSync(moviePath)) {
        return { error: 'Movie file already exists: ' + moviePath, hint: 'Pass a new path for each recording; existing files are never overwritten.' }
      }
      try { mkdirSync(dirname(moviePath), { recursive: true }) } catch (e) {
        return { error: 'Could not create movie directory for ' + moviePath + ': ' + String((e && e.message) || e) }
      }
      if (launch.movie) {
        movie = { ...launch.movie, path: moviePath }
        builderOpts.movie = movie
        delete builderOpts.movie_path
      } else {
        movie = { path: moviePath, fps: launch.fixed_fps ?? 30, max_frames: null }
        builderOpts.movie_path = moviePath
      }
    }
    const spawnOpts = { ...builderOpts, mute, ...(maxFps !== undefined ? { max_fps: maxFps } : {}) }
    if (launch.audio_driver && mute && launch.audio_driver !== 'Dummy') spawnOpts.audio_driver = 'Dummy'

    let profile
    try {
      profile = await resolveUserProfile(launch, projectPath, exec)
    } catch (e) {
      return { error: 'Could not prepare user data directory: ' + String((e && e.message) || e) }
    }
    const sceneEnv = normalizeScenePath(opts.scene)
    const launcherPath = join(assetDir, 'launch.gd')
    const argv = buildLauncherArgv(gp, projectPath, spawnOpts, launcherPath)
    if (!existsSync(launcherPath)) return { error: 'Bridge launcher missing: ' + launcherPath }

    const applied = {}
    if (launch.verbose) applied.verbose = true
    if (launch.user_args.length > 0) applied.user_args = launch.user_args
    if (launch.resolution) applied.resolution = launch.resolution
    if (launch.position) applied.position = launch.position
    if (launch.fixed_fps !== undefined) applied.fixed_fps = launch.fixed_fps
    if (maxFps !== undefined) applied.max_fps = maxFps
    if (movie) applied.movie = { path: movie.path, fps: movie.fps, max_frames: movie.max_frames }
    if (launch.user_data) applied.user_data = launch.user_data
    if (launch.user_data_dir) applied.user_data_dir = launch.user_data_dir
    if (mute) applied.mute = true
    else if (launch.mute === false) applied.mute = false
    if (launch.background !== undefined) applied.background = launch.background
    if (headless) applied.headless = true
    if (launch.rendering_method) applied.rendering_method = launch.rendering_method
    if (launch.rendering_driver) applied.rendering_driver = launch.rendering_driver
    if (launch.window_mode) applied.window_mode = launch.window_mode
    if (launch.audio_driver) applied.audio_driver = mute && launch.audio_driver !== 'Dummy' ? 'Dummy' : launch.audio_driver
    if (launch.audio_latency_ms !== undefined) applied.audio_latency_ms = launch.audio_latency_ms
    if (launch.disable_vsync === true) applied.disable_vsync = true

    const childEnv = {
      GODOT_BRIDGE_PORT: String(port),
      GODOT_BRIDGE_TOKEN: token,
      GODOT_BRIDGE_SCENE: sceneEnv,
      ...launchEnv(opts.debug === true),
      ...profile.env,
    }
    const stdio = {
      stdin: debugMode ? 'pipe' : 'ignore',
      stdout: { collect: { maxBytes: 4 * 1024 * 1024, spill: { maxBytes: 32 * 1024 * 1024 } } },
      stderr: { collect: { maxBytes: 4 * 1024 * 1024, spill: { maxBytes: 32 * 1024 * 1024 } } },
    }
    let handle
    let helper = null
    try {
      if (background) {
        const ticket = randomUUID()
        const configDir = mkdtempSync(join(tmpdir(), 'godot-bridge-desktop-'))
        const configFile = join(configDir, 'launch.json')
        writeFileSync(configFile, JSON.stringify({ cursorGuard: { exe: gp, line: argv.map(windowsArgument).join(' '), owner: process.pid, ticket } }), 'utf8')
        const shellDir = join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0')
        const helperArgv = [join(shellDir, 'powershell.exe'), '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', join(assetDir, 'windows', 'desktop.ps1'), configFile]
        helper = { ticket, configDir, cleanup: function () { try { rmSync(configDir, { recursive: true, force: true }) } catch (e) {} } }
        handle = subprocess.spawn({
          argv: helperArgv,
          cwd: projectPath,
          env: childEnv,
          stdio: stdio,
          graceMs: 3000,
          signal: exec.signal,
        })
      } else {
        handle = subprocess.spawn({
          argv: argv,
          cwd: projectPath,
          env: childEnv,
          stdio: stdio,
          graceMs: 3000,
          signal: exec.signal,
        })
      }
    } catch (e) {
      if (helper) helper.cleanup()
      if (profile && profile.cleanupOnExit) cleanupProfileDir(profile.cleanupOnExit)
      return { error: 'failed to spawn Godot: ' + (e && e.message) }
    }
    setLastExitReport(null)
    const launchArgs = { ...opts, project_path: projectPath }
    setGodot({
      handle: handle,
      outOffset: 0,
      errOffset: 0,
      projectPath: projectPath,
      scene: opts.scene || null,
      port: port,
      token: token,
      external: false,
      externalPid: null,
      startedAt: Date.now(),
      launchOptions: applied,
      launchArgs: launchArgs,
      gamePid: null,
      helperPid: handle.pid ?? null,
      helper: helper,
      background: background,
      headless: headless,
      movie: movie,
      profileDir: profile.cleanupOnExit,
      userDataMode: profile.mode,
      userDataDir: profile.dir,
    })
    const ready = await waitForGame(exec.signal, opts.wait_ms || 20000, port)
    let debuggerWatch = null
    if (debugMode) debuggerWatch = await watchForDebugger(handle, exec, opts.wait_ms || 20000)
    let diagnosis = null
    if (!ready && debuggerWatch === null) {
      let out = ''
      let err = ''
      try {
        if (handle.collected && handle.collected.stdout) out = handle.collected.stdout.readFrom(0).text || ''
        if (handle.collected && handle.collected.stderr) err = handle.collected.stderr.readFrom(0).text || ''
      } catch (e) {}
      diagnosis = diagnoseCrash(out, err)
      if (!diagnosis && background) {
        diagnosis = {
          diagnosis: 'background-launch-failed',
          hint: 'Private Windows desktop launch failed. Check Windows PowerShell, .NET Add-Type and window station/desktop permissions (see stderr), or use headless:true for logic tests / background:false to show a visible window.',
          ...(err.trim() ? { stderr_tail: err.slice(-1500) } : {}),
          ...(out.trim() ? { stdout_tail: out.slice(-600) } : {}),
        }
      }
    }
    const debugNote = debuggerNote(debugMode)
    const logWarning = debugMode ? await userLogWarning(projectPath) : null
    let scriptErrorText = ''
    try {
      if (handle.collected && handle.collected.stdout) scriptErrorText += handle.collected.stdout.readFrom(0).text || ''
      if (handle.collected && handle.collected.stderr) scriptErrorText += handle.collected.stderr.readFrom(0).text || ''
    } catch (e) {}
    const scriptErrorHint = /SCRIPT ERROR/.test(scriptErrorText)
      ? 'A SCRIPT ERROR was captured: read it here first (file and line are included). Only if you need the multi-frame stack, restart with debug:true (diagnostic mode: eval is disabled, and the run ends with a debugger_trace).'
      : null
    const watchResult = debuggerWatch === null
      ? null
      : (function () {
          const classified = classifyDebuggerExit({ exited: debuggerWatch.exited, exitCode: debuggerWatch.exitCode, killed: debuggerWatch.killed })
          return {
            diagnosis: classified.diagnosis,
            exit_code: classified.exitCode,
            crash: classified.crash,
            killed: classified.killed,
            debugger_trace: debuggerWatch.trace,
            next:
              classified.diagnosis === 'debugger-quit'
                ? 'The local debugger exited cleanly (exit 0). The script error is in debugger_trace; fix it and restart without debug:true, or run code with godot_run_headless --script.'
                : 'The instance did not exit cleanly after quit (exit ' + String(classified.exitCode) + (classified.crash ? ', access violation / crash' : ', killed') + '). The script error is in debugger_trace; fix it and restart without debug:true, and run code with godot_run_headless --script because eval is disabled in diagnostic mode.',
            debugger: { quit_written: debuggerWatch.wroteQuit, input: debuggerWatch.quitInput, killed: classified.killed },
          }
        })()
    let gamePid = null
    let info = null
    if (ready && debuggerWatch === null) {
      try { info = await runGameCommand('get_instance_info', {}, 4000, exec.signal, port) } catch (e) {}
      const hostMatch = /^GODOTTCP_HOST \S+ (\d+)\r?$/m.exec(scriptErrorText)
      gamePid = (info && Number.isFinite(Number(info.pid)) ? Number(info.pid) : null) || (hostMatch ? Number(hostMatch[1]) : null) || handle.pid
      if (godot !== null) {
        godot.gamePid = gamePid
        if (info && info.user_dir) godot.userDataDir = info.user_dir
      }
    }
    return {
      pid: gamePid || handle.pid,
      project_path: projectPath,
      godot_path: gp,
      scene: opts.scene || null,
      launch_mode: 'launcher',
      game_ready: ready && debuggerWatch === null,
      managed: true,
      external: false,
      port: port,
      debug: debugMode,
      headless: headless,
      background: background,
      mute: mute,
      max_fps: maxFps,
      ...(background ? { window_isolation: 'private_desktop', cursor_isolation: 'restricted_window_station' } : {}),
      ...(profile.mode === 'shared' ? {} : { user_data: profile.mode, user_data_dir: profile.dir }),
      ...(info && info.window_size ? { window_size: info.window_size } : {}),
      ...(movie ? { movie: { ...movie } } : {}),
      ...(Object.keys(applied).length > 0 ? { launch_options: applied } : {}),
      ...(scriptErrorHint ? { hint: scriptErrorHint } : {}),
      ...(debugNote ? debugNote : {}),
      ...(logWarning ? { log_warning: logWarning } : {}),
      ...(extra.conflictNote ? { conflict: extra.conflictNote } : {}),
      ...(diagnosis || {}),
      ...(watchResult || {}),
      note: ready && debuggerWatch === null
        ? 'Game interaction server reachable on 127.0.0.1:' + port
        : watchResult !== null
          ? 'The instance entered the local debugger (diagnostic mode); it was stopped and the trace is in debugger_trace.'
          : (diagnosis
            ? diagnosis.hint
            : 'Game process started but the interaction server did not answer in time; call godot_get_debug_output to diagnose'),
      ...(ready && debuggerWatch === null
        ? { cleanup_hint: 'When this development round is finished, call godot_stop_project so no background Godot engine is left running.' }
        : {}),
    }
  }

  // 协议版本闸门。旧版 autoload 会应答老命令（get_performance 等），但插件
  // 升级后新增的命令或改变的返回契约在它上面完全静默失效——没有这道闸，界面
  // 会显示"接管成功"而实际一条新行为都不生效。宁可明确报错，也不要无声降级。
  // 服务端在 get_instance_info 里上报 `protocol`；加新命令或改返回契约时两边
  // 一起 +1。
  const PROTOCOL = 9
  function requireCurrentProtocol(inst) {
    const proto = Number(inst && inst.protocol)
    if (Number.isFinite(proto) && proto >= PROTOCOL) return null
    return {
      error: 'The Godot instance answering on this port is running an older bridge (protocol '
        + (Number.isFinite(proto) ? String(proto) : 'unknown')
        + '; this plugin requires ' + PROTOCOL + '). Those older builds silently lose real behavior: get_property'
        + ' returns success/null for a missing property, set_property skips type checking, screenshot cannot write'
        + ' straight to disk with save_path, unknown parameter keys are dropped without a warning, and 64-bit ids'
        + ' lose precision. Stop that instance (F8 in the editor, or quit in-game) and call godot_run_project again;'
        + ' fresh launches now run the bundled bridge via an external launcher and never edit project files.',
      protocol: Number.isFinite(proto) ? proto : null,
    }
  }

  // 为某个项目启动 Godot 并等待交互服务器。返回值形状与 godot_run_project 相同。
  //
  // 端口/所有权处理（绝不启动无法绑定的重复实例）：
  //  1. 探测请求端口（默认 9090）上是否有实例应答。
  //  2. 若有：
  //     - token 与本次插件启动的实例一致 → 复用它（受管）。
  //     - 与请求项目相同 → **接管**：不新起进程，标记 external。
  //     - 不同项目 → 尝试下一个端口（9091..9093）并在那里启动。
  //  3. 若无应答 → 正常在请求端口启动，注入新的所有权令牌
  //     （GODOT_BRIDGE_TOKEN / GODOT_BRIDGE_PORT），让 autoload 上报可验证身份。
  async function launchProject(projectPath, opts, exec) {
    const gp = await resolveGodotPath(opts.godot_path)
    if (!gp) return { error: GODOT_PATH_GUIDANCE }
    const wantPort = Number.isInteger(opts.port) && opts.port > 0 && opts.port <= 65535 ? opts.port : PORT
    const wantAbs = normalizeAbs(projectPath)

    // ── 步骤 1：请求端口上已经有什么？──
    const existing = await probeInstance(wantPort, exec.signal)
    if (existing && existing.unknown) {
      // 有活服务应答但不上报身份（旧 autoload）。绝不在其上启动重复实例——
      // 这正是会崩的场景。改试其他端口，或解释原因。
      if (opts.allowAltPort !== false) {
        for (let alt = wantPort + 1; alt <= wantPort + 5; alt++) {
          const other = await probeInstance(alt, exec.signal)
          if (other) continue
          return await spawnOwnInstance(gp, projectPath, alt, opts, exec, {
            adopted: false,
            conflictNote: 'port ' + wantPort + ' is occupied by an unidentified instance; this instance listens on ' + alt,
          })
        }
      }
      return {
        error: 'Port ' + wantPort + ' is occupied by a live Godot instance that does not report identity (an older or unrelated bridge). The plugin will not spawn a duplicate over it. Stop that instance, pass godot_run_project(port=<free>) to use another port, or start with an external launcher that reports identity.',
      }
    }
    if (existing && existing.token !== '' && godot && godot.token === existing.token) {
      // 我们自己先前启动的进程仍在运行：复用。但先确认协议版本——升级插件
      // 后旧进程仍跑着旧 autoload，新命令在它上面会静默失效。
      const stale = requireCurrentProtocol(existing)
      if (stale) return stale
      godot.port = existing.port || wantPort
      return {
        pid: existing.pid,
        project_path: projectPath,
        godot_path: gp,
        scene: opts.scene || null,
        launch_mode: 'launcher',
        game_ready: true,
        managed: true,
        port: godot.port,
        note: 'Reusing the game instance this plugin already started (pid ' + existing.pid + ').',
        cleanup_hint: 'When this development round is finished, call godot_stop_project so no background Godot engine is left running.',
      }
    }
    if (existing) {
      const sameProject = existing.projectAbs !== '' && wantAbs !== '' && existing.projectAbs === wantAbs
      if (sameProject) {
        // 用户启动（或其他会话）的**本项目**实例已在运行。接管它之前，同样
        // 先确认协议版本：接管一个旧 autoload 的实例，等于宣称成功却让所有
        // 新命令静默失效。
        const stale = requireCurrentProtocol(existing)
        if (stale) return stale
        // 接管它：驱动它、绝不启动重复实例、也绝不让 godot_stop_project
        // 终止我们没启动的东西。
        setGodot({
          handle: null,
          outOffset: 0,
          errOffset: 0,
          projectPath: projectPath,
          scene: opts.scene || null,
          port: existing.port || wantPort,
          token: existing.token,
          external: true,
          externalPid: existing.pid,
        })
        return {
          pid: existing.pid,
          project_path: projectPath,
          godot_path: gp,
          scene: opts.scene || null,
          launch_mode: 'adopted',
          game_ready: true,
          managed: false,
          external: true,
          port: godot.port,
          note: 'A Godot instance of this project is already running (pid ' + existing.pid
            + ', launched by you in the editor or by another session). The plugin ADOPTED it instead of'
            + ' starting a duplicate — you can drive it with godot_command now. The plugin will NOT terminate'
            + ' this instance (godot_stop_project refuses external processes); to stop it, press F8 in the'
            + ' Godot editor or quit the game in-game.',
          cleanup_hint: 'When this development round is finished, stop the game (F8 in the editor or quit in-game) so no background engine is left running.',
        }
      }
      // 端口上是别的项目：既不是我们的，也不是目标的。换个新端口，而不是
      // 失败或冲突。
      if (opts.allowAltPort !== false) {
        for (let alt = wantPort + 1; alt <= wantPort + 5; alt++) {
          const other = await probeInstance(alt, exec.signal)
          if (other) continue
          return await spawnOwnInstance(gp, projectPath, alt, opts, exec, {
            adopted: false,
            conflictNote: 'port ' + wantPort + ' was occupied by another Godot project; this instance listens on ' + alt,
          })
        }
      }
      return {
        error: 'Port ' + wantPort + ' is occupied by a different Godot project; pass godot_run_project(port=<free>) to pick another port, or stop the other project first.',
      }
    }
    // ── 步骤 2/3：那里没有东西——启动我们自己的实例。──
    return await spawnOwnInstance(gp, projectPath, wantPort, opts, exec, { adopted: false })
  }

  // 运行时工具（godot_command / godot_screenshot）的公共前置：确保 9090 上
  // 有游戏在应答。没有在跑时，若能推导出 Godot 项目（显式 project_path，
  // 或会话工作区里有 project.godot），就自愈式启动它——否则返回可执行指引，
  // 而不是干巴巴的 ECONNREFUSED。只做只读探测，无跨会话副作用。
  async function ensureGameService(args, exec) {
    try {
      const resp = await runGameCommand('get_performance', {}, 1500, exec.signal)
      if (resp && !resp.error) return null
    } catch (e) {}
    // 插件持有进程：给它启动宽限期，然后诊断。
    if (godot) {
      for (let i = 0; i < 5; i++) {
        await ctx.timeout(1000)
        if (exec.signal && exec.signal.aborted) return { error: 'cancelled while waiting for the game server' }
        try {
          const r = await runGameCommand('get_performance', {}, 1500, exec.signal)
          if (r && !r.error) return null
        } catch (e) {}
      }
      return { error: 'The Godot process is running but the interaction server (127.0.0.1:' + (godot.port || PORT) + ') is not answering; it may have crashed or the bridge server failed to load. Call godot_get_debug_output to diagnose, or godot_run_project to restart.' }
    }
    // 没有游戏：推导 Godot 项目并自愈式启动。
    // project_path 可以是相对路径（`.` / `./game`）：按 workspace 根解析，
    // 不能把 `.` 原样交给 Godot（它的 cwd 未必是 workspace 根）。
    let project = null
    if (args.project_path !== undefined && args.project_path !== null && String(args.project_path).trim() !== '') {
      project = await resolveProjectPath(args.project_path, exec)
    }
    if (!project) {
      const root = await getWorkspaceRoot(exec)
      if (root) {
        const pg = await readProjectFile(root, 'project.godot')
        if (pg !== null) project = root
      }
    }
    if (!project) {
      return { error: 'No Godot game is answering on 127.0.0.1:' + PORT + ' and no Godot project is derivable here. Call godot_run_project with the project path to start it (it launches through an external non-invasive launcher), or pass project_path to this tool.' }
    }
    const launched = await launchProject(project, {}, exec)
    if (launched.error) return launched
    if (!launched.game_ready) {
      return { error: 'Started the game but the interaction server did not answer in time; call godot_get_debug_output to diagnose.' }
    }
    return null
  }

  // ── 5. 游戏内 TCP 桥通信 ─────────────────────────────────────────────────
  //
  // 两条路径，同一份结果：
  //   1. 进程内长连接（lib/bridge.mjs）——默认路径。旧实现每条命令 spawn 一个
  //      `node -e` 子进程，那 0.6–0.9s 几乎全是 Node 冷启动，不是 TCP 往返。
  //   2. spawn 一次性 node 桥——降级路径。只在长连接**没能送出请求**时使用
  //      （连接被拒/超时/未发出即中断）；请求已发出后的超时不降级，否则一条
  //      有副作用的命令会被执行两次。
  const bridge = createBridge()

  ctx.effect(function () {
    return function () { bridge.closeAll() }
  })

  async function runGameCommand(command, params, timeoutMs, signal, port) {
    const limit = Number.isFinite(Number(timeoutMs)) && Number(timeoutMs) > 0 ? Number(timeoutMs) : 20000
    const targetPort = Number.isInteger(port) && port > 0 && port <= 65535
      ? port
      : ((godot && Number.isInteger(godot.port)) ? godot.port : PORT)

    try {
      const viaSocket = await bridge.send(targetPort, command, params, limit, signal)
      if (viaSocket !== null) return viaSocket
    } catch (e) {}

    return await runGameCommandViaSpawn(command, params, limit, signal, targetPort)
  }

  async function runGameCommandViaSpawn(command, params, timeoutMs, signal, targetPort) {
    const node = await getNodePath()
    const root = await getWorkspaceRoot()
    let handle
    try {
      handle = subprocess.spawn({
        argv: [node, '-e', BRIDGE, String(command), JSON.stringify(params || {}), String(timeoutMs || 20000), String(targetPort)],
        cwd: root || '.',
        stdio: {
          stdin: 'ignore',
          stdout: { collect: { maxBytes: 8 * 1024 * 1024 } },
          stderr: 'inherit',
        },
        graceMs: 3000,
        signal: signal,
      })
    } catch (e) {
      return { error: 'bridge spawn failed: ' + (e && e.message) }
    }
    let outcome
    try {
      outcome = await handle.done
    } catch (e) {
      return { error: 'bridge spawn failed: ' + (e && e.message) }
    }
    let text = ''
    try {
      if (handle.collected && handle.collected.stdout) {
        text = handle.collected.stdout.readFrom(0).text || ''
      }
    } catch (e) {}
    const line = text.split('\n')[0].trim()
    if (!line) return { error: 'no response from bridge (exit ' + outcome.exitCode + ')' }
    try {
      return JSON.parse(line)
    } catch (e) {
      return { error: 'unparsable bridge output', raw: line.slice(0, 500) }
    }
  }

  // 探测某端口上应答的 McpInteractionServer；返回解析后的 get_instance_info
  // （身份），无应答返回 null，有应答但不上报身份（例如跑着旧 autoload、没有
  // get_instance_info 的实例）返回 { unknown: true } 标记。
  // 未知占用**绝不能**当成空端口——在它上面启动会造出无法绑定的重复实例。
  async function probeInstance(port, signal) {
    const resp = await runGameCommand('get_instance_info', {}, 3000, signal, port)
    if (!resp) return null
    if (resp.error || !resp.success) {
      // 有东西应答但不会说 get_instance_info。存活检查：能跑 get_performance
      // 就是未识别的活服务 → unknown。
      const perf = await runGameCommand('get_performance', {}, 3000, signal, port)
      if (perf && !perf.error) return { unknown: true, port: port }
      return null
    }
    return {
      pid: resp.pid,
      port: resp.port,
      token: String(resp.token || ''),
      projectAbs: normalizeAbs(resp.project_abs),
      engine: resp.engine,
      protocol: resp.protocol,
    }
  }

  // ── 6. 无头与静态操作 ────────────────────────────────────────────────────
  async function resolveScriptFile(name, explicit) {
    if (explicit) return explicit
    try {
      return join(assetDir, name)
    } catch (e) {}
    return name
  }

  async function runHeadless(godotExe, projectPath, scriptPath, extraArgs, signal) {
    const argv = [godotExe, '--headless', '--path', projectPath, '--script', scriptPath].concat(extraArgs)
    let handle
    try {
      handle = subprocess.spawn({
        argv: argv,
        cwd: projectPath,
        // headless 批处理不需要交互服务器，关掉它以免刷端口占用错误
        env: { GODOT_BRIDGE_NO_SERVER: '1' },
        stdio: {
          stdin: 'ignore',
          stdout: { collect: { maxBytes: 8 * 1024 * 1024 } },
          stderr: { collect: { maxBytes: 8 * 1024 * 1024 } },
        },
        graceMs: 3000,
        signal: signal,
      })
    } catch (e) {
      return { out: '', err: '', exitCode: -1, spawnError: String((e && e.message) || e) }
    }
    let outcome
    try {
      outcome = await handle.done
    } catch (e) {
      return { out: '', err: '', exitCode: -1, spawnError: String((e && e.message) || e) }
    }
    let out = ''
    let err = ''
    try {
      if (handle.collected && handle.collected.stdout) out = handle.collected.stdout.readFrom(0).text || ''
      if (handle.collected && handle.collected.stderr) err = handle.collected.stderr.readFrom(0).text || ''
    } catch (e) {}
    return { out: out, err: err, exitCode: outcome.exitCode }
  }

  // 无 --script 的无头 Godot（例如导出）：godot --headless --path <p> <args>。
  async function runGodotHeadless(godotExe, projectPath, extraArgs, signal) {
    const argv = [godotExe, '--headless', '--path', projectPath].concat(extraArgs)
    let handle
    try {
      handle = subprocess.spawn({
        argv: argv,
        cwd: projectPath,
        // headless 批处理不需要交互服务器，关掉它以免刷端口占用错误
        env: { GODOT_BRIDGE_NO_SERVER: '1' },
        stdio: {
          stdin: 'ignore',
          stdout: { collect: { maxBytes: 8 * 1024 * 1024 } },
          stderr: { collect: { maxBytes: 8 * 1024 * 1024 } },
        },
        graceMs: 3000,
        signal: signal,
      })
    } catch (e) {
      return { out: '', err: '', exitCode: -1, spawnError: String((e && e.message) || e) }
    }
    let outcome
    try {
      outcome = await handle.done
    } catch (e) {
      return { out: '', err: '', exitCode: -1, spawnError: String((e && e.message) || e) }
    }
    let out = ''
    let err = ''
    try {
      if (handle.collected && handle.collected.stdout) out = handle.collected.stdout.readFrom(0).text || ''
      if (handle.collected && handle.collected.stderr) err = handle.collected.stderr.readFrom(0).text || ''
    } catch (e) {}
    return { out: out, err: err, exitCode: outcome.exitCode }
  }

  // 有界运行：没有退出机制的无头场景会永久循环，因此把进程与截止时间赛跑，
  // 超时就终止，保证工具总能返回而不是挂住模型。
  async function runHeadlessBounded(argv, cwd, timeoutMs, signal) {
    let handle
    try {
      handle = subprocess.spawn({
        argv: argv,
        cwd: cwd,
        env: { GODOT_BRIDGE_NO_SERVER: '1' },
        stdio: {
          stdin: 'ignore',
          stdout: { collect: { maxBytes: 8 * 1024 * 1024 } },
          stderr: { collect: { maxBytes: 8 * 1024 * 1024 } },
        },
        graceMs: 1000,
        signal: signal,
      })
    } catch (e) {
      return { spawnError: String((e && e.message) || e), out: '', err: '', exitCode: null, timedOut: false }
    }
    let timedOut = false
    const killer = setTimeout(function () {
      timedOut = true
      try { handle.terminate() } catch (e) {}
    }, timeoutMs)
    let outcome
    try {
      outcome = await handle.done
    } catch (e) {
      outcome = { exitCode: -1, error: String((e && e.message) || e) }
    }
    clearTimeout(killer)
    let out = ''
    let err = ''
    try {
      if (handle.collected && handle.collected.stdout) out = handle.collected.stdout.readFrom(0).text || ''
      if (handle.collected && handle.collected.stderr) err = handle.collected.stderr.readFrom(0).text || ''
    } catch (e) {}
    return { out: out, err: err, exitCode: outcome.exitCode, timedOut: timedOut, pid: handle.pid }
  }

  // ── 7. 项目文件读写 ──────────────────────────────────────────────────────
  async function ensureDir(dir) {
    if (!dir) return
    try {
      const node = await getNodePath()
      const h = subprocess.spawn({
        argv: [node, '-e', "require('fs').mkdirSync(process.argv[1], { recursive: true })", dir],
        cwd: dir,
        stdio: { stdin: 'ignore', stdout: { collect: { maxBytes: 1024 * 1024 } }, stderr: 'inherit' },
        graceMs: 3000,
      })
      await h.done
    } catch (e) {}
  }

  async function readProjectFile(projectPath, filename) {
    try {
      const fs = ctx.fs
      const target = await fs.resolve(filename, { cwd: projectPath })
      const info = await fs.stat(target)
      if (!info) return null
      return await fs.readText(target)
    } catch (e) {
      return null
    }
  }

  async function writeProjectFile(projectPath, filename, content) {
    const fs = ctx.fs
    const target = await fs.resolve(filename, { cwd: projectPath })
    // fs 服务默认套用**部署**策略，除非显式传入。被编辑的**项目**（而非
    // 会话工作区）才是正确的写入范围：godot_run_project 会合法地改
    // <project>/autoload/mcp_interaction_server.gd 与 project.godot，而这些
    // 常在会话工作区之外（通常是同一父目录下的兄弟目录）。把策略根扎在
    // 项目上，既让这些写入合法，又把它们限制在该项目树内。
    const policy = projectPath
      ? { mode: 'workspace-write', workspaceRoot: projectPath }
      : undefined
    await fs.writeText(target, content, undefined, undefined, policy)
    return true
  }

  // 确保 McpInteractionServer autoload 存在**且**是当前随包版本。
  // mcp_interaction_server.gd 属于插件基础设施，用户不应手改，因此磁盘副本
  // 与随包副本一旦不同就无条件覆盖（本插件依赖的端口/令牌/身份特性只存在于
  // 随包版本；陈旧副本正是"跑在 9092"悄悄变成"绑 9090"的原因，因为它早于
  // GODOT_BRIDGE_PORT/get_instance_info）。写入范围与其他项目文件写入一致。
  // 返回：fixed（原本缺失，已安装并注册）、upgraded（存在但陈旧，已覆盖）、
  //       ok（已是当前版本）。
  async function ensureInteractionAutoload(projectPath) {
    try {
      const content = await readProjectFile(projectPath, 'project.godot')
      if (content === null) return { status: 'error', reason: 'project.godot not found at ' + projectPath }
      const source = join(assetDir, 'mcp_interaction_server.gd')
      let text = null
      try {
        text = readFileSync(source, 'utf8')
      } catch (e) {}
      if (text === null) {
        return { status: 'error', reason: 'vendored mcp_interaction_server.gd unreadable at ' + source }
      }
      await ensureDir(projectPath + '/autoload')
      const existing = await readProjectFile(projectPath, 'autoload/mcp_interaction_server.gd')
      let outcome = 'ok'
      if (existing === null) {
        outcome = 'fixed'
      } else if (existing !== text) {
        outcome = 'upgraded'
      }
      if (existing === null || existing !== text) {
        await writeProjectFile(projectPath, 'autoload/mcp_interaction_server.gd', text)
      }
      // 无论文件状态如何，都要保证 autoload 已注册。
      const block = getSection(content, 'autoload')
      if (!(block && /(^|\n)\s*McpInteractionServer\s*=/.test(block))) {
        const next = setSectionKey(content, 'autoload', 'McpInteractionServer', '"*res://autoload/mcp_interaction_server.gd"')
        await writeProjectFile(projectPath, 'project.godot', next)
      }
      return {
        status: outcome,
        present: true,
        registered: true,
        path: 'res://autoload/mcp_interaction_server.gd',
        ...(outcome === 'upgraded' ? { note: 'mcp_interaction_server.gd was stale and has been overwritten with the current vendored version (plugin-managed file).' } : {}),
      }
    } catch (e) {
      return { status: 'error', reason: String((e && e.message) || e) }
    }
  }

  // ── 8. 引擎路径解析与工作区 ──────────────────────────────────────────────
  // Godot exe 解析优先级：显式工具参数 > 已配置 godotPath > PATH。
  // 已配置路径仅在存在时使用：godot_set_engine_path 在写入时就拒绝不存在的
  // 路径，这里是运行期兜底，防的是经 cordis.patch.yml 或外部编辑溜进来的值。
  // 显式路径缺失/失效时继续向 PATH 回落，只有全部来源都失败才返回 null，
  // 让调用方能给出指引。
  // Godot exe 解析优先级：显式工具参数 > 已配置 godotPath > PATH。
  // 已配置路径仅在存在时使用：godot_set_engine_path 在写入时就拒绝不存在的
  // 路径，这里是运行期兜底。显式路径缺失/失效时继续向 PATH 回落，只有全部
  // 来源都失败才返回 null，让调用方能给出指引。
  async function resolveGodotPath(explicit) {
    if (explicit && String(explicit).trim().length > 0) return String(explicit).trim()
    let configured = ''
    try {
      const raw = config ? readField(config.godotPath) : ''
      configured = typeof raw === 'string' ? raw.trim() : ''
    } catch (e) {}
    if (configured.length > 0 && existsSync(configured)) return configured
    try {
      return await subprocess.resolveExecutable('godot')
    } catch (e) {}
    return null
  }

  // 真实引擎版本（只取 major.minor）。create_project 用它写 config/features，
  // 而不是硬编码一个必然过期的 "4.7"：写错的版本号会让 Godot 把新工程当成
  // 旧版本工程处理（迁移提示 / 渲染器默认值全错）。取不到就返回 null，调用方
  // 此时整行省略 features，交给 Godot 自己补——宁缺毋滥。
  //
  // `--version` 只走引擎启动早期，不加载项目、不写 user://，因此不受文件沙箱
  // 影响；实测 ~150 ms，按 exe 路径缓存，一个会话只付一次。
  let engineVersionCache = { exe: null, value: null }
  async function getEngineVersion(godotExe, cwd, signal) {
    if (!godotExe) return null
    if (engineVersionCache.exe === godotExe && engineVersionCache.value !== null) {
      return engineVersionCache.value
    }
    let handle
    try {
      handle = subprocess.spawn({
        argv: [godotExe, '--version'],
        cwd: cwd || '.',
        stdio: {
          stdin: 'ignore',
          stdout: { collect: { maxBytes: 65536 } },
          stderr: { collect: { maxBytes: 65536 } },
        },
        graceMs: 3000,
        signal: signal,
      })
      await handle.done
    } catch (e) {
      return null
    }
    let text = ''
    try {
      if (handle.collected && handle.collected.stdout) text = handle.collected.stdout.readFrom(0).text || ''
      if (!/\d+\.\d+/.test(text) && handle.collected && handle.collected.stderr) {
        text = handle.collected.stderr.readFrom(0).text || ''
      }
    } catch (e) {
      return null
    }
    const m = String(text).match(/(\d+)\.(\d+)/)
    if (!m) return null
    const value = m[1] + '.' + m[2]
    engineVersionCache = { exe: godotExe, value: value }
    return value
  }

  async function getWorkspaceRoot(exec) {
    try {
      const policy = ctx.sandboxPolicy
      if (!policy) return null
      const resolved = exec && exec.agent
        ? policy.resolve({ session: exec.agent.session })
        : policy.resolve()
      if (resolved && typeof resolved.workspaceRoot === 'string' && resolved.workspaceRoot.length > 0) {
        sessionWorkspace = resolved.workspaceRoot
        return resolved.workspaceRoot
      }
    } catch (e) {}
    return null
  }

  /**
   * 解析工具的 project_path：相对路径（含 `.`）按 workspace 根解析成绝对路径。
   * 无 workspace 时原样返回，由调用方给出缺路径错误。
   */
  async function resolveProjectPath(input, exec) {
    const root = await getWorkspaceRoot(exec)
    return resolveProjectPathValue(input, root)
  }

  // ── 9. 常驻小节（降级路径）与停时清理 ──────────────────────────────────
  //
  // 约束的**首选**投递路径是按需 skill，但登记它的地方是 activation.mjs——
  // 那里同时决定工具可见性，两件事必须共享同一份状态。这里只负责在没有
  // `skills` 服务时兜底注册常驻小节，并把撤销句柄交出去：activation 注册
  // skill 成功后会调用 dropResidentSections()，避免同一份约束在两处重复。
  const systemPrompt = ctx.systemPrompt
  const sectionDisposers = []

  /** 注册 4 段常驻小节。幂等：已有在用的小节时不重复注册。 */
  function registerResidentSections() {
    if (!systemPrompt || sectionDisposers.length > 0) return
    try {
      for (const section of PROMPT_SECTIONS) {
        sectionDisposers.push(ctx.effect(function () {
          return systemPrompt.section(section)
        }))
      }
    } catch (e) {}
  }

  registerResidentSections()

  /** 撤离常驻小节（skill 接管后由 activation 调用；幂等）。 */
  function dropResidentSections() {
    for (const dispose of sectionDisposers.splice(0)) {
      try { dispose() } catch (e) {}
    }
  }

  /**
   * 恢复常驻小节。用于「skill 注册成功、但加载失败」这一条路径：门禁必须
   * 解除（宁可全量暴露也不能把插件锁死），而约束也不能凭空消失——撤掉的
   * 小节要原样回来，回到与「宿主没有 skills 服务」等价的状态。
   */
  function restoreResidentSections() {
    registerResidentSections()
  }

  // 插件停止时清理 Godot 子进程（对齐 MCP server 清理）。只终止受管进程；
  // 被接管的外部实例原样保留（它们属于用户/编辑器或其他会话）。
  ctx.effect(function () {
    return function () {
      if (godot && !godot.external && godot.handle) {
        try { godot.handle.terminate() } catch (e) {}
      }
      setGodot(null)
    }
  })

  /**
   * 只读不消费地看一眼当前已捕获的 stdout/stderr。
   *
   * 给 eval 这类命令在失败时抓具体错误用：引擎把 parse 消息打到 stderr，
   * autoload 拿不到 reload() 的返回值，只有插件这侧看得到。**不推进
   * outOffset/errOffset**，所以 godot_get_debug_output 之后仍会返回同样
   * 的增量，调用方两边的信息都不丢。
   */
  function peekDebugOutput() {
    if (!godot || godot.external || !godot.handle) return ''
    const collected = godot.handle.collected
    if (!collected) return ''
    let text = ''
    if (collected.stdout) {
      try {
        text += (collected.stdout.readFrom(godot.outOffset) || {}).text || ''
      } catch (e) {}
    }
    if (collected.stderr) {
      try {
        text += (collected.stderr.readFrom(godot.errOffset) || {}).text || ''
      } catch (e) {}
    }
    return text
  }

  /**
   * 记录当前调试输出末尾位置（不消费）。随后用 debugOutputSince(mark) 只读
   * 取这一段新输出——这样 eval 的运行时错误不会把之前命令留下的旧错误算进来，
   * 也不会推进 godot_get_debug_output 的增量游标。
   */
  function debugMarkOutput() {
    if (!godot || godot.external || !godot.handle) return null
    const collected = godot.handle.collected
    if (!collected) return null
    const mark = { out: godot.outOffset || 0, err: godot.errOffset || 0 }
    try {
      if (collected.stdout) {
        const r = collected.stdout.readFrom(mark.out) || {}
        if (Number.isFinite(r.nextOffset)) mark.out = r.nextOffset
      }
    } catch (e) {}
    try {
      if (collected.stderr) {
        const r = collected.stderr.readFrom(mark.err) || {}
        if (Number.isFinite(r.nextOffset)) mark.err = r.nextOffset
      }
    } catch (e) {}
    return mark
  }

  /** 读取 mark 之后的新增 stdout/stderr（只读，不推进游标）。 */
  function debugOutputSince(mark) {
    if (!mark || !godot || godot.external || !godot.handle) return ''
    const collected = godot.handle.collected
    if (!collected) return ''
    let text = ''
    try {
      if (collected.stdout) text += (collected.stdout.readFrom(mark.out) || {}).text || ''
    } catch (e) {}
    try {
      if (collected.stderr) text += (collected.stderr.readFrom(mark.err) || {}).text || ''
    } catch (e) {}
    return text
  }

  /**
   * 把截图/图片字节保存为 DSH 附件并返回可放进 image block 的引用。
   * 宿主没有 attachments 服务时返回 null（调用方保持纯 JSON 回执）。
   * 输入：{ path } 或 { base64 }，加 mediaType / name。
   */
  async function saveImageAttachment(input, signal) {
    if (!attachments || typeof attachments.saveImage !== 'function') return null
    try {
      const source = input || {}
      const mediaType = source.mediaType || 'image/png'
      const name = source.name || 'screenshot.png'
      let bytes = null
      if (typeof source.base64 === 'string' && source.base64.length > 0) {
        bytes = new Uint8Array(Buffer.from(source.base64, 'base64'))
      } else if (source.path) {
        const maxBytes = Number(attachments.imageLimits && attachments.imageLimits.maxImageBytes) || 64 * 1024 * 1024
        const fs = ctx.fs
        if (fs && typeof fs.resolve === 'function' && typeof fs.readBytes === 'function') {
          try {
            const target = await fs.resolve(String(source.path))
            bytes = await fs.readBytes(target, signal, maxBytes)
          } catch (e) {}
        }
        if (!bytes) {
          const buf = readFileSync(String(source.path))
          if (buf.length > maxBytes) {
            return { ok: false, error: 'image is ' + buf.length + ' bytes (limit ' + maxBytes + ')' }
          }
          bytes = new Uint8Array(buf.buffer, buf.byteOffset, buf.byteLength)
        }
      }
      if (!bytes || bytes.byteLength === 0) return { ok: false, error: 'no image bytes to attach' }
      const ref = await attachments.saveImage({ data: bytes, mediaType: mediaType, name: name })
      return {
        ok: true,
        image: {
          attachmentId: ref.attachmentId,
          mediaType: ref.mediaType,
          bytes: ref.bytes,
          width: ref.width,
          height: ref.height,
          ...(ref.name ? { name: ref.name } : {}),
          ...(ref.originalDimensions ? { originalDimensions: ref.originalDimensions } : {}),
        },
      }
    } catch (e) {
      return { ok: false, error: String((e && e.message) || e) }
    }
  }

  // ── 退出诊断 ─────────────────────────────────────────────────────────────
  function readStreamFull(handle, streamName) {
    try {
      const collected = handle && handle.collected
      if (collected && collected[streamName]) {
        return collected[streamName].readFrom(0).text || ''
      }
    } catch (e) {}
    return ''
  }

  function readProcessOutput(handle) {
    const out = readStreamFull(handle, 'stdout')
    const err = readStreamFull(handle, 'stderr')
    if (out && err) return out + '\n' + err
    return out + err
  }

  function terminateHandle(handle) {
    try {
      if (handle && typeof handle.terminate === 'function') handle.terminate()
    } catch (e) {}
  }

  function killHandle(handle) {
    try {
      if (handle && typeof handle.kill === 'function') handle.kill()
    } catch (e) {}
  }

  async function waitForHandleExit(handle, ms, signal) {
    if (handleExited(handle)) return true
    const wait = Promise.resolve()
      .then(function () { return handle.waitForExit(signal) })
      .then(function () { return true })
      .catch(function () { return handleExited(handle) })
    const timeoutMs = Number.isFinite(Number(ms)) && Number(ms) > 0 ? Number(ms) : 0
    const won = await Promise.race([wait, ctx.timeout(timeoutMs).then(function () { return false })])
    return won === true || handleExited(handle)
  }

  /**
   * 为某个受管实例状态组装退出报告（不修改状态）。供 stopManagedInstance
   * 与 godot_get_debug_output 在进程已意外退出时复用。
   */
  function exitReportFor(state, opts) {
    const o = opts || {}
    const handle = state && state.handle ? state.handle : null
    const startedAt = state && Number.isFinite(state.startedAt) ? state.startedAt : null
    const endedAt = Number.isFinite(o.endedAt) ? o.endedAt : Date.now()
    let exitCode = Number.isFinite(o.exitCode) ? o.exitCode : null
    if (exitCode === null && handle) exitCode = exitCodeOf(handle)
    const output = handle ? readProcessOutput(handle) : (typeof o.output === 'string' ? o.output : '')
    return buildExitReport({
      output: output,
      exitPhaseOutput: o.exitPhaseOutput || '',
      snapshot: o.snapshot || null,
      exitCode: exitCode,
      exitMethod: o.exitMethod || 'exited',
      exitDetail: o.exitDetail || '',
      startedAt: startedAt,
      endedAt: endedAt,
      pid: handle && Number.isFinite(handle.pid) ? handle.pid : (state ? state.externalPid : null),
      projectPath: state ? state.projectPath : null,
    })
  }

  /**
   * 停止插件启动的受管 Godot 实例（兼容 graceful/grace_ms 与 codex 的 mode/timeout_ms/force_on_timeout）：
   *   1. 先发 quit（request/graceful），让游戏通过 NOTIFICATION_WM_CLOSE_REQUEST 清理后自行退出；
   *   2. 在超时内没退出就 terminate（必要时 kill）并标记 forced；force_on_timeout:false 时保留进程并返回 pending；
   *   3. 收集退出报告、录像校验信息与按类别统计的诊断计数。
   */
  async function stopManagedInstance(exec, options) {
    const state = godot
    if (!state) return { stopped: false, reason: 'no Godot process was started by this plugin' }
    if (state.external) {
      return {
        stopped: false,
        external: true,
        pid: state.externalPid,
        reason: 'This instance was launched by you (in the editor) or by another session — the plugin did NOT start it and will NOT terminate it; killing it could take down your Godot editor. To stop the running project, press F8 in the Godot editor, or quit the game in-game. If you want a plugin-managed instance instead, use godot_run_project with a different port.',
      }
    }
    const handle = state.handle
    const pid = state.gamePid || (handle && Number.isFinite(handle.pid) ? handle.pid : state.externalPid)
    const projectPath = state.projectPath
    const opts = options || {}
    const mode = opts.mode ? String(opts.mode).toLowerCase() : (opts.graceful === false ? 'force' : 'request')
    const wantGraceful = mode !== 'force' && opts.graceful !== false
    const graceRaw = opts.timeout_ms !== undefined ? opts.timeout_ms : opts.grace_ms
    const graceMs = Number.isFinite(Number(graceRaw)) && Number(graceRaw) >= 0
      ? Math.min(Math.round(Number(graceRaw)), 60000)
      : 3000
    const forceOnTimeout = opts.force_on_timeout !== false
    const signal = exec && exec.signal
    const diagnosticsFromReport = (report) => {
      const counts = {
        errors: Number(report?.script_errors || 0) + Number(report?.engine_errors || 0),
        leaks: Number(report?.leaked_objects || 0) + Number(report?.leaked_resource_count || 0),
        warnings: Number(report?.warnings || 0),
      }
      return { counts, issues: [], healthy: report ? report.clean_shutdown === true : false }
    }
    const finishState = async (report) => {
      const movieInfo = state.movie && state.movie.path ? await inspectMovie(state.movie.path, state.movie) : null
      if (movieInfo) report.movie = movieInfo
      setLastExitReport(report)
      setGodot(null)
      if (state.helper) state.helper.cleanup()
      if (state.profileDir) cleanupProfileDir(state.profileDir)
      return movieInfo
    }
    if (!handle) {
      setGodot(null)
      return { stopped: true, pid: pid, project_path: projectPath }
    }
    if (handleExited(handle)) {
      const exitCode = exitCodeOf(handle)
      const crashed = typeof exitCode === 'number' && exitCode !== 0
      const report = exitReportFor(state, {
        exitMethod: crashed ? 'crashed' : 'exited',
        exitDetail: crashed
          ? 'The Godot process had already exited with code ' + exitCode + ' before godot_stop_project was called.'
          : 'The Godot process had already exited before godot_stop_project was called.',
        endedAt: Date.now(),
      })
      const movieInfo = await finishState(report)
      return { stopped: true, already_exited: true, pid: pid, project_path: projectPath, exit_code: exitCode ?? null, exit_report: report,
        ...(movieInfo ? { movie: movieInfo } : {}) }
    }
    let preOutLen = 0
    let preErrLen = 0
    try {
      preOutLen = readStreamFull(handle, 'stdout').length
      preErrLen = readStreamFull(handle, 'stderr').length
    } catch (e) {}
    let snapshot = null
    let quitAck = null
    let quitError = null
    if (wantGraceful) {
      try {
        const quitParams = mode === 'quit' ? { graceful: false, delay_frames: 0, fallback_frames: 0 } : { graceful: true, delay_frames: 1, fallback_frames: 0 }
        const resp = await runGameCommand('quit', quitParams, 3000, signal)
        if (resp && typeof resp === 'object' && !resp.error && resp.success !== false) {
          quitAck = resp
          snapshot = resp.snapshot && typeof resp.snapshot === 'object' ? resp.snapshot : null
        } else {
          quitError = resp && typeof resp === 'object' && resp.error ? String(resp.error) : 'quit command was not acknowledged'
        }
      } catch (e) {
        quitError = String((e && e.message) || e)
      }
    }
    let exited = false
    let forced = false
    if (wantGraceful) {
      exited = await waitForHandleExit(handle, Math.max(graceMs, 50), signal)
    }
    if (!exited) {
      if (!forceOnTimeout) {
        const currentReport = exitReportFor(state, { exitMethod: 'pending', exitDetail: 'Game still running after timeout; force_on_timeout:false keeps it alive.', endedAt: Date.now() })
        return {
          stopped: false,
          exit_method: mode === 'quit' ? 'timeout_quit' : 'pending',
          timed_out: true,
          acknowledged: !!quitAck,
          pid: pid,
          project_path: projectPath,
          exit_code: null,
          error: 'Game is still running after ' + graceMs + ' ms (force_on_timeout:false). Inspect a pending save or confirmation dialog before retrying.',
          diagnostics: diagnosticsFromReport(currentReport),
          exit_report: currentReport,
          ...(quitError ? { quit_command_error: quitError } : {}),
        }
      }
      terminateHandle(handle)
      forced = true
      exited = await waitForHandleExit(handle, 2000, signal)
      if (!exited) {
        killHandle(handle)
        exited = await waitForHandleExit(handle, 1000, signal)
      }
    }
    const endedAt = Date.now()
    const exitCode = exitCodeOf(handle)
    const fullOut = readStreamFull(handle, 'stdout')
    const fullErr = readStreamFull(handle, 'stderr')
    const exitOut = fullOut.length > preOutLen ? fullOut.slice(preOutLen) : ''
    const exitErr = fullErr.length > preErrLen ? fullErr.slice(preErrLen) : ''
    const exitPhaseOutput = (exitOut && exitErr) ? (exitOut + '\n' + exitErr) : (exitOut + exitErr)
    let exitMethod
    let exitDetail
    if (!wantGraceful) {
      exitMethod = 'forced'
      exitDetail = 'graceful:false — the plugin terminated the process without asking the game to close (no cleanup / NOTIFICATION_WM_CLOSE_REQUEST).'
    } else if (forced) {
      exitMethod = 'forced'
      exitDetail = 'The game did not exit within grace_ms=' + graceMs + ' after the graceful close request; the plugin terminated the process.'
    } else if (typeof exitCode === 'number' && exitCode !== 0) {
      exitMethod = 'crashed'
      exitDetail = 'The game exited after the close request with a non-zero exit code ' + exitCode + '.'
    } else if (mode === 'quit') {
      exitMethod = 'tree_quit'
      exitDetail = 'The game exited after a direct quit request (tree.quit); window close cleanup handlers may not have run.'
    } else {
      exitMethod = 'graceful'
      exitDetail = 'The game exited after a graceful close request (NOTIFICATION_WM_CLOSE_REQUEST), so its cleanup handlers ran.'
      if (!quitAck) exitDetail += ' The quit command was not acknowledged, so it may have exited on its own.'
    }
    const report = exitReportFor(state, {
      exitMethod: exitMethod,
      exitDetail: exitDetail,
      snapshot: snapshot,
      endedAt: endedAt,
      exitPhaseOutput: exitPhaseOutput,
      exitCode: exitCode,
    })
    if (wantGraceful && forced && quitError) report.quit_command_error = quitError
    const movieInfo = await finishState(report)
    const result = {
      stopped: true,
      pid: pid,
      project_path: projectPath,
      exit_code: exitCode ?? null,
      graceful_requested: wantGraceful,
      acknowledged: !!quitAck || exited,
      exit_method: exitMethod,
      exit_detail: exitDetail,
      timed_out: forced,
      exit_report: report,
      healthy: report.clean_shutdown === true,
      diagnostics: diagnosticsFromReport(report),
      ...(movieInfo ? { movie: movieInfo } : {}),
    }
    if (!exited) result.warning = 'The Godot process did not report exit after terminate/kill; it may still be shutting down.'
    return result
  }

  async function launchFromArgs(args, exec) {
    const raw = args && typeof args === 'object' ? args : {}
    const projectPath = raw.project_path !== undefined && raw.project_path !== null
      ? await resolveProjectPath(raw.project_path, exec)
      : await getWorkspaceRoot(exec)
    if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
    const projectFile = await readProjectFile(projectPath, 'project.godot')
    if (projectFile === null) return { error: 'project.godot not found at ' + projectPath }
    if (raw.restart === true && godot && !godot.external) {
      try {
        const stopped = await stopManagedInstance(exec, { graceful: true, grace_ms: 4000 })
        if (!stopped.stopped && !stopped.already_exited) return { error: stopped.error || 'Could not stop the previous instance for restart' }
      } catch (e) {}
    }
    const opts = { ...raw }
    delete opts.project_path
    delete opts.restart
    return await launchProject(projectPath, opts, exec)
  }

  function getCurrentInfo() {
    if (!godot) return null
    const pid = godot.gamePid ?? godot.externalPid ?? (godot.handle && Number.isFinite(godot.handle.pid) ? godot.handle.pid : null)
    return {
      pid,
      project: godot.projectPath || null,
      launchArgs: godot.launchArgs ? { ...godot.launchArgs } : null,
      headless: !!(godot.launchArgs && godot.launchArgs.headless),
      port: godot.port,
      external: godot.external === true,
    }
  }

  function diagnosticsCounts() {
    try {
      if (godot && godot.handle && !handleExited(godot.handle)) {
        const out = readStreamFull(godot.handle, 'stdout')
        const err = readStreamFull(godot.handle, 'stderr')
        const report = summarizeOutput(out, err, { limit: 0 })
        const counts = report.counts || {}
        return { errors: Number(counts.errors || 0), leaks: Number(counts.leaks || 0), warnings: Number(counts.warnings || 0) }
      }
    } catch (e) {}
    if (lastExitReport) {
      return {
        errors: Number(lastExitReport.script_errors || 0) + Number(lastExitReport.engine_errors || 0),
        leaks: Number(lastExitReport.leaked_objects || 0) + Number(lastExitReport.leaked_resource_count || 0),
        warnings: Number(lastExitReport.warnings || 0),
      }
    }
    return { errors: 0, leaks: 0, warnings: 0 }
  }

  return {
    // 进程与实例
    launchProject,
    launchFromArgs,
    getCurrentInfo,
    diagnosticsCounts,
    probeInstance,
    waitForGame,
    debuggerTrapResult,
    ensureGameService,
    stopManagedInstance,
    exitReportFor,
    isHandleExited: handleExited,
    exitCodeOfHandle: exitCodeOf,
    readProcessOutput,
    // 通信
    runGameCommand,
    peekDebugOutput,
    debugMarkOutput,
    debugOutputSince,
    saveImageAttachment,
    // 轮询用的短睡眠（await_signal 的注册-轮询封装需要它）
    sleep: function (ms) { return ctx.timeout(Math.max(0, Number(ms) || 0)) },
    // 无头 / 静态
    runHeadless,
    runGodotHeadless,
    runHeadlessBounded,
    resolveScriptFile,
    // 项目文件
    ensureDir,
    readProjectFile,
    writeProjectFile,
    ensureInteractionAutoload,
    // 环境
    resolveGodotPath,
    getEngineVersion,
    getWorkspaceRoot,
    resolveProjectPath,
    diagnoseCrash,
    // 激活：skill 接管后撤销常驻小节（由 activation.mjs 调用）
    dropResidentSections,
    restoreResidentSections,
  }
}
