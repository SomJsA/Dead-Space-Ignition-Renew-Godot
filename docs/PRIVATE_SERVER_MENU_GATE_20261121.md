# 排行榜菜单与 LIVE 门禁实测（2026-11-21）

## 结果

基线 Android APK 可以稳定进入排行榜分类页，但选择
`Leaderboards - Trace Route` 后，标题弹出：

```text
Leaderboards cannot be retrieved because you are not signed in to Xbox LIVE.
You must be connected to Xbox LIVE in order to post to the Leaderboards.
```

这是标题的在线资格门禁，不是画面异常。当前合成 profile 只满足本地登录，
没有报告 LIVE 在线状态，因此请求在 `XUserReadStats` /
`XamUserCreateStatsEnumerator` 结果消费前就被阻断。

后续测试构建必须先通过一个隔离、默认关闭的 XAM online/privilege gate，
才能验证非空 `XamEnumerate` 结果和排行榜 UI。不得伪造真实账号、证书或
生产 LIVE 服务。

## 实测环境

| 项目 | 值 |
| --- | --- |
| 设备 | `dc6ffe9`，Adreno 610 平板 |
| 显示器 | `1920x1200` |
| 电量 / 温度 | `100%` / 约 `23C` |
| 应用 | `com.hleig.xbox360`，version `0.2-android-launcher` |
| 已安装 APK SHA-256 | `2879A9AD7FFA97072BCB3BCED5E7B0AC3EAA62A6D7CDA5F3F6704587FAA26587` |
| 本地基线归档 | `artifacts/xam-observe-20261121/installed-before.apk` |
| `vt3_save.bin` SHA-256 | `5ECE30F9A16D35FEF3DEB7EC27F02BE72D612E50A64741FA9B0455A4D66C8C76` |
| `SaveGame.header` SHA-256 | `5DB241A94D1E01A12D505F7205C613C688F3F5EBBD78D4A5F62A0726B6C2B07A` |

测试前后两份存档哈希一致。结束后应用进程退出，屏幕为
`mScreenState=OFF`。

## 可复现路径

1. 唤醒设备，启动 `com.hleig.xbox360/.LauncherActivity`。
2. 点击启动游戏。
3. 等待 EA 标志、标题标志和自动存档提示。
4. 在主菜单选择 `Leaderboards`。
5. 在分类页选择 `Trace Route`。
6. 观察在线资格警告。

调试输入使用现有广播：

```powershell
adb -s dc6ffe9 shell am broadcast `
  -a com.hleig.xbox360.DEBUG_INPUT `
  -p com.hleig.xbox360 `
  --es key A `
  --el hold_ms 1000
```

十字键对应 `DPAD_UP`、`DPAD_DOWN`、`DPAD_LEFT`、`DPAD_RIGHT`。

## 画面证据

| 阶段 | 截图 | 判断 |
| --- | --- | --- |
| 启动器 | `menu-probe/00-launcher.png` | 正常 |
| 启动后早期黑屏 | `menu-probe/01-after-start-10s.png` | 过渡，`guest none` |
| 启动中段黑屏 | `menu-probe/02-after-start-40s.png` | 过渡，`guest ok/2` |
| EA 标志 | `menu-probe/03-after-start-55s-small.jpg` | 正常过渡画面 |
| 标题标志 | `menu-probe/05-after-60s-small.jpg` | 正常 |
| 自动存档提示 | `menu-probe/06-menu-20s-small.jpg` | 正常模态框 |
| 主菜单 | `menu-probe/07-menu-15s-small.jpg` | 正常 |
| 排行榜分类 | `menu-probe/08-leaderboards-12s-small.jpg` | 正常 |
| LIVE 门禁警告 | `menu-probe/09-trace-leaderboard-12s-small.jpg` | 功能性阻断 |

证据目录：

```text
artifacts/xam-observe-20261121/menu-probe/
```

由于该基线在 Adreno 610 上仅约 `2.6 FPS`，启动动画和转场明显变慢。
短时黑屏不能单独判为故障；必须等待后续有效画面、日志或状态事件，并使用
`generic` 门禁而不是对整个启动阶段套用稳定玩法门禁。

## 对私服接入的影响

- 仅接入 `XMsgStartIORequest` 和 `XamEnumerate` observer 不足以让标题发出
  可消费的排行榜读取。
- 必须同时验证本地 profile 状态、LIVE 在线资格和所需 privilege。
- 成功判据必须是：警告消失、请求被捕获、`XamEnumerate` 返回结构完整、
  标题显示提交的 rank/gamertag/time，并且菜单、转场和存档无异常。
- `wire_valid=false` 继续保持，直到上述真实消费证据成立。
