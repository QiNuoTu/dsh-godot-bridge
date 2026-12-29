// DSH 0.4 迁移与插件显示元数据契约（0.3.5）。
// 运行：node scripts/test/dsh040-upgrade.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync, statSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..')
const pkg = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8'))

test('DSH 0.4~0.5 兼容范围与 peer 依赖声明不再接受 0.3', () => {
  assert.equal(pkg.engines.dsh, '>=0.4.0-rc.1 <0.6.0')
  assert.equal(pkg.peerDependencies['@deepseek-ai/dsh-tools'], '>=0.4.0-rc.1 <0.6.0')
  assert.equal(pkg.peerDependencies['@deepseek-ai/schemastery'], '^3.21.0')
})

test('入口不再注入已迁移的 timer 服务，工具注册仍依赖 tools', () => {
  const entry = readFileSync(join(root, 'plugin/dsh-godot-bridge.mjs'), 'utf8')
  const match = /export const inject\s*=\s*\[([^\]]*)\]/.exec(entry)
  assert.ok(match, 'entry must export inject')
  const inject = match[1].split(',').map((s) => s.trim().replace(/^['"]|['"]$/g, '')).filter(Boolean)
  assert.ok(inject.includes('tools'))
  assert.ok(!inject.includes('timer'), 'DSH 0.4 moved timer to std:timer; this plugin does not need it')
  assert.ok(!/ctx\.timer\b/.test(entry))
})

test('package.json 导出图标、locale 与 package.json 本身', () => {
  assert.equal(pkg.icon, './icon.svg')
  assert.equal(pkg.exports['./icon'], './icon.svg')
  assert.equal(pkg.exports['./locale/*.json'], './locale/*.json')
  assert.equal(pkg.exports['./package.json'], './package.json')
  assert.ok(pkg.files.includes('icon.svg'))
  assert.ok(pkg.files.includes('locale/*.json'))
  assert.ok(typeof pkg.description === 'string' && pkg.description.trim().length > 20)
})

test('图标是自包含的 36x36 透明矢量图，符合插件图标约束', () => {
  const file = join(root, 'icon.svg')
  assert.ok(existsSync(file))
  const raw = readFileSync(file, 'utf8')
  assert.ok(statSync(file).size <= 256 * 1024)
  assert.match(raw, /<svg\b[^>]*\bviewBox="0 0 36 36"/)
  assert.ok(!/<text\b|<script\b|<style\b|<image\b|<foreignObject\b/i.test(raw))
  assert.ok(!/background/i.test(raw), 'icon should be transparent, not draw its own tile')
})

test('中英文 locale 提供非空的 meta.title 与 meta.description', () => {
  for (const file of ['locale/en.json', 'locale/zh.json']) {
    const json = JSON.parse(readFileSync(join(root, file), 'utf8'))
    assert.ok(typeof json.meta?.title === 'string' && json.meta.title.trim().length > 0, file + ' title')
    assert.ok(typeof json.meta?.description === 'string' && json.meta.description.trim().length > 20, file + ' description')
  }
  const zh = JSON.parse(readFileSync(join(root, 'locale/zh.json'), 'utf8'))
  assert.match(zh.meta.description, /Godot/)
})
