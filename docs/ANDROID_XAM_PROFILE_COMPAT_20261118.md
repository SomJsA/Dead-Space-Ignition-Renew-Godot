# Android XAM profile, sign-in and storage compatibility: 2026-11-18

## Scope and evidence

This audit covers the Android ReXGlue XAM surface owned by sign-in, the single
offline user, profile settings and saved-game storage. It does not claim that
the title is playable and it does not change the guest splash state machine.

Evidence used:

- external SDK source in
  `C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_20261115`:
  `src/xam/xam_user.cpp`, `src/xam/user_profile.cpp`,
  `src/xam/xam_content.cpp`, `src/xam/xam_content_device.cpp`,
  `src/xam/xam_content_aggregate.cpp`, `src/xam/content_manager.cpp`;
- the ignored PC generated source in
  `HLEIG-Xbox360/projects/ds_ignition/generated/default`;
- the existing Android splash-root baseline and state-machine records:
  `docs/ANDROID_MOVIE_STATE_MACHINE_20261118.md`,
  `analysis/android_splash_root_baseline_20261118.json`,
  `analysis/android_movie_splash_context_scan_20261118.json`.

No ADB command was run for this audit. No file under `game/` was modified.

## SDK behavior today

The current ReXGlue user profile is not a real account backend. It is a
deterministic local profile:

- `UserProfile::GetSigninState()` always returns `1`;
- the default XUID is `0xB13EBABEBABEBABE`;
- the profile name is `User`;
- `GetType()` is `3`, so the profile matches offline and local type masks;
- no Live membership, presence, friends or online ownership is modeled.

`XamUserGetSigninState_entry` returns that value only for index `0`. Any other
index, including `XUSER_INDEX_ANY` (`0xFF`), returns `0`. The SDK's
`XamUserGetSigninInfo` and `XamUserGetXUID` similarly expose one user and return
`X_E_NO_SUCH_USER` for other indices.

The real Xbox enum represented by this value is:

| Value | Xbox name | Meaning for this title |
| --- | --- | --- |
| `0` | `eXUserSigninState_NotSignedIn` | No usable local profile |
| `1` | `eXUserSigninState_SignedInLocally` | Offline profile and local saves |
| `2` | `eXUserSigninState_SignedInToLive` | Live profile; not required here |

The prototype deliberately uses value `1`, not `2`. A host must not fabricate
`SignedInToLive` merely to get a title past an offline profile check.

`XamShowSigninUI_entry` in the current SDK is an immediate no-UI completion:
it broadcasts `XN_SYS_SIGNINCHANGED` with mask `1`, then `XN_SYS_UI` with value
`0`, and returns success. It does not independently update
`UserProfile::GetSigninState`, so a future configurable implementation must
commit the local-user state before publishing those notifications. Otherwise a
title can observe "sign-in changed" and then immediately query state `0`.

## Generated-call paths

The generated code is ignored build output, but the current checkout contains
the following calls. Addresses are guest PPC addresses; line numbers are from
the generated source and are useful for future re-generation comparisons.

| Guest function | Generated source location | What it does |
| --- | --- | --- |
| `sub_82338118` | `ds_ignition_recomp.0.cpp:18297,18617` | Reads sign-in state, then takes the `XamUserReadProfileSettings` branch when the state is nonzero. |
| `sub_8214CA80` | `ds_ignition_recomp.21.cpp:1898,1925` | Uses `XamUserGetSigninState` for `XUSER_INDEX_ANY` and an explicit user index; falls back to `XamUserCheckPrivilege`. |
| `sub_82330BB8` | `ds_ignition_recomp.63.cpp:17870,17883` | Calls `XamUserGetXUID(..., 3, ...)` and then `XamUserWriteProfileSettings`. |
| `sub_8214CCD8` | `ds_ignition_recomp.38.cpp:1714` | Calls `XamUserGetXUID(..., 7, ...)` and maps the result for a caller. |
| `sub_8214A428` | `ds_ignition_recomp.2.cpp:1724` | Validates content data/flags and calls `XamContentCreateEx`. |
| `sub_8214A4C8` | `ds_ignition_recomp.11.cpp:1743` | Tail-calls `XamContentCreateEnumerator`. |

There is no direct `XamUserGetSigninInfo` call in the current generated title,
but it is part of the same public XAM contract and must remain consistent with
the state and XUID queries.

The generated code confirms the important ordering:

1. profile/sign-in queries happen before profile-setting reads and writes;
2. the profile write path obtains an XUID first;
3. save creation/numbering uses the content APIs after the profile layer is
   available.

## Effect of fixed state `1` on splash exit

State `1` is a profile availability answer. It makes the title see a usable
local user and lets the generated profile paths proceed without an Xbox Live
account. It does **not** mean that a movie or splash object completed.

The current Android splash evidence is separate:

- native `sub_8243F820` and `sub_8243F800` were called with `arg0=0`;
- therefore splash-root `+24` and `+25` remained zero;
- sign-in manager `0xBAE140C0` still had selected user state `1`;
- a later experiment forced nonzero `F820/F800` arguments, but root `+388`
  still stayed zero and no scene bootstrap ran;
- generated-code analysis later proved that `0x8267CA5C` is the game's sign-in
  state table and `manager+4+i*4` is `XamUserGetSigninState(i)`;
