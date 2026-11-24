# PC Xenos texture override probe — 2026-11-16

The PC runtime now has a reversible, file-based texture override hook in the
Xenos D3D12 texture load path. When a file named
`xenos_texture_overrides/xenos_<guest-address>_<base-bytes>.bin` exists beside
the executable, its bytes are copied into the guest physical base immediately
before the normal texture conversion. Missing files leave the runtime
unchanged, so the feature is dormant in the normal profile.

Validation used the captured 4 MiB page at guest address `0x10F67000`. A
byte-identical copy was applied and logged as successful; the 4K process stayed
alive. The PS3 PacketAttack conversion candidate was then applied to the same
address as a negative identity test. It also loaded without a crash, while the
page identity remains unproven, so that candidate was not promoted as a game
asset.

The mechanism is ready for the final step: map the tri-lobe page's actual guest
address, put the PS3-to-Xenos candidate at that address, and compare the board
screen against the original save. Removing the override file is the rollback.
