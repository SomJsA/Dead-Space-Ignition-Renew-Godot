# XAM online gate RE: Trace Route leaderboard warning (2026-11-21)

## 结论

`Leaderboards > Trace Route` 的警告不是 XAM 返回错误后自动生成的系统消息框，
而是标题自己的 `FrontEndScripts.sbn::leaderboards` 分支在“LIVE online ready”
判断失败后显示的资源化弹窗。

当前基线的关键状态是：

```text
合成 profile/XUID: 有
XamUserGetSigninState(user 0): 1 = SignedInLocally
title-required sign-in state:  2 = SignedInToLive
XamUserCheckPrivilege:         0
warning:                       title SBN key 8E476B16
```

因此这是“本地 profile 已登录”与“LIVE online membership/privilege 已就绪”的
区别，不是“完全没有 profile”。本次只做逆向、证据整理和测试建议，没有修改
SDK、生成代码、生产代码或 APK。

## 证据

现有设备画面：

```text
artifacts/xam-observe-20261121/menu-probe/09-trace-leaderboard-12s-small.jpg
size    106820
sha256  19A74907FF4DD3FA9D1249724813C85A15A731EB368766CF1624F4BF14DCEC66
```

弹窗文案来自：

```text
game/unpacked/Resource/SumoTool/popups_EN.stz
size    218976
sha256  3820C20C9863403BAC0DB9D7ACF0462B537EE9C6DB3F09AAA8CCDFFFAC383F9E

CA0A0936  Warning
8E476B16  Leaderboards cannot be retrieved because you are not signed in to
          Xbox LIVE. You must be connected to Xbox LIVE in order to post to
          the Leaderboards.
F55C3B15  OK
```

脚本证据：

```text
game/unpacked/scripts/FrontEndScripts.sbn
size    107402
sha256  CC99AC87916CDF04D8E912D3A90C6A895EEAD8F9B3D7D6168873CA31183D04B1
member  leaderboards, 0x7494..0xA400
```

`0x7494` 和 `0xA400` 都以 `smosbinB` 头开始，后者是下一个 member；
`0x7494..0xA400` 内包含 `leaderboards.smos` 路径标记。

`leaderboards` 内的警告分支从 `0x87BB` 开始：

```text
02 6F259849 02 424B961F 3C 02 CA0A0936 02 8E476B16
```

`8E476B16` 在 SBN 中只有两个位置：`0x87CC` 和 `0x98B6`。前者与本次分类页
警告的静态顺序一致，后者是同一 `leaderboards` member 内的后续分支。未做
guest PC trace，因此第二处只能记录为同文案的另一分支，不能据此扩大补丁范围。

`XShowMessageBoxUIEx` 不是此警告的来源。它的唯一生成调用位于
`ds_ignition_recomp.13.cpp:1958`，与本弹窗资源 key 没有对应关系。

## 精确门禁链

### 1. 标题脚本与 native 资格判断

```text
FrontEndScripts.sbn::leaderboards
  warning branch at 0x87BB -> title CA0A0936 + text 8E476B16
  native xrefs:
    ds_ignition_recomp.15.cpp:36036 -> sub_824BBB68
    ds_ignition_recomp.19.cpp:35632 -> sub_824BBB68

sub_824BBB68(user0)
  per-user sign-in slot == 2 ?
    no  -> return 0
    yes -> privilege 252
             success + out != 0 -> return 1
             otherwise -> privilege 251
                           success + out != 0 -> return 1
                           otherwise -> return 0
```

当前 slot 值来自 `XamUserGetSigninState(0)`，基线为 `1`，所以在
`sub_824BBB68` 的第一项就失败，不会进入 privilege 调用。

### 2. 另一层 sign-in wrapper

`ds_ignition_recomp.21.cpp:1858` 的 `sub_8214CA80` 也会查询
`XamUserGetSigninState`：

```text
XamUserGetSigninState(user)
  == 1 -> return 0x4DD (ERROR_NOT_LOGGED_ON), out_value = 0
  == 2 -> XamUserCheckPrivilege(user, mask, &out)
```

因此强制把 user 0 的有效 sign-in state 提到 `2` 后，下一层会真正落到
`XamUserCheckPrivilege`。基线 SDK 的实现固定写 `out_value = 0`，第二个门禁
仍会阻断。

### 3. privilege 的真实语义

游戏调用：

```text
XamUserCheckPrivilege(user0, 252, &out)  // first
XamUserCheckPrivilege(user0, 251, &out)  // fallback
```

它们不是排行榜专用权限：

```text
252  XPRIVILEGE_COMMUNICATIONS
251  XPRIVILEGE_COMMUNICATIONS_FRIENDS_ONLY
```

