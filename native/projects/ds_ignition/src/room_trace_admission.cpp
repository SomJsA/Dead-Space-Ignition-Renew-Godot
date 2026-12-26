#include "room_trace_admission.h"

#if defined(HLEIG_GODOT_STATE_BRIDGE)
#include "hleig_hosted_room.h"
#endif

#include <algorithm>
#include <cstddef>
#include <span>
#include <string>
#include <string_view>
#include <utility>

#include <rex/kernel/guest_memory.h>

namespace ds_ignition::room {
namespace {
constexpr std::uint32_t kGameplayRoot = 0x8267CD48;
constexpr std::uint32_t kFirstActor = 31412;
constexpr std::uint32_t kActorSlot = 1244;
constexpr std::array<std::uint32_t, 4> kInitialFields{
    1060, 1064, 1192, 1248};  // Along-track position, lateral position, speed, movement phase.
constexpr std::array<std::string_view, 5> kTrackFiles{
    "softwarehack/mp_1.hack", "softwarehack/mp_2.hack", "softwarehack/mp_3.hack",
    "softwarehack/hack_3a_3b.hack", "softwarehack/hack_3b_5.hack"};
constexpr std::array<std::string_view, 5> kOverrideBoardFiles{
    "packetattack/mp_map1.tur", "packetattack/mp_map2.tur", "packetattack/mp_map3.tur",
    "packetattack/mp_map4.tur", "packetattack/mp_map5.tur"};
constexpr std::array<std::string_view, 5> kHardwareBoardFiles{
    "hardwarecrack/mp_test1.crack", "hardwarecrack/mp_test2.crack", "hardwarecrack/mp_test3.crack",
    "hardwarecrack/mp_test4.crack", "hardwarecrack/mp_test5.crack"};
constexpr std::uint64_t kHashOffsetBasis = 14695981039346656037ull;

std::uint64_t FoldBytes(std::uint64_t hash, std::span<const std::byte> bytes) {
  for (const auto byte : bytes) hash = (hash ^ std::to_integer<unsigned>(byte)) * 1099511628211ull;
  return hash;
}

void WriteDigest(std::span<std::byte, 8> target, std::uint64_t hash) {
  for (unsigned i = 0; i < 8; ++i) target[i] = static_cast<std::byte>(hash >> (56 - i * 8) & 0xffu);
}

std::uint32_t DecodeWord(std::span<const std::uint8_t, 4> bytes) {
  return std::uint32_t{bytes[0]} << 24 | std::uint32_t{bytes[1]} << 16 |
         std::uint32_t{bytes[2]} << 8 | bytes[3];
}

std::uint32_t ReadWord(const rex::kernel::GuestMemory& memory, std::uint32_t address) {
  std::array<std::uint8_t, 4> bytes{};
  if (!memory.CopyFrom(address, std::as_writable_bytes(std::span(bytes)))) return 0;
  return DecodeWord(bytes);
}
std::optional<std::string> ReadGameplayPath(const rex::kernel::GuestMemory& memory) {
  const auto root = ReadWord(memory, kGameplayRoot);
  const auto owner = root ? ReadWord(memory, root + 0x14) : 0;
  const auto path_address = owner ? ReadWord(memory, owner + 0x3bc) : 0;
  if (!path_address) return {};
  auto path = memory.ReadString(path_address, 96);
  if (!path) return {};
  for (auto& ch : *path) {
    if (ch == '\\') ch = '/';
    if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch + ('a' - 'A'));
  }
  return std::move(*path);
}

int ReadLevel(const rex::kernel::GuestMemory& memory, std::span<const std::string_view> files) {
  const auto path = ReadGameplayPath(memory);
  if (!path) return 0;
  const auto file = std::ranges::find(files, *path);
  return file != files.end() ? static_cast<int>(file - files.begin()) + 1 : 0;
}
}  // namespace

std::optional<RoomCheckpoint> ReadTraceAdmission(const rex::kernel::GuestMemory& memory,
                                                  std::uint32_t world) {
  if (!world) return {};
  const auto first = ReadWord(memory, world + kFirstActor);
  const auto second = ReadWord(memory, world + kFirstActor + 4);
  if (!first || !second || first == second || ReadWord(memory, first + kActorSlot) != 1 ||
      ReadWord(memory, second + kActorSlot) != 2) return {};

  const auto level = ReadLevel(memory, kTrackFiles);
  if (!level) return {};
  RoomCheckpoint admission{level, {}};
  std::span<std::byte> state = std::as_writable_bytes(std::span(admission.initial_state));
  for (const auto actor : {first, second}) {
    for (const auto offset : kInitialFields) {
      if (!memory.CopyFrom(actor + offset, state.first(4))) return {};
      state = state.subspan(4);
    }
  }
  return admission;
}

