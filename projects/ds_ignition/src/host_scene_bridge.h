#pragma once

#include <cstddef>
#include <cstdint>
#include <span>

#include "host_scene_hardware_crack.h"
#include "host_scene_shadow.h"

bool HostSceneHardwareCrackProbeEnabled();
bool HostScenePacketShadowEnabled();
bool HostScenePacketDrawLeaseEnabled();
bool HostScenePacketDrawLeaseUnknownPathEnabled();
bool HostScenePacketLevelIdentityEnabled();

void HostScenePublishHardwareCrack(
    const HostHardwareCrackSnapshot& snapshot, const HostHardwareCrackFrameTicket& ticket);
#if defined(__ANDROID__)
[[gnu::visibility("hidden")]]
#endif
void HostScenePublishHardwareCrack(
    const HostHardwareCrackSnapshot& snapshot, const HostHardwareCrackFrameTicket& ticket,
    const HostHardwareCrackToolInventory* inventory,
    const HostHardwareCrackBeamPresentation* beams = nullptr);
void HostSceneRevokeHardwareCrack(uint64_t ticket_sequence, HostHardwareCrackRevokeReason reason);
void HostSceneHardwareCrackFrameCommitted(uint64_t ticket_sequence, uint64_t lease_instance);
void HostSceneHardwareCrackWindowPaused();

void HostScenePublishPacketShadow(
    const HostPacketShadowSnapshot& snapshot);

#if defined(__ANDROID__)
[[gnu::visibility("hidden")]] bool HostSceneHardwareCrackOverlayEnabled();
[[gnu::visibility("hidden")]] bool HostSceneOverridePreviewEnabled();
[[gnu::visibility("hidden")]] void HostScenePublishOverridePreview(
    std::span<const std::byte> snapshot, std::span<const std::uint8_t, 24> pads, int frame);
#endif
