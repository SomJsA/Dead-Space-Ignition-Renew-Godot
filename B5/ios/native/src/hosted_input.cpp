#include "hosted_input.h"

#include <array>
#include <atomic>
#include <bit>
#include <cstdlib>
#include <memory>

#include <rex/driver_module.h>
#include <rex/hid/input_driver.h>
#include <rex/platform.h>
#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

#if REX_PLATFORM_ANDROID
#include <android/log.h>
#else
#include <cstdio>
#endif

namespace ds_ignition {
namespace {

using namespace rex;
using namespace rex::hid;
constexpr PadDeviceID kHostedPad{1};
constexpr uint16_t kButtons = kPadDPadUp | kPadDPadDown | kPadDPadLeft | kPadDPadRight |
    kPadStart | kPadBack | kPadA | kPadB | kPadX | kPadY;
constexpr uint16_t kSystemOverrideButtons = kButtons | kPadLeftShoulder | kPadRightShoulder;
std::atomic<uint64_t> hosted_pad{0};
#if defined(TARGET_OS_IOS) && TARGET_OS_IOS
// One atomic read captures both motors and the request number, even when the
// guest refreshes an unchanged pair. The low 32 bits are the motor speeds.
std::atomic<uint64_t> hosted_vibration{0};
void PublishVibration(uint16_t left, uint16_t right) {
  const uint64_t motors = uint64_t(left) | (uint64_t(right) << 16);
  auto previous = hosted_vibration.load(std::memory_order_relaxed);
  for (;;) {
    const auto sequence = uint32_t((previous >> 32) + 1);
    if (hosted_vibration.compare_exchange_weak(previous, (uint64_t(sequence) << 32) | motors,
                                               std::memory_order_release, std::memory_order_relaxed)) {
      return;
    }
  }
}
#endif
enum class MovieConfirm { kIdle, kPress, kRelease, kAcknowledged };
std::atomic<MovieConfirm> movie_confirm{MovieConfirm::kIdle};

class HostedPadDriver final : public IInputDriver {
 public:
  std::string_view GetName() const override { return "hleig-hosted"; }
  Result<void> Initialize(IDriverContext&) override { return Ok(); }
  void Shutdown() override {
    hosted_pad.store(0, std::memory_order_relaxed);
    ResetHostedMovieConfirm();
#if defined(TARGET_OS_IOS) && TARGET_OS_IOS
    PublishVibration(0, 0);
#endif
  }
  u64 GetDeviceRevision() const override { return 1; }

  void EnumerateDevices(std::vector<PadDevice>& out) override {
    out.clear();
    out.push_back(PadDevice{
        .id = kHostedPad, .name = "HLEIG Godot pad",
        .info = {.type = PadType::kX360}, .identity = {.xinput_slot = 0}});
  }

  Result<PadState> GetDeviceState(PadDeviceID id) override {
    if (id != kHostedPad) return Err<PadState>(ErrorCategory::kNotFound, "Unknown hosted pad");
    const uint64_t raw = hosted_pad.load(std::memory_order_relaxed);
    uint16_t buttons = static_cast<uint16_t>(raw);
    if (movie_confirm.load() == MovieConfirm::kPress) buttons |= kPadA;
    const auto left_trigger = static_cast<uint8_t>(raw >> 56);
    const auto right_trigger = static_cast<uint8_t>(raw >> 48);
    const uint32_t controls = uint32_t(buttons) | (uint32_t(left_trigger) << 16) |
                              (uint32_t(right_trigger) << 24);
    if (controls != last_read_) {
      last_read_ = controls;
#if REX_PLATFORM_ANDROID
      __android_log_print(ANDROID_LOG_INFO, "HLEIG-HOSTED",
                          "original_pad_read buttons=%04x lt=%u rt=%u",
                          static_cast<unsigned int>(buttons), static_cast<unsigned int>(left_trigger),
                          static_cast<unsigned int>(right_trigger));
#else
      std::fprintf(stderr, "HLEIG-HOSTED original_pad_read buttons=%04x\n",
                   static_cast<unsigned int>(buttons));
#endif
    }
    const auto left_x = std::bit_cast<int16_t>(static_cast<uint16_t>(raw >> 16));
    const auto left_y = std::bit_cast<int16_t>(static_cast<uint16_t>(raw >> 32));
#if REX_PLATFORM_WIN32
    if (trace_pad_reads_ && raw != last_pad_) {
      last_pad_ = raw;
      std::fprintf(stderr, "HLEIG_SYSTEM_OVERRIDE_PAD_READ buttons=%04x lx=%d ly=%d rt=%u\n",
                   static_cast<unsigned int>(buttons), left_x, left_y, static_cast<unsigned int>(right_trigger));
    }
#endif
    return PadState{.buttons = buttons, .left_trigger = left_trigger, .right_trigger = right_trigger,
                    .thumb_lx = left_x, .thumb_ly = left_y};
  }

