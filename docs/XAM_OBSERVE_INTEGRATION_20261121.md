# XAM observe + 本地排行榜测试运行时（2026-11-21）

## 结论

隔离测试运行时已经构建出：

```text
libmain.so
librexxam.so
hleig-xam-observe-test-debug.apk
```

它们只在以下四类条件同时成立时改变排行榜资格和结果：

```text
compile: HLEIG_XAM_OBSERVE_TEST_ONLY=ON
runtime: debug.hleig.xam_observe=1
runtime: debug.hleig.xam_observe_output=<app 可写 JSONL 路径>
runtime: debug.hleig.xam_profile_online=1
```

桌面构建仍接受对应的 `HLEIG_XAM_OBSERVE`、
`HLEIG_XAM_OBSERVE_OUTPUT`、`HLEIG_XAM_PROFILE_ONLINE` 环境变量。
Android 优先读取 `debug.hleig.*` system properties，因此不依赖
`adb shell setprop` 向 app 注入环境变量。

默认构建和默认 APK 未接入 provider；运行时 gate 关闭时，
sign-in 仍返回 local `1`、privilege 仍为 `0`、stats message 仍是原 SDK
的 stub 路径。

默认 OFF 的交付结论是“行为等价且二进制不含 test-only 符号/字符串”，
不声称机器码 byte-for-byte 相同；build timestamp、链接布局和编译器输出仍
可能不同。

旧 `42BFED...` 测试包曾在 `dc6ffe9` 启动时触发 `XAMState` 构造期
SIGSEGV。该包已回退为基线 APK，存档哈希未变、PID 为空、屏幕 OFF。
根因修复后重新构建并验收了 `A6EC59...` 中间包：启动回归未复现，
Leaderboards -> Trace Route 可进入，旧 “not signed in to Xbox LIVE”
警告消失；但 capture 只有 sign-in gate，没有 privilege、stats request
或 `XamEnumerate` result，因此非空排行榜读取仍未成功。测试后已恢复
baseline APK，存档哈希未变、PID 为空、屏幕 OFF。

随后复审又发现 stats enumerator 的 size-query/write row-limit 不一致。
隔离 SDK、test-only APK 和 patch 已再次重建为 `4AFA4D...`，并增加
10/30 rows round-trip 测试。该最新 APK 尚未重新安装到设备。

## 隔离目录

```text
原始只读基线：
C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_combo_20261118

新隔离 SDK：
C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_observe_20261121

SDK copy：
robocopy /E /COPY:DAT /DCOPY:DAT /XD .git out out-*
17,759 files，429,562,441 bytes，未复制旧 build cache。
```

原 SDK 没有 reset、checkout、patch 或写入。主工作区的默认 SDK、主
`jniLibs` 和默认 APK 行为未改。

## 从警告定位到的精确门禁

主代理运行时证据：

```text
artifacts/xam-observe-20261121/menu-probe/
  09-trace-leaderboard-12s-small.jpg
```

画面为 Leaderboards - Trace Route 空表壳加模态警告：

```text
Leaderboards cannot be retrieved because you are not signed in to Xbox LIVE.
```

生成代码证据：

- `ds_ignition_recomp.21.cpp` 的 `sub_8214CA80` 先循环 user 0..3 调
  `XamUserGetSigninState`；只要 state 为 `1`，就直接返回 `0x4DD`
  (`ERROR_NOT_LOGGED_ON`)，不会继续调用 privilege。
- `ds_ignition_recomp.0.cpp` 的排行榜资格块先调用
  `XamUserCheckPrivilege(user, 252, &out)`，要求返回 `0` 且
  `out == 1`；失败后再试 mask `251`。
- `UserProfile::GetSigninState()` 原实现恒为 local `1`。
- `XamUserCheckPrivilege` 原实现恒写 `out_value=0`。

因此没有改所有 online API，只在隔离 SDK 加了三个精确点：

1. `XamUserGetSigninState(user 0)`：local `1` -> Live `2`
2. `XamUserGetSigninInfo(user 0)`：同一 sign-in gate 同步到 info
3. `XamUserCheckPrivilege(user 0, mask 251/252)`：`0` -> `1`

所有这些路径只接受：

```text
XUID = B13EBABEBABEBABE
user_index = 0
```

## Gate 记录与失败关闭

每次资格提升前都会同步写一行 JSONL，再返回提升后的值：

