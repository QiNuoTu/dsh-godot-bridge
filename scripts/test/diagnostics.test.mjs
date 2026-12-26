// 运行日志诊断摘要（godot_get_debug_output format:"summary" 的解析核心）。
//
// 运行：node --test scripts/test/diagnostics.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { Diagnostics, summarizeOutput } from '../../plugin/lib/diagnostics.mjs'

const SAMPLE_ERR = [
  'SCRIPT ERROR: Invalid access to property or key \'ticks\' on a base object of type \'null instance\'.',
  '   at: _run (res://main.gd:12)',
  '   GDScript backtrace (most recent call first):',
  '       [0] _run (res://main.gd:12)',
  'SCRIPT ERROR: Invalid access to property or key \'ticks\' on a base object of type \'null instance\'.',
  '   at: _run (res://main.gd:12)',
  'ERROR: Node not found: "Missing" (relative to "/root/Main").',
  '   at: get_node (scene/main/node.cpp:1993)',
  'WARNING: Something odd happened',
  '',
].join('\n')

test('summarizeOutput：合并重复错误、提取文件行号与栈、计数分类', () => {
  const summary = summarizeOutput(SAMPLE_ERR, '', { limit: 10 })
  assert.equal(summary.healthy, false)
  assert.equal(summary.counts.errors, 3)
  assert.equal(summary.counts.script_errors, 2)
  assert.equal(summary.counts.runtime_errors, 1)
  assert.equal(summary.counts.warnings, 1)
  assert.equal(summary.issues.length, 3)
  const script = summary.issues.find((issue) => issue.kind === 'script')
  assert.ok(script, '应有 script 分组')
  assert.equal(script.count, 2, '重复的 SCRIPT ERROR 合并计数')
  assert.equal(script.file, 'res://main.gd')
  assert.equal(script.line, 12)
  // 栈行按默认 stack_depth=3 保留
  assert.ok(Array.isArray(script.stack) && script.stack.length >= 1)
  assert.match(script.stack[0], /main\.gd:12/)
  const runtime = summary.issues.find((issue) => issue.kind === 'runtime')
  assert.ok(runtime && runtime.message.includes('Node not found'))
})

test('summarizeOutput：severity 过滤、stack_depth 与分页字段', () => {
  const onlyScript = summarizeOutput(SAMPLE_ERR, '', { severity: 'script' })
  assert.equal(onlyScript.issues.length, 1)
  assert.equal(onlyScript.issues[0].kind, 'script')
  assert.equal(onlyScript.counts.errors, 3, '计数仍反映整个所选范围')
  const noStack = summarizeOutput(SAMPLE_ERR, '', { severity: 'script', stack_depth: 0 })
  assert.equal(noStack.issues[0].stack, undefined)
  const page = summarizeOutput(SAMPLE_ERR, '', { limit: 1, offset: 0 })
  assert.equal(page.issues.length, 1)
  assert.equal(page.total_groups, 3)
  assert.equal(page.next_offset, 1)
  assert.equal(page.omitted_groups, 2)
})

test('summarizeOutput：泄漏行归入 leaks，healthy 反映是否干净', () => {
  const leakText = [
    'WARNING: 1 ObjectDB instance was leaked at exit',
    'ERROR: 2 resources still in use at exit.',
    'Resource still in use: res://leak_res.tres (Resource)',
    'Leaked instance: Node:1234 - Node path: /root/Main/LeakedNode',
    '',
  ].join('\n')
  const summary = summarizeOutput('', leakText, {})
  assert.ok(summary.counts.leaks >= 1)
  assert.equal(summary.healthy, false)
  const clean = summarizeOutput('hello\nworld\n', 'still running fine\n', {})
  assert.equal(clean.healthy, true)
  assert.equal(clean.counts.errors, 0)
  assert.equal(clean.counts.info, 3)
})

test('Diagnostics：增量读取只消费一次，scope all 可重复回看', () => {
  const collector = new Diagnostics()
  collector.append('err', 'SCRIPT ERROR: boom\n')
  const first = collector.report({ scope: 'incremental', consume: true, limit: 5 })
  assert.equal(first.counts.script_errors, 1)
  assert.equal(first.issues.length, 1)
  const second = collector.report({ scope: 'incremental', consume: true, limit: 5 })
  assert.equal(second.issues.length, 0)
  const all = collector.report({ scope: 'all', limit: 5 })
  assert.equal(all.issues.length, 1)
  collector.append('err', 'SCRIPT ERROR: boom\n')
  const again = collector.report({ scope: 'incremental', consume: true, limit: 5 })
  assert.equal(again.issues.length, 1)
  const allAgain = collector.report({ scope: 'all', limit: 5 })
  assert.equal(allAgain.issues[0].count, 2, 'all 桶跨读取累计相同错误次数')
})
