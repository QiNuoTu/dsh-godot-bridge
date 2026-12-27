/**
 * godot-bridge — 工具定义：无头工具（3 个）
 * ===============================================
 * 描述文本按原样保留（模型看到的能力说明不能变），这里只做聚合。
 * 所有横切关注点（参数形状转换、lossless-JSON 清洗、运行时前置检查、
 * 异常兜底）由 lib/tool-wrapper.mjs 的 defineTool 统一承担。
 */

import { existsSync } from 'node:fs'
import { classifyProbe, evalTimeoutResult } from '../debug-guard.mjs'
import { COMMANDS, GODOT_PATH_GUIDANCE, HEADLESS_OPS, PORT } from '../lib/constants.mjs'
import {
  getSection,
  inputEventObject,
  keyToGodotKeycode,
  removeSectionKey,
  serializeGodotValue,
  setSectionKey,
} from '../lib/godot-format.mjs'
import { autoImportResultFields } from '../lib/project-import.mjs'
import { engineWriter, godot, setGodot } from '../lib/state.mjs'
import { clipText, parseValidateReport } from '../lib/validate-report.mjs'

/**
 * @param {Function} defineTool 由 makeDefineTool(rt) 生成
 * @param {object}   rt         createRuntime() 的能力集合
 * @returns {Array}  官方工具定义数组
 */
