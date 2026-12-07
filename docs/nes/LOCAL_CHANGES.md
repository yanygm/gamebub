# Game Bub NES 核心本地改动记录

基线：`neutralinsomniac/gamebub` `main @ aee01835`（tag 0.2.3）。

本次工作包含两部分：**NES 像素点对点显示模式** 与 **中文卡带 mapper 兼容性增强**。

---

## 1. 像素点对点显示模式（已完成并验证）

需求：显示分辨率足够时，让 1 个真实 NES 像素由 N×N 个屏幕像素显示（1x=256×240，2x=512×480，以此类推）。

### 改动文件

| 文件 | 改动 |
|---|---|
| `fpga/src/main/scala/net/gamebub/core/nes/NesVideoFilter.scala` | `Settings` 增加 3 bit `zoom` 位域（寄存器 0x002C 的 bit5:3）；`Scaling` 增加 `zoom` 参数，point-perfect 模式下 `stepX == stepY == 1.0/zoom`、行数 `min(240, 480/zoom)` 居中；`Scalings` 从 16 项扩展到 80 项（zoom 0..4 × 原 16 模式）；点对点模式下关闭插值与全部 CRT 效果（blur / scanline / mask 强制清零）。 |
| `fpga/src/main/scala/net/gamebub/core/nes/HandheldNes.scala` | `videoReg` 从 3 bit 扩到 6 bit，容纳 zoom 位。 |
| `fpga/cores/nes/settings.json` | 复用 id 11 原 `Mask Type` 设置项（固件 `MAX_CORE_SETTINGS = 16`，不能新增第 17 项），改为 `Pixel Perfect Zoom`，写地址 0x2C，mask `0xFFFFFFC7`（清 bit3-5 保留 bit0-2），提供 Off / 1x / 2x / 3x / 4x。代价：原 CRT Mask Type 选项被替换。 |
| `fpga/src/test/scala/net/gamebub/core/nes/NesVideoFilterSpec.scala` | 新增测试：尺寸计算、最近邻采样、CRT 抑制、LCD/HDMI 全 zoom、越界回退。 |

### 验证结果

```
./mill -i root.test -z "pixel-perfect sizes"   # 1/1 通过
./mill -i root.test -z "LCD, "                  # 4/4 通过（1x/2x/3x/4x）
./mill -i root.test -z "HDMI, all zooms"        # 通过
./mill -i root.test -z "out-of-range zoom"      # 通过
./mill -i root.compile                          # 56/56 SUCCESS
```

注意：完整 `./mill root.test` 中 `ARM7TDMISpec`（GBA CPU）有 13 个失败，为基线已存在的问题，与本次改动无关（本次未改任何 GBA 代码）。

---

## 2. 中文卡带 mapper 兼容性增强

### ROM 统计口径

`/Volumes/Data/EMU/NES` 共 1272 个 `.nes`。按核心 `nes_gamebub.sv` 的真实解析规则统计（关键：非 NES2.0 且 byte9-15 非零时 `is_dirty=1`，mapper 高 nibble 被清零）：

```python
mapper = ((0 if is_dirty else (b7 >> 4)) << 4) | (b6 >> 4)
```

核心 `cart.sv` 支持 145 个 mapper（`me[]` one-hot）。缺失 14 种、共 143 个 ROM：

| mapper | 数量 | 样例 |
|---|---|---|
| 117 | 2 | 三国志4-赤壁风云 |
| 176 | 15 | 西楚霸王（Waixing FK23C） |
| 177 | 4 | 富甲三国 |
| 178 | 9 | 反恐精英、宠物小精灵6 |
| 198 | 12 | 成吉思汗 |
| 199 | 19 | 大盗伍佑卫门、荣耀之骑士团 |
| 240 | 4 | 新英雄传、圣火列传 |
| 241 | 39 | 寻秦记、黄飞鸿 |
| 242 | 4 | 外星战士1 |
| 245 | 18 | 英烈群侠传、神密金三角 |
| 248 | 1 | 包青天（错误分配，应按 115 实现） |
| 249 | 7 | 36计、水浒传 |
| 252 | 3 | 三国志1中原霸者 |
| 253 | 6 | 龙珠Z-强袭赛亚人 |

