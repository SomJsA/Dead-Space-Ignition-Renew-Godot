# iOS 双马达增量

将原经校验的 hosted_input.cpp、godot_state_extension.cpp、act13_state_feed.gd、host_client.gd、ios_lan_debug.gd 放入独立目录，执行 `python -B make.py <前像目录> <后像目录>`。脚本校验五份原件的完整 SHA-256，生成后像、差分和 SOURCE.json。

iOS 驱动将左右马达与请求序列封成单个 64 位原子快照，重复请求亦递增序列号。Shutdown 归零。静态扩展在 HLEIG_IOS_AOT 下直接绑定 portable_pad_vibration，主线程通过现有 portable campaign 轮询读出双马达。右马达映射弱振，左马达映射强振，每次请求最多持续 0.6 秒。零值、焦点丢失、停止游戏、助手操作及停用反馈时停止输出。手机振动仍独立关闭，开启后仅发送已接收按键的 42 毫秒短脉冲。手柄按键自身不再产生固定振动。

原生只替换 hosted_input.o 与 godot_state_extension.o，保留 SDL3、原静态 SDK 及其它对象。Godot 4.7.2 只重导三个 GDC，字体和许可不变。fixture.gd 读取两个环境变量 HLEIG_PAD_PCK 与 HLEIG_PAD_SCRIPT，分别指向仅替换三份 GDC 的测试 PCK 和新 ios_lan_debug.gd 源文件。用 Godot 4.7.2 的 headless 模式运行，临时替换振动 API 以记录请求，NativeStub 明确断言调用处于主线程。实际振动强度和持续时间仍需设备验收。