int ReadOverrideLevel(const rex::kernel::GuestMemory& memory) {
  return ReadLevel(memory, kOverrideBoardFiles);
}

namespace {
std::optional<RoomCheckpoint> ReadOverrideBoardData(const rex::kernel::GuestMemory& memory,
                                                     std::uint32_t scene, std::uint32_t board,
                                                     int level, std::vector<std::byte>* board_audit) {
  constexpr std::size_t kMaxTiles = 8192;
  if (!board || !scene) return {};
  const auto tiles = ReadWord(memory, board + 288);
  if (!tiles || tiles > kMaxTiles) return {};
  // Timer limit, elapsed time, and the original outcome.
  constexpr std::array<std::uint32_t, 3> fields{128, 292, kOverrideBoardStateOffset};
  RoomCheckpoint checkpoint{level, {}};
  std::span<std::byte> state = std::as_writable_bytes(std::span(checkpoint.initial_state));
  for (const auto offset : fields) {
    if (!memory.CopyFrom(board + offset, state.first(4))) return {};
    state = state.subspan(4);
  }
  // Preserve the native outcome acknowledgement and its neighboring board flag.
  // Offsets 334 and 335 are local presentation cue latches in sub_8244CB30.
  if (!memory.CopyFrom(board + 332, state.first(2))) return {};
  state = state.subspan(4);
  std::array<std::byte, kMaxTiles> buffer;
  const auto grid = std::span(buffer).first(tiles);
  if (board_audit) {
    // Version, level, tile count, the 32-byte checkpoint, then three planes and seven player words.
    board_audit->resize(8 + checkpoint.initial_state.size() + 3 * tiles + 7 * sizeof(std::uint32_t));
    const std::array header{std::byte{'O'}, std::byte{'V'}, std::byte{'R'}, std::byte{'1'},
                            static_cast<std::byte>(level), std::byte{},
                            static_cast<std::byte>(tiles >> 8), static_cast<std::byte>(tiles & 0xff)};
    std::ranges::copy(header, board_audit->begin());
  }
  auto payload = board_audit ? std::span(*board_audit).subspan(8 + checkpoint.initial_state.size())
                             : std::span<std::byte>{};
  const auto audit = [&payload](std::span<const std::byte> bytes) {
    if (payload.empty()) return;
    std::ranges::copy(bytes, payload.begin());
    payload = payload.subspan(bytes.size());
  };
  auto board_state = kHashOffsetBasis;
  // The match simulation reads the two occupancy planes and the tile flags.
  for (const auto offset : {212u, 216u, 300u}) {
    const auto plane = ReadWord(memory, board + offset);
    if (!plane || !memory.CopyFrom(plane, grid)) return {};
    board_state = FoldBytes(board_state, grid);
    audit(grid);
  }
  auto player_state = kHashOffsetBasis;
  // Energy pools, active virus type, and each local cursor's board coordinates.
  for (const auto offset : {1244u, 1268u, 1296u, 1748u, 1752u, 1804u, 1808u}) {
    const auto word = std::span(buffer).first(4);
    if (!memory.CopyFrom(scene + offset, word)) return {};
    player_state = FoldBytes(player_state, word);
    audit(word);
  }
  WriteDigest(state.first<8>(), board_state);
  WriteDigest(state.subspan<8, 8>(), player_state);
  if (board_audit) {
    std::ranges::copy(std::as_bytes(std::span(checkpoint.initial_state)), board_audit->begin() + 8);
  }
  return checkpoint;
}

}  // namespace

std::optional<RoomCheckpoint> ReadOverrideCheckpoint(const rex::kernel::GuestMemory& memory,
                                                      std::uint32_t scene, std::uint32_t board,
                                                      int level) {
  return ReadOverrideCheckpoint(memory, scene, board, level, nullptr);
}

std::optional<RoomCheckpoint> ReadOverrideCheckpoint(const rex::kernel::GuestMemory& memory,
                                                      std::uint32_t scene, std::uint32_t board,
                                                      int level, std::vector<std::byte>* board_audit) {
  if (!level) return {};
  return ReadOverrideBoardData(memory, scene, board, level, board_audit);
}

