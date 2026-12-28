# godot_command 参数与动作索引（自动生成，勿手改）

> 由 `scripts/gen-command-params.mjs` 从 `plugin/mcp_interaction_server.gd` 与 `plugin/server/*.gd` 提取：
> dispatch 决定命令，`match action:` / `if action ==` 决定合法动作，
> 各分支内实际读取的 `params.get(...)` 决定键名。服务端改动后运行 `npm run docs:params`。

报错里的 `actions` 数组与本文档同源，所以「文档写什么、报错就说什么」。

## 带 action 的命令

### `pause_game`

| action | 该动作读取的键 |
| --- | --- |
| `inspect` | — |
| `freeze` | — |
| `thaw` | — |
| `resume` | — |
| `pause` | — |

### `state`

| action | 该动作读取的键 |
| --- | --- |
| `save` | — |
| `diff` | — |
| `restore` | — |
| `list` | — |
| `drop` | — |

### `ui`

| action | 该动作读取的键 |
| --- | --- |
| `list` | — |
| `click` | — |
| `set_text` | — |
| `set_value` | — |
| `toggle` | — |
| `select` | — |

### `clip`

| action | 该动作读取的键 |
| --- | --- |
| `status` | — |
| `cancel` | — |
| `trigger` | — |
| `arm` | — |
| `save` | — |

### `profile`

| action | 该动作读取的键 |
| --- | --- |
| `mark` | — |
| `start` | — |
| `stop` | — |
| `status` | — |
| `reset` | — |

### `ui_regions`

| action | 该动作读取的键 |
| --- | --- |
| `register` | `id` · `name` · `label` · `node_path` · `method` · `signal_name` · `group` · `rect` · `x` · `y` · `width` · `height` · `state` · `enabled` · `visible` |
| `update` | `id` · `name` · `label` · `node_path` · `method` · `signal_name` · `group` · `rect` · `x` · `y` · `width` · `height` · `state` · `enabled` · `visible` |
| `unregister` | `id` · `name` |
| `clear` | — |
| `list` | `include_hidden` |
| `get` | `id` · `name` |
| `click` | `id` · `name` · `mode` · `button` |

### `pause`

