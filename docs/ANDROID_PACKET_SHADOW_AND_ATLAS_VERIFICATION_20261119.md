# Android Packet Attack shadow and atlas verification

Date: 2026-11-19 (Asia/Hong_Kong)

Scope: ADB-only verification on device `dc6ffe9`. No PC game process was used.
No file under `game/` was changed. The app was stopped and the device returned
to `mWakefulness=Asleep` after the run.

## Build

| Item | Value |
| --- | --- |
| Package | `com.hleig.xbox360` |
| Device-verified APK | 25,442,673 bytes |
| Device-verified APK SHA-256 | `D7DD2B46A08DCAFEFA975F517CCA5E9A8595DA3A61D579FFF4DFA9E452B1A30C` |
| Installed APK SHA-256 | identical to the verified APK |
| Verified `libmain.so` SHA-256 | `0B37DBD6BD970018A4ECDB7E80B4C442973F162231BEA7B5CC7B31DD0B0777BF` |
| Verified `libmain.so` Build ID | `b5980d23a44bc6e9f6e01b16822838990b22c3c2` |
| Final clean APK SHA-256 | `81B6B212DC3DA361796560E17BBE312579BEC2D5BC5FB886A8EC28248E2EA1D8` |
| Final clean `libmain.so` Build ID | `3cf15ba40039f00933988fdbaf929d9ab2ba5f5c` |
| Java unit tests | 53 passed, 0 failed |

The final clean build removes only temporary per-snapshot JNI logging after the
device verification. Snapshot publication, overlay behavior and the class
loader fix are unchanged.

## What is now proven

The Packet Attack SHADOW path is live on the physical device:

- hook `sub_8245FF18` runs;
- the original guest update is called first;
- the scene class table is verified as `0x820E81E0`;
- the snapshot publishes after the update;
- Android receives it through JNI;
- the non-interactive overlay updates on the actual trace-route game scene;
- guest drawing and presentation remain unchanged.

Verified screenshot values:

```text
PKT SHADOW #137
scene BBA568E0 handle24 F95FEFFA
4D8 2  4DC 1  4E4 0  4E8 0
4D0 0  4AC -0.0000
CE0 2  CE4 2  CE8 0
engine434 BBAA4A00  71DC 1  7A0C 0
```

The screenshot was captured before a naming cleanup: its historical `owner`
label maps to `scene+0x24`, and `child` maps to `scene+0x434`, the
owner/global-engine pointer. The current source and overlay use `handle24` and
`engine434`.

The scene/handle/engine identity was stable across more than 90 published snapshots.
The snapshot sequence advanced at roughly 2-5 Hz because publication is
rate-limited to 100 ms and the guest update can block on GPU completion.

Evidence:

- [`android_packet_shadow_verified_final_20261119.png`](../analysis/android_packet_shadow_verified_final_20261119.png),
  SHA-256
  `718F5E8FE2105CA1F0BCDD86174B14BECA3C1E139C8FBA8DCE5A418A8BD107E0`;
- [`android_packet_shadow_jni_verified_20261119.txt`](../analysis/android_packet_shadow_jni_verified_20261119.txt),
  SHA-256
  `23F04D4FF28C25E6F7533968FBAD87551DC933C53E0BF66C8F440FCEC424CD7D`;
- [`android_packet_shadow_recall2_20261119.txt`](../analysis/android_packet_shadow_recall2_20261119.txt),
  SHA-256
  `04E913F627F659675CCA2820EFCCBE9FDFE83A7FCEF00B4FF8D0B977A2C883CB`;
- [`android_current_packet_game_recall_20261119.txt`](../analysis/android_current_packet_game_recall_20261119.txt),
  SHA-256
  `F4898BBA1041C19A2F5284FF423F3148E64582B383545D1B537953AB951E5538`.

## Two scene stages

The top-down Packet Attack preview and the interactive trace-route game are not
the same update state:

