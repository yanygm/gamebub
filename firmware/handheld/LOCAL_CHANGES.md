# 本地改动记录与主线同步指南

> 记录本仓库相对上游 `elipsitz/gamebub` 的全部本地改动，供下次主线升级时逐项恢复。
> 记录日期：2026-12-04。配套补丁位于 `patches/` 目录。

## 1. 基线与版本

| 项目 | 值 |
| --- | --- |
| 上游仓库 | https://github.com/elipsitz/gamebub |
| 上游分支 / 提交 | `v1.1-beta` @ `5fea4639fc638c003d11af91559166e17140d01e`（2026-11-24，`firmware: Increase FatFs fast-seek cluster map size`） |
| 本地仓库（已统一） | https://github.com/yanygm/gamebub/tree/v1.1-beta |
| 本地分支 | `v1.1-beta`（原 `yanygm/handheld` 的 `main` 与 `yanygm/MegaDrive` 均已删除，内容并入此分支；原提交 `3197d4d` 仅作历史记录） |
| 升级前备份分支 | `backup/pre-v1.1-beta5` @ `be2e43a`（历史记录，原仓库已删除） |
| 目录映射 | 统一仓库根目录 = 上游 `gamebub` 根目录；固件在 `firmware/handheld/`，FPGA 在 `fpga/`，workflows 在 `.github/workflows/` |
| 版本命名 | `1.1.0-beta5` 为本地指定名称；上游无 beta5 标签或 release |

## 2. 已提交的本地改动（相对上游，12 个文件）

对应补丁：`patches/00-local-cjk-infra-vs-v1.1-beta.patch`（在纯净上游 `firmware/handheld/` 上通过 `git apply --check`）。

| 文件 | 改动用途 |
| --- | --- |
| `Cargo.toml` | 版本改为 `1.1.0-beta5`；`slint` / `slint-build` 从 `~1.12.1` 固定为 `=1.12.1`（补丁要求精确版本）；新增构建依赖 `regex = "1.13.1"` |
| `Cargo.lock` | 同步版本号与 `regex` 依赖；`i-slint-core` 去掉 `source` + `checksum` 两行以指向本地补丁。注意：普通 `cargo build` 会把这两行写回，必须用 `build_fusion_pixel_full.sh` 编译或手工还原 |
| `build.rs` | 调用 Slint 编译时嵌入字体；编译后剥离 36,558 码点的隐藏覆盖文本；在 `GAMEBUB_PACK_FUSION_PIXEL` 开启时把字形位图按 1 bit/像素重新打包（4,202,706 → 551,744 字节）；注入 `GIT_COMMIT` |
| `build_fusion_pixel_full.sh` | 建立隔离 `CARGO_HOME`，把 `patches/i-slint-core-1.12.1-bitpacked-alpha.patch` 打到缓存的 `i-slint-core-1.12.1`，再带位打包环境变量构建 |
| `download_fusion_pixel_font.sh` | 下载 Fusion Pixel 12px zh_hans 字体到 `res/fonts/`（字体二进制不入库） |
| `make_uf2.py` | 把 ESP32-S3 app image 封装为 UF2，写入硬件版本和产品类型标签、提交哈希 |
| `patches/i-slint-core-1.12.1-bitpacked-alpha.patch` | Slint 软件渲染器位打包 alpha 补丁，支撑中文字体压缩 |
| `res/ui/fusion_pixel_full_coverage.slint` | 隐藏的 `Text` 组件，覆盖字体全部 36,558 个码点，确保构建期生成所有汉字字形 |
| `res/ui/common.slint` | 引入 Fusion Pixel 字体和覆盖组件（替代上游 Ark Pixel 字体导入） |
| `res/ui/main.slint` | 默认字体族改为 `Fusion Pixel 12px Prop zh_hans`，导入覆盖组件 |
| `.gitignore` | 忽略 `target/`、`.workbuddy/`、`.DS_Store`、`gamebub-*.uf2` |
| `README.md` | 占位说明（内容仅 `handheld`） |

