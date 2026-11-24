#pragma once

#include <cstdint>

namespace rex {
class IModule;
}

namespace ds_ignition {
rex::IModule& HostedInputModule();
void SetHostedPadButtons(uint32_t buttons);
}
