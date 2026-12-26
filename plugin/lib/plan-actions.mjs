// 测试计划用到的动作/条件校验（移植并适配自 codex-godot-bridge actions.mjs）。
// 只负责计划与断言的预检；运行期仍由游戏内服务端做最终校验。
import { compileSchema, schemaErrorsText } from './schema-validator.mjs'
import { fields as pathFields } from './fields.mjs'
import { numeric, order } from './numbers.mjs'
import { COMMANDS } from './constants.mjs'

export const selectorPath = { anyOf: [
  { type: 'string', minLength: 1 },
  { type: 'array', items: { anyOf: [{ type: 'string' }, { type: 'integer', minimum: 0, maximum: 10000000 }] }, minItems: 1, maxItems: 32 },
] }
const bound = { anyOf: [{ type: 'number' }, { type: 'string', pattern: '^-?[0-9]{1,19}$' }] }
const text = { type: 'string', minLength: 1 }
const bool = { type: 'boolean' }
const int = (minimum, maximum) => ({ type: 'integer', minimum, maximum })
const choice = (...values) => ({ type: 'string', enum: values })
const clock = choice('render', 'physics')
const unit = { type: 'number', minimum: 0, exclusiveMaximum: 1 }

export const watchList = { type: 'array', minItems: 1, maxItems: 24, items: {
  type: 'object', properties: { node_path: text, property: text }, required: ['node_path', 'property'], additionalProperties: false,
} }
const scopeFields = {
  root_path: text,
  node_paths: { type: 'array', items: text, minItems: 1, maxItems: 32, uniqueItems: true },
  particles: bool, tweens: bool,
}
export const freezeFields = { type: 'object', properties: scopeFields, additionalProperties: false }
export const conditionFields = {
  freeze: freezeFields,
  node_path: text, property: text, exists: bool,
  op: choice('eq', 'ne', 'gt', 'gte', 'lt', 'lte', 'between', 'contains', 'changed', 'approx'),
  value: {}, min: bound, max: bound, path: selectorPath,
  tolerance: { type: 'number', minimum: 0 }, relative_tolerance: { type: 'number', minimum: 0 },
  stable_frames: int(1, 600), timeout_ms: int(1, 105000), frame_type: clock,
  pause_on_match: bool, token: text,
}

function validateScope(p) {
  if (p.root_path && p.node_paths) throw new Error('Select root_path or node_paths')
  if (p.tweens && p.root_path !== '/root') throw new Error('tweens:true requires explicit root_path:/root')
}

export function validateCondition(p) {
  if (p.path) pathFields(p.path)
  if (p.freeze) {
    if (!p.pause_on_match || p.token) throw new Error('Set freeze on await_signal or use a node condition with pause_on_match:true')
    validateScope(p.freeze)
  }
  if (p.token) {
    if (Object.keys(p).some(k => !['token', 'timeout_ms', 'pause_on_match', 'frame_type'].includes(k))) {
      throw new Error('Use a token or a node condition separately')
    }
    return
  }
  if (!p.node_path) throw new Error('wait_for needs node_path or an await_signal token')
  if (!p.property) {
    if (p.op || p.path || Object.hasOwn(p, 'value') || p.min != null || p.max != null || p.tolerance != null || p.relative_tolerance != null) {
      throw new Error('A property comparison requires property')
    }
    return
  }
  if (p.exists !== undefined) throw new Error('exists checks a node without a property')
  if (p.op === 'between') {
    if (!numeric(p.min) || !numeric(p.max) || order(p.min, p.max) > 0) throw new Error('between requires min <= max')
  } else if (p.op !== 'changed' && !Object.hasOwn(p, 'value')) {
    throw new Error('Specify a comparison value')
  }
  if (['gt', 'gte', 'lt', 'lte'].includes(p.op) && !numeric(p.value)) throw new Error('Numeric comparison requires a number or decimal integer')
  if (p.op === 'approx' && !Number.isFinite(p.value)) throw new Error('approx requires a numeric value')
  if (p.op !== 'approx' && (p.tolerance != null || p.relative_tolerance != null)) throw new Error('Tolerances require op:approx')
}

