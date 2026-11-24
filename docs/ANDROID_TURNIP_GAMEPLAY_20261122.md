# Android Turnip 游戏内兼容性

本实验已归档。正式 Android 包统一走系统 Vulkan 加载器和设备原厂驱动，覆盖高通骁龙和联发科天玑。高通专项优化按实测能力启用，其他支持机型走通用渲染路径。已检查现有冻结版 Android 完整 APK 的 19 个原生库条目，均未包含 Turnip 或 AdrenoTools 组件。发布前仍需补齐同一签名候选的天玑真机证据。 [正式兼容性要求](../GOALS.md#android-distribution-and-gpu-compatibility)

隔离测试包继承已签名的电影 GPU 调度构建。原 Vulkan 模块逐字节重新链接后，只替换 Vulkan 实例和设备两个编译单元。签名校验和逐条目比较确认 APK 只替换原 Vulkan 库，并加入 Mesa 驱动和五个加载辅助库。切换驱动时使用同一 APK、同一台 Adreno 610 平板及同一组隔离进度。 [构建来源](../out/performance-reset-20261121/android-turnip-gameplay-1122/native-verification.json) · [APK 签名与包内容](../out/performance-reset-20261121/android-turnip-gameplay-1122/physical-admission.json)

首轮游戏内试验确认 Vulkan 设备来自 Turnip，已启用模板导出。EA 启动片播完，访客接管 `Blood.bik` 标题背景后，屏幕只见上沿色条和触控层。进程持续提交画面，标题识别仍未通过。停止测试后恢复原 APK 和诊断属性。该轮没有到达 System Override，附件转移与战斗帧率尚无可比样本。 [游戏内驱动记录](../out/performance-reset-20261121/android-turnip-gameplay-1122/gameplay-turnip-stock-1122/turnip/driver-selection.json) · [启动画面](../out/performance-reset-20261121/android-turnip-gameplay-1122/gameplay-turnip-stock-1122/turnip/turnip-guest-bink-display-later.jpg) · [首轮恢复](../out/performance-reset-20261121/android-turnip-gameplay-1122/gameplay-turnip-stock-1122/device-restoration.json)

## 同包启动画面读回

两次独立冷启动均保留原 `Blood.bik` 标题背景，未发送标题推进输入。原生探针在每次首次发布访客画面后延迟 125 秒，读回同一呈现帧的三个中央 8×8 区块。每行以三通道任一值大于 8 为非黑。 [同包结构化证据](../out/performance-reset-20261121/android-turnip-gameplay-1122/gameplay-turnip-startup-readback-1122/startup-comparison.json)

| 采样位置 | 原驱动非黑像素 | Turnip 非黑像素 | Turnip 关闭 UBWC |
| --- | ---: | ---: | ---: |
| 访客交换纹理 | 64/64 | 0/64 | 0/64 |
| 计算伽马输出 | 16/64 | 0/64 | 0/64 |
| 最终交换链 | 24/64 | 0/64 | 0/64 |

Turnip 采样块在进入伽马和合成前已经为全黑，原驱动在同一标题阶段输出了有效源像素。两边都从 1280×720 的同格式交换图取样，采用同一路计算伽马和最终呈现设置。三个采样点只覆盖中央区块，根因仍需沿访客交换纹理的生成链定位。 [原驱动逐点日志](../out/performance-reset-20261121/android-turnip-gameplay-1122/gameplay-turnip-startup-readback-1122/stock/startup-readback.json) · [Turnip 逐点日志](../out/performance-reset-20261121/android-turnip-gameplay-1122/gameplay-turnip-startup-readback-1122/turnip/startup-readback.json)

同包加测 `noubwc` 后黑帧复现，三个区块仍均为 0/64。额外采样结束后清除 Mesa 调试属性，恢复原测试 APK。 [关闭 UBWC 的真机记录](../out/performance-reset-20261121/android-turnip-gameplay-1122/gameplay-turnip-startup-noubwc-1122/startup-comparison.json) · [Mesa 调试选项](https://docs.mesa3d.org/envvars.html#turnip-driver-environment-variables)

## 重现

```powershell
$trial = 'out/performance-reset-20261121/android-turnip-gameplay-1122'
python -B "$trial/build-turnip-trial.py" --verify-only
python -B "$trial/compare-drivers.py" gameplay-turnip-startup-readback-1122 --startup-readback --verify-only
python -B "$trial/compare-drivers.py" gameplay-turnip-startup-noubwc-1122 --startup-readback --mesa-noubwc --verify-only
```

上述命令离线复核已归档的签名包和真机证据。两轮读回在采样后停止游戏并熄屏，逐项核对了六份进度文件，并复原了原测试 APK 和实验属性。
