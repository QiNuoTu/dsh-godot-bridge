/**
 * godot-bridge — 已安装版本
 * ==========================
 * 只做一件事：读出本 bundle 自己的 `package.json` 版本号，供 `godot_ping`
 * 在返回值里报告。
 *
 * 这里刻意**不做**任何升级检查，也**不碰** system prompt。插件不该借模型
 * 之口替作者向用户喊话——往系统提示词里塞「你必须告知用户去升级」这类
 * 指令属于 prompt injection，即便动机良性也不该存在。版本信息只作为工具
 * 的普通返回值暴露，由用户或模型按需查看。
 */

import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

/** 已安装版本（读不到则为 null）。 */
export let INSTALLED_VERSION = null

try {
  const pkg = JSON.parse(readFileSync(fileURLToPath(new URL('../../package.json', import.meta.url)), 'utf8'))
  if (pkg && typeof pkg.version === 'string') INSTALLED_VERSION = pkg.version
} catch (e) {}
