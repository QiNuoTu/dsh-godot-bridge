# 2. 标准项目结构

> `godot-4-development` 主技能的通用参考。主文件见 `../SKILL.md`。

```
project.godot            # 项目配置文件（文本，含主场景、输入映射、渲染器、自动加载）
export_presets.cfg       # 导出预设（编辑器导出后生成）
icon.svg                 # 项目图标
assets/                  # 美术、音频、字体等原始素材
  images/  audio/  fonts/  models/  shaders/
scenes/                  # 场景文件 .tscn
scripts/                 # GDScript / C#
autoload/                # 单例脚本
src/ 或 addons/          # 插件
```

`project.godot` 关键区段示例：
```ini
config_version=5
[application]
config/name="My Game"
run/main_scene="res://scenes/main.tscn"
config/features=PackedStringArray("4.4", "Forward Plus")

[autoload]
Game="*res://autoload/game.gd"        # 自动加载单例（带 * 表示单例模式）

[input]
move_left={ "deadzone": 0.5, "events": [Object(InputEventKey,"physical_keycode":65) ] }

[rendering]
renderer/rendering_method="forward_plus"   # forward_plus | mobile | gl_compatibility
renderer/rendering_method.mobile="mobile"
renderer/rendering_method.web="gl_compatibility"
```
