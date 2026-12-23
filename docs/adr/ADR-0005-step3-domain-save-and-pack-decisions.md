# ADR-0005 · Step 3 分段推进、存档信封与玩家包边界

2026-12-23 · 已采纳 · 维护者 CyberNova

## 背景

Step 2 修订已验收并推送。Step 3 同时涵盖 L1 领域与内容模型、L2 Godot 原生服务与默认虚拟触控，以及第三方对话与相机插件的 Godot 4.8 兼容性验证。进入实现前，须就推进粒度、存档格式与完整性方案、玩家包加载形态及第三方候选插件实测时机作出明确拍板，对应[路线图](../architecture/ROADMAP.md)「等到对应阶段再决定」清单。

## 决定与代价

1. **三段式推进（Step 3A → 3B → 3C）。**
   - **Step 3A**：完成 L0 `SaveStorageContract` 跨语言契约与 L1 领域模块（内容索引与玩家包、世界状态与跨周目档案、剧情条件与任务执行器、存档信封与版本迁移），独立复审与验收。
   - **Step 3B 前置实测**：在仓库外隔离 Godot 4.8 工程中实测 `godot-dialogue-manager` 与 `phantom-camera` 兼容性，先摸清 API 形态与 4.8 适配成本，再定稿 Step 3B 的 L2 服务接口。
   - **Step 3B**：完成 L2 原生服务（焦点栈、统一输入与默认可替换虚拟触控、应用生命周期、音频、切场、默认相机与默认对话）与最小场景无头测试。
   - **Step 3C**：按实测结论在登记许可后按需落地 `adapters/` 可选适配器，并随已验收公开能力起稿第一批用户指南 Markdown。
   - **代价**：增加两次简短验收切换；**收益**：每段体量与复审范围聚焦，避免一次性引入过大变更面。

2. **存档采用 UTF-8 JSON 信封 + 跨周目分文件 + 原子备份 + SHA-256 防损 + 可选跨语言存储契约。**
   - 槽位进度与跨周目记录分文件保存；写入先落 `.bak` 单代备份再经 `.tmp` 原子替换主档；读档遇到主档损坏、截断、版本不支持或玩法包不兼容时，绝不覆盖原档，且返回结构化错误与备份可用标记。
   - 校验和采用规范化 JSON 载荷的 SHA-256，用于检测文件静默损坏与截断，明确不作为密码学防篡改签名（未来若需防篡改或加密传输，须按仓库密码学规则采用后量子方案或显式认证封装，杜绝静默降级）。
   - 在 `addons/starweave/engine/contracts/` 公开 `SaveStorageContract`，默认提供纯 GDScript 本地文件实现，支持通过 `ImplementationSet` 替换为内存测试后端或未来 Rust / GDExtension 实现。

3. **玩家包同时支持目录直读与 `.zip` 只读归档，禁用 `.pck` 代码装载。**
   - 开发与测试阶段可直接读取目录形态，分发安装支持标准 `.zip` 只读归档（经 `ZIPReader` 按安全归一化路径读取纯 JSON 数据与白名单静态表现资源），严禁通过 `ProjectSettings.load_resource_pack()` 挂载外部可执行脚本或场景。
   - 每个包须提供 `pack.json`（声明 ID、类别 `datapack` / `resourcepack`、版本、引擎兼容范围、依赖与覆写声明），严格拒绝路径穿越、超限膨胀与任何代码/写边字段（`hooks`、`intercepts`、`isolateProvides`、`invokes`）。
   - 仅作者明确开放的目标允许被覆写，同一目标按玩家排序由后者覆盖前者。存档记录本次运行生效的 `datapack` 列表、合并顺序与内容摘要；`resourcepack` 变化不阻断读档，`datapack` 变动须具备显式兼容或迁移规则，否则保护原档拒绝自动覆盖。

## 对既有决定的影响

- 遵循 [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) 的五层依赖边界与跨语言 ABI 范围：仅 `SaveStorageContract` 进入 `contracts/`，L1 模块间交互全部经由 `core/<模块>/public/`。
- 第三方插件在实测通过并获维护者确认前不进入本仓库 `addons/`，入库前须完整登记于 `ASSETS_LICENSES.md` 第三分区与 `THIRD_PARTY_NOTICES.md`。
