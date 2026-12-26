#include "gpu/xenos/campaign/draw_observer.h"

#ifndef XXH_INLINE_ALL
#define XXH_INLINE_ALL
#endif
#include <xxhash.h>

#include <rex/hash.h>

#if REX_PLATFORM_WIN32
#include <algorithm>
#include <array>
#include <atomic>
#include <bit>
#include <cmath>
#include <cstring>
#include <limits>
#include <mutex>
#include <optional>
#include <utility>
#include <vector>
#include "gpu/xenos/draw_state.h"
#include "gpu/xenos/physical_memory.h"
#include <windows.h>
#include <string_view>
#include <rex/xenos/register.h>
#include "hleig_board_component_camera.h"
#include "mp1_fixed_reflector_pose.h"
#include "hleig_act13_cover_pose.h"
#include "hleig_act13_intro_draws.h"

namespace {
constexpr uint64_t kEmptyCabinetPhases = UINT64_C(0x7fc000007fc00000);
std::atomic<uint64_t> cabinet_phases{kEmptyCabinetPhases};
constexpr unsigned kMirrorCols = 10;
constexpr unsigned kMirrorRows = 8;
constexpr unsigned kMirrorCount = kMirrorCols * kMirrorRows;
constexpr float kNoMirrorPhase = std::numeric_limits<float>::quiet_NaN();
using MirrorPhases = std::array<float, kMirrorCount>;

MirrorPhases EmptyMirrorPhases() {
  MirrorPhases phases;
  phases.fill(kNoMirrorPhase);
  return phases;
}

thread_local MirrorPhases staged_mirror_phases = EmptyMirrorPhases();
thread_local bool staged_mirrors = false;
std::mutex mirror_phase_mutex;
MirrorPhases published_mirror_phases;
bool published_mirrors = false;

void StageMirrorPhase(float x, float y, float phase) {
  // c7.xy is the center of the original 324-index scan surface, expressed
  // in the same board coordinates as the Act 13 host scene packet.
  const float col = (x - 9.2014f) / 5.545887f + 5.0f;
  const float row = (y + 8.4202f) / -5.545884f + 4.0f;
  if (!std::isfinite(col) || !std::isfinite(row) || !std::isfinite(phase) ||
      col < -0.08f || col > kMirrorCols - 1 + 0.08f ||
      row < -0.08f || row > kMirrorRows - 1 + 0.08f) {
    return;
  }
  const auto ix = static_cast<unsigned>(std::round(col));
  const auto iy = static_cast<unsigned>(std::round(row));
  if (std::abs(col - ix) > 0.08f || std::abs(row - iy) > 0.08f) return;
  staged_mirror_phases[iy * kMirrorCols + ix] = phase;
  staged_mirrors = true;
}


constexpr size_t kFlareMatrixSize = 16;
using FlareMatrix = std::array<float, kFlareMatrixSize>;
struct FlareDraw {
  uint32_t texture_page;
  FlareMatrix world;
};
thread_local std::array<FlareDraw, 2> staged_flares;
thread_local size_t flare_count = 0;
thread_local bool conflicting_flares = false;
std::array<FlareMatrix, 2> published_flares;
bool published_flare_pair = false;

void StageFlare(uint32_t texture_page, const FlareMatrix& world) {
  if (!std::all_of(world.begin(), world.end(), [](float x) { return std::isfinite(x); }) ||
      world[3] != 0 || world[7] != 0 || world[11] != 0 || world[15] != 1) {
    conflicting_flares = true;
    return;
  }
  for (size_t i = 0; i < flare_count; ++i) {
    if (staged_flares[i].texture_page != texture_page) continue;
    if (staged_flares[i].world != world) conflicting_flares = true;
    return;
  }
  if (flare_count == staged_flares.size()) {
    conflicting_flares = true;
    return;
  }
  staged_flares[flare_count++] = {texture_page, world};
}

void PublishFlaresLocked() {
  published_flare_pair = false;
  if (!conflicting_flares && flare_count == 2) {
    const auto* red = &staged_flares[0];
    const auto* green = &staged_flares[1];
    if (red->texture_page > green->texture_page) std::swap(red, green);
    // The captured FORE red and green allocations are 0x20000 bytes apart.
    if (green->texture_page - red->texture_page == 0x20) {
      published_flares = {red->world, green->world};
      published_flare_pair = true;
    }
  }
  flare_count = 0;
  conflicting_flares = false;
}


// These two original strip draws describe one opaque full-surface pass. The
// same component shader and asset input contract can be used by other boards.
constexpr size_t kMaxComponentDraws = 256;
constexpr uint32_t kComponentPacketVersion = 1;
constexpr std::array<uint32_t, 15> kComponentLightRegisters = {
    9, 22, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 205};

using ComponentFetchLayout = std::array<uint32_t, 6>;
struct ComponentDraw {
  int32_t vertex_delta;
  uint32_t vertex_size;
  uint32_t index_count;
  ComponentFetchLayout base_layout;
  ComponentFetchLayout reflection_layout;
  std::array<uint32_t, 28> transforms;
  std::array<uint32_t, 4 * kComponentLightRegisters.size()> lights;

