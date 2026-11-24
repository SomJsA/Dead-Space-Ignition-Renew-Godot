# Dead Space Ignition 排行榜结果消费者逆向复核

日期：2026-11-21

范围：只读检查 `generated/default`、游戏资源、测试用 XAM 适配层和独立
XLiveLessness 头文件。本任务没有修改生成代码、`game/`、默认 SDK 或现有
candidate 编码器，也没有连接 Xbox LIVE、伪造证书/账号或运行真实设备。

## 结论摘要

1. 标题对 `XamEnumerate` / `XUserReadStats` 结果的实际消费者使用：
   - results header `8` 字节；
   - view header `16` 字节；
   - row stride `48` 字节；
   - column stride `24` 字节。
2. `sub_8214CB10` 中的 `52 * rows + 28 * columns * rows` 确实是标题声明的
   容量算术，但标题中唯一可见的字段消费者并不按 52/28 解码。不能把该算术
   继续当作已验证的 wire field layout。
3. 现有 `52/28` candidate 编码器的 row `+12`、column `+0/+4/+8`、
   `+48/+24` tail 和两条 stride 均与标题消费者不符。继续默认关闭
   `wire_valid=false` 是正确的。
4. `row+24` 是 16 字节、NUL 结尾的单字节字符槽。标题按 `char[]` 原样复制，
   并按逐字节字符串比较，因此不是 UTF-16LE。当前证据不能区分 UTF-8、
   ASCII 子集或其它 8-bit 代码页，不能把“UTF-8”写成已确认。
5. 内部 selector `0..51` 到模板索引、再到 view id 的映射已经解出。
   模板 index `51` 直接是 view `64`，列为 `(1, 2)`。
6. 四个 UI 分类的脚本声明顺序是 Ignition、Trace Route、System Override、
   Hardware Crack，但它们各自对应哪个 selector/view 仍没有直接证据。
   必须通过运行时 capture 建立，不能猜。

证据等级：

- A：标题自身消费者语义、独立结构头或镜像数据三者互相印证。
- B：静态代码或资源直接给出，但没有第二条独立实现。
- C：合理推断，尚缺 producer 字节或运行时观察。
- D：未确认。

## 结果对象布局

### Results header

证据等级 A。

```text
+0  u32 view_count
+4  u32 guest pointer to pViews
size 8
```

`sub_824B7060` 从结果缓冲区 `manager+0x468` 的 `+4` 读取 `pViews`：
`projects/ds_ignition/generated/default/ds_ignition_recomp.18.cpp:31461-31467`。
独立头文件把它声明为 `dwNumViews + pViews`：
`_tmp_xlln_20261115/xlivelessness/xlive/xdefs.hpp:2638-2642`。

### View header

证据等级 A。

```text
+0  u32 view id
+4  u32 total_view_rows
+8  u32 returned_rows
+12 u32 guest pointer to pRows
size 16
```

`sub_824B7138` 明确读取：

- `view+4` 存入 manager `+32`；
- `view+8` 作为返回行数；
- `view+12` 作为 `pRows`；

见 `ds_ignition_recomp.25.cpp:33886-33900`。同一函数在
`:33911-33929` 从 `pRows` 取行并调用解析器。
独立头文件见 `xdefs.hpp:2630-2636`。

### Row

证据等级 A。消费者确定的 48 字节布局：

```text
+0   u64 XUID
+8   u32 rank
+12  4 bytes alignment padding
+16  i64 rating
+24  char gamertag[16], NUL-terminated
+40  u32 column_count
+44  u32 guest pointer to pColumns
+48  end, no tail field
```

关键证据在 `sub_824B77D0`：

- `ds_ignition_recomp.2.cpp:33548-33561` 读取 `row+8` 为 rank；
- `:33562-33565` 读取 `row+16` 为 64-bit rating；
- `:33554-33568` 从 `row+24` 原样复制 16 字节；
- `:33577-33580` 读取 `row+0` 为 XUID；
- `:33583-33588` 读取 `row+40` 为列数；
- `:33590-33593` 读取 `row+44` 为列数组 guest pointer；
- `:33623-33628` 的列循环按 24 字节步进。

同一解析器被三条结果路径调用，且调用者的 raw row 指针按 48 字节递增：

