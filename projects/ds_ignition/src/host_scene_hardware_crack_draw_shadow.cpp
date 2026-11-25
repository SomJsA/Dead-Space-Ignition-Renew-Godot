#include "host_scene_hardware_crack_draw_shadow.h"

#include <algorithm>
#include <atomic>
#include <mutex>
#include <unordered_map>

#include <android/log.h>
#include <dlfcn.h>
#include <rex/gpu/xenos_guest_draw_lease.h>

#include "host_scene_hardware_crack.h"

namespace {

using rex::gpu::XenosGuestDrawShadowSample;

struct DrawFamily {
  uint64_t vertex;
  uint64_t pixel;
  uint32_t primitive;
  uint32_t color_mask;
  uint32_t depth_control;
  bool operator==(const DrawFamily&) const = default;
};

// Captured from complete Act 13 frames in runs 26, 27 and 31.
// The index count varies with the contents of the guest batch.
constexpr DrawFamily kAct13DrawFamilies[] = {
    {0x0098C512876ECECDull, 0x0FF4E3B3796BC143ull, 4, 0xF, 0x00708767},
    {0x0098C512876ECECDull, 0x9C0E10E9D9B88F8Bull, 4, 0xF, 0x00708767},
    {0x0098C512876ECECDull, 0xD72A66C5311E9A36ull, 4, 0xF, 0x00708767},
    {0x090437658DDE7F91ull, 0x485F10AE3F050514ull, 4, 0xF, 0x00708763},
    {0x090437658DDE7F91ull, 0xD0B64BF6E55C9CDEull, 4, 0xF, 0x00708763},
    {0x090437658DDE7F91ull, 0xDA0D1321EB8A6776ull, 4, 0xF, 0x00708763},
    {0x11A0185FF74C1180ull, 0xAA65074C06A256E8ull, 4, 0xF, 0x00708767},
    {0x248D1887BEC5DC20ull, 0xE4188C6722825320ull, 13, 0xF, 0x00708763},
    {0x381F201BA0D29976ull, 0x39267421582AE522ull, 4, 0xF, 0x00708767},
    {0x381F201BA0D29976ull, 0x5BEE918AB66777E5ull, 4, 0xF, 0x00708763},
    {0x381F201BA0D29976ull, 0x8F600025B4827DE9ull, 4, 0xF, 0x00708763},
    {0x387C1C4425FF5ECBull, 0x2E372EA28CC404B7ull, 13, 0xF, 0x00708761},
    {0x3C9F894587FBE5EBull, 0x46B922571E844FCEull, 4, 0xF, 0x00708767},
    {0x41C29B728951ADF8ull, 0xD338CADF65E6AE0Bull, 4, 0xF, 0x00708761},
    {0x4F3AC7531E789B0Aull, 0xA9BB3DB09BE39D5Bull, 4, 0xF, 0x00708767},
    {0x5A0221CF9CEC23AFull, 0x4B4FB2519FB3D058ull, 4, 0xF, 0x00708767},
    {0x5A0221CF9CEC23AFull, 0x7A2260DD3B876C94ull, 4, 0xF, 0x00708767},
    {0x643C797969A0918Eull, 0x00787036EA8BA7A6ull, 4, 0xF, 0x00708763},
    {0x643C797969A0918Eull, 0xFE1E14FF2D84C42Bull, 4, 0xF, 0x00708767},
    {0x6445E968E1716F8Cull, 0xCDE8CAF5A0104336ull, 4, 0xF, 0x00708763},
    {0x65F1B25C42E5FE1Eull, 0x4DD3D4116220DB6Aull, 13, 0xF, 0x00708761},
    {0x8C330D0E5A1A4E7Dull, 0x628CC7D68EA85F51ull, 4, 0xF, 0x00708767},
    {0x9A67C55A42E9936Dull, 0x0F3FED08CBF5273Eull, 4, 0xF, 0x00708763},
    {0x9A67C55A42E9936Dull, 0x0F3FED08CBF5273Eull, 4, 0xF, 0x00708767},
    {0x9A67C55A42E9936Dull, 0x9ED398F937FEFEC8ull, 4, 0xF, 0x00708763},
    {0x9A67C55A42E9936Dull, 0x9ED398F937FEFEC8ull, 4, 0xF, 0x00708767},
    {0xA12796ADB963C98Cull, 0x1AE9F37F50FD9333ull, 4, 0xF, 0x00708763},
    {0xA12796ADB963C98Cull, 0x2AE7B305F01C645Full, 4, 0xF, 0x00708767},
    {0xA12796ADB963C98Cull, 0x9A08CF7361388ACCull, 4, 0xF, 0x00708763},
    {0xA689ADD28038533Full, 0xE4188C6722825320ull, 13, 0xF, 0x00708763},
    {0xB1BC29980107D4D1ull, 0x2337FA269FB1980Bull, 4, 0xF, 0x00708767},
    {0xB4ED697CB92C1759ull, 0x91DC8C768B3C03A0ull, 8, 0x7, 0x00708761},
    {0xB4ED697CB92C1759ull, 0x91DC8C768B3C03A0ull, 8, 0xF, 0x00708761},
    {0xB88ED1E660FD32ECull, 0xB213E64EA6AFCFB7ull, 4, 0xF, 0x00708763},
    {0xDCCEB8B01F337CF1ull, 0x2A1D9233CFC38F32ull, 4, 0xF, 0x00708767},
    {0xE81990C92A4A44ABull, 0xD0B64BF6E55C9CDEull, 4, 0xF, 0x00708761},
    {0xE81990C92A4A44ABull, 0xD0B64BF6E55C9CDEull, 4, 0xF, 0x00708763},
};

bool IsAct13BoardColorDraw(const XenosGuestDrawShadowSample& draw) {
  const auto& key = draw.key;
  if (!key.index_count || key.render_pass_key != 0x8D ||
      key.render_target_keys[0] != 0x00688300 || key.render_target_keys[1] != 0x00088000 ||
      key.render_target_keys[2] || key.render_target_keys[3] || key.render_target_keys[4] ||
      !draw.host_render_targets || draw.pitch_pixels != 1280 || draw.pitch_tiles != 16 ||
      draw.screen_tl != 0 || draw.screen_br != 0x20002000 ||
      draw.stencil_front != 0x00FFFF00 || draw.stencil_back != 0x00FFFF00) {
    return false;
  }
  const bool upper = draw.window_tl == 0 && draw.window_br == 0x01700500;
  const bool lower = draw.window_tl == 0x01700000 && draw.window_br == 0x02D00500;
  if (!upper && !lower) {
    return false;
  }
  const DrawFamily family{key.vertex_shader_hash, key.pixel_shader_hash,
                          key.primitive_type, key.color_mask, key.depth_control};
  return std::ranges::find(kAct13DrawFamilies, family) != std::end(kAct13DrawFamilies);
}

struct Descriptor {
  uint32_t target;
  uint32_t words;
  uint32_t generation;
  uint32_t owner;
  uint32_t scene_epoch;
  uint32_t completion_epoch;
  uint64_t recorded_ticket_instance;
  uint64_t write_sequence;
  uint64_t session;
  uint32_t update;
};

constexpr size_t kDescriptorCapacity = 4096;
std::mutex g_mutex;
std::unordered_map<uint32_t, Descriptor> g_recorded;
std::unordered_map<uint32_t, Descriptor> g_submitted;
std::unordered_map<uint32_t, Descriptor> g_published;
uint64_t g_write_sequence = 0;
const HostHardwareCrackTicketPublisher* g_publisher = nullptr;
std::atomic<bool> g_registered{false};

void StoreDescriptor(std::unordered_map<uint32_t, Descriptor>& table,
                     uint32_t key, Descriptor descriptor) {
  if (table.size() == kDescriptorCapacity) {
    table.clear();
  }
  table.insert_or_assign(key, descriptor);
}

bool IsAct13ShadowTicket(const HostHardwareCrackFrameTicket& ticket) {
  static const uint64_t path_hash = HardwareCrackPathHash("HardwareCrack\\Hack_1_3.crack");
  return ticket.phase == HostHardwareCrackPhase::kShadow && ticket.path_hash == path_hash &&
         ticket.width == 10 && ticket.height == 8;
}

void PublishBuffer(uint32_t parent, uint32_t target, uint32_t words) {
  std::lock_guard lock(g_mutex);
  g_published.erase(parent);
  const auto submit = g_submitted.extract(target);
  if (!submit.empty() && submit.mapped().words == words) {
    StoreDescriptor(g_published, parent, submit.mapped());
  }
}

bool ReadCurrentBoardBuffer(uint32_t parent, uint32_t root, uint32_t words,
                            Descriptor& descriptor) {
  if (!words || !root) {
    return false;
  }
  {
    std::lock_guard lock(g_mutex);
    const auto publication = g_published.find(parent);
    if (publication == g_published.end() ||
        publication->second.target != root ||
        publication->second.words != words) {
      return false;
    }
    descriptor = publication->second;
    const auto record = g_recorded.find(root);
    if (record == g_recorded.end() || record->second.write_sequence != descriptor.write_sequence) {
      return false;
    }
  }
  HostHardwareCrackFrameTicket ticket;
  // The guest producer can renew the ticket while earlier work waits for the
  // GPU. A newer live receipt for the same scene and completion epoch suffices.
  return g_publisher->TryRead(ticket) && IsAct13ShadowTicket(ticket) &&
         ticket.lease_generation == descriptor.generation && ticket.owner == descriptor.owner &&
         ticket.scene_epoch == descriptor.scene_epoch &&
         ticket.completion_epoch == descriptor.completion_epoch &&
         ticket.lease_instance >= descriptor.recorded_ticket_instance;
}

uint32_t ObserveDraw(const XenosGuestDrawShadowSample* draw) {
  Descriptor descriptor;
  if (draw->buffer != draw->root ||
      !ReadCurrentBoardBuffer(draw->parent_packet, draw->root, draw->root_words, descriptor)) {
    return 0;
  }
  uint32_t result = rex::gpu::kXenosGuestDrawShadowAttributed;
  if (IsAct13BoardColorDraw(*draw)) {
    result |= rex::gpu::kXenosGuestDrawShadowCandidate;
  }
  return result;
}

bool ReadDrawSource(uint32_t parent, uint32_t root, uint32_t words,
                    uint64_t* session, uint32_t* generation, uint32_t* update) {
  Descriptor descriptor;
  if (!ReadCurrentBoardBuffer(parent, root, words, descriptor) ||
      !descriptor.session || !descriptor.update) {
    return false;
  }
  *session = descriptor.session;
  *generation = descriptor.generation;
  *update = descriptor.update;
  return true;
}

}  // namespace