  bool operator==(const ComponentDraw&) const = default;
};
struct ComponentHeader {
  uint32_t version;
  uint32_t count;
  uint64_t revision;
};
static_assert(sizeof(ComponentDraw) == 412);
static_assert(sizeof(ComponentHeader) == 16);

thread_local std::array<std::vector<ComponentDraw>, 2> staged_components;
thread_local bool rejected_components = false;
namespace board_camera = hleig::board_camera;
thread_local board_camera::Witness<4> camera_witness;
thread_local board_camera::Convention camera_convention;
thread_local bool verified_component_strips = false;
thread_local size_t component_draw_count = 0;
std::mutex component_mutex;
std::vector<ComponentDraw> published_components;
uint64_t component_revision = 0;
struct ComponentSnapshot {
  uint64_t revision = 0;
  std::vector<ComponentDraw> draws;
};
std::array<ComponentSnapshot, 8> component_history;

ComponentFetchLayout ComponentLayout(const rex::xenos::TextureFetch& fetch) {
  return {fetch.dword_0, fetch.dword_1 & 4095, fetch.dword_2,
          fetch.dword_3, fetch.dword_4, fetch.dword_5 & 4095};
}

void PublishComponents() {
  const auto& upper = staged_components[0];
  const auto& lower = staged_components[1];
  const bool verified = !rejected_components && !upper.empty() && upper == lower;
  verified_component_strips = verified;
  component_draw_count = upper.size() + lower.size();
  {
    const std::lock_guard lock(component_mutex);
    if (verified ? published_components != upper : !published_components.empty()) {
      auto& previous = component_history[component_revision % component_history.size()];
      previous.revision = component_revision;
      previous.draws.swap(published_components);
      if (verified) {
        published_components = upper;
      } else {
        published_components.clear();
      }
      ++component_revision;
    }
  }
  for (auto& strip : staged_components) strip.clear();
  rejected_components = false;
}

namespace mp1 {
constexpr uint32_t kHmd1 = 0x31444D48u;
constexpr uint32_t kHmd2 = 0x32444D48u;
constexpr size_t kMaxBytes = 256 * 1024;
constexpr size_t kStripDraws = 64;
constexpr size_t kDrawHeaderBytes = 368;
constexpr uint64_t kCoreVertexShader = 0x26eba207114f06bdull;
constexpr uint64_t kCorePixelShader = 0x7ff00074679c47fcull;
constexpr uint32_t kCoreVertexBytes = 256;
constexpr uint32_t kCoreIndexBytes = 96;
constexpr size_t kCoreRecordBytes = kDrawHeaderBytes + kCoreVertexBytes + kCoreIndexBytes;
// A zero-shader record gives readers explicit per-exchange support even without cores.
// The four-byte zero payload satisfies the existing HMD2 reader's vertex size check.
constexpr std::array<uint32_t, kDrawHeaderBytes / 4 + 1> kBeamMarker{
    0x314c424du, 1, 0, 4};  // MBL1, version 1.
constexpr size_t kEnvelopeBytes = 16 + sizeof(hleig::board_camera::Clip);
static_assert(kEnvelopeBytes == 80);

struct OpticalDraw {
  std::array<uint32_t, 8> metadata;
  std::array<uint64_t, 2> shaders;
  std::array<uint32_t, 48> vs;
  std::array<uint32_t, 32> ps;
  std::vector<uint8_t> vertices;
  std::vector<uint8_t> indices;
};

thread_local std::array<std::vector<OpticalDraw>, 2> draws;
thread_local std::array<size_t, 2> bytes{};
thread_local std::vector<OpticalDraw> beam_cores;
thread_local bool beam_rejected = false;
thread_local bool rejected = false;
thread_local uint32_t swap = 0;
thread_local bool room_was_enabled = false;
std::mutex mutex;
std::vector<uint8_t> snapshot;
uint32_t snapshot_swap = 0;

bool EnvEquals(const char* name, std::string_view expected) {
  char value[32];
  const DWORD length = GetEnvironmentVariableA(name, value, sizeof(value));
  return length == expected.size() && std::string_view(value, length) == expected;
}

bool Enabled() {
  return EnvEquals("HLEIG_ROOM_MODE", "hardware-crack") && EnvEquals("HLEIG_ROOM_LEVEL", "1");
}

void Stage(rex::IPhysicalMemory& memory, const rex::xenos::RegisterFile& regs,
           rex::gpu::Shader& vertex_shader, const rex::gpu::Shader& pixel_shader,
           rex::xenos::PrimitiveType primitive, uint32_t count,
           uint32_t index_address, uint32_t index_bytes, uint32_t index_endian) {
  if (rejected || !count) return;
  const auto vs_hash = vertex_shader.GetUcodeDataHash();
  const auto ps_hash = pixel_shader.GetUcodeDataHash();
  const bool primary = vs_hash == 0xB1BC29980107D4D1ull && ps_hash == 0x2337FA269FB1980Bull;
  const bool core = vs_hash == kCoreVertexShader && ps_hash == kCorePixelShader;
  const bool tint = ps_hash == 0xD338CADF65E6AE0Bull;
  if ((!primary && !core && !tint) || !Enabled()) return;
  size_t strip = 0;
  if (core) {
    // The emittance target is half size. Its stock raw window scissor is
    //       (0,0) -> (640,360), independent of screen clipping.
    const auto tl = std::to_underlying(rex::xenos::Register::PA_SC_WINDOW_SCISSOR_TL);
    const auto br = std::to_underlying(rex::xenos::Register::PA_SC_WINDOW_SCISSOR_BR);
    if (regs[tl] != 0 || regs[br] != 0x01680280u || beam_rejected) return;
    if (primitive != rex::xenos::PrimitiveType::kTriangleList || count != 48 ||
        index_bytes != kCoreIndexBytes ||
        index_endian != static_cast<uint32_t>(rex::xenos::Endian::k8in16) ||
        beam_cores.size() >= kStripDraws - 1) {
      beam_rejected = true;
      return;
    }
  } else {
    rex::gpu::draw_state::Scissor scissor{};
    rex::gpu::draw_state::GetScissor(regs, scissor);
    const auto top = scissor.offset[1];
    if (scissor.offset[0] || scissor.extent[0] != 1280 ||
        (top != 0 && top != 16) || top + scissor.extent[1] != 368) return;
    strip = size_t(top != 0);
  }
  if (!vertex_shader.IsUcodeAnalyzed()) {
    rex::string::StringBuffer disassembly;
    vertex_shader.AnalyzeUcode(disassembly, {});
  }
  const auto& bindings = vertex_shader.GetVertexBindings();
  if (bindings.size() != 1) {
    if (core) {
      beam_rejected = true;
    } else {
      rejected = true;
    }
    return;
  }
  const auto vertex = regs.GetVertexFetch(bindings.front().fetch_constant);
  const uint32_t vertex_bytes = uint32_t(vertex.size) << 2;
  if (core && (bindings.front().stride_words != 4 || vertex_bytes != kCoreVertexBytes ||
               vertex.endian != rex::xenos::Endian::k8in32)) {
    beam_rejected = true;
    return;
  }
  if (!core && (!vertex_bytes || vertex_bytes > 128 * 1024 || index_bytes > 32768 ||
                draws[strip].size() >= kStripDraws ||
                bytes[0] + bytes[1] + kDrawHeaderBytes + vertex_bytes + index_bytes > kMaxBytes)) {
    rejected = true;
    return;
  }
  OpticalDraw draw{};
  draw.vertices.resize(vertex_bytes);
  draw.indices.resize(index_bytes);
  constexpr uint32_t kPhysicalAddressMask = 0x1FFFFFFF;
  if (!memory.CopyFromPhysical((uint32_t(vertex.address) << 2) & kPhysicalAddressMask,
                              std::as_writable_bytes(std::span(draw.vertices))) ||
      (index_bytes && !memory.CopyFromPhysical(index_address & kPhysicalAddressMask,
                                               std::as_writable_bytes(std::span(draw.indices))))) {
    if (core) {
      beam_rejected = true;
    } else {
      rejected = true;
    }
    return;
  }
  draw.metadata = {static_cast<uint32_t>(primitive), count, bindings.front().stride_words * 4,
      vertex_bytes, index_bytes, static_cast<uint32_t>(vertex.endian), index_endian,
      regs[std::to_underlying(rex::xenos::Register::VGT_INDX_OFFSET)]};
  draw.shaders = {vs_hash, ps_hash};
  const auto vs = std::to_underlying(rex::xenos::Register::SHADER_CONSTANT_000_X);
  const auto ps = std::to_underlying(rex::xenos::Register::SHADER_CONSTANT_256_X);
  for (size_t i = 0; i < draw.vs.size(); ++i) draw.vs[i] = regs[vs + i];
  if (core) {
    for (size_t i = 0; i < 4; ++i) {
      draw.ps[i] = regs[ps + 4 * 204 + i];
      draw.ps[4 + i] = regs[ps + 4 * 205 + i];
      draw.ps[8 + i] = regs[vs + 4 * 255 + i];
    }
  } else {
    for (size_t i = 0; i < draw.ps.size(); ++i) draw.ps[i] = regs[ps + i];
  }
  if (core) {
    beam_cores.push_back(std::move(draw));
    return;
  }
  bytes[strip] += kDrawHeaderBytes + vertex_bytes + index_bytes;
  draws[strip].push_back(std::move(draw));
}

void ResetFrame() {
  for (auto& strip : draws) strip.clear();
  bytes.fill(0);
  beam_cores.clear();
  beam_rejected = false;
  rejected = false;
}

void Publish() {
  if (!Enabled()) {
    ResetFrame();
    if (room_was_enabled) {
      const std::lock_guard lock(mutex);
      snapshot.clear();
      snapshot_swap = 0;
      room_was_enabled = false;
    }
    return;
  }
  room_was_enabled = true;
  ++swap;
  std::vector<uint8_t> packet;
  hleig::board_camera::Clip camera{};
  if (verified_component_strips && !rejected && camera_witness.Recover(camera)) {
    const std::lock_guard component_lock(component_mutex);
    const uint32_t component_bytes = sizeof(ComponentHeader) + published_components.size() * sizeof(ComponentDraw);
    const size_t base_bytes = kEnvelopeBytes + 20 + component_bytes + bytes[0] + bytes[1];
    if (!published_components.empty() && base_bytes <= kMaxBytes) {
      const size_t beam_count = beam_cores.size() + 1;
      const size_t beam_bytes = beam_cores.size() * kCoreRecordBytes + sizeof(kBeamMarker);
      // An over-budget extension falls back to the complete prior packet.
      const bool include_beam = !beam_rejected && draws[0].size() + beam_count <= kStripDraws &&
                                beam_bytes <= kMaxBytes - base_bytes;
      const auto packet_bytes = static_cast<uint32_t>(base_bytes + (include_beam ? beam_bytes : 0));
      packet.reserve(packet_bytes);
      const auto append = [&packet](const auto& values) {
        if (values.empty()) return;
        const auto* data = reinterpret_cast<const uint8_t*>(values.data());
        packet.insert(packet.end(), data, data + values.size() * sizeof(*values.data()));
      };
      append(std::array<uint32_t, 4>{kHmd2, packet_bytes, uint32_t(kEnvelopeBytes), swap});
      append(camera);
      append(std::array<uint32_t, 5>{kHmd1, swap, component_bytes,
          static_cast<uint32_t>(draws[0].size() + (include_beam ? beam_count : 0)),
          static_cast<uint32_t>(draws[1].size())});
      const ComponentHeader header{kComponentPacketVersion,
          static_cast<uint32_t>(published_components.size()), component_revision};
      append(std::array{header});
      append(published_components);
      const auto append_draw = [&append](const OpticalDraw& draw) {
        append(draw.metadata);
        append(draw.shaders);
        append(draw.vs);
        append(draw.ps);
        append(draw.vertices);
        append(draw.indices);
      };
      for (const auto& draw : draws[0]) append_draw(draw);
      if (include_beam) {
        for (const auto& draw : beam_cores) append_draw(draw);
        append(kBeamMarker);
      }
      for (const auto& draw : draws[1]) append_draw(draw);
    }
  }
  ResetFrame();
  const std::lock_guard lock(mutex);
  snapshot.swap(packet);
  snapshot_swap = swap;
}

void Clear() {
  const std::lock_guard lock(mutex);
  snapshot.clear();
  snapshot_swap = 0;
  ResetFrame();
  room_was_enabled = false;
  swap = 0;
}

}  // namespace mp1

namespace mp1_fixed_reflector {

constexpr uint64_t kVertexShader = 0x9a67c55a42e9936dull;
constexpr uint64_t kPixelShader = 0x43325b4e7adbdf29ull;
constexpr uint32_t kIndices = 240;
constexpr uint32_t kVertexDwords = 400;
constexpr uint32_t kPhysicalAddressMask = 0x1fffffffu;
// Original MP1 paired pivot stand: FORE vertex 0x3b3690 and index 0x3b34b0.
constexpr uint64_t kVertexIdentity = 0x8ef904698e9c6168ull;
constexpr uint64_t kIndexIdentity = 0xc58243c50bda7edbull;
thread_local Frame staged;
std::mutex pose_mutex;
Packet latest{};

void Stage(rex::IPhysicalMemory& memory, const rex::xenos::RegisterFile& regs,
           rex::gpu::Shader& vertex_shader, rex::xenos::PrimitiveType primitive,
           uint32_t index_count, uint32_t index_address, rex::xenos::Endian index_endian) {
  using namespace rex;
  if (index_count != kIndices || primitive != xenos::PrimitiveType::kTriangleList ||
      index_endian != xenos::Endian::k8in16 || !mp1::Enabled()) return;

  gpu::draw_state::Scissor scissor{};
  gpu::draw_state::GetScissor(regs, scissor);
  const auto top = scissor.offset[1];
  if (scissor.offset[0] || scissor.extent[0] != 1280 ||
      (top != 0 && top != 16) || top + scissor.extent[1] != 368) return;

  if (!vertex_shader.IsUcodeAnalyzed()) {
    rex::string::StringBuffer disassembly;
    vertex_shader.AnalyzeUcode(disassembly, {});
  }
  const auto& bindings = vertex_shader.GetVertexBindings();
  if (bindings.size() != 1 || bindings.front().stride_words != 5) return;
  const auto vertex = regs.GetVertexFetch(bindings.front().fetch_constant);
  if (vertex.size != kVertexDwords || (vertex.dword_0 & 3) != 3) return;

  std::array<std::byte, kVertexDwords * sizeof(uint32_t)> vertices{};
  std::array<std::byte, kIndices * sizeof(uint16_t)> indices{};
  const auto vertex_address = (uint32_t(vertex.address) << 2) & kPhysicalAddressMask;
  if (!memory.CopyFromPhysical(vertex_address, vertices) ||
      XXH3_64bits(vertices.data(), vertices.size()) != kVertexIdentity ||
      !memory.CopyFromPhysical(index_address & kPhysicalAddressMask, indices) ||
      XXH3_64bits(indices.data(), indices.size()) != kIndexIdentity) return;

  const auto vs = std::to_underlying(xenos::Register::SHADER_CONSTANT_000_X);
  World world{};
  for (size_t i = 0; i < world.size(); ++i) world[i] = regs[vs + 16 + i];
  staged.Stage(top != 0, world);
}

void Publish(uint32_t swap) {
  const auto packet = staged.Finish(swap);
  staged.Clear();
  const std::lock_guard lock(pose_mutex);
  latest = packet;
}

void Clear() {
  staged.Clear();
  const std::lock_guard lock(pose_mutex);
  latest = {};
}

}  // namespace mp1_fixed_reflector

using namespace hleig::particles;
constexpr size_t kMaxParticleMaterials = 16;

struct ParticleMaterial {
  std::array<uint32_t, 6> descriptor;
  uint64_t key;
};

thread_local std::array<std::vector<Draw>, 2> particle_strips;
thread_local std::vector<ParticleMaterial> particle_materials;
thread_local std::vector<std::byte> next_particles;
thread_local std::array<size_t, 2> staged_instances{};
thread_local bool rejected_particles = false;
using DrawSourceResolver = bool (*)(uint32_t, uint32_t, uint32_t, uint64_t*, uint32_t*, uint32_t*);
std::atomic<DrawSourceResolver> draw_source_resolver{nullptr};
thread_local DrawSource staged_draw_source{};
thread_local size_t sourced_draws = 0;
thread_local bool mixed_sources = false;
std::mutex particle_mutex;
std::vector<std::byte> published_particles;
struct OpaqueEffectSnapshot {
  uint64_t camera_revision = 0;
  std::vector<std::byte> payload;
};
std::array<OpaqueEffectSnapshot, 8> opaque_effect_history;
thread_local std::array<std::vector<Draw>, 2> opaque_effect_strips;
thread_local DrawSource opaque_effect_source{};
thread_local bool rejected_opaque_effect = false;
thread_local std::vector<std::byte> next_opaque_effect;
std::array<OpaqueEffectSnapshot, 8> mixed_effect_history;
thread_local std::array<std::vector<Draw>, 2> mixed_strips;
thread_local std::array<size_t, 2> mixed_instances{};
thread_local DrawSource mixed_source{};
thread_local bool mixed_invalid = false;
thread_local bool mixed_has_opaque = false;
thread_local uint32_t mixed_mode_mask = 0;
thread_local std::vector<std::byte> next_mixed_effect;
DrawSource published_draw_source{};
uint64_t particle_revision = 0;
uint64_t legacy_particle_revision = 0;
std::optional<SwapAuxiliary> published_auxiliary;
std::optional<board_camera::Packet> published_board;
uint64_t published_board_revision = 0;

struct CommandOriginKey {
  uint32_t parent;
  uint32_t root;
  uint32_t words;

