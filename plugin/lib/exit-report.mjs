/**
 * godot-bridge — 退出诊断报告
 * ============================
 * `godot_stop_project` 正常退出后自动生成的报告：错误/警告计数、退出阶段
 * 日志、泄漏对象与未释放资源（verbose 输出里带名字）、运行时长与平均帧率。
 *
 * 纯函数、零依赖：输入是进程 stdout/stderr 的原始文本 + 退出前快照，输出
 * 结构化报告。解析规则来自 Godot 4.8 实测输出：
 *   - `SCRIPT ERROR: ...` / `ERROR: ...` / `WARNING: ...`
 *   - 非 verbose 摘要：`WARNING: N ObjectDB instance(s) was/were leaked at exit`
 *     `ERROR: N resource(s) still in use at exit.`
 *   - verbose 明细：`Leaked instance: <Class>:<id> ...`
 *     `Resource still in use: res://path (Type)`
 * 泄漏摘要本身算进 leaked_objects / leaked_resource_count，不重复计进
 * warnings / engine_errors（避免同一件事报两遍）。
 */

/** 去掉 ANSI 颜色码（终端/CI 捕获时可能带）。 */
function stripAnsi(text) {
  return String(text || '').replace(/\u001b\[[0-9;]*[A-Za-z]/g, '')
}

/**
 * 解析 Godot 进程输出里的错误 / 警告 / 泄漏信息。
 *
 * @param {string} text stdout+stderr 合并文本
 * @returns {object}
 */
export function parseExitOutput(text) {
  const lines = stripAnsi(text).split(/\r?\n/)
  let scriptErrors = 0
  let engineErrors = 0
  let warnings = 0
  let leakedObjectsListed = 0
  let leakedObjectsSummary = 0
  let leakedResourcesSummary = 0
  const leakedResources = []
  const leakedResourceKeys = new Set()
  const leakedTypes = []
  const scriptSamples = []
  const engineSamples = []
  const warningSamples = []

  const objectLeakSummary = /^(?:USER )?(?:WARNING|ERROR):\s+(\d+)\s+ObjectDB instances?\s+(?:was|were)\s+leaked at exit/i
  const resourceLeakSummary = /^(?:USER )?(?:WARNING|ERROR):\s+(\d+)\s+resources?\s+(?:is|are|was|were)?\s*still in use at exit/i
  const resourceLeakLine = /^Resource still in use:\s*(.+?)(?:\s+\(([^()]*)\))?\s*$/

  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i]
    const line = raw.trimEnd()
    if (line.trim() === '') continue

    const objSummary = line.match(objectLeakSummary)
    if (objSummary) {
      leakedObjectsSummary = Math.max(leakedObjectsSummary, Number(objSummary[1]) || 0)
      continue
    }
    const resSummary = line.match(resourceLeakSummary)
    if (resSummary) {
      leakedResourcesSummary = Math.max(leakedResourcesSummary, Number(resSummary[1]) || 0)
      continue
    }
    const leakedInstance = line.match(/^Leaked instance:\s*(.+)$/)
    if (leakedInstance) {
      leakedObjectsListed++
      const body = leakedInstance[1].trim()
      const typeMatch = /^([A-Za-z0-9_@]+):/.exec(body)
      const typeName = typeMatch ? typeMatch[1] : body.split(/\s+/)[0]
      if (typeName && !leakedTypes.includes(typeName)) leakedTypes.push(typeName)
      continue
    }
    const resourceLine = line.match(resourceLeakLine)
    if (resourceLine) {
      const path = resourceLine[1].trim()
      const type = resourceLine[2] ? resourceLine[2].trim() : ''
      if (!leakedResourceKeys.has(path)) {
        leakedResourceKeys.add(path)
        leakedResources.push({ path, type })
      }
      continue
    }
    if (/^Orphan StringName:/.test(line)) continue
    if (/^StringName:\s+\d+\s+unclaimed/.test(line)) continue

    if (/^(?:USER )?SCRIPT ERROR:/.test(line)) {
      scriptErrors++
      if (scriptSamples.length < 5) scriptSamples.push(line.trim().slice(0, 300))
      continue
    }
    if (/^(?:USER )?ERROR:/.test(line)) {
      engineErrors++
      if (engineSamples.length < 5) engineSamples.push(line.trim().slice(0, 300))
      continue
    }
    if (/^(?:USER )?WARNING:/.test(line)) {
      warnings++
      if (warningSamples.length < 5) warningSamples.push(line.trim().slice(0, 300))
      continue
    }
  }

  const leakedObjects = Math.max(leakedObjectsListed, leakedObjectsSummary)
  const leakedResourceCount = Math.max(leakedResources.length, leakedResourcesSummary)
  return {
    script_errors: scriptErrors,
    engine_errors: engineErrors,
    warnings: warnings,
    leaked_objects: leakedObjects,
    leaked_instance_types: leakedTypes.sort(),
    leaked_resources: leakedResources,
    leaked_resource_count: leakedResourceCount,
    script_error_samples: scriptSamples,
    engine_error_samples: engineSamples,
    warning_samples: warningSamples,
  }
}

/** 四舍五入到 digits 位（避免浮点尾数）。 */
function round(value, digits) {
  const n = Number(value)
  if (!Number.isFinite(n)) return null
  const p = 10 ** digits
  return Math.round(n * p) / p
}

