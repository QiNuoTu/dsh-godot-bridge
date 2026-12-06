// 命令规格查询：只取当前这一步要的那一片。
//
// `godot_command` 的合法 action 与参数键来自服务端源码（plugin/command-spec.json，
// 由 npm run docs:params 生成）。整表 14 KB ≈ 4500 token —— 让模型为了填一个
// params 对象去读全表，等于把「按需加载」的收益又还回去了。所以：
//
//   - 无参     -> 命令名清单（导航，约 1.6 KB）
//   - command  -> 该命令的 action 列表 + 顶层键 + 枚举（几百字节）
//   - +action  -> 该分支的键（几十到几百字节）
//
// 这条测试同时锁住「切片确实比全表小一个数量级」，否则按需查询就名不副实。
//
// 运行：node --test scripts/test/command-spec.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { lookupCommand, listCommands, specAvailable } from '../../plugin/lib/command-spec.mjs'

const size = (value) => JSON.stringify(value).length

test('索引随包存在，可查询', () => {
  assert.equal(specAvailable(), true, 'plugin/command-spec.json 应随包发布')
})

test('无参：只给命令清单，不给参数键', () => {
  const listed = listCommands()
  assert.equal(listed.error, undefined)
  assert.ok(listed.total > 50, '应覆盖全部命令')
  assert.equal(listed.withActions.length + listed.plain.length, listed.total)
  assert.ok(!('keys' in listed), '导航层不应夹带参数键')
  // 导航也必须比全表小一个数量级才有意义。
  assert.ok(size(listed) < 2500, '命令清单不该超过 2.5 KB，实际 ' + size(listed))
})

test('按命令查询：给出动作清单与顶层键', () => {
  const one = lookupCommand('play_animation')
  assert.equal(one.command, 'play_animation')
  assert.ok(Array.isArray(one.actions) && one.actions.length > 0, 'play_animation 按 action 分派')
  assert.ok(Array.isArray(one.keys))
  assert.ok(size(one) < 600, '单条命令切片应远小于全表，实际 ' + size(one))
})

test('按命令 + 动作查询：只给该分支的键', () => {
  const branch = lookupCommand('play_animation', 'play')
  assert.equal(branch.command, 'play_animation')
  assert.equal(branch.action, 'play')
  assert.ok(Array.isArray(branch.keys))
  assert.ok(!('actions' in branch), '定位到动作后不再重复动作清单')
  assert.ok(branch.keys.includes('animation'), 'play 分支要读 animation 键')
})

test('不分派动作的命令：明确说不用传 action', () => {
  const plain = listCommands().plain[0]
  const one = lookupCommand(plain)
  assert.equal(one.actions, null)
  const withAction = lookupCommand(plain, 'play')
  assert.match(String(withAction.error), /does not take an action/)
})

test('拼错命令：给出候选项而不是空手而归', () => {
  const bad = lookupCommand('screensho')
  assert.match(String(bad.error), /unknown command/)
  assert.ok(Array.isArray(bad.suggestions))
  assert.ok(bad.suggestions.includes('screenshot'), '应建议最接近的命令')
})

test('拼错动作：列出该命令的合法动作', () => {
  const bad = lookupCommand('play_animation', 'stopp')
  assert.match(String(bad.error), /unknown action/)
  assert.ok(bad.actions.includes('stop'))
})

test('切片与全表是同一份事实', () => {
  // 抽查：每个命令的任一动作，其键必须是该命令顶层键的子集，
  // 否则「文档写什么、报错就说什么」的承诺就断了。
  const listed = listCommands()
  const names = [...listed.withActions, ...listed.plain].slice(0, 40)
  for (const name of names) {
    const entry = lookupCommand(name)
    for (const action of entry.actions || []) {
      const branch = lookupCommand(name, action)
      for (const key of branch.keys) {
        assert.ok(entry.keys.includes(key), `${name}.${action} 的键 ${key} 不在命令顶层键里`)
      }
    }
  }
})
