# Windows 与 Android 真机联机验收

Windows 与 Android 使用 R39 简中 v3 候选包。两端使用联机兼容版本 8，包含硬件破解固定挡块碰撞、长时间加载、延迟角标宽度和恢复首帧处理的修复。Android 的普通包与取证包均沿用内测签名和包名，可通过 `adb install -r <APK>` 保留应用数据。覆盖安装及单机复测使用普通包，逐帧验收使用取证包。 [R39 普通包和校验文件](../out/multiplayer-lan-prototype/lobby-candidate-r39-zh-v3-v8/README.md) · [R39 安卓取证 APK](../out/multiplayer-lan-prototype/lobby-candidate-r39-zh-v3-v8-audit/Ignition-Xbox360-Android-Online-Test.apk)

解包 R33 自建服务端，按归档里的 `deploy/README.zh-CN.md` 启动。该版本有 300 秒服务端加载窗口，并修复 Windows 并发首次启动时的本地身份锁竞争。两端通过启动器连接同一服务地址。使用 HTTP 内测时，填写两端均可达的 IP 或域名和 TCP 8787。房主先绑定测试数字识别码，再新建房间选择模式和关卡。房客从另一端凭邀请码加入。 [R33 自建服务端 ZIP](../out/multiplayer-lan-prototype/server-package-r33-load-and-identity/HLEIG-Private-Server-Rooms-Test.zip) · [Debian 解包启动验证](../out/multiplayer-lan-prototype/server-package-r33-load-and-identity/packaged-cli-smoke.json)

## 采集同一回合

1. 每局从新的证据目录开始，记录包 SHA-256、Android 型号与 GPU、服务端版本、房间代号和回合号。Windows 从 PowerShell 启动大厅。以绝对路径设置取证文件，文件名每局独立。

   ```powershell
   $env:HLEIG_ROOM_FRAME_AUDIT = 'C:\HLEIG\evidence\trace-route\windows-frames.txt'
   Start-Process -FilePath 'C:\HLEIG\PC\IgnitionLauncher.exe'
   Remove-Item Env:HLEIG_ROOM_FRAME_AUDIT
   ```

2. Android 从 ADB 检查已授权的实体设备。房间开始前执行以下命令，确认取证版本、电量和温度均通过且屏幕已熄灭。只在操作、录屏和实时观察时唤醒屏幕。电量到 5% 或温度到 45°C 时停止负载测试。

   ```powershell
   $serial = 'ADB_SERIAL'
   python tools/room_acceptance.py arm --serial $serial
   ```

3. 启动器内双方准备，让房主开局。保存自动导航、槽 2 和 RTT 角标的画面。用同房同回合的服务端状态记录两席加载完成、从第 0 帧开始及双端结算。测试入口的受控延迟和断线可用本地测试服务注入。对展示的 RTT 记录测量端和采样时间。
4. 自然结算并回大厅后，筛选该局 Android 文件名，取回并和 Windows 对比。结算帧从该房的 `end.frame` 读取。Windows 大厅需要每局重启一次以更换取证路径。

   ```powershell
   adb -s $serial logcat -d -s HLEIG-ROOM-AUDIT:I '*:S'
   adb -s $serial shell input keyevent 223
   $capture = 'UUID.txt'
   $androidFrames = 'C:\HLEIG\evidence\trace-route\android-frames.txt'
   $windowsFrames = 'C:\HLEIG\evidence\trace-route\windows-frames.txt'
   $finishFrame = 1803 # 替换为这一局服务端的 end.frame
   python tools/room_acceptance.py pull --serial $serial --capture $capture --out $androidFrames
   python tools/room_acceptance.py compare --mode trace-route --windows $windowsFrames `
       --android $androidFrames --finish-frame $finishFrame
   ```

## 受控延迟与断线

用已解包的自建服务开一套测试进程。以下命令使用新的证据目录和独立数据库。把 IP 改为 Windows 主机上 Android 可访问的局域网地址。两端的启动器填入命令输出的地址和 `test-api-token.txt` 中的临时密钥。

```powershell
python tools/room_network_acceptance.py --server-root 'C:\HLEIG\server' `
    --output 'C:\HLEIG\evidence\trace-stress' --bind 192.168.1.50 --port 8787 `
    --stress --outage-seat 2
