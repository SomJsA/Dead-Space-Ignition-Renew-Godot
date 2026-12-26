#include "after/hosted_input.cpp"

#include <cassert>
#include <cstdio>
#include <thread>

int main() {
  using namespace ds_ignition;
  using namespace rex::hid;
  HostedPadDriver driver;
  uint32_t seq;
  uint16_t left, right;
  auto read = [&] { return hleig_hosted_pad_vibration_v1(&seq, &left, &right); };
  assert(!hleig_hosted_pad_vibration_v1(nullptr, &left, &right));
  assert(read() && seq == 0 && left == 0 && right == 0);
  assert(!driver.SetDeviceVibration(PadDeviceID{99}, {1, 2}));
  assert(read() && seq == 0);
  assert(driver.SetDeviceVibration(kHostedPad, {0x1234, 0xaadd}));
  assert(read() && seq == 1 && left == 0x1234 && right == 0xaadd);
  assert(driver.SetDeviceVibration(kHostedPad, {0x1234, 0xaadd}));
  assert(read() && seq == 2 && left == 0x1234 && right == 0xaadd);
  driver.Shutdown();
  assert(read() && seq == 3 && !left && !right);
  SetHostedPadState(kPadLeftShoulder | kPadRightShoulder, -114, 712, 27, 115);
  auto pad = driver.GetDeviceState(kHostedPad);
  assert(pad && pad->buttons == (kPadLeftShoulder | kPadRightShoulder));
  assert(pad->thumb_lx == -114 && pad->thumb_ly == 712 && pad->left_trigger == 115 && pad->right_trigger == 27);
  std::thread writer([&] {
    for (uint32_t i = 0; i < 100000; ++i) {
      const auto speed = uint16_t(i);
      assert(driver.SetDeviceVibration(kHostedPad, {speed, uint16_t(~speed)}));
    }
  });
  do {
    assert(read());
    if (seq > 3) {
      assert(uint16_t(~left) == right);
      assert(uint16_t(seq - 4) == left);
    }
  } while (seq < 100003);
  writer.join();
  driver.Shutdown();
  assert(read() && seq == 100004 && !left && !right);
  std::puts("PASS paired motors, repeated request, shutdown, 100000 atomic snapshots and LT/RT/LB/RB");
}