// 截图可视化回传与目录/错误提示：
//   - output.render 在保存了附件时追加 image block（base64 从给模型的文本里省略）；
//   - godot_screenshot 默认落盘只回轻量路径（无 base64、无内联图片），return_image:true 才回读附件；
//   - godot_screenshot 保留服务端的 error_name / hint，不再只回一句 error；
//   - 保存成功后调用 saveImageAttachment（path 或 base64 两条路）。
//
// 运行：node --test scripts/test/screenshot-output.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { renderResultBlocks, isImageAttachmentRef } from '../../plugin/lib/tool-output.mjs'
import { createInteractionTools } from '../../plugin/tools/interaction.mjs'

const IMAGE = {
  attachmentId: 'att-1',
  mediaType: 'image/png',
  bytes: 1234,
  width: 800,
  height: 600,
  name: 'screenshot.png',
}

test('renderResultBlocks：普通结果是单个 text JSON', () => {
  const blocks = renderResultBlocks({ success: true, value: 1 })
  assert.equal(blocks.length, 1)
  assert.equal(blocks[0].type, 'text')
  assert.deepEqual(JSON.parse(blocks[0].text), { success: true, value: 1 })
})

test('renderResultBlocks：imageOutput 且带 image 时追加 image block，并省略文本副本里的 base64', () => {
  assert.equal(isImageAttachmentRef(IMAGE), true)
  const blocks = renderResultBlocks({ success: true, width: 800, height: 600, data: 'AAAA', image: IMAGE }, { imageOutput: true })
  assert.equal(blocks.length, 2)
  assert.equal(blocks[0].type, 'text')
  assert.equal(blocks[1].type, 'image')
  assert.deepEqual(blocks[1].attachment, IMAGE)
  const shown = JSON.parse(blocks[0].text)
  assert.equal(shown.data, undefined, '模型文本里不该重复塞 base64')
  assert.equal(shown.data_omitted, true)
  assert.deepEqual(shown.image, IMAGE)
})

test('renderResultBlocks：未声明 imageOutput 时绝不产出 image block', () => {
  const blocks = renderResultBlocks({ success: true, image: IMAGE })
  assert.equal(blocks.length, 1)
  assert.equal(blocks[0].type, 'text')
})

test('renderResultBlocks：伪 image 字段或非法 base64 形状不会破坏文本回执', () => {
  const blocks = renderResultBlocks({ success: true, image: { attachmentId: 'x' } }, { imageOutput: true })
  assert.equal(blocks.length, 1)
  assert.equal(blocks[0].type, 'text')
  assert.equal(isImageAttachmentRef({ attachmentId: 'x' }), false)
})

function screenshotHarness(reply, overrides = {}) {
  const calls = []
  const attachCalls = []
  const rt = {
    async runGameCommand(command, params) {
      calls.push({ command, params })
      return typeof reply === 'function' ? reply(command, params) : { ...reply }
    },
    async getWorkspaceRoot() { return '/workspace' },
    async saveImageAttachment(input, signal) {
      attachCalls.push({ input, signal })
      if (overrides.attach !== undefined) return overrides.attach
      return { ok: true, image: IMAGE }
    },
    async ensureGameService() { return null },
  }
  const tools = createInteractionTools((o) => o, rt)
  return { tool: tools.find((t) => t.name === 'godot_screenshot'), calls, attachCalls }
}

test('godot_screenshot 声明 imageOutput，默认落盘不附加 image，return_image:true 才回读附件', async () => {
  const { tool, calls, attachCalls } = screenshotHarness({
    success: true,
    path: 'C:/tmp/shots/shot.png',
    width: 800,
    height: 600,
    directory_created: true,
  })
  assert.equal(tool.imageOutput, true)
  assert.match(String(tool.description), /inline image block/)
  const plain = await tool.execute({ save_path: 'C:/tmp/shots/shot.png' }, { signal: 'sig' })
  assert.equal(plain.success, true)
  assert.equal(plain.image, undefined, '默认不附带图片')
  assert.equal(plain.disk_only, true)
  assert.equal(plain.return_image, false)
  assert.equal(plain.directory_created, true)
  assert.equal(attachCalls.length, 0, '默认不读回附件')
  assert.equal(calls[0].params.save_path, 'C:/tmp/shots/shot.png')
  assert.equal(calls[0].params.return_image, false)

  const res = await tool.execute({ save_path: 'C:/tmp/shots/shot.png', return_image: true }, { signal: 'sig' })
  assert.deepEqual(res.image, IMAGE)
  assert.equal(attachCalls.length, 1)
  assert.equal(attachCalls[0].input.path, 'C:/tmp/shots/shot.png')
  assert.equal(attachCalls[0].input.mediaType, 'image/png')
  assert.equal(attachCalls[0].signal, 'sig')
  assert.equal(res.disk_only, undefined)
})

