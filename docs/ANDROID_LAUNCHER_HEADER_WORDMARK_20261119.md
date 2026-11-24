# Android launcher header wordmark: 2026-11-19

## Result

The launcher header now uses the original `DEAD SPACE IGNITION` wordmark
instead of the unrelated circular `i` vector. The wordmark is derived from the
existing 960x600 title-screen capture:

- source: [`android_title_screen_20261116.jpg`](../analysis/android_title_screen_20261116.jpg)
- crop: `x=265 y=110 width=440 height=220`
- output: [`launcher_header_title.png`](../android-app/app/src/main/res/drawable-nodpi/launcher_header_title.png)
- output size: `399x178`, 116,501 bytes, 32-bit ARGB
- output SHA-256:
  `6F0A39C96C4C8EF67DCA9259259AAC3FE3D5CF250E87319F18E9E3F310371C0F`

The crop removes dark background scanlines and reddish scene debris while
leaving the silver and cyan title lettering and its circuit lines intact. No
game data was read or modified, and the brand was not redrawn.

## Layout

`LauncherActivity.buildHeader()` keeps the header's vertical centering, but
uses the wordmark's real 399:178 aspect ratio:

| Width | Wordmark | Gap | Title-block width after 28dp page padding |
| --- | --- | --- | --- |
| `>=600dp` | `148x66dp` | `18dp` | at least `378dp` |
| `360dp` phone | `116x52dp` | `12dp` | `176dp` |
| `320dp` phone | `107x48dp` | `12dp` | `145dp` |

Compact layouts use a `10sp` kicker, `26sp` title and `12sp` subtitle, so the
weighted title block can wrap without horizontal overflow. The original
1920x1200 UI hierarchy shows `49px = 28dp`, establishing density `1.75`. The
page content is therefore about `1041dp` wide; the wide header leaves about
`875dp` for the title block.

## Verification

```powershell
.\gradlew.bat testDebugUnitTest assembleDebug --rerun-tasks
```

Result: `BUILD SUCCESSFUL`; 38 tasks executed; 57 JVM tests, zero failures,
errors or skips.

The rebuilt APK contains both
`res/drawable-nodpi-v4/launcher_header_title.png` and
`res/drawable/ic_launcher_brand.xml`:

- APK:
  `android-app/app/build/outputs/apk/debug/app-debug.apk`
- size: 15,777,608 bytes
- SHA-256:
  `528CC940176C0655696317498BF402E62D750B3D4A0E9CF6941E942B95BC76EA`

`git diff --check` passed.
