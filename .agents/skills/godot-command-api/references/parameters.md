# godot_command 参数与动作索引（自动生成，勿手改）

> 由 `scripts/gen-command-params.mjs` 从 `plugin/mcp_interaction_server.gd` 提取：
> dispatch 决定命令，`match action:` / `if action ==` 决定合法动作，
> 各分支内实际读取的 `params.get(...)` 决定键名。服务端改动后运行 `npm run docs:params`。

报错里的 `actions` 数组与本文档同源，所以「文档写什么、报错就说什么」。

## 带 action 的命令

### `play_animation`

| action | 该动作读取的键 |
| --- | --- |
| `play` | `animation` |
| `stop` | — |
| `pause` | — |
| `get_list` | — |

### `audio_play`

| action | 该动作读取的键 |
| --- | --- |
| `play` | `from_position` |
| `stop` | — |
| `pause` | — |
| `resume` | — |

### `tilemap`

| action | 该动作读取的键 |
| --- | --- |
| `set_cells` | `cells` |
| `get_cell` | `x` · `y` |
| `erase_cells` | `cells` |
| `get_used_cells` | `source_id` |

### `environment`

| action | 该动作读取的键 |
| --- | --- |
| `get` | — |
| `set` | `background_mode` · `background_color` · `ambient_light_color` · `ambient_light_energy` · `fog_enabled` · `fog_density` · `fog_light_color` · `glow_enabled` · `glow_intensity` · `glow_bloom` · `tonemap_mode` · `ssao_enabled` · `ssao_radius` · `ssao_intensity` · `ssr_enabled` · `brightness` · `contrast` · `saturation` |

### `manage_group`

| action | 该动作读取的键 |
| --- | --- |
| `add` | — |
| `remove` | — |
| `get_groups` | — |
| `list` | — |
| `clear_group` | — |

### `serialize_state`

| action | 该动作读取的键 |
| --- | --- |
| `save` | — |
| `load` | `data` |

### `bone_pose`

| action | 该动作读取的键 |
| --- | --- |
| `list` | — |
| `get` | — |
| `set` | `position` · `rotation` · `scale` |

### `viewport`

| action | 该动作读取的键 |
| --- | --- |
| `create` | `parent_path` · `width` · `height` · `transparent_bg` · `msaa` · `name` |
| `configure` | `node_path` · `width` · `height` · `transparent_bg` · `msaa` |
| `get` | `node_path` |

### `debug_draw`

| action | 该动作读取的键 |
| --- | --- |
| `line` | `from` · `to` |
| `sphere` | `center` · `radius` |
| `box` | `center` · `size` |
| `clear` | — |

### `websocket`

| action | 该动作读取的键 |
| --- | --- |
| `connect` | `url` · `timeout` |
| `disconnect` | — |
| `send` | `message` |
| `status` | — |

### `multiplayer`

| action | 该动作读取的键 |
| --- | --- |
| `create_server` | `port` · `max_clients` |
| `create_client` | `address` · `port` |
| `disconnect` | — |
| `status` | — |

### `rpc`

| action | 该动作读取的键 |
| --- | --- |
| `call` | `args` |
| `configure` | `mode` · `sync` · `channel` |

### `touch`

| action | 该动作读取的键 |
| --- | --- |
| `press` | — |
| `release` | — |
| `drag` | `to_x` · `to_y` · `steps` |

### `input_state`

| action | 该动作读取的键 |
| --- | --- |
| `query` | — |
| `warp_mouse` | `x` · `y` |
| `set_mouse_mode` | `mouse_mode` |

### `input_action`

| action | 该动作读取的键 |
| --- | --- |
| `set_strength` | `action_name` · `strength` |
| `add_action` | `action_name` · `key` |
| `remove_action` | `action_name` |
| `list` | — |

### `script`

| action | 该动作读取的键 |
| --- | --- |
| `get_source` | — |
| `attach` | `source` |
| `detach` | — |

### `window`