- `sub_824C03E0` reads the selected user's state and refuses to count
  `root+388` while that state is nonzero.

Changing the global XAM sign-in value to `0` is still not a valid splash-exit
fix. The localized host-movie implementation instead saves the complete
big-endian selector word at `engine+2400`, writes `0x000000FF` for one
`sub_824C03E0` call, and restores the exact original word before returning.
This selects an out-of-range user only inside the host-movie completion window,
leaves user 0's persistent sign-in state untouched, and lets the guest-owned
31-tick countdown and cleanup sequence run normally.

The practical conclusion is:

- keep `user0` signed in locally before the title's profile gate;
- make `XamUserGetXUID`, `XamUserGetName`, `XamUserGetSigninInfo` and profile
  settings deterministic;
- do not use sign-in success as a movie/scene completion callback;
- do not mutate the persistent sign-in table to work around movie completion.

The runtime-proven sequence is documented in
[`ANDROID_HOST_MOVIE_CONTINUATION_20261118.md`](ANDROID_HOST_MOVIE_CONTINUATION_20261118.md).

## Storage behavior today

The SDK currently reports two placeholder devices:

- device ID `1`, type `1` (`HDD`), name `Dummy HDD`;
- device ID `2`, type `4` (`ODD`), name `Dummy ODD`.

There are two independent path layouts:

- profile settings:
  `<user_root>/<title_id>/profile/<profile_name>/<setting_id>`;
- saved-game content:
  `<user_root>/<xuid>/<title_id>/<content_type>/<save_name>`;
- package headers:
  `<user_root>/<xuid>/<title_id>/Headers/<content_type>/<save_name>.header`.

For Dead Space Ignition these become:

```text
<user_root>/58410A7B/profile/User/
<user_root>/B13EBABEBABEBABE/58410A7B/00000001/
```

Important implementation facts in the current SDK:

- `ContentManager::CreateContent` and `CreateAndMountContent` use the current
  profile XUID for normal content;
- `XamContentGetCreator` reports the current profile as creator for a saved
  game when the package exists;
- `ResolveGameUserContentPath` uses the profile name, not the XUID;
- the device enumerator currently exposes both dummy devices;
- `XamContentCreateEnumerator` ignores the low-level user index and uses the
  profile XUID;
- `XamContentAggregateCreateEnumerator` takes an explicit XUID and also lists
  the read-only ODD tree.

This is too broad for a single-user Android port. An accidental write to the
ODD placeholder, or honoring a nonlocal XUID, can make a save appear to succeed
while being invisible on the next launch. The Android host should expose only
the writable app-private HDD and should reject ODD writes by default.

## Prototype

The standalone prototype is in
`projects/ds_ignition/xam_profile_compat`. It is C++20, has no ReXGlue,
Android, SDL or game-data dependency, and is not linked into the title yet.

Its hard invariants are:

- exactly one user at index `0`;
- `signin_state=1` (`SignedInLocally`), never `2`;
- `XUSER_INDEX_ANY` and other indices are not seats for profile/settings calls;
- no Live membership, online flag or friends support;
- only a writable `StorageClass::kApplicationPrivate` device with ID `1` is
  selected by default;
- removable/game storage is not writable through this layer;
- save ownership defaults to the local XUID and foreign owners are rejected;
- save names cannot contain `/`, `\`, NUL, `.` or `..`;
- profile and save paths are derived deterministically from title and XUID;
- storage loss disables saves, but does not silently sign the local user out.

The public API is intentionally a host compatibility layer rather than a hook
over `XamUserGetSigninState`:

```text
Start / Stop
GetSigninState / GetSigninInfo / GetXuid
CompleteSigninUi (immediate local completion)
SelectStorage / EnumerateStorage
ProfileSettingsRoot / ProfileSettingsDirectory
ReadProfileSettings / WriteProfileSetting
ResolveSavePath
```

`CompleteSigninUi` represents the no-Live path only. It is not a splash or
movie callback.

## Build and test evidence

Commands:

```powershell
cmake -S projects/ds_ignition/xam_profile_compat `
  -B projects/ds_ignition/out/xam-profile-compat `
  -G "Visual Studio 17 2022" -A x64
cmake --build projects/ds_ignition/out/xam-profile-compat --config Release
ctest --test-dir projects/ds_ignition/out/xam-profile-compat -C Release --output-on-failure
```

Result: 1/1 CTest executable passed. The executable covers local/no-Live
sign-in, manual sign-in completion, missing-storage behavior, private-device
selection, path construction, foreign-owner rejection, traversal rejection and
profile-setting round trips.

The machine-readable record is
`analysis/android_xam_profile_compat_20261118.json`.

## Validation still required

The prototype is source-level and host-side. The next Android device test must
be bounded and must not be used as a splash workaround:

1. launch with the private root and no debug XAM override;
2. capture the exact `XamUserGetSigninState(0)` result and one
   `XamUserGetXUID(0,3,...)` result;
3. capture whether `sub_82338118` enters the profile-settings branch;
4. complete a real save-producing flow and record both profile and saved-game
   file hashes without modifying them;
5. cold-relaunch and verify the same paths and loaded progress;
6. capture the splash-root `+24/+25/+388`, selected user and sign-in states
    independently of the profile result.

Do not treat a successful sign-in or storage result as proof of playability.