  bool operator==(const CommandOriginKey&) const = default;
};

thread_local CommandOriginKey auxiliary_origin{};
thread_local DrawSource auxiliary_origin_source{};
thread_local uint64_t staged_cabinet = kEmptyCabinetPhases;

enum class AuxiliaryChannel : size_t { kComponents, kFlares, kMirrorScan, kCabinet, kCount };

struct AuxiliarySource {
  uint32_t draws = 0;
  uint32_t sourced_draws = 0;
  DrawSource source{};
  bool mixed = false;

  char Compare(const DrawSource& particle_source) const {
    if (!draws) return '-';
    if (mixed || (particle_source.update && sourced_draws && source != particle_source)) return 'M';
    if (sourced_draws != draws || !particle_source.update) return 'U';
    return 'S';
  }
};

constexpr size_t kAuxiliaryChannels = size_t(AuxiliaryChannel::kCount);
thread_local std::array<AuxiliarySource, kAuxiliaryChannels> auxiliary_sources{};

struct ReceiverScan {
  DrawSource source{};
  uint32_t phase = 0;
  uint32_t bands = 0;
  bool mixed = false;
};
thread_local ReceiverScan receiver_scan;

struct ToolIcons {
  DrawSource source{};
  std::array<uint8_t, 2> seen{};
  std::array<uint8_t, 2> enabled{};
  bool mixed = false;
};
thread_local ToolIcons tool_icons;
struct BoardFocus {
  DrawSource source{};
  std::array<uint8_t, 2> mode{};
  std::array<uint8_t, 2> expansion{};
  bool mixed = false;
};
thread_local BoardFocus board_focus;

DrawSource ReadSource(const rex::gpu::CommandProcessor::DrawPacketOrigin& origin) {
  DrawSource result{};
  if (!origin.root_words || origin.parent_packet == UINT32_MAX ||
      origin.buffer_address != origin.root_buffer) return result;
  const auto resolve = draw_source_resolver.load(std::memory_order_acquire);
  if (!resolve || !resolve(origin.parent_packet, origin.root_buffer, origin.root_words,
                           &result.session, &result.generation, &result.update)) return {};
  return result;
}

void RecordAuxiliaryDraw(AuxiliaryChannel channel,
                        const rex::gpu::CommandProcessor::DrawPacketOrigin& origin) {
  auto& state = auxiliary_sources[size_t(channel)];
  ++state.draws;
  if (origin.buffer_address != origin.root_buffer) return;
  const CommandOriginKey key{origin.parent_packet, origin.root_buffer, origin.root_words};
  if (auxiliary_origin != key) {
    auxiliary_origin = key;
    auxiliary_origin_source = ReadSource(origin);
  }
  if (!auxiliary_origin_source.update) return;
  state.mixed |= state.sourced_draws && state.source != auxiliary_origin_source;
  state.source = auxiliary_origin_source;
  ++state.sourced_draws;
}

void ResetAuxiliarySources() {
  auxiliary_sources = {};
  receiver_scan = {};
  tool_icons = {};
  board_focus = {};
  auxiliary_origin = {};
  auxiliary_origin_source = {};
  staged_cabinet = kEmptyCabinetPhases;
}

template <typename Registers>
void StageToolIcon(rex::IPhysicalMemory& memory, const Registers& regs, uint64_t shader,
                   const rex::gpu::CommandProcessor::DrawPacketOrigin& origin) {
  using R = rex::xenos::Register;
  const auto tl = regs[std::to_underlying(R::PA_SC_WINDOW_SCISSOR_TL)];
  const auto br = regs[std::to_underlying(R::PA_SC_WINDOW_SCISSOR_BR)];
  const bool lower = tl == 0x01700000 && br == 0x02d00500;
  if (!lower && (tl != 0 || br != 0x01700500)) return;
  const auto tex = regs.GetTextureFetch(0);
  const auto vertex = regs.GetVertexFetch(95);
  if ((tex.dword_1 & 0xfff) != 0x54 || tex.dword_2 != 0x003fe1ff ||
      uint32_t(vertex.endian) != 2 || vertex.size != 20) return;
  std::array<std::byte, 80> data;
  if (!memory.CopyFromPhysical(uint32_t(vertex.address) << 2, data)) return;
  constexpr std::array<uint64_t, 6> keys{
      0xAFF87EFC3156B72Dull, 0x693AA6EFD182E385ull, 0x66AE9EFD492CD2E1ull,
      0x6EE9E078A5AD0815ull, 0x685E4ECA057D697Dull, 0xFDA4674D65068585ull,
  };
  const auto match = std::ranges::find(keys, TextureKey(data));
  if (match == keys.end()) return;
  const auto variant = match - keys.begin();
  const bool enabled = (variant & 1) == 0;
  if (enabled != (shader == 0xC3585DBFC394B605ull)) return;
  const auto source = ReadSource(origin);
  if (!source.update) return;
  const uint8_t slot = 1u << (variant / 2);
  auto& seen = tool_icons.seen[lower];
  auto& on = tool_icons.enabled[lower];
  tool_icons.mixed |= (tool_icons.source.update && tool_icons.source != source) ||
                      ((seen & slot) && (bool(on & slot) != enabled));
  tool_icons.source = source;
  seen |= slot;
  if (enabled) on |= slot;
}

template <typename Registers>
void StageBoardFocus(rex::IPhysicalMemory& memory, const Registers& regs,
                     const rex::gpu::CommandProcessor::DrawPacketOrigin& origin) {
  using R = rex::xenos::Register;
  const auto tl = regs[std::to_underlying(R::PA_SC_WINDOW_SCISSOR_TL)];
  const auto br = regs[std::to_underlying(R::PA_SC_WINDOW_SCISSOR_BR)];
  const bool lower = tl == 0x01700000 && br == 0x02d00500;
  if (!lower && (tl != 0 || br != 0x01700500)) return;
  const auto tex = regs.GetTextureFetch(0);
  const auto vertex = regs.GetVertexFetch(95);
  if ((tex.dword_1 & 0xfff) != 0x54 || tex.dword_2 != 0x000fe1ff ||
      uint32_t(vertex.endian) != 2 || vertex.size != 20) return;
  std::array<std::byte, 80> data;
  if (!memory.CopyFromPhysical(uint32_t(vertex.address) << 2, data) ||
      TextureKey(data) != 0x108A09BA19CFD615ull) return;
  const auto first = std::to_underlying(R::SHADER_CONSTANT_000_X);
  const float horizontal = std::bit_cast<float>(uint32_t(regs[first + 8 * 4 + 2]));
  const float scale = std::bit_cast<float>(uint32_t(regs[first + 4 * 4]));
  if (!std::isfinite(scale) || scale < 0.999f || scale > 1.51f) return;
  const uint8_t mode = std::abs(horizontal) < 0.0001f ? 1 :
                       (std::abs(horizontal - 0.25f) < 0.0001f ? 2 : 0);
  if (!mode) return;
  const auto source = ReadSource(origin);
  if (!source.update) return;
  const uint8_t expansion = uint8_t(std::clamp(std::lround((scale - 1.0f) * 500.0f), 0l, 255l));
  board_focus.mixed |= (board_focus.source.update && board_focus.source != source) ||
      (board_focus.mode[lower] && (board_focus.mode[lower] != mode || board_focus.expansion[lower] != expansion));
  board_focus.source = source;
  board_focus.mode[lower] = mode;
  board_focus.expansion[lower] = expansion;
}

uint64_t ParticleTextureKey(rex::IPhysicalMemory& memory, const rex::xenos::TextureFetch& texture) {
  const std::array<uint32_t, 6> descriptor{texture.dword_0, texture.dword_1, texture.dword_2,
                                         texture.dword_3, texture.dword_4, texture.dword_5};
  for (const auto& cached : particle_materials) {
    if (cached.descriptor == descriptor) return cached.key;
  }
  const uint32_t width = texture.size_2d.width + 1;
  const uint32_t height = texture.size_2d.height + 1;
  if (particle_materials.size() >= kMaxParticleMaterials ||
      texture.type != rex::xenos::FetchConstantType::kTexture ||
      texture.format != rex::xenos::TextureFormat::k_DXT4_5 || !texture.base_address ||
      !texture.tiled || width != height || (width != 128 && width != 256 && width != 512) ||
      uint32_t(texture.pitch) * 32 != width) return 0;
  std::vector<std::byte> bytes(width * height);
  if (!memory.CopyFromPhysical(uint32_t(texture.base_address) << 12, bytes)) return 0;
  const uint64_t key = TextureKey(bytes);
  particle_materials.push_back({descriptor, key});
  return key;
}

uint64_t OpaqueEffectTextureKey(rex::IPhysicalMemory& memory,
                                const rex::xenos::TextureFetch& fetch) {
  if (fetch.type != rex::xenos::FetchConstantType::kTexture ||
      fetch.format != rex::xenos::TextureFormat::k_DXT2_3 ||
      fetch.endianness != rex::xenos::Endian::k8in16 || !fetch.tiled || !fetch.base_address ||
      fetch.size_2d.width != 31 || fetch.size_2d.height != 31 || fetch.pitch != 4) {
    return 0;
  }
  const std::array<uint32_t, 6> descriptor{fetch.dword_0, fetch.dword_1, fetch.dword_2,
                                         fetch.dword_3, fetch.dword_4, fetch.dword_5};
  // Independent of the normal particle cache, which is cleared during this pass.
  thread_local std::array<uint32_t, 6> known{};
  thread_local uint64_t key = 0;
  if (key && descriptor == known) return key;
  std::array<std::byte, 128 * 128> base_level{};
  if (!memory.CopyFromPhysical(uint32_t(fetch.base_address) << 12, base_level)) return 0;
  known = descriptor;
  key = TextureKey(base_level);
  return key;
}

uint64_t ReadMixedTexture(rex::IPhysicalMemory& memory, const rex::xenos::TextureFetch& fetch,
                          const std::array<uint32_t, 6>& descriptor, const DrawSource& source) {
  struct Material {
    DrawSource source;
    std::array<uint32_t, 6> descriptor;
    uint64_t key;
  };
  static thread_local std::vector<Material> materials;
  if (!materials.empty() && (materials.front().source.session != source.session ||
      materials.front().source.generation != source.generation)) materials.clear();
  for (const auto& material : materials) {
    if (material.source.session == source.session && material.source.generation == source.generation &&
        material.descriptor == descriptor) return material.key;
  }
  const uint32_t width = fetch.size_2d.width + 1;
  const uint32_t height = fetch.size_2d.height + 1;
  const uint32_t pitch = uint32_t(fetch.pitch) * 32;
  if (fetch.type != rex::xenos::FetchConstantType::kTexture || !fetch.tiled || !fetch.base_address ||
      fetch.endianness != rex::xenos::Endian::k8in16 || width != height) return 0;
  size_t bytes = 0;
  if (fetch.format == rex::xenos::TextureFormat::k_DXT2_3 && width == 32 && pitch == 128) {
    bytes = 128 * 128;
  } else if (fetch.format == rex::xenos::TextureFormat::k_DXT4_5 &&
             (width == 128 || width == 256 || width == 512) && pitch == width) {
    bytes = width * height;
  }
  if (!bytes || materials.size() >= 32) return 0;
  std::vector<std::byte> tiled(bytes);
  if (!memory.CopyFromPhysical(uint32_t(fetch.base_address) << 12, tiled)) return 0;
  const auto hash = TextureKey(tiled);
  materials.push_back({source, descriptor, hash});
  return hash;
}

void StageParticles(rex::IPhysicalMemory& memory, const rex::xenos::RegisterFile& regs,
                    uint64_t shader, rex::xenos::PrimitiveType primitive, uint32_t index_count,
                    bool indexed, const rex::gpu::CommandProcessor::DrawPacketOrigin& origin) {
  using Register = rex::xenos::Register;
  const auto reg = [&regs](Register name) { return regs[std::to_underlying(name)]; };
  const uint32_t top = reg(Register::PA_SC_WINDOW_SCISSOR_TL);
  const uint32_t bottom = reg(Register::PA_SC_WINDOW_SCISSOR_BR);
  if (!((top == 0 && bottom == 0x01700500) ||
        (top == 0x01700000 && bottom == 0x02D00500))) return;
  const auto band = static_cast<size_t>(top != 0);
  const uint32_t stride = shader == 0xA689ADD28038533Full ? 12 :
                          shader == 0x248D1887BEC5DC20ull ? 20 : 0;
  const auto vertex = regs.GetVertexFetch(95);
  const uint32_t count = index_count / 4;
  const uint32_t blend = reg(Register::RB_BLENDCONTROL0);
  const auto vs = std::to_underlying(Register::SHADER_CONSTANT_000_X);
  const auto ps = std::to_underlying(Register::SHADER_CONSTANT_256_X);
  const auto viewport = std::to_underlying(Register::PA_CL_VPORT_XSCALE);
  constexpr std::array<float, 6> expected_viewport{640, 640, -360, 360, -1, 1};
  constexpr std::array<float, 12> shared_constants{
      -3.14159265358979323846f, 4, 1, 0, -1, 0, .25f, 6.28318530717958647692f,
      -3, -2, .5f, .15915494309189533577f};
  constexpr std::array<float, 12> instance_constants{
      -3.14159265358979323846f, 1, .15915494309189533577f, 0, -1, 0, .25f,
      6.28318530717958647692f, -3, -2, .5f, 4};
  const auto& expected_shader = stride == 12 ? shared_constants : instance_constants;
  const auto equal_registers = [&](size_t first, std::span<const float> expected) {
    for (size_t i = 0; i < expected.size(); ++i) {
      if (regs[first + i] != std::bit_cast<uint32_t>(expected[i])) return false;
    }
    return true;
  };
  const uint32_t depth = reg(Register::RB_DEPTHCONTROL);
  const bool replaces_rgba = depth == 0x00708767 && blend == 0x00010001;
  const bool transparent = depth == 0x00708763 && (blend == 0x07060706 || blend == 0x01060106);
  mixed_has_opaque |= replaces_rgba;
  if (!mixed_invalid) {
    const auto origin_source = ReadSource(origin);
    if ((!replaces_rgba && !transparent) || !origin_source.update ||
        (mixed_source.update && origin_source != mixed_source) ||
        reg(Register::RB_DEPTH_INFO) != 0x00010300 || reg(Register::RB_COLOR_INFO) != 0 ||
        (reg(Register::RB_MODECONTROL) & 7) != 4 || reg(Register::RB_COLOR_MASK) != 15 ||
        !stride || (replaces_rgba && stride != 20) || primitive != rex::xenos::PrimitiveType::kQuadList ||
        indexed || index_count % 4 || !count || count > kMaxInstances ||
        mixed_strips[band].size() >= kMaxDraws || mixed_instances[band] + count > kMaxInstances ||
        vertex.type != rex::xenos::FetchConstantType::kVertex ||
        vertex.endian != rex::xenos::Endian::k8in32 || count * stride > (uint32_t(vertex.size) << 2) ||
        reg(Register::VGT_INDX_OFFSET) || reg(Register::PA_SC_WINDOW_OFFSET) != (band ? 0x7EA00000 : 0) ||
        !equal_registers(viewport, expected_viewport) || !equal_registers(vs + 253 * 4, expected_shader) ||
        !equal_registers(ps, std::array<float, 4>{1, 1, 1, 1})) {
      mixed_invalid = true;
    } else {
      const auto fetch = regs.GetTextureFetch(0);
      const std::array<uint32_t, 6> descriptor{fetch.dword_0, fetch.dword_1, fetch.dword_2,
                                              fetch.dword_3, fetch.dword_4, fetch.dword_5};
      Draw mixed{};
      mixed.texture_key = ReadMixedTexture(memory, fetch, descriptor, origin_source);
      mixed.stride = stride;
      mixed.blend = replaces_rgba ? 2 : blend == 0x01060106 ? 1 : 0;
      mixed.vertices.resize(count * stride);
      if (!mixed.texture_key ||
          !memory.CopyFromPhysical(uint32_t(vertex.address) << 2, mixed.vertices)) {
        mixed_invalid = true;
      } else {
        for (size_t i = 0; i < mixed.registers.size(); ++i) mixed.registers[i] = regs[vs + 8 * 4 + i];
        mixed_mode_mask |= 1u << mixed.blend;
        mixed_source = origin_source;
        mixed_instances[band] += count;
        mixed_strips[band].push_back(std::move(mixed));
      }
    }
  }
  if (depth == 0x00708767 && blend == 0x00010001) {
    const auto source = ReadSource(origin);
    if (rejected_opaque_effect || stride != 20 || primitive != rex::xenos::PrimitiveType::kQuadList ||
        indexed || index_count % 4 || !count || count > kMaxInstances || !source.update ||
        (opaque_effect_source.update && opaque_effect_source != source) ||
        opaque_effect_strips[band].size() >= kMaxDraws ||
        vertex.type != rex::xenos::FetchConstantType::kVertex ||
        vertex.endian != rex::xenos::Endian::k8in32 || count * stride > (uint32_t(vertex.size) << 2) ||
        reg(Register::VGT_INDX_OFFSET) || reg(Register::RB_COLOR_MASK) != 15 ||
        reg(Register::PA_SC_WINDOW_OFFSET) != (band ? 0x7EA00000 : 0) ||
        !equal_registers(viewport, expected_viewport) ||
        !equal_registers(vs + 253 * 4, expected_shader) ||
        !equal_registers(ps, std::array<float, 4>{1, 1, 1, 1})) {
      rejected_opaque_effect = true;
    } else {
      Draw opaque_draw{};
      opaque_draw.texture_key = OpaqueEffectTextureKey(memory, regs.GetTextureFetch(0));
      opaque_draw.stride = stride;
      opaque_draw.blend = 2;
      opaque_draw.vertices.resize(count * stride);
      if (!opaque_draw.texture_key ||
          !memory.CopyFromPhysical(uint32_t(vertex.address) << 2, opaque_draw.vertices)) {
        rejected_opaque_effect = true;
      } else {
        for (size_t i = 0; i < opaque_draw.registers.size(); ++i) {
          opaque_draw.registers[i] = regs[vs + 8 * 4 + i];
        }
        opaque_effect_source = source;
        opaque_effect_strips[band].push_back(std::move(opaque_draw));
      }
    }
  }
  if (rejected_particles || !stride || primitive != rex::xenos::PrimitiveType::kQuadList ||
      indexed || index_count % 4 || !count || count > kMaxInstances ||
      particle_strips[band].size() >= kMaxDraws || staged_instances[band] + count > kMaxInstances ||
      vertex.type != rex::xenos::FetchConstantType::kVertex ||
      vertex.endian != rex::xenos::Endian::k8in32 || count * stride > (uint32_t(vertex.size) << 2) ||
      reg(Register::VGT_INDX_OFFSET) || reg(Register::RB_DEPTHCONTROL) != 0x708763 ||
      reg(Register::RB_COLOR_MASK) != 15 ||
      reg(Register::PA_SC_WINDOW_OFFSET) != (band ? 0x7EA00000 : 0) ||
      (blend != 0x07060706 && blend != 0x01060106) ||
      !equal_registers(viewport, expected_viewport) || !equal_registers(vs + 253 * 4, expected_shader) ||
      !equal_registers(ps, std::array<float, 4>{1, 1, 1, 1})) {
    rejected_particles = true;
    return;
  }
  Draw draw{};
  draw.texture_key = ParticleTextureKey(memory, regs.GetTextureFetch(0));
  draw.stride = stride;
  draw.blend = blend == 0x01060106 ? 1 : 0;
  draw.vertices.resize(count * stride);
  if (!draw.texture_key || !memory.CopyFromPhysical(uint32_t(vertex.address) << 2, draw.vertices)) {
    rejected_particles = true;
    return;
  }
  for (size_t i = 0; i < draw.registers.size(); ++i) draw.registers[i] = regs[vs + 8 * 4 + i];
  particle_strips[band].push_back(std::move(draw));
  staged_instances[band] += count;
  const auto source = ReadSource(origin);
  if (source.update) {
    mixed_sources |= sourced_draws && staged_draw_source != source;
    staged_draw_source = source;
    ++sourced_draws;
  }
}

std::optional<SwapAuxiliary> SnapshotAuxiliary(const DrawSource& source) {
  if (!source.update) return std::nullopt;
  for (const auto& channel : auxiliary_sources) {
    if (channel.draws && channel.Compare(source) != 'S') return std::nullopt;
  }
  SwapAuxiliary result{};
  if (tool_icons.source == source && !tool_icons.mixed && tool_icons.seen[0] == 7 &&
      tool_icons.seen[1] == 7 && tool_icons.enabled[0] == tool_icons.enabled[1]) {
    result.padding[0] = 0x80 | tool_icons.enabled[0];
  }
  if (board_focus.source == source && !board_focus.mixed && board_focus.mode[0] &&
      board_focus.mode[0] == board_focus.mode[1] && board_focus.expansion[0] == board_focus.expansion[1]) {
    result.padding[1] = board_focus.mode[0];
    result.padding[2] = board_focus.expansion[0];
  }
  if (receiver_scan.bands == 3 && !receiver_scan.mixed && receiver_scan.source == source) {
    // Keep the current packet size, leaving the legacy zero word when no scan was observed.
    result.reserved = receiver_scan.phase | 0x80000000u;
  }
  {
    const std::lock_guard lock(component_mutex);
    if (!published_components.empty()) result.component_revision = component_revision;
  }
  {
    const std::lock_guard lock(mirror_phase_mutex);
    if (published_mirrors) {
      result.flags |= kSwapMirrors;
      result.mirrors = std::bit_cast<decltype(result.mirrors)>(published_mirror_phases);
    }
    if (published_flare_pair) {
      result.flags |= kSwapFlares;
      result.flares = std::bit_cast<decltype(result.flares)>(published_flares);
    }
  }
  if (staged_cabinet != kEmptyCabinetPhases) {
    result.flags |= kSwapCabinet;
    result.cabinet = staged_cabinet;
  }
  return result;
}

std::optional<board_camera::Packet> BoardCameraForSwap(bool have_particles,
                                                       const DrawSource& particle_source,
                                                       const std::optional<SwapAuxiliary>& particle_aux) {
  const auto& components = auxiliary_sources[size_t(AuxiliaryChannel::kComponents)];
  if (!verified_component_strips || !components.draws || components.mixed ||
      components.sourced_draws != components.draws || components.draws != component_draw_count ||
      !components.source.session || !components.source.generation || !components.source.update) {
    return std::nullopt;
  }
  const bool normal = have_particles && particle_source.update && particle_aux.has_value();
  board_camera::Clip camera;
  if (!camera_witness.Recover(camera)) return std::nullopt;
  if (normal) {
    if (particle_source == components.source && !particle_strips[0].empty()) {
      if (board_camera::MatchesParticle(camera, particle_strips[0].front())) {
        camera_convention.Accept(components.source);
      } else if (camera_convention.Matches(components.source)) {
        camera_convention = {};
      }
    }
    return std::nullopt;
  }
  if (!camera_convention.Matches(components.source)) return std::nullopt;
  const auto auxiliary = SnapshotAuxiliary(components.source);
  if (!auxiliary || !auxiliary->component_revision) return std::nullopt;
  uint32_t status = 0;
  if (!have_particles) {
    status |= board_camera::kUnavailablePayload;
    status |= rejected_particles ? board_camera::kRejectedAtStage : board_camera::kRejectedByEncoder;
  }
  if (!particle_source.update) status |= board_camera::kMissingSource;
  if (!particle_aux) status |= board_camera::kMissingAuxiliary;
  return board_camera::Packet{.source = components.source, .particle_status = status,
                              .aux = *auxiliary, .clip = camera};
}

namespace cover_pose = hleig::cover_pose;
thread_local cover_pose::Capture staged_cover;
cover_pose::GraphicsPacket cover_graphics;
std::array<cover_pose::Packet, 8> particle_cover_history{}, board_cover_history{};
std::optional<cover_pose::Pose> published_particle_cover, published_board_cover;

thread_local std::array<cover_pose::BackdropShade, 2> staged_backdrop_shade;
thread_local bool rejected_backdrop_shade = false;

cover_pose::BackdropShade PairedBackdropShade() {
  if (rejected_backdrop_shade || !staged_backdrop_shade[0].present ||
      staged_backdrop_shade[0] != staged_backdrop_shade[1]) return {};
  return staged_backdrop_shade[0];
}

void StageBackdropShade(size_t band, rex::IPhysicalMemory& memory, uint32_t address,
                        uint32_t first, uint32_t word_count) {
  constexpr uint32_t stride = 48;
  constexpr uint32_t vertices = 4;
  if (uint64_t(first) * stride + vertices * stride > uint64_t(word_count) * 4) return;
  std::array<std::byte, stride * vertices> data{};
  if (!memory.CopyFromPhysical(address + first * stride, data)) return;
  const auto word = [&](size_t vertex, size_t field) {
    const auto at = vertex * stride + field * 4;
    uint32_t result = 0;
    for (size_t i = at; i < at + 4; ++i) result = (result << 8) | std::to_integer<uint32_t>(data[i]);
    return result;
  };
  const float left = std::bit_cast<float>(word(0, 0)), top = std::bit_cast<float>(word(0, 1));
  const float right = std::bit_cast<float>(word(2, 0)), bottom = std::bit_cast<float>(word(2, 1));
  if (!(left >= -64.f && left < 0.f && top >= -64.f && top < 0.f &&
        right > 1280.f && right <= 1344.f && bottom > 720.f && bottom <= 784.f) ||
      word(1, 0) != word(2, 0) || word(1, 1) != word(0, 1) ||
      word(3, 0) != word(0, 0) || word(3, 1) != word(2, 1)) return;
  cover_pose::BackdropShade shade{.rectangle = {left, top, right, bottom},
                                 .alpha = {}, .present = 1};
  for (size_t vertex = 0; vertex < vertices; ++vertex) {
    const auto packed = word(vertex, 5);
    if (word(vertex, 2) != 0x3f800000 || (packed & 0x00ffffff)) return;
    shade.alpha[vertex] = uint8_t(packed >> 24);
  }
  auto& current = staged_backdrop_shade[band];
  if (current.present) rejected_backdrop_shade = true;
  current = shade;
}

namespace intro_draws = hleig::intro_draws;
thread_local intro_draws::Capture staged_intro_draws;
std::array<std::vector<std::byte>, 8> intro_draw_history;

void StageIntroDraw(rex::IPhysicalMemory& memory, const rex::xenos::RegisterFile& regs,
                    uint32_t count) {
  using R = rex::xenos::Register;
  const auto read = [&](R reg) { return uint32_t(regs[std::to_underlying(reg)]); };
  const auto top = read(R::PA_SC_WINDOW_SCISSOR_TL);
  const auto bottom = read(R::PA_SC_WINDOW_SCISSOR_BR);
  const bool upper = top == 0 && bottom == 0x01700500;
  const bool lower = top == 0x01700000 && bottom == 0x02d00500;
  const bool overlay = top == 0 && bottom == 0x02d00500;
  if (!(upper || lower || overlay) || read(R::RB_COLOR_INFO) != 0 ||
      read(R::RB_COLOR_MASK) != 15 || read(R::RB_DEPTHCONTROL) != (overlay ? 0x00708760 : 0x00708761) ||
      read(R::RB_COLORCONTROL) != 0x87000006 ||
      read(R::PA_SC_WINDOW_OFFSET) != (lower ? 0x7ea00000 : 0)) return;
  const auto blend = read(R::RB_BLENDCONTROL0);
  if (blend != 0x07060706 && (blend != 0x01060106 || !overlay)) return;
  const auto fetch = regs.GetTextureFetch(0);
  if (fetch.dword_0 != 0x90004802 || fetch.dword_2 != 0x00ffe7ff ||
      fetch.dword_3 != 0x00a80d10 || fetch.dword_4 != 3 || fetch.dword_5 != 0x200) return;
  const auto found = std::find(intro_draws::kAtlasAddress.begin(), intro_draws::kAtlasAddress.end(), fetch.dword_1);
  if (found == intro_draws::kAtlasAddress.end()) {
    if (overlay) staged_intro_draws.Reject();
    return;
  }
  const uint32_t atlas = uint32_t(found - intro_draws::kAtlasAddress.begin()) + 1;
  if (overlay != (atlas > 2) || (!overlay && count != 4)) return;
  constexpr std::array<uint32_t, 16> matrix{
      0x3acccccd, 0, 0, 0, 0, 0xbb360b61, 0, 0, 0, 0, 0x3a833405, 0,
      0xbf800000, 0x3f800000, 0xba833405, 0x3f800000};
  const auto first_reg = std::to_underlying(R::SHADER_CONSTANT_000_X);
  for (size_t i = 0; i < matrix.size(); ++i) {
    if (regs[first_reg + i] != matrix[i]) return;
  }
  const auto vertex = regs.GetVertexFetch(95);
  constexpr size_t stride = intro_draws::kWordsPerVertex * 4;
  const uint64_t first = regs.Get<rex::xenos::reg::VGT_INDX_OFFSET>().indx_offset;
  if (vertex.type != rex::xenos::FetchConstantType::kVertex || vertex.endian != rex::xenos::Endian::k8in32 ||
      count < 4 || count > intro_draws::kMaxVerticesPerDraw || count % 4 ||
      (first + count) * stride > uint64_t(vertex.size) * 4) {
    staged_intro_draws.Reject();
    return;
  }
  std::array<std::byte, intro_draws::kMaxVerticesPerDraw * stride> scratch;
  auto bytes = std::span(scratch).first(count * stride);
  intro_draws::Draw draw{.header = {atlas, uint32_t(blend == 0x01060106), count}, .vertices = {}};
  if (!memory.CopyFromPhysical((uint32_t(vertex.address) << 2) + uint32_t(first * stride), bytes) ||
      !intro_draws::Decode(draw, bytes)) {
    staged_intro_draws.Reject();
    return;
  }
  staged_intro_draws.Stage(overlay ? 2 : size_t(lower), std::move(draw));
}

uint64_t CoverComponentRevision(const cover_pose::Graphics& graphics) {
  if (!verified_component_strips) return 0;
  board_camera::Clip recovered;
  if (!camera_witness.Recover(recovered)) return 0;
  board_camera::Matrix component_camera, cover_camera;
  std::copy(recovered.begin(), recovered.end(), component_camera.begin());
  std::copy(graphics.camera.begin(), graphics.camera.end(), cover_camera.begin());
  if (!board_camera::Close(component_camera, cover_camera)) return 0;
  const std::lock_guard lock(component_mutex);
  return component_revision;
}

void PublishParticles() {
  if (rejected_particles ||
      !EncodePairedDraws(particle_strips[0], particle_strips[1], next_particles)) {
    next_particles.clear();
    particle_materials.clear();
  }
  const auto draw_count = particle_strips[0].size() + particle_strips[1].size();
  const bool have_particles = !next_particles.empty();
  const DrawSource source = have_particles && !mixed_sources && sourced_draws == draw_count
                                 ? staged_draw_source : DrawSource{};
  const auto auxiliary = SnapshotAuxiliary(source);
  auto board = BoardCameraForSwap(have_particles, source, auxiliary);
  const auto graphics = staged_cover.GraphicsOnly();
  const uint64_t cover_components = graphics ? CoverComponentRevision(*graphics) : 0;
  const auto board_pose = board ? staged_cover.Paired(board->source, board->clip) : std::nullopt;
  board_camera::Clip particle_camera;
  const auto particle_pose = auxiliary && source.update && camera_witness.Recover(particle_camera)
                                 ? staged_cover.Paired(source, particle_camera) : std::nullopt;
  next_mixed_effect.clear();
  if (board && mixed_has_opaque && !mixed_invalid && mixed_mode_mask == 7 &&
      mixed_source == board->source) {
    EncodePairedDraws(mixed_strips[0], mixed_strips[1], next_mixed_effect, 2);
  }
  next_opaque_effect.clear();
  if (board && !rejected_opaque_effect && opaque_effect_source == board->source) {
    EncodePairedDraws(opaque_effect_strips[0], opaque_effect_strips[1], next_opaque_effect, 2);
  }
  {
    const std::lock_guard lock(particle_mutex);
    if (graphics && cover_components) {
      cover_graphics = {.revision = cover_graphics.revision + 1, .present = 1,
                        .graphics = *graphics, .component_revision = cover_components,
                        .shade = PairedBackdropShade()};
      staged_intro_draws.Encode(cover_graphics.revision,
                                intro_draw_history[cover_graphics.revision % intro_draw_history.size()]);
    } else if (cover_graphics.present) {
      cover_graphics = {.revision = cover_graphics.revision + 1};
    }
    const bool payload_changed = published_particles != next_particles;
    if (payload_changed) ++legacy_particle_revision;
    if (published_draw_source != source || payload_changed || published_auxiliary != auxiliary ||
        published_particle_cover != particle_pose) {
      published_particles.swap(next_particles);
      published_draw_source = source;
      published_auxiliary = auxiliary;
      ++particle_revision;
      published_particle_cover = particle_pose;
      if (particle_pose) {
        particle_cover_history[particle_revision % particle_cover_history.size()] = {
            .revision = particle_revision, .source = source,
            .component_revision = auxiliary->component_revision, .pose = *particle_pose};
      }
    }
    if (!board) {
      published_board.reset();
      published_board_cover.reset();
    } else {
      if (published_board) board->revision = published_board->revision;
      const auto& previous_effect =
          opaque_effect_history[board->revision % opaque_effect_history.size()];
      const bool effect_changed = previous_effect.camera_revision != board->revision
                                      ? !next_opaque_effect.empty()
                                      : previous_effect.payload != next_opaque_effect;
      const auto& previous_mixed = mixed_effect_history[board->revision % mixed_effect_history.size()];
      const bool mixed_changed = previous_mixed.camera_revision != board->revision
                                     ? !next_mixed_effect.empty()
                                     : previous_mixed.payload != next_mixed_effect;
      if (published_board != board || effect_changed || mixed_changed ||
          published_board_cover != board_pose) {
        board->revision = ++published_board_revision;
        published_board = board;
        published_board_cover = board_pose;
        if (board_pose) {
          board_cover_history[board->revision % board_cover_history.size()] = {
              .revision = board->revision, .source = board->source,
              .component_revision = board->aux.component_revision, .pose = *board_pose};
        }
        auto& current_effect = opaque_effect_history[board->revision % opaque_effect_history.size()];
        current_effect.camera_revision = board->revision;
        current_effect.payload.swap(next_opaque_effect);
        auto& current_mixed = mixed_effect_history[board->revision % mixed_effect_history.size()];
        current_mixed.camera_revision = board->revision;
        current_mixed.payload.swap(next_mixed_effect);
      }
    }
  }
  camera_witness.Reset();
  staged_cover = {};
  staged_intro_draws.Reset();
  staged_backdrop_shade = {};
  rejected_backdrop_shade = false;
  for (auto& strip : mixed_strips) strip.clear();
  mixed_instances.fill(0);
  mixed_source = {};
  mixed_invalid = false;
  mixed_has_opaque = false;
  mixed_mode_mask = 0;
  for (auto& strip : opaque_effect_strips) strip.clear();
  opaque_effect_source = {};
  rejected_opaque_effect = false;
  ResetAuxiliarySources();
  for (auto& strip : particle_strips) strip.clear();
  staged_instances.fill(0);
  rejected_particles = false;
  staged_draw_source = {};
  sourced_draws = 0;
  mixed_sources = false;
}

void PublishMirrorPhases() {
  const std::lock_guard lock(mirror_phase_mutex);
  if (staged_mirrors) {
    published_mirror_phases = staged_mirror_phases;
    staged_mirror_phases.fill(kNoMirrorPhase);
  }
  PublishFlaresLocked();
  published_mirrors = staged_mirrors;
  staged_mirrors = false;
}
}

