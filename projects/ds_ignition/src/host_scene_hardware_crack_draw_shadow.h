#pragma once

#include <cstdint>

class HostHardwareCrackTicketPublisher;
struct HostHardwareCrackFrameTicket;

void StartHardwareCrackDrawShadow(const HostHardwareCrackTicketPublisher& publisher);
void ResetHardwareCrackDrawShadow();
void RecordHardwareCrackDrawShadowBuffer(
    uint32_t target, uint32_t words, const HostHardwareCrackFrameTicket* ticket);
void SubmitHardwareCrackDrawShadowBuffer(
    uint32_t source, uint32_t source_words, uint32_t target, uint32_t words);
