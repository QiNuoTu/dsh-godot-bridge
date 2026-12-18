/**
 * godot-bridge — 工具回执的可视化渲染
 * ====================================
 * DSH 的工具 `output.render` 返回 ContentBlock[]。普通结果是一个 text JSON；
 * 当工具（目前是 godot_screenshot）带上了已存入附件服务的 `image` 引用时，
 * 额外追加一个 image block——模型与界面就能直接"看"截图，不必再靠 CUA 或
 * 另调 read_image。纯函数，方便不依赖 DSH 的单元测试。
 */

import { normalizeResult } from './json.mjs'

/** 是否是可用于 image block 的附件引用形状。 */
export function isImageAttachmentRef(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false
  return typeof value.attachmentId === 'string' && value.attachmentId.length > 0
    && typeof value.mediaType === 'string' && value.mediaType.length > 0
    && typeof value.width === 'number' && typeof value.height === 'number'
}

/**
 * 把工具返回值渲染成内容块。
 *
 * @param {*} value 工具 execute 的规范返回值
 * @param {{ imageOutput?: boolean }} [options]
 * @returns {Array<object>} ContentBlock[]
 */
export function renderResultBlocks(value, options) {
  const normalized = normalizeResult(value)
  const wantImage = !!(options && options.imageOutput)
  const image = wantImage && normalized && typeof normalized === 'object' && !Array.isArray(normalized)
    ? normalized.image
    : null
  if (!isImageAttachmentRef(image)) {
    return [{ type: 'text', text: JSON.stringify(normalized) }]
  }
  const textValue = { ...normalized }
  // base64 留在规范值里给程序化调用方；给模型的文本副本里删掉，避免同样的
  // 像素既走文本又走 image block 双份上下文。
  if (typeof textValue.data === 'string' && textValue.data.length > 0) {
    textValue.data_omitted = true
    delete textValue.data
  }
  return [
    { type: 'text', text: JSON.stringify(textValue) },
    { type: 'image', attachment: image },
  ]
}
