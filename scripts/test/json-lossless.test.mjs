// lossless-JSON 规范化层回归。
//
// 起因：宿主的 run_code / 工具层在把程序完成值交给框架时会逐属性遍历，任何
// `undefined`、NaN、-0、Map/Set/Date、类实例或循环引用都会被拒绝：
//   code run failed (invalid-output): program completion must be lossless JSON
// 而 JSON.stringify 会静默丢弃 undefined、把 NaN 写成 null——所以"看起来正常"
// 的对象照样可能过不了。这里锁两件事：
//   1. toLosslessJSON 真的把值变成合法 JSON（只留 string / 有限 number /
//      boolean / null / array / plain object）；
//   2. normalizeResult 把"我改了什么"回报给模型，而不是无声吞掉。
//
// 运行：node --test scripts/test/json-lossless.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { normalizeResult, toLosslessJSON } from '../../plugin/lib/json.mjs'

/** 严格判定：这个值可以被 lossless 遍历（无 undefined / 非有限数 / -0 / 非 plain 对象）。 */
function assertLossless(value, path = '$') {
  if (value === null) return
  const type = typeof value
  if (type === 'string' || type === 'boolean') return
  if (type === 'number') {
    assert.equal(Number.isFinite(value), true, path + ' must be finite')
    assert.equal(Object.is(value, -0), false, path + ' must not be -0')
    return
  }
  assert.equal(type === 'object', true, path + ' has unsupported type ' + type)
  if (Array.isArray(value)) {
    value.forEach((v, i) => assertLossless(v, path + '[' + i + ']'))
    return
  }
  assert.equal(Object.getPrototypeOf(value), Object.prototype, path + ' must be a plain object')
  for (const key of Object.keys(value)) assertLossless(value[key], path + '.' + key)
}

test('undefined / NaN / Infinity / -0 被转换成合法值，并逐条记录', () => {
  const input = { a: undefined, b: NaN, c: Infinity, d: -0, e: 0 }
  const { value, changes } = toLosslessJSON(input)
  assertLossless(value)
  assert.deepEqual(value, { b: null, c: null, d: 0, e: 0 })
  assert.equal('a' in value, false, 'undefined 的键要按 JSON.stringify 的语义丢弃')
  assert.equal(changes.length, 4)
  assert.ok(changes.some((c) => c.indexOf('a = undefined') === 0))
  assert.ok(changes.some((c) => c.indexOf('b = NaN') === 0))
  assert.ok(changes.some((c) => c.indexOf('d = -0') === 0))
})

test('数组里的 undefined 变成 null（数组不能丢元素）', () => {
  const { value } = toLosslessJSON({ list: [1, undefined, 3] })
  assert.deepEqual(value.list, [1, null, 3])
  assertLossless(value)
})

test('Map / Set / Date / Error / BigInt / 函数 / 循环引用都能过', () => {
  const cyclic = { name: 'x' }
  cyclic.self = cyclic
  const input = {
    map: new Map([['a', 1]]),
    set: new Set([1, 2]),
    when: new Date('2026-12-12T02:00:00.000Z'),
    err: new Error('boom'),
    big: 10n,
    fn: function () {},
    cyclic,
  }
  const { value } = toLosslessJSON(input)
  assertLossless(value)
  assert.deepEqual(value.map, { a: 1 })
  assert.deepEqual(value.set, [1, 2])
  assert.equal(value.when, '2026-12-12T02:00:00.000Z')
  assert.deepEqual(value.err, { name: 'Error', message: 'boom' })
  assert.equal(value.big, '10')
  assert.equal('fn' in value, false)
  assert.equal(value.cyclic.self, '[circular]')
})

test('类实例降级为纯对象并留下 __class 说明', () => {
  class Vector {
    constructor(x, y) { this.x = x; this.y = y }
  }
  const { value, changes } = toLosslessJSON({ v: new Vector(1, 2) })
  assertLossless(value)
  assert.deepEqual(value.v, { x: 1, y: 2, __class: 'Vector' })
  assert.ok(changes.some((c) => c.indexOf('instance → plain object') > 0))
})

test('camelCase 漏出来的字段名被归一到 snake_case，并记一条 renamed', () => {
  const { value, changes } = toLosslessJSON({ exitCode: 3, debuggerTrace: { frames: [] } })
  assert.deepEqual(value, { exit_code: 3, debugger_trace: { frames: [] } })
  assert.ok(changes.indexOf('exitCode → exit_code') >= 0)
  assert.ok(changes.indexOf('debuggerTrace → debugger_trace') >= 0)
})

test('已经同时有两个键时不动 snake_case（避免互相覆盖）', () => {
  const { value } = toLosslessJSON({ exitCode: 1, exit_code: 0 })
  assert.equal(value.exit_code, 0)
  assert.equal(value.exitCode, 1)
  assertLossless(value)
})

test('干净的结果不附加 json_formatted（不制造每轮噪音）', () => {
  const clean = { success: true, exit_code: 0, path: 'a.gd' }
  const out = normalizeResult(clean)
  assert.deepEqual(out, clean)
  assert.equal('json_formatted' in out, false)
})

test('被修正过就回报：changed / changes / note 一个不少', () => {
  const out = normalizeResult({ success: true, exitCode: 1, value: undefined, ratio: NaN })
  assertLossless(out)
  assert.equal(out.exit_code, 1)
  assert.ok(out.json_formatted)
  assert.equal(out.json_formatted.changed, 3, 'exitCode 改名 + undefined 丢弃 + NaN → null')
  assert.equal(Array.isArray(out.json_formatted.changes), true)
  assert.match(out.json_formatted.note, /not an error/)
  assert.match(out.json_formatted.note, /exit_code/)
})

test('顶层不是对象时不做附加，但仍要保证能序列化', () => {
  assert.equal(JSON.stringify(normalizeResult(undefined)), 'null')
  assert.equal(JSON.stringify(normalizeResult([1, NaN])), '[1,null]')
  assert.equal(JSON.stringify(normalizeResult('text')), '"text"')
})

test('结果整体可以 JSON.stringify → JSON.parse 往返无损', () => {
  const out = normalizeResult({ a: undefined, b: NaN, nested: { c: -0, d: new Date(0) } })
  const roundTrip = JSON.parse(JSON.stringify(out))
  assert.deepEqual(roundTrip, out)
})
