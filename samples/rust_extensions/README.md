# 独立 Rust / GDExtension 混编验证样例

本目录包含面向 Godot 4.8 Standard 的独立 Rust（`gdext`）混编验证样例，落实 [ADR-0019](../../docs/adr/ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md)，用于验证现有两处公开扩展点的真实跨语言互操作、逐场策略替换、双向存档读写与移除原生扩展后的纯 GDScript 回退。

> **定位与隔离边界**
> - 普通游戏开发者与日常三层门禁（`python3 tools/check_all.py`）**完全不需要**安装 Rust、Cargo 或 Clang；默认纯 GDScript 引擎开箱可用。
> - 本目录包含 `.gdignore`，不会进入 `addons/starweave/` 插件包、常规 Godot 工程导入或跨平台二进制发行矩阵。
> - `target/` 与编译产物（`*.so`、`*.dll`、`*.dylib`）均由 `.gitignore` 与 `SEC-004` 阻止入库。

## 样例包含的两个原生 `RefCounted` 类

| 类名 | 对应公开扩展点 | 职责范围 |
| --- | --- | --- |
| `RustDamageFormula` | L3 `DamageFormulaPolicy` | 实现 `compute_damage(context: Dictionary) -> Dictionary`（`bonus_damage == 0` 时与默认 GDScript 公式语义一致），并附带仅用于测试验证的调用计数与可选偏移 |
| `RustFileSaveStorage` | L0 `SaveStorageContract` | 严格仅实现五个存储契约接口（`read_bytes`、`write_bytes_atomic`、`exists`、`remove`、`list_keys(prefix = "")`）与真实目录原子写入/安全键/符号链接防护；信封、迁移、备份、防损与包兼容全部继续由既有 L1 `SaveRepository` 承担 |

## 构建与运行环境要求

- **普通开发者隔离**：普通游戏开发与日常三层门禁（`python3 tools/check_all.py`）**完全不需要**安装 Rust / Cargo。
- **Godot**：`4.8.stable` Standard（通过 `GODOT_BIN` 或 `PATH` 中的 `godot`/`godot4` 提供；本验证入口会自动衔接 `gdext` 所需的 `GODOT4_BIN`）
- **Rust 工具链**：`rustc` / `cargo` `1.94+`（已于 `1.100.0` 验证）
- **绑定版本**：`godot`（`gdext`）`=0.5.6`（MPL-2.0，独立样例构建期依赖，启用 `api-custom` + `lazy-function-tables` 对齐 Godot 4.8.stable，不嵌入 `addons/starweave/`；该版本以纯 Rust 解析本机 Godot 导出的扩展 API，无须额外 `bindgen`/`libclang`）

## 一键独立验证命令

在仓库根目录执行（默认使用仓外临时隔离工程与临时构建目录，不污染工作区）：

```bash
python3 tools/verify_rust_extension.py
```

如需复用本机 Cargo 编译输出以加速重复验证，可传入自定义 `--target-dir`：

```bash
python3 tools/verify_rust_extension.py --target-dir samples/rust_extensions/target
```

验证脚本将依次执行：

1. 对齐本机 Godot 4.8 编译 `native_extension_samples` 动态库；
2. 在仓外临时 Godot 4.8 工程中完成契约一致性（GDScript vs Rust）、真实调用证据、双战斗模式逐场切换与统一结算、双向存档互操作与跨进程重启/备份防损验证；
3. 在隔离工程中物理移除 `.gdextension`、动态库与 `.godot/` 导入缓存并重启干净 Godot 进程，验证默认纯 GDScript 路径、兼容读档及显式点名不存在原生 ID 的现行错误契约；
4. 可选附带 `--check-no-rust-gate` 在屏蔽 `cargo`/`rustc` 的 `PATH` 下复跑全量三层门禁。

## Godot 4.8 无头导入备注

当前 Godot `4.8.stable` 与 `gdext 0.5.6` 样例组合下，已复现在无 `.godot/` 缓存时首次无头自动发现原生扩展的异常退出（`SIGABRT`，退出码 134，在不含本项目引擎插件的最小工程中同样可复现）。预先登记 `.godot/extension_list.cfg` 或再次导入均可正常完成，具体根因尚未确定。

- **带 Rust 扩展阶段**：本验证脚本预先登记 `.godot/extension_list.cfg` 后执行无头导入；
- **物理移除扩展回退阶段**：删除 `.gdextension`、动态库与整个 `.godot/` 缓存后重新执行全冷导入，确认纯 GDScript 默认路径正常完成；
- **普通开发路径**：不含原生扩展的纯 GDScript 插件开发与日常三层门禁不依赖上述预登记处理。
