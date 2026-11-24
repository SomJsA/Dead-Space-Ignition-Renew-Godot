#include "ds_host_scene/crack_resource.h"
#include "ds_host_scene/host_scene_protocol.h"
#include "ds_host_scene/minigame_input_map.h"

#include <stdio.h>
#include <string.h>

static int failures = 0;

static void expect(int condition, const char* message) {
  if (!condition) {
    fprintf(stderr, "FAIL: %s\n", message);
    ++failures;
  }
}

static void write_be32(unsigned char* bytes, unsigned int offset,
                       uint32_t value) {
  bytes[offset + 0u] = (unsigned char)(value >> 24);
  bytes[offset + 1u] = (unsigned char)(value >> 16);
  bytes[offset + 2u] = (unsigned char)(value >> 8);
  bytes[offset + 3u] = (unsigned char)value;
}

static void write_node(unsigned char* bytes, size_t offset, unsigned int x,
                       unsigned int y, uint16_t attributes) {
  memset(bytes + offset, 0, 52u);
  write_be32(bytes, (unsigned int)offset + 0u, 3u);
  write_be32(bytes, (unsigned int)offset + 4u, 0u);
  write_be32(bytes, (unsigned int)offset + 8u, 4u);
  write_be32(bytes, (unsigned int)offset + 12u,
             ((uint32_t)x << 24) | ((uint32_t)y << 16) |
                 (uint32_t)attributes);
  write_be32(bytes, (unsigned int)offset + 16u, 0u);
  write_be32(bytes, (unsigned int)offset + 20u, 0x3f800000u);
}

static void test_crack_parser(void) {
  unsigned char payload[32u + 3u * 52u];
  ds_crack_scene scene;

  memset(payload, 0, sizeof(payload));
  write_be32(payload, 0u, 0x00070c0au);
  write_be32(payload, 4u, 3u);
  write_be32(payload, 8u, 28u);
  write_be32(payload, 12u, 28u);
  write_be32(payload, 16u, 2u);
  write_be32(payload, 20u, 4u);
  write_be32(payload, 24u, 10u);
  write_be32(payload, 28u, 0x0002fffdu);
  write_node(payload, 32u, 0u, 0u, 0u);
  write_node(payload, 84u, 11u, 9u, 0x1234u);
  write_node(payload, 136u, 12u, 9u, 0u);

  expect(ds_crack_parse(payload, sizeof(payload), &scene) == 1,
         "synthetic crack parses");
  expect(scene.header.format_id == 7u, "format id extracted");
  expect(scene.header.grid_width == 12u, "grid width extracted");
  expect(scene.header.grid_height == 10u, "grid height extracted");
  expect(scene.header.cell_width == 28u, "cell width extracted");
  expect(scene.total_node_candidates == 2u,
         "out-of-bounds node candidate rejected");
  expect(scene.node_candidate_count == 2u, "node candidates stored");
  expect(scene.nodes[0].x == 0u && scene.nodes[0].y == 0u,
         "first node coordinates");
  expect(scene.nodes[1].x == 11u && scene.nodes[1].y == 9u,
         "second node coordinates");
  expect(scene.nodes[1].attributes == 0x1234u,
         "node attributes preserved");

  write_be32(payload, 0u, 0x00030c0au);
  expect(ds_crack_parse(payload, sizeof(payload), &scene) == 0,
         "unknown format rejected");
  expect(ds_crack_parse(payload, 16u, &scene) == 0, "short payload rejected");
}