std::optional<std::string> ReadCampaignGameplayPath(const rex::kernel::GuestMemory& memory) {
  return ReadGameplayPath(memory);
}

bool ReadOverrideCampaignBoard(const rex::kernel::GuestMemory& memory,
                               std::uint32_t scene, std::uint32_t board, std::string_view path,
                               std::uint32_t tile_count, std::vector<std::byte>& snapshot) {
  const auto current = ReadGameplayPath(memory);
  if (!current || *current != path || !tile_count || ReadWord(memory, board + 288) != tile_count) return false;
  return ReadOverrideBoardData(memory, scene, board, 0, &snapshot).has_value();
}

int ReadHardwareLevel(const rex::kernel::GuestMemory& memory) {
  return ReadLevel(memory, kHardwareBoardFiles);
}

namespace {
constexpr std::uint32_t kFirstHardwareCount = 2952;
constexpr std::uint32_t kHardwareCountStride = 32;
constexpr std::uint32_t kHardwareTurn = 3144;
constexpr std::uint32_t kHardwareCursorPairs = 0x10;
}  // namespace

#if defined(HLEIG_GODOT_STATE_BRIDGE)
bool ReadHardwareRoomPresentation(const rex::kernel::GuestMemory& memory,
                                  std::uint32_t scene, std::uint32_t board, std::uint32_t input,
                                  HleigMp1RoomStateV1& presentation) {
  if (!scene || !board || !input || ReadWord(memory, scene + kHardwareBoardOffset) != board) {
    return false;
  }
  const auto width = ReadWord(memory, board + 0x40C);
  const auto height = ReadWord(memory, board + 0x410);
  if (!width || !height || width > 20 || height > 20) return false;

  std::array<std::uint8_t, kHardwareTurn - kFirstHardwareCount + 4> player_data{};
  if (!memory.CopyFrom(board + kFirstHardwareCount, std::as_writable_bytes(std::span(player_data)))) {
    return false;
  }
  const auto player = DecodeWord(std::span(player_data).last<4>());
  if (player >= 2) return false;

  // The input object links the original scene immediately before the two column/row pairs.
  std::array<std::uint8_t, 8> cursors{};
  if (!memory.CopyFrom(input + kHardwareCursorPairs - 4, std::as_writable_bytes(std::span(cursors))) ||
      DecodeWord(std::span(cursors).first<4>()) != scene) {
    return false;
  }
  HleigMp1RoomStateV1 sample = presentation;
  sample.active_seat = player + 1;
  for (unsigned seat = 0; seat < 2; ++seat) {
    // The checked original counters are ordered Y, X, A within each seat.
    for (unsigned tool = 0; tool < 3; ++tool) {
      const auto offset = (seat * 3 + (2 - tool)) * kHardwareCountStride;
      const auto count = DecodeWord(std::span<const std::uint8_t, 4>(player_data.data() + offset, 4));
      if (count > 0x7fffffffu) return false;
      sample.tool_counts[seat][tool] = static_cast<std::int32_t>(count);
    }
    const auto column = cursors[4 + 2 * seat];
    const auto row = cursors[5 + 2 * seat];
    const bool valid = column < width && row < height;
    sample.cursor_columns[seat] = valid ? column : -1;
    sample.cursor_rows[seat] = valid ? row : -1;
  }
  presentation = sample;
  return true;
}

bool ReadHardwareRoomVisualPresentation(const rex::kernel::GuestMemory& memory,
                                        std::uint32_t scene, std::uint32_t board, std::uint32_t input,
                                        HleigMp1RoomVisualStateV1& presentation) {
  if (!ReadHardwareRoomPresentation(memory, scene, board, input, presentation.room)) return false;
  using Visual = HleigMp1RoomVisualStateV1;
  presentation.mirror_angles.fill(Visual::kEmpty);
  if (ReadWord(memory, board + 0x40C) != Visual::kColumns ||
      ReadWord(memory, board + 0x410) != Visual::kRows) return true;

  constexpr std::uint32_t kGridStride = 20;
  for (std::uint32_t column = 0; column < Visual::kColumns; ++column) {
    for (std::uint32_t row = 0; row < Visual::kRows; ++row) {
      const auto tile = ReadWord(memory, board + 0x518 + 4 * (kGridStride * column + row));
      if (tile && ReadWord(memory, tile + 0x64) == 2) {
        std::array<std::uint8_t, 4> angle{};
        if (!memory.CopyFrom(tile + 0x40, std::as_writable_bytes(std::span(angle)))) return false;
        presentation.mirror_angles[row * Visual::kColumns + column] = DecodeWord(angle);
      }
    }
  }
  return true;
}
#endif