const regionSchema = {
  type: 'object', additionalProperties: false, required: ['x', 'y', 'width', 'height'],
  properties: { x: int(0, 16384), y: int(0, 16384), width: int(1, 16384), height: int(1, 16384) },
}

const planSchemaProps = {
  dry_run: bool,
  parameters: { type: 'object' },
  blocks: { type: 'object', additionalProperties: { type: 'array', minItems: 1, maxItems: 80, items: { type: 'object' } } },
  failure_context: { anyOf: [bool, { type: 'object', additionalProperties: false, properties: {
    watch: watchList, performance: bool, tree: { anyOf: [bool, { type: 'object' }] },
  } }] },
  steps: { type: 'array', minItems: 1, maxItems: 80, items: { type: 'object' } },
  launch: { type: 'object' },
  stop: bool,
  fail_on_errors: bool,
  screenshot_on_failure: bool,
  plan_path: text,
  save_plan: text,
  report_path: text,
  artifacts_dir: text,
  timeout_ms: int(100, 105000),
}

export const planFields = planSchemaProps

const definitions = {
  pause: {
    fields: {
      paused: bool, action: choice('pause', 'resume', 'inspect', 'freeze', 'thaw'),
      ...scopeFields, limit: int(1, 80), watch: watchList, observe_frames: int(1, 300),
    },
    note: 'paused:true/false remains supported; action adds inspect/freeze/thaw/resume. Freeze extra scope/particles/tweens; inspect accepts watch and observe_frames.',
  },
  test: { local: true, fields: planFields, note: 'Test plan (steps or plan_path). test runs in the plugin, not the game.' },
  profile: {
    fields: {
      action: choice('start', 'stop', 'status', 'reset', 'mark', 'sample'),
      events: bool, label: { type: 'string', minLength: 1, maxLength: 96 },
      event_window_ms: int(0, 2000), duration_ms: int(1, 45000), frames: int(1, 3600),
      warmup_frames: int(0, 1200), timeout_ms: int(100, 105000),
      threshold_ms: { type: 'number', minimum: 0.1, maximum: 10000 }, top: int(0, 25),
      top_slowest: int(0, 100), save_path: text, output_format: choice('json', 'csv'),
      include_series: bool, snapshot: text, compare_to: text,
      interval_frames: int(1, 1000), max_samples: int(1, 200000),
    },
  },
  clip: {
    local: true,
    required: ['action'],
    fields: {
      action: choice('arm', 'trigger', 'status', 'save', 'cancel'),
      node_path: text, signal_name: text, pre_frames: int(0, 48), post_frames: int(1, 48),
      interval_frames: int(1, 120), prime: bool, max_width: int(16, 1280), max_height: int(16, 720),
      region: regionSchema, timeout_ms: int(100, 90000),
      save_path: text, fps: int(1, 120), wait_ms: int(0, 30000),
      quality: { type: 'number', minimum: 0.1, maximum: 1 },
    },
    note: 'Rendered event clips: arm a bounded rolling buffer, save a new workspace .avi (silent MJPEG).',
  },
  state: {
    fields: { action: choice('save', 'diff', 'restore', 'list', 'drop'), name: { type: 'string', maxLength: 96 }, watch: watchList },
    required: ['action'],
  },
  get_scene_tree: {
    fields: {
      root_path: text, type: text, name: text, group: text, path: text,
      max_depth: int(0, 128), limit: int(1, 500), offset: int(0, 50000),
      properties: { type: 'array', items: text, maxItems: 12, uniqueItems: true },
      format: choice('compact', 'objects', 'summary'), snapshot: text, compare_to: text, diff_limit: int(1, 40),
      summary: bool, changes_only: bool, type_filter: {}, name_filter: text,
    },
  },
  ui: {
    fields: {
      action: choice('list', 'click', 'set_text', 'set_value', 'toggle', 'select'),
      uv: { type: 'object', properties: { x: unit, y: unit }, required: ['x', 'y'], additionalProperties: false },
      text: text, exact: bool, node_path: text, name: text, type: text,
      value: { anyOf: [{ type: 'string', maxLength: 4096 }, { type: 'number' }, bool] },
      visible_only: bool, interactive_only: bool, limit: int(1, 80),
    },
  },
  step: {
    fields: { frames: int(1, 3600), frame_type: clock, pause_after: bool, physics: bool },
  },
  wait_for: { fields: conditionFields },
  screenshot: {
    fields: {
      save_path: { type: 'string', minLength: 1, maxLength: 1024 },
      return_image: bool, format: choice('png', 'jpg', 'jpeg'), quality: { type: 'number' },
      region: regionSchema,
      width: int(1, 16384), height: int(1, 16384), scale: { type: 'number', minimum: 0, maximum: 8 },
      max_width: int(1, 16384), max_height: int(1, 16384),
      async: bool,
      count: int(1, 32), interval_frames: int(1, 3600), interval_ms: int(1, 60000),
      step_frames: int(1, 3600), delay_frames: int(0, 3600), frame_type: clock,
      layout: choice('frames', 'sheet'), columns: int(1, 8), compare: bool,
      compare_to: text, pixel_tolerance: int(0, 255),
      probes: { type: 'array', minItems: 1, maxItems: 24, items: { type: 'object', required: ['x', 'y'], additionalProperties: false, properties: { x: int(0, 16383), y: int(0, 16383) } } },
      timings: bool,
    },
  },
}

