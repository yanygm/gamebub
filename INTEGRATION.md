# 本地整合说明（相对上游 v1.1-beta）

本分支在上游 `elipsitz/gamebub` `v1.1-beta`（固件 v1.1.0）基础上，整合了三处本地成果：

| 部分 | 来源 | 内容 |
|---|---|---|
| 固件 | `https://github.com/yanygm/gamebub/tree/v1.1-beta` 的 `firmware/handheld/`（原 `yanygm/handheld` 已删除并合并） | 中文 UI（Fusion Pixel CJK 字体）、UI 文案中文化、v1.1.0-beta5 版本号、CJK 构建脚本 |
| FPGA 基础 + NES 核心 | `neutralinsomniac/gamebub` @ aee01835（tag 0.2.3）+ 本地增强 | 外部核心机制（SNES/PSX/NES）、NES 点对点缩放（1x–4x）、10 种中文卡带 mapper |
| MegaDrive 核心 | `https://github.com/yanygm/gamebub/tree/v1.1-beta` 的 `fpga/`（原 `yanygm/MegaDrive` 已删除并合并） | MiSTer Nuked-MD 移植到 Game Bub 新框架 |

固件中文部分的完整清单见 `firmware/handheld/LOCAL_CHANGES.md` 与 `UI_TEXT_ZH_CN.md`。
NES 增强的完整清单见 `fpga/LOCAL_CHANGES.md`（如有）与下文。

---

## 1. 为什么 FPGA 以 neutralinsomniac fork 为基底

上游 `v1.1-beta` 的 `fpga/` 不含外部核心机制（无 `cores/` 目录），且 `fpga/verilog/hdmi` 子模块为空。
`neutralinsomniac/gamebub` 的 `framework/` 与上游 `v1.1-beta` **逐字节一致**，但增加了外部核心加载机制和
SNES/PSX/NES 三个外部核心，并带完整的 HDMI 子模块。因此直接用它替换 `fpga/`，既保留官方框架兼容性，
又获得加载外部核心的能力。

---

## 2. NES 核心增强（已完成并验证）

- `fpga/src/main/scala/net/gamebub/core/nes/NesVideoFilter.scala`：3-bit `zoom` 位域（寄存器 0x002C 的 bit5:3），
  1x=256×240 / 2x=512×480 / 3x、4x 裁切行居中；点对点模式 `stepX==stepY==1/zoom`，关闭插值与 CRT 效果。
- `fpga/src/main/scala/net/gamebub/core/nes/HandheldNes.scala`：`videoReg` 从 3 bit 扩到 6 bit。
- `fpga/cores/nes/settings.json`：复用 id 11 原 `Mask Type` 为 `Pixel Perfect Zoom`（固件上限 16 项，不能新增）。
- `fpga/src/main/scala/net/gamebub/core/nes/NesVideoFilterSpec.scala`：新增测试。
- 中文 mapper：在 `generic.sv`（mapper 177/240/241/242）与 `MMC3.sv`（198/199/245/249）中补齐 10 种，
  覆盖本地 1272 个 ROM 中缺失 143 个里的 107 个（75%）；`cart.sv` 补齐 enable 位。

验证：`./mill -i root.compile` 通过；缩放测试全部通过（尺寸 1/1、LCD 4/4、HDMI+越界 2/2）。
未实现的 36 个 ROM（mapper 176/178/248/252/253 + 1 个 UNIF）见 NES 项目的 `LOCAL_CHANGES.md`。

---

## 3. MegaDrive 核心移植到新框架（本次整合的主要适配工作）

MD 核心原基于更早的框架（`InputV0`/`LcdZoomV0` 接口），已适配到新框架：

1. 复制 MD 核心文件：
   - `fpga/src/main/scala/net/gamebub/core/megadrive/`（5 个 Chisel glue 文件）
   - `fpga/src/main/scala/megadrive/MegadriveCore.scala`
   - `fpga/verilog/megadrive/`（86 个 MiSTer Nuked-MD RTL 文件）
   - `fpga/cores/megadrive/`（core.json / files.json / settings.json）
