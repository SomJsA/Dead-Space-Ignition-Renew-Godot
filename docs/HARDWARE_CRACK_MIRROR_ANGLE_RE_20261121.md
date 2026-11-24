# Hardware Crack 双面镜角度反查

日期：2026-11-21（Asia/Hong_Kong）

## 结论

镜子的角度不在 `cell+0x89`，也不在资源记录末尾的扁平 52 字节字段里。运行时
Mirror 对象的角度和变换字段如下（相对 Mirror 对象基址）：

| 偏移 | 类型 | 含义 | 证据强度 |
| --- | --- | --- | --- |
| `+0x20..+0x5F` | 4 个 16 字节向量 | 当前旋转矩阵/方向基 | 高 |
| `+0x30` | `u8` | 旋转动画 active 标志 | 高 |
| `+0x38` | `f32` | 目标角度，弧度 | 高 |
| `+0x3C` | `f32` | 本次动画开始时的旧角度 | 高 |
| `+0x40` | `f32` | 当前/渲染角度，弧度 | 高 |
| `+0x64` | `u32` | 部件类型；2、16、18 均为 Mirror | 高 |
| `+0x70` | `u32` | owner player | 高 |
| `+0x89` | `u8` | 通用运行字节；对 Mirror 不是角度 | 高 |
| `+0x90` / `+0x91` | `u8` | 普通部件/接收器状态，不是 Mirror 角度 | 高 |

首次放置的默认角度是 `π/4 = 45°`。A 的旋转增量是 `π/2 = 90°`，
不是 45°。连续旋转的四个等价朝向为：

```text
S0 = 45°  = π/4
S1 = 135° = 3π/4
S2 = 225° = 5π/4
S3 = 315° = 7π/4
```

因此 Run100 的旧模型把 A 当成 45° 增量是不成立的。角度本身已经锁定；
尚未完全闭口的是“cell 对象指针 -> event20 handler -> Mirror 旋转方法”的
最后一个静态调用槽，以及游戏世界坐标中法线与光路方向的最终符号约定。
这不影响下一次真机一次校准四个朝向。

## 地址和代码证据

### 常量

Decoded image：
`build/xex_probe/decoded-image.bin`，load base `0x82000000`。

| VA | 字节 | f32 | 用途 |
| --- | --- | --- | --- |
| `0x820E3DDC` | `3F490FDB` | `0.785398185` | Mirror 构造默认 `π/4` |
| `0x820B6C90` | `3FC90FDB` | `1.57079637` | A 旋转增量 `π/2` |

`0x820E3DDC` 是 `sub_82468208` 尾部调用 `sub_82463388` 时的 `f1` 来源：

```text
addi r25,r10,14912       # r25 = 0x820E3A40
lfs  f1,924(r25)         # 0x820E3DDC
bl   sub_82463388
```

`0x820B6C90` 是 `sub_82461440` 的 `lfs f0,0x6c90(r11)` 常量。

### Mirror 构造

`projects/ds_ignition/generated/default/ds_ignition_recomp.65.cpp:29535`
中的 `sub_82468208`：

- 把 vtable 写到对象 `+0x00`，地址为 `0x820E7F98`；
- 把 `+0x34/+0x38/+0x3C/+0x40` 初始化为 0；
- 把 `+0x30` 初始化为 0；
- 建立 `+0x20` 和两个镜像组件 `+0x90/+0xD0` 的局部矩阵；
- 最后以 `π/4` 调 `sub_82463388`，并写回当前角度 `+0x40`。

构造完成后首帧的有效角度是 `+0x40 = π/4`；`+0x38` 的目标值仍是构造时的
0，`+0x30` 为 0。第一次 A 会从当前角 `+0x40` 计算目标角。

工厂 `sub_82468998` 对类型 `2`、`16`、`18` 都走 `sub_82468208`，因此这
三种 Mirror 的角度布局相同。对应代码在
`projects/ds_ignition/generated/default/ds_ignition_recomp.26.cpp:30690`。

### A/旋转状态机

`projects/ds_ignition/generated/default/ds_ignition_recomp.3.cpp:30884`
中的 `sub_82461440`，反汇编等价于：

```text
if (obj->u8_30 != 0)
    base = obj->f32_38;       // 动画尚未结束，继续排队
else
    base = obj->f32_40;       // 当前已稳定角度
obj->f32_38 = base + PI/2;    // 目标
obj->u8_30 = 1;               // 开始动画
obj->f32_3C = obj->f32_40;    // 保存动画起点
```

`projects/ds_ignition/generated/default/ds_ignition_recomp.12.cpp:29592`
中的 `sub_82464098` 每帧从 `+0x40` 向 `+0x38` 插值；差值足够小时吸附到
目标角，清零 `+0x30`，再调 `sub_82463388`。

`projects/ds_ignition/generated/default/ds_ignition_recomp.15.cpp:31512`
中的 `sub_82463388`：

- 对传入角度算 sin/cos；
- 用 `(cos, sin)`、`(-sin, cos)` 组成矩阵；
- 写入对象 `+0x20`；
- 把角度写回 `+0x40`。

