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
   - 显示：256 宽游戏的左黑边改为在行消隐尾部输出，不再占用有效游戏像素，
     避免左小右大；`Disable 256 centering` 改为低有效，旧配置文件中的 0 也会
     默认开启居中。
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
   - **静音对齐 MiSTer**：把 mclk2 域的 `cartridge.io.stall` 经两级同步送进 CLK_SYS，
     纳入 `audioReady`；ROM 等待期间 DAC 输出 0，消除冻结采样产生的持续噪音/爆音
     （对应 MiSTer `audio_cond.mute(~clk_en | dma_z80_req)` 的做法）。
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

验证：`./mill -i root.compile` 通过（198 个 Scala 源文件）；
`HandheldTop ... net.gamebub.core.megadrive.HandheldMegadrive 4` elaborate 成功（生成 39 个 SV 文件）；
NES 核心 elaborate 同样成功（37 个 SV 文件）。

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

## 5. 已知限制

- **无 Vivado 环境下无法综合出 `.bit`**：当前 macOS 环境只完成了 Chisel elaborate 级验证，
  完整布局布线与时序收敛需在 Linux/Windows + Vivado 下完成。
- MD 核心上游作者标注为「initial, unverified port」：卡带桥接、DTACK 时序、视频帧捕获、SDRAM 读取相位
  仍需实机调试。时序签收 hook 会在时序为负时主动报错，避免流出边际时序的 bitstream。
- `NesVideoFilterSpec` 之外的完整测试套件中 `ARM7TDMISpec`（GBA CPU）有 13 个失败，
  为上游基线已有问题，与本次整合无关。
