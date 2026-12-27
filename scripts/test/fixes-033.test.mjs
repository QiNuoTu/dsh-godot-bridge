// 0.3.3 真实使用反馈修复：
//   1) click 发送完整的 press -> held motion(button_mask) -> release，与 mouse_drag 行为对齐；
//   2) 新项目缺 .godot/imported 时 headless 工具自动先跑 `--import`；
//   3) godot_screenshot 默认落盘只返回轻量路径，内联图片改为 return_image:true 显式开启。
//
// 运行：node --test scripts/test/fixes-033.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInteractionTools } from '../../plugin/tools/interaction.mjs'
import { createHeadlessTools } from '../../plugin/tools/headless.mjs'
import { inspectProjectImport, autoImportResultFields } from '../../plugin/lib/project-import.mjs'
import { readServerSource, extractFunction } from '../lib/server-source.mjs'

const GD = readServerSource().text
const SPEC = JSON.parse(readFileSync(new URL('../../plugin/command-spec.json', import.meta.url), 'utf8'))

// ── 1. click = press + held motion + release ────────────────────────────────

test('click 注入完整 press -> held motion(button_mask) -> release，并 flush/等帧', () => {
  const click = extractFunction(GD, '_cmd_click')
  const mask = extractFunction(GD, '_mouse_button_mask_for')
  assert.match(mask, /MOUSE_BUTTON_MASK_LEFT/)
  assert.match(mask, /MOUSE_BUTTON_MASK_RIGHT/)
  assert.match(mask, /MOUSE_BUTTON_MASK_MIDDLE/)
  assert.match(click, /_mouse_button_mask_for\(button\)/, 'click 用共享的 button_mask 映射')
  assert.match(click, /InputEventMouseMotion\.new\(\)/, 'click 必须补发按住状态的 motion 事件')
  assert.match(click, /held_motion\.button_mask = mask/, 'motion 必须带 button_mask，绘制/拖拽工具才认')
  assert.match(click, /press_event\.button_mask = mask/)
  assert.match(click, /release_event\.pressed = false/)
  assert.match(click, /release_event\.button_mask = 0/)
  const pressAt = click.indexOf('Input.parse_input_event(press_event)')
  const motionAt = click.indexOf('Input.parse_input_event(held_motion)')
  const releaseAt = click.indexOf('Input.parse_input_event(release_event)')
  assert.ok(pressAt >= 0 && motionAt > pressAt && releaseAt > motionAt, '顺序必须是 press -> motion -> release')
  assert.ok(click.indexOf('Input.flush_buffered_events()') > pressAt, '按下后要立刻 flush')
  const afterRelease = click.slice(releaseAt)
  assert.match(afterRelease, /Input\.flush_buffered_events\(\)/, 'release 也要 flush')
  assert.match(afterRelease, /await get_tree\(\)\.process_frame/, 'release 送达后再回包')

  const drag = extractFunction(GD, '_cmd_mouse_drag')
  assert.match(drag, /_mouse_button_mask_for\(button\)/, 'mouse_drag 与 click 共用 mask 映射')
  assert.match(drag, /move_event\.button_mask = mask/)
  const dragRelease = drag.slice(drag.indexOf('Input.parse_input_event(release_event)'))
  assert.match(dragRelease, /Input\.flush_buffered_events\(\)/, 'mouse_drag release 也要 flush')
  assert.match(dragRelease, /await get_tree\(\)\.process_frame/, 'mouse_drag release 送达后再回包')

  const note = SPEC.commands.click.notes.join(' ')
  assert.match(note, /held mouse-motion/, 'click 语义写进 command spec @note')
  assert.match(note, /button_mask/)
  assert.match(note, /mouse_drag/, '说明 click 与 mouse_drag 的差异')
})

// ── 2. 资源导入探测 ──────────────────────────────────────────────────────────

