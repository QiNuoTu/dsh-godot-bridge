// 启动参数：verbose / user_args / resolution / fixed_fps / movie_path / 独立存档目录。
//
// 运行：node --test scripts/test/launch-options.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import {
  buildLaunchArgv,
  normalizeLaunchOptions,
  splitUserArgs,
  userDataEnv,
} from '../../plugin/debug-guard.mjs'
import { createEngineTools } from '../../plugin/tools/engine.mjs'

test('normalizeLaunchOptions：全量合法选项归一化', () => {
  const res = normalizeLaunchOptions({
    verbose: true,
    user_args: ['--siege-sandbox', '--practice'],
    resolution: '1280x720',
    position: '10,20',
    fixed_fps: 60,
    max_fps: 144,
    movie_path: 'C:/tmp/run.avi',
    user_data_dir: 'C:/tmp/userdata',
  })
  assert.equal(res.ok, true)
  assert.deepEqual(res.options, {
    verbose: true,
    user_args: ['--siege-sandbox', '--practice'],
    resolution: '1280x720',
    position: '10,20',
    fixed_fps: 60,
    max_fps: 144,
    movie_path: 'C:/tmp/run.avi',
    user_data_dir: 'C:/tmp/userdata',
  })
})

test('normalizeLaunchOptions：字符串 user_args / resolution 对象 / position 对象', () => {
  const res = normalizeLaunchOptions({
    user_args: '--practice "--map name" --fast',
    resolution: { width: 800, height: 600 },
    position: { x: -4, y: 12 },
  })
  assert.equal(res.ok, true)
  assert.deepEqual(res.options.user_args, ['--practice', '--map name', '--fast'])
  assert.equal(res.options.resolution, '800x600')
  assert.equal(res.options.position, '-4,12')
})

test('normalizeLaunchOptions：非法值在启动前拒绝并说明格式', () => {
  for (const bad of [
    { resolution: '1080p' },
    { resolution: '0x720' },
    { position: '10;20' },
    { fixed_fps: 0 },
    { max_fps: -1 },
    { verbose: 'yes' },
    { user_args: [{}] },
    { movie_path: 123 },
  ]) {
    const res = normalizeLaunchOptions(bad)
    assert.equal(res.ok, false, JSON.stringify(bad) + ' 应被拒绝')
    assert.ok(typeof res.error === 'string' && res.error.length > 0)
  }
})

test('splitUserArgs 保留引号内空格', () => {
  assert.deepEqual(splitUserArgs('--a "b c" \'d e\' f'), ['--a', 'b c', 'd e', 'f'])
})

test('buildLaunchArgv：追加引擎选项，user_args 放在 -- 之后', () => {
  const argv = buildLaunchArgv('C:/godot.exe', 'C:/proj', {
    verbose: true,
    resolution: '640x360',
    position: '1,2',
    fixed_fps: 30,
    max_fps: 120,
    movie_path: 'C:/tmp/out.avi',
    user_args: ['--siege-sandbox', '--practice'],
    scene: 'res://main.tscn',
  })
  assert.equal(argv[0], 'C:/godot.exe')
  assert.equal(argv.includes('-d'), false)
  const pathIdx = argv.indexOf('--path')
  assert.equal(argv[pathIdx + 1], 'C:/proj')
  assert.ok(argv.includes('--verbose'))
  assert.equal(argv[argv.indexOf('--resolution') + 1], '640x360')
  assert.equal(argv[argv.indexOf('--position') + 1], '1,2')
  assert.equal(argv[argv.indexOf('--fixed-fps') + 1], '30')
  assert.equal(argv[argv.indexOf('--max-fps') + 1], '120')
  assert.equal(argv[argv.indexOf('--write-movie') + 1], 'C:/tmp/out.avi')
  assert.ok(argv.includes('res://main.tscn'))
  const sep = argv.indexOf('--')
  assert.ok(sep > 0, 'user_args 前必须有 -- 分隔符')
  assert.deepEqual(argv.slice(sep + 1), ['--siege-sandbox', '--practice'])
  assert.ok(argv.indexOf('res://main.tscn') < sep, '场景参数必须在 -- 之前，否则会被当成 user_args')
})

test('buildLaunchArgv：未给新选项时保持旧形状', () => {
  const argv = buildLaunchArgv('C:/godot.exe', 'C:/proj', { debug: true })
  assert.deepEqual(argv, ['C:/godot.exe', '-d', '--path', 'C:/proj'])
})

test('userDataEnv：按平台覆盖 user:// 数据根（Windows→APPDATA）', () => {
  assert.deepEqual(userDataEnv('C:\\tmp\\userdata', 'win32'), { APPDATA: 'C:/tmp/userdata' })
  assert.deepEqual(userDataEnv('/tmp/ud', 'linux'), { XDG_DATA_HOME: '/tmp/ud' })
  assert.deepEqual(userDataEnv('/tmp/ud', 'darwin'), { HOME: '/tmp/ud' })
  assert.deepEqual(userDataEnv('', 'win32'), {})
  assert.deepEqual(userDataEnv(undefined, 'win32'), {})
})

