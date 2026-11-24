#ifndef DS_HOST_SCENE_MINIGAME_INPUT_MAP_H_
#define DS_HOST_SCENE_MINIGAME_INPUT_MAP_H_

#include <stddef.h>
#include <stdint.h>

#include "ds_host_scene/host_scene_protocol.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum ds_minigame_control {
  DS_MINIGAME_CONTROL_NONE = 0,
  DS_MINIGAME_CONTROL_LEFT_STICK_X = 1,
  DS_MINIGAME_CONTROL_LEFT_STICK_Y = 2,
  DS_MINIGAME_CONTROL_FACE_Y = 3,
  DS_MINIGAME_CONTROL_FACE_A = 4,
  DS_MINIGAME_CONTROL_FACE_X = 5,
  DS_MINIGAME_CONTROL_FACE_B = 6
} ds_minigame_control;

// These bindings hold only values proven by the guest input/action chain:
// XInput mask, guest action-table index, guest action byte and trigger bit.
// Semantic names such as boost, brake or firewall are deliberately absent.
typedef struct ds_minigame_input_binding {
  ds_host_scene_kind scene;
  ds_minigame_control control;
  uint16_t xinput_button_mask;
  uint8_t guest_action_index;
  uint8_t guest_action_offset;
  uint8_t guest_action_trigger_mask;
  uint8_t is_axis;
  uint8_t axis_index;
} ds_minigame_input_binding;

const char* ds_minigame_control_name(ds_minigame_control control);

// Returns a scene-specific immutable table. A NULL result means the scene has
// no proven binding table and must remain on the generic VirtualXInput path.
const ds_minigame_input_binding* ds_minigame_input_bindings(
    ds_host_scene_kind scene, size_t* binding_count);

// Looks up a proven control binding. The behavior is intentionally
// independent of touch gesture names and host-rendered UI labels.
const ds_minigame_input_binding* ds_minigame_input_binding_find(
    ds_host_scene_kind scene, ds_minigame_control control);

#ifdef __cplusplus
}  // extern "C"
#endif

#endif  // DS_HOST_SCENE_MINIGAME_INPUT_MAP_H_
