#include "host_scene_draw_lease.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>

namespace {

constexpr char kLevelPath[] = "PacketAttack\\Hack_1_2.tur";

void Expect(bool condition, const char* message) {
  if (!condition) {
    std::fprintf(stderr, "FAIL: %s\n", message);
    std::exit(1);
  }
}

HostPacketShadowSnapshot VerifiedSnapshot() {
  HostPacketShadowSnapshot snapshot;
  snapshot.sequence = 1;
  snapshot.scene = 0x1000;
  snapshot.class_table = kPacketAttackClassTable;
  snapshot.engine_434 = 0x2000;
  snapshot.container_71c0 = 0x3000;
  snapshot.container_reverse_440 = 0x2000;
  snapshot.global_path_pointer_3bc = 0x4000;
  snapshot.level_path_pointer_574 = 0x4000;
  snapshot.level_object_474 = 0x5000;
  snapshot.level_identity_ready = true;
  const std::size_t length =
      std::min(sizeof(kLevelPath) - 1, snapshot.level_path.size() - 1);
  std::copy_n(kLevelPath, length, snapshot.level_path.data());
  return snapshot;
}

void TestVerifiedIdentityAccepted() {
  const HostPacketShadowSnapshot snapshot = VerifiedSnapshot();
  Expect(IsVerifiedPacketAttackLeaseIdentity(kLevelPath, snapshot),
         "fully verified Packet Attack identity accepted");
  Expect(IsVerifiedPacketAttackLeaseIdentity(
             "packetattack/hack_1_2.TUR", snapshot),
         "normalized equivalent identity accepted");
}

void TestIncompleteIdentityRejected() {
  HostPacketShadowSnapshot snapshot = VerifiedSnapshot();
  snapshot.level_identity_ready = false;
  Expect(!IsVerifiedPacketAttackLeaseIdentity(kLevelPath, snapshot),
         "non-ready identity rejected");
}

void TestWrongCandidatePathRejected() {
  const HostPacketShadowSnapshot snapshot = VerifiedSnapshot();
  Expect(!IsVerifiedPacketAttackLeaseIdentity(
             R"(PacketAttack\Hack_2A_3.tur)", snapshot),
         "candidate and snapshot level paths must agree");
  Expect(!IsVerifiedPacketAttackLeaseIdentity(
             R"(SoftwareHack\Hack_1_1.hack)", snapshot),
         "non-PacketAttack candidate rejected");
}

void TestBrokenObjectCycleRejected() {
  HostPacketShadowSnapshot snapshot = VerifiedSnapshot();
  snapshot.container_reverse_440 = 0x2004;
  Expect(!IsVerifiedPacketAttackLeaseIdentity(kLevelPath, snapshot),
         "manager/container cycle mismatch rejected");
}

void TestMissingPersistentObjectsRejected() {
  HostPacketShadowSnapshot snapshot = VerifiedSnapshot();
  snapshot.level_object_474 = 0;
  Expect(!IsVerifiedPacketAttackLeaseIdentity(kLevelPath, snapshot),
         "missing level object rejected");

  snapshot = VerifiedSnapshot();
  snapshot.container_71c0 = 0;
  Expect(!IsVerifiedPacketAttackLeaseIdentity(kLevelPath, snapshot),
         "missing container rejected");

  snapshot = VerifiedSnapshot();
  snapshot.global_path_pointer_3bc = 0;
  Expect(!IsVerifiedPacketAttackLeaseIdentity(kLevelPath, snapshot),
         "missing script path pointer rejected");
}

void TestUnsupportedClassRejected() {
  HostPacketShadowSnapshot snapshot = VerifiedSnapshot();
  snapshot.class_table = 0x820E7858;
  Expect(!IsVerifiedPacketAttackLeaseIdentity(kLevelPath, snapshot),
         "unsupported scene class rejected");
}

}  // namespace

int main() {
  TestVerifiedIdentityAccepted();
  TestIncompleteIdentityRejected();
  TestWrongCandidatePathRejected();
  TestBrokenObjectCycleRejected();
  TestMissingPersistentObjectsRejected();
  TestUnsupportedClassRejected();
  std::puts("all Packet Attack draw lease identity tests passed");
  return 0;
}