```text
profile_online_signin
  source: XamUserGetSigninState / XamUserGetSigninInfo
  native_value: 1
  effective_value: 2

profile_online_privilege
  source: XamUserCheckPrivilege
  argument: 251 or 252
  native_value: 0
  effective_value: 1
```

如果 observer 未打开、output 无法打开/写入、property 不是启用值、
XUID 不匹配，或 gate 写盘失败，资格提升不会发生。Gate 日志行写完后
立即 flush。observer 内部用 mutex 串行化 guest 读取、JSON 写入和 flush。

`XamUserIsOnlineEnabled`、`MembershipTier` 和按 XUID 的 profile API 没有被
成套改写；本次只覆盖已经由生成代码证明会被排行榜资格检查命中的 API。

### 已知的下一层 identity 限制

独立分析记录了 `sub_824BBC20` 会读取一个 16-bit profile/XUID 字段，并对
以下位型返回 `true`：

```text
(field & 0x000F) == 0x0009
(field & 0x00C0) != 0
```

当前合成 XUID `B13EBABEBABEBABE` 的 leading word `0xB13E` 不满足这两项，
所以该 predicate 返回 `false`。但 `sub_824B69A0` 对同一个位型是**拒绝
标记**：`B13E` 不匹配时反而继续，不应当把 `B13E` 描述成已被身份格式拒绝。

本次设备验收仍只应用 sign-in/privilege 窄门禁；后续必须用 guest PC trace
确认实际停在哪个请求状态（尤其选中记录数组、`state+72` 和 `state+800`），
而不是直接改 XUID。不得伪造真实格式账号、证书、token 或 identity 字段。

完整报告：

```text
docs/XAM_ONLINE_GATE_RE_20261121.md
```

## XMsg 与 XamEnumerate observer

### XMsgStartIORequestEx

在原始 defer/dispatch 之前，对以下组合观测 guest 请求：

```text
app=0xFB
message=0x000B0021 / 0x000B0025 / 0x000B0026
size=28 / 24 / 24
```

请求字节通过受控 guest reader 复制，不把可能失效的 host pointer传给
observer。记录包括：

- app/message/kind；
- request/overlapped guest address；
- 原始 request bytes；
- 语义字段；
- XUID array、136-byte specs、write view headers、48-byte input columns。

返回值、overlapped completion 和 guest request bytes 均未改。

### XamEnumerate

同步和 deferred 都经过同一个 `run` lambda。只有
`write_items == X_ERROR_SUCCESS` 后，才在 lambda 内观测完整
`buffer_length`：

```text
source=XamEnumerate
data_size=buffer_length
capacity=buffer_length
buffer_address=buffer_ptr
```

只捕获具有 stats result 形状的 buffer：

```text
view_count in 1..10
first_view_ptr == buffer_address + 8
capacity >= 8 + 16 * view_count
```

这样不会把 content/achievement enumerator 混入 stats capture。

### 安全边界

- 任一 guest range `address + size > 2^32` 都拒绝。
- result 在分配前先检查 64 KiB observer 上限。
- 跨 guest page 的读取逐页检查 `IsAddressMapped`。
- 不向 guest buffer 写 observer 数据。
- 不修改 `result`、`extended_error`、completion `length` 或 overlapped 状态。

## 进程内排行榜 provider

历史 patch：

```text
patches/rexglue-android-leaderboard-provider.patch
```

仅应用到隔离 SDK，并收紧到 `HLEIG_XAM_OBSERVE_TEST_ONLY`。旧 provider
提供 24-byte write ABI、136-byte read spec、持久化和 enumerate 接线；
本次把它更新为当前候选合同：

```text
results header:       8
view header:         16
row:                 48, rows contiguous
column:              24
gamertag:            row+24 inline 16 bytes, ASCII + NUL
title capacity:      2664
required size:       8 + 16*views + 48*rows + 24*columns*rows
capacity upper bound: 8 + 16*views + 52*rows + 28*columns*rows
```

Row：

```text
+0  u64 XUID
+8  u32 rank
+12 u32 reserved
+16 i64 rating/reserved (currently 0)
+24 char gamertag[16]
+40 u32 column count
+44 u32 guest pointer to this row's trailing columns
```

Column：

```text
+0  u16 column id, big-endian
+2  u48 zero padding
+8  u8 value type
+9  u56 zero padding
+16 u64 raw value bits
```

View 的 `+4` 是 total rows，`+8` 是 returned rows，`+12` 是 contiguous
row-array guest pointer。

当本地 store 为空时，test-only provider 为当前请求的 primary column 生成
一条合成本地行：

