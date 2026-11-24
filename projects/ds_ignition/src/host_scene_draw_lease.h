#pragma once

#include <cstdint>
#include <string_view>

#include "host_scene_shadow.h"

void HostPacketDrawLeaseResourceOpened(
    std::string_view path,
    uint32_t mode = 0,
    uint32_t flag = 0);
void HostPacketDrawLeaseUpdate(const HostPacketShadowSnapshot& snapshot);
void HostPacketDrawLeaseInvalidate();
bool IsVerifiedPacketAttackLeaseIdentity(
    std::string_view observed_path,
    const HostPacketShadowSnapshot& snapshot);
