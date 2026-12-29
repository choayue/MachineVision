# AGENTS.md

MachineVision：基于 Qt 6.10 + QML 的机器视觉桌面应用（相机采集、算法脚本、状态机执行、
配方、权限、PostgreSQL 生产数据）。

## 常用命令

```bash
cmake -S . -B build -DCMAKE_EXPORT_COMPILE_COMMANDS=ON
cmake --build build --target appMachineVision -j4
ctest --test-dir build --output-on-failure
```

联调没有真实设备时，独立启动设备模拟器（虚拟 PLC / Modbus TCP 从站）：

```bash
cmake --build build --target appDeviceSimulator -j4
./build/appDeviceSimulator.app/Contents/MacOS/appDeviceSimulator
```

`compile_commands.json` 是 `build/` 的软链接（已在 `.gitignore` 中忽略），供 clangd 使用。

## 看界面（无需显示器）

```bash
cmake --build build --target uiShot
QT_QPA_PLATFORM=offscreen ./build/uiShot tools/ui-gallery/DesignGallery.qml /tmp/gallery.png 1280x820
QT_QPA_PLATFORM=offscreen ./build/uiShot ui/qml/pages/LoginPage.qml /tmp/login.png 1280x800 --light
```

改 QML 后先渲染再看，不要只靠读代码判断观感。截图已入库在 `docs/images/`。

## 硬性约定

- 新增 QML 文件必须登记到 `cmake/Application.cmake` 的 `QML_FILES`，否则不会进 QML 模块。
- 页面里禁止出现十六进制颜色；一律使用 `Theme.*` 语义令牌（`ui/qml/Theme.qml`）。
- 厂商相关代码只放 `plugins/<vendor>/`，主程序只依赖 `src/plugin_api/`。
- 业务对象按域放 `src/<domain>/`，不要堆在 `src/` 根目录。
- QML 页面用 `Page` 结尾，可复用局部界面用 `Panel` / `Dialog` / `*Widget`。
- 连接配置与脚本在界面只输入/显示基础名，落盘扩展名由程序统一补齐（`.json` / `.js`）。
- 数据记录项与配置项采用“内置基础模板 + 用户可扩展字段/条目”驱动，内置项只作为
  默认数据；禁止在代码里写死具体业务字段、设备或选项清单来限制用户扩展。

## 详细指引

本仓库的自定义 skill 位于 `.dsh/skills/`：

- `fluent-design`：Fluent 2 令牌与控件规范。
- `machinevision-build`：构建、测试、假相机、已知失败用例。

QML/CMake 相关规范现在由 Qt 官方技能包提供（`.agents/skills/`，
`npx skills add TheQtCompanyRnD/agent-skills` 安装）：`qt-qml`、`qt-qml-review`、
`qt-cpp-review`、`qt-cmake-project`、`qt-qml-test` 等。

设计与工具链评估见 `docs/tooling-and-fluent-ui.md`。

## 仓库基线

`tests/`、`tools/device-simulator/`、`cmake/Tests.cmake`、
`cmake/DeviceSimulator.cmake` 已从 Git 跟踪移除并写入 `.gitignore`，只保留在
本地开发环境。干净 clone 不会包含测试和模拟器目标。

## 当前状态（2026-12-29）

- 测试：本地单一可执行文件 `machinevisionTests`（93 个 QTest 套件，套件注册表由
  `tools/gen-test-suite-registry.py` 生成）；`ctest` 共 5 个条目全绿
  （`i18n_literals`、`machinevision_tests`、`plugin_load_smoke`、
  `algorithm_plugin_smoke`、`aravis_camera_smoke`）。
  调试单个套件：`./build/machinevisionTests <名称子串>`。
