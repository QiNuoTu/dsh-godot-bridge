# godot_command 参数索引（自动生成，勿手改）

> 由 `scripts/gen-command-params.mjs` 从 `plugin/mcp_interaction_server.gd` 的
> dispatch 与各 `_cmd_*` 函数体提取，反映**服务端实际读取的键名**。
> 服务端改动后运行 `npm run docs:params` 重新生成。

| command | 服务端读取的参数键 |
| --- | --- |
| `click` | `x` · `y` · `button` |
| `key_press` | `action` · `key` · `pressed` |
| `eval` | `code` |
| `wait` | `frames` · `frame_type` · `physics` |
| `mouse_move` | `x` · `y` · `relative_x` · `relative_y` |
| `get_property` | `node_path` · `property` |
| `set_property` | `node_path` · `property` · `value` · `type_hint` |
| `call_method` | `node_path` · `method` · `args` |
| `get_node_info` | `node_path` |
| `instantiate_scene` | `scene_path` · `parent_path` |
| `remove_node` | `node_path` |
| `change_scene` | `scene_path` |
| `pause` | `paused` |
| `get_performance` | — |
| `connect_signal` | `node_path` · `signal_name` · `target_path` · `method` |
| `disconnect_signal` | `node_path` · `signal_name` · `target_path` · `method` |
| `emit_signal` | `node_path` · `signal_name` · `args` |
| `play_animation` | `node_path` · `action` · `animation` |
| `tween_property` | `node_path` · `property` · `final_value` · `duration` · `trans_type` · `ease_type` |
| `get_nodes_in_group` | `group` |
| `find_nodes_by_class` | `class_name` · `class` · `root_path` |
| `reparent_node` | `node_path` · `new_parent_path` · `keep_global_transform` |
| `key_hold` | `action` · `key` |
| `key_release` | `action` · `key` |
| `scroll` | `x` · `y` · `direction` · `amount` |
| `mouse_drag` | `from_x` · `from_y` · `to_x` · `to_y` · `button` · `steps` |
| `gamepad` | `type` · `index` · `value` · `device` |
| `set_camera` | `position` · `rotation` · `zoom` · `fov` |
| `raycast` | `from` · `to` · `collision_mask` |
| `spawn_node` | `type` · `name` · `parent_path` · `properties` |
| `set_shader_param` | `node_path` · `param_name` · `value` · `type_hint` |
| `audio_play` | `node_path` · `action` · `stream` · `volume` · `pitch` · `bus` · `from_position` |
| `audio_bus` | `bus_name` · `volume` · `mute` · `solo` |
| `navigate_path` | `start` · `end` · `optimize` |
| `tilemap` | `node_path` · `action` · `cells` · `x` · `y` · `source_id` |
| `add_collision` | `parent_path` · `shape_type` · `shape_params` · `size_x` · `size_y` · `size_z` · `radius` · `height` · `length` · `disabled` · `collision_layer` · `collision_mask` · `a_x` · `a_y` · `b_x` · `b_y` |
| `environment` | `action` · `background_mode` · `background_color` · `ambient_light_color` · `ambient_light_energy` · `fog_enabled` · `fog_density` · `fog_light_color` · `glow_enabled` · `glow_intensity` · `glow_bloom` · `tonemap_mode` · `ssao_enabled` · `ssao_radius` · `ssao_intensity` · `ssr_enabled` · `brightness` · `contrast` · `saturation` |
| `manage_group` | `action` · `group` · `node_path` |
| `create_timer` | `parent_path` · `wait_time` · `one_shot` · `autostart` · `name` |
| `set_particles` | `node_path` · `emitting` · `amount` · `lifetime` · `one_shot` · `speed_scale` · `explosiveness` · `randomness` · `process_material` · `direction` · `spread` · `gravity` · `initial_velocity_min` · `initial_velocity_max` · `color` · `scale_min` · `scale_max` |
| `create_animation` | `node_path` · `animation_name` · `length` · `loop_mode` · `tracks` · `library` |
| `serialize_state` | `node_path` · `action` · `max_depth` · `data` |
| `physics_body` | `node_path` · `gravity_scale` · `mass` · `freeze` · `sleeping` · `linear_damp` · `angular_damp` · `linear_velocity` · `angular_velocity` · `friction` · `bounce` |
| `create_joint` | `parent_path` · `joint_type` · `node_a_path` · `node_b_path` · `softness` · `length` · `rest_length` · `stiffness` · `damping` · `initial_offset` |
| `bone_pose` | `node_path` · `action` · `position` · `rotation` · `scale` |
| `ui_theme` | `node_path` · `overrides` |
| `viewport` | `action` · `parent_path` · `width` · `height` · `transparent_bg` · `msaa` · `name` · `node_path` · `color` |
| `debug_draw` | `action` · `color` · `duration` · `from` · `to` · `center` · `radius` · `size` |
| `http_request` | `url` · `method` · `timeout` · `headers` · `body` |
| `websocket` | `action` · `url` · `message` |
| `multiplayer` | `action` · `port` · `max_clients` · `address` |
| `rpc` | `node_path` · `action` · `method` · `args` · `mode` · `sync` · `channel` |
| `touch` | `action` · `x` · `y` · `index` · `to_x` · `to_y` · `steps` |
| `input_state` | `action` · `x` · `y` · `mouse_mode` |
| `input_action` | `action` · `action_name` · `strength` · `key` |
| `list_signals` | `node_path` |
| `await_signal` | `node_path` · `signal_name` · `timeout` |
| `await_signal_poll` | `token` |
| `script` | `node_path` · `action` · `source` |
| `window` | `action` · `width` · `height` · `fullscreen` · `borderless` · `title` · `position` · `vsync` |
| `time_scale` | `action` · `time_scale` |
| `process_mode` | `node_path` · `mode` |
| `world_settings` | `action` · `gravity` · `physics_fps` |
| `csg` | `action` · `parent_path` · `csg_type` · `operation` · `name` · `size` · `radius` · `height` · `node_path` |
| `multimesh` | `action` · `parent_path` · `count` · `mesh_type` · `name` · `node_path` · `index` · `transform` |
| `procedural_mesh` | `parent_path` · `vertices` · `normals` · `uvs` · `indices` · `name` |
| `light_3d` | `action` · `parent_path` · `light_type` · `color` · `energy` · `shadows` · `range` · `spot_angle` · `name` · `node_path` |
| `mesh_instance` | `parent_path` · `mesh_type` · `size` · `radius` · `height` · `material` · `name` |
| `gridmap` | `node_path` · `action` · `x` · `y` · `z` · `item` · `orientation` |
| `3d_effects` | `parent_path` · `effect_type` · `size` · `name` |
| `gi` | `parent_path` · `gi_type` · `size` · `name` |
| `path_3d` | `action` · `parent_path` · `name` · `points` · `node_path` · `point` |
| `sky` | `action` · `sky_type` · `top_color` · `bottom_color` · `ground_color` · `sun_energy` |
| `camera_attributes` | `action` · `dof_blur_far` · `dof_blur_near` · `dof_blur_amount` · `auto_exposure` |
| `navigation_3d` | `action` · `parent_path` · `cell_size` · `agent_radius` · `agent_height` · `name` · `node_path` |
| `physics_3d` | `action` · `from` · `to` · `collision_mask` · `node_path` |
| `canvas` | `action` · `parent_path` · `layer` · `name` · `color` · `node_path` · `offset` · `visible` |
| `canvas_draw` | `action` · `parent_path` · `color` |
| `light_2d` | `action` · `parent_path` · `color` · `energy` · `range` · `name` · `points` |
| `parallax` | `action` · `parent_path` · `name` · `motion_scale` · `motion_offset` · `mirroring` · `node_path` · `scroll_offset` · `scroll_base_offset` |
| `shape_2d` | `node_path` · `action` · `point` · `points` |
| `path_2d` | `action` · `parent_path` · `name` · `points` · `node_path` · `point` |
| `physics_2d` | `action` · `from` · `to` · `collision_mask` · `node_path` · `position` · `point` · `collide_with_areas` · `collide_with_bodies` · `max_results` · `shape_type` · `size` · `radius` |
| `animation_tree` | `node_path` · `action` · `state_name` · `param_name` · `param_value` |
| `animation_control` | `node_path` · `action` · `position` · `animation_name` · `speed` |
| `skeleton_ik` | `node_path` · `action` · `target` |
| `audio_effect` | `bus_name` · `action` · `effect_type` · `index` · `properties` · `enabled` |
| `audio_bus_layout` | `action` · `bus_name` · `send_to` |
| `audio_spatial` | `node_path` · `action` · `max_distance` · `unit_size` · `max_db` |
| `locale` | `action` · `locale` · `key` |
| `ui_control` | `node_path` · `action` · `tooltip` · `mouse_filter` · `min_size` · `anchor_preset` |
| `ui_text` | `node_path` · `action` · `text` |
| `ui_popup` | `node_path` · `action` · `size` |
| `ui_tree` | `node_path` · `action` · `text` · `column` |
| `ui_item_list` | `node_path` · `action` · `index` · `text` |
| `ui_tabs` | `node_path` · `action` · `index` · `title` |
| `ui_menu` | `node_path` · `action` · `text` · `id` · `index` · `checked` |
| `ui_range` | `node_path` · `action` · `value` · `min_value` · `max_value` · `step` · `color` |
| `render_settings` | `action` · `msaa_2d` · `msaa_3d` · `fxaa` · `taa` · `scaling_mode` · `scaling_scale` |
| `resource` | `action` · `path` · `node_path` · `property` |
| `video` | `action` · `parent_path` · `video_path` · `volume` · `autoplay` · `loop` · `name` · `node_path` · `position` |
| `terrain` | `action` · `parent_path` · `width` · `depth` · `max_height` · `height_data` · `name` · `node_path` · `x` · `z` · `radius` · `height_delta` · `color` |
