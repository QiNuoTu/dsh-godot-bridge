/**
 * godot-bridge — 工具定义：项目文件与导出工具（1 个）
 * ===============================================
 * 原先这里是 7 个独立工具（设置项 / autoload / 输入映射 / 导出预设 / 建脚本 /
 * 建项目 / 导出），合计约 580 token 的 schema 每轮常驻。合并成一个按
 * `operation` 分派的工具后只剩一份描述——与 godot_headless_op 同型。
 *
 * 合并的代价是参数不再有逐字段 schema，所以 lib/constants.mjs 的
 * PROJECT_OP_KEYS 在这里被强制执行：拼错或多余的键会直接报错并列出该分支
 * 的合法键，绝不静默失效。
 *
 * 横切关注点（参数形状转换、lossless-JSON 清洗、异常兜底）仍由
 * lib/tool-wrapper.mjs 的 defineTool 统一承担。
 */

import { autoImportResultFields } from '../lib/project-import.mjs'
import { PROJECT_OP_KEYS, PROJECT_OPS } from '../lib/constants.mjs'
import { GODOT_PATH_GUIDANCE } from '../lib/constants.mjs'
import {
  findProjectFileDefects,
  getSection,
  inputEventObject,
  keyToGodotKeycode,
  normalizeFeatures,
  removeSectionKey,
  serializeGodotValue,
  setSectionKey,
} from '../lib/godot-format.mjs'

/**
 * 校验并取出该分支的参数对象。未知键直接拒绝——合并工具最容易制造
 * 「参数拼错却无声无效」的问题，这里用显式白名单堵住。
 *
 * @param {string} operation 分支名
 * @param {object} raw       params 原值
 * @returns {{ params?: object, error?: string }}
 */
function pickParams(operation, raw) {
  const allowed = PROJECT_OP_KEYS[operation]
  const source = raw && typeof raw === 'object' && !Array.isArray(raw) ? raw : {}
  const unknown = Object.keys(source).filter(function (key) { return !allowed.includes(key) })
  if (unknown.length > 0) {
    return {
      error: 'unknown key(s) for operation "' + operation + '": ' + unknown.join(', ')
        + '; accepted keys: ' + allowed.join(', '),
    }
  }
  return { params: source }
}

/** 路径拼接：保留 base 的分隔符风格，避免把 Windows 路径混成半截反斜杠。 */
function joinPath(base, sub) {
  const head = String(base).replace(/[\\/]+$/, '')
  const tail = String(sub).replace(/^[\\/]+|[\\/]+$/g, '')
  if (!tail) return head
  const sep = head.includes('\\') && !head.includes('/') ? '\\' : '/'
  return head + sep + tail.split(/[\\/]+/).join(sep)
}

/**
 * 校验相对子目录：拒绝绝对路径、盘符与 ..，防止 create_project 的
 * directory 参数把项目写到 workspace 之外。
 *
 * @returns {string|null} 规范化后的相对路径；非法返回 null
 */
