#include "gpu/xenos/null/null_command_processor.h"

#include <bit>
#include <cmath>
#include <cstring>
#include <mutex>
#include <shared_mutex>
#include <vector>

#include <rex/xenos/texture.h>
#include <xxhash.h>

#include "hleig_frontend_draws.h"

namespace rex::gpu::null {
namespace {
constexpr uint64_t kQuadVertex = 0x65F1B25C42E5FE1E;
constexpr uint64_t kAtlasPixel = 0x4DD3D4116220DB6A;
constexpr uint64_t kSolidVertex = 0x387C1C4425FF5ECB;
constexpr uint64_t kSolidPixel = 0x2E372EA28CC404B7;
struct FrontendAtlas {
  HleigFrontendAtlasInfo info;
  uint64_t fingerprint;
  std::vector<std::byte> blocks;
};

std::shared_mutex atlas_mutex;
std::vector<FrontendAtlas> atlases;
std::mutex frame_mutex;
std::vector<std::byte> latest_frame;
uint32_t sequence = 0;

template<typename T>
void Append(std::vector<std::byte>& into, const T& value) {
  const auto bytes = std::as_bytes(std::span(&value, 1));
  into.insert(into.end(), bytes.begin(), bytes.end());
}

uint32_t LoadWord(const std::byte* source) {
  uint32_t value;
  std::memcpy(&value, source, sizeof(value));
  return std::byteswap(value);
}

uint32_t ReadAtlas(IPhysicalMemory& memory, const xenos::TextureFetch& fetch) {
  const uint32_t format = uint32_t(fetch.format);
  const uint32_t width = uint32_t(fetch.size_2d.width) + 1;
  const uint32_t height = uint32_t(fetch.size_2d.height) + 1;
  if (!fetch.tiled || !fetch.base_address || fetch.endianness != xenos::Endian::k8in16 ||
      width < 128 || height < 128 || width > 2048 || height > 2048 || width % 128 || height % 128 ||
      uint32_t(fetch.pitch) * 32 != width || (format != 18 && format != 19 && format != 20)) return 0;
  const uint32_t bytes_per_block = format == 18 ? 8 : 16;
  const uint32_t columns = width / 4;
  const uint32_t rows = height / 4;
  const uint32_t size = columns * rows * bytes_per_block;
  const uint32_t address = uint32_t(fetch.base_address) << 12;
  // The guest can replace a small part of an atlas without changing its fetch
  // or the rest of the page. Fingerprint the full compressed payload.
  const auto live = memory.GetReadOnlyPhysicalSpan({address, size});
  if (!live) return 0;
  const auto find_atlas = [&](uint64_t fingerprint) -> uint32_t {
    for (uint32_t i = 0; i < atlases.size(); ++i) {
      const auto& page = atlases[i];
      if (page.info.format == format && page.info.width == width && page.info.height == height &&
          page.fingerprint == fingerprint) return i + 1;
    }
    return 0;
  };
  const uint64_t fingerprint = XXH3_64bits(live->data(), live->size());
  {
    std::shared_lock lock(atlas_mutex);
    if (const uint32_t id = find_atlas(fingerprint)) return id;
    if (atlases.size() >= 96) return 0;
  }
  // Keep the ID tied to the bytes we actually export even if guest memory
  // changes between the first lookup and its copy.
  const std::vector<std::byte> source(live->begin(), live->end());
  const uint64_t copied_fingerprint = XXH3_64bits(source.data(), source.size());
  FrontendAtlas atlas{{format, width, height}, copied_fingerprint, std::vector<std::byte>(size)};
  for (uint32_t y = 0; y < rows; ++y) {
    for (uint32_t x = 0; x < columns; ++x) {
      const auto tiled = size_t(xenos::GetTiledOffset2D(x, y, columns, std::countr_zero(bytes_per_block)));
      if (tiled + bytes_per_block > size) return 0;
      const auto row = (y * columns + x) * bytes_per_block;
      for (uint32_t b = 0; b < bytes_per_block; ++b) atlas.blocks[row + b] = source[tiled + (b ^ 1)];
    }
  }
  std::unique_lock lock(atlas_mutex);
  if (const uint32_t id = find_atlas(copied_fingerprint)) return id;
  if (atlases.size() >= 96) return 0;
  atlases.push_back(std::move(atlas));
  return uint32_t(atlases.size());
}

}  // namespace

void NullCommandProcessor::ObserveWindowsFrontendDraw(xenos::PrimitiveType primitive,
                                                       uint32_t count, const IndexBuffer* indices) {
  if (primitive != xenos::PrimitiveType::kQuadList || indices || !count || count % 4 || count > 4096) return;
  const auto* vs = GetActiveVertexShader();
  const auto* ps = GetActivePixelShader();
  if (!vs || !ps) return;
  const auto vertex_shader = vs->GetUcodeDataHash();
  const auto pixel_shader = ps->GetUcodeDataHash();
  const bool textured = vertex_shader == kQuadVertex && pixel_shader == kAtlasPixel;
  if (!textured && (vertex_shader != kSolidVertex || pixel_shader != kSolidPixel)) return;
  const auto& regs = *register_file_;
  using R = xenos::Register;
  const auto word = [&](R r) { return uint32_t(regs[std::to_underlying(r)]); };
  const uint32_t blend = word(R::RB_BLENDCONTROL0);
  constexpr uint32_t kBandTextBlend = 0x010B0706;
  if (blend != 0x07060706 && blend != 0x01060106 && blend != 0x00010001 && blend != kBandTextBlend) return;
  const uint32_t tl = word(R::PA_SC_WINDOW_SCISSOR_TL);
  const uint32_t br = word(R::PA_SC_WINDOW_SCISSOR_BR);
  const bool text_band = (tl == 0 && br == 0x01700500) ||
                         (tl == 0x01700000 && br == 0x02D00500);
  if (blend == kBandTextBlend && (!textured || !text_band)) return;
  const uint32_t mode = blend == kBandTextBlend ? 3 : blend == 0x01060106 ? 1 : blend == 0x00010001 ? 2 : 0;
  HleigFrontendDraw draw{0, mode, count,
                        int16_t(tl & 0x7FFFu), int16_t(tl >> 16 & 0x7FFFu),
                        int16_t(br & 0x7FFFu), int16_t(br >> 16 & 0x7FFFu)};
  if (draw.left >= draw.right || draw.top >= draw.bottom || draw.right > 1280 || draw.bottom > 720) return;
  constexpr uint32_t stride = 48;
  const auto buffer = regs.GetVertexFetch(95);
  const uint32_t first = regs.Get<xenos::reg::VGT_INDX_OFFSET>().indx_offset;
  if (buffer.endian != xenos::Endian::k8in32 || (uint64_t(first) + count) * stride > uint64_t(buffer.size) * 4) return;
  if (frontend_draws_.size() + sizeof(draw) + count * sizeof(HleigFrontendVertex) > kHleigFrontendDrawMaximum) return;
  if (textured) {
    draw.atlas = ReadAtlas(physical_memory_, regs.GetTextureFetch(0));
    if (!draw.atlas) return;
  }
  std::vector<std::byte> source(count * stride);
  if (!physical_memory_.CopyFromPhysical((uint32_t(buffer.address) << 2) + first * stride, source)) return;
  auto original_size = frontend_draws_.size();
  if (original_size == 0) {
    frontend_draws_.resize(sizeof(HleigFrontendDrawHeader));
    original_size = frontend_draws_.size();
  }
  const auto scalar = [&](R reg) { return std::bit_cast<float>(word(reg)); };
  const float scale_x = scalar(R::PA_CL_VPORT_XSCALE);
  const float scale_y = scalar(R::PA_CL_VPORT_YSCALE);
  const float offset_x = scalar(R::PA_CL_VPORT_XOFFSET);
  const float offset_y = scalar(R::PA_CL_VPORT_YOFFSET);
  const auto vte = regs.Get<xenos::reg::PA_CL_VTE_CNTL>();
  if (mode == 3 && (!(vte.vport_x_scale_ena && vte.vport_y_scale_ena && vte.vport_x_offset_ena &&
                      vte.vport_y_offset_ena) || !std::isfinite(scale_x) || !std::isfinite(scale_y) ||
                    !std::isfinite(offset_x) || !std::isfinite(offset_y))) {
    frontend_draws_.resize(original_size);
    return;
  }
  const auto matrix = std::to_underlying(R::SHADER_CONSTANT_000_X);
  const auto m = [&](uint32_t i) { return std::bit_cast<float>(uint32_t(regs[matrix + i])); };
  Append(frontend_draws_, draw);
  for (uint32_t i = 0; i < count; ++i) {
    const std::byte* p = source.data() + i * stride;
    const auto f = [&](uint32_t offset) { return std::bit_cast<float>(LoadWord(p + offset)); };
    HleigFrontendVertex vertex{f(0), f(4), 0, 0, LoadWord(p + 20), 0, 1, 0, 1};
    if (mode == 3) {
      // The band scissor is in presentation coordinates. The window offset used
      // by the guest to pack the lower render band is discarded at resolve.
      const float x = vertex.x, y = vertex.y, z = f(8);
      const auto clip = [&](uint32_t i) { return x * m(i) + y * m(i + 4) + z * m(i + 8) + m(i + 12); };
      const float w = clip(3);
      vertex.x = offset_x + scale_x * clip(0) / w;
      vertex.y = offset_y + scale_y * clip(1) / w;
    }
    if (textured) {
      vertex.u = f(12);
      vertex.v = f(16);
      vertex.uv_left = f(24);
      vertex.uv_right = f(28);
      vertex.uv_top = f(32);
      vertex.uv_bottom = f(36);
    }
    if (!std::isfinite(vertex.x) || !std::isfinite(vertex.y) ||
        !std::isfinite(vertex.u) || !std::isfinite(vertex.v)) {
      frontend_draws_.resize(original_size);
      return;
    }
    Append(frontend_draws_, vertex);
  }
  ++frontend_draw_count_;
}

void NullCommandProcessor::PublishWindowsFrontendDraws() {
  const std::lock_guard lock(frame_mutex);
  ++sequence;
  if (frontend_draw_count_) {
    const HleigFrontendDrawHeader header{kHleigFrontendDrawMagic, uint32_t(frontend_draws_.size()),
                                        sequence, frontend_draw_count_};
    std::memcpy(frontend_draws_.data(), &header, sizeof(header));
    latest_frame.swap(frontend_draws_);
  } else if (!latest_frame.empty()) {
    latest_frame.clear();
    Append(latest_frame, HleigFrontendDrawHeader{kHleigFrontendDrawMagic,
                                                sizeof(HleigFrontendDrawHeader), sequence, 0});
  }
  frontend_draws_.clear();
  frontend_draw_count_ = 0;
}

extern "C" __declspec(dllexport) uint32_t hleig_null_frontend_draws(
    uint32_t after, void* output, uint32_t capacity) {
  const std::lock_guard lock(frame_mutex);
  if (latest_frame.empty()) return 0;
  HleigFrontendDrawHeader header;
  std::memcpy(&header, latest_frame.data(), sizeof(header));
  if (header.sequence == after) return 0;
  if (output && capacity >= header.bytes) std::memcpy(output, latest_frame.data(), header.bytes);
  return header.bytes;
}

extern "C" __declspec(dllexport) uint32_t hleig_null_frontend_atlas(
    uint32_t id, HleigFrontendAtlasInfo* info, void* output, uint32_t capacity) {
  const std::shared_lock lock(atlas_mutex);
  if (!id || id > atlases.size()) return 0;
  const auto& atlas = atlases[id - 1];
  const uint32_t bytes = uint32_t(atlas.blocks.size());
  if (info) *info = atlas.info;
  if (output && capacity >= bytes) std::memcpy(output, atlas.blocks.data(), bytes);
  return bytes;
}

}  // namespace rex::gpu::null
