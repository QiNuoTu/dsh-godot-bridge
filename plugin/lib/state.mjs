/**
 * godot-bridge — 进程状态（可变单例）
 * ===================================
 * 插件对"当前被驱动的那一个 Godot 实例"的全部认知都集中在这里。它必须是
 * 模块级 live binding 而不是普通导出对象，原因有两条：
 *
 * 1. 分散在多个模块里的代码要读到**同一份**最新值（ESM 的 live binding
 *    保证 import 后的读取总是取当前值）。
 * 2. 工具层只读取 `godot.xxx`，从不重新绑定，所以读取侧的代码保持原样；
 *    只有 5 处赋值需要走 `setGodot()`（import 的 binding 不可赋值）。
 *
 * godot = { handle, outOffset, errOffset, projectPath, scene, port, token,
 *           external, externalPid }
 *   port        实例交互服务器监听的端口
 *   token       spawn 时注入的所有权令牌（被接管的外部实例为 ""）
 *   external    true 表示应答实例**不是**本插件启动的
 *   externalPid 被接管外部实例的 pid
 */

export let godot = null

/** 替换当前实例（唯一受支持的赋值入口）。 */
export function setGodot(next) {
  godot = next
}

/** 最近一次受管实例的退出诊断报告（godot_stop_project 之后仍可读取）。 */
export let lastExitReport = null

export function setLastExitReport(next) {
  lastExitReport = next
}

/** 读取当前实例（等价于直接 import godot，仅为可读性提供）。 */
export function getGodot() {
  return godot
}

/**
 * 引擎路径的写入通道：configEditor.edit -> profile patch（DSH 0.2 起的设置服务，0.3 仍在用）。
 * 是 live binding，工具层可直接读取判断；赋值只走下面的 setter。
 */
export let engineWriter = null

export function setEngineWriter(next) {
  engineWriter = next
}