| action | 该动作读取的键 |
| --- | --- |
| `get` | — |

### `time_scale`

| action | 该动作读取的键 |
| --- | --- |
| `set` | `time_scale` |

### `world_settings`

| action | 该动作读取的键 |
| --- | --- |
| `set` | `gravity` · `physics_fps` |

### `csg`

| action | 该动作读取的键 |
| --- | --- |
| `create` | `parent_path` · `csg_type` · `operation` · `name` · `size` · `radius` · `height` |
| `configure` | `node_path` · `operation` |

### `multimesh`

| action | 该动作读取的键 |
| --- | --- |
| `create` | `parent_path` · `count` · `mesh_type` · `name` |
| `set_instance` | `node_path` · `index` · `transform` |
| `get_info` | `node_path` |

### `light_3d`

| action | 该动作读取的键 |
| --- | --- |
| `create` | `parent_path` · `light_type` · `color` · `energy` · `shadows` · `range` · `spot_angle` · `name` |
| `configure` | `node_path` · `color` · `energy` · `shadows` |

### `gridmap`

| action | 该动作读取的键 |
| --- | --- |
| `set_cell` | `x` · `y` · `z` · `item` · `orientation` |
| `get_cell` | `x` · `y` · `z` |
| `clear` | — |
| `get_used` | — |

### `path_3d`

| action | 该动作读取的键 |
| --- | --- |
| `create` | `parent_path` · `name` · `points` |
| `add_point` | `node_path` · `point` |
| `get_points` | `node_path` |
| `set_points` | `node_path` · `points` |

### `sky`

| action | 该动作读取的键 |
| --- | --- |
| `create` | — |

### `camera_attributes`

| action | 该动作读取的键 |
| --- | --- |
| `get` | — |

### `navigation_3d`

| action | 该动作读取的键 |
| --- | --- |
| `create` | `parent_path` · `cell_size` · `agent_radius` · `agent_height` · `name` |
| `bake` | `node_path` |

### `physics_3d`

| action | 该动作读取的键 |
| --- | --- |
| `ray` | `from` · `to` · `collision_mask` |
| `overlap` | `node_path` |

### `canvas`

| action | 该动作读取的键 |
| --- | --- |
| `create_layer` | `parent_path` · `layer` · `name` |
| `create_modulate` | `parent_path` · `color` · `name` |
| `configure` | `node_path` · `layer` · `offset` · `visible` · `color` |

### `canvas_draw`

| action | 该动作读取的键 |
| --- | --- |
| `clear` | — |

### `light_2d`

| action | 该动作读取的键 |
| --- | --- |
| `create_point` | `color` · `energy` · `range` · `name` |
| `create_directional` | `color` · `energy` · `name` |
| `create_occluder` | `points` · `name` |

### `parallax`

| action | 该动作读取的键 |
| --- | --- |
| `create_background` | `parent_path` · `name` |
| `add_layer` | `parent_path` · `motion_scale` · `motion_offset` · `mirroring` · `name` |
| `configure` | `node_path` · `scroll_offset` · `scroll_base_offset` · `motion_scale` · `motion_offset` · `mirroring` |

### `shape_2d`

| action | 该动作读取的键 |
| --- | --- |
| `add_point` | `point` |
| `set_points` | `points` |
| `clear` | — |
| `get_points` | — |

### `path_2d`

| action | 该动作读取的键 |
| --- | --- |
| `create` | `parent_path` · `name` · `points` |
| `add_point` | `node_path` · `point` |
| `get_points` | `node_path` |

### `physics_2d`

| action | 该动作读取的键 |
| --- | --- |
| `ray` | `from` · `to` · `collision_mask` |
| `overlap` | `node_path` |
| `point_query` | `position` · `point` · `collide_with_areas` · `collide_with_bodies` · `collision_mask` · `max_results` |
| `shape_query` | `shape_type` · `size` · `radius` · `position` · `collide_with_areas` · `collide_with_bodies` · `collision_mask` · `max_results` |