- `sub_824B7060`：`ds_ignition_recomp.18.cpp:31480-31511`；
- `sub_824B7138`：`ds_ignition_recomp.25.cpp:33911-33949`；
- `sub_824B80B0`：`ds_ignition_recomp.36.cpp:33092-33123`。

独立 XLiveLessness 结构把 `XUID + DWORD + LONGLONG + char[16] +
DWORD + pointer` 放在同一顺序：
`xdefs.hpp:2620-2628`。当前基线 SDK 也显式使用 row size 48：
`_tmp_rexglue_sdk_combo_20261118/src/xam/xam_user.cpp:634-641`。

`row+12` 没有消费者读取。它是为 `i64 rating` 做 8 字节对齐的 4 字节空洞，
不是 candidate 所称的 `reserved_flags`。即使 producer 偶然写入非零值，标题
也不会在该路径解释它。

### Column

证据等级 A。消费者确定的 24 字节布局：

```text
+0   u16 column id
+2   6 bytes padding
+8   u8 value_type
+9   7 bytes padding
+16  8-byte XUSER_DATA union/raw value bits
+24  end, no tail field
```

`sub_824B77D0` 的证据：

- `ds_ignition_recomp.2.cpp:33600-33609` 用 `lhz` 读取 16-bit column id；
- `:33594-33599` 用 `lbz` 读取 `column+8` 的 value type；
- `:33610-33621` 按 type 把 `column+16` 解释为 double 或 32-bit value；
- `:33627-33628` 按 24 字节访问下一列。

独立头文件中的 `XUSER_STATS_COLUMN = u16 + XUSER_DATA`，而
`XUSER_DATA = u8 type + padding + union`：
`xdefs.hpp:2614-2618`、`xdefs.hpp:2192-2214`。
这也解释了 `+8` 是 type、`+16` 是 union value，而不是 candidate 的
`+8 reserved`。

value type 常量见 `xdefs.hpp:904-911`：

```text
1 = INT32
2 = INT64
3 = DOUBLE
4 = UNICODE
5 = FLOAT
6 = BINARY
7 = DATETIME
0xFF = NULL
```

当前 rank 视图把 `column 1` 的 `+16` 按 32-bit 读取，但写到 UI 槽 `+56`
的只有最低字节；`column 2` 按 double 读取。列 1 的业务语义仍未确认，
列 2 与 `ArcadeInfo.xml:16` 的
`view=64, column=2, type=Double, sort=Ascending` 一致。

### 52/28 算术为什么不等于字段 ABI

`sub_8214CB10` 确实计算：

```text
8 + 16 * views + 52 * rows + 28 * columns * rows
```

见 `ds_ignition_recomp.23.cpp:1806-1836`。但是这个函数只把结果写回 capacity
指针，随后发出 28 字节 `XUserReadStats` 消息；它并不解析任何 row/column 字段。
真正解析结果的是 `sub_824B77D0` 及其多路径消费者，后者的 stride 是 48/24。

因此当前可支持的结论是：

- 52/28 是标题调用点声明的容量/空间算术，证据等级 A；
- 52/28 是实际连续记录 stride，证据等级 D；
- 48/24 是标题 consumer 要求的记录 stride，证据等级 A；
- 为什么 capacity 算术比 consumer 记录多出每行 4 字节、每列 4 字节，仍未被
  运行时字节解释。可能是保守空间计算、系统附加记账或未观测字段，但 consumer
  不使用 `row+48` 或 `column+24`，所以编码时不能自行补这两个 tail。

标题有三条结果对象路径，不能混为同一个 buffer：

| 路径 | 结果 buffer | capacity | overlapped | selected spec |
| --- | --- | ---: | --- | --- |
| 主枚举 | `manager+0x468` | 2664 | `manager+0x44C` | `manager+0xED0` |
| 枚举/read variant | `object+0x280` | 1096 | `object+0x6C8` | `object+0x170` |
| 大 read | `object+0x2300` | 19600 | `object+0x22E4` | `object+0x6F90` |

