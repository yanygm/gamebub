# Game Bub v1.1.0-beta5 界面文案中英对照表

范围：`v1.1.0-beta5` 固件中**用户可见**的硬编码英文文案（Slint 界面 + Rust 侧设置项/通知/错误信息）。
未翻译并保持原样的内容：按键标识（`a` / `b` / `home` / `Start` / `l` / `r` 等）、事件名、文件路径、URL、品牌与产品名（Game Bub、FlashGBX、Game Boy Player、NDS 等）、日志与调试文本。

## 1. 主界面 / 通用

| 位置 | 英文原文 | 中文译文 |
| --- | --- | --- |
| `common.slint` 通知默认值 | I am a notification! | 我是一条通知！ |
| `common.slint` 设计预览 | list | 列表 |
| `common.slint` 设计预览 | Low / Medium / High | 低 / 中 / 高 |
| `common.slint` 设计预览 | check 1 / check 2 / check 3 | 复选框 1 / 复选框 2 / 复选框 3 |
| `common.slint` 设计预览 | subpage | 子页面 |
| `common.slint` 设计预览 | datetime | 日期时间 |
| `main_menu.slint` | Run Cartridge | 运行卡带 |
| `main_menu.slint` | Cores | 核心 |
| `main_menu.slint` | No microSD card | 未检测到 microSD 卡 |
| `main_menu.slint` | Settings | 设置 |
| `main_menu.slint` | Tools | 工具 |
| `settings.slint` 标题 | Settings | 设置 |
| `settings.slint` / 多处 | Back | 返回 |
| `settings.slint` / 多处 | Select | 选择 |
| `cores.slint` 标题 | Cores | 核心 |
| `error.slint` 标题 | Error | 错误 |
| `error.slint` | Press START to reboot | 按下 START 键重启 |
| 各处加载框 | Loading... | 加载中... |
| `datetime.slint` | PM / AM | 下午 / 上午 |

## 2. 电源菜单 / 游戏内菜单

| 位置 | 英文原文 | 中文译文 |
| --- | --- | --- |
| `power_menu.slint` | Power Off | 关机 |
| `power_menu.slint` | Reboot | 重启 |
| `power_menu.slint` | Close | 关闭 |
| `game.slint` 侧边栏 | Return | 返回 |
| `game.slint` 侧边栏 | Settings > | 设置 > |
| `game.slint` 侧边栏 | Reset | 重置 |
| `game.slint` 侧边栏 | Exit Core | 退出核心 |

## 3. 工具页

| 位置 | 英文原文 | 中文译文 |
| --- | --- | --- |
| `tools.slint` 标题 | Tools | 工具 |
| 工具列表 | Mount SD Card over USB | 通过 USB 挂载 SD 卡 |
| 工具列表 | FlashGBX Cartridge Backup / Restore | FlashGBX 卡带备份 / 恢复 |
| 工具列表 | Debug battery info | 调试电池信息 |
| | Now exposing the SD card as USB drive | 正在将 SD 卡作为 USB 驱动器共享 |
| | Error: no SD card mounted | 错误：未挂载 SD 卡 |
| | Exit | 退出 |
| | Cartridge Backup and Restore Mode\n\nConnect Game Bub to a computer running FlashGBX\nSee the User Guide for more information | 卡带备份与恢复模式\n\n将 Game Bub 连接到运行 FlashGBX 的电脑\n更多信息请参阅用户指南 |
| | Battery Info | 电池信息 |
| 电池字段 | Charging: | 充电中： |
| 电池字段 | VBUS Good: | VBUS 正常： |
| 电池字段 | Voltage: | 电压： |
| 电池字段 | Level: | 电量： |
| 电池字段 | Current: | 电流： |
| 电池取值 | yes / no | 是 / 否 |

## 4. 设置页

