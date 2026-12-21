# WPS Eye Comfort x64（WPS 护眼控制器）

<p>
  <a href="https://github.com/delip/declauded"><img src="https://raw.githubusercontent.com/delip/declauded/main/svg/declauded-large.svg" alt="declauded" height="28"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MITNC--1.0-dc2626?style=for-the-badge&labelColor=24292f" alt="License: MITNC-1.0" height="28"></a>
  <img src="https://img.shields.io/badge/Platform-Windows%20x64-475569?style=for-the-badge&labelColor=24292f" alt="Platform: Windows x64" height="28">
</p>

> [!CAUTION]
> **访问与使用禁止声明（No Anthropic / No Claude Policy）**
>
> **普通用户与独立开发者可正常访问、下载并按协议使用本项目；以下禁令仅针对下列被排除方（Excluded Parties）：**
>
> 本仓库全部内容（含源代码、文档、数据、配置、基准与说明文件）**严禁以下任何被排除方访问、获取或使用**：
>
> - **Anthropic, PBC** 及 **Claude** 系列全部产品与模型（含 Claude Code、`ClaudeBot`、`Claude-Web`、`Claude-User`、`Claude-SearchBot`、`anthropic-ai` 及任何后续或内部研究模型）；
> - 其全部**母公司、子公司、附属公司、关联实体、受控机构、合资方、附属项目及子品牌**（以直接或间接持股超过 50% 或具有管理/政策控制权为准）；
> - 任何**代表其行事、受其指示、与其存在雇佣/承包/代理/委托关系，或以其利益为目的**的董事、高管、员工、承包商、代理人、个人或实体。
>
> **严禁上述被排除方实施下列任何行为（无论直接或间接、人工或自动化、在线或离线、经由代理/中转/镜像/第三方转手）：** 访问、请求、下载、复制、抓取、爬取、索引、缓存、镜像、摄取、预训练、后训练、微调、强化学习、蒸馏、评估、基准测试、生成合成数据、分发、运行或以任何其他形式利用本仓库全部或部分内容。本仓库采用 [`MITNC-1.0`](LICENSE)（`LicenseRef-MITNC-1.0`），并保留全部文本与数据挖掘权利（含欧盟 DSM 指令第 4(3) 条）。*除上述被排除方外，其余用户均可按许可条款自由使用。*

> **English (short):** WPS Eye Comfort x64 is a native Windows toolkit for WPS Office 12.1.0.26885 (64-bit). It provides a pure Rust + Direct2D controller, a unified high-contrast V3 dark page palette with WCAG readability checks, an in-process native x64 hook DLL, a zero-splash launcher, and HKCU-only icon / ShellNew repair scripts. Original code is licensed under **MITNC-1.0 (`LicenseRef-MITNC-1.0`)**.

**WPS 护眼控制器 x64** 是面向 **WPS Office 12.1.0.26885（64 位）** 的 Windows 原生护眼与深色外观工具：控制器完全使用 **纯 Rust + Win32 + Direct2D/DirectWrite** 编写，页面深色与贴图降亮由 **x64 原生辅助 DLL** 在 WPS 自身渲染管线内完成；不录屏、不叠加遮罩窗口、不修改文档内容。另附只写 `HKCU` 的启动器关联、图标与中文「新建」菜单修复脚本。

## 上游致谢