void StartHardwareCrackDrawShadow(const HostHardwareCrackTicketPublisher& publisher, bool hosted) {
  // Called from the first anchored board recording scope, after renderer load.
  static const bool initialized = [&] {
    g_publisher = &publisher;
    const char* module = hosted ? "librexgpu-xenos-null.so" : "librexgpu-xenos-vulkan.so";
    void* runtime = dlopen(module, RTLD_NOW | RTLD_NOLOAD);
    if (!runtime) {
      __android_log_print(ANDROID_LOG_WARN, "HLEIG-HWC-DRAW", "Observer runtime unavailable: %s", module);
      return false;
    }
    auto register_observer = reinterpret_cast<decltype(&rexgpu_guest_draw_shadow_register)>(
        dlsym(runtime, "rexgpu_guest_draw_shadow_register"));
    static constexpr rex::gpu::XenosGuestDrawShadowObserver observer{PublishBuffer, ObserveDraw};
    using RegisterSource = void (*)(decltype(&ReadDrawSource));
    auto register_source = hosted ? reinterpret_cast<RegisterSource>(
        dlsym(runtime, "hleig_register_hardware_crack_draw_source")) : nullptr;
    if (hosted && !register_source) {
      dlclose(runtime);
      return false;
    }
    if (!register_observer || !register_observer(
            &observer, rex::gpu::kXenosGuestDrawShadowAbiVersion, sizeof(observer))) {
      dlclose(runtime);
      __android_log_print(ANDROID_LOG_WARN, "HLEIG-HWC-DRAW", "Vulkan observer ABI unavailable");
      return false;
    }
    if (register_source) {
      register_source(ReadDrawSource);
    }
    __android_log_print(ANDROID_LOG_INFO, "HLEIG-HWC-DRAW", "Shadow observer registered: %s", module);
    g_registered.store(true, std::memory_order_release);
    return true;
  }();
  (void)initialized;
}

