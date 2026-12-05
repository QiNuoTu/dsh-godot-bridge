/**
 * godot-bridge — 工具定义：项目文件与导出工具（7 个）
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
import { engineWriter, godot, setGodot } from '../lib/state.mjs'

/**
 * @param {Function} defineTool 由 makeDefineTool(rt) 生成
 * @param {object}   rt         createRuntime() 的能力集合
 * @returns {Array}  官方工具定义数组
 */
export function createProjectTools(defineTool, rt) {
  return [
    defineTool({
      name: 'godot_set_project_setting',
      description: 'Set one key inside a project.godot section (creates the section when missing). Covers modify_project_settings; set_main_scene (application / run/main_scene); manage_layers (layer_names / 2d_render/layer_1); manage_plugins (editor_plugins / enabled); manage_translations (internationalization / ...). value_type serializes the JSON value into Godot syntax: string (quoted), string_array (PackedStringArray), bool, int/float, vector2i; raw passes it through unchanged.',
      required: ['section', 'key', 'value'],
      properties: {
        section: { type: 'string', description: 'project.godot section, e.g. application, rendering, layer_names, editor_plugins, internationalization' },
        key: { type: 'string', description: 'Setting key inside the section, e.g. run/main_scene, 2d_render/layer_1' },
        value: { type: 'string', description: 'Value: JSON (e.g. ["a","b"] for string_array, true, 5) or plain text' },
        value_type: { type: 'string', enum: ['auto', 'raw', 'string', 'bool', 'int', 'float', 'string_array', 'vector2i'], description: 'How to serialize value (default auto-detects JSON)' },
        project_path: { type: 'string', description: 'Godot project path (default: current session workspace)' },
      },
      async execute(args, exec) {
        const root = await rt.getWorkspaceRoot(exec)
        const projectPath = args.project_path || root
        if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
        const content = await rt.readProjectFile(projectPath, 'project.godot')
        if (content === null) return { error: 'project.godot not found at ' + projectPath }
        let parsedValue = args.value
        if (args.value_type !== 'raw') {
          try { parsedValue = JSON.parse(args.value) } catch (e) { parsedValue = args.value }
        }
        const type = args.value_type === 'auto' ? undefined : args.value_type
        const line = serializeGodotValue(parsedValue, type)
        const next = setSectionKey(content, args.section, args.key, line)
        try {
          await rt.writeProjectFile(projectPath, 'project.godot', next)
        } catch (e) {
          return { error: 'write failed: ' + String((e && e.message) || e) }
        }
        return { success: true, section: args.section, key: args.key, value: line, project_path: projectPath }
      },
    }),

    defineTool({
      name: 'godot_manage_autoloads',
      description: 'List / add / remove autoload singletons in project.godot. Add writes Name="*res://path.gd" (the "*" prefix marks the singleton enabled).',
      required: ['action'],
      properties: {
        action: { type: 'string', enum: ['list', 'add', 'remove'], description: 'Operation' },
        name: { type: 'string', description: 'Autoload singleton name (add/remove)' },
        script_path: { type: 'string', description: 'Script path with res:// prefix (add), e.g. res://autoload/game_state.gd' },
        enabled: { type: 'boolean', description: 'Singleton enabled ("*" prefix). Default true.' },
        project_path: { type: 'string', description: 'Godot project path (default: current session workspace)' },
      },
      async execute(args, exec) {
        const root = await rt.getWorkspaceRoot(exec)
        const projectPath = args.project_path || root
        if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
        const content = await rt.readProjectFile(projectPath, 'project.godot')
        if (content === null) return { error: 'project.godot not found at ' + projectPath }
        if (args.action === 'list') {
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
        if (!args.name) return { error: 'name is required for add/remove' }
        if (args.action === 'add') {
          if (!args.script_path) return { error: 'script_path is required for add' }
          const star = args.enabled === false ? '' : '*'
          const value = '"' + star + String(args.script_path) + '"'
          const next = setSectionKey(content, 'autoload', args.name, value)
          try {
            await rt.writeProjectFile(projectPath, 'project.godot', next)
          } catch (e) {
            return { error: 'write failed: ' + String((e && e.message) || e) }
          }
          return { success: true, name: args.name, path: star + args.script_path }
        }
        const next = removeSectionKey(content, 'autoload', args.name)
        try {
          await rt.writeProjectFile(projectPath, 'project.godot', next)
        } catch (e) {
          return { error: 'write failed: ' + String((e && e.message) || e) }
        }
        return { success: true, name: args.name, removed: true }
      },
    }),

    defineTool({
      name: 'godot_manage_input_map',
      description: 'List / add / remove input actions in project.godot [input]. Add serializes an InputEventKey with the correct Godot 4 physical_keycode (KEY_SPECIAL=4194304; ASCII keys use their ASCII value) — godot-mcp used the Godot 3 baseline (16777216), which silently broke special-key bindings.',
      required: ['action'],
      properties: {
        action: { type: 'string', enum: ['list', 'add', 'remove'], description: 'Operation' },
        action_name: { type: 'string', description: 'Input action name (add/remove), e.g. jump' },
        key: { type: 'string', description: 'Key name for add, e.g. W, SPACE, ENTER, SHIFT, F3' },
        keycode: { type: 'number', description: 'Explicit physical_keycode override (overrides key)' },
        deadzone: { type: 'number', description: 'Action deadzone (default 0.5)' },
        project_path: { type: 'string', description: 'Godot project path (default: current session workspace)' },
      },
      async execute(args, exec) {
        const root = await rt.getWorkspaceRoot(exec)
        const projectPath = args.project_path || root
        if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
        const content = await rt.readProjectFile(projectPath, 'project.godot')
        if (content === null) return { error: 'project.godot not found at ' + projectPath }
        if (args.action === 'list') {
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
        if (!args.action_name) return { error: 'action_name is required for add/remove' }
        if (args.action === 'add') {
          const deadzone = args.deadzone !== undefined ? args.deadzone : 0.5
          const keycode = args.keycode !== undefined ? args.keycode : keyToGodotKeycode(args.key)
          if (!keycode) return { error: 'unknown key: ' + args.key + ' (pass keycode explicitly)' }
          const evt = inputEventObject(keycode)
          const esc = args.action_name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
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
              ? args.action_name + '={"deadzone": ' + dz + ', "events": [' + merged + ']}'
              : args.action_name + '={"deadzone": ' + dz + '}'
            next = content.replace(blockRe, newBlock)
          } else {
            next = setSectionKey(content, 'input', args.action_name,
              '{"deadzone": ' + deadzone + ', "events": [' + evt + ']}')
          }
          try {
            await rt.writeProjectFile(projectPath, 'project.godot', next)
          } catch (e) {
            return { error: 'write failed: ' + String((e && e.message) || e) }
          }
          return { success: true, action: args.action_name, keycode: keycode, note: 'Godot 4 physical_keycode (KEY_SPECIAL=4194304)' }
        }
        const next = removeSectionKey(content, 'input', args.action_name)
        try {
          await rt.writeProjectFile(projectPath, 'project.godot', next)
        } catch (e) {
          return { error: 'write failed: ' + String((e && e.message) || e) }
        }
        return { success: true, action: args.action_name, removed: true }
      },
    }),

    defineTool({
      name: 'godot_manage_export_presets',
      description: 'List / add / remove export presets in export_presets.cfg. Add creates a bare [preset.<ts>] block with name/platform/runnable; fill in the platform options manually afterwards (or use the editor).',
      required: ['action'],
      properties: {
        action: { type: 'string', enum: ['list', 'add', 'remove'], description: 'Operation' },
        name: { type: 'string', description: 'Preset name (add/remove)' },
        platform: { type: 'string', description: 'Platform id for add, e.g. Windows Desktop, Linux, macOS, Web' },
        runnable: { type: 'boolean', description: 'runnable flag (default false)' },
        project_path: { type: 'string', description: 'Godot project path (default: current session workspace)' },
      },
      async execute(args, exec) {
        const root = await rt.getWorkspaceRoot(exec)
        const projectPath = args.project_path || root
        if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
        if (args.action === 'list') {
          const content = await rt.readProjectFile(projectPath, 'export_presets.cfg')
          if (content === null) return { success: true, presets: [] }
          const presets = []
          const names = Array.from(content.matchAll(/name="([^"]+)"/g), function (m) { return m[1] })
          const platforms = Array.from(content.matchAll(/platform="([^"]+)"/g), function (m) { return m[1] })
          for (let i = 0; i < names.length; i++) presets.push({ name: names[i], platform: platforms[i] || 'unknown' })
          return { success: true, presets: presets }
        }
        if (args.action === 'add') {
          if (!args.name || !args.platform) return { error: 'name and platform are required for add' }
          const runnable = args.runnable ? 'true' : 'false'
          const block = '\n[preset.' + Date.now() + ']\n\nname="' + args.name + '"\nplatform="' + args.platform + '"\nrunnable=' + runnable + '\n'
          const existing = await rt.readProjectFile(projectPath, 'export_presets.cfg')
          const next = (existing || '') + block
          try {
            await rt.writeProjectFile(projectPath, 'export_presets.cfg', next)
          } catch (e) {
            return { error: 'write failed: ' + String((e && e.message) || e) }
          }
          return { success: true, preset: args.name, platform: args.platform }
        }
        if (!args.name) return { error: 'name is required for remove' }
        const content = await rt.readProjectFile(projectPath, 'export_presets.cfg')
        if (content === null) return { error: 'No export_presets.cfg found' }
        const esc = args.name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
        const pattern = new RegExp('\\[preset\\.[^\\]]+\\]\\s*\\n[\\s\\S]*?name="' + esc + '"[\\s\\S]*?(?=\\[preset\\.|$)', 'g')
        const next = content.replace(pattern, '')
        try {
          await rt.writeProjectFile(projectPath, 'export_presets.cfg', next)
        } catch (e) {
          return { error: 'write failed: ' + String((e && e.message) || e) }
        }
        return { success: true, preset: args.name, removed: true }
      },
    }),

    defineTool({
      name: 'godot_create_script',
      description: 'Create a GDScript file from a template (extends, optional class_name, method stubs) or from explicit source.',
      required: ['script_path'],
      properties: {
        script_path: { type: 'string', description: 'Script path relative to project, e.g. scripts/player.gd' },
        extends: { type: 'string', description: 'Base class (default Node)' },
        class_name: { type: 'string', description: 'Optional class_name' },
        methods: { type: 'array', items: { type: 'string' }, description: 'Method stubs to include' },
        source: { type: 'string', description: 'Full source code (overrides template)' },
        project_path: { type: 'string', description: 'Godot project path (default: current session workspace)' },
      },
      async execute(args, exec) {
        const root = await rt.getWorkspaceRoot(exec)
        const projectPath = args.project_path || root
        if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
        const scriptPath = String(args.script_path || '')
        if (!/\.gd$/i.test(scriptPath)) return { error: 'script_path must end with .gd' }
        let source = args.source
        if (!source) {
          const ext = args.extends || 'Node'
          const lines = ['extends ' + ext, '']
          if (args.class_name) lines.splice(1, 0, 'class_name ' + args.class_name)
          if (Array.isArray(args.methods)) {
            const overrides = {
              '_ready': 'func _ready() -> void:',
              '_process': 'func _process(delta: float) -> void:',
              '_physics_process': 'func _physics_process(delta: float) -> void:',
              '_input': 'func _input(event: InputEvent) -> void:',
              '_unhandled_input': 'func _unhandled_input(event: InputEvent) -> void:',
              '_enter_tree': 'func _enter_tree() -> void:',
              '_exit_tree': 'func _exit_tree() -> void:',
            }
            for (const m of args.methods) { lines.push('', overrides[m] || ('func ' + m + '():'), '\tpass') }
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
      },
    }),

    defineTool({
      name: 'godot_create_project',
      description: 'Scaffold a new Godot project: creates the directory and a minimal project.godot (optionally a Godot .NET C# project with .csproj).',
      required: ['project_path', 'project_name'],
      properties: {
        project_path: { type: 'string', description: 'Directory to create the project in (must be writable by this session)' },
        project_name: { type: 'string', description: 'Project name (also used as config/name)' },
        dotnet: { type: 'boolean', description: 'Scaffold a Godot .NET (C#) project' },
        features: { type: 'string', description: 'config/features value override (default PackedStringArray("4.7") or with "C#")' },
      },
      async execute(args, exec) {
        const projectPath = String(args.project_path || '')
        const projectName = String(args.project_name || '')
        if (!projectPath || !projectName) return { error: 'project_path and project_name are required' }
        await rt.getWorkspaceRoot(exec) // prime sessionWorkspace for the fs sandbox policy
        await rt.ensureDir(projectPath)
        const existing = await rt.readProjectFile(projectPath, 'project.godot')
        if (existing !== null) return { error: 'project.godot already exists at ' + projectPath }
        const isDotnet = args.dotnet === true
        const features = args.features || (isDotnet ? 'PackedStringArray("4.7", "C#")' : 'PackedStringArray("4.7")')
        const asm = projectName.replace(/[^A-Za-z0-9_]/g, '_').replace(/^[0-9]/, '_')
        let content = '; Engine configuration file.\n; Generated by godot-bridge.\n\nconfig_version=5\n\n[application]\n\nconfig/name="' + projectName + '"\nconfig/features=' + features + '\n'
        if (isDotnet) content += '\n[dotnet]\n\nproject/assembly_name="' + asm + '"\n'
        try {
          await rt.writeProjectFile(projectPath, 'project.godot', content)
          if (isDotnet) {
            const csproj = '<Project Sdk="Godot.NET.Sdk/4.4.0">\n  <PropertyGroup>\n    <TargetFramework>net8.0</TargetFramework>\n    <EnableDynamicLoading>true</EnableDynamicLoading>\n    <Nullable>enable</Nullable>\n    <RootNamespace>' + asm + '</RootNamespace>\n  </PropertyGroup>\n</Project>\n'
            await rt.writeProjectFile(projectPath, asm + '.csproj', csproj)
          }
        } catch (e) {
          return { error: 'write failed: ' + String((e && e.message) || e) }
        }
        return { success: true, project_path: projectPath, project_name: projectName, dotnet: isDotnet }
      },
    }),

    defineTool({
      name: 'godot_export_project',
      description: 'Export the project headlessly: godot --headless --path <project> --export-debug|--export-release <preset> <output>. Requires an export preset (see godot_manage_export_presets).',
      required: ['preset_name', 'output_path'],
      properties: {
        preset_name: { type: 'string', description: 'Export preset name' },
        output_path: { type: 'string', description: 'Output file path' },
        debug: { type: 'boolean', description: 'Use --export-debug (default false → --export-release)' },
        project_path: { type: 'string', description: 'Godot project path (default: current session workspace)' },
        godot_path: { type: 'string', description: 'Godot executable (default: the godotPath setting, then the godot command on PATH)' },
      },
      timeoutMs: 130000,
      async execute(args, exec) {
        const root = await rt.getWorkspaceRoot(exec)
        const projectPath = args.project_path || root
        if (!projectPath) return { error: 'project_path is required (workspace root unavailable)' }
        const gp = await rt.resolveGodotPath(args.godot_path)
        if (!gp) return { error: GODOT_PATH_GUIDANCE }
        const flag = args.debug ? '--export-debug' : '--export-release'
        const res = await rt.runGodotHeadless(gp, projectPath, [flag, String(args.preset_name), String(args.output_path)], exec.signal)
        if (res.spawnError) return { error: 'export spawn failed: ' + res.spawnError }
        const failed = res.err.indexOf('ERROR') >= 0 && res.exitCode !== 0
        const diagnosis = rt.diagnoseCrash(res.out, res.err)
        return {
          success: !failed,
          preset: args.preset_name,
          output: args.output_path,
          exit_code: res.exitCode,
          stdout: res.out,
          stderr: res.err,
          ...(diagnosis || {}),
        }
      },
    }),
  ]
}
