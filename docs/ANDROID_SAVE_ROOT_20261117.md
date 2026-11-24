# Android save/profile root probe: 2026-11-17

Corrected against the ReXGlue XAM source on 2026-11-18. The earlier note
described the profile-setting directory as the only save location, which is
incomplete.

## Current evidence

The app-private game data exists at:

`/data/user/0/com.hleig.xbox360/files/x360rs_verified/58410A7B`

The following paths did not exist:

- `files/x360rs_verified/58410A7B/profile/`;
- `files/user`;
- external app-specific game root;
- any `*.sav`, `profile` or `*.dat` user-content file under app files.

This shows that no game progress has been persisted yet. It does not prove the
save implementation is broken, because the prior Hardware Crack attempt failed
/ was not completed and was not deliberately exited through a save point.

## Runtime path contract

The Android launcher creates the writable private root:

`/data/user/0/com.hleig.xbox360/files/user`

It passes that absolute path as `--app.user_root`, and ReXGlue's title state
uses `REX_PATHS().user_root` as the XAM content root. There are two separate
layouts below it:

- Profile settings:
  `<app.user_root>/<TITLE_ID>/profile/<profile_name>/<setting_id>`;
- Saved-game content packages:
  `<app.user_root>/<XUID>/<TITLE_ID>/<content_type>/<save_name>`;
- Saved-game package headers:
  `<app.user_root>/<XUID>/<TITLE_ID>/Headers/<content_type>/<save_name>.header`.

For the default profile used by ReXGlue (`User`,
XUID `B13EBABEBABEBABE`), the paths on Android are:

`/data/user/0/com.hleig.xbox360/files/user/58410A7B/profile/User/`

`/data/user/0/com.hleig.xbox360/files/user/B13EBABEBABEBABE/58410A7B/00000001/`

The first path holds profile settings and is not where the game's saved-game
package is expected. A quick check for only
`<app.user_root>/58410A7B/profile` can therefore falsely report that no save
exists.

## Android launcher checks

`DeadSpaceIgnitionActivity` now rejects an uncreatable or unwritable user root,
performs a temporary write probe, and emits bounded diagnostics under
`HLEIG-SAVE`:

- `launch user-root ...`;
- `launch profile-settings ...`;
- `launch saved-games ...`;
- the same three snapshots on `pause`;
- `misplaced-game-profile ...` if an old `profile/` directory exists under the
  read-only game root.

The snapshots list only immediate children, with a cap, so they do not walk a
large save tree or modify game data.

## 2026-11-18 device launch snapshot

A bounded 10-second ADB launch confirmed the new diagnostics on the current
APK:

```text
HLEIG-SAVE: write-probe=ok path=/data/user/0/com.hleig.xbox360/files/user
HLEIG-SAVE: launch user-root ... exists=true directory=true directChildren=0
HLEIG-SAVE: launch profile-settings ... exists=false
HLEIG-SAVE: launch saved-games ... exists=false
HLEIG: Init succeeded
HLEIG: LaunchTitle succeeded
```

The writable root now exists, while both save-bearing leaves remain absent until
the guest actually writes profile or saved-game content. The process was then
force-stopped, all debug properties were reset to `0`, and the screen returned
to `mWakefulness=Asleep`. This proves launcher path preparation and logging,
not completed save/load behavior.

The 1,499-byte evidence log SHA-256 is
`A5B9B6355A3782E71789C1A92C6A831355D5EF6A0425DA8ADC8409F11554D9A1`.

## Cold-relaunch source audit

The activity derives the same root from `Context.getFilesDir()` on every
launch. That directory is app-private persistent storage, and the Android
launcher and SDL activity contain no code that deletes or relocates
`files/user`. A process cold start therefore reuses the same path, and files
left by a completed save should remain present.

This is a source-level persistence check only. It does not prove that the guest
actually completed a save, wrote the expected package, or loaded it after a
relaunch.

## Existing device evidence

At 11% battery, the application was allowed to start by the 5% protection
policy. Multiple bounded probes were run, with the longest about 95 seconds.
The application reached the Visceral Games logo and transition, but not the
interactive title or main menu because of the current approximately 3 FPS
startup speed. The log confirmed:

`HLEIG: ReXGlue user root = /data/user/0/com.hleig.xbox360/files/user`

Vulkan present and guest paint logs were observed, proving the launcher path is
active. The probes did not reach a save-producing menu and did not generate a
save file. The process was then force-stopped and the screen returned to sleep.

## Validation still required

The next device save test must:

1. complete or exit a save-producing flow;
2. capture the `HLEIG-SAVE launch|pause` root and location snapshots;
3. enumerate both `files/user/58410A7B/profile/User` and
   `files/user/B13EBABEBABEBABE/58410A7B/00000001`;
4. record file paths, sizes and SHA-256 hashes without changing the files;
5. force-stop and cold relaunch;
6. verify the snapshots still show the same paths and files;
7. verify the title loads the saved progress instead of resetting it.

The earlier APK containing the user-root path change had SHA-256:

`bbbe8bdfb59c19a12172ce9748f77ec0e960cb8d764873df9103ffb0e1053f27`

The original bounded device probe remains in
[`android_save_root_20261117.json`](../analysis/android_save_root_20261117.json).
The source-path correction and current build-only status are recorded in
[`android_save_profile_path_audit_20261118.json`](../analysis/android_save_profile_path_audit_20261118.json).
The 2026-11-18 launch snapshot is
[`android_save_path_snapshot_20261118.txt`](../analysis/android_save_path_snapshot_20261118.txt).
The current source-only assembly is 127,989 bytes with SHA-256
`2CC3903FDCEF1AE4B602CF79C4723AF4EF28814A4A6E4F5AAABFADFEBF21E9E1`.