主路径证据：`ds_ignition_recomp.23.cpp:31752-31776`、
`ds_ignition_recomp.11.cpp:33047-33059`。
1096 路径证据：`ds_ignition_recomp.17.cpp:32395-32417`。
19600 路径证据：`ds_ignition_recomp.36.cpp:32934-32959`。
1096 路径的消费者 `sub_824B78F8` 从 `object+0x280` 取 header/pRows，
按 48 字节取行并调用 `sub_824B77D0`：
`ds_ignition_recomp.34.cpp:33498-33565`。
19600 路径也在 `ds_ignition_recomp.36.cpp:33092-33123` 调用同一解析器。
三条路径最终都使用相同的 48/24 字段消费者。

## Gamertag 编码

证据等级：

- `char[16]` 槽和 NUL 语义：A；
- 单字节而不是 UTF-16LE：A；
- UTF-8：D；
- 其它 8-bit 代码页与 UTF-8 的最终区分：D。

证据链：

1. `sub_824B77D0` 从 `row+24` 原样复制最多 16 字节，并强制 UI 槽
   `+39 = 0`：`ds_ignition_recomp.2.cpp:33554-33574`。
2. 原始复制函数 `sub_82351F28` 逐字节复制，遇到 0 停止并清零剩余目标：
   `ds_ignition_recomp.42.cpp:19205-19246`。它不是 UTF-8/UTF-16 转码器。
3. 独立头文件把该字段声明为 `char szGamertag[16]`，不是
   `wchar_t[16]`：`xdefs.hpp:864-865`、`xdefs.hpp:2620-2628`。
4. `sub_8248E970` 在 80 字节 UI 行槽的 `+24` 处逐字节比较字符串，直到 0：
   `ds_ignition_recomp.24.cpp:33207-33255`。这排除了 UTF-16LE。
5. 排行榜读取/渲染路径没有调用 `XamUserGetName`。唯一的标题调用位于本地用户
   名称初始化 `sub_824BB830`：`ds_ignition_recomp.16.cpp:32375-32412`，
   不在 `sub_824B77D0` 消费链中。

建议实现仍使用 ASCII 安全子集或保留已有 bytes，最多 15 字节加 NUL。
若无 capture，不要宣称非 ASCII UTF-8 已兼容。最小区分实验应分别注入：

```text
ASCII:    41 42 43 00 ...
UTF-16LE: 41 00 42 00 43 00 00 00 ...
UTF-8:    E4 B8 AD 00 ...
```

观察 UI 实际显示文本、字符宽度和是否存在跨字节 NUL 截断。

## 从选择器到 view 的映射

### 已确认的调用链

```text
leaderboards.smos native callbacks
  0x824CC180  -> 0x8248E740 -> selected 136-byte spec/descriptor
  0x824CC3A8  -> 0x8248EFC8
                -> 0x8248E268(selector)
                -> 0x82470908
                -> 0x824B69A0

0x824B69A0
  writes manager state and selected request fields
  manager+0x4C, +0x50, +0x54

0x824B6DD0
  manager+0x15 = template-table selector
  manager+0x18 = entry index
  manager+0xED0 = selected 136-byte spec
  -> 0x824B6D18
  -> XamUserCreateStatsEnumerator
  -> XamEnumerate
```

精确位置：

- callback `0x824CC180`：`ds_ignition_recomp.66.cpp:32967-32993`；
- callback `0x824CC3A8`：`ds_ignition_recomp.48.cpp:33774-34218`；
- `0x8248E740`：`ds_ignition_recomp.46.cpp:31483-31595`；
- `0x8248EFC8`：`ds_ignition_recomp.18.cpp:29838-29991`；
- selector 映射 `0x8248E268`：`ds_ignition_recomp.11.cpp:31199-31580`；
- `0x824B69A0`：`ds_ignition_recomp.50.cpp:33346-33541`；
- `0x824B6DD0`：`ds_ignition_recomp.58.cpp:33532-33571`；
- `0x824B6D18`：`ds_ignition_recomp.11.cpp:32988-33090`。

`sub_824B6D18` 的两条枚举模式：

```text
input != 0:
  by_rank = 0
  pivot = input u64

input == 0:
  by_rank = 1
  pivot = (manager+0x10) u32 + 1
```

见 `ds_ignition_recomp.11.cpp:33011-33035`。

### by_rank、pivot、XUID 和 write path 边界

`XUserCreateStatsEnumerator` 的 guest 参数顺序是：

```text
title_id, by_rank, pivot_u64, row_count,
spec_count, specs_ptr, size_out, handle_out
```

