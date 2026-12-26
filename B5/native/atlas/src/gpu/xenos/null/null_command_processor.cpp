#include "gpu/xenos/null/null_command_processor.h"

#ifndef XXH_INLINE_ALL
#define XXH_INLINE_ALL
#endif
#include <xxhash.h>

#include <rex/hash.h>

#if defined(HLEIG_WINDOWS_CAMPAIGN_OBSERVERS)
#include <cstdio>
#include <bit>
#include <windows.h>
#endif

namespace rex::gpu::null {

#if defined(HLEIG_WINDOWS_CAMPAIGN_OBSERVERS)
namespace {
thread_local bool suspend_story_draw_feed = false;
}
#endif

NullCommandProcessor::NullCommandProcessor(XenosGraphicsDriverBase* graphics_system,
                                           const TitleInfo& info, IPhysicalMemory& memory,
                                           IPhysicalWriteWatch& watch, IGuestInterrupts& interrupts)
    : NullCommandProcessorBase(graphics_system, info, memory, watch, interrupts) {
#if defined(HLEIG_WINDOWS_CAMPAIGN_OBSERVERS)
  observes_campaign_ = GetEnvironmentVariableW(L"HLEIG_WINDOWS_CPU_CAMPAIGN", nullptr, 0) != 0;
  observes_mp1_ = Mp1RoomEnabled();
  audit_frontend_ = GetEnvironmentVariableW(L"HLEIG_CPU_FRONTEND_AUDIT", nullptr, 0) != 0;
#endif
}

NullCommandProcessor::~NullCommandProcessor() = default;

void NullCommandProcessor::IssueSwap(u32, u32, u32) {
#if defined(HLEIG_WINDOWS_CAMPAIGN_OBSERVERS)
  const bool observed_mp1 = observes_mp1_;
  observes_mp1_ = Mp1RoomEnabled();
  if (!observes_campaign_ && (observes_mp1_ || observed_mp1)) {
    ObserveSystemOverrideSwap();
    ObserveHardwareCrackSwap();
  }
  if (observes_campaign_) {
    ++observed_swaps_;
    audit_draws_ = 0;
    suspend_story_draw_feed = GetEnvironmentVariableW(L"HLEIG_STORY_SKIP_DRAW_FEED", nullptr, 0) != 0;
    if (suspend_story_draw_feed) return;
    PublishWindowsFrontendDraws();
    ObserveTraceRouteSwap();
    ObserveSystemOverrideSwap();
    ObserveHardwareCrackSwap();
  }
#endif
}

bool NullCommandProcessor::SetupContext() {
  return true;
}

void NullCommandProcessor::ShutdownContext() {
#if defined(HLEIG_WINDOWS_CAMPAIGN_OBSERVERS)
  if (observes_campaign_) {
    std::fprintf(stderr, "HLEIG_CPU_CAMPAIGN swaps=%llu observed_draws=%llu guest_rendered_frames=0\n",
                 static_cast<unsigned long long>(observed_swaps_),
                 static_cast<unsigned long long>(observed_draws_));
  }
#endif
#if defined(HLEIG_WINDOWS_CAMPAIGN_OBSERVERS)
  ClearMp1Capture();
#endif
  shaders_.clear();
}

Shader* NullCommandProcessor::LoadShader(xenos::ShaderType shader_type, u32,
                                         const u32* host_address, u32 dword_count) {
  const u64 hash = XXH3_64bits(host_address, dword_count * sizeof(u32));
  auto [it, inserted] = shaders_.try_emplace(hash);
  if (inserted) {
    it->second = std::make_unique<Shader>(shader_type, hash, host_address, dword_count);
  }
  return it->second.get();
}

bool NullCommandProcessor::IssueDraw([[maybe_unused]] xenos::PrimitiveType primitive,
                                     [[maybe_unused]] u32 count,
                                     [[maybe_unused]] IndexBuffer* indices, bool) {
#if defined(HLEIG_WINDOWS_CAMPAIGN_OBSERVERS)
  if (!observes_campaign_ && observes_mp1_ &&
      register_file_->Get<xenos::reg::RB_MODECONTROL>().edram_mode != xenos::EDRAMMode::kCopy) {
    ObserveSystemOverrideDraw(primitive, count, indices);
    ObserveHardwareCrackDraw(primitive, count, indices);
  }
  if (observes_campaign_ && !suspend_story_draw_feed &&
      register_file_->Get<xenos::reg::RB_MODECONTROL>().edram_mode != xenos::EDRAMMode::kCopy) {
    ++observed_draws_;
    if (audit_frontend_ && observed_swaps_ % 60 == 0 && audit_draws_ < 54) {
      const auto* vs = GetActiveVertexShader();
      const auto* ps = GetActivePixelShader();
      if (vs && ps && primitive != xenos::PrimitiveType::kPointList) {
        ++audit_draws_;
        const auto& regs = *register_file_;
        using R = xenos::Register;
        const auto raw = [&](R r) { return uint32_t(regs[std::to_underlying(r)]); };
        const auto tex = regs.GetTextureFetch(0);
        const auto buffer = regs.GetVertexFetch(95);
        const auto first = regs.Get<xenos::reg::VGT_INDX_OFFSET>().indx_offset;
        std::array<std::byte, 32> vertex{};
        if (!physical_memory_.CopyFromPhysical(uint32_t(buffer.address) << 2, vertex)) vertex = {};
        std::fprintf(stderr, "HLEIG_FE_DRAW frame=%llu draw=%u vs=%016llx ps=%016llx prim=%u verts=%u indexed=%u "
                             "first=%u vbo=%08x,%u,%u tex=%08x,%08x,%08x,%08x,%08x,%08x "
                             "scissor=%08x,%08x blend=%08x cf=%08x,%08x data=",
                     static_cast<unsigned long long>(observed_swaps_), audit_draws_,
                     static_cast<unsigned long long>(vs->GetUcodeDataHash()),
                     static_cast<unsigned long long>(ps->GetUcodeDataHash()),
                     unsigned(primitive), count, unsigned(indices != nullptr), unsigned(first),
                     uint32_t(buffer.address) << 2, unsigned(buffer.size), unsigned(buffer.endian),
                     tex.dword_0, tex.dword_1, tex.dword_2, tex.dword_3, tex.dword_4, tex.dword_5,
                     raw(R::PA_SC_WINDOW_SCISSOR_TL), raw(R::PA_SC_WINDOW_SCISSOR_BR), raw(R::RB_BLENDCONTROL0),
                     raw(R::SHADER_CONSTANT_000_X), raw(R::SHADER_CONSTANT_003_W));
        for (auto byte : vertex) std::fprintf(stderr, "%02x", std::to_integer<unsigned>(byte));
        std::fputc('\n', stderr);
      }
    }
    ObserveWindowsFrontendDraw(primitive, count, indices);
    ObserveTraceRouteDraw(count, indices);
    ObserveSystemOverrideDraw(primitive, count, indices);
    ObserveHardwareCrackDraw(primitive, count, indices);
  }
#endif
  return true;
}

bool NullCommandProcessor::IssueCopy() {
  return true;
}

}  // namespace rex::gpu::null