### `animation_tree`

| action | 该动作读取的键 |
| --- | --- |
| `travel` | `state_name` |
| `set_param` | `param_name` · `param_value` |
| `get_state` | — |

### `animation_control`

| action | 该动作读取的键 |
| --- | --- |
| `seek` | `position` |
| `queue` | `animation_name` |
| `set_speed` | `speed` |
| `stop` | — |
| `get_info` | — |

### `skeleton_ik`

| action | 该动作读取的键 |
| --- | --- |
| `start` | — |
| `stop` | — |
| `set_target` | `target` |

### `audio_effect`

| action | 该动作读取的键 |
| --- | --- |
| `list` | — |
| `add` | `effect_type` |
| `remove` | `index` |
| `configure` | `index` · `properties` · `enabled` |

### `audio_bus_layout`

| action | 该动作读取的键 |
| --- | --- |
| `list` | — |
| `add` | `bus_name` |
| `remove` | `bus_name` |
| `set_send` | `bus_name` · `send_to` |

### `audio_spatial`

| action | 该动作读取的键 |
| --- | --- |
| `get_info` | — |

### `locale`

| action | 该动作读取的键 |
| --- | --- |
| `get` | — |
| `set` | `locale` |
| `translate` | `key` |

### `ui_control`

| action | 该动作读取的键 |
| --- | --- |
| `grab_focus` | — |
| `release_focus` | — |
| `configure` | `tooltip` · `mouse_filter` · `min_size` · `anchor_preset` |
| `get_info` | — |

### `ui_text`

| action | 该动作读取的键 |
| --- | --- |
| `get` | — |
| `set` | `text` |
| `append` | `text` |
| `clear` | — |
| `bbcode` | `text` |

### `ui_popup`

| action | 该动作读取的键 |
| --- | --- |
| `popup_centered` | `size` |
| `popup` | — |
| `hide` | — |
| `get_info` | — |

### `ui_tree`

| action | 该动作读取的键 |
| --- | --- |
| `get_items` | — |
| `add` | `text` · `column` |

### `ui_item_list`

| action | 该动作读取的键 |
| --- | --- |
| `get_items` | — |
| `select` | `index` |
| `add` | `text` |
| `remove` | `index` |
| `clear` | — |

### `ui_tabs`

| action | 该动作读取的键 |
| --- | --- |
| `get_tabs` | — |
| `set_current` | `index` |
| `set_title` | `index` · `title` |

### `ui_menu`

| action | 该动作读取的键 |
| --- | --- |
| `get_items` | — |
| `add` | `text` · `id` |
| `remove` | `index` |
| `set_checked` | `index` · `checked` |
| `clear` | — |

### `ui_range`

| action | 该动作读取的键 |
| --- | --- |
| `get` | — |

### `render_settings`

| action | 该动作读取的键 |
| --- | --- |
| `get` | — |

### `resource`

| action | 该动作读取的键 |
| --- | --- |
| `load` | — |
| `save` | `node_path` · `property` |
| `exists` | — |

### `video`

| action | 该动作读取的键 |
| --- | --- |
| `play` | — |
| `pause` | — |
| `resume` | — |
| `stop` | — |
| `seek` | `position` |
| `get_status` | — |
| `create` | `parent_path` · `video_path` · `volume` · `autoplay` · `loop` · `name` |

### `terrain`

| action | 该动作读取的键 |
| --- | --- |
| `get_height` | `x` · `z` |
| `modify` | `x` · `z` · `radius` · `height_delta` |
| `paint` | `x` · `z` · `radius` · `color` |
| `create` | `parent_path` · `width` · `depth` · `max_height` · `height_data` · `name` |

## 不带 action 的命令