export function createHeadlessTools(defineTool, rt) {
  async function projectOf(args, exec) {
    if (typeof rt.resolveProjectPath === 'function') return await rt.resolveProjectPath(args.project_path, exec)
    const root = await rt.getWorkspaceRoot(exec)
    return args.project_path || root
  }

  // 自动导入：只在运行时有该能力时触发（旧 mock / 精简运行环境不受影响）。
  async function autoImport(gp, projectPath, signal) {
    if (typeof rt.ensureProjectImported !== 'function') return null
    try {
      return await rt.ensureProjectImported(gp, projectPath, signal)
    } catch (e) {
      return { performed: true, success: false, reason: 'error', error: String((e && e.message) || e) }
    }
  }

  return [
    defineTool({
      name: 'godot_run_headless',
      description: 'Run the project, a scene or a test script headlessly as a NON-INTERACTIVE batch: `godot --headless --path <project> [--quit-after N] [--script <script.gd>]`, spawned through the unconfined subprocess service so user:// writes never hit the file sandbox (a shell-launched headless Godot dies with signal 11). AUTO-IMPORT: on a new project whose .godot/imported is missing or empty but which contains importable assets (PNG/GLB/audio/fonts/...), this automatically runs `godot --headless --path <project> --import` once before the run, so textures load instead of failing with missing .ctex; the reply then carries auto_imported:true and auto_import {reason, success}. Pass auto_import:false to skip that step. Relative project_path values (including ".") resolve against the workspace root before spawning, so res:// scripts are found. IMPORTANT: pass quit_after, or make the script call get_tree().quit() - otherwise a headless scene loops forever and this tool kills it on timeout. Returns stdout, stderr, exit code, and a sandbox-crash diagnosis when applicable.',
      properties: {
        project_path: { type: 'string', description: 'Godot project path (default: current session workspace; relative values resolve against it)' },
        scene: { type: 'string', description: 'Optional scene to run relative to the project, e.g. scenes/main/main_menu.tscn' },
        script: { type: 'string', description: 'Optional GDScript (project-relative; with or without res:// prefix) to run instead of the project, e.g. tests/run_logic.gd. The script must call get_tree().quit() when done.' },
        quit_after: { type: 'number', description: 'Forward `--quit-after N` to Godot: quit after N frames (Godot 4.x). Use this for a bounded main-loop smoke test.' },
        auto_import: { type: 'boolean', description: 'Default true: when .godot/imported is missing/empty and the project has importable assets, run godot --headless --import first. Set false to skip the automatic import.' },
        timeout_ms: { type: 'number', description: 'How long to wait for the run before killing it (default 30000).' },
        godot_path: { type: 'string', description: 'Godot executable. Default: the godotPath setting, then the godot command on PATH.' },
      },
      timeoutMs: 130000,
      async execute(args, exec) {
        const projectPath = await projectOf(args, exec)
        if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
        const gp = await rt.resolveGodotPath(args.godot_path)
        if (!gp) return { error: GODOT_PATH_GUIDANCE }
        const importInfo = args.auto_import === false ? null : await autoImport(gp, projectPath, exec.signal)
        const argv = [gp, '--headless', '--path', projectPath]
        if (args.quit_after && Number(args.quit_after) > 0) argv.push('--quit-after', String(Math.floor(Number(args.quit_after))))
        if (args.scene) argv.push(String(args.scene))
        if (args.script) {
          const script = String(args.script)
          if (args.scene) return { error: 'pass either scene or script, not both' }
          argv.push('--script', script.startsWith('res://') ? script : 'res://' + script.replace(/^res:\/\//, ''))
        }
        // 有界运行：没有退出机制的无头场景会永久循环，runtime 会把进程与
        // 截止时间赛跑、超时终止，保证工具总能返回。
        const res = await rt.runHeadlessBounded(
          argv, projectPath, Math.max(1, Number(args.timeout_ms) || 30000), exec.signal,
        )
        if (res.spawnError) return { error: 'headless spawn failed: ' + res.spawnError }
        const diagnosis = rt.diagnoseCrash(res.out, res.err)
        // Lossless-JSON hardening: the DSH tool layer snapshots the returned
        // object property-by-property and rejects ANY `undefined` property
        // ("value is not lossless JSON") — unlike JSON.stringify, which would
        // silently drop it. It also rejects non-finite numbers and -0. Never
        // leave a field as undefined / NaN / -0 here.
        let exitCode = null
        if (typeof res.exitCode === 'number' && Number.isFinite(res.exitCode)) {
          exitCode = Object.is(res.exitCode, -0) ? 0 : res.exitCode
        }
        const result = {
          success: !res.timedOut && exitCode === 0,
          timed_out: res.timedOut,
          project_path: projectPath,
          exit_code: exitCode,
          argv: argv,
          stdout: res.out,
          stderr: res.err,
          ...autoImportResultFields(importInfo),
          ...(diagnosis || {}),
        }
        if (res.timedOut) {
          result.note = 'The headless run did not exit within the timeout and was killed. Add --quit-after to bound a scene/main-loop run, or make the script call get_tree().quit().'
        }
        return result
      },
    }),

    defineTool({
      name: 'godot_headless_op',
      description: 'Run a headless Godot static operation (no running game needed): spawns `godot --headless --path <project> --script godot_operations.gd <operation> <paramsJson>`. Operations: create_scene, add_node, load_sprite, export_mesh_library, save_scene, get_uid, resave_resources, read_scene (parse a .tscn to JSON), modify_node, remove_node, attach_script, create_resource, manage_resource, manage_scene_signals, manage_theme_resource, manage_scene_structure. Also import_resources: runs `godot --headless --path <project> --import` so new PNG/GLB/audio files get their .import entries and become loadable by load_sprite / create_resource (run it after adding raw assets). AUTO-IMPORT: any other operation first checks whether .godot/imported is missing/empty while importable assets exist and, if so, runs --import automatically before the operation (reply carries auto_imported:true); pass auto_import:false to skip. Relative project_path values resolve against the workspace root.',
      required: ['operation'],
      properties: {
        operation: { type: 'string', enum: HEADLESS_OPS, description: 'Operation to run' },
        params: { type: 'object', additionalProperties: true, description: 'Operation parameters (project-relative paths; see godot_operations.gd)' },
        project_path: { type: 'string', description: 'Godot project path (default: current session workspace; relative values resolve against it)' },
        godot_path: { type: 'string', description: 'Godot executable (default: the godotPath setting, then the godot command on PATH)' },
        ops_script: { type: 'string', description: 'Override path to godot_operations.gd' },
        auto_import: { type: 'boolean', description: 'Default true: auto-run --import before non-import operations when .godot/imported is missing/empty and the project has importable assets.' },
      },
      timeoutMs: 120000,
      async execute(args, exec) {
        const projectPath = await projectOf(args, exec)
        if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
        const gp = await rt.resolveGodotPath(args.godot_path)
        if (!gp) return { error: GODOT_PATH_GUIDANCE }
        if (String(args.operation) === 'import_resources') {
          const res = await rt.runGodotHeadless(gp, projectPath, ['--import'], exec.signal)
          if (res.spawnError) return { error: 'headless spawn failed: ' + res.spawnError }
          const diagnosis = rt.diagnoseCrash(res.out, res.err)
          const exitCode = typeof res.exitCode === 'number' && Number.isFinite(res.exitCode) ? res.exitCode : null
          return {
            success: exitCode === 0,
            operation: 'import_resources',
            project_path: projectPath,
            exit_code: exitCode,
            stdout: res.out,
            stderr: res.err,
            ...(exitCode === 0 ? { note: 'Godot imported project resources (.import files updated). Retry load_sprite / create_resource / manage_resource now.' } : {}),
            ...(diagnosis || {}),
          }
        }
        const importInfo = args.auto_import === false ? null : await autoImport(gp, projectPath, exec.signal)
        const ops = await rt.resolveScriptFile('godot_operations.gd', args.ops_script)
        const res = await rt.runHeadless(gp, projectPath, ops, [String(args.operation), JSON.stringify(args.params || {})], exec.signal)
        if (res.spawnError) return { error: 'headless spawn failed: ' + res.spawnError }
        const text = (res.out || '').trim()
        let parsed = null
        let producedJson = false
        const sj = text.indexOf('SCENE_JSON_START')
        if (sj >= 0) {
          producedJson = true
          const start = sj + 'SCENE_JSON_START'.length
          const end = text.indexOf('SCENE_JSON_END', start)
          if (end > start) {
            const raw = text.slice(start, end).trim()
            try { parsed = JSON.parse(raw) } catch (e) {}
          }
        }
        if (parsed === null && text && (text[0] === '{' || text[0] === '[')) {
          try { parsed = JSON.parse(text) } catch (e) {}
        }
        // stderr may carry benign dependency-load warnings (scene scripts
        // referencing autoloads fail to compile in headless script mode);
        // fail only when the operation produced no usable output.
        const failed = res.err.indexOf('Failed to') >= 0 && !producedJson && parsed === null
        const diagnosis = rt.diagnoseCrash(res.out, res.err)
        const stderrText = String(res.err || '')
        const importHint = !failed && res.exitCode === 0
          ? null
          : (/Failed to load texture|Failed loading resource|No loader found|not been imported|Failed to load resource/i.test(stderrText)
            ? 'If the asset file exists but has no .import entry yet, run godot_headless_op(operation: "import_resources", project_path: <project>) first, then retry this operation.'
            : null)
        return {
          success: !failed && res.exitCode === 0,
          operation: args.operation,
          project_path: projectPath,
          exit_code: res.exitCode,
          output: parsed !== null ? parsed : res.out,
          stderr: res.err,
          ...autoImportResultFields(importInfo),
          ...(importHint ? { hint: importHint } : {}),
          ...(diagnosis || {}),
        }
      },
    }),

    defineTool({
      name: 'godot_validate_script',
      description: 'Compile-check one GDScript file the way the engine does, with project autoloads visible: `godot --headless --path <project> --script validate_script.gd <res://path>`. It catches what a compile pass can catch - parse errors, unresolved identifiers, typed-assignment mistakes, Variant-inference warnings that are promoted to errors, and broken extends/preload paths. It compiles without running, so failures that need a live scene tree (null instance, wrong node path, bad signal arguments, wrong Variant at runtime) are not in scope - use godot_run_headless --script for those. Returns { valid, script_path, error_count, errors: [{message, file, line}] }, plus project_file_error when project.godot itself failed to parse (that alone makes every autoload identifier look undeclared - cascading:true) and engine_errors for engine-level noise.',
      required: ['script_path'],
      properties: {
        script_path: { type: 'string', description: 'GDScript path relative to project, e.g. scripts/player.gd' },
        project_path: { type: 'string', description: 'Godot project path (default: current session workspace; relative values resolve against it)' },
        godot_path: { type: 'string', description: 'Godot executable (default: the godotPath setting, then the godot command on PATH)' },
        validate_script: { type: 'string', description: 'Override path to validate_script.gd' },
        auto_import: { type: 'boolean', description: 'Default true: auto-run --import first when .godot/imported is missing/empty and the project has importable assets.' },
      },
      timeoutMs: 60000,
      async execute(args, exec) {
        const projectPath = await projectOf(args, exec)
        if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
        const scriptPath = String(args.script_path || '')
        if (!/\.gd$/i.test(scriptPath)) return { error: 'validate_script only checks GDScript (.gd) files' }
        const gp = await rt.resolveGodotPath(args.godot_path)
        if (!gp) return { error: GODOT_PATH_GUIDANCE }
        const importInfo = args.auto_import === false ? null : await autoImport(gp, projectPath, exec.signal)
        const vs = await rt.resolveScriptFile('validate_script.gd', args.validate_script)
        const res = await rt.runHeadless(gp, projectPath, vs, ['res://' + scriptPath.replace(/^res:\/\//, '')], exec.signal)
        if (res.spawnError) return { error: 'headless spawn failed: ' + res.spawnError }
        const diagnosis = rt.diagnoseCrash(res.out, res.err)
        // 解析全部交给纯函数层：它认识"工程文件损坏 → 一整串 Identifier not declared"
        // 这种级联，也认识没有 SCRIPT ERROR 前缀的加载失败（后者曾经假通过）。
        const report = parseValidateReport({
          stderr: res.err,
          stdout: res.out,
          exitCode: res.exitCode,
          script_path: scriptPath,
        })
        let exitCode = null
        if (typeof res.exitCode === 'number' && Number.isFinite(res.exitCode)) {
          exitCode = Object.is(res.exitCode, -0) ? 0 : res.exitCode
        }
        return {
          ...report,
          exit_code: exitCode,
          stderr: clipText(res.err),
          ...autoImportResultFields(importInfo),
          ...(diagnosis || {}),
        }
      },
    }),
  ]
}
