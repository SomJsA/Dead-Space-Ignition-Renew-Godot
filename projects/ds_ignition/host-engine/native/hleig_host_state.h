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
  HLEIG_ACT13_EMITTERS = 2,
  HLEIG_ACT13_MAX_LEGS = 24,
  HLEIG_ACT13_TOOLS = 6,
};

enum {
  HLEIG_ACT13_WAITING = 0,
  HLEIG_ACT13_FRAME = 1,
  HLEIG_ACT13_HIDDEN = 2,
  HLEIG_ACT13_RETIRED = 3,
  HLEIG_ACT13_CLOSED = 4,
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

// The host owns attachment. A second attachment returns zero.
HLEIG_HOST_API uint64_t hleig_act13_attach(void);
HLEIG_HOST_API uint64_t hleig_act13_active_session(void);
HLEIG_HOST_API void hleig_act13_detach(uint64_t session);
HLEIG_HOST_API int hleig_act13_publish(const HleigAct13State* source);
HLEIG_HOST_API void hleig_act13_invalidate(uint64_t session, uint32_t reason, int retire);
HLEIG_HOST_API int hleig_act13_read(uint64_t after_revision, HleigAct13State* destination);

#ifdef __cplusplus
}
#endif