独立实现签名见
`_tmp_rexglue_sdk_combo_20261118/src/xam/xam_user.cpp:645-648`。
主枚举路径的 pivot/by_rank 选择见
`ds_ignition_recomp.11.cpp:33011-33035`；`XamEnumerate` 参数清理见
`ds_ignition_recomp.23.cpp:1775-1788`。

XUID 有两个来源：

- `XUserReadStats` 主 read 路径把 `manager+0x29` 当 count，把
  `manager+0x3E8` 当 XUID array：`ds_ignition_recomp.23.cpp:31756-31768`；
- enumerate 返回行再从 row `+0` 读取 XUID，见上面的行 ABI。

`sub_824B63F8` 位于 score-write 边界，不是结果消费者。它把选中 view 写到
manager `+0x334`、`+0x338`、`+0x33C`，并把 column 1/2 转成 48-byte
write columns：`ds_ignition_recomp.31.cpp:32431-32674`。
不能把该 48-byte write-column 和 enumerate result 的 24-byte column 混用。

生成代码中没有名为 `arctype` 的独立 symbol 或明显 request 字段：

- 若 `arctype` 指 ArcadeInfo value type，则 view64 column2 的 `Double`
  已由 XML 与 type value `3` 的 double 分支互相印证；
- 若 `arctype` 指四个游戏分类，则仍属于未确认的 category 映射；
- column 1 的 type/语义仍需 capture 才能确定。

### view 模板表修正

旧文档只看到了每个数组前 8 项，因此把表描述成“8 个 view 13..20”。镜像数据
实际是 6 个指针，每个指向 **52** 条、stride 136 的模板，span 为 7072 字节：

```text
0x8252D6C8:
  0x820D9148
  0x820DACE8
  0x820DC888
  0x820DE428
  0x820DFFC8
  0x820E1B68
```

生成代码中的 master-table 选择见
`ds_ignition_recomp.50.cpp:33485-33517`。
六个 7072-byte 数组的 SHA-256 全部相同：

```text
5d91e0c7d31a4234a9bcf4bc602cc8f081b9a74b2702a24e820982bc4da35786
```

记录 index `0..50` 的 view id 是 `13..63`；index `51` 的 view id 是 `64`。
只有两个记录带非空列：

```text
index 3,  view 16, columns (1)
index 51, view 64, columns (1, 2)
```

因此 `ArcadeInfo view=64` 不是映射到 view `13..20`，而是直接对应模板 index
`51`。`column=2, Double, Ascending` 对应第二条列。`column 1` 的业务含义仍未解。

### selector `0..51` -> view id

`sub_8248E268` 把 selector 映射到模板 index。结合上表可得到：

```text
selector : view
0  : 16   1  : 17   2  : 18   3  : 19   4  : 20   5  : 13
6  : 49   7  : 50   8  : 51   9  : 52   10 : 53   11 : 54
12 : 55   13 : 56   14 : 57   15 : 58   16 : 59   17 : 60
18 : 61   19 : 62   20 : 15   21 : 21   22 : 22   23 : 23
24 : 24   25 : 25   26 : 26   27 : 27   28 : 28   29 : 29
30 : 30   31 : 31   32 : 32   33 : 33   34 : 34   35 : 14
36 : 35   37 : 36   38 : 37   39 : 38   40 : 39   41 : 40
42 : 41   43 : 42   44 : 43   45 : 44   46 : 45   47 : 46
48 : 47   49 : 48   50 : 63   51 : 64
```

该表的证据等级为 A。selector 的输入来自
`ds_ignition_recomp.18.cpp:29894-29908`，view template 的选择和
`136` stride 见 `ds_ignition_recomp.50.cpp:33504-33524`。

## 四个 UI 分类

`game/unpacked/scripts/FrontEndScripts.sbn` 在 `0x82D4` 起按以下顺序放置四个
文本 key：

```text
0x82D4  6356F876  Leaderboards - Ignition
0x82D9  355CEE28  Leaderboards - Trace Route
0x82DE  DB94D804  Leaderboards - System Override
0x82E3  5502B2D8  Leaderboards - Hardware Crack
```

紧随的字符串前缀表在 `0x8310` 起按相同顺序：

```text
0x8310 STR_IGN_
0x831A STR_TR_
0x8323 STR_SO_
0x832C STR_HC_
```