```text
XUID:       B13EBABEBABEBABE
gamertag:   User
value:      39550.0 ms
rank:       1
source:     synthetic local fixture
```

不会导入真实账号、token、证书或 Xbox LIVE 数据。

provider 在以下 message 上仅在 profile-online runtime gate 开启时接管：

```text
0x000B0021 XUserReadStats
0x000B0025 XSessionWriteStats
0x000B0026 XSessionFlushStats
XamUserCreateStatsEnumerator -> XamEnumerate
```

Gate 关闭时恢复原 20-byte stats parser 和原空 enumerator 路径。

`wire_valid` 仍为 `false`。consumer stride 已独立确认为 48/24；52/28 只是
标题分配 2664-byte 结果容量时使用的 upper-bound arithmetic，不能用于
producer 布局。尚未
由设备上的 rank/gamertag/time 正常显示证明。

## 启动期构造回归与修复

旧测试包在 title/module object 尚未进入 object table 时，由
`XAMState` 构造器创建 `LeaderboardStore`：

```text
XAMState::XAMState
  -> ContentManager::ResolveGameUserContentPath
  -> ContentManager::GetTitleID
  -> IObjectTable::Get<ILoadedModule>
  -> Pinned<ILoadedModule>
```

`dc6ffe9` 的 `SDLThread` 因此收到 SIGSEGV，fault address 为 `0x118`。
证据：

```text
artifacts/xam-observe-20261121/final-device-48-24/launch-crash.json
artifacts/xam-observe-20261121/final-device-48-24/launch-failure-full.logcat
artifacts/xam-observe-20261121/device-baseline-recovery.json
```

修复使用 `DeferredResource<LeaderboardStore>`：

- `XAMState` 构造器不再解析 content path，也不读取 executable module；
- 首次 provider 操作才尝试创建 store；
- 创建前检查 executable handle 和 `ILoadedModule` pin；
- 未 ready 时返回 null，调用方继续走原 XAM 行为；
- mutex 保证并发首用只创建一个 store；
- factory 返回 null 时允许下一次合法请求重试；
- 不修改返回值、overlapped completion 或 guest buffer。

standalone native test 覆盖 deferred construction、single construction、
null retry；unit test 还加入 `KernelFixture` 启动顺序用例。桌面完整
unit target 本次被宿主缺少 Vulkan SDK/runtime library 阻断，未把该环境
问题写成通过。

## Enumerator size-query/write 合同修复

`XamUserCreateStatsEnumerator` 的第一次查询使用 `buffer=nullptr`，返回的是
 actual 48/24 payload required size。旧实现把该 size 又当作 caller
 buffer，让第二次 `EncodeResults` 按标题 52/28 capacity 公式重新限行：

```text
30 rows: query required 2904 -> write only 26 rows
10 rows: query required  984 -> write only  8 rows
```

修复后：

- 直接 `XUserReadStats` 调用仍可按 caller buffer 的 52/28 upper bound 限行；
- enumerator 的 size-query 和 write 都显式 `apply_title_capacity=false`；
- 两次调用复用同一 `row_count/max_rows` 和实际 48/24 required contract；
- standalone/unit 测试验证 10 rows -> 984 bytes / 10 rows，
  30 rows -> 2904 bytes / 30 rows。

collect script 同时增加 prepare-status 绑定：

```text
prepareStatus.device == DeviceSerial
prepareStatus.remote_capture == /data/user/0/<package>/<RemoteCapturePath>
```

并增加 wrong-device / wrong-capture 负例。

## 构建产物

```text
libmain:
C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360\projects\ds_ignition\
out\build\android-arm64-xam-observe-20261121\libmain.so
SHA256 D06D1A95268A10ECDD34BFBD9262C99AC8C29CAD30195060CFF517B8C264D765
20,823,752 bytes

librexxam:
projects\ds_ignition\out\build\android-arm64-xam-observe-20261121\librexxam.so
SHA256 E86EA45B8694BAEE0A19A128294090C4604C5AC2EEF82B1DCEF177D7F532011C

独立 SDK target 输出（不同 build graph，不直接作为 APK 输入）：
artifacts/xam-observe-20261121/librexxam-sdk-target-test-only.so
SHA256 EEEC56F14D66ADBF847EEA393E3EE03057A6177D9F6F2DCF8210E32B9EE34E7B
```

默认 OFF 对照构建：

```text
artifacts/xam-observe-20261121/librexxam-default-off.so
SHA256 1D5CA763F61046F441EBF73C8B1EBE92C0D2D9289C7A9965DEDA325ED73DAAD2
17,603,488 bytes
```

