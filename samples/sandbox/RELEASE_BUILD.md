# 中性可玩沙盒（Starweave Sandbox）无密钥复现构建与对应源码说明

本文档面向需要依据 GNU AGPL-3.0-only 及附加条款 v1.6.7-r4 核对或自行重现官方中性沙盒构建的开发者与终端用户。本说明不依赖任何维护者本机临时目录，亦不包含任何正式签名私钥或口令。

## 一、对应源码与产物关系

- **源代码仓库**：`https://github.com/CyberNova2333/starweave`（首版对应发行标签 `v0.1.0`）
- **核心构成**：
  - 引擎底座源码：`addons/starweave/`（打包为独立核心插件包 `starweave-addon-0.1.0.zip`，含根目录 5 份许可/声明与双语发行说明）
  - 示例沙盒源码与 CC0 媒体资产：`samples/sandbox/`（含 `samples/sandbox/assets/icon.svg` 与 `samples/sandbox/assets/LICENSES/*.txt`）
  - 无密钥构建与许可整理脚本：`tools/build_release_package.py` 与 `tools/export_sandbox_release.py`
- **外部宿主与官方模板**：Godot Engine `4.8.stable` Standard 及对应官方导出模板（MIT License，由构建环境独立安装，源码未内嵌于本仓库）。

## 二、固定导出配置与过滤边界

| 配置项 | 正式发行沙盒值 | 说明 |
| --- | --- | --- |
| 应用显示名 | `Starweave Sandbox` | 与仓库根目录开发工程区分 |
| Android `application_id` / macOS `bundle_identifier` | `io.github.cybernova2333.starweave.sandbox` | 正式应用唯一标识 |
| 版本号 / Android `versionCode` | `0.1.0` / `1` | 与插件包版本对齐 |
| 应用图标 | `res://samples/sandbox/assets/icon.svg` | 复用项目原创极简矢量图标 |
| 屏幕方向（正式主包） | `window/handheld/orientation=4`（横屏优先） | Android 同源临时自动旋转验证包使用独立标识 `io.github.cybernova2333.starweave.sandbox.orient6` 与 `orientation=6`，绝不对外分发 |
| 导出隔离（`exclude_filter`） | `addons/starweave/editor/*,addons/starweave/plugin.gd,addons/starweave/plugin.cfg`（桌面端另排除 `ANDROID_TEMPLATE_NOTICES.txt`） | 确保导出游戏零编辑器目录、入口与编辑器类残留，且桌面包不混入仅限 Android 模板的运行时声明 |
| 包内离线许可（`include_filter`） | 桌面：`samples/sandbox/assets/LICENSES/KENNEY_*.txt` + 5 份根级许可；Android：`samples/sandbox/assets/LICENSES/*.txt`（含 `ANDROID_TEMPLATE_NOTICES.txt`）+ 5 份根级许可 | 供应用标题页「许可与声明」只读视图按当前平台完全离线读取 |

## 三、复现步骤（Python 3.10+ 与 Godot 4.8 Standard）

1. 在仓库根目录生成并核验候选插件包（零外部依赖）：

   ```bash
   python3 tools/build_release_package.py --out-dir dist
   ```

2. 导出桌面三端（Linux `x86_64` Release、Windows `x86_64` Release、macOS Universal Release Ad Hoc）与未签名对齐 Android `arm64-v8a` Release APK（仅构建桌面三端可追加 `--skip-android`）：

   ```bash
   python3 tools/export_sandbox_release.py \
     --addon-zip dist/starweave-addon-0.1.0.zip \
     --out-dir dist/p3c
   ```

   - 若 `godot` 不在 `PATH` 中，通过 `GODOT_BIN` 或 `--godot-bin` 指定。
   - 若需构建 Android APK，须安装 Android SDK（含 `platform-tools` 与 Godot 4.8 所需的 `build-tools/36.1.0`、`zipalign`、`aapt2`）并通过 `ANDROID_HOME` 或 `--android-sdk` 指定；桌面三端构建不需要 Android SDK。
   - 导出脚本会自动从当前使用的 Godot 4.8 二进制提取运行时 MIT 许可与第三方组件版权/许可全文至 `LICENSES/GODOT_RUNTIME_AND_THIRD_PARTY.txt`，一并附于桌面发行 ZIP 顶层及 `starweave-sandbox-0.1.0-LICENSES.zip`，并在导出 `.pck` 上执行离线许可完整性核查。
   - 仅限 Android 发行包另随包内置并随可选 `starweave-sandbox-0.1.0-LICENSES.zip` 附带 `LICENSES/ANDROID_TEMPLATE_NOTICES.txt`，用于覆盖 Godot `4.8.stable` 官方 Android 导出模板额外分发的 `libc++_shared.so`（Android NDK `29.0.14206865` / `Apache-2.0 WITH LLVM-exception`，含经 LLVM 21 上游 `libcxx/LICENSE.TXT` 核对的逐字 LLVM 例外全文）、AndroidX Jetpack（如实区分 `21` 份 `META-INF/androidx.*.version` 文件、`15` 项确认版本、`6` 项 Gradle 占位符与 `2` 项按 `classes.dex` 定义类识别的组件，共 `23` 项坐标，并注明同组纯 Java 兄弟 JAR）、Kotlin Standard Library `2.1.21`（含 `kotlin.time.Instant` 的 ThreeTenBP 派生代码 BSD 三条款完整原文、`kotlin.math` 的 Boost 派生代码 BSL-1.0 原文及 GWT / Guava 派生说明）、`kotlinx.coroutines 1.6.4`（含上游 `1.6.4` 仓库 `license/NOTICE.txt` 逐字原文）、JetBrains Java Annotations 及 `classes.dex` 内传递类声明；纯 GDScript 核心插件包与桌面归档不混入该 Android 专属说明。
   - **关于构建可复现性与 PCK 摘要边界**：同一轮构建内，Linux / Windows / macOS 三端导出的 `.pck` 保持逐字节一致；不同构建轮次之间，Godot 自动生成的 `game_runtime.scn` 导出产物与 `uid_cache.bin` 可能导致 `.pck` 摘要变化，因此构建输入一致、运行行为一致与最终签收归档的确切 SHA-256 分开核对。另外，沙盒源码目录下的 `*.png.import`、`*.ogg.import`、`*.svg.import`（当前共 8 份）属于构建必需保留的源资源导入配置，整理干净提交时须纳入版本控制，切勿将其与 `.godot/`、`.import/` 等生成缓存目录混淆删除。

3. **Android 正式 Release APK 签名**：
   - `tools/export_sandbox_release.py` 不持有任何正式发布私钥或口令，仅输出已完成 `zipalign` 对齐的未签名 Release APK（`debuggable=false`、`arm64-v8a`）。
   - 由于 Android 系统包管理器与 `apksigner`（APK Signature Scheme v2/v3）当前不支持后量子签名算法，正式 Android APK 须使用归维护者/发布者控制与保管的正式发布私钥在受控环境完成签名（例如维护者本人签名，或由维护者明确授权在受控本地环境代办；该传统签名例外仅限本 Android 正式 APK，不扩展至引擎自身密码能力）：

     ```bash
     apksigner sign \
       --ks <your-release-keystore.jks> \
       --ks-key-alias <your-key-alias> \
       --out starweave-sandbox-0.1.0-android-arm64.apk \
       dist/p3c/android-release-unsigned/starweave-sandbox-0.1.0-android-arm64-unsigned.apk

     apksigner verify --verbose --print-certs starweave-sandbox-0.1.0-android-arm64.apk
     ```

   - 签名完成后不得再修改 APK 内容，否则将破坏 APK 签名。