static void test_scene_lease(void) {
  ds_scene_lease lease;
  ds_semantic_input_action action;

  expect(ds_scene_kind_from_level_path(
             "HardwareCrack\\Hack_1_3.crack") ==
             DS_HOST_SCENE_HARDWARE_CRACK,
         "hardware crack path recognized");
  expect(ds_scene_kind_from_level_path(
             "Resource/PacketAttack/Hack_1_2.tur") ==
             DS_HOST_SCENE_PACKET_ATTACK,
         "packet attack path recognized");
  expect(ds_scene_kind_from_level_path("SoftwareHack/Hack_1_1.hack") ==
             DS_HOST_SCENE_SYSTEM_OVERRIDE,
         "system override path recognized");
  expect(ds_scene_kind_from_level_path("Resource/HardwareCrackSet.zif") ==
             DS_HOST_SCENE_UNKNOWN,
         "startup bundle rejected");
  expect(ds_scene_kind_from_level_path("HardwareCrack/Hack_1_3.crack.bak") ==
             DS_HOST_SCENE_UNKNOWN,
         "wrong extension rejected");

  expect(ds_scene_lease_open("HardwareCrack/Hack_1_3.crack", 7u, 3u, 100u,
                             &lease) == 1,
         "lease opens for level");
  expect(lease.state == DS_SCENE_LEASE_ACTIVE, "lease starts active");
  expect((lease.flags & DS_SCENE_LEASE_SNAPSHOT_VALID) == 0u,
         "lease starts without snapshot");
  expect(ds_scene_lease_update_snapshot(&lease, 1u, 120u) == 1,
         "snapshot accepted");

  memset(&action, 0, sizeof(action));
  action.kind = DS_INPUT_ACTION_MOVE_SELECTION;
  action.phase = DS_INPUT_PHASE_UPDATE;
  action.generation = 3u;
  action.sequence = 1u;
  action.x_q16 = 1234u;
  action.y_q16 = 5678u;
  expect(ds_input_action_validate(&action) == 1, "action validates");
  expect(ds_scene_lease_accepts_action(&lease, &action) == 1,
         "hardware action accepted by active lease");

  action.kind = DS_INPUT_ACTION_STEER;
  expect(ds_scene_lease_accepts_action(&lease, &action) == 0,
         "packet action rejected for hardware scene");
  action.kind = DS_INPUT_ACTION_MOVE_SELECTION;
  action.generation = 4u;
  expect(ds_scene_lease_accepts_action(&lease, &action) == 0,
         "stale generation rejected");

  ds_scene_lease_invalidate(&lease);
  action.generation = 3u;
  expect(lease.state == DS_SCENE_LEASE_STALE, "lease invalidates");
  expect(ds_scene_lease_accepts_action(&lease, &action) == 0,
         "stale lease rejects actions");
  ds_scene_lease_release(&lease);
  expect(lease.state == DS_SCENE_LEASE_RELEASED, "lease releases");
}

static void test_minigame_input_bindings(void) {
  const ds_minigame_input_binding* binding;
  size_t count = 0u;

  (void)ds_minigame_input_bindings(DS_HOST_SCENE_HARDWARE_CRACK, &count);
  expect(count == 6u, "hardware binding count");
  binding = ds_minigame_input_binding_find(
      DS_HOST_SCENE_HARDWARE_CRACK, DS_MINIGAME_CONTROL_FACE_A);
  expect(binding != NULL, "hardware A binding exists");
  expect(binding->xinput_button_mask == 0x1000u, "hardware A mask");
  expect(binding->guest_action_index == 31u, "hardware A action index");
  expect(binding->guest_action_offset == 243u, "hardware A byte offset");
  expect(binding->guest_action_trigger_mask == 0x01u,
         "hardware A trigger bit");

  binding = ds_minigame_input_binding_find(
      DS_HOST_SCENE_PACKET_ATTACK, DS_MINIGAME_CONTROL_FACE_X);
  expect(binding != NULL, "packet X binding exists");
  expect(binding->guest_action_offset == 244u, "packet X byte offset");
  expect(binding->guest_action_trigger_mask == 0x10u,
         "packet X trigger bit");

  (void)ds_minigame_input_bindings(DS_HOST_SCENE_SYSTEM_OVERRIDE, &count);
  expect(count == 3u, "system override binding count");
  binding = ds_minigame_input_binding_find(
      DS_HOST_SCENE_SYSTEM_OVERRIDE, DS_MINIGAME_CONTROL_FACE_A);
  expect(binding == NULL, "system override A remains unbound");
  binding = ds_minigame_input_binding_find(
      DS_HOST_SCENE_SYSTEM_OVERRIDE, DS_MINIGAME_CONTROL_FACE_B);
  expect(binding != NULL, "system override B binding exists");
  expect(binding->guest_action_offset == 245u, "system override B offset");
  expect(binding->guest_action_trigger_mask == 0x01u,
         "system override B trigger bit");
}

int main(void) {
  test_crack_parser();
  test_scene_lease();
  test_minigame_input_bindings();
  if (failures != 0) {
    fprintf(stderr, "%d test(s) failed\n", failures);
    return 1;
  }
  puts("all host-scene sidecar tests passed");
  return 0;
}
