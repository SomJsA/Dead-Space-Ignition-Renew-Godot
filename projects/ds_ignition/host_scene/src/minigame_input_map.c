#include "ds_host_scene/minigame_input_map.h"

enum {
  DS_XINPUT_A = 0x1000u,
  DS_XINPUT_B = 0x2000u,
  DS_XINPUT_X = 0x4000u,
  DS_XINPUT_Y = 0x8000u,
  DS_GUEST_ACTION_BASE = 212u,
  DS_GUEST_ACTION_Y = 242u,
  DS_GUEST_ACTION_A = 243u,
  DS_GUEST_ACTION_X = 244u,
  DS_GUEST_ACTION_B = 245u
};

static const ds_minigame_input_binding hardware_crack_bindings[] = {
    {DS_HOST_SCENE_HARDWARE_CRACK, DS_MINIGAME_CONTROL_LEFT_STICK_X, 0u, 0u,
     0u, 0u, 1u, 0u},
    {DS_HOST_SCENE_HARDWARE_CRACK, DS_MINIGAME_CONTROL_LEFT_STICK_Y, 0u, 0u,
     0u, 0u, 1u, 1u},
    {DS_HOST_SCENE_HARDWARE_CRACK, DS_MINIGAME_CONTROL_FACE_Y, DS_XINPUT_Y,
     DS_GUEST_ACTION_Y - DS_GUEST_ACTION_BASE, DS_GUEST_ACTION_Y, 0x10u, 0u,
     0u},
    {DS_HOST_SCENE_HARDWARE_CRACK, DS_MINIGAME_CONTROL_FACE_A, DS_XINPUT_A,
     DS_GUEST_ACTION_A - DS_GUEST_ACTION_BASE, DS_GUEST_ACTION_A, 0x01u, 0u,
     0u},
    {DS_HOST_SCENE_HARDWARE_CRACK, DS_MINIGAME_CONTROL_FACE_X, DS_XINPUT_X,
     DS_GUEST_ACTION_X - DS_GUEST_ACTION_BASE, DS_GUEST_ACTION_X, 0x10u, 0u,
     0u},
    {DS_HOST_SCENE_HARDWARE_CRACK, DS_MINIGAME_CONTROL_FACE_B, DS_XINPUT_B,
     DS_GUEST_ACTION_B - DS_GUEST_ACTION_BASE, DS_GUEST_ACTION_B, 0x10u, 0u,
     0u},
};

static const ds_minigame_input_binding packet_attack_bindings[] = {
    {DS_HOST_SCENE_PACKET_ATTACK, DS_MINIGAME_CONTROL_LEFT_STICK_X, 0u, 0u, 0u,
     0u, 1u, 0u},
    {DS_HOST_SCENE_PACKET_ATTACK, DS_MINIGAME_CONTROL_LEFT_STICK_Y, 0u, 0u, 0u,
     0u, 1u, 1u},
    {DS_HOST_SCENE_PACKET_ATTACK, DS_MINIGAME_CONTROL_FACE_Y, DS_XINPUT_Y,
     DS_GUEST_ACTION_Y - DS_GUEST_ACTION_BASE, DS_GUEST_ACTION_Y, 0x10u, 0u,
     0u},
    {DS_HOST_SCENE_PACKET_ATTACK, DS_MINIGAME_CONTROL_FACE_A, DS_XINPUT_A,
     DS_GUEST_ACTION_A - DS_GUEST_ACTION_BASE, DS_GUEST_ACTION_A, 0x01u, 0u,
     0u},
    {DS_HOST_SCENE_PACKET_ATTACK, DS_MINIGAME_CONTROL_FACE_X, DS_XINPUT_X,
     DS_GUEST_ACTION_X - DS_GUEST_ACTION_BASE, DS_GUEST_ACTION_X, 0x10u, 0u,
     0u},
    {DS_HOST_SCENE_PACKET_ATTACK, DS_MINIGAME_CONTROL_FACE_B, DS_XINPUT_B,
     DS_GUEST_ACTION_B - DS_GUEST_ACTION_BASE, DS_GUEST_ACTION_B, 0x10u, 0u,
     0u},
};

static const ds_minigame_input_binding system_override_bindings[] = {
    {DS_HOST_SCENE_SYSTEM_OVERRIDE, DS_MINIGAME_CONTROL_FACE_Y, DS_XINPUT_Y,
     DS_GUEST_ACTION_Y - DS_GUEST_ACTION_BASE, DS_GUEST_ACTION_Y, 0x01u, 0u,
     0u},
    {DS_HOST_SCENE_SYSTEM_OVERRIDE, DS_MINIGAME_CONTROL_FACE_X, DS_XINPUT_X,
     DS_GUEST_ACTION_X - DS_GUEST_ACTION_BASE, DS_GUEST_ACTION_X, 0x01u, 0u,
     0u},
    {DS_HOST_SCENE_SYSTEM_OVERRIDE, DS_MINIGAME_CONTROL_FACE_B, DS_XINPUT_B,
     DS_GUEST_ACTION_B - DS_GUEST_ACTION_BASE, DS_GUEST_ACTION_B, 0x01u, 0u,
     0u},
};

const char* ds_minigame_control_name(ds_minigame_control control) {
  switch (control) {
    case DS_MINIGAME_CONTROL_LEFT_STICK_X:
      return "left_stick_x";
    case DS_MINIGAME_CONTROL_LEFT_STICK_Y:
      return "left_stick_y";
    case DS_MINIGAME_CONTROL_FACE_Y:
      return "face_y";
    case DS_MINIGAME_CONTROL_FACE_A:
      return "face_a";
    case DS_MINIGAME_CONTROL_FACE_X:
      return "face_x";
    case DS_MINIGAME_CONTROL_FACE_B:
      return "face_b";
    case DS_MINIGAME_CONTROL_NONE:
    default:
      return "none";
  }
}

const ds_minigame_input_binding* ds_minigame_input_bindings(
    ds_host_scene_kind scene, size_t* binding_count) {
  if (binding_count == NULL) {
    return NULL;
  }
  switch (scene) {
    case DS_HOST_SCENE_HARDWARE_CRACK:
      *binding_count =
          sizeof(hardware_crack_bindings) / sizeof(hardware_crack_bindings[0]);
      return hardware_crack_bindings;
    case DS_HOST_SCENE_PACKET_ATTACK:
      *binding_count =
          sizeof(packet_attack_bindings) / sizeof(packet_attack_bindings[0]);
      return packet_attack_bindings;
    case DS_HOST_SCENE_SYSTEM_OVERRIDE:
      *binding_count =
          sizeof(system_override_bindings) /
          sizeof(system_override_bindings[0]);
      return system_override_bindings;
    case DS_HOST_SCENE_UNKNOWN:
    default:
      *binding_count = 0u;
      return NULL;
  }
}

const ds_minigame_input_binding* ds_minigame_input_binding_find(
    ds_host_scene_kind scene, ds_minigame_control control) {
  size_t count = 0u;
  const ds_minigame_input_binding* bindings =
      ds_minigame_input_bindings(scene, &count);
  if (bindings == NULL) {
    return NULL;
  }
  for (size_t index = 0u; index < count; ++index) {
    if (bindings[index].control == control) {
      return &bindings[index];
    }
  }
  return NULL;
}