- Qt 官方 skill 评审与第 108 轮重构（相机能力解耦、`AppCore` 拆分、死代码与画布
  清理、窗口脚本退出回收）、第 109 轮（连接/脚本命名去后缀、本地目录清理）和
  第 129 轮（急停一键恢复、工位握手绑定修复、生产记录模板工作台）、第 130 轮
  （窗口脚本 `fields` 显式映射生产记录模板字段）和第 131 轮（离线验收会话配置与
  脚本差异对比）、第 132 轮（离线验收每配方自动基线、手动基线与基线对比）已闭环，
  第 133 轮（离线验收会话按保留策略批量清理与毫秒级排序）也已闭环，记录见
  `docs/tooling-and-fluent-ui.md`；第 134 轮（敏感字段读取权限与查询审计）已完成，
  第 135 轮（离线验收会话全部导出到目录）和第 136 轮（生产记录模板从可发布基础
  模板新建并扩展字段）、第 137 轮（离线验收会话勾选多选导出）、第 138 轮（离线
  验收会话关键词筛选与筛选结果导出）、第 139 轮（生产数据 CSV 动态列导出）和
  第 140 轮（离线验收会话归档整机配置脱敏、确认回放与原子回滚）、第 141 轮
  （生产数据查询按数据集保存和复用导出列预设）、第 142 轮（生产记录模板字段级
  敏感读取角色授权与追溯事件 payload 脱敏）和第 143 轮（导出列预设 JSON 导出/
  导入与同名冲突合并）、第 144 轮（自定义生产记录模板整组版本 JSON 导出/导入与
  冲突改名）、第 145 轮（串口与 Modbus RTU 端口/波特率支持基础候选之外的自定义
  输入且刷新保留当前值）、第 146 轮（全局变量与生产字段支持结构化 JSON 编辑、
  文件/配方往返及脚本真实对象数组注入）、第 147 轮（生产字段整批校验、原子保存
  与失败恢复全部内存状态）、第 148 轮（生产数据查询按数据集保存和应用可扩展
  筛选预设，隔离分页/上下文/敏感开关并保留未知扩展条件）和第 149 轮（交付验收
  保留可调整必需性的内置基础项，支持自定义验收项增删改、版本化原子持久化、
  损坏备份恢复与失败回滚）、第 150 轮（可扩展角色与能力组合，内置角色只读、
  角色名唯一、用户管理遵守能力子集、角色文件 opaque 能力保留、退役角色维持
  历史模板策略、自定义角色原子持久化并接入用户分配与敏感字段/输出投递脱敏）
  和第 151 轮（声明式相机参数 schema 工作台，未知/嵌套厂商参数
  与预设顶层扩展保留、校验失败不写 desired、异步 stale 竞态隔离、预设兼容分类
  与不改原文件迁移，`captureWithParams` 保留可信脚本采集授权边界）和第 152 轮
  （可扩展运行依赖与部署前核验：配方声明 OCR 语言/开放 capability/人工确认，
  未知字段与 metadata 原样保留，v1/v2 部署包兼容，缺失或未核验必需项阻断，
  OCR 哈希与路径安全核验、人工确认可取消、诊断不再硬编码语言）已完成，
  第 153 轮（声明式相机参数语义迁移：目标 schema 声明来源身份匹配的改名、
  枚举映射、scale/offset 与范围 clamp 规则，迁移计划预览 applied/skipped，
  确认后只写参数草稿不改原预设，未知扩展保留，旧 migrateParameters 兼容）
  和第 154 轮（插件依赖声明、精确/范围版本、可选依赖、循环与传递阻塞、
  安装回滚、依赖方优先卸载、必需/可选依赖方关系、单向插件管理与诊断展示）
  已完成；第 155 轮（连接类型描述符统一后端校验与前端表单，配置/配方
  未知字段保留，配方校验去除协议白名单，连接字段凭据/站点/附件元数据
  驱动脱敏与附件扫描，CIP 路径修复，相机参数和连接状态即时刷新，结构化
  校验错误英文本地化）已完成；
  第 156 轮（`kind: connection` Provider 插件与可扩展连接工厂：外部命名空间
  类型/描述符/工厂接入依赖、版本、热重载与同步销毁，动态 QObject 契约保留协议
  扩展方法，配方记录并核验 Provider 版本，连接页与插件管理页联动，未知参数和
  嵌套扩展保留，凭据/站点/附件元数据接入部署，切回内置清除系统标记）已完成，
  第 157 轮（生产输出适配器去除固定白名单，保留 `csv/mes/custom` 基础建议并允许
  自定义合法标识与完整 JSON 配置，输出目标新建/编辑工作台、已有自定义适配器建议、
  启用状态和未知扩展保留，实际投递仍由脚本/连接 Provider/现场适配器回写幂等结果）
  已完成，第 158 轮（质量规格可扩展 `metadata`、测量项未知字段无损保留，从所选
  历史版本按后端全历史最大版本 `+1` 派生新草稿，长 JSON 编辑区按真实内容高度
  滚动并跟随光标，低于 640px 的测量项改用完整两行卡片与主体统一滚动，本地与 PostgreSQL 镜像
  v3 迁移保留旧行、旧校验和与扩展；真实 PostgreSQL 集成测试同时修复 QPSQL 连接
  参数和 NOT NULL 文本空值绑定）已完成，第 159 轮（质量规格派生版本查询改为异步
  请求，保留同步兼容与回退，pending 取消/迟到响应丢弃/0 版本回退均有测试，界面
  不再因工作线程长查询阻塞 15 秒）、第 160 轮（生产数据查询汇总全部已发布模板
  版本动态提供可查询字段，精确/数值比较/范围条件映射到通用 `fieldFilters`、
  `fieldMin`、`fieldMax`，支持未知字段与查询预设无损往返，条件区限高三行内滚动）
  和第 161 轮（部署包现场绑定配置档与导入预览：独立 `site-binding-profiles.json`
  原子持久化与修订校验，按连接名+类型+Provider 身份匹配，描述符驱动的非凭据
  `site` 字段，secret 不落盘不回显，未知字段 opaque 保留，手动绑定与
  `0`/`false` 类型保真，`packageChecksum`/`profileRevision` 防 TOCTOU 并纳入
  `recipe.edit` 权限审计，整站备份恢复兼容）和第 162 轮（签名 OCR 语言包离线
  分发：来源/信任密钥/字节与条目限制策略可扩展且未知字段与 metadata 原样保留，
  Ed25519 验签、符号链接与路径逃逸拒绝、逐语言安装/替换/保留/阻塞预览、暂存与
  代际目录原子激活、预览令牌过期及策略/会话/运行状态失效、安装期间交互锁定、
  稳定错误码英文回退、配方页安装后自动部署复检并保留现场输入与人工确认）和
  第 163 轮（脚本源码级深度调试：AST 插桩保持原始行号并重映射列号，窗口脚本停在
  首个可执行语句，支持行断点热更新、继续/单步跳过/进入/跳出/暂停、暂停行高亮与
  自动定位、顶层 `let`/`const`/全局/上下文变量 JSON 编辑且 `const` 只读、暂停中
  停止或销毁唤醒回收脚本线程；修复脚本引擎 QML 所有权，避免引擎析构/GC 在主线程
  并发销毁仍在工作线程执行的引擎）已完成；最新状态以第 163 节为准。
- 独立应用：`appDeviceSimulator`（虚拟 PLC / Modbus TCP 从站，端口默认 15020），
  源码仅本地，干净 clone 不构建。
- 设计与工具链评估、每轮改动记录：`docs/tooling-and-fluent-ui.md`（第 44 节是
  历史索引；最新状态以第 163 节为准）。
- 开发工具链为 Qt 6.10（QML/C++），CMake 最低要求 Qt 6.8；生产数据查询与
  相机实时预览页面已接入工作区。