2. 新增 `fpga/src/main/scala/net/gamebub/framework/interface/LcdZoomV0.scala`（MD 核心 `oneX` 偏好所需）。
3. 将 `HandheldMegadrive.scala` 的 `input` 从旧 `InputV0` 改为新框架支持的 `InputBasicV0`
   （`Buttons` 字段完全相同，`ButtonFilter` 同步替换）。
4. `fpga/Makefile`：加入 `megadrive` bitstream 目标与 `package-megadrive` 打包目标。
5. `fpga/scripts/build_core.py`：加入 MD 的 `CORE_FILES` 条目（MiSTer RTL 依赖闭包）、
   `is_megadrive` 时序签收 hook 与 bitstream build tag；复制 `fpga/scripts/vivado_make.py`
   （无 GNU make 的 Windows 工具链回退路径）。
6. 补齐原独立 MD 项目中主项目尚缺的验证/时序文件：
   `fpga/verilog/handheld/core_megadrive.xdc`（SDRAM/SRAM 引脚时序约束，`build_core.py`
   会按 `core_<name>.xdc` 自动加载）、`fpga/scripts/check_megadrive.sh`、
   `fpga/sim/megadrive/md_boot_tb.sv` 和 4 个 `Md*Spec.scala` 单元测试。
   `check_megadrive.sh` 已移除对旧框架 `LcdIntegerScaleSpec` 的引用。
7. 实机反馈修复（需重新生成 bitstream 与核心包后生效）：
   - 按键：`Button Layout` 改为 2 bit 选择器，默认把 MD 的 A/B 映射到左右相邻的
     两个面键；同时保留镜像、旧式与原始映射，便于按设备丝印选择。
   - 显示：256 宽游戏的左黑边在行消隐期输出，不占用有效游戏像素；
     `Disable 256 centering` 改为低有效，旧配置文件中的 0 也会默认开启居中。
     **真机抖动/撕裂与居中无效的根因（第 11 节详述）**：原实现把 `padSlot`
     （含 `videoPixelValid` 单周期脉冲）直接接到 `io.video.hblank`，使 hblank
     每个 pad 像素都 0→1→0 一次，HandheldTop 每行看到约 32 次“行结束”，
     8 位 `framebufferY` 溢出、像素写到随机行（抖动/撕裂），且 X 在每个 pad
     后被清零（居中无效）。现抽出 `MdVideoCentering.scala`，用稳定的
     `padWindow` 电平屏蔽 hblank，保证每行恰好一个上升沿；pad 像素用独立
     计数器精确输出。新增 4 个单测验证该不变量。
   - 音频：核心未就绪/复位时静音，避免 DAC 保持最后一个采样产生持续噪音；
     卡带桥连续 stall 约 2.4 ms 后自动刷新，防止画面卡死。
8. ROM 兼容性（依据 `/Volumes/Data/EMU/2.0.0-r1测试版/roms/md` 的 350 个游戏实测文件）：
   - **SMD 自动转换**：目录内 31 个 `.smd` 是 Super Magic Drive 交错格式
     （512 字节头 + 16 KiB 块，块内前半为低字节、后半为高字节），原样加载会导致
     CPU 取到错误指令、完全无法运行。新增 `firmware/handheld/src/bitstream/megadrive/mod.rs`
     核心处理器：检测 SMD 头 magic `0xBBAA`（偏移 8），在 `transform_file_chunk`
     流式去交错为线性 ROM 后再送 FPGA；核心与 SD 卡上的原始文件都不改动。
     已用 Python 逐字节比对 4 种分块大小确认转换结果与 `smd2bin` 一致。
   - **大 ROM 上限**：`★阿斯特堡的恶魔` 为 14.6 MB 合法 MD 游戏，原 10 MB 上限
     会被固件拒绝。ROM `max_size` 与核心 `RomMaxBytes` 提升到 16 MB
     （平台 SDRAM 为 MT48LC16M16，SNES 核心也已支持 16 MB）。
   - 其余 314 个标准 `.md/.gen` dump 头均位于 0x100，无需转换。