| 位置 | 英文原文 | 中文译文 |
| --- | --- | --- |
| `settings.rs` 根菜单 | About | 关于 |
| `settings.rs` 根菜单 | General | 常规 |
| `settings.rs` 根菜单 | Dock | 底座 |
| `settings.rs` 根菜单 | Core: GB / GBC | 核心：GB / GBC |
| `settings.rs` 根菜单 | Core: GBA | 核心：GBA |
| 常规页 | Date and Time (UTC) | 日期和时间（UTC） |
| 常规页 | Startup Action | 启动动作 |
| 常规页 选项 | Main Menu / Run Cartridge | 主菜单 / 运行卡带 |
| 常规页 | Require long press to power on (*) | 开机需长按电源键 (*) |
| 常规页 | Auto-dim screen on inactivity | 无操作时自动调暗屏幕 |
| 常规页 选项 | 1 min / 3 min / 5 min / Never | 1 分钟 / 3 分钟 / 5 分钟 / 从不 |
| 底座页 | Swap A/B and X/Y | 交换 A/B 与 X/Y 按键 |
| 底座页 | Use built-in screen when docked | 连接底座时使用内置屏幕 |
| GB / GBC 页 | Enable GB mode | 启用 GB 模式 |
| GB / GBC 页 | GBC Color Corrections | GBC 色彩校正 |
| GB / GBC 页 选项 | None / GBC / GBA / GBA SP | 无 / GBC / GBA / GBA SP |
| GB / GBC 页 | GB Color Palette | GB 调色板 |
| GB / GBC 页 选项 | Grayscale / DMG Green / GB Pocket | 灰度 / DMG 绿 / GB Pocket |
| GBA 页 | Color Corrections | 色彩校正 |
| GBA 页 选项 | None / GBA / GBA SP / NDS / NDS Lite / NSO GBA | 无 / GBA / GBA SP / NDS / NDS Lite / NSO GBA |
| GBA 页 | Enable Game Boy Player | 启用 Game Boy Player |
| GBA 页 | Warn about missing BIOS | 缺少 BIOS 时提醒 |

## 5. 关于 / 核心页

| 位置 | 英文原文 | 中文译文 |
| --- | --- | --- |
| `about.slint` 标题 | About | 关于 |
| 关于页 | Device serial: | 设备序列号： |
| 关于页 | Hardware version: | 硬件版本： |
| 关于页 | Firmware version: | 固件版本： |
| 关于页 | Dock serial: | 底座序列号： |
| 关于页 | Dock firmware version: | 底座固件版本： |
| 关于页 许可声明 | Game Bub™ is a trademark of Second Bedroom LLC. ... visit docs.gamebub.net. | Game Bub™ 是 Second Bedroom LLC 的商标。……请访问 docs.gamebub.net。 |
| `core_detail.slint` | Name: | 名称： |
| `core_detail.slint` | Author: | 作者： |
| `core_detail.slint` | Run Core | 运行核心 |
| `core_detail.slint` | Back | 返回 |
| `core_error.slint` | Core Error | 核心错误 |
| `core_error.slint` | Confirm | 确认 |
| `core_file_select.slint` | Up | 上一级 |
| `cores.rs` | [No Selection] | [未选择] |
| `cores.rs` | Select {label} | 选择{label} |
| `gba/mod.rs` 文件标签 | Config Override | 配置覆盖 |
| `gba/mod.rs` / `gameboy/mod.rs` 文件标签 | Save | 存档 |
| `gameboy/mod.rs` 核心设置 | Enable GB Mode | 启用 GB 模式 |
| `gameboy/mod.rs` 核心设置 | GB Color Palette | GB 调色板 |
| `gba/mod.rs` 核心设置 | Color Corrections | 色彩校正 |
| `gba/mod.rs` 核心设置 | Enable Game Boy Player | 启用 Game Boy Player |

## 6. 首次设置向导（Setup）

