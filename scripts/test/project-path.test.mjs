// project_path 解析：相对值（尤其是 "."）必须以 workspace 根为基准解析成绝对路径，
// 否则 Godot 的 `--path .` 会落在宿主进程 cwd 上找不到 res:// 脚本。
//
// 运行：node --test scripts/test/project-path.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { isAbsoluteProjectPath, resolveProjectPath } from '../../plugin/lib/project-path.mjs'
import { createEngineTools } from '../../plugin/tools/engine.mjs'
import { createHeadlessTools } from '../../plugin/tools/headless.mjs'
import { createProjectTools } from '../../plugin/tools/project.mjs'

test('相对 project_path 相对 workspace 根解析，"." 直接落到 workspace 根', () => {
  assert.equal(resolveProjectPath('.', '/workspace'), '/workspace')
  assert.equal(resolveProjectPath('./games/demo', '/workspace'), '/workspace/games/demo')
  assert.equal(resolveProjectPath('neon_shaker', '/workspace'), '/workspace/neon_shaker')
  assert.equal(resolveProjectPath('../other', '/workspace/demo'), '/workspace/other')
  assert.equal(resolveProjectPath('', '/workspace'), '/workspace')
  assert.equal(resolveProjectPath(undefined, '/workspace'), '/workspace')
  assert.equal(resolveProjectPath('.', null), null)
})

test('绝对路径原样保留（仅去尾部分隔符），Windows 风格沿用反斜杠', () => {
  assert.equal(resolveProjectPath('/abs/proj/', '/workspace'), '/abs/proj')
  assert.equal(resolveProjectPath('E:\\work\\demo', '/workspace'), 'E:\\work\\demo')
  assert.equal(resolveProjectPath('E:/work/demo/', '/workspace'), 'E:/work/demo')
  assert.equal(resolveProjectPath('neon_shaker', 'E:\\dsh\\项目'), 'E:\\dsh\\项目\\neon_shaker')
  assert.equal(resolveProjectPath('neon_shaker', 'E:/dsh/项目'), 'E:/dsh/项目/neon_shaker')
  assert.equal(resolveProjectPath('.', 'E:/dsh/项目'), 'E:/dsh/项目')
  assert.equal(isAbsoluteProjectPath('C:/x'), true)
  assert.equal(isAbsoluteProjectPath('\\\\server\\share'), true)
  assert.equal(isAbsoluteProjectPath('rel/path'), false)
})

function headlessHarness() {
  const headlessCalls = []
  const godotHeadlessCalls = []
  const boundedCalls = []
  const rt = {
    async getWorkspaceRoot() { return '/workspace' },
    async resolveProjectPath(input, exec) { return resolveProjectPath(input, await this.getWorkspaceRoot(exec)) },
    async resolveGodotPath() { return 'godot' },
    async resolveScriptFile(name) { return 'C:/plugin/' + name },
    async runHeadless(gp, projectPath, script, args) {
      headlessCalls.push({ gp, projectPath, script, args })
      return { out: 'ok', err: '', exitCode: 0 }
    },
    async runHeadlessBounded(argv, cwd, timeoutMs) {
      boundedCalls.push({ argv, cwd, timeoutMs })
      return { out: 'ok', err: '', exitCode: 0, timedOut: false }
    },
    async runGodotHeadless(gp, projectPath, args) {
      godotHeadlessCalls.push({ gp, projectPath, args })
      return { out: '', err: '', exitCode: 0 }
    },
    diagnoseCrash() { return null },
  }
  const tools = createHeadlessTools((o) => o, rt)
  return { tools, find: (n) => tools.find((t) => t.name === n), headlessCalls, godotHeadlessCalls, boundedCalls }
}

test('godot_run_headless / godot_headless_op / godot_validate_script 都解析相对 project_path', async () => {
  const { find, headlessCalls, godotHeadlessCalls, boundedCalls } = headlessHarness()
  const run = await find('godot_run_headless').execute({ project_path: '.', script: 'tests/run.gd' }, { signal: undefined })
  assert.equal(run.success, true)
  assert.equal(boundedCalls[0].cwd, '/workspace')
  assert.equal(boundedCalls[0].argv[boundedCalls[0].argv.indexOf('--path') + 1], '/workspace')

  const validate = await find('godot_validate_script').execute({ project_path: './game', script_path: 'scripts/player.gd' }, { signal: undefined })
  assert.equal(validate.valid, true)
  assert.equal(headlessCalls[0].projectPath, '/workspace/game')

  const op = await find('godot_headless_op').execute({ operation: 'import_resources', project_path: '.' }, { signal: undefined })
  assert.equal(op.success, true)
  assert.equal(op.operation, 'import_resources')
  assert.deepEqual(godotHeadlessCalls[0].args, ['--import'], 'import_resources 直接跑 godot --import，不走 --script')
  assert.equal(godotHeadlessCalls[0].projectPath, '/workspace')
})