APK：

```text
artifacts/xam-observe-20261121/hleig-xam-observe-test-debug.apk
SHA256 4AFA4DEE9C7370C5FCB36E3E1FA873AB8B2E8AF2A3385FC95A4F763885BBF77C
16,180,349 bytes
```

打包后 stripped entries：

```text
lib/arm64-v8a/libmain.so
  SHA256 8D756ED37219345CC80114DFEA87BF1C8962F078346E5904ECFED3E7B2868050
  bytes 17,359,912

lib/arm64-v8a/librexxam.so
  SHA256 C54F547F516575B9C388E4B5F75943F9D2709F926A9651FD82207D39440C074F
  bytes 866,968
```

default-off 符号/字符串审计：

```text
hleig_observe symbols: 0
Leaderboard symbols:   0
test-only marker strings: 0
```

## 测试

Observer:

```text
ctest -C Release
1/1 hleig_private_observe Passed
```

完整 Python suite（包含 capture validator、adapter 和 server tests）：

```text
Ran 68 tests
OK
```

PowerShell install/restore helpers:

```text
android-xam-observe helper checks passed: 20
```

Provider/core:

```text
1/1 leaderboard_stats_core_test Passed
```

其他已执行检查：

```text
Android arm64 HLEIG_XAM_OBSERVE_TEST_ONLY rexxam build: PASS
Android arm64 libmain/APK build: PASS
APK Signature Scheme v2 verification: PASS
APK badging: com.hleig.xbox360 / LauncherActivity / arm64-v8a
default-off rexxam build: PASS
clang-format --dry-run --Werror: PASS
patch forward check with --ignore-whitespace: PASS
patch reverse check with --ignore-whitespace: PASS
```

证据日志：

```text
artifacts/xam-observe-20261121/roundtrip-fix-sdk-build.log
artifacts/xam-observe-20261121/roundtrip-fix-title-build.log
artifacts/xam-observe-20261121/roundtrip-fix-apk-build.log
artifacts/xam-observe-20261121/roundtrip-fix-signature.log
artifacts/xam-observe-20261121/roundtrip-fix-badging.log
artifacts/xam-observe-20261121/roundtrip-fix-core-test.log
artifacts/xam-observe-20261121/roundtrip-fix-native-hook-test.log
artifacts/xam-observe-20261121/roundtrip-fix-python-tests.log
artifacts/xam-observe-20261121/roundtrip-fix-powershell-test.log
artifacts/xam-observe-20261121/roundtrip-fix-patch-roundtrip.log
artifacts/xam-observe-20261121/roundtrip-fix-format.log
```

覆盖点包括：

- callback-only guest request；
- 32-bit request/result address wrap；
- result size/capacity；
- profile gate JSONL 与完整 sign-in/privilege gate 要求；
- installed/restore APK hash mismatch 拒绝；
- pid/screen/test-property 清理判定；
- 48-byte 连续 row；
- 24-byte column，column id 在 `+0` 的 big-endian `u16`，type 在 `+8`；
- inline ASCII gamertag；完整 UTF-8 编码仍未验证；
- caller capacity `19600` 可编码超过旧 2664 固定边界的 actual payload；
- caller capacity `1096` 按标题 52/28 upper bound 限制为 9 rows，actual
  48/24 payload 为 888 bytes；
- empty store 生成非空 synthetic local row；
- 24-byte natural write ABI 和拒绝旧 20-byte ABI；
- leaderboard store 在构造期不实例化；
- first-use 只构造一次，失败构造可在后续请求重试；
- enumerator size-query/write 在 10 rows 下保持 984 bytes / 10 rows；
- enumerator size-query/write 在 30 rows 下保持 2904 bytes / 30 rows；
- collect 拒绝 prepare-status device 或 remote_capture 与本次运行不匹配。

未执行：

```text
desktop full unit_tests target
原因：宿主 configure 找不到 Vulkan SDK/runtime library
```

## Patch

```text
patches/rexglue-android-xam-observe.patch
SHA256 48714CEC0CD953729CC6EF48E9BFFE33B6804ADFA55C956F8E813868D838ADCD
120,190 bytes
20 files changed, 2,813 insertions, 21 deletions
```

验证：

```text
forward git apply --check --ignore-whitespace against combo SDK: PASS
reverse git apply -R --check --ignore-whitespace against isolated SDK: PASS
```

应用：

```powershell
git apply C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360\patches\rexglue-android-xam-observe.patch
```

