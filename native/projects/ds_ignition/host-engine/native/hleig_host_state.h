#pragma once

#include <stdint.h>

#if defined(_WIN32)
#if defined(HLEIG_HOST_STATE_BUILD)
#define HLEIG_HOST_API __declspec(dllexport)
#else
#define HLEIG_HOST_API __declspec(dllimport)
#endif
#else
#define HLEIG_HOST_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

enum {
  HLEIG_ACT13_SCHEMA = 1,
  HLEIG_ACT13_BOARD_SCHEMA = 2,
  HLEIG_ACT13_SCENE_SCHEMA = 3,
  HLEIG_ACT13_EMITTERS = 2,
  HLEIG_ACT13_MAX_LEGS = 24,
  HLEIG_ACT13_TOOLS = 6,
  HLEIG_ACT13_COLUMNS = 10,
  HLEIG_ACT13_ROWS = 8,
};

enum {
  HLEIG_ACT13_WAITING = 0,
  HLEIG_ACT13_FRAME = 1,
  HLEIG_ACT13_HIDDEN = 2,
  HLEIG_ACT13_RETIRED = 3,
  HLEIG_ACT13_CLOSED = 4,
  HLEIG_ACT13_PATH_CHANGED_REASON = 1,
  HLEIG_ACT13_PATH_INVALID_REASON = 2,
  HLEIG_ACT13_COMPLETION_REASON = 6,
};

typedef struct HleigAct13Tool {
  int32_t available;
  int32_t limit;
  uint32_t locked;
} HleigAct13Tool;

// Little-endian fixed-width ABI. The frame describes one update of both
// emitters. It is copied at publication, so no guest memory crosses the ABI.
typedef struct HleigAct13State {
  uint32_t schema;
  uint32_t size;
  uint64_t revision;
  uint64_t session;
  uint32_t phase;
  uint32_t reason;
  uint32_t generation;
  uint32_t update;
  uint32_t owner;
  uint32_t scene;
  float scene_timer;
  float latch_timer;
  int32_t cursor_column;
  int32_t cursor_row;
  uint32_t leg_count[HLEIG_ACT13_EMITTERS];
  HleigAct13Tool tools[HLEIG_ACT13_TOOLS];
  float legs[HLEIG_ACT13_EMITTERS][HLEIG_ACT13_MAX_LEGS][6];
} HleigAct13State;

typedef struct HleigAct13Cell {
  uint8_t type;
  int8_t owner;
  uint8_t active;
  uint8_t animating;
  float current_angle;
  float target_angle;
  uint8_t flags[4];
} HleigAct13Cell;

typedef struct HleigAct13Board {
  uint32_t columns;
  uint32_t rows;
  uint32_t player;
  uint32_t latch;
  HleigAct13Cell cells[HLEIG_ACT13_COLUMNS * HLEIG_ACT13_ROWS];
} HleigAct13Board;

// Cells and rays belong to the same original update. Cells are row-major;
// their identity is (session, generation, column, row), with type from the guest.
typedef struct HleigAct13BoardState {
  HleigAct13State state;
  HleigAct13Board board;
} HleigAct13BoardState;

typedef struct HleigAct13Camera {
  // The original guest matrices, in row-vector order. View * projection
  // produces the game's clip transform before the output-strip adjustment.
  float view[16];
  float projection[16];
} HleigAct13Camera;

typedef struct HleigAct13SceneState {
  HleigAct13State state;
  HleigAct13Board board;
  HleigAct13Camera camera;
} HleigAct13SceneState;

enum {
  HLEIG_HWCR_LEGACY_SCENE_SCHEMA = 1,
  HLEIG_HWCR_VARIABLE_SCENE_SCHEMA = 2,
  HLEIG_HWCR_SCENE_SCHEMA = 3,
  HLEIG_HWCR_MAX_CELLS = 12 * 10,
  HLEIG_HWCR_LEGACY_MAX_EMITTERS = 16,
  HLEIG_HWCR_MAX_EMITTERS = 48,
  HLEIG_HWCR_PROJECTOR_TYPE = 7,
  HLEIG_HWCR_PROJECTOR_RAY_KIND = 8,
  HLEIG_HWCR_PROJECTOR_RAY_SOURCES = 4,
  HLEIG_HWCR_EMITTER_KIND_MASK = 0xff,
  HLEIG_HWCR_EMITTER_MATERIAL_SHIFT = 8,
  HLEIG_HWCR_EMITTER_MAX_MATERIAL_TAG = 3,
  HLEIG_HWCR_PATH_CAPACITY = 192,
};

typedef struct HleigHardwareCrackEmitter {
  uint32_t column;
  uint32_t row;
  // v3 packs the ray kind in the low byte and the projector material tag above it.
  // Tag 0 is unavailable. Tags 1 through 3 represent original material slots 0 through 2.
  uint32_t kind;
  uint32_t leg_count;
  float legs[HLEIG_ACT13_MAX_LEGS][6];
} HleigHardwareCrackEmitter;

