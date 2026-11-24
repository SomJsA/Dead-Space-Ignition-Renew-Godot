#include "pc_frame_timeline.h"

#include <algorithm>
#include <cmath>
#include <numeric>

namespace ds_ignition::pc_diag {

FrameTimeline::FrameTimeline(std::size_t capacity) : capacity_(std::max<std::size_t>(capacity, 2)) {
  samples_.reserve(capacity_);
}

void FrameTimeline::Reset() {
  samples_.clear();
  next_ = 0;
}

void FrameTimeline::AddFrameIntervalMs(double interval_ms) {
  if (!std::isfinite(interval_ms) || interval_ms <= 0.0) {
    return;
  }
  if (samples_.size() < capacity_) {
    samples_.push_back(interval_ms);
    return;
  }
  samples_[next_] = interval_ms;
  next_ = (next_ + 1) % capacity_;
}

FrameIntervalStats FrameTimeline::Snapshot() const {
  FrameIntervalStats stats;
  stats.sample_count = samples_.size();
  if (samples_.empty()) {
    return stats;
  }

  const double total = std::accumulate(samples_.begin(), samples_.end(), 0.0);
  stats.avg_ms = total / static_cast<double>(samples_.size());
  stats.min_ms = *std::min_element(samples_.begin(), samples_.end());
  stats.max_ms = *std::max_element(samples_.begin(), samples_.end());

  std::vector<double> ordered = samples_;
  std::sort(ordered.begin(), ordered.end());
  const std::size_t rank = std::max<std::size_t>(1, (ordered.size() * 95 + 99) / 100);
  stats.p95_ms = ordered[std::min(rank - 1, ordered.size() - 1)];
  return stats;
}

}  // namespace ds_ignition::pc_diag
