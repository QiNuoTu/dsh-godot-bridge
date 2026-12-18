// create_project 的文件级回归：写出的 project.godot 必须是 Godot 能解析的。
//
// 起因是一个真实事故：模型传了 features: []（或 ["4.7"]），旧实现直接字符串
// 拼接，写出 `config/features=`（空值）或裸 `4.7`。Godot 解析到空值会**放弃
// 整个 project.godot**（"File might be corrupted"），于是 application/autoload
// 全部消失——紧接着 godot_validate_script 会把每条 autoload 引用都报成
// `Identifier "Game" not declared`，把人骗到错误的文件上去改。
//
// 所以这里锁三件事：
//   1. normalizeFeatures 永不产出空值 / 裸值；
//   2. 生成的 project.godot 通过 findProjectFileDefects 的静态检查；
//   3. create_project 在内容不合法时**拒绝落盘**，而不是写坏文件。
//
// 运行：node --test scripts/test/project-create.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import {
  findProjectFileDefects,
  normalizeFeatures,
  packedStringArray,
} from '../../plugin/lib/godot-format.mjs'
import { createProjectTools } from '../../plugin/tools/project.mjs'

function makeTool(overrides = {}) {
  const writes = []
  const ensured = []
  const rt = {
    async getWorkspaceRoot() { return overrides.workspaceRoot === undefined ? '/proj' : overrides.workspaceRoot },
    async readProjectFile() { return null },
    async writeProjectFile(projectPath, name, content) {
      writes.push({ projectPath, name, content })
      return true
    },
    async ensureDir(dir) { ensured.push(dir) },
    async resolveGodotPath() { return overrides.godotPath === undefined ? 'godot' : overrides.godotPath },
    async getEngineVersion() { return overrides.engineVersion === undefined ? '4.8' : overrides.engineVersion },
    async runGodotHeadless() { return { out: '', err: '', exitCode: 0 } },
    diagnoseCrash() { return null },
  }
  const defineTool = (opt) => opt
  const [tool] = createProjectTools(defineTool, rt)
  return { tool, writes, ensured }
}

test('features 缺省 → 用真实引擎版本，而不是硬编码 4.7', () => {
  const res = normalizeFeatures(undefined, { version: '4.8' })
  assert.equal(res.value, 'PackedStringArray("4.8")')
  assert.match(res.notes.join(' '), /4\.8/)
})

test('features 传数组 → 包成 PackedStringArray；空数组回退默认，绝不产出空值', () => {
  assert.equal(normalizeFeatures(['4.8', 'C#'], { version: '4.8' }).value, 'PackedStringArray("4.8", "C#")')

  const empty = normalizeFeatures([], { version: '4.8' })
  assert.equal(empty.value, 'PackedStringArray("4.8")')
  assert.notEqual(empty.value, 'PackedStringArray()')
  assert.match(empty.notes.join(' '), /empty features array/)

  const blank = normalizeFeatures(['', '  '], { version: '4.8' })
  assert.equal(blank.value, 'PackedStringArray("4.8")')
})

test('features 传字符串：裸值会被加引号，PackedStringArray() 空壳会被修好', () => {
  assert.equal(normalizeFeatures('4.8', { version: '4.8' }).value, 'PackedStringArray("4.8")')
  assert.equal(normalizeFeatures('4.8, C#', { version: '4.8' }).value, 'PackedStringArray("4.8", "C#")')
  assert.equal(normalizeFeatures('PackedStringArray()', { version: '4.8' }).value, 'PackedStringArray("4.8")')
  assert.equal(normalizeFeatures('PackedStringArray("4.8")', { version: '4.8' }).value, 'PackedStringArray("4.8")')
  assert.equal(normalizeFeatures('  ', { version: '4.8' }).value, 'PackedStringArray("4.8")')
})

test('引擎版本探测失败时整行省略 features，而不是猜一个版本', () => {
  const res = normalizeFeatures(undefined, { version: null })
  assert.equal(res.value, null)
  assert.match(res.notes.join(' '), /version unknown/)
})

test('.NET 工程的默认 features 带上 C#', () => {
  assert.equal(normalizeFeatures(undefined, { version: '4.8', dotnet: true }).value, 'PackedStringArray("4.8", "C#")')
})

test('findProjectFileDefects 抓到空值行，放过合法文件与多行值', () => {
  const broken = 'config_version=5\n\n[application]\n\nconfig/features=\n'
  const defects = findProjectFileDefects(broken)
  assert.equal(defects.length, 1)
  assert.equal(defects[0].line, 5)
  assert.match(defects[0].reason, /no value/)

  const good = 'config_version=5\n\n[application]\n\nconfig/name="demo"\nconfig/features=' + packedStringArray(['4.8']) + '\n\n[input]\n\njump={\n"deadzone": 0.5,\n"events": []\n}\n'
  assert.deepEqual(findProjectFileDefects(good), [])

  assert.equal(findProjectFileDefects('config_version=5\n\n[broken\n').length, 1)
  assert.equal(findProjectFileDefects('config_version=5\n\nconfig/name="unterminated\n').length, 1)
})