### CI 文件（位于仓库根目录，不在上述补丁内）

| 文件 | 改动用途 |
| --- | --- |
| `.github/workflows/build_cjk.yml`（新增） | CJK 固件构建流水线，产物名 `gamebub-cjk-${revision}.uf2`，已改为 `gamebub-cjk-rev4_v1.1.0-beta5.uf2` |
| `.github/workflows/rust_ci.yml`（相对上游修改） | 固定工具链为 `1.93.0.0`；新增 `esp` 工具链别名步骤（避免 `custom toolchain 'esp' is not installed`）；删除 `working-directory: firmware/handheld`（因本地仓库根目录即固件目录）。**同步回上游时必须保留 `working-directory: firmware/handheld`**，并只合并工具链相关改动 |

## 3. 未提交的 UI 中文化改动（26 个源码文件 + 1 个文档）

对应补丁：`patches/01-local-ui-zh-cn.patch`（在当前 `HEAD` 上通过 `git apply --check`），对照表见 `UI_TEXT_ZH_CN.md`。

### Slint 界面（15 个）

| 文件 | 主要改动 |
| --- | --- |
| `res/ui/common.slint` | 示例属性与示例设置项的英文占位文案 |
| `res/ui/components/power_menu.slint` | 电源菜单：关机 / 重启 / 关闭 |
| `res/ui/screens/main_menu.slint` | 主菜单：运行卡带、核心、未检测到 microSD 卡、设置、工具 |
| `res/ui/screens/game.slint` | 游戏菜单：返回、设置、重置、退出核心；加载中 |
| `res/ui/screens/error.slint` | 错误页标题与「按 START 重启」 |
| `res/ui/screens/about.slint` | 关于页标题、设备/固件/底座信息字段、版权与许可证说明、返回 |
| `res/ui/screens/setup.slint` | 首次设置向导全部步骤、法律与合规声明、滚动/继续/退出教程提示 |
| `res/ui/screens/tools/tools.slint` | 工具页全部文案：USB 挂载 SD 卡、卡带备份/恢复、电池信息、充电状态等 |
| `res/ui/screens/settings/settings.slint` | 设置页标题与返回/选择提示 |
| `res/ui/screens/settings/datetime.slint` | AM / PM → 上午 / 下午 |
| `res/ui/screens/cores/cores.slint` | 核心页标题 |
| `res/ui/screens/cores/core_detail.slint` | 名称/作者字段、运行核心、返回 |
| `res/ui/screens/cores/core_error.slint` | 核心错误标题与确认 |
| `res/ui/screens/cores/core_file_select.slint` | 文件选择页返回/上级/选择提示、加载中 |
| `res/ui/screens/cores/core_list.slint` | 核心列表加载中、返回/选择提示 |

### Rust 侧（11 个）

| 文件 | 主要改动 |
| --- | --- |
| `src/ui/state/settings.rs` | 设置页所有条目、选项与标题（常规、底座、GB/GBC、GBA 核心设置） |
| `src/ui/state/cores.rs` | 核心标题、「未选择」、选择核心标题 |
| `src/ui/state/mod.rs` | 固件更新通知 |
| `src/core/error.rs` | 会通过界面显示的核心加载错误枚举文案 |
| `src/core/info.rs` | `core.json` / `files.json` / `settings.json` 的校验与加载错误信息（开发者日志保持英文） |
| `src/core/files.rs` | 文件读写失败原因（I/O、同步、打开、写入、截断） |
| `src/core/file_selection.rs` | 目录列举错误、目录项过多提示 |
| `src/input/mod.rs` | 手柄连接 / 断开通知 |
| `src/power.rs` | 低电量 / 电量极低关机通知 |
| `src/bitstream/gba/mod.rs` | GBA 内建核心的设置项、BIOS 缺失提示、I/O/FPGA 错误 |
| `src/bitstream/gameboy/mod.rs` | GB/GBC 内建核心的设置项、卡带类型不支持、I/O/FPGA 错误 |