另有 1 个 UNIF ROM `外星科技/龙珠Z外传-赛亚人灭绝计划.nes`（`UNL-FS304`），核心不解析 UNIF，需转 iNES 才能加载。

### 已实现（10 种，107 个 ROM，占缺失的 75%）

| 文件 | 改动 |
|---|---|
| `fpga/verilog/nes/rtl/mappers/generic.sv`（Mapper66 模块） | 复用该模块承载 4 个简单中文 multicart（32KB PRG / 8KB CHR）：**177**（数据 bank + D5 镜像）、**240**（`$4020-$5FFF` 写 `[PPPP CCCC]`）、**241**（任意 `$8000+` 写数据为 bank）、**242**（地址锁存：bank=`A[6:3]`，镜像=`A[1]`）。新增 `simpleMirror` 寄存器，复用 `SS_MAP1[12]` 存镜像，bus conflict 不置位。 |
| `fpga/verilog/nes/rtl/mappers/MMC3.sv` | 复用 MMC3 框架承载 4 个 MMC3 变体：**198**（R6/R7 数据 D6 为外置 PRG 高位，mask `0x4F/0x3F`）、**199**（`$8000` bit3 选 4 个扩展寄存器，PRG slot2/3 + CHR slot1/3 覆盖，4 模式镜像）、**245**（R0 bit1 给 PRG bank 加 A22，CHR A10-A12 直通、IRQ 禁用）、**249**（`$5000` bit1 打乱 PRG/CHR bank bit）。外置寄存器复用 `m268_reg[0:4]`（mapper ID 互斥），249 的打乱位存于空闲 `SS_MAP1[63]`，零新增 savestate 位。 |
| `fpga/verilog/nes/rtl/cart.sv` | `mapper66_en` 加入 `me[177]|me[240]|me[241]|me[242]`；`mmc3_en` 加入 `me[198]|me[199]|me[245]|me[249]`。 |

规格来源：Mesen2 `Core/NES/Mappers/Mmc3Variants/MMC3_{198,199,245,249}.h`、`Unlicensed/Mapper{240,241}.h`、`Unlicensed/Henggedianzi177.h`、`Waixing/Mapper242.h`。

### 未实现（4 种，36 个 ROM）

| mapper | 数量 | 原因与建议 |
|---|---|---|
| 176 | 15 | Waixing FK23C，外置寄存器 `$5000-$5FFF` 有 4+ 个、多个 submapper 与扩展 MMC3 模式（Mesen `Fk23C.h` 407 行）。建议单独写 `FK23C.sv` 子模块，复用 MMC3 的 IRQ/A12 计数。 |
| 178 | 9 | Waixing FS305：16KB×2 PRG bank + `$4800-$4FFF` 4 寄存器 + 32KB WRAM，超出当前 Mapper66 的 32KB PRG 结构。建议单独模块。 |
| 252 / 253 | 9 | VRC4e 克隆，寄存器地址解码与 IRQ 与现有 VRC.sv 不同（252 用 `$8000/$A000` 8KB PRG，253 用 `$8010/$A010`，且 253 有 114 周期自定义 IRQ scaler）。建议扩展 VRC.sv 或新增模块。 |
| 248 | 1 | 错误分配的 mapper，应按 115（MMC3 + 外置 PRG/CHR 高位）实现；可再补一行 MMC3 分支。 |

### 验证

已用 verilator 对 `generic.sv`（top=Mapper66）与 `MMC3.sv`（top=MMC3）逐一 `--lint-only -sv`，无 error、无新增位宽警告。

**完整 FPGA 综合未做**：当前为 macOS 环境，无 Vivado；`.bit` 生成需在 Windows / Linux（WSL2）+ Vivado 下运行工程的 mill/Python 工具链。

---

## 3. 主线同步提示

这些改动全部是相对 `aee01835` 的本地增量。主线升级后可按以下顺序恢复：

1. Chisel/Scala 改动：`NesVideoFilter.scala`、`HandheldNes.scala`、`NesVideoFilterSpec.scala`（显示模式）。
2. `settings.json` 的 id 11 设置项替换。
3. Verilog 改动：`cart.sv` 两处 enable 列表、`generic.sv` 的 Mapper66 分支、`MMC3.sv` 的 4 个变体分支。
4. 若主线更新了 `SAVESTATE_MODULES` 或 `m268_reg` 用途，需复核 MMC3 变体的寄存器复用假设（198/199/245/249 与 268 互斥）。