9. 音乐游戏（如 `★16位节奏大陆.md`）爆音/卡死的进一步修复（对照三家上游源码确认）：
   - **静音对齐 MiSTer（此早期方案已被第 10 节推翻）**：曾把 mclk2 域的
     `cartridge.io.stall` 同步进 CLK_SYS 纳入 `audioReady`，在 ROM 等待期间把 DAC
     输出 0。该做法会切断音乐游戏的 PCM 流，最终方案见第 10 节（完全不因 stall
     静音，复位时 hold 最后采样）。
   - **看门狗不再破坏 DMA**：原看门狗超时时把 `cartridge.io.enabled` 拉低一个周期，
     会清空行缓存与 `responseValid`，正在进行中的 VDP DMA burst 恢复后读到无效数据 →
     画面卡死。现改为新增 `retry` 输入：只把桥接器 FSM 拉回 idle 并保留缓存行，
     同时给核心一个非门控周期重试访问。
   - **看门狗改周期性单拍（修复卡死）**：曾短暂使用 one-shot（触发后等 stall 清除才
     重新装填），但存在死锁：若首次 retry 未能清除 stall，`armed` 永久为 false，
     `coreRun` 常低 → 核心时钟永久停止、画面彻底冻结。现改为计数饱和即 fire 一拍
     并清零重载，stall 持续时约每 2.4 ms 重试一次，既不连续多拍也不永久停钟。
   - 说明：基础 ROM 窗口的 DTACK 由 MD ASIC（ym6045）内部产生，不受 `ext_dtack`
     控制，因此保留 MCLK2 门控（与 MiSTer 移植版一致）；完全取消门控改用 DTACK
     等待会让 53 MHz SDRAM + CDC 的数据晚于 ASIC 应答，读到错误数据，故未采用。

### 10. 音乐游戏杂音 / 无声 / 不定时卡死的根因与修复

对照 MiSTer 上游源码逐项核查后，定位到三个相互关联的问题：

1. **杂音 / 无声 —— 静音条件误读上游，且 YM2612 DAC 路径选错**。
   (a) MiSTer `MegaDrive.sv` 中 `audio_cond.mute` 的输入是 `~clk_en | dma_z80_req`，
       即仅在卡带下载和 OSD 暂停时静音，**ROM 等待期间从不静音**。本移植此前把
       `cartridge.io.stall` 同步进 CLK_SYS 后并入 `audioReady`，每次 PCM 读 ROM 的
       几拍等待都把 DAC 硬切到 0；后来一度改成「连续 stall ~2.4 ms 才静音」，
       仍会在 PCM 密集时反复切断，表现为颗粒噪声/近乎无声。现**完全取消 stall
       静音**：`audioReady` 只取 `core.io.BOARD_READY && !hostReset`，音频链持续
       馈入，由 conditioner 自身在短 stall 期间保持上次 IIR 值。
   (b) 即便在复位/失焦（`hostReset`）时也 **hold 最后采样**而非注入 0 阶跃：
       DC blocker 时间常数约 21 ms，硬归零会在游戏开始时振铃数百个采样。
   (c) `verilog/megadrive/rtl/main.v` 的 `.fm_mode` 原为 `1'b1`（YM3438 路径），
       该路径下 MOL/MOR 被门控为静音值，PCM（通道 6）无法输出。改为 `1'b0`
       选中 `MOL_2612/MOR_2612` 的 DAC 仿真路径，PCM 恢复。

2. **不定时长后卡死 —— 两个独立缺陷**：
   (a) 看门狗 retry 没有复位 CDC 事务。看门狗在 stall 持续约 2.4 ms 时把桥 FSM
       拉回 idle，但 `romLineCdc` 的 `pending`/`ack` 握手对仍处于未匹配状态，
       `rom.ready` 再也不会拉高，桥停在 romIssue、`stall` 常高、核心时钟被永久
       门控。`MdMemoryCdc` 新增 `abort` 输入：慢域把 `ack` 追平当前 `req` 使
       `slow.enable` 归零，快域清除 `pending`；封装层在 watchdog 触发时把 abort
       保持 16 个 mclk2 周期（保证跨到慢域），同时清掉自身 `pending`。新增单测
       `MdMemoryCdcSpec` 验证「慢侧永不 done → abort → 后续请求仍正常」。
   (b) abort 窗口的假 ready 投毒 cache（随机卡死的另一来源）。`rom.ready` 原为
       `!pending || done`，而 abort 期间 `pending` 被每拍清零，于是 ready 假高，
       桥接器进入 romWait 并把 `result` 里**上一个地址的缓存行**按新 tag 写入
       cache。此后访问该 tag 全部命中脏数据，CPU 执行乱码、随机卡死。现改为
       `cartridge.io.rom.ready := (!pending || done) && !romAbort`，整个 abort
       窗口压低 ready，桥停在 romIssue，abort 结束后重新发起干净请求。

