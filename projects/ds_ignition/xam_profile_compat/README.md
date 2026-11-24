# XAM profile/storage compatibility prototype

This directory is a standalone C++20 sidecar for the Android ReXGlue XAM
profile, sign-in and save-storage policy. It has no Android, SDL, ReXGlue or
game-data dependency and is not linked into the title yet.

The prototype models:

- one user at index 0, signed in locally as `XUSER_SIGNIN_STATE=1`;
- no Xbox Live sign-in, membership, online privileges or Live content owner;
- one writable application-private storage device (`device_id=1`);
- deterministic profile and saved-game paths;
- save ownership enforcement and path-traversal rejection;
- profile setting reads/writes, including by-XUID reads.

Build and test:

```powershell
cmake -S projects/ds_ignition/xam_profile_compat -B projects/ds_ignition/out/xam-profile-compat -G "Visual Studio 17 2022" -A x64
cmake --build projects/ds_ignition/out/xam-profile-compat --config Release
ctest --test-dir projects/ds_ignition/out/xam-profile-compat -C Release --output-on-failure
```

The sidecar deliberately has no scene-completion API. Sign-in and storage
readiness do not authorize the guest splash root's `+24/+25` flags or its
`+388` exit countdown.
