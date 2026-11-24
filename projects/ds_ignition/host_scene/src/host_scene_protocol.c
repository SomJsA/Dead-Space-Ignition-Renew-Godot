#include "ds_host_scene/host_scene_protocol.h"

#include <stddef.h>
#include <string.h>

static char ascii_lower(char value) {
  if (value >= 'A' && value <= 'Z') {
    return (char)(value - 'A' + 'a');
  }
  return value;
}

static int span_equals_ascii_ci(const char* text, size_t length,
                                const char* expected) {
  size_t expected_length = 0u;
  if (text == NULL || expected == NULL) {
    return 0;
  }
  while (expected[expected_length] != '\0') {
    ++expected_length;
  }
  if (length != expected_length) {
    return 0;
  }
  for (size_t i = 0u; i < length; ++i) {
    if (ascii_lower(text[i]) != ascii_lower(expected[i])) {
      return 0;
    }
  }
  return 1;
}

static void copy_bounded(char* destination, size_t capacity,
                         const char* source) {
  size_t length = 0u;
  if (destination == NULL || capacity == 0u) {
    return;
  }
  if (source != NULL) {
    while (source[length] != '\0' && length + 1u < capacity) {
      destination[length] = source[length];
      ++length;
    }
  }
  destination[length] = '\0';
}

static size_t normalized_length(const char* path) {
  size_t length = 0u;
  if (path == NULL) {
    return 0u;
  }
  while (path[length] != '\0') {
    ++length;
  }
  return length;
}

static char normalized_char(const char* path, size_t index) {
  const char value = path[index];
  return value == '\\' ? '/' : value;
}

ds_host_scene_kind ds_scene_kind_from_level_path(const char* path) {
  const size_t length = normalized_length(path);
  size_t last_slash = (size_t)-1;
  size_t previous_slash = (size_t)-1;
  size_t dot = (size_t)-1;
  size_t directory_length;
  size_t extension_length;

  if (length == 0u) {
    return DS_HOST_SCENE_UNKNOWN;
  }
  for (size_t i = 0u; i < length; ++i) {
    const char value = normalized_char(path, i);
    if (value == '/') {
      previous_slash = last_slash;
      last_slash = i;
    } else if (value == '.') {
      dot = i;
    }
  }
  if (last_slash == (size_t)-1 || dot == (size_t)-1 || dot <= last_slash ||
      dot + 1u >= length) {
    return DS_HOST_SCENE_UNKNOWN;
  }

  const size_t directory_begin =
      previous_slash == (size_t)-1 ? 0u : previous_slash + 1u;
  directory_length = last_slash - directory_begin;
  extension_length = length - dot - 1u;
  const char* extension = path + dot + 1u;

  if (span_equals_ascii_ci(path + directory_begin, directory_length,
                           "HardwareCrack") &&
      span_equals_ascii_ci(extension, extension_length, "crack")) {
    return DS_HOST_SCENE_HARDWARE_CRACK;
  }
  if (span_equals_ascii_ci(path + directory_begin, directory_length,
                           "PacketAttack") &&
      span_equals_ascii_ci(extension, extension_length, "tur")) {
    return DS_HOST_SCENE_PACKET_ATTACK;
  }
  if (span_equals_ascii_ci(path + directory_begin, directory_length,
                           "SoftwareHack") &&
      span_equals_ascii_ci(extension, extension_length, "hack")) {
    return DS_HOST_SCENE_SYSTEM_OVERRIDE;
  }
  return DS_HOST_SCENE_UNKNOWN;
}

const char* ds_scene_kind_name(ds_host_scene_kind kind) {
  switch (kind) {
    case DS_HOST_SCENE_HARDWARE_CRACK:
      return "hardware_crack";
    case DS_HOST_SCENE_PACKET_ATTACK:
      return "packet_attack";
    case DS_HOST_SCENE_SYSTEM_OVERRIDE:
      return "system_override";
    case DS_HOST_SCENE_UNKNOWN:
    default:
      return "unknown";
  }
}

const char* ds_input_action_name(ds_input_action_kind kind) {
  switch (kind) {
    case DS_INPUT_ACTION_MOVE_SELECTION:
      return "move_selection";
    case DS_INPUT_ACTION_PLACE_OR_ROTATE:
      return "place_or_rotate";
    case DS_INPUT_ACTION_REMOVE_OR_USE_TOOL:
      return "remove_or_use_tool";
    case DS_INPUT_ACTION_SELECT_BEAM_TOOL:
      return "select_beam_tool";
    case DS_INPUT_ACTION_STEER:
      return "steer";
    case DS_INPUT_ACTION_BOOST:
      return "boost";
    case DS_INPUT_ACTION_HOLD_BRAKE:
      return "hold_brake";
    case DS_INPUT_ACTION_DEPLOY_FIREWALL:
      return "deploy_firewall";
    case DS_INPUT_ACTION_MOVE_CURSOR:
      return "move_cursor";
    case DS_INPUT_ACTION_DEPLOY_VIRUS:
      return "deploy_virus";
    case DS_INPUT_ACTION_USE_DEFENSE_TOOL:
      return "use_defense_tool";
    case DS_INPUT_ACTION_CANCEL:
      return "cancel";
    case DS_INPUT_ACTION_NONE:
    default:
      return "none";
  }
}