```

压力配置对每席输入请求增加 130–179 毫秒的延迟，并各触发一次约 700 毫秒的突增。指定席位的输入在对局推进到约 240 帧时中断至少 4 秒。大厅轮询继续。服务端分别提交两席的首个结算请求，然后故意返回 HTTP 503，验证重发能取得同一结果。交换平台角色时，可用 `--outage-seat 1` 切换故障席位。省略 `--stress` 可记录正常网络回合。

`room-events.jsonl` 记录房号、回合、席位、加载与结算摘要、暂停边界和故障时间。归档该文件和两端的逐帧记录。测试结束后按 Ctrl+C 停止服务。

比对时可以用 `--events` 替换 `--finish-frame`，由工具核对同房同回合双方就绪、第 0 帧开局和两席一致的结算报告。证据目录包含多局时添加 `--room-id` 和 `--round` 选定一局。

## 正式通过条件

依次验收路径追踪、系统接管、硬件破解。两端均需实际显示原版游戏画面。每种模式至少完成一局，并交换平台角色验证两端创建、邀请、加入及自动进入对应位置。正常网络和高 RTT 抖动下均确认开局、对局画面及结算。

- 路径追踪使用两个独立随机源驱动摇杆，结合 A、B、X、Y、LB、RB。两份逐帧记录从 0 连续到结算帧，两端输入和实战状态逐帧一致。工具同时列出 Xbox 辅助字段 7、15 的差异。
- 两个席位分别发起暂停，覆盖近乎同时按下 START、长按 START 跨越恢复点。两端停在同一边界。恢复需双方确认并完成统一的 3 秒倒计时，下一帧才生效。记录两端显示和实际恢复时差。
- 覆盖房主和房客的短断线及断线期间拨杆、按 START 后松开。对照丢线、冻结帧、全长恢复倒计时和下一帧，验证旧输入没有回放。房客、房主分别主动退出，检查双方回大厅、房间保留或关闭及提示。
- 对比服务端最终房间阶段和两端显示的胜者。用原房再次准备开局。确认临时取证档分别来自这两台设备的同一回合。归档逐帧比对、不含凭据的服务端房间快照和证据图。
- 覆盖安装正式内测包后，用两端已有存档进入单机。单独核对已有识别码、设备绑定和分平台榜单仍可读。每次测完确认 Android 进程退出负载且屏幕已熄灭。

[Windows 高延迟与退出证据](LAN_MULTIPLAYER_PROTOTYPE.md) · [简中 v3 对局直连 HTTP 8787](../out/multiplayer-lan-prototype/r15-v3-http-8787/verification.json) · [R39 包校验](../out/multiplayer-lan-prototype/lobby-candidate-r39-zh-v3-v8/verification.json)

## 已归档的真机覆盖

| 项目 | 已获得的证据 | 验收剩余 |
|---|---|---|
| 路径追踪 | 两种平台席位组合完成整局。R39 Windows 房主压力局在 1,045 个配对帧上输入与实战一致，辅助字段差异 19 帧。三个恢复点均经过完整 3 秒倒计时，两端实际应用首帧的差距约 237–346 毫秒。4 秒的输入与暂停请求中断期间，未送达的 START 未在重连后触发暂停。 [R39 Windows 房主压力局](../out/multiplayer-lan-prototype/r39-trace-full-control-outage/full-match-verification.json) · [Android 房主直连 Wi-Fi](../out/multiplayer-lan-prototype/r19-trace-android-host-wifi/acceptance-verification.json) | 双端整局已验证 |
| 系统接管 | Windows 房主在 Wi-Fi 压力下记录 2,490 帧一致状态。R37 Android 房主压力整局的 2,549 帧一致，双方成功重试结算。R39 正常 Wi-Fi 的 2,978 帧完全一致，双方同帧结算、自动回大厅并重开。 [Windows 房主压力局](../out/multiplayer-lan-prototype/r21-system-override-cross-device-wifi/acceptance-verification.json) · [Android 房主压力局](../out/multiplayer-lan-prototype/r37-system-android-host-wifi/full-match-verification.json) · [R39 正常 Wi-Fi 整局](../out/multiplayer-lan-prototype/r39-system-normal-wifi/full-match-verification.json) | 两种网络条件均已验证 |
| 硬件破解 | R37 Android 房主与 Windows 房客在 Wi-Fi 压力下完成 21,602 帧，逐帧输入及棋盘明细一致。两端同帧平局、自动回大厅，原房重开。R39 Windows 建房，Android 槽 2 入场，验证了同时断开输入和暂停请求及主动退出。三个恢复点都从同一逻辑帧继续，实际首帧时差约 49–233 毫秒。 [R37 真机完整证据](../out/multiplayer-lan-prototype/r37-v8-hardware-cross-device-live-wifi/full-match-verification.json) · [恢复后的摇杆输入](../out/multiplayer-lan-prototype/r37-v8-hardware-cross-device-live-wifi/resume-input-verification.json) · [R39 交换角色及主动退出](../out/multiplayer-lan-prototype/r39-hardware-reversed-timing/reverse-role-verification.json) · [R39 首帧计时](../out/multiplayer-lan-prototype/r39-hardware-reversed-timing/native-release-timing.json) | 双端整局与恢复复测已验证 |
| 退出与单机 | Android 房客按返回后，Windows 收到通知并可重开同一房间。Android 房主按返回后，Windows 房客看到房间已关闭并自动回大厅。R39 双端普通包均进入原版单机剧情。Windows 覆盖安装保留两份存档文件，Android 覆盖安装和单机复测后存档及启动器设置的哈希保持一致。 [房客退出](../out/multiplayer-lan-prototype/r39-hardware-reversed-timing/reverse-role-verification.json) · [房主退出](../out/multiplayer-lan-prototype/r39-trace-android-host-exit/exit-verification.json) · [R39 Windows 单机](../out/multiplayer-lan-prototype/windows-r39-offline-campaign/verification.json) · [Windows 覆盖升级](../out/multiplayer-lan-prototype/r39-windows-upgrade/windows-upgrade.json) · [R39 Android 普通包单机](../out/multiplayer-lan-prototype/r39-android-ordinary-upgrade/offline-verification.json) | 双端已验证 |
| 排行榜数据兼容 | 隔离数据库实测 R15 写入与 flush，R33 冷启动后 ByRank 和 ByXuid 仍读回相同成绩。平台榜单和三个设备绑定保留。 [服务端迁移复验](../out/multiplayer-lan-prototype/r33-server-r36-client-upgrade/server-verification.json) | 成绩样本为测试请求，实机完成游戏写分的证据单独采集 |