| action | 该动作读取的键 |
| --- | --- |
| `inspect` | — |
| `freeze` | — |
| `thaw` | — |
| `resume` | — |
| `pause` | — |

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
| `screenshot` | `save_path` · `return_image` · `format` · `quality` · `width` · `height` · `scale` · `max_width` · `max_height` · `region` · `async` · `probes` · `compare_to` · `pixel_tolerance` · `reset_smoothing` |
| `click` | `x` · `y` · `button` · `world_position` · `node_path` |
| `key_press` | `action` · `key` · `pressed` · `route` · `keys` · `actions` · `hold_frames` · `look` · `look_space` · `step` · `frame_type` |
| `eval` | `code` · `scratch_clear` · `scratch` · `lenient` |
| `wait` | `frames` · `wait_frames` · `frame_type` · `physics` |
| `wait_frames` | `frames` · `wait_frames` · `frame_type` · `physics` |
| `quit` | `graceful` · `delay_frames` · `fallback_frames` · `exit_code` |
| `step_frames` | `frames` · `frame_type` · `physics` · `pause_after` |
| `step` | `frames` · `frame_type` · `physics` · `pause_after` |
| `wait_for` | `token` · `node_path` · `property` · `timeout_ms` · `frame_type` · `stable_frames` · `pause_on_match` · `freeze` · `exists` · `op` · `value` · `path` · `min` · `max` · `tolerance` · `relative_tolerance` |
| `capture_sequence` | `frames` · `count` · `every` · `interval` · `save_dir` · `sheet_path` · `prefix` · `format` · `quality` · `width` · `height` · `scale` · `max_width` · `max_height` · `region` · `step` · `physics` · `layout` · `columns` · `compare` · `pixel_tolerance` · `reset_smoothing` |
| `record_video` | `frames` · `save_dir` · `prefix` · `format` · `quality` · `width` · `height` · `scale` · `region` · `step` · `list_files` |
| `capture_on_event` | `condition` · `node_path` · `signal_name` · `save_dir` · `prefix` · `format` · `quality` · `width` · `height` · `scale` · `region` · `post_frames` · `max_captures` · `cooldown_frames` · `timeout_frames` · `timeout_seconds` · `base_path` · `physics` |
| `capture_on_event_poll` | `token` · `cancel` · `remove` |
| `run_sequence` | `steps` · `save_dir` · `prefix` · `format` · `quality` · `width` · `height` · `scale` · `region` · `stop_on_fail` |
| `mouse_move` | `x` · `y` · `relative_x` · `relative_y` |
| `get_ui_elements` | — |
| `get_scene_tree` | `root_path` · `max_depth` · `type_filter` · `name_filter` · `changes_only` · `summary` · `properties` · `group` · `path` · `format` · `limit` · `offset` · `snapshot` · `compare_to` · `diff_limit` · `name` · `type` |
| `get_property` | `node_path` · `property` |
| `set_property` | `node_path` · `property` · `value` · `type_hint` |
| `call_method` | `node_path` · `method` · `args` |
| `get_node_info` | `node_path` |
| `instantiate_scene` | `scene_path` · `parent_path` |
| `remove_node` | `node_path` |
| `change_scene` | `scene_path` |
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
| `await_signal` | `node_path` · `signal_name` · `timeout` · `pause_on_emit` · `freeze` |
| `await_signal_poll` | `token` |
| `os_info` | — |
| `process_mode` | `node_path` · `mode` |
| `procedural_mesh` | `parent_path` · `vertices` · `normals` · `uvs` · `indices` · `name` |
| `mesh_instance` | `parent_path` · `mesh_type` · `size` · `radius` · `height` · `material` · `name` |
| `3d_effects` | `parent_path` · `effect_type` · `size` · `name` |
| `gi` | `parent_path` · `gi_type` · `size` · `name` |

## 语义约定

键名看不出来、但会决定成败的约定。摘自各命令函数上方的 `## @note`，与 `godot_command_spec` 返回的 `notes` 同源：