3. **采样率不匹配 —— 已接入与 SNES 相同的重采样链**。conditioner 以
   `CLK_SYS/504 ≈ 106.5 kHz` 更新 PSG，FM 也在 53.69 MHz 域持续产出采样，
   而 `AudioV0` 的 DAC 固定 48 kHz 直接取总线当前值。MiSTer 在
   `sys/audio_out.sv` 中以 48 kHz 取样后还经过 IIR + DC blocker 才送 I2S；
   Game Bub 的对应实现是核心侧的 `lib.audio.AudioFilterChain`（CIC 抽取 →
   FIR 抗混低通 → Catmull-Rom 分数插值到 48 kHz），SNES/NES/GB/GBA 均已使用，
   MD 此前是唯一直连 DAC 的核心。现按 SNES 参数接入：
   `inputRateHz = ClockSystemHz (≈53.69 MHz)`、`cicR = ceil(ClockSystemHz/(4*48000)) = 280`、
   `outputRateHz = 48000`；无需改框架或切到 AudioV1 即可消除镜像噪声。

验证：`./mill -i root.compile` 通过（56/56）；`MdVideoCenteringSpec` 5 个单测全通过；
`HandheldTop ... net.gamebub.core.megadrive.HandheldMegadrive 4` rev4 elaborate 成功（生成 47 个 SV）；
全套测试中 MD 相关 suite 18/18 全通过，14 个失败均为既有基线
（`gba.ARM7TDMISpec` 13 个 + `SaveStateProgramLoaderSpec` 1 个），与本次改动无关。

---

## 4. 构建方式

```sh
# Chisel -> SystemVerilog（纯开源工具链，无需 Vivado）
cd fpga
./mill -i root.runMain platform.handheld.HandheldTop \
    net.gamebub.core.megadrive.HandheldMegadrive 4 --target-dir=build/megadrive
./mill -i root.runMain platform.handheld.HandheldTop \
    net.gamebub.core.nes.HandheldNes 4 --target-dir=build/nes

# 完整 bitstream（需 Vivado 2025.1+，Artix-7 XC7A100T）
cd fpga
make megadrive          # build/megadrive/megadrive.bit
make nes                # build/nes/nes.bit
make package-megadrive package-nes   # SD 卡核心包
```

固件构建：`cd firmware/handheld && bash build_fusion_pixel_full.sh --release --features=rev4`。
注意 Fusion Pixel 字体由 `res/fonts/.gitignore` 排除，需先运行 `download_fusion_pixel_font.sh` 获取。

---

## 11. 真机画面抖动/撕裂 + 居中无效的根因与修复（需重新生成 bitstream）

真机反馈两个同时出现的症状：游戏画面抖动撕裂，且此前的 256px 居中修改完全没有效果。
二者来自同一处 bug（`9c7fd349` 引入）：

- HandheldTop 的帧缓冲写指针只在 hblank 的 **0→1 上升沿**重置 X、递增 Y，
  且只在 hblank 为低时随 `dataEnable` 递增 X。
- 原居中代码把 `io.video.hblank := videoHblank && !padSlot`，而 `padSlot`
  含 `videoPixelValid`（每 DOTCLK 仅 1 周期的窄脉冲）。于是 hblank 在每个 pad
  像素处 0→1→0 各一次，HandheldTop 每行看到约 32 次行结束：
  - X 在每个 pad 像素后被清回 0 → 游戏像素仍从列 0 开始，居中无效；
  - 8 位 `framebufferY` 每行被加 30 多次并反复回绕 → 像素写到随机行，
    表现为剧烈抖动/撕裂。