extern "C" __declspec(dllexport) uint32_t hleig_read_hardware_crack_cover_at(
    uint64_t key, void* output, uint32_t capacity) {
  const std::lock_guard lock(particle_mutex);
  if (key & intro_draws::kReadKey) {
    const uint64_t revision = key & ~intro_draws::kReadKey;
    const auto& packet = intro_draw_history[revision % intro_draw_history.size()];
    if (packet.size() < sizeof(intro_draws::Header)) return 0;
    intro_draws::Header header;
    std::memcpy(&header, packet.data(), sizeof(header));
    if (header.revision != revision) return 0;
    const auto bytes = uint32_t(packet.size());
    if (output && capacity >= bytes) std::memcpy(output, packet.data(), bytes);
    return bytes;
  }
  if (key & cover_pose::kGraphicsKey) {
    if ((key & ~cover_pose::kGraphicsKey) >= cover_graphics.revision) return 0;
    const auto bytes = uint32_t(sizeof(cover_graphics));
    if (output && capacity >= bytes) std::memcpy(output, &cover_graphics, bytes);
    return bytes;
  }
  const uint64_t revision = key & ~cover_pose::kBoardCameraKey;
  const auto& history = (key & cover_pose::kBoardCameraKey) ? board_cover_history : particle_cover_history;
  const auto& packet = history[revision % history.size()];
  if (!revision || packet.revision != revision) return 0;
  const auto bytes = uint32_t(sizeof(packet));
  if (output && capacity >= bytes) std::memcpy(output, &packet, bytes);
  return bytes;
}

