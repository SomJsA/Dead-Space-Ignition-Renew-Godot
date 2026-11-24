#pragma once

#include <cstddef>
#include <vector>

namespace ds_ignition::pc_diag {

struct FrameIntervalStats {
  std::size_t sample_count = 0;
  double min_ms = 0.0;
  double avg_ms = 0.0;
  double p95_ms = 0.0;
  double max_ms = 0.0;
};

// Fixed-window frame interval history used by the PC diagnostic overlay.
class FrameTimeline {
 public:
  explicit FrameTimeline(std::size_t capacity = 600);

  void Reset();
  void AddFrameIntervalMs(double interval_ms);

  [[nodiscard]] std::size_t capacity() const { return capacity_; }
  [[nodiscard]] std::size_t size() const { return samples_.size(); }
  [[nodiscard]] FrameIntervalStats Snapshot() const;
  [[nodiscard]] const std::vector<double> &samples() const { return samples_; }

 private:
  std::size_t capacity_ = 0;
  std::size_t next_ = 0;
  std::vector<double> samples_;
};

}  // namespace ds_ignition::pc_diag
