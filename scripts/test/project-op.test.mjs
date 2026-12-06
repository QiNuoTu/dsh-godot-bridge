// godot_project_op：7 合 1 之后，参数白名单必须真的拦得住。
//
// 合并工具省下了约 380 token 的常驻 schema，代价是参数不再有逐字段 schema。
// 如果不在工具层校验，拼错的键就会静默失效——这正是 get_property 返回
// null 那类问题的翻版。这条测试锁住：未知键被拒并列出该分支的合法键。
//
// 运行：node --test scripts/test/project-op.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { PROJECT_OPS, PROJECT_OP_KEYS } from '../../plugin/lib/constants.mjs'
import { createProjectTools } from '../../plugin/tools/project.mjs'

function makeTool(overrides = {}) {
  const writes = []
  const rt = {
    async getWorkspaceRoot() { return '/proj' },
    async readProjectFile(projectPath, name) {
      if (overrides.readProjectFile) return overrides.readProjectFile(projectPath, name)
      if (name === 'project.godot') return 'config_version=5\n\n[application]\n\nconfig/name="demo"\n'
      return null
    },
    async writeProjectFile(projectPath, name, content) {
      writes.push({ projectPath, name, content })
      return true
    },
    async ensureDir() {},
    async resolveGodotPath() { return 'godot' },
    async runGodotHeadless() { return { out: 'ok', err: '', exitCode: 0 } },
    diagnoseCrash() { return null },
  }
  const defineTool = (opt) => opt
  const [tool] = createProjectTools(defineTool, rt)
  return { tool, writes }
}

test('只暴露一个工具，operation 枚举覆盖原 7 个功能', () => {
  const { tool } = makeTool()
  assert.equal(tool.name, 'godot_project_op')
  // 这里用裸定义（defineTool 被 mock 成恒等），所以参数在 properties 上。
  assert.deepEqual(tool.properties.operation.enum, PROJECT_OPS)
  assert.equal(PROJECT_OPS.length, 7)
  for (const op of PROJECT_OPS) {
    assert.ok(Array.isArray(PROJECT_OP_KEYS[op]), '每个分支都要有合法键清单: ' + op)
  }
})

test('拼错的参数键被拒绝，并列出该分支的合法键', async () => {
  const { tool, writes } = makeTool()
  const res = await tool.execute({
    operation: 'set_setting',
    params: { sectoin: 'application', key: 'config/name', value: '"x"' },
  }, { signal: undefined })

  assert.match(String(res.error), /unknown key\(s\) for operation "set_setting"/)
  assert.match(String(res.error), /sectoin/, '要指出是哪个键错了')
  assert.match(String(res.error), /accepted keys: section, key, value, value_type/, '要给出正确答案')
  assert.equal(writes.length, 0, '拒绝时不能落盘')
})

test('合法参数正常写入 project.godot', async () => {
  const { tool, writes } = makeTool()
  const res = await tool.execute({
    operation: 'set_setting',
    params: { section: 'application', key: 'config/name', value: 'demo2', value_type: 'string' },
  }, { signal: undefined })

  assert.equal(res.success, true)
  assert.equal(res.key, 'config/name')
  assert.equal(writes.length, 1)
  assert.match(writes[0].content, /config\/name="demo2"/)
})

test('缺少必填键时报错，而不是写出半个文件', async () => {
  const { tool, writes } = makeTool()
  const res = await tool.execute({ operation: 'set_setting', params: { section: 'application' } }, { signal: undefined })
  assert.match(String(res.error), /section, key and value are required/)
  assert.equal(writes.length, 0)
})

test('create_script 生成模板并带 class_name / 方法桩', async () => {
  const { tool, writes } = makeTool()
  const res = await tool.execute({
    operation: 'create_script',
    params: { script_path: 'scripts/player.gd', extends: 'CharacterBody2D', class_name: 'Player', methods: ['_ready'] },
  }, { signal: undefined })

  assert.equal(res.success, true)
  const text = writes[0].content
  assert.match(text, /^extends CharacterBody2D/m)
  assert.match(text, /^class_name Player/m)
  assert.match(text, /func _ready\(\) -> void:/)
})

test('manage_autoloads list 只读，不落盘', async () => {
  const { tool, writes } = makeTool({
    readProjectFile: (projectPath, name) => name === 'project.godot'
      ? 'config_version=5\n\n[autoload]\n\nGameState="*res://autoload/game_state.gd"\n'
      : null,
  })
  const res = await tool.execute({ operation: 'manage_autoloads', params: { action: 'list' } }, { signal: undefined })
  assert.equal(res.success, true)
  assert.deepEqual(res.autoloads, { GameState: '"*res://autoload/game_state.gd"' })
  assert.equal(writes.length, 0)
})

test('ports 分支需要 preset_name 与 output_path', async () => {
  const { tool } = makeTool()
  const res = await tool.execute({ operation: 'export', params: { preset_name: 'Windows' } }, { signal: undefined })
  assert.match(String(res.error), /preset_name and output_path are required/)
})