extern "C" __declspec(dllexport) uint32_t hleig_read_hardware_crack_opaque_at(
    uint64_t camera_revision, void* output, uint32_t capacity) {
  const std::lock_guard lock(particle_mutex);
  if (!camera_revision) return 0;
  const auto& entry = opaque_effect_history[camera_revision % opaque_effect_history.size()];
  if (entry.camera_revision != camera_revision) return 0;
  const auto size = static_cast<uint32_t>(entry.payload.size());
  if (size && output && capacity >= size) std::memcpy(output, entry.payload.data(), size);
  return size;
}

extern "C" __declspec(dllexport) uint32_t hleig_read_hardware_crack_mixed_at(
    uint64_t camera_revision, void* output, uint32_t capacity) {
  const std::lock_guard lock(particle_mutex);
  if (!camera_revision) return 0;
  const auto& entry = mixed_effect_history[camera_revision % mixed_effect_history.size()];
  if (entry.camera_revision != camera_revision) return 0;
  const auto size = static_cast<uint32_t>(entry.payload.size());
  if (size && output && capacity >= size) std::memcpy(output, entry.payload.data(), size);
  return size;
}

extern "C" __declspec(dllexport) uint64_t hleig_act13_read_cabinet_phases() {
  return cabinet_phases.load(std::memory_order_relaxed);
}