function normalizeSubdirectory(raw) {
  const text = String(raw).trim().replace(/\\/g, '/')
  if (!text) return null
  if (text.startsWith('/') || /^[A-Za-z]:/.test(text)) return null
  const parts = text.split('/').filter(function (p) { return p !== '' && p !== '.' })
  if (parts.length === 0) return null
  if (parts.some(function (p) { return p === '..' || /[<>:"|?*\u0000-\u001f]/.test(p) })) return null
  return parts.join('/')
}

/** 由 project_name 生成默认子目录名：Neon Shaker -> neon_shaker。 */
function slugForProject(name) {
  const slug = String(name)
    .normalize('NFKC')
    .toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, '_')
    .replace(/^_+|_+$/g, '')
    .slice(0, 64)
  return slug || 'godot_project'
}

/**
 * 写 project.godot 之前的一致性闸门。
 *
 * 只在**原文件本来是干净的**时候才拦：原文件已经有问题（手写的多行值、历史遗留）
 * 时继续放行，否则工具会在一个本来就坏的文件上彻底失去作用，比写坏更烦人。
 *
 * @param {string} before 读取到的原内容
 * @param {string} next   打算写入的内容
 * @returns {{error: string, defects: Array}|null}
 */
function projectGodotWriteGuard(before, next) {
  if (findProjectFileDefects(before).length > 0) return null
  const defects = findProjectFileDefects(next)
  if (defects.length === 0) return null
  const first = defects[0]
  return {
    error: 'refusing to write project.godot: line ' + first.line + ' - ' + first.reason
      + ' (nothing was written; Godot would abandon the whole file)',
    defects: defects,
  }
}

/**
 * @param {Function} defineTool 由 makeDefineTool(rt) 生成
 * @param {object}   rt         createRuntime() 的能力集合
 * @returns {Array}  官方工具定义数组
 */
export function createProjectTools(defineTool, rt) {
  async function projectOf(args, exec) {
    if (typeof rt.resolveProjectPath === 'function') return await rt.resolveProjectPath(args.project_path, exec)
    const root = await rt.getWorkspaceRoot(exec)
    return args.project_path || root
  }

  return [
    defineTool({
      name: 'godot_project_op',
      description: 'One entry point for Godot project-file work; `operation` selects the branch and `params` carries that branch\'s keys (unknown keys are rejected, not ignored). Relative project_path values (including ".") resolve against the workspace root. create_project {project_name, directory?, dotnet?, features?} scaffolds a new project; when project_path is omitted it creates a new subfolder named after project_name under the workspace (e.g. Neon Shaker -> neon_shaker/) unless directory gives another relative subfolder, and returns the final project_path; pass project_path explicitly to target that exact folder. features accepts an array, a comma string or a raw PackedStringArray(...) and always lands as a valid non-empty value (the engine version is read from the real Godot binary, never hardcoded). create_script {script_path, extends?, class_name?, methods?, source?} writes a GDScript file from a template or explicit source. Every project.godot write is checked first and refused if Godot could not parse it. set_setting {section, key, value, value_type?} writes one project.godot key, creating the section when missing; value_type is auto|raw|string|bool|int|float|string_array|vector2i. manage_autoloads {action: list|add|remove, name?, script_path?, enabled?} edits autoload singletons. manage_input_map {action: list|add|remove, action_name?, key?, keycode?, deadzone?} edits input actions using Godot 4 physical_keycode. manage_export_presets {action: list|add|remove, name?, platform?, runnable?} edits export_presets.cfg. export {preset_name, output_path, debug?, godot_path?} runs the headless export.',
      required: ['operation'],
      properties: {
        operation: { type: 'string', enum: PROJECT_OPS, description: 'Branch to run' },
        params: { type: 'object', additionalProperties: true, description: 'Keys accepted by that operation (see the description)' },
        project_path: { type: 'string', description: 'Godot project path (default: current session workspace; relative values resolve against the workspace root)' },
      },
      timeoutMs: 130000,
      async execute(args, exec) {
        const operation = String(args.operation)
        const picked = pickParams(operation, args.params)
        if (picked.error) return { error: picked.error }
        const p = picked.params

        const projectPath = await projectOf(args, exec)
        if (!projectPath && operation !== 'create_project') {
          return { error: 'project_path is required (workspace root unavailable)' }
        }

        if (operation === 'create_project') return await createProject(args, p, exec)
        if (operation === 'create_script') return await createScript(projectPath, p)
        if (operation === 'export') return await exportProject(projectPath, p, exec)

        const content = await rt.readProjectFile(projectPath, 'project.godot')
        if (content === null) return { error: 'project.godot not found at ' + projectPath }

        if (operation === 'set_setting') return await setSetting(projectPath, content, p)
        if (operation === 'manage_autoloads') return await manageAutoloads(projectPath, content, p)
        if (operation === 'manage_input_map') return await manageInputMap(projectPath, content, p)
        if (operation === 'manage_export_presets') return await manageExportPresets(projectPath, p)
        return { error: 'unsupported operation: ' + operation }
      },
    }),
  ]

  // ── create_project ───────────────────────────────────────────────────────
  async function createProject(args, p, exec) {
    const projectName = String(p.project_name || '').trim()
    if (!projectName) return { error: 'project_name is required' }
    const explicitBase = args.project_path !== undefined && args.project_path !== null && String(args.project_path).trim() !== ''
    const basePath = explicitBase
      ? (typeof rt.resolveProjectPath === 'function' ? await rt.resolveProjectPath(args.project_path, exec) : String(args.project_path))
      : await rt.getWorkspaceRoot(exec)
    if (!basePath) return { error: 'project_path is required (workspace root unavailable)' }
    await rt.getWorkspaceRoot(exec) // prime sessionWorkspace for the fs sandbox policy

    // 默认不在 workspace 根目录铺开：未显式给 project_path 时，按项目名建
    // 子目录（Neon Shaker -> <workspace>/neon_shaker）；directory 可显式指定
    // 相对子目录；显式给 project_path 时保持旧行为，直接写在该目录下。
    let targetPath = basePath
    let targetSource = 'project_path'
    let targetSubdir = ''
    const directory = p.directory === undefined || p.directory === null ? '' : String(p.directory).trim()
    if (directory) {
      const sub = normalizeSubdirectory(directory)
      if (sub === null) return { error: 'directory must be a relative folder path without "..", a drive letter, or reserved characters: "' + directory + '"' }
      targetPath = joinPath(basePath, sub)
      targetSubdir = sub
      targetSource = 'directory'
    } else if (!explicitBase) {
      const slug = slugForProject(projectName)
      targetPath = joinPath(basePath, slug)
      targetSubdir = slug
      targetSource = 'project_name'
    }
    await rt.ensureDir(targetPath)
    const existing = await rt.readProjectFile(targetPath, 'project.godot')
    if (existing !== null) {
      return {
        error: 'project.godot already exists at ' + targetPath,
        project_path: targetPath,
        hint: 'Pass directory (relative to the workspace) or project_path to choose another folder.',
      }
    }
    const isDotnet = p.dotnet === true

    // config/features 必须是一个**合法的非空**值：Godot 解析到空值会放弃整个
    // project.godot（不是只丢这一行），于是 application / autoload / input 全部
    // 消失，后续所有校验都变成"Identifier not declared"。版本号也不再硬编码
    // "4.7"，而是取自真实引擎；取不到就整行省略，让 Godot 自己补。
    let engineVersion = null
    try {
      const gp = await rt.resolveGodotPath()
      if (gp && typeof rt.getEngineVersion === 'function') {
        engineVersion = await rt.getEngineVersion(gp, targetPath, exec.signal)
      }
    } catch (e) {}
    const features = normalizeFeatures(p.features, { version: engineVersion, dotnet: isDotnet })

    const asm = projectName.replace(/[^A-Za-z0-9_]/g, '_').replace(/^[0-9]/, '_')
    let content = '; Engine configuration file.\n; Generated by godot-bridge.\n\nconfig_version=5\n\n[application]\n\nconfig/name=' + JSON.stringify(projectName) + '\n'
    if (features.value !== null) content += 'config/features=' + features.value + '\n'
    if (isDotnet) content += '\n[dotnet]\n\nproject/assembly_name=' + JSON.stringify(asm) + '\n'

    // 落盘前的最后一道闸：写出一个 Godot 打不开的 project.godot，比写失败更糟
    // ——它会让后续每一次 set_setting / autoload / validate 都给出误导性的错误。
    const defects = findProjectFileDefects(content)
    if (defects.length > 0) {
      const first = defects[0]
      return {
        error: 'refusing to write project.godot: line ' + first.line + ' - ' + first.reason
          + ' (generated file would not parse; nothing was written)',
        defects: defects,
      }
    }

    try {
      await rt.writeProjectFile(targetPath, 'project.godot', content)
      if (isDotnet) {
        const csproj = '<Project Sdk="Godot.NET.Sdk/4.4.0">\n  <PropertyGroup>\n    <TargetFramework>net8.0</TargetFramework>\n    <EnableDynamicLoading>true</EnableDynamicLoading>\n    <Nullable>enable</Nullable>\n    <RootNamespace>' + asm + '</RootNamespace>\n  </PropertyGroup>\n</Project>\n'
        await rt.writeProjectFile(targetPath, asm + '.csproj', csproj)
      }
    } catch (e) {
      return { error: 'write failed: ' + String((e && e.message) || e) }
    }
    const result = {
      success: true,
      project_path: targetPath,
      project_name: projectName,
      dotnet: isDotnet,
      engine_version: engineVersion,
      features: features.value,
    }
    if (targetSubdir) result.directory = targetSubdir
    if (targetSource === 'project_name') {
      result.note = 'project_path was omitted, so the project was created in a new subfolder named after project_name. Pass project_path to target a specific folder, or directory to pick another subfolder.'
    }
    if (features.notes.length > 0) result.notes = features.notes
    return result
  }

  // ── create_script ────────────────────────────────────────────────────────
  async function createScript(projectPath, p) {
    const scriptPath = String(p.script_path || '')
    if (!/\.gd$/i.test(scriptPath)) return { error: 'script_path must end with .gd' }
    let source = p.source
    if (!source) {
      const ext = p.extends || 'Node'
      const lines = ['extends ' + ext, '']
      if (p.class_name) lines.splice(1, 0, 'class_name ' + p.class_name)
      if (Array.isArray(p.methods)) {
        const overrides = {
          '_ready': 'func _ready() -> void:',
          '_process': 'func _process(delta: float) -> void:',
          '_physics_process': 'func _physics_process(delta: float) -> void:',
          '_input': 'func _input(event: InputEvent) -> void:',
          '_unhandled_input': 'func _unhandled_input(event: InputEvent) -> void:',
          '_enter_tree': 'func _enter_tree() -> void:',
          '_exit_tree': 'func _exit_tree() -> void:',
        }
        for (const m of p.methods) { lines.push('', overrides[m] || ('func ' + m + '():'), '\tpass') }
      }
      source = lines.join('\n') + '\n'
    }
    const slash = scriptPath.lastIndexOf('/')
    const dir = slash > 0 ? projectPath + '/' + scriptPath.slice(0, slash) : projectPath
    await rt.ensureDir(dir)
    try {
      await rt.writeProjectFile(projectPath, scriptPath, source)
    } catch (e) {
      return { error: 'write failed: ' + String((e && e.message) || e) }
    }
    return { success: true, script_path: scriptPath }
  }

  // ── set_setting ──────────────────────────────────────────────────────────
  async function setSetting(projectPath, content, p) {
    if (!p.section || !p.key || p.value === undefined) {
      return { error: 'section, key and value are required for set_setting' }
    }
    let parsedValue = p.value
    if (p.value_type !== 'raw') {
      try { parsedValue = JSON.parse(p.value) } catch (e) { parsedValue = p.value }
    }
    const type = p.value_type === 'auto' ? undefined : p.value_type
    const line = serializeGodotValue(parsedValue, type)
    const next = setSectionKey(content, p.section, p.key, line)
    const blocked = projectGodotWriteGuard(content, next)
    if (blocked) return blocked
    try {
      await rt.writeProjectFile(projectPath, 'project.godot', next)
    } catch (e) {
      return { error: 'write failed: ' + String((e && e.message) || e) }
    }
    return { success: true, section: p.section, key: p.key, value: line, project_path: projectPath }
  }

  // ── manage_autoloads ─────────────────────────────────────────────────────
  async function manageAutoloads(projectPath, content, p) {
    if (p.action === 'list') {
      const block = getSection(content, 'autoload')
      const autoloads = {}
      if (block) {
        for (const raw of block.split('\n')) {
          const kv = raw.trim().match(/^([^=]+)=(.*)$/)
          if (kv) autoloads[kv[1].trim()] = kv[2].trim()
        }
      }
      return { success: true, autoloads: autoloads }
    }
    if (!p.name) return { error: 'name is required for add/remove' }
    if (p.action === 'add') {
      if (!p.script_path) return { error: 'script_path is required for add' }
      const star = p.enabled === false ? '' : '*'
      const value = '"' + star + String(p.script_path) + '"'
      const next = setSectionKey(content, 'autoload', p.name, value)
      const blocked = projectGodotWriteGuard(content, next)
      if (blocked) return blocked
      try {
        await rt.writeProjectFile(projectPath, 'project.godot', next)
      } catch (e) {
        return { error: 'write failed: ' + String((e && e.message) || e) }
      }
      return { success: true, name: p.name, path: star + p.script_path }
    }
    const next = removeSectionKey(content, 'autoload', p.name)
    try {
      await rt.writeProjectFile(projectPath, 'project.godot', next)
    } catch (e) {
      return { error: 'write failed: ' + String((e && e.message) || e) }
    }
    return { success: true, name: p.name, removed: true }
  }

  // ── manage_input_map ─────────────────────────────────────────────────────
  async function manageInputMap(projectPath, content, p) {
    if (p.action === 'list') {
      const block = getSection(content, 'input')
      const actions = {}
      if (block) {
        for (const raw of block.split('\n')) {
          const kv = raw.trim().match(/^([^=]+)=(.*)$/)
          if (kv) actions[kv[1].trim()] = kv[2].trim()
        }
      }
      return { success: true, actions: actions }
    }
    if (!p.action_name) return { error: 'action_name is required for add/remove' }
    if (p.action === 'add') {
      const deadzone = p.deadzone !== undefined ? p.deadzone : 0.5
      const keycode = p.keycode !== undefined ? p.keycode : keyToGodotKeycode(p.key)
      if (!keycode) return { error: 'unknown key: ' + p.key + ' (pass keycode explicitly)' }
      const evt = inputEventObject(keycode)
      const esc = String(p.action_name).replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
      const blockRe = new RegExp('^' + esc + '\\s*=\\s*\\{[\\s\\S]*?\\}\\s*$', 'm')
      let next
      const existing = content.match(blockRe)
      if (existing) {
        const block = existing[0]
        const dzMatch = block.match(/"deadzone"\s*:\s*([\d.eE+-]+)/)
        const dz = dzMatch ? dzMatch[1] : String(deadzone)
        const eventsMatch = block.match(/"events"\s*:\s*\[([\s\S]*)\]\s*\}\s*$/)
        const existingEvents = eventsMatch ? eventsMatch[1] : ''
        let merged = existingEvents
        const dup = new RegExp('"physical_keycode"\\s*:\\s*' + keycode + '\\b')
        if (!dup.test(existingEvents)) {
          merged = existingEvents.trim().length > 0 ? existingEvents + ', ' + evt : evt
        }
        const newBlock = merged.trim().length > 0
          ? p.action_name + '={"deadzone": ' + dz + ', "events": [' + merged + ']}'
          : p.action_name + '={"deadzone": ' + dz + '}'
        next = content.replace(blockRe, newBlock)
      } else {
        next = setSectionKey(content, 'input', p.action_name,
          '{"deadzone": ' + deadzone + ', "events": [' + evt + ']}')
      }
      const blocked = projectGodotWriteGuard(content, next)
      if (blocked) return blocked
      try {
        await rt.writeProjectFile(projectPath, 'project.godot', next)
      } catch (e) {
        return { error: 'write failed: ' + String((e && e.message) || e) }
      }
      return { success: true, action: p.action_name, keycode: keycode, note: 'Godot 4 physical_keycode (KEY_SPECIAL=4194304)' }
    }
    const next = removeSectionKey(content, 'input', p.action_name)
    try {
      await rt.writeProjectFile(projectPath, 'project.godot', next)
    } catch (e) {
      return { error: 'write failed: ' + String((e && e.message) || e) }
    }
    return { success: true, action: p.action_name, removed: true }
  }

  // ── manage_export_presets ────────────────────────────────────────────────
  async function manageExportPresets(projectPath, p) {
    if (p.action === 'list') {
      const content = await rt.readProjectFile(projectPath, 'export_presets.cfg')
      if (content === null) return { success: true, presets: [] }
      const presets = []
      const names = Array.from(content.matchAll(/name="([^"]+)"/g), function (m) { return m[1] })
      const platforms = Array.from(content.matchAll(/platform="([^"]+)"/g), function (m) { return m[1] })
      for (let i = 0; i < names.length; i++) presets.push({ name: names[i], platform: platforms[i] || 'unknown' })
      return { success: true, presets: presets }
    }
    if (p.action === 'add') {
      if (!p.name || !p.platform) return { error: 'name and platform are required for add' }
      const runnable = p.runnable ? 'true' : 'false'
      const block = '\n[preset.' + Date.now() + ']\n\nname="' + p.name + '"\nplatform="' + p.platform + '"\nrunnable=' + runnable + '\n'
      const existing = await rt.readProjectFile(projectPath, 'export_presets.cfg')
      const next = (existing || '') + block
      try {
        await rt.writeProjectFile(projectPath, 'export_presets.cfg', next)
      } catch (e) {
        return { error: 'write failed: ' + String((e && e.message) || e) }
      }
      return { success: true, preset: p.name, platform: p.platform }
    }
    if (!p.name) return { error: 'name is required for remove' }
    const content = await rt.readProjectFile(projectPath, 'export_presets.cfg')
    if (content === null) return { error: 'No export_presets.cfg found' }
    const esc = String(p.name).replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
    const pattern = new RegExp('\\[preset\\.[^\\]]+\\]\\s*\\n[\\s\\S]*?name="' + esc + '"[\\s\\S]*?(?=\\[preset\\.|$)', 'g')
    const next = content.replace(pattern, '')
    try {
      await rt.writeProjectFile(projectPath, 'export_presets.cfg', next)
    } catch (e) {
      return { error: 'write failed: ' + String((e && e.message) || e) }
    }
    return { success: true, preset: p.name, removed: true }
  }

  // ── export ───────────────────────────────────────────────────────────────
  async function exportProject(projectPath, p, exec) {
    if (!p.preset_name || !p.output_path) {
      return { error: 'preset_name and output_path are required for export' }
    }
    const gp = await rt.resolveGodotPath(p.godot_path)
    if (!gp) return { error: GODOT_PATH_GUIDANCE }
    // 未导入的贴图/模型会让导出静默缺资源；有可导入资源但缺 .godot/imported 时先补导入。
    let importInfo = null
    if (typeof rt.ensureProjectImported === 'function') {
      try {
        importInfo = await rt.ensureProjectImported(gp, projectPath, exec.signal)
      } catch (e) {
        importInfo = { performed: true, success: false, reason: 'error', error: String((e && e.message) || e) }
      }
    }
    const flag = p.debug ? '--export-debug' : '--export-release'
    const res = await rt.runGodotHeadless(gp, projectPath, [flag, String(p.preset_name), String(p.output_path)], exec.signal)
    if (res.spawnError) return { error: 'export spawn failed: ' + res.spawnError }
    const failed = res.err.indexOf('ERROR') >= 0 && res.exitCode !== 0
    const diagnosis = rt.diagnoseCrash(res.out, res.err)
    return {
      success: !failed,
      preset: p.preset_name,
      output: p.output_path,
      exit_code: res.exitCode,
      stdout: res.out,
      stderr: res.err,
      ...autoImportResultFields(importInfo),
      ...(diagnosis || {}),
    }
  }
}