/**
 * 组装退出报告。
 *
 * @param {object} input
 *   output          整个进程生命周期的 stdout+stderr 文本
 *   exitPhaseOutput 发出退出请求之后新增的输出（退出阶段日志）
 *   snapshot        quit 回执里的退出前快照（可为 null）
 *   exitCode        进程退出码（可为 null）
 *   exitMethod      'graceful' | 'forced' | 'exited' | 'crashed'
 *   exitDetail      人类可读说明
 *   startedAt/endedAt epoch ms（可为 null）
 *   pid / projectPath 可选
 * @returns {object}
 */
export function buildExitReport(input) {
  const data = input || {}
  const parsed = parseExitOutput(data.output || '')
  const snapshot = data.snapshot && typeof data.snapshot === 'object' ? data.snapshot : null
  const exitCode = Number.isFinite(data.exitCode) ? data.exitCode : null
  const exitMethod = typeof data.exitMethod === 'string' ? data.exitMethod : 'exited'

  let runtimeSeconds = null
  if (snapshot && Number.isFinite(Number(snapshot.runtime_seconds))) {
    runtimeSeconds = round(Number(snapshot.runtime_seconds), 2)
  } else if (Number.isFinite(data.startedAt) && Number.isFinite(data.endedAt) && data.endedAt >= data.startedAt) {
    runtimeSeconds = round((data.endedAt - data.startedAt) / 1000, 2)
  }
  const frames = snapshot && Number.isFinite(Number(snapshot.frames)) ? Math.round(Number(snapshot.frames)) : null
  const avgFps = snapshot && Number.isFinite(Number(snapshot.avg_fps)) ? round(Number(snapshot.avg_fps), 1) : null
  const orphanNodes = snapshot && Number.isFinite(Number(snapshot.orphan_nodes)) ? Math.round(Number(snapshot.orphan_nodes)) : null

  const cleanShutdown = (exitCode === 0 || exitCode === null)
    && exitMethod !== 'crashed'
    && parsed.leaked_objects === 0
    && parsed.leaked_resource_count === 0

  const report = {
    exit_method: exitMethod,
    exit_detail: typeof data.exitDetail === 'string' ? data.exitDetail : '',
    exit_code: exitCode,
    runtime_seconds: runtimeSeconds,
    frames: frames,
    avg_fps: avgFps,
    script_errors: parsed.script_errors,
    engine_errors: parsed.engine_errors,
    warnings: parsed.warnings,
    orphan_nodes: orphanNodes,
    leaked_objects: parsed.leaked_objects,
    leaked_resources: parsed.leaked_resources,
    leaked_resource_count: parsed.leaked_resource_count,
    clean_shutdown: cleanShutdown,
  }
  if (Number.isFinite(data.pid)) report.pid = data.pid
  if (typeof data.projectPath === 'string' && data.projectPath.length > 0) report.project_path = data.projectPath
  if (parsed.leaked_instance_types.length > 0) report.leaked_instance_types = parsed.leaked_instance_types
  if (parsed.script_error_samples.length > 0) report.script_error_samples = parsed.script_error_samples
  if (parsed.engine_error_samples.length > 0) report.engine_error_samples = parsed.engine_error_samples

  const phaseText = typeof data.exitPhaseOutput === 'string' ? data.exitPhaseOutput : ''
  if (phaseText.trim() !== '') {
    const phase = parseExitOutput(phaseText)
    report.exit_phase = {
      script_errors: phase.script_errors,
      engine_errors: phase.engine_errors,
      warnings: phase.warnings,
      leaked_objects: phase.leaked_objects,
      leaked_resources: phase.leaked_resources,
      leaked_resource_count: phase.leaked_resource_count,
    }
    if (phase.script_error_samples.length > 0) report.exit_phase.script_error_samples = phase.script_error_samples
    if (phase.engine_error_samples.length > 0) report.exit_phase.engine_error_samples = phase.engine_error_samples
    const trimmedPhase = phaseText.trim()
    // verbose 模式下退出阶段会被 Vulkan/驱动拆除日志刷屏；头部保留游戏清理
    // 标记，尾部保留最后输出，两者合起来仍是有界的退出日志摘录。
    report.exit_log_head = trimmedPhase.slice(0, 1200)
    report.exit_log_tail = trimmedPhase.slice(-800)
  }

  const hints = []
  if (parsed.leaked_objects > 0 || parsed.leaked_resource_count > 0) {
    hints.push('Godot reported leaked objects/resources at exit (exit code can still be 0). Launch with godot_run_project(verbose:true) to list leaked instances/resources; release nodes with queue_free() and autoload-held resources/audio while handling NOTIFICATION_WM_CLOSE_REQUEST, then stop with godot_stop_project so the game cleans up before exiting.')
  }
  if (exitMethod === 'forced') {
    hints.push('The game did not exit within grace_ms after the graceful close request and was terminated. Check exit_log_tail / godot_get_debug_output to see whether it was busy or ignoring the close request, or raise godot_stop_project(grace_ms).')
  }
  if (parsed.script_errors > 0 || parsed.engine_errors > 0) {
    hints.push('Errors were captured during the run; see script_error_samples / engine_error_samples here and godot_get_debug_output for the full log.')
  }
  if (hints.length > 0) report.hint = hints.join(' ')
  return report
}