  Result<PadCapabilities> GetDeviceCapabilities(PadDeviceID id) override {
    if (id != kHostedPad) return Err<PadCapabilities>(ErrorCategory::kNotFound, "Unknown hosted pad");
#if defined(_WIN32) || REX_PLATFORM_ANDROID
    return PadCapabilities{.supported = {.buttons = kSystemOverrideButtons, .left_trigger = 255, .right_trigger = 255,
                                         .thumb_lx = 32767, .thumb_ly = 32767}};
#else
    return PadCapabilities{.supported = {.buttons = kButtons}};
#endif
  }

  Result<void> SetDeviceVibration(PadDeviceID id, const PadVibration& vibration) override {
    if (id != kHostedPad) return Err(ErrorCategory::kNotFound, "Unknown hosted pad");
#if defined(TARGET_OS_IOS) && TARGET_OS_IOS
    PublishVibration(vibration.left_motor, vibration.right_motor);
#else
    (void)vibration;
#endif
    return Ok();
  }

 private:
  uint32_t last_read_ = 0;
#if REX_PLATFORM_WIN32
  const bool trace_pad_reads_ = std::getenv("HLEIG_SYSTEM_OVERRIDE_PAD_TRACE") != nullptr;
  uint64_t last_pad_ = 0;
#endif
};

std::unique_ptr<IDriver> CreateHostedPad() { return std::make_unique<HostedPadDriver>(); }

constexpr std::array kDrivers{
    DriverRegistration{DriverType::kInput, "hleig-hosted", GraphicsFamily::kNone, &CreateHostedPad}};

class HostedInputProvider final : public IModule, public IDriverModule {
 public:
  REX_MODULE_SERVES(::rex::IDriverModule)

  std::string_view GetName() const override { return "rexhid-hleig-hosted"; }
  Result<void> Connect(IInterfaceFactory&) override { return Ok(); }
  void Disconnect() override {}
  Result<void> Init() override { return Ok(); }
  void Shutdown() override {}
  IInterface* QueryInterface(std::string_view name, u32 version) override {
    return FindModuleInterface<IDriverModule>(*this, name, version);
  }
  std::span<const DriverRegistration> GetDrivers() const override { return kDrivers; }
};
}  // namespace

#if defined(TARGET_OS_IOS) && TARGET_OS_IOS
extern "C" bool hleig_hosted_pad_vibration_v1(
    uint32_t* seq, uint16_t* left, uint16_t* right) {
  if (!seq || !left || !right) return false;
  const uint64_t snapshot = hosted_vibration.load(std::memory_order_acquire);
  *seq = uint32_t(snapshot >> 32);
  *left = uint16_t(snapshot);
  *right = uint16_t(snapshot >> 16);
  return true;
}
#endif

rex::IModule& HostedInputModule() {
  static HostedInputProvider provider;
  return provider;
}

// Separate button and stick updates share a packed state with the full pad update.
static void UpdateHostedPad(uint64_t mask, uint64_t value) {
  auto previous = hosted_pad.load(std::memory_order_relaxed);
  while (!hosted_pad.compare_exchange_weak(previous, (previous & ~mask) | value,
                                          std::memory_order_relaxed)) {
  }
}

void SetHostedPadButtons(uint32_t buttons) {
  constexpr uint64_t mask = (uint64_t{0xffff} << 48) | 0xffff;
  UpdateHostedPad(mask, static_cast<uint16_t>(buttons) & kButtons);
}

void SetHostedPadState(uint16_t buttons, int16_t left_x, int16_t left_y, uint8_t right_trigger,
                       uint8_t left_trigger) {
  const uint64_t state = uint64_t(buttons & kSystemOverrideButtons) |
                         (uint64_t(static_cast<uint16_t>(left_x)) << 16) |
                         (uint64_t(static_cast<uint16_t>(left_y)) << 32) |
                         (uint64_t(right_trigger) << 48) | (uint64_t(left_trigger) << 56);
  hosted_pad.store(state, std::memory_order_relaxed);
}

void SetHostedPadLeftStick(int16_t x, int16_t y) {
  constexpr uint64_t mask = UINT64_C(0xffffffff) << 16;
  const auto packed = std::bit_cast<uint32_t>(std::array<int16_t, 2>{x, y});
  UpdateHostedPad(mask, uint64_t(packed) << 16);
}

bool AdvanceHostedMovieConfirm() {
  auto idle = MovieConfirm::kIdle;
  movie_confirm.compare_exchange_strong(idle, MovieConfirm::kPress);
  return movie_confirm.load() == MovieConfirm::kAcknowledged;
}

void ObserveHostedMovieButtons(uint16_t buttons) {
  const bool confirm = (buttons & kPadA) != 0;
  auto expected = confirm ? MovieConfirm::kPress : MovieConfirm::kRelease;
  movie_confirm.compare_exchange_strong(
      expected, confirm ? MovieConfirm::kRelease : MovieConfirm::kAcknowledged);
}

void ResetHostedMovieConfirm() {
  movie_confirm.store(MovieConfirm::kIdle);
}
}  // namespace ds_ignition