- 修复：新增 `fpga/src/main/scala/net/gamebub/core/megadrive/MdVideoCentering.scala`。
  用稳定电平 `padWindow` 屏蔽 hblank（从真实行结束边沿之后建立，到核心离开
  消隐为止），保证每行恰好一个上升沿；用独立计数器 `padCount` 精确输出
  `narrowPad` 个 pad 像素，不再依赖上一行的消隐长度。`!enteringHblank`
  门控是必需的：padWindow 与 hblank 同拍更新，去掉它会让上升沿在诞生那一刻
  被屏蔽，`framebufferY` 不再递增；代价只是 pad 少 1 列（31 vs 32），不可见。
  320 宽游戏（`narrowPad == 0`）不进入窗口，行为与原始路径一致。
- 测试：新增 `MdVideoCenteringSpec`（5 个单测），验证 320/256 宽每行恰好一个
  hblank 上升沿、256 宽的 pad 为 31 列、禁用居中时无 pad、以及 vblank 后首行
  pad 正常，全部通过。
  `root.compile` 与 rev4 `HandheldMegadrive` elaborate 通过（含 `MdVideoCentering.sv`）。
  完整套件中 14 个失败均为既有基线
  （`gba.ARM7TDMISpec` 13 个 + `SaveStateProgramLoaderSpec` 1 个），与本次改动无关。
- **第一行不居中 / 左上细线（真机反馈「居中了但左上有条细线」、进一步确认是
  「第一行像素不居中」）**：顶行光栅的 pad 来自 vblank 内最后一个 hblank
  （HandheldTop 在 hblank 边沿把 X 清零、Y 递增）。经历两轮修复才定位到真正的根因：
  1. 第一轮：原实现在 vblank 期间清 `padWindow` 并用 `!vblank` 门控 `pad`，顶行
     缺少左侧 pad。改为 vblank 期间保持 `padWindow` 并输出 `pad`，新增第 5 个单测。
  2. **第一轮无效**：波形仿真证实——`HandheldTop` 的 vblank 分支在 vblank 期间
     **每拍把 `framebufferX` 钉死为 0**，所以 vblank 内输出的 pad 全被写到
     第 0 列，X 根本推不进去。顶行首个游戏像素仍落在 X=0，而其他行从 X=31
     开始，表现为「第一行不居中 / 左上细线」，与真机反馈完全吻合。
  3. 第二轮（最终修复）：修改通用框架 `HandheldTop.scala` 的 vblank 分支——
     **Y 仍钉死为 0**（保证 vblank 行不进画面、帧从顶部开始），但不再钉死 X：
     改为在 vblank 内的 hblank 边沿把 X 归零、随后让 `dataEnable` 推进 X，
     与可见行完全一致。其他核心在 vblank 期间 `dataEnable` 均为 0（SNES 的
     `padPixel` 只在 bottom/top 填充态输出、vsync 态拉高 vblank 但不输出像素；
     NES 显式排除 vblank；GBA/Gameboy 的 `ppu.valid` 在 vblank 为 0），因此 X
     保持 0，行为不变。
- 验证：新增 `MdFramebufferCenteringSpec`（2 个波形单测），把 `MdVideoCentering`
  与 `HandheldTop` 帧缓冲写指针模型连起来仿真：baseline 复现「顶行 X 与稳态行
  不同」，修复后「顶行与稳态行 X 一致、Y 仍对齐」。这是纯 FPGA 逻辑改动，必须
  重新生成 MD bitstream 与 SD 卡核心包后才生效，仅重烧固件 UF2 不会改变行为。

注意：这是 FPGA 逻辑改动，必须重新生成 MD bitstream 并更新 SD 卡核心包后才生效，
仅重烧固件 UF2 不会改变 FPGA 行为。

---

## 5. 已知限制

- **无 Vivado 环境下无法综合出 `.bit`**：当前 macOS 环境只完成了 Chisel elaborate 级验证，
  完整布局布线与时序收敛需在 Linux/Windows + Vivado 下完成。
- MD 核心上游作者标注为「initial, unverified port」：卡带桥接、DTACK 时序、视频帧捕获、SDRAM 读取相位
  仍需实机调试。时序签收 hook 会在时序为负时主动报错，避免流出边际时序的 bitstream。
- `NesVideoFilterSpec` 之外的完整测试套件中 `ARM7TDMISpec`（GBA CPU）有 13 个失败，
  为上游基线已有问题，与本次整合无关。