int ds_scene_lease_open(const char* level_path, uint64_t instance_id,
                        uint32_t generation, uint64_t tick,
                        ds_scene_lease* lease) {
  ds_host_scene_kind kind;
  if (lease == NULL) {
    return 0;
  }
  memset(lease, 0, sizeof(*lease));
  if (instance_id == 0u || generation == 0u) {
    return 0;
  }

  kind = ds_scene_kind_from_level_path(level_path);
  if (kind == DS_HOST_SCENE_UNKNOWN) {
    return 0;
  }

  lease->kind = kind;
  lease->state = DS_SCENE_LEASE_ACTIVE;
  lease->instance_id = instance_id;
  lease->generation = generation;
  lease->opened_at_tick = tick;
  lease->flags = DS_SCENE_LEASE_SNAPSHOT_INVALID;
  copy_bounded(lease->level_path, sizeof(lease->level_path), level_path);
  return 1;
}

int ds_scene_lease_update_snapshot(ds_scene_lease* lease, uint32_t sequence,
                                   uint64_t tick) {
  if (lease == NULL || lease->state != DS_SCENE_LEASE_ACTIVE ||
      sequence == 0u || sequence <= lease->snapshot_sequence ||
      tick < lease->opened_at_tick || tick < lease->last_snapshot_tick) {
    return 0;
  }
  lease->snapshot_sequence = sequence;
  lease->last_snapshot_tick = tick;
  lease->flags &= ~DS_SCENE_LEASE_SNAPSHOT_INVALID;
  lease->flags |= DS_SCENE_LEASE_SNAPSHOT_VALID;
  return 1;
}

void ds_scene_lease_invalidate(ds_scene_lease* lease) {
  if (lease == NULL || lease->state == DS_SCENE_LEASE_EMPTY ||
      lease->state == DS_SCENE_LEASE_RELEASED) {
    return;
  }
  lease->state = DS_SCENE_LEASE_STALE;
  lease->flags &= ~DS_SCENE_LEASE_SNAPSHOT_VALID;
  lease->flags |= DS_SCENE_LEASE_SNAPSHOT_INVALID;
}

void ds_scene_lease_release(ds_scene_lease* lease) {
  if (lease == NULL) {
    return;
  }
  lease->state = DS_SCENE_LEASE_RELEASED;
  lease->flags &= ~DS_SCENE_LEASE_SNAPSHOT_VALID;
  lease->flags |= DS_SCENE_LEASE_SNAPSHOT_INVALID;
}

int ds_input_action_validate(const ds_semantic_input_action* action) {
  if (action == NULL || action->generation == 0u ||
      action->sequence == 0u || action->kind <= DS_INPUT_ACTION_NONE ||
      action->kind > DS_INPUT_ACTION_CANCEL ||
      action->phase < DS_INPUT_PHASE_BEGIN ||
      action->phase > DS_INPUT_PHASE_CANCEL) {
    return 0;
  }
  return 1;
}

int ds_input_action_allowed_for_scene(ds_host_scene_kind kind,
                                      ds_input_action_kind action) {
  if (action == DS_INPUT_ACTION_CANCEL) {
    return kind != DS_HOST_SCENE_UNKNOWN;
  }
  switch (kind) {
    case DS_HOST_SCENE_HARDWARE_CRACK:
      return action == DS_INPUT_ACTION_MOVE_SELECTION ||
             action == DS_INPUT_ACTION_PLACE_OR_ROTATE ||
             action == DS_INPUT_ACTION_REMOVE_OR_USE_TOOL ||
             action == DS_INPUT_ACTION_SELECT_BEAM_TOOL;
    case DS_HOST_SCENE_PACKET_ATTACK:
      return action == DS_INPUT_ACTION_STEER ||
             action == DS_INPUT_ACTION_BOOST ||
             action == DS_INPUT_ACTION_HOLD_BRAKE ||
             action == DS_INPUT_ACTION_DEPLOY_FIREWALL;
    case DS_HOST_SCENE_SYSTEM_OVERRIDE:
      return action == DS_INPUT_ACTION_MOVE_CURSOR ||
             action == DS_INPUT_ACTION_DEPLOY_VIRUS ||
             action == DS_INPUT_ACTION_USE_DEFENSE_TOOL;
    case DS_HOST_SCENE_UNKNOWN:
    default:
      return 0;
  }
}

int ds_scene_lease_accepts_action(const ds_scene_lease* lease,
                                  const ds_semantic_input_action* action) {
  if (lease == NULL || lease->state != DS_SCENE_LEASE_ACTIVE ||
      (lease->flags & DS_SCENE_LEASE_SNAPSHOT_VALID) == 0u ||
      !ds_input_action_validate(action) ||
      action->generation != lease->generation) {
    return 0;
  }
  return ds_input_action_allowed_for_scene(lease->kind, action->kind);
}
