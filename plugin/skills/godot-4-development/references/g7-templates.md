# 7. 常用代码模板

> `godot-4-development` 主技能的通用参考。主文件见 `../SKILL.md`。

```gdscript
# --- 2D 玩家（CharacterBody2D）---
extends CharacterBody2D
@export var speed := 300.0
@export var jump_velocity := -400.0
func _physics_process(delta: float) -> void:
    if not is_on_floor():
        velocity += get_gravity() * delta
    if Input.is_action_just_pressed("jump") and is_on_floor():
        velocity.y = jump_velocity
    var dir := Input.get_axis("move_left", "move_right")
    velocity.x = dir * speed
    move_and_slide()

# --- 摄像机跟随 ---
extends Camera2D
@export var target_path: NodePath
@onready var target := get_node(target_path)
func _process(delta: float) -> void:
    if target: global_position = target.global_position
# 开启 position_smoothing_enabled 可获得平滑跟随

# --- 生成敌人 ---
@export var enemy_scene: PackedScene
func _on_timer_timeout() -> void:
    var e := enemy_scene.instantiate()
    e.global_position = Vector2(randf_range(0, 480), randf_range(0, 270))
    add_child(e)

# --- HTTP 请求 ---
func fetch(url: String) -> void:
    var http := HTTPRequest.new()
    add_child(http)
    http.request_completed.connect(func(_r, code, _h, body):
        if code == 200:
            var data = JSON.parse_string(body.get_string_from_utf8())
            print(data)
    )
    http.request(url)

# --- 场景切换 ---
get_tree().change_scene_to_file("res://scenes/game.tscn")

# --- 暂停 ---
get_tree().paused = true   # 暂停节点需 process_mode = PROCESS_MODE_ALWAYS / WHEN_PAUSED
```
