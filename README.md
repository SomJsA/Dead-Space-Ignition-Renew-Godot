# HLEIG Godot client

This repository develops the Godot-led Windows and Android client. The original
runtime remains the authority for gameplay, synchronized updates and saves.
[Client architecture and stock checkpoint](docs/GODOT_CLIENT_ARCHITECTURE.md)

## Native reference during the migration

This repository is an independent feasibility and implementation branch for a native PC/Android port of **Dead Space Ignition** from the Xbox 360/XBLA release.

The active product goal is a playable Windows build at a stable 60 FPS and a playable Android build at a stable 30 FPS on the declared test configurations. [Acceptance criteria](GOALS.md)

The Android release targets supported Qualcomm Snapdragon and MediaTek Dimensity devices through their stock Vulkan drivers. [Android compatibility requirements](GOALS.md#android-distribution-and-gpu-compatibility)

The [build and acceptance index](docs/BUILD_AND_EVIDENCE_INDEX.md) identifies the Android and Windows baselines, the ReXGlue inputs, and the evidence for each acceptance step.

For Windows at 1280×720 and 1× internal resolution, run `.\scripts\run-pc.ps1 -Profile native` from this repository. This profile uses the game's texture filtering, which reduces stair-stepping along the cyan hexagons in System Override. [Same-board comparison](docs/PC_SINGLE_MIP_SHARPNESS_20261115.md#system-override-at-1)

The existing PS3 recompilation project remains separate. This repository contains only tooling, notes, analysis, and reproducible metadata. The acquired game package and extracted LIVE payload stay local and are ignored by Git.

## Source intake

- Archive: `D:\DW\Dead Space - Ignition (World) (XBLA).7z`
- Archive SHA-256: `C1DA2B57B5ACDA4A8B61B6513F84DA1102E384A8A99842610986F4E595318F6B`
- Archive size: `1,573,312,063` bytes
- Container signature: `LIVE` at offset `0`
- Extracted payload size: `1,756,344,320` bytes
- Extracted payload SHA-256: `DA6B7B184957CBF8DCC6E5A0C4B07EA48AD8748C4CF95E0D50EBFBB37A656324`

The payload is an Xbox 360 LIVE/STFS-style container under `game/`. It has been unpacked into 333 local files, including `default.xex`, movies, localized STZ resources, minigame data, and shader caches.

## Initial decision

This is a feasibility branch, not a replacement for the PS3 project. The first milestone is to identify the LIVE package layout and recover the executable metadata, then test whether the title is a practical ReXGlue/XenonRecomp candidate.

## Planned milestones

The release-oriented milestones and acceptance gates are in [GOALS.md](GOALS.md). The immediate technical sequence is:

1. Parse the LIVE/STFS container and inventory its files without committing game data.
2. Locate and identify the XEX, title ID, media ID, and executable sections.
3. Build a minimal ReXGlue/XenonRecomp analysis harness.
4. Reach the title screen or obtain a concrete blocker.
5. Compare the effort and runtime coverage against the existing PS3 route before deciding whether to continue.

## Legal boundary

Use only game files that you legally own. Do not commit the archive, extracted payload, XEX, decrypted code, or generated game code to this repository.
