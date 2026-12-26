// 容错加载 ajv（CJS 依赖）：用 createRequire 同步解析，避免 ESM 顶层 import 失败
// 拖垮整个插件（截图/eval 等不依赖测试计划的功能照常可用）。若运行环境确实没有
// 安装 ajv，则退回到内置的常用 JSON Schema 子集校验器。
import { createRequire } from 'node:module'

let AjvClass = null
try {
  const require = createRequire(import.meta.url)
  const mod = require('ajv')
  AjvClass = mod && (mod.default || mod)
} catch {
  AjvClass = null
}

function typeOk(value, type) {
  switch (type) {
    case 'object': return value !== null && typeof value === 'object' && !Array.isArray(value)
    case 'array': return Array.isArray(value)
    case 'string': return typeof value === 'string'
    case 'number': return typeof value === 'number' && Number.isFinite(value)
    case 'integer': return Number.isInteger(value)
    case 'boolean': return typeof value === 'boolean'
    case 'null': return value === null
    default: return true
  }
}

function fallbackValidate(schema, data, path, errors) {
  if (!schema || typeof schema !== 'object') return
  if (schema.const !== undefined && data !== schema.const) {
    errors.push(`${path} must equal ${JSON.stringify(schema.const)}`)
    return
  }
  if (Array.isArray(schema.anyOf) && !schema.anyOf.some((s) => {
    const sub = []
    fallbackValidate(s, data, path, sub)
    return sub.length === 0
  })) {
    errors.push(`${path} must match one of the allowed schemas`)
    return
  }
  if (schema.type) {
    const types = Array.isArray(schema.type) ? schema.type : [schema.type]
    if (!types.some((t) => typeOk(data, t))) {
      errors.push(`${path} must be of type ${types.join(' or ')}`)
      return
    }
  }
  if (schema.enum && !schema.enum.some((v) => JSON.stringify(v) === JSON.stringify(data))) {
    errors.push(`${path} must be one of ${schema.enum.map((v) => JSON.stringify(v)).join(', ')}`)
  }
  if (typeof data === 'string') {
    if (schema.minLength !== undefined && data.length < schema.minLength) errors.push(`${path} must not be shorter than ${schema.minLength}`)
    if (schema.maxLength !== undefined && data.length > schema.maxLength) errors.push(`${path} must not be longer than ${schema.maxLength}`)
    if (schema.pattern && !(new RegExp(schema.pattern).test(data))) errors.push(`${path} must match pattern ${schema.pattern}`)
  }
  if (typeof data === 'number') {
    if (schema.minimum !== undefined && data < schema.minimum) errors.push(`${path} must be >= ${schema.minimum}`)
    if (schema.maximum !== undefined && data > schema.maximum) errors.push(`${path} must be <= ${schema.maximum}`)
    if (schema.exclusiveMinimum !== undefined && data <= schema.exclusiveMinimum) errors.push(`${path} must be > ${schema.exclusiveMinimum}`)
    if (schema.exclusiveMaximum !== undefined && data >= schema.exclusiveMaximum) errors.push(`${path} must be < ${schema.exclusiveMaximum}`)
  }
  if (Array.isArray(data)) {
    if (schema.minItems !== undefined && data.length < schema.minItems) errors.push(`${path} needs at least ${schema.minItems} items`)
    if (schema.maxItems !== undefined && data.length > schema.maxItems) errors.push(`${path} allows at most ${schema.maxItems} items`)
    if (schema.uniqueItems) {
      const seen = new Set(data.map((v) => JSON.stringify(v)))
      if (seen.size !== data.length) errors.push(`${path} must have unique items`)
    }
    if (schema.items && !Array.isArray(schema.items)) {
      data.forEach((item, i) => fallbackValidate(schema.items, item, `${path}[${i}]`, errors))
    }
  }
  if (data !== null && typeof data === 'object' && !Array.isArray(data)) {
    for (const key of schema.required || []) {
      if (!Object.hasOwn(data, key)) errors.push(`${path} missing required property ${key}`)
    }
    const props = schema.properties || {}
    if (schema.additionalProperties === false) {
      for (const key of Object.keys(data)) {
        if (!Object.hasOwn(props, key)) errors.push(`${path} has unknown property ${key}`)
      }
    }
    for (const [key, value] of Object.entries(data)) {
      if (Object.hasOwn(props, key)) fallbackValidate(props[key], value, `${path}.${key}`, errors)
      else if (schema.additionalProperties && typeof schema.additionalProperties === 'object') {
        fallbackValidate(schema.additionalProperties, value, `${path}.${key}`, errors)
      }
    }
  }
}

export function compileSchema(schema) {
  if (AjvClass) {
    const ajv = new AjvClass({ strict: false, ownProperties: true, allErrors: true })
    return ajv.compile(schema)
  }
  const fn = (data) => {
    const errors = []
    fallbackValidate(schema, data, 'value', errors)
    fn.errors = errors.length > 0 ? errors.map((m) => ({ instancePath: '', message: m })) : null
    return errors.length === 0
  }
  fn.errors = null
  return fn
}

export function schemaErrorsText(validator, dataVar = 'value') {
  const list = validator.errors || []
  return list.slice(0, 6).map((e) => `${dataVar}${e.instancePath || ''} ${e.message || 'invalid'}`).join('; ')
}