- `await_signal` — Two-step: this call registers a listener and returns {pending, token}; send whatever triggers the signal, then poll with await_signal_poll. It does not block. Optional pause_on_emit:true pauses the tree the moment the signal fires (before any poll), so step_frames/capture_sequence can freeze that exact frame; add freeze:{root_path:...} (or node_paths/particles/tweens, requires pause_on_emit) to also mask PROCESS_MODE_ALWAYS/WHEN_PAUSED nodes. Poll returns freeze:{success, overrides, ...} with the pause result; release with pause_game action:"resume".
- `batch` — Runs each {command, params} item in order inside one request and returns {success, count, failed_count, failed_indices, results}; each result is that command's normal response plus its command name. The top-level success is false when any item has an error field or success:false (check failed_indices / failed_count instead of scanning every row); later items still run. Nested batch is rejected. Prefer commands=[...] on the godot_command tool, which calls this for you.
- `capture_on_event` — Register a watcher that saves screenshots automatically when something happens. Exactly ONE trigger: condition — a GDScript expression evaluated every frame (or every physics frame with physics:true) against current_scene (or base_path), e.g. "destroyed_panels >= 5"; it fires whenever the expression is truthy. OR node_path + signal_name — fires when that signal is emitted. Captures are written to save_dir (required; absolute OS path or user://): <prefix>_t<trigger>_f<offset>.<ext>. post_frames (default [0]) are frame offsets after the trigger at which to capture, e.g. [0, 2, 5]; max_captures (default 1) limits total triggers; cooldown_frames separates repeated condition triggers; timeout_frames / timeout_seconds stop watching after a limit. format/quality/width/height/scale/region work like screenshot (format defaults to jpg). Returns {token} immediately — poll capture_on_event_poll with that token (cancel:true stops it early).
- `capture_on_event_poll` — Poll or stop a capture_on_event watcher. token is required. Returns {active, done, reason, trigger_count, captures:[...], pending_writes, elapsed_ms}; cancel:true stops the watcher early; remove:true deletes it once done. Capture entries carry {path, resolved_path?, width, height, format, bytes?, error?, trigger, frame_offset, capture_index}.
- `capture_sequence` — Capture several exact frames in ONE call and save them to save_dir (absolute OS path or user://; created if missing). Give frames:[0, 2, 5, ...] (frame offsets to advance before each capture; 0 = the frame being rendered now) or count + every (or interval) to capture at every, 2*every, ... count*every. format defaults to "jpg" (quality 1-100, default 85) for speed; png also accepted; width/height/scale/region work like screenshot. When the tree is paused (or step:true) frames are advanced deterministically one by one (tree stays paused); otherwise real render frames are awaited. Captures return file paths only (no base64); files are written on worker threads so frame cadence is preserved.
- `click` — x/y are viewport pixels. Omit both to pass node_path (a Control clicks its on-screen centre; a Node3D clicks its unprojected global_position) or world_position {x,y,z}; 3D screen coordinates drift with camera/window size, so prefer these over guessing. click sends a complete physical-style click across successive frames: press at the point, a held mouse-motion event with button_mask set (so paint/draw tools that react to mouse motion while the button is held see the click), then release; the release is flushed before the response. Use mouse_drag when you need real travel or several motion steps (steps = number of motion events between press and release); click always emits one zero-distance held motion.
- `clip` — Record frames AROUND an event as a silent MJPEG AVI (rendered modes only). action:"arm" starts a rolling buffer of pre_frames (0-48, default 8) frames, capturing every interval_frames (1-120, default 2); trigger it automatically with node_path + signal_name (both or neither) or manually with action:"trigger"; post_frames (1-48, default 12) frames are then kept; prime:true waits until the pre-buffer is filled before returning. max_width/max_height (default 320x360) downscale, region crops; timeout_ms (default 15000) bounds arming. Buffer needs first: action:"status" reports state/count/readbacks/peak_capture; action:"save" (save_path .avi absolute or user://, must not exist; fps default 30; quality 0.1-1 default 0.85) encodes JPEG frames and writes the AVI (audio:false), then clears the buffer; action:"cancel" drops the buffer. A readback costs frame time: avoid recording during performance baselines.
- `environment` — action is required: get (read-only) or set (writes). Parameter keys are only applied under action=set; sending them with get returns the unchanged state.
- `eval` — Code is wrapped in `func _run():` — write `return <expr>` to get a value; a bare expression only yields null. Dictionary keys must be quoted: return {"need": 1}, not {need: 1}. Lenient preprocessing (default; pass `lenient:false` to disable) compiles the snippet first and, if that fails, retries with `:=` rewritten to `=` (safe for Variant values such as dict.get()/array[i]) and Single-line `if/elif/else/for/while` with `;` split onto separate lines at the same indent (otherwise strict mode reports single_line_compound; use multiple lines or a ternary); applied fixes come back as `auto_fixed:true` plus `auto_fixes`. Variables declared inside if/for/while are block-scoped. Space-only indentation is normalized to tabs automatically; genuinely mixed space+tab indentation is rejected. A persistent `scratch` Dictionary lives on the game instance and is available in every eval as `scratch`: read/write `scratch["key"]` across evals; optional params `scratch:{...}` merge entries before running and `scratch_clear:true` empties it first; the reply lists non-empty `scratch_keys`. `$Path`, `self` and bare `get_node("...")` are resolved against current_scene (fallback /root); absolute `get_tree().root.get_node("/root/...")` also works. Runtime errors do not raise into eval; their backtrace appears in godot_get_debug_output (the plugin also attaches runtime_error when it captures it). Do not queue_free() a node while its _input/_process callback is still running — use call_deferred("queue_free") or free it afterward.
- `get_scene_tree` — Optional filters: root_path (absolute node path from /root, default /root), max_depth (0 = root only; omit or -1 = unlimited in tree mode, default 8 in compact mode), type_filter (class name or array of names; matches subclasses via is_class, e.g. "Control" includes Button), name_filter (case-insensitive substring; * and ? are wildcards), summary:true returns only structural stats {total_nodes, matched_nodes, max_depth_reached, by_type} instead of the tree, changes_only:true returns flat {changes:{added, removed, type_changed}} lists of {path, type} diffed against the previous get_scene_tree call for the same root_path (first call is the baseline: baseline:true and every node is listed under added) instead of the tree. With type_filter/name_filter, ancestors of matching nodes are kept and branches without a match are pruned; nodes cut off by max_depth carry children_truncated:<n>. COMPACT MODE (any of format/properties/group/path/limit/offset/snapshot/compare_to/diff_limit/name/type is present): returns paged rows instead of a nested tree: columns ["path","type", ...properties], rows[[path,type,prop values...]], limit (default 60, max 500), offset, truncated, next_offset. Filters: name (wildcard), type (is_class), group (is_in_group), path (wildcard over full path), plus type_filter/name_filter. properties (max 12) shows small values: strings cut at 180, arrays/dicts as "<Type N>", nodes as path, resources as path/class. format:"objects" maps rows into objects; format:"summary" replaces rows with {total, by_type}. snapshot:"name" stores a complete filtered page (max 8, oldest evicted); compare_to:"name" with identical filters returns diff:{counts, added, removed, changed:[{path, changes:{column:[old,new]}}], truncated} (diff_limit default 12) instead of rows.
- `http_request` — status_code 0 means no response arrived (refused, DNS failure, timeout) and success is false; HTTP 4xx/5xx still return a positive status_code and success true.
- `key_press` — key taps the key for one frame and auto-releases it (note: one-frame tap). To hold a key (walking, sprinting), use action + pressed instead of key. If a UI or _unhandled_input handler ignores an injected key, try route:"viewport" (Viewport.push_input instead of Input.parse_input_event) or send the matching action, e.g. {action:"ui_cancel", pressed:true}. CHORD MODE (keys / actions / look): hold one or more keys and/or InputMap actions for hold_frames (1-600, default 1) and optionally move the mouse by a total look delta {x,y} spread across those frames — for FPS/first-person input. keys:["Shift","W"] (1-8) or actions:["move_forward"]; look_space:"screen" (default, screen pixels added to event.relative AND screen_relative) or "viewport". Everything is released automatically on the last frame; cannot be mixed with pressed/route. frame_type:"render" (default) or "physics". step:true advances a paused game deterministically and pauses again (requires/leaves the tree paused); when the tree is already paused and step is false the call is rejected. Keys/actions already held are rejected.
- `navigation_3d` — bake reports polygon_count and vertex_count; success is false when it produced an empty mesh (the region had no geometry to bake from).
- `pause_game` — Freeze or resume the SceneTree. paused:true/false still works; or pass action:"pause"|"resume". action:"inspect" lists nodes that still process while paused (PROCESS_MODE_ALWAYS/WHEN_PAUSED) with their callbacks and systems; optional watch:[{node_path, property}] over observe_frames records before/after values. action:"freeze" pauses globally AND temporarily masks ALWAYS/WHEN_PAUSED nodes inside root_path (or node_paths [...]); particles:true holds GPU particle speed_scale; tweens:true requires explicit root_path:"/root" and pauses scene tweens. step_frames/capture_sequence temporarily restore the original modes, then re-freeze. action:"thaw" restores the pause state from before freeze; action:"resume" releases freeze and unpauses. step_frames is the deterministic way to advance while paused.
- `profile` — Sample per-frame performance. action is required: start — clear old samples and start sampling (interval_frames: sample every N frames, default 1; max_samples default 18000, auto-stops when reached; events:true records command/signal/clip timeline events alongside manual marks). stop — stop and return summary {frames, duration_ms, avg_fps, min_fps, max_fps, fps_1pct_low, fps_0p1pct_low, threshold_ms, slow_frames, frame_ms {avg, median, p95, p99, max}, cpu_process_ms {avg, max}, physics_ms {avg, max}, memory_static_bytes {start, end, delta, peak}, objects / nodes / orphan_nodes {start, end, delta}, draw_calls {avg, max}, primitives {avg, max}, video_mem_bytes {start, end, delta}} and slowest_frames (top_slowest or top, default 10). threshold_ms (default 33.333) marks frames slower than that (slow_frames count). Pass save_path (.json or .csv; extension or output_format selects format) to write the full per-frame series (includes events when present); include_series:true also returns series in the reply. snapshot:"name" stores this report as a named baseline (last 8 kept); compare_to:"name" adds delta:{baseline, avg_fps, fps_1pct_low, fps_0p1pct_low, frame_ms_p95, frame_ms_p99, frame_ms_max, ...} against a compatible baseline (same render mode). mark — record a timeline event with label while sampling (label max 96 chars; works even without events:true). status — {active, samples, elapsed_ms}. reset — stop and clear samples/events (named baselines stay). 1% / 0.1% lows are average FPS of the slowest 1% / 0.1% frames (at least one frame). CPU/frame times are real wall-clock frame intervals; per-frame engine work is in cpu_process_ms / physics_ms (GPU time is not exposed by the engine).
- `quit` — Ask the game to exit. graceful:true (default) propagates NOTIFICATION_WM_CLOSE_REQUEST to every node and emits Window.close_requested, so a game that handles close requests can release audio/resources and call quit itself; graceful:false calls get_tree().quit() immediately. delay_frames waits before asking (default 1 so the reply flushes). fallback_frames > 0 makes the server call get_tree().quit() itself if the game has not exited after that many frames; 0 leaves termination to the plugin grace timeout. The reply is sent BEFORE exit and carries snapshot (runtime_seconds, frames, avg_fps, fps, object_count, node_count, orphan_nodes, memory_static, draw_calls, primitives, paused, scene, window) for the exit report.
- `record_video` — Record every rendered frame (or stepped frame when paused / step:true) as an image sequence into save_dir. frames is the number of frames to record (1-100000). Saves <prefix>_00000.jpg... plus <prefix>_manifest.json listing every file, and returns manifest_path / first_path / last_path / avg_fps / avg_frame_ms (files list only with list_files:true). format defaults to "jpg" (quality default 85); width/height/scale/region work like screenshot. Frames are captured at the end of each rendered frame and encoded on worker threads. For a real AVI use godot_run_project movie_path (Godot --write-movie) instead.
- `run_sequence` — Run a scripted automation sequence inside the game in ONE call. steps is an ordered array of step objects (one kind per step): {"key": "Space"} / {"key_hold": "D"} / {"key_release": "D"} — inject a key (key is a one-frame tap); optional route:"input"|"viewport" on key only {"action": "jump", "pressed": true|false} — press/release an InputMap action {"wait_frames": 30} / {"wait_physics_frames": 10} / {"wait_ms": 500} / {"wait_seconds": 0.5} {"wait_until": "<GDScript expr>", "timeout_frames": 120} — poll expression until truthy; times out as a failed step {"eval": "return ...", "store": "name"} — run GDScript (same wrapper rules as eval; store must be a valid identifier); stores result in vars[name], usable directly in later assert/wait_until expressions {"assert": "destroyed_panels >= 5", "base_path": "/root/Game", "message": "..."} — evaluate a GDScript expression (base = current_scene unless base_path) and record pass/fail with value; earlier eval `store` variables are available directly by name (e.g. {"assert": "hp > 0"}), and a missing method/property is reported as `method not found`/`property not found` with error_kind plus available_methods/available_properties {"click": "/root/Main/Button"} or {"click": {"x": 100, "y": 200}} — same parameters as click {"capture": true} / {"capture_frames": [10, 30, 60]} — save images into save_dir as <prefix>_s<step>_f<offset>.<ext>; capture_frames offsets are relative to that step; when the tree is paused they advance exact frames while staying paused {"check_errors": true} — the plugin verifies no script/engine errors were captured during the whole sequence Expressions run with current_scene as base, so scene script properties/methods (e.g. destroyed_panels) resolve directly; use get_node("/root/Game").x for autoloads or pass base_path. Assertion failures and step errors make success:false but do not stop the sequence unless stop_on_fail:true. Returns {success, steps, assertions, captures, vars, errors, perf_start, perf_end, elapsed_ms}.
- `screenshot` — Pass save_path (absolute OS path or user://) to have the game write the image and return its path; missing parent directories are created. CAMERA SMOOTHING: reset_smoothing (default true) calls reset_smoothing() on the active Camera2D when position/rotation smoothing is enabled before the frame is captured, so teleporting the player/camera does not yield a lagged frame; the reply flags camera_smoothing_reset:true (pass reset_smoothing:false to skip and get camera_smoothing_hint instead). The godot_screenshot tool now defaults to disk-only output: it fills in a save_path (under <workspace>/.godot-bridge/shots/ when omitted) and return_image:false, returning only { success, path, width, height, format, bytes } with no base64/inline image; pass return_image:true explicitly to read the saved file back and attach an inline image block (max_width/max_height bound that image). Raw command calls without save_path still come back as base64 in data; return_image:false suppresses base64 and tells the plugin not to read the file back for inline display (requires save_path) — use it when a screenshot only needs to exist on disk. format: "png" (default) or "jpg"/"jpeg"; quality: 1-100 for jpg; region: {x, y, width, height} crops; width/height resize (one side keeps aspect), or scale: 0.5 etc.; async (default true) encodes/writes on a worker thread so the game keeps rendering instead of stalling the main thread. Captures at the end of the current rendered frame (no extra frozen frame). probes:[{x,y},...] (max 24) reads RGBA8 pixels from the source viewport image BEFORE crop/resize and returns probes:[{x,y,rgba:[r,g,b,a]}]. compare_to:"C:/path/ref.png" compares this capture against an earlier PNG/JPG and returns comparison:{changed_pixels, changed_ratio, mean_channel_delta, max_channel_delta}; pixel_tolerance (0-255, default 0) is the per-channel threshold above which a pixel counts as changed. With region, a full-viewport reference of the same source size is cropped to the same rectangle automatically.
- `set_particles` — Works on GPUParticles2D/3D and CPUParticles2D/3D. Top-level emitting/amount/lifetime/one_shot/speed_scale/explosiveness/randomness apply to all four. Particle-shape keys (direction, spread, gravity, initial_velocity_min/max, color, scale_min/max) can be passed either inside process_material:{...} or at the top level; on GPUParticles they configure a ParticleProcessMaterial, on CPUParticles the same values are applied to the node's direct properties (scale_min/max map to scale_amount_min/max).
- `spawn_node` — Pass `name` for any node you will address later: omitting it lets Godot assign an auto-generated name (e.g. @CanvasLayer@11) that makes later node_path values long and brittle. `type` must be a Node class; `properties` is validated against the class's property list.
- `state` — Save up to 24 explicit scalar/vector/color/transform properties of this game scene with action:"save", name and watch:[{node_path, property}]. action:"diff" or "restore" compares/applies against a named snapshot (last 8 kept); action:"list" lists names; action:"drop" removes one. Only the same scene instance, nodes and property types are restored; all targets are validated before the first write. Setters can have side effects; use while normally paused (thaw a deep freeze first). Does not roll back physics, RNG, network or files.
- `step_frames` — Advance an exact number of frames while frozen. frames defaults to 1; physics:true or frame_type:"physics" steps physics ticks instead of render frames. The tree is paused first and left paused afterwards (pause_after:false resumes instead); one render step temporarily restores freezes/modes for exactly the requested frames and re-freezes, so results are deterministic regardless of FPS/time_scale. If the game (or a pause_on_emit signal) pauses early, interrupted:true and frames is the completed count. Reply reports before/after frame counters and wall time, not a screenshot.
- `ui` — Find and operate standard Godot Controls semantically. action:"list" (default) lists controls under root_path (default /root), visible only unless visible_only:false; interactive_only:true narrows to actionable ones (limit default 30, max 80). Filter by text (label/button text; exact:false allows case-insensitive substring), name (wildcard, case-insensitive), type (class/subclass) or node_path. To activate a unique control: click (verifies Godot's actual hover target first), set_text (LineEdit/TextEdit, emits text_changed), set_value (Range, numeric), toggle (toggle BaseButton, bool), select (OptionButton: item label or 0-based index). The payload key for set_text/set_value/toggle/select is `value` (not `text`); `text` only selects the target control — e.g. {"action":"set_text","text":"NameBox","value":"Hero"} or {"action":"select","name":"LevelSelect","value":"Hard"}. For a custom-drawn HUD without per-widget nodes use action:"click" with uv:{x,y} in [0,1) of the visible viewport (no other selector) — it injects a real click at that point. Returns {success, control:{path,type,text,center,visible,disabled,interactable,value?,checked?,options?}} or {error, matches:[...]} with candidates when no unique control matched. Custom HUDs can also register semantic regions via ui_regions.
- `ui_regions` — Semantic UI regions for custom-drawn HUDs (a single Control with custom drawing has no per-button node to target). Register regions from game code with get_node("/root/McpInteractionServer").register_ui_region({id, label, rect:{x,y,width,height}, state:{...}, enabled, visible, node_path, method, signal_name, group}) — updates to state/rect are reflected live. action is required: register — create or replace a region (id or name required; label, rect or x/y/width/height, state, enabled, visible, node_path, method, signal_name, group optional). Omit rect when node_path is a Control to resolve its on-screen rect live. update — change fields of an existing region (same keys as register). unregister — remove by id. clear — remove all. list — all regions (include_hidden default true; false omits visible:false). get — one region by id. click — activate a region by id. mode:"click" (default) injects a real mouse press+release at the region centre (custom _gui_input/_input handlers see it); mode:"invoke" calls node_path.method or emits node_path.signal_name (id, region). Any activation also emits the server signal ui_region_activated(id, region). Returns rect/center/rect_source.
- `wait` — Wait N frames. `wait` accepts frames (or wait_frames); the command name `wait_frames` is an alias for `wait`, matching the run_sequence step name. frame_type:"physics" or physics:true waits physics frames instead of render frames.
- `wait_for` — Blocks until a condition is met or timeout_ms (default 3000, max 105000) expires. Mode A: node_path exists (exists:false waits for deletion) or node_path + property + op + value. ops: eq (default), ne, gt, gte, lt, lte, between (min/max inclusive), contains (array item / dict key / substring), changed (different from the first observation), approx (tolerance default 0.000001 plus relative_tolerance). path selects a nested field: "stats.hits.0" or ["stats","hits",0]. stable_frames (default 1) requires N consecutive matching observations. frame_type:"physics" checks on physics frames. pause_on_match:true pauses the tree when matched; freeze:{root_path,...} also masks ALWAYS/when-paused nodes (requires pause_on_match). Mode B: token from await_signal waits for that signal (consumes the token); args are returned. On timeout returns {error, timed_out:true, value}. Checked immediately once, then once per frame.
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