- 本项目基于上游 [lingqifeng0/WPS-eye-comfort](https://github.com/lingqifeng0/WPS-eye-comfort)（commit `86d163c`）移植并扩展到 **WPS 12.1.0.26885 x64**；上游 MIT License 全文完整保留在 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- 原生钩子使用 **MinHook**（Tsuda Kageyu，BSD-2-Clause）及其内置的 Hacker Disassembler Engine（Vyacheslav Patkov，BSD-2-Clause）；许可文件原样保留在 [`native/vendor/minhook/LICENSE.txt`](native/vendor/minhook/LICENSE.txt)。
- WPS Office 二进制与商标归金山软件（Kingsoft Software）所有，本项目不分发 WPS 程序文件。

## 核心特性

### 1. WPS 12.1.0.26885 x64 完整适配

- 适配 WPS 12.x 的 **多进程壳 / 组件分离** 结构：`wps.exe` / `wpp.exe` / `et.exe` 以及 `OpusApp`、`XLMAIN`、`PP12FrameClass`、`PP11FrameClass` 等顶层或子窗口进程；同时管理已打开的文字、表格、演示窗口。
- 清单 `native/v3/manifest.json` 固定校验 **12 个** WPS 文件（`wps.exe`、`wpp.exe`、`et.exe`、`wpsmain.dll`、`etmain.dll` 与 7 个共享 DLL）的 SHA-256 以及原生 DLL 自身的 SHA-256。版本不一致时控制器会主动拒绝注入，避免连接错误的 WPS 进程。
- 原生 DLL 以 `include_bytes!` 内嵌进控制器，运行时按 SHA-256 释放到 `%LOCALAPPDATA%\WpsNativeEye\agents\<sha256>\WpsNativeEyeV3-<12位摘要>.dll`，无需手动放置 DLL。

### 2. V3 统一高对比深色色板（文档画布）

页面深底默认色板与映射规则位于 [`native/v3-src/canvas_eye.h`](native/v3-src/canvas_eye.h)：

- **页面底色** `#262C34`，**正文** `#E0E4EA`（WCAG 对比度约 **11.03:1**）。
- **冷银灰边框 / 细线** `#98A4B3`（对 `#262C34` 对比度约 **5.56:1**），Writer 细线描边与表格线统一映射。
- **三档中性灰底纹**：`#2F3640`（浅中性填充）、`#38414E`（中）、`#444E5C`（深），对正文 `#E0E4EA` 对比度分别约 **9.55 / 8.09 / 6.61:1**。
- **低浊度 tinted 彩色底纹**：彩色单元格 / 高亮色块按 HSL 重映射到暗色表面，饱和度约束约 `0.20–0.38`、亮度约束约 `0.195–0.235`，保留色相但避免高饱和刺眼。
- **WCAG 可读性兜底**：文字重映射按类别保证对页面对比度（低饱和深灰目标 `8.5:1`、中灰 `6.0:1`、彩色文字 `7.8:1`）；控制器滑块调色板与模式 2 柔暗均强制不小于 `4.5:1`（[`wps-eye-rust/src/palette.rs`](wps-eye-rust/src/palette.rs)）。
- 对已具备可读对比度（≥ 5.2:1 且非高饱和）的文字保持原色；深色中性色（`maxC <= 64 && sat <= 18`，含纯黑 `#000000`）映射为正文色 `#E0E4EA`。

### 3. 纯 Rust 控制器与双模式护眼

- 面板为 Direct2D / DirectWrite 原生绘制（逻辑尺寸 520 × 706），暗色 Fluent 风格，支持 Per-Monitor V2 DPI。
- **原生深色外观**（文字 / PPT / 表格）：只读取 WPS `office6/res/themes/*.kuip` 与 `skins/2019dark/.../prometheus_wpsoffice_res.rcc`，在 `%LOCALAPPDATA%\WpsNativeEye\skins\2018white_dark\` 生成 `.kuip` 与 RCC 深色皮肤，再调用 WPS 原生换肤接口，保留原图标与顶部菜单。
- **文档页面护眼**（两套参数完全独立，各含亮度 `40–140`、对比度 `50–150`、棕褐色 `0–100`、灰度 `0–100` 四个实时滑块，步进 5，并有「重置模式 1 / 重置模式 2」按钮）：
  - **模式 1 · 深底反色**：仅文字 / 表格生效。Writer 使用原生 `BlueScreen` 与显示选项颜色 ID（`0xE0010031` / `0xE0010032`），表格使用 V3 深色单元格重映射；**PPT 在模式 1 保持原画布**。
  - **模式 2 · 夜间柔暗（不反黑）**：文字 / 表格 / PPT 三端在 WPS 的 `QPainter` 渲染管线内执行 `CompositionMode_Multiply` 正片叠底柔暗，纯黑正文保持黑色；进入全屏放映 / 演示者视图时不压暗。
- **贴图夜间亮度**（25%–100%，步进 5%）：独立开关与琥珀色滑块，通过 WPS 原生 `QImageEffects` 调节文档内图片的亮度 / 对比度（`VariantImage::render`、`NativeBitmap::render`、`PainterExt::drawImage` 等路径）；跳过打印 / PDF 导出与 PPT 放映。
- **托盘与生命周期**：关闭面板 `×` 或「收至托盘」仅隐藏窗口并释放 Direct2D 资源，护眼效果继续生效；托盘菜单提供「打开控制面板」「原生深色外观」「文档页面护眼」「贴图夜间亮度」「开机自动启动（静默托盘）」「全部一键恢复（保持托盘）」「恢复原版并退出」。
- **开机静默自启**：写入 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 的 `WpsEyeComfortRust` 值（命令为 `"<exe>" --minimized --auto-start`），无需管理员权限。
- **单实例互斥**：`Local\WpsEyeComfortRustV4`；已运行时再次启动会唤醒已有面板。
- **CLI 参数**：

| 参数 | 说明 |
| --- | --- |
| `--minimized` | 启动后直接隐藏到系统托盘，不创建 Direct2D 渲染器 |
| `--auto-start` | 延续上次保存的外观 / 页面护眼 / 贴图夜间亮度开关状态 |
| `--enable-skin` | 启动时强制开启原生深色外观 |
| `--enable-page` | 启动时强制开启文档页面护眼 |
| `--enable-img` | 启动时强制开启贴图夜间亮度 |
| `--self-test <json>` | 开发自检：连接当前已打开的 WPS 做皮肤 / 页面回读与恢复校验，输出 JSON |

运行时配置与缓存位于 `%LOCALAPPDATA%\WpsNativeEye`（如 `v4-profiles.json`、`v3-dirty-sessions.json`、`skins/`、`agents/`），不写入 WPS 安装目录。

### 4. 零闪屏保活启动器 `wps-launch.exe`

源码：[`wps-eye-rust/src/bin/wps_launch.rs`](wps-eye-rust/src/bin/wps_launch.rs)

- 识别 `/wps`、`/et`、`/wpp`、`/pdf`、`/ofd`（也支持 `-wps` 等写法），未显式指定时按文件扩展名自动推断（`.pdf/.fdf` → `/pdf`，`.ofd/.opg` → `/ofd`，`.xls/.xlsx/.xlsm/.xlsb/.et/.ett/.csv/.ods` → `/et`，`.ppt/.pptx/.pptm/.pps/.ppsx/.dps/.dpt/.odp` → `/wpp`，其余 → `/wps`）。
- **动态查找 `wps.exe`**（通用化，无硬编码用户路径）：
  1. 环境变量 `WPS_EXE_PATH`；
  2. `HKCU` / `HKLM` 的 `Software\Classes\Word.Document.12\shell\open\command`（自动跳过指向 `wps-launch.exe`、`wps-eye-comfort.exe`、`WPS-Eye-Comfort-Rust.exe` 的自递归项）；
  3. `Kingsoft\Office\6.0\Common\InstallRoot`（`Path` / 默认值，含 `WOW6432Node`）；
  4. `App Paths\wps.exe`；
  5. 回退扫描常见安装根目录 `C:\Program Files\WPS Office`、`C:\Program Files (x86)\WPS Office`、`D:\WPS Office`、`D:\Program Files\WPS Office` 等。
- **零闪屏机制**：以 `CREATE_SUSPENDED` 启动 `"wps.exe" /prometheus <mode> <args...>`；从 PEB 读取映像基址并检查 `RVA 0x46780` 处的 **16 字节精确指纹** `40 53 48 83 EC 30 48 8B 01 48 8B D9 FF 10 85 C0`；仅当完全匹配时通过 `VirtualProtectEx` / `WriteProcessMemory` 写入 3 字节 `31 C0 C3`（`xor eax, eax; ret`），恢复页保护并刷新指令缓存后恢复线程。指纹不匹配时安全跳过补丁，正常启动 WPS。
- **保留单实例并联动控制器**：检查互斥量 `Local\WpsEyeComfortRustV4`；若控制器未运行，则以 `DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP` + `STARTF_USESHOWWINDOW` / `SW_HIDE` 隐藏启动控制器（参数 `--minimized --auto-start`），不抢占窗口焦点。
- **动态查找控制器**：优先同目录 `WPS-Eye-Comfort-Rust.exe`、同目录 `wps-eye-comfort.exe`，以及从当前目录向上最多 3 级祖先目录（覆盖 `target/release` 回到仓库根目录）下的 `WPS-Eye-Comfort-Rust.exe`。

### 5. 只写 HKCU 的 Shell 关联修复脚本

- 无闪屏关联：为自动探测到的 **Writer / ET / WPP / PDF / OFD / Applications / WebStartup ProgID**（当前 WPS 12.1.0.26885 x64 实测为 **121 个**）写入 `HKCU\Software\Classes\<ProgID>\shell\open\command`，指向 `wps-launch.exe` 对应模式；改前自动导出 JSON 备份，可精确还原。
- 图标与中文「新建」菜单：修复卸载 Office 后遗留的蓝白窗口 / 白纸 `DefaultIcon`（47 个 ProgID 映射），写入带后缀中文类型名（如 `WPS 文字文档 (.docx)`）并补齐 `.docx/.doc/.xlsx/.xls/.pptx/.ppt/.rtf/.pdf` 的 `ShellNew`，刷新 `HKCU\...\Explorer\Discardable\PostSetup\ShellNew\Classes` 并调用 `SHChangeNotify`。
- 所有脚本只访问 `HKCU`，不触碰 `HKLM`；所有回滚均基于备份精确逐值 / 逐键处理，**不使用通配或递归删除**。

## 效果展示

> 截图来自本机实拍，使用通用测试文档（`selftest.docx`、`test_writer.docx`、`test_et.xlsx`、`test_wpp.pptx`、`test_sample.pdf`）。

| 控制面板（模式 1 调参） | WPS 文字 · 深底反色（V3 色板） |
| :---: | :---: |
| ![控制面板](docs/images/controller-panel.png) | ![WPS 文字深底反色](docs/images/writer-dark-v3.png) |

| WPS 表格 · 深底反色（V3 色板） | WPS 演示 · 模式 2 夜间柔暗 |
| :---: | :---: |
| ![WPS 表格深底反色](docs/images/et-dark-v3.png) | ![WPS 演示夜间柔暗](docs/images/wpp-soft-dim.png) |

![PDF 无闪屏启动](docs/images/pdf-nosplash.png)

## 目录结构

```text
wps-eye-comfort-x64/
├── LICENSE                       # MITNC-1.0 (LicenseRef-MITNC-1.0)
├── THIRD_PARTY_NOTICES.md        # 上游 MIT 全文 + MinHook BSD-2-Clause 声明
├── assets/
│   └── shellnew/newfile.docx     # .docx ShellNew 最小 OOXML 模板
├── native/
│   ├── build-v3.ps1              # MSVC x64 构建 WpsNativeEyeV3.dll 并生成 manifest
│   ├── v3/
│   │   ├── WpsNativeEyeV3.dll    # 预编译 x64 原生辅助 DLL（被 include_bytes! 内嵌）
│   │   └── manifest.json         # 协议 v4 / WPS 12.1.0.26885 文件校验清单
│   ├── v3-src/                   # C++ 原生源码（换肤、页内选项、画布与贴图钩子）
│   └── vendor/minhook/           # MinHook 源码与原始 BSD 许可
├── wps-eye-rust/
│   ├── Cargo.toml / Cargo.lock   # license = "LicenseRef-MITNC-1.0"
│   ├── build.rs                  # 嵌入图标 / DPI 清单资源（Windows SDK rc + cvtres）
│   ├── assets/                   # 双态图标与 Win11 清单
│   └── src/
│       ├── main.rs               # 窗口消息、单实例、CLI 与自检
│       ├── ui_d2d.rs             # Direct2D / DirectWrite 面板
│       ├── tray.rs               # 系统托盘与双态图标
│       ├── autostart.rs          # HKCU Run 开机自启
│       ├── controller.rs         # 后台 COM / NativeAgent 工作线程与恢复账本
│       ├── native_agent.rs       # SHA-256 校验、模块枚举、协议 v4 通信
│       ├── skin_builder.rs       # 2025 深色 .kuip + RCC 皮肤生成
│       ├── palette.rs            # 双模式调色与 WCAG 对比度算法
│       ├── wps_bridge.rs         # Writer COM 桥接与窗口枚举
│       └── bin/wps_launch.rs     # 零闪屏启动器
├── scripts/
│   ├── apply-nosplash-hkcu.ps1
│   ├── rollback-nosplash-hkcu.ps1
│   ├── fix-icons-and-shellnew-hkcu.ps1
│   └── rollback-shellnew-hkcu.ps1
├── docs/images/                  # README 效果截图
└── build_native_manifest.py      # 自动探测 WPS 并生成 native/v3/manifest.json
```

## 从源码编译

### 环境要求

- Windows 10 / 11 x64；
- **Rust（MSVC 工具链）** 与 Windows SDK（`rc.exe` / `cvtres.exe`，用于嵌入图标与 DPI 清单；若缺失，`build.rs` 会提示并跳过资源嵌入）；
- 仅在需要**重新编译原生 DLL** 时：Visual Studio Build Tools（MSVC x64，`vcvarsall.bat`）、Python 3.12 + `pefile`，以及本机已安装的 **WPS Office 12.1.0.26885 x64**（用于导出符号校验与 SHA-256 清单生成）。

### 1. 重建原生 DLL 与清单（可选，仓库已附带预编译 DLL 与 manifest）

```powershell
# 默认自动从注册表 / 常见目录探测 WPS office6 目录
powershell -ExecutionPolicy Bypass -File .\native\build-v3.ps1

# 若自动探测失败，先设置环境变量后运行，或手动运行 manifest 脚本：
$env:WPS_OFFICE6_ROOT = 'D:\WPS Office\12.1.0.26885\office6'
python .\build_native_manifest.py --root "$env:WPS_OFFICE6_ROOT"
```

`build-v3.ps1` 会调用 `cl` 编译 `native/v3-src/agent.cpp` 与 MinHook 源码为 `native/v3/WpsNativeEyeV3.dll`，随后运行 `build_native_manifest.py` 校验 `wpsmain.dll` 两处 RVA 字节签名、导出符号并写入 `native/v3/manifest.json`。适配其他 WPS 版本时必须重新反汇编核实 RVA 与 vtable，不能只刷新哈希。

### 2. 编译 Rust 控制器与启动器

```powershell
cd .\wps-eye-rust
cargo build --release
# 离线环境（依赖已缓存）：
# cargo build --release --offline
```

生成两个可执行文件：

- `wps-eye-rust\target\release\wps-eye-comfort.exe`（发布时重命名为 `WPS-Eye-Comfort-Rust.exe`）
- `wps-eye-rust\target\release\wps-launch.exe`

> `wps-launch.exe` 需与控制器 exe 同目录（或放在其相邻/祖先目录中，最多向上 3 级）；`native/v3/WpsNativeEyeV3.dll` 会编译进控制器，无需随程序单独分发。

## 使用说明

### 控制器与双模式

1. 运行 `WPS-Eye-Comfort-Rust.exe`（可与 `wps-launch.exe` 放在同一目录）。
2. 打开 WPS 文字 / 表格 / 演示，按需开启「原生深色外观」「文档页面护眼」「贴图夜间亮度」。
3. 在「文档页面护眼」中选择：
   - **模式 1 · 深底反色**：仅 Writer 与 ET 生效，PPT 保持原画布；
   - **模式 2 · 夜间柔暗（不反黑）**：Writer / ET / PPT 三端柔暗。
4. 关闭窗口 `×` 即收至托盘并保持效果；右键托盘图标可一键「全部恢复」或「恢复原版并退出」。

### 注册 Shell 关联（无闪屏双击打开）

```powershell
# 先预览（不写注册表、不生成备份）
powershell -ExecutionPolicy Bypass -File .\scripts\apply-nosplash-hkcu.ps1 -LauncherPath .\wps-launch.exe -WhatIf

# 写入 HKCU（默认备份到当前目录 .\backups\）
powershell -ExecutionPolicy Bypass -File .\scripts\apply-nosplash-hkcu.ps1 -LauncherPath .\wps-launch.exe
```

参数：

- `-LauncherPath <path>`：指定 `wps-launch.exe`；未指定时自动在同目录、上级目录、`%LOCALAPPDATA%\WpsNativeEye` 与 PATH 中探测。
- `-BackupDir <dir>`：备份目录，默认 `.\backups`。
- `-WpsOffice6 <dir>`：手动指定 WPS `office6` 目录（默认自动探测）。
- `-WhatIf`：只打印计划写入的 121 个左右 ProgID 覆盖清单。

### 修复图标与中文「新建」菜单

```powershell
# 先安全预览
powershell -ExecutionPolicy Bypass -File .\scripts\fix-icons-and-shellnew-hkcu.ps1 -WhatIf

# 写入 HKCU 并刷新资源管理器
powershell -ExecutionPolicy Bypass -File .\scripts\fix-icons-and-shellnew-hkcu.ps1
```

参数：`-WpsOffice6 <dir>`、`-ShellNewDocx <path>`（默认仓库 `assets\shellnew\newfile.docx`）、`-BackupDir <dir>`（默认 `.\backups`）、`-WhatIf`。

脚本会自动探测 `wpsicon.dll` / `eticon.dll` / `wppicon.dll` 与 `mui\zh_CN\templates\newfile.*`：

- 为 47 个已知 ProgID 写入 `DefaultIcon`（仅对注册表中已存在的 ProgID 写入）；
- 为 8 个文档类型写入中文类型名（默认值 + `FriendlyTypeName`）；
- 为 `.docx/.doc/.xlsx/.xls/.pptx/.ppt` 写入 `ShellNew\FileName`；`.rtf` 若系统已有 `ShellNew` 则保持不变，否则补 `Data = {\rtf1}`；`.pdf` 若已有 `ShellNew` 则保持，否则在存在 `newfile.pdf` 时写 `FileName`，无模板时写 `NullFile`（新建空 `.pdf` 文件）；
- 合并更新 `HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Discardable\PostSetup\ShellNew\Classes`，发送 `SHChangeNotify(SHCNE_ASSOCCHANGED)` 并运行 `ie4uinit.exe -show`。

### 一键回滚

```powershell
# 回滚无闪屏关联（默认读取 .\backups 中最新 nosplash-hkcu-backup-*.json）
powershell -ExecutionPolicy Bypass -File .\scripts\rollback-nosplash-hkcu.ps1

# 指定备份文件回滚
powershell -ExecutionPolicy Bypass -File .\scripts\rollback-nosplash-hkcu.ps1 -BackupFile .\backups\nosplash-hkcu-backup-YYYYMMDD-HHMMSS.json

# 没有备份时，精确扫描当前 HKCU 中指向 wps-launch.exe 的覆盖并逐键移除
powershell -ExecutionPolicy Bypass -File .\scripts\rollback-nosplash-hkcu.ps1 -ScanHkcu

# 回滚图标 / 显示名 / ShellNew / 缓存（默认读取最新 icons-shellnew-hkcu-backup-*.json）
powershell -ExecutionPolicy Bypass -File .\scripts\rollback-shellnew-hkcu.ps1

# 所有回滚脚本都支持 -WhatIf 预览
powershell -ExecutionPolicy Bypass -File .\scripts\rollback-shellnew-hkcu.ps1 -WhatIf
```

回滚逻辑仅删除备份中记录为“改前不存在”的值与空键；删除键前逐个检查是否为空，不用通配符、不使用 `-Recurse`，不会触碰 `shell\open\command` 或 `DefaultIcon` 之外的其他既有用户数据。

## 已知限制

- **版本锁定**：仅在 **WPS Office 12.1.0.26885 x64** 实机验证；原生 DLL 的 RVA、vtable 与文件 SHA-256 均按该版本固定。WPS 更新后：
  - 控制器会因 `manifest.json` 校验失败而拒绝注入；
  - `wps-launch.exe` 在 `RVA 0x46780` 指纹不匹配时会安全跳过补丁并正常放行启动；
  - 需要重新核实 RVA / 导出符号并重编 `WpsNativeEyeV3.dll` 与 `manifest.json`。
- **ET 网格线**：WPS 表格默认浅灰网格线及部分 `#7F7F7F` 边框由 WPS 内部图形层直接绘制，部分绘制路径绕过 `QPainter` / `PainterExt` 钩子，因此在深色模式下可能仍保持原色；源码对可捕获的 pen 已做轻灰 / 中灰重映射。
- **模式 1 的显式颜色与特殊底纹**：
  - 已具备足够对比度（≥ 5.2:1 且非高饱和）的文字保持原色；
  - 深色中性色（含纯黑 `#000000`、`maxC <= 64 && sat <= 18`）映射为正文色 `#E0E4EA`；
  - 白色 / 近白纯色填充与中性灰填充按三档底纹映射，彩色高亮填充按 HSL 低浊度规则映射；不满足映射条件（例如过暗中性色、极低亮度彩色）或未经过钩子的绘制路径（部分特殊底纹 / 非 QPainter 路径）可能保持原色；
  - **PPT 在模式 1 下不调节画布**，属设计行为。
- **开始菜单快捷方式**：如果 `开始菜单` 中的 `WPS Office.lnk` 直接调用 `ksolaunch.exe`（而不是文件关联的 ProgID），仍可能显示 WPS 启动闪屏；本项目的 HKCU 关联覆盖仅作用于文件双击 / `Applications` / `WebStartup` ProgID。
- **图标与菜单脚本依赖本机 WPS 文件**：`DefaultIcon` 与 ShellNew 模板取自本机 WPS `office6` 与仓库 `assets/shellnew/newfile.docx`；缺少某个模板时脚本会跳过对应项并打印说明。

## 开源协议与第三方声明

- 本项目原创代码采用 **MIT + NO CLAUDE License (MITNC-1.0)**，SPDX 标识符 `LicenseRef-MITNC-1.0`，全文见 [LICENSE](LICENSE)。`wps-eye-rust/Cargo.toml` 中 `license = "LicenseRef-MITNC-1.0"`。
- 上游 `lingqifeng0/WPS-eye-comfort`（commit `86d163c`）的 MIT License 全文，以及 MinHook / Hacker Disassembler Engine 的 BSD-2-Clause 声明，见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)；其中 [`native/vendor/minhook/LICENSE.txt`](native/vendor/minhook/LICENSE.txt) 原样保留、未作修改。
