#pragma once

#include <algorithm>
#include <array>
#include <bit>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <span>
#include <vector>

namespace hleig::particles {

// The native publisher and GDExtension transport this packet in-process.
static_assert(std::endian::native == std::endian::little);
constexpr uint32_t kPacketVersion = 1;
constexpr uint32_t kSourcedPacketVersion = 2;
constexpr uint32_t kCoherentPacketVersion = 3;
constexpr uint32_t kSwapCabinet = 1;
constexpr uint32_t kSwapMirrors = 2;
constexpr uint32_t kSwapFlares = 4;
constexpr size_t kSwapMirrorPhases = 80;
constexpr size_t kSwapFlareFloats = 32;
constexpr size_t kMaxDraws = 64;
constexpr size_t kMaxInstances = 4096;
constexpr size_t kInstanceFloats = 20;

struct PacketHeader {
  uint32_t version;
  uint32_t payload_size;
  uint64_t revision;
};

struct DrawSource {
  uint64_t session;
  uint32_t generation;
  uint32_t update;

  bool operator==(const DrawSource&) const = default;
};

// An auxiliary section refers to the same completed exchange as DrawSource.
struct SwapAuxiliary {
  uint64_t component_revision;
  uint32_t flags;
  uint32_t reserved;
  uint64_t cabinet;
  std::array<uint32_t, kSwapMirrorPhases> mirrors;
  std::array<uint32_t, kSwapFlareFloats> flares;

  bool operator==(const SwapAuxiliary&) const = default;
};

struct BatchHeader {
  uint64_t texture_key;
  uint32_t blend;
  uint32_t count;
  float u_offset;
  float v_offset;
};

static_assert(sizeof(PacketHeader) == 16 && sizeof(DrawSource) == 16 && sizeof(BatchHeader) == 24);
static_assert(sizeof(SwapAuxiliary) == 472 && offsetof(SwapAuxiliary, mirrors) == 24 &&
              offsetof(SwapAuxiliary, flares) == 344);
constexpr size_t kMaxPacketBytes = sizeof(PacketHeader) + sizeof(DrawSource) + 4 + 128 +
    kMaxDraws * sizeof(BatchHeader) + kMaxInstances * (kInstanceFloats * sizeof(float));

constexpr size_t kMaxCoherentPacketBytes = kMaxPacketBytes + sizeof(SwapAuxiliary);

struct Draw {
  uint64_t texture_key;
  uint32_t stride;
  uint32_t blend;
  std::array<uint32_t, 44> registers;
  std::vector<std::byte> vertices;

  bool operator==(const Draw&) const = default;
};

inline uint64_t TextureKey(std::span<const std::byte> data) {
  uint64_t hash = UINT64_C(14695981039346656037);
  for (const auto byte : data) {
    hash = (hash ^ std::to_integer<uint8_t>(byte)) * UINT64_C(1099511628211);
  }
  return hash;
}

inline uint32_t ReadBigEndian(std::span<const std::byte> data) {
  uint32_t bits = 0;
  for (const auto byte : data) bits = (bits << 8) | std::to_integer<uint8_t>(byte);
  return bits;
}

inline float DecodeHalf(uint32_t bits) {
  const uint32_t exponent = (bits >> 10) & 31;
  if (exponent == 31) return std::numeric_limits<float>::quiet_NaN();
  const auto fraction = static_cast<float>((bits & 1023) + (exponent ? 1024 : 0));
  const float value = std::ldexp(fraction, exponent ? static_cast<int>(exponent) - 25 : -24);
  return (bits & 0x8000) ? -value : value;
}

inline bool DecodeInstance(const Draw& draw, std::span<const std::byte> vertex,
                           std::array<float, kInstanceFloats>& output) {
  const auto half = [&vertex](size_t offset) {
    return DecodeHalf(ReadBigEndian(vertex.subspan(offset, 2)));
  };
  const auto value = [&draw](size_t index) {
    return std::bit_cast<float>(draw.registers[index]);
  };
  const float x = half(0);
  const float y = half(2);
  const float z = half(4);
  const bool shared = draw.stride == 12;
  const float width = shared ? value(32) : half(16);
  const float height = shared ? value(33) : half(18);
  float angle = shared ? value(34) : std::bit_cast<float>(ReadBigEndian(vertex.subspan(12, 4)));
  if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z) ||
      !std::isfinite(width) || !std::isfinite(height) || !std::isfinite(angle)) return false;
  constexpr float kPi = 3.14159265358979323846f;
  constexpr float kTau = 6.28318530717958647692f;
  // Keep the intermediate multiplication rounded like the scalar guest shader.
  const float turns = angle * (1.0f / kTau);
  const float phase = turns + 0.5f;
  angle = (phase - std::floor(phase)) * kTau - kPi;
  const auto color = [&vertex](size_t i) {
    return static_cast<float>(std::to_integer<uint8_t>(vertex[i])) / 255.0f;
  };
  output = {1, 0, 0, x, 0, 1, 0, y, 0, 0, 1, z,
            color(9), color(10), color(11), color(8),
            width * 0.5f, height * 0.5f, std::sin(angle), std::cos(angle)};
  return true;
}

inline bool EncodePairedDraws(std::span<const Draw> upper, std::span<const Draw> lower,
                              std::vector<std::byte>& output) {
  output.clear();
  if (upper.empty() || upper.size() > kMaxDraws ||
      !std::ranges::equal(upper, lower)) return false;

  const auto camera = std::span(upper.front().registers).first<32>();
  size_t instances = 0;
  for (const Draw& draw : upper) {
    if ((draw.stride != 12 && draw.stride != 20) || draw.vertices.empty() ||
        draw.vertices.size() % draw.stride || draw.blend > 1 || !draw.texture_key ||
        !std::ranges::equal(camera, std::span(draw.registers).first<32>())) return false;
    instances += draw.vertices.size() / draw.stride;
    if (instances > kMaxInstances) return false;
    for (uint32_t bits : draw.registers) {
      if (!std::isfinite(std::bit_cast<float>(bits))) return false;
    }
  }
  const auto append = [&output](std::span<const std::byte> data) {
    output.insert(output.end(), data.begin(), data.end());
  };
  output.reserve(sizeof(uint32_t) + camera.size_bytes() + upper.size() * sizeof(BatchHeader) +
                 instances * kInstanceFloats * sizeof(float));
  const auto batch_count = static_cast<uint32_t>(upper.size());
  append(std::as_bytes(std::span(&batch_count, 1)));
  append(std::as_bytes(camera));
  for (const Draw& draw : upper) {
    const auto count = static_cast<uint32_t>(draw.vertices.size() / draw.stride);
    const BatchHeader header{draw.texture_key, draw.blend, count,
                             std::bit_cast<float>(draw.registers[40]),
                             std::bit_cast<float>(draw.registers[41])};
    append(std::as_bytes(std::span(&header, 1)));
    for (uint32_t index = 0; index < count; ++index) {
      std::array<float, kInstanceFloats> instance{};
      if (!DecodeInstance(draw, std::span(draw.vertices).subspan(index * draw.stride, draw.stride),
                          instance)) {
        output.clear();
        return false;
      }
      append(std::as_bytes(std::span(instance)));
    }
  }
  return true;
}
}  // namespace hleig::particles