- the top-down tutorial/overview did not sample `sub_8245FF18`;
- after pressing A, `Initializing Hack` led to the 3D trace-route scene;
- the interactive scene sampled both `sub_8245FF18` and `sub_8245E9B8`;
- only then did the SHADOW snapshot publish.

Do not use a screenshot alone as the Packet Attack lease gate. The active
update/render functions and the `.tur` scene request must agree with the visual
board.

## JNI bug found and fixed

The first implementation looked up `HostSceneBridge` through
`ClassLoader.getSystemClassLoader()`. That loader cannot see the APK classes
from this attached guest thread. The device repeatedly logged:

```text
ClassNotFoundException: Didn't find class
"com.hleig.xbox360.HostSceneBridge"
```

The fix caches the app class loader from the already-loaded
`HostMovieBridge` class in `JNI_OnLoad` and reuses it for host-scene class
lookup. `HostSceneBridge` then resolves and publishes correctly.

The packet property is checked at most once per second per thread so the
diagnostic can be enabled late without affecting every guest update. It is
still default-off.

## Packet Attack atlas confirmed on Android

Enabling `debug.hleig.texture_bindings=1` before entering Packet Attack found
the node pixel shader `E8992BE7C75C54AA`. The matching 128x128 DXT5 binding was
at Android guest physical address `0x0C8C7000`; this address differs from the
PC run because the runtime allocator differs.

The Android 16 KiB base page has SHA-256:

```text
4B5F13B7730656E031E9202E82B416B61C233B0D610F91372C466DEA2ECA8399
```

This is byte-for-byte identical to the PC `0x0BAB8000` node atlas. Android is
not selecting the wrong page. The visible softness comes from the original
128x128 DXT5 source, block compression/noise and magnification, not from a
platform decode mismatch.

Guest physical reads use:

```text
host address = 0x200000000 + (guest physical address & 0x1FFFFFFF)
```

The virtual-address mapping is not the correct path for Xenos texture pages.
The diagnostic reader is
[`android_process_mem_read.c`](../tools/android_process_mem_read.c) and reads
bounded ranges only.

Evidence:

- [`android_packet_node_atlas_0C8C7000_guestphysical_20261118.bin`](../analysis/android_packet_node_atlas_0C8C7000_guestphysical_20261118.bin),
  16,384 bytes, SHA-256
  `4B5F13B7730656E031E9202E82B416B61C233B0D610F91372C466DEA2ECA8399`;
- [`android_packet_node_atlas_0C8C7000_guestphysical_20261118.png`](../analysis/android_packet_node_atlas_0C8C7000_guestphysical_20261118.png),
  SHA-256
  `3C4905B573DE18EA920A42A16871D39DF3CD677DEC0A275CEF70E77B8FEE19B8`;
- [`android_packet_node_atlas_0C8C7000_packed_mips_20261118.bin`](../analysis/android_packet_node_atlas_0C8C7000_packed_mips_20261118.bin),
  65,536 bytes, SHA-256
  `5EF2D52FDC7B59380688D7897800B667D345023D8FC07ACD0EAFF9F621C64BC7`;
- [`android_packet_texbind_entry_20261118.txt`](../analysis/android_packet_texbind_entry_20261118.txt).

The PS3 2048x2048 page did not yield a direct high-resolution alpha-mask
duplicate. A neutral-shape scan found only unrelated 40-236 pixel UI icons;
the best IoU candidates were different symbols. Therefore do not promote a
whole PS3 page or assume a hidden higher-resolution copy.

## Next gate

1. Keep this SHADOW path read-only and compare two or more board levels.
2. Correlate draw identities with the active `.tur` level and snapshot
   generation.
3. Build a host Packet Attack presenter in SHADOW mode only.
4. Suppress guest draws only after the host frame matches, while retaining
   transfers, resolve/readback, swap and present fallback.
5. Treat the node atlas as a separate procedural/local override candidate:
   128x128 DXT5, base mip only, reversible by SHA-256.

No draw or present suppression was enabled in this verification.
