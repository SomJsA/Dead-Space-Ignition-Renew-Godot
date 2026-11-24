# Android launcher and localization: 2026-11-17

## Result

Android now starts through a product `LauncherActivity` instead of launching
the SDL title directly. The launcher is a native landscape UI with:

- readonly game-data detection and path display;
- persistent language selection;
- an independent movie subtitle switch;
- an independent subtitle-language selection;
- virtual XInput opacity from 20% to 100%;
- an explicitly experimental host movie switch;
- a single "restore default settings" action;
- start and rescan actions.

English and Simplified Chinese launcher resources are included. The selected
language is stored in `SharedPreferences` and applied to both the launcher and
the SDL Activity before their contexts are created.

The interface language and subtitle language are separate preferences. Changing
the subtitle language does not recreate the launcher and does not alter movie
audio.

## Read-only launcher reference

The prior `HLEIG` Android port was inspected without modification:

- `android-app/.../LauncherActivity.java` for the programmatic launcher,
  `SharedPreferences`, data readiness check and game Activity handoff;
- `localization/manifest.json` and `tools/ignition_l10n` for the existing
  Chinese corpus and movie cue workflow.

No file in that reference workspace was changed.

## Subtitle architecture

Subtitle state is independent from audio. The host movie player now uses a
`TextureView` so a subtitle `TextView` can be composited above video. It loads
UTF-8 SRT files by language-specific names beside the staged MP4:

```text
EaHd.zh-CN.srt
EaHd.zh.srt
EaHd.en.srt
EaHd.srt
```

The contract is recorded in
[`localization/manifest.json`](../localization/manifest.json).

## Validation

1. The launcher renders at 1920x1200 landscape with the original title
   wordmark in the header and localized Chinese UI. The later responsive
   header alignment is recorded in
   [`ANDROID_LAUNCHER_HEADER_WORDMARK_20261119.md`](ANDROID_LAUNCHER_HEADER_WORDMARK_20261119.md).
2. Switching language from Follow System to English recreates the launcher in
   English.
3. Toggling `Show movie subtitles` persists after force-stop and relaunch.
4. The subtitle-language spinner is present independently of the interface
   language; its preference key is `subtitle_language_tag`.
5. Persisted test values were:

```xml
<string name="subtitle_language_tag">en</string>
```

The test preference was then changed back to `system`.

6. With host movie enabled, `EaHd.en.srt` loaded and the text
   `Subtitle overlay test` rendered independently over the EA movie frame.
7. Test preferences and the synthetic SRT were removed after validation. The
   device returned to the default Follow System language, subtitles off and
   host movie off.

## 2026-11-18 locale/subtitle independence

The device locale is now captured separately before the launcher/app locale is
applied. `AppLocale.wrap` changes the process locale for launcher UI, but
`HostMovieBridge` receives the captured system language tag. A subtitle
preference of `system` therefore resolves against the device locale rather than
the launcher language.

SRT lookup now walks BCP-47 parent tags from specific to generic before the
bare movie fallback. For example:

```text
EaHd.zh-Hant-TW.srt
EaHd.zh-Hant.srt
EaHd.zh.srt
EaHd.srt
```

Canonical and lowercase spellings are checked at each parent step. The
`guest_text_language_tag` preference is stored separately from launcher and
subtitle languages, but the launcher labels it explicitly as not localized;
no guest text replacement is implied.

Validation:

- 8 JUnit tests passed with zero failures/errors/skips;
- `assembleDebug` passed;
- the launcher rendered at 1920x1200 with separate Language, Guest game text
  and Subtitle sections;
- Host movie remained unchecked/default-off;
- the device was force-stopped and returned to `mWakefulness=Asleep` with all
  movie debug properties at `0`.

Evidence:
[`android_launcher_guest_text_20261118.png`](../analysis/android_launcher_guest_text_20261118.png)
(SHA-256
`004280381EEF654118DDDEAC37CE4856973117135AD7FA1023374BD25EB95642`)
and
[`android_launcher_guest_text_ui_20261118.xml`](../analysis/android_launcher_guest_text_ui_20261118.xml)
(SHA-256
`240315A65696C6E6CD6995F0B36C068A2F33B1B37D20AED5538C9EE5C1DD9247`).

## Settings-hub follow-up

The launcher now owns a single default-reset action so new compatibility,
subtitle, touch and experimental options can continue to accumulate in one
place. The reset clears host-movie, subtitle, language and virtual-pad
preferences, then recreates the launcher with Follow System defaults.

On-device validation first set `host_movie_enabled=true` and
`virtual_pad_opacity=66`; after the reset action both overrides were absent
and only the normal `subtitle_language_tag=system` default remained. Game data
was untouched.

Evidence:
[`android_launcher_reset_defaults_20261118.txt`](../analysis/android_launcher_reset_defaults_20261118.txt)

Launcher evidence:
[`android_launcher_20261117.png`](../analysis/android_launcher_20261117.png)

Independent subtitle-language evidence:
[`android_launcher_subtitle_language_20261118.png`](../analysis/android_launcher_subtitle_language_20261118.png)

Subtitle-language picker evidence:
[`android_launcher_subtitle_dropdown_20261118.png`](../analysis/android_launcher_subtitle_dropdown_20261118.png)

Subtitle overlay evidence:
[`android_host_movie_subtitle_20261117.jpg`](../analysis/android_host_movie_subtitle_20261117.jpg)

## Localization boundary

Completed:

- launcher UI in English and Simplified Chinese;
- locale persistence in both Activities;
- captured device locale independent from launcher/app locale;
- independent subtitle selection and specific-to-generic SRT overlay;
- separate `guest_text_language_tag` preference with an unlocalized warning;
- localization manifest and external subtitle naming contract.

Not yet complete:

- Xbox360 in-game text atlas and menu localization;
- full Chinese font coverage in guest-rendered text;
- reviewed cue packs for all 45 movies;
- terminology mapping from the PS3 Chinese corpus to Xbox360 resources.

The launcher must not be described as fully localized gameplay. It is the
product shell and subtitle foundation for the remaining localization work.

## Build

- APK SHA-256:
  `CA3126508872DF8F1C44E70A043FE919082D81BED28A38273E5A2F6ADBEEFE7B`
- `libmain.so` SHA-256:
  `5B5D39D61867C52E1C54BEC005627E15BEAF3BCBB8A3F271FE7E124DBD35B5B9`
- version: `0.2-android-launcher` (`versionCode 2`)

## Next gate

Promote the reviewed Chinese corpus through an explicit Xbox360 mapping file,
then add in-game text/font support without modifying `game/`. The launcher is
ready to absorb those options as new locale and subtitle-pack entries.