脚本中 `\GAME_MODE` 位于 `0x8676`，`\LEADERBOARD` 位于 `0x869A`。这些证据能
确认四个 category 的声明顺序，但没有把每个 category 的 `GAME_MODE` 数值绑定到
`sub_8248E268` 的 selector。旧文档中的“Hardware Crack 在 System Override 前”
只是文本资源枚举列表，不是脚本选择顺序。

因此分类映射当前状态：

| UI category | script order | selector | view |
| --- | ---: | --- | --- |
| Ignition | 0 | 未确认 | 未确认 |
| Trace Route | 1 | 未确认 | 未确认 |
| System Override | 2 | 未确认 | 未确认 |
| Hardware Crack | 3 | 未确认 | 未确认 |

不能据此把四个分类硬编码为 selector `0..3` 或 view `16..19`。

## 最小安全运行时 capture

目标是证明 producer 真实写入的连续 bytes、writer/reader stride 和 UI 消费，
同时不冒充 Xbox LIVE。使用隔离的 test-only SDK checkout，observation-only hook，
编译期和运行时双重 guard；默认 SDK 路径保持原样。只使用合成本地 XUID/名字，
不导入真实凭据、证书或 token。

### 需要触发的请求

首选主枚举路径，并要求至少 **2 个非空 row、2 个 column**，以便一次区分
48/24 与 52/28。若自然离线数据为空，再在隔离测试 XAM provider 中返回固定
synthetic fixture；这属于 consumer capture，不是 LIVE 成功。

抓取并记录：

1. `XUserCreateStatsEnumerator`
   - title id；
   - `by_rank`；
   - `pivot`；
   - row count；
   - spec count；
   - spec pointer；
   - size-out pointer/value；
   - handle-out。
2. `XamEnumerate`
   - handle；
   - flags；
   - result buffer guest pointer；
   - buffer length 2664；
   - items-returned pointer；
   - overlapped pointer；
   - native return。`997` 只表示 pending。
3. completion
   - final result；
   - bytes/items 返回；
   - `XOVERLAPPED` guest 0x1C 字节。
4. 若通过 score write 生成 fixture，再抓 `XMsgStartIORequest(0xB0025)`
   的 24 字节 request 和 136-byte write spec；它不是 read-result ABI 的替代证据。

### 必须 dump 的 guest ranges

主 2664-byte 路径：

```text
manager = *(u32*)0x8267CA60

[manager+0x468, +2664)       full result buffer
[manager+0x44C, +0x1C)       XOVERLAPPED
[manager+0xED0, +136)        selected stats spec
[manager+0x3E8, count*8)     XUID array
```

在 completion 成功后、`sub_824B77D0` 执行前 dump。随后按以下 guest pointers
做有界二次 dump，并拒绝越过 result buffer 的指针：

```text
header.pViews
view.pRows
each row.pColumns
```

其它路径只在日志确认命中时抓：

```text
[object+0x280, +1096)
[object+0x6C8, +0x1C)
[object+0x170, +136)

[object+0x2300, +19600)
[object+0x22E4, +0x1C)
[object+0x6F90, +136)
```

### 断点/日志判据

建议记录而不是修改状态：

```text
0x8248E268   selector in r4 -> template index in r3
0x824B69A0   request selection; manager+0x4C/+0x50/+0x54
0x824B6DD0   manager+0x15, manager+0x18, manager+0xED0
0x824B6D18   by_rank/pivot choice, enumerator capacity, handle
0x8214C7D0   XamEnumerate flags/buffer/length/overlapped
0x824B7060   read completion, pViews/pRows
0x824B7138   enumerate completion, total/returned/pRows
0x824B77D0   parser entry: r4=raw row, r3=80-byte UI slot
```

在 `0x824B77D0` 内核对首次源读取：

```text
+0 XUID, +8 rank, +16 rating, +24 char[16],
+40 column count, +44 column pointer

column +0 u16 id, +8 u8 type, +16 value bits
next column +24
```

在 `0x824B7138` 或 `0x824B80B0` 的 row-loop 中核对 raw row 指针每次 `+48`。
这比只检查结果结构更关键，因为它直接证明当前 consumer 的遍历 stride。

### 空成功与真实非空

以下条件必须同时记录：

