#ifndef HLEIG_MP1_FIXED_REFLECTOR_POSE_H_
#define HLEIG_MP1_FIXED_REFLECTOR_POSE_H_

#include <array>
#include <bit>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace {
namespace mp1_fixed_reflector {

// Local MPF1 encoding. The room swap is the one used by the existing HMD reader.
constexpr uint32_t kMagic = 0x3146504d;
constexpr size_t kCellCount = 4;
constexpr size_t kHeaderWords = 4;
constexpr size_t kRecordWords = 3;
using Packet = std::array<uint32_t, kHeaderWords + kCellCount * kRecordWords>;
using World = std::array<uint32_t, 16>;
static_assert(sizeof(Packet) == 64 && sizeof(float) == 4);
static_assert(std::endian::native == std::endian::little);

struct Cell {
  uint32_t column;
  uint32_t row;
};

// HardwareCrack/mp_test1.crack, version 7. The four verified pivot stands.
constexpr std::array<Cell, kCellCount> kCells{{{4, 3}, {7, 3}, {4, 6}, {7, 6}}};
constexpr float kOriginX = -19.114055f;
constexpr float kOriginY = 15.204557f;
constexpr float kPitch = 4.621571f;
constexpr float kPivotZ = -0.17123136f;
constexpr float kPositionTolerance = 0.05f;
constexpr float kBasisTolerance = 0.002f;

inline bool Near(float value, float reference, float tolerance) {
  return std::abs(value - reference) <= tolerance;
}

class Frame {
 public:
  bool Stage(unsigned strip, const World& world) {
    if (strip >= strips_.size()) return false;
    std::array<float, 16> matrix{};
    for (size_t i = 0; i < world.size(); ++i) {
      matrix[i] = std::bit_cast<float>(world[i]);
      if (!std::isfinite(matrix[i])) return false;
    }
    const float x = matrix[0];
    const float y = matrix[1];
    if (!Near(x * x + y * y, 1.0f, kBasisTolerance) ||
        !Near(matrix[4], -y, kBasisTolerance) ||
        !Near(matrix[5], x, kBasisTolerance) ||
        !Near(matrix[10], 1.0f, kBasisTolerance) ||
        !Near(matrix[15], 1.0f, kBasisTolerance) ||
        !Near(matrix[14], kPivotZ, kPositionTolerance)) {
      return false;
    }
    for (const size_t i : {2u, 3u, 6u, 7u, 8u, 9u, 11u}) {
      if (!Near(matrix[i], 0.0f, kBasisTolerance)) return false;
    }

    for (size_t i = 0; i < kCells.size(); ++i) {
      const auto cell = kCells[i];
      if (!Near(matrix[12], kOriginX + kPitch * cell.column, kPositionTolerance) ||
          !Near(matrix[13], kOriginY - kPitch * cell.row, kPositionTolerance)) {
        continue;
      }
      auto& sample = strips_[strip][i];
      if (sample.present) {
        duplicate_ = true;
        return false;
      }
      sample = {true, world};
      return true;
    }
    return false;
  }

  Packet Finish(uint32_t swap) const {
    if (!swap || duplicate_) return {};
    Packet result{kMagic, swap, static_cast<uint32_t>(kCells.size()), 0};
    for (size_t i = 0; i < kCells.size(); ++i) {
      const auto& upper = strips_[0][i];
      const auto& lower = strips_[1][i];
      if (!upper.present || !lower.present || upper.world != lower.world) return {};
      const size_t at = kHeaderWords + i * kRecordWords;
      const float x = std::bit_cast<float>(upper.world[0]);
      const float y = std::bit_cast<float>(upper.world[1]);
      result[at] = kCells[i].column;
      result[at + 1] = kCells[i].row;
      result[at + 2] = std::bit_cast<uint32_t>(std::atan2(y, x));
    }
    return result;
  }

  void Clear() { *this = {}; }

 private:
  struct Sample {
    bool present = false;
    World world{};
  };
  std::array<std::array<Sample, kCellCount>, 2> strips_{};
  bool duplicate_ = false;
};

inline uint32_t Read(const Packet& packet, uint64_t after, void* output, uint32_t capacity) {
  if (after >= packet[1]) return 0;
  const uint32_t bytes = sizeof(Packet);
  if (output && capacity >= bytes) std::memcpy(output, packet.data(), bytes);
  return bytes;
}

}  // namespace mp1_fixed_reflector
}  // namespace

#endif  // HLEIG_MP1_FIXED_REFLECTOR_POSE_H_
