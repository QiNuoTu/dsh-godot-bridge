/**
 * godot-bridge — 自适应超时估算
 * ==============================
 * 默认超时不再是一刀切的 15s：eval 按代码规模/await/循环放宽，batch 按条目数放宽，
 * 测试计划按步骤数放宽；显式 timeout_ms 仍然优先。纯函数、零依赖，便于测试。
 */

export const BASE_TIMEOUT_MS = 15000

/** eval 片段越复杂/等待越多，给 socket 的默认余量越大（15s 起，最高 180s）。 */
export function estimateEvalTimeoutMs(code) {
  const src = String(code || '')
  const lines = src.split(/\r?\n/).length
  const awaits = (src.match(/\bawait\b/g) || []).length
  const loops = (src.match(/\b(?:for|while)\s+/g) || []).length
  const timers = (src.match(/\bcreate_timer\s*\(/g) || []).length
  let ms = BASE_TIMEOUT_MS
  ms += Math.min(12000, Math.max(0, lines - 1) * 150)
  ms += Math.min(30000, awaits * 3000)
  ms += Math.min(15000, loops * 1000)
  ms += Math.min(10000, timers * 2000)
  return Math.min(180000, Math.max(BASE_TIMEOUT_MS, ms))
}

/** 批量调用按条目数放宽（每条至少多留 1.5s，最高 180s）。 */
export function estimateBatchTimeoutMs(items) {
  const count = Array.isArray(items) ? items.length : Math.max(0, Number(items) || 0)
  return Math.min(180000, BASE_TIMEOUT_MS + count * 1500)
}

/** 测试计划按步骤数与显式 timeout_ms 放宽（小计划仍 50s，最高 600s）。 */
export function estimatePlanTimeoutMs(plan) {
  const p = plan && typeof plan === 'object' ? plan : {}
  const explicit = Number(p.timeout_ms)
  if (Number.isFinite(explicit) && explicit > 0) return Math.min(600000, Math.round(explicit))
  const steps = Array.isArray(p.steps) ? p.steps : []
  let ms = 30000
  for (const step of steps) {
    if (!step || typeof step !== 'object') continue
    ms += 2000
    const direct = Number(step.timeout_ms)
    if (Number.isFinite(direct) && direct > 0) ms += Math.min(120000, direct)
    const params = step.params && typeof step.params === 'object' ? step.params : null
    if (params) {
      const inner = Number(params.timeout_ms)
      if (Number.isFinite(inner) && inner > 0) ms += Math.min(60000, inner)
      if (step.command === 'screenshot') ms += 3000
      if (step.command === 'profile') ms += 10000
      if (step.command === 'eval' && typeof params.code === 'string') ms += Math.min(30000, Math.max(0, estimateEvalTimeoutMs(params.code) - BASE_TIMEOUT_MS))
      if (Number.isFinite(Number(params.frames))) ms += Math.min(60000, Math.max(0, Number(params.frames)) * 40)
    }
  }
  return Math.min(600000, Math.max(50000, ms))
}

/** 按命令类型选择默认超时；普通命令保持 15s 基线。 */
export function adaptiveTimeoutMs(command, params) {
  const p = params && typeof params === 'object' ? params : {}
  if (command === 'eval') return estimateEvalTimeoutMs(p.code)
  if (command === 'batch') return estimateBatchTimeoutMs(p.commands)
  return BASE_TIMEOUT_MS
}