标题把这两个通信权限当作通用 online account capability 探测。最小测试覆盖
应只允许 user 0 的 `252` 和 `251`，不得把所有 privilege mask 全局改成 1。

### 4. API surface

| 目标 | 标题导入 | 基线结果 | 对当前警告的作用 |
|---|---:|---:|---|
| `XamUserGetSigninState` | 是，thunk `0x824E30CC` | `1` | 当前首要阻断点 |
| `XamUserCheckPrivilege` | 是，thunk `0x824E30EC` | out `0` | state 2 后的第二阻断点 |
| `XamUserGetSigninInfo` | 否 | `1` | 一致性补丁可改，但不是本次必需 |
| `XamUserGetXUID` | 是，thunk `0x824E312C` | `B13EBABEBABEBABE` | 不伪造、不修改 |
| `XamUserIsOnlineEnabled` | 否 | SDK 返回 `1` | 与警告无直接关系 |
| `XamUserGetMembershipTier` | 否 | SDK 返回 `6` | 与警告无直接关系 |

这解释了两个容易误判的现象：

1. SDK 的 `IsOnlineEnabled` 已经为 `1`，但标题不导入它，不能解除警告。
2. `projects/ds_ignition/xam_profile_compat` 当前明确为 offline：
   `IsOnlineEnabled=false`、`IsLiveEnabled=false`、`MembershipTier=0`，
   但它没有被链接进基线标题。单独改这个类不会影响基线 APK。

## 排行榜请求顺序

sign-in gate 在低层 stats 请求之前：

```text
category selection
  -> online eligibility check
       state != 2 / privilege false
       -> SBN warning 8E476B16
       -> return before stats request
```

只有资格判断通过后才会出现请求状态机：

```text
sub_824706B8
  -> sub_824B69A0
     -> sub_824B37F8
```

随后有两条替代分支，不是同一次读取中依次调用两个 API：

### XUserReadStats message 分支

```text
sub_824B6C90
  -> sub_8214CB10
     -> XMsgStartIORequest(app=251/0xFB,
                           message=0x000B0021,
                           buffer_size=28)
     -> xgi_app.cpp XUserReadStats handler
     -> 当前只解析和记录日志，不填充结果
```

### Stats enumerator 分支

```text
sub_824B6DD0
  -> sub_824B6D18
     pivot != 0:
       sub_8214CC48 -> XamUserCreateStatsEnumerator(by_rank=0)
     pivot == 0:
       sub_8214CBE8 -> XamUserCreateStatsEnumerator(by_rank=1)
     -> sub_8214C7D0
        -> XamEnumerate
```

当前 SDK 的 `XamUserCreateStatsEnumerator_entry` 只生成空的 view headers，
没有 rows。即使测试补丁让 warning 消失，也不能据此声称排行榜已可读取。

## 额外 online identity predicate

另有独立链路：

```text
sub_82437DC0
  -> sub_824BBC20
```

`sub_824BBC20` 除了要求 sign-in slot 为 `2`，还读取一个 16-bit
online identity/profile 字段，并以如下位型返回 `true`：

```text
(field & 0x000F) == 0x9
(field & 0x00C0) != 0
```

合成 XUID 是 `0xB13EBABEBABEBABE`，其 leading word `0xB13E`：

```text
0xB13E & 0x000F = 0x000E
0xB13E & 0x00C0 = 0x0000
```

因此 `sub_824BBC20` 对当前合成值返回 `false`，但这不等于 stats 请求必然被
该函数阻断。调用方的极性必须单独解释，不能把 predicate 的返回值直接写成
“拒绝”。

`sub_824B69A0` 另有同一个字段的独立检查，语义已经确认是**拒绝标记**：

```text
if ((field & 0x000F) == 0x9) && ((field & 0x00C0) != 0):
    state+72 = 6       # reject
else:
    continue           # B13E follows this path
```

对应原始字节：

```text
0x824B6A1C: A1 64 00 10   lhz r11,16(r4)
0x824B6B20: 39 60 00 06   li r11,6
            91 63 00 48   stw r11,72(r3)
```

所以 `B13E...` 不满足该拒绝标记；不能据此声称它需要被替换成
`C009...` 或任何其他“真实格式”XUID。当前没有 guest PC trace，尚不能
证明 title 实际停在哪一个请求状态；下一层最可疑的是选中记录指针数组为空，
以及 `state+72` / `state+800` 的请求状态条件，而不是 leading XUID 前缀。

数据流强烈指向该字段来自本地 profile/XUID 记录，但在缺少 guest
PC/断点证据前仍保留为高可信假设。不能为了越过它伪造真实格式的账号、
证书或 token。

## 最小 test-only 补丁方案

### 两个门禁

必须同时满足：

