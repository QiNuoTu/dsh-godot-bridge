// godot_validate_script 的解析层回归（fixture 全部来自真实 Godot 4.8 输出）。
//
// 这一层要解决两个具体事故：
//
//   1. 工程文件坏了（create_project 曾写出空 config/features=）时，Godot 会
//      放弃整个 project.godot，于是**每条 autoload 引用**都被报成
//      `Identifier "Game" not declared`。旧解析照着报错逐条列出，模型于是去改
//      脚本——真正该改的是 project.godot 的那一行。
//   2. 目标文件打不开 / 加载失败时，Godot 只打 `ERROR:`，没有 `SCRIPT ERROR:`。
//      旧解析只认后者，于是返回 valid:true：一次**假通过**。
//
// 运行：node --test scripts/test/validate-report.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { parseValidateReport, clipText } from '../../plugin/lib/validate-report.mjs'

// ── fixture：工程文件损坏 → autoload 全局名级联"未声明" ──────────────────
const CASCADE = [
  "ERROR: Error parsing 'E:/proj/broken/project.godot' at line 7: Unexpected identifier 'autoload' File might be corrupted.",
  '   at: _load_settings_text (core/config/project_settings.cpp:994)',
  "ERROR: Couldn't load file 'E:/proj/broken/project.godot', error code 43.",
  '   at: _load_settings_text_or_binary (core/config/project_settings.cpp:1043)',
  '',
  'SCRIPT ERROR: Parse Error: Identifier "Game" not declared in the current scope.',
  '   at: GDScript::reload (res://main_game.gd:4)',
  '   GDScript backtrace (most recent call first):',
  '       [0] _initialize (E:/plugin/validate_script.gd:37)',
  'SCRIPT ERROR: Parse Error: Identifier "Game" not declared in the current scope.',
  '   at: GDScript::reload (res://main_game.gd:5)',
  '   GDScript backtrace (most recent call first):',
  '       [0] _initialize (E:/plugin/validate_script.gd:37)',
  'ERROR: Failed to load script "res://main_game.gd" with error "Parse error".',
  '   at: load (modules/gdscript/gdscript_resource_format.cpp:50)',
  '',
].join('\n')

// ── fixture：真正的语法错误 ────────────────────────────────────────────────
const SYNTAX = [
  'SCRIPT ERROR: Parse Error: Expected expression for variable initial value after "=".',
  '   at: GDScript::reload (res://bad.gd:4)',
  '   GDScript backtrace (most recent call first):',
  '       [0] _initialize (E:/plugin/validate_script.gd:37)',
  'ERROR: Failed to load script "res://bad.gd" with error "Parse error".',
  '   at: load (modules/gdscript/gdscript_resource_format.cpp:50)',
  '',
].join('\n')

// ── fixture：Variant 类型推断（警告被当错误）────────────────────────────────
const VARIANT = [
  'SCRIPT ERROR: Parse Error: The variable type is being inferred from a Variant value, so it will be typed as Variant. (Warning treated as error.)',
  '   at: GDScript::reload (res://variant.gd:5)',
  '   GDScript backtrace (most recent call first):',
  '       [0] _initialize (E:/plugin/validate_script.gd:37)',
  'ERROR: Failed to load script "res://variant.gd" with error "Parse error".',
  '',
].join('\n')

// ── fixture：目标文件不存在（只有 ERROR:，没有 SCRIPT ERROR:）──────────────
const MISSING = [
  '',
  "ERROR: Attempt to open script 'res://nope.gd' resulted in error 'File not found'.",
  '   at: load_source_code (modules/gdscript/gdscript.cpp:1152)',
  '   GDScript backtrace (most recent call first):',
  '       [0] _initialize (E:/plugin/validate_script.gd:37)',
  'ERROR: Failed loading resource: res://nope.gd.',
  '   at: _load (core/io/resource_loader.cpp:317)',
  "ERROR: Error loading resource: 'res://nope.gd'.",
  '   at: load (core/core_bind.cpp:82)',
  '',
].join('\n')