for (const d of Object.values(definitions)) {
  d.validate = compileSchema({ type: 'object', properties: d.fields, additionalProperties: false, required: d.required || [] })
}
const errorsText = (errors, opts) => schemaErrorsText({ errors }, opts?.dataVar || 'value')

const keys = { type: 'array', minItems: 1, maxItems: 8, uniqueItems: true, items: { ...text, maxLength: 96 } }
const delta = { type: 'number', minimum: -100000, maximum: 100000 }
const heldFields = {
  keys, actions: keys, hold_frames: int(1, 600), frame_type: clock, step: bool,
  look: { type: 'object', required: ['x', 'y'], additionalProperties: false, properties: { x: delta, y: delta } },
  look_space: choice('screen', 'viewport'),
  route: choice('input', 'viewport'),
}
const validateChord = compileSchema({ type: 'object', properties: heldFields, additionalProperties: false })
const validateFreeze = compileSchema(freezeFields)

export function checkAction(rt, item, inBatch = false, preflight = false) {
  const name = item?.command
  const d = Object.hasOwn(definitions, name) ? definitions[name] : null
  if (!d && (!COMMANDS.includes(name) || name === 'batch')) {
    throw new Error('Unknown or nested command: ' + name + '. Run godot_command_spec.')
  }
  if (name === 'test') throw new Error('test cannot be nested inside another test or batch. Use a flat array of steps.')
  if (name === 'await_signal' && item.params?.freeze !== undefined) {
    const p = item.params
    if (!p.pause_on_emit || !validateFreeze(p.freeze)) throw new Error('Use pause_on_emit:true and a valid freeze scope')
    validateScope(p.freeze)
    if (!Object.keys(p.freeze).length) p.freeze.particles = false
  }
  if (name === 'key_press' && item.params && Object.keys(heldFields).some(k => Object.hasOwn(item.params, k))) {
    const p = item.params
    if (p.key && !p.keys) { p.keys = [p.key]; delete p.key }
    if (p.action && !p.actions) { p.actions = [p.action]; delete p.action }
    if (!validateChord(p)) throw new Error(errorsText(validateChord.errors, { dataVar: 'key_press' }))
    if (!p.keys && !p.actions && !p.look) throw new Error('Provide keys, actions or look')
    if (p.look_space && !p.look) throw new Error('look_space requires look')
    return
  }
  if (!d) return
  if (d.local && inBatch) throw new Error(name + ' runs in the plugin. Use separate test steps instead of a game batch.')
  const p = item.params ??= {}
  if (!d.validate(p)) throw new Error(errorsText(d.validate.errors, { dataVar: name }))
  if (name === 'state') {
    if (p.action !== 'list' && !p.name) throw new Error('state requires a name')
    if ((p.action === 'save') !== !!p.watch) throw new Error('Provide watch for state.save only')
  }
  if (name === 'pause') {
    if (p.action && p.paused !== undefined) throw new Error('Choose paused or action')
    validateScope(p)
    if ((p.root_path || p.node_paths) && !['freeze', 'inspect'].includes(p.action)) throw new Error('Use scope on freeze or inspect')
    if ((p.particles || p.tweens) && p.action !== 'freeze') throw new Error('particles and tweens belong to freeze')
    if ((p.watch || p.observe_frames || p.limit) && p.action !== 'inspect') throw new Error('watch and limit belong to inspect')
    if (p.observe_frames && !p.watch) throw new Error('observe_frames requires a watch list')
  }
  if (name === 'get_scene_tree' && p.properties?.some(k => ['__proto__', 'constructor', 'prototype', 'path', 'type'].includes(k))) {
    throw new Error('Reserved scene column in properties')
  }
  if (name === 'ui' && p.uv) {
    if (p.action !== 'click' || Object.keys(p).length !== 2) throw new Error('Custom UI clicks take only action:click and uv:{x,y}')
    return
  }
  if (name === 'ui' && p.action && p.action !== 'list') {
    if (!p.node_path && !p.name && !p.text) throw new Error('Provide a UI text, name or node_path selector')
    if (p.action !== 'click' && p.value === undefined) throw new Error('UI action requires value')
    if (p.action === 'select' && typeof p.value !== 'string' && !Number.isInteger(p.value)) throw new Error('Expected option label or index')
  }
  if (name === 'wait_for') validateCondition(p)
  if (name === 'screenshot') {
    const count = p.count ?? 1
    if (p.compare && (p.compare_to || count < 2)) throw new Error('compare needs a series. Use compare_to for a single earlier PNG.')
    if (p.layout === 'sheet' && count < 2) throw new Error('A sheet needs at least 2 frames')
    if ((p.max_width || p.max_height) && (p.width || p.height || p.scale)) throw new Error('Pass max_width/max_height or width/height/scale, not both')
  }
}

export function actionTimeout(args) {
  if (args.timeout_ms) return args.timeout_ms
  const items = args.commands ?? [args]
  let ms = 0
  for (const { command, params: p = {} } of items) {
    if (command === 'clip') ms += p.action === 'arm' && p.prime ? p.timeout_ms ?? 15000 : (p.wait_ms ?? 3000) + 10000
    if (command === 'profile') ms += p.timeout_ms ?? 50000
    if (command === 'wait_for') ms += p.timeout_ms ?? 3000
    if (command === 'pause' && p.observe_frames) ms += 100 * p.observe_frames
    if (command === 'key_press' && p.hold_frames) ms += 100 * p.hold_frames
    if (command === 'step' || command === 'step_frames') ms += 100 * (p.frames ?? 1)
    if (command === 'screenshot') ms += 2500 + (p.count ?? 1) * (p.interval_ms ?? 100 * (p.interval_frames ?? 1)) + 100 * (p.step_frames ?? p.delay_frames ?? 0)
    if (command === 'test') ms += p.timeout_ms ?? 50000
  }
  return Math.min(120000, Math.max(15000, ms + 3000))
}

export function validatePlanShape(plan) {
  return planSchemaProps
}