test('godot_run_project 工具声明并透传新启动参数', async () => {
  const launched = []
  const rt = {
    async resolveProjectPath(input) { return input || 'C:/proj' },
    async ensureInteractionAutoload() { return { status: 'ok' } },
    async launchProject(projectPath, opts) {
      launched.push({ projectPath, opts })
      return { game_ready: true, project_path: projectPath, pid: 1 }
    },
  }
  const tools = createEngineTools((o) => o, rt)
  const tool = tools.find((t) => t.name === 'godot_run_project')
  for (const key of ['verbose', 'user_args', 'resolution', 'fixed_fps', 'max_fps', 'movie_path', 'user_data_dir']) {
    assert.ok(tool.properties[key], 'run_project 缺声明: ' + key)
  }
  await tool.execute({
    project_path: 'C:/proj',
    verbose: true,
    user_args: ['--practice'],
    resolution: '800x600',
    fixed_fps: 60,
    movie_path: 'C:/tmp/run.avi',
    user_data_dir: 'C:/tmp/ud',
  }, { signal: undefined })
  assert.equal(launched.length, 1)
  assert.equal(launched[0].opts.verbose, true)
  assert.deepEqual(launched[0].opts.user_args, ['--practice'])
  assert.equal(launched[0].opts.resolution, '800x600')
  assert.equal(launched[0].opts.fixed_fps, 60)
  assert.equal(launched[0].opts.movie_path, 'C:/tmp/run.avi')
  assert.equal(launched[0].opts.user_data_dir, 'C:/tmp/ud')
})

test('normalizeLaunchOptions：静音/渲染器/驱动/窗口模式/vsync 校验与归一化', () => {
  const ok = normalizeLaunchOptions({
    mute: true,
    rendering_method: 'GL_COMPATIBILITY',
    rendering_driver: 'D3D12',
    window_mode: 'Windowed',
    disable_vsync: true,
    audio_driver: 'wasapi',
  })
  assert.equal(ok.ok, true)
  assert.equal(ok.options.mute, true)
  assert.equal(ok.options.rendering_method, 'gl_compatibility')
  assert.equal(ok.options.rendering_driver, 'd3d12')
  assert.equal(ok.options.window_mode, 'windowed')
  assert.equal(ok.options.disable_vsync, true)
  assert.equal(ok.options.audio_driver, 'WASAPI')
  for (const bad of [
    { mute: 'yes' },
    { rendering_method: 'vulkan' },
    { rendering_driver: 'software' },
    { window_mode: 'tiny' },
    { audio_driver: 'DirectSound' },
    { disable_vsync: 1 },
  ]) {
    const res = normalizeLaunchOptions(bad)
    assert.equal(res.ok, false, JSON.stringify(bad) + ' 应被拒绝')
    assert.ok(typeof res.error === 'string' && res.error.length > 0)
  }
})

test('buildLaunchArgv：追加渲染/音频/窗口/vsync 标志，mute 强制 Dummy 音频', () => {
  const argv = buildLaunchArgv('C:/godot.exe', 'C:/proj', {
    mute: true,
    rendering_method: 'mobile',
    rendering_driver: 'vulkan',
    window_mode: 'maximized',
    disable_vsync: true,
    audio_driver: 'WASAPI',
  })
  assert.equal(argv[argv.indexOf('--rendering-method') + 1], 'mobile')
  assert.equal(argv[argv.indexOf('--rendering-driver') + 1], 'vulkan')
  assert.ok(argv.includes('--maximized'))
  assert.ok(argv.includes('--disable-vsync'))
  assert.equal(argv[argv.indexOf('--audio-driver') + 1], 'Dummy', 'mute 优先于显式 audio_driver')
  const argv2 = buildLaunchArgv('C:/godot.exe', 'C:/proj', { window_mode: 'windowed', audio_driver: 'PulseAudio' })
  assert.ok(argv2.includes('--windowed'))
  assert.equal(argv2[argv2.indexOf('--audio-driver') + 1], 'PulseAudio')
  assert.equal(argv2.includes('--disable-vsync'), false)
})

test('godot_run_project 工具声明并透传新启动参数', async () => {
  const launched = []
  const rt = {
    async resolveProjectPath(input) { return input || 'C:/proj' },
    async ensureInteractionAutoload() { return { status: 'ok' } },
    async launchProject(projectPath, opts) {
      launched.push({ projectPath, opts })
      return { game_ready: true }
    },
  }
  const tools = createEngineTools((o) => o, rt)
  const tool = tools.find((t) => t.name === 'godot_run_project')
  for (const key of ['mute', 'audio_driver', 'rendering_method', 'rendering_driver', 'window_mode', 'disable_vsync']) {
    assert.ok(tool.properties[key], 'run_project 缺声明: ' + key)
  }
  await tool.execute({
    project_path: 'C:/proj',
    mute: true,
    rendering_method: 'gl_compatibility',
    rendering_driver: 'opengl3',
    window_mode: 'windowed',
    disable_vsync: true,
  }, { signal: undefined })
  assert.equal(launched[0].opts.mute, true)
  assert.equal(launched[0].opts.rendering_method, 'gl_compatibility')
  assert.equal(launched[0].opts.rendering_driver, 'opengl3')
  assert.equal(launched[0].opts.window_mode, 'windowed')
  assert.equal(launched[0].opts.disable_vsync, true)
})

test('godot_stop_project 透传 graceful / grace_ms 并返回 exit_report', async () => {
  const calls = []
  const report = { exit_method: 'graceful', exit_code: 0, clean_shutdown: true }
  const rt = {
    async stopManagedInstance(exec, opts) {
      calls.push({ exec, opts })
      return { stopped: true, pid: 7, exit_report: report }
    },
  }
  const tools = createEngineTools((o) => o, rt)
  const tool = tools.find((t) => t.name === 'godot_stop_project')
  assert.ok(tool.properties.graceful)
  assert.ok(tool.properties.grace_ms)
  const res = await tool.execute({ graceful: true, grace_ms: 5000 }, { signal: 'sig' })
  assert.equal(calls.length, 1)
  assert.deepEqual(calls[0].opts, { graceful: true, grace_ms: 5000 })
  assert.equal(calls[0].exec.signal, 'sig')
  assert.deepEqual(res.exit_report, report)
  assert.match(String(tool.description), /exit_report/)
  assert.match(String(tool.description), /NOTIFICATION_WM_CLOSE_REQUEST/)
})
