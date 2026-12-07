# MegaDrive 上游对照审查

## 对照基准

- [Genesis_MiSTer `adc0c42`](https://github.com/MiSTer-devel/Genesis_MiSTer/tree/adc0c42cfb1fa5d484cc8566767f7d68982bc44a)：基于 fpgagen，与本移植对照功能、区域和存档行为，不能逐文件互换。
- [Megadrive_MiSTer `1b3f21f`](https://github.com/MiSTer-devel/Megadrive_MiSTer/tree/1b3f21f4dc958a3e133c40e1828ba531b87a56f9)：实际 Nuked‑MD 上游，与本移植对照芯片 RTL、HAL 和总线。`rtl/nuked-md/` 下 23 个 Verilog / 微码文件按 Git blob 比较，22 个一致；唯一差异为本移植原有的 `z80.v` 指令 PLA 加一级寄存器的时序改动，保留并增加启动回归。

## 项目校验与修正

| 路径 | 校验结果 |
|---|---|
| 68000 / Z80 / VDP | 68000 两套微码文件显式列入 Vivado 工程，不再依赖搜索路径。合成测试 ROM 从 68000 复位向量启动、执行代码并初始化 Z80；Z80 从自身 RAM 运行、写入标记并驱动 PSG。CPU 直写 VRAM 和 ROM→VRAM DMA 都能画出三色图块。 |
| 时钟 / 视频 | Nuked‑MD 使用上游 107.386 MHz MCLK2；Game Bub 的 SDRAM、SRAM 和视频音频调理仍是 53.693 MHz。采用上游 VDP 的提前读和第二垂直同步信号。测试 NTSC 约 59.92 fps。Rev4 LCD 1×/2× 保留；CRAM 点状噪点开关极性与上游对齐。 |
| 卡带 / 区域 | 小 ROM 按上游 ROM 地址位掩码镜像；不改变 SRAM 与扩展 ROM 片选判断。Auto 读取 ROM `$1F0` 区域字段，默认为美版→欧版→日版，手动设置保留。PAL 会切换视频区域，但尚未像 MiSTer 一样动态微调主时钟。 |
| SRAM / 主机 | Game Bub `FILE_READ_START` 现在返回存档字节数，而不是留下 `0x0302`（否则固件可能把存档截成 770 字节）。有改动才写入 64 KiB 原始 SRAM，暂停时可保存，失败可重试。未核对与其他模拟器的奇偶字节 `.srm` 格式互换。 |
| 音频 / 手柄 | FM 按时隙累加，PSG 低通，混音限幅；已验证 Z80 驱动的 PSG 音调能通过滤波输出。当前只接入一个 Game Bub 手柄，P2 不再镜像 P1。 |
| 构建 | Rev4 Chisel elaboration 和 Verilator 回归可用 `bash fpga/scripts/check_megadrive.sh` 复验。Vivado 构建新增生成 bitstream 前的布线后 setup/hold 检查，并写出 `megadrive_post_route_timing.rpt`。尚未在 Vivado 中执行此检查，也未生成新 `.bit`。 |

## 尚未达到上游等价的范围

普通原始 MD 卡带是当前验证重点，不等于 MiSTer 的完整功能：SVP、EEPROM、J‑Cart、Team Player、MD+、TMSS、特殊换页卡带、SMS 的完整卡带接线及其 FM 芯片都未达到上游等价。`.sms` 入口仍属实验。仿真使用的是合成测试 ROM 和延迟内存模型，不能代替物理 SDRAM、显示和音频硬件验证。

仓库全量 Scala 测试没有全绿：本次全量运行有 13 个 GBA ARM7TDMI 断言失败，SNES 存档程序测试读取到 0 字节的 `snes_savestates.bin`，GB/SPI 的旧 chiseltest 套件因 `MaybeAspectPhase` 类缺失中止。上述非 MegaDrive 逻辑未改动；MegaDrive 专项应单独查看。