| 位置 | 英文原文 | 中文译文 |
| --- | --- | --- |
| 教程步骤 | Press to Confirm | 按下以确认 |
| 教程步骤 | Press to go Back | 按下以返回 |
| 教程步骤 | Press to open Power menu | 按下以打开电源菜单 |
| 教程步骤 | Press to go Home | 按下以返回主菜单 |
| 教程步骤 | Press to adjust volume | 按下以调节音量 |
| 教程步骤 | Press Home + Volume to adjust brightness | 同时按下 Home + 音量键以调节亮度 |
| | Continue | 继续 |
| | Scroll | 滚动 |
| | Begin Tutorial | 开始教程 |
| | Exit Setup | 退出设置 |
| | Legal & Regulatory Information | 法律与合规信息 |
| | Read the full user guide at | 完整用户指南请访问 |
| | Check for software updates at | 软件更新请访问 |
| 法律声明全文 | Game Bub™ is a trademark of Second Bedroom LLC. ... understand how to operate this device safely. | Game Bub™ 是 Second Bedroom LLC 的商标。……以了解如何安全操作本设备。 |

> 法律声明中的 URL、许可证名（GPLv3 / CERN-OHL-S）、型号（BUB-HANDHELD-01）和 FCC ID（2AC7Z-ESPS3MINI1）均按原文保留。

## 7. 通知

| 位置 | 英文原文 | 中文译文 |
| --- | --- | --- |
| `ui/state/mod.rs` | Firmware updated to {} | 固件已更新至 {} |
| `input/mod.rs` | Gamepad connected | 手柄已连接 |
| `input/mod.rs` | Gamepad disconnected | 手柄已断开 |
| `power.rs` | Low battery | 电量低 |
| `power.rs` | Critically low battery!\nShutting down... | 电量极低！\n正在关机... |
| `gba/mod.rs` | No GBA BIOS provided:\nsome games may have bugs\n(see User Guide) | 未提供 GBA BIOS：\n部分游戏可能出现问题\n（请参阅用户指南） |

## 8. 错误提示（会显示在错误页/核心错误页）