test('create_project 用数组 features 时不写出空值', async () => {
  const { tool, writes } = makeTool()
  const res = await tool.execute({
    operation: 'create_project',
    project_path: '/proj/demo',
    params: { project_name: 'Demo', features: [] },
  }, { signal: undefined })

  assert.equal(res.success, true)
  assert.equal(res.features, 'PackedStringArray("4.8")')
  assert.equal(res.engine_version, '4.8')
  assert.equal(writes.length, 1)
  const content = writes[0].content
  assert.match(content, /config\/features=PackedStringArray\("4\.8"\)/)
  assert.match(content, /config\/name="Demo"/)
  assert.deepEqual(findProjectFileDefects(content), [])
})

test('create_project 在引擎版本未知且未指定 features 时不写 config/features 行', async () => {
  const { tool, writes } = makeTool({ engineVersion: null })
  const res = await tool.execute({
    operation: 'create_project',
    project_path: '/proj/demo',
    params: { project_name: 'Demo' },
  }, { signal: undefined })

  assert.equal(res.success, true)
  assert.equal(res.features, null)
  assert.equal(writes[0].content.includes('config/features'), false)
  assert.deepEqual(findProjectFileDefects(writes[0].content), [])
})

test('project_name 里的引号不会破坏文件', async () => {
  const { tool, writes } = makeTool()
  const res = await tool.execute({
    operation: 'create_project',
    project_path: '/proj/demo',
    params: { project_name: 'My "Quoted" Game' },
  }, { signal: undefined })

  assert.equal(res.success, true)
  assert.match(writes[0].content, /config\/name="My \\"Quoted\\" Game"/)
  assert.deepEqual(findProjectFileDefects(writes[0].content), [])
})

test('未传 project_path 时默认在 workspace 下按项目名建子目录', async () => {
  const { tool, writes, ensured } = makeTool()
  const res = await tool.execute({
    operation: 'create_project',
    params: { project_name: 'Neon Shaker' },
  }, { signal: undefined })

  assert.equal(res.success, true)
  assert.equal(res.project_path, '/proj/neon_shaker')
  assert.equal(res.directory, 'neon_shaker')
  assert.match(res.note, /subfolder/)
  assert.equal(writes[0].projectPath, '/proj/neon_shaker')
  assert.deepEqual(ensured, ['/proj/neon_shaker'])
  assert.match(writes[0].content, /config\/name="Neon Shaker"/)
})

test('Windows 风格 workspace 保持反斜杠并支持 directory 嵌套子目录', async () => {
  const { tool, writes } = makeTool({ workspaceRoot: 'E:\\dsh\\项目' })
  const res = await tool.execute({
    operation: 'create_project',
    params: { project_name: 'Neon Shaker', directory: 'games/neon_shaker' },
  }, { signal: undefined })

  assert.equal(res.success, true)
  assert.equal(res.project_path, 'E:\\dsh\\项目\\games\\neon_shaker')
  assert.equal(res.directory, 'games/neon_shaker')
  assert.equal(writes[0].projectPath, 'E:\\dsh\\项目\\games\\neon_shaker')
  assert.equal(res.note, undefined, '显式 directory 时不带自动子目录说明')
})

test('directory 拒绝 .. / 绝对路径 / 盘符，绝不写到 workspace 外', async () => {
  for (const bad of ['../escape', 'C:/Windows/System32', '/abs/path', 'a/../../b', 'bad:name']) {
    const { tool, writes } = makeTool()
    const res = await tool.execute({
      operation: 'create_project',
      params: { project_name: 'Demo', directory: bad },
    }, { signal: undefined })
    assert.match(String(res.error), /directory must be a relative folder path/, '应拒绝: ' + bad)
    assert.equal(writes.length, 0, '拒绝时不能落盘: ' + bad)
  }
})

test('显式 project_path 仍直接写在该目录（不额外套子目录）', async () => {
  const { tool, writes } = makeTool()
  const res = await tool.execute({
    operation: 'create_project',
    project_path: 'E:\\work\\mygame',
    params: { project_name: 'My Game' },
  }, { signal: undefined })

  assert.equal(res.success, true)
  assert.equal(res.project_path, 'E:\\work\\mygame')
  assert.equal(res.directory, undefined)
  assert.equal(writes[0].projectPath, 'E:\\work\\mygame')
})
