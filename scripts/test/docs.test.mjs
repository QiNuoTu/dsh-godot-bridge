// 文档同步与完整性检查：API 参考由生成器产出，三份核心文档必须在仓库内且从 README 可达。
//
// 运行：node --test scripts/test/docs.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { spawnSync } from 'node:child_process'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..')

test('docs/api-reference.md 与工具/命令源码保持同步', () => {
  const r = spawnSync(process.execPath, [join(root, 'scripts/gen-docs.mjs'), '--check'], { encoding: 'utf8' })
  assert.equal(r.status, 0, (r.stderr || r.stdout || '').trim())
})

test('Agent 兼容说明与文件文档存在且有实质内容，README 提供入口', () => {
  const docs = ['docs/agent-compatibility.md', 'docs/api-reference.md', 'docs/file-structure.md']
  for (const rel of docs) {
    const p = join(root, rel)
    assert.ok(existsSync(p), `缺少 ${rel}`)
    assert.ok(readFileSync(p, 'utf8').length > 3000, `${rel} 内容过短`)
  }
  const readme = readFileSync(join(root, 'README.md'), 'utf8')
  for (const rel of docs) {
    assert.ok(readme.includes(rel), `README.md 应链接 ${rel}`)
  }
  const pkg = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8'))
  assert.ok(pkg.files.includes('docs/'), 'package.json files 应包含 docs/ 以随 npm 包分发文档')
})