`projects/ds_ignition/generated/default/ds_ignition_recomp.45.cpp:29611`
中的 `sub_82463B08` 则用于给当前矩阵增量旋转，并把增量加到 `+0x40`。

### Event20 和 Run100

控制函数 `sub_82481618` 在 `82481A48` 读取当前 cell 的 `+0x64` 和
`+0x70`；当类型为 Mirror（`2`）且 owner 匹配时，创建 event `20`
（`State_HWCRotatePiece`）。Run100 日志实际记录了：

```text
event=19 name=State_HWCPlaceMirror caller=82481A14
event=20 name=State_HWCRotatePiece caller=82481A80
```

Run100 的动作和最终 Mirror 状态：

| 动作 | 结果 |
| --- | --- |
| `A` | `(5,4)` type2，默认角 |
| `DPAD_DOWN; A` | `(5,5)` type2，默认角 |
| `DPAD_LEFT x4; A; A; A` | `(1,5)` type2，执行两次 A 旋转 |
| `DPAD_UP x4; A` | `(1,1)` type2，默认角 |
| `DPAD_RIGHT x2; A; A; A` | `(3,1)` type2，执行两次 A 旋转 |

日志中的 `cell_active89`：

```text
(5,4)=159, (5,5)=0, (1,5)=249, (1,1)=192, (3,1)=0
```

不能用来判断旋转成功或失败。它只是快照读取到的通用字节；Mirror 的角度在
cell 指针指向的运行时对象的 `+0x40`。因此“`active89` 没有变化”不是角度
事件丢失。

Run100 中 event19 和 event20 均被捕获，五个 Mirror 也都在最终快照里。最
可信的失败原因是旧光路模型把默认角和 A 增量都按 45° 处理，实际状态是
默认 45°、每次 A 加 90°；在 `(1,5)` 和 `(3,1)` 上按两次 A 后目标角为
225°，而不是旧模型对应的 135°。固定 type3 组件确实存在并会阻挡光束，
但 Run100 的 Mirror 放置并没有被这些格子覆盖；固定阻断尚未被单独证明，
不能拿它替代角度错误解释。

双面镜的两个碰撞/行为组件使用同一个对象变换。双面表示同一平面可从两侧
命中，不是两个独立角度字段；`+0x89` 也不是第二面角度。

## 最小真机校准（一次运行区分四态）

使用未经过 Run100 的存档，初始光标 `(5,4)`。不要执行旧的五镜路线，也不
要放置第二个部件。

```text
A                         ; 放置一个 Mirror，S0 = 45°
等待动画结束并截图/采样
A                         ; S1 = 135°
等待动画结束并截图/采样
A                         ; S2 = 225°
等待动画结束并截图/采样
A                         ; S3 = 315°
等待动画结束并截图/采样
```

这里总共是一个放置动作加三个旋转动作；四次采样分别对应 45°、135°、
225°、315°。每次 A 之间至少等待一个完整旋转动画，避免把目标角排队。

如果下一次构建增加只读日志，应记录以下字段（不修改 guest）：

```text
cell object pointer
object+0x30 u8 anim_active
object+0x38 f32 target_rad
object+0x3C f32 start_rad
object+0x40 f32 current_rad
object+0x20..+0x3F matrix columns 0/1
object+0x64 u32 type
object+0x70 u32 owner
```

有这些字段时，判定标准是：

- 放置后 `current_rad ≈ 0.785398`；
- 第 1 次 A 后 `target_rad ≈ 2.356194`，稳定后 `current_rad` 相同；
- 第 2 次 A 后 `target_rad ≈ 3.926991`；
- 第 3 次 A 后 `target_rad ≈ 5.497787` 或等价的 `-0.785398`。

若只做视觉校验，以激光在 `(5,4)` 附近的四张裁剪光束图为准；但这只能区分
屏幕上的四个反射方向，不能替代 `+0x40` 的数值采样。

## 确定性

- 字段偏移、默认 45°、每次 A 加 90°：**高**，有构造常量和旋转函数双重证据。
- “event20 最终调用到 `sub_82461440`”的间接 vtable 槽：**中高**；event20
  已由 Run100 记录，旋转状态机的输入/输出语义已由代码锁定。
- 世界坐标到屏幕方向的符号、以及双面平面法线的最终符号：**中**；下一次
  四态采样可直接消歧。
- 固定组件是否单独阻断某条候选光路：**中**；本轮没有证明固定件导致 Run100
  失败，不能把它列为已证实主因。

## 复跑和只读测试

```powershell
python tools/analyze_hardware_crack_level.py `
  game/unpacked/HardwareCrack/Hack_1_3.crack --json

python -m unittest tools/test_analyze_hardware_crack_level.py -v
```

Run100 的证据目录：

```text
C:\Users\somjs\Documents\ChatGPT\HLEIG\artifacts\hleig-xbox360-save-trace-20261119\device-cold-run-100-hwc-green-path
```

本轮没有修改 guest 状态、Android UI、`game/` 或存档。
