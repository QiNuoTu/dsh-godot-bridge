// 测试计划执行器：从 codex-godot-bridge plans.mjs 移植并接入 dsh-godot-bridge 的
// 运行时钩子（hooks），支持计划文件、参数/块模板、dry_run、断言、视觉阈值、
// 失败取证、重启存档回归、产物与 report.json。
import { compileSchema, schemaErrorsText } from './schema-validator.mjs'
import { readFile, stat, mkdir, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { randomUUID } from 'node:crypto'
import { checkNumbers, parseExact } from './numbers.mjs'
import { expandSteps } from './templates.mjs'
import { assertValue, checkAssertion } from './assertions.mjs'
import { contextOptions, baseline, collectContext, shortenContext } from './failure-context.mjs'
import { checkAction, planFields, conditionFields } from './plan-actions.mjs'
import { failed } from './output.mjs'
import { inside, relativeResource } from './workspace-paths.mjs'
import { estimatePlanTimeoutMs } from './timeouts.mjs'

const ajv = { compile: compileSchema, errorsText: (errors, opts) => schemaErrorsText({ errors }, opts?.dataVar || 'plan') }
const object = (properties, required = []) => ({ type: 'object', properties, required, additionalProperties: false })
const nameSchema = { type: 'string', pattern: '^[a-zA-Z][a-zA-Z0-9_]{0,47}$' }
const assertion = {
  ...conditionFields,
  from: nameSchema,
  from_path: { anyOf: [{ type: 'string', minLength: 1 }, { type: 'array', minItems: 1, maxItems: 32 }] },
  eval: { type: 'string', minLength: 1, maxLength: 65536 },
  op: { type: 'string', enum: [...conditionFields.op.enum, 'delta', 'increased', 'decreased'] },
}
delete assertion.token
const validAssertion = ajv.compile(object(assertion))
const region = { type: 'object', additionalProperties: false, required: ['x', 'y', 'width', 'height'], properties: {
  x: { type: 'integer', minimum: 0, maximum: 16384 }, y: { type: 'integer', minimum: 0, maximum: 16384 },
  width: { type: 'integer', minimum: 1, maximum: 16384 }, height: { type: 'integer', minimum: 1, maximum: 16384 },
} }
const int = (minimum, maximum) => ({ type: 'integer', minimum, maximum })
const visual = object({
  baseline: { type: 'string', minLength: 1 }, from: nameSchema, region,
  pixel_tolerance: int(0, 255),
  max_changed_ratio: { type: 'number', minimum: 0, maximum: 1 },
  max_mean_delta: { type: 'number', minimum: 0, maximum: 255 },
  max_channel_delta: int(0, 255),
})
const restart = { anyOf: [{ const: true }, object({
  scene: { type: 'string', minLength: 1 },
  game_args: { type: 'array', items: { type: 'string' } },
  user_args: { type: 'array', items: { type: 'string' } },
  user_data: { type: 'string', enum: ['session', 'fresh', 'shared'] },
})] }
const validPlan = ajv.compile(object(planFields, ['steps']))
const validStep = ajv.compile(object({
  visual, restart,
  command: { type: 'string', minLength: 1 },
  params: { type: 'object' },
  assert: { type: 'object' },
  validate_script: { type: 'string', minLength: 1 },
  as: nameSchema,
  label: { type: 'string', maxLength: 120 },
}))
const validFailContext = ajv.compile({ anyOf: [planFields.failure_context.anyOf[0], planFields.failure_context.anyOf[1]] })

const jsonPath = (workspace, p) => {
  if (!/\.json$/i.test(String(p))) throw new Error('Expected a workspace .json path')
  return inside(workspace, p)
}
const preview = (data, cap = 420) => {
  const text = JSON.stringify(data)
  return text?.length > cap ? { preview: text.slice(0, cap), truncated: true } : data
}
async function writeJson(file, data) {
  await mkdir(path.dirname(file), { recursive: true })
  await writeFile(file, JSON.stringify(data, null, 2) + '\n')
}

async function prepare(hooks, p, projectArg) {
  let plan = structuredClone(p)
  if (p.plan_path) {
    if (p.steps) throw new Error('Choose steps or plan_path')
    const file = jsonPath(hooks.workspace, p.plan_path)
    if ((await stat(file)).size > 256 * 1024) throw new Error('Test plan exceeds 256 KiB')
    const source = parseExact((await readFile(file, 'utf8')).replace(/^\uFEFF/, ''))
    if (!source || typeof source !== 'object' || Array.isArray(source)) throw new Error('Expected a test plan object')
    if (Object.hasOwn(source, 'dry_run')) throw new Error('dry_run is a call option only. Remove it from the plan file.')
    if (source.plan_path || source.save_plan) throw new Error('Nested or self-writing test plans are not allowed')
    plan = { ...source, ...p }
    if (source.parameters && p.parameters) plan.parameters = { ...source.parameters, ...p.parameters }
    delete plan.plan_path
  }
  checkNumbers(plan)
  if (!validPlan(plan)) throw new Error(ajv.errorsText(validPlan.errors))
  if (plan.launch !== undefined && (typeof plan.launch !== 'object' || plan.launch === null || Array.isArray(plan.launch))) {
    throw new Error('launch must be an object')
  }
  if (plan.launch?.godot_path || plan.launch?.project_path) throw new Error('Select the engine and project outside the saved plan.')
  if (plan.launch && Object.keys(plan.launch).length === 0) delete plan.launch
  if (plan.failure_context !== undefined && !validFailContext(plan.failure_context)) {
    throw new Error(ajv.errorsText(validFailContext.errors, { dataVar: 'failure_context' }))
  }
  const id = randomUUID().slice(0, 12)
  const dir = inside(hooks.workspace, plan.artifacts_dir ?? '.godottcp/reports/' + id)
  const reportFile = jsonPath(hooks.workspace, plan.report_path ?? path.join(dir, 'report.json'))
  for (const input of [p.plan_path, p.save_plan]) {
    if (input && path.relative(reportFile, jsonPath(hooks.workspace, input)) === '') throw new Error('Report would overwrite the test plan')
  }
  const context = contextOptions({}, plan.failure_context)
  const steps = structuredClone(expandSteps(plan))
  const variables = new Set()
  let restarts = 0
  for (const [i, step] of steps.entries()) {
    try {
      if (!validStep(step)) throw new Error(ajv.errorsText(validStep.errors))
      if ([step.command, step.assert, step.validate_script, step.visual, step.restart].filter(Boolean).length !== 1) {
        throw new Error('Choose one command, assert, visual, restart or validate_script')
      }
      if (step.command) {
        if (['test', 'batch'].includes(step.command)) throw new Error('Use a flat array of steps instead of nested tests or batches')
        if (step.command === 'clip' && step.params?.action === 'save' && step.params.save_path === undefined) {
          step.params.save_path = path.join(dir, 'clip-' + id + '-' + (i + 1) + '.avi')
        }
        checkAction(null, structuredClone(step), false, true)
        if (step.params?.token?.startsWith?.('$') && !variables.has(step.params.token.slice(1))) {
          throw new Error('Unknown token variable')
        }
      } else {
        if (step.params) throw new Error('params belongs to a command step')
        if (step.validate_script) relativeResource(step.validate_script)
        else if (step.restart) {
          if (++restarts > 6) throw new Error('At most 6 restarts per test')
          for (const key of ['game_args', 'user_args']) {
            if (Array.isArray(step.restart[key]) && step.restart[key].join(' ').length > 12000) throw new Error(key + ' exceeds 12000 characters')
          }
          const resource = step.restart.scene ? relativeResource(step.restart.scene) : ''
          if (resource && !/\.(?:tscn|scn)$/i.test(resource)) throw new Error('Expected an existing scene to restart')
          if (resource && !plan.dry_run) {
            const folder = await hooks.resolveProjectPath(projectArg ?? hooks.getCurrent()?.project ?? '.')
            if (!(await stat(inside(folder, resource))).isFile()) throw new Error('Expected an existing scene to restart')
          }
        } else if (step.visual) {
          const v = step.visual
          if (!!v.from === !!v.baseline) throw new Error('Choose visual.baseline or visual.from')
          if (v.from && !variables.has(v.from)) throw new Error('Unknown baseline ' + v.from)
          if (v.baseline) checkAction(null, { command: 'screenshot', params: { compare_to: v.baseline } }, false, true)
        } else {
          const a = step.assert
          if (!validAssertion(a)) throw new Error(ajv.errorsText(validAssertion.errors))
          checkAssertion(a, variables)
        }
      }
      if (step.as) {
        if (variables.has(step.as)) throw new Error('Repeated variable ' + step.as)
        variables.add(step.as)
      }
    } catch (error) {
      throw new Error('Step ' + (i + 1) + ': ' + (error && error.message ? error.message : String(error)))
    }
  }
  if (plan.save_plan) {
    if (p.plan_path && path.relative(jsonPath(hooks.workspace, p.plan_path), jsonPath(hooks.workspace, plan.save_plan)) === '') {
      throw new Error('save_plan would overwrite the input plan. Choose a new file.')
    }
    const { save_plan, dry_run, ...body } = plan
    if (Buffer.byteLength(JSON.stringify(body, null, 2)) >= 256 * 1024) throw new Error('Saved plan would exceed the 256 KiB replay limit')
    const dest = jsonPath(hooks.workspace, save_plan)
    if (!dry_run) await writeJson(dest, body)
  }
  return { plan: { ...plan, steps }, id, dir, reportFile, context }
}

function saved(r) {
  for (const k of ['value', 'token', 'result', 'args']) if (Object.hasOwn(r, k)) return r[k]
  return r
}

async function visualCheck(v, variables, file, cmd, failedFn) {
  const previous = variables.get(v.from)
  const reference = v.baseline ?? previous?.resolved_path ?? previous?.path
  if (!reference) throw new Error('visual.from requires a previous single image or sheet with a path')
  const shot = await cmd('screenshot', {
    save_path: file, return_image: false, compare_to: reference, region: v.region, pixel_tolerance: v.pixel_tolerance,
  })
  if (failedFn(shot)) return shot
  const c = shot.comparison
  if (!c) { shot.success = false; shot.error = 'Screenshot comparison returned no comparison data'; return shot }
  const limits = { changed_ratio: v.max_changed_ratio, mean_channel_delta: v.max_mean_delta, max_channel_delta: v.max_channel_delta }
  if (Object.values(limits).every(x => x == null)) limits.changed_ratio = 0
  const over = Object.keys(limits).filter(k => limits[k] != null && c[k] > limits[k])
  if (over.length) {
    shot.success = false
    shot.error = 'Visual threshold exceeded: ' + over.join(', ')
  }
  return shot
}

function compact(r) {
  const values = {}
  for (const key of ['value', 'before', 'result', 'count', 'probes', 'path', 'comparison', 'matched', 'received', 'args', 'fps_effective', 'slow_frames',
    'valid', 'errors', 'clicked', 'snapshot', 'diff', 'elapsed_ms', 'frames', 'frame_type', 'error', 'runtime_error', 'timed_out', 'parse_error',
    'runtime_errors', 'warnings', 'warning', 'error_line_in_your_code', 'signal_name', 'pause_on_emit', 'interrupted', 'requested_frames',
    'requested_count', 'delta', 'paused', 'frozen', 'watch', 'changed', 'restored', 'changes', 'trigger_index', 'state', 'pre_frames',
    'post_frames', 'discarded_frames', 'peak_capture', 'mean_capture_us', 'width', 'height', 'fps', 'event_count', 'events_dropped', 'released', 'partial']) {
    if (r[key] !== undefined && !(key === 'frames' && Array.isArray(r.frames))) {
      values[key] = key === 'path' ? r[key] : preview(r[key])
    }
  }
  if (Array.isArray(r.frames) && !r.path && r.frames.length) {
    values.first_path = r.frames[0].resolved_path || r.frames[0].path
    values.last_path = r.frames[r.frames.length - 1].resolved_path || r.frames[r.frames.length - 1].path
  }
  if (r.control?.path) values.control = r.control.path
  return values
}

function actionName(step) {
  return step.command ?? (step.assert ? 'assert' : step.restart ? 'restart' : step.visual ? 'visual' : 'validate_script')
}

function previewPlan(p) {
  const actions = new Map()
  let needsEval = false, needsRendering = !!p.launch?.movie
  for (const step of p.steps) {
    const name = actionName(step)
    actions.set(name, (actions.get(name) ?? 0) + 1)
    if (name === 'eval' || step.assert?.eval) needsEval = true
    if (name === 'screenshot' || name === 'visual' || (name === 'clip' && step.params?.action === 'arm')) needsRendering = true
  }
  const warnings = []
  if (p.launch?.headless && needsRendering) warnings.push('This plan requests rendering in headless mode.')
  if (p.launch?.debug && needsEval) warnings.push('This plan uses eval with debug mode enabled.')
  return { success: true, dry_run: true, validated_steps: p.steps.length, executed_steps: 0, actions: Object.fromEntries(actions),
    requires_rendering: needsRendering, requires_eval: needsEval, ...(warnings.length && { warnings }),
    scope: 'Static plan checks only. Game files, engine-side arguments, code and outcomes remain unverified.' }
}

function countsFromExitReport(rep) {
  if (!rep) return { errors: 0, leaks: 0, warnings: 0 }
  return {
    errors: Number(rep.script_errors || 0) + Number(rep.engine_errors || 0),
    leaks: Number(rep.leaked_objects || 0) + Number(rep.leaked_resource_count || 0),
    warnings: Number(rep.warnings || 0),
  }
}

export async function runPlan(hooks, params, options = {}) {
  if (params && typeof params === 'object' && params.dry_run && options.projectPath) {
    await hooks.resolveProjectPath(options.projectPath)
  }
  const { plan: p, id, dir, reportFile, context } = await prepare(hooks, params, options.projectPath)
  if (params.dry_run || p.dry_run) return previewPlan(p)
  const budget = p.timeout_ms ?? options.timeout_ms ?? estimatePlanTimeoutMs(p)
  const timeout = AbortSignal.timeout(budget)
  const control = options.signal ? AbortSignal.any([options.signal, timeout]) : timeout
  const report = { success: true, run_id: id, passed: 0, total: p.steps.length, steps: [], report_path: reportFile }
  const variables = new Map()
  let variableBytes = 0
  const original = hooks.getCurrent()
  const start = Date.now()
  let owned = null
  let initial = { errors: 0, leaks: 0 }
  let failureCaptured = false
  let sampling = false
  let armed = false
  let beforeTree
  let priorErrors = 0, priorLeaks = 0
  let retained = false
  let lastCounts = { errors: 0, leaks: 0, warnings: 0 }

  const cmd = async (command, params) => {
    const ps = { ...params }
    const remaining = Math.max(100, budget - (Date.now() - start) - 100)
    if (command === 'wait_for') ps.timeout_ms = Math.min(ps.timeout_ms ?? 3000, remaining)
    if (command === 'clip' && ps.action === 'arm') ps.timeout_ms = Math.max(100, Math.min(ps.timeout_ms ?? 15000, remaining))
    if (command === 'clip' && ps.action === 'save') ps.wait_ms = Math.min(ps.wait_ms ?? 3000, remaining)
    if (command === 'profile' && (!ps.action || ps.action === 'sample')) ps.timeout_ms = Math.max(100, Math.min(ps.timeout_ms ?? 50000, remaining))
    if (command === 'screenshot') return (await hooks.screenshot(ps, ps.timeout_ms ?? remaining, control)) || { error: 'screenshot failed' }
    return (await hooks.command(command, ps, remaining, control)) || { error: 'command returned no response: ' + command }
  }

  const launchGame = async (args) => {
    const res = await hooks.launch(args, control)
    if (!res || res.error || res.success === false || res.game_ready === false) return res || { error: 'launch failed' }
    return res
  }

  const restartGame = async overrides => {
    if (sampling) throw new Error('Stop profiling before a restart')
    if (armed) throw new Error('Save or cancel the clip before a restart')
    const baseArgs = owned.launchArgs || {}
    const next = { ...baseArgs, project_path: owned.project, restart: false }
    if (overrides === true) {
      // keep args
    } else {
      if (overrides.user_data) delete next.user_data_dir
      for (const [k, v] of Object.entries(overrides)) {
        if (k === 'game_args') next.user_args = v
        else next[k] = v
      }
    }
    const limit = Math.max(50, Math.min(3500, budget - (Date.now() - start)))
    const end = await hooks.stop({ mode: 'request', timeout_ms: limit, force_on_timeout: false }, control)
    if (!end || !end.stopped) {
      retained = hooks.getCurrent()?.pid === owned.pid
      throw new Error((end && end.error) || 'Previous run could not be closed for a save test')
    }
    const counts = end.diagnostics?.counts || countsFromExitReport(end.exit_report)
    const errors = counts.errors - initial.errors
    const leaks = counts.leaks - initial.leaks
    report.previous_runs ??= []
    report.previous_runs.push({ pid: owned.pid, method: end.exit_method, code: end.exit_code, errors, leaks, diagnostics: end.diagnostics })
    priorErrors += Math.max(0, errors)
    priorLeaks += Math.max(0, leaks)
    initial = { errors: 0, leaks: 0 }
    owned = null
    if (end.exit_code !== 0 || !['graceful', 'close_request'].includes(end.exit_method) || end.acknowledged === false) {
      throw new Error('Expected a clean close request before restart')
    }
    if (p.fail_on_errors !== false && (errors || leaks)) throw new Error('Engine reported errors or leaks before restart')
    const nextRun = await launchGame(next)
    if (nextRun.error || nextRun.success === false) {
      report.startup_error = preview(nextRun, 1200)
      throw new Error(nextRun.error || 'Restart failed')
    }
    owned = hooks.getCurrent()
    if (!owned) throw new Error('Game exited after restart')
    beforeTree = await baseline(context, cmd)
    report.pid = owned.pid
    return { success: true, pid: owned.pid, scene: next.scene }
  }

  const snapshot = async () => {
    if (failureCaptured || !owned || hooks.getCurrent()?.pid !== owned.pid) return
    failureCaptured = true
    if (context) {
      const cap = AbortSignal.timeout(3500)
      const cleanup = options.signal ? AbortSignal.any([options.signal, cap]) : cap
      try {
        report.failure_context = await collectContext(context, beforeTree, (command, ps) => {
          const remaining = Math.max(150, Math.min(3500, budget - (Date.now() - start) - 100))
          if (command === 'screenshot') return hooks.screenshot(ps, remaining, cleanup)
          return hooks.command(command, ps, remaining, cleanup)
        })
      } catch (e) { report.context_error = e.message }
    }
    if (owned.headless || p.screenshot_on_failure === false) return
    try {
      const limit = AbortSignal.timeout(3500)
      const shot = await hooks.screenshot({ save_path: path.join(dir, 'failure.png'), max_width: 960, return_image: false },
        Math.max(150, Math.min(3500, budget - (Date.now() - start) - 100)), options.signal ? AbortSignal.any([options.signal, limit]) : limit)
      if (shot && shot.success) report.failure_capture = shot
      else report.capture_error = (shot && shot.error) || 'failure screenshot failed'
    } catch (e) { report.capture_error = e.message }
  }

  try {
    if (p.launch || !original) {
      const project = options.projectPath ?? original?.project ?? '.'
      const launch = await launchGame({ ...p.launch, project_path: project })
      if (launch.error || launch.success === false || launch.game_ready === false) {
        report.startup_error = preview(launch, 1200)
        throw new Error(launch.error || 'Launch failed')
      }
    }
    owned = hooks.getCurrent()
    if (!owned) throw new Error('Game exited before the test started')
    report.pid = owned.pid
    if (original && original.pid === owned.pid) {
      initial = hooks.diagnosticsCounts ? hooks.diagnosticsCounts() : { errors: 0, leaks: 0 }
    } else {
      initial = { errors: 0, leaks: 0 }
    }
    beforeTree = await baseline(context, cmd)
    for (const [index, step] of p.steps.entries()) {
      control.throwIfAborted()
      if (hooks.getCurrent()?.pid !== owned.pid) throw new Error('Game exited before step ' + (index + 1))
      const stamp = Date.now()
      const row = { step: index + 1, action: actionName(step) }
      if (step.label) row.label = step.label
      report.steps.push(row)
      try {
        let r
        if (step.validate_script) {
          r = await hooks.validateScript({ script_path: step.validate_script, project_path: owned.project }, control)
        } else if (step.restart) {
          r = await restartGame(step.restart)
          row.pid = r.pid
        } else if (step.visual) {
          r = await visualCheck(step.visual, variables, path.join(dir, 'step-' + (index + 1) + '.png'), cmd, failed)
          if (failed(r)) row.expected = preview(step.visual)
        } else if (step.assert) {
          r = await assertValue(step.assert, variables, cmd, failed)
          if (failed(r)) row.expected = preview(step.assert)
        } else {
          const ps = { ...step.params }
          if (step.command === 'screenshot') {
            ps.save_path ??= path.join(dir, 'step-' + (index + 1) + '.png')
            ps.return_image = false
          }
          if (step.command === 'profile' && ['sample', 'stop'].includes(ps.action ?? 'sample')) {
            ps.save_path ??= path.join(dir, 'profile-' + id + '-' + (index + 1) + '.json')
          }
          if (step.command === 'wait_for' && ps.token?.startsWith?.('$')) ps.token = variables.get(ps.token.slice(1))
          r = await cmd(step.command, ps)
          if (step.command === 'clip' && r.success && ['arm', 'cancel', 'save'].includes(ps.action)) armed = ps.action === 'arm'
          if (step.command === 'profile' && r.success && ['start', 'stop'].includes(ps.action)) sampling = ps.action === 'start'
        }
        if (r && r.timed_out) report.timed_out = true
        row.details = compact(r)
        if (r && r.path && (step.command === 'profile' || step.command === 'clip')) {
          report.artifacts ??= []
          report.artifacts.push({ step: row.step, command: step.command, path: r.path })
        }
        if (step.command === 'screenshot' || step.visual) {
          const files = (r && r.frames) ?? [r]
          row.captures = files.map(({ path: pth, resolved_path, frame, physics_frame, elapsed_ms, width, height }) =>
            ({ path: resolved_path || pth, frame, physics_frame, elapsed_ms, width, height })).filter(f => f.path)
        }
        if (failed(r)) throw new Error((r && (r.error || r.runtime_error?.message || r.runtime_error)) || 'Step failed')
        if (step.as) {
          const value = saved(r)
          const size = Buffer.byteLength(JSON.stringify(value) ?? '')
          variableBytes += size
          if (size > 1024 * 1024 || variableBytes > 8 * 1024 * 1024) throw new Error('Saved test values exceed 1 MiB per variable or 8 MiB in total. Select a smaller result.')
          variables.set(step.as, value)
        }
        row.success = true
        report.passed++
      } catch (e) {
        report.failed_step = row.step
        row.success = false
        row.error = String(e && e.message ? e.message : e).slice(0, 500)
        throw e
      } finally { row.duration_ms = Date.now() - stamp }
    }
    const currentCounts = hooks.diagnosticsCounts ? hooks.diagnosticsCounts() : { errors: 0, leaks: 0 }
    lastCounts = currentCounts
    if (p.fail_on_errors !== false && (currentCounts.errors > initial.errors || currentCounts.leaks > initial.leaks)) {
      throw new Error('Engine reported errors or leaks during the test')
    }
  } catch (e) {
    report.success = false
    if (timeout.aborted) report.timed_out = true
    report.error = timeout.aborted ? 'Test exceeded its time budget' : String(e && e.message ? e.message : e).slice(0, 600)
    await snapshot()
  } finally {
    if (owned && armed && hooks.getCurrent()?.pid === owned.pid) {
      try {
        const canceled = await hooks.command('clip', { action: 'cancel' }, 4000, options.signal || control)
        if (!canceled || !canceled.success) report.clip_warning = (canceled && canceled.error) || 'clip cancel failed'
        else report.clip_canceled = true
      } catch (err) { report.clip_warning = err.message }
    }
    if (owned && sampling && hooks.getCurrent()?.pid === owned.pid) {
      try { await hooks.command('profile', { action: 'stop' }, 5000, options.signal || control) } catch {}
    }
    if (retained) report.game_retained = true
    const stillCurrent = hooks.getCurrent()
    const shouldStop = !retained && owned && (!stillCurrent || (stillCurrent.pid === owned.pid && (p.stop ?? (original ? original.pid !== owned.pid : true))))
    if (shouldStop) {
      const end = await hooks.stop({ mode: 'request', timeout_ms: 4000 }, options.signal)
      lastCounts = end.diagnostics?.counts || countsFromExitReport(end.exit_report)
      report.exit = { method: end.exit_method, code: end.exit_code, healthy: end.healthy ?? (end.exit_report ? end.exit_report.clean_shutdown : undefined) }
      if (end.timed_out || end.exit_code !== 0) {
        report.success = false
        report.error ??= 'Test game did not shut down cleanly'
      }
    } else if (stillCurrent && owned && stillCurrent.pid === owned.pid) {
      lastCounts = hooks.diagnosticsCounts ? hooks.diagnosticsCounts() : lastCounts
    }
    report.new_errors = priorErrors + Math.max(0, (lastCounts.errors || 0) - (initial.errors || 0))
    report.new_leaks = priorLeaks + Math.max(0, (lastCounts.leaks || 0) - (initial.leaks || 0))
    if (p.fail_on_errors !== false && (report.new_errors || report.new_leaks)) {
      report.success = false
      report.error ??= 'Engine reported errors or leaks during shutdown'
    }
    report.diagnostics = { counts: { ...lastCounts } }
    report.duration_ms = Date.now() - start
  }
  await writeJson(reportFile, report)
  if (report.failure_context) report.failure_context = shortenContext(report.failure_context)
  for (const run of report.previous_runs ?? []) {
    if (run.diagnostics?.counts && (run.diagnostics.counts.errors || run.diagnostics.counts.leaks || run.diagnostics.counts.warnings)) {
      run.diagnostics = { counts: run.diagnostics.counts, issues: (run.diagnostics.issues || []).slice(0, 3) }
    } else delete run.diagnostics
  }
  for (const step of report.steps) delete step.captures
  if (report.steps.length > 12) {
    report.steps = [...report.steps.slice(0, 3), ...report.steps.slice(-5)]
    report.omitted_steps = report.passed + Number(!!report.failed_step) - report.steps.length
  }
  return report
}