test('工程文件损坏：识别为 project_file_error，并把未声明标识符标成级联', () => {
  const report = parseValidateReport({ stderr: CASCADE, script_path: 'main_game.gd' })

  assert.equal(report.valid, false)
  assert.ok(report.project_file_error, '要认出工程文件本身没解析成功')
  assert.equal(report.project_file_error.line, 7)
  assert.match(report.project_file_error.message, /Unexpected identifier 'autoload'/)
  assert.equal(report.cascading, true)
  assert.deepEqual(report.undeclared_identifiers, ['Game'])

  // 三个 ERROR 里只有两条是真的 parse error（第 4、5 行），加载失败那条是后果，不重复计。
  assert.equal(report.error_count, 2)
  for (const entry of report.errors) {
    assert.equal(entry.line === 4 || entry.line === 5, true, '行号要落到你的脚本上，而不是插件脚本')
    assert.equal(entry.file, 'res://main_game.gd')
    assert.equal(entry.cascading, true)
  }

  assert.match(report.hint, /project\.godot failed to parse at line 7/)
  assert.match(report.hint, /cascades of this one project-file failure/)
  assert.match(report.hint, /autoload singletons do not exist/)
  assert.equal(report.load_error, undefined, '级联场景不再重复列 load_error，避免看起来像两个问题')
})

test('真正的语法错误：报出文件、行号与消息', () => {
  const report = parseValidateReport({ stderr: SYNTAX, script_path: 'bad.gd' })
  assert.equal(report.valid, false)
  assert.equal(report.error_count, 1)
  assert.equal(report.errors[0].line, 4)
  assert.equal(report.errors[0].file, 'res://bad.gd')
  assert.equal(report.errors[0].kind, 'parse')
  assert.match(report.errors[0].message, /Expected expression for variable initial value/)
  assert.equal(report.project_file_error, null)
  assert.equal(report.cascading, false)
})

test('Variant 推断（警告当错误）能被报出来，不被当成 valid', () => {
  const report = parseValidateReport({ stderr: VARIANT, script_path: 'variant.gd' })
  assert.equal(report.valid, false)
  assert.equal(report.error_count, 1)
  assert.equal(report.errors[0].line, 5)
  assert.match(report.errors[0].message, /inferred from a Variant value/)
})

test('目标文件打不开时不能假通过（旧实现的 bug）', () => {
  const report = parseValidateReport({ stderr: MISSING, script_path: 'nope.gd' })
  assert.equal(report.valid, false)
  assert.ok(report.load_error, '要给出加载失败原因')
  assert.match(report.hint, /never got as far as analyzing/)
  assert.equal(report.error_count, 0, '这不是脚本错误，是路径/文件问题')
})

test('干净的编译：valid true，且不产生多余字段', () => {
  const report = parseValidateReport({ stderr: '', script_path: 'ok.gd' })
  assert.equal(report.valid, true)
  assert.equal(report.error_count, 0)
  assert.deepEqual(report.errors, [])
  assert.equal(report.project_file_error, null)
  assert.equal(report.hint, undefined)
})

test('脚本能编译但引擎有别的问题：valid true + engine_errors + 提示', () => {
  const stderr = [
    "ERROR: Cannot open file 'res://assets/missing.tres'.",
    '   at: _load (core/io/resource_loader.cpp:317)',
    '',
  ].join('\n')
  const report = parseValidateReport({ stderr, script_path: 'ok.gd' })
  assert.equal(report.valid, true)
  assert.equal(report.engine_errors.length, 1)
  assert.match(report.engine_errors[0], /missing\.tres/)
  assert.match(report.hint, /engine-level error/)
})

test('ansi 颜色码不会污染消息', () => {
  const stderr = 'SCRIPT ERROR: Parse Error: \u001b[31mExpected ":"\u001b[0m.\n   at: GDScript::reload (res://x.gd:2)\n'
  const report = parseValidateReport({ stderr, script_path: 'x.gd' })
  assert.equal(report.valid, false)
  assert.equal(report.errors[0].message.indexOf('\u001b'), -1)
  assert.equal(report.errors[0].line, 2)
})

test('clipText 截断超长 stderr', () => {
  const clipped = clipText('x'.repeat(50), 10)
  assert.match(clipped, /^x{10}/)
  assert.match(clipped, /truncated 40 more chars/)
  const huge = clipText('y'.repeat(20000), 100)
  assert.match(huge, /truncated 19900 more chars/)
  assert.equal(clipText('short', 100), 'short')
})