extern "C" __declspec(dllexport) bool hleig_act13_read_mirror_scan_phases(
    float* output, uint32_t count) {
  if (!output || count != kMirrorCount) return false;
  const std::lock_guard lock(mirror_phase_mutex);
  if (!published_mirrors) return false;
  std::copy(published_mirror_phases.begin(), published_mirror_phases.end(), output);
  return true;
}

extern "C" __declspec(dllexport) bool hleig_act13_read_beam_flares(
    float* output, uint32_t count) {
  if (!output || count != 2 * kFlareMatrixSize) return false;
  const std::lock_guard lock(mirror_phase_mutex);
  if (!published_flare_pair) return false;
  for (const auto& matrix : published_flares) {
    output = std::copy(matrix.begin(), matrix.end(), output);
  }
  return true;
}

static uint32_t WriteComponents(const std::vector<ComponentDraw>& draws, uint64_t revision,
                                void* output, uint32_t capacity) {
  const ComponentHeader header{kComponentPacketVersion, static_cast<uint32_t>(draws.size()), revision};
  const auto payload_size = header.count * sizeof(ComponentDraw);
  const auto size = static_cast<uint32_t>(sizeof(header) + payload_size);
  if (output && capacity >= size) {
    auto* bytes = static_cast<uint8_t*>(output);
    std::memcpy(bytes, &header, sizeof(header));
    if (payload_size) std::memcpy(bytes + sizeof(header), draws.data(), payload_size);
  }
  return size;
}

