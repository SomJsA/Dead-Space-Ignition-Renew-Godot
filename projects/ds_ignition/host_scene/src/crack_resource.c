#include "ds_host_scene/crack_resource.h"

#include <string.h>

enum {
  DS_CRACK_HEADER_BYTES = 32u,
  DS_CRACK_NODE_BYTES = 52u,
  DS_CRACK_FORMAT_SCRATCH = 4u,
  DS_CRACK_FORMAT_RETAIL = 7u,
  DS_CRACK_MAX_GRID_AXIS = 32u,
  DS_CRACK_MAX_CELL_AXIS = 4096u,
  DS_CRACK_MAX_OBJECT_HINT = 4096u
};

static uint32_t read_be32(const uint8_t* bytes) {
  return ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) |
         ((uint32_t)bytes[2] << 8) | (uint32_t)bytes[3];
}

static int parse_header(const uint8_t* payload, size_t payload_size,
                        ds_crack_header* header) {
  uint16_t format_id;
  uint8_t grid_width;
  uint8_t grid_height;
  uint32_t object_count_hint;
  uint32_t cell_width;
  uint32_t cell_height;

  if (payload == NULL || header == NULL ||
      payload_size < DS_CRACK_HEADER_BYTES) {
    return 0;
  }

  header->signature = read_be32(payload);
  format_id = (uint16_t)(header->signature >> 16);
  grid_width = (uint8_t)((header->signature >> 8) & 0xffu);
  grid_height = (uint8_t)(header->signature & 0xffu);
  object_count_hint = read_be32(payload + 4u);
  cell_width = read_be32(payload + 8u);
  cell_height = read_be32(payload + 12u);

  if ((format_id != DS_CRACK_FORMAT_SCRATCH &&
       format_id != DS_CRACK_FORMAT_RETAIL) ||
      grid_width == 0u || grid_height == 0u ||
      grid_width > DS_CRACK_MAX_GRID_AXIS ||
      grid_height > DS_CRACK_MAX_GRID_AXIS ||
      object_count_hint == 0u ||
      object_count_hint > DS_CRACK_MAX_OBJECT_HINT ||
      cell_width == 0u || cell_height == 0u ||
      cell_width > DS_CRACK_MAX_CELL_AXIS ||
      cell_height > DS_CRACK_MAX_CELL_AXIS) {
    return 0;
  }

  header->format_id = format_id;
  header->grid_width = grid_width;
  header->grid_height = grid_height;
  header->object_count_hint = object_count_hint;
  header->cell_width = cell_width;
  header->cell_height = cell_height;
  header->header_word_16 = read_be32(payload + 16u);
  header->header_word_20 = read_be32(payload + 20u);
  header->header_word_24 = read_be32(payload + 24u);
  header->header_word_28 = read_be32(payload + 28u);
  return 1;
}

static int is_node_candidate(const uint8_t* record,
                             const ds_crack_header* header) {
  uint32_t packed_position;
  uint8_t x;
  uint8_t y;

  if (read_be32(record) != 3u || read_be32(record + 4u) != 0u ||
      read_be32(record + 8u) != 4u || read_be32(record + 16u) != 0u) {
    return 0;
  }

  packed_position = read_be32(record + 12u);
  x = (uint8_t)(packed_position >> 24);
  y = (uint8_t)((packed_position >> 16) & 0xffu);
  return x < header->grid_width && y < header->grid_height;
}

int ds_crack_parse(const uint8_t* payload, size_t payload_size,
                   ds_crack_scene* scene) {
  ds_crack_header header;
  uint32_t total = 0u;
  uint32_t stored = 0u;

  if (scene == NULL) {
    return 0;
  }
  memset(scene, 0, sizeof(*scene));
  if (!parse_header(payload, payload_size, &header)) {
    return 0;
  }
  scene->header = header;

  for (size_t offset = DS_CRACK_HEADER_BYTES;
       offset + DS_CRACK_NODE_BYTES <= payload_size; offset += 4u) {
    const uint8_t* record = payload + offset;
    if (!is_node_candidate(record, &header)) {
      continue;
    }
    ++total;
    if (stored < DS_CRACK_MAX_NODE_CANDIDATES) {
      ds_crack_node_candidate* node = &scene->nodes[stored];
      const uint32_t packed_position = read_be32(record + 12u);

      node->payload_offset = (uint32_t)offset;
      node->x = (uint8_t)(packed_position >> 24);
      node->y = (uint8_t)((packed_position >> 16) & 0xffu);
      node->attributes = (uint16_t)(packed_position & 0xffffu);
      node->packed_position = packed_position;
      for (size_t word = 0u; word < DS_CRACK_NODE_WORD_COUNT; ++word) {
        node->words[word] = read_be32(record + word * 4u);
      }
      ++stored;
    }
  }

  scene->node_candidate_count = stored;
  scene->total_node_candidates = total;
  return 1;
}