| 判定 | 必要条件 |
| --- | --- |
| call accepted | native `997` 或同步成功，且 completion final result 为成功 |
| empty success | view id 正确、total/returned 为 0、UI 没有伪造行 |
| real non-empty | returned > 0、`pRows` 和每行 `pColumns` 在 buffer 内、row XUID/count 合理、value type 与 view64 column 2 double 一致、UI 出现对应行 |
| not enough | 仅 997、仅 success log、仅截图、或仅 UI 中残留旧文本 |

空成功不能通过塞入 0 行的假 `pRows` 来当非空。非空 capture 应保存原始 bytes、
指针范围、SHA-256 和解析摘要，避免后续会话重复 dump 大 buffer。

### 菜单与分类配对

每个分类分别进入一次 `leaderboards.smos` 菜单并截图：

1. 分类标题；
2. 当前 route/hack 子选择；
3. 查询前后画面；
4. 日志中的 callback、selector、view id、by_rank、pivot、returned rows；
5. 实际可见 rank/gamertag/time。

只有在同一轮 capture 中，分类标题、selector、136-byte spec 和显示的
view/row 全部对齐时，才可更新 category 映射。

### 移动设备安全

若 capture 使用 Android 实机：

- 只在看画面、截图或注入输入时保持亮屏；构建、日志、思考或空闲时立即
  `adb shell input keyevent 223` 熄屏；
- 任务结束前确认屏幕已熄灭；
- 5% 电量或 45 C 时停止高负载 App，低电量不启动游戏；
- 锁屏 5 秒、普通后台 30 秒内结束测试任务，不能永久后台运行。

## 对现有 candidate 编码器的明确修正建议

当前文件：
`private-server/hleig_private/adapter/candidate_results.py:79-95`、
`:353-378`。

不要修改本任务的实现；集成时应按以下差异处理：

| 当前 candidate | consumer 证据 | 修正 |
| --- | --- | --- |
| row stride 52 | 48 | 使用 48 |
| column stride 28 | 24 | 使用 24 |
| row +12 flags | padding | 写 0，不解释为 flags |
| row +48 tail | 不存在 | 删除 |
| column +0 u32 id | u16 id + 6 padding | 写 `>H`，其余送 0 |
| column +4 u32 type | padding | 写 0 |
| column +8 reserved | u8 type | 写 `>B` type |
| column +16 value | 相同 | 保留 |
| column +24 tail | 不存在 | 删除 |
| gamertag UTF-8 声明 | 单字节 char，仅 ASCII 安全 | 保持 15-byte + NUL，非 ASCII 编码待 capture |

尾部布局应改为：

```text
rows[N]                         48 bytes each
columns[row 0][M]               24 bytes each
columns[row 1][M]               24 bytes each
...
```

每个 row 的 `+44` pointer 指向自己的列块。整体 required size 按 consumer
ABI 应为：

```text
8 + 16*views + rows*(48 + columns*24)
```

仍可将标题调用点的 52/28 算术保留为保守 capacity 校验，但不能据此计算
记录地址。

## 仍未确认

1. 真实成功非空 `XamEnumerate` 的 producer bytes 尚未捕获。
2. capacity 算术为何比 consumer stride 多 4/4 字节尚未解释。
3. gamertag 的 UTF-8 与其它 8-bit 代码页仍不能区分。
4. column 1 的业务语义未确认。
5. 四个 UI category 到 selector/view 的映射未确认。
6. Best Time double 的单位仍未确认。
7. 离线自然数据是否会产生非空行仍未验证。

## 可复现检查

输入 hash：

```text
default.xex
  65FBA1740271FE12D72AE5675B88BF333A994A1DB19B9512898DF7C305FAE674

decoded-image.bin
  573D65A90BEFD03795F8629913F4795A6EEA5EDDAC458DEA3703475C306D89BE

FrontEndScripts.sbn
  CC99AC87916CDF04D8E912D3A90C6A895EEAD8F9B3D7D6168873CA31183D04B1

xdefs.hpp
  CE6745F1670049FC1DB1DE8F1FE3791518545CE42F6694FFB969D1A028B5D09E
```

验证命令：

```powershell
python tools/check_leaderboard_consumer_evidence.py --require-image
python -m json.tool analysis/leaderboard_consumer_re_20261121.json > $null
git diff --check
```

机器可读证据见 `analysis/leaderboard_consumer_re_20261121.json`。