test('inspectProjectImport：只有“有可导入资源且 .godot/imported 缺失/为空”才需要导入', () => {
  const root = mkdtempSync(join(tmpdir(), 'godot-bridge-import-'))
  try {
    assert.deepEqual(inspectProjectImport(join(root, 'nope')), { needed: false, reason: 'no_project' })

    writeFileSync(join(root, 'project.godot'), 'config_version=5\n', 'utf8')
    assert.equal(inspectProjectImport(root).reason, 'no_importable_assets')

    mkdirSync(join(root, 'art'), { recursive: true })
    writeFileSync(join(root, 'art', 'player.png'), 'png', 'utf8')
    writeFileSync(join(root, 'art', 'player.png.import'), 'sidecar', 'utf8')
    writeFileSync(join(root, 'notes.txt'), 'not an asset', 'utf8')
    let info = inspectProjectImport(root)
    assert.equal(info.needed, true)
    assert.equal(info.reason, 'missing_imported_dir')
    assert.deepEqual(info.sample_assets, ['art/player.png'], '只报资源本身，不把 .import / .txt 算进去')

    mkdirSync(join(root, '.godot', 'imported'), { recursive: true })
    info = inspectProjectImport(root)
    assert.equal(info.needed, true)
    assert.equal(info.reason, 'empty_imported_dir', '空的 .godot/imported 仍要导入')

    writeFileSync(join(root, '.godot', 'imported', 'player.png-abc.ctex'), 'ctex', 'utf8')
    info = inspectProjectImport(root)
    assert.equal(info.needed, false)
    assert.equal(info.reason, 'already_imported')
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
})

test('autoImportResultFields 只输出轻量摘要，不把整段 stdout 塞进回执', () => {
  assert.deepEqual(autoImportResultFields(null), {})
  assert.deepEqual(autoImportResultFields({ performed: false, reason: 'already_imported' }), {})
  const ok = autoImportResultFields({ performed: true, success: true, reason: 'missing_imported_dir', exit_code: 0 })
  assert.equal(ok.auto_imported, true)
  assert.deepEqual(ok.auto_import, { reason: 'missing_imported_dir', success: true, exit_code: 0 })
  assert.match(ok.auto_import_note, /--headless --import/)
  const bad = autoImportResultFields({ performed: true, success: false, reason: 'missing_imported_dir', exit_code: 1, stderr: 'boom' })
  assert.equal(bad.auto_imported, undefined)
  assert.equal(bad.auto_import.success, false)
  assert.equal(bad.auto_import_error, 'boom')
})

// ── 3. headless 工具自动导入 ────────────────────────────────────────────────

function headlessHarness(importReply) {
  const order = []
  const importCalls = []
  const boundedCalls = []
  const headlessCalls = []
  const rt = {
    async getWorkspaceRoot() { return '/workspace' },
    async resolveProjectPath(input) { return input === '.' ? '/workspace' : (input || '/workspace') },
    async resolveGodotPath() { return 'godot' },
    async resolveScriptFile(name) { return 'C:/plugin/' + name },
    async ensureProjectImported(gp, projectPath, signal) {
      order.push('import')
      importCalls.push({ gp, projectPath, signal })
      return importReply
    },
    async runHeadlessBounded(argv, cwd, timeoutMs) {
      order.push('run')
      boundedCalls.push({ argv, cwd, timeoutMs })
      return { out: 'ok', err: '', exitCode: 0, timedOut: false }
    },
    async runGodotHeadless(gp, projectPath, args) {
      order.push('headless')
      headlessCalls.push({ gp, projectPath, args })
      return { out: '', err: '', exitCode: 0 }
    },
    async runHeadless(gp, projectPath, script, args) {
      order.push('script')
      headlessCalls.push({ gp, projectPath, script, args })
      return { out: '{"success": true}', err: '', exitCode: 0 }
    },
    diagnoseCrash() { return null },
  }
  const tools = createHeadlessTools((o) => o, rt)
  return { tools, find: (name) => tools.find((t) => t.name === name), order, importCalls, boundedCalls, headlessCalls }
}

test('godot_run_headless 在运行前自动导入，并在回执标注 auto_imported', async () => {
  const h = headlessHarness({ performed: true, success: true, reason: 'missing_imported_dir', exit_code: 0 })
  const res = await h.find('godot_run_headless').execute({ project_path: '.', quit_after: 2 }, { signal: 'sig' })
  assert.deepEqual(h.order, ['import', 'run'], '先 --import 再跑 headless')
  assert.equal(h.importCalls[0].gp, 'godot')
  assert.equal(h.importCalls[0].projectPath, '/workspace')
  assert.equal(h.importCalls[0].signal, 'sig')
  assert.equal(res.success, true)
  assert.equal(res.auto_imported, true)
  assert.deepEqual(res.auto_import, { reason: 'missing_imported_dir', success: true, exit_code: 0 })
  assert.match(res.auto_import_note, /--headless --import/)

  const h2 = headlessHarness({ performed: true, success: true, reason: 'missing_imported_dir', exit_code: 0 })
  const skipped = await h2.find('godot_run_headless').execute({ project_path: '.', auto_import: false }, { signal: undefined })
  assert.deepEqual(h2.order, ['run'], 'auto_import:false 跳过自动导入')
  assert.equal(skipped.auto_imported, undefined)
  assert.deepEqual(h2.importCalls, [])
})

test('godot_run_headless 自动导入失败不吞掉原始运行结果，给出 auto_import_error', async () => {
  const h = headlessHarness({ performed: true, success: false, reason: 'missing_imported_dir', exit_code: 1, stderr: 'import exploded' })
  const res = await h.find('godot_run_headless').execute({ project_path: '.', quit_after: 1 }, { signal: undefined })
  assert.deepEqual(h.order, ['import', 'run'], '导入失败也继续跑，让原始错误可见')
  assert.equal(res.auto_import_error, 'import exploded')
  assert.equal(res.auto_import.success, false)
  assert.equal(res.auto_imported, undefined)
})

test('godot_headless_op 静态操作自动导入；import_resources 自身不重复探测', async () => {
  const h = headlessHarness({ performed: true, success: true, reason: 'missing_imported_dir', exit_code: 0 })
  const res = await h.find('godot_headless_op').execute({
    operation: 'load_sprite',
    params: { scene_path: 'main.tscn', node_path: 'Sprite', texture_path: 'art/player.png' },
  }, { signal: undefined })
  assert.deepEqual(h.order, ['import', 'script'], '静态操作前先自动导入')
  assert.equal(res.success, true)
  assert.equal(res.auto_imported, true)
  assert.deepEqual(res.auto_import, { reason: 'missing_imported_dir', success: true, exit_code: 0 })

  const h2 = headlessHarness({ performed: true, success: true, reason: 'missing_imported_dir', exit_code: 0 })
  const imported = await h2.find('godot_headless_op').execute({ operation: 'import_resources' }, { signal: undefined })
  assert.deepEqual(h2.order, ['headless'], '显式 import_resources 只跑一次 --import')
  assert.equal(imported.operation, 'import_resources')
  assert.equal(imported.auto_imported, undefined)
})

test('godot_validate_script 也复用自动导入', async () => {
  const h = headlessHarness({ performed: true, success: true, reason: 'missing_imported_dir', exit_code: 0 })
  const res = await h.find('godot_validate_script').execute({
    project_path: '.',
    script_path: 'scripts/player.gd',
  }, { signal: undefined })
  assert.deepEqual(h.order, ['import', 'script'], '校验脚本前先补导入')
  assert.equal(res.auto_imported, true)
})

// ── 4. 截图默认落盘只回轻量路径 ──────────────────────────────────────────────

function shotHarness(reply) {
  const calls = []
  const attachCalls = []
  const rt = {
    async runGameCommand(command, params) {
      calls.push({ command, params })
      if (typeof reply === 'function') return reply(command, params)
      if (command === 'batch') return { success: true, count: 1, results: [{ command: 'screenshot', success: true, path: params.commands[0].params.save_path, width: 10, height: 10 }] }
      return JSON.parse(JSON.stringify(reply || { success: true }))
    },
    async getWorkspaceRoot() { return '/workspace' },
    async saveImageAttachment(input, signal) {
      attachCalls.push({ input, signal })
      return { ok: true, image: { attachmentId: 'att-1', mediaType: 'image/png', bytes: 10, width: 10, height: 10, name: 'screenshot.png' } }
    },
    sleep() { return Promise.resolve() },
    debuggerTrapResult() { return null },
    peekDebugOutput() { return '' },
    async ensureGameService() { return null },
  }
  const tools = createInteractionTools((o) => o, rt)
  return { find: (name) => tools.find((t) => t.name === name), calls, attachCalls }
}

test('godot_screenshot 默认自动落盘、return_image:false、不附加任何二进制/内联内容', async () => {
  const h = shotHarness((command, params) => ({ success: true, path: params.save_path, width: 320, height: 180, format: 'png', bytes: 1234 }))
  const tool = h.find('godot_screenshot')
  assert.match(String(tool.description), /DEFAULT IS DISK-ONLY/)
  assert.match(String(tool.description), /OPT-IN/)
  assert.match(String(tool.properties.save_path.description), /\.godot-bridge\/shots/)
  assert.match(String(tool.properties.return_image.description), /Default false/)
  const res = await tool.execute({}, { signal: undefined })
  assert.equal(h.calls.length, 1)
  const p = h.calls[0].params
  assert.match(p.save_path, /^\/workspace\/\.godot-bridge\/shots\/shot-.*\.png$/)
  assert.equal(p.return_image, false)
  assert.equal(h.attachCalls.length, 0, '默认不读回附件')
  assert.equal(res.image, undefined)
  assert.equal(res.data, undefined)
  assert.equal(res.disk_only, true)
  assert.equal(res.auto_save_path, true)
  assert.match(res.note, /Saved to disk only/)
})

test('godot_screenshot 显式 save_path 默认也只回路径；return_image:true 才回读', async () => {
  const h = shotHarness((command, params) => ({ success: true, path: params.save_path, width: 10, height: 10 }))
  const tool = h.find('godot_screenshot')
  const plain = await tool.execute({ save_path: 'C:/tmp/a.png' }, { signal: undefined })
  assert.equal(h.calls[0].params.save_path, 'C:/tmp/a.png')
  assert.equal(h.calls[0].params.return_image, false)
  assert.equal(plain.image, undefined)
  assert.equal(plain.auto_save_path, undefined)
  assert.equal(h.attachCalls.length, 0)

  const inline = await tool.execute({ save_path: 'C:/tmp/a.png', return_image: true, max_width: 960 }, { signal: 'sig' })
  assert.equal(h.calls[1].params.return_image, true)
  assert.equal(h.calls[1].params.max_width, 960)
  assert.equal(h.attachCalls.length, 1)
  assert.equal(h.attachCalls[0].input.path, 'C:/tmp/a.png')
  assert.ok(inline.image)
})

test('godot_screenshot 指定 jpg / 无工作区时默认路径仍合理', async () => {
  const h = shotHarness((command, params) => ({ success: true, path: params.save_path, format: 'jpg', width: 10, height: 10 }))
  const res = await h.find('godot_screenshot').execute({ format: 'jpg' }, { signal: undefined })
  assert.match(h.calls[0].params.save_path, /^\/workspace\/\.godot-bridge\/shots\/shot-.*\.jpg$/)
  assert.equal(h.calls[0].params.return_image, false)
  assert.equal(res.disk_only, true)

  // 没有工作区能力时退回 user://shots/
  const calls = []
  const rt = {
    async runGameCommand(command, params) { calls.push({ command, params }); return { success: true, path: params.save_path, width: 2, height: 2 } },
    sleep() { return Promise.resolve() },
    debuggerTrapResult() { return null },
    peekDebugOutput() { return '' },
  }
  const tools = createInteractionTools((o) => o, rt)
  const fallback = await tools.find((t) => t.name === 'godot_screenshot').execute({}, { signal: undefined })
  assert.match(calls[0].params.save_path, /^user:\/\/shots\/shot-.*\.png$/)
  assert.equal(fallback.disk_only, true)
  assert.equal(fallback.auto_save_path, true)
})

test('godot_command 单条与 batch 里的 screenshot 同样默认落盘', async () => {
  const h = shotHarness((command, params) => {
    if (command === 'batch') return { success: true, count: 1, results: [{ command: 'screenshot', success: true, path: params.commands[0].params.save_path }] }
    return { success: true, path: params.save_path, width: 2, height: 2 }
  })
  const cmdTool = h.find('godot_command')

  const single = await cmdTool.execute({ command: 'screenshot', params: {} }, { signal: undefined })
  assert.equal(h.calls[0].command, 'screenshot')
  assert.match(h.calls[0].params.save_path, /^\/workspace\/\.godot-bridge\/shots\/shot-.*\.png$/)
  assert.equal(h.calls[0].params.return_image, false)
  assert.equal(single.disk_only, true)

  await cmdTool.execute({ commands: [{ command: 'screenshot', params: {} }] }, { signal: undefined })
  assert.equal(h.calls[1].command, 'batch')
  const sent = h.calls[1].params.commands[0].params
  assert.match(sent.save_path, /^\/workspace\/\.godot-bridge\/shots\/shot-.*\.png$/)
  assert.equal(sent.return_image, false)

  // 显式 return_image:true 不被覆盖
  await cmdTool.execute({ command: 'screenshot', params: { return_image: true, max_width: 480 } }, { signal: undefined })
  assert.equal(h.calls[2].params.return_image, true)
  assert.equal(h.calls[2].params.max_width, 480)
  assert.match(h.calls[2].params.save_path, /^\/workspace\/\.godot-bridge\/shots\/shot-.*\.png$/)
})

test('skill 文案与新默认一致：默认落盘、返回轻量路径、return_image:true 才内联', () => {
  const src = readFileSync(new URL('../../plugin/lib/constants.mjs', import.meta.url), 'utf8')
  assert.match(src, /^.*screenshot \(disk-only by default, opt-in inline image\)/m)
  assert.match(src, /return_image:false/)
  assert.match(src, /return_image:true/)
  const headlessSrc = readFileSync(new URL('../../plugin/tools/headless.mjs', import.meta.url), 'utf8')
  assert.match(headlessSrc, /AUTO-IMPORT/)
})
