#pragma once

#include <rex/types.h>

namespace hleig::leaderboard_candidate {

void SetRequestedViewId(u32 view_id);

// Replaces a failed stats enumerate only in an explicitly enabled test run.
// Returns false when the response gate is off or the buffer is not eligible.
bool TryWriteTraceRouteResult(u32 buffer_address, u32 buffer_length,
                              u32 items_returned_address, u32& status);

}  // namespace hleig::leaderboard_candidate
