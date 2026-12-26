// 工具参数 schema 必须通过 DSH 0.3 的 ParameterSchemaSpec 编译器。
//
// DSH 0.3 的 `defineTool`（@deepseek-ai/dsh-tools）接收的是「逐属性 map」，不是
// 标准 JSON Schema：子属性的 required 只能写成布尔 `required: true`（不能写
// `required: ['path']` 数组），每个 object 节点必须显式声明布尔 `additionalProperties`，
// 联合类型只能用 `oneOf`（不能用 `anyOf`）。一旦违反，`defineTool` 在模块组装工具
// 列表（create*Tools）阶段直接抛 JsonSchemaError，整个插件 entry 激活失败。
//
// 运行：node --test scripts/test/tool-schema.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createEngineTools } from '../../plugin/tools/engine.mjs'
import { createInteractionTools } from '../../plugin/tools/interaction.mjs'
import { createHeadlessTools } from '../../plugin/tools/headless.mjs'
import { createProjectTools } from '../../plugin/tools/project.mjs'

const ANNOTATION_KEYS = new Set(['description', 'title', 'default', 'examples'])
const SCALAR_TYPES = new Set(['string', 'number', 'integer', 'boolean', 'null'])
const ONE_OF_FORBIDDEN_SIBLINGS = ['type', 'properties', 'required', 'additionalProperties', 'items', 'enum', 'const']