```text
compile: HLEIG_XAM_OBSERVE_TEST_ONLY=ON
runtime: HLEIG_XAM_PROFILE_ONLINE=1
```

接受值按现有 observe 约定可支持 `1`、`true`、`TRUE`。Android 若无法可靠向
app 注入环境变量，可使用现有测试运行时的 transport alias：

```text
debug.hleig.xam_profile_online=1
```

这只是环境请求的 Android 承载方式，不增加第三个语义门禁。

### 实际生效的 patch point

隔离 SDK 副本中的最小有效修改：

| 文件 | 函数 | 基线行 | 测试行为 |
|---|---|---:|---|
| `src/xam/xam_user.cpp` | `XamUserGetSigninState_entry` | 69-78 | user 0、native `1`、门禁开启、合成 XUID -> 有效 `2` |
| `src/xam/xam_user.cpp` | `XamUserGetSigninInfo_entry` | 90-106 | 同一有效 state 写入 info；本次 warning 非必需 |
| `src/xam/xam_user.cpp` | `XamUserCheckPrivilege_entry` | 329-343 | user 0、native out `0`、mask `251/252` -> 有效 `1` |

必须收紧为：

```text
user_index == 0
native state == 1
XUID == 0xB13EBABEBABEBABE
native privilege output == 0
mask == 251 or 252
compile macro and runtime env both enabled
```

任一条不满足就保持 native 输出。不要改：

```text
XUID
gamertag
profile type
membership tier
真实账号字段
certificate/token
其他 privilege mask
```

现有 isolated observe patch 已包含相近 hunk，可作为实现参考，但本次没有把它
应用到工作区 SDK：

```text
patches/rexglue-android-xam-observe.patch:2051-2058  runtime request
patches/rexglue-android-xam-observe.patch:2202-2255  fail-closed gate helpers
patches/rexglue-android-xam-observe.patch:2374-2411  XAM entry-point hunks
```

该 patch 的完整 helper 还依赖 observer 可用性；若要求严格只有上述两个门禁，
应把 helper 缩减为 compile guard + 一次性读取 runtime env，observer 仅作可选记录。

### `xam_profile_compat` 的镜像建议

若未来把这个模型链接进 XAM provider，可同步修改：

```text
projects/ds_ignition/xam_profile_compat/include/ds_xam_profile_compat/xam_profile_compat.h:151-153
projects/ds_ignition/xam_profile_compat/src/xam_profile_compat.cpp:88-118
```

在相同两个门禁下，对 user 0 的 ready synthetic profile 返回
`kSignedInToLive` 和 online/LIVE true。membership 仍保持 `0`，因为当前调用链
没有证明 membership tier 是必需项。

这项模型修改本身不能清除基线 warning；真正生效点仍是 SDK 的 XAM entrypoint。

## 状态覆盖

| 状态 | 含义 | 处理 |
|---:|---|---|
| `0` | NotSignedIn | 保持阻断 |
| `1` | SignedInLocally | 当前基线；LIVE leaderboard 阻断 |
| `2` | SignedInToLive | 标题期望值；仍需 privilege 251/252 |
| `3` | 非标准/未知 | 不要发明或返回 |

“reconnecting”不是 Xbox sign-in enum 的值。若未来模拟重连，应保持 identity
sign-in 稳定为 `2`，在独立的 session/connectivity 状态上短暂拒绝网络操作，
不要在排行榜页面内反复切换 `2 -> 1 -> 2`，否则会触发 UI 状态振荡和重复弹窗。

## 风险和验收

主要风险：

1. state 2 会让标题所有 LIVE 路径认为在线，不只影响 Leaderboards。
2. `251/252` 实际是通信权限，其他 UI 也可能观察到覆盖。
3. `sub_824BBC20` / `sub_824B69A0` 的 identity 字段极性尚未经过 guest
   PC trace；不能把 `B13E...` 直接判为被身份格式拒绝。
4. `XUserReadStats` 当前是 log-only stub。
5. stats enumerator 当前没有 rows。

因此验收必须分两层：

```text
gate:
  native sign-in 1 -> effective 2
  native privilege 0 -> effective 1 for 251/252
  popup 8E476B16不再出现

data:
  看到 app 0xFB/message 0x000B0021 或 enumerator 分支
  看到 CreateStatsEnumerator -> XamEnumerate
  标题消费非空 rank/gamertag/time 数据
```

“警告消失”不能单独作为排行榜成功标准。

## 复验

```powershell
python tools/test_verify_xam_online_gate_re.py -v
python tools/verify_xam_online_gate_re.py
python -m json.tool analysis/xam_online_gate_re_20261121.json > $null
git diff --check
git status --short
```

机器可读结果：

```text
analysis/xam_online_gate_re_20261121.json
```