extern "C" __declspec(dllexport) uint32_t hleig_read_hardware_crack_components(
    uint64_t after, void* output, uint32_t capacity) {
  const std::lock_guard lock(component_mutex);
  if (!component_revision || after == component_revision) return 0;
  return WriteComponents(published_components, component_revision, output, capacity);
}

extern "C" __declspec(dllexport) uint32_t hleig_read_hardware_crack_components_at(
    uint64_t revision, void* output, uint32_t capacity) {
  const std::lock_guard lock(component_mutex);
  if (!revision) return 0;
  if (revision == component_revision) {
    return WriteComponents(published_components, revision, output, capacity);
  }
  const auto& snapshot = component_history[revision % component_history.size()];
  if (snapshot.revision != revision) return 0;
  return WriteComponents(snapshot.draws, revision, output, capacity);
}

extern "C" __declspec(dllexport) void hleig_register_hardware_crack_draw_source(
    DrawSourceResolver resolver) {
  draw_source_resolver.store(resolver, std::memory_order_release);
}

static uint32_t ReadParticles(uint64_t after, void* output, uint32_t capacity, bool support_auxiliary) {
  const std::lock_guard lock(particle_mutex);
  const auto revision = support_auxiliary ? particle_revision : legacy_particle_revision;
  if (!revision || after == revision) return 0;
  const bool sourced = support_auxiliary && published_draw_source.update != 0;
  const bool coherent = support_auxiliary && published_auxiliary.has_value();
  const auto meta_size = sourced ? sizeof(DrawSource) : 0;
  const PacketHeader header{coherent ? kCoherentPacketVersion :
                            (sourced ? kSourcedPacketVersion : kPacketVersion),
                            static_cast<uint32_t>(published_particles.size()), revision};
  const auto header_size = sizeof(header) + meta_size + (coherent ? sizeof(SwapAuxiliary) : 0);
  const auto size = static_cast<uint32_t>(header_size + header.payload_size);
  if (output && capacity >= size) {
    auto* bytes = static_cast<std::byte*>(output);
    std::memcpy(bytes, &header, sizeof(header));
    if (sourced) {
      std::memcpy(bytes + sizeof(header), &published_draw_source, sizeof(DrawSource));
    }
    if (coherent) {
      std::memcpy(bytes + sizeof(header) + meta_size, &*published_auxiliary, sizeof(SwapAuxiliary));
    }
    if (!published_particles.empty()) {
      std::memcpy(bytes + header_size, published_particles.data(), header.payload_size);
    }
  }
  return size;
}

extern "C" __declspec(dllexport) uint32_t hleig_read_hardware_crack_board_camera(
    uint64_t after, void* output, uint32_t capacity) {
  const std::lock_guard lock(particle_mutex);
  if (!published_board || after >= published_board->revision) return 0;
  if (output && capacity >= sizeof(*published_board)) {
    std::memcpy(output, &*published_board, sizeof(*published_board));
  }
  return sizeof(*published_board);
}

extern "C" __declspec(dllexport) uint32_t hleig_read_mp1_hmd(
    uint64_t after, void* output, uint32_t capacity) {
  const std::lock_guard lock(mp1::mutex);
  if (after >= mp1::snapshot_swap || mp1::snapshot.empty()) return 0;
  const uint32_t bytes = static_cast<uint32_t>(mp1::snapshot.size());
  if (output && capacity >= bytes) std::memcpy(output, mp1::snapshot.data(), bytes);
  return bytes;
}

extern "C" __declspec(dllexport) uint32_t hleig_read_mp1_fixed_reflector_pose_v1(
    uint64_t after, void* output, uint32_t capacity) {
  using namespace mp1_fixed_reflector;
  const std::lock_guard lock(pose_mutex);
  return Read(latest, after, output, capacity);
}

extern "C" __declspec(dllexport) uint32_t hleig_read_hardware_crack_particles(
    uint64_t after, void* output, uint32_t capacity) {
  return ReadParticles(after, output, capacity, false);
}

extern "C" __declspec(dllexport) uint32_t hleig_read_hardware_crack_particles_v3(
    uint64_t after, void* output, uint32_t capacity) {
  return ReadParticles(after, output, capacity, true);
}
#endif

