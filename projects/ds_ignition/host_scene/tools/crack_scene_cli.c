#include "ds_host_scene/crack_resource.h"

#include <stdio.h>
#include <stdlib.h>

static void print_json_string(const char* value) {
  putchar('"');
  while (value != NULL && *value != '\0') {
    const unsigned char ch = (unsigned char)*value++;
    switch (ch) {
      case '\\':
        fputs("\\\\", stdout);
        break;
      case '"':
        fputs("\\\"", stdout);
        break;
      case '\n':
        fputs("\\n", stdout);
        break;
      case '\r':
        fputs("\\r", stdout);
        break;
      case '\t':
        fputs("\\t", stdout);
        break;
      default:
        if (ch < 0x20u) {
          printf("\\u%04x", ch);
        } else {
          putchar((int)ch);
        }
        break;
    }
  }
  putchar('"');
}

static int read_file(const char* path, unsigned char** bytes,
                     size_t* byte_count) {
  FILE* file;
  long length;
  unsigned char* data;

  if (path == NULL || bytes == NULL || byte_count == NULL) {
    return 0;
  }
  *bytes = NULL;
  *byte_count = 0u;
  file = fopen(path, "rb");
  if (file == NULL) {
    return 0;
  }
  if (fseek(file, 0L, SEEK_END) != 0) {
    fclose(file);
    return 0;
  }
  length = ftell(file);
  if (length < 0 || fseek(file, 0L, SEEK_SET) != 0) {
    fclose(file);
    return 0;
  }

  data = (unsigned char*)malloc((size_t)length);
  if (data == NULL && length != 0L) {
    fclose(file);
    return 0;
  }
  if ((size_t)length != 0u &&
      fread(data, 1u, (size_t)length, file) != (size_t)length) {
    free(data);
    fclose(file);
    return 0;
  }
  fclose(file);
  *bytes = data;
  *byte_count = (size_t)length;
  return 1;
}

static void print_text(const char* path, size_t byte_count,
                       const ds_crack_scene* scene, int print_nodes) {
  const ds_crack_header* header = &scene->header;
  printf("file: %s\n", path);
  printf("bytes: %zu\n", byte_count);
  printf("signature: 0x%08x\n", header->signature);
  printf("format_id: %u\n", (unsigned)header->format_id);
  printf("grid: %ux%u\n", (unsigned)header->grid_width,
         (unsigned)header->grid_height);
  printf("cell: %ux%u\n", (unsigned)header->cell_width,
         (unsigned)header->cell_height);
  printf("object_count_hint: %u\n", (unsigned)header->object_count_hint);
  printf("header_words_16_28: 0x%08x 0x%08x 0x%08x 0x%08x\n",
         header->header_word_16, header->header_word_20,
         header->header_word_24, header->header_word_28);
  printf("node_candidates: %u\n",
         (unsigned)scene->total_node_candidates);
  if (scene->total_node_candidates > scene->node_candidate_count) {
    printf("node_candidates_stored: %u\n",
           (unsigned)scene->node_candidate_count);
  }
  if (print_nodes) {
    for (uint32_t i = 0u; i < scene->node_candidate_count; ++i) {
      const ds_crack_node_candidate* node = &scene->nodes[i];
      printf("node[%u]: offset=0x%x x=%u y=%u attributes=0x%04x\n",
             (unsigned)i, node->payload_offset, (unsigned)node->x,
             (unsigned)node->y, (unsigned)node->attributes);
    }
  }
}

static void print_json(const char* path, size_t byte_count,
                       const ds_crack_scene* scene, int print_nodes) {
  const ds_crack_header* header = &scene->header;
  printf("{\"file\":");
  print_json_string(path);
  printf(",\"bytes\":%zu", byte_count);
  printf(",\"signature\":%u", header->signature);
  printf(",\"format_id\":%u", (unsigned)header->format_id);
  printf(",\"grid_width\":%u", (unsigned)header->grid_width);
  printf(",\"grid_height\":%u", (unsigned)header->grid_height);
  printf(",\"cell_width\":%u", (unsigned)header->cell_width);
  printf(",\"cell_height\":%u", (unsigned)header->cell_height);
  printf(",\"object_count_hint\":%u",
         (unsigned)header->object_count_hint);
  printf(",\"node_candidates\":%u",
         (unsigned)scene->total_node_candidates);
  if (print_nodes) {
    printf(",\"nodes\":[");
    for (uint32_t i = 0u; i < scene->node_candidate_count; ++i) {
      const ds_crack_node_candidate* node = &scene->nodes[i];
      if (i != 0u) {
        putchar(',');
      }
      printf("{\"offset\":%u,\"x\":%u,\"y\":%u,\"attributes\":%u}",
             node->payload_offset, (unsigned)node->x, (unsigned)node->y,
             (unsigned)node->attributes);
    }
    putchar(']');
  }
  puts("}");
}

int main(int argc, char** argv) {
  const char* path = NULL;
  unsigned char* bytes = NULL;
  size_t byte_count = 0u;
  ds_crack_scene scene;
  int print_nodes = 0;
  int json = 0;
  int parse_result;

  for (int i = 1; i < argc; ++i) {
    if (argv[i][0] == '-' && argv[i][1] == '-') {
      if (argv[i][2] == 'n' && argv[i][3] == 'o' && argv[i][4] == 'd' &&
          argv[i][5] == 'e' && argv[i][6] == 's' && argv[i][7] == '\0') {
        print_nodes = 1;
      } else if (argv[i][2] == 'j' && argv[i][3] == 's' &&
                 argv[i][4] == 'o' && argv[i][5] == 'n' &&
                 argv[i][6] == '\0') {
        json = 1;
      } else {
        fprintf(stderr, "unknown option: %s\n", argv[i]);
        return 2;
      }
    } else if (path == NULL) {
      path = argv[i];
    } else {
      fprintf(stderr, "unexpected argument: %s\n", argv[i]);
      return 2;
    }
  }

  if (path == NULL) {
    fprintf(stderr, "usage: ds_crack_scene_cli [--json] [--nodes] <file.crack>\n");
    return 2;
  }
  if (!read_file(path, &bytes, &byte_count)) {
    fprintf(stderr, "failed to read: %s\n", path);
    return 2;
  }

  parse_result = ds_crack_parse(bytes, byte_count, &scene);
  free(bytes);
  if (!parse_result) {
    fprintf(stderr, "not a supported .crack payload: %s\n", path);
    return 1;
  }

  if (json) {
    print_json(path, byte_count, &scene, print_nodes);
  } else {
    print_text(path, byte_count, &scene, print_nodes);
  }
  return 0;
}