// Campaign scene snapshots use the same attachment as the Act 13 compatibility feed.
// The cells are packed by row and each source carries its own rays. Since version 2,
// only emitter_count tail records are serialized, and a projector can have four
// original emitter objects at the same source cell.
typedef struct HleigHardwareCrackScene {
  uint32_t schema;
  uint32_t size;
  uint64_t revision;
  uint64_t session;
  uint32_t phase;
  uint32_t reason;
  uint32_t generation;
  uint32_t update;
  uint32_t owner;
  uint32_t scene;
  uint64_t path_hash;
  uint32_t columns;
  uint32_t rows;
  uint32_t player;
  uint32_t latch;
  int32_t cursor_column;
  int32_t cursor_row;
  float scene_timer;
  float latch_timer;
  uint32_t emitter_count;
  uint32_t reserved;
  char path[HLEIG_HWCR_PATH_CAPACITY];
  HleigAct13Tool tools[HLEIG_ACT13_TOOLS];
  HleigAct13Camera camera;
  HleigAct13Cell cells[HLEIG_HWCR_MAX_CELLS];
  HleigHardwareCrackEmitter emitters[HLEIG_HWCR_MAX_EMITTERS];
} HleigHardwareCrackScene;

HLEIG_HOST_API int hleig_hwcr_publish_scene(const HleigHardwareCrackScene* source);
HLEIG_HOST_API int hleig_hwcr_prepare_scene(uint64_t session, uint32_t generation, uint32_t owner,
                                          uint64_t path_hash, const char* path, uint32_t path_size);
HLEIG_HOST_API int hleig_hwcr_read_scene(uint64_t session, uint64_t after_revision,
                                        HleigHardwareCrackScene* destination);
HLEIG_HOST_API int hleig_hwcr_read_update(uint64_t session, uint32_t generation, uint32_t update,
                                         HleigHardwareCrackScene* destination);
HLEIG_HOST_API int hleig_hwcr_read_scene_full(uint64_t session, uint64_t after_revision,
                                             HleigHardwareCrackScene* destination);
HLEIG_HOST_API int hleig_hwcr_read_update_full(uint64_t session, uint32_t generation, uint32_t update,
                                              HleigHardwareCrackScene* destination);
HLEIG_HOST_API int hleig_hwcr_complete(uint64_t session, uint32_t generation, uint32_t owner,
                                      uint32_t scene, uint32_t update);

// The host owns attachment. A second attachment returns zero.
HLEIG_HOST_API uint64_t hleig_act13_attach(void);
HLEIG_HOST_API uint64_t hleig_act13_active_session(void);
HLEIG_HOST_API void hleig_act13_detach(uint64_t session);
HLEIG_HOST_API int hleig_act13_publish(const HleigAct13State* source);
// A successfully loaded board can prepare graphics before its first playable update.
HLEIG_HOST_API void hleig_act13_note_board_loaded(uint64_t session);
HLEIG_HOST_API int hleig_act13_board_preparation_requested(uint64_t session);
HLEIG_HOST_API void hleig_act13_invalidate(uint64_t session, uint32_t reason, int retire);
HLEIG_HOST_API int hleig_act13_read(uint64_t after_revision, HleigAct13State* destination);
HLEIG_HOST_API int hleig_act13_publish_board(const HleigAct13BoardState* source);
// A camera is published atomically with the board update that supplied it.
HLEIG_HOST_API int hleig_act13_publish_scene(const HleigAct13SceneState* source);
// Retain the last fully captured Act 13 frame and append the original completion step.
HLEIG_HOST_API int hleig_act13_complete(uint64_t session, uint32_t generation,
                                      uint32_t owner, uint32_t scene, uint32_t update);
// Returns schema 2 when a board is present and schema 1 for legacy frames and lifecycle events.
// A completed board's final frame and retirement are read in revision order.
HLEIG_HOST_API int hleig_act13_read_board(uint64_t after_revision, HleigAct13BoardState* destination);
// Returns schema 3 for camera frames, retaining the existing schemas for other events.
HLEIG_HOST_API int hleig_act13_read_scene(uint64_t after_revision, HleigAct13SceneState* destination);
// Match a draw's camera to the newest retained scene in an active generation and update range.
HLEIG_HOST_API int hleig_act13_match_camera(uint64_t session, uint32_t generation,
                                           uint32_t first_update, uint32_t last_update,
                                           const HleigAct13Camera* camera,
                                           HleigAct13SceneState* destination);
// Read a retained scene by the source update carried by the original draw.
HLEIG_HOST_API int hleig_act13_read_update(uint64_t session, uint32_t generation, uint32_t update,
                                          HleigAct13SceneState* destination);

#ifdef __cplusplus
}
#endif
