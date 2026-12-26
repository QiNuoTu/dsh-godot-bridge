// 退出报告：错误/警告计数、泄漏对象与资源解析、退出阶段日志、提示。
// fixture 取自 Godot 4.8.stable 实测输出格式。
//
// 运行：node --test scripts/test/exit-report.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { buildExitReport, parseExitOutput } from '../../plugin/lib/exit-report.mjs'

const VERBOSE_LEAK_OUTPUT = [
  'Godot Engine v4.8.stable.steam.6b1d9928d',
  'READY leak test',
  'WARNING: test warning message',
  '   at: push_warning (core/variant/variant_utility.cpp:1034)',
  'SCRIPT ERROR: Invalid call. Nonexistent function \'foo\' in base \'Node\'.',
  '   at: _ready (res://main.gd:10)',
  'Leaked instance: Node:27262977523 - Node path: ',
  'Leaked instance: Resource:9223372064218416625 - Reference count: 1',
  'Leaked instance: AudioStreamPlayer:27413972468 - Node path: ',
  'Leaked instance: Node:27262977524 - Node path: ',
  'Resource still in use: res://leak.tres (Resource)',
  'Resource still in use: res://audio/field.ogg (AudioStreamOggVorbis)',
  'Orphan StringName: LeakedThing (static: 0, total: 1)',
  'WARNING: 4 ObjectDB instances were leaked at exit (run with `--verbose` for details).',
  '   at: cleanup (core/object/object.cpp:2609)',
  'ERROR: 2 resources still in use at exit.',
  '   at: clear (core/io/resource.cpp:817)',
].join('\n')

test('parseExitOutput：verbose 泄漏明细与摘要都解析，摘要不重复计入错误/警告', () => {
  const p = parseExitOutput(VERBOSE_LEAK_OUTPUT)
  assert.equal(p.script_errors, 1)
  assert.equal(p.engine_errors, 0, 'resources still in use 摘要不算普通引擎错误')
  assert.equal(p.warnings, 1, 'ObjectDB leaked 摘要不算普通警告')
  assert.equal(p.leaked_objects, 4)
  assert.equal(p.leaked_resource_count, 2)
  assert.deepEqual(p.leaked_resources, [
    { path: 'res://leak.tres', type: 'Resource' },
    { path: 'res://audio/field.ogg', type: 'AudioStreamOggVorbis' },
  ])
  assert.deepEqual(p.leaked_instance_types, ['AudioStreamPlayer', 'Node', 'Resource'])
  assert.match(p.script_error_samples[0], /Nonexistent function 'foo'/)
  assert.match(p.warning_samples[0], /test warning message/)
})

test('parseExitOutput：非 verbose 摘要（单数/复数、exit code 仍为 0）', () => {
  const text = [
    'WARNING: 1 ObjectDB instance was leaked at exit (run with `--verbose` for details).',
    '   at: cleanup (core/object/object.cpp:2609)',
    'ERROR: 1 resource still in use at exit.',
    'ERROR: Condition "!is_inside_tree()" is true.',
  ].join('\n')
  const p = parseExitOutput(text)
  assert.equal(p.leaked_objects, 1)
  assert.equal(p.leaked_resource_count, 1)
  assert.deepEqual(p.leaked_resources, [])
  assert.equal(p.warnings, 0)
  assert.equal(p.engine_errors, 1, '只有非泄漏摘要的 ERROR 才计入 engine_errors')
})

test('parseExitOutput：ANSI 颜色码不影响匹配；普通错误/警告/SCRIPT ERROR 都计数', () => {
  const text = [
    '\u001b[31mERROR:\u001b[0m Something bad happened.',
    '\u001b[33mWARNING:\u001b[0m Careful now.',
    'USER ERROR: user pushed an error',
    'SCRIPT ERROR: Parse Error: Unexpected token.',
    '   at: GDScript::reload (gdscript://x.gd:1)',
  ].join('\n')
  const p = parseExitOutput(text)
  assert.equal(p.engine_errors, 2)
  assert.equal(p.warnings, 1)
  assert.equal(p.script_errors, 1)
})

