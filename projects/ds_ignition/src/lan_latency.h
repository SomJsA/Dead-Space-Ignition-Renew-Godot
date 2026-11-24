#pragma once

#include <chrono>
#include <cstdint>
#include <memory>
#include <string>

namespace ds_ignition::lan {

enum class LinkState { kConnecting, kConnected, kTimedOut, kUnavailable, kFinished, kMeasuring };

struct LatencySample {
  LinkState state = LinkState::kConnecting;
  std::chrono::microseconds rtt{};
};

// Diagnostic round-trip time for a directly configured peer. The socket never
// blocks the game or renderer. A reply from a previous session cannot set RTT.
class LatencyProbe {
 public:
  LatencyProbe(std::string listen, uint16_t local_port, std::string peer, uint16_t peer_port);
  ~LatencyProbe();

  LatencyProbe(const LatencyProbe&) = delete;
  LatencyProbe& operator=(const LatencyProbe&) = delete;

  LatencySample Read() const;

 private:
  struct State;
  std::unique_ptr<State> state_;
};

}  // namespace ds_ignition::lan
