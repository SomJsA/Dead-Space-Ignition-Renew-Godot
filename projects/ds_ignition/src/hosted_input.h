#pragma once

#include <cstdint>

namespace rex {
class IModule;
}

namespace ds_ignition {
rex::IModule& HostedInputModule();
void SetHostedPadButtons(uint32_t buttons);
bool AdvanceHostedMovieConfirm();
void ObserveHostedMovieButtons(uint16_t buttons);
void ResetHostedMovieConfirm();
}