test('godot_screenshot 不传 save_path 时默认落到 workspace/.godot-bridge/shots，只回轻量路径', async () => {
  const { tool, calls, attachCalls } = screenshotHarness((command, params) => ({
    success: true,
    path: params.save_path,
    width: 640,
    height: 360,
    format: 'png',
  }))
  const res = await tool.execute({}, { signal: undefined })
  assert.equal(calls.length, 1)
  const params = calls[0].params
  assert.match(params.save_path, /^\/workspace\/\.godot-bridge\/shots\/shot-.*\.png$/, '默认路径落在工作区 .godot-bridge/shots')
  assert.equal(params.return_image, false, '默认不内联、不要 base64')
  assert.equal(res.success, true)
  assert.equal(res.path, params.save_path)
  assert.equal(res.auto_save_path, true)
  assert.equal(res.disk_only, true)
  assert.equal(res.return_image, false)
  assert.equal(res.data, undefined)
  assert.equal(res.image, undefined)
  assert.equal(attachCalls.length, 0)
  const blocks = renderResultBlocks(res, { imageOutput: true })
  assert.equal(blocks.length, 1, '默认不产出 image block')
})

test('godot_screenshot 显式 return_image:true 时仍按默认路径落盘并回读附件', async () => {
  const { tool, calls, attachCalls } = screenshotHarness((command, params) => ({
    success: true,
    path: params.save_path,
    width: 10,
    height: 10,
  }))
  const res = await tool.execute({ return_image: true, max_width: 960 }, { signal: 'sig' })
  assert.match(calls[0].params.save_path, /^\/workspace\/\.godot-bridge\/shots\/shot-.*\.png$/)
  assert.equal(calls[0].params.return_image, true)
  assert.equal(calls[0].params.max_width, 960)
  assert.equal(attachCalls.length, 1)
  assert.equal(attachCalls[0].input.path, calls[0].params.save_path)
  assert.deepEqual(res.image, IMAGE)
})

test('godot_screenshot 的 user:// 路径优先读 resolved_path 来做附件', async () => {
  const { tool, attachCalls } = screenshotHarness({
    success: true,
    path: 'user://shots/a.png',
    resolved_path: 'C:/Users/x/AppData/Roaming/Godot/app_userdata/Demo/shots/a.png',
    width: 10,
    height: 10,
  })
  const res = await tool.execute({ save_path: 'user://shots/a.png', return_image: true }, { signal: undefined })
  assert.equal(attachCalls[0].input.path, 'C:/Users/x/AppData/Roaming/Godot/app_userdata/Demo/shots/a.png')
  assert.equal(res.path, 'user://shots/a.png')
})

test('godot_screenshot 失败时保留 error_name / hint / error_code，而不是只回 error', async () => {
  const failure = {
    error: 'Failed to save screenshot to Z:/nope/a.png (ERR_FILE_NOT_FOUND / error 7)',
    error_code: 7,
    error_name: 'ERR_FILE_NOT_FOUND',
    path: 'Z:/nope/a.png',
    hint: 'Pass a writable absolute OS path ...',
  }
  const { tool } = screenshotHarness(failure)
  const res = await tool.execute({ save_path: 'Z:/nope/a.png' }, { signal: undefined })
  assert.equal(res.error_name, 'ERR_FILE_NOT_FOUND')
  assert.equal(res.error_code, 7)
  assert.match(res.hint, /writable absolute OS path/)
})

test('godot_screenshot 附件服务失败不影响截图本身，只加 image_note', async () => {
  const { tool } = screenshotHarness(
    { success: true, path: 'C:/tmp/a.png', width: 4, height: 4 },
    { attach: { ok: false, error: 'too big' } },
  )
  const res = await tool.execute({ save_path: 'C:/tmp/a.png', return_image: true }, { signal: undefined })
  assert.equal(res.success, true)
  assert.equal(res.image, undefined)
  assert.match(res.image_note, /too big/)
})

test('godot_screenshot 在宿主没有 saveImageAttachment 时保持纯 JSON 回执', async () => {
  const rt = {
    async runGameCommand(command, params) { return { success: true, path: params.save_path, width: 2, height: 2 } },
    async getWorkspaceRoot() { return '/workspace' },
    async ensureGameService() { return null },
  }
  const tools = createInteractionTools((o) => o, rt)
  const tool = tools.find((t) => t.name === 'godot_screenshot')
  const res = await tool.execute({}, { signal: undefined })
  assert.equal(res.success, true)
  assert.equal(res.image, undefined)
  assert.equal(res.data, undefined)
  assert.match(res.path, /^\/workspace\/\.godot-bridge\/shots\/shot-.*\.png$/)
})