## 新构建设备验收

准备测试 APK，但保持 app stopped、screen OFF：

```powershell
pwsh scripts/prepare-android-xam-observe.ps1 `
  -DeviceSerial dc6ffe9 `
  -ConfirmDeviceExclusive
```

主代理完成 UI 操作和截图后收集并校验：

```powershell
pwsh scripts/collect-android-xam-observe.ps1 `
  -DeviceSerial dc6ffe9 `
  -ConfirmDeviceAvailable `
  -RestoreOriginal $true
```

脚本会：

- 从显式候选路径解析完整 `adb.exe`，不依赖调用时 PATH；
- 检查设备 serial、battery > 5%、temperature < 45 C；
- test APK 必须与 `build-manifest.json` 的路径和 SHA-256 一致；
- 备份 installed APK 和两个 save hash，并核对已有 backup 与当前设备
  `base.apk` SHA-256 一致；
- 安装 test APK 后重新 `pm path`，核对当前 `base.apk` 与测试 APK SHA-256；
- `save-before.txt` 必须恰好包含两个受支持的 save path 和两个有效 hash；
- 设置三个 `debug.hleig.*` property；
- 清空旧 JSONL、force-stop、熄屏；
- collect 时用 validator 的
  `--require-result --require-profile-gate`；
- collect 必须读取并绑定同一 `prepare-status.json`、test APK、backup 和
  save-before 文件；
- 比较 save hash；
- restores 原 APK 后重新读取 `base.apk` 并与 `installed-before.apk` 比对；
- 最终验证 `pidof` 为空、`mWakefulness=Asleep`、三个 test property 已清零；
- restore/cleanup 任一失败都会写 `collect-failure.json` 并抛错，不会把
  `restored_original_apk` 写成 true。

旧 `42BFED...` 包执行过 prepare，并在启动后崩溃；随后已恢复
`installed-before.apk`。根因修复后，中间 `A6EC59...` 包再次执行 prepare，
安装 hash 与 manifest 一致；启动、Autosave、Main Menu、Leaderboards、
Trace Route 均已完成。

最新 `4AFA4D...` 包只完成构建与 standalone/helper tests；本次没有安装、
启动或改动设备，符合复审要求的“先不要重跑”。

新包真实结果：

```text
启动 SIGSEGV:                         未复现
旧 not signed in warning:             消失
Friends view:                         Your friends are not yet ranked
Self/global filter:                   You are not yet ranked
profile_online_signin events:         137
profile_online_privilege events:      0
XMsg request events:                  0
XamEnumerate result events:           0
validate --require-result/profile:    FAIL, no successful xam_result
validate --require-profile-gate:       FAIL, no profile_online_privilege event
```

Reset/回退：

```text
collect attempted with prepare-status binding: PASS
collect validation result:                    FAIL (expected due no result)
installed-before.apk restore:                 PASS
base.apk hash restored:                       PASS
two save hashes unchanged:                    PASS
pidof empty:                                  PASS
three test properties cleared:               PASS
screen OFF:                                   PASS
```

证据：

```text
artifacts/xam-observe-20261121/final-device-lazy-fix/result.json
artifacts/xam-observe-20261121/final-device-lazy-fix/xam-observe.jsonl
artifacts/xam-observe-20261121/final-device-lazy-fix/capture-summary.json
artifacts/xam-observe-20261121/final-device-lazy-fix/xam-observe-validation.log
artifacts/xam-observe-20261121/final-device-lazy-fix/collect-failure.json
artifacts/xam-observe-20261121/final-device-lazy-fix/device-final-recovery.json
```

当前表现为 title-side pre-XAM 请求状态阻断。没有 guest PC trace，
因此不声称已经精确证明停在 `sub_824BBC20`；但可确认 sign-in/privilege
之后的 stats 请求没有到达隔离 SDK 的 XAM observer。

## 仍缺证据

1. `dc6ffe9` 上的真实非空 `XamEnumerate` JSONL。
2. 让 title 实际发出 privilege 和 stats request/result。
3. guest PC trace，用于确认 `sub_824B69A0` 的选中记录数组、`state+72` 和
   `state+800` 请求状态，而不是把 `sub_824BBC20` 的返回值直接当成阻断。
4. UI 是否接受 48/24 consumer layout 和 inline ASCII gamertag。
5. view 13..20 与四个 UI 类别的最终映射。
6. Best Time double 的真实单位。
7. 桌面完整 `unit_tests` target（当前宿主缺 Vulkan SDK）。