function isPlainObject(value) {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

function assertAuthorKeys(node, path, allowed) {
  for (const key of Object.keys(node)) {
    if (!allowed.includes(key)) throw new Error(`${path}.${key} is not supported by the value schema DSL`)
  }
}

function compilePropertyMap(entries, path) {
  if (!isPlainObject(entries)) throw new Error(`${path} must be an object of value schemas`)
  const properties = {}
  const required = []
  for (const [key, spec] of Object.entries(entries)) {
    const childPath = `${path}.${key}`
    if (!isPlainObject(spec)) throw new Error(`${childPath} must be a value schema object`)
    if (Object.hasOwn(spec, 'required') && spec.required !== true) {
      throw new Error(`${childPath}.required must be true when present`)
    }
    if (spec.required === true) required.push(key)
    properties[key] = compileValue(spec, childPath, true)
  }
  return { properties, ...(required.length > 0 ? { required } : {}) }
}

function compileValue(node, path, allowRequired) {
  if (!isPlainObject(node)) throw new Error(`${path} must be a value schema object`)
  const authorKeys = [...ANNOTATION_KEYS, ...(allowRequired ? ['required'] : [])]
  if (Object.hasOwn(node, 'oneOf')) {
    assertAuthorKeys(node, path, [...authorKeys, 'oneOf', 'type'])
    if (Object.hasOwn(node, 'type')) throw new Error(`${path} cannot declare both type and oneOf`)
    if (!Array.isArray(node.oneOf) || node.oneOf.length < 2) throw new Error(`${path}.oneOf must be an array of at least two value schemas`)
    const out = { oneOf: node.oneOf.map((branch, i) => compileValue(branch, `${path}.oneOf[${i}]`, false)) }
    for (const key of ANNOTATION_KEYS) if (Object.hasOwn(node, key)) out[key] = node[key]
    return out
  }
  switch (node.type) {
    case 'json': {
      assertAuthorKeys(node, path, [...authorKeys, 'type'])
      const out = {}
      for (const key of ANNOTATION_KEYS) if (Object.hasOwn(node, key)) out[key] = node[key]
      return out
    }
    case 'object': {
      assertAuthorKeys(node, path, [...authorKeys, 'type', 'properties', 'additionalProperties'])
      if (typeof node.additionalProperties !== 'boolean') throw new Error(`${path}.additionalProperties must be explicitly true or false`)
      const out = { type: 'object', additionalProperties: node.additionalProperties }
      for (const key of ANNOTATION_KEYS) if (Object.hasOwn(node, key)) out[key] = node[key]
      if (Object.hasOwn(node, 'properties')) {
        const compiled = compilePropertyMap(node.properties, `${path}.properties`)
        out.properties = compiled.properties
        if (compiled.required) out.required = compiled.required
      }
      return out
    }
    case 'array': {
      assertAuthorKeys(node, path, [...authorKeys, 'type', 'items'])
      const out = { type: 'array' }
      for (const key of ANNOTATION_KEYS) if (Object.hasOwn(node, key)) out[key] = node[key]
      if (Object.hasOwn(node, 'items')) out.items = compileValue(node.items, `${path}.items`, false)
      return out
    }
    default: {
      if (!SCALAR_TYPES.has(node.type)) {
        throw new Error(`${path}.type must be string/number/integer/boolean/null/array/object/json, or use oneOf`)
      }
      assertAuthorKeys(node, path, [...authorKeys, 'type', 'enum', 'const'])
      const out = { type: node.type }
      for (const key of ANNOTATION_KEYS) if (Object.hasOwn(node, key)) out[key] = node[key]
      if (Object.hasOwn(node, 'enum')) out.enum = Array.from(node.enum)
      if (Object.hasOwn(node, 'const')) out.const = node.const
      return out
    }
  }
}

/** Mirror of @deepseek-ai/dsh-tools parameterSchemaSpecToJsonSchema (DSH 0.3). */
function parameterSchemaSpecToJsonSchema(parameters) {
  const compiled = compilePropertyMap(parameters, 'parameters')
  return { type: 'object', properties: compiled.properties, ...(compiled.required ? { required: compiled.required } : {}) }
}

/** Same parameter-map conversion as plugin/lib/tool-wrapper.mjs makeDefineTool. */
function toParameterMap(opt) {
  const parameters = {}
  const required = opt.required || []
  for (const key of Object.keys(opt.properties || {})) {
    const spec = { ...opt.properties[key] }
    if (required.includes(key)) spec.required = true
    parameters[key] = spec
  }
  return parameters
}

function allToolOpts() {
  const rt = new Proxy({}, { get: () => () => {} })
  return [
    ...createEngineTools((o) => o, rt),
    ...createInteractionTools((o) => o, rt),
    ...createHeadlessTools((o) => o, rt),
    ...createProjectTools((o) => o, rt),
  ]
}

test('全部工具的参数与输出 schema 均可被 DSH 0.3 defineTool 编译', () => {
  const tools = allToolOpts()
  assert.equal(tools.length, 14)
  for (const opt of tools) {
    assert.doesNotThrow(() => parameterSchemaSpecToJsonSchema(toParameterMap(opt)), `${opt.name} 参数 schema 不符合 DSH 0.3 ParameterSchemaSpec`)
    assert.doesNotThrow(() => compileValue({ type: 'object', additionalProperties: true }, 'output'), `${opt.name} 输出 schema`)
  }
})

test('godot_run_project 的 movie 编译出对象 schema 且 path 必填', () => {
  const runTool = createEngineTools((o) => o, {}) .find((t) => t.name === 'godot_run_project')
  const schema = parameterSchemaSpecToJsonSchema(toParameterMap(runTool))
  const movie = schema.properties.movie
  assert.equal(movie.type, 'object')
  assert.equal(movie.additionalProperties, false)
  assert.deepEqual(movie.required, ['path'])
  assert.deepEqual(Object.keys(movie.properties), ['path', 'fps', 'max_frames'])
  // movie 本身仍是可选顶层参数
  assert.ok(!(schema.required || []).includes('movie'))
})

test('godot_command 的 page.path 编译为 oneOf 联合类型', () => {
  const cmdTool = createInteractionTools((o) => o, {}) .find((t) => t.name === 'godot_command')
  const schema = parameterSchemaSpecToJsonSchema(toParameterMap(cmdTool))
  const pathSchema = schema.properties.page.properties.path
  assert.ok(Array.isArray(pathSchema.oneOf), 'page.path 必须使用 oneOf 而非 anyOf')
  assert.equal(pathSchema.oneOf[0].type, 'string')
  assert.equal(pathSchema.oneOf[1].type, 'array')
  for (const key of ONE_OF_FORBIDDEN_SIBLINGS) assert.ok(!Object.hasOwn(pathSchema, key), `oneOf 旁不允许 ${key}`)
})