test('buildExitReport：优雅退出 + 泄漏 → 不干净并提示用 verbose 列出泄漏名字', () => {
  const report = buildExitReport({
    output: VERBOSE_LEAK_OUTPUT,
    exitPhaseOutput: 'GAME CLOSE_REQUEST received\nGAME CLEANUP_DONE\nMcpInteractionServer: Stopped\n',
    snapshot: { runtime_seconds: 12.36, frames: 930, avg_fps: 75.3, orphan_nodes: 0, object_count: 1549 },
    exitCode: 0,
    exitMethod: 'graceful',
    exitDetail: 'The game exited after a graceful close request.',
    startedAt: 1000,
    endedAt: 16000,
    pid: 123,
    projectPath: 'C:/proj',
  })
  assert.equal(report.exit_method, 'graceful')
  assert.equal(report.exit_code, 0)
  assert.equal(report.runtime_seconds, 12.36)
  assert.equal(report.avg_fps, 75.3)
  assert.equal(report.script_errors, 1)
  assert.equal(report.warnings, 1)
  assert.equal(report.orphan_nodes, 0)
  assert.equal(report.leaked_objects, 4)
  assert.equal(report.leaked_resource_count, 2)
  assert.deepEqual(report.leaked_resources.map((r) => r.path), ['res://leak.tres', 'res://audio/field.ogg'])
  assert.equal(report.clean_shutdown, false, '退出码 0 不代表泄漏消失')
  assert.match(report.hint, /verbose:true/)
  assert.match(report.hint, /leaked/)
  assert.equal(report.exit_phase.warnings, 0)
  assert.equal(report.exit_phase.leaked_objects, 0)
  assert.match(report.exit_log_tail, /GAME CLEANUP_DONE/)
  assert.match(report.exit_log_tail, /McpInteractionServer: Stopped/)
  assert.equal(report.pid, 123)
  assert.equal(report.project_path, 'C:/proj')
})

test('buildExitReport：干净退出无 hint，时长回退到墙钟时间', () => {
  const report = buildExitReport({
    output: 'Godot Engine v4.8\nGAME READY\nGAME CLEANUP_DONE\nMcpInteractionServer: Stopped\n',
    exitPhaseOutput: 'GAME CLEANUP_DONE\nMcpInteractionServer: Stopped\n',
    snapshot: null,
    exitCode: 0,
    exitMethod: 'graceful',
    startedAt: 10000,
    endedAt: 14500,
  })
  assert.equal(report.clean_shutdown, true)
  assert.equal(report.runtime_seconds, 4.5)
  assert.equal(report.frames, null)
  assert.equal(report.avg_fps, null)
  assert.equal(report.hint, undefined, '干净退出不该加提示')
  assert.equal(report.exit_phase.script_errors, 0)
})

test('buildExitReport：forced 退出提示检查 grace_ms，crashed 不算 clean', () => {
  const forced = buildExitReport({
    output: 'GAME READY\n',
    exitCode: 0,
    exitMethod: 'forced',
    exitDetail: 'The game did not exit within grace_ms=3000.',
  })
  assert.match(forced.hint, /grace_ms/)
  assert.equal(forced.leaked_objects, 0)
  assert.equal(forced.clean_shutdown, true, 'forced 本身不算泄漏（提示单独给出）')

  const crashed = buildExitReport({
    output: 'GAME READY\nERROR: Segfault.\n',
    exitCode: 139,
    exitMethod: 'crashed',
    exitDetail: 'exited with code 139',
  })
  assert.equal(crashed.clean_shutdown, false)
  assert.equal(crashed.engine_errors, 1)
  assert.equal(crashed.exit_code, 139)
})