有意保留英文：按键与事件名（`a`/`b`/`home`/`Start`）、路径与 URL、品牌与型号名（Game Bub、FlashGBX、Game Boy Player、NDS 等）、JSON 字段名、日志与调试文本。

## 4. 字体与生成文件（不入库）

| 文件 / 目录 | 说明 |
| --- | --- |
| `res/fonts/fusion-pixel-12px-proportional-zh_hans.ttf` | 由 `download_fusion_pixel_font.sh` 下载，`res/fonts/.gitignore` 忽略；同步后需重新下载 |
| `res/fonts/ark-pixel-*.ttf` | 上游跟踪，本地未跟踪；不影响构建，Slint 字体导入已改为 Fusion Pixel |
| `res/fonts/FUSION_PIXEL_LICENSE-OFL` | 字体许可证，已入库 |
| `target/` | 构建输出，含被打补丁的 Slint 源码副本与隔离 `CARGO_HOME` |
| `gamebub-*.uf2`、`*.bin` | 固件产物，未入库 |
| `.DS_Store`、`.workbuddy/`、`归档.zip` | 本地临时文件，未入库 |

当前中文固件产物：`gamebub-rev4_v1.1.0-beta5-zh.uf2`，SHA-256 `93c0445653873aec718c017ba1c7b86a1d2c41f3224c657d287d76ddea559a87`。

## 5. 下次同步主线的步骤

1. 保留本文件、`UI_TEXT_ZH_CN.md` 和 `patches/` 下的三个补丁；提交或另存后清空工作区。
2. 拉取上游新提交，仅同步 `firmware/handheld/` 下的源码与配置；CI 工作流单独处理（见第 2 节说明）。
3. 在 `firmware/handheld/` 根目录依次应用补丁：
   ```bash
   git apply ../patches/00-local-cjk-infra-vs-v1.1-beta.patch   # 按实际相对路径调整
   git apply ../patches/01-local-ui-zh-cn.patch
   ```
   若上游改动了同一批行，先 `git apply --3way`，冲突处按对照表手工合并。
4. 重新下载字体：`bash download_fusion_pixel_font.sh`。
5. 先跑一次 `cargo build --release --features=rev4` 缓存依赖，再跑 `bash build_fusion_pixel_full.sh --release --features=rev4`（只有后者会打位打包补丁）。
6. 若普通构建改写了 `Cargo.lock` 中 `i-slint-core` 的 `source`/`checksum` 两行，按第 2 节说明还原。
7. 校验新增汉字是否都在字体码表内：解析 `res/ui/fusion_pixel_full_coverage.slint` 中的 `\\u{...}` 码点，与 `res/ui/*.slint` 和 `src/**/*.rs` 中实际使用的汉字求差集（2026-12-04 校验结果为 354 个字符全部覆盖）。
8. 打包 UF2：用 ESP-IDF 的 `esptool.py elf2image --flash_mode dio --flash_freq 80m --flash_size 8MB` 生成 `handheld.bin`，再 `python3 make_uf2.py handheld.bin <输出.uf2> --base 0x100000 --hardware-major 4 --product 1 --commit <HEAD>`。

### 补丁校验命令

```bash
# 00 号补丁：对纯净上游 firmware/handheld/ 校验
cd <upstream>/firmware/handheld && git apply --check /path/to/patches/00-local-cjk-infra-vs-v1.1-beta.patch

# 01 号补丁：对本地当前 HEAD 校验（已通过）
cd <unified>/firmware/handheld && git apply --check patches/01-local-ui-zh-cn.patch
```

`patches/i-slint-core-1.12.1-bitpacked-alpha.patch` 由 `build_fusion_pixel_full.sh` 自动应用，不要手工重复打。
