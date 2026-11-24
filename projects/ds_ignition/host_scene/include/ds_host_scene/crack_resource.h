#ifndef DS_HOST_SCENE_CRACK_RESOURCE_H_
#define DS_HOST_SCENE_CRACK_RESOURCE_H_

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define DS_CRACK_RESOURCE_ABI_VERSION 1u
#define DS_CRACK_NODE_WORD_COUNT 13u
#define DS_CRACK_MAX_NODE_CANDIDATES 512u

typedef struct ds_crack_header {
  uint32_t signature;
  uint16_t format_id;
  uint8_t grid_width;
  uint8_t grid_height;
  uint32_t object_count_hint;
  uint32_t cell_width;
  uint32_t cell_height;
  uint32_t header_word_16;
  uint32_t header_word_20;
  uint32_t header_word_24;
  uint32_t header_word_28;
} ds_crack_header;

// The audited corpus establishes the 52-byte [3, 0, 4, ...] record prefix,
// packed grid coordinates, and a zero word at offset +16. The remaining words
// are retained verbatim because their object/link/material semantics are not
// yet proven.
typedef struct ds_crack_node_candidate {
  uint32_t payload_offset;
  uint8_t x;
  uint8_t y;
  uint16_t attributes;
  uint32_t packed_position;
  uint32_t words[DS_CRACK_NODE_WORD_COUNT];
} ds_crack_node_candidate;

typedef struct ds_crack_scene {
  ds_crack_header header;
  uint32_t node_candidate_count;
  uint32_t total_node_candidates;
  ds_crack_node_candidate nodes[DS_CRACK_MAX_NODE_CANDIDATES];
} ds_crack_scene;

// Parse an in-memory Xbox 360 .crack payload without modifying it. The parser
// accepts the two format ids observed in the shipped corpus (4 and 7), then
// extracts only records that pass the conservative candidate checks. Returns
// non-zero on success. scene is always initialized when the arguments are
// valid, including when no node candidates are found.
int ds_crack_parse(const uint8_t* payload, size_t payload_size,
                   ds_crack_scene* scene);

#ifdef __cplusplus
}  // extern "C"
#endif

#endif  // DS_HOST_SCENE_CRACK_RESOURCE_H_