test('godot_headless_op 对缺导入的纹理失败附 import_resources 提示', async () => {
  const rt = {
    async getWorkspaceRoot() { return '/workspace' },
    async resolveProjectPath(input) { return resolveProjectPath(input, '/workspace') },
    async resolveGodotPath() { return 'godot' },
    async resolveScriptFile(name) { return 'C:/plugin/' + name },
    async runHeadless() {
      return { out: '', err: 'Failed to load texture: res://art/player.png\n', exitCode: 1 }
    },
    diagnoseCrash() { return null },
  }
  const tools = createHeadlessTools((o) => o, rt)
  const tool = tools.find((t) => t.name === 'godot_headless_op')
  const res = await tool.execute({ operation: 'load_sprite', params: { scene_path: 'main.tscn', node_path: 'Sprite', texture_path: 'art/player.png' } }, { signal: undefined })
  assert.equal(res.success, false)
  assert.match(res.hint, /import_resources/)
})

test('godot_run_project 把 project_path "." 解析成 workspace 绝对路径再启动', async () => {
  const launched = []
  const rt = {
    async getWorkspaceRoot() { return '/workspace' },
    async resolveProjectPath(input) { return resolveProjectPath(input, '/workspace') },
    async ensureInteractionAutoload(projectPath) { return { status: 'ok', projectPath } },
    async launchProject(projectPath, opts) {
      launched.push({ projectPath, opts })
      return { game_ready: true, project_path: projectPath, cleanup_hint: 'call godot_stop_project when done' }
    },
  }
  const tools = createEngineTools((o) => o, rt)
  const tool = tools.find((t) => t.name === 'godot_run_project')
  const res = await tool.execute({ project_path: '.' }, { signal: undefined })
  assert.equal(res.project_path, '/workspace')
  assert.equal(launched[0].projectPath, '/workspace')
  assert.match(res.cleanup_hint, /godot_stop_project/, '启动回执要提醒一轮结束后停止后台引擎')
  assert.match(String(tool.description), /godot_stop_project when the development round is finished|When the development round is finished, call godot_stop_project/i)
})

test('godot_project_op 与 create_project 也解析相对 project_path', async () => {
  const reads = []
  const writes = []
  const rt = {
    async getWorkspaceRoot() { return '/workspace' },
    async resolveProjectPath(input) { return resolveProjectPath(input, '/workspace') },
    async readProjectFile(projectPath, name) {
      reads.push({ projectPath, name })
      if (name !== 'project.godot') return null
      return projectPath === '/workspace' ? 'config_version=5\n\n[application]\n\nconfig/name="demo"\n' : null
    },
    async writeProjectFile(projectPath, name, content) { writes.push({ projectPath, name, content }) },
    async ensureDir() {},
    async resolveGodotPath() { return 'godot' },
    async getEngineVersion() { return '4.8' },
  }
  const tools = createProjectTools((o) => o, rt)
  const tool = tools.find((t) => t.name === 'godot_project_op')
  const res = await tool.execute({ operation: 'create_script', project_path: '.', params: { script_path: 'scripts/a.gd' } }, { signal: undefined })
  assert.equal(res.success, true)
  assert.equal(writes[0].projectPath, '/workspace')

  const listed = await tool.execute({ operation: 'manage_autoloads', project_path: '.', params: { action: 'list' } }, { signal: undefined })
  assert.equal(listed.success, true)
  assert.equal(reads[0].projectPath, '/workspace', '读 project.godot 也要用解析后的绝对路径')

  const created = await tool.execute({ operation: 'create_project', project_path: './nested', params: { project_name: 'Demo' } }, { signal: undefined })
  assert.equal(created.success, true)
  assert.equal(created.project_path, '/workspace/nested')
  assert.equal(writes[1].projectPath, '/workspace/nested')
})