namespace rex::gpu {

void CampaignDrawObserver::ObserveHardwareCrackSwap() {
#if REX_PLATFORM_WIN32
  PublishMirrorPhases();
  PublishComponents();
  mp1::Publish();
  mp1_fixed_reflector::Publish(mp1::room_was_enabled ? mp1::swap : 0);
  PublishParticles();
#endif
}

bool CampaignDrawObserver::Mp1RoomEnabled() {
#if REX_PLATFORM_WIN32
  return mp1::Enabled();
#else
  return false;
#endif
}

void CampaignDrawObserver::ClearMp1Capture() {
#if REX_PLATFORM_WIN32
  mp1::Clear();
  mp1_fixed_reflector::Clear();
#endif
}

bool CampaignDrawObserver::ObserveHardwareCrackDraw(xenos::PrimitiveType prim_type, u32 index_count, IndexBuffer* index_buffer) {
#if REX_PLATFORM_WIN32
  const auto* vertex_shader = GetActiveVertexShader();
  const auto* pixel_shader = GetActivePixelShader();
  if (index_count && vertex_shader && pixel_shader) {
    const auto vertex_hash = vertex_shader->GetUcodeDataHash();
    const auto pixel_hash = pixel_shader->GetUcodeDataHash();
    if (vertex_hash == 0x381F201BA0D29976ull && index_count == 6 && index_buffer &&
        (pixel_hash == 0xC3585DBFC394B605ull || pixel_hash == 0x8F600025B4827DE9ull)) {
      StageToolIcon(physical_memory_, *register_file_, pixel_hash, GetDrawPacketOrigin());
    }
    if (vertex_hash == 0xE81990C92A4A44ABull && pixel_hash == 0xD0B64BF6E55C9CDEull &&
        index_count == 6 && index_buffer) {
      StageBoardFocus(physical_memory_, *register_file_, GetDrawPacketOrigin());
    }
    if (vertex_hash == 0x65F1B25C42E5FE1Eull && pixel_hash == 0x4DD3D4116220DB6Aull &&
        prim_type == xenos::PrimitiveType::kQuadList && !index_buffer) {
      StageIntroDraw(physical_memory_, *register_file_, index_count);
    }
    if (vertex_hash == 0x387C1C4425FF5ECBull && pixel_hash == 0x2E372EA28CC404B7ull &&
        prim_type == xenos::PrimitiveType::kQuadList && index_count == 4 && !index_buffer) {
      const auto& regs = *register_file_;
      using Reg = xenos::Register;
      const auto read = [&](Reg reg) { return uint32_t(regs[std::to_underlying(reg)]); };
      const auto top = read(Reg::PA_SC_WINDOW_SCISSOR_TL);
      const auto bottom = read(Reg::PA_SC_WINDOW_SCISSOR_BR);
      const bool upper = top == 0 && bottom == 0x01700500;
      const bool lower = top == 0x01700000 && bottom == 0x02d00500;
      constexpr std::array<uint32_t, 16> matrix{
          0x3acccccd, 0, 0, 0, 0, 0xbb360b61, 0, 0, 0, 0, 0x3a833405, 0,
          0xbf800000, 0x3f800000, 0xba833405, 0x3f800000};
      const auto first = std::to_underlying(Reg::SHADER_CONSTANT_000_X);
      std::array<uint32_t, matrix.size()> actual;
      for (size_t word = 0; word < actual.size(); ++word) actual[word] = regs[first + word];
      if ((upper || lower) && read(Reg::RB_COLOR_INFO) == 0 &&
          read(Reg::RB_DEPTHCONTROL) == 0x00708761 && read(Reg::RB_BLENDCONTROL0) == 0x07060706 &&
          read(Reg::RB_COLOR_MASK) == 15 && read(Reg::RB_COLORCONTROL) == 0x87000006 &&
          read(Reg::RB_ALPHA_REF) == 0 &&
          read(Reg::PA_SC_WINDOW_OFFSET) == (lower ? 0x7ea00000 : 0) && actual == matrix) {
        const auto vertex = regs.GetVertexFetch(95);
        if (vertex.type == xenos::FetchConstantType::kVertex && vertex.endian == xenos::Endian::k8in32) {
          StageBackdropShade(lower, physical_memory_, uint32_t(vertex.address) << 2,
                             regs.Get<xenos::reg::VGT_INDX_OFFSET>().indx_offset, vertex.size);
        }
      }
    }
    const bool wide_cover = pixel_hash == 0x42EFC478A61238C1ull;
    if (vertex_hash == 0xA12796ADB963C98Cull &&
        (wide_cover || pixel_hash == 0x9A08CF7361388ACCull)) {
      const auto& regs = *register_file_;
      draw_state::Scissor scissor{};
      draw_state::GetScissor(regs, scissor);
      const auto top = scissor.offset[1];
      if (!scissor.offset[0] && scissor.extent[0] == 1280 && (top == 0 || top == 16) &&
          top + scissor.extent[1] == 368) {
        using Reg = xenos::Register;
        const auto read = [&regs](Reg name) { return regs[std::to_underlying(name)]; };
        const auto base = regs.GetTextureFetch(0).dword_1 & ~4095u;
        const auto specular = regs.GetTextureFetch(1).dword_1 & ~4095u;
        const auto normal = regs.GetTextureFetch(2).dword_1 & ~4095u;
        auto* shader = GetActiveVertexShader();
        if (!shader->IsUcodeAnalyzed()) {
          rex::string::StringBuffer analysis;
          shader->AnalyzeUcode(analysis, {});
        }
        const auto& bindings = shader->GetVertexBindings();
        if (bindings.size() == 1 && bindings.front().stride_words == 6) {
          const auto vertex = regs.GetVertexFetch(bindings.front().fetch_constant);
          if (prim_type == xenos::PrimitiveType::kTriangleList && index_buffer &&
              index_buffer->format == xenos::IndexFormat::kInt16 &&
              index_buffer->endianness == xenos::Endian::k8in16 &&
              index_count == (wide_cover ? 1896 : 3417) && vertex.size == (wide_cover ? 2136 : 3720) &&
              int32_t((uint32_t(vertex.address) << 2) - base) == (wide_cover ? -0x880C00 : -10074784) &&
              int32_t(specular - base) == (wide_cover ? 0x60000 : -1179648) &&
              int32_t(normal - base) == (wide_cover ? 0xC0000 : -786432) &&
              read(Reg::RB_DEPTHCONTROL) == 0x00708763 &&
              read(Reg::RB_BLENDCONTROL0) == 0x07060706 &&
              read(Reg::RB_COLOR_MASK) == 15 && read(Reg::RB_COLORCONTROL) == 0x8700000e) {
            cover_pose::Draw draw{};
            draw.source = ReadSource(GetDrawPacketOrigin());
            const auto first = std::to_underlying(Reg::SHADER_CONSTANT_000_X);
            for (size_t lane = 0; lane < draw.registers.size(); ++lane) draw.registers[lane] = regs[first + lane];
            staged_cover.Stage(top != 0, draw);
          }
        }
      }
    }
    const bool mp1_indexed_u16 = index_buffer && index_buffer->format == xenos::IndexFormat::kInt16;
    const bool mp1_core_shader =
        vertex_hash == mp1::kCoreVertexShader && pixel_hash == mp1::kCorePixelShader;
    if (!index_buffer || mp1_indexed_u16 || mp1_core_shader) {
      mp1::Stage(physical_memory_, *register_file_, *GetActiveVertexShader(),
                 *pixel_shader, prim_type, index_count,
                 index_buffer ? index_buffer->guest_base : 0,
                 mp1_indexed_u16 ? index_count * 2 : 0,
                 index_buffer ? static_cast<uint32_t>(index_buffer->endianness) : 0);
    }
    if (vertex_hash == mp1_fixed_reflector::kVertexShader &&
        pixel_hash == mp1_fixed_reflector::kPixelShader && index_buffer &&
        index_buffer->format == xenos::IndexFormat::kInt16) {
      mp1_fixed_reflector::Stage(physical_memory_, *register_file_, *GetActiveVertexShader(),
          prim_type, index_count, index_buffer->guest_base, index_buffer->endianness);
    }
    if (pixel_hash == 0xE4188C6722825320ull) {
      StageParticles(physical_memory_, *register_file_, vertex_hash, prim_type,
                     index_count, index_buffer != nullptr, GetDrawPacketOrigin());
    }


    if (vertex_hash == 0x0098C512876ECECDull && pixel_hash == 0x9C0E10E9D9B88F8Bull) {
      const auto& regs = *register_file_;
      draw_state::Scissor scissor{};
      draw_state::GetScissor(regs, scissor);
      const auto top = scissor.offset[1];
      if (!scissor.offset[0] && scissor.extent[0] == 1280 &&
          (top == 0 || top == 16) && top + scissor.extent[1] == 368) {
        auto& rows = staged_components[top != 0];
        auto* component_shader = GetActiveVertexShader();
        if (!component_shader->IsUcodeAnalyzed()) {
          rex::string::StringBuffer disassembly;
          component_shader->AnalyzeUcode(disassembly, {});
        }
        const auto& bindings = component_shader->GetVertexBindings();
        if (bindings.size() != 1 || bindings.front().stride_words != 6) {
          rejected_components = true;
          return true;
        }
        const auto vertex = regs.GetVertexFetch(bindings.front().fetch_constant);
        const auto texture = regs.GetTextureFetch(0);
        const auto reflection = regs.GetTextureFetch(15);
        const auto vs = std::to_underlying(xenos::Register::SHADER_CONSTANT_000_X);
        const auto ps = std::to_underlying(xenos::Register::SHADER_CONSTANT_256_X);
        if (rows.size() >= kMaxComponentDraws ||
            prim_type != xenos::PrimitiveType::kTriangleList || !index_buffer ||
            index_buffer->format != xenos::IndexFormat::kInt16 ||
            index_buffer->endianness != xenos::Endian::k8in16 ||
            !vertex.size || (vertex.size % 6) ||
            (vertex.dword_0 & 3) != 3 || (texture.dword_0 & 3) != 2 ||
            (reflection.dword_0 & 3) != 2 || regs[ps + 4 * 4 + 2] ||
            regs[ps + 4 * 4 + 3] || regs[ps + 4 * 204 + 3] != 0x3f800000) {
          rejected_components = true;
        } else {
          ComponentDraw draw{};
          draw.vertex_delta =
              static_cast<int32_t>(uint32_t(vertex.address) << 2) -
              static_cast<int32_t>(texture.dword_1 & ~4095u);
          draw.vertex_size = uint32_t(vertex.size) << 2;
          draw.index_count = index_count;
          draw.base_layout = ComponentLayout(texture);
          draw.reflection_layout = ComponentLayout(reflection);
          for (size_t i = 0; i < draw.transforms.size(); ++i) {
            draw.transforms[i] = regs[vs + 4 * 4 + i];
          }
          for (size_t i = 0; i < draw.lights.size(); ++i) {
            draw.lights[i] = regs[ps + 4 * kComponentLightRegisters[i / 4] + i % 4];
          }
          board_camera::Sample sample;
          std::copy_n(draw.transforms.begin(), 16, sample.world.begin());
          for (size_t i = 0; i < sample.local_clip.size(); ++i) sample.local_clip[i] = regs[vs + i];
          camera_witness.Stage(top != 0, sample);
          rows.push_back(draw);
          RecordAuxiliaryDraw(AuxiliaryChannel::kComponents, GetDrawPacketOrigin());
        }
      }
    }

    if (vertex_hash == 0xB88ED1E660FD32ECull && pixel_hash == 0xB213E64EA6AFCFB7ull &&
        index_count == 18) {
      const auto& regs = *register_file_;
      const auto fetch = regs.GetTextureFetch(0);
      if (fetch.dword_0 == 0x82000002 && (fetch.dword_1 & 0xfff) == 0x54 &&
          fetch.dword_2 == 0x1fe0ff && fetch.dword_3 == 0xa80d10 &&
          fetch.dword_4 == 0x203 && (fetch.dword_5 & 0xfff) == 0xa00) {
        const auto vertex = std::to_underlying(xenos::Register::SHADER_CONSTANT_000_X);
        const auto pixel = std::to_underlying(xenos::Register::SHADER_CONSTANT_256_X);
        if (regs[pixel + 1] == 0x3f800000 && regs[pixel + 4 * 4 + 2] == 0 &&
            regs[pixel + 4 * 4 + 3] == 0) {
          FlareMatrix world;
          for (size_t i = 0; i < world.size(); ++i) {
            world[i] = std::bit_cast<float>(u32(regs[vertex + 4 * 4 + i]));
          }
          StageFlare(fetch.dword_1 >> 12, world);
          RecordAuxiliaryDraw(AuxiliaryChannel::kFlares, GetDrawPacketOrigin());
        }
      }
    }
    if (vertex_hash == 0x643C797969A0918Eull && pixel_hash == 0x00787036EA8BA7A6ull &&
        prim_type == xenos::PrimitiveType::kTriangleList && index_buffer && index_count == 300) {
      const auto& regs = *register_file_;
      using Reg = xenos::Register;
      const auto fetch = regs.GetTextureFetch(0);
      const auto c9 = std::to_underlying(Reg::SHADER_CONSTANT_000_X) + 4 * 9;
      const uint32_t phase_bits = regs[c9 + 2];
      const float phase = std::bit_cast<float>(phase_bits);
      const auto tl = regs[std::to_underlying(Reg::PA_SC_WINDOW_SCISSOR_TL)];
      const auto br = regs[std::to_underlying(Reg::PA_SC_WINDOW_SCISSOR_BR)];
      const uint32_t band = tl == 0 && br == 0x01700500 ? 1 :
                            (tl == 0x01700000 && br == 0x02D00500 ? 2 : 0);
      if (band && phase >= 0.0f && phase <= 1.0f && regs[c9 + 1] == 0x41400000 &&
          fetch.dword_0 == 0x81000002 && (fetch.dword_1 & 0xfff) == 0x52 &&
          fetch.dword_2 == 0x7e03f && fetch.dword_3 == 0xa80d10 && fetch.dword_4 == 0x183 &&
          (fetch.dword_5 & 0xfff) == 0xa00 &&
          (fetch.dword_5 & ~0xfffu) == (fetch.dword_1 & ~0xfffu) + 0x2000 &&
          regs.GetVertexFetch(95).size == 606 &&
          regs[std::to_underlying(Reg::RB_BLENDCONTROL0)] == 0x01060106) {
        const auto source = ReadSource(GetDrawPacketOrigin());
        receiver_scan.mixed |= !source.update ||
            (receiver_scan.bands && (receiver_scan.phase != phase_bits || receiver_scan.source != source));
        receiver_scan.source = source;
        receiver_scan.phase = phase_bits;
        receiver_scan.bands |= band;
      }
    }
    if (vertex_hash == 0x643C797969A0918Eull && pixel_hash == 0x00787036EA8BA7A6ull &&
        index_count == 324) {
      const auto& regs = *register_file_;
      const auto first = std::to_underlying(xenos::Register::SHADER_CONSTANT_000_X);
      const auto scalar = [&](unsigned reg, unsigned channel) {
        return std::bit_cast<float>(u32(regs[first + 4 * reg + channel]));
      };
      if (scalar(9, 1) == 12.0f) {
        StageMirrorPhase(scalar(7, 0), scalar(7, 1), scalar(9, 2));
        RecordAuxiliaryDraw(AuxiliaryChannel::kMirrorScan, GetDrawPacketOrigin());
      }
    }
    if (vertex_hash == 0x6445E968E1716F8Cull && pixel_hash == 0xCDE8CAF5A0104336ull &&
        index_count == 72) {
      const auto& regs = *register_file_;
      const auto first = std::to_underlying(xenos::Register::SHADER_CONSTANT_000_X);
      const auto mask_x = u32(regs[first + 4 * 8 + 2]);
      const auto stripes_y = u32(regs[first + 4 * 11 + 2]);
      staged_cabinet = uint64_t(mask_x) | (uint64_t(stripes_y) << 32);
      cabinet_phases.store(staged_cabinet, std::memory_order_relaxed);
      RecordAuxiliaryDraw(AuxiliaryChannel::kCabinet, GetDrawPacketOrigin());
    }
  }
#endif
  return true;
}

} // namespace rex::gpu