| command | 读取的键 |
| --- | --- |
| `batch` | `commands` |
| `screenshot` | `save_path` |
| `click` | `x` · `y` · `button` · `world_position` · `node_path` |
| `key_press` | `action` · `key` · `pressed` · `route` |
| `eval` | `code` |
| `wait` | `frames` · `frame_type` · `physics` |
| `mouse_move` | `x` · `y` · `relative_x` · `relative_y` |
| `get_ui_elements` | — |
| `get_scene_tree` | — |
| `get_property` | `node_path` · `property` |
| `set_property` | `node_path` · `property` · `value` · `type_hint` |
| `call_method` | `node_path` · `method` · `args` |
| `get_node_info` | `node_path` |
| `instantiate_scene` | `scene_path` · `parent_path` |
| `remove_node` | `node_path` |
| `change_scene` | `scene_path` |
| `pause` | `paused` |
| `get_performance` | — |
| `get_instance_info` | — |
| `connect_signal` | `node_path` · `signal_name` · `target_path` · `method` |
| `disconnect_signal` | `node_path` · `signal_name` · `target_path` · `method` |
| `emit_signal` | `node_path` · `signal_name` · `args` |
| `tween_property` | `node_path` · `property` · `final_value` · `duration` · `trans_type` · `ease_type` |
| `get_nodes_in_group` | `group` |
| `find_nodes_by_class` | `class_name` · `class` · `root_path` |
| `reparent_node` | `node_path` · `new_parent_path` · `keep_global_transform` |
| `key_hold` | `action` · `key` |
| `key_release` | `action` · `key` |
| `scroll` | `x` · `y` · `direction` · `amount` |
| `mouse_drag` | `from_x` · `from_y` · `to_x` · `to_y` · `button` · `steps` |
| `gamepad` | `type` · `index` · `value` · `device` |
| `get_camera` | — |
| `set_camera` | `position` · `rotation` · `zoom` · `fov` |
| `raycast` | `from` · `to` · `collision_mask` |
| `get_audio` | — |
| `spawn_node` | `type` · `name` · `parent_path` · `properties` |
| `set_shader_param` | `node_path` · `param_name` · `value` · `type_hint` |
| `audio_bus` | `bus_name` · `volume` · `mute` · `solo` |
| `navigate_path` | `start` · `end` · `optimize` |
| `add_collision` | `parent_path` · `shape_type` · `shape_params` · `size_x` · `size_y` · `size_z` · `radius` · `height` · `length` · `disabled` · `collision_layer` · `collision_mask` · `a_x` · `a_y` · `b_x` · `b_y` |
| `create_timer` | `parent_path` · `wait_time` · `one_shot` · `autostart` · `name` |
| `set_particles` | `node_path` · `emitting` · `amount` · `lifetime` · `one_shot` · `speed_scale` · `explosiveness` · `randomness` · `process_material` · `direction` · `spread` · `gravity` · `initial_velocity_min` · `initial_velocity_max` · `color` · `scale_min` · `scale_max` |
| `create_animation` | `node_path` · `animation_name` · `length` · `loop_mode` · `tracks` · `library` |
| `physics_body` | `node_path` · `gravity_scale` · `mass` · `freeze` · `sleeping` · `linear_damp` · `angular_damp` · `linear_velocity` · `angular_velocity` · `friction` · `bounce` |
| `create_joint` | `parent_path` · `joint_type` · `node_a_path` · `node_b_path` · `softness` · `length` · `rest_length` · `stiffness` · `damping` · `initial_offset` |
| `ui_theme` | `node_path` · `overrides` |
| `http_request` | `url` · `method` · `timeout` · `headers` · `body` |
| `list_signals` | `node_path` |
| `await_signal` | `node_path` · `signal_name` · `timeout` |
| `await_signal_poll` | `token` |
| `os_info` | — |
| `process_mode` | `node_path` · `mode` |
| `procedural_mesh` | `parent_path` · `vertices` · `normals` · `uvs` · `indices` · `name` |
| `mesh_instance` | `parent_path` · `mesh_type` · `size` · `radius` · `height` · `material` · `name` |
| `3d_effects` | `parent_path` · `effect_type` · `size` · `name` |
| `gi` | `parent_path` · `gi_type` · `size` · `name` |

