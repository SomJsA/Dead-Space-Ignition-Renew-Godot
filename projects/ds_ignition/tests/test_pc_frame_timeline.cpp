#include "pc_frame_timeline.h"

#include <cmath>
#include <cstdio>

namespace {

bool Near(double a, double b) { return std::abs(a - b) < 1e-9; }

bool TestEmpty() {
  ds_ignition::pc_diag::FrameTimeline timeline(8);
  const auto stats = timeline.Snapshot();
  return stats.sample_count == 0 && Near(stats.min_ms, 0.0) && Near(stats.p95_ms, 0.0);
}

bool TestRollingWindowAndPercentile() {
  ds_ignition::pc_diag::FrameTimeline timeline(5);
  for (double value : {1.0, 2.0, 3.0, 4.0, 5.0, 110.0}) {
    timeline.AddFrameIntervalMs(value);
  }
  const auto stats = timeline.Snapshot();
  return stats.sample_count == 5 && Near(stats.min_ms, 2.0) && Near(stats.avg_ms, 24.8) &&
         Near(stats.p95_ms, 110.0) && Near(stats.max_ms, 110.0);
}

bool TestInvalidSamplesAndReset() {
  ds_ignition::pc_diag::FrameTimeline timeline(4);
  timeline.AddFrameIntervalMs(0.0);
  timeline.AddFrameIntervalMs(-1.0);
  timeline.AddFrameIntervalMs(std::nan(""));
  timeline.AddFrameIntervalMs(16.5);
  if (timeline.size() != 1) {
    return false;
  }
  timeline.Reset();
  return timeline.size() == 0;
}

}  // namespace

int main() {
  if (!TestEmpty() || !TestRollingWindowAndPercentile() || !TestInvalidSamplesAndReset()) {
    std::fputs("pc_frame_timeline tests failed\n", stderr);
    return 1;
  }
  std::puts("pc_frame_timeline tests passed");
  return 0;
}