void RecordHardwareCrackDrawShadowBuffer(
    uint32_t target, uint32_t words, const HostHardwareCrackFrameTicket* ticket,
    uint64_t session, uint32_t update) {
  if (!g_registered.load(std::memory_order_acquire)) {
    return;
  }
  std::lock_guard lock(g_mutex);
  g_submitted.erase(target);
  if (!ticket || !IsAct13ShadowTicket(*ticket)) {
    g_recorded.erase(target);
    return;
  }
  StoreDescriptor(g_recorded, target,
                  {target, words, ticket->lease_generation, ticket->owner, ticket->scene_epoch,
                   ticket->completion_epoch, ticket->lease_instance, ++g_write_sequence,
                   session, update});
}

void ResetHardwareCrackDrawShadow() {
  if (!g_registered.load(std::memory_order_acquire)) {
    return;
  }
  std::lock_guard lock(g_mutex);
  g_recorded.clear();
  g_submitted.clear();
  g_published.clear();
}

void SubmitHardwareCrackDrawShadowBuffer(
    uint32_t source, uint32_t source_words, uint32_t target, uint32_t words) {
  if (!g_registered.load(std::memory_order_acquire)) {
    return;
  }
  std::lock_guard lock(g_mutex);
  g_submitted.erase(target);
  const auto record = g_recorded.find(target);
  if (source == target && source_words == words &&
      record != g_recorded.end() && record->second.words == words) {
    StoreDescriptor(g_submitted, target, record->second);
  }
}
