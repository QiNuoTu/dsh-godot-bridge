import { test } from 'node:test'
import assert from 'node:assert/strict'
import { Output, validateOutput, diagnostic, failed, truncate } from '../../plugin/lib/output.mjs'
import { checkNumbers, parseExact, order, int64 } from '../../plugin/lib/numbers.mjs'
import { expandSteps } from '../../plugin/lib/templates.mjs'
import { matches, checkAssertion } from '../../plugin/lib/assertions.mjs'

test('输出整形：detail compact 去重提示，summary 删除 id', () => {
  const out = new Output()
  const note = 'key is a one-frame tap: note'
  const v1 = out.shape({ command: 'key_press', success: true, id: 7, note }, { command: 'key_press' })
  assert.equal(v1.note, note)
  assert.equal(v1.id, 7)
  const v2 = out.shape({ command: 'key_press', success: true, id: 8, note }, { command: 'key_press' })
  assert.equal(v2.note, undefined, '重复提示应被压缩')
  const v3 = out.shape({ command: 'key_press', success: true, id: 9, note }, { command: 'key_press', detail: 'summary' })
  assert.equal(v3.id, undefined)
  assert.equal(v3.note, undefined)
})

test('输出整形：批量 results 过滤与 keep_indices', () => {
  const out = new Output()
  const mk = () => ({ success: true, count: 3, results: [
    { command: 'get_property', success: true, value: 1 },
    { command: 'get_property', success: true, value: 1 },
    { command: 'get_property', success: false, error: 'boom' },
  ] })
  const args = { command: 'batch', commands: [
    { command: 'get_property', params: { node_path: '/a', property: 'x' } },
    { command: 'get_property', params: { node_path: '/a', property: 'x' } },
    { command: 'get_property', params: { node_path: '/a', property: 'x' } },
  ], results: 'changes' }
  const kept = out.shape(mk(), args)
  assert.equal(kept.total, 3)
  assert.equal(kept.results.length, 2, '相同读取会被跳过，失败行保留')
  assert.equal(kept.results[1].error, 'boom')
  const withIndex = out.shape(mk(), { ...args, keep_indices: [1] })
  assert.equal(withIndex.results.length, 3)
  assert.deepEqual(withIndex.results.map(r => r.index), [0, 1, 2])
})

test('输出分页：page 缓存数组、cursor 续读不重放命令', () => {
  const out = new Output()
  const value = out.shape({ success: true, result: { items: Array.from({ length: 12 }, (_, i) => i) } }, { command: 'eval', page: { path: 'result.items', offset: 2, limit: 5 } })
  assert.deepEqual(value.items, [2, 3, 4, 5, 6])
  assert.equal(value.page.total, 12)
  assert.equal(value.page.next_offset, 7)
  assert.ok(value.page.cursor)
  assert.throws(() => validateOutput({ page: { cursor: value.page.cursor }, command: 'eval' }), /cursor/)
  validateOutput({ page: { cursor: value.page.cursor } })
  const next = out.read({ cursor: value.page.cursor, offset: 7, limit: 5 })
  assert.deepEqual(next.items, [7, 8, 9, 10, 11])
  assert.equal(next.page.next_offset, undefined)
  assert.throws(() => out.read({ cursor: 'missing' }), /Unknown or expired/)
})

test('输出截断：预算内保留结构，超限给 alerts 与 preview', () => {
  const value = { success: false, error: 'x'.repeat(50), results: [{ command: 'eval', success: false, error: 'bad', output: 'y'.repeat(500) }] }
  const text = JSON.stringify(value)
  const small = truncate(value, text, 400, failed(value))
  assert.equal(small.truncated, true)
  assert.equal(small.success, false)
  assert.ok(Array.isArray(small.alerts) && small.alerts.length >= 1)
  assert.ok(JSON.stringify(small).length <= 400)
})

test('64 位整数：安全范围外的整数输出字符串、输入校验与精确比较', () => {
  assert.equal(int64('9007199254740993'), 9007199254740993n)
  assert.equal(int64('9223372036854775808'), null)
  assert.equal(int64(1.5), null)
  assert.equal(order('9007199254740993', '9007199254740992'), 1)
  assert.throws(() => checkNumbers({ n: 9007199254740993 }), /Unsafe numeric input/) // JS 中该字面量已不可安全表示
  assert.doesNotThrow(() => checkNumbers({ n: '9007199254740993', marker: { $int64: '-9223371969863350151' } }))
  assert.throws(() => checkNumbers({ $int64: 'abc' }), /signed 64-bit/)
  const parsed = parseExact('{"n": 9007199254740993, "m": 12}')
  assert.equal(parsed.n, '9007199254740993')
  assert.equal(parsed.m, 12)
  assert.equal(matches({ op: 'eq', value: '9007199254740993' }, '9007199254740993'), true)
  assert.equal(matches({ op: 'delta', from: 'x', value: 1 }, 10, 9), true)
  assert.equal(matches({ op: 'approx', value: 0.3, tolerance: 1e-7 }, 0.1 + 0.2), true)
})

test('计划模板：parameters/blocks/repeat 展开与递归拒绝', () => {
  const plan = {
    parameters: { key: 'Space', shots: 2 },
    blocks: { tap: [{ command: 'key_press', params: { key: '{{key}}' } }] },
    steps: [{ use: 'tap', repeat: '{{shots}}' }, { command: 'wait_for', params: { timeout_ms: '{{shots}}' } }],
  }
  const steps = expandSteps(plan)
  assert.equal(steps.length, 3)
  assert.equal(steps[0].params.key, 'Space')
  assert.equal(steps[1].params.key, 'Space')
  assert.equal(steps[2].params.timeout_ms, 2)
  assert.throws(() => expandSteps({ blocks: { a: [{ use: 'a' }] }, steps: [{ use: 'a' }] }), /Recursive test block/)
  assert.throws(() => expandSteps({ steps: [{ command: 'eval', params: { code: 'return {{a}}' } }], parameters: { a: 1 } }), /never interpolate/)
})

test('断言校验：相对断言需要 from/node_path，未知变量拒绝', () => {
  assert.doesNotThrow(() => checkAssertion({ node_path: '/root/Main', property: 'hits', from: 'before', op: 'delta', value: 1 }, new Set(['before'])))
  assert.throws(() => checkAssertion({ node_path: '/root/Main', from: 'before', op: 'delta', value: 1 }, new Set(['before'])), /property/)
  assert.throws(() => checkAssertion({ from: 'nope', value: 1 }, new Set()), /Unknown saved value/)
})