## 语义约定

键名看不出来、但会决定成败的约定。摘自各命令函数上方的 `## @note`，与 `godot_command_spec` 返回的 `notes` 同源：

- `await_signal` — Two-step: this call registers a listener and returns {pending, token}; send whatever triggers the signal, then poll with await_signal_poll. It does not block.
- `batch` — Runs each {command, params} item in order inside one request and returns {success, count, results}; each result is that command's normal response plus its command name. Nested batch is rejected. Prefer commands=[...] on the godot_command tool, which calls this for you.
- `click` — x/y are viewport pixels. Omit both to pass node_path (a Control clicks its on-screen centre; a Node3D clicks its unprojected global_position) or world_position {x,y,z}; 3D screen coordinates drift with camera/window size, so prefer these over guessing.
- `environment` — action is required: get (read-only) or set (writes). Parameter keys are only applied under action=set; sending them with get returns the unchanged state.
- `eval` — Code is wrapped in `func _run():` — write `return <expr>` to get a value; a bare expression only yields null. Dictionary keys must be quoted: return {"need": 1}, not {need: 1}. Do not use `:=` on a Variant (dict.get(), array[i]): write `var x: Variant = ...` or plain `=`. Variables declared inside if/for/while are block-scoped. `$Path` and `self` refer to the detached eval Node, not your scene: use get_tree().root.get_node("/root/..."). Runtime errors do not raise into eval; their backtrace appears in godot_get_debug_output (the plugin also attaches runtime_error when it captures it). Do not queue_free() a node while its _input/_process callback is still running — use call_deferred("queue_free") or free it afterward.
- `http_request` — status_code 0 means no response arrived (refused, DNS failure, timeout) and success is false; HTTP 4xx/5xx still return a positive status_code and success true.
- `key_press` — key taps the key for one frame and auto-releases it (note: one-frame tap). To hold a key (walking, sprinting), use action + pressed instead of key. If a UI or _unhandled_input handler ignores an injected key, try route:"viewport" (Viewport.push_input instead of Input.parse_input_event) or send the matching action, e.g. {action:"ui_cancel", pressed:true}.
- `navigation_3d` — bake reports polygon_count and vertex_count; success is false when it produced an empty mesh (the region had no geometry to bake from).
- `screenshot` — Pass save_path (absolute OS path or user://) to have the game write the PNG and return its path; missing parent directories are created. Without save_path the PNG comes back as base64 in data. Errors name the Godot error (ERR_FILE_*).
- `websocket` — connect succeeds only once the handshake reaches OPEN; on failure it returns connected:false plus the state.

## 枚举值

这些参数只接受下列值，拼错会得到 `Unknown ... type` 之类的报错：

| command | 参数 | 合法值 |
| --- | --- | --- |
| `add_collision` | `shape_type` | `box` · `sphere` · `capsule` · `cylinder` · `ray` |
| `add_collision` | `shape_type` | `box` · `circle` · `capsule` · `segment` |
| `create_joint` | `joint_type` | `pin_2d` · `spring_2d` · `groove_2d` · `pin_3d` · `hinge_3d` · `cone_3d` · `slider_3d` |
| `csg` | `csg_type` | `box` · `sphere` · `cylinder` · `mesh` · `combiner` |
| `multimesh` | `mesh_type` | `box` · `sphere` · `cylinder` |
| `light_3d` | `light_type` | `directional` · `omni` · `spot` |
| `mesh_instance` | `mesh_type` | `box` · `sphere` · `cylinder` · `capsule` · `plane` · `quad` |
| `3d_effects` | `effect_type` | `reflection_probe` · `decal` · `fog_volume` |
| `gi` | `gi_type` | `voxel_gi` · `lightmap_gi` |
| `audio_effect` | `effect_type` | `reverb` · `delay` · `chorus` · `eq` · `compressor` · `limiter` |
