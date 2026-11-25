#include "hosted_input.h"

#include <array>
#include <atomic>
#include <memory>

#include <rex/driver_module.h>
#include <rex/hid/input_driver.h>
#include <rex/platform.h>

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
std::atomic<uint16_t> pressed{0};
enum class MovieConfirm { kIdle, kPress, kRelease, kAcknowledged };
std::atomic<MovieConfirm> movie_confirm{MovieConfirm::kIdle};

class HostedPadDriver final : public IInputDriver {
 public:
  std::string_view GetName() const override { return "hleig-hosted"; }
  Result<void> Initialize(IDriverContext&) override { return Ok(); }
  void Shutdown() override {
    pressed.store(0, std::memory_order_relaxed);
    ResetHostedMovieConfirm();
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
    uint16_t buttons = pressed.load(std::memory_order_relaxed);
    if (movie_confirm.load() == MovieConfirm::kPress) buttons |= kPadA;
    if (buttons != last_read_) {
      last_read_ = buttons;
#if REX_PLATFORM_ANDROID
      __android_log_print(ANDROID_LOG_INFO, "HLEIG-HOSTED", "original_pad_read buttons=%04x",
                          static_cast<unsigned int>(buttons));
#else
      std::fprintf(stderr, "HLEIG-HOSTED original_pad_read buttons=%04x\n",
                   static_cast<unsigned int>(buttons));
#endif
    }
    return PadState{.buttons = buttons};
  }

  Result<PadCapabilities> GetDeviceCapabilities(PadDeviceID id) override {
    if (id != kHostedPad) return Err<PadCapabilities>(ErrorCategory::kNotFound, "Unknown hosted pad");
    return PadCapabilities{.supported = {.buttons = kButtons}};
  }

  Result<void> SetDeviceVibration(PadDeviceID id, const PadVibration&) override {
    return id == kHostedPad ? Ok() : Err(ErrorCategory::kNotFound, "Unknown hosted pad");
  }

 private:
  uint16_t last_read_ = 0;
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

rex::IModule& HostedInputModule() {
  static HostedInputProvider provider;
  return provider;
}

void SetHostedPadButtons(uint32_t buttons) {
  pressed.store(static_cast<uint16_t>(buttons) & kButtons, std::memory_order_relaxed);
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
