#ifndef DS_HOST_SCENE_PROTOCOL_H_
#define DS_HOST_SCENE_PROTOCOL_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define DS_HOST_SCENE_PROTOCOL_ABI_VERSION 1u
#define DS_SCENE_LEVEL_PATH_CAPACITY 192u

typedef enum ds_host_scene_kind {
  DS_HOST_SCENE_UNKNOWN = 0,
  DS_HOST_SCENE_HARDWARE_CRACK = 1,
  DS_HOST_SCENE_PACKET_ATTACK = 2,
  DS_HOST_SCENE_SYSTEM_OVERRIDE = 3
} ds_host_scene_kind;

typedef enum ds_scene_lease_state {
  DS_SCENE_LEASE_EMPTY = 0,
  DS_SCENE_LEASE_ACTIVE = 1,
  DS_SCENE_LEASE_STALE = 2,
  DS_SCENE_LEASE_RELEASED = 3
} ds_scene_lease_state;

enum {
  DS_SCENE_LEASE_SNAPSHOT_VALID = 1u << 0,
  DS_SCENE_LEASE_SNAPSHOT_INVALID = 1u << 1
};

// Device-neutral lease for a single per-level resource instance. It records
// identity and host-side snapshot validity only; it does not own or write any
// guest gameplay state.
typedef struct ds_scene_lease {
  ds_host_scene_kind kind;
  ds_scene_lease_state state;
  uint64_t instance_id;
  uint32_t generation;
  uint64_t opened_at_tick;
  uint64_t last_snapshot_tick;
  uint32_t snapshot_sequence;
  uint32_t flags;
  char level_path[DS_SCENE_LEVEL_PATH_CAPACITY];
} ds_scene_lease;

typedef enum ds_input_action_kind {
  DS_INPUT_ACTION_NONE = 0,
  DS_INPUT_ACTION_MOVE_SELECTION = 1,
  DS_INPUT_ACTION_PLACE_OR_ROTATE = 2,
  DS_INPUT_ACTION_REMOVE_OR_USE_TOOL = 3,
  DS_INPUT_ACTION_SELECT_BEAM_TOOL = 4,
  DS_INPUT_ACTION_STEER = 5,
  DS_INPUT_ACTION_BOOST = 6,
  DS_INPUT_ACTION_HOLD_BRAKE = 7,
  DS_INPUT_ACTION_DEPLOY_FIREWALL = 8,
  DS_INPUT_ACTION_MOVE_CURSOR = 9,
  DS_INPUT_ACTION_DEPLOY_VIRUS = 10,
  DS_INPUT_ACTION_USE_DEFENSE_TOOL = 11,
  DS_INPUT_ACTION_CANCEL = 12
} ds_input_action_kind;

typedef enum ds_input_action_phase {
  DS_INPUT_PHASE_BEGIN = 1,
  DS_INPUT_PHASE_UPDATE = 2,
  DS_INPUT_PHASE_END = 3,
  DS_INPUT_PHASE_CANCEL = 4
} ds_input_action_phase;

// Touch and gamepad state are reduced to this semantic form before crossing
// the bridge. x_q16/y_q16 use the full 0..65535 range for normalized positions.
// parameter is action-specific and intentionally opaque to the host renderer.
typedef struct ds_semantic_input_action {
  ds_input_action_kind kind;
  ds_input_action_phase phase;
  uint32_t generation;
  uint32_t sequence;
  uint16_t x_q16;
  uint16_t y_q16;
  uint32_t parameter;
  uint32_t flags;
} ds_semantic_input_action;

ds_host_scene_kind ds_scene_kind_from_level_path(const char* path);
const char* ds_scene_kind_name(ds_host_scene_kind kind);
const char* ds_input_action_name(ds_input_action_kind kind);

// Opens a lease only for the documented per-level resource paths. Startup
// bundle names such as HardwareCrackSet are rejected.
int ds_scene_lease_open(const char* level_path, uint64_t instance_id,
                        uint32_t generation, uint64_t tick,
                        ds_scene_lease* lease);

// Marks a guest-thread read-only snapshot as usable. sequence must advance and
// tick must not move backwards.
int ds_scene_lease_update_snapshot(ds_scene_lease* lease, uint32_t sequence,
                                   uint64_t tick);

// Any unknown state, script transition, staleness, or result write should
// invalidate the lease before the next presenter decision.
void ds_scene_lease_invalidate(ds_scene_lease* lease);
void ds_scene_lease_release(ds_scene_lease* lease);

int ds_input_action_validate(const ds_semantic_input_action* action);
int ds_input_action_allowed_for_scene(ds_host_scene_kind kind,
                                      ds_input_action_kind action);
int ds_scene_lease_accepts_action(const ds_scene_lease* lease,
                                  const ds_semantic_input_action* action);

#ifdef __cplusplus
}  // extern "C"
#endif

#endif  // DS_HOST_SCENE_PROTOCOL_H_