| 位置 | 英文原文 | 中文译文 |
| --- | --- | --- |
| `core/error.rs` | Cannot open file {0} | 无法打开文件 {0} |
| `core/error.rs` | Failed to load file {0}:\n{1} | 加载文件 {0} 失败：\n{1} |
| `core/error.rs` | Failed to save file {0}:\n{1} | 保存文件 {0} 失败：\n{1} |
| `core/error.rs` | File {0} wrong size:\nExpected {1} bytes\nActually {2} bytes | 文件 {0} 大小错误：\n期望 {1} 字节\n实际 {2} 字节 |
| `core/error.rs` | File {0} too big:\nMaximum {1} bytes\nActually {2} bytes | 文件 {0} 过大：\n最大 {1} 字节\n实际 {2} 字节 |
| `core/error.rs` | Core command {0:04X} timed out | 核心命令 {0:04X} 超时 |
| `core/error.rs` | Core command {0:04X} failed | 核心命令 {0:04X} 失败 |
| `core/error.rs` | Timed out waiting for core to be ready | 等待核心就绪超时 |
| `core/files.rs` | I/O error | I/O 错误 |
| `core/files.rs` | Sync failed | 同步失败 |
| `core/files.rs` | Open failed | 打开失败 |
| `core/files.rs` | Write failed | 写入失败 |
| `core/files.rs` | Truncate failed | 截断失败 |
| `core/file_selection.rs` | Error listing directory:\n{} | 读取目录失败：\n{} |
| `core/file_selection.rs` | More than {N} items in directory:\nsome items will be hidden | 目录中的项目超过 {N} 个：\n部分项目将被隐藏 |
| `core/info.rs` | Invalid core ID '{id}' | 无效的核心 ID「{id}」 |
| `core/info.rs` | Missing core.json in /cores/{id} | /cores/{id} 中缺少 core.json |
| `core/info.rs` | Core requires firmware {} or later\n(installed: {}) | 核心需要固件 {} 或更高版本\n（当前：{}） |
| `core/info.rs` | core.json: metadata.id '{}' does not match dir '{id}' | core.json：metadata.id「{}」与目录「{id}」不匹配 |
| `core/info.rs` | core.json: metadata name and author cannot be empty | core.json：metadata 中的名称和作者不能为空 |
| `core/info.rs` | core.json: no bitstream for target '{target}' | core.json：没有适用于目标「{target}」的比特流 |
| `core/info.rs` | core.json: invalid bitstream filename '{bitstream}' | core.json：比特流文件名「{bitstream}」无效 |
| `core/info.rs` | core.json: bitstream '{bitstream}' not found | core.json：未找到比特流「{bitstream}」 |
| `core/info.rs` | files.json: duplicate file id {id} | files.json：文件 ID {id} 重复 |
| `core/info.rs` | files.json [id={id}]:\nmust set exactly one of filename, user_selected, or dependent_on_0 | files.json [id={id}]：\nfilename、user_selected、dependent_on_0 必须且只能设置一项 |
| `core/info.rs` | files.json [id={id}]:\ninvalid file extension | files.json [id={id}]：\n文件扩展名无效 |
| `core/info.rs` | files.json [id={id}]:\nuser_selected requires extensions | files.json [id={id}]：\nuser_selected 需要设置 extensions |
| `core/info.rs` | files.json [id={id}]:\ninvalid filename '{filename}' | files.json [id={id}]：\n文件名「{filename}」无效 |
| `core/info.rs` | files.json [id={id}]:\ninvalid dependent_on_0 configuration | files.json [id={id}]：\ndependent_on_0 配置无效 |
| `core/info.rs` | files.json [id={id}]:\ninvalid max_transfer_speed {} | files.json [id={id}]：\nmax_transfer_speed {} 无效 |
| `core/info.rs` | files.json [id={id}]: invalid address 0x... | files.json [id={id}]：地址 0x... 无效 |
| `core/info.rs` | settings.json: duplicate setting id {id} | settings.json：设置 ID {id} 重复 |
| `core/info.rs` | settings.json [id={id}]:\ninvalid address 0x... | settings.json [id={id}]：\n地址 0x... 无效 |
| `core/info.rs` | settings.json [id={id}]:\ninvalid default value 0x... | settings.json [id={id}]：\n默认值 0x... 无效 |
| `core/info.rs` | Failed to open {filename}: {e} | 打开 {filename} 失败：{e} |
| `core/info.rs` | Invalid {filename}: {e} | {filename} 无效：{e} |
| `core/info.rs` | a list with at most {MAX} items | 最多包含 {MAX} 项的列表 |
| `core/info.rs` | too many items (max {MAX}) | 项目过多（最多 {MAX} 项） |
| `core/info.rs` | expected int or hex string | 应为整数或十六进制字符串 |
| `gba/mod.rs` | I/O error / FPGA error | I/O 错误 / FPGA 错误 |
| `gameboy/mod.rs` | unsupported cartridge type {0} | 不支持的卡带类型 {0} |
| `gameboy/mod.rs` | I/O error / FPGA error | I/O 错误 / FPGA 错误 |

## 9. 有意保留英文的内容

- 按键与事件名：`a`、`b`、`x`、`home`、`Start`、`Home`、`l`、`r`、`dpad-down`、`VolUp`、`VolDown`、`Power`
- 文件路径与 URL：`/sdcard/`、`gamebub.net`、`docs.gamebub.net`、`update.gamebub.net`、`support@gamebub.net`
- 品牌/型号/专有名词：Game Bub、Second Bedroom LLC、FlashGBX、Game Boy / Game Boy Color、Game Boy Advance、Game Boy Player、NDS、NDS Lite、NSO GBA、GBA SP、DMG Green、GB Pocket、BUB-HANDHELD-01、FCC ID、CE、RoHS、RED、GPLv3、CERN-OHL-S
- 技术缩写：ROM、BIOS、USB、SD、VBUS、UTC、I/O、FPGA、core.json / files.json / settings.json 及其字段名
- 日志、`debug!()`、`panic!()`、`expect()` 文本
