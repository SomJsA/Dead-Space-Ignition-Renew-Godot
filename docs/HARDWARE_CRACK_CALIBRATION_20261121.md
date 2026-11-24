# Hardware Crack Act 13 真机校准与结果门禁

日期：2026-11-21（Asia/Hong_Kong）

## 1. 结论

本轮在 `dc6ffe9` 上只使用冻结基线 APK、正常 Continue 路线和虚拟手柄输入。
没有修改 APK、游戏数据或存档。

真机画面首先纠正了探针位置假设：`(5,4)` 的镜片不在绿色源光束上，四态都
没有改变 `(6,4)` 的屏幕右侧源光束。将同一最小四态探针移到真实命中点
`(7,4)` 后，四个稳定帧都通过 `hardware-crack-board` 门禁，并分别产生不同
的屏幕射向：

| 名义角度 | 输入步骤 | guest update epoch | 实测屏幕射向 | bearing |
| ---: | --- | ---: | --- | ---: |
| 45° | 放置 | 598 | 向上，约北偏西 2° | 268° |
| 135° | 第 1 次 A | 638 | 左下，西南偏西 | 140° |
| 225° | 第 2 次 A | 678 | 右上，约北偏东 24° | 294° |
| 315° | 第 3 次 A | 718 | 左下，约南偏西 18° | 108° |

坐标系为截图像素：`+x` 向右、`+y` 向下，bearing 从 `+x` 顺时针计。该表是
当前相机下的光学映射，不把屏幕方向直接冒充游戏世界坐标。

但冻结基线没有输出 Mirror `+0x30/+0x38/+0x3C/+0x40`、矩阵、cell
type/owner/flags、receiver 或 power。`run-as` 读取 `/proc/<pid>/mem` 被
`Permission denied` 拒绝，因此角度数值与这些字段只能明确记为“基线未暴露”，
不能拿静态偏移充当实测状态。

## 2. 前置与最终校验

开始时目标设备在线且屏幕 OFF，电量 100%，温度约 23.9°C；游戏进程不存在，
前台为 `com.miui.home`。基线 APK 本地与设备哈希均为：

```text
2879A9AD7FFA97072BCB3BCED5E7B0AC3EAA62A6D7CDA5F3F6704587FAA26587
```

存档起始与最终哈希一致：

```text
vt3_save.bin
5ECE30F9A16D35FEF3DEB7EC27F02BE72D612E50A64741FA9B0455A4D66C8C76

SaveGame.header
5DB241A94D1E01A12D505F7205C613C688F3F5EBDD78D4A5F62A0726B6C2B07A
```

最终约 24.6°C、电量 100%，游戏进程为空、前台回到 `com.miui.home`，
`mScreenState=OFF`。机器可读结果见
[`calibration-result.json`](../artifacts/hardware-crack-calibration-20261121/calibration-result.json)
和
[`device-final.json`](../artifacts/hardware-crack-calibration-20261121/device-final.json)。

## 3. 四态探针

第一轮严格从初始光标 `(5,4)` 执行 `A; A; A; A`，每次至少 4 秒并截图。
四个动作都通过稳定棋盘门禁，但光路画面证明该格不在活动光束上。证据在：

- [`action-0-A.jpg`](../artifacts/hardware-crack-calibration-20261121/probe-four-states/action-0-A.jpg)
- [`action-1-A.jpg`](../artifacts/hardware-crack-calibration-20261121/probe-four-states/action-1-A.jpg)
- [`action-2-A.jpg`](../artifacts/hardware-crack-calibration-20261121/probe-four-states/action-2-A.jpg)
- [`action-3-A.jpg`](../artifacts/hardware-crack-calibration-20261121/probe-four-states/action-3-A.jpg)

纠正探针只增加两次 D-pad 移动到真实命中点 `(7,4)`，随后仍只执行
`A; A; A; A`，没有放置第二个部件。每步后板面门禁全部通过，最后另静置
5 秒再取稳定帧。四态总览：

![四态屏幕射向](../artifacts/hardware-crack-calibration-20261121/probe-in-path-four-states/four-states-ray-map.jpg)

像素分析、选中框四角中心与每个峰值在
[`beam-metrics.json`](../artifacts/hardware-crack-calibration-20261121/probe-in-path-four-states/beam-metrics.json)。

## 4. 结果、Retry 与 Fallback

冻结基线没有 `event=state` 日志，因此本轮不能声称观察到 event 26、event 12、
completion caller/revoke 或 State_Restart。旧文档给出的教程光路只覆盖绿色
receiver，且不是完整 Act 13 解法，因此没有继续跑长序列刷关。

只做了一次有界未完成棋盘实验：在 `(7,4)` 留一枚 45° 镜片并等待。一次
`START` 打开的是通用暂停菜单，只有 `Resume Game` 和 `Leaderboards`，
没有 Failure、Restart 或 Retry：

- [`start-popup.jpg`](../artifacts/hardware-crack-calibration-20261121/failure-retry-probe/start-popup.jpg)

随后一次 `B` 后的画面接近全黑，`hardware-crack-board` 门禁失败
（`board_edge_mean=0.666`、`board_color_bins=66`）。按规则立即停止，不把
黑屏或 updates 增长当成功：

- [`return-board.jpg`](../artifacts/hardware-crack-calibration-20261121/failure-retry-probe/return-board.jpg)
- [`frame-gates.jsonl`](../artifacts/hardware-crack-calibration-20261121/failure-retry-probe/frame-gates.jsonl)

因此失败提示、Retry 输入、新 generation/epoch 和重建棋盘均未闭环。

成功校准运行中，Host lease 在棋盘身份尚未就绪时出现过 33 条
`Ticket rejected ... phase=fallback`，之后稳定棋盘正常显示；没有
`completion_revoke`。这是进入棋盘前的 host fallback 证据，不是成功结果。

## 5. 存档与画面门禁

正常四态运行结束时，runner 恢复基线 APK，确认进程退出、屏幕 OFF，且两项
存档哈希不变。Save trace 中能看到 frontend save、manager pump 与 read
事件，但没有真正的 save opcode `0x22`，也没有 payload/header 变化。因此只能
记为“保存读路径/边界出现，未证明持久化进度”。

菜单、影片、下次启动 Continue 和暂停菜单均使用 generic 门禁；稳定棋盘使用
`hardware-crack-board` 门禁。路由中有 1 个短暂的 generic 过渡失败；两轮
校准加载各有 2 个过渡棋盘失败，均在重试后恢复为通过帧。Retry 实验返回时
的黑帧按硬门禁停止，未计入成功或稳定状态。

## 6. 未闭环项

1. Mirror 数值偏移与矩阵没有由冻结基线暴露，也没有取得只读进程内存访问。
2. cell type/owner/flags、receiver active 和 power 未出现在本次基线日志。
3. 没有可验证的 Act 13 完整解，event 26 与真实成功仍未取得。
4. 游戏没有暴露明确 Failure/Retry；State_Restart、新 generation 与重建
   棋盘未观察到。
5. 存档字节未变化，真实保存/继续后的新进度仍未闭环。

综合结论：`(7,4)` 的角度到屏幕方向光学校准已完成；数值字段回读、成功、
显式失败/重试和存档推进仍未闭环。