---

## 4. 后续检查与兼容性修正

以上是初始记录；本节覆盖与最新实现不一致的描述。

- **点对点**：Game Bub Rev4 LCD 为 800×480，Dock HDMI 输出为 720×480。1×、2× 均显示完整 256×240；3× 在两端裁掉上下，HDMI 还会左右裁切；4× 在两端均裁切。点对点模式绕过 CRT 与插值，HDMI 按输出采样点重复，电视若开启过扫描或二次缩放则无法保证面板像素一一对应。回归测试用独立的整数模型比较两个方向上的每个坐标；非法 zoom 值现在也会恢复普通模式的纵向插值。
- **新覆盖**：mapper 178（FS305，9 个文件）实现 16/32 KiB PRG、32 KiB 分页 WRAM 和镜像；mapper 115 及旧编号 248（`智力卡/包青天.nes`，PRG+CHR CRC32 `C5E5C5B2`，Mesen 数据库标为 115）实现外部 bank 和保护寄存器。
- **已有 mapper 修正**：177/241 开启 `$6000–$7FFF` WRAM；240 写入窗口从 `$4020` 开始；198 从实际 PRG 长度取得最后两页并补上 `$5000` WRAM；199 分开映射扩展 CHR-ROM/CHR-RAM；245 修正外部 PRG bank、CHR-ROM/CHR-RAM 与 MMC3 IRQ；249 修正固定 PRG 页的位重排。
- **文件加载**：明确拒绝 UNIF（不再当作无头 FDS）及 PRG/CHR 数据不足的 iNES 文件；不改写任何输入 ROM。

```sh
python3 scripts/nes_rom_audit.py /Volumes/Data/EMU/NES --list
```

静态扫描共 1,272 个 `.nes`，1,243 个通过格式、长度和 mapper 分派初筛，**不等于已实机验证可玩**。剩余 25 个有效文件缺 mapper 117（2）、176（14）、252（3）、253（6）；另有两个 trainer 文件、一个 UNIF，以及只有 16 字节文件头的 `外星科技/三国忠烈传.nes`（头声明 mapper 176，故不在上述 14 个有效文件中）。

回归测试：

```sh
# 在 fpga/ 内运行
./mill -i root.test.testOnly net.gamebub.core.nes.NesVideoFilterSpec nes.NesRomLoaderSpec

# 在仓库根目录运行（纯 RTL，不需要 Vivado）
build_dir=$(mktemp -d)
verilator --binary --timing --assert -Wno-fatal -Wno-PINMISSING -Wno-TIMESCALEMOD \
  --top-module compat_tb --Mdir "$build_dir" \
  fpga/verilog/nes/rtl/regs_savestates.sv \
  fpga/verilog/nes/rtl/nes_boot_trace.sv \
  fpga/verilog/nes/rtl/mappers/{generic,MMC3,Mapper176,Mapper117_25x}.sv \
  fpga/verilog/nes/gamebub/nes_gamebub.sv fpga/sim/nes/compat_tb.sv
"$build_dir/Vcompat_tb"
```

未运行 Vivado 综合或 Game Bub 实机测试。

## 5. 补齐本地 ROM 集的 mapper 与 iNES

- **117**：四个独立 8 KiB PRG 页、八个 1 KiB CHR 页、镜像和预置后单次触发的 A12 IRQ。
- **176**：FK23C / FS005，包含外部 PRG/CHR 寄存器、MMC3 扩展模式、NROM/UNROM 模式、分 bank 的 32 KiB WRAM、CHR RAM、镜像及延迟 IRQ。当前 ROM 集的无 CHR-ROM 卡带按 8 KiB CHR RAM；已按核心 2 MiB PRG / 1 MiB CHR 窗口实现，不承诺超出窗口的大容量 FK23C 板型。
- **252 / 253**：8 KiB PRG 页、VRC 风格 CHR 选择及单独的 2 KiB CHR RAM，分别实现 VRC4 IRQ 和 114 周期 IRQ。四种 mapper 的寄存器均纳入 savestate。
- **iNES / NES 2.0**：支持 512 字节 trainer。先跳过 trainer 再加载 PRG；固件处理 Save 槽后，再将 trainer 初始化到 CPU `$7000–$71FF` 的卡带 RAM，已有电池存档则保留。NES 2.0 会先按线性或指数格式解出完整长度，再检查核心地址上限，防止高位被截断后误加载。干净 iNES 头的 PAL 标志也会生效；原文件未标出 Dendy 时仍可手动选区。

