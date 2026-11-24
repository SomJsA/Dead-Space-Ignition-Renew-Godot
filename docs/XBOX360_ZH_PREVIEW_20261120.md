# Xbox 360 双端简中预览（2026-11-20）

游戏内原生简体中文已接入后续的双端内部测试版。本页保留 11 月 20 日仅含启动器和影片字幕的基线。[游戏内汉化测试包](../out/chinese-in-game/delivery-r7/README.md)

Windows 和 Android 以 Xbox 360 的 `58410A7B` 资源为共同基线。分发两版。Windows 使用启动器 ZIP 和独立 `hleig-data.zip`，Android 使用内置同一份数据 ZIP 的 ARM64 APK。两端的启动器默认启用简体中文剧情字幕，支持独立切换启动器语言、字幕语言和字幕开关。

原始游戏数据来自 `game/x360rs_verified/58410A7B`，封包时保留原始文件。启动器沿用离线完整内容模式。全新用户目录使用 `third_game_checkpoint_20261115_20261115_150634` 的存档和配套头文件，可经 Continue 进入 Act 13 的 Hardware Crack。已有用户目录沿用自己的进度。

重新提取的 `Frontend`、`MCMsgs` 和 `subtitles_proj` 共 15 个 Xbox 资源、8,965 条 `TEXT` 记录。其中英文 1,793 条，生成带资源 ID 和原文 SHA-256 的机翻 TSV。剧情字幕从同一 Xbox 资源的 `OBJS` 和 `KFRM` 提取。42 段漫画和教程共 665 条可见 cue，使用原始时间轴。`Comic3C_6` 未在此版本匹配到字幕组。

- `mstiffhei-title.ttf` 用于启动器标题。
- `SweiShearSansCJKsc-Regular-story.ttf` 用于剧情字幕。

字体按上述别名从 `E:/DS2-Severed-Patch/maintenance/font-spacing-candidate4-20261104/fonts` 取用。x360 游戏内的菜单、保存提示和谜题界面还沿用原界面字体和资源。机翻 TSV 供后续校对和回填使用。

Windows 字幕由启动器读取复编译程序报告的 Bink 播放帧号，随游戏窗口显示。Android 使用现有 Host Movie 和 SRT 路径。为内置 APK 保留原始 Xbox 视频并将用于 Android 字幕播放的附加 MP4 控制在 400p。原始 Bink 仍随数据包交付。

## 发行验证

- Windows 从预置存档进入 `Comic1_3`，启动器字幕窗口实际显示简中台词。
- Android 在 USB 平板完成最终 APK 的安装、解包和预置存档启动。实播确认 Act 13 由 MediaPlayer 播放 APK 解包后的 `host_movies/Comic1_3.mp4`，并加载 `zh-CN` 字幕轨。用发行版的 `SubtitleTrack` 验证了包内 84 条按语言区分的 SRT 轨。 [实播日志](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/xbox360-zh-20261120/android-preview-movie-verification/route.logcat.txt:208)
- 逐文件比对确认 333 个 Xbox 原始资源字节完全一致。单独的 Windows 数据 ZIP 与 APK 内嵌 ZIP 的 SHA-256 一致。APK v2 和 v3 签名校验通过。
- Windows CTest 4 项、Android JUnit 64 项和 Xbox STZ 工具测试 22 项通过。测试平板已停止预览进程并确认显示屏关闭。

[安装说明和发行文件](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/xbox360-zh-20261120/README.md) · [封包校验](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/xbox360-zh-20261120/verification.json)

## 分发前瘦身

当前资源有 45 段 Bink 和 43 段宿主 MP4。Android 的宿主路径先用 Bink 初始化 guest 播放器，再启动 MP4。历史的直接跳过初始化试验出现过播完黑屏和剧本无法推进。分发前再验证播放器初始化、正常播完、跳过、返回游戏和降级路径，随后评估移除已配对的 43 段 Bink。对应 ZIP 压缩体积为 1,364,475,518 字节，APK 估算可从 1.91 GB 降至约 0.54 GB。`Blood.bik` 参与 guest 合成，`Comic3C_6.bik` 没有配对的 MP4，两段需单独验收。 [播放器状态历史](ANDROID_MOVIE_STATE_MACHINE_20261118.md:31)

性能目标和验收条件见 [GOALS.md](../GOALS.md)。下一阶段优先验证 Adreno 610 的 Hardware Crack 宿主绘制、真实 D-pad 更新和即时回退。机翻预览先固定可重复的发行输入，帧率仍按实际游戏过程验收。