std::optional<RoomCheckpoint> ReadHardwareCheckpoint(const rex::kernel::GuestMemory& memory,
                                                      std::uint32_t input, std::uint32_t board,
                                                      int level, std::vector<std::byte>* board_audit) {
  constexpr std::uint32_t kGridStride = 20;
  const auto width = ReadWord(memory, board + 0x40C);
  const auto height = ReadWord(memory, board + 0x410);
  if (!input || !board || !level || !width || !height || width > kGridStride ||
      height > kGridStride) return {};

  RoomCheckpoint checkpoint{level, {}};
  const auto state = std::as_writable_bytes(std::span(checkpoint.initial_state));
  // Time, turn timer, active seat and both cursor coordinates.
  if (!memory.CopyFrom(board + 0xB6C, state.subspan<0, 4>()) ||
      !memory.CopyFrom(board + 0xC4C, state.subspan<4, 4>()) ||
      !memory.CopyFrom(board + kHardwareTurn, state.subspan<8, 4>()) ||
      !memory.CopyFrom(input + kHardwareCursorPairs, state.subspan<12, 4>())) return {};

  auto board_state = kHashOffsetBasis;
  if (board_audit) board_audit->clear();
  const auto fold_board = [&](std::span<const std::byte> bytes) {
    board_state = FoldBytes(board_state, bytes);
    if (board_audit) board_audit->insert(board_audit->end(), bytes.begin(), bytes.end());
  };
  std::array<std::byte, 4> word{};
  const std::array dimensions{static_cast<std::byte>(width), static_cast<std::byte>(height)};
  fold_board(dimensions);
  for (std::uint32_t column = 0; column < width; ++column) {
    for (std::uint32_t row = 0; row < height; ++row) {
      const auto tile = ReadWord(memory, board + 0x518 + 4 * (kGridStride * column + row));
      const auto kind = tile ? ReadWord(memory, tile + 0x64) : 0;
      if (kind > 15) return {};
      const std::array type{static_cast<std::byte>(kind)};
      fold_board(type);
      if (!kind) continue;
      if (!memory.CopyFrom(tile + 0x70, word)) return {};
      fold_board(word);
      if (kind == 2) {
        // The guest updates this mirror orientation while rotating toward the target.
        if (!memory.CopyFrom(tile + 0x40, word)) return {};
        fold_board(word);
      }
      if ((kind >= 4 && kind <= 6) || kind == 13 || kind == 14) {
        if (!memory.CopyFrom(tile + 0x89, std::span(word).first(1))) return {};
        fold_board(std::span(word).first(1));
      }
    }
  }
  auto player_state = kHashOffsetBasis;
  // Six inventory counts, current tool and turn state.
  for (auto offset = kFirstHardwareCount; offset <= kHardwareTurn; offset += kHardwareCountStride) {
    if (!memory.CopyFrom(board + offset, word)) return {};
    player_state = FoldBytes(player_state, word);
  }
  WriteDigest(state.subspan<16, 8>(), board_state);
  WriteDigest(state.subspan<24, 8>(), player_state);
  return checkpoint;
}

std::optional<std::array<std::uint32_t, 2>> ReadHardwareWins(
    const rex::kernel::GuestMemory& memory) {
  const auto root = ReadWord(memory, kGameplayRoot);
  const auto menu = root ? ReadWord(memory, root + 0x14) : 0;
  if (!menu) return {};
  const auto first_pad = ReadWord(memory, menu + 968);
  const auto second_pad = ReadWord(memory, menu + 964);
  const auto first_record = ReadWord(memory, menu + 988);
  const auto second_record = ReadWord(memory, menu + 992);
  if (first_pad >= 2 || second_pad >= 2 || first_pad == second_pad ||
      first_record >= 2 || second_record >= 2 || first_record == second_record) return {};
  std::array<std::uint32_t, 2> wins{};
  wins[first_pad] = ReadWord(memory, menu + 980 + 4 * first_record);
  wins[second_pad] = ReadWord(memory, menu + 980 + 4 * second_record);
  return wins;
}

}  // namespace ds_ignition::room