重新扫描 `/Volumes/Data/EMU/NES` 的 1,272 个原始文件：**1,270 个通过静态初筛**，无缺失 mapper；`外星科技/三国忠烈传.nes` 仍只有 16 字节，需要换完整 dump。另一份 `外星科技/龙珠Z外传-赛亚人灭绝计划.nes` 是 UNIF FS304，可生成一个新的 NES 2.0 mapper 162 文件：

```sh
python3 scripts/unif_fs304_to_nes.py \
  '/Volumes/Data/EMU/NES/外星科技/龙珠Z外传-赛亚人灭绝计划.nes' \
  ./fs304.nes
```

转换器不会覆盖输出路径上已有的文件；真实样本的转换结果已核对 PRG CRC，未改动 ROM 内容。直接加载 UNIF 仍不支持。

验证：11 项 Scala 回归通过，Verilator 覆盖 PRG/CHR 分页、IRQ、即时存档寄存器、trainer 边界及 NES 2.0 长度。无 Vivado/实机结果，也未逐个运行游戏。

## 6. 修复部分 ROM 的命令 `0300` 超时

`0300` (`FILE_WRITE_START`) 用于通知核心开始上传文件。之前上传 Save 槽需要等整个 ROM 从暂存区拷贝完；对于较大的 ROM 或 SPI 读回校验与 ROM 拷贝争用 SDRAM 的情况，等待可能超过固件的 100 ms 限制。

现在只有探测文件格式、加载会写到存档区的 FDS 磁盘、或 trainer/EEPROM 操作占用存档区时，Save 上传才需要等待。iNES 和 NSF 加载期间允许并行上传 Save；其 SDRAM 目的区不重叠。FDS 仍然先写磁盘数据，再由 Save 覆盖，保证存档不会被初始化覆盖。不需要修改固件或 ROM。

## 7. 修复 `等待核心就绪超时`，区分仍在加载和加载后灰屏

固件在 `SETUP_COMPLETE` 后只等待 100 ms。旧版即使允许并行上传 Save，
`GET_STATUS` 仍要等 ROM 拷贝完才报告 `CoreHalt`。新的 iNES 加载顺序：

1. 用实际 SPI 上传长度校验文件声明的 trainer、PRG、CHR 和额外数据。
   失败立即停止，不继续拷贝整份无效文件。
2. 头部和长度通过后响应固件 `CoreHalt`，允许它提交 `CORE_RUN`。
3. 不因上述应答解除复位。必须等最后一笔 ROM 写入被接收，以及
   trainer/EEPROM 等待处理项全部完成，才让 CPU 启动。FDS／NSF 不使用 iNES 的提前应答。

新增 `ROM boot status`（地址 `0x1014`）：
`[31]` 核心有焦点、`[30]` 视频保持复位、`[29]` 核心外部复位、
`[28]` 准备中、`[27]` 加载器忙、`[26]` 加载错误、`[25]` iNES 头已通过、
`[24:0]` 尚未流入加载器的文件字节数（非传输状态为 0）。
如果加载器不忙且复位已释放，游戏仍灰屏，就需要用具体 ROM 文件名检查 mapper、
CPU 启动和物理 SDRAM 路径，不能仅凭静态文件校验判断可玩。

暂停时的核心日志还会打印 `CPU boot trace`（`0x1018`）：
`[29]`、`[30]` 分别表示 CPU 确实读取了 `$FFFC`、`$FFFD`，
低 16 位为实际取到的复位向量；`[31]` 表示 CPU 已读取向量指向的入口，
`[23:16]` 为当时的数据字节。例如 `E0788123` 表示向量 `$8123`，
入口处读到 `$78`。这只记录实际采样，不修改 CPU 或内存行为。

用 `fpga/sim/nes/rom_stream_tb.sv` 从原目录只读重放了 12 个有代表性的文件，
逐字节比对 GameLoader 的地址和值（含普通/Trainer ROM、不同 mapper 和 2 MiB PRG）。
这验证了加载器的写入请求，不等同于真实 SDRAM 或整机启动测试。
