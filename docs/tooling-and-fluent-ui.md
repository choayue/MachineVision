# 现状评估：DSH 工具链与 Fluent 界面路线

评估时间：2026-11-30。基线：本机实测（编译、测试、qmllint、插件清单）。

> 第 1 节是评估当天的基线，数字已过时；第 44 节是早期的统一状态清理。后续能力与
> 未完成事项已按轮次持续更新，当前成熟视觉软件对标与剩余优先级以
> `docs/vision-software-benchmark.md` 和本文件第 94 节为准。

## 1. 实测现状

| 项目 | 结果 |
| --- | --- |
| Qt | 6.10.3，`/Users/liuchaoyue/Qt/6.10.3/macos` |
| 编译 | `cmake --build build -j4` 通过，产出 `appMachineVision` + 14 个测试目标 |
| 测试 | `ctest` 14/14 通过（含新增 QML 组件加载门禁） |
| QML 规模 | `ui/qml` 约 10 240 行；`StateMachinePage` 1595 行、`ArrayScanDialog` 1078 行、`MotionPage` 1001 行 |
| QML 静态检查 | `qmllint` 约 238 条告警，集中在巨型文件（ArrayScanDialog 46、StateMachinePage 32、IoMappingDialog 30） |
| 主题层 | `Theme.qml` 已有约 60 个语义色令牌 + 间距/圆角/字号/时长令牌，暗色为默认 |
| Fluent 控件 | 10 个：Button / CheckBox / ComboBox / Icon / MenuItem / SpinBox / Switch / TabButton / TextArea / TextField |
| 硬编码颜色 | 仅 `FluentIcon.qml` 有 `#000000` 默认值，其余全部走令牌（纪律很好） |
| C++ 分层 | `src/<domain>/` 15 个域，插件接口在 `src/plugin_api/`，两套相机插件已在 `plugins/` |
| 缺失的工程基座 | 无 `compile_commands.json`、无 `AGENTS.md`、无项目级 skill、无 QML 检查门禁 |

### 已修复用例（`aravis_camera_smoke`）

`aravis_camera_smoke`：直连 `ICameraProvider` 能取两帧（512×512），改走
`CameraManager::createCamera("aravis.genicam", ...)` 后连接检查失败，且
`cameraManager.lastError()` 为空——说明相机对象创建成功，只是 `connected` 还是 false。

根因是线程亲和性加队列调用（已实测排除插件路径假设：补 `MACHINEVISION_PLUGIN_PATH`
后仍失败）。`CameraManager::attachCameraWorker()` 里
`cameraObject->moveToThread(thread)` 把相机搬到了 I/O 线程，测试主线程再用
`QMetaObject::invokeMethod(scriptCamera, "connect")` 属于跨线程队列调用，
返回 true 但不代表已执行；紧接着读 `connected` 自然还是旧值。

修法两选一：测试改成轮询等待 `connected`（或用信号等待），或让
`CameraManager` 提供线程安全的 `connectCamera(name)` 幂等入口，由管理器在
worker 线程里执行连接并把结果回传。后者更贴近真实使用路径。

本次采用测试侧修法：`invokeMethod("connect")` 之后用
`QCoreApplication::processEvents` + 5 秒上限等待 `connected` 置位，失败时把
`statusText` 一并打印。`aravis_camera_smoke` 现已通过；管理器侧幂等入口仍值得补。

## 2. 建议安装的 DSH 能力

### 2.1 代码导航（优先级最高）

| 包 | 作用 |
| --- | --- |
| `@deepseek-ai/dsh-lsp` | LSP 能力 seam |
| `@deepseek-ai/dsh-lsp-stdio` | 拉起本地语言服务器并翻译 JSON-RPC |
| `@deepseek-ai/dsh-tool-lsp` | 给模型 `lsp` 工具：定义跳转、引用、实现、悬停 |

理由：本仓库是 C++ + QML 双语言、跨 15 个模块域，`CameraManager`→`PluginManager`→
插件接口这种调用链靠 grep 很费上下文。本机已具备 `/usr/bin/clangd` 与
`~/Qt/6.10.3/macos/bin/qmlls`。

前置条件：`cmake -S . -B build -DCMAKE_EXPORT_COMPILE_COMMANDS=ON`，否则 clangd 只能
做单文件解析，跳转会退化。

### 2.2 项目级 skill（让约定可复用，而不是每次口述）

当前 profile 里 `skill-filesystem` 行是关闭的，磁盘上的 skill 不会被发现。
需要先启用它，再把 skill 放在 `<repo>/.dsh/skills/<name>/SKILL.md`（目录约定：
一层深，frontmatter 必填 kebab-case 的 `name` 与 `description`）。

建议三个：

- `qt-qml`：QML 文件放哪、`QT_QML_SINGLETON_TYPE`、新文件必须登记进
  `cmake/Application.cmake` 的 `QML_FILES`、`qmllint -I build` 的跑法、
  禁止在页面里写十六进制颜色。
- `fluent-design`：本仓库的 Fluent 2 令牌与控件规范（见第 3 节），
  新控件照 `Theme.qml` 令牌实现，禁止引入第二套设计系统。
- `machinevision-build`：构建、`ctest`、`arv-fake-gv-camera-0.8` 假相机、
  `MACHINEVISION_*` 环境变量、发布前检查清单。

### 2.3 可选

| 包/包组 | 场景 | 代价 |
| --- | --- | --- |
| `dsh-experimental-terminal-bundle` | 编译/相机/Postgres 长跑任务在侧栏看输出 | 低 |
| `dsh-experimental-plugin-market-bundle` | Discover 页浏览并安装 bundle | 低 |
| `dsh-experimental-session-search` | 跨会话检索历史决策 | 中 |
| `dsh-cua-bundle`（macOS 计算机使用） | 截图核对界面观感 | 高：需屏幕录制/辅助功能授权 |

不必装：office 系列、语音输入、forge/worktree（除非要并行分支）、
ralph、session-inspector。

## 3. Fluent 界面差距（对照 Fluent 2 规范）

已做对的部分：语义令牌分层（canvas/panel/surface/control/border/text/accent）、
明暗双套、控件不自绘颜色、圆角 4/8 分级。方向正确，缺的是"规范细节"和"控件广度"。

| 维度 | 现状 | Fluent 2 基线与建议 |
| --- | --- | --- |
| 字号 | Body 12 / Caption 10；已补 `fontBodyLarge` 14 与全套行高令牌 | Body1 14/20、Caption1 12/16；表单与弹窗用 14，密集表格保留 12 |
| 圆角 | `radius` 8、`controlRadius` 4 | small 2、medium 4、large 6、xlarge 8；卡片用 8，控件用 4，一致 |
| 焦点视觉 | 已改为 2px 外环 + 1px 内环（`focusRingOuter` / `focusRingInner`） | 与 Fluent 基线一致，键盘可达 |
| 图标 | `FluentIcon` 用 Canvas 手绘 24 条路径，每次 `requestPaint` | 改 Segoe Fluent Icons / MDL2 字体（Windows）或 SVG 资源；顺带解决 HiDPI 模糊与重绘开销 |
| 动效 | 150 / 250 / 300（`durationFast/Normal/Slow`） | 与 Fluent 时长基线一致 |
| 抬升 | 仅 1px 描边 | `surfaceRaised` + 轻阴影（elevation 4/8），弹层用 8/16 |
| 缺失控件 | 已补 Slider、ProgressRing、RadioButton、InfoBar，登录页已用 InfoBar | 剩余：ProgressBar、ContentDialog、ToolTip 封装、MenuFlyout、TeachingTip、TableView（检测结果表）、NavigationView、Card、Badge、SegmentedControl |

结构性建议：把 `Fluent*` 从 app 模块拆成独立 QML 模块 `com.lcy.fluent`
（现在 11 个组件手写在 `Application.cmake` 的 `QML_FILES` 里），
好处是 qmllint/QML 编译器可独立校验、页面模块不必重编、也方便以后复用到别的项目。

## 4. 建议的落地顺序

1. **工程基座（半天）**：`CMAKE_EXPORT_COMPILE_COMMANDS=ON`、启用 skill provider、
   写 `AGENTS.md` + 3 个 skill、把 `aravis_camera_smoke` 的插件路径修好。
2. **Fluent 令牌与控件（2–3 天）**：Theme 令牌补 `lineHeight`/`easing`/`elevation`，
   焦点双层环，图标换字体/SVG，补 6 个高频控件（Slider、ProgressRing、InfoBar、
   RadioButton、ContentDialog、ToolTip）。
3. **拆分巨型 QML 页（3–5 天）**：StateMachinePage / ArrayScanDialog / MotionPage
   拆成面板 + 复用组件，接入 `qmllint` 门禁后逐文件清零告警。

## 5. 已执行（2026-11-30）

| 项 | 状态 | 证据 |
| --- | --- | --- |
| `CMAKE_EXPORT_COMPILE_COMMANDS ON` + 根目录软链接 | 完成 | `build/compile_commands.json` 166 条；软链接已被 `.gitignore` 覆盖 |
| clangd 代码导航（`dsh-lsp` / `dsh-lsp-stdio` / `dsh-tool-lsp`） | 完成 | 独立 bundle `tools/dsh-bundle-qt-toolkit`，打包安装；`hover`/`goToDefinition`/`findReferences` 实测返回 |
| 项目 skill | 完成 | `.dsh/skills/` 下保留 `fluent-design`、`machinevision-build`；QML 规范改用 Qt 官方技能包（`.agents/skills/`） |
| `AGENTS.md` | 完成 | 仓库根目录 |
| `aravis_camera_smoke` 跨线程竞态 | 完成 | 测试改为等待 `connected` 状态机；`ctest` 由 12/13 变 14/14 |
| Theme 令牌 v2 | 完成 | 行高、Fluent 圆角档位、缓动曲线、时长 150/250/350、双层焦点环、elevation、shadow |
| Fluent 2 双层焦点环 | 完成 | `FluentButton`、`FluentSlider`、`FluentRadioButton` 用 2px 外环 + 1px 内环 |
| 新控件 | 完成 | `FluentProgressRing`、`FluentInfoBar`、`FluentSlider`、`FluentRadioButton` |
| 图标补全 | 完成 | `FluentIcon` 增加 info / warning / error / spinner |
| 登录页提示改用 InfoBar | 完成 | `LoginPage` 手写红底提示块换成 `FluentInfoBar severity="error"` |
| QML 组件加载门禁 | 完成 | `tests/qml_components_load_test.cpp` + `qml_components_load` 用例，14 个组件全部实例化 |

使用注意：clangd 首次查询某个重编译单元要先建 preamble（`CameraManager.cpp`
约 25 MB、1 秒左右），期间查询可能返回空结果，重试一次即可；`--background-index`
建索引完成后跳转更快。QML 未接入 `qmlls`，仍属缺口。

未做：Fluent 控件的其余缺口（ContentDialog、ToolTip 封装、MenuFlyout、
TableView、可折叠导航、Card、Badge），以及第 4 节第 3 步的巨型 QML 页拆分。

## 6. 视觉验证工具

界面改动过去只能靠"看代码猜"，`screencapture` 又被系统权限挡住。现在有离屏渲染：

```bash
# 任意 QML 文件 → PNG；第四个参数是尺寸，--light 切浅色
QT_QPA_PLATFORM=offscreen ./build/uiShot <qml文件> <输出.png> 1280x800 [--light]
```

工具在 `tools/uishot/uishot.cpp`（目标 `uiShot`）。Window 根直接渲染，Item 根自动套一层
Window。组件全集画廊在 `tools/ui-gallery/DesignGallery.qml`，不注册进应用模块。

当前渲染结果（深色 / 浅色）：

![组件画廊（深色）](images/gallery-dark.png)

![组件画廊（浅色）](images/gallery-light.png)

登录页：

![登录页（深色）](images/login-dark.png)

![登录页（浅色）](images/login-light.png)

### 这一轮通过渲染发现并修掉的视觉缺陷

| 问题 | 原因 | 修复 |
| --- | --- | --- |
| 按钮图标贴左、文字居中 | `contentItem` 被控件拉伸成整行，`RowLayout` 把图标和文字推开 | 用 `Item` 包住 `RowLayout` 并 `anchors.centerIn` |
| 禁用按钮看起来仍可点 | 只有背景 `opacity` 降到 0.48，文字没变 | `contentItem` 同步降透明度 |
| 未勾选复选框像实心块 | 底色用了 `Theme.control` | 改透明底 + 1px `borderStrong` 描边 |
| 开关关闭态旋钮过亮 | 旋钮用 `textSecondary` | 改 `textMuted`，焦点改双层环 |
| 长路径提示文字溢出 | `Text.Wrap` 不拆无空格长串 | 改 `Text.WrapAtWordBoundaryOrAnywhere`（优先词边界） |

另外 `aravis_camera_smoke` 现在走 `CameraManager::connectCamera` 异步接口并轮询
`cameraInfo()`，覆盖的是 UI 真正使用的那条路径，而不是跨线程直接戳设备对象。

## 7. 页面巡检（第 2 轮）

用 `uiShot` 把 10 个页面逐一渲染后发现的问题与修复：

| 页面 | 问题 | 修复 |
| --- | --- | --- |
| 相机工作台 | 预览区只有 270px 宽：`ScrollView.contentWidth` 绑定子项宽度、子项又绑定 `availableWidth`，形成循环，整列塌成隐式宽度 | `contentWidth: availableWidth` + 子项 `width: tuneScroll.availableWidth`；预览高度 230 → 320 |
| 相机工作台 | 参数输入框被拉伸到约 400px，排版散乱 | 改成「标签 64px + 输入 150px」的成对行布局，末尾放弹性占位 |
| 相机工作台 | 数值框可输入任意字符，非法值靠 `numberValue()` 兜底 | `ParamField` 加 `DoubleValidator` + 数字输入提示；触发源字段 `numeric: false` |
| 连接管理 | 「新建连接」是手写绿色描边按钮，绿色语义被滥用 | 换成 `FluentButton kind="secondary"` + plus 图标 |
| 全局脚本 | 「执行」是手写绿色胶囊按钮，编辑器与页面同色无边界 | 换成 `FluentButton kind="primary"`；编辑器加 `Theme.editor` 底色与 1px 边框 |
| 运行看板 | 单独渲染时 `Qt.callLater` 里 `root` 为空（工具重复实例化导致） | `uiShot` 不再销毁试加载的实例，避免引擎报 null |

当前页面截图：

相机工作台：

![相机工作台](images/camera-workbench.png)

运行看板：

![运行看板](images/run-board.png)

连接管理：

![连接管理](images/connections.png)

全局脚本：

![全局脚本](images/script-editor.png)

## 8. 空状态与运行反馈（第 3 轮）

| 页面 | 改动 |
| --- | --- |
| 用户与审计 | 账号列表、账号资料、安全审计三处补空状态：图标 + 标题 + 操作提示 |
| 连接管理 | 空状态改为图标 + 「未选择连接」+ 说明 + 主操作按钮，不再只有一行灰字 |
| 相机工作台 | 新增 `cameraBusy` 状态：连接/断开/采集/应用参数期间显示 14px 不确定进度环，三个按钮同时禁用；15 秒兜底定时器防止信号丢失把界面卡在忙碌态 |

忙碌态下的相机工作台头部（「正在采集」+ 进度环 + 按钮置灰）：

![相机工作台的忙碌状态](images/camera-busy.png)

用户与审计的空状态：

![用户与审计空状态](images/users-audit.png)

## 9. 连接层实装与翻译门禁（第 4 轮）

### Modbus TCP 从"占位"变成真的

排查时发现 `ModbusTcpClient::connect()` 只做了一件事：

```cpp
if (!m_connected) { setConnected(true); setStatusText("已连接"); }
```

没有 `QModbusTcpClient`、没有 TCP、没有读写接口——界面显示"已连接"是假的。
本轮改为真实实现：

| 能力 | 说明 |
| --- | --- |
| 连接生命周期 | 持有 `QModbusTcpClient`，`connectDevice()` 异步连接；`connected` / `statusText` / 新增 `busy` 全部由设备状态机驱动 |
| 参数 | IP、端口写入 `NetworkAddressParameter` / `NetworkPortParameter`；超时 2 s、重试 1 次 |
| 读 | `readHoldingRegisters(address, count)` → 成功发 `registersRead`，失败发 `operationFailed` |
| 写 | `writeHoldingRegister(address, value)` → 成功发 `registerWritten` |
| 错误 | 未连接、地址非法、设备错误都会发 `operationFailed` 并写进 `statusText`，不再静默 |
| 界面 | 连接面板新增状态行：忙碌时 12px 进度环 + 状态文本，失败时显示错误原因 |

连接面板的进行中状态（用模拟连接对象渲染）：

![连接面板的连接状态](images/connection-status.png)

### 闭环测试

`tests/modbus_tcp_connection_test.cpp` 在本机起一个 `QModbusTcpServer`（127.0.0.1:15020），
不依赖 PLC、不占 502：

- 连接成功且 `busy == false`、`statusText == "已连接"`
- 读 0..2 三个保持寄存器得到 10/20/30
- 写寄存器 1 = 99，服务端数据确认落地
- 断开后 `connected == false`、`statusText == "未连接"`
- 未连接时读寄存器必须触发 `operationFailed`

两个坑记一下：`QModbusTcpServer` 必须先 `setMap()` 声明地址范围，并显式
`setServerAddress(1)`，否则客户端请求会被忽略、表现为读超时。

### 翻译缺失与门禁

英文模式会漏出中文：13 条字面量没有英文条目，其中 7 条是前几轮新增文案
（暂无账号、未选择连接等）。已全部补齐。

新增 `tools/i18n-check.py` + ctest `i18n_literals`：扫描所有
`Language.text/status/auditText("…")` 字面量，逐条比对 `Language.qml` 的
`translations` 字典，缺一条就失败。目前覆盖 358 条字面量。

## 10. 串口实装（第 5 轮）

`SerialConnection` 与 Modbus 一样是空壳：`connect()` 只把 `m_connected` 置 true 并写
"已连接"，从未打开任何设备。本轮改为真实实现。

### 实现

| 能力 | 说明 |
| --- | --- |
| 打开 | 按端口名、波特率、数据位、停止位、校验位配置 `QSerialPort`，`open(ReadWrite)` 失败时把 `errorString()` 写进状态 |
| 状态 | `connected` / `statusText` 由真实打开结果和 `errorOccurred` 驱动；设备拔出（ResourceError/PermissionError）立即置为未连接 |
| 接收 | `readyRead` → `dataReceived(QByteArray)` |
| 发送 | `write(QString)` 返回写入字节数，未打开时返回 -1 并上报 `operationFailed` |
| 去重 | 同一条失败连续出现只上报一次（打开失败会同时触发 errorOccurred 和返回值检查） |

### 测试

`tests/serial_connection_test.cpp` 用 POSIX 伪终端替代真实串口：

- `openpty()` 拿到一对主/从 fd，把从端路径交给 `QSerialPort` 打开
- 主机写 `PING` → 连接对象发出 `dataReceived("PING")`
- 连接对象写 `PONG` → 主机从 PTY 读到 `PONG`
- 关闭后 `connected == false`、`statusText == "未连接"`
- 打开不存在的端口必须 `connected == false` 且只上报一次失败

环境受限时（容器、沙箱拿不到 `/dev/ptmx`）测试以 `QSKIP` 跳过而不是误报失败；
在具备设备权限的环境下实测 4 项全部通过。

### 端口枚举

原来串口下拉框写死 `COM1..COM6` 加几个 `/dev/tty*`，macOS 上根本选不到真实设备。
新增 `ConnectionManager::serialPorts()`，用 `QSerialPortInfo::availablePorts()`
按平台枚举 `systemLocation`；面板启动时刷新，并在载入旧配置时把已保存的自定义端口
插回列表，避免 `find()` 返回 -1 导致回显为空。

### 已知限制

- 下拉框只列出检测到的端口，没有"手动输入路径"入口；无设备时无法填自定义路径。
- 读写能力已经具备，但还没接进 IO 信号路由与状态机动作。

## 11. IO 映射接上真实寄存器（第 6 轮）

`IoSignalRouter::applyRegisterInput()` 此前只有测试在调用——应用里没有任何代码
读取 PLC 寄存器，IO 映射界面配了地址也不会生效。本轮补上轮询。

### 轮询实现

| 点 | 做法 |
| --- | --- |
| 触发 | `polling` 打开时按 `pollIntervalMs`（默认 200ms，限幅 20–5000）周期执行 |
| 分组 | 按连接名聚合绑定，同一连接内合并地址：跨度 ≤ 63 时一次读整段，否则逐地址读 |
| 能力探测 | 用 `indexOfMethod("readHoldingRegisters(int,int)")` 判断连接是否支持寄存器读取，串口对象自动跳过 |
| 结果分发 | 订阅连接的 `registersRead(int,QVariantList)`，按 `address + i` 逐值推给 `applyRegisterInput()` |
| 生命周期 | 只在连接 `connected` 为真时轮询；停止轮询立刻不再产生语义事件 |

QML 侧在 `MainContent.qml` 把 `connectionManager` 交给路由器并开启轮询。
没有绑定或连接未就绪时，每个周期直接返回，开销可忽略。

### 闭环测试

`tests/io_polling_test.cpp` 用本机 `QModbusTcpServer` + `ConnectionManager` +
`IoSignalRouter` 验证：

- 绑定「plc1 寄存器 10 的 bit0 → start」
- 服务端把 bit0 置 1 → 路由器经真实 Modbus 读取后发出 `semanticTriggered(start, true)`
- 复位 bit0 → 再次发出 `(start, false)`
- `polling` 关闭后修改寄存器 600ms 内不再产生事件

约 0.75 秒跑完，进程内无外部依赖。

## 12. 脚本输出方向打通（第 7 轮）

脚本 API 里 `readRegs` / `writeReg` / `writeRegs` 早就声明并暴露给了 JS，实现却是调用
连接对象上的 `readRegisters` / `writeRegisters`——而没有任何连接类实现过这两个方法。
`QMetaObject::invokeMethod` 找不到成员时返回 false，脚本得到空结果，写入静默丢失。
状态机动作里写寄存器因此从来没生效过。

### 补齐同步接口

`ModbusTcpClient` 新增：

| 方法 | 说明 |
| --- | --- |
| `readRegisters(int address, int count) -> QVariant` | 返回寄存器值列表；返回类型刻意用 `QVariant` 以匹配 ScriptApi 的 `Q_RETURN_ARG(QVariant)` |
| `writeRegisters(int address, QVariantList values)` | 一次写多个保持寄存器，写完逐个发 `registerWritten` |

脚本是阻塞语义，这两个方法用局部事件循环等应答，2 秒超时；未连接、地址非法、超时、
设备错误都会发 `operationFailed`。

### 闭环测试

`tests/script_register_io_test.cpp` 用本机 Modbus 服务器 + 真实脚本引擎：

- `writeReg('plc1', 5, 4242)` → 服务端寄存器 5 变成 4242
- `writeRegs('plc1', 6, [11, 22])` → 6/7 分别变成 11/22
- `readRegs('plc1', 5, 3).join(',')` 返回 `4242,11,22`
- 断开连接后 `writeReg('plc1', 8, 999)` 不改变服务端寄存器（仍为 0）

56ms 跑完。

### 动作级端到端验证

`tests/state_machine_action_io_test.cpp` 再往上走一层：真实脚本引擎 + 状态机。
状态机 `idle` 的 entryAction 是 `function onEnter(ctx){ writeReg('plc1', 9, 777); }`，
启动后断言本机 Modbus 服务端寄存器 9 真的变成 777（约 1.25s）。
启动前用 `ensureTestAdminSession()` 取得工程师权限——状态机启动有权限校验，
无权限时会报"当前用户无权启动状态机"。

至此「状态机动作 → 脚本 API → Modbus 写寄存器」这条链路整体验证通过。

## 13. 轮询失效可见 + 跳转动作写寄存器（第 8 轮）

### 状态跳转动作

第 12 轮验证了进入动作写寄存器，这轮补上迁移动作：
`tests/state_machine_action_io_test.cpp` 新增用例——状态机从 `idle` 收到 `go` 事件后
执行 `onGo`，脚本 `writeReg('plc1', 10, 555)`，断言当前状态变为 `done` 且服务端
寄存器 10 等于 555。两个用例合计 1.34 秒。

### 轮询失败不再静默

此前 PLC 掉线后，`IoSignalRouter` 只是不再触发语义事件——界面上没有任何提示，
操作员会以为设备还在正常给信号。现在：

| 层 | 改动 |
| --- | --- |
| 路由器 | 订阅连接的 `operationFailed(QString)`；记录 `lastPollError`，并发出 `pollFailed(connection, error)`；下一次读取成功时自动清空 |
| 应用 | `MainContent.qml` 监听 `pollFailed`，写进运行日志（`Logger.logError`），运行看板里能直接看到「IO 轮询失败：plc1 …」 |
| 测试 | `io_polling_test` 新增用例：轮询开始后关闭 Modbus 服务端，断言 `pollFailed` 在 8 秒内触发、连接名为 `plc1`、`lastPollError` 非空 |

实测掉线后 0.8 秒内就能收到失败事件（连接被重置，不需要等到 2 秒读超时）。

## 14. 轮询失败的界面提示（第 9 轮）

上一轮把 `pollFailed` 接进了运行日志，但日志要主动去看。这轮把故障提升到界面层级：

- `RunPage` 新增 `ioRouter` 属性，`MainContent` 装配时传入路由器。
- 顶部工具栏下方插入 `FluentInfoBar`（`severity: "error"`）：标题「IO 映射已失效」，
  正文直接显示 `lastPollError`，关闭按钮本地 `ioAlertDismissed` 收起。
- 新的 `pollFailed` 事件会把 `ioAlertDismissed` 重置为 false——操作员关掉一条旧故障后，
  再次掉线仍然会重新弹出。
- 新增文案「IO 映射已失效」已补英文条目，`i18n_literals` 仍为 0 缺失。

用伪造的路由器对象（只暴露 `lastPollError` 与 `pollFailed` 信号）渲染验证：

![运行看板的 IO 失效提示](images/run-io-alert.png)

红条出现在「运行看板」工具栏下方，内容区整体下移，没有遮挡图像窗口与操作面板。

## 15. 运行页 IO 实时状态（第 10 轮）

### 静态审计结论

对全部 QML 跑了一遍 `qmllint` 的 `missing-property` 检查（专挑"调用了不存在的
属性/方法"这类静默失效），只有 `Theme.qml` 里 `Qt.application.font` 一条
类型信息误报，没有发现新的失效绑定。

### 新增运行页 IO 面板

操作员在运行页看不到 IO 信号状态，只能靠日志。现在：

- `IoSignalRouter` 新增 `inputStates`（`bindingId -> bool`），在电平变化时更新，
  `clearInputHistory()` 时清空。
- 新组件 `ui/qml/components/IoStatusList.qml`：按绑定列出名称、语义（启动/暂停/
  继续/停止/保持）和绿灰电平点，无绑定时显示「暂无 IO 映射」。
- `RunPage` 右栏「操作控制」与「运行数据/状态机状态」面板之间插入该列表，随轮询实时刷新。
  **（已移除：运行界面不再显示 IO 状态，组件文件同步删除；IO 逻辑仍由状态机页与脚本使用）**

![运行页的 IO 状态列表](images/run-io-status.png)

### 一个真实的崩溃

第一版实现直接在 `processBinding()` 里 `emit inputStatesChanged()`，结果
`io_polling` 在第一个用例结束后 SIGSEGV（`EXC_BAD_ACCESS`，地址 0x1，
栈落在 `std::__cxx_atomic_load<int>`，lldb 无法继续展开）。

逐层二分确认是这一句 `emit` 触发的：去掉发射就恢复正常。因为它运行在
"Modbus 应答信号 → 路由器槽函数"的调用链里，属于对设备回调的重入式通知。
改成合并排队后问题消失，顺带避免了 5Hz 轮询下的高频无效刷新：

```cpp
void IoSignalRouter::scheduleInputStatesChanged()
{
    if (m_inputStatesNotifyPending) return;
    m_inputStatesNotifyPending = true;
    QMetaObject::invokeMethod(this, [this]() {
        m_inputStatesNotifyPending = false;
        emit inputStatesChanged();
    }, Qt::QueuedConnection);
}
```

映射值本身仍然同步更新（读 `inputStates` 立即拿到新值），只有通知是排队的。
对应测试改为 `QTRY_VERIFY` 等待信号；`io_signal_router_test` 新增
`exposesLiveInputStates` 覆盖这个行为。

## 16. Modbus RTU：串口 PLC 也能读写寄存器（第 11 轮）

### 先做抽象，再加协议

`ModbusTcpClient` 里堆积了连接生命周期、寄存器读写、错误上报等全部逻辑。再加一个
RTU 变体会把这份逻辑复制一遍，所以先把公共部分抽成 `ModbusClientBase`：

| 类 | 职责 |
| --- | --- |
| `ModbusClientBase` | 设备状态机 → `connected`/`statusText`/`busy`；异步与同步寄存器读写；错误上报；`slaveId` |
| `ModbusTcpClient` | 只负责把 IP/端口写进 `NetworkAddressParameter` / `NetworkPortParameter` |
| `ModbusRtuClient` | 只负责把串口参数写进 `SerialPortNameParameter` 等 5 个参数 |

子类通过 `applyConnectionParameters()` 提供各自的参数，基类在 `connect()` 前调用。
TCP 的既有测试（`modbus_tcp_connection`、`io_polling`、`script_register_io`、
`state_machine_action_io`）在重构后全部保持通过，说明行为没有变化。

### 副作用：其它模块自动获得串口支持

`IoSignalRouter` 和脚本 API 都是按能力探测的（`readHoldingRegisters`、
`registersRead`、`readRegisters`/`writeRegisters`），RTU 客户端实现同一套接口后，
**IO 轮询、脚本 `readRegs`/`writeReg`、状态机动作写寄存器在串口 PLC 上直接可用**，
不需要改动调用方。

### 接入连接面板

- `ConnectionManager::createModbusRtu(name, port, baudRate, slaveId)`，
  配置文件里 `type: "modbusRtu"` 也走同一路径。
- 面板新增第四个类型「Modbus RTU」，与串口共用端口/波特率/数据位/停止位/校验位，
  额外显示「从站 ID」。

![连接面板的 Modbus RTU 类型](images/connection-modbus-rtu.png)

### 测试

`tests/modbus_rtu_connection_test.cpp` 覆盖契约层：类型标识、参数读写、无串口时的
连接失败与读写报错、管理器创建与重名拒绝。

端到端报文由 `tests/modbus_rtu_loopback_test.cpp` 覆盖：测试自己用 `openpty()`
建两对伪终端并做双向字节桥接，`ModbusRtuClient` 打开 `slaveA`、
`QModbusRtuSerialServer` 打开 `slaveB`，等价于一根交叉串口线。验证同步读写、
服务端数据落地和异步 `readHoldingRegisters`。实测 71ms 跑完。

macOS 的伪终端有两个坑，都踩过：

1. **从端必须有持有者**。只留 master fd 时，写进 master 的数据不会送到从端
   （实测只能在 master 侧回读）。桥接器要一直持有两端从端的 fd。
2. **从端默认是"行为良好"的用户终端**：行缓冲、回显、ICRNL 会把 Modbus 二进制帧
   吞掉或改坏。`openpty()` 时必须传入 `cfmakeraw()` 出来的 termios，否则表现为
   客户端读到超时、服务端显示已连接却收不到请求。

沙箱/容器里 `openpty()` 返回 `EPERM` 时测试以 `QSKIP` 跳过，需要有设备权限的环境执行。

顺带记一个 Qt 限制：`QModbusDevice::ConnectionParameter` 没有流控项，
`SerialFlowControlParameter` 不存在，流控只能依赖 `QSerialPort` 默认值。

## 17. 生产数据积压提示（第 13 轮）

数据库断开时 `PostgresStore` 会把记录留在内存队列里并定时重试，但界面上只有数据库页
的一个数字。运行中的操作员看不到这个风险——应用一退出，队列里的批次和检测结果就没了。

- `RunPage` 新增 `productionStore` 属性，`MainContent` 装配时传入。
- 顶部新增 `FluentInfoBar`（warning）：`enabled && !connected && pendingCount > 0` 时显示
  「生产数据未写入数据库 / 数据库未连接，待写入 N 条；退出应用将丢失。」
- 关闭后本地忽略；队列清零时重置忽略标记，下次积压重新提示。

![运行看板的生产数据积压提示](images/run-store-alert.png)

与第 14 节（第 9 轮）的 IO 失效红条并列显示：两者都是"界面看起来在正常运行、实际
数据已经不可靠"的场景，必须让操作员看到。

## 18. 相机连续预览（第 14 轮）

相机页此前只能一帧一帧点「采集预览」，没有连续观察画面变化的手段。

- 新增 `continuousPreview` 开关与一个节拍定时器：间隔按帧率计算
  （`max(200ms, 1000/fps)`，因为每次采集都会落盘一张预览图），只有相机已连接、
  不在忙、且已选择相机时才运行。
- 头部新增「连续预览」开关；相机断开时自动关闭，避免空转重连。
- 连续模式下状态文案改为「连续预览中」，与单帧的「正在采集」区分。
- 采集逻辑复用既有 `captureCamera` 链路，没有新增 C++ 路径。

![相机页的连续预览开关](images/camera-live-preview.png)

### 页面级行为测试

`tests/camera_live_preview_test.cpp` 第一次用 **QML 页面本身**做行为断言：加载真实
`CameraPage.qml`，接上 `CameraManager` 的模拟相机并建立连接，打开
`continuousPreview`，断言 `cameraCaptureFinished` 在 5 秒内至少触发 2 次；关闭后
等待 1 秒，采集次数不再增长（只允许一次在途）。

这一步也顺带验证了页面的属性注入方式（`cameraMgr`、`selectCamera`），以后改页面
装配逻辑有回归保护。实测 1.87 秒跑完。

## 19. 状态机页文档契约测试（第 15 轮）

状态机页 1595 行，一直是拆分前最大的风险点。这轮先加一道契约测试，把"页面导出的
文档必须能被 Runner 直接加载"固化下来，后续拆分才有回归保护。

`tests/state_machine_page_test.cpp`（258ms，2 个用例）：

1. **示例文档可被 Runner 消费**——调用页面的 `loadExample()`，取 `machineDocument()`，
   断言 `version == 6`、状态数 ≥ 5、每个状态都带 `id/title/x/y` 与
   `arrayScan.enabled/moveAction/captureAction/points`（缺字段会被 Runner 静默当成默认值），
   最后 `JSON.stringify` 后交给 `StateMachineRunner::loadDocument()` 必须成功。
2. **新增状态进入导出文档**——`addState()` + `setStateField("title", ...)` 之后，
   导出文档的状态数 +1 且能找到新标题，且同样能被 Runner 加载。

踩到一个小坑：QML 的 JS 函数没有声明返回类型，`Q_RETURN_ARG(QVariantMap, ...)`
会报 "cannot convert from QVariant to QVariantMap"，必须按 `QVariant` 取回再 `toMap()`。

## 20. 状态机页拆分：右栏检查器（第 16 轮）

状态机页从 **1595 行降到 1172 行**，右栏 451 行抽成
`ui/qml/panels/StateInspectorPanel.qml`。

### 抽取方式

右栏只依赖三类外部符号，因此没有把属性复制一遍，而是传一个页面引用：

- `root.*`（约 30 个属性/函数）→ `panel.page.*`
- `stateModel` / `transitionModel` 两个 `ListModel` 的 id 不能跨组件访问，
  所以页面新增了 `readonly property var stateModelRef / transitionModelRef`，
  面板通过 `page.stateModelRef` 使用
- 内联组件 `EditorButton` 复制进面板（7 行）

页面侧变成：

```qml
StateInspectorPanel {
    Layout.preferredWidth: 350
    Layout.fillHeight: true
    page: root
}
```

### 验证

1. **像素级比对**：拆分前后各渲染一次 1280×800，`ImageChops.difference` 的 bbox 为
   `None`——完全一致，没有任何布局或绑定漂移。
2. `state_machine_page` 契约测试仍通过（页面导出的文档仍可被 Runner 加载）。
3. `qmllint` 告警数：拆分前页面 32 条，拆分后页面 16 + 面板 16 = 32 条，没有新增。
4. 全部 24 个测试通过，成品 app 启动无报错。

### 过程中踩的坑（值得记住）

- 拼接时先插入属性行、再用旧索引切片，导致把右栏切坏。这类"文本手术"必须先切片
  再插入，或一次性基于同一份文本计算所有索引。
- 恢复靠的是 Qt Creator 构建目录里的 QML 源码副本
  （`build/Qt_6_10_3_for_macOS-Debug/MachineVision/ui/qml/...`），它保留了编辑前的完整文件。
- 抽取后的组件必须给页面加 `import "../panels"`，否则运行时报
  "StateInspectorPanel is not a type"（编译期不报）。

## 21. 状态动作里的寄存器写入生成器（第 17 轮）

状态机动作本来就是脚本，写寄存器要手写 `writeReg("plc1", 5, 1);`，容易拼错。
现在右栏「运动动作」下方新增「寄存器写入」区域：选连接、填地址和值，点「加入动作」
就把语句追加到当前选中的进入/退出动作（跟随「写入位置」下拉）。

- 页面把原来的 `applyMotionAction()` 里的拼接逻辑抽成公共函数
  `appendActionSnippet(targetField, snippet)`，运动动作和寄存器写入共用；
  追加模式下会换行拼接而不是覆盖。
- 面板侧只负责拼 `writeReg(...)` 字符串，不引入任何新的运行时路径——脚本 API 与
  连接层都是既有实现。

![状态机右栏的寄存器写入生成器](images/state-register-write.png)

测试：`state_machine_page` 新增用例调用 `appendActionSnippet("entry", ...)`，断言
导出文档的 `entryAction` 包含该语句、二次追加是换行拼接、且整份文档仍能被
Runner 加载。

顺带修了一个自己引入的布局问题：第一版把连接、地址、值放在同一行，隐式宽度超过
面板 322px 的可视宽度，导致右栏整体被横向裁切；改成两行后恢复正常（用渲染对比确认）。

## 22. 状态机页拆分：图画布（第 18 轮）

继续按第 20 轮的方法拆分，这次抽的是画布：

| 文件 | 行数 | 内容 |
| --- | --- | --- |
| `StateMachinePage.qml` | **1030**（原 1595） | 函数、工具栏、页面装配 |
| `StateInspectorPanel.qml` | 505 | 右栏属性/动作/运动/寄存器写入 |
| `StateGraphCanvas.qml` | 166 | 网格、迁移连线、节点、空状态 |

画布只依赖 `root.` 上的 9 个符号（选中/拖动/迁移/初始态/当前态），同样用
`property var page` 传递，`stateModel` / `transitionModel` 走页面暴露的
`stateModelRef` / `transitionModelRef`。块内的 `canvasFlick`、`graphSurface`、
`transitionCanvas` 三个 id 只在块内使用，随组件一起搬走。

### 验证

- 拆分前后渲染 1280×800，`ImageChops.difference` 的 bbox 为 **None**（像素级一致）。
- `qmllint`：页面 0 + 画布 16 + 面板 16 = 32 条，与拆分前页面单独 32 条一致。
- `ctest` 24/24 通过（含 `state_machine_page` 契约测试）。
- 成品 app 启动无报错。

### 踩坑记录

从外层 `Rectangle` 搬 `Flickable` 时，包装器里重复写了一遍 `clip` /
`contentWidth` / `contentHeight` / `boundsBehavior`，同时原块的 `id: canvasFlick`
也留着，QML 报 "Property value set multiple times"。抽取时要么保留原属性、只换根类型，
要么把属性全部显式搬走——不要两边都写。

## 23. 诊断页（第 19 轮）

现场排障时信息是散的：插件加载状态要去相机页翻，连接状态在连接页，数据库队列在
数据库页，内存占用在底部状态栏。新增只读「诊断」页把它们集中起来：

| 区块 | 内容 |
| --- | --- |
| 应用与系统 | 应用名/版本、平台、内存占用、当前用户与角色 |
| 相机插件 | 每个插件的名称/版本/状态（loaded/failed）与错误原因 |
| 相机 | 已创建相机、连接状态、状态文本 |
| 连接 | 连接名、连接状态、状态文本 |
| 生产数据库 | 启用/连接状态、待写入与已写入条数、最近错误 |
| 插件搜索路径 | 实际扫描的目录，便于排查"插件没被加载" |

- 只读，不改任何配置；插件区提供「刷新插件」按钮调用 `PluginManager.refresh()`。
- 权限：新增能力 `system.diagnose`（工程师及以上可见），导航末尾多一个「诊断」项。
- 相机/连接状态用 2 秒 `revision` 低频刷新，其余字段直接绑定。

![诊断页](images/diagnostics-page.png)

### 新增页面加载冒烟测试

抽右栏时踩过 "StateInspectorPanel is not a type"（编译期不报、运行期才炸）。
新增 `tests/pages_load_test.cpp`：用空依赖实例化全部 11 个页面，任何缺失 import、
语法错误或 `onCompleted` 空指针都会让测试失败。

它第一次运行就抓到 `RunPage` 里对 `productionStore` 的空引用（`Connections` 回调与
提示文案各一处），已加空值保护。顺带说明这个测试不是摆设。

## 24. 复制状态节点（第 20 轮）

状态机里经常要建几个结构相近的状态（如"检测工位 1/2/3"），之前只能新增后逐个
重填动作与阵列配置。现在右栏底部新增「复制状态」：

- 复制选中状态的**全部字段**（进入/退出动作、阵列扫描配置、尺寸等），
  标题加「副本」、坐标偏移 40px，id 自动避让为 `原id_copy`、`原id_copy2`…
- 复制后自动选中新状态，标记 dirty。
- 与「删除状态」相邻，符合"先复制再微调"的编辑习惯。

![状态机的复制状态按钮](images/state-duplicate.png)

测试：`state_machine_page` 新增用例——加载示例、选中带动作的 `running`、调用
`duplicateState()`，断言状态数 +1、`running_copy` 的进入/退出动作与源状态一致、
坐标已偏移、标题含「副本」；连续复制两次生成不同 id；导出文档仍能被 Runner 加载。

## 25. 状态机校验（第 21 轮）

旧状态机文件或手改 JSON 出问题时，以前只有"跑不起来"这一种反馈。现在有显式校验：

- `validateMachine()` 返回 `[{text, blocking}]`：
  - 阻塞：没有状态、状态 ID 为空/重复、初始状态不存在、迁移的起点/终点不存在、迁移缺少事件名
  - 提醒：状态没有任何迁移指向（可能不可达）
- 工具栏新增「校验」，弹窗按阻塞（红）/提醒（黄）列出全部问题。
- `saveMachine()` 先校验：存在阻塞问题就拒绝保存并记录日志；只有提醒时照常保存。
- 载入逻辑拆成 `applyMachineDocument(document)` + `loadMachineFromText(text)`，便于导入与测试。

### 顺带修掉的两个"静默吞掉"

1. **悬空迁移被丢弃**：`loadMachine` 原来把解析不到端点的迁移直接 `continue`，用户永远看不到
   这条配置错了。现在保留原始 id，校验会报「迁移 t1 的目标状态不存在：ghost」。
2. **空事件被默认成 "event"**：缺失事件名会被悄悄补上，导致迁移永远等不到事件。
   现在保留空字符串，校验报「迁移 t2 缺少事件名」。

### 验证

`state_machine_page` 新增用例：加载一份故意写坏的状态机（重复 id、指向 ghost 的迁移、
空事件），断言导出问题里包含这三类、阻塞项 ≥3、且 `saveMachine()` 返回 false。
示例流程校验零问题。

![状态机校验弹窗](images/state-validation.png)

## 26. 配方导入/导出（第 22 轮）

整机配方原来只能在 `Recipes/Applications/` 里手工拷文件，换机器或做备份都靠命令行。
现在配方页提供导入/导出：

- **导出**：把选中配方写成 JSON（保持原 id/名称/配置），用于备份或拷到另一台设备。
- **导入**：读取 JSON，校验 `recipeType` 与 `schemaVersion`，**一律保存为草稿**
  （导入的东西不该直接投入生产），重名自动加「(导入)」后缀，返回新 id 并选中。
- 两者都要求 `recipe.edit` 权限；后端在 `ApplicationRecipeManager`
  （`exportRecipe` / `importRecipe`），QML 只负责拉起 `FileDialog`。

依赖新增 Qt 模块 `Qt6::QuickDialogs2`（`CMakeLists.txt` 与 `Application.cmake` 均已加入）。
打包发布时需要把它一起部署，和现有 Qt 运行时依赖同样处理。

测试：`application_recipe_test` 新增用例——保存配方 → 导出到临时目录 → 校验文件里的
`recipeType` 与名称 → 导回同一目录（断言新 id、名称带「(导入)」、配置值一致）→
非配方 JSON 必须被拒绝并给出错误信息。导出路径特意放在配方目录之外，否则导出文件
本身会被扫描成第三份配方（第一次跑测试时就踩到了）。

## 27. 导入命名去重 + 诊断页数据目录（第 23 轮）

### 修掉重复导入的命名冲突

第 26 轮的重名处理只判断了一次：第二次导入同一份配方时，生成的「(导入)」名字其实
已经存在，结果列表里出现两个同名配方。现在循环到真正唯一（`(导入)`、
`(导入) 2`、`(导入) 3`…），并由测试固定：连续导入两次后三份配方名称互不相同。

### 诊断页新增「数据目录」

现场最常做的事之一就是"去目录里看一眼"。诊断页新增一组路径，每条带「打开」按钮：

- 应用数据根（`FileConfig.dataRoot()`，开发环境即项目根）
- 状态机文件、连接配置、脚本、配方、账号、数据库配置

打开动作由新的 `FileConfig.revealPath()` 实现（目录直接打开，文件则打开其所在目录）。
`QDesktopServices::openUrl` 在无界面环境下会返回 false，因此这条只能手工验证，
测试覆盖不到。

![诊断页的数据目录](images/diagnostics-page.png)

## 28. 状态机文档层抽成 JS 模块（第 24 轮）

继画布、右栏之后，最后一块结构性工作是文档层：`validateMachine` /
`machineDocument` / `applyMachineDocument` 三个函数约占 270 行，与界面无关。
现在抽到 `ui/qml/logic/StateMachineDocuments.js`（224 行，`.pragma library`）。

- 前两个函数显式接收 `stateModel / transitionModel / machineName / initialId / ioBindings`，
  不依赖 QML 上下文；第三个接收 `page` 引用（它要调用 `clearModel`、`resolveStateId`、
  `synchronizeRunner` 并写回页面属性）。
- 页面保留同名薄包装，调用方和测试完全不用改：

```qml
function machineDocument() {
    return Docs.machineDocument(stateModel, transitionModel, machineName,
                                initialId, ioBindings)
}
```

- JS 文件已加入 `cmake/Application.cmake` 的 `QML_FILES`，会随 QML 模块打包
  （构建目录的 `appMachineVision_raw_qml_0.qrc` 里能查到）。

### 验证

- `state_machine_page` 的 7 个用例全部通过——它们正好覆盖导出文档结构、示例加载、
  增删状态、复制、动作追加、坏文档校验与保存拦截，是对这次搬家最直接的回归。
- `ctest` 25/25 通过；页面渲染与搬迁前一致；成品 app 启动无报错。

当前状态机相关文件规模：

| 文件 | 行数 |
| --- | --- |
| `StateMachinePage.qml` | 1032 |
| `StateInspectorPanel.qml` | 511 |
| `StateGraphCanvas.qml` | 166 |
| `StateMachineDocuments.js` | 224 |

## 29. 全局回归：主题与语言（第 25 轮）

把 11 个页面在深色下全部渲染了一遍拼成对照图，又对关键页面做了浅色与英文检查。
发现并修复了一个真实的 Fluent 缺陷：

### 亮色主题下禁用的主按钮是白底白字

`FluentButton` 禁用时背景退化成 `Theme.control`（亮色即 `#ffffff`），但内容颜色仍按
`isPrimary` 取 `textOnAccent`（同为白色）。结果「加入动作」「采集预览」这类禁用的主按钮
在浅色主题下**完全看不到文字**，只剩一个几乎隐形的框。

修法：内容颜色统一由两个派生属性决定，禁用时一律退回 `Theme.textMuted`：

```qml
readonly property color contentColor: !enabled ? Theme.textMuted
                                     : isPrimary ? Theme.textOnAccent : ...
readonly property color secondaryContentColor: !enabled ? Theme.textMuted ...
```

修复前后对比：同一行「试运行 / 加入动作」在浅色下，修复前只有「试运行」可见，修复后
「加入动作」也能看到灰色文字。

![状态机右栏（浅色主题，修复后）](images/state-machine-light.png)

### 语言检查结论

- 诊断页、配方页、用户页切到英文后**没有中文残留**（`i18n_literals` 覆盖 401 条字面量）。
- 深色主题下状态图画布、右栏、画布连线均正常；浅色下网格与连线对比度也足够。
- 登录页在离屏渲染里显示"无法创建账号数据目录"是沙箱限制（Auth 目录在工作区之外），
  不是产品缺陷。

### 证据

- `ctest` 25/25 通过；成品 app 启动无报错。
- 11 个页面深色渲染全部成功（对照图在 `/tmp/reg/sheet-dark.png`，未入库）。

## 30. 运动页拆分：轴参数表单（第 26 轮）

`MotionPage.qml` 曾是剩余文件里最大的（1001 行），这轮把中间的「轴参数 / 寄存器映射」
表单（243 行）抽成 `ui/qml/panels/MotionAxisEditor.qml`：

| 文件 | 行数 |
| --- | --- |
| `MotionPage.qml` | 764（原 1001） |
| `MotionAxisEditor.qml` | 272 |

该块只依赖 5 个页面符号（`axisValue` / `setAxis` / `setAxisNumber` /
`connectionChoices` / `revision`），继续用 `property var page` 传递；页面的
`FieldLabel`、`SectionTitle` 两个内联组件复制进组件（12 行）。

### 验证

拆分前后渲染 1280×800，`ImageChops.difference` 的 bbox 为 **None**（像素级一致）。
`pages_load`、`ctest` 25/25、成品 app 启动均通过。

![运动页的轴参数表单](images/motion-axis-editor.png)

### 过程中的三个坑（都是同一类：机械替换伤及无辜）

1. 用「过滤掉 `Layout.fillWidth: true` 行」的方式去掉外层附加属性，结果把块内
   27 处 `Layout.fillWidth` 一起删了，渲染时表单被挤成窄列。
   正确做法是**只按索引删前两行**。
2. 把原块的收尾 `}` 一起搬进组件，又多补了一个 `}`，QML 报 "Unexpected token"。
3. 复制内联组件时漏了 `FieldLabel`/`SectionTitle`，运行期才报
   "FieldLabel is not a type"——`pages_load` 测试正好能抓这类问题。

## 31. 配方与当前配置的对比（第 27 轮）

「载入并应用」会整机覆盖，但应用前看不到会改什么。现在配方页提供「对比当前」：
把配方与当前设备配置逐分区比较，按「相同 / 修改 / 新增 / 删除」分级展示。

- 后端在 `ApplicationRecipeManager::compareConfiguration(current, recipe)`，只做结构比较：
  顶层分区固定顺序（相机 → 连接 → 算法 → 变量 → 脚本 → 布局 → 运动 → 状态机 → 执行），
  数组按 `name`/`id` 建键统计新增/删除/修改数量，对象按字段统计修改项数，
  没有子结构差异时给出「值已变化」。
- 界面是一个只读弹窗，颜色沿用语义色：相同灰、修改黄、新增绿、删除红。
- 对操作员也可见（只读），方便确认"这条配方会动什么"。

![配方对比弹窗](images/recipe-diff.png)

测试：`application_recipe_test` 新增用例——两份配置里布局相同、相机 1 增 1 删 1 改、
变量新增，断言分区状态与「新增 1，删除 1，修改 1」的统计文本。

顺带确认了一件事：之前怀疑「当前配方包含的配置」计数恒为 0，用加载了真实配方的探针
验证后发现计数是正确的（`currentConfiguration` 有正确的三元表达式），没有这个问题。

## 32. 运行布局未保存提示（第 28 轮）

运行页的布局编辑（加/删/移动/缩放窗口）只存在内存里：只有到配方页点「保存当前状态」
才会写进配方。以前界面上完全看不出来，改完布局直接重启就丢了。

- `RunPage` 新增 `layoutDirty`：`appendWidget` / `removeWidget` / `moveWidget` /
  `resizeWidget` 打脏标记；`applyLayoutConfiguration`、`createDefaultDashboard`、
  配方保存成功（新增 `RecipePage.recipeSaved` 信号 → `MainContent` 调用
  `runPage.markLayoutSaved()`）都会清除。
- 顶部新增黄色提示条「运行布局未保存」，说明改动只在内存、并指引到配方页保存。
- 首次启动创建默认布局不算改动，因此不会误报。

![运行布局未保存提示](images/run-layout-unsaved.png)

验证：默认渲染无提示条；探针把 `layoutDirty` 置真后提示条出现（上图）。
`ctest` 25/25、成品 app 启动无报错。

## 33. 运动页拆分：点位面板（第 29 轮）

继续第 26 轮的拆分，这次抽右侧 172 行的「点位库 / 当前位置」：

| 文件 | 行数 |
| --- | --- |
| `MotionPage.qml` | **597**（原 1001） |
| `MotionAxisEditor.qml` | 272（轴参数 / 寄存器映射） |
| `MotionPointPanel.qml` | 208（点位库 / 位置监控） |

该块依赖 12 个页面符号（点位增删、坐标读写、轴摘要、忙碌状态等），依旧用
`property var page`；`FieldLabel`、`SectionTitle`、`EditorButton` 三个内联组件复制进面板。

### 验证

- 拆分前后渲染 1280×800，`ImageChops.difference` 的 bbox 为 **None**（一次通过）。
- `ctest` 25/25；`pages_load` 覆盖新组件类型解析；成品 app 启动无报错。

![运动页（点位面板已抽出）](images/motion-page.png)

### 剩余大文件

| 文件 | 行数 | 说明 |
| --- | --- | --- |
| `ArrayScanDialog.qml` | 1078 | 单一对话框，内部已按区域组织，拆分收益低 |
| `StateMachinePage.qml` | 1032 | 已拆出画布/右栏/文档层，剩余是交互函数 |
| `MotionPage.qml` | 597 | 三栏均已独立组件化 |

## 34. 日志落盘（第 30 轮）

`Logger` 过去只把日志存在内存里：进程一退、或崩溃重启，现场就什么都不剩。
现在每条日志同时写入按天分文件的磁盘日志：

- 路径：`<数据根>/Logs/machinevision-YYYY-MM-DD.log`，可用 `MACHINEVISION_LOG_DIR`
  覆盖；数据根规则与其他配置一致（`MACHINEVISION_BASE_DIR` 或应用目录向上三级）。
- 格式：`2026-11-30T19:21:50 info app 日志系统启动`（ISO 时间 + 级别 + 来源 + 内容）。
- 写入在 `appendEntry` 里完成，`info/warning/error/critical` 全级别都落盘；用互斥锁
  保护，状态机动作线程写日志也不会串行破坏文件。
- 启动时写入一条「日志系统启动」，保证每次运行都有当天文件，而不是等到第一次报错。
- 诊断页「数据目录」新增「日志目录」一行，可直接打开。

### 验证

- 新增 `logging` 测试（3ms）：把 `MACHINEVISION_LOG_DIR` 指到临时目录，写入三条不同
  级别日志，断言当天文件存在且包含内容与级别。
- 实际启动 app 后 `build/Logs/machinevision-2026-11-30.log` 出现并随每次启动追加。
- `ctest` **26/26 通过**；`Logs/` 已加入 `.gitignore`。

## 35. 日志保留与清理（第 31 轮）

按天分文件后，日志会一直累积。现在启动时按保留天数清理：

- 默认保留 **30 天**，可用 `MACHINEVISION_LOG_KEEP_DAYS` 覆盖；
  设为 `0`（或负数）表示**关闭清理**。
- 只清理目录下匹配 `machinevision-*.log` 且修改时间早于阈值的文件，
  其它文件（例如用户自己放的笔记）不动。
- 清理发生在 `Logger` 构造时、写本次启动记录之前，避免刚写的当天文件被误删。

### 验证

`logging` 测试新增用例：临时目录里造三个文件——60 天前的日志、2 天前的日志、
一个 `notes.txt`；构造 `Logger` 后断言旧日志被删、近期日志与无关文件保留；
再把 `MACHINEVISION_LOG_KEEP_DAYS=0` 后构造第二个实例，断言 60 天前的文件仍在。

`ctest` 26/26 通过；实际启动 app 后 `build/Logs/` 只有当天文件。

## 36. 收尾核对（第 32 轮）

前 31 轮各节末尾都留了「仍待处理」，很多条目已经完成或已决定不做。这里做一次统一
核对，后续以本节为准。

### 已关闭的条目

| 条目 | 结论 |
| --- | --- |
| 用户/审计页空状态 | 已完成（第 3 轮） |
| 连接建立忙碌反馈 | 已完成（连接层重构 + 状态行） |
| 串口寄存器抽象 | 用 Modbus RTU 覆盖（第 11 轮）；ASCII 协议设备不在范围内 |
| 状态机页拆分 | 已完成（画布 / 右栏 / 文档层三拆 + JS 逻辑层） |
| 运动页拆分 | 已完成（轴表单、点位面板两个组件） |
| 日志轮转 | 已完成（按天分文件 + 保留天数清理） |
| IO 输出映射（脚本方案） | 状态动作里的「寄存器写入生成器」可覆盖（第 17 轮） |
| 双主题/双语回归 | 已完成（第 25 轮，并修复禁用主按钮白字问题） |
| 配方导入/导出/对比 | 已完成（第 22、26、27 轮） |

### 仍未完成（需要环境或决策）

1. **生产数据查询页** —— 需要本地 PostgreSQL。缺少服务端时无法验证 SQL 与结果渲染，
   只能写不能验，因此暂停。启动 Postgres.app 后即可继续。
2. **IO 输出映射 UI** —— 需要确认语义：状态进入写寄存器，还是检测结果（OK/NG）写寄存器。
   当前用脚本生成器过渡。
3. **相机流式预览** —— 连续预览是"定时单帧采集"，高帧率需要相机插件提供流式接口；
   属于协议层扩展，不是界面问题。
4. **人工目视验证** —— 配方导入/导出文件对话框、"打开目录"按钮、真实登录流程，
   在离屏环境只能验证加载与渲染，需要桌面会话手点一遍。
5. **`ArrayScanDialog.qml` 拆分** —— 有意不做：它是单一对话框，内部已分区，拆分收益低。

### 本轮回归证据

- 11 个页面全部离屏渲染成功，对照图：![页面总览](images/pages-overview.png)
- `ctest` 26/26 通过；成品 app 启动无报错，日志正常落盘。
- README 的目录结构已更新（新增 `logic/`、`tools/`、`.dsh/skills/`，连接层补 RTU）。

## 37. 检测结果导出 CSV（第 33 轮）

检测结果之前只能看屏幕或写数据库，没有"带离设备"的出口。现在运行页顶部新增
「导出结果」：把本次扫描结果写成 CSV。

- 列：`Index,Point,X,Y,Z,Result,Verdict,Value,Error,Image`（表头固定英文，
  便于外部报表工具直接读）。
- 字段含逗号/引号/换行时按 RFC 4180 转义（外层加引号、内部引号翻倍）。
- 数据源是 `stateMachineRunner.scanResults`；没有结果时按钮置灰。
- 用 `FileDialog` 选保存位置，`FileConfig.writeFile` 落盘；成功写运行日志，
  失败记错误。

![运行页的导出结果按钮](images/run-export.png)

### 测试

新增 `run_page` 页面测试：给 RunPage 注入一个带 `scanResults` 的 QML 替身对象，
断言表头、OK/NG 行、含逗号与引号的点位名被正确转义；空结果时只输出表头。

踩到一个坑：C++ 里对普通 `QObject` 用 `setProperty` 加的**动态属性在 QML 里读不到**，
替身必须用 QML 定义（`QtObject { property var scanResults: [] }`）才能被页面访问。

`ctest` **27/27 通过**；成品 app 启动无报错。

## 38. 审计记录导出 CSV（第 34 轮）

用户页「安全审计」标签页新增「导出审计」：把最近 500 条审计记录写成 CSV，供质量追溯
或合规留档。列固定为
`Timestamp,User,Username,Action,Result,Capability,Details`，转义规则与检测结果导出一致。

![安全审计标签页（导出审计按钮）](images/users-audit.png)

### 本轮修掉的一个真实绑定缺陷

`AuthManager.can(...)` 是普通函数调用，QML 无法追踪依赖：写成
`readonly property bool canEdit: AuthManager.can("recipe.edit")` 时，属性只在创建那一刻
求值，登录/登出后不会更新。在正常流程里页面是登录后才由 `Loader` 创建的，所以看不出
问题；但一旦页面在登录前创建（测试、或将来预热加载），权限就会永远停在 false。

统一改成带会话依赖的写法：

```qml
readonly property bool canReadAudit: AuthManager.authenticated
                                    && AuthManager.can("audit.read")
```

配方页的 `canEdit`/`canPublish`、运行页的 `canEditLayout` 一并修了。

### 测试

新增 `users_page` 测试：在临时账号目录启动引擎，通过
`engine->singletonInstance<AuthManager*>()` 登录管理员（**注意**：QML 单例会由引擎创建，
C++ 侧 `AuthManager::instance()` 与它不一定是同一个对象，登录必须针对引擎里的实例），
加载用户页后断言 CSV 表头与 `session.login` 记录。

两个测试侧陷阱：`QTemporaryDir` 若声明在 `initTestCase` 局部，函数结束就会删目录
（审计文件随之消失）；热登录必须在页面加载前完成，否则页面权限属性求值过早。

`ctest` **28/28 通过**；成品 app 启动无报错。

## 39. 相机参数校验（第 35 轮）

相机页的参数输入以前是"静默回退"：`numberValue(text, fallback)` 遇到空值或乱填的内容
直接换成默认值，用户看到输入框里写着 `abc`、点应用却按 5000µs 生效；ROI 宽高填 0 也会
原样下发，真实相机只会返回一个难懂的错误。

现在应用参数前先校验：

- `parameterValues()` 用 `Number(...)` 原样解析（非法输入保留 NaN），
  `parameterIssues(values)` 统一检查范围：
  曝光 1–10,000,000 µs、增益 -100–1000、帧率 0.1–1000 fps、
  ROI 偏移/宽高 0–16384 px（宽高下限 1）、超时 1–600,000 ms。
- 任一不合法就拒绝下发，并在参数区下方显示红色 InfoBar「参数无效」，
  最多列出前三条原因；关闭或下次成功后清除。
- 校验函数显式接收数值表，便于页面测试直接构造用例。

![相机参数校验失败](images/camera-param-invalid.png)

### 测试

新增 `camera_page` 测试：合法参数零问题；曝光 0、宽度 0、帧率 0.01、偏移 -5、超时 0
各报一条；增益为 NaN 时报「不是有效数字」。

`ctest` **29/29 通过**；成品 app 启动无报错。

## 40. 连接参数校验（第 36 轮）

与相机页同样的毛病：`createConnection`/`createModbusTcp`/`createModbusRtu` 不校验参数，
名称为空、端口 0 或 70000、从站地址 300、波特率 0、数据位 9、未知类型都会被接受并
创建对象，问题要等到连接时才以底层错误的形式暴露。

现在 `ConnectionManager` 统一校验：

- **Modbus TCP**：名称非空且不重复、IP 非空、端口 1–65535、从站 1–247。
- **Modbus RTU**：名称、串口设备非空、波特率 1–2,000,000、从站 1–247。
- **串口**：名称、串口设备非空、波特率范围、数据位 5–8、停止位 1/1.5/2、校验位
  None/Even/Odd/Mark/Space。
- **未知类型**：直接拒绝并给出类型名。

新增 `Q_PROPERTY QString lastError` 与 `Q_INVOKABLE QString validateParameters(type, params)`：
后者只校验、不创建对象，供界面在"保存并连接"前先做一次 dry-run，避免参数非法时
把已有连接删掉、还把坏配置写进 JSON。

界面侧：
- 连接设置面板保存前先 `validateParameters`，失败只提示不改状态；
- 创建失败时把 `connMgr.lastError` 写到状态栏；
- 连接页批量加载配置时，创建失败显示「<连接名>：<原因>」。

### 测试

新增 `connection_validation` 测试（8 个用例）：合法 TCP 通过；空名称/IP、端口 0/70000、
从站 0/248 被拒且不留半成品；重命名冲突；RTU 空串口/波特率 0/从站 300 被拒；
串口数据位 9 被拒、合法串口通过；未知类型被拒；`validateParameters` 纯校验无副作用。

`ctest` **30/30 通过**；成品 app 启动无报错。

## 41. 运动配置校验（第 37 轮）

`MotionManager::saveConfiguration` 之前只查重复 ID，其它参数是"规范化"而不是校验：
寄存器地址填 -5 或 70000 都能保存，点位坐标是 NaN 也能存，真实轴的控制命令
直到下发时才以 Modbus 错误的形式失败。

新增 `Q_INVOKABLE QVariantList validateConfiguration(axes, points)`，返回
`[{text, blocking}]`：

- **阻塞**：轴/点位 ID 重复；寄存器地址不在 `-1`（未使用）或 `0–65535` 范围；
  非虚拟轴缺少 `positionRegister` / `commandRegister`；点位坐标不是有限数。
- `saveConfiguration` 现在先跑校验，有任何阻塞项就拒绝保存并返回第一条原因，
  状态栏显示「配置未保存：N 项」。
- 运动页保存时会把其余阻塞项逐条写进运行日志，一次就能看到全部问题，
  而不是改一条试一次。

### 测试

`motion_manager_test` 扩到 9 个用例：寄存器地址 70000 被拒、`-1` 允许、
NaN 坐标被拒、真实轴缺位置寄存器被拒而虚拟轴允许。

渲染与上一轮一致（`ImageChops` 比对为 None）。`ctest` 30/30 通过，连跑三次稳定。

> 备注：本轮有一次 `ctest` 整体报错但未留下失败用例名（日志被后续运行覆盖），
> 之后连续三次全绿，判断为连接类测试的偶发端口/时序问题；再出现会单独排查。

## 42. 校验在界面层的落地验证（第 38 轮）

前几轮的校验测试都在 C++ 层或直接把参数喂给校验函数，界面上是否真的挡住了并不确定。
这轮补了两条界面级测试，并为此做了两处小重构：

- `ConnectionSettingsPanel` 的保存逻辑原本写在按钮的 `onClicked` 里，无法测试。
  抽成 `function applySettings()`，按钮只调用它；测试可以注入替身管理器并断言：
  参数非法时 `validateParameters` 被调用一次、`createConnection`/`removeConnection`
  一次都没调、磁盘上没有配置文件；参数合法时才创建并落盘。
- `MotionPage.saveAll()` 本来就可调用，测试注入替身运动管理器：校验返回阻塞项时
  `saveConfiguration` 不被调用、`statusText` 显示第一条原因；无问题时正常保存。

### 测试

- 新增 `connection_panel`（3 个用例）：非法参数不删旧连接、不写文件；合法参数写文件。
- 新增 `motion_page`（3 个用例）：阻塞时不保存并显示原因；通过时保存一次。

`ctest` **32/32 通过**；成品 app 启动无报错。

## 43. 相机页校验的界面级验证（第 39 轮）

第 35 轮加的相机参数校验只验证了 `parameterIssues(values)` 这个纯函数，`applyParameters`
里"读输入框 → 校验 → 下发"的路径没有被测试。

- 新增 `setParameterTexts(values)`：批量写参数输入框（预设载入、测试、将来的批量编辑共用）。
- `camera_page` 新增两个用例，注入替身相机管理器：
  - 输入 `abc` 当曝光 → `applyParameters()` 返回 false，`applyCameraParametersAsync`
    调用次数为 0，`parameterError` 非空；
  - 输入合法值 → 返回 true，恰好调用一次，且传入参数里的曝光 8000、
    ROI 1280×720 均正确（说明字段解析与类型转换没走偏）。

`ctest` 32/32 通过；成品 app 启动无报错。

至此相机、连接、运动三条输入链路都有了界面级校验测试。

## 44. 当前状态与未完成清单（第 40 轮整理）

前 43 节每节末尾都挂了一段「仍待处理」，累计 35 处、内容高度重复且多数已经完成。
这轮把它们全部删除，只保留本清单；历史 section 只记录"当时做了什么"。

### 当前规模

| 指标 | 数值 |
| --- | --- |
| 测试目标 | 39 个，`ctest` 全绿（含长时间运行与模拟器联调测试） |
| QML | 47 个文件，约 15 000 行（含 `logic/*.js`） |
| C++ | `src/` + `plugins/` + `tests/` 约 18 600 行 |
| 最大 QML 文件 | `ArrayScanDialog.qml` 1078、`StateMachinePage.qml` 1032、`CameraPage.qml` 933 |

### 未完成（需要环境或决策）

1. **人工目视验证** —— 配方导入/导出文件对话框、"打开目录"按钮、真实登录流程、
   真实相机连续预览，离屏环境只能验证加载与渲染，需要桌面会话手点一遍。
2. **相机设备枚举仍在 GUI 线程** —— `devicesForProvider()` 调插件 SDK 枚举设备可能
   耗时；插件线程亲和性未定义，暂不跨线程调用，连接配置页刷新时可能短暂停顿。
3. **插件热重载的外部引用限制** —— 若插件库仍被其他 loader 持有，卸载会失败并明确
   报错；退出阶段为保证稳定不强制卸载。

> 生产数据查询、IO 输出映射、相机内存预览、插件热重载、相机异步拆卸均已完成，
> 见第 74 节。

### 已决定不做

| 条目 | 原因 |
| --- | --- |
| `ArrayScanDialog.qml` 拆分 | 单一对话框，内部已分区，拆分收益低 |
| 串口 ASCII 协议支持 | 寄存器类设备用 Modbus RTU 覆盖；ASCII 协议不在当前产品范围 |
| 页面预热加载 | 页面在登录后由 `Loader` 创建，权限求值时机正确，无需预热 |

### 维护约定

- 新增功能小节只写"做了什么 + 怎么验证"，不再追加「仍待处理」；
  未完成事项直接更新本节列表。
- 键盘快捷方式集中在运行页（F5 / Shift+F5 / Ctrl+Shift+E）与 `Ctrl+Shift+L`，
  新增快捷键时同步给按钮加 ToolTip 提示与 `run_page` 测试。

## 45. 键盘快捷方式（第 41 轮）

运行页是操作员停留时间最长的界面，但启动/停止只能点按钮；语言切换也有快捷键
`Ctrl+Shift+L` 却没有任何提示。

新增（`RunPage`）：

| 快捷键 | 动作 | 生效条件 |
| --- | --- | --- |
| `F5` | 执行全部 / 启动流程 | 不在编辑模式且未在运行 |
| `Shift+F5` | 停止全部 | 运行页可见 |
| `Ctrl+Shift+E` | 切换编辑布局 | 有 `layout.configure` 权限 |

对应的三个按钮加了悬浮提示（`ToolTip.text` 显示快捷键），语言切换按钮的提示也补上了
`(Ctrl+Shift+L)`，不用翻文档就能发现。

### 测试

`run_page` 新增两个用例：
- `exposesKeyboardShortcuts`：扫描页面子对象，断言三条 `sequence` 都存在；
- `shortcutActivatesRunAndStop`：注入带计数的替身状态机，触发 `F5`/`Shift+F5` 的
  activated 信号后断言 `start()`/`stop()` 各被调用一次——验证的不只是快捷键存在，
  而是真的接到了动作上。

`ctest` 32/32 通过；成品 app 启动无报错。

### 顺带确认

主窗口 `minimumWidth` 是 1080，按 1080×700 渲染了 9 个页面：状态机页工具栏、
运行页三栏、运动页三栏都正常，没有被裁切。低于 1080 不属于支持范围。

### 仍待处理

见第 44 节清单。

## 46. 键盘焦点可见性（第 42 轮）

先用临时诊断程序把 6 个表单密集页面的 `nextItemInFocusChain` 打印出来核对，
顺序基本符合视觉顺序（顶部工具栏 → 表单字段 → 右侧面板），没有需要重排的地方；
被禁用的按钮也不会进入焦点链，符合预期。诊断程序用完即删。

真正的问题在可见性：`FluentTabButton` 和 `FluentMenuItem` 是可聚焦控件，却没有焦点环，
纯键盘操作时完全不知道焦点在哪。这轮补上：

- 两者都加双层焦点环（外圈 `Theme.focusRingOuter` 2px + 内圈 `focusRingInner` 1px），
  与 `FluentButton` 保持同一套视觉。
- 其余 Fluent 控件原本已有焦点样式：输入框/SpinBox/TextArea 用 accent 边框，
  CheckBox/Switch/Radio/Slider 用焦点环，ComboBox 也有。

![Tab 按钮获得焦点时的焦点环](images/focus-ring.png)

### 测试

新增 `focus_visual`：把控件放进离屏窗口，分别渲染"未聚焦"和"强制聚焦"两张图，
用逐像素比较断言画面确实变化——比检查属性更能证明"用户看得见"。两个用例分别覆盖
Tab 按钮和菜单项。

`ctest` **33/33 通过**；成品 app 启动无报错。

## 47. 切页焦点（第 43 轮）

用临时程序做了个实验：`StackLayout` 切换 `currentIndex` 后，**被隐藏页面的输入框仍然
持有 `activeFocus`**（实测 `visible=0` 但 `hasActiveFocus()=true`）。也就是说，键盘输入
会继续进入看不见的页面——切到运行页后打字，字符可能落在上一页的某个字段里。

Qt 不会自动把焦点移出刚被隐藏的子树，需要主动清理。修复：

- 新增 `ui/qml/logic/Focus.js`：`clearActiveFocus(window)` 把窗口当前的
  `activeFocusItem.focus` 置 false。
- `MainContent.changeIndex()` 在切换前调用它（并加了 `currentIndex` 相同就提前返回）。
- 清掉焦点后按 Tab，焦点会落到**可见页面**的第一个可聚焦控件（已实测）。

踩坑记录：`QQuickItem.window` 在 QML JS 里取不到（返回 undefined），必须用
`Window.window` 附加属性（需 `import QtQuick.Window`），且要把 window 传进 JS，
而不是传页面 Item。

### 测试

新增 `page_switch_focus`（两个用例）：
- `hidingPageKeepsFocusWithoutHelper`：复现 Qt 的行为（隐藏后仍持有焦点），
  这个用例同时起到"如果 Qt 哪天改了行为"的哨兵作用；
- `helperClearsFocusAndTabMovesToVisiblePage`：调用辅助函数后断言旧字段失焦，
  再发 Tab 键断言焦点落在可见页的 `fieldB`。

`ctest` **34/34 通过**；成品 app 启动无报错。

## 48. 长时间运行可靠性 + 修掉 aravis 冒烟测试的偶发失败（第 44 轮）

### 新增 soak 测试

机器视觉应用要连续跑几天，但之前的测试都是"跑一次就结束"。新增 `soak`：

1. 模拟相机**连续采集 400 帧**，逐帧校验返回路径与错误字段；
2. 模拟轴**反复点位运动 40 次**，逐次校验操作成功与最终坐标；
3. 用 `task_info(MACH_TASK_BASIC_INFO)`（macOS）/ `/proc/self/statm`（Linux）
   采样常驻内存，要求从预热到结束的增长 < 80 MB，并打印实际值；
4. 顺带确认模拟相机复用的临时文件存在、没有堆积新文件。

单次约 12 秒（400 采集 + 40 运动），实测内存增长 0–5 MB。本地想跑更久，
把 `captureIterations` / `moveIterations` 调大即可。

### 顺带修掉 aravis 冒烟测试的偶发失败

复现了两次"偶发失败"，错误是
`Controller privilege required for streaming control` 或
`GigEVision read_memory timeout`。原因有两层：

1. 测试用的 fake camera 串行号固定为 `MV-ARAVIS-SMOKE`，上一次异常退出留下的
   `arv-fake-gv-camera` 进程会和新进程抢同一台虚拟相机的控制器权限；
2. 把串行号改长（如加 PID）会触发 aravis fake camera 的另一个问题：它会把设备
   广播成 `0.0.0.0`，客户端打不开。

最终方案：使用**短且唯一**的串行号（`SMK` + PID 后 5 位，共 8 字符）。实测在有
残留 fake camera 进程时也能正常跑通。失败时还会打印"先 pkill -f arv-fake-gv-camera"
的提示。

### 证据

- `ctest` 35/35 通过，连续跑 3 次稳定（其中一次紧跟在 pkill 之后仍有个别环境抖动，
  之后三次全绿）。
- 成品 app 启动无报错。

### 注释更新（第 44 节）

- 测试目标数由 34 增至 35（新增 `soak`）。

## 49. 独立设备模拟器（第 45 轮）

联调时没有 PLC、伺服和相机是常态。新增**独立应用** `appDeviceSimulator`（不是主程序里的
一个页面），对外提供 Modbus TCP 从站，模拟 IO 与运动轴，让视觉应用像连真设备一样连它。

### 怎么跑

```bash
cmake --build build --target appDeviceSimulator -j4
./build/appDeviceSimulator.app/Contents/MacOS/appDeviceSimulator
```

界面里选端口（默认 15020）→ 启动；然后在视觉应用的「连接」页新建一个
Modbus TCP 连接：`127.0.0.1`、端口与模拟器一致、从站 1。

### 功能

| 能力 | 说明 |
| --- | --- |
| 保持寄存器 | 0–511，界面可编辑（当作传感器输入），应用读取即时生效 |
| 应用写入同步 | 应用写寄存器后模拟器镜像更新、显示在「读写日志」 |
| 运动轴仿真 | 写入命令寄存器（默认 200）后延时 400ms 置完成位（默认 300），位置寄存器（默认 100）加 10 |
| 自动输入 | 勾选后寄存器 0–3 按间隔周期变化（计数/交替/脉冲），不用手点也能看到 IO 轮询实时刷新 |
| 一键清零 | 清空全部寄存器，便于重新开始一轮测试 |
| 映射可调 | 命令/完成/位置寄存器地址、动作延时、是否启用仿真都能在界面改 |

![设备模拟器](images/device-simulator.png)

寄存器约定与 `MotionManager` 的默认轴配置一致（位置 100/命令 200/完成 300），
所以视觉应用用默认轴配置即可直接跑通"运动到点"流程。

### 验证

新增 `plc_simulator` 测试：用**视觉应用自己的 `ModbusTcpClient`** 连模拟器，验证
界面写入的寄存器能被读到、应用写入能被模拟器镜像、写命令寄存器后完成位与位置寄存器
按预期变化、停止后状态复位。

`ctest` **36/36 通过**。

### 暂未包含（按你的决定）

- **相机**：视觉应用内置 `builtin.simulator` 相机已经能出图，模拟器不重复做。
- **串口 / Modbus RTU 从站**：明确不需要，模拟器只做 Modbus TCP。

## 50. 连接页一键发现设备模拟器（第 48 轮）

设备模拟器默认监听 15020，而主程序新建 Modbus TCP 连接时默认是 502，用户得手动改端口。
现在连接设置面板的 TCP 区域多了「检测本机模拟器」：

- `ConnectionManager::probeTcpPort(host, port, timeout)` 用 `QTcpSocket` 做一次可配置超时的
  连接探测（默认 300ms，限制在 50–5000ms）；
- 面板检测 `127.0.0.1:15020`，命中就把 IP/端口/从站 ID 填好并在状态栏提示；
  未命中也会提示"未检测到设备模拟器（默认端口 15020）"，不覆盖已填参数。

![连接页检测设备模拟器](images/connection-detect-simulator.png)

### 顺带修掉：SpinBox 千分位

端口 15020 原本显示成 `15,020`，寄存器地址和数值字段也会有分组。`FluentSpinBox`
统一改用 `Qt.locale("C")`，现在显示 `15020`。

### 测试

- `plc_simulator` 新增用例：模拟器未启动时探测失败、启动后探测成功、停止后再次失败。
- `connection_panel` 新增用例：探测命中时 IP/端口/从站被填入且返回 true；
  未命中时不改动已填参数、返回 false。

`ctest` **36/36 通过**；成品 app 启动无报错。

## 51. 模拟器与主程序联调（第 49 轮）

把"模拟器 + 视觉应用"的完整链路写成自动化测试，不再只验证两端各自能跑。

### 复现步骤（人工联调）

1. 启动模拟器：`./build/appDeviceSimulator.app/Contents/MacOS/appDeviceSimulator`，点「启动」；
2. 主程序「连接」页新建 Modbus TCP 连接 → 点「检测本机模拟器」（自动填 127.0.0.1:15020）
   →「保存」→「建立连接」；
3. 模拟器勾选「自动输入」，主程序运行页的 IO 状态应随寄存器 0–3 周期变化；
4. 模拟器界面手动改寄存器 10，主程序 IO 映射到该地址的语义事件会触发；
5. 状态机里用「寄存器写入生成器」写命令寄存器 200 → 模拟器延时置完成位 300，
   位置寄存器 100 加 10（可用应用侧读寄存器看到）。

### 自动化覆盖（`simulator_integration`）

- `ioPollingSeesSimulatorRegisterChanges`：模拟器写入寄存器 10 → 应用 `IoSignalRouter`
  轮询后上报 `start` 有效；复位后上报无效。
- `stateMachineCommandStartsSimulatedMotion`：脚本引擎 + `StateMachineRunner` 的进入动作
  写命令寄存器 200 → 等待模拟器完成位 300=1、位置寄存器 100=10 → 再用应用侧连接读回。

`ctest` **37/37 通过**；成品 app 启动无报错。

## 52. 测试辅助收敛（第 50 轮）

`io_polling` / `script_register_io` / `state_machine_action_io` / `modbus_tcp_connection` /
`simulator_integration` 五个测试各自重复写了一遍"启动 QModbusTcpServer + 组装
QModbusDataUnitMap + 用 ConnectionManager 建客户端"，改一次协议要动五处。

新增 `tests/TestModbus.h`（header-only）：

- `startServer(server, port, registerCount)`：建监听、设置寄存器表、清零；
- `registerValue(server, address)` / `setRegister(server, address, value)`：读写服务端镜像；
- `createTcpClient(manager, name, port, slaveId)`：用应用自己的 `ConnectionManager`
  建连接（不发起 connect，等待仍由调用方 `QTRY_*` 负责）。

五个测试改用辅助后，`setConnectionParameter` 在测试里只剩 RTU 回环测试（串口参数，
和 TCP 不同）与辅助头文件本身。

### 顺带修掉一个端口冲突隐患

`modbus_tcp_connection` 原本用 15020 端口，正好和设备模拟器默认端口相同；如果本地开着
模拟器跑测试就会互相抢占。已改到 15039。

### 验证

`ctest` 37/37 通过；成品 app 启动无报错。重构只动测试准备代码，断言一条没改。

## 53. 执行侧测试辅助 + 一次危险的批量替换（第 51 轮）

### 新增 `tests/TestExecution.h`

脚本引擎与状态机的准备代码在 5 个测试里重复：

- `createEngine(scriptManager, connections)`：创建脚本引擎并按需绑定连接管理器；
- `evaluate(engine, script)`：执行一段脚本源码；
- `loadAndStart(runner, json)`：加载并启动状态机，失败返回错误文本（直接喂给
  `QVERIFY2` 输出，比原来两行 `QVERIFY2` 更易定位）；
- `singleStateDocument(name, stateId, entryAction)`：最常用的单状态文档；
- `toJson(document)`。

已改用的测试：`state_machine_action_io`（2 个用例）、`simulator_integration`、
`script_register_io`，以及 `state_machine_runner_test` 的 1 处。

### 一次需要记住的教训

批量替换 `runner.loadDocument(...) + runner.start()` 两行时，我用了跨行正则（`re.S` +
非贪婪），它匹配到了**不相邻**的两个语句，把大段代码吞掉并留下语法错误。更糟的是
`tests/` 在 git index 里是空文件（`e69de29`），没有历史版本可恢复，只能手工对照
测试名与断言逐处修回。

修复后 37/37 全绿，但这类操作以后应该：

1. 一对一的小步替换（逐文件、逐处，改完立刻编译）；
2. 动手前确认工作区有可回滚的基线（提交或备份）；
3. 优先用能对语法结构定位的工具，而不是跨行正则。

`ctest` **37/37 通过**；成品 app 启动无报错。

## 54. 仓库基线修复：136 个空文件（第 52–53 轮）

上一轮批量替换测试代码时，我发现一个更根本的问题：**`tests/` 里的文件在 git 索引里是
空文件**（blob `e69de29`），没有可回滚的历史。进一步检查：

| 检查项 | 结果 |
| --- | --- |
| 已跟踪文件 | 190 个，其中 **136 个是空 blob** |
| 工作区改动 | 201 项未暂存（含 `D Main.qml`、大量新增文件） |
| 提交数 | 6 个，remote 指向 GitHub |
| 未跟踪 | `.cache/`（clangd 索引）、`.dsh/`（项目 skill）、大量新源码 |

也就是说：过去多轮里"新建文件 → 写入内容"从未被 `git add` 记录，仓库实际上没有这些
文件的任何版本。

### 处理

1. `.gitignore` 增加 `.cache/`（clangd 索引缓存，不应入库）；
2. 执行 `git add -A`，把工作区真实内容写入索引：
   - 空 blob 数量 **136 → 0**；
   - `tests/` 每个文件都有真实 hash（例如 `state_machine_runner_test.cpp`
     → `98ef05f`），可以回滚了；
   - 暂存状态：196 新增、15 删除、3 修改、34 重命名（页面目录重构），无未跟踪文件。
3. **没有执行 commit**——提交信息与时机留给你决定。

### 教训

- 写测试前若没有可回滚基线，批量重构风险极高（第 51 轮已经踩过一次）；
- 以后新增/修改文件后顺手 `git add`，让索引始终能当"最近一次好状态"的备份；
- 不要对没有版本记录的文件做跨行正则替换。

`ctest` 37/37 通过；成品 app 启动无报错（本次只改 `.gitignore` 与 git 索引，未改代码）。

## 55. 日志无界增长修复（第 54 轮）

长时间运行排查时发现两处日志会无限增长：

1. `Logger::m_text` 每次追加都 `+=`，永不裁剪——跑几天后内存持续上涨，
   而且 `textChanged` 每次都要复制整个字符串；
2. 运行页日志面板 `logText.text += msg` 每来一条日志就拼接整段文本，
   `TextEdit` 会重排整个文档，行数越多越卡。

### 修复

- `Logger`：内存文本超过 **256K 字符**时按行裁剪最旧内容（保持整行），
  **磁盘日志不截断**，仍保留全部记录；新增 `trimText()`。
- 运行页：改为 `logText.insert(...)` 增量追加，超过 `maxLogLines`（1000 行）
  时从头部 `remove` 掉最旧一行；新增 `logLineCount` 供测试/调试读取。

![运行页日志面板（示例 30 行）](images/run-log-panel.png)

### 测试

- `logging` 新增用例：连续写 4000 行、每行约 100 字符 → 内存文本 < 300KB、
  最新一行仍在、磁盘日志行数完整（4000 + 启动行）。
- `run_page` 新增用例：写 `maxLogLines + 300` 条 → 面板行数被裁剪到 1000，
  最新一条仍在。

`ctest` 37/37 通过；成品 app 启动无报错。

## 56. 相机插件临时图像无限堆积（第 55 轮）

延续"长期运行无界增长"排查，这次看持久化队列和相机落盘：

| 位置 | 结论 |
| --- | --- |
| `PostgresWorker::m_queue` | 已有上限 **20,000**，满了丢最旧任务并通过 `jobFailed` 上报，不会无限增长 |
| `IoSignalRouter` | 只有绑定表与最近状态表，规模由配置决定，不随运行时间增长 |
| **相机插件临时文件** | **每帧写一个唯一 PNG，从不删除**——真正的问题 |

Aravis / Hik 插件每帧都写
`/tmp/aravis_camera_<name>_<ms>.png` 或 `/tmp/camera_<name>_<ms>.png`。10 fps 跑一天就是
几十万个文件，最终会把磁盘和 inode 用光。

### 修复

新增 `src/plugin_api/TempImageCache.h`（header-only，插件共用）：

- `save(image, error)`：文件名 `<prefix>_<counter>_<毫秒时间戳>.png`，保存后调用 `prune()`；
- `prune()`：按时间戳排序，只保留最近 **200** 张，删除更旧的；同一前缀之外的临时文件
  不受影响；
- 两个插件都用 `<prefix>_<相机名>` 作为前缀，各相机独立计数。

第一帧保存时就会顺带清掉上次运行遗留的旧文件（因为总数超过上限）。

### 测试

新增 `temp_image_cache`：先造 30 个"遗留"文件，再用上限 50 保存 80 张，断言：
剩余文件 ≤ 50、最新一张存在、最早一张已被删除。测试结束清理产生的临时文件。

`ctest` **38/38 通过**；成品 app 启动无报错。

## 57. 脚本结果图同样受缓存约束（第 56 轮）

延续第 56 轮的临时文件排查，确认 `ScriptApi::showResult` 也有同样问题：
每次调用写 `/tmp/result_<毫秒时间戳>.png`，从不删除；视觉脚本每帧调用一次，
运行一天就是几十万个文件。

- 改用同一个 `TempImageCache`（前缀 `result`，保留最近 200 张），保存后自动裁剪；
- `ScriptApi` 增加显式析构函数（定义在 cpp），让 `unique_ptr<TempImageCache>`
  在头文件里只依赖前置声明。

### 测试

新增 `script_result_cache`：脚本里连续调用 `showResult` 260 次（2x2 图），断言
`/tmp/result_*.png` 不超过 200 张、`resultImageUrl` 指向的文件存在；测试结束清理
产生的临时文件。

`ctest` **39/39 通过**；成品 app 启动无报错。

## 58. 按 Qt 官方 skill 评审整改（第 8 阶段，共 9 轮）

用 `qt-qml-review` + `qt-cpp-review` 对源码（不含构建产物）做了一次完整评审：
确定性 lint（QML 1391 条 / C++ 321 条）+ 17 个只读评审代理，得到 69 条深度问题。
随后分 9 轮修复，`ctest` 从 39 个目标增长到 **44 个**。

### 已修复（含回归测试）

| 类别 | 修复项 |
| --- | --- |
| 安全/数据 | 引导密码环境变量覆盖 + 保存失败回滚；已发布配方保存不再退回 draft；PG worker 区分连接/数据错误、断开时逐条上报丢弃任务 |
| 正确性 | Motion 校验键名 `simulated`→`simulate`、回零改读反馈寄存器、`captureAfterRead` 失败复位；IoSignalRouter 订阅随连接销毁清理；ArrayScanDialog 重新打开刷新字段、空输入不当 0；状态机坐标 0 不再丢失；配方恢复保留相机行；新连接名避开磁盘文件 |
| 交互 | 迁移删除按钮不被遮挡；IoMapping 角色 `enabled` 遮蔽修复；RunPage 运行期禁止重置看板；UsersPage 按 `users.manage` 门控；Login 成功提示用 success 样式 |
| 显示 | Language 去重（并给 i18n-check 加重复 key 门禁）；ScriptPage 行号对齐；CameraPage 预览图只解码一次；DatabasePage `connectTimeout` 原样回传；Diagnostics 心跳不再整体重建列表 |
| 设计模式 | 按钮包装 10→1、FieldLabel 6→1、SectionTitle 3→1（渲染像素一致）；CSV/路径工具 5→1；ScriptManager 引擎注入 2→1；MainContent 配方采集/应用抽到 `logic/ApplicationConfig.js`（627→465 行）；StateMachineRunner 的 10 个 `pending*` 成员收敛为 `PendingRequest` |

### 第 10 轮补充（P1 收尾）

- `ScriptApi::showResult`：尺寸上限 64M 像素、`QImage::isNull()`/`bits()` 校验，像素循环改
  `qint64` 防溢出；测试 `script_result_cache` 覆盖超大/数据不匹配输入。
- `ModbusClientBase` 写入：单值与批量写入都校验 0–65535，越界直接 `operationFailed`；
  测试 `modbus_tcp_connection` 新增 `rejectsOutOfRangeWriteValues`。
- `FileConfig`：`writeFile` 改用 `QSaveFile` 并检查 `QTextStream` 状态与 `commit()`；
  `saveSetting` 改为返回 bool 且走同一原子写入；新增 `file_config` 测试。
- `SystemMonitor`：属性改名 `memoryUsagePercent`（原先名字像 MB、实现是百分比），
  内存采集加 `Q_OS_MACOS`/`Q_OS_LINUX` 平台分支（Linux 读 `/proc/meminfo`），
  新增 `system_monitor` 测试。

第 11 轮再补三项：

- `CameraRecipeManager::loadRecipe` 校验 `version`/`name`/`parameters`，坏文件不再被应用
  到相机（测试 `camera_tuning_recipe` 新增 `rejectsInvalidRecipeFiles`）。
- `AlgorithmManager::createAlgorithm` 遇未知类型返回空并给出 `lastError`（原来静默回退
  `DefaultAlgorithm`）；`ApplicationConfig.applyAlgorithms` 记录失败并跳过
  （新增 `algorithm_manager` 测试）。
- 工具健壮性：`uishot` 不再吞掉直接加载错误、对象创建失败返回 1；设备模拟器
  `MACHINEVISION_SIM_SHOT` 截图失败/无窗口时改为非零退出。

`ctest` 现为 **47 个目标全绿**。

### 第 14 轮补充（P2）

- `ImageWindow`：`verdict` 比较统一小写（脚本返回 `OK`/`NG` 也能正确上色）；图像加载失败
  时显示"图像加载失败"（danger 色）而不是一直"无图像"；补齐 `图像加载失败` 翻译。
- `RunDashboardWidget`：image/table/state 三种内容改由 `Loader.active` 按类型创建，
  切换类型时释放其它内容（不再全量实例化）；新增 `run_dashboard_widget` 测试验证
  同一时刻只有当前类型的内容对象存在；RunPage 渲染前后像素一致。
- 移除令牌后同步修正 `tools/ui-gallery/DesignGallery.qml` 对 `spacingXl`/`fontTitle`
  的引用，设计画廊恢复无警告渲染。

`ctest` 现为 **48 个目标全绿**。

### 第 15 轮补充（P2）

- `ArrayScanDialog` 编号统一：画布箭头编号改用执行顺序号（`linkStepNumber()` =
  来源点序号），与点位列表左侧列一致；不在主链路上的连线不显示编号；提示文案同步说明。
  新增测试用例校验两条乱序连线对应的步号。
- 15 个含 delegate 的 QML 文件加 `pragma ComponentBehavior: Bound`，`RecipePage`、
  `ArrayScanDialog`、`ConnectionPage`、`StateInspectorPanel`、`StateGraphCanvas`
  的 delegate 补齐 `required property`（`StateGraphCanvas` 里 `model.*` 改为显式角色）；
  9 个页面渲染无绑定报错，相关页面测试通过。
- QML lint 基线：1391 → **1340 条**（136 类规则）；本轮顺带用 lint 复核了新增/改动文件。

### 第 16 轮补充（lint 驱动的收尾）

用两套 lint 脚本复核后修掉剩余可安全落地的问题：

- `GlobalVariableManager::loadFromFile`：JSON 损坏时**不再清空**内存变量（原来会静默清空）；
  新增 `global_variable_manager` 测试。
- `FileConfig::loadSetting`：校验 `QJsonDocument::isObject()`，坏文件返回空串；
  `file_config` 测试补一条损坏文件用例。
- `MotionManager`：连接键 `arg()` 改为单次三参数调用，消除 `%3` 占位歧义。
- 三个枚举补 `: int` 底层类型（`AuthManager::Role`、`ExecutionController::Mode`、
  `PostgresWorker::JobKind`）。
- 移除 `Main.qml`/`MainContent.qml` 冗余的 `import QtQuick.Window`。

lint 基线：QML **1391 → 1338**（135 类），C++ **321 → 193**（14 类）。
`ctest` 现为 **49 个目标全绿**。

### 第 17 轮补充（收尾）

- `CameraPage` 参数解析/像素格式/范围校验抽到 `logic/CameraParameters.js`
  （921→872 行，`camera_page` 8 用例通过）。
- `TempImageCache` 去掉每帧目录扫描：本实例按 FIFO 精确滚动删除（O(1)），
  每 32 张做一次目录级清扫；清理排序改按数值时间戳（不再按字符串字典序）；
  `temp_image_cache`、`script_result_cache` 测试通过。
- 最终校验：11 个页面 + 设计画廊渲染零 QML 警告，`ctest` 49/49，
  `i18n-check` 434 条全译，成品 app 启动日志零报错。

### 仍未处理（P2 及产品决策）

- `ConnectionSettingsPanel`/`StateMachinePage` 的 delegate 尚未统一 `pragma ComponentBehavior: Bound`
- ~~`Theme.qml` 的零引用令牌、`textOnAccent` 暗色对比度~~ 已在第 12 轮处理（见下）
- 生产数据查询页（需本地 PostgreSQL）、IO 输出映射（需语义确认）

### 第 12 轮补充：设计令牌收尾

- **令牌采用**：`radiusSmall/Large/XLarge`、`spacingLg/Xxl`、`durationSlow(300ms)`
  替换页面里的等值字面量（37+ 处），渲染前后像素一致（除诊断页内存百分比随时间变化）。
- **令牌删除**：删掉 14 个零引用且无实现支撑的令牌（`footer`、`focusRing`、
  `dangerStrong`、`scrim`、`fontTitle`、`lineHeightCaption/Subtitle/Title`、
  `curveStandard/Decelerate/Accelerate`、`elevationLow/Medium/High`），
  现在 `Theme.qml` 的令牌 **零未使用**，文件不再"假装在用"。
- **对比度**：暗色 `textOnAccent` 从 `#ffffff` 改为 `#0b0b0b`（#479ef5 上
  对比度 2.8:1 → 约 7:1）；亮色主题保持白字。主按钮在暗色下变为深色文字，
  与 WinUI/Fluent 暗色强调色用法一致。

## 59. 运行页右栏：日志输出替换为运行数据 + 状态机状态

运行页不再内嵌日志输出（日志仍写入 `Logs/`，状态栏与诊断页不受影响）。
右侧栏原日志区域改为**复用运行看板里已有的两个部件**，竖直排列：

1. 「运行数据」：`RunDashboardWidget`（`widgetType: "table"`），显示点位结果表与
   OK/NG 统计，数据源为 `StateMachineRunner.scanResults`。
2. 「状态机状态」：`RunDashboardWidget`（`widgetType: "state"`），显示状态名、运行
   状态、点位进度与当前动作，数据源为 `StateMachineRunner`。

实现要点：

- 两个部件固定显示（`editMode: false`），不再参与看板拖拽/缩放；
  `createDefaultDashboard()` 因此只创建两个图像窗口，图像默认铺满一行。
- 旧整机配方里保存的 `table`/`state` 部件在 `applyLayoutConfiguration()` 中跳过，
  避免与右栏重复；「添加」菜单也只保留图像窗口。
- 删除 `maxLogLines`/`logLineCount`/`logText` 与 `Logger.onNewLog` 的 UI 追加逻辑。
- 运行界面不再显示 IO 状态列表（`IoStatusList` 组件删除），右栏只保留操作控制、
  运行数据、状态机状态；IO 轮询失败时的顶部告警条仍保留。

![运行页右栏的运行数据与状态机状态](images/run-page-status-panels.png)

### 测试

- `run_page_test`：9 用例通过；新增「右栏承载两个部件 + 默认看板只有两个图像窗口」
  与「旧配方过滤 table/state」两个用例。
- `application_recipe_flow_test`：默认布局断言更新为 2 个图像窗口，整机配方
  采集/恢复闭环仍通过。
- `ctest` 4/4；`i18n-check` 439 条全译。

## 60. 测试目标收敛：从 49 个可执行文件到 1 个

原先每个测试源文件一个 `add_executable` + 一个 `ctest` 条目，共 49 个目标，
构建/配置列表冗长，新增测试还要手写 CMake 块。现改为单一测试工具：

- 所有 `QTEST_MAIN`/`QTEST_GUILESS_MAIN` 套件链接进 `machinevisionTests`；
  `tests/runner/NeutralizeTestMain.h` 通过编译期 `-include` 把 main 宏改写为
  工厂函数，`tests/TestSuiteMain.cpp` 依次执行并汇总结果。
- 套件注册表由 `tools/gen-test-suite-registry.py` 扫描 `tests/*_test.cpp` 生成，
  CMake 配置阶段自动重跑；新增测试文件只需写 `QTEST_MAIN(类名)`。
- 套件之间恢复进程环境（`qputenv` 的临时目录不外泄）；`TestAuth.h` 在单例被
  其它套件析构后按需重建，保证共享进程下的登录状态可用。
- `ctest` 现在 **4 个条目**：`i18n_literals`、`machinevision_tests`（46 个套件）、
  `plugin_load_smoke`（需插件路径参数）、`aravis_camera_smoke`（需假相机）。
- 调试单个套件：`./build/machinevisionTests RunPage`（名称子串过滤）。

验证：`ctest` 4/4 通过（总耗时约 53s），46 个套件在一个进程内全部通过；
`machinevisionTests` 单独运行同样 0 失败。

## 61. 设备模拟器：OpenPLC 兼容的多轴运动仿真

为了让运行控制能在没有真实运动卡/驱动器的条件下联调，`appDeviceSimulator`
新增 **OpenPLC 兼容模式**：按 OpenPLC v3/v4 的 Modbus 映射约定
（`%QW` 保持寄存器、`%QX` 线圈、`%IW` 输入寄存器）模拟多轴运动控制器，
并提供与模拟器逻辑等价的 ST 程序，可在真实 OpenPLC runtime 上运行。

### 寄存器约定（3 轴默认，与 MotionManager 默认轴配置一致）

| 用途 | OpenPLC 地址 | Modbus 表/地址 |
| --- | --- | --- |
| 轴 i 位置/目标（2 字，高字在前） | `%QW100 + i*20` | 保持寄存器 100+i*20 |
| 轴 i 命令（1 回零 / 2 定位 / 3 停止） | `%QW200 + i` | 保持寄存器 200+i |
| 轴 i 完成位 | `%QW300 + i` | 保持寄存器 300+i |
| 轴 i 完成位镜像 | `%QX0.i` | 线圈 0+i |
| 轴 i 位置镜像 | `%IW100 + i*20` | 输入寄存器 100+i*20 |

模拟器在一个可配置的扫描周期（默认 50 ms）里执行：处理命令字 → 按
`速度 × 扫描周期` 积分推进位置 → 到位置完成位 → 命令字清零，并同步线圈/输入寄存器。

### 使用方式

- **本机联调**：设备模拟器界面勾选「OpenPLC 兼容模式」，启动 Modbus TCP 从站
  （默认 15020），主程序运动页轴配置指向 `127.0.0.1:15020` 即可。
- **真实 OpenPLC**：`tools/device-simulator/openplc/machinevision_motion.st`
  是等价 ST 程序，导入 OpenPLC Editor 编译上传；寄存器映射说明见
  `tools/device-simulator/openplc/README.md`。
- 旧的单轴简易仿真映射保留在下方分组（默认关闭 OpenPLC 模式时生效）。

![设备模拟器的 OpenPLC 兼容模式](images/device-simulator-openplc.png)

### 测试

- `plc_simulator_test` 新增：定位到位/完成位/线圈/输入寄存器镜像、回零、
  运动中停止后完成位为 0。
- `simulator_integration_test` 新增 `openPlcModeDrivesRealAxes`：MotionManager
  以**非 simulate 轴**通过 Modbus 驱动模拟器，完成「定位 400 → 读回 400 → 回零 0」
  的完整链路。
- `ctest` 4/4 通过；`machinevisionTests` 内 46 个套件全绿。

## 62. 底部状态栏：应用状态区完善

底部中间区域原先只显示一条 `Logger.statusText`（无级别、无来源区分、过长只剩省略号），
现在改为完整的应用状态区：

- **左侧**：内存占用（保持原样）。
- **中间**：状态指示灯 + 最近一条应用状态文本。指示灯颜色由新增的
  `Logger.statusLevel` 驱动（info=强调色呼吸、warning=黄、error/critical=红），
  错误/警告日志会同时把文本与级别推到状态栏；文本悬停显示完整内容。
- **右侧**：三枚紧凑状态摘要（悬停有详细信息）
  - 用户：当前显示名（未登录隐藏），提示用户名 + 角色；
  - 生产数据：数据库已连接 / 连接中 / 离线 / 待写入 N 条 / 生产数据关闭；
  - 状态机：运行中 / 动作执行中 / 已停止 / 未加载。
- 版本号保留在最右。

`MainContent` 暴露 `productionStoreRef` / `stateMachineRunnerRef`，`Main.qml` 注入给
`BottomBar`；状态栏在独立渲染时（无注入对象）显示"未加载/生产数据关闭"。

### 测试

- `logging_test` 新增 `statusLevelTracksSeverity`：`setStatus` → info，
  `logWarning`/`logError` 同步更新级别与状态文本。
- 新增 `bottom_bar_test`：状态文本随 Logger 变化、数据库积压显示"待写入 3"、
  连接恢复显示"数据库已连接"、状态机运行/停止切换。
- `ctest` 4/4；`i18n-check` 435 条全译。

## 63. 状态机图画布：正交连线 + 可拖动布局 + 节点拖动修复

### 节点拖动"抖动/拖不动"的根因

`StateNode` 的拖拽用 `mouse.x - pressX` 计算位移，但 `mouse.x` 是相对节点自身的
坐标：节点移动后鼠标相对坐标同时反向变化，形成反馈回路，表现为节点抖动、
粘住或拖不动；外层 `Flickable` 也会抢走拖拽。修复：

- 用 `mapToItem(parent, ...)` 把按下点/当前点换算到父坐标系再求增量；
- 位移 < 3px 视为点击，不写模型坐标；
- `MouseArea.preventStealing: true`，拖动节点时不再被画布平移截走。

同时修掉一个委托属性重名隐患：`StateNode` 原本自带 `nodeX/nodeY`，而 delegate
又声明了同名的 `required property`（与 ListModel 角色同名），导致位置绑定失效。
节点位置属性更名为 `positionX/positionY`，delegate 用
`positionX: nodeX` 绑定模型角色。

### 正交连线 + 可拖动线段

- 新增 `ui/qml/logic/StateGraphRouting.js`：返回只含水平/垂直段的路由点
  （4 点折线），自环走矩形回环；水平占优走"左右—竖直—水平"，
  竖直占优走"上下—水平—竖直"。
- `StateMachinePage.transitionRoute(index)` 供画布与测试共用；
  `setTransitionRouteOffset()` 调整中间段偏移，`resetTransitionRoute()` 双击复位。
- 画布改为折线绘制 + 按最后一段方向画箭头；每条迁移的中间段有一个
  14px 宽的透明拖动条（水平路由左右拖、竖直路由上下拖），悬停/选中时高亮，
  双击恢复默认路径。
- 偏移量持久化：状态机文档的每条迁移新增 `routeOffset` 字段（对 Runner 透明），
  保存/载入配方与状态机文件时保留布局。

![状态机图的直线（含 90° 转角）路由](images/state-machine-routing.png)

### 测试

`state_machine_page_test` 新增 `routesAreOrthogonalAndDraggable`：
所有段必须水平或垂直；拖动偏移使中间段平移 120px；`routeOffset` 写入文档并在
`applyMachineDocument` 后恢复；双击复位归零。

## 64. 连接页闪退修复：QML 绑定跨线程相机对象

### 现象与根因

点击「连接」页直接闪退。系统崩溃报告（`~/Library/Logs/DiagnosticReports`）显示
SIGABRT，栈为 `QQmlPropertyCapture::captureNonBindableProperty` → `qFatal`，
发生在 ListView delegate 孵化阶段；控制台信息是：

```
QQmlEngine: Illegal attempt to connect to SimulatedCamera(...) that is in a
different thread than the QML engine QQmlApplicationEngine(...)
```

原因是连接列表的相机行状态点绑定到了 `cameraMgr.camera(name)` 返回的**原始相机
对象**（相机对象由 `CameraWorker` 线程持有），QML 绑定它的 `connected/statusText`
属性时引擎尝试建立跨线程信号连接，直接 abort。该相机行是「配方恢复后补齐相机行」
功能引入的（`appendCameraRows()`）。

### 修复

- 连接列表与设置面板的状态改为**数据快照**：相机走
  `cameraMgr.cameraInfo(name)`（主线程缓存），非相机连接仍可直接读同线程对象属性；
- 相机「建立/断开连接」改走 `cameraMgr.connectCamera()/disconnectCamera()`
  异步 API，绝不在 QML 里调用采集线程对象的方法；
- 相机状态变化通过 `cameraRevision` + `onCameraStateChanged` 驱动刷新，
  避免快照值不更新；
- 清理其余裸 `cameraMgr.camera(...)` 用法（`ConnectionPage.connectionFor`、
  `CameraPage.loadRecipe` 改用 `cameraInfo().available`）。

### 回归测试

新增 `page_navigation_test`：预置 Modbus + 相机两份连接配置，登录后依次切换
9 个页面，回到连接页选中相机行并点击建立/断开连接。修复前该用例稳定复现
`SIGABRT`（QFATAL 跨线程连接），修复后通过。

`ctest` 4/4；`machinevisionTests` 47 个套件全绿。

## 65. 最小示例：单轴取图检测（灰度均值）

仓库新增可运行示例 `examples/simple-inspect/`：

- `machine.json`：单状态状态机，进入动作串完「移动轴 → 采图 → 灰度均值 → 回原点」
- `script.js`：等价脚本源码（可直接粘到脚本页调试）
- `README.md`：无硬件 / 接设备模拟器两种跑法，以及自动化验证命令

关键接口与默认约定完全复用现有能力：

- 运动：`moveToPoint("photo")` / `moveToPoint("home")`（运动页点位），
  `motionPositions()["X"]` 读当前位置；轴勾选「模拟」即可无硬件运行
- 相机：`capture("camera1")`（模拟相机）；返回 `{width, height, data}`，
  `data` 是 RGBA 序列
- 结果：`setResult("grayMean", mean)`、`setVerdict(ok/ng)`；
  灰度均值按 `0.299/0.587/0.114` 加权
- 接 OpenPLC 兼容模拟器时：轴不再勾「模拟」，IP/端口 `127.0.0.1:15020`，
  命令 `200`、完成 `300`、位置 `100`（与模拟器默认布局一致）

新增 `simple_inspect_example_test`：加载同一份 `machine.json`，用模拟相机 +
模拟轴执行，断言灰度均值范围、轴到过拍照位（100）且回到原点（0）。

### 默认配置对齐最小示例

为了让「单轴取图检测」开箱即用，默认配置统一改为：

- `MotionManager` 默认：单轴 `X`（模拟）+ 点位 `photo`(X=100) / `home`(X=0)
- `MainContent.initializeDefaults()`：默认模拟相机 `camera1`（640×480）并自动连接
- `StateMachinePage.loadMachine()`：`StateMachines/main.json` 缺失时，把内置的
  最简示例文档写入文件并载入（`StateMachineDocuments.defaultSimpleInspectDocument()`），
  状态栏提示「已创建默认状态机：单轴取图检测」

新增 `default_config_test`：首次启动断言单轴/两点位/相机/默认状态机文档，
并直接调用「运行流程」，断言脚本日志与底部状态栏出现灰度均值、轴回到原点
（实测 `拍照位 X: 100`、`灰度均值: 47.95`、`回原点 X: 0`）。

受影响的既有测试已同步（`motion_manager_test`、`application_recipe_flow_test`、
`state_machine_runner_test` 改为单轴默认）。

## 66. 登录后闪退修复：运行页不得绑定动作线程里的脚本引擎

### 根因

崩溃报告（`~/Library/Logs/DiagnosticReports/appMachineVision-2026-12-03-000027.ips`）
仍是 SIGABRT + `QQmlPropertyCapture::captureNonBindableProperty`，发生在登录成功、
工作区首次加载时。原因是状态机执行引擎会被 `StateMachineActionWorker::attachEngine()`
`moveToThread` 到动作线程；运行页的图像窗口却通过 `imageEngineForSlot()` 把该引擎
直接交给 `ImageWindow` 绑定 `resultImageUrl/verdict`，QML 引擎尝试跨线程连接信号时
abort。

### 修复

- `StateMachineRunner` 新增主线程镜像属性 `resultImageUrl` / `verdict`：
  引擎线程发信号时用 DirectConnection 在引擎线程读取属性，再排队回主线程更新；
  QML 只绑定 runner，不碰动作线程对象。
- `RunPage.imageEngineForSlot()` 的主显示窗口改为返回 `stateMachineRunner`；
  其它窗口仍用主线程的窗口脚本引擎。
- 新增 `login_flow_test`：真实走登录页（输入账号密码 → 首次改密 → 进入工作区），
  再切到状态机页跑默认流程。该用例覆盖用户报告的「点击登录闪退」路径。

### 回归

- `machinevisionTests` 51 个套件全绿；`ctest` 4/4；i18n 435 条全译。
- `default_config_test` 增加断言：流程结束后 runner 的 `resultImageUrl` 非空、
  `verdict == "ok"`（镜像生效）。

### 最小示例端到端验收（登录 → 运行 → 显示 → 停止）

不再只靠单元测试，补了一条按真实 UI 路径执行的回归：

- `login_flow_test`：登录页输入账号密码 → 首次改密 → 进入工作区 → 确认默认看板已
  初始化 → 运行「单轴取图检测」→ 断言底部状态栏、运行页图像窗口、runner 结果镜像。
- `simple_inspect_stop_test`：运行中立即停止、停止后重启、多轮完整执行、
  运行中停止后销毁（模拟退出应用）都不崩溃。

同时修掉两处会影响示例运行的缺陷：

1. **看板初始化被运行态挡住**：默认看板在 `Qt.callLater` 里创建，若用户手快先点
   「运行流程」，`executionActive` 已为真导致看板永远为空（图像窗口不出现）。
   现启动初始化用 `createDefaultDashboard(true)` 强制创建，运行中手动「重置」
   仍然被守卫拦住。
2. **停止/销毁时序**：`stop()` 现在等待脚本动作收尾（`StateMachineActionWorker`
   增加 busy 状态与 `waitForIdle`，期间处理主线程事件），避免页面/管理器销毁时
   脚本线程仍在访问它们；`StateMachineActionWorker::detachEngine()` 改为排队
   搬迁引擎 + 处理事件等待，消除与脚本线程互相等待的死锁。
3. 状态机结果图/判定改为参数化 `resultChanged(QString,QString)` 信号以
   `QueuedConnection` 镜像到 runner，彻底避免跨线程绑定和析构竞态。

该轮的历史验收截图已随运行界面重做移除；当前默认工作区见第 107 节。

`ctest` 4/4；`machinevisionTests` 52 个套件全绿；i18n 435 条全译。

## 68. 排障：为什么运行后状态机停在「空闲」/不出图

症状：点「运行流程」后状态机一直是「空闲」，图像窗口没有结果图。

根因通常不是流程没触发，而是**运行了另一个构建目录里的 app**：

- 应用的数据目录按 `applicationDirPath()/../../..` 计算（`FileConfig::baseDir()`），
  所以 `build/appMachineVision.app` 对应 `build/` 数据；
  `build/Qt_6_10_3_for_macOS-Debug/appMachineVision.app` 对应
  `build/Qt_6_10_3_for_macOS-Debug/` 数据，两者互不影响。
- Qt Creator 的 shadow build 目录里保存的还是旧的「主流程」示例（`idle/ready/...`），
  该流程需要事件（如 `start`）才迁移，所以点运行只会停在「空闲」，也不会自动采图。
- 本次已把 `build/Qt_6_10_3_for_macOS-Debug/` 的数据改成新的默认示例：
  `StateMachines/main.json` 换成单轴取图检测；旧的
  `StateMachines/main-old-demo.json.bak`、`Motion/motion-old-3axis.json.bak` 保留备份；
  旧的 3 轴运动配置移走后会自动使用单轴 + `photo/home` 的新默认。

确认方法：

```bash
# 看当前运行的是哪个 app 路径
pgrep -fl appMachineVision

# 看该数据目录里的状态机
python3 -c "import json;d=json.load(open('build/StateMachines/main.json'));print(d['name'],[s['id'] for s in d['states']])"
```

正确输出应为 `简单取图检测（单轴） ['inspect']`；若是 `主流程 ['idle', ...]`，
说明数据目录不对或还没重启加载新文件。改完数据后必须**退出应用再启动**。

新默认示例不需要 IO 触发：单状态 `inspect` 的进入动作会依次完成
「移动到拍照位 → 采图 → 灰度均值 → 回原点」。

### 默认示例升级：IO 启动 + Modbus 结果回传

在开箱即用的单轴取图检测基础上，把默认状态机升级为「机器启动按钮」驱动的完整流程：

- 状态：`wait → move → inspect → report → home → wait`，通过新增的全局脚本函数
  `raiseEvent(event)` 串联（`ScriptApi::raiseEvent` 经排队调用 `StateMachineRunner::postEvent`）。
- IO：文档内 `ioSignals` 声明启动按钮（`modbus1` 保持寄存器 0、bit0、语义 `start`），
  并可配置 **状态机事件名**（`eventName`，默认 `start`）；
  `IoSignalRouter` 新增 `stateEventTriggered(bindingId, eventName, active)` 信号，
  `MainContent` 收到上升沿时自动启动（若未运行）并投递 **配置的事件名**，
  代码里不再写死 `start`。IO 语义设置对话框新增「状态机事件」输入框。
- 结果回传：`report` 状态执行
  `writeRegs("modbus1", 400, [ok ? 1 : 0, round(grayMean)])`，
  400=判定、401=灰度均值；等待状态下底部状态栏保留上次结果。
- 默认 `modbus1` 指向 `127.0.0.1:15020`（设备模拟器），便于无硬件演示 IO 与回传。

新增 `io_start_example` 测试：本机 QModbusTcpServer 上把寄存器 0 置 1 模拟按下启动按钮，
断言状态机自动启动、`400/401` 写入正确、回到 `wait`，并可再次触发下一轮。

顺带修复了析构时序：`StateMachineActionWorker::detachEngine(false)` 在析构阶段不再重入
主线程事件循环，`MainContent.onDestruction` 先停 IO 轮询，避免定时器回调访问已销毁对象。

### 排障：IO 启动按钮没反应时先检查绑定连接名

默认示例的 IO 绑定写在状态机文档 `ioSignals` 里，连接名固定为 `modbus1`：

```json
{ "id": "start_button", "connection": "modbus1", "semantic": "start",
  "address": 0, "bit": 0, "activeHigh": true, "enabled": true }
```

如果现场连接不叫 `modbus1`（例如 `conn1`、`plc2`），必须二选一：

1. 在状态机页「IO 语义」对话框里把「启动按钮」的连接改成实际连接名；或
2. 在连接页把用于启动信号的连接命名为 `modbus1`。

同时该连接必须已经「建立连接」，IO 轮询只对已连接对象读取寄存器。
运行日志会输出 `IO 映射已加载：N 条` 与 `IO 启动按钮：按下/松开`，
可直接确认绑定是否生效、信号是否到达。

无头联调钩子：`MACHINEVISION_AUTOLOGIN=user:pass` 启动应用会自动登录并连接
`modbus1`，用于 CI/无显示器环境验证 IO 链路，正常启动不受影响。

### IO 自复位启动按钮与可配置事件

- 绑定新增 `autoReset`（IO 语义对话框「触发后复位」）：读到有效电平后
  read-modify-write 把该位写回无效电平（保持同寄存器其它位不变），并立即重新武装
  输入，避免下一次按下被当成“未松开”丢边沿。真实 PLC 输入若由外部主站保持，
  可不勾选该选项。
- 触发事件名由绑定的 `eventName` 配置，`IoSignalRouter::stateEventTriggered` 发出，
  QML 侧投递对应事件；默认示例绑定配置为 `start` + `autoReset: true`。

## 69. 设备模拟器扩展：IO / 串口（Modbus RTU）

`appDeviceSimulator` 从单一 Modbus TCP 从站扩展为多接口模拟器，过程数据共用一份：

- **Modbus TCP**：保持寄存器、输入寄存器、线圈、离散输入四张表；
- **Modbus RTU（虚拟串口）**：POSIX `openpty` 创建 PTY，内置 RTU 帧解析（功能码
  1/2/3/4/5/6/15/16 + CRC16），与 TCP 同一份寄存器/线圈数据；
- **IO 面板**：DI 勾选写离散输入、DO 指示灯显示主程序写入的线圈、AI 编辑输入寄存器；
- **运动轴仿真**保持原 OpenPLC 映射。

主程序侧配套改造：

- `ModbusClientBase` 新增 `readCoils/readDiscreteInputs/readInputRegisters/writeCoils`；
- `IoSignalRouter` 的绑定新增 `region`（holding/input/coil/discrete），按区域聚合轮询；
- 「IO 语义」对话框新增「区域」选择与「触发后复位」选项；
- `io_polling_test` 覆盖四种区域的轮询与 `stateEventTriggered`。

使用说明见 `tools/device-simulator/README.md`。

## 70. 性能优化：图像 ↔ JS 零拷贝 + 懒加载 JS 引擎

针对“采集/结果显示慢、内存尖峰、窗口引擎空转”三个问题做了第一轮优化：

1. **capture() 像素数据改为 Uint8Array**
   - 原来每个字节构造一个 QVariant（640×480 一次 122 万个），再转成 JS Array；
   - 现在用 `QByteArray → ArrayBuffer → Uint8Array`，脚本仍然可以 `img.data[i]`
     和 `img.data.length`，但临时内存/CPU 降一个数量级；写入 `img.data[i]` 也仍然有效。
2. **showResult() 走 buffer 快路径**
   - 检测到 `data.buffer`（Uint8Array）时一次 `memcpy` 拷贝像素；
   - 只有旧式 JS 数组才回退到逐字节 `property()` 访问。
3. **QJSEngine 懒加载**
   - `AlgorithmScriptEngine` 构造时只建 `ScriptApi`，首次 `evaluate/evaluateWithContext/
     hasFunction/capture` 时才创建 `QJSEngine` 并注册全局函数；
   - 默认 4 个窗口/全局/状态机引擎中，没有脚本的窗口不再创建 JS 堆。
4. **ImageWindow 纹理优化**
   - `Image` 增加 `asynchronous: true` 与 `sourceSize`（按窗口显示尺寸解码），
     避免 4K 原图整张上传纹理。

验证：

- `soak` 测试（400 次采集 + 40 次运动）常驻内存从约 **205 MB 降到 32 MB** 且保持稳定；
- `SimpleInspectExample / DefaultConfig / LoginFlow / ScriptResultCache` 等全通过；
- 全量 `machinevisionTests` 53 套件、`ctest` 4/4 全绿。

兼容性说明：`capture()` 返回的 `image.data` 现在是 `Uint8Array`，
按索引读写和 `.length` 与旧代码一致；如果现场脚本用了 `Array.isArray(data)` 或
`data.push/slice` 等 Array 专有方法，需要改为 `Array.from(img.data)` 或
`new Uint8Array(...)`。

### 第二轮性能优化（窗口脚本线程 / 日志 / 结果图 / IO 轮询）

1. **窗口脚本移出 GUI 线程**：`ScriptManager` 新增懒创建的 `WindowScriptWorker`
   线程；`runWindowScript(index, code)` 把窗口引擎迁移到工作线程并异步
   `evaluate`，`ScriptEngineView` 作为主线程只读镜像（resultImageUrl / verdict /
   lastError），`ImageWindow` 绑定镜像而不是工作线程引擎。`RunPage.executeAll/
   stopAll` 改走异步接口；脚本里的长循环不再阻塞界面。新增
   `WindowScriptThreadTest` 覆盖迁移、镜像更新、停止后继续执行。
2. **日志句柄复用**：`Logger` 按天保持 `QFile` 打开（仍每行 flush 保证
   `tail -f` 与诊断页立即可见），不再每行 open/close。
3. **结果图编码优化**：`showResult` 超过 1600px 先缩放再以 JPEG（质量默认）写入
   缓存（`TempImageCache` 支持扩展名），减少 PNG 编码/解码与临时文件体积；
   结果显示仍走 `ImageWindow` 的 `sourceSize`。
4. **IO 轮询空闲退避**：`IoSignalRouter` 连续 10 个轮询周期无输入变化时把间隔升到
   最多 500ms；任意输入变化立即恢复配置间隔（默认 200ms），降低空闲总线/CPU 占用。

验证：`soak` 400 次采集常驻 32 MB 稳定；`machinevisionTests` **54 套件全绿**，
`ctest` 4/4；新增窗口脚本线程测试。

## 71. 连接能力扩展：通用 TCP / UDP / WebSocket + 串口文本协议

自动化设备常见接口梳理与本次落地结果：

| 接口 | 现状 | 说明 |
| --- | --- | --- |
| Modbus TCP / RTU | 已有 | PLC、变频器、伺服、远程 IO 最常用 |
| **通用 TCP 客户端** | **本次新增** | 条码枪、激光打标机、机器人、视觉传感器等自定义 ASCII/二进制协议 |
| **通用 UDP** | **本次新增** | 广播发现、轻量传感器、UDP 自定义协议 |
| **WebSocket** | **本次新增** | MES/SCADA/机器人 REST 实时消息、IIoT 网关 |
| **MQTT 3.1.1** | **本次新增** | IIoT 数据上报/指令订阅（TCP，无 TLS） |
| **HTTP/REST** | **本次新增** | MES/WMS/REST 网关（GET/POST/PUT JSON） |
| **串口文本协议增强** | **本次增强** | 原串口只有 write，现在有按行接收、发送行/HEX、读取缓存 |
| **OPC UA** | **本次新增（open62541，None 策略）** | 节点读写；用户名密码/匿名；加密策略需另配 open62541 crypto 后端 |
| **EtherNet/IP (CIP)** | **本次新增（libplctag）** | Allen-Bradley / CompactLogix / ControlLogix 等标签读写（gateway + path） |
| PROFINET | 未实现 | 实时以太网，主机侧需要专用驱动/网卡，普通网卡难以稳定实现 |
| CANopen | 未实现 | 需要 CAN 适配器/SocketCAN（Linux），macOS 无原生 SocketCAN |
| Siemens S7comm | 未实现 | 需 ISO-on-TCP/COTP + S7 PDU 实现，可作为下一步 |
| 三菱 MC / 欧姆龙 FINS | 未实现 | 协议相对简单，适合作为 S7 之后的国产/日系 PLC 补充 |
| MQTT / HTTP REST | **本次新增** | MQTT 协议自实现（3.1.1，TCP）；HTTP 用 Qt Network |
| PostgreSQL | 已有 | 生产数据存储 |

**通用连接实现**
- `TcpConnection`（type=`tcp`）：`sendText/sendLine/sendHex`、`dataReceived`、
  `lineReceived`、接收缓存、可配置自动重连；
- `UdpConnection`（type=`udp`）：目标 IP/端口 + 本机绑定端口、`sendText/sendHex`、
  `datagramReceived`；
- `WebSocketConnection`（type=`websocket`）：`ws://`/`wss://`、文本/二进制发送、
  文本/二进制消息信号、自动重连；
- `SerialConnection` 增强：`lineReceived`、`receiveBuffer/readBuffer`、
  `sendLine/sendHex`，原 `write/dataReceived` 保留兼容。

**脚本 API**（自定义协议与工业协议统一入口）：
```js
sendText("tcp1", "TRIGGER\r\n")
var reply = receiveText("tcp1")           // TCP/UDP/WebSocket/串口

var value = readNode("opc1", "ns=2;s=Demo.Var")   // OPC UA
writeNode("opc1", "ns=2;s=Demo.Var", 42)

var tag = plcReadTag("eip1", "MyTag", "auto")      // EtherNet/IP
plcWriteTag("eip1", "MyTag", 1)

mqttPublish("mqtt1", "line1/result", "OK")
```

**UI**：连接页类型选择新增 TCP / UDP / WebSocket，各自有参数表单；保存到
`Connections/*.json`，配方快照/恢复也支持这些类型。

**测试**：新增 `GenericConnectionTest`，用本机 TCP echo、UDP echo、
QWebSocketServer 验证收发，并验证脚本 `sendText/receiveText`。

后续优先建议：**OPC UA**（引入 open62541，支持 None/Basic256Sha256 安全策略与
节点读写）→ **S7comm** → **MC/FINS** → **MQTT/HTTP**。EtherNet/IP、PROFINET、
CANopen 需要各自协议栈或系统驱动，建议按项目实际设备选型再引入。

### 工业协议落地（OPC UA / EtherNet-IP / MQTT / HTTP）

- **OPC UA**：新增 `OpcUaConnection`（type=`opcua`），基于 open62541 1.4.12（CMake FetchContent
  首次配置下载），工作线程内连接/读节点/写节点；节点 ID 支持 `ns=2;s=Name`、`ns=2;i=123`。
  提供 `readNode/writeNode`（异步信号）与 `readNodeSync/writeNodeSync`（供脚本/状态机使用）。
  当前为 SecurityPolicy **None**（匿名或用户名密码）；Basic256Sha256 需要启用 open62541
  加密后端（mbedTLS/OpenSSL），可作为下一步。
- **EtherNet/IP**：新增 `EtherNetIpConnection`（type=`ethernetip`），基于 libplctag 2.6.6，
  支持 gateway、path、PLC 类型（ControlLogix/CompactLogix/PLC5/SLC）与标签读写；
  标签字符串在脚本/页面里指定（如 `MyTag`、`Program:MainProgram.Tag`）。
  注意：本机无真实 PLC，只验证了参数校验/对象创建与线程模型，未做现场 PLC 联调。
- **MQTT**：自实现 MQTT 3.1.1 客户端（CONNECT/CONNACK、SUBSCRIBE、PUBLISH QoS0、PING），
  支持用户名密码、Client ID、Keep Alive；明文 TCP。
- **HTTP/REST**：`HttpConnection` 提供 GET/POST/PUT JSON 与响应信号，适配 MES/WMS/REST 网关。

依赖说明：open62541 与 libplctag 通过 CMake FetchContent 固定版本下载，首次 configure 需要
网络；离线构建可加 `-DMACHINEVISION_WITH_INDUSTRIAL_PROTOCOLS=OFF` 关闭这些连接类型。

测试：新增 `IndustrialConnectionTest`（本机 HTTP mock、MQTT mock broker、open62541 本机
server 读写节点、EtherNet/IP 参数校验/对象创建）；整套 **56 suites** 全绿，`ctest` 4/4。

**未实现的接口（需独立硬件/协议栈任务）**
- **PROFINET**：实时以太网协议，需要专用网卡/驱动与协议栈（如 p-net），
  普通 BSD socket 无法收发 RT 帧，macOS 也不是目标平台；当前不做。
- **CANopen**：需要 CAN 适配器/SocketCAN（Linux）；macOS 无原生 SocketCAN。
这三类无法作为普通应用层连接实现，建议按现场硬件选型单独立项。

### 依赖与构建说明（工业协议）

`cmake/IndustrialProtocols.cmake` 通过 FetchContent 固定版本下载：
- open62541 v1.4.12（OPC UA）
- libplctag v2.6.6（EtherNet/IP）

首次 `cmake -S . -B build` 需要网络；离线构建加：
```bash
cmake -S . -B build -DMACHINEVISION_WITH_INDUSTRIAL_PROTOCOLS=OFF
```
关闭后 OPC UA / EtherNet-IP 连接类型不会注册，其余连接不受影响。

## 72. 人机工程 / 调试便利性 / 操作员友好优化

本轮从现场使用视角做了一轮焦点优化：

### 已执行

1. **告警可见、可跳转**
   - `Logger` 增加 `warningCount / errorCount / lastErrorMessage / recentAlerts`
     与 `clearAlerts()`；
   - 底部状态栏新增可点击的「错误 N / 警告 N」告警 chip，红色/黄色状态点，
     悬停显示最近错误，点击直接跳到诊断页；
   - 诊断页新增「最近告警（本次运行最近 20 条）」与「清空告警」按钮，
     操作员不需要翻日志文件才能知道刚才为什么停机。
2. **快捷键可发现**
   - 运行页「操作控制」下方固定显示 `F5 运行 · Shift+F5 停止 · Ctrl+Shift+E 编辑布局`，
     并与已有快捷键行为一致（F5/Shift+F5/Ctrl+Shift+E）。
3. **状态机事件调试更直观**
   - 事件调试区新增「最近事件」列表：时间、事件名、接受/拒绝状态、失败原因，
     最多保留 20 条、显示最近 6 条，可一键清空；
   - 调试“事件为什么没触发转换”不再只能看一行会被覆盖的状态文本。
4. **沿用已有友好设计**：诊断页数据目录可一键打开/复制、运行页 IO/数据库
   告警条、连接页模拟器探测、状态机画布正交连线可拖动等。

### 分析中识别、但本轮未做的优化（建议后续）

- **可访问性**：大量图标按钮缺少 `Accessible.name`，Tab 焦点顺序未系统梳理；
  键盘用户/读屏用户可进一步优化。
- **界面缩放/高对比度**：Theme 只有 light/dark 两套；现场大屏/低照度可增加
  “大字体/高对比度”配置。
- **新手引导**：首次登录目前直接进运行页，可加 3 步引导（选配方 → 连接 IO →
  按 F5 运行）与空状态提示。
- **运行历史**：运行页只显示本次结果，可增加最近 N 次 OK/NG/耗时/报警摘要，
  方便操作员交接班。
- **危险操作确认**：配方/状态机删除目前只有部分确认，建议统一“不可撤销操作”
  二次确认与撤销策略。
- **日志导出包**：现场排障常要打包日志+配置+截图，可在诊断页加“一键导出诊断包”。

验证：`machinevisionTests` **56 suites**、`ctest` 4/4、i18n 461 条全译；
运行页截图已随界面重做更新，当前版本见第 107 节。

## 73. UI 细节一致性巡检

巡检方式：用 `MACHINEVISION_AUTOLOGIN` + `MACHINEVISION_START_PAGE` + `MACHINEVISION_APP_SHOT`
无头逐个截取 10 个页面（亮/暗两套主题），结合 QML 结构检查按钮、输入框、卡片包围与 hover 状态。

### 已修复

1. **按钮 hover 高亮不明显**
   - 浅色主题 `controlHover` 由 #f5f5f5 改为 #ededed（原色与白色按钮几乎无差别）；
     `hover`/`controlPressed` 同步加强；
   - `FluentButton` 次级按钮 hover 时边框改为 `borderStrong`，与输入框/下拉框 hover
     的边框反馈一致；
   - 次级/图标按钮 hover 时图标颜色由 `textSecondary` 提亮到 `textPrimary`；
   - `FluentTabButton` hover 文本提亮，和选中态形成清晰层次。
2. **按钮内容溢出按钮/卡片边界**
   - `FluentButton` 的 content RowLayout 宽度限制在按钮可用宽度内，长标签/图标
     不再溢出 hover 背景或相邻控件。
3. **按钮缺少外包围**
   - 连接配置面板的「自动连接 / 配置文件名 / 保存 / 删除 / 建立连接 / 状态」
     原来直接浮在面板背景上，现收进与上方参数一致的圆角卡片；
   - 「检测本机模拟器」不再用空白占位 Item 缩进，改为整行按钮。
4. **输入框前的空白缩进**
   - 连接面板相机状态、全局变量表头等去掉无意义的固定宽度空 Item；
   - 状态机检查器的 “ID xxx” 纯文本改为「ID 标签 + 只读输入框」，与其他字段
     保持相同的输入框视觉；
   - 全局变量表头空列补上「操作」列名。
5. **诊断页按钮统一**
   - 「清空告警」由原生 Qt Controls Button 改为 FluentButton；
   - 状态机检查器加宽到 380px，运动动作代码提示增加最大宽度/省略。

### 巡检中记录、后续可继续

- 状态机画布 2200×1400 是 Flickable，右侧节点在默认窗口宽度下需要横向滚动；
  可增加“适应画布/缩放”按钮。
- 页面顶部的「刷新/新建/新增用户」等操作按钮位于页面标题栏而非卡片内，
  目前各页保持同一约定；若要全部卡片化需要统一改版。
- 可访问性（Accessible.name、Tab 顺序）与高对比度/大字体仍是后续项。

验证：`machinevisionTests` **56 suites**、`ctest` 4/4、i18n 462 条全译；
连接配置面板截图确认操作区已进入卡片。

### UI 细节巡检补充（本轮用户截图问题）

- **Modbus RTU「从站 ID」被卡片裁掉一截**：连接参数卡原来用 `height: grid.implicitHeight + 32`，
  在 GridLayout/ColumnLayout 组合下高度没有随动态显示的行稳定更新。改为
  `Layout.preferredHeight` + `Layout.minimumHeight`，并统一到所有连接参数卡。
  已用 Modbus RTU 面板离屏渲染确认「从站 ID」完整落在卡片内。
- **TopBar 按钮 hover 先深灰再浅灰**：根因是颜色动画从 `"transparent"`（黑色 alpha=0）
  插值到浅色 token，中间会经过深灰。改为从 **目标色的 alpha=0 版本**
  （如 `Qt.rgba(Theme.hover.r,...,0)`）开始过渡；同步修复 `FluentButton` 的
  subtle/danger 透明底、`FluentTabButton`、`FluentCheckBox` 与连接列表行选中/hover。
- **输入框前空白**：连接面板卡片高度问题会让「从站 ID」看起来悬在卡片外；修复后
  行对齐正常。若现场仍看到某个输入框前有固定空列，需要具体页面/截图继续定位
  （本轮已清理连接面板与全局变量表头中无意义的固定宽度空 Item）。

## 74. 全面体检：阻塞、风险、输入一致性与 HMI（第 74 轮）

按「未实现 / 阻塞 UI / 风险 / UI 不一致 / 人机冲突」五类做了一轮全项目巡检，
只做当前权限内、不需要产品决策的修复。

### 阻塞 UI

- **标定特征脚本改为后台执行**：新增 `CalibrationManager::runFeatureScriptAsync()`，
  用 `QtConcurrent` 在工作线程读图并执行 `findFeatures()`，完成后通过
  `featureScriptFinished(requestId, ok, error, points)` 回主线程。标定页显示
  「正在提取特征点…」并禁用重复点击，15 秒兜底解除 busy。
- 标定页采集/脚本共用 busy 超时，避免完成信号丢失后页面永久卡死。

### 数据与安全风险

- **相对点动基准**：真实轴回零后无论有没有反馈寄存器，都刷新“最近位置”缓存，
  避免无反馈轴回零后点动报错或用旧基准。
- **生产批次查询索引**：为 `mv_production_runs(started_at DESC)` 补索引，
  数据量增大后按时间排序不再全表扫描。
- **插件重扫提示**：插件已加载时「刷新插件」原来静默失败；现在中文提示
  “重启应用后才能重新扫描”，并在诊断页标题旁显示结果。
- **危险动作确认**：全部回零 / 当前轴回零增加安全确认弹窗（提示无人、无干涉、
  急停可用）；删除标定增加不可撤销确认。

### 输入框“内容丢失 / 串值”问题

根因是 `Binding on text { when: !field.activeFocus }` + 失焦写回：绑定会先恢复旧值，
用户刚输入的内容被覆盖；或者用户编辑后绑定被销毁，切换对象时字段显示上一个对象的值。

已按同一模式修复：

- 状态机进入动作 / 退出动作 / 迁移动作 / 事件 / 条件；
- 状态名称、超时事件、运动轴目标位置；
- 运动页的点位 ID / 名称 / 轴坐标、轴 ID / 名称 / IP / 比例、点动步距与速度；
- 标定点表格的像素/机械坐标、标定名称；
- 连接配置文件名。

模式为：编辑期间暂停绑定，失焦时先取出文本再写模型；连续输入用 `textEdited`
或编辑中写回，避免 Ctrl+S 前未失焦导致丢内容。切换对象时用“编辑开始时的对象 ID”
做守卫，防止把旧值写进新对象。

### UI 一致性

- 数据查询页补齐统一页头（标题、总条数、刷新按钮），去掉过滤行里重复的计数。
- 筛选/排序行、表格、分页保持原结构；1080×700 与 1280×800 均验证不溢出。
- 运行页右侧状态机卡片在 1280×800 会被裁掉“点位进度/当前动作”：
  卡片高度改为 150（最小 140），压缩内部边距与间距，1080×700 也完整显示。
- 刷新按钮统一图标：相机、配方、数据库查询、审计刷新；
  运动页回零/读位置/停止/保存补 `home`、`refresh`、`stop`、`save` 图标。
- 标定特征脚本放大弹窗的说明文字改为可配置，不再误写“保存后写回状态机”。

### 验证

- `machinevisionTests`：59 个套件全绿（新增 `featureScriptRunsAsync`、
  `simulatedJogMovesRelativeSteps`、`scriptMapsByProfileName`、
  `removeCameraDoesNotBlockOnCapture`、`CameraPluginReloadTest`、
  `blocksApplyWhileRunning`）。
- `ctest`：4/4 通过（沙箱内跑会因本地 TCP 监听失败，属环境限制，沙箱外全绿）。
- `qmllint`：无错误；`i18n-check`：682 条全部有英文。
- 离屏截图复核：DataQueryPage、RunPage、MotionPage、StateMachinePage、
  LoginPage 在 1080×700 / 1280×800 下无裁切。

### 74.1 运行中禁止切配方 / 插件热重载 / 相机异步卸载（补充）

**运行中禁止切换配方**
- `MainContent` 新增运行时状态 `executionActive`（运行或暂停都算），
  `applyApplicationConfiguration()` 在运行中直接拒绝并写错误日志。
- 配方页「载入并应用」按钮在运行中禁用，`applySelectedRecipe()` 同样拦截，
  避免绕过按钮或脚本调用。
- 测试：`ApplicationRecipeFlowTest::blocksApplyWhileRunning`——启动执行后应用配方返回
  false，停止后返回 true。

**相机删除改为异步**
- `CameraManager::removeCamera()` 不再用 `BlockingQueuedConnection + thread->wait()`
  卡住 GUI；现在只把释放设备并退出的任务投递到采集线程，线程结束后在主线程
  清理 worker/线程/相机对象。
- 析构和插件重载会调用 `waitForPendingTeardowns()`，保证卸载插件前所有插件相机
  都已释放。
- worker 信号回调增加“当前注册的 worker 是否仍是自己”的判断，删除后同名重建
  不会让旧线程信号污染新相机。
- 测试：`CameraLivePreviewTest::removeCameraDoesNotBlockOnCapture`——采集延迟 500ms 时
  `removeCamera` 仍 <100ms 返回，随后可正常重建相机。

**插件热重载**
- `PluginManager::reloadPlugins()`：删除 provider 实例、卸载 QPluginLoader、清空条目、
  重新扫描并加载；不再使用 `PreventUnloadHint` 阻止卸载。
- 不手动 `delete` provider 根实例，由 `QPluginLoader::unload()` 统一释放；退出阶段
  如果卸载失败（库仍被其他 loader 持有）则故意交给系统回收，避免静态析构顺序引发的
  退出崩溃。热重载期间卸载失败会返回错误，相机页/诊断页会显示原因。
- `CameraManager::reloadCameraPlugins()`：先同步释放插件相机，再卸载/重扫插件库，
  返回成功与否。
- 相机页新增「重载插件」，诊断页「刷新插件」改为真正热重载；运行中禁用。
- 测试：`CameraPluginReloadTest` 覆盖 PluginManager 直接重载，以及通过 CameraManager
  创建海康相机→释放→重载→再次加载。

### 74.2 相机连续预览改为内存帧（第 74 轮补充）

原来的“连续预览”是 QML 定时器按帧率反复调用 `capture()`，每帧由插件保存一张临时 PNG，
既落盘又有编码开销；高分辨率下 UI 也容易跟不上。

现在的链路：

- 相机插件新增 `Q_INVOKABLE grabFrame()`（Hik / Aravis / SimulatedCamera）：与
  `capture()` 相同的取帧流程，但不写临时文件、不更新 `imagePath`。
- `CameraWorker::startPreview(intervalMs)` 在相机 I/O 线程内用 `QTimer` 周期取帧，
  通过 `previewFrame(QImage)` 信号发到主线程；`disconnectCamera()` 会先停掉预览。
- `CameraPreviewImageProvider` 以 `image://camera-preview/<相机名>?v=<序号>` 提供
  QML Image 可直接显示的内存帧，内部用 QMutex 保护缓存，读取时可选缩放。
- `main.cpp` 在加载 QML 前创建共享 provider 并注册进引擎；`CameraManager` 复用
  这个共享实例（页面是登录后才创建的，QML 组件构造时 `qmlEngine(this)` 还拿不到
  引擎）。`CameraPage` 的连续预览改为
  `cameraMgr.startPreview()/stopPreview()`，页面隐藏、相机断开或参数应用时自动停止。
- 预览限速约 15fps（`max(66ms, 1000/frameRate)`），避免 5MP 相机全帧拷贝占满 CPU。
- 单帧“采集预览”仍走 `capture()` 落盘，供调参和存档使用。

验证：`CameraLivePreviewTest` 现在断言 `previewFrameReady` 连续触发、ImageProvider
能返回非空图像，并且关闭预览后不再产帧。

### 74.3 环境变量一致性与启动页修复（第 74 轮补充）

- **`MACHINEVISION_BASE_DIR` 统一**：账号、整机配方、相机参数预设目录之前只认各自的
  专用环境变量，回退时写死“应用目录向上三级”；现在与日志、脚本、数据库一样优先使用
  `MACHINEVISION_BASE_DIR`，便携部署和测试不会再写到项目根目录。
- **`MACHINEVISION_START_PAGE` 修复**：`MainContent.startupPage` 从未被赋值（上下文
  属性同名导致绑定无效），启动页设置一直不生效。现在由 main 注入
  `initialPageIndex`，Main.qml 转交给 MainContent，支持 0–12 全部页面。
- 验证：临时 `BASE_DIR` 下自动登录 + `START_PAGE=3` 启动，真实应用直接进入相机页并
  显示模拟相机的图像；账号、日志均落在临时目录。
- 数据库页端口输入框补 `5432` 占位提示。
- 相机预览帧率输入框修改后会自动按新帧率重启预览。

### 74.4 关闭/切换账号时保护未保存编辑（第 74 轮补充）

运动配置、状态机草稿、全局变量页之前只有点「保存」才落盘，直接关应用或退出登录会
静默丢失修改。现在这三个页面在 `Component.onDestruction` 里检查 `dirty` 并自动保存：

- 运动页调用 `saveAll()`；校验不通过时不会写入半成品配置。
- 状态机页调用 `saveMachine()`；验证不通过时保持原文件。
- 全局变量页调用 `saveVars()`。

组件销毁由页面切换/退出登录/应用关闭触发，保存实现复用原有按钮路径，不引入新的
写入格式。

补充（同一轮）：

- 运行页 `F5` / `Ctrl+Shift+E` 在导出结果对话框打开时禁用，避免在对话框里按快捷键
  误启动流程或切换布局；`Shift+F5` 作为安全停止保持全局可用。
- 相机运行期删除、断开、插件热重载会清理共享预览 provider 中的旧帧；析构阶段仍不
  访问引擎持有的 provider，规避退出顺序问题。

## 75. 脚本职责拆分、全局钩子与版本历史（第 75 轮）

复杂检测流程以脚本为主，但此前全局脚本页同时承载 MES/通信和视觉工具，运行窗口脚本
却仍是简化编辑器，职责和入口都不一致。

### 脚本职责

- `Scripts/global.js`：MES 上传、外部通信、生命周期钩子和不需要图像处理的逻辑。
- `AlgoN` 窗口脚本：相机采图、ROI、视觉工具、OCR/条码和单窗口检测流程。
- 两处共用控制台、变量检查、断点、模块 include、语法检查和保存/载入。
- 单工具视觉工具台、脚本片段助手、批量图片和参数辅助只在窗口脚本显示。
- 运行界面的 `scriptManager` 从 RunPage 传到 RunDashboardWidget、ImageWindow 和
  AlgorithmDialog，窗口脚本仍使用对应 `AlgoN` 文件。

### 全局生命周期钩子

`global.js` 可定义：

```javascript
function onApplicationStart(context) {}
function onRunStart(context) {}
function onRunPause(context) {}
function onRunResume(context) {}
function onRunStop(context) {}
function onCycleComplete(context) {}
function onInspectionComplete(context) {}
```

钩子通过 `ScriptManager::runHook()` 在脚本工作线程执行，不阻塞 UI。未定义钩子返回
`{ skipped: true }`，不会污染控制台状态。运行钩子按 ExecutionController 模式迁移
触发；循环/检测钩子按状态机从运行转为停止触发。

### 脚本版本

- 每次保存前把旧内容写入 `Scripts/.history/<脚本名>.<毫秒时间戳>.js`。
- 每个脚本默认保留最近 20 份，超出自动清理。
- 编辑器「历史」菜单显示保存时间，可载入旧版本或清除当前脚本历史。
- 载入旧版本只替换编辑器内容，仍需点击保存才覆盖当前脚本。

### 验证

- `appMachineVision`、`machinevisionTests` 构建通过。
- `ScriptPageInputTest`：17 项通过，包含新增 `savesScriptHistory`。
- `qmllint`：本轮修改文件无新增错误。
- `i18n-check`：879 条字面量全部有英文。

### 75.1 算法插件体系

算法层原来只有硬编码的 `default` 类型，无法承载后续 ONNX、传统算法库或厂商 SDK。
现在算法与相机共用插件发现目录和清单格式，但接口独立：

- 新增 `IAlgorithmProvider` / `AlgorithmPluginApi.h`。
- 插件清单新增 `kind: "algorithm"`。
- `PluginManager` 支持相机和算法 provider 的发现、加载、卸载与状态展示。
- `AlgorithmManager` 支持 `default` 内置类型和插件类型混用，插件算法删除时调用
  provider 的 `destroyAlgorithm()`。
- 脚本新增 `createAlgorithm(name, type, config)`、`removeAlgorithm(name)`；
  `algorithmTypes()` 同时返回内置和插件类型。
- 整机配方会记录算法类型并恢复插件算法。
- 插件热重载和退出前会先释放插件算法，避免插件库卸载后留下悬空对象。
- 新增 `exampleAlgorithmPlugin`（`threshold` 类型），用于验证发现、创建、处理、
  销毁、脚本调用和配方接入。
- `callProcess()` 会把脚本图像对象转换为 `QImage` 后传给插件，插件算法的输入
  `QVariantMap` 可直接包含 `image` 和 `roi`。示例阈值算法同时支持标量输入和
  灰度图像统计，验证了完整图像型插件链路。

验证：

- `appMachineVision`、`machinevisionTests`、`algorithmPluginSmokeTest` 构建通过。
- `ctest -R 'algorithm_plugin_smoke|plugin_load_smoke'`：2/2 通过。
- `AlgorithmManagerTest`：3/3 通过。
- `i18n-check`：880 条字面量全部有英文。

### 75.2 算法管理 UI

算法插件后端完成后，现场仍只能通过脚本或配方间接使用。本轮在顶部「流程」二级菜单
增加「算法管理」，弹窗支持：

- 查看当前算法名称、类型和来源（内置或插件 provider）；
- 按名称、类型或 provider 搜索算法，右栏参数/测试区可滚动，低高度窗口不裁切；
- 从 `algorithmTypes()` 选择类型创建算法；
- 使用 JSON 配置初始化算法属性，例如 `{"threshold": 128}`；
- 选中算法后可编辑并应用参数；
- 用测试 JSON 直接调用 `process()`，图像型插件可使用 `imagePath` 测试本地图片；
- 运行中禁止创建/删除，避免运行期替换算法对象；
- 删除算法时统一释放内置对象或插件 provider 创建的对象。

同时 `AlgorithmManager` 拒绝重名算法，避免 `callProcess()` 和配方恢复产生歧义。

验证：`ApplicationRecipeFlowTest` 增加弹窗打开检查并通过；`AlgorithmManagerTest`
覆盖重名拒绝；`qmllint` 本轮新增 QML 无错误。

## 76. 脚本编辑器查找 / 替换（第 76 轮）

复杂流程脚本变长后，编辑器缺少查找替换是明显短板。全局脚本页和运行窗口脚本文本
共用同一套编辑器，所以一次实现两处可用。

- `Ctrl+F`（macOS ⌘F）打开查找；macOS `⌘⌥F`、Windows/Linux `Ctrl+H` 打开替换。
- 支持匹配计数、上一个/下一个、区分大小写（Aa）、替换当前、全部替换。
- 大小写不敏感搜索对 Unicode 小写化长度变化（如 `İ`）做逐位置回退，避免下标错位。
- `NoWrap` 长行会同时做纵向和横向滚动，匹配项不会“选中了但看不见”。
- 编辑文档时匹配列表自动重算，并按光标位置重定位当前匹配；替换优先使用当前选区，
  没有选区时从光标位置向后替换。

验证：`ScriptPageInputTest` 新增 `findsAndReplacesScriptText`，覆盖匹配计数、
下一个、全部替换和大小写切换，18 项全部通过；`qmllint` 无新增警告。

## 77. 顶部配方快捷切换（第 77 轮）

成熟视觉软件通常在顶部直接切换 Job/Recipe，操作员不必先进配方页。本轮把顶部
配方名称徽标改成可点击菜单：

- 宽窗口显示「配方：名称 ⌄」，窄窗口退化为配方图标按钮，点击打开同一菜单。
- 菜单列出全部整机配方，草稿标注「草稿」；运行/暂停期间菜单项禁用并提示原因。
- 选择后按 id 走 `canApplyRecipe` + RecipePage 的加载逻辑，保持与配方页一致的
  发布/权限规则（管理员可应用草稿，普通操作员只能应用已发布配方）。
- 应用成功后顶部配方名、生产记录和整机配置同步更新。

验证：`ApplicationRecipeFlowTest` 断言顶部配方菜单存在、运行中 `applyRecipeById`
被拒绝、停止后按 id 应用成功；4 项全部通过。

## 78. 脚本大纲与光标指示（第 78 轮）

复杂脚本需要快速在函数之间跳转。脚本工具栏新增「大纲」菜单，扫描
`function name()`、`var/let/const name = function` 和箭头函数，按
`L行号 · 函数名` 列出，点击直接跳到对应行。标题旁增加 `L行:列 · 当前函数`
指示，随光标和编辑实时更新。

验证：`ScriptPageInputTest` 新增 `navigatesScriptOutlineAndCursor`，覆盖 3 种函数
写法、行号、光标行列和当前函数识别；脚本页测试 19 项通过。

## 79. Fluent UI 审查与多页面整理（第 79 轮）

按 `frontend-design` 的“统一系统、层级、密度、无裁切重叠”
原则，对 1280x800 和 1080x700 的页面截图做了审查，保持 Fluent 2 语义令牌不变。

- **算法管理弹窗**：`algorithmTypes` 由启动时的只读绑定改为打开弹窗时主动刷新，
  消除运行时 `Binding loop detected for property "algorithmTypes"`。
- **状态机画布**：默认 5 个节点改为 3 列蛇形布局；节点间距足够显示迁移标签，
  1280 下全部可见，连线不再穿过节点或被属性栏裁切。
- **脚本页工具栏**：保存/载入/历史收进“文件”，视觉工具收进“视觉工具”，
  函数/控制台/变量收进“调试”；窄窗口标签自动收成图标并带 ToolTip，执行/检查/停止
  固定在右侧。查找替换、大纲、断点、模块入口与 objectName 全部保留。
- **配方页**：详情改为“左表单 + 右摘要”双栏，两栏顶对齐；表单弹性宽度、摘要
  靠右；1080 下顶部操作按钮退化为图标 + ToolTip，避免文字截断和横向溢出。
- **数据查询页**：筛选区拆为主筛选行 + 次级工具栏；日期框可弹性收缩；空状态改为
  图标 + 标题 + 查询按钮。

验证：

- 1280x800 应用截图与 1080x700 离屏截图逐页复核：状态机、脚本、配方、数据查询
  无裁切/重叠，算法弹窗无绑定循环警告。
- `ScriptPageInputTest` 19 项、`ApplicationRecipeFlowTest` 4 项通过。

## 80. 第二轮 Fluent UI 巡检整理（第 80 轮）

第 79 轮只覆盖了状态机/脚本/配方/数据查询；本轮把剩余页面（连接、运动、
标定、诊断、用户、相机、数据库、全局变量、登录、运行看板）在 1280x800 与
1080x700 下逐页截图复核并整理，保持 Fluent 2 语义令牌与现有交互不变。

- **连接页**：新增总数/已连接/未连接的页头摘要；删除空状态里与左栏重复的
  「新建连接」入口；右侧空状态补「连接配置」面板标题。
- **诊断页**：插件状态分色——`loaded` 成功色、`discovered` 强调色、`failed`
  危险色、其他状态中性色，不再把「已发现未加载」误报成红色故障；分区标题统一。
- **运动页**：左右栏改自适应宽度，1080 下不再挤压中间表单；寄存器映射保持
  可滚动；「+轴/删除」等宽对齐。
- **标定页**：顶部控制拆成模式/相机、轴映射、预映射三行；源图/目标图加细边框，
  空状态对比度提高；右侧面板加宽，点位表与脚本区可滚动。
- **用户页**：右栏表单限宽 480px 靠左，拆成「账号资料」「重置临时密码」两区；
  选中行改左侧强调条；修复委派内 `index` 的未限定访问 lint 告警。
- **相机页**：参数区按「采集图像（曝光/增益/帧率）」「图像信息/ROI（像素格式/
  ROI/宽高）」「触发/超时」分组，宽屏横排、窄屏自适应；左侧无相机时补空状态说明。
- **数据库页**：连接参数按「连接参数」「设备」分区，表单限宽靠左，端口字段
  不再拉满整行。
- **全局变量页**：空表改为居中图标 + 说明 + 主按钮；有数据时保持表格。
  同时修复一处预览数据泄漏：页面在无管理器注入时曾默认塞入三行示例变量，
  真实运行时可能混入假变量，现恢复为 `null` 默认并移除示例行。

验证：

- `appMachineVision` 构建通过；本轮 8 个页面 `qmllint` 无新增告警。
- `i18n-check` 920 条全部翻译。
- `ctest` 5/5 通过（含 56 个测试套件与 Aravis 相机冒烟）。
- 1280x800 / 1080x700 离屏截图逐页复核，无裁切/重叠。

## 81. 可视化 Tool Flow 步骤控制增强（第 81 轮，已撤销）

对照 MERLIC Tool Flow / HALCON 的步骤级控制，补齐视觉流程编排的三项标配：

- **步骤启用开关**：每步可单独禁用（编辑区「启用」复选框）；禁用步不执行，
  生成脚本中只留一条 `{disabled: true}` 记录方便对照审查，列表中置灰并标记
  「已禁用」。
- **复制步骤**：步骤工具栏新增复制按钮（新增 `copy` 图标），副本插入原步骤
  之后并继承条件/重复次数/输入输出/错误处理设置。
- **单步错误处理**：每步可选「停止流程」（默认，异常终止整条流程，与原行为一致）
  或「继续执行」——生成单步 try/catch，失败以 `{error: ...}` 记入 `flowResults`
  后继续后续步骤，避免一个工具的偶发异常让整批结果作废。

验证：`ScriptPageInputTest` 新增 `handlesDisabledAndErrorFlowSteps`，覆盖抛错
步骤错误继续、禁用与副本的 `disabled` 记录；套件 20 项通过。`qmllint` 无新增
告警，`i18n-check` 925 条全翻译，Tool Flow 预览图复核无裁切/重叠。

产品决策（2026-12-14）：复杂逻辑统一使用 JavaScript 表达，不提供第二套可视化
流程模型。已删除 `VisionFlowDialog`、Tool Flow 预览图、相关入口/翻译/测试与文档
承诺；“视觉工具台”只保留单工具调参与脚本片段插入，“脚本片段助手”也仅提供单段
可运行代码，不提供步骤编排。执行顺序、分支、循环、重试与异常处理继续由脚本负责。

## 82. 共享控件可访问性（Accessible）补齐（第 82 轮）

巡检发现全仓只有 4 个组件设过 `Accessible`，且系统性问题在按钮上：
`FluentButton` 用自定义 `label` 显示文字、标准 `text` 恒空，所有页面按钮对
读屏器都是无名控件（纯图标按钮更甚）。本轮在组件层一次修复：

- **FluentButton**：`Accessible.name` 桥接 `label`，无 label 时回退 `ToolTip.text`，
  两者都有时 ToolTip 作描述；`FluentActionButton` 经继承自动覆盖全部页面。
- **FluentCheckBox / FluentSwitch / FluentRadioButton / FluentTabButton**：
  补角色与 `Accessible.name: text`（Tab 用 `PageTab` 角色，Qt 无 TabButton 角色）。
- **FluentTextField / FluentTextArea / FluentComboBox**：新增可选
  `accessibleLabel` 属性给无可见标签的输入框命名，描述取 placeholderText。
- **TopBar 导航与 BottomBar 状态芯片**：原为 Rectangle+MouseArea，对键盘与
  读屏器完全不可见；补 Button 角色、名称、`Accessible.onPressAction`、回车/空格
  激活与焦点环。激活逻辑抽为 `activate()` 与鼠标点击共用。

验证：新增测试 `QmlComponentsLoadTest::buttonExposesAccessibleName` 断言文字按钮
取 label 名、图标按钮回退 ToolTip 名；`BottomBarTest` 与组件加载套件通过；
`qmllint` 改动文件无新增告警（`pressAction` 分组写法被 lint/运行时拒绝，已按
`Accessible.onPressAction` 信号处理器正写法修正）。

## 83. 故障包运行时快照（第 83 轮）

对标文档里「一键故障包可继续加当前结果/状态机快照」在此补齐。此前故障包只有
配置、日志和最近图像，回答不了「出事那一刻机器在哪个状态、刚判了什么」。

- `DiagnosticsBundle` 新增两个 `QObject*` 来源属性（检测结果存储、状态机运行器）
  和 `snapshotExtras`，由 `MainContent` 注入；C++ 侧用通用属性读取，不反向依赖
  具体执行类。
- 导出时写 `snapshot.json`：检测 OK/NG 计数、当前点位、最近 50 条检测项；状态机
  名称/状态/运行/故障/循环数/判定/访问计数与最近 200 条阵列扫描结果；页面补充
  相机、连接和 PostgreSQL 状态摘要。
- 通用 QVariant→JSON 转换只保留标量/列表/映射，深度与条数受限；图像等不可
  序列化值直接丢弃，避免故障包被结果图撑大或写入失败。
- `manifest.json` 增加 `snapshotFile` 字段。

验证：新增 `DiagnosticsBundleTest::includesRuntimeSnapshot`，断言检测/状态机/扩展
字段写入、图像字段被剔除；`ctest` 5/5 通过（本地 socket 类测试需在沙箱外运行，
沙箱内会因 listen/bind 被拦截而误报）、`qmllint` 无新增告警、i18n 925 条全翻译。

## 84. 英文离屏巡检与两处英文布局修复（第 84 轮）

此前 `uiShot` 只能切浅色，英文界面在 1080 宽度下的溢出只能人工猜测。本轮给
截图工具加 `--english`：通过 QML `Language` 单例在页面实例化前切英文，仅影响
本次进程，不写用户语言设置。

```bash
QT_QPA_PLATFORM=offscreen ./build/uiShot ui/qml/pages/CameraPage.qml \
  /tmp/camera-en.png 1080x700 --english
```

用该模式批量渲染 14 个页面后修了两处真实缺陷：

- **运行页**：`ImageWindow` 直接显示保存的窗口标题“图像窗口 N”，英文模式仍是
  中文；标题显示改为 `Language.text(windowTitle)`，现在显示 Image Window N。
- **数据查询页**：英文 dataset / 排序名过长，被压成 “Inspection r...” 和
  “Desce...”；dataset 下拉 116→170px，排序 150→190px，升降序 84→112px，
  日期框在英文下略收窄，1080 下全部完整显示且不溢出。

验证：14 页英文 1080x700 截图复核，运行页标题与数据查询筛选正确；
`RunPageTest` 10 项、`PagesLoadTest` 3 项通过，`qmllint` 无新增告警，
完整 `ctest` 5/5 通过。

## 85. 相机设备异步枚举（第 85 轮）

关闭未完成清单里的“相机设备枚举仍在 GUI 线程”：`ImageSource`/厂商 SDK 的
`enumerateDevices()` 可能卡住数百毫秒到数秒，原先连接面板切 provider 或点刷新
会冻结界面。

- `CameraProvider` 明确线程契约：`enumerateDevices()` 由专用工作线程调用，必须
  线程安全且不依赖 QObject 事件循环。
- `CameraManager::refreshDevicesForProvider()` 异步执行：GUI 线程只负责加载插件，
  SDK 枚举走 `QtConcurrent`；完成后发 `devicesEnumerated(providerId, devices,
  error)`，并用 `enumeratingProviderId` 防止重复请求。析构会等待在途枚举，避免
  卸载插件时 SDK 仍在访问。
- `PluginManager` 用互斥锁保护 provider 生命周期；枚举进行中刷新/热重载插件会
  直接返回明确错误，而不是卸载正在使用的库。同步 `devicesForProvider()` 保留给
  测试/兼容代码，UI 不再调用。
- 连接设置面板改为信号驱动：切 provider 或刷新时显示“正在扫描相机...”，扫描
  按钮暂时禁用，完成后恢复设备列表并保留原选中设备。

验证：`CameraPluginReloadTest` 新增模拟相机异步枚举与真实 Aravis provider 后台
枚举两项，7 项全过；重建 `aravisCameraSmokeTest` 后冒烟通过（此前段错误是测试
二进制未随 PluginManager 头重编导致的栈对象 ABI 不一致，不是枚举逻辑问题）。
`qmllint` 无新增告警，`i18n-check` 927 条全翻译。

## 86. 脚本优先边界与图像中心运行体验（第 86 轮）

本轮先联网核对 MVTec MERLIC、HALCON/HDevelop、Keyence、Cognex VisionPro、
Basler pylon、Matrox MIL 等公开资料，再按产品决策收敛为“脚本优先、图像中心”：

- **撤销视觉流程编排**：删除 `VisionFlowDialog`、预览页、入口、翻译、文档承诺与
  相关测试。组合、分支、循环、重试、异常和跨工具数据仍由 JavaScript 承担，不再
  维护第二套流程模型。
- **脚本片段助手**：脚本页增加常驻“片段”入口，可按全局/窗口职责与任务类别搜索，
  阅读说明和完整代码后插入光标。首版共 19 个片段，全部核对为仓库现有真实 API；
  它只提供单段可运行示例，不提供步骤编排。
- **运行页图像专注检查**：每个非编辑态图像卡片可进入专注模式，大幅图像与当前
  判定、检测项和状态机摘要同屏；返回按钮或 Esc 退出，不改写配方布局。
- **显式查看器控制**：图像卡片提供缩小、100%、放大、适应窗口/重置与专注按钮，
  保留拖拽、滚轮和双击；控件有可见焦点、读屏名称和 Tooltip。
- **对标文档**：`docs/vision-software-benchmark.md` 补充官方来源、脚本优先边界和
  本轮能力状态；`docs/vision-tools.md` 删除 Tool Flow 承诺并说明代码组合方式。

验证（短周期）：`appMachineVision` 增量构建通过；`RunPageTest` 10 项、
`PagesLoadTest` 3 项通过；修改的 6 个 QML 文件 `qmllint` 无输出；
`i18n-check` 924 条全部有英文翻译；1280x800 常规运行页、图像专注检查与脚本片段
助手离屏截图目视无裁切/重叠。按用户要求本轮不新增算法、不跑完整 `ctest`。

## 87. 脚本调试闭环、相机查看器与追溯复测（第 87 轮）

继续按“脚本优先、图像中心、暂不新增算法”的边界完善成熟软件对标差距：

- **顶栏信息架构**：`流程` 分组更名为 `开发`，菜单顺序改为
  `脚本 → 状态机 → 全局变量 → 算法管理`，页面索引、权限与动作保持不变。
- **脚本错误定位**：语法/运行时/输出错误统一解析 `Line N, column M`；控制台提供
  “定位错误”按钮，点击滚动并选中错误行，行号栏同时用 `!`、背景和 Tooltip 标记，
  不只依赖颜色。
- **未保存保护**：编辑器跟踪基线与 `scriptDirty`，工具栏显示圆点 +“未保存”；
  载入脚本、载入历史版本、关闭窗口脚本和 Escape 路径均先确认。程序化
  `loadCurrentScript()` / `loadScriptHistory()` 保持非交互兼容。
- **脚本快捷键**：`F5` 执行、`Shift+F5` 停止、`F6` 检查、`F7` 切换当前行断点。
  窗口脚本编辑器打开时运行页屏蔽底层 F5，避免两个可见页面争夺同一快捷键。
- **变量完整值**：变量抽屉条目支持键盘/读屏操作，打开格式化 JSON 完整值并能复制。
- **相机查看器**：预览支持 0.5–5.0 倍缩放、鼠标锚点滚轮缩放、拖拽平移、双击重置，
  以及缩小/100%/放大/适应/冻结-继续显式工具条；图像异步解码并按容器限制
  `sourceSize`。预览就地显示实时、已冻结、加载中、加载失败、暂无预览、已采集状态；
  相机列表行补键盘焦点和“已连接/未连接”文本。
- **历史图像复测**：图像浏览页新增“工具复测”，为单工具视觉工具台创建独立临时
  脚本引擎，不占用/覆盖运行看板槽位，关闭浏览器后回收。图像列表与缩放条也补
  键盘/读屏访问。
- **对标文档**：`docs/vision-software-benchmark.md` 增加按开发、单步验证、运行、
  追溯、设备调试和现场诊断划分的 UI 组织矩阵，并明确不照搬的交互。

验证（短周期，未跑完整 `ctest`）：`appMachineVision` 与 `machinevisionTests`
增量构建通过；`ScriptPageInputTest` 18 项、`CameraPageTest` 8 项、
`CameraLivePreviewTest` 10 项、`RunPageTest` 10 项、`PagesLoadTest` 3 项、
`ApplicationRecipeFlowTest` 5 项（含历史图像独立引擎复测）全部通过；修改 QML 的 `qmllint` 无输出；
`i18n-check` 940 条全翻译；`git diff --check` 通过。离屏截图确认脚本错误标记、
变量完整值、未保存确认、1080 宽脚本工具栏和 1280 宽相机查看器无裁切/重叠。

## 88. 脚本运行记录与 OCR/条码部署诊断（第 88 轮）

按“暂不新增算法、减少测试轮次”的约束，本轮只补调试可见性与部署可核验性：

- **脚本运行记录与耗时摘要**：`ScriptPage` 在当前编辑器会话内保留最近 10 次执行，
  记录时间、耗时、状态、判定、结果摘要、结果图与错误行列；控制台“运行记录”弹层
  给出平均/最快/最慢耗时和成功/失败统计。选择记录会恢复摘要并跳到对应错误行；
  只记录用户主动执行，工具台、批量图片和生命周期钩子不会污染列表。
- **视觉运行环境诊断**：`ScriptManager::visionEnvironment()` 返回 ZXing 能力/格式与
  Tesseract 版本、tessdata 路径、已扫描语言包、`missingRecommended` 和初始化错误。
  数据目录优先读取 `MACHINEVISION_TESSDATA_PREFIX` / `TESSDATA_PREFIX`，未设置时
  由 Tesseract 解析默认目录并回退到常见安装位置；环境有 `chi_sim` 但无 `eng` 时
  会用可用语言探活，不误报不可用。
- **诊断页与故障包**：诊断页新增“视觉运行环境”卡片和“重新检测”，以文字/图标/
  主题色展示条码、OCR 版本、数据路径、语言包与 `chi_sim` 缺失提示；结果随
  `snapshotExtras.visionEnvironment` 导出。`MainContent` 注入 `scriptManager`。
- **文档与来源**：`README.md`、`docs/vision-tools.md` 与
  `docs/vision-software-benchmark.md` 同步更新；补充 Tesseract 官方 Data Files
  文档来源，并把 OCR 部署核验与脚本运行历史从未完成项更新为当前状态。

验证（短周期，未跑完整 `ctest`）：`appMachineVision` 与 `machinevisionTests`
增量构建通过；`ScriptPageInputTest` 19 项、`BinaryPipelineTest` 9 项（含真实
Tesseract 探测与显式 tessdata 前缀覆盖）、`DiagnosticsBundleTest` 4 项、
`PagesLoadTest` 3 项全部通过；修改 QML 的 `qmllint` 无输出；`i18n-check` 959 条
全翻译；`git diff --check` 通过。离屏截图确认运行记录弹层和诊断页“视觉运行环境”
卡片无裁切/重叠。

## 89. 逐 API 耗时剖面（第 89 轮）

对照 HDevelop 的内置 profiler，本轮给现有脚本执行加轻量逐 API 计时（不新增算法或
可视化流程）：

- **引擎计时包装**：`AlgorithmScriptEngine::setupEngine()` 在原有全局 API 注册后，
  用 JS wrapper 统一包裹 `ScriptReference::apiNames()` 与 `connNames`/`algoNames`/
  `print` 别名；保持原参数、返回值、异常传播和 `this` 语义，以 `Date.now()` 统计
  调用次数、总耗时、最小/最大耗时。
- **执行生命周期**：每次 `evaluate` / `evaluateWithContext` 开始前清空私有
  `__mvProfile`；成功和失败路径都在 `evaluationFinished` 之前发出
  `profileReady(QVariantList)`，失败时保留出错前已发生的调用；`validateScript` 和
  不存在的调用不计入。内部 `__` 名称不会进入变量快照。
- **跨线程转发**：`ScriptManager` 新增 `windowScriptProfile(index, profile)`，只在
  引擎属于窗口列表时转发；真实窗口工作线程下验证了 profile 先于 finished 到达主线程。
- **运行记录集成**：每条运行记录保存 `profile`，弹层显示 top 3 功能耗时；选择历史
  记录时控制台追加总耗时、总调用次数与 top 5 摘要。`profileSummary()` /
  `profileTotalMs()` / `profileCallCount()` 负责格式化与排序。

限制：当前分辨率是 `Date.now()` 的 1 ms 粒度，适合定位采图、OCR、模板匹配、通信等
耗时环节；用户纯 JavaScript 循环不会以源码行级热点展示。单步执行和运行时编辑参数
仍依赖后续执行引擎改造。

验证（短周期，未跑完整 `ctest`）：`appMachineVision` 与 `machinevisionTests`
增量构建通过；`BinaryPipelineTest` 10 项（含 API 包装、返回/异常语义、下一次执行
清零、真实窗口线程 profile-before-finished 顺序）、`ScriptPageInputTest` 19 项、
`PagesLoadTest` 3 项、`ApplicationRecipeFlowTest` 5 项通过；修改 QML 的 `qmllint`
无输出；`i18n-check` 962 条全翻译；`git diff --check` 通过。离屏截图
`/tmp/script-run-history-profile.png` 确认带剖面的运行记录行和错误定位无裁切。

## 90. 历史图像完整窗口脚本复测（第 90 轮）

继续遵守“脚本优先、暂不新增算法、短周期验证”的边界，把第 87 轮的单工具历史复测
扩展为完整脚本复测：

- **已保存窗口脚本发现**：图像浏览页扫描 `Scripts/` 下的 `*.js`，排除全局
  `global.js`，按 `algo*.js` 优先、其余名称排序，并在右侧信息栏提供脚本下拉框。
- **单图隔离复跑**：`BatchImageDialog` 新增 `singleImageMode` 与 `openSingle()`；
  只把当前历史图像放入执行列表，禁止目录选择/扫描，防止误跑同目录其他图片。执行
  包装注入 `inputImagePath` / `inputImage`，通过独立临时引擎复跑完整窗口脚本。
- **人工确认与回收**：复测弹层仍要求用户明确点击“开始”，避免保存脚本中的运动、IO
  或通信命令在打开弹层时自动执行。工具复测和脚本复测同时存在时使用两个独立临时
  引擎，均在运行结束后逆序回收；结果不写回运行看板、配方或生产数据。
- **交互层级**：右侧以“窗口脚本 → 脚本复测”为主操作，“工具复测”保持次级样式；
  新增 1280×800 离屏预览 `tools/ui-gallery/ImageBrowserReplayPreview.qml`。
- **文档同步**：更新 `docs/vision-tools.md` 与 `docs/vision-software-benchmark.md`；
  将“完整窗口脚本历史复测”从未完成清单移入已补能力，参数/版本差异对比继续保留为
  后续离线会话工作。

验证（短周期，未跑完整 `ctest`）：`appMachineVision` 与 `machinevisionTests`
增量构建通过；`ApplicationRecipeFlowTest` 6 项（含保存脚本单图复测、唯一结果与
临时引擎回收）、`PagesLoadTest` 3 项、`ScriptPageInputTest` 19 项通过；修改 QML
的 `qmllint` 无输出；`i18n-check` 975 条全翻译；`git diff --check` 通过。1280×800
离屏截图确认脚本选择、主次操作和图像浏览布局无裁切/重叠。

## 91. Magpie 式左侧导航与可折叠纯图标栏（第 91 轮）

对照本机 Magpie 的分组侧栏组织方式，在保持现有 Fluent 视觉语言、主题令牌和页面
权限不变的前提下，把横向 `TopBar` 改为左侧导航栏：

- **分组信息架构**：导航按“工作台 / 生产 / 设备 / 开发 / 系统”五组垂直排列，
  每组标题与平级图标入口直接展示，不再使用横向二级菜单。原有页面索引、权限能力
  以及 IO 调试、图像浏览、算法管理、配方切换、主题/语言和退出操作全部保留。
- **展开与收缩**：展开宽 216px，完整显示图标、文字、品牌名、当前配方与账号信息；
  收缩宽 64px，仅显示居中图标与分组分隔线，Logo、配方、主题、语言和退出均可继续
  操作，悬停或键盘聚焦时显示 ToolTip。切换按钮使用 `panelCollapse` /
  `panelExpand` 图标，选择持久化到 `Scripts/Setting.json` 的
  `ui.sidebarCollapsed`（`compact` / `expanded`）。
- **组件拆分**：新增 `NavigationSidebar` 负责分组、配方菜单、账号与底部工具；
  新增 `NavigationItem` 负责选中态、hover、焦点环、键盘回车/空格与读屏语义。
  `MainContent` 暴露 `currentPage`，使侧栏选中项与启动页、底栏诊断入口和页面切换
  双向同步；配方菜单继续保留 `topBarRecipeSwitcher` / `topBarRecipeMenu`
  对象名，兼容既有配方流程。
- **1280×800 密度校准**：导航行高 32px、分组标题 20px，并收紧底部区，使五个分组
  的 16 个入口在常规窗口内无需滚动即可全部显示；1080×680 最低窗口下导航区为
  独立滚动区域，固定底部账号/主题工具不被覆盖。

![左侧导航栏展开态](images/navigation-sidebar-expanded.png)

![左侧导航栏收缩态](images/navigation-sidebar-collapsed.png)

验证（短周期，未跑完整 `ctest`）：`appMachineVision` 与 `machinevisionTests`
增量构建通过；`PageNavigationTest` 通过（覆盖导航折叠、宽度 216↔64、状态持久化、
页面双向同步与配方对象兼容），`ApplicationRecipeFlowTest` 6 项通过；修改的
导航 QML `qmllint -I build` 无输出；`i18n-check` 978 条全翻译；
`git diff --check` 通过。1280×800 实际应用离屏截图确认展开态全部入口完整可见、
无裁切，收缩态仅显示图标且分组清晰。

## 92. FluentPy 设计语言全面 UI 改造（第 92 轮）

本轮研究了 Qt for Python 的 FluentPy（`XDDXMT/FluentPy` / `fluentpy-qt`，MIT）
及其官方演示和文档，把适合桌面工业软件的部分转译到现有 Qt 6 QML 设计系统，
不引入 Python 运行时，不新增算法，也不恢复已被否决的可视化流程编排。复杂组合、
分支、重试和异常仍由脚本承担；本轮完整保留现有页面索引、权限能力、
`objectName` 与业务绑定。

### 设计系统与共享组件

- **表面与强调色**：重做冷灰蓝 surface 阶梯（header / canvas / panel / surface /
  surfaceRaised / editor / table），浅色采用青绿 `#009FAA` 并压深主按钮到
  `#00838C` 保证白字对比度，深色采用亮青 `#29F1FF`；边框和 hover 层级统一为
  FluentPy 式低对比层次。
- **形状、字阶与节奏**：新增控件 5px、卡片 10px、弹窗 12px、横幅 14px 圆角，
  10–28px 字阶，以及 120 / 180 / 280ms 过渡时长；页面不再硬编码 8–11px 正文。
- **共享骨架**：新增并登记 `FluentCard`、`FluentPageHeader`、`FluentIconBadge`、
  `FluentScrollBar`；统一按钮、输入框、下拉框、复选框、开关、单选、数值框、
  滑块、标签页、菜单项、文本域、字段标签和提示条。输入焦点统一使用强调色下划线，
  滚动条统一为极细圆角滑块。
- **壳层与导航**：主内容改为 FluentPy 式左上圆角内嵌画布，底栏收进内容画布；
  左侧分组导航保留 216↔64 折叠、固定头尾/中段滚动、权限与配方行为，重做选中条、
  行高、分组留白和品牌区；折叠态使用图标 Tooltip，语言切换在展开/折叠两种状态下
  都保持可读。登录页改为左侧品牌极光面板 + 右侧聚焦表单卡片。

### 页面、弹窗与响应式检查

- **13 个页面统一改造**：运行看板、整机配方、数据查询、连接、相机、标定、运动、
  脚本、状态机、数据库、用户、诊断、全局变量全部切换为统一的页头、图标徽章、
  卡片分组、表单与操作层级；相机参数预设、图像浏览、批量图片、IO 调试、算法管理、
  脚本参数/帮助、控制动作、阵列扫描及状态机面板/弹窗同步改造。
- **脚本优先的工作台**：脚本页保持代码编辑器、控制台、变量、大纲、断点、
  运行记录为主线，不增加流程画布；默认宽度显示“文件 / 钩子 / 视觉工具 /
  大纲 / 断点 / 调试”文字，低于 1000px 时自动省去次要文字并保留区分度的
  图标与 Tooltip。
- **窄屏修正**：配方配置摘要在页面宽度低于 940px 时由双列改为纵向堆叠；
  标定点面板的保存/删除与拟合状态固定在底部，不再随长表单滚出视野；数据库页
  “保存并连接 / 断开”固定在滚动区下方；运行、相机、标定、脚本等复杂页在
  864×628 内容区检查无横向裁切。
- **渲染清理**：Canvas 字体改为带引号的 CSS family，消除实际应用日志中的
  `Context2D: The font families specified are invalid: PingFangSC`；共享数值框和
  文本域的焦点线边距改用 `Theme.controlRadius`，并移除两个无效 import。

### 截图

![FluentPy 风格组件画廊（深色）](images/fluentpy-gallery-dark.png)

![FluentPy 风格组件画廊（浅色）](images/fluentpy-gallery-light.png)

![浅色登录页](images/fluentpy-login-light.png)

![浅色运行看板](images/fluentpy-run-light.png)

![脚本工作台](images/fluentpy-script-workbench.png)

![状态机工作台](images/fluentpy-state-machine.png)

![平面标定页](images/fluentpy-calibration.png)

![折叠导航与浅色运行页](images/fluentpy-navigation-collapsed.png)

验证（短周期，未跑完整 `ctest`）：`appMachineVision` 与 `machinevisionTests`
增量构建通过；`QmlComponentsLoadTest` 4 项、`PageNavigationTest` 3 项、
`PagesLoadTest` 3 项、`RunPageTest` 10 项、`ScriptPageInputTest` 19 项、
`ApplicationRecipeFlowTest` 6 项全部通过。全量 `ui/qml` 经 `qmllint -I build`
检查，仅剩 `Main.qml` 读取上下文属性 `initialPageIndex` 的既有 unqualified 提示；
页面与组件除 `Theme.qml` / `FluentIcon.qml` 外无硬编码十六进制颜色，
无 8–11px 硬编码字号；`i18n-check` 978 条全翻译；`git diff --check` 无输出。
1280×800 深/浅色与 864×628 内容区离屏截图、折叠态和实际应用启动均完成目视检查，
Canvas 字体告警已消失。

## 93. 移除脚本模块与独立片段助手（第 93 轮）

为让复杂逻辑直接留在脚本文件内，移除了脚本页两套隐式复用入口：

- **移除脚本模块能力**：删除工具栏“模块”入口、`insertScriptInclude()`，以及脚本
  引擎的模块目录扫描和 `include()` / `includeScript()` 展开逻辑。脚本保持单文件
  执行，不再依赖外部脚本模块。
- **移除独立片段助手**：删除“片段”按钮、`ScriptSnippetDialog`、
  `ScriptSnippets.js`、对应翻译、测试和 `docs/script-modules.md`，同步更新脚本页
  与能力文档。
- **保留视觉工具台插码**：视觉工具台生成参数代码后仍可一键插回编辑器；全局生命周期
  钩子、断点也继续使用通用 `insertCodeSnippet()`，批量图片入口保持不变。本轮不新增
  算法，也不恢复可视化流程编排。

验证（短周期，未跑完整 `ctest`）：增量构建通过；`ScriptPageInputTest` 19 项、
`CameraLivePreviewTest` 9 项、`PagesLoadTest` 3 项全部通过。修改的 3 个 QML 文件
经 `qmllint -I build` 检查无输出；`i18n-check` 965 条全翻译；
`git diff --check` 通过。1050×748 脚本页离屏渲染与 1280×800 实际应用截图均确认
工具栏不再出现“片段”和“模块”，并已更新
`docs/images/fluentpy-script-workbench.png`。

## 94. 全站图标替换与语义校准（第 94 轮）

针对原有 Canvas 图标线条粗糙、语义不统一的问题，全站改用 Microsoft Fluent
System Icons 24px Regular（MIT，Copyright (c) 2020 Microsoft Corporation），
SVG 取自 FluentPy 仓库 `src/fluentpy/assets/icons/`，并将 24×24 viewBox 路径
内嵌到 `ui/qml/logic/IconCatalog.js`；在不新增算法、不恢复流程编排的前提下完成
全站图标升级。

- **统一渲染层**：`ui/qml/logic/IconCatalog.js` 收录 63 个 24×24 viewBox 矢量
  路径并记录来源图标名；`FluentIcon.qml` 由手绘 Canvas 改为 `QtQuick.Shapes` +
  `PathSvg`（`ShapePath` 填充）渲染，由调用方按 `Theme` 语义色着色，深浅主题与
  禁用态随令牌切换；保留原 `name` / `color` / `strokeWidth` 接口，其中
  `strokeWidth` 仅作兼容保留，线宽由 24px Regular 路径自身决定。
- **覆盖范围**：导航栏、页面标题徽章、工具栏、主/次/危险/轻量按钮、图标按钮、
  菜单项、弹窗关闭、提示条、图像缩放加减、状态与行内操作图标全部切换；运行看板
  部件移除与状态迁移删除两处文字“×”也换成矢量图标。页面名称、权限、对象名与
  现有布局不变。
- **语义校准**：新增 `algorithm`、`io`、`image`、`diagnostics`、`export`、
  `control`、`key`、`file`、`history`、`hook`、`visionTools`、`outline`、
  `breakpoint`、`debug`、`console`、`functions`、`clear` 等专用映射，替换原先
  复用 `settings`、`plc`、`folder`、`info`、`camera` 等含义不准的入口；图像浏览、
  相机预览、运行看板三处缩放控件不再使用“− / ＋”字体字符，统一改用 `minus` /
  `plus` 矢量图标。
- **配对检查**：核对全部 `iconName` 与 `FluentIcon.name` 调用，目录当前收录的
  63 个图标名中有 62 个已在界面中引用（`permissions` 暂未使用），所有引用均可在
  目录中解析，无空路径或漏配。

![浅色统一图标组件画廊](images/fluentpy-gallery-light.png)

验证（短周期，未跑完整 `ctest`）：`appMachineVision`、`uiShot`、
`machinevisionTests` 增量构建通过；`QmlComponentsLoadTest` 4 项、
`PagesLoadTest` 3 项、`PageNavigationTest` 3 项、`RunDashboardWidgetTest` 3 项、
`StateMachinePageTest` 14 项、`CameraLivePreviewTest` 9 项、
`ApplicationRecipeFlowTest` 6 项全部通过。修改的 QML 经 `qmllint -I build` 检查
无告警；`i18n-check` 965 条全翻译；`git diff --check` 通过。实际应用运行/连接/
运动/脚本/状态机/诊断/标定页深色截图、深/浅色运行看板与折叠导航，以及深/浅色
组件画廊与全部图标总览均完成目视检查，图标无裁切、深浅主题对比度正常。

## 95. 脚本片段库（第 95 轮）

在移除旧的隐式片段助手与脚本模块后，重新提供了显式的脚本片段工具：把一段独立
代码整理为有名称、分类和说明的片段，在全局脚本与任意图像脚本之间直接插入或复制，
不再依赖脚本模块或隐式包含。

- **深模块存储**：新增 `src/algorithms/script/ScriptSnippetStore`（注册到
  `cmake/Modules.cmake`），每个片段以独立 JSON 保存在 `<Scripts>/snippets/<id>.json`，
  使用 `QSaveFile` 原子写入；负责名称查重、非法 ID 拒绝、损坏文件跳过和按更新时间
  倒序排序。QML 只需 `snippets()` / `saveSnippet()` / `removeSnippet()` / `refresh()`。
- **三段式界面**：`ScriptSnippetLibraryDialog.qml` 负责搜索、选中、复制、插入、删除
  确认与错误映射；`ScriptSnippetListPanel.qml` 显示分类、行数和空库/无匹配状态；
  `ScriptSnippetDetailPanel.qml` 显示带语法高亮的只读代码预览与操作按钮；
  `ScriptSnippetEditorDialog.qml` 负责新建/编辑校验与错误提示。布局沿用 Fluent 2
  双栏弹窗：920×620 上限、左侧 246px 固定列表、右侧自适应预览，窄屏自动收缩并
  保留横向滚动条。
- **脚本页入口**：工具栏新增「片段库」按钮（`copy` 图标，运行中禁用），打开时传入
  当前选中文本，有选区时头部直接出现主按钮「保存所选」；插入时替换选区、在非文件
  开头补换行并自动聚焦编辑器。全局脚本页与 `AlgorithmDialog` 内的图像脚本共用同一
  入口，所有片段保存在同一目录，天然跨脚本复用。
- **可访问性与国际化**：列表行支持键盘回车/空格激活、选中态读屏描述，搜索框与
  代码预览带 `Accessible` 名称；新增文案全部进入 `Language.qml`（中英双语），
  页面不出现十六进制颜色。
- **测试**：新增 `ScriptSnippetStoreTest`（10 项）覆盖持久化、更新、冲突、非法 ID、
  损坏文件跳过与写入失败；`ScriptPageInputTest` 新增
  `savesInsertsCopiesAndRemovesSnippets`，验证“选中 → 保存 → 插入 → 编辑 → 复制 →
  删除”全链路，并确认旧的模块/隐式片段入口保持移除。

![脚本片段库](images/fluentpy-snippet-library.png)

验证：`appMachineVision`、`uiShot`、`machinevisionTests` 增量构建通过；
`ctest --test-dir build --output-on-failure` 5/5 全部通过，其中
`ScriptSnippetStoreTest` 10 项、`ScriptPageInputTest` 20 项、`PagesLoadTest` 3 项、
`QmlComponentsLoadTest` 4 项均通过。修改的 5 个 QML 文件经 `qmllint -I build`
检查无告警；`i18n-check` 1042 条全翻译；`git diff --check` 通过。1280×800
暗/亮/英文、864×628 窄屏与空库状态均完成离屏渲染目视检查，列表选中态、代码预览
滚动条、工具栏折叠与双语标签正常。

## 96. Magpie 侧栏壳层与 FluentPy 控件语义收口（第 96 轮）

本轮以 Magpie 的克制侧栏层次和 FluentPy 的控件语义为基准，收口壳层、按钮、卡片、
滚动条、焦点与页头的剩余视觉偏差；不改变页面索引、权限、业务绑定与现有交互链路。

- **主题令牌（`Theme.qml`）**：新增 `cardHover`、`navigationHover`、
  `navigationSelected`、`disabled`、`disabledSurface`、`scrollHandle`、
  `scrollTrack`、`scrollArrow` 语义令牌，并将 `cardRadius` 调整为 8px。
- **按钮（`FluentButton`）**：统一 `padding` 24px、图标与文字间距 8px、图标固定
  16px；空 `label` 不占可见文字空间；禁用主按钮使用 `disabledSurface` 底与
  `disabled` 内容色；焦点环仅在 `visualFocus && enabled` 时显示。
- **卡片（`FluentCard`）**：圆角统一使用 `Theme.cardRadius`；`interactive` 悬停态
  使用 `cardHover`；`accented` / `elevated` 使用轻量边框语义区分层级，不引入
  `MultiEffect`。
- **滚动条（`FluentScrollBar`）**：保持稳定 12px 控件厚度，常态手柄约 3px、悬停
  约 6px 并居中，最小手柄长度 48px；悬停轨道使用 `scrollTrack`，两端箭头使用
  `scrollArrow`，手柄基于 `scrollHandle` 形成透明度层次；同时支持纵向与横向方向。
  修正 `ScrollView` 内自定义滚动条未被自动定位的问题：通过 `ScrollView` 类型断言
  将 `x/y/width/height` 绑定到视口，与 Basic 样式一致；`Flickable` 继续沿用 Qt
  attached 滚动条的自动布局。
- **焦点语义**：Controls 派生的 `CheckBox` / `Switch` / `RadioButton` /
  `TabButton` / `MenuItem` / `Slider` 以及 `Button` 的焦点环统一基于 `visualFocus`，
  避免鼠标点击出现键盘焦点环；纯 `Item` 的 `NavigationItem` 不支持 `visualFocus`，
  保留 `activeFocus` 并移除点击时的 `forceActiveFocus()`。
- **导航项（`NavigationItem`）**：行高 36px，左侧指示条为 3×16px、1.5px 圆角；
  选中/悬停背景改用 `navigationSelected` / `navigationHover` 中性填充，图标与文字
  使用 `textPrimary` / `textSecondary`，不再使用强调色。
- **侧栏（`NavigationSidebar`）**：采用 Magpie 式顶部行——折叠按钮在左，`MV`
  徽章与 `MachineVision` 品牌在右，折叠宽度严格 64px、展开宽度 216px；底部新增
  生产数据/数据库状态行，复用 `Language` 既有 key：`生产数据未启用` /
  `生产数据关闭` / `待写入` / `数据库已连接` / `数据库连接中` / `数据库离线`，
  折叠时仅显示状态圆点与 Tooltip；`Main.qml` 向侧栏注入 `productionStore`。
- **页面页头（`FluentPageHeader`）**：新增 `section` 属性，在标题上方显示
  `section / title` 小号面包屑；16 个页面按“工作台 / 生产 / 设备 / 开发 / 系统”
  配置所属分区（1 / 2 / 6 / 3 / 4 个页面）；脚本、状态机、诊断、插件管理四个固定
  页头容器高度各增加 18px。
- **截图与验证**：刷新 `docs/images/fluentpy-gallery-dark.png` 与
  `docs/images/fluentpy-gallery-light.png`；新增开发预览
  `tools/ui-gallery/SidebarPreview.qml`，并排对照展开/折叠侧栏与深浅主题。

验证：`cmake --build build --target appMachineVision uiShot machinevisionTests -j4`
通过；`ctest --test-dir build --output-on-failure` 5/5 全部通过（`machinevision_tests`
66 个套件全绿；`FocusVisualTest` 按键盘焦点语义改用 `Qt::TabFocusReason` 后 4 项
通过）；`qmllint -I build` 对第 96 轮组件与 16 个页面无告警（仅保留 `Main.qml` 原有
`initialPageIndex` unqualified access）；`python3 tools/i18n-check.py .` 1042 条全翻译；
`git diff --check` 通过。离屏渲染复核 `DiagnosticsPage`、`PluginManagementPage`、
`ScriptPage`、`ImageBrowserPage` 与深/浅色 `SidebarPreview`，`ScrollView` 滚动条贴右、
`Flickable` 探针几何为 12×200 @288,0，无坐标错位或运行时错误。

## 97. 缺陷巡检与修复（第 97 轮）

本轮只修缺陷，不新增功能。检查口径覆盖构建/全量测试、Qt 官方 QML/C++ lint、
协议与算法层代码审查、离屏渲染和并发工具验证；对既有未提交改动不做回滚或提交。

### 已修复

- **标定回退模型类型失真**：`CalibrationManager::fitForMode()` 在单应/相似模型
  拟合失败后回退仿射成功，却仍返回原来的 `modelType`。现在回退成功时同步改为
  `affine`；新增 `fallsBackToAffineModelType`，用“前三点共线 + 第四点离线”的
  退化数据复现并锁定该路径。
- **状态机路由尺寸与节点漂移**：`StateGraphRouting.js` 的节点宽高从 184×82
  修正为与 `StateNode.qml` 一致的 196×90；`StateMachinePage.snapStatePosition()`
  的对齐参考线改为从路由常量推导，避免 92/41 再次漂移。`StateGraphCanvas` 对
  同一行水平迁移的标签按节点间隙居中，长标签放不下时移到节点上方，修复
  `cycleStart` 被“运行”节点裁切的问题。刷新
  `docs/images/state-machine-routing.png`，端点现在贴合节点左右边缘。
- **Canvas 主题切换不重绘**：`ResultTrendChart`、`ArrayScanDialog` 的连线画布、
  `ScriptParameterDialog` 的形状画布均补上 `Theme.darkMode` 变化监听并
  `requestPaint()`；此前切换深浅主题后画布会保留上一套网格/线条颜色。
- **MQTT 入站 QoS 1/2 协议处理**：`MqttConnection` 现在从 fixed header 解析
  QoS 位和 packet id；QoS 1 回 `PUBACK`，QoS 2 回 `PUBREC`，收到 `PUBREL`
  回 `PUBCOMP`，重复 QoS 2 `PUBLISH` 只重发 `PUBREC` 而不重复投递；QoS 3
  视为非法并断开。新增 `mqttAcknowledgesQoS1AndQoS2Publishes`，覆盖 QoS 1、
  QoS 2、重复包和 payload 偏移。
- **脚本页行号栏 O(n²) 重算**：`ScriptPage` 在 `onTextChanged` 时一次性维护行缓存，
  `lineHasBreakpoint()` 改为直接读缓存；`scriptLines()` 仍返回副本，保持
  breakpoint 增删逻辑的原有语义。扩展 `listsAndClearsBreakpoints` 验证编辑后
  缓存失效与行号判断。
- **uiShot 并发临时文件冲突**：包装 QML 临时文件从固定的
  `/tmp/uishot-wrapper.qml` 改为带进程 PID 的唯一文件名；三个不同页面并发
  截图均输出正确尺寸与内容。
- **脚本 HTTP/编码错误处理**：`ScriptApi::httpRequest()` 先读取
  `QNetworkReply::error()` 再 `readAll()`，并在不忽略证书校验的前提下显式
  汇总 `sslErrors` 文案；`imageToBase64()` 检查 `QBuffer::open()` 返回值。
- **本轮新增 QML 类型回归**：`ScriptPage` 的行缓存改成 `list<string>`，
  `StateGraphCanvas` 新增的标签几何局部变量改成 `const`；两个文件的
  `qmllint -I build` 均无输出，`ui/qml` 全量仅保留 `Main.qml` 原有
  `initialPageIndex` 未限定访问告警。

### 核验为误报或有意设计

- Qt 6.10 的 `QString::arg(a, b[, c])` 是字符串可变参数重载，Hik 相机、
  插件枚举和运动连接键的三处 `ERR-6` 是 lint 脚本误报，未改写代码。
- `AuthManager` 的 `LCY-5 m_users` 是用户列表，不是无界登录尝试缓存；
  `HttpConnection` 的 `ERR-9` 是头文件前向声明导致的 lint 误报，源文件已有
  `sslErrors` 处理。
- 标定 `image.findBlobs()` 与通用脚本 `findBlobs()` 的 invert 方向不同：
  前者按标定页“亮底黑点”约定，后者按 OpenCV/`thresholdImage` 的亮前景约定；
  两者各有既有文档与测试，保持不改，避免破坏用户脚本。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4`
  通过。
- 受影响套件：`CalibrationManagerTest` 15 项、`StateMachinePageTest` 14 项、
  `ScriptPageInputTest` 20 项、`IndustrialConnectionTest` 8 项全部通过。
- `ctest --test-dir build --output-on-failure` 最终复验 5/5 通过（95.73s）；
  `python3 tools/i18n-check.py .` 1042 条全翻译。
- 修改的 7 个 QML/JS 文件经 `qmllint -I build` 无告警；C++ lint 由 455 条降至
  451 条，`ERR-1`/`ERR-3` 已清零，`ScriptApi` 的 `ERR-9` 已消除。
- 离屏渲染复核状态机深浅主题、趋势图主题切换、圆卡尺参数弹窗主题切换；
  并发运行 `LoginPage`、`DataQueryPage`、`DesignGallery` 截图均成功。
  `git diff --check` 通过。

## 98. UI/UX 评估与 Fluent 动效体系（第 98 轮）

本轮以 UI/UX 工程师视角对全应用做系统评估，并把「动效」从零散的
`Easing.*` 硬写，收敛成一套 Fluent 2 令牌驱动的体系。只优化观感与手感，
不新增业务功能。

### 评估发现的缺陷

1. **动效体系不成体系**：`Theme` 没有缓动曲线令牌，全库 33 处
   `Easing.*` 各自硬写；`FluentMenuItem` / `FluentTabButton` /
   `FluentActionButton` 的 hover 是瞬时跳变，没有任何过渡。
2. **缺少抬升层次**：`Theme.shadow` / `shadowSoft` 定义了却零使用，
   浮层与页面卡片在视觉上完全同级。
3. **弹窗过渡不统一**：7 个 Popup 里 5 个只有 opacity 过渡，
   `BatchImageDialog` 与 `ControlActionsDialog` 完全没有动效。
4. **没有 reduced-motion 开关**：动效无法关闭。
5. **空状态是裸灰文字**：列表为空时用户看不到下一步该做什么。

### 动效基础层

`ui/qml/Theme.qml` 补齐 Fluent 2 动效令牌：

- 时长改为 Fluent 标准 **fast 150 / normal 250 / slow 350**。
- 缓动令牌：`easingStandard`（`Easing.BezierSpline` + 曲线点数组
  `[0.33, 0, 0.67, 1]`）、`easingEnter`（OutCubic）、
  `easingExit`（InCubic）、`easingEmphasized`（OutQuint）、
  `easingPulse`（InOutSine）。
- 动效开关：`motionScale` / `setMotionScale()` /
  `motionFast|Normal|Slow` / `motionEnabled`，持久化到 `ui.motionScale`。
  关闭时时长倍率归零（变为瞬时切换而非放慢，放慢反而显得卡顿）。
- 抬升层级：新增 `shadowStrong` 与 `elevationCard/Flyout/Overlay`。

全库收敛：62 处 `easing.type: Easing.*` 换成令牌，107 处
`Theme.duration*` 换成 `Theme.motion*`，所有裸 `duration: <数字>` 归入档位。
循环类动效（BottomBar 呼吸、RunDashboardWidget 脉冲、ImageWindow 闪烁）
统一用 `Theme.easingPulse` + `Theme.motionPulseCycle`，保证无缝往复。

### 新增组件

| 组件 | 作用 |
| --- | --- |
| `FluentPopupTransition` | 统一浮层过渡（淡入 + 上浮 + 轻微放大） |
| `FluentElevation` | 已停用（no-op）；浮层改用 1px 语义边框、surface 色阶与模态遮罩分层 |
| `FluentEmptyState` | 图标徽章 + 主文案 + 引导说明 |
| `MotionToggle` / `ThemeToggle` | 已移除；主题、语言与动效入口统一收口到 `SettingsDialog` |

### 控件动效补齐

`FluentMenuItem`（hover 文字/图标变色 + 字重过渡）、`FluentTabButton`
（指示条 opacity 过渡）、`FluentCheckBox`（勾选标记 scale 0.4→1）、
`FluentRadioButton`（内点 scale 0.2→1）、`FluentSlider`（手柄 x 用
`easingStandard` 跟随）、`FluentCard`（hover 抬升 1.01）、`NavigationItem`
（选中条 opacity 过渡）、`NavigationSidebar`（折叠宽度动画）、
`MainContent.changeIndex`（按方向做空间一致性位移：forward +10 /
backward −10）。

20 处 Popup 全部接入 `FluentPopupTransition`，`target` 分别绑定到正确的
弹窗 id。诊断页 3 处（插件/相机/连接）与状态机画布 1 处空状态改用
`FluentEmptyState`。

### 关键技术结论：Qt 6.10 的 Popup 动效限制

本轮在 Qt 6.10.3 上实测出一组必须遵守的约束，直接决定了
`FluentPopupTransition` 的实现方式：

1. **`Easing.BezierSpline` 不能写成对象形式**
   （`Easing.BezierSpline { ... }`）——会让引擎段错误（exit 139）。
   必须用 `easing.type: Easing.BezierSpline` +
   `easing.bezierCurve: [x1,y1,x2,y2]` 数组形式。
   本机 easing 组只有 `type/amplitude/overshoot/period/bezierCurve`，
   没有 `curveX1/curveY1/curveX2/curveY2`。
2. **`Transform` 不是 QML 类型名**，要写 `property var t: Translate { ... }`。
3. **Popup 没有 `transform` 属性**。查 `qquickpopup_p.h` 确认可动画属性只有
   `x/y/z/opacity/scale/transformOrigin`。
4. **用 `anchors.centerIn` 定位的 Popup 会忽略对 `Popup.y` 的动画**，
   所以「动画 Popup.y 上浮」这条路对模态弹窗根本不成立。
5. **`y:` 定位的 Popup 在 `aboutToShow` 时定位尚未应用**，
   此时取到的 `y` 是 0，动画终点会算错（实测从 12 动画回 0，而非 54）。
6. **同一个 `QQuickTransform` 实例只能绑定一个 item**——
   背景与内容共用一个实例会导致其中一层没有真正位移，必须用两个实例。

**最终实现**：给弹窗的 `background` 与 `contentItem` 各挂一个独立的
`Translate`，由 `FluentPopupTransition.rise` 统一驱动，两者位移完全同步，
背景与内容不会错位，也不受 Popup 定位方式影响。

实测验证（离屏，弹窗 100×100 居中于 200×200，rise 20）：
`bg.mapToItem(null,0,0).y` 与 `inner.mapToItem(null,0,0).y` 全程相等
（67.5 → 65.0 → 62.5 → … → 0），确认两层同步上浮。

### 浮层层次方案（`FluentElevation` 已停用）

`FluentElevation` 最初用 `MultiEffect` 做投影，但在 `uiShot` 的软件渲染
后端（`QSGRendererInterface::Software`）下完全不渲染——离屏截图与低端
GPU 上会丢失层次。改为 **5 层递进描边**（alpha `0.34 × (1 − spread × 0.75)`）
模拟柔和投影，渲染后端无关。该方案在大尺寸模态窗上会露出多圈灰色环带，
因此在第 114 轮停用；组件保留为不绘制的兼容层，所有浮层统一改用
1px 语义边框、surface 色阶和模态遮罩建立层次。

### 截图刷新

- 重新渲染 `docs/images/fluentpy-*.png`（画廊深浅色、登录、运行看板深浅色、
  脚本工作台、状态机、标定、数据库、折叠导航）与
  `docs/images/navigation-sidebar-{expanded,collapsed}.png`。
- 新增开发预览 `tools/ui-gallery/AppShellPreview.qml`：`Main.qml` 需要
  `main.cpp` 注入的 `initialPageIndex` 才能跳过登录，`uiShot` 不提供该
  context property；该预览复用同一套 `NavigationSidebar` + `RunPage` 外壳，
  根节点为 Item 以便 `uiShot` 套窗口后 `--light` 仍生效。
- 脚本工作台截图通过临时 `MACHINEVISION_BASE_DIR` 里的
  `Scripts/global.js`（内容取自 `examples/simple-inspect/script.js`）展示
  带代码的真实编辑态；截图后该临时目录不进入仓库。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4` 通过。
- `ctest --test-dir build --output-on-failure` **5/5 通过**（95.23s）。
- 17 个页面离屏渲染全部成功，日志零 QML 警告。
- `python3 tools/i18n-check.py .` → 1050 条全翻译。
- `qmllint -I build` 对 `ui/qml` 全量仅保留 `Main.qml` 一处既有
  `unqualified` 告警（本轮新组件零告警）。
- `git diff --check` 通过。

## 99. 参考稿 UI 与操作逻辑全面对齐（第 99 轮）

继续对照 Open Design 参考稿 `index.html`，在**不改脚本编辑界面**的前提下，
把参考稿的信息密度、分区方式与操作动线应用到其余 15 个页面。软件已有但
参考稿未展示的功能全部保留，未删减任何业务入口、信号连接或测试接口。

### 参考稿学习要点

- **页头收紧**：新增 `FluentPageHeader`（30px 图标徽章 + 19px 标题 +
  副标题 + 右侧动作组），替换各页旧的大标题与顶部配置卡。
- **面板与分区**：新增 `FluentPanelHeader`（标题 + 右侧计数/操作）、
  `FluentDetailSection`（大写分组标题 + 可选标签 + 分隔线）、
  `FluentListItem`（选中强调条 + 状态形状 + 两行信息）、
  `FluentFormFooter`（底部状态文字 + 操作组），对应参考稿的
  `.panel` / `.listitem` / 详情分区。
- **指标与状态**：`FluentStatStrip` 页首统计条（等宽数值）、
  `FluentStatusPill` 状态胶囊、`FluentTag` 紧凑标签、
  `FluentEmptyState` 空状态（图标 + 标题 + 引导 + 可选动作）。
- **工作台布局**：单栏表单改为「左侧列表 + 右侧详情」或三栏工作台，
  操作贴近上下文，长表单的操作条固定在底部。

### 页面改造

- **运行看板**：页头 + 指标条 + 双图像窗口 + 右侧控制/状态机/运行数据；
  保留布局编辑、图像专注、快捷键与 F5/Shift+F5 启停。
- **状态机**：页头 + 紧凑工具栏 + 画布与属性面板；保留节点/连线编辑、
  事件调试、IO 映射、校验、版本管理与运行控制。
- **相机工作台**：三栏（相机列表 / 预览与采集参数 / 参数预设）；保留
  连续预览、缩放平移、曝光/增益/帧率、ROI 与预设应用/放弃。
- **整机配方 / 连接**：列表 + 详情布局，空状态提供引导动作；保留配方
  创建/应用/对比/快照，以及全部连接类型与配置项。
- **插件管理**：统一相机与算法插件的列表/详情工作台，保留添加、移除、
  重载、插件目录与运行中保护。
- **用户与审计 / 全局变量**：重构页头、列表/详情与底部操作条；保留账号
  管理、权限校验、审计导出、变量编辑与保存。
- **生产数据库 / 生产数据查询**：连接配置 + 右侧状态/表清单；查询页用
  页首指标条、筛选条与结果标签页组织，保留分页、排序与时间过滤。
- **诊断 / IO 调试 / 图像浏览 / 运动控制**：统一页头、面板标题与空状态；
  保留全部只读诊断项、IO 读写、图像离线复测、轴参数与点位库。
- **平面标定**：三栏工作台（标定配置 / 图像与标定点 / 标定结果），页头
  含模式分段按钮与状态胶囊，中间保留源图/目标图与四步流程条，右侧包含
  拟合指标、点位表、特征脚本与保存/删除；三种标定模式、轴映射/取反/
  预映射、图片目录、图上取点、脚本提取、载入与删除确认全部保留。

### 交互与细节

- 空状态可操作：无权限账号不再提示不存在的“新增用户”按钮，改为说明
  当前账号权限。
- 长表单（数据库、标定、全局变量、用户等）底部操作条固定，状态与动作
  同屏可见。
- 页面颜色全部使用 `Theme.*` 语义令牌；`ui/qml/Language.qml` 补齐至
  1178 条中英文翻译。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4` 通过。
- `ctest --test-dir build --output-on-failure` **5/5 通过**（93.01s）。
- `qmllint -I build ui/qml/pages/CalibrationPage.qml ui/qml/Language.qml` 无告警。
- 本轮 15 个页面离屏渲染 1280x820 全部成功，无 QML 警告（仅 `uiShot`
  既有的 `Sans Serif` 字体别名提示）。
- `python3 tools/i18n-check.py .` → 1178 条全翻译；`git diff --check` 通过。
- 刷新文档截图：`docs/images/fluentpy-calibration.png`、
  `fluentpy-database.png`、`fluentpy-state-machine.png`、
  `fluentpy-run-dark.png`、`fluentpy-run-light.png`。

## 100. 脚本编辑页三栏工作台同步（第 100 轮）

对照 Open Design 参考稿 `index.html` 的脚本页，将 `ui/qml/pages/ScriptPage.qml`
从「工具栏 + 编辑器 + 底部控制台」重构为三栏工作台；参考稿没有的既有能力
全部保留，仅调整入口位置与信息层级。

### 界面与操作逻辑对齐

- **页头**：`FluentPageHeader` 图标徽章 + 标题 + 动态副标题（脚本类型、文件名、
  保存状态、JavaScript 引擎、上次运行耗时），右侧依次为引擎状态胶囊、分隔线、
  保存、停止、历史、运行；窗口脚本模式追加关闭按钮。宽度低于 900px 时保存 /
  停止 / 历史自动收为图标 + Tooltip，低于 700px 时省略状态胶囊文字，保证
  `AlgorithmDialog` 820px 窗口脚本模式不挤压页头。
- **左栏「文件」**（192–228px）：脚本节点（文件名 + 类型 + 保存状态）、片段库
  入口、全局模式生命周期钩子列表 / 窗口模式视觉工具台与批量图片入口、最近
  4 个脚本历史版本；底部固定 `FluentFormFooter` 显示保存状态与语法检查。
- **中栏编辑器**（自适应最小 280px）：顶部页签栏显示当前文件名、未保存标记、
  光标位置与函数名，以及查找、大纲、断点、调试入口；查找替换条保留大小写、
  上一个 / 下一个、替换与全部替换；编辑器保留行号侧栏、断点圆点、错误行高亮、
  参数助手点击弹窗与语法高亮。
- **右栏「参数与输出」**（268–304px）：变量摘要（最多 4 项，点击查看完整值，
  「全部变量」打开变量抽屉）、最近一次运行记录（判定、总耗时、功能耗时、
  调用次数）、输出区（状态标签、定位错误、清空、收起输出）。运行记录按钮在
  栏宽不足时仅显示图标。
- **历史与记录浮层**：新增脚本历史模态弹窗（最多保留 20 份、空状态引导、
  清除历史）；运行记录弹窗改为定位在右栏「运行记录」按钮下方。

### 保留的既有功能

脚本保存 / 载入 / 语法检查 / 运行 / 停止、未保存关闭确认、Ctrl+S / Ctrl+F /
Ctrl+H / F5 / Shift+F5 / F6 / F7 / Escape 快捷键、查找替换、函数大纲与断点、
变量检查抽屉与完整值复制、脚本历史版本、运行记录与逐 API 耗时剖面、片段库
增删改与插码、生命周期钩子插入、视觉工具台、批量图片、参数辅助、帮助弹窗与
关闭确认。测试所需的 `objectName` 接口全部保留，未恢复已移除的脚本模块和旧
片段弹窗入口。

### 细节修正

- 修复右栏变量摘要与变量抽屉之间 `variableRow` 重复 id。
- 代码编辑区增加 8px 上下内边距，行号栏同步偏移并保持逐行对齐，解决首行字形
  顶部被页签栏裁切的问题。
- 输出区改用无语法高亮的只读 `TextArea`，日志不再被当作 JavaScript 着色；
  自动滚动改读 `consoleScroll.contentItem.contentY` 与 `consoleScroll.contentHeight`，
  消除运行时 `contentY` 不存在的告警，并验证长日志自动停在最后一行。
- 右栏「功能耗时」使用无单位紧凑摘要（`capture 96 · judgment 44 · +1`），完整
  耗时通过 Tooltip 查看，避免 304px 栏宽下尾部被省略。
- 左栏底部状态缩短为「已保存 / 未保存」，不再被语法检查按钮挤成省略号；
  片段库分组下的入口改为「管理片段库」，避免与分组标题重复。
- `AlgorithmDialog.qml` 的脚本容器底色改为 `Theme.canvas`，窗口脚本模式保持与
  主页面一致的三栏卡片层次；`ScriptConsolePreview.qml` 与
  `ScriptRunHistoryPreview.qml` 同步补上窗口底色，离屏截图页头不再透出白底。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4` 通过。
- `./build/machinevisionTests ScriptPageInputTest` **20/20 通过**。
- `ctest --test-dir build --output-on-failure` **5/5 通过**（91.29s）。
- `qmllint -I build ui/qml/pages/ScriptPage.qml ui/qml/Language.qml` 无告警。
- `python3 tools/i18n-check.py .` → 1197 条全翻译；`git diff --check` 通过。
- 离屏截图检查：1440×900 深 / 浅色、1080×680 最小主窗口、820×680 窗口脚本
  模式、查找替换展开、脚本历史弹窗、运行记录弹窗、变量抽屉与 40 行长日志；
  刷新 `docs/images/fluentpy-script-workbench.png`。

## 101. 参考稿细部收口与 300px 右栏适配（第 101 轮）

在 99 / 100 轮全站结构对齐的基础上，继续按 Open Design 参考稿 `index.html`
收口登录、图像浏览、相机、配方、运动与状态机等页面的剩余差异，并修复
300px 右栏的内容横向溢出。标定页仅被动继承主题令牌，未改动结构；所有
既有业务能力与测试接口均保留。

### 页面重构与对齐

- **登录页**：改为参考稿 384px 居中卡片（MV 徽章 + 标题 + 副标题、右上语言 /
  主题切换），统一暗色 Mission Control 令牌与 180ms 入场动效；保留首次改密
  流程、返回登录（`AuthManager.logout()`）、错误提示与全部测试 `objectName`。
- **图像浏览**：改为「左 224px 双列缩略图 + 中预览 + 底部信息 / 离线复测条」；
  保留上一张 / 下一张、打开目录、缩放与适应、离线单工具 / 窗口脚本复测、
  故障包导出与临时图像目录切换。
- **相机工作台**：去掉旧的左侧相机列，中栏改为「顶部工具条（相机下发选择、
  连接状态、断开 / 连接、连续预览、采集预览）+ 大预览」，右栏 300px 三卡
  （相机列表 / 采集参数 / 参数预设）；保留全部采集字段、ROI、触发源、超时、
  预设保存 / 载入 / 删除与放弃未应用修改。
- **配方页**：页头动作在 1280 宽下显示文字按钮（紧凑阈值 1200→960），列表
  底部存储目录加「存储目录：」前缀并中段省略。
- **运动控制**：轴列表 210–230px（默认 222px）、点位库固定 300px，与参考稿
  三栏比例一致；保留轴参数、Modbus 寄存器映射、批量偏移与轴增删。
- **状态机**：画布背景改为 24px 点阵；右栏 300px。修复 300px 下「寄存器写入」
  行（地址 / 值 / 加入动作）最小宽度 295px 导致整栏内容横向溢出的问题：
  寄存器表单改为两行网格 + 通栏按钮，字段标签 80→68px，「状态超时(ms)」
  改为上下堆叠，右栏字段、代码预览与滚动条均完整可见。
- **全局细节**：侧栏展开 170px / 折叠 64px，底部主题 / 语言 / 动效按钮图标化
  三列排布；数据查询表头 30px / 行高 28px；加载遮罩改为深空底 360px 卡片与
  琥珀进度；`Language.qml` 补齐 16 条新文案（总计 1200 条）。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4` 通过。
- `ctest --test-dir build --output-on-failure` **5/5 通过**（107.05s）。
- `qmllint -I build`（本轮改动的 14 个 QML 文件）无告警。
- `python3 tools/i18n-check.py .` → 1200 条全翻译；`git diff --check` 通过。
- 1280×800 离屏渲染复核：深色 16 页全部通过，浅色登录 / 相机 / 配方 / 运动 /
  脚本 / 诊断抽查通过；状态机右栏溢出前后对比截图确认修复。

## 102. 工业控制室风格全站改造（第 102 轮）

按「工业 / 高信息密度」方向重做视觉语言：石墨底 + 安全橙交互 + 青色遥测、
1px 细线分格、1–2px 硬边、等宽数字读数；浅色模式用暖纸中性色 + 深橙强调，
保持同一套角色语义。所有页面仍只用 `Theme.*` 令牌，业务逻辑、`objectName`
与测试接口保持不变。

### 令牌与共享组件

- `ui/qml/Theme.qml`：重铸深 / 浅两套令牌（canvas、panel、layer、input、
  border、line、textPrimary/Muted、accent/data/success/warning/danger、
  radius 1–2px、字体阶梯 11–24px），深色强调色 `#ff6b1a` 上使用深色文字，
  浅色强调色加深到 `#c4470b` 保证白字 AA。
- 共享组件重铸：`FluentButton`、`FluentCard`、`FluentPageHeader`、
  `FluentPanelHeader`、`FluentStatStrip`、`FluentStatusPill`、`FluentTag`、
  `FluentInfoBar`、`NavigationSidebar`、`NavigationItem`、`BottomBar`、
  `FluentEmptyState`、`FluentListItem`、`FluentDetailSection`、`FluentIcon`
  等；`tools/ui-gallery/DesignGallery.qml` 文案改为「工业控制台组件画廊」。
- 新增 `ui/qml/components/TechnicalGrid.qml`（蓝图网格 + 准星 + 角标 + 标尺，
  纯静态 Repeater），已登记到 `cmake/Application.cmake` 的 `QML_FILES`。
- 修正嵌套布局默认行为：`RowLayout/ColumnLayout` 子项默认
  `Layout.fillHeight: true`，会让面板标题 / 详情分区在剩余空间里漂浮；
  `FluentPanelHeader`、`FluentDetailSection`、`FluentPageHeader`、
  `FluentEmptyState` 显式声明 `Layout.fillHeight: false`，页面需要撑满时仍可
  在外层覆盖为 `true`。`FluentPanelHeader` 的空 `actionRow` 不再占用弹性
  宽度，`meta` 计数靠右对齐（诊断 / IO 调试 / 标定等 8 页生效）。
- `FluentEmptyState` 的动作改为橙色链接式命令（`accent` 文字 + 右向 chevron
  + 1px 下划线，hover / press / 键盘焦点均有反馈），不再像静态粗体字；
  页面只保留一个主 CTA。
- `FluentIcon` 的 `Shape` 图标加 `layer.enabled: true`，修复图标在
  `Flickable/ScrollView` 裁剪边界越界绘制的问题（SpinBox 箭头不再漏到卡片外）。
- `FluentListItem` 新增可选 `trailingIconName` / `trailingIconRotation`，用于
  脚本页「插入钩子（+）」与「进入（›）」等动作语义，替代原先像单选按钮的
  空心圆点。

### 页面改造

- **登录页**：左侧蓝图仪表面板（`TechnicalGrid` + 等宽 `MachineVision` 字标 +
  OPTICAL AXIS / RETICLE 准星 + VISION/MOTION/PLC/SCRIPT 四通道），右侧
  448px 认证卡（橙色顶条、`AUTH // 01` 铭牌、PBKDF2 脚注），保留首次改密、
  返回登录与全部测试 `objectName`。
- **运行看板**：五个实时指标移入独立 `FluentStatStrip`；`ImageWindow` 空视口
  使用 `TechnicalGrid`（帧号、无信号、等待图像输入），有图即隐藏；右栏控制卡
  / 状态机 / 结果流层级收紧；`ArrayScanResultWidget` 加密并自适应 1080×680。
- **状态机**：`StateGraphCanvas` 增加自动适配（`minFitScale: 0.58`）与选中节点
  自动平移，缩放时补偿线宽与标签字号，空态移出缩放面；检查器宽度响应式
  （<1040px 时 272px），代码预览按 token 换行并补底部留白，1280 / 1080 下
  节点、连线与检查器不再裁切。
- **数据查询**：状态药丸、副标题、统计、分页、SPC 与空态均由生产库
  `enabled / connected / connecting / pending` 推导；未启用显示中性「未启用」、
  统计显示 `—`、禁用查询与分页，空态说明如何在数据库页启用，不再出现
  「绿色数据就绪 + 重试查询」的矛盾状态；连接中 / 断开 / 出错 / 已连接无数据
  分别有独立图标与文案。
- **空列表页**：配方、连接、用户（含审计记录）列表为空时 `ListView` 让出高度，
  空态在整块面板居中；用户页详情表单收敛到 560px 并与保存条对齐；插件管理
  只保留页头一个「添加插件」主 CTA，两侧空态改为纯引导；全局变量去掉重复的
  「点击右上角」指引；图像浏览「不写回配方」标签改为中性灰。
- **运动控制**：位置与比例区改为标签在上、控件在下的响应式网格
  （宽度 <470px 两列、否则四列），1080×680 下「字序 = 高字在前」不再省略，
  滚动内容补底部留白。
- **数据库**：服务器区改为两列表单（主机/端口、数据库/SSL 模式、用户名/密码），
  设备标识区两列（设备名称/工位名称），页脚固定在滚动区之外；1080×680 下
  全部字段与按钮完整可见，1280 下不再出现单字段占满整行。
- **IO 调试**：输入动作明确为「强制 ON / 强制 OFF」；输出空态在剩余区域居中，
  Modbus 原始读写区沉到卡片底部。
- **脚本**：生命周期钩子与工具行改用 `+` / `›` 尾图标；右栏标题改为
  「最近一次运行」，与页头「运行记录」按钮区分；输出收起改用 `chevronDown`；
  输出控制台在空间富余时填满右栏剩余高度，小屏仍可滚动。
- **标定**：去掉目录按钮下重复的「未选择目录」小字；压缩右侧空态与特征脚本区
  高度，1280×820 下「标定方案」的命名 / 载入 / 保存完整可见，1080×680 可滚动
  到达全部内容。
- **诊断**：离线相机 / 连接的状态点由 `warning` 改为中性 `neutral`，与连接页
  `idle` 语义一致；面板计数右对齐。
- **浅色外壳确认**：审计预览 `PageShell.qml` 的 `import ".../ui/qml"` 目录导入
  会按文件再实例化一份 `Theme` 单例，导致 `--light` 下侧栏与顶栏发黑；正式
  `Main.qml` 只导入 `components` / `pages`，无此问题。预览脚本已改用
  `Loader` 加载 `MainContent.qml`。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4` 通过。
- `ctest --test-dir build --output-on-failure` **5/5 通过**（92.55s，含 56 个套件）。
- `qmllint -I build`（94 个改动 QML 文件）：**0 错误**，剩余 3 条既有警告
  （`Main.qml` 未限定访问、`SidebarPreview.qml` 预览 id）；本轮新增代码的
  TechnicalGrid / ArrayScanResultWidget / LoginPage 警告已清零。
- `python3 tools/i18n-check.py .` → 1217 条全翻译；`git diff --check` 通过；
  `Theme.qml` 之外无十六进制颜色字面量。
- 离屏复核 1280×820 与 1080×680：登录、运行、画廊（深 / 浅）、状态机（含英文）、
  数据查询（含启用后 mock 数据）、脚本、标定、IO 调试、诊断、数据库、运动、
  配方、连接、用户、插件管理、全局变量、图像浏览；浅色外壳按真实主题渲染通过。

### 遗留

- **连接页数据源不一致**：`ConnectionPage` 只读取 `connDir` 下的 JSON 文件，
  而 `MainContent.initializeDefaults()` 在内存创建默认 `modbus1` / `serial1`，
  导致连接页显示 0 条而诊断页与 IO 调试显示 2 条。修复需要产品决策
  （把默认连接落盘，或将运行时连接合并进列表），本轮未改动行为。
- **相机页小屏**：1080×680 下「采集参数」卡需要滚动才能看到 ROI / 触发源 /
  超时（滚动条可用），如需一屏显示需进一步压缩字段行高或改为三列。

![工业风登录页](images/industrial-login-dark.png)

![工业风运行看板](images/industrial-run-dark.png)

![工业控制台组件画廊（深色）](images/industrial-gallery-dark.png)

![工业控制台组件画廊（浅色）](images/industrial-gallery-light.png)

![状态机工作台](images/industrial-state-machine.png)

![生产数据查询未启用状态](images/industrial-data-query.png)

![脚本工作台](images/industrial-script.png)

![平面标定页](images/industrial-calibration.png)

![浅色主题外壳](images/industrial-shell-light.png)

## 103. 输入框宽度阶梯：短内容不再拉满整行（第 103 轮）

本轮解决一个反复出现、但单看每页都不够显眼的问题：**输入内容很短，单行输入框
却被 `Layout.fillWidth` 拉到整行或半屏宽**。最典型的反例是“端口 9000”占据
300px、“X 100.000”占据点位面板整列、IO 输出地址 `40001` 占满剩余宽度。
这种空洞会稀释信息密度，也让真正需要长文本的字段失去宽度层级。

### 宽度阶梯

共享令牌集中定义在 `ui/qml/Theme.qml`，组件和页面不再各自凭感觉填数字：

| 令牌 | 宽度 | 适用内容 |
| --- | ---: | --- |
| `fieldNumericWidth` | 88px | 端口、从站号、寄存器地址、数量、超时、像素尺寸、增益 |
| `fieldShortWidth` | 128px | 短枚举、短编码、坐标这类固定小数位数值 |
| `fieldMediumWidth` | 200px | 名称、ID、用户名、连接类型、节点/标签地址 |
| `fieldWideWidth` | 300px | 主机/IP、串口路径、URL、Broker、配置文件名 |
| `fieldMaxWidth` | 360px | 单行字段的默认上限；查找到搜索框等可到 360px |

布局纪律同步写入 `work/industrial-ui-brief.md`：

- 单行字段优先给固定 `preferredWidth`，不再用 `fillWidth`“填满剩余空间”；
  行尾用 spacer 吸收余宽，按钮与开关仍保持右对齐。
- 表单列本身限宽（连接参数列上限 600px），宽屏下表单靠左排列，字段之间不再
  被等比例拉长。
- 短下拉框与短 SpinBox 同样执行阶梯；只有多行编辑器、代码、SQL、说明和跨列表
  搜索保留通栏。
- 窄检查器 / 点位栏内允许输入框使用栏宽，但数值字段仍需按内容收紧；1280 和
  1080 两种宽度都要复核。

### 页面与组件收敛

- **数据库**：主机 300、端口 96、数据库 180、SSL 144、用户名/密码 180、
  设备名称 270、工位 190；每行末尾留白，不再单字段占满整行。
- **用户与审计**：显示名称 300、角色 240、临时密码 280；新建用户弹窗宽度收到
  400，用户名/显示名称/临时密码 300、角色 240。
- **全局变量**：变量名 200、类型 128、值 260；修复行内容宽度与表头“操作”列
  对齐。**配方**：名称 300、料号 200、说明 360。**标定**：方案名 200，载入
  按钮右对齐。
- **连接设置**：协议 200；IP/串口路径/URL/配置文件 300；波特率/数据位/停止位/
  校验位 128；端口/从站号及其他数值 88。英文标签列扩到 132 后不再裁切
  `Configuration File`。
- **IO 调试**：Modbus 原始读写改为 `Flow`，连接 200、区域 128（英文 200）、
  地址/数量/写入值 88；1080 宽度和英文模式自动换行。
- **运动控制**：Modbus TCP 块改两列 label-above 网格，连接/IP 200、端口/从站
  88、寄存器映射与超时 88；点位 X/Y/Z 坐标从整列收到 128；批量偏移的轴偏移量
  为 88。
- **IO 映射**：语义映射表压缩列距并保留可读列宽；输出映射的状态/连接/区域组合
  框为 150/130/120，地址/节点/tag 200，激活值/复位值 88，行尾 spacer 吸收
  余宽。
- **阵列扫描**：起点/步长/点数/坐标/稳定等待/曝光/增益等数值框统一 88；
  移动动作 128、拍照动作 200；点位表与连线画布在 1080×680 下不再横向溢出。
- **脚本与批量工具**：脚本工具弹窗的数值参数 88、模板/OCR 等文本参数 200；
  查找/替换 360；片段编辑器名称 200、分类 128、说明 360；批量图片目录 360；
  代码和运行结果保持通栏。参数弹窗为滚动条预留 10px，修复 1080×680 底部提示
  被裁切。
- **组件画廊**：相机名称 `Theme.fieldMediumWidth`（200）、像素格式 128、数值 SpinBox 88，作为宽度阶梯的
  可视化样例。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4` 通过。
- `ctest --test-dir build --output-on-failure` **5/5 通过**（含 56 个 QTest 套件）。
- 本轮涉及的 18 个 QML 文件逐一执行 `qmllint -I build`：**0 错误、0 警告**。
- `python3 tools/i18n-check.py .` → 1217 条全翻译；`git diff --check` 通过；
  `Theme.qml` 之外无十六进制颜色字面量。
- 1280×820 与 1080×680 离屏复核连接（九种协议、英文、浅色）、IO 映射/输出、
  阵列扫描、脚本工具、数据库、用户、全局变量、运动控制与画廊；数值列、英文
  长标签、最小尺寸均无裁切或横向溢出。

![输入框宽度阶梯实机验收：连接表单](images/industrial-field-widths-connection.png)

![输入框宽度阶梯实机验收：组件画廊](images/industrial-field-widths-gallery.png)

![IO 映射表在 1280×820 下的紧凑列宽](images/industrial-field-widths-io-mapping.png)

## 104. 可用性重构：单一事实源、单一编辑入口与缺失流程补齐（第 104 轮）

本轮不再只做视觉打磨，而是按三个原则重排界面与功能：

1. **一个概念只有一个权威入口**：同一对象不能在这里改一次、换个页面还能再改；
   其他位置只能显示摘要或跳转到编辑处。
2. **一个事实只在做决定的地方出现**：计数、连接状态、保存状态、总数、当前
   文件名等只保留一处，页头改为稳定的用途说明，不再充当第二块状态牌。
3. **字段跟内容、空间跟层级**：短内容使用固定宽度阶梯，空余宽度由 spacer
   吸收；列表与详情紧邻排列，不用弹性空白制造“漂浮”和伸缩感。

协作上由同级视觉软件专家完成功能实现并回传测试与截图，设计侧负责信息架构、
单入口审计、统一视觉规则和最终目检；四组专家分别负责主题与全局变量、IO
配置、运动相机预览、标定映射与跨页去重。

### 外观设置与主题色

- `Theme.qml` 增加 5 套持久化强调色：安全橙、仪表青、信号蓝、运行绿、协作紫。
  hover、pressed、soft、selection、focus 与强调色上的文字颜色全部由当前预设
  推导；数据青、成功绿、警告黄、危险红仍是独立语义色，不随强调色改变。
- 新增唯一的外观设置弹窗 `SettingsDialog`：主题模式、强调色、界面动效在一个
  位置修改并即时写入 `Scripts/Setting.json` 的 `ui.accent`。侧栏与登录页
  各自只有这一个“设置”入口；旧的 `ThemeToggle`、`MotionToggle` 及 CMake
  登记已删除，不再出现两个地方切换主题的冲突。
- 1280 深 / 浅、1080 中文 / 英文与切换为仪表青后的整页截图均已复核；英文
  短名 `Orange / Cyan / Blue / Green / Violet` 不裁切。

### IO 配置唯一入口

- `IoDebugPage` 现在就是“IO 配置与调试”：空态分别提供“新增输入点 / 新增输出点”
  单一主要动作；已有列表时在面板标题旁提供同一动作，每行只有一支铅笔进入
  编辑对话框。输入 / 输出名称、地址和语义摘要补全 tooltip 与读屏描述。
- `StateMachinePage` 与 `StateInspectorPanel` 去掉旧的 IO 编辑弹窗，只保留只读
  “IO 映射”摘要和“前往 IO 调试”按钮；编辑权回到 IO 页，避免状态机与 IO
  页同时修改同一组映射。
- 保存时只替换状态机文档的 `ioSignals / ioOutputs`，同步更新内存信号路由并
  原子写盘；尚未保存的状态图草稿不会被 IO 编辑覆盖。首次无文件时也能直接
  建立配置。
- 1080×680 英文输入 / 输出对话框已复核，批量栏、表头、行内容和底部按钮不
  横向溢出；截断的地址摘要可悬停查看完整值。

### 标定：每张图独立选择映射文件

- `CalibrationManager` 新增按图片路径保存的 `imageMappings`。每张图在“当前
  图像映射”中可独立选择已保存的映射方案，或直接选择本地 JSON 标定文件，
  并单独启用 / 停用；切换图片会加载那张图自己的配置。
- 映射文件支持单个映射方案对象或 `{ "profiles": [...] }` 包装；必须满足
  `calibrationType == "mapping"` 且 `coefficients` 为 8 个有限数值。缺失、
  损坏、类型不符或系数非法会就地报错并禁止保存，不会静默退回原始坐标。
- 特征点同时保留原始像素坐标；映射后的 `px / py` 只读。关闭映射时从原始点
  重新计算，重复开关不会叠加映射。脚本提取或手动添加的新点也走同一规则。
- `imageMappings` 随 `Calibration/calibrations.json` 和整机配置一起保存 / 恢复；
  旧配置缺少该字段时按“未配置映射”读取，不破坏已有方案。
- 文案与布局同步收敛：去掉重复统计、重复状态和重复映射说明；读轴文字按钮改
  为图标按钮。最新 1080×680 英文浅色图中 `Source Camera`、`No mapping`、
  `Point added` 均完整显示，下半区可纵向滚动。

### 运动：点位库稳定布局与只读相机监看

- `MotionPointPanel` 的点位列表改为固定 48px 行高、顶部对齐、总高上限 224px；
  详情卡紧跟列表，底部由独立 spacer 吸收空白。第一个点位不再因为列表
  `fillHeight` 被垂直居中，列表与详情之间也不再随窗口高度伸缩。
- 运动页中栏顶部新增 `MotionCameraPreview`，高度随窗口在 188–256px 间取值；
  与点动、单步、连续按钮和轴配置同屏，因此执行单步 / 连续运动时能直接看到
  当前相机画面。没有相机时给出“打开相机页”深链，不在此页重复相机参数设置。
- 预览自动选用已连接相机，支持实时 / 冻结 / 重试和帧序号、时间 HUD；离开
  运动页或切换相机时停止本组件持有的预览流，避免后台占用。真实
  `CameraManager + SimulatedCamera` 测试确认单步后最新帧仍会继续刷新。

### 全局变量分组

- `GlobalVariableManager` 增加独立分组表与变量 `group` 字段，支持新增、重命名、
  删除分组、移动变量及空组保留；旧 `GlobalVars.json` 没有分组的变量进入
  “未分组”。
- 页面左侧是“全部 / 未分组 / 命名分组 / 空分组”筛选，右侧每行只有“所属分组”
  一个分配入口；分组变更与变量修改统一由页脚“保存”一次落盘，不在多个弹窗
  里各自维护副本。
- 分组编辑的同名、空名、保留名错误就地显示；删除分组会把其中变量退回
  “未分组”，而不是连带删除变量。

### 跨页去重与单入口审计

- **连接**：空态只保留右上角“新建连接”；去掉页头重复计数 / 状态、详情标题
  下重复协议标签和页脚重复状态。
- **数据库**：页头改静态用途说明，移除与右侧卡重复的连接 pill、写入 tag 与
  路径提示。
- **数据查询**：未启用时只保留一处原因说明，不再出现空统计条与重复查询 CTA；
  有数据时统计条是 totals 唯一位置，页脚只留翻页，查询中不再同时显示多套
  进度状态。
- **配方 / 用户 / 插件**：空列表只留一个主要 CTA；页头移除重复数量、登录身份
  与临时状态；用户详情的保存结果不会被刷新清掉。
- **运行 / 相机 / 图像浏览 / 脚本 / 诊断**：状态只由真正承担决策的卡片或页头
  pill 显示一次；图片文件名、尺寸、目录各保留一处；脚本文件名、保存状态、
  上次耗时不再在页头与编辑器重复出现。
- 编辑入口审计确认：连接参数只在连接设置面板修改，配方只在配方表单保存，
  用户资料 / 新建用户各只有一个表单，相机参数与预设只在相机右栏修改，
  数据库只在数据库页配置；查询、图像浏览、诊断和运行看板保持只读。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4` 通过。
- `ctest --test-dir build --output-on-failure` **5/5 通过**；其中
  `machinevision_tests` 运行本地 66 个 QTest 套件全部通过（79.08s）。
- 关键功能回归：`CalibrationManagerTest` 19、`MotionPageTest` 12、
  `StateMachinePageTest` 16、`GlobalVariableManagerTest` 6、
  `QmlComponentsLoadTest` 6、`PagesLoadTest` 3 均通过。
- 本轮涉及的 28 个 QML 文件逐一执行 `qmllint -I build`：无输出。
- `python3 tools/i18n-check.py .` → 1266 条字符串全部有英文翻译；
  `git diff --check` 通过；`Theme.qml` 之外无十六进制颜色字面量。
- 1280×820 与 1080×680 重新离屏渲染：设置、全局变量、IO 空态 / 有数据 /
  输入输出对话框、状态机摘要、运动预览、标定方案 / 文件 / 停用 / 错误、
  连接、数据查询有数据态、配方、用户、相机、图像浏览、脚本与插件管理。
  最终图位于 `work/goal-104/final/`，代表性图已收入 `docs/images/`。

### 第 104 轮验收时仍存在、随后关闭的两个问题

- **连接页数据源不一致**：本轮验收时连接页只列 `Connections/` 下的 JSON，
  而主内容初始化会在内存创建默认 `modbus1 / serial1`。第 105 轮已改为默认
  连接首次落盘、连接页统一加载为运行时对象，并补首次 / 重启 / 删除测试。
- **1080×680 英文侧栏底部**：本轮验收时英文账号区和退出文字会省略。第 105
  轮已改为紧凑双行账号区、图标退出、固定设置 / 语言操作行与独立滚动导航。

![设置中的主题色预设与仪表青切换](images/industrial-settings-accent.png)

![全局变量分组与唯一分组分配入口](images/industrial-variable-groups.png)

![IO 配置与调试：新增和编辑输入输出点的唯一入口](images/industrial-io-config.png)

![运动页：相机只读预览与稳定点位库](images/industrial-motion-preview.png)

![标定页：每张图独立选择并启停映射文件](images/industrial-calibration-per-image-mapping.png)

![连接页：空态单 CTA 与去重后的详情](images/industrial-connection-single-entry.png)

![数据查询：统计只出现一次，有数据状态](images/industrial-data-query-dedup.png)

## 105. 连接单一事实源与 1080 英文侧栏收口（第 105 轮）

### 首次启动的连接引导

- `ConnectionPage` 成为连接初始化的唯一入口：`MainContent` 不再在内存里直接
  创建 `modbus1 / serial1 / camera1`，而是调用
  `connectionPage.ensureDefaultConnections()`。三份默认配置只在首次空环境写入
  `Connections/*.json`，随后由 `loadAllConnections()` 从磁盘统一建立连接列表
  与运行时对象。
- 默认值保持原有开箱行为：`modbus1` 为 Modbus TCP `127.0.0.1:15020`，`serial1`
  为串口 `COM1 / 115200`，`camera1` 为内置模拟相机 `640×480` 并自动连接。
  它们现在都是普通可编辑配置，连接页列表、ConnectionManager、CameraManager
  与 IO / 诊断页看到同一组对象。
- `Scripts/Setting.json` 写入 `connections.defaultsSeeded=1`。已有任意用户连接
  配置时不注入默认项；用户删除全部连接（含 `camera1`）后重启也不会复活；
  三份默认文件任一份写入失败时回滚本次已写文件且不落完成标记，下次启动可
  完整重试。
- 加载时先断开并清除旧运行时连接，再按磁盘文档重建，避免重复加载时同名
  创建失败或列表与运行时成为两套结果。相机自动连接走 `connectCamera()` 的
  异步路径，不在 QML 侧直接操作采集线程对象。

### 1080×680 英文侧栏

- 导航列表保留独立 `Flickable`，下部状态区固定在可视区域内；数据库状态行
  16px、账号双行区 30px、设置 / 语言 / 退出操作行 28px，缩减垂直留白但保持
  170px 展开宽度与 64px 折叠宽度。
- 账号区不再把长显示名、角色和“退出”文字硬塞进同一行：名字与角色各占一行
  （完整宽度），退出改为带 Tooltip 与 `Accessible.name` 的 28px 图标按钮。
  展开态“设置”保留至少 72px；折叠态以图标显示设置、退出与语言，全部可
  `TabFocus`。没有新增第二套设置入口，也没有改变 `SettingsDialog`。
- 1080×680 英文中 `System Administrator / Administrator / Production data off /
  Settings` 完整显示；过长导航项在独立列表内滚动，不挤压底部关键操作。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4` 通过。
- `ctest --test-dir build --output-on-failure` **5/5 通过**；本地 QTest 从 66 套
  增至 **69 套**，全部通过。
- 新增 `ConnectionDefaultsTest` 7/7：首次落盘与跨页一致、二次启动不重复、
  删除全部后重启不复活、已有用户配置不注入、半写失败回滚并重试、保存后
  磁盘 / 列表 / 运行时 / IO 页一致。
- 新增 `NavigationSidebarTest` 3/3：1080×680 英文展开 / 折叠下 Settings、数据库
  状态、账号名、角色、退出入口在视口内；单一设置入口且可键盘聚焦。
- 修改的 3 个 QML 文件 `qmllint -I build` 无输出；
  `python3 tools/i18n-check.py .` → 1266 条全译；`git diff --check` 通过；
  `Theme.qml` 外无十六进制颜色。
- 实机复核 1280×820 / 1080×680、中英文、深浅与 64px 折叠态：连接页均显示
  `modbus1 / serial1 / camera1`，可选中并编辑；侧栏底部不越界。

![1080×680 英文：同源连接列表与可达的底部设置](images/industrial-shell-1080-en.png)

![1080×680 英文折叠侧栏：设置、退出与语言入口](images/industrial-shell-1080-en-collapsed.png)

## 106. 当前配方选择器重做与全站功能真实性审计（第 106 轮）

本轮同时处理两件事：重做侧栏“当前配方”选择器；按页面逐项核对可见按钮、菜单项、
开关、输入框、下拉框和对话框，判断它是否真的改变状态、写盘或调用管理器。每个
控件归入三类之一：`WORKING`（已真实可用）、`FIXED`（合理缺失已补齐）、
`DESIGN_CHANGE`（后端暂不能成立或交互不合理，先由设计侧裁决删、禁用、确认或
改文案）。不使用假数据、假成功或只改提示来掩盖能力缺口。

### 当前配方选择器

- 1080×680 仍保持 170px 展开 / 64px 折叠侧栏，不挤占底部设置、语言、退出与账号区。
- 触发区压缩成 34px 高的“当前通道”仪表盒：左侧 2px 安全橙强调脊，22px 图标
  容器，中部两行（微标签“当前配方” + 配方名），右侧独立 22px 下拉键位。打开时
  箭头旋转 180°，悬停、按下、键盘焦点和深/浅主题都有明确状态。
- 空库不再伪造“默认配置”：`activeRecipeName` 缺省为空，触发区显示“未载入配方”；
  菜单空态说明如何创建并发布配方，只有具备 `recipe.select` 权限时才出现
  “前往配方”，且点击真实切到配方页。无配方管理器时显示原因，不放死下拉。
- 菜单固定标题区显示“切换配方”、选择语义和数量；列表区独立滚动并封顶 420px，
  因此 14 项配方在 1080×680 下也不会越过底部。每行 42px，名称 + “已发布/草稿”
  标签；当前项只通过强调脊和勾选表达一次，不再重复“当前”文字。
- 运行中仍允许打开菜单核对当前配方，但全部切选项禁用并固定显示“运行中不能切换
  配方”；不是一排可点却无反馈的菜单项。折叠态保留图标与活动标记，Tooltip 显示
  当前配方名，菜单向右展开而不覆盖 64px 轨道。
- 完整键盘路径：`Tab` 聚焦、`Enter/Space` 打开、上下键移动、`Esc` 关闭并把焦点
  还给触发区；保留 `topBarRecipeSwitcher`、`topBarRecipeMenu`、
  `recipeSwitchEnabled` 等既有接口。

### 全站功能真实性审计

| 范围 | 审计结论 | 本轮收口 |
| --- | --- | --- |
| 运行看板、图像浏览、图像窗口 | 运行/停止、统计与导出真实可用；图像尺寸此前取自适配后显示尺寸，空布局也会被默认布局覆盖 | `ImageWindow` 改报源图原始分辨率，无法解析时诚实回退显示尺寸；显式空布局保持为空；运行前校验可执行流程和控制器状态，不用假状态机顶上 |
| 设置、插件管理 | 主题/动效设置应持久化；插件权限不能只在 QML 层禁用 | `SettingsDialog` 写 `FileConfig` 后根据真实返回值显示已保存或失败；`PluginManager` 在 C++ 入口补权限兜底，绕过界面也不能越权安装/卸载 |
| 配方、用户、登录、诊断 | 配方发布/切换、用户增删改与审计导出、登录会话、系统/设备/插件诊断均有真实后端 | 核对按钮与结果状态，保留 `WORKING`；错误用危险语义而不是吞掉失败 |
| 脚本工作台 | 保存、运行、断点、历史、片段库、参数提示、离线批量和控制台都是真实路径 | 窄宽度左栏从约 190px 调到 220–232px，`Saved/已保存` 与片段库标题不再截断；参数弹窗、运行历史和失败栈按真实脚本引擎结果展示 |
| 状态机 | 文档校验、状态/路由编辑、运行控制、控制动作、IO 映射与输出写设备均为真实路径 | 页面宽约 910px 时工具栏改成 88px 两行，所有 9 个动作及 `Version/版本` 保持可见；IO 输出不再只改本地文字，校验后调用真实 Modbus/OPC UA/EtherNet/IP 写接口并回报成功/失败 |
| 连接、相机、运动、标定 | 配置保存/删除、相机采集与预设、三轴编辑/点动/回零、标定计算与映射均有管理器实现 | 连接草稿与已保存配置分离并完整回滚；命名/直连运动轴参数不再沿用旧值；标定方案改可编辑下拉 + 载入/删除 + 元数据；相机预设和标定删除加确认 |
| IO 调试/映射、全局变量、数据库、数据查询 | 强制输入、输出置位/复位、变量写盘、数据库连接、分页查询与 SPC 均为真实能力 | 输入映射改下拉并显式标记不可用旧连接，批量改址与连接/地址校验阻止“死映射”；环境变量锁定时数据库配置只读；非法日期不再被 JS 自动归一化放行；变量保存失败回滚界面状态 |

全站本轮补齐的关键真实行为：

- **连接**：`originalFileName` 与 `persistedFileName` 分离；新建草稿不落盘、不允许
  先建连留下孤儿对象；改名先删旧文件/旧运行时，失败完整回滚。已保存配置被改后，
  底部明确提示“连接使用当前表单参数，保存后写入配置文件”。
- **IO**：输出/输入映射在保存前校验状态、连接存在性、区域兼容、类型与地址范围，
  错误留在弹窗内；`IoDebugPage` 区分“命令已发送”与设备物理回读，后者当前协议
  不支持时绝不写成“已确认”。
- **运动**：无命名连接时可直接用轴内 IP/端口/从站，命名连接则只读显示运行时
  连接值；执行前用运行时快照覆盖旧字段，读取位置从成功回包的
  `positionsRead` 取值，切轴不再串值。
- **相机**：连续预览开关宽度取 `max(110, implicitWidth)`，像素格式下拉至少
  108px；910px 内容宽下 `Live preview`、`Mono8/RGB8/BGR8` 完整显示。预设名空值
  拒绝保存，删除必须确认；单个短输入限制在 180px，不再铺满整行。
- **标定**：有未保存点位或有效拟合时切换 9 点/12 点/映射先确认；方案列表展示
  `相机 · 类型 · RMS · 更新时间`，载入/删除均走真实 `CalibrationManager`，默认
  方案名在用户未编辑前随语言刷新。
- **数据库与查询**：环境变量提供数据库配置时界面只读且拒绝覆盖；数据集切换时
  同步排序选项、重置页码，严格回读年月日时分秒，拒绝 `2026-02-31` 与 `24:00:00`。
- **弹窗投影**：7 个 `contentItem: ColumnLayout` 弹窗把 `FluentElevation` 从布局
  直接子级迁到 `background`，修复底部黑条；`FluentElevation` 另保留宽高守卫兜底。

### `DESIGN_CHANGE` 裁决

专家首轮提出的 6 项设计取舍全部落地为真实流程，而不是删掉问题：标定模式切换
确认、标定方案选择器与元数据、默认方案名跟随语言、相机预设删除确认、IO 输入
连接下拉、连接已保存配置 dirty 提示。当前仍保留三种有意的边界：

1. **无真实数据库/设备**：PostgreSQL 集成与真实相机流式预览受环境/插件能力约束；
   界面只报告实际状态，不用演示数据冒充成功。
2. **运行中禁止切配方**：切换会改变运行上下文，不能安全热替换；菜单允许查看，
   但切选项禁用并写明原因。
3. **未保存连接不可建连**：建连会创建运行时对象，必须先落盘，避免切行后残留
   孤儿连接；连接按钮禁用并给出保存提示。

### 短内容宽度与响应式

- 短文本输入继续遵循第 103 轮的 `Theme.fieldMaxWidth` 阶梯；本轮新增/重做的相机
  预设名、标定方案名、IO 连接下拉、筛选框均按内容宽度约束，不把整行宽度当默认值。
- 内容页实际宽度约 910px（1080 窗口减 170px 侧栏）是硬验收尺寸：相机、状态机、
  脚本、用户、诊断、标定和 IO 映射均重新离屏渲染；状态机工具栏自动两行，脚本
  三栏保持最小宽度，侧栏在直接进入靠后页面时自动把活动项滚入独立导航视口。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4` 通过。
- `QT_QPA_PLATFORM=offscreen ctest --test-dir build --output-on-failure` **5/5 通过**，
  总耗时约 104s。
- `QT_QPA_PLATFORM=offscreen ./build/machinevisionTests`：**73 套件、478 PASS、
  0 FAIL、1 SKIP**；唯一跳过是未设置 `MACHINEVISION_TEST_DATABASE_URL` 的真实
  PostgreSQL 集成测试。
- 新增/扩展的界面回归包括 `NavigationSidebarTest` 8 项（菜单选择、运行中禁用、
  空态/无管理器、滚动封顶、空态 CTA 真实跳页、折叠菜单、靠后活动项滚入视口）、
  `StateMachinePageTest::responsiveToolbarFitsAtNarrowWidth`、
  `ScriptPageInputTest::keepsFooterStatusReadableAtNarrowWidth`、
  `CameraPageTest` 910px 英文/中文可读性、`CalibrationPageTest` 方案/确认/语言、
  `ConnectionPanelTest` dirty 提示、`DataQueryPageTest` 日期/分页、
  `ImageWindowTest` 原始分辨率与 `RunPageTest` 显式空布局。
- 本轮修改的 32 个 QML 文件执行 `qmllint -I build` 无输出；
  `python3 tools/i18n-check.py .` → **1350 条字符串全部有英文翻译**。
- `git diff --check` 通过；`Theme.qml` 外无十六进制颜色；全部 QML 已登记到
  `cmake/Application.cmake`；改动 QML 无行尾空白。
- 实机离屏目检：1280×820 / 1080×680、中英文、深/浅色、展开/64px 折叠、键盘
  焦点、空库、运行中、14 项滚动、无管理器、相机 910px、状态机工具栏、脚本
  三栏、用户/诊断自动滚动、标定方案与确认、IO 下拉与错误态、数据查询、数据库
  锁定、图像原始尺寸和空运行布局。

![重做后的当前配方选择器：固定标题、状态行、发布/草稿标签与当前项勾选](images/industrial-recipe-dropdown-menu.png)

![1080×680 英文：配方选择器与运行看板同屏，不挤压侧栏底部](images/industrial-recipe-dropdown-1080-en.png)

![标定方案选择器、元数据与真实载入/删除入口](images/industrial-calibration-profiles.png)

![1080×680 英文相机页：工具栏与像素格式在 910px 内容宽下完整显示](images/industrial-camera-1080-en.png)

![1080×680 英文状态机：约 910px 内容宽下工具栏自动分两行，全部动作可见](images/industrial-state-machine-1080-en.png)

![1080×680 英文脚本页：三栏不截断保存状态与片段库标题](images/industrial-script-1080-en.png)

![1080×680 英文用户页：直接打开靠后页面时活动导航项自动滚入视口](images/industrial-users-1080-en.png)

![1080×680 英文诊断页：活动导航项与底部固定状态区同时可见](images/industrial-diagnostics-1080-en.png)

## 107. 默认工作区、字段纪律与运行看板收口（第 107 轮）

本轮把视觉算法、标定、单轴流程、IO、状态机和运行界面合成一个首次启动即可使用
的完整工作区，同时处理输入框、动态映射和运行看板中最影响操作的细节。设计侧仍按
工业控制室风格执行：石墨底、安全橙交互、青色状态、等宽数据、1px 硬边和高信息
密度；视觉软件能力由功能侧实现并用真实流程回归验证，不用演示数据代替结果。

### 输入框：左对齐、限宽、防溢出

- `FluentTextField` 默认 `TextInput.AlignLeft`，`FluentComboBox` 的显示文本也
  显式左对齐；脚本编辑器、代码区和输出区不再继承平台默认居中/右对齐。
- 单行字段按内容选择 `Theme.fieldNumericWidth`（88）、`fieldShortWidth`（128）、
  `fieldMediumWidth`（200）、`fieldWideWidth`（300），常规上限
  `fieldMaxWidth`（360），不再用 `fillWidth` 把端口、坐标或短名称拉成整行。
- 输入文本超出可用宽度时由控件裁剪，不绘制到边框外；多行编辑、代码、SQL、说明
  和跨列表搜索保留通栏。全站 70 个输入控件复核后，未发现可编辑控件仍显式右对齐
  或居中，也未发现短字段异常拉宽。
- 组件画廊的“相机名称”样例从 360px 收到 200px，直接展示宽度阶梯的设计约束。

### 标定轴映射：从当前电机配置生成

- 标定的 X/Y/R 映射不再写死轴名。`configuredAxes` 实时读取
  `motionManager.axes`，映射下拉包含“不映射”和当前已配置的全部电机轴；轴名做
  大写归一和去重，默认名如“X轴/X Axis”显示为简洁的 `X`。
- X、Y、R 各自独立选择，可组合成 XY、XYR 或其他已有轴组合。仅有一个电机轴时，
  下拉仍提供“不映射”和该轴，不会把映射锁死；没有轴时给出前往运动页配置的明确
  提示。
- 旧方案引用已不存在的轴时保留 `ID · 当前配置中不存在`，以不可用状态显示，避免
  打开旧方案就静默改写数据；重新选择后才落到有效轴。
- 默认安装生成 9 张 960×640 标定图（3×3 点阵）。`CalibrationManagerTest` 对
  这 9 张图逐张执行圆查找、提取实际圆心、拟合 `affine9`，验证 RMS < 0.2px、
  中心像素到机械坐标误差 < 0.2mm，并同时验证默认直线图的角度和默认圆图的半径。
  默认方案 `Default XY` 使用 X 轴映射，可在标定页直接检查、重拟合和保存。

### 运行看板：吸附、稳定布局与完整启停

- 图像窗口拖动和缩放加入 8px 吸附：对齐目标包括画布四边、画布水平/垂直中线，
  以及其他窗口的左右边、上下边和中心线。拖动或缩放时显示 1px 竖向/横向吸附
  参考线，松开后提交吸附后的最终几何，不再需要手工微调到最近位置。
- “运行布局未保存”从图像区域上方移到页头状态胶囊；未保存错误、运行告警和急停
  提示不再挤占布局行，因此提示出现/消失时两个图像窗口不会上下跳动。
- 运行控制提供启动/继续、停止和急停。普通停止保留当前状态，再按启动/继续可从
  原状态恢复；急停会锁存并停止输出，未复位前拒绝再次启动，复位后恢复可用。
  IO 的 start、pause、stop 语义与页内按钮共用同一执行控制器，外部急停变化也会
  同步到界面。
- 默认工作区按 1080×680 可用的内容区生成两个并排图像窗口（直线查找、圆查找），
  开启自由布局后自动贴合画布；空布局不会被默认布局覆盖，运行中禁止重置布局。
- 双窗自动贴合从“只做一次”改为持续托管：`defaultDashboardAutoFit` 在贴合后
  不再清零，窗口从大尺寸缩到 1080×680（真实画布约 565px）时会重新排成一行
  双窗，不再保留上一次的 744px 宽度把第二个图像窗口裁出画布。贴合只改模型
  几何、不重建脚本引擎，所以运行中调整窗口大小同样生效；用户一旦拖动、缩放
  或增删窗口，`layoutDirty` 置位并退出托管，之后不再擅自重排。

### 关联值、算法与默认工作区

- **状态机事件只创建一次**：迁移编辑处输入事件名，控制动作、超时事件和 IO 映射
  只从已有迁移事件中下拉选择，不再要求重复手输。旧文档中已引用但当前未创建的值
  以“不可用”保留显示，避免静默丢失；事件源或旧值都不会被下拉框覆盖。
- **视觉工具**：新增可配置直线查找和圆查找（卡尺 ROI、梯度阈值、结果角度/圆心/
  半径/拟合误差），算法页与脚本 API 共用同一 `VisionTools` 几何实现。旧
  `DefaultAlgorithm` 和面向用户的模拟相机已移除；仅保留不暴露给 QML 的
  `test.simulator` 测试替身，真实插件烟测使用 Aravis 虚拟相机。
- **首次启动默认配置**：生成 11 张样例图、2 个图像窗口、直线/圆两个算法、单轴
  X 与两个运动点（原点/拍照位）、6 状态检测流程、3 路 IO（启动、暂停、急停）、
  九点标定方案，并保存、发布和激活“默认配置”配方。完整流程是：等待启动 →
  单轴进入拍照位 → 直线查找 → 圆查找 → 综合判定 → 单轴返回原点。
- **迁移安全**：已有连接配置、自定义状态机或已初始化标记时绝不覆盖用户文件；
  只有干净环境，或仅存在旧内置状态机且没有用户连接配置时才生成新工作区。用户
  删除默认连接或配方后，后续启动也不会重新注入；默认工作区只在首次初始化时建立。

### IO 自复位阻塞修复

默认工作区的启动/停止/急停都使用 auto-reset 输入。原实现收到
`registersRead` 回调后，在该回调内同步调用 `writeRegisters()` 等待应答，嵌套事件
循环使 QModbus 请求重入并以 3.5 秒超时结束，随后又把“检测完成”状态覆盖为失败。
现在自复位改走 `Qt::QueuedConnection`，优先调用异步单寄存器
`writeHoldingRegister(int,int)`，旧连接对象才回退到排队的批量写。轮询保持单线
顺序，自复位后状态栏稳定保留检测完成，不产生 `pollFailed`。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4`
  通过。
- `QT_QPA_PLATFORM=offscreen ctest --test-dir build --output-on-failure`
  **5/5 通过**，总耗时 116.39 秒；`machinevisionTests` 为 **73 套件、505 PASS、
  0 FAIL、1 SKIP**，唯一跳过项是未配置 `MACHINEVISION_TEST_DATABASE_URL` 的真实
  PostgreSQL 集成测试；`SimulatorIntegrationTest` 4 项功能用例全部通过。
- 关键回归：`RunPageTest` 23 项（吸附拖动/缩放、提示不位移、持续自动贴合在
  缩放与运行中均不溢出且用户编辑后停止、暂停恢复与急停锁存）、
  `CalibrationManagerTest` 22 项（含默认 9 张图端到端拟合）、
  `CalibrationPageTest` 6 项（动态轴映射与旧映射保留）、
  `DefaultConfigTest` 9 项（首启、重启恢复与 5 条迁移边界）、
  `IoStartExampleTest` 3 项（IO 启停/暂停恢复/急停与自复位不阻塞）、
  `LoginFlowTest` 3 项（真实登录后从运行看板启动，并等待两个图像窗口都出现
  非空结果图；并在 1080×680 下断言两个默认图像窗口的几何完整落在看板画布
  内）、`NavigationSidebarTest` 8 项和
  `StateMachinePageTest` 27 项（含关联事件下拉和旧值保留）。
- `python3 tools/i18n-check.py .` → **1394 条字符串全部有英文翻译**；
  改动 QML 执行 `qmllint -I build` 无输出；`git diff --check` 通过；
  `Theme.qml` 外无十六进制颜色。
- 1080×680 离屏目检默认工作区、运行吸附参考线、急停锁存、标定动态轴映射和
  200/128/88 字段宽度阶梯；双图窗、控制列与底部状态区均完整可见。

![首次启动默认工作区：双图像窗口、单轴流程、启动/停止/急停与运行数据](images/industrial-default-workspace.png)

![默认流程完成：直线与圆两个图像窗口同时显示结果，检测项为 OK](images/industrial-default-run-complete.png)

![1080×680 小窗口复验：窗口缩放后双图窗自动重新贴合，两个结果窗口都完整可见](images/industrial-default-run-1080.png)

![运行布局编辑：8px 吸附参考线，未保存提示固定在页头而不推动图像区](images/industrial-run-snap-guides.png)

![急停锁存：未复位前禁止启动，页面明确显示复位入口](images/industrial-run-emergency-stop.png)

![标定轴映射由已配置电机轴生成，X/Y/R 可独立映射或设为不映射](images/industrial-calibration-axis-mapping.png)

![组件画廊：短名称 200px、像素格式 128px、数值 88px 的字段宽度阶梯](images/industrial-field-widths-gallery.png)

## 108. 能力解耦、AppCore 拆分与死代码清理（第 108 轮）

本轮按 `qt-cpp-review`、`qt-qml-review`、`qt-cmake-project`、`qt-qml`、
`codebase-design` 与 `dev-skills` 的边界原则做了一次“能删就删、跨层依赖收口”的
重构。界面继续执行工业 / 高信息密度方向：短内容不配超长输入框，语义令牌优先，
动态能力由插件声明，不把厂商差异写进 QML。

### 相机能力与厂商优先级

- 相机插件在 `metadata()` 中声明 `pixelFormats`（显示名 + 线值）与 `priority`：
  Aravis 为 100、Hik 为 50。`PluginManager` 按优先级降序、名称升序稳定排序
  `cameraProviders()`，并在 `entryInfo()` 透出优先级。
- `CameraManager::cameraCapabilities(providerId)` 返回 provider metadata；缺失
  能力的旧插件回退到 Mono8 / RGB8 / BGR8。`CameraParameters.js` 改为能力驱动，
  `CameraPage` 与 `ConnectionSettingsPanel` 不再硬编码厂商列表或像素格式映射。
- 新增 `CameraPageTest::mapsProviderPixelFormats`，覆盖插件能力到下拉选项和线值的
  双向转换；`CameraPageTest` 共 11 项通过。

### 基础设施模块 AppCore

- `cmake/Modules.cmake` 新增 `qt_add_qml_module(AppCore URI com.lcy.core)`，
  收纳 `FileConfig`、`Logger`、`GlobalVariableManager`。`AlgorithmManager`、
  `AppTheme`、`AppLanguage`、主程序和测试目标统一链接 `AppCore`。
- 25 个 QML 文件把 `com.lcy.algorithmManager` 中的基础设施 import 改为
  `com.lcy.core`；相关 QML/流程测试的 singleton URI 同步更新，避免同一类型在
  多个模块重复注册。
- `SimulatedCamera` 不再继承 `AbstractConnection`，`CameraManager` 不再链接
  `ConnectionManager`；模拟相机只保留相机接口。`CMakeLists.txt` 的 Qt 最低版本
  设为 6.8，开发与验证环境仍为 Qt 6.10。

### 删除清单

- 删除未引用的 QML 函数：`Theme.toggleMode/toggleMotion`、`IconCatalog.sourceName`、
  `CalibrationPage.loadNamedProfile`、`DataQueryPage.timestampText/datasetIndex`、
  `ConnectionPage.connectionFor/connectionIconFor`、`IoDebugPage.outputActive`、
  `PluginManagementPage.pluginKindIcon`、`DiagnosticsPage.ocrMissingRecommended`。
- 删除未使用的 C++ 成员：`MqttConnection::encodeRemainingLength`、
  `StateMachineRunner::entryLeafFor/combinedEntryAction/combinedExitAction`、
  `StateMachineActionWorker::isBusy`、`Logger::newLog` 信号与 emit。
- 删除未引用的 `resources/`（`resources.qrc` 与 5 个 SVG）、重复的 `agent/`
  skill 副本（171 个文件）、`docs/images/` 中 16 张零引用截图，以及本地生成的
  `.pnm`、预览 QML 与 `__pycache__`；`.gitignore` 追加 `__pycache__/`、`*.pyc`、
  `work/`。`README.md` 目录树同步。
- Codex Design 画布从 31 个节点清理到 8 个节点，只保留第 107 轮工业风评审板、
  6 张当前界面与 1080×680 复验图；删除 23 个孤儿 asset（4 个 HTML、19 个 PNG）。
  清理前快照保存在本地 `work/refactor-108/canvas-before-cleanup.json`。

### 关闭阶段重入崩溃修复

`LoginFlowTest` 在窗口脚本运行后退出时暴露段错误：`ScriptManager` 析构里的嵌套
`QEventLoop` 会处理延迟删除事件，重入 QML `Loader` 对象树的销毁过程，使
`Main.qml` 工作区 `RowLayout` 的父 `ColumnLayout` 先被释放，随后析构子布局时
访问悬空父指针。修复方式是把窗口脚本线程的停止与回收提前到 QML 树销毁前：

- `ScriptManager::shutdownWindowScripts()` 在脚本线程内删除引擎、退出并回收线程，
  可重复调用；析构函数先调用它，不再在 QML 析构栈中启动事件循环。
- `MainContent.shutdown()` 先回收窗口脚本线程，再停止 IO、状态机和执行控制器；
  `Main.qml` 的 `Component.onDestruction` 触发 `cleanupResources()`，保证直接销毁
  `QQmlApplicationEngine`（测试路径）与正常退出路径都能在对象树完整时完成回收。

### 验证

- `cmake --build build --target appMachineVision uiShot machinevisionTests -j4`
  通过。
- `ctest --test-dir build --output-on-failure`：**5/5 通过**，总耗时 115.27 秒；
  `machinevisionTests` 共 **73 套件、509 PASS、0 FAIL、1 SKIP**，跳过项为未配置
  `MACHINEVISION_TEST_DATABASE_URL` 的真实 PostgreSQL 集成测试。
- 重点回归：`LoginFlowTest`（含窗口脚本回收后的进程退出）、
  `IoStartExampleTest`、`RunPageTest` 23 项、`StateMachinePageTest` 28 项、
  `ScriptPageInputTest` 21 项、`QmlComponentsLoadTest` 7 项、`CameraPageTest`
  11 项均通过。
- `python3 tools/i18n-check.py .`：**1402 条字符串全部有英文翻译**。
- QML lint：4125 → 4119（209 → 207 个规则/消息分组）；本轮修改文件
  `qmllint -I build` 无新增错误。C++ lint：472 → 478，新增项来自能力元数据的
  `VAR-3`（224 → 229）与线程回收的 `LCY-6`（7 → 8），其余规则持平；
  `ERR-6` / `ERR-9` 为已知误报，未修改。
- 1080×680 离屏目检相机、连接、标定与组件画廊：字段保持内容驱动宽度，
  短文本不会出现跨行超长输入框；`git diff --check` 通过。

## 109. 命名去后缀与本地目录清理（第 109 轮）

### 命名只输入基础名

- 连接设置面板的「配置文件名」改为「连接名称」：输入框只显示和编辑基础名
  （如 `modbus1`），保存时自动补 `.json`。`stripJsonSuffix()` 用
  `/(?:\.json)+$/i` 去掉用户顺带输入的一个或多个 `.json`（大小写不敏感），
  因此输入 `modbus1`、`modbus1.json` 都落盘为 `modbus1.json`，不会出现
  `.json.json`。磁盘格式、运行时连接名与旧配置文件保持兼容，重名提示也只显示
  基础名。
- 脚本页、图像浏览页界面中的脚本名统一去掉 `.js`：左侧当前脚本、编辑页签、
  脚本历史标题与条目副标题、离线复测脚本下拉框都显示 `global`、`algo0` 这类
  基础名；磁盘文件与运行路径仍为 `xxx.js`。
- `ScriptPage.windowScriptFileName()` 对 `Scripts/Setting.json` 的 `AlgoN`
  做同样的后缀规范化并回写设置；`ApplicationConfig.scriptFileName()` 与
  `RunPage.savedWindowScriptPath()` 让配方导入/恢复和窗口脚本执行也接受基础名，
  不再要求手工补 `.js`。
- 新增回归用例：`ConnectionPanelTest::baseNameInputStripsSuffixAndAutoAppendsExtension`、
  `ConnectionPageTest` 的输入框显示断言、`ScriptPageInputTest::showsScriptNamesWithoutExtension`
  与 `ScriptPageInputTest::normalizesRecipeScriptFileNames`、
  `ApplicationRecipeFlowTest` 的脚本下拉框显示断言。

### 本地目录清理

- 按当前 `build/CMakeFiles/TargetDirectories.txt` 核对，删除 98 个旧「每测试
  一个可执行文件」遗留的 `CMakeFiles/*.dir` 目录（测试已合并为单一
  `machinevisionTests`）和 `build` 顶层 54 个孤儿 `*_autogen` 目录，同时清掉
  构建中断遗留的 18 个 `*.tmp*` 依赖文件；这些合计约 3.6 GB。
- 清理 `build/CMakeFiles` 下 271 个 `compiler_depend.make` / `.internal`
  依赖缓存（约 5.5 GB）后重新执行 `cmake -S . -B build`，为 203 个引用它的目标
  生成空占位文件；下一次 `cmake --build` 会由 `cmake_depends` 自动重新扫描生成
  依赖，构建入口仍可用。收尾后 `build/` 从约 11 GB 降到约 775 MB。
- 删除旧 Qt Creator Ninja kit 构建树 `build/Qt_6_10_3_for_macOS_qt_qt6-Debug`
  （约 299 MB）和 `.cache/`、`build/.cache`、`build/Logs`、全仓库 `.DS_Store`、
  `__pycache__` / `*.pyc`、`work/` 旧轮次产物与旧 `tools/dist` 打包文件。
- `build/Qt_6_10_3_for_macOS-Debug` 是 Qt Creator 中仍打开的 Debug kit 的活动
  构建目录：删除后 Qt Creator 自动重新配置并重建了它，因此没有再与 IDE 抢这个
  目录；不再使用该 kit 时，在 Qt Creator 中移除 kit 或改构建目录后再删即可。
  命令行构建仍以 `build/`（Unix Makefiles）为准。
- 保留当前目标实际链接/加载的生成物（`build/com`、`build/bin`、`build/bin_dist`、
  `build/.rcc`、`build/.qt`）及本地源码/工具（`tests/`、`tools/device-simulator/`、
  `cmake/Tests.cmake`、`cmake/DeviceSimulator.cmake`、`.agents/`、`.dsh/`、
  `.claude/`、`.jj/`）。

### 验证

- `cmake -S . -B build -DCMAKE_EXPORT_COMPILE_COMMANDS=ON` 重新配置通过；
  `cmake --build build --target appMachineVision uiShot machinevisionTests -j4` 通过。
  清理依赖缓存后再次 `cmake -S . -B build` 通过，203 个引用 `compiler_depend.make`
  的目标均已生成占位文件。
- `ctest --test-dir build --output-on-failure`：**5/5 通过**，总耗时 115.33 秒；
  `machinevisionTests` 为 **73 套件、512 PASS、0 FAIL、1 SKIP**（跳过项仍是未配置
  `MACHINEVISION_TEST_DATABASE_URL` 的真实 PostgreSQL 集成测试）。
- 重点回归：`ConnectionPanelTest` 13 项、`ConnectionPageTest` 5 项、
  `ScriptPageInputTest` 23 项、`ApplicationRecipeFlowTest` 6 项均通过。
- `python3 tools/i18n-check.py .`：**1403 条字符串全部有英文翻译**。
- QML lint（85 个 `.qml`，含 `qmllint -I build`）：4119 → **4111**
  （207 → 206 组），无新增告警；C++ lint（113 个 `src/`、`plugins/`、`main.cpp`
  文件）：**478 → 478**，与第 108 轮持平。
- 1080×680 离屏目检连接页（选中 `modbus1`，面板「连接名称」只显示 `modbus1`）与
  脚本页（侧栏与页签显示 `global`，不带 `.js`）；`git diff --check` 通过。

## 110. 标定多图取点与列宽固定、输入内边距统一与开关滑块居中（第 110 轮）

### 标定：多图特征点累计与按图预映射

- `CalibrationPage` 的 `applyFeaturePoints()` 在 9/12 点模式改为按图片归属
  维护点表：每个点记录 `imagePath` 与 `extracted`；换图后再次运行特征脚本会
  追加新点行，同一张图重跑只更新该图的点并保留已填机械坐标，手工点选归到当前
  图且不会被脚本重跑删除。
- 每图预映射改为按“点位所属图片”的配置计算，不再把当前图的映射套到其他图的
  点上；图像上的点位标记只显示属于当前图的点（载入的历史方案没有图片归属，
  仍全部显示）。`docs/calibration.md` 增加「9/12 点模式的多图取点」说明，界面
  提示同步改为“换图后再次提取会追加新点”。

### 标定点表格：聚焦时列宽固定

- 问题：点表每行用 `RowLayout + Layout.fillWidth`，聚焦某格时格式化 `Binding`
  失效、文本清空，隐式宽度骤减，同行其余输入框被挤占变宽、后续列整体左移。
- 现在四个数值列统一由 `root.pointColumnWidth` 计算（表宽减去 #、R°、
  读轴、删除按钮与列间距后四等分），表头 `Label` 与数据行 `FluentTextField`
  共用该列宽并锁定 `minimum/preferred/maximumWidth`；delegate 改为
  `x: 4`、`width: ListView.view.width - 12`，与表头 `RowLayout` 的左右边距
  一致。列宽只在面板宽度变化时重算，不随焦点或输入内容变化。
- 给行与五个数值格补了 `objectName`（`calibrationPointRow` /
  `calibrationPoint*Field`），`CalibrationPageTest` 新增
  `pointRowColumnsStayStableOnFocus`：载入 9 点后聚焦 px 列，断言四列
  `x` 与 `width` 均保持不变。

### 输入控件左侧内边距统一

- 新增 `Theme.inputPaddingH = 10`（`ui/qml/Theme.qml:164`）；
  `FluentTextField`、`FluentTextArea`、`FluentComboBox`、`FluentSpinBox`
  统一引用该令牌，`qmllint` 零告警。
- 修复 `FluentSpinBox` 双层内边距：原来控件 `rightPadding: 30` 与
  `contentItem.rightPadding: 30` 叠加，88px 宽的数值框只给数字留下 18px，
  `1883` 会横向滚动并裁掉首位（截图里的 `l883`）。现在左内边距由控件统一
  10px，右侧 30px 只留给加减按钮，`1883`、`65535` 均完整显示且与文本框左缘
  一致。
- MQTT 默认端口 `1883` 本身正确（非 TLS；TLS 才是 8883），问题只是显示被裁。
- 其余文本输入面同步到 10px：ScriptPage 代码编辑 14→10、控制台 10、片段编辑
  与动作脚本编辑器 12→10、片段代码预览 12→10；标定点表格的紧凑数值格改为
  左 10 / 右 4。带前置图标的搜索框保留 36px（图标占 12–28px 后再排文字）；
  菜单项、页签不是输入框，保留原值。

### 开关滑块居中

- `FluentSwitch` 轨道高 22px、滑块 16px，原来写死 `y: 2`（上 2 下 4）导致视觉
  偏上；改为 `y: (parent.height - height) / 2`，滑块上下各 3px。全站 14 处
  `FluentSwitch` 共用该组件，一处修复全部生效；`FluentCheckBox`、
  `FluentRadioButton`、`FluentSlider` 的指示器原本已居中。

### 验证

- `QmlComponentsLoadTest` 新增 `inputControlsShareLeftPaddingAndCenterSwitchKnob`
  （`tests/qml_components_load_test.cpp:169`）：断言四类输入 `leftPadding`
  为 10、SpinBox 内容区左右 padding 为 0、开关滑块上下间隙相等；该套件 8/8
  通过。
- `ctest --test-dir build --output-on-failure`：**5/5 通过**（115.45 秒），
  `machinevisionTests` 73 套件 **515 PASS / 0 FAIL / 1 SKIP**；
  `CalibrationPageTest` 8/8、`ConnectionPanelTest` 13/13、
  `ConnectionPageTest` 5/5 通过。
- `qmllint -I build` 检查 11 个修改的 QML 文件零告警；`i18n-check` 1403 条
  全译；离屏渲染 MQTT 连接面板（1883/60/自动连接）、输入组件汇总页
  （1883、65535、0、60、文本/下拉/多行/开关/复选/单选）与 9 点标定表格
  （含 -12.345、1000.5 等长值），左内边距、长数字显示与滑块居中目检通过；
  聚焦 px 列后列宽不变，1080×680 下 9 点 / 12 点（含 R°）列均不溢出；
  主 `build` 与 Qt Creator kit 的 `appMachineVision` 均增量编译成功。

## 111. 映射标定上下布局、标定图像缩放与放大图标绕向修复（第 111 轮）

### 映射标定：图像在上、标定结果在下

- `CalibrationPage` 工作区由三栏 `RowLayout` 改为 `GridLayout`
  （`calibrationGrid`，`ui/qml/pages/CalibrationPage.qml:1563`）：9/12 点模式
  保持 `3 列 × 1 行`（配置 | 图像 | 结果）；映射模式切为 `2 列 × 2 行`，左侧
  配置卡跨两行，右侧图像卡在上、标定结果卡通栏在下。行列位置由
  `Layout.row/column/rowSpan` 随 `isMapping` 绑定，切换模式不需要复制卡片。
- 映射模式下图像卡高度取 `max(270, 页面高度 × 47%)`（1280×820 时约 385px），
  结果区最小 190px 并占据余量；源图/目标图不再被拉成“细高条”。结果区变矮后
  仍通过原有 `ScrollView` 滚动到特征脚本与标定方案。
- 配置卡/图像卡/结果卡补 `objectName`（`calibrationConfigCard` /
  `calibrationImageCard` / `calibrationResultCard`），供测试断言上下与左右结构。
- 结果区通栏后，四等分的数值列会被拉到 214px。`pointColumnWidth` 在映射模式
  封顶 148px，表头末尾与行内删除键前各放一个 `fillWidth` 占位，删除键仍贴右，
  表头与数值列保持对齐；非映射模式的列宽公式与第 110 轮一致。

### 标定图像缩放与平移

- 源图、目标图各自独立维护 `sourceZoom/sourcePanX/sourcePanY`、
  `targetZoom/targetPanX/targetPanY`（1.0 = 适应窗口，范围 1.0–8.0）；
  切换图片（`sourceImagePath`/`targetImagePath` 变化）与切换标定类型时自动重置。
- `Image` 放入带 `Scale` 变换的图层 `sourceLayer`/`targetLayer`，`x/y` 绑定
  平移量。滚轮以光标为锚点缩放（1.15/0.87，与相机页一致）；放大后左键拖拽
  平移，移动 ≤ 4px 仍视为点选（不拖图、不加错点）；未实现双击重置，避免连续
  点击加点时误触发。两个窗格右下角各有 − / 百分比 / + 工具条
  （`calibrationSourceZoomBar` / `calibrationTargetZoomBar`），点百分比回到
  100%，提示复用已有翻译（缩小/放大/恢复到 100%）。
- 像素↔屏幕换算 `pointScreenX/Y`、`pixelFromScreenX/Y`
  （`ui/qml/pages/CalibrationPage.qml:1189`）增加 `zoom`、`offset` 参数：
  `屏幕坐标 = 平移 + 适应窗口基准坐标 × 缩放`。图上编号标记、待配对源点标记
  与点击落点共用同一套换算，放大平移后仍对齐图像像素。
- `clampPanePan` 在缩放、拖拽与窗格尺寸变化（`onWidthChanged`/
  `onHeightChanged` → `reclampPaneView`）时把偏移限制在图像仍覆盖视口的范围；
  某方向放大后仍小于视口时固定居中，图像不会被拖出视野。

### 放大（expand）图标缺角

- `IconCatalog.js` 的 `expand`（Fluent `full_screen_maximize`）由 4 个互不相连
  的圆角折角子路径组成，其中左下角绕向与另外三角相反（有向面积 +12.47，
  其余为 −12.47）。在 `ShapePath.WindingFill` 下，13–14px 小尺寸（图像窗口
  标题栏 13px、紧凑按钮 14px）经 `FluentIcon` 图层渲染时出现缺角/发虚。
- 按原几何反向重写左下角子路径（`M4.5 18.25V16.25…`），四角绕向统一为
  −12.48，形状与尺寸不变；`ui/qml/logic/IconCatalog.js:37` 增加注释防止日后
  改回混合绕向。

### 验证

- `CalibrationPageTest` 新增两个用例（10/10 通过）：
  `mappingLayoutStacksImageAboveResults`（`tests/calibration_page_test.cpp:781`）
  断言映射模式结果卡位于图像卡正下方、两者等宽且通栏（> 600px），切回 9 点
  后恢复左右并排（结果卡宽 ≤ 440px）；
  `imageZoomPreservesPointCoordinates`（`tests/calibration_page_test.cpp:814`）
  断言锚点像素放大 2× 后屏幕位置不变、反向换算回原像素、目标图独立缩放不影响
  源图、大幅拖拽后图像仍覆盖视口、重置回到 100%/零偏移，以及工具条 + 按钮到
  125%、百分比标签同步、点标签复位。
- 离屏目检 1280×820 与 1024×700 的映射页（含 200%/150% 缩放与 2 组映射点、
  中英文）和 9 点三列页：上下结构、缩放工具条、标记随缩放对齐、结果表列宽
  上限与删除键靠右均正常。
- `qmllint -I build` 修改文件零告警；`python3 tools/i18n-check.py .` 1403 条
  全译；`ctest --test-dir build --output-on-failure`：**5/5 通过**
  （`machinevision_tests` 106.57 秒，73 套件 **517 PASS / 0 FAIL / 1 SKIP**）；
  主 `build` 与 Qt Creator kit 的 `appMachineVision` 均增量编译成功。

## 112. 全站状态动效：降低变化突兀感，不拖慢现场操作（第 112 轮）

### 设计原则

- 动效只解释“界面刚刚发生了什么”：内容到达、面板出现、状态变化、结果刷新。
  不给常驻数值、表格行、告警灯或周期性刷新添加装饰性动画，不逐行 stagger，
  不做弹跳、overshoot 或持续漂浮。
- 沿用 `Theme` 已有运动梯度：hover/press 用 `motionFast`（100ms），内容/面板
  到达与状态色用 `motionNormal`（180ms），环境类周期用 `motionSlow`（300ms）。
  只动画 `opacity`、`color`、`scale` 或独立 `Translate`；不动画布局的
  `x/y/width/height/anchor`，避免高密度界面在动画时重排、抖动或把焦点挤走。
- 所有显式入场都检查 `Theme.motionEnabled`；关闭动效时直接落到终态，不启动
  动画。运行中关闭动效时，`Connections` 立即 `stop()` 并置终态，不留下未完成
  的透明内容或偏移。颜色 `Behavior` 和列表 `Transition` 全部引用
  `Theme.motion*`，`motionScale = 0` 时自然变为 0ms。
- 退场不延误业务：专注模式仍由 `Loader.active` 立即销毁，看板组件仍由模型
  立即删除；图像浏览保留单张 `Image`，不做双份大图交叉淡化，避免为动画增加
  内存与状态复杂度。

### 通用组件

- `FluentProgressRing`（`ui/qml/components/FluentProgressRing.qml:63`）的不确定
  进度旋转由 100ms/圈改为 `Theme.motionSlow * 3`，即正常设置下约 900ms/圈；
  原来一圈仅 100ms，视觉上接近高速抖动。`running` 同时要求
  `Theme.motionEnabled`，关闭或隐藏时停止并复位到静态四分之一弧；确定进度
  模式的数值逻辑不变。
- `FluentEmptyState`（`ui/qml/components/FluentEmptyState.qml:25`）在首次可见
  或由隐藏变可见时播放 180ms 整块淡入，图标徽章仅做 3px→0 的独立上浮；
  只响应当前项自身的 `visible` 变化，改标题、描述或列表复用不会反复闪。
  引导动作的底色、下划线和文字/箭头颜色补 100ms 过渡，透明基准用语义色的
  alpha=0，避免插值闪黑。
- `FluentStatusPill` 与 `FluentTag` 的状态底色、边框、标记和文字色统一用
  180ms `ColorAnimation`，状态切换不再瞬间跳色；尺寸与文本布局不动。
- `ImageWindow` 保留图像拖拽/滚轮/双击的即时响应，只给外框焦点描边、标题栏
  专注/配置入口和底部 OK/NG/待检测判定区补颜色过渡；放大、缩小、适应、复位
  继续复用 `FluentButton` 已有的按压 scale 与 hover 颜色动画，不重复叠加。
- `FluentDetailSection` 与 `FluentPanelHeader` 没有展开/折叠或 press 状态，
  本轮不硬造 hover 装饰，保持原样。

### 页面过渡

- `RunPage`：专注检查 `focusInspectionLoader`
  （`ui/qml/pages/RunPage.qml:1770`）入场为 180ms 淡入 + 6px 上浮；看板
  `RunDashboardWidget` 新建时淡入 + 4px 上浮。两者只动 opacity 和独立
  `Translate`，不改变看板几何、拖拽或缩放逻辑。`runAlertPopup` 与
  `emergencyResetPopup`（`:1145`、`:1233`）接入统一
  `FluentPopupTransition`，至此全库自定义 `Popup` 均使用同一套
  opacity/scale/rise 过渡；居中弹层不直接动画 `Popup.y`，终态位置不变。
- `DataQueryPage`（`ui/qml/pages/DataQueryPage.qml:563`）：查询结果到达以及
  表格/SPC 切换时，目标区做 180ms 淡入 + 4px 上浮；动画挂在根级 `Translate`
  属性再交给内容区，不参与布局。加载环与表格数据本身不重复动画，动画期间
  控件仍可交互。
- `ImageBrowserPage`：主图在 `Image.Ready` 后做 180ms opacity 入场
  （`ui/qml/pages/ImageBrowserPage.qml:255`），切换 `source` 时先停止旧动画
  并保持单图；缩略图选中底色/边框做 100ms 颜色过渡，GridView 新增项只做
  100ms opacity `add` 过渡，不动画 delegate 的 x/y/尺寸。
- `DiagnosticsPage`（`ui/qml/pages/DiagnosticsPage.qml:119`）：异步“视觉运行
  环境”首次加载或数据更新时做 180ms 淡入；每 2 秒的 `revision` 状态刷新
  不加动画，避免周期性闪烁。
- `DatabasePage`（`ui/qml/pages/DatabasePage.qml:129`）：摘要行的连接状态
  文字颜色用 180ms `Behavior`，未连接/连接中/已连接切换更平滑；静态目录
  卡片不加无意义的入场动画。

### 回归保护与验证

- `QmlComponentsLoadTest` 新增
  `motionPolishUsesTokensAndRespectsPreference`
  （`tests/qml_components_load_test.cpp:451`）：
  - 扫描 10 个本轮动效文件，禁止硬编码 `duration: 数字`、绕过运动倍率的
    `Theme.duration*`、十六进制界面颜色，并要求全部引用 `Theme.motion*`；
  - 锁定进度环 900ms 周期与 `motionEnabled` 门控、RunPage 两个 Popup 过渡、
    DataQuery 两种结果揭示及 ImageBrowser 的 opacity `add` 过渡；
  - 运行时探针验证关闭动效时空状态立即 `opacity = 1`、进度环 `rotation = 0`；
    开启动效时先处于 0，再在 180ms 动画内到达 1。
  该套件 **9 passed / 0 failed**。
- 离屏目检 1280×820/800 的 RunPage、DataQueryPage、ImageBrowserPage、
  DiagnosticsPage、DatabasePage 最终态，以及 EmptyState 淡入中态、Pill/Tag
  状态色过渡中态；未发现残影、布局变化或弹层错位。另以运行时探针确认：动画
  中途关闭动效立即收尾；紧急复位弹层终态精确居中且背景/内容位移归零。
- `qmllint -I build` 检查 10 个改动 QML 文件零告警；`python3
  tools/i18n-check.py .` 1403 条全译；主 `build` 与 Qt Creator kit 的
  `appMachineVision` 均增量编译成功。
- `ctest --test-dir build --output-on-failure`：**5/5 通过**（113.71 秒）；
  `machinevisionTests` 73 套件 **518 PASS / 0 FAIL / 1 SKIP**。

## 113. 反馈修复：小尺寸放大图标、登录光学扫描与可感知导航动效（第 113 轮）

### 放大图标：不再只修绕向，改为小尺寸可读重绘

- 用户重新构建后仍看到“放大/全屏”四角图标像缺一角。上一轮只统一了 Fluent
  原始路径的绕向，但实测根因还有线宽：原路径只有 1.5/24 单位厚，13px 图标
  上不足 1px，经过抗锯齿与 `WindingFill` 后四个圆角发虚，某个角会明显变淡。
- `ui/qml/logic/IconCatalog.js:37` 的 `expand` 改为四个顺时针直角闭合多边形，
  线宽 2.5/24 单位（13px 约 1.35px、16px 约 1.67px），保持 24 viewBox、
  四角布局和 `full_screen_maximize` 来源语义不变。简单轮廓避开小尺寸细曲线
  的采样问题，直角也更适合当前工业风；其他图标路径不动。
- `tests/qml_components_load_test.cpp:815` 新增
  `expandIconUsesBoldClosedCorners`，锁定四个闭合子路径并禁止回退到旧
  `M4.5 5.75C` 细路径。重新构建 `appMachineVision` 后，在真实 RunPage
  图像窗 13px 尺寸抓帧并放大 8 倍目检，四角实心、对称且完整。

### 登录页左侧：工业“光学采集扫描”主动效

上一轮页面级过渡只有 180ms/几像素，正常使用时存在感太弱。本轮把登录页
左侧静态蓝图升级为一个可循环观察、但不干扰登录的主视觉；右侧表单仍保持
180ms 快速可读，用户名在首帧就获得焦点，动画不阻塞输入或提交。

- **采集扫描带**（`ui/qml/pages/LoginPage.qml:176`）：1px `Theme.data`
  扫描线加 80px 高的上下衰减光带，从标题/图例下方扫到能力总线上方，不穿
  标题、不盖底部说明。扫过 3.3s（`Theme.motionSlow * 11`），起点 0.3s
  淡入，末端 0.9s 淡出，周期 4.2s；扫带是覆盖层，不参与布局。
- **准星命中环**（`:223`）：以扫带中心到十字准星中心的距离计算 0..1
  proximity；经过时外环 opacity 0.12→0.95、scale 0.97→1.06，形成明确的
  “采集命中”反馈。准星、标注位置与尺寸不动；离开后按同一绑定平滑回落。
- **信号路径数据脉冲**（`:496` 附近）：5×5 安全橙方点沿现有 1px 信号路径
  从准星下方向能力总线移动；1.8s 行进、两端淡入淡出，再停 0.6s，周期
  2.4s。它表达图像数据流向，不遮住“信号路径”文字。
- **四通道巡检**：`capabilityPhase` 在 4.8s 内从 0 线性走到 4，每格约
  1.2s；2px 安全橙导轨用 `Translate.x` 连续移动，在首 0.25 格淡入、最后
  0.5 格淡出，循环回 01 时先退场再重置。当前通道文字亮度 1.0、其余 0.68，
  小方块与编号切到 `Theme.accent`。高亮索引在导轨中心越过格线（phase 的
  半格点）时切换，使高亮与导轨位置一致；motion 关闭时所有通道恢复静态
  1.0 亮度。
- **入场**（`:1167`）：左侧蓝图改为 480ms（`Theme.motionSlow +
  Theme.motionNormal`）淡入 + 8px→0 上浮，`Theme.easingEmphasized`；
  登录卡仍为 180ms fade/0.985→1 scale。实测 72ms 时蓝图仍透明过渡但
  用户名已可输入，不为动画等待。
- **关闭动效**：三个循环都绑定 `running: Theme.motionEnabled &&
  blueprint.visible`；`settleBlueprintMotion()`（`:64`）停止入场并把 blueprint
  置 1、扫描带/命中环/脉冲/导轨隐藏或归零。运行中关闭立即收尾，重新开启
  从起点重启循环；尺寸变化导致蓝图隐藏时也会停，不后台空转。

### 切页与侧栏：提升可感知度，而不是堆装饰

- `MainContent.changeIndex()`（`ui/qml/MainContent.qml:260`）把原来的
  180ms/±6px 改为 300ms/±12px 的方向性新页入场，同时 opacity 0→1。前进
  自下而上、后退自上而下，`currentIndex` 与焦点仍立即切换，位移只挂
  `Translate`，不进入布局，不缓存旧页、不延迟业务；motion=0 时直接切页，
  不产生透明闪帧。连续快速切页会重启到最新方向；动画中关闭也立即落到
  终态。
- `NavigationItem`（`ui/qml/components/NavigationItem.qml:38`）：选中底色
  与 hover 拆成两层，hover 仍 100ms、选中 180ms；左侧选中脊固定 2px 宽，
  不再让宽度跳变，改为 `scale 0.35→1` + `opacity 0→1` 的中心展开，时长
  180ms。所有状态仍即时生效，motion=0 时 Behavior 时长为 0。
- `NavigationSidebar`（`ui/qml/components/NavigationSidebar.qml:68`）的
  展开/收起宽度动画从 180ms 调到 300ms + `easingStandard`，让整个导航栏
  的形态变化可感知；64/170px 尺寸、显隐逻辑、裁剪和焦点均未改。

### 回归保护与验证

- `tests/qml_components_load_test.cpp:610` 新增
  `loginBlueprintMotionIsVisibleAndHonorsPreference`，用真实 `QQuickView`
  加载 LoginPage：
  - 开启动效时轮询验证扫描带 y、信号脉冲 Translate.y、能力导轨
    Translate.x 均持续变化，并在一个扫描周期内验证准星命中环 opacity
    范围 >0.3；
  - 以临时 `Setting.json` 写入 `ui.motionScale=off` 后重新加载，验证扫描带
    opacity/y、信号脉冲 opacity/y、能力导轨 x 均为 0，等待后仍不移动。
  `QmlComponentsLoadTest` 套件 **11 passed / 0 failed**。
- 原 `motionPolishUsesTokensAndRespectsPreference`
  （`tests/qml_components_load_test.cpp:456`）把 LoginPage、MainContent、
  NavigationItem、NavigationSidebar 纳入扫描：禁止硬编码 duration、绕过
  motionScale 的 `Theme.duration*`、十六进制颜色，并锁定登录扫描对象名、
  切页 12px 方向和选中脊 scale 动画。
- 离屏目检 1280×800 浅/深色与 1024×700 登录页：扫带与命中环明显可见，
  标题、图例、准星标注、信号路径和能力文案均无遮挡；1024×700 下导轨与
  当前通道位置对齐。重新构建后的 RunPage 图像窗图标 13px 抓帧四角完整。
- `qmllint -I build` 检查 IconCatalog、LoginPage、MainContent、
  NavigationItem、NavigationSidebar 零告警；`python3 tools/i18n-check.py .`
  1403 条全译；主 `build` 与 Qt Creator kit 的 `appMachineVision` 均增量
  编译成功（kit 日志确认重新生成了 IconCatalog_js.cpp 和 LoginPage 等改动
  的 qmlcache）。
- `ctest --test-dir build --output-on-failure`：**5/5 通过**（130.36 秒）；
  `machinevisionTests` 73 套件 **520 PASS / 0 FAIL / 1 SKIP**。

## 114. 反馈修复：全站浮层移除外扩灰晕（第 114 轮）

### 根因

- `FluentElevation` 用 5 层向外扩张的半透明描边模拟投影。小尺寸控件上像
  柔和阴影，但在模态弹窗和大尺寸面板周围会显出一圈可见的灰色环带；
  `ScriptActionDialog` 上尤其明显。
- Qt Quick Controls 在 `Basic` 样式下没有额外投影，问题只来自项目内
  `FluentElevation` 的绘制层，不需要调整弹窗遮罩或内容区。

### 修改

- `ui/qml/components/FluentElevation.qml:7` 改为不绘制的兼容层：保留
  `level`、`verticalOffset`、`shadowColor`、`target` 四个属性以维持调用点
  兼容，但根元素固定 `width: 0`、`height: 0`、`visible: false`，且无任何子项。
  全站 21 个 QML 文件中剩余的 31 处调用因此统一失效，不再绘制外扩描边。
- `ui/qml/dialogs/ScriptActionDialog.qml:108` 删除该弹窗单独的
  `FluentElevation` 调用；背景只保留 `Theme.surfaceRaised`、
  `Theme.dialogRadius` 与 1px `Theme.borderStrong` 边框。
- 浮层层级统一由 1px 语义边框、surface 色阶和模态遮罩承担。没有新增弹窗
  专用颜色或阴影令牌，也不再使用 `MultiEffect`、`DropShadow` 或分层描边。

### 回归保护与验证

- `tests/qml_components_load_test.cpp:243` 新增
  `floatingElevationRendersNoHalo`，实例化 `FluentElevation` 并锁定：
  `width = 0`、`height = 0`、`visible = false`、无子绘制项；同时检查
  `ScriptActionDialog` 不再单独引入 `FluentElevation`。`FluentElevation.qml`
  也加入通用组件加载清单。
- `QmlComponentsLoadTest` 套件 **12 passed / 0 failed**。
- 离屏复查 `ScriptActionDialog`：仅剩 1px 边框与标准模态遮罩，窗口四周
  无灰色环带；其他弹窗共用同一个不绘制组件，行为一致。
- `qmllint -I build` 检查 `FluentElevation.qml` 与 `ScriptActionDialog.qml`
  零告警；`python3 tools/i18n-check.py .` 1403 条全译；`git diff --check` 通过；
  主 `build` 与 Qt Creator kit 的 `appMachineVision` 均增量编译成功。
- `ctest --test-dir build --output-on-failure`：**5/5 通过**（115.40 秒）；
  `machinevisionTests` 73 套件 **521 PASS / 0 FAIL / 1 SKIP**。

## 115. 状态机空跑语义修正：轴运动与 IO 照常，仅跳过拍照与算法（第 115 轮）

### 根因

- 旧实现里 `StateMachineRunner::submitCondition` / `submitAction` 在
  `m_dryRun` 为真时直接跳过整个脚本执行，动作 worker 根本不入队。轴运动
  （移动脚本里的 `moveToPoint`）、IO、`raiseEvent` 全部被跳过，事件链走完一次
  就停在原地，看起来像“空跑跑一下就停了”，与“只停用相机和算法”的预期相反。

### 新语义

- 空跑 = 状态机图、转换条件、状态/转换动作脚本、轴运动、IO 与 `raiseEvent`
  循环全部照常执行；只有相机采集与算法/视觉函数被短路。
- 短路集中在脚本 API 层（`ScriptApi`）：
  - `capture` / `captureWithParams` 返回 1×1 白色 RGBA 图（`data.length===4`）、
    `imagePath` 为空串，并带 `ok:true`、`dryRun:true`、`skipped:true`，保证脚本
    后续对 `image.width` / `image.data` 的访问不崩。
  - `callProcess`、`aiInfer` 以及 `grayStats`、`colorStats`、`histogram`、
    `otsuThreshold`、`findBlobs`、`thresholdImage`、`morphology`、
    `findBlobsBinary`、`findLine`、`findCircle`、`createTemplate`、
    `matchTemplate`、`compareImages`、`decodeBarcodes`、`decodeBarcode`、
    `recognizeText`、`showOverlay` 返回形状兼容的 `ok:true, dryRun:true,
    skipped:true` 桩结果（如 `findLine` 带 slope/intercept/angle/cx/cy/rms/
    edgeCount，`findCircle` 带 cx/cy/radius/rms，`matchTemplate` 带
    x/y/w/h/score/cx/cy，`compareImages` 为 `pass:true`）。
  - 阵列拍照（`ArrayScan` 的 captureAction）在 `submitPointCapture` 里提前
    成功短路，不进入脚本；moveAction 照常真实执行。NG 降级保留
    `!m_dryRun` 守卫，空跑不会因 NG 判定中断。
- 空跑只是脚本运行期的临时标志：`StateMachineActionWorker::invokeScript`
  执行前把引擎置 `dryRun`，结束（含异常路径）恢复原值，不污染手动脚本页和
  后续正常执行。
- `running()` 只由“终止/停止”或故障停机清除；循环由脚本自身的
  `raiseEvent` 驱动，所以空跑会一直运行到用户点停止。脚本可用
  `image.dryRun === true`（或结果的 `dryRun` / `skipped`）判断当前为空跑。

### 修改点

- `src/algorithms/script/ScriptApi.h`、`src/algorithms/script/ScriptApi.cpp:415`：
  新增 `setDryRun` / `dryRun` 与 `dryRunImage`（`:1141`），各相机/算法入口头部
  短路。
- `src/algorithms/script/AlgorithmScriptEngine.h:59`、
  `src/algorithms/script/AlgorithmScriptEngine.cpp:219`：`Q_INVOKABLE
  setDryRun` / `dryRun` 转发到 `ScriptApi`。
- `src/execution/StateMachineActionWorker.h:31`、
  `src/execution/StateMachineActionWorker.cpp:175`：`evaluateCondition` /
  `runAction` 增加 `dryRun` 尾参；`invokeScript` 执行期置位并恢复。
- `src/execution/StateMachineRunner.cpp:1020`（`submitCondition`）与 `:1038`
  （`submitAction`）：删除 `m_dryRun ||` 整段跳过，把 `m_dryRun` 下传 worker；
  `submitPointCapture` 在拍照动作配置检查之前加入空跑短路（`:1537`）；
  `machineContext`（`:1362`）继续带 `dryRun` 字段。
- `ui/qml/pages/StateMachinePage.qml:1601`：工具栏切换提示改为“空跑模式：
  轴运动与 IO 正常执行，跳过拍照和算法，运行到停止”；`ui/qml/Language.qml:320`
  新增对应英文（i18n 1403 条全译）。
- `tests/state_machine_runner_test.cpp:477` / `:574` / `:600`：新增三个回归用例。

### 回归保护与验证

- `dryRunExecutesMotionButSkipsVisionCalls`：600ms 慢相机 + 模拟轴点位
  P1(X=12)；脚本断言 `capture` 返回 1×1 白色图（`data.length===4`、
  `image.dryRun===true`、`image.skipped===true`），`callProcess` /
  `grayStats` / `findLine` 返回 `ok:true, dryRun:true, skipped:true`；
  `moveToPoint('P1')` 真实执行（X=12.0），整动作耗时 <450ms（证明没等慢相机）；
  `raiseEvent('done')` 正常进入 done，`runner.running()` 仍为 true，最后
  `stop()` 才停。
- `dryRunSkipsArrayCaptureAction`：`scanDocument("stop")` 的 captureAction
  返回 false 也不影响；空跑下三个点全部 ok 并回到 done，`running()` 仍为 true。
- `dryRunLoopRunsUntilStopped`：A→B→A 互转循环（tickA 为 delay(12) +
  `raiseEvent("next")`，tickB 为 `raiseEvent("back")`），transitionSpy ≥3；
  `stop()` 后计数不再增长。
- 定向 `QT_QPA_PLATFORM=offscreen ./build/machinevisionTests
  StateMachineRunnerTest`：**21 passed / 0 failed**（原 18 + 3）。
- 主 `build` 与 Qt Creator kit（`build/Qt_6_10_3_for_macOS-Debug`）的
  `appMachineVision` 均编译成功。
- `ctest --test-dir build --output-on-failure`：**5/5 通过**（119.69 秒）；
  `machinevisionTests` 73 套件 **524 PASS / 0 FAIL / 1 SKIP**；
  `git diff --check` 通过。

## 116. 默认工作区重构：单轴 + 三路 IO 的最小检测循环（第 116 轮）

### 根因与目标

- 旧默认流程仍拆成“直线查找 / 圆查找”两个结果窗，没有把拍照作为独立状态，
  默认 `X` 轴也还是软件模拟轴，不能直接配合设备模拟器验证真实 Modbus 流程。
- 出厂初始化与状态机页的“无文件兜底”各维护一套文档，导致新空环境和旧数据
  升级后的默认流程可能分叉。
- 本轮把默认配置收敛为一条可联调闭环：等待启动 → X 轴进入拍照位 → 拍照 →
  圆查找 → 直线查找 → 退回原点 → 等待下一次启动，只保留一个结果图像窗。

### 新默认配置

- `ui/qml/logic/DefaultWorkspace.js` 统一提供状态、转换、动作脚本、默认布局
  与初始化；状态为 `wait / move / capture / circle / line / home`，事件为
  `start / moved / captured / circleDone / lineDone / homed`。
- 默认 IO 均绑定 `modbus1`、高有效、上升沿触发并自动复位：
  启动 = 保持寄存器 0 bit0，暂停 = 保持寄存器 1 bit0，急停 = 保持寄存器 2 bit0。
- 默认只有一个 X 轴：关闭“模拟轴”，绑定 `modbus1`（`127.0.0.1:15020`，从站 1）；
  目标/反馈位置共用 100-101（32 位、高字在前），命令 200，完成 300=1，
  点位 `photo=100`、`home=0`。后续手动新增的轴仍默认是模拟轴。
- `camera1` 存在时调用实时采集；无相机或采集失败时回退到
  `Images/Default/Inspection/capture.png`。圆与直线在同一张结果图上检测，
  最终叠加显示两个轮廓、中心点与 OK/NG。
- 空跑分支按运行器注入的 `dryRun` 直接跳过采集、圆查找和直线查找；轴运动、
  IO、事件链与退回原点照常执行，不生成假检测项或 OK/NG 判定。

### 初始化、迁移与文档

- `src/motion/MotionManager.cpp` 的 `defaultAxes()` 改为上述真实 Modbus X 轴；
  `FileConfig::ensureDefaultSampleImages()` 生成单张 `capture.png` 样图。
- `StateMachinePage::loadMachine()` 的无文件兜底改用同一份
  `DefaultWorkspace.buildStateMachineDocument()`。
- `default.workspace.seeded` 升为 `2`：全新环境直接播种；标记为 `1` 且状态机仍是
  未修改的旧版双图流程时自动升级，其他自定义状态机保留。
- 新增 `docs/default-workspace.md`，给出流程、IO/轴地址表和模拟器六步配置；
  `docs/motion-axes.md`、`docs/io-debugging-and-control.md` 与模拟器界面同步指引。

### 测试与验证

- `DefaultConfigTest` 覆盖首启流程、单结果窗、真实 Modbus 轴、相机样图回退、
  圆/直线综合判定、正确退回原点、空跑跳过视觉且不产生假结果、旧默认升级与
  自定义配置保留。
- 运动、状态机与压测用例中原本依赖“默认轴是模拟轴”的场景改为显式保存
  `simulate=true`；真实默认 Axes 的 `simulate=false / modbus1` 另由回归断言锁定。
- 主 `build`、`appDeviceSimulator` 与 Qt Creator kit 的 `appMachineVision`
  均编译成功；i18n 检查、`qmllint`、`git diff --check` 通过。
- `ctest --test-dir build --output-on-failure`：**5/5 通过**（117.11 秒）；
  `machinevisionTests` 73 套件 **525 PASS / 0 FAIL / 1 SKIP**。

## 117. 点动停止按钮紧凑化并消除显隐抖动（第 117 轮）

### 根因

- 运动页“点动”标题中的停止按钮用 `visible` 直接控制显隐。按钮高 28px，
  隐藏后 `FluentPanelHeader` 的隐式高度退回标题文字高度，导致每次进入忙碌态
  都把下方分隔线和“轴参数”区向下顶，停止后又弹回。

### 修改

- `ui/qml/panels/MotionAxisEditor.qml` 为停止按钮增加固定的 `58×24` 槽位；
  运行态只控制槽位内部按钮的显隐，不再参与标题行高度计算。
- 停止按钮本身同步缩为 `58×24`，保留图标、文字、危险色和点击区域，比原
  `28px` 高度更紧凑；其余按钮尺寸不变。
- 固定槽位同时占住标题右侧宽度，所以忙碌态切换时“作用轴 X”、按钮位置和
  下方内容都不会横向或纵向跳动。

### 验证

- 用 `uiShot` 离屏渲染忙碌态点动面板，确认停止按钮尺寸、图标与标题行比例正常。
- `tests/motion_page_test.cpp` 新增
  `jogStopButtonDoesNotShiftAxisParameters`：记录空闲态轴参数区的场景 Y 坐标，
  切换 `busy=true/false` 后断言 Y 坐标变化小于 `0.01px`，并锁定槽位与按钮为
  `58×24`。
- `MotionPageTest`：**15 passed / 0 failed**；主 `build` 与 Qt Creator kit 的
  `appMachineVision` 均编译成功；`qmllint`、i18n 与 `git diff --check` 通过。
- 全量 `ctest` 复核时，本机正在运行的应用模拟器占用了默认端口 `15020`；
  `DefaultConfigTest`、`IoStartExampleTest`、`LoginFlowTest` 因此报
  “The bound address is already in use”，其余套件均通过。未终止用户进程。

## 118. 视觉工具从状态机迁回图像窗口脚本（第 118 轮）

### 根因与职责边界

- 第 116 轮为了让默认闭环先跑通，把 `capture / findCircle / findLine`
  直接写进了 `capture / circle / line` 三个状态的进入动作。这违反了既有的
  “状态机编排运动、IO、事件；AlgoN 窗口脚本负责采图、ROI 与视觉工具”分层。
- 状态机脚本工作线程与窗口脚本工作线程各有自己的结果区、判定和结果图。
  视觉工具留在状态动作里时，运行页图像窗口只能读取状态机的后台镜像，
  用户在窗口脚本编辑器里改卡尺也不会影响默认流程。
- `StateMachineDocuments.js` 还残留一份不再被运行路径使用的旧
  `defaultSimpleInspectDocument()`，同样把采图与算法写在状态动作中，容易继续
  误导编辑器示例；本轮一并删除，默认文档只保留 `DefaultWorkspace.js` 一个来源。

### 新执行链

- 状态定义新增 `windowScriptIndex`（`-1` 不绑定）与
  `windowScriptDoneEvent`（默认 `inspected`）。默认流程收敛为四态：
  `wait / move / inspect / home`；只有 `inspect` 绑定图像窗口 0。
- 状态机进入动作真正完成后，由 `StateMachineRunner` 异步发出一次
  `windowScriptRequested(index, doneEvent, dryRun)`。运行页只负责启动对应
  `AlgoN` 并把 `dryRun` 作为一次性上下文传入；脚本结束后回送
  `postEvent(doneEvent, { ok })`。视觉脚本不再自行 `raiseEvent()`，也不会出现
  “状态刚变化但进入动作尚未结束”的启动竞态。
- 运行页把绑定的窗口设为当前焦点。脚本仍由 `ScriptManager` 在独立工作线程
  执行；其 `viewAt(index)` 继续是图像窗口唯一的数据源，负责结果图、判定与错误。
- 空跑只跳过窗口脚本内的拍照、圆查找和直线查找；轴运动、IO、状态转换与退回
  原点照常执行，脚本返回后仍由上面的完成事件继续流转。

### 默认配置与编辑器

- `default.workspace.seeded` 升为 `3`。全新环境写入
  `Scripts/default_inspect.js`，并把 `Algo0` 保存为不带后缀的
  `default_inspect`；脚本包含 `camera1` 采集、`capture.png` 回退、圆/直线卡尺、
  `mapPixel`、叠加图、检测项和 OK/NG。旧的 `default_line_find` /
  `default_circle_find` 绑定会清理。
- `seeded=2` 的出厂六态循环与 `seeded=1` 的双图循环分别按结构/动作特征识别；
  只有仍是出厂流程时才升级。自定义状态机、自定义 `Algo0` 脚本与已有连接继续保留。
- 状态机页的“动作”区新增“图像窗口脚本”和“脚本完成事件”下拉框；事件从当前
  迁移事件中选择。`StateMachinePage` 从运行页同步 `windowCount`，不会提供不存在的窗口。
- `docs/default-workspace.md` 已改写为“运动状态机 + 图像窗口脚本”，包含脚本绑定、
  相机替换、空跑和 v1/v2 → v3 迁移说明。

### 验证

- 新增 `AlgorithmManagerTest` 回归：在无 PLC 环境下实际执行生成的
  `default_inspect.js`，验证采集失败回退、圆/直线、叠加结果图、检测项、判定与
  空跑；另一用例用 QJSEngine 驱动 `seedWorkspace()`，验证 `seeded=2` 六态默认
  文档升级到四态、脚本落盘和 `Algo0` 改绑。
- 新增 `StateMachineRunnerTest::requestsWindowScriptAfterEntryAction`，锁定窗口
  脚本请求只在进入动作完成后发出、只在对应状态仍活动时发出，并正确携带空跑上下文。
  `RunPageTest::stateDrivenWindowScriptHandshake` 锁定启动 `AlgoN`、传入脚本文本、
  完成后回送事件和 `{ ok }` 载荷。
- 通过：`AlgorithmManagerTest` **8**、`StateMachineRunnerTest` **22**、
  `RunPageTest` **24**、`StateMachinePageTest` **28**、
  `ApplicationRecipeFlowTest` **6**、`WindowScriptThreadTest` **5**；
  `ctest -R 'i18n_literals|plugin_load_smoke'` **2/2**。
- 主 `build` 与 Qt Creator kit `build/Qt_6_10_3_for_macOS-Debug` 的
  `appMachineVision` 均编译成功；`qmllint`、i18n（1408 条）、`git diff --check`
  通过。状态机编辑面板已用 `uiShot` 离屏渲染确认新增下拉框与说明不溢出。
- 本机用户正在运行的 `appDeviceSimulator`（PID 14387）占用 `15020`，因此未终止
  进程重跑会自行绑定该端口的 `DefaultConfigTest / IoStartExampleTest /
  LoginFlowTest`；默认脚本、迁移与握手已分别由上面的无 PLC 用例覆盖。

## 119. 状态机右栏：窗口脚本绑定后的横向溢出与窄栏字段修复（第 119 轮）

### 根因

- 选中绑定了图像窗口脚本的状态（v3 默认流程的“图像检测”，`windowScriptIndex = 0`）
  时，“动作”区把“图像窗口脚本”和“脚本完成事件”并排放进 `RowLayout`，两个下拉
  各固定 `Theme.fieldMediumWidth`（200px），最小宽度 410px，把右栏整列撑宽。
  结果就是右半截表单被面板裁掉、滚动条压在内容上，甚至“加入动作”文字看起来
  像右对齐（整列比视口宽，居中文字落到了可见区域右侧）。
- `linkedValueIndex()` 用 `options[i].value || ""` 归一化候选值，把合法索引 `0`
  （图像窗口 1）误当成空串，绑定到窗口 1 的状态在“图像窗口脚本”下拉里显示为空白。
- 英文 + 属性栏 272px 时：`IO 映射` 卡片的标题/计数文本不可收缩，把“IO 调试”
  按钮挤出卡片；`ArrayScanEditor` 的“Array Capture”标题与状态文字重叠。
- 滚动条按 10px 预留，但 `FluentScrollBar` 的固定通道是 12px。

### 修复

- `StateInspectorPanel.qml`：两个窗口脚本字段改为“标签在上、全宽下拉在下”的
  上下排列并去掉固定 200px 宽度；`linkedValueIndex()` 显式区分空值与数字 `0`；
  滚动内容宽度改为 `availableWidth - 12`。寄存器写入区统一为 `FormRow`
  （新增“连接”标签，无连接时显示“暂无已创建连接”并禁用），地址/值与其它表单
  左侧对齐；“IO 映射”卡片标题/计数允许省略，按钮文案改为“IO 调试”（与导航同名，
  比“前往 IO 调试”短，窄栏下计数可完整显示）。
- `ArrayScanEditor.qml`：标题与状态拆成上下两行（必要时省略），英文窄栏下状态
  不再压到标题上，开关垂直居中。
- 新增 `StateMachinePageTest::inspectorFitsWhenWindowScriptIsBound`：在 1024×900
  窗口（属性栏 272px）加载绑定 `windowScriptIndex = 0` 的状态，断言下拉
  `currentIndex == 1`、`displayText == "图像窗口 1"`、`linkedValueIndex([-1,0,1], 0) == 1`，
  并遍历右栏滚动内容的所有可见项，要求中英文下最右边缘都不越过视口。

### 验证

- `StateMachinePageTest` **29/29** 通过（新增 1 条）；`qmllint` 无告警；
  `tools/i18n-check.py` 1407 条通过；`git diff --check` 干净。
- `uiShot` 以 1024×900 与 1440×900 渲染 `StateMachinePage`（真实 v3 默认状态机、
  选中“图像检测”），深色/浅色、中/英、折叠/展开“时序”、选中迁移、开启阵列拍照
  均检查过：滚动条只在右侧 12px 通道内，字段与按钮不再被裁切。
- 主 `build` 与两个 Qt Creator kit（`build/Qt_6_10_3_for_macOS-Debug`、
  `build/Qt_6_10_3_for_macOS_qt_qt6-Debug`）的 `appMachineVision` 已重新编译。

## 120. 状态机右栏：折叠区标题的鼠标焦点描边（第 120 轮）

### 现象

点击“时序”（以及“基本”“动作”、迁移列表行）后，整行出现一个橙色圆角描边，
看起来像输入框获得焦点；描边还会向外扩 2px，盖住上方分隔线、右边缘比字段
多出约 4px。

### 根因

- `InspectorSection` 的标题 `MouseArea.onClicked` 调用了
  `sectionHeader.forceActiveFocus()`，鼠标点击也会让标题获得 `activeFocus`，
  焦点环（`Theme.focusRingOuter`）常驻显示。
- 焦点环用 `anchors.margins: -2` 画在标题矩形外面，窄栏下越过内容列右边界并
  压到上方分隔线和下方字段。
- 迁移列表 `transitionRow` 同样是点击即 `forceActiveFocus()`，并把边框加粗到
  2px 橙色。

### 修复

- `InspectorSection` 标题由 `Rectangle` + `MouseArea` 改为 `AbstractButton`：
  鼠标点击仍会接管焦点（让正在编辑的字段失焦提交），但只有键盘 Tab 聚焦时
  `visualFocus` 才为真，焦点环不再在鼠标点击后常驻；空格沿用按钮内建行为，
  额外补上 Basic 风格不处理的回车/小键盘回车。读屏 `onPressAction` 保持不变。
- `transitionRow` 同样只在键盘聚焦时显示焦点环（`keyboardFocus && activeFocus`）：
  鼠标按下清除该状态，点击只负责选中，不再把边框加粗到 2px 橙色；
  键盘 Tab、回车/空格、读屏 `onPressAction` 保持不变。
- 焦点环改为画在标题/行矩形内部（1px `Theme.focusRingOuter`，圆角与控件一致），
  不再外扩，也不改变边框宽度引起相邻项位移。
- 给三个折叠区标题补 `sectionKey` + `objectName`（`inspectorSectionHeader_basic`、
  `..._timing`、`..._actions`），供测试与无显示环境定位。
- 新增 `StateMachinePageTest::inspectorSectionFocusRingIsKeyboardOnly`：键盘聚焦
  “时序”标题后焦点环可见且完全落在标题矩形内，空格/回车均可切换展开并保持
  焦点环；鼠标点击后标题获得焦点、切换展开，但焦点环不显示。

### 验证

- `StateMachinePageTest` **30/30** 通过；`qmllint` 无告警；
  `tools/i18n-check.py` 1407 条通过；`git diff --check` 干净。
- `uiShot` 1024×900 离屏渲染确认：焦点环与字段左右边界对齐、不再盖住分隔线。
- 主 `build` 与两个 Qt Creator kit 的 `appMachineVision` 已重新编译。

## 122. 底栏长错误可滚动查看与告警弹窗布局修复（第 122 轮）

### 现象

- 运行报错时，底栏 28px 状态区里直接塞入带换行的脚本错误
  （`Line 7, column 1: Error: …` + `%entry@:7` 堆栈），文本折成两行撑出底栏
  并被窗口底边裁掉；鼠标悬停的 Tooltip 也只能看、不能滚动或复制。
- 顺带排查 `Logger.lastErrorMessage` 的另一个展示面“恢复前确认告警”弹窗：
  长错误把下方可滚动的告警列表和按钮挤出 380px 弹窗之外。根因是 3 处说明
  Label 只写了 `lineHeight: Theme.lineHeightBody` 却漏了
  `lineHeightMode: Text.FixedHeight`，Qt 把 20 当成字号倍率，单行高度放大 20 倍；
  `ScriptPage` 的“放弃未保存修改”弹窗有同样漏写。

### 修复

- `BottomBar.qml` 状态区改为单行摘要：只显示第一条非空行
  （`statusDetailFirstLine`），`Text.NoWrap` + `maximumLineCount: 1` +
  `elide: Text.ElideRight`，多行堆栈不再影响底栏高度。
- 状态区改为 `AbstractButton`：文本被截断或存在后续行时出现 `chevronUp` 提示、
  悬停底色与手型光标，Tooltip 改为“点击查看完整信息”；支持 Tab 聚焦、
  空格/回车打开，读屏角色在可展开时才为 Button；无详情时保持 `NoFocus`。
- 新增底栏上方浮层 `statusDetailPopup`：首行主错误按级别着色（错误红 / 告警黄 /
  普通正文），堆栈等后续行以弱化等宽字展示；消息框最小 44px、封顶
  `min(176, 窗口高 - 160)`（不低于 72px），超出后由 `ScrollView` +
  `FluentScrollBar` 内部滚动，并显示“滚动查看完整内容”提示。
- 浮层头部提供“复制”（写入完整多行文本并短暂显示“已复制”）与关闭按钮；
  有告警且当前角色具备 `system.diagnose` 权限时，底部提供“打开诊断页”
  （关闭浮层后发出 `diagnosticsRequested`）。Esc 或点击空白处关闭；
  每次打开把滚动位置复位到顶部。`errorChip` 的 Tooltip 精简为
  “点击打开诊断页”，不再塞入不可滚动的整段错误。
- `Language.qml` 新增 6 条中英文案（错误详情 / 告警详情 / 状态详情 /
  点击查看完整信息 / 滚动查看完整内容 / 打开诊断页）。
- `StateMachinePage.qml` 的“恢复前确认告警”弹窗：补齐 3 处
  `lineHeightMode: Text.FixedHeight`；把 `Logger.lastErrorMessage` 从无上限换行
  Label 改为封顶约 3 行（30–62px）的 `dangerSoft` 滚动框（自带
  `FluentScrollBar`），下方完整告警列表保持 `fillHeight` 可滚动、长词可断行；
  补 `objectName`（`resumeAlertsDialog` / `resumeAlertsLastErrorBox` /
  `resumeAlertsLastErrorScroll` / `resumeAlertsListScroll` 等）供回归测试定位。
- `ScriptPage.qml` 的“放弃未保存修改”弹窗说明 Label 同样补
  `lineHeightMode: Text.FixedHeight`。
- 新增测试：
  - `BottomBarTest::longMultilineMessageStaysSingleLineInBar`：多行错误只显示首行、
    `lineCount == 1`、出现可展开指示；短状态不出现指示且不进 Tab 链。
  - `BottomBarTest::detailPopupScrollsLongMessageAndCopies`：点击状态区打开浮层、
    首行/堆栈分段、高度封顶且内容可滚动、复制完整多行文本、诊断按钮可见并在
    点击后关闭浮层并发信号；测试夹具改为真实窗口并登录临时权限目录（结束登出）。
  - `StateMachinePageTest::resumeAlertsDialogKeepsLongErrorScrollableAndInsideDialog`：
    多行堆栈封顶约 3 行并可滚动、下方告警列表仍有可滚动高度、所有布局子项
    均位于弹窗内容区内。

### 验证

- `BottomBarTest` **6/6**、`StateMachinePageTest` **32/32**、
  `FocusVisualTest` **4/4** 通过；`qmllint` 无告警；
  `tools/i18n-check.py` 1417 条全绿；`git diff --check` 干净。
- `uiShot` 1280×720 离屏渲染确认：深/浅主题与中/英文下，底栏单行摘要 +
  `chevronUp`；两行脚本错误浮层随内容自适应（约 110–150px）；18 行堆栈浮层封顶 176px、
  右侧滚动条与“滚动查看完整内容”可见；短状态无展开指示。
- “恢复前确认告警”弹窗离屏渲染确认：最近错误框封顶并出现独立滚动条，
  告警列表保留约 140px 可滚动高度，取消/确认按钮完全位于弹窗内。
- 主 `build` 与两个 Qt Creator kit 的 `appMachineVision` 已重新编译。

## 121. 状态机右栏：长条件脚本的多行内联编辑与放大编辑（第 121 轮）

### 现象

迁移编辑区的“条件”只有一个单行输入框（`FluentTextField`），稍长的 JS 表达式只能
横向滚动；相邻的“动作”已有 `CodePreview` + 放大编辑弹窗，条件没有对应能力。
排查时还发现：点击“名称 / 事件 / 条件 / 运动目标”等已有内容的输入框时，文本会被
清空并写回模型（点击后失焦即可复现）。

### 根因

- 条件字段是单行 `FluentTextField`，没有多行展示或弹窗编辑入口。
- 这些可编辑字段用 `Binding on text { when: !field.editing; restoreMode:
  Binding.RestoreBindingOrValue }` 做“模型 → 输入框”同步。Qt 6 中绑定停用会把属性
  回退到绑定生效前的值（组件创建时为空串），因此焦点进入、`editing` 变 true 的
  瞬间文本被清空；`onTextChanged`/失焦提交再把空串写回模型。

### 修复

- 条件区改为“标签行 + 自适应多行编辑框”：标签行右侧提供“放大编辑”按钮
  （`expand` 图标，Tooltip/读屏名“放大编辑条件”）；编辑框使用带语法高亮的
  `FluentTextArea`，按内容行数自适应高度（最小 46px、上限 140px），超出后在框内
  滚动（`FluentScrollBar`，TextArea 在 `ScrollView` 中编辑时自动滚到光标）。
- 圆角外框、聚焦边框与底部强调线移到外层 `conditionFrame` 固定绘制，超出封顶时
  不再裁掉底边和圆角；Tab/Shift+Tab 在内联框里切换焦点而非插入制表符。
- “放大编辑”打开复用 `ScriptActionDialog`（语法高亮、函数帮助、参数辅助、Esc
  取消、Ctrl/Cmd+Enter 保存），标题“编辑迁移条件”，说明“条件为 JavaScript 表达式，
  返回真值时通过迁移…”，保存后写回 `transition.condition`。
- 状态机右栏的 `titleField`、`motionTargetField`、`eventNameField`、`conditionField`
  的 `Binding.on.text` 改为 `restoreMode: Binding.RestoreNone`：编辑期间保留当前
  文本，失焦后由模型值重新同步，不再点一下就清空。
- `Language.qml` 新增 4 条中英文案（“放大编辑”“编辑迁移条件”“放大编辑条件”及
  条件弹窗说明）；`ScriptActionDialog` 的编辑区与保存按钮补 `objectName`。
- 新增 `StateMachinePageTest::transitionConditionSupportsLongMultilineEditing`：
  覆盖短条件最小高度、名称/事件/条件聚焦不清空、多行条件失焦提交、140px 封顶 +
  内部滚动 + 不越出右栏，以及点“放大编辑”→ 弹窗载入当前条件 → 保存新多行文本 →
  模型与内联框同步。

### 验证

- `StateMachinePageTest` **31/31** 通过；`qmllint` 无告警；
  `tools/i18n-check.py` 1411 条通过；`git diff --check` 干净。
- `uiShot` 1024×900 离屏渲染确认：空条件（占位提示）、6 行条件（自适应增高到
  135px）、超长条件（封顶 140px + 内部滚动条、圆角外框完整）、放大编辑弹窗，
  以及英文浅色主题下“Condition / Edit at full size”均在 272px 右栏内不裁切。
- 主 `build` 与两个 Qt Creator kit 的 `appMachineVision` 已重新编译。

## 123. 运行看板启动与状态机故障锁存的补齐（第 123 轮）

### 现象

复位急停后，运行看板「启动」按钮点击无反应；到状态机页点「运行流程」后，
再回看板点「启动」就能跑。日志（`build/Qt_6_10_3_for_macOS-Debug/Logs/`）显示：
21:23:02 进入动作失败「移动到拍照位失败：X 轴运动启动失败：未配置 Modbus TCP 地址」
→ 状态机锁存 `faulted`；21:24:45 解除急停只清了急停锁存；21:25:18 点「运行流程」
（`loadDocument` 会 `setFaulted(false)`）后才恢复。

### 差距与根因

- 运行看板「启动」(`RunPage.startOrResume`)：暂停中走 `ExecutionController` 恢复；
  未运行时调用 `stateMachineRunner.start()` 从初始状态启动，补发 `start` 事件并
  启动非状态驱动的窗口脚本。`startAvailable` 在 `runner.faulted` 时返回 false，
  按钮被禁用、只有悬停 Tooltip 显示原因，点击被代理层吃掉 → “点了没用”。
- 状态机「运行流程」(`StateMachinePage.startMachine`)：保存未存改动后
  `synchronizeRunner()` → `loadDocument()` 重新载入编辑器模型，`loadDocument`
  内部会 `stop()` 并 `setFaulted(false)`，因此顺带清掉了故障锁存；随后 `start()`
  只进入初始状态（默认 `wait`），不补发 `start` 事件。
- 急停锁存（`emergencyLatched` / `executionController.emergencyStopActive`）与
  状态机故障锁存（`stateMachineRunner.faulted`）是两套独立锁存，复位急停不应
  越过故障确认。

### 修复

- `RunPage.qml` 新增 `runnerFaulted` / `runnerFaultMessage`：故障锁存时启动按钮
  保持可点（不再静默禁用），控制区显示红色提示“状态机故障未复位，点击「启动」
  确认后重新启动”；`executeActionHint` 同步说明；复位急停时若仍有故障，提示
  “急停锁存已解除；状态机故障未复位，点击「启动」确认后重新启动”。
- 点「启动」/F5 在故障锁存时先打开 `faultResetPopup`：展示故障原因（封顶 78px
  可滚动等宽文本）、确认后调用 `acknowledgeFault()` 并沿用正常启动流程（从初始
  状态 `start()` + 补发 `start` 事件 + 启动窗口脚本）；无权限时显示“当前用户无权
  确认故障”且不启动。提取 `launchRun()` 复用启动主路径。
- `Language.qml` 新增 8 条中英文案（确认状态机故障、确认并启动等）。
- 新增 `RunPageTest::faultedRunnerRequiresConfirmationThenRestarts`：覆盖故障时
  按钮可点与提示、点启动只弹框不启动、无权确认不启动、确认后 `acknowledgeFault`
  + `start` + `postEvent("start")`、复位急停后故障未确认仍提示并弹框（用真实
  `QQuickView` 窗口验证 Popup `opened`）。

### 验证

- `RunPageTest` **25/25**、`StateMachinePageTest` 32/32、`FocusVisualTest` 4/4、
  `NavigationSidebarTest` 8/8、`RunDashboardWidgetTest` 3/3、`BottomBarTest` 6/6；
  `qmllint` 无告警；`tools/i18n-check.py` 1425 条全绿；`git diff --check` 干净。
- `uiShot` 1280×720 离屏渲染确认：故障态右栏显示红色“故障未复位”提示、启动按钮
  可点，确认弹窗标题/说明/可滚动故障原因（含多行脚本堆栈）/取消/确认并启动排版正常。

## 124. 运行工作区与参数编辑回归巡检

- 运行看板的长提示可在控制区内滚动、选中复制或用 Page Up / Page Down 翻页。小窗口内仍可查看下方状态与运行数据。
- 图像窗口保留单行错误摘要和分辨率，完整脚本堆栈及加载失败路径可展开查看。详情打开期间，Shift+F5 仍可触发全部停止。
- 切换迁移时提交原迁移的事件或条件草稿。放大编辑固定保存到打开时的目标。弹窗随窗口收缩，正文可滚动，保存和取消保持可见。
- 连接、运动、标定与脚本参数表单聚焦时保留当前内容，只查看后离开保留原始数值精度。多轴点位坐标区独立滚动，采集与移动操作保持可见。
- 已查看深浅主题和中英文离屏渲染。相关界面回归、QML 静态检查、翻译检查与三个插件冒烟测试通过。主构建与两个 Qt Creator kit 已重新编译。

## 125. 配方发布部署与标定设备核验闭环

- 配方页补齐发布前检查、不可变发布版本历史、回滚审计版本、校验和失败标记、
  部署包导出/检查/草稿导入、现场端点与凭据绑定，以及整站备份/恢复确认。
  部署包明确不携带连接端点和凭据；后端在 `credentialRequirements` 中写入
  `connectionName` / `connectionIndex`，避免多连接时按稀疏站点列表索引导致绑定串线。
- 导入合并现场绑定时只把真正声明了端点或凭据要求的连接列入缺失项，未声明绑定的
  本地连接不再产生误报；`missingSiteBindings` 在全量绑定后为空。
- 标定页补齐设备绑定指纹与版本、设备变化/ROI 变化阻断、独立样本核验表单和历史
  记录；重新保存方案会提升版本并使旧核验失效，独立样本通过后才标记为可投入生产。
  设备与生产状态拆分为“设备匹配 / 设备已变化 / 未绑定方案”和“待核验 / 可投入生产 /
  阻止生产”，避免两条同义黄色告警。
- 补齐配方、标定及生产数据质量规格/工位运维文案，`tools/i18n-check.py` 2042 条全绿；
  `RecipePage.qml`、`CalibrationPage.qml`、`Language.qml` 的 `qmllint` 无告警。
- `RecipePageTest` 7/7、`CalibrationPageTest` 14/14、
  `ApplicationRecipeTest` 8/8、`ApplicationRecipeVersioningTest` 5/5；
  发布后编辑只更新草稿，生产读取继续锁定不可变发布快照。
- 离屏检查覆盖 1280×900 / 1280×1320 / 1024×900、深浅主题与中英文：配方版本历史、
  部署包导入绑定弹窗（无光晕、四字段精确映射 `plc`）、标定设备绑定与核验区均无溢出
  或截断，长内容保留独立滚动。

## 126. 非算法功能补齐与通用生产记录模型

### 目标与边界

- 按非算法功能差距清单补齐生产追溯、配方发布、标定核验、离线复测、设备状态与
  交付验收等闭环，不修改直线/圆查找等算法实现。
- 多项目生产记录采用“固定核心信封 + 不可变版本模板 + 动态字段投影 + 事件账本/
  outbox”。设计、字段规则、迁移顺序和验收条件见
  [面向多项目的生产数据通用记录模型](production-record-model.md)。

### 已落地能力

- 本地生产账本新增 `record_templates`、`record_field_values`、`record_events`、
  修订谱系、质量规格、附件归档以及 PostgreSQL/MES/CSV 独立投递与重试；内置
  `default.workstation` 最小模板，支持按项目发布不可变模板版本、标准字段映射、
  类型校验和动态字段精确/数值范围查询。
- 新增启动就绪检查、工位握手、多视角采集作业协调器和采集诊断，覆盖重复帧、迟到、
  超时、取消、重试、单次生产记账及工位回传；运行页和诊断页显示门禁/作业状态。
- 新增离线会话存储与设备隔离脚本引擎；离线复测拒绝设备动作和生产写入，并保存
  输入指纹、结果、比较与导出记录。
- 配方补齐发布前检查、不可变版本/回滚、部署包校验导入和整站备份恢复；部署包不带
  凭据，导入时按连接名绑定现场端点。标定补齐设备/ROI 指纹、独立样本核验与历史，
  设备变化或方案改写会使旧核验失效。
- 新增交付验收清单、采集健康指标和工位运维清单；质量规格支持版本化 Cp/Cpk、
  规格限/控制限、越界告警、趋势图和导出。
- 界面补齐 `CaptureJobPanel`、`ProductionActionPanel`、`OfflineSessionDialog`、
  `QualitySpecDialog`、`StationOperationsDialog`，并接入运行、配方、标定、数据库、
  生产查询、图像浏览和诊断页面。

### 集成边界

- `CaptureJobCoordinator` 已实例化并绑定页面，但当前生产链路尚没有调用
  `startCaptureJob()`，因此作业面板默认保持空态。真正派发需要相机回调携带
  `jobId/viewId/requestId/attempt` 并明确唯一生产写入方；本轮移除了未完成的信号接线和
  重复实例，避免调用不存在的派发方法、超时误写 NG 或重复入库。
- 多视角并行作业、真实 PostgreSQL/MES/PLC/相机联调属于现场验收项。模板数据库迁移、
  配方/工位绑定、运行入口自动携带模板以及动态列查询/导出是后续最优先事项。

其中模板迁移、配方绑定、运行入口锁定模板与动态查询已在第 127 轮接入；最新边界以
第 127 节为准。

### 验证

- 定向测试：`ProductionJournalTest` 10/10、`CaptureJobCoordinatorTest` 13/13、
  `CaptureJobPanelTest` 8/8、`RunPageTest` 27/27、`PagesLoadTest` 4/4、
  `QmlComponentsLoadTest` 12/12；配方、标定、离线、质量、工位清单与交付验收相关
  套件均通过。
- 全量 `machinevisionTests`：87 个套件中 84 个通过；失败仅为
  `DefaultConfigTest`、`IoStartExampleTest`、`LoginFlowTest`，三者均在绑定测试端口
  `15020` 时与用户已运行的设备模拟器冲突，不是本轮回归。
- `MainContent.qml`、`RunPage.qml`、`DiagnosticsPage.qml` 的 `qmllint` 通过；
  `tools/i18n-check.py` 2042 条全部通过；`git diff --check` 干净。
- `build`、两个 Qt Creator kit 的 `appMachineVision` 均重新编译成功。

## 127. 通用生产记录与默认工位握手闭环（第 127 轮）

### 根因与目标

第 126 轮已有账本、模板和页面组件，但运行入口仍可能绕过模板锁定：配方不保存记录
模板，状态机直接写生产记录，PLC 工位握手没有默认地址，也没有把“工件开始/检测完成/
完成或中止”当作同一条生产生命周期。结果就是不同入口可能重复记账，模板升级无法保证
历史解释，PLC 拒绝工件后仍可能污染产量。

本轮把通用记录模型接到真实运行链，并把默认工作区升级到 v5。方案仍是“固定核心信
封 + 不可变版本模板 + 动态字段投影 + 事件账本/outbox”，不把项目字段不断加入核心列。

### 配方、模板与数据安全

- 配方的 `configuration.productionRecord` 成对保存 `templateId + templateVersion`，
  发布后冻结；配方页可选择已注册模板，应用或启动时解析已发布快照并锁定。运行中禁止
  切换配方，后续完成/检测事件不能改用另一模板版本。
- 开工、检测和结束写入模板版本/校验和、标定版本与指纹、逐相机标定戳、图像来源、
  运行模式和周期幂等键。运行层按周期 ID 防重复结算，周期结束事件只写一次。
- `ProductionJournal` 升到 schema v2：旧库迁移前备份，写入结构版本；未来版本或未知
  `user_version` 拒绝打开。模板注册严格检查字段名、标准映射、类型、范围、长度、
  正则、枚举和默认值，相同版本只能幂等重复注册，内容变化必须发布新版本。
- 配方配置应用改为分段校验与快照回滚，失败时恢复应用前配置并写入可核验的
  `recipeRollback` 验收证据；部署包导入继续校验插件/设备依赖，不带现场凭据。
- PostgreSQL 镜像补齐模板、动态字段、事件、附件与投递表；真实 PostgreSQL、权限、
  并发和故障恢复仍需现场实例验收。

### 默认工位握手与唯一运行链路

- 默认工作区从 v4 升到 v5：保留四态单轴流程和三路输入，新增结果确认 IO（`modbus1`
  保持寄存器 3），并由默认初始化写入工位握手输出寄存器 10-13、20-21。
- 状态机生命周期改为显式信号驱动：`workpieceStarted` 申请握手并开工记账，
  `inspectionCompleted` 写一次检测汇总，`workpieceFinished`/`workpieceAborted`
  提交结果与终态；PLC 拒绝开工时停止当前周期且不写生产统计。
- 开工门禁同时检查 IO/轴连接、相机在线、标定设备一致性、工位握手可开工状态和状态机
  `startReady`；上一件结果未确认或存在活动周期时，运行看板与状态机入口都不能重复
  启动。PLC 确认输入或运行层 `acknowledgeResult()` 才清除结果等待。
- 默认结果确认 30 秒超时，默认不锁存握手故障；结果仍保持待确认并继续阻塞下一件，
  必须显式确认。急停仍由安全停机链处理，软件锁存复位与物理回路验收明确分开。
- 生产/调试/空跑分离：生产模式禁止静默回退样图，调试模式才允许样图，空跑执行轴与
  IO/握手但跳过拍照和算法，三种模式不混用产量。相机采集来源和错误进入测试证据与
  生产记录。

### 查询、离线、投递与验收证据

- 数据查询页新增模板列表、模板/序列号/批次等筛选及 `deliveryEvents` 投递数据集；
  数据库页显示账本 v2、迁移备份、附件健康、磁盘余量和低空间告警。
- 工件按模板校验后同时保存原始 JSON 快照和可查询投影；返修保留谱系与不可变事件，
  附件做内容摘要归档和保留期清理，敏感字段普通查询默认脱敏。
- CSV 输出按模板字段顺序展开动态值并处理公式注入与 CSV 转义；PostgreSQL 镜像、
  MES/CSV/自定义输出各自保留独立投递状态、回执、错误和重排记录。
- 离线会话继续拒绝设备动作和生产写入；离线待同步清空、暂停恢复、实拍采集、急停
  软件复位、配方回滚等结果自动进入交付验收证据，现场硬件与 MES 回执仍需人工核验。
- 默认配置和模拟器步骤见 [默认工作区](default-workspace.md)；模型、数据库边界与现场
  待办见 [通用生产记录模型](production-record-model.md)。

### 明确边界

- 多视角 `CaptureJobCoordinator` 的状态机、重复帧/迟到/超时保护和页面绑定已独立验证，
  相机与窗口脚本回调现在会携带 `requestId/jobId/viewId`，主程序也已接入
  `CaptureViewExecutionService` 完成派发、采集、脚本和结果回写。默认单工件流程仍由
  状态机生命周期负责唯一生产写入；多视角状态机尚未自动创建采集作业，避免作业完成
  回调和周期结束同时生成工件记录。真实相机 SDK 的并发、取消与迟到回调仍需现场长稳
  联调。
- 项目模板编辑/审批/兼容关系工作台、字段级权限与落盘加密、长期保留策略审计仍不是
  完整产品能力；现有接口和页面只覆盖已发布模板的选择、数据查询与最小治理。
- 真实 PostgreSQL、MES、PLC、相机和物理急停回路尚未完成现场长稳与故障注入验收，
  本地测试不能替代这些证据。

## 128. 生产运行号解耦与动态字段入口（第 128 轮）

### 运行号与周期号解耦

- 之前开工记账把状态机周期 ID（`cycle-…`）当作 `productionRunId`，PostgreSQL worker
  对 `run_id` 做 `CAST(:run_id AS uuid)` 时会失败；本轮让 `productionRunId` 始终取自
  `productionStore.newRunId()` 生成的 UUID，`cycleId` 继续作为 `jobId` 与事件 payload
  保留，不改变 `StateMachineRunner` 的周期号格式和现有防重测试。
- 运行开始时从周期显式字段和 `record.*` 全局变量生成 `productionRunFields` 快照，并在
  开工、逐点检测、周期汇总检测和完工请求中传递同一份字段；显式周期字段优先，非
  `record.` 前缀的全局变量不会进入记录。

### 运行页“生产字段”弹窗

- 运行控制面板新增“生产字段 · N”按钮（仅存在 `record.*` 全局变量时显示，运行中禁用），
  打开 `ProductionFieldsDialog` 编辑字段值；number 做有限数值校验，boolean 用开关，
  string 去首尾空白，保存后写回 `Scripts/GlobalVars.json` 并即时刷新计数。
- 弹窗按工业高密度风格收紧：值输入列最大 240 像素，表头与值列左对齐；修复
  `RowLayout` 把多余宽度分配给名称列导致值列右移的问题（加显式弹性占位）；
  底部改用统一的 `FluentFormFooter`，反馈文字出现时按钮不再左右跳位。
- 已用 `uiShot` 渲染 4 字段与 12 字段（滚动裁剪）两种场景核对深色界面，并用临时数据
  目录实际执行 `saveFields()`，确认 `GlobalVars.json` 中 number/boolean/string 类型
  与分组保持正确；`qmllint`、`QmlComponentsLoadTest`、`RunPageTest`、
  `ProductionJournalTest` 与 `tools/i18n-check.py` 均通过。

### 明确边界

- 运行页弹窗只负责编辑已有 `record.*` 变量的值，字段的增删、分组与类型定义仍由全局
  变量页维护；完整的项目模板编辑、发布审批与兼容关系工作台仍未实现，动态字段主要
  来自显式周期字段和 `record.*` 全局变量，尚未自动把算法脚本结果映射为模板字段。

## 129. 急停恢复、握手绑定与生产记录模板工作台（第 129 轮）

### 急停开始是一键可恢复的安全事件

- 根因：急停触发时调用 `Logger.logError()` 会抬高运行告警计数，`MainContent` 随即建立
  `ExecutionController.resumeBlocked` 守卫。操作员解除急停锁存后，即使设备链路全部
  正常，点启动仍被“未确认告警”拦住，表现为复位后启动没反应。
- 本轮把急停触发改为普通事件日志并同步状态栏文本，保留急停锁存与红色状态提示作为
  唯一重启门禁；复位急停只解除锁存，因此 `resetEmergencyStop()` 后启动资格立即恢复。
  真实设备错误、流程故障和告警仍走原确认弹窗，不能借急停通道绕过。
- `IoStartExampleTest` 不再手动 `clearAlerts()`，直接验证“急停 → 复位 → 启动可用”，
  同时保留锁存期间禁止启动的断言。

### 工位握手不再形成 QML 绑定循环

- 根因：`stationHandshake.readyAllowed` 绑定到 `stationReadiness.ready`，而握手状态
  变化又会调用 `refreshStationReadiness()` 更新校验项，导致就绪评估在赋值期间再次
  通知，测试日志每个轮询周期打印 `Binding loop detected for property readyAllowed`。
- 改为由 `stationReadiness.evaluationChanged` 事件驱动同步 `readyAllowed`，并在启动
  初始化完成后补一次同步；行为不变，`IoStartExampleTest` 日志中绑定循环告警清零。

### 生产记录模板工作台

- 新增 `ui/qml/dialogs/ProductionTemplateDialog.qml`，从数据查询页“记录模板”数据集
  的“管理模板”入口打开，已登记到 `cmake/Application.cmake`。
- 左侧按 `templateId + version` 浏览已发布版本，右侧只读预览字段；通过“复制为新版本”
  进入草稿编辑，版本自动取该模板最大版本加一，避免覆盖不可变历史版本。新建模板会
  自动带出 `serialNumber` 与 `measurement.value` 两个可删的起始字段。
- 字段编辑覆盖名称、类型、必填、可查询、敏感、标准列映射、单位、保留策略及默认值，
  并按类型显示数值精度/上下限/目标值、字符串长度/正则、枚举候选、日期范围、JSON
  默认值等约束；支持添加、移除和上下调整字段顺序，顺序同时决定 CSV 动态列顺序。
- 草稿实时计算相对基准版本的“新增 / 变更 / 移除”字段 Diff；发布前弹出不可变确认，
  展示具体变化字段。编辑权限复用 `recipe.edit`，发布权限复用 `recipe.publish`；
  发布成功刷新列表并选中新版本，失败保留草稿供修正。
- `DataQueryPageTest` 新增工作台测试：覆盖模板查询归一化、下一版本计算、字段构建、
  数值约束、兼容 Diff、发布提交、异步回执与数据查询页入口可见性。
- 使用 `uiShot` 核对深色、浅色和英文三种渲染；深色与浅色下字段编辑区、版本列表、
  底栏和发布确认布局正常，英文标签未溢出。

### 验证与边界

- 定向测试：`DataQueryPageTest` 11/11、`IoStartExampleTest` 3/3、
  `RunPageTest` 27/27、`IoSignalRouterTest` 12/12。
- `tools/i18n-check.py`：2266 条字面量全部有英文翻译；`appMachineVision` 与
  `machinevisionTests` 重新编译通过。
- 本轮工作台提供字段级编辑、发布确认和单版本差异；多级审批、发布人/审批人双签、
  字段级权限矩阵、敏感字段落盘加密和自动把算法脚本结果映射为模板字段仍属于后续
  产品能力。模板定义变化后的历史记录仍通过版本号与校验和按旧版本解释。

## 130. 窗口脚本结果映射生产字段（第 130 轮）

### 显式字段契约

- 状态机驱动的窗口脚本可以在返回对象中使用 `fields`：
  `return { ok: true, verdict: "ok", fields: { diameter_mm: 10.02 } }`。普通返回值、
  `setResult()`、全局变量和顶层任意键都不会被猜测成生产字段，调试图数据不会误入
  模板记录。
- `ProductionRecordFields.normalizeFields()` 接收 QML 普通对象和跨线程映射包装，
  拒绝数组、序列及非对象；字段名去除首尾空白，丢弃空键与 `__proto__`，字段值不做
  隐式类型转换。
- `RunPage.finishStateDrivenWindowScript()` 只在 `fields` 非空时把归一化字段放入
  `postEvent()` payload；旧脚本没有 `fields` 时，事件和状态机流程保持原样。
- 脚本函数提示弹窗增加一条无关闭按钮的轻量信息条，直接展示 `{ fields: { 字段名: 值 } }`
  约定和模板校验边界，避免该能力只存在于外部文档中。

### 状态机与生产记录贯通

- `StateMachineRunner::collectInspectionPayload()` 在 C++ 边界再次归一化字段，并带入
  检测快照；`cycleSnapshot()` 将脚本字段与周期起始字段合并，确保显式周期字段覆盖
  同名脚本字段。最终优先级固定为：显式周期/事件字段 > 窗口脚本字段 >
  运行开始时的 `record.*` 快照。
- 字段沿现有 `ProductionRecordFields.merge()`、开工/检测/完工请求进入生产账本；未知
  字段、类型错误、必填缺失和取值范围仍由锁定的模板版本校验，没有新增直接写库或
  绕过模板的脚本 API。
- 该映射只作用于拥有当前工件周期的状态机驱动窗口脚本；独立窗口脚本、离线复测和
  `CaptureViewExecutionService` 的无周期采集任务不会伪造生产记录。

### 验证与边界

- `RunPageTest` 27/27、`StateMachineRunnerTest` 25/25、`DataQueryPageTest` 12/12、
  `ProductionJournalTest` 12/12、`WindowScriptThreadTest` 6/6 通过；`appMachineVision`
  与 `machinevisionTests` 编译通过，`qmllint`、`tools/i18n-check.py` 与
  `git diff --check` 均通过。
- 当前一个周期只保留首次检测完成快照；多个窗口脚本需要由编排脚本汇总到同一份
  `fields`，后续窗口脚本再发完成事件不会自动跨窗口合并，也没有字段来源追溯。
  脚本字段仍会整包进入检测快照，若模板不认识其中任一键，生产账本会拒绝记录并
  保留错误，不会静默丢弃该键。

## 131. 离线验收会话配置与脚本差异对比（第 131 轮）

### 问题与契约

- 之前 `compareSessions()` 只比较固定输入哈希、实际值、判定和耗时，无法回答两次
  验收之间“改了哪个参数、换了哪个脚本”。同时，新建会话把脚本名和脚本指纹拼进
  `configurationVersion`，导致脚本变化看起来像配置版本变化。
- 新建和复跑的离线会话现在把基础配置版本单独写入 `configurationVersion`，脚本文件、
  完整脚本正文和指纹继续保存在 `configurationSnapshot` 中；旧会话已有的复合版本
  字符串保持原样，不迁移历史归档。
- `compareSessions()` 新增 `configurationChanged`、`changedConfigurationCount`、
  `configurationRows`、`scriptChanged`、`scriptLineDelta`、左右脚本行数与指纹；原有
  输入/结果比较字段全部保留，旧比较页面仍可工作。

### 配置差异与安全边界

- 比较 `configurationVersion`、`recipeId` 和 `configurationSnapshot`；嵌套对象递归
  扁平化为稳定路径，数组作为单个 JSON 值比较，键去除首尾空白并过滤空键、
  `__proto__`、`prototype`、`constructor`。变化项优先、其余项按字段名排序，并附带
  左右存在标记，避免把“缺失”与 JSON `null` 混为一谈。
- `scriptCode`、`source`、`imageDirectory` 不进入配置差异行：脚本正文只在 C++ 内
  用于判断是否变化，界面的脚本差异只显示文件、指纹和行数；上下文来源与目录不当作
  工艺参数噪声。脚本指纹缺失时按现有离线会话的 FNV-1a 规则从正文生成，归档完整性
  仍由导出包的 SHA-256 校验负责。
- 脚本正文变化但版本、指纹和行数都相同的极端情况仍会置 `scriptChanged` 并计入
  `changedConfigurationCount`，避免“正文变了但页面显示无变化”。

### 比较弹窗

- 比较弹窗新增“结果差异 / 配置与脚本”分页：结果页沿用输入哈希、实际值、判定和
  耗时表；配置页用可滚动列表显示字段、左右值、变化状态，并在顶部固定展示脚本
  指纹和行数差。
- 切换左右会话或重新比较会回到结果页；长键、长 JSON 值单行省略并提供完整提示，
  变化行用警告色背景和“变化”文字双重标记。新增的页签、列表与摘要都有 objectName，
  方便 QML 回归定位。
- 已用 `uiShot` 在 1280×820 深色界面渲染核对配置页和结果页；配置页脚本摘要、变化
  行、未变化行及纵向滚动正常，结果页原有表格没有回归。

### 验证与边界

- `OfflineSessionStoreTest` 7/7、`ApplicationRecipeFlowTest` 7/7、
  `QmlComponentsLoadTest` 12/12、`PagesLoadTest` 4/4 通过；`appMachineVision` 与
  `machinevisionTests` 编译通过，`qmllint` 无输出。
- `tools/i18n-check.py` 2281 条字面量全部翻译，`git diff --check` 干净。
- 新增存储测试覆盖相同配置、嵌套参数变化、脚本正文与行数变化、脚本正文变化但
  元数据相同、变化项排序、噪声字段排除和旧比较字段兼容。
- 本轮只展示和归档差异，不自动把右侧会话的配置应用到设备，也不做脚本 AST 语义
  等价判断；脚本“无变化”表示当前指纹/行数未触发变化，不等同于语法或控制流证明。

## 132. 离线验收基线：自动基线、手动切换与基线对比（第 132 轮）

### 问题与契约

- 之前只能任选两个会话比较，无法回答“以哪一次通过验收作为基准”。本轮把基线做成
  每个配方一条的现场状态，持久化在 `OfflineSessions/baselines.json`；会话导出包
  不带基线，避免把某台设备的基准误带到其他现场。
- `finishSession()` 在会话判定通过且该配方尚无有效基线时自动把新会话设为基线；
  已有基线不会被后续通过会话自动覆盖。手动可将任意已完成会话设为基线或取消基线，
  进行中的会话不能设为基线；基线会话被删除后，下一次刷新会自动清理失效基线并回写。
- `OfflineSessionStore` 新增 `baselineSessionId(recipeId)` 与
  `setBaseline(sessionId, enabled)`；`summaryForSession()` 增加 `isBaseline`，
  `compareSessions()` 增加 `leftIsBaseline` / `rightIsBaseline`，旧字段保持兼容。
- 基线按 `recipeId` 隔离：不同配方的基线互不影响，跨配方比较仍允许，但默认只在
  同一配方内把基线作为左侧。

### 界面

- 会话列表行与详情标题显示“基线”标签；详情底栏在“按归档脚本复跑”之前增加
  “设为基线 / 取消基线”按钮，进行中会话禁用设置入口。
- 完成验收触发自动基线时，在原有归档反馈后追加“已自动设为该配方基线”。
- 比较弹窗打开时若存在基线，左侧默认选中基线、右侧优先选中当前会话；组合框选项
  带“基线”标注，比较结果上方提示“左侧为当前配方基线，右侧为对照会话”。
- 已用 `uiShot` 在 1280×820 深色界面渲染核对三个状态：选中非基线会话（设为基线
  入口）、选中基线会话（标签与取消入口）、基线对比弹窗（默认左右与提示条），
  列表行、详情标签与底栏按钮均未溢出。

### 验证与边界

- `OfflineSessionStoreTest` 8/8（新增基线自动分配、已有基线不覆盖、手动切换、
  取消、跨重开持久化、跨配方隔离、删除基线会话自动清理）；
  `ApplicationRecipeFlowTest` 7/7、`QmlComponentsLoadTest` 12/12、
  `PagesLoadTest` 4/4 通过。
- `tools/i18n-check.py` 2288 条全部翻译，`qmllint -I build` 无输出。
- 显式重建 `aravisCameraSmokeTest aravisCameraPlugin` 后，此前退出阶段的
  `SEGFAULT` 消失；`ctest --test-dir build --output-on-failure` 最终 5/5 通过
  （此前失败为陈旧增量产物，不是 Aravis 抓帧代码回归）。
- 本轮不实现批量会话治理（批量删除/导出/保留策略），也不把基线写进会话导出包。

## 133. 离线验收会话：按保留策略批量清理与毫秒级排序（第 133 轮）

### 问题与契约

- 离线验收会话会复制固定输入、结果图和记录文件，长期运行后占用磁盘；之前只能逐条
  删除。新增 `cleanupCandidates(keepLatest, preserveBaselines, includeOpen)` 与
  `pruneSessions(keepLatest, preserveBaselines, includeOpen)`，按最近更新时间保留前
  N 条，其余会话连同目录和附件一起删除。
- 默认保护每个配方当前的基线会话与所有进行中会话；只有显式取消“保留基线”或勾选
  “同时清理进行中的会话”才会把它们列入删除。负数保留数量会被拒绝；单条删除失败
  不会中断其余会话，结果返回 `removedIds` / `failedIds` 与实际保留数量。
- 会话时间戳改为毫秒精度的 `Qt::ISODateWithMs`，排序改为解析 ISO 时间而不是字符串
  比较，同一秒内创建的会话再按 ID 决定稳定顺序；旧会话的无毫秒时间戳仍可正常读取。
  这保证“最近 N 条”在一秒内连续创建会话时仍有确定结果，不会因排序不稳定误删。
- 删除基线会话后，既有刷新流程会自动清理失效基线并回写 `baselines.json`。

### 界面

- “会话归档”标题栏增加清理图标按钮；弹窗提供“保留最近会话数”（0–999）、
  “保留每个配方的基线会话”、“同时清理进行中的会话”，并实时显示
  “将删除 X · 保留 Y”和前三条待清理会话标题；没有候选时确认按钮禁用。
- 清理是显式破坏性操作：使用危险按钮样式并在弹窗中展示待清理范围，确认后关闭弹窗、
  刷新列表并在详情底栏反馈删除数量。
- 已用 `uiShot` 在 1280×820 深色界面渲染核对默认保护策略与取消全部保护后的激进
  策略两种状态：计数、复选框、待清理摘要与底部按钮均正常，没有溢出或截断。

### 验证与边界

- `OfflineSessionStoreTest` 9/9（新增用例覆盖候选预览、默认保护基线与进行中会话、
  保留最近 N 条后删除更旧会话、`keepLatest < 0` 拒绝、取消全部保护后清空与基线
  自动清理）；`ApplicationRecipeFlowTest` 7/7、`QmlComponentsLoadTest` 12/12、
  `PagesLoadTest` 4/4 通过。
- `tools/i18n-check.py` 2300 条全部翻译，`qmllint -I build` 无输出。
- 本轮不提供删除撤销，也不实现多选会话批量导出；批量清理以保留策略和受保护基线
  为核心，用户仍可逐条删除单个会话。

## 134. 生产数据查询：敏感字段读取权限与审计（第 134 轮）

### 问题与契约

- 之前 `PostgresWorker` 只看查询选项 `includeSensitive` 决定是否脱敏，任何能调用
  `queryData()` 的 QML 都可以绕过默认脱敏；角色层没有对应能力，读取原值也没有审计。
- 角色能力新增 `production.sensitive.read`，仅工程师与管理员具备，操作员与访客没有。
  `PostgresStore::queryData()` 是 QML 进入查询线程的唯一边界：无权限时删除
  `includeSensitive`，worker 继续返回 `***`；有权限时保留选项并向
  `AuthManager::auditAccess()` 写入 `allowed` 审计（details 为 `dataset=...`）。
  拒绝访问沿用 `AuthManager::permit()` 的 `denied` 审计与错误信息；`auditAccess()`
  是普通 C++ 接口而非 QML 可调用接口，页面不能伪造审计记录。
- 能力与数据仍由现有角色模型管理，没有新增用户字段或数据库迁移。

### 界面

- 数据查询页在 `workpieces` 数据集、且当前用户具备权限时，在查询条件第二行右侧显示
  “显示敏感字段”复选框；勾选后查询选项携带 `includeSensitive`，未勾选或无权限时
  保持 `***`。切换数据集会重置该开关，避免把上一数据集的意图带到其他查询。
- 复选框带解释提示“敏感字段默认显示为 ***，显式勾选后查询原值”。
- 已用 `uiShot` 在 1280×820 深色界面渲染核对管理员会话下未勾选与勾选两种状态：
  复选框位于排序/分页行右端，没有挤压已有筛选控件，勾选态与页面主题一致。

### 验证与边界

- `AuthManagerTest` 9/9 增加管理员/工程师可读、操作员不可读断言；
  `ProductionJournalTest` 13/13 新增用例覆盖未登录与操作员请求原值仍返回 `***`、
  管理员请求返回原值、`allowed` 与 `denied` 审计均写入；`DataQueryPageTest`、
  `QmlComponentsLoadTest`、`PagesLoadTest`、`ApplicationRecipeFlowTest`、
  `OfflineSessionStoreTest` 通过。
- `tools/i18n-check.py` 2302 条全部翻译，`qmllint -I build` 无输出。
- 本轮实现的是角色级敏感字段读取能力和查询审计，不是逐字段授权矩阵；落盘加密、
  字段级保留策略审计、多人审批流和敏感字段 CSV 导出仍未实现。

## 135. 离线验收会话：全部导出到目录（第 135 轮）

### 问题与契约

- 之前只能逐条导出一个离线验收会话，面对按批次积累的归档需要重复操作。新增
  `exportSessionsToDirectory(sessionIds, directory)`，接收会话 ID 列表与目标目录，
  由界面从当前会话行读取 ID，不在 C++ 或 QML 中写死会话、配方或记录字段清单。
- 目标目录为空时拒绝；目录不存在时创建。每条会话复用既有 `exportSession()` 的
  归档格式、附件打包与校验和逻辑，文件名为会话 ID 经 `safeComponent()` 处理后的
  基础名加 `.json`。相同 ID 再次导出到同一目录会确定性覆盖同名归档，不触碰目录中
  其他文件，也不删除源会话。
- 返回 `ok`、`exportedCount`、`failedCount`、`failedIds`、`files`、`directory` 与
  `error`。单条失败不会中断后续会话；只要存在失败，`ok` 就为 `false` 并保留已成功
  导出的文件与数量。批量导出不是跨文件事务，失败时不回滚已写出的归档。

### 界面

- “会话归档”标题栏在清理入口之前增加“导出全部会话”图标按钮，有会话时可用。
  点击后通过系统文件夹选择器选定目标目录，确认后导出列表当前全部会话，不改变筛选
  或选中项。
- 全部成功时在详情底栏显示导出数量与目录；部分失败时显示失败数量，单条失败仍可
  通过逐条导出定位错误。空目录或创建目录失败时显示存储层错误。
- 已用 `uiShot` 在 1280×820 深色界面渲染核对标题栏：批量导出与清理两个紧凑图标
  并排后未挤压标题、计数或会话列表。

### 验证与边界

- `OfflineSessionStoreTest` 10/10（新增多会话导出、文件唯一且可重新导入、混合
  有效与缺失 ID 时部分成功、空目录拒绝），`ApplicationRecipeFlowTest` 7/7、
  `QmlComponentsLoadTest` 12/12、`PagesLoadTest` 4/4 通过。
- `tools/i18n-check.py` 2307 条全部翻译，`qmllint -I build` 对修改后的会话弹窗
  无输出。
- 本轮补齐的是“把当前全部会话导出到目录”，不包含勾选或按条件筛选后的子集导出；
  也不把归档会话配置应用到当前工作区。

## 136. 生产记录模板：从可发布基础模板新建并扩展字段（第 136 轮）

### 问题与契约

- “新建模板”原先直接在 QML 中写入 `serialNumber` 与 `measurement.value`
  两个字段，既与数据库内置的 `default.workstation v1` 基础字段不一致，也绕过了
  项目已经发布的基础模板；项目即使维护了新的基础定义，新建时仍会得到旧字段。
- 本轮移除 QML 中的业务字段硬编码。`initializeNewTemplate()` 从当前已加载的
  模板版本中查找首个带字段的内置模板并深拷贝其字段定义；同一模板存在多个版本时，
  规范化列表已按版本倒序排列，因此使用该内置模板的最新已发布版本。字段来源仍是
  数据库中的内置默认数据，用户可继续修改、添加或移除字段，再发布为独立的新模板。
- 没有可用内置模板时，新建编辑器保留一个空白字段行作为可编辑起点，不再偷偷填入
  特定业务字段；字段名未填写前发布校验会明确阻止。已有模板的版本演进继续走
  “复制为新版本”，不会与“新建模板”混淆。
- 字段深拷贝同时接受 QML `Array` 与从 C++ 属性传入的列表序列，避免测试或桥接
  场景下因 `Array.isArray()` 差异而把已加载的基础字段误清空。

### 界面

- 新建草稿的“兼容差异”行直接标明来源：有基础模板时显示
  “基础模板 `<templateId> v<version>` · N 个字段”，否则显示“空白模板 · N 个字段”；
  底栏提示“已载入基础字段；可继续添加或调整项目字段”。
- “添加字段”保持原有入口，字段编辑仍支持类型、标准列映射、约束、查询、脱敏和
  保留策略。已用 `uiShot` 在 1280×820 深色界面渲染核对从
  `default.workstation v1` 新建的状态：来源摘要、已载入字段、添加字段按钮和底栏
  提示均完整显示，没有溢出。

### 验证与边界

- `DataQueryPageTest` 13/13（新增用例以任意测试字段构造内置模板，确认新模板严格
  复制发布数据、可继续追加自定义字段；非内置模板不会被自动当成基础，此时仅生成
  空白字段并等待填写）；`QmlComponentsLoadTest` 12/12、`PagesLoadTest` 4/4、
  `ApplicationRecipeFlowTest` 7/7 均通过。
- `tools/i18n-check.py` 2309 条全部翻译，`qmllint -I build` 对模板弹窗与翻译表
  无输出。
- 当前只存在一个内置基础模板；本轮没有增加多基础模板选择器。选择任意已发布版本
  作为新基础仍沿用显式“复制为新版本”流程，不自动把非内置模板设为新建默认值。

## 137. 离线验收会话：勾选多选导出（第 137 轮）

### 问题与契约

- 第 135 轮已经支持把当前全部会话导出到目录，但无法只导出其中几条。本轮在会话
  卡片上增加复选框，选择状态保存在会话 ID 数组中，不依赖列表行号，也不写死会话
  或配方名称。
- 有任意勾选时，标题栏导出按钮只导出所选会话；没有勾选时继续导出全部会话。
  导出目标始终按列表顺序收集，打开文件夹选择器时把目标 ID 固定到 `batchExportIds`，
  避免确认目录前列表变化导致导出对象漂移。
- 刷新、删除或批量清理后自动剔除已经不存在会话 ID。全部导出成功才清空勾选；
  部分失败时保留勾选，用户可重新选择目录后只重试原来的目标。

### 界面

- 每张会话卡片左上角增加紧凑复选框，标题与标签整体右移避让，不遮挡基线、状态、
  版本、输入/结果计数和时间。标题栏元数据在勾选后从总数切换为“已选 N”，导出图标
  的提示同步从“导出全部会话”切换为“导出所选会话”。
- 已用 `uiShot` 在 1280×820 深色界面渲染核对勾选两条、未勾选一条的状态：复选框、
  “已选 2”、卡片标题与标签均完整显示，没有溢出或重叠。

### 验证与边界

- `ApplicationRecipeFlowTest` 7/7 新增覆盖：勾选单条后导出目标只含该会话 ID，取消
  勾选后目标恢复为当前会话列表全部 ID；`OfflineSessionStoreTest` 10/10 继续覆盖
  目录写入、可重新导入和部分失败结果。
- `tools/i18n-check.py` 2312 条全部翻译，`qmllint -I build` 对会话弹窗与翻译表
  无输出。
- `ctest --test-dir build --output-on-failure` 5/5 通过（含全部本地测试套件、插件
  加载、算法插件与 Aravis 相机冒烟）。
- 本轮提供的是显式勾选子集导出，不包含“按标题/配方/时间条件筛选后全选”；复选框
  只覆盖当前已加载到列表中的会话。

## 138. 离线验收会话：关键词筛选与筛选结果导出（第 138 轮）

### 问题与契约

- 第 137 轮可以手动勾选会话，但会话列表没有筛选入口，无法快速定位某次调试或直接
  导出当前关注的一组会话。本轮增加 `sessionFilterText`，按标题、会话 ID、配方
  ID/名称、配置版本、状态和判定对已加载列表做忽略大小写匹配，不写死任何会话或
  业务字段选项。
- `filteredSessionRows` 只影响列表展示和无勾选时的导出范围；勾选导出优先于筛选，
  选中状态按会话 ID 保存在完整会话集合中，跨筛选保留。有选中项时仍然只导出所选
  会话；没有选中项时导出当前筛选结果并保持列表顺序，筛选无结果时导出按钮禁用。
- 清空筛选恢复完整列表。刷新或删除会话继续由完整会话列表裁剪失效勾选 ID，避免
  把已不存在的归档写入导出目标。

### 界面

- “会话归档”标题栏下方增加紧凑搜索框与条件化清除按钮；有筛选时标题栏元数据显示
  “可见数 / 总数”，无筛选时恢复会话总数，有勾选时仍优先显示“已选 N”。列表为空且
  存在筛选时显示“没有匹配的会话 / 调整关键词或清除筛选”，与真正没有会话的空状态
  分开。
- 已用 `uiShot` 在 1280×820 深色界面渲染核对关键词“调参后”的状态：搜索框、清除
  图标、“1 / 3”、过滤后的单条会话卡片与右侧原有详情均完整显示，没有溢出或重叠。

### 验证与边界

- `ApplicationRecipeFlowTest` 7/7 扩展覆盖：按会话 ID 筛选后只返回该会话、不带勾选
  的导出目标随筛选缩小、无匹配时导出目标数量为 0、清空筛选恢复完整集合；原有勾选
  优先和取消勾选行为保持通过。
- `tools/i18n-check.py` 2315 条全部翻译，`qmllint -I build` 对会话弹窗与翻译表
  无输出。
- `ctest --test-dir build --output-on-failure` 最终 5/5 通过。
- 筛选为单关键词匹配，不提供按状态/时间范围组合筛选，也不持久化筛选条件；选中项
  在切换关键词后保留，并在标题栏持续显示“已选 N”。

## 139. 生产数据查询：通用动态列 CSV 导出（第 139 轮）

### 问题与契约

- 之前只有“越界告警”能导出 CSV，且表头、字段取值顺序和 17 个字段名全部写死在
  QML 中；其他生产数据查询结果无法导出，项目新增模板动态字段或查询列变化时也不会
  自动出现在导出列里，违反“基础能力不能写死业务字段”的约束。
- 本轮移除告警专用 CSV 构造与弹窗，改为统一的 `dataExportSelectedColumns`。
  导出列清单直接来自当前 `columns`（由查询结果或质量趋势映射产生），用户可全选、
  清空或逐列勾选；表头通过同一个 `columnTitle()` 语义翻译，单元格保留原始值并做
  CSV 转义，对象值序列化为 JSON，不受界面显示格式影响。
- 导出开始时冻结数据集、列选择、过滤条件和排序条件，沿用 `queryOptions()`，
  包括越界告警/质量筛选、追溯/投递筛选以及受权限控制的 `includeSensitive`。
  每页请求 500 条并按 `total` 继续读取，直到结果完整或达到 1000 页安全上限
  （500,000 条）；触发上限时仍写出已取得的数据并在状态栏标明“已达导出安全上限”。
  输出使用 UTF-8 BOM，便于电子表格直接打开。

### 界面

- 生产数据查询工具栏的“导出 CSV”按钮对任意已有查询列的数据集可用；弹窗以高密度
  可滚动列表显示当前数据集实际返回的列，提供“全选 / 清空”、实时“已选 N / M”
  计数、未选择列时阻止确认，以及独立的系统保存位置选择器。
- 已用 `uiShot` 在 1280×820 深色界面渲染核对工件记录导出弹窗：16 个动态列完整
  勾选，列表滚动条、顶部数据集/记录数摘要、底部取消与“选择保存位置”按钮均无溢出。

### 验证与边界

- `DataQueryPageTest` 14/14（新增用例验证：未选择列时阻止导出；CSV 只包含所选列、
  BOM、逗号/引号转义；导出查询携带当前数据集与 500 条分页参数；500 条后自动读取
  第 2 页并写出 501 行数据）；`QmlComponentsLoadTest` 12/12、`PagesLoadTest` 4/4
  通过。`tools/i18n-check.py` 2323 条全部翻译，`qmllint -I build` 对查询页与
  翻译表无输出。
- `ctest --test-dir build --output-on-failure` 最终 5/5 通过。
- 本轮导出的是当前数据集、当前筛选和排序结果，不做跨数据集合并；列选择不跨会话
  持久化，敏感字段仍走现有 `production.sensitive.read` 查询门禁，不在前端绕过。

## 140. 离线验收会话：归档整机配置确认回放（第 140 轮）

### 问题与契约

- 离线会话此前只冻结脚本摘要与输入，能够比较差异、按归档脚本复跑，却不能把当时
  的相机、连接、算法、脚本、变量、布局、运动对象、握手和状态机配置带回当前工作区。
  若直接复用 `configurationSnapshot` 保存完整配置，会把“验收摘要/脚本比较”与
  “整机配置备份”混成一个字段，还会让包含密码的连接配置随验收包导出。
- 本轮在会话顶层增加独立 `archivedConfiguration`，结构为
  `{ schemaVersion, configuration, redactedFields, credentialsRedacted }`。
  `configuration` 保存完整配置对象，但 `captureArchivedConfiguration()` 会深拷贝并
  将密码、令牌、API Key、私钥、Authorization 等敏感键值清空，同时记录精确路径；
  其他任意业务字段、数组和自定义记录项原样保留，不在代码中写死字段清单。
- 导入、复跑与导出都透传该字段。`OfflineSessionStore::writeSession()` 在落盘前再次
  递归脱敏并重建 `redactedFields`，覆盖新建、导入、结果更新和后续导出路径，避免
  安全边界只依赖 QML 调用方是否正确预处理。
- 应用前由 `prepareArchivedConfigurationForApply()` 生成独立副本：连接凭据只按
  “连接名称 + 连接类型”从当前现场回填，无法匹配时返回缺失连接名；其他已脱敏路径
  按原路径从当前配置回填。归档对象与当前配置均不会被准备过程修改。

### 界面与操作边界

- 选中含归档配置的会话后，详情摘要与统计条之间显示紧凑的“归档整机配置”条，
  标明脱敏数量和“应用仅替换当前工作区，不切换或覆盖已保存配方”；按钮不在底部
  操作栏额外占位，避免挤压基线、复跑、完成、导出和删除。
- 点击后先打开确认弹窗，列出归档来源与版本，说明替换范围、运行中需先停止、失败
  自动恢复应用前快照，并提示凭据只从现场同名同类型连接回填。确认后调用现有
  `applyConfigurationDetailed()`，沿用其校验、原子应用与回滚，不新增另一套应用
  路径。
- 操作反馈从底栏的单行省略文本改为可关闭的 `FluentInfoBar`，长连接名列表可以
  换行而不会撑坏按钮排列。成功但缺少现场凭据时使用 warning 语义并列出连接名；
  真正应用失败仍使用 error 语义，并区分“已自动回滚”与“回滚失败”。
- 应用归档配置只更新当前工作区，不修改 `activeRecipeId`、当前配方显示，也不写回
  配方库。若要长期保留，仍需在配方页显式保存/发布；这避免把历史验收版本误记为
  当前生产配方版本。

### 验证与边界

- `OfflineSessionStoreTest` 11/11：新增覆盖落盘脱敏、嵌套凭据、任意自定义字段
  保留、`rerunPlan` 透传、导出文件不含明文密码/令牌、重新导入后仍保持脱敏；并以
  `QJSEngine` 覆盖深拷贝、按名称+类型回填、路径回填、缺失凭据、非法快照与不修改
  原对象。
- `QmlComponentsLoadTest` 13/13：通过真实 `OfflineSessionDialog` 实例验证控制条
  与按钮存在、确认前不调用应用回调、确认后回填现场密码、缺失凭据进入 warning、
  应用失败进入 error；`PagesLoadTest` 4/4 通过。
- 已用 `uiShot` 在 1280×820 深色界面渲染核对归档配置条、缺失凭据提示和确认弹窗：
  信息条完整显示，按钮不换行、不溢出，310px 高的确认弹窗容纳替换说明与凭据提示。
- `tools/i18n-check.py` 2345 条全部翻译，`qmllint -I build -I ui/qml` 对修改后的
  弹窗、主内容、图像浏览页、配置脚本与翻译表无输出。
- `ctest --test-dir build --output-on-failure` 最终 5/5 通过（含完整测试套件、
  插件加载、算法插件与 Aravis 相机冒烟）。
- 应用不声称可恢复未知现场凭据：现场连接改名、改类型或未配置凭据时会明确列出；
  归档回放也不替代跨设备部署包、权限账号与数据库外部状态的迁移。

## 141. 生产数据查询：按数据集保存和复用导出列预设（第 141 轮）

### 问题与契约

- 第 139 轮已经导出任意动态列，但每次重新打开弹窗都会恢复“全部列”，用户无法
  保存项目常用的列组合；文档中“多项目动态列导出配置的产品化”仍是一项未闭环缺口。
- 本轮新增独立逻辑模块 `ui/qml/logic/ExportPresetStore.js`，预设存储在
  `production.exportColumnPresets` 设置中，结构为“数据集 → 预设数组”，每项只有
  `name` 与 `columns`。列键始终贴随当前查询结果，不写死模板字段、项目名称或固定
  列清单；动态模板字段和未来新增列都可直接保存。
- 每个数据集始终提供不可删除的内置基础预设“全部列”，用户预设在其后追加。
  同数据集同名预设可选中后更新当前列；新建时遇到同名预设会拒绝，避免覆盖另一份
  配置。名称去首尾空白、忽略大小写比较，长度限制 80 字符，空名称、空列和内置名称
  都会被阻止。
- 载入预设时按当前 `columns` 过滤：只使用仍存在的列并保持预设保存时的列顺序，
  当前数据集已不存在的旧列会从所选列中剔除并在界面明确显示忽略数量；若全部失效，
  则阻止静默变成空选择。设置 JSON 损坏、旧版本字段或空预设都会安全回退为内置
  “全部列”，不会让导出弹窗失效。

### 界面与操作

- 导出弹窗保留数据集/记录数与原“全选 / 清空”动作，在列清单上方增加两行高密度
  控件：第一行为“列预设”下拉框、载入、删除；第二行为预设名称输入和“保存当前列”。
  切换列会清除上一条预设提示，避免旧反馈误导当前选择。
- 删除自定义预设先打开独立确认弹窗，说明只删除预设、不改变当前已选列；删除成功后
  下拉恢复内置“全部列”。预设反馈使用可换行文本，成功与错误采用不同语义色。
- 已用 `uiShot` 在 1280×820 深色界面渲染核对含 16 列的主弹窗及删除确认弹窗：
  两个自定义预设、当前预设、名称为“壳体质量日报”的保存区、反馈文本、滚动列清单
  与底部“已选 6 / 16”均完整显示，没有横向溢出或按钮挤压。

### 验证与边界

- `DataQueryPageTest` 15/15：新增用例覆盖内置“全部列”、按数据集隔离保存、任意
  自定义列键保留、载入时过滤已失效字段、同一选中预设更新、未选中同名预设拒绝
  覆盖、删除恢复内置项，以及损坏设置安全回退。
- `tools/i18n-check.py` 2368 条全部翻译，`qmllint -I build -I ui/qml` 对查询页、
  预设模块、翻译表无输出；`PagesLoadTest` 4/4 通过。
- `ctest --test-dir build --output-on-failure` 最终 5/5 通过（含完整测试套件、
  插件加载、算法插件与 Aravis 相机冒烟）。
- 预设只复用导出列集合，不保存筛选、排序、权限选项或导出格式；它属于本地工作站
  界面配置，不随部署包、离线验收包或生产数据记录同步到其他设备。

## 142. 生产记录模板：字段级敏感读取角色授权（第 142 轮）

### 问题与契约

- 第 134 轮只实现了角色级 `production.sensitive.read`：具备该能力即可读取所有敏感
  字段原值，不具备能力的角色永远不能读，无法表达“某字段允许操作员读取、另一字段只
  给工程师”的字段级策略；模板里的 `sensitive` 当时只是脱敏开关。
- 本轮为模板字段新增可选 `sensitiveRoles` 数组（角色存储名，如 `operator` /
  `engineer` / `admin`），角色清单统一来自 `AuthManager.roles()`，QML 不写死角色
  选项；新增 `AuthManager::supportedRoleNames()` 让 C++ 模板校验复用同一来源。
- 策略语义：
  - `sensitive` 为 false 时忽略并移除 `sensitiveRoles`；空列表不会写入规范化 JSON，
    已有模板的校验和保持稳定。
  - `sensitive` 为 true 且声明非空 `sensitiveRoles` 时，仅列出的角色可读取该字段
    原值；未声明或空数组沿用默认能力 `production.sensitive.read`（当前为工程师/
    管理员）。
  - 角色名去空白、转小写、去重并排序后落盘；未知角色由模板校验拒绝并返回包含
    `sensitiveRoles` 的错误。
- `PostgresStore::queryData()` 不再在入口直接剥离 `includeSensitive` 或写允许审计，
  而是在主线程注入可信的 `viewerRole` / `baseSensitiveAllowed`（覆盖 QML 传入的
  同名参数）。`ProductionJournal` 按每行 `template_id + template_version` 读取模板，
  逐字段裁定是否脱敏；`workpieces` / `workpieceChain` 的 `dynamic_fields` 与
  `workpieceHistory` 事件 payload 的 `fields` / `dynamicFields` / `overrides` 共用
  同一策略，返修覆盖值无法绕过脱敏。
- 查询结果返回时由 `PostgresStore::handleQueryFinished()` 写入审计：有字段被原样
  返回时记录 `allowed` 及 `dataset=... fields=... role=...`；请求了敏感读取但既无
  基础能力也未命中任何字段授权时，沿用拒绝审计并设置错误提示；具备基础能力但没有
  敏感值出现时记录 `fields=none`。审计元数据在转发给 QML 前移除，不改变既有结果结构。

### 界面与操作

- 模板工作台的字段详情在勾选“脱敏（敏感字段）”后显示“敏感读取角色”区：角色复选框
  直接遍历 `AuthManager.roles()`（操作员 / 工程师 / 管理员），编辑态可勾选或取消；
  下方提示“勾选后仅所选角色可读取该字段原值；全部取消则沿用默认敏感读取权限（需
  production.sensitive.read 能力）”。取消敏感标记时清空已选角色，避免隐藏的旧授权。
- 角色选择参与字段差异比较：仅修改 `sensitiveRoles` 也会在“变更”中列出，发布前复核
  可以看到权限变化；新模板与复制版本沿用同一校验。
- 数据查询页的“显示敏感字段”复选框改为对已登录用户在 `workpieces` 与
  `workpieceHistory` 数据集显示；勾选后由查询边界按当前角色逐字段决定原值或 `***`，
  不再要求具备全局能力才允许发起请求。提示文案更新为“敏感字段默认显示为 ***；
  勾选后仅显示当前角色有权读取的字段原值”。
- 已用 `uiShot` 在 1280×820 深色界面渲染核对字段 `employee.idCard`（已选操作员、
  工程师）与提示行：角色复选框、说明、字段约束区布局完整，没有横向溢出或遮挡。

### 验证与边界

- `ProductionJournalTest` 14/14：新增用例覆盖未知角色被模板校验拒绝、非敏感字段的
  `sensitiveRoles` 被移除、重复角色去重、显式角色矩阵与默认能力回退、管理员/操作员/
  工程师/未登录四种视角的 `dynamic_fields` 脱敏、返修事件 payload 的脱敏，以及
  `allowed` 审计包含字段与角色。
- `DataQueryPageTest` 16/16：新增用例覆盖模板字段 `sensitiveRoles` 解析、角色变更进入
  模板差异、切换角色后重新发布内容、非法角色阻止发布、非敏感字段不携带角色列表。
- `AuthManagerTest` 9/9、`QmlComponentsLoadTest` 13/13、`PagesLoadTest` 4/4 通过。
- `tools/i18n-check.py` 2371 条全部翻译；`qmllint -I build -I ui/qml` 对模板工作台、
  查询页与翻译表无输出。
- `ctest --test-dir build --output-on-failure` 最终 5/5 通过。
- 本轮完成的是敏感字段的字段级读取授权；多人审批流、敏感字段落盘加密、逐字段保留
  策略执行审计与导出列预设的跨设备同步仍未实现。

## 143. 导出列预设：文件导出/导入与跨设备迁移（第 143 轮）

### 问题与契约

- 第 141 轮的导出列预设只存在当前工作站的本地设置 `production.exportColumnPresets`
  中，换一台电脑就要重新配置；本轮增加人工可搬运的 JSON 文件交换，不引入账号、
  云服务或在导出文件中携带数据集/查询内容。
- 文件格式固定声明 `format: "MachineVisionExportPresets"` 与
  `schemaVersion: 1`，只写入按数据集组织的自定义预设；内置“全部列”不进入文件。
  导出对象由 `ExportPresetStore.serializeExport()` 生成，写入前再次规范化名称、
  去重列并过滤无效条目。
- 导入由 `parseImport()` 解析：兼容上述标准格式和“裸数据集映射”；拒绝空文件、
  超过 2 MB、非法 JSON、格式错误、未来版本、没有有效预设以及超过 2000 个原始预设
  的文件，并返回稳定的错误码供界面翻译。单个无效条目会被跳过，响应中的
  `skipped` 给出数量。
- 合并由 `mergeStore()` 完成：同名同列视为已存在并跳过；同名但列不同时保留现有
  预设，为新预设生成 `名称 (2)`、`名称 (3)` 等不冲突名称（名称长度受 80 字符
  约束），不会静默覆盖现场配置；不同数据集的同名预设互不冲突。

### 界面与操作

- 导出列预设弹窗的操作行在删除按钮后新增“导出全部自定义导出列预设”和“从 JSON
  文件导入导出列预设”两个图标按钮，分别打开系统保存/选择文件对话框；没有自定义
  预设时导出按钮直接提示“当前没有可导出的自定义导出列预设”，不产生空文件。
- 导出成功反馈显示预设数、数据集数和落盘路径；导入后反馈区分新增、同名冲突重命名
  和已存在跳过数量。没有新增时也明确报告“导入完成：没有新增预设”，并列出跳过的
  已存在数量；持久化失败不更新页面内存中的预设库。

### 验证与边界

- `DataQueryPageTest` 17/17：新增用例用两个临时工作目录模拟两台设备，覆盖标准文件
  导出内容、另一设备导入与应用预设、同名不同列再次导入时生成“只看判定 (2)”、
  空文件/非法 JSON/不支持版本/无预设的错误提示，以及导入结果重载后仍保留。
- `tools/i18n-check.py` 共 2390 条文案全部有英文翻译；`qmllint -I build -I ui/qml`
  检查查询页、预设存储与翻译表无输出。
- 用 `uiShot` 在 1280×820 深色界面渲染导出列预设弹窗：预设选择、载入、删除、
  导出/导入图标按钮、保存行与列清单均在容器内，无裁切或遮挡。
- 本轮只提供手动文件迁移；合并以名称和列集合为准，不记录来源设备，也不执行云端
  同步、自动分发或删除传播。

## 144. 生产记录模板：整组版本文件交换与冲突改名（第 144 轮）

### 问题与契约

- 第 129 / 136 / 142 轮已让自定义生产记录模板可编辑、版本化并按字段控制敏感读取，
  但模板与字段定义只存在于当前生产账本；换设备或建立同构测试环境时需要逐字段手工
  重建。本轮增加整组版本 JSON 文件交换，不携带任何工件、检测结果或敏感字段值。
- 文件格式声明 `format: "MachineVisionRecordTemplates"` 与 `schemaVersion: 1`，
  按 `templateId` 分组保存全部版本；每个版本包含版本号、名称、完整 schema 与源校验
  和，因此字段类型、约束、枚举、标准映射、`sensitiveRoles` 与保留策略均可完整
  搬运。只导出 `builtIn=false` 且不以 `default.` 开头的自定义模板，内置基础模板与
  `default.` 保留命名空间不进入文件；新建空白自定义模板与导入端也都拒绝使用该
  保留前缀，避免从另一条入口伪造内置模板。
- 导入上限为 4 MB、1000 个模板版本；空文件、非法 JSON、格式或版本不支持、空模板
  集、重复模板/版本、无效 ID/版本/名称/schema 均在调用存储前拒绝并返回稳定错误码。
- 合并以“模板 ID 整组”为决策单位并忽略 ID 大小写：目标端若已存在同名模板，只有
  待导入的每个版本都在相同版本号下拥有完全相同的 schema（按稳定键序 JSON 比较）
  时才整组跳过；只要存在差异或缺失，就把整个待导入组改名为 `原ID.imported`、
  `原ID.imported2` 等（保持 128 字符 ID 上限）并按原版本号导入。这样不会把来源端
  版本混入目标端同名谱系，也不会静默覆盖已有定义。文件内校验和仅用于交换说明，
  等价判断与目标落盘校验和都由 schema 及既有 `registerRecordTemplate()` 边界负责。

### 界面与操作

- 模板工作台标题栏增加“从 JSON 文件导入记录模板”和“导出全部自定义记录模板”两个
  紧凑图标按钮，分别打开系统文件选择/保存对话框；编辑草稿、加载中、发布中或导入中
  均禁用，导入还要求当前用户具备 `recipe.publish`。导入期间禁止关闭弹窗、切换模板
  或启动发布，避免两条异步写路径交错。
- 导出成功反馈模板数、版本数与路径；导入完成反馈成功版本/模板数、已存在跳过数、
  同名冲突重命名数及最多 3 组 `来源 ID → 新 ID` 映射。逐版本结果会继续处理后续
  条目，部分失败时显示失败数量与首个错误；全部因冲突改名时反馈明确提示改名后的 ID，
  现场可据此重新绑定配方。

### 验证与边界

- `DataQueryPageTest` 18/18：新增 `productionTemplateFileRoundTripAndConflictRename`
  覆盖内置模板不导出、版本按号排序、敏感角色/保留策略原样往返、冲突时整组改名并
  保留版本号、精确重复跳过、部分失败后继续导入、未来版本拒绝与 `default.` 伪造拒绝。
- `tools/i18n-check.py` 2426 条文案全部有英文翻译；`qmllint -I build -I ui/qml`
  检查模板工作台、交换模块与翻译表无输出。
- 用 `uiShot` 在 1280×820 深色界面渲染工作台：标题栏导入/导出图标、不可变标签、
  关闭按钮与状态条均未挤压或裁切，模板列表和字段区保持原布局。
- 导入通过现有异步注册边界逐版本提交，不是数据库事务：后续版本失败不会回滚先前
  成功版本，本轮不会自动合并两个同名模板的版本谱系，也不提供云端同步、签名信任
  或冲突版本差异编辑器；发生改名后配方需手工切换到新模板 ID。

## 145. 串口与 Modbus RTU：基础候选加自定义参数（第 145 轮）

### 问题与契约

- 连接设置的串口端口下拉只显示运行时枚举到的设备，波特率下拉只提供常用速率；
  虽然 C++ 连接管理器接受任意非空串口路径和 `1..2000000` 的整数波特率，界面却把
  已枚举项误当成完整允许清单，虚拟串口、未识别驱动路径和特殊波特率无法配置。
- 本轮把端口与波特率改为“内置基础候选 + 自由输入”：常用端口仍可直接选择，也
  可输入任意自定义串口路径；常用波特率仍保留，也可输入 `1..2000000` 的整数。
  校验职责仍由连接管理器和最终连接边界承担，不让前端候选列表决定设备能力。
- 刷新端口会重新向连接管理器探测并保留当前自定义值。枚举结果先复制、去空白、
  去重再写入界面选项，不能原地修改管理器返回的数组；选择或重置后同时更新
  `currentIndex` 与 `editText`，自定义项不因刷新或重置被静默替换。

### 界面与操作

- 端口字段改为可编辑下拉框，右侧增加紧凑刷新图标；波特率改为带整数范围校验器的
  可编辑下拉框。两者均提供说明性 ToolTip 与 `Accessible.name`，常用值仍保持原
  号的快速选择，不需要先切换模式才能输入。
- 读取当前表单值时使用可编辑文本 `editText`，而不是仅代表当前模型索引的
  `currentText`；因此 `currentIndex = -1` 的自定义值也能正确保存到连接参数。
- 已用 `uiShot` 在 1280×820 深色界面渲染 Modbus RTU 配置：自定义
  `/dev/cu.project-usb`、`250000` 波特率、刷新按钮、从站地址与选项区均完整显示，
  文本未裁切，刷新按钮没有挤压端口框。

### 验证与边界

- `ConnectionPanelTest` 15/15：新增用例覆盖加载自定义端口与非标准波特率、控件可
  编辑状态、刷新时保留当前自定义端口并接纳新枚举值、直接编辑后进入
  `connectionParams`，以及重置恢复最新探测端口与默认 `115200`。
- `ConnectionPageTest` 5/5、`SerialConnectionTest` 4/4、
  `ModbusRtuConnectionTest` 5/5、`PagesLoadTest` 4/4 通过；
  `qmllint -I build -I ui/qml` 无输出，`i18n-check` 2430 条文案全部有英文翻译。
- 界面只负责输入与范围提示；串口路径最终是否可打开、驱动是否接受某个波特率仍由
  操作系统和 Qt SerialPort 在建立连接时确认。本轮不改串口协议、数据位/停止位/
  校验位的既有枚举，也不把设备特定参数硬编码进通用连接配置。

## 146. 全局变量：结构化 JSON 配置与脚本对象注入（第 146 轮）

### 问题与契约

- 生产记录模板早已支持 `json` 字段，但全局变量页和“生产字段”弹窗只提供
  `string` / `number` / `boolean` 三种类型。导入的 `json` 变量在界面会显示成
  `[object Object]`，再次保存时还可能被压成字符串，造成配置结构静默损坏。
- 本轮增加内置 `json` 类型，专门保存 JSON 对象或数组。类型不是用户任意编写的
  字符串：基础类型保持稳定语义，结构化内容用标准 JSON 语法扩展，不把字段清单或
  对象键写死在界面。
- 管理器把 JSON 值保存为 `QVariantMap` / `QVariantList`，文件读写保留嵌套对象与
  数组；非法 JSON、标量 JSON 或空内容不会创建变量、不会污染已有值，也不会顺带
  创建空分组。导入文件中的未知未来类型按原值保留，不再降级成字符串。
- 脚本注入边界递归把嵌套 `QVariantMap` / `QVariantHash` / `QVariantList` /
  `QStringList` 转换为真正的 JS 对象和数组。脚本读取对象字段、检查
  `Array.isArray(...)` 与按索引访问的结果均与保存结构一致；界面提示同步改为
  “直接使用同名标识符”，不再误导为不存在的 `global.*` 对象。

### 界面与操作

- 全局变量类型下拉增加 `json`。列表不直接展示可能很长的原始文本，而显示
  “对象 · N / 数组 · N”摘要；完整内容在 ToolTip 中，右侧展开按钮打开共享
  `JsonValueEditorDialog`。弹窗提供格式化 JSON、横纵滚动、即时语法校验、
  `Ctrl/Cmd + Enter` 应用与错误保留，不在关闭前修改模型。
- “生产字段”弹窗复用同一摘要与编辑器；`record.*` JSON 字段先显示结构化摘要，
  展开后可编辑完整对象或数组，保存前校验并继续写入原分组与 `GlobalVars.json`。
- 已用 `uiShot` 在 1280×820 深色与英文界面渲染核对：全局变量 JSON 摘要与展开
  按钮、生产字段弹窗的字符串/数字/JSON 行、嵌套 JSON 编辑器的长内容滚动、
  底部快捷键提示与操作按钮均完整显示，没有裁切、遮挡或字段高度为零。

### 验证与边界

- `GlobalVariableManagerTest` 9/9：新增 JSON 文本解析为嵌套对象/数组、文件往返、
  脚本映射保持结构化、非法更新不覆盖旧值、失败时不创建分组，以及未知类型保留
  结构化原值。
- `GlobalVariablesPageTest` 7/7：新增页面与弹窗交互用例，覆盖 JSON 摘要读取、
  非法内容拒绝、有效数组应用并落盘，以及生产字段弹窗中的 JSON 编辑与保存。
- `ReviewFixesTest` 6/6：脚本实际读取 JSON 对象字段和嵌套数组，确认
  `Array.isArray(...)`、索引访问及直接同名标识符可用。
- `QmlComponentsLoadTest` 13/13、`PagesLoadTest` 4/4、
  `ApplicationRecipeVersioningTest` 8/8、`ApplicationRecipeFlowTest` 7/7 通过；
  `qmllint -I build -I ui/qml` 无输出，`i18n-check` 2442 条文案全部有英文翻译。
- `json` 类型当前接受对象或数组；文本、数字和布尔仍使用各自基础类型，不把
  `"true"`、`"42"` 这类标量伪装成结构化数据。变量类型仍由程序定义，不支持新增
  自定义类型名称；未知类型只做兼容保留，不把任意字符串当作可执行语义。

## 147. 生产字段：整批校验与失败原子回滚（第 147 轮）

### 问题与契约

- “生产字段”弹窗原先在 `saveFields()` 内逐行读取、校验并立即调用管理器更新变量。
  第二行数字或 JSON 无效时，第一行已经留在运行时状态；文件写盘失败时，所有新值
  也继续留在内存，造成界面提示保存失败但运行实际使用了未落盘配置。
- 本轮把保存拆成两个阶段：先遍历全部字段完成类型转换与校验，任何一行失败都不触碰
  管理器；全部通过后再抓取分组和变量快照，统一写入管理器并原子保存
  `GlobalVars.json`。
- 任一管理器写入失败或文件保存失败都会恢复保存前的全部分组与非 `record.*` 变量，
  保持 JSON 对象/数组结构不变；不发射 `fieldsSaved()`、不关闭弹窗，用户可修正后
  重试。磁盘侧继续由 `QSaveFile` 保证失败时旧文件不留下半截内容。

### 界面与操作

- 数字、布尔、字符串和 JSON 字段都先在准备阶段生成最终值，后续行校验失败不再
  产生“前面几项已经生效”的假象。JSON 仍复用结构化编辑器，字段列表不改布局。
- 写盘失败提示改为“字段保存失败，已恢复原值：GlobalVars.json 写入失败”；英文
  状态采用紧凑表达，避免在底部操作栏被省略号截断。
- 已用 `uiShot` 在 1280×820 深色与英文界面渲染失败状态：红色故障标记、完整恢复
  提示、字段摘要和“取消 / 保存”按钮均在弹窗内，没有遮挡或挤压。

### 验证与边界

- `GlobalVariablesPageTest` 8/8：新增原子保存用例，先让第二行数字无效，确认第一行
  已在界面的改动没有写入管理器；随后制造 `GlobalVars.json` 目标不可写，确认所有
  `record.*` 值、其他分组中的 JSON 变量和分组列表均恢复，`fieldsSaved()` 未发射。
- `GlobalVariableManagerTest` 9/9、`ReviewFixesTest` 6/6、
  `QmlComponentsLoadTest` 13/13、`PagesLoadTest` 4/4、
  `ApplicationRecipeVersioningTest` 8/8、`ApplicationRecipeFlowTest` 7/7 通过；
  `qmllint -I build -I ui/qml` 无输出，`i18n-check` 2442 条文案全部有英文翻译。
- 回滚保证的是当前弹窗一次保存操作不留半套状态；它不把运行中的状态机与脚本执行
  变成数据库事务，弹窗仍只在运行页非运行状态开放。字段值定义继续来自
  `record.*` 全局变量，不新增写死字段名。

## 148. 生产数据查询：可扩展筛选预设（第 148 轮）

### 问题与契约

- 查询页已经能按数据集保存导出列，但时间范围、排序、每页数量和筛选条件每次都要
  重填。高端视觉软件通常会把常用查询保存成预设，同时保留临时追溯条件，不能把
  两套语义混在一起。
- 本轮新增 `production.queryFilterPresets`，按数据集保存查询预设。基础捕获内容
  包括时间范围、排序字段/方向、每页数量和当前界面实际提交的筛选值；当前页码、
  选中行、查询结果、临时上下文筛选和“显示敏感字段”开关不入预设，应用后也不会
  把 `includeSensitive` 或旧页码带去查询。
- 存储格式只要求每条预设是 `{name, criteria}`，`criteria` 是任意 JSON 对象，
  不把筛选字段清单写死在预设仓库里。页面按当前数据集的实际可用控件消费已知键；
  当前版本不适用的同名键，以及完全未知的未来键，都原样放入扩展条件并在后续查询
  与同名更新时保留。这使以后新增筛选控件无需迁移旧预设结构。

### 界面与操作

- 筛选卡片在排序行下增加一条紧凑的“查询预设”工具栏：下拉选择、应用、名称输入、
  保存和删除。用户从下拉选择预设时立即应用；应用按钮可在手工修改后重新套用原
  预设。选择预设后名称框带入当前名称，改完条件直接保存即可更新同名预设；换成
  新名称则创建另一条。
- 预设名最多 80 个字符，同名判断忽略大小写；保存前校验时间格式，非法日期不会
  先清空当前筛选再报错。应用预设会明确清除临时上下文筛选，使输入框显示的条件与
  实际查询参数一致；应用过程先完整校验，再重置受控条件并回到第一页。
- 清空“质量筛选”或“追溯/投递筛选”只清当前可见组。若预设还带有当前界面不可见的
  扩展条件，则保留这些条件并提示数量，不静默丢失；只有没有扩展条件时才同时取消
  预设选择并清空名称。删除使用无光晕的紧凑确认弹窗，删除后当前查询条件不变。
- 已用 `uiShot` 在 1080×820 深色、浅色和英文界面渲染查询页，并单独渲染删除确认
  弹窗：预设下拉、应用/保存/删除按钮、名称框与完整状态提示均未挤压、裁切或遮挡，
  英文反馈也不会被省略号截断。

### 验证与边界

- `QueryPresetStore.js` 最多保存每个数据集 2000 条预设；单条条件限制为 128 个键、
  512 个值、8 层嵌套和 64KB 序列化文本。数组兼容 Qt QML 的 `V4Sequence`，但普通
  对象自己的 `length` 字段不会被误判成数组；超长稀疏数组、非有限长度以及损坏
  JSON 都会安全拒绝或回退，不阻塞 UI 线程。重名索引和键名校验不会与
  `constructor` / `__proto__` 等原型名称冲突。
- `DataQueryPageTest` 20/20：新增两例覆盖按数据集隔离、捕获与应用、同名更新、
  删除、自动重载、保留名往返、任意嵌套扩展键、普通对象 `length` 字段、超大/非
  有限数组、129 键上限、上下文优先级、跨数据集同名键透传、清空分组保留扩展条件、
  页码复位、无效时间以及条件落盘失败回滚。
- `tools/i18n-check.py` 2467 条文案全部有英文翻译；`qmllint -I build -I ui/qml`
  检查查询页、预设仓库与翻译表无输出；全量 `ctest --test-dir build
  --output-on-failure` 5/5 通过。
- 预设中的起止时间是保存时的绝对时间快照，不保存“近 7 天”这类相对规则；时间
  快捷按钮仍用于临时生成新范围。本轮只做本机设置持久化，不新增文件交换、云端
  同步或跨设备分发；未知扩展键会原样交给查询边界，但是否生效仍由当前后端决定。

## 149. 交付验收：内置基础项与可扩展自定义项（第 149 轮）

### 问题与契约

- 交付验收清单原先在构造函数里写死 14 项，只有“通过 / 失败”两个内存操作；重启后
  最新结果和动态追加项全部消失，页面也不能新增、编辑或删除自己的验收要求。
  这不符合“提供基础项，但允许用户继续扩展”的配置原则。
- 本轮保留 14 个内置基础项作为稳定模板：内置项的名称、分类和定义不可改，也不能
  删除，但每个项目是否属于发布必需项可以调整。用户可新增自定义项，定义字段为
  稳定 ID、名称、自由文本分类、说明、是否必需以及可透传的 `metadata` 扩展对象；
  分类不做固定枚举，后续无需修改存储格式即可增加新的组织方式。
- 验收项 ID 创建后不可修改，新增时限制为字母、数字、点、下划线和连字符，最多
  128 个字符；重名判断忽略大小写。名称、分类、说明另有长度上限，均由模型边界
  校验，不依赖界面单独拦截。重复 ID、与内置项冲突、修改内置定义和删除内置项
  都返回稳定错误码。
- `recordResult()` 保留旧兼容路径：传入完整定义字段的未知 ID 可创建自定义项并
  记录结果；只有状态、没有任何定义字段的未知 ID 返回 `CHECK_NOT_FOUND`，避免
  已删除项目被迟到的自动回调重新创建。任何必需项未通过或未执行时，
  `releaseReady` 仍为 `false`，自定义必需项具有相同约束。
- `resetAcceptanceScenarios()` 保持原有语义，只清空 `acceptance.*` 场景结果；
  新增 `resetAllResults()` 清空全部项目的最新结果。两者都保留内置项必需性覆盖、
  自定义定义和说明。定义修改不会覆盖 `updatedAt` 所代表的最近一次结果时间，
  定义编辑时间在内部单独维护。

### 持久化与恢复

- 状态保存到 `<应用数据目录>/Acceptance/checklist-state.json`，与默认导出的
  `acceptance-*.json` 报告分开。文件包含固定格式标识、`schemaVersion`、内置项
  必需性覆盖、自定义定义顺序和全部最新结果；结构不完整、类型错误或 JSON 损坏时
  不使用半份状态，而是回退到内置默认清单。
- 所有写入均先构造候选状态，再用 `QSaveFile` 原子提交；只有提交成功后才替换内存、
  增加 `revision` 并发出一次 `changed`。目标路径不可写、被目录占用或提交失败时，
  定义、必需性、结果、顺序和修订号都保持原样，只在 `lastError` 暴露原因。环境
  检查的多项更新也合并为一次落盘，不再逐项提交。
- 运行页每个工件会报告相机采集结果，但验收证据不需要按工件频率写盘。
  `cameraCapture` 在状态变化时立即记录，同状态最多每 60 秒刷新一次证据；失败写盘
  不推进 `updatedAt`，下一工件会重试，不会因节流吞掉状态变化。
- 损坏文件会保留为 `checklist-state.json.corrupt-<UTC 时间>` 后再恢复默认清单；
  如果备份失败则进入保护状态并拒绝覆盖。来自更高 `schemaVersion` 的文件同样使用
  默认项启动但绝不降级写回，防止旧程序破坏新版本配置。成功修复并提交后才清除
  告警。加载告警与临时操作错误分开维护，成功导出报告不会伪装成配置已经修复；
  只有一次真实成功提交才清除恢复告警。

### 界面与操作

- 诊断页“交付验收”卡片增加“管理验收项”入口、必需项标记和持久化告警；数据目录
  卡片显示清单文件位置。管理弹窗采用高信息密度左右分栏：左侧是可滚动的完整
  验收项列表，右侧是定义、必需性、最新结果与操作区。
- 内置项只开放必需性切换，其他字段明确禁用且不显示删除按钮；自定义项可新增、
  编辑、删除，ID 在编辑态只读。删除定义与“重置结果”使用弹窗内嵌确认条，明确
  说明会同时删除最新结果，或只清空结果并保留全部定义；确认条没有阴影或光晕。
- 打开已保存的自定义项时会自动滚动到当前选中行，不因 14 个基础项排在前面而出现
  “右侧选中了、左侧看不见”的状态。所有操作失败都保留表单内容并在弹窗顶部显示
  原始错误，成功后才刷新列表与最新结果。
- 已用 `uiShot` 在 1080×820 深色、浅色、英文界面和 900×700 小窗口渲染检查：
  基础项/自定义项编辑、新建表单、无光晕确认条、滚动定位、存储路径、按钮和长说明
  均完整显示，没有裁切、遮挡或布局跳动。

### 验证与边界

- `AcceptanceChecklistTest` 14/14：新增覆盖自定义项增删改与证据持久化、重启恢复、
  `metadata` 嵌套往返、大小写冲突、内置项保护、未知结果不复活已删除项、重置保留
  定义、损坏文件备份回退、导出不清除未修复告警、1001 个自定义项的超限文件拒绝
  加载、高版本拒绝覆盖、写盘失败内存回滚，以及自定义项自动进入 JSON 报告、
  Markdown 报告和诊断故障包。
- 报告与故障包继续由 `evaluation()` 统一生成，因此无需再维护第二份验收项清单。
  Markdown 报告新增“验收标准”列，JSON 保留 `description`、`kind`、`metadata`；
  导出 JSON/Markdown 也改用 `QSaveFile`。
- `python3 tools/i18n-check.py .` 2500 条文案全部有英文翻译；
  `qmllint -I build -I ui/qml` 检查诊断页与管理弹窗无输出；全量
  `ctest --test-dir build --output-on-failure` 5/5 通过。
- 当前可编辑的扩展属性只有 `metadata` 对象，界面不提供任意键编辑器；它用于在
  后续版本增加验收项附加数据而不破坏旧文件。新增业务要求应优先创建自定义项，
  不应把客户名称、分类或记录项写进内置代码清单。自定义项总量限制为 1000 个，
  这是防止无界增长的技术边界，不限制分类或名称枚举。

## 150. 可扩展角色与能力组合（第 150 轮）

### 问题与契约

- 账号权限此前只有 `Operator` / `Engineer` / `Admin` 三个硬编码枚举，角色下拉、
  能力矩阵和用户表都以枚举值存储。现场需要“质检员”“设备维护”这类只拥有部分
  能力的岗位时，只能把用户升成工程师或管理员，权限过大且无法持久化独立角色。
- 本轮保留三个内置角色作为稳定基础模板，并允许管理员创建、复制、编辑和删除
  自定义角色。内置角色只读、不可删除；自定义角色由稳定角色 ID
  (`custom.<随机标识>`)、名称、说明和任意能力组合构成，最多 64 个。角色名称
  上限 48 个字符、说明上限 240 个字符，默认空能力组合是只能登录的只读角色。
- 能力目录由 `AuthManager.capabilityCatalog()` 统一提供，覆盖原有 23 项能力并
  新增 `roles.manage`，每项带分组、名称与说明。`Admin` 永远拥有完整能力目录，
  `Operator` / `Engineer` 维持原有能力边界；`roles.manage` 仅内置管理员持有，
  创建或修改自定义角色时显式拒绝该项；加载角色文件时，未知或未授权能力不会
  获得权限，而是作为 opaque 能力原样保留并告警，后续保存或编辑角色不得丢失。
  角色名称在全部内置与自定义角色间按大小写不敏感方式保持唯一，避免用户分配
  和敏感字段授权下拉出现同名角色。
- 即使自定义角色获得 `users.manage`，也不能分配 `Admin` 角色或修改、重置
  内置管理员账号；除此以外，非管理员只能创建、修改或重置能力集合为自身能力
  子集的账号，更新时同时校验目标账号当前角色与拟分配角色，未知或缺失角色失败
  关闭，避免通过用户管理创建或接管更高权限账号。
- 业务权限判断改为按当前用户的稳定角色 ID 查询能力集合，未知或已缺失的角色
  ID 按零能力失败关闭，不再猜测回退到某个内置角色。`currentRoleId`、
  `currentRoleLabel` 供界面与查询边界使用；旧 `currentRole()` 枚举、
  `createUser(int)` / `updateUser(int)` 与 `roleLabel(int)` 作为兼容入口保留，
  内置角色映射不变。

### 持久化与恢复

- 自定义角色保存到 `<账号目录>/roles.json`，格式标识 `MachineVisionRoles`、
  `schemaVersion=2`，兼容读取 v1，写入时包含退役标记与自定义角色；内置角色
  始终由代码提供，不随文件变化。
  文件使用 `QSaveFile` 原子提交并收紧为仅所有者可读写，用户表 `users.json`
  仍只保存角色 ID 字符串，内置角色的落盘值与旧版本兼容。
- 写入前先校验名称唯一性、长度、能力 ID 与数量上限；加载时同样检查重名，
  发现冲突按损坏文件备份回退。保存失败时恢复内存角色表与
  `rolesRevision`，不发出成功信号，只在 `lastError` 暴露原因。成功提交后才增加
  `rolesRevision`、刷新线程安全的可分配角色快照并清除目录告警。
- JSON 损坏或结构无效时先备份为 `roles.json.corrupt-<UTC>` 再回退内置角色；
  备份失败则进入禁止覆盖的保护状态。来自更高 `schemaVersion` 的文件同样只读
  回退，绝不降级写回。未知能力不授予权限但原样往返保存，有效性告警写入
  `roleCatalogWarning`。
- 删除自定义角色前检查所有账号引用，仍被账号使用时拒绝删除；内置角色改删一律
  拒绝。当账号引用解除后，删除不会物理抹除历史身份，而是标记为退役：不再出现
  在可分配 `roles()` 中，但保留在 `historicalRoles()` 与
  `knownRolePolicyNames()`，使已发布记录模板的 `sensitiveRoles` 仍可解析、
  编辑并重启恢复；退役角色 ID 永不复用。角色新增、修改、退役及校验拒绝都会写入
  安全审计，动作分别为 `role.create`、`role.update`、`role.delete`。

### 界面与操作

- 用户与审计页新增“角色管理”入口（仅 `roles.manage` 可见），弹窗采用高信息密度
  左右分栏：左侧可滚动角色列表区分内置/自定义/历史保留、角色 ID 与账号占用数，
  右侧编辑名称、说明和按分组展示的能力多选；内置与退役角色只读，可“复制为
  自定义”后调整能力。
  删除使用弹窗内嵌的无光晕确认条，写入失败保留表单并显示原始错误。
- 账号创建与编辑下拉改为绑定稳定角色 ID；已缺失角色的账号会在下拉中显示
  “未知角色”占位项并提示重新分配，直接保存不会静默改成第一个内置角色。
- 导航栏、底部状态栏和诊断页改为显示 `currentRoleLabel`；角色改名后当前会话
  立即刷新显示。生产模板字段的敏感读取角色复选同样使用角色 ID，并保留文件中
  已存在但当前目录缺失的旧角色 ID；退役角色显示为“历史角色”，可显式取消授权
  但不可重新勾选。真正未知的角色 ID 仍显示为“未知角色”并在发布时明确拒绝，
  避免静默丢失字段授权。
- 已用 `uiShot` 渲染用户页与角色管理弹窗的深色、浅色、900×700 小窗口、删除
  确认条和英文界面：能力分组、滚动区、只读字段、按钮与状态标签均完整显示，
  没有裁切、遮挡或布局跳动；深色/浅色基准截图保存在
  `docs/images/users-roles-{dark,light}.png` 与
  `docs/images/role-management-{dark,light}.png`，退役角色只读态另存于
  `docs/images/role-management-historical.png`。

### 验证与边界

- `AuthManagerTest` 16/16 通过：新增覆盖自定义
  角色创建/复制编辑/删除、能力组合生效、改名后当前会话标签更新、内置角色保护、
  `roles.manage` 越权拒绝、未知能力 opaque 保留、仍被账号使用的角色拒绝删除、
  大小写不敏感重名保护、`users.manage` 自定义角色的能力子集边界、
  退役角色历史策略保留且不可分配、`roles.json` 重启持久化、损坏文件备份回退、
  高版本拒绝覆盖与写盘失败回滚。
- `UsersPageTest` 5/5 通过，新增用例验证角色管理按钮、账号角色下拉按稳定
  `roleId` 选中自定义角色、弹窗内创建自定义角色以及用户编辑继续按角色 ID 提交；
  `NavigationSidebarTest` 8/8、`BottomBarTest` 6/6 通过。
- `DataQueryPageTest` 20/20 与 `ProductionJournalTest` 15/15 通过；新增用例覆盖
  敏感角色中的未知 ID 在编辑切换后仍保留、发布明确拒绝，以及自定义角色 ID
  从角色目录进入模板校验、查询脱敏和读取审计（`role=<custom.xxx>`）的完整链路。
- `outputDeliveries` 与 `mesDeliveries` 查询复用模板逐字段策略，对 `payload`
  中的 `dynamicFields` / `templateFields` / `event` / 字段值列表统一脱敏并回传
  `sensitiveAccess` 触发读取审计；数据库及 MES 原始投递内容不变。
- `python3 tools/i18n-check.py .` 全部新增文案均有英文翻译；
  `qmllint -I build -I ui/qml` 检查本次改动文件无输出；
  `cmake --build build --target appMachineVision uiShot machinevisionTests -j4`
  通过。
- 本轮只扩展本地角色目录与能力组合，不引入跨设备角色同步或外部身份提供方；
  自定义角色 ID 保存后不可修改，角色删除不提供级联改派，必须先把账号调整到
  其他角色。内置 `Admin` 始终保留完整能力与 `roles.manage`，防止自定义角色
  组合出可自我提权的管理闭环。

## 151. 声明式相机参数 Schema 与参数工作台（第 151 轮）

### 问题与契约

- 相机页原先按固定字段名硬编码曝光、增益、帧率、像素格式和 ROI 控件；插件
  新增设备参数、厂商扩展或不同设备能力时无法驱动界面，也不符合“内置基础项 +
  用户可扩展字段”的约定。
- 本轮把可编辑参数描述改为声明式 `parameterSchema`。`CameraManager` 优先读取
  设备 `parameterSchema()`（source=`device`），其次 provider
  `metadata().parameterSchema`（source=`provider`），旧设备缺省时按当前参数值
  推断（source=`inferred`，id=`camera.inferred`）。
- schema 支持 `number` / `integer` / `boolean` / `string` / `enum` 类型，以及
  分组、顺序、单位、说明、必填、高级、nullable、只读原因、数值范围/步进/小数位、
  字符串长度/正则、枚举选项等元数据；未知类型归一化为 `unsupported` 只读。
  当前版本为 1，未来版本整份只读。归一化限制 128 个参数、64 个分组、256 个
  选项、128 字符键和 16 KiB 字符串，并在 `issues` 报告重复键、非法范围/步进/
  正则/默认值等问题。`schemaFingerprint` 忽略 `issues` 并消除键、分组与选项
  顺序差异，反映实际 schema 内容。
- schema 只作描述，参数 map 仍是事实来源：未声明键（含嵌套厂商对象/数组）在
  应用、`cameraInfo().parameters`、预设保存与迁移中始终保留。只读与
  `unsupported` 字段仅允许保持当前基线值；未知枚举只有与基线相同才可通过。
  数值范围/步进/整数、字符串长度/正则与 enum 选项统一校验，失败返回字段级
  `code` / `message`，不写入 desired 配置。
- QML 表单只提交 dirty patch；C++ 端用基线 + 补丁校验完整候选值，成功后按设备
  回报值合并，仅覆盖回报键，未回报的补丁值和厂商扩展不丢失。
- 相机预设新增 `providerId` / `deviceId` / `schemaId` / `schemaVersion` /
  `schemaFingerprint` 身份字段；`compatibility` 分为 `exact`、
  `differentProvider`、`sameProviderDifferentDevice`、`schemaChanged` 与
  `unknownIdentity`；迁移按当前 schema 过滤兼容项且不改写原预设文件；更新预设
  时逐键合并 `parameters` 并保留顶层扩展。
- 异步应用请求带 `schemaRevision` 与最新 requestId：新请求、同步应用、schema
  变化或删除相机会让旧结果标记 `{ok:false, stale:true}` 且不写回状态/desired；
  删除相机同步清理 desired、runtime、schema、pending、preview 与状态，同名重建
  从默认值开始。
- `captureWithParams` 走 `applyCameraParametersForCapture()`，保留可信脚本
  `run.execute` 授权边界，不额外要求 `camera.configure`；交互入口
  `applyCameraParameters` / `applyCameraParametersAsync` 与 QML 页面仍要求
  `camera.configure`。

### 界面与操作

- 相机页参数区由 `CameraParameterFormWidget` 完全按 schema 渲染：分组可折叠、
  两列响应式布局、数值步进/单位/小数位、布尔开关、枚举下拉（未知基线值显示为
  当前未识别项并可保留）、字符串长度/正则校验、只读与不支持字段只读展示；
  嵌套 Repeater 使用整数模型与显式 `index` 绑定，不依赖易变的 `modelData`。
- `CameraParameters.js` 增加 `isArrayLike`，兼容 C++ `QVariantList` 在 QML 中
  呈现为 array-like `V4Sequence` 的行为；schema 更新且存在未应用草稿时保留草稿
  并提示，放弃后回落到新 schema 基线；后端 `fieldErrors` 回填到对应字段，编辑
  该字段后清除。
- 预设列表显示兼容状态；不兼容预设需显式“迁移兼容项”，迁移生成新草稿而不覆盖
  原预设；删除预设需内嵌确认。窄窗口下工具栏、参数控件与预设操作保持可读。
- 已用 `uiShot` 渲染 1080×1000 深色、浅色英文与 900×760 窄窗口：长标签、长分组
  名、未知枚举、只读/不支持值、错误提示、高级分组与滚动均正常，无裁切或遮挡；
  截图归档为 `docs/images/camera-parameter-schema-dark.png`、
  `docs/images/camera-parameter-schema-light-en.png` 与
  `docs/images/camera-parameter-schema-compact.png`。

### 复审修复

- 相机注册不再从 GUI 线程直接读取设备对象：初始参数与 schema 通过
  `CameraWorker::readSnapshotBlocking()` 在 I/O 线程取得。设备或 provider 的
  schema 可在运行期刷新，管理端按规范化 `schemaFingerprint` 检测变化并递增
  `schemaRevision`；显式空 schema 会回落到 provider 或 inferred，参数回报不会
  误把已有设备 schema 降级。
- desired 与 runtime 分离：创建配置与成功 apply 只保留显式期望键，设备自动变化、
  只读值和运行时回报单独保存；`cameraInfo().parameters` 按 runtime + desired 解析，
  旧 desired 不再掩盖设备自动变化，也不会把运行时变化反向写成 desired。
- 预设迁移保留目标 schema 未声明的厂商扩展（含嵌套对象/数组），只过滤已声明且
  不兼容的字段；C++ 与 QML 回退路径行为一致，原预设文件仍不改写。
- 表单在基线或 schema 更新时保留已编辑草稿，并把未编辑字段切换到新基线；schema
  变化提示使用独立警告条，不占用字段校验错误，也不阻止合法草稿继续应用。apply
  结果按 `requestId` 匹配当前在途请求，旧 stale 结果不会误解锁较新的请求。
- nullable 的 string / boolean / enum 提供明确的“设为空值（null）”状态，取消后
  恢复基线或 default；空字符串仍按 `minLength` / `pattern` 校验，不与 null 混同。
  C++ 无效 `QVariant` 在 QML 中呈现为 `undefined` 时，也按已存在字段的空值识别。
- Aravis schema 的 gain 与 timeout 范围与实现一致（gain `0..1000`、timeout
  `100..60000 ms`），越界在插件入口明确拒绝而不是静默 clamp；Hik/Aravis smoke
  同步校验 provider 与设备 schema 一致，并检查声明边界值和连接后的 runtime 参数。

### 验证与边界

- `CameraParameterSchemaTest` 11/11：覆盖归一化与告警、未来版本只读、
  范围/步进/整数/字符串/枚举校验、nullable 空值与空字符串区分、只读与未知枚举
  仅保留基线、稳定指纹、merge/filter/infer、数值选项跨类型比较与默认值约束。
- `CameraPageTest` 14/14：通用类型表单、两套不同 fake schema、未知枚举基线
  保留、仅提交编辑补丁、后端错误回填与清除、不兼容预设阻止与显式迁移、schema
  变化保留草稿、nullable 提交/恢复与无效 `QVariant` 基线、按 `requestId` 解锁
  busy、窄窗口布局与删除确认。
- `CameraTuningRecipeTest` 15/15：模拟相机 schema 元数据与嵌套未知参数往返、
  子集回报保留、校验失败不写 desired、异步/同步 stale 竞态、动态 schema 刷新与
  空 schema 回落、schema 变化期间 apply 失效、runtime/desired 分离、删除相机清理
  与同名重建、legacy inferred schema、预设顶层与未知参数保留、兼容分类、迁移保留
  未声明扩展且不改原文件。
- `CameraLivePreviewTest` 9/9（`captureWithParams` 在无 `camera.configure`
  的采集路径下应用曝光/增益）、`CameraPluginReloadTest` 9/9、
  `AcquisitionDiagnosticsTest` 8/8；`plugin_load_smoke` 与
  `aravis_camera_smoke` 增加 schema 元数据、厂商参数保留、范围一致性、越界拒绝
  与连接后 runtime 参数检查并通过。
- 已用 `uiShot` 渲染 nullable 表单的深色、浅色与窄窗口：空值标签、禁用控件和
  双列布局均完整显示，无裁切或遮挡。
- `python3 tools/i18n-check.py .` 2571 条文案全部有英文翻译；`qmllint` 检查本轮
  QML 无输出；全量 `ctest --test-dir build --output-on-failure` 5/5 通过
  （`machinevision_tests` 88 个套件）。
- 边界：schema 只描述用户可调参数，不替代设备 SDK 自身校验；provider/设备
  实现仍需把未知参数原样保存；当前 schema 版本不支持自动扩缩范围或跨设备字段
  语义转换，迁移只过滤兼容项，不猜测重命名。

## 152. 可扩展运行依赖与部署前核验（第 152 轮）

### 问题与契约

- 诊断页原先只展示 Tesseract 环境，并把缺失语言固定提示为 `chi_sim`；配方
  无法声明自己需要的 OCR 语言、硬件能力或现场人工确认项，部署检查也会在目标
  环境不具备所需能力时静默通过。本轮改为“配方声明依赖、目标工位核验”的模型，
  不把 OCR、相机、脚本或现场条件写死成固定检查清单。
- 配方 `configuration.deploymentRequirements` 是可扩展数组；每项用稳定 `id`
  标识，大小写不敏感唯一、限定 `[A-Za-z0-9][A-Za-z0-9._-]{0,127}`，
  最多 128 项。未知 `kind`、未知顶层字段和任意 `metadata` 均原样保留，编辑、
  导出、导入和配置对比不丢字段。
- 内置输入辅助只覆盖常用类型，不限制扩展：
  - `ocrLanguage`：按实际 tessdata 与可选 SHA-256 核验，拒绝路径穿越和符号
    链接越界。
  - `capability`：支持以点分隔的开放环境路径（如 `tooling.trigger`）和可选
    `expected`，期望值支持文本、数字、布尔与 JSON 结构。
  - `manual` 与未知 `kind`：必须按稳定 ID 显式人工确认，不伪装为自动通过。
- 缺失、未核验或人工确认项在界面逐项可见，必需项未通过时阻断导入；`optional`
  只告警。缺少运行环境快照时机器检查返回 `unverified`，不会默认通过。
  `ScriptManager` 提供 `setRuntimeEnvironmentExtension` /
  `clearRuntimeEnvironmentExtension` 汇总入口，扩展命名空间可接入开放能力
  路径，核心 `ocr` / `barcode` 字段不可被覆盖。

### 部署包与兼容

- 部署包升至 `schemaVersion = 2`，继续兼容并检查 v1。导出报告增加
  `runtimeRequirementCount`；检查报告增加 `runtimeRequirements`、
  `runtimeRequirementCount`、`runtimeRequirementPassedCount` 与
  `checkedRuntimeEnvironment`。
- 旧 `inspectDeploymentPackageDetailed` / `importDeploymentPackageDetailed`
  保持兼容；界面与需要目标环境核验的调用使用带运行环境和确认 ID 的
  `inspectDeploymentPackageWithRuntime` /
  `importDeploymentPackageWithRuntime`。
- 显式运行依赖始终从配方配置读取，不信任包内可篡改的冗余摘要；资产扫描和
  导出脱敏跳过 `deploymentRequirements`，其未知字段与 `metadata` 在部署包
  往返中保持原样，也不被误计入凭据清单或业务附件。
- 发布阶段阻断非法依赖定义，但不会因当前目标环境暂不支持而阻止配方发布。
- 配置对比保留 `deploymentRequirements`、`productionRecord`，并追加两侧所有
  未知顶层分区；未来扩展分区不会从对比结果消失。

### 界面与操作

- 新增 `DeploymentRequirementsDialog.qml`：支持增删复制、稳定 ID、任意
  `kind`、名称/目标/必需性/说明、扩展 metadata JSON，以及期望值类型
  （未设置/文本/数字/布尔/JSON）切换与清除；非法 JSON 或类型不匹配就地提示
  并禁止保存。窄窗口切换为单列并支持滚动。
- `RecipePage.qml` 接入依赖草稿同步、保存、新建、选择与部署包检查；检查结果
  按项展示状态、说明与人工确认勾选。人工确认可勾选也可取消，重检保留现场
  绑定输入；结构化英文反馈用于导入问题，不混入 C++ 中文消息。
- 诊断页移除固定 `chi_sim` 告警，改为客观展示发现的 OCR 环境，并说明必需
  语言由配方运行依赖清单决定。

### 复审修复

- 导出脱敏在递归前隔离 `deploymentRequirements`，避免 metadata 中的
  `token` / `path` 被删除、改写或产生伪凭据项；导入路径替换也跳过该分区，
  保证未知 metadata 与业务附件同路径时仍原样往返。
- `expected` 编辑器增加显式类型选择，合法解析后写回原生文本/数字/布尔/JSON；
  选择“未设置”会删除 `expected` 键恢复“只要求存在且为真”，解析失败不会改动
  已存值。类型切换同步下拉状态，测试可直接验证纯交互路径。
- 人工确认在已确认状态仍可取消；`capability` 仅在 `missing` / `unverified`
  时接受人工确认，机器已判定值不匹配的 `mismatch` 不会被人工勾选绕过。
- QML 与 C++ 对运行依赖字段类型一致：`id` / `kind` / `target` / `sha256`
  必须为字符串，避免界面显示有效而发布阶段才失败。
- 能力期望值按实际类型严格比较：字符串 `"42"` 与数字 `42`、数字 `2.1` 与
  字符串 `"2.1"` 不再因隐式转换判为相等；“未设置”明确提示“只要求存在且为真”。
- 导入确认行补充需求说明与格式化期望值，操作员可看到待确认条件；期望值 JSON
  校验失败时底部状态同步使用危险色，与 metadata 错误一致。
- 稳定 ID 查重使用无原型集合与 `hasOwnProperty`，`constructor` 等合法名称不会
  被误判为继承属性重复。

### 验证与边界

- `RuntimeRequirementsTest` 9/9；`ApplicationRecipeVersioningTest` 9/9；
  `ApplicationRecipeTest` 8/8；`ApplicationRecipeFlowTest` 7/7；
  `RecipePageTest` 11/11；`BinaryPipelineTest` 11/11。覆盖开放 capability
  路径与扩展提供者、OCR 缺失/哈希/路径穿越、未知 kind 与 metadata 往返、
  v1/v2 兼容、包内摘要篡改、人工确认与取消、期望值类型往返、部署包不误打包
  与不误脱敏 metadata。
- 已用 `uiShot` 渲染依赖编辑器与部署检查弹窗的深色、浅色英文与窄窗口，期望值
  类型行、长列表滚动、人工确认区和底部按钮均无裁切；临时预览文件已删除。
- `python3 tools/i18n-check.py .` 2660 条文案全部有英文翻译；`qmllint` 检查
  本轮 QML 无输出；`git diff --check` 通过；全量 `ctest --test-dir build
  --output-on-failure` 5/5 通过（`machinevision_tests` 89 个套件）。
- 边界：运行环境扩展提供者目前通过 `ScriptManager` 的 C++ API 接入，界面不
  提供任意代码式能力注册；能力路径只读环境事实，不能让用户在界面上直接伪造
  通过。metadata 随包导出，界面明确提示不得存放账号或凭据；敏感连接字段仍由
  既有现场绑定与凭据机制独立管理。

## 153. 声明式相机参数预设语义迁移（第 153 轮）

### 问题与契约

- 第 151 轮已经有声明式参数 schema 与同 key 兼容过滤，但跨型号/跨版本时参数
  键改名、枚举值字面量变化和单位换算仍要用户手工重填；把某家相机的映射写进
  应用也不符合“基础能力通用、差异由插件声明”的边界。
- 目标设备 `parameterSchema` 新增可选 `migrations` 数组，由设备或 provider
  显式声明旧预设身份与迁移规则，应用只执行声明，不内置厂商映射：
  - `source` 可使用 `providerId` / `deviceId` / `schemaId` /
    `schemaFingerprint` / `schemaVersion`，至少声明一个条件，所有声明条件都
    必须与来源预设一致才匹配；无法识别或未知条件不会扩大匹配范围。
  - `rules` 支持 `from` → `to` 字段改名、`values` 标量/枚举值映射、数值
    `scale` + `offset` 单位换算、整数目标四舍五入，以及 `clamp: true` 时按
    目标 `minimum` / `maximum` 收敛。`values` 与数值换算（`scale` / `offset` /
    `clamp`）互斥，混用会作为非法规则忽略并写入 schema `issues`。
  - 上限：16 个 migration set、共 128 条规则、每条规则 256 个值映射；键长度
    不超过 128，数值必须有限。非法 set/rule 不参与执行，不导致崩溃。
- `migrations` 不参与 `schemaFingerprint` 计算：只调整兼容规则、不改变参数
  契约时，已有预设不会因指纹变化被误判为 schema 已变化。

### 迁移语义与接口

- 新增 `CameraParameterSchema::migrationPlan(schema, sourceIdentity, sourceParameters)`，
  返回 `ok` / `matched` / `migrationIds` / `parameters` / `applied` /
  `skipped`。`applied` 记录 `from`、`to`、前后值、是否改名/值映射以及
  `scale` / `offset` / `clamp`；`skipped` 记录 `missing-target` /
  `target-present` / `readonly-target` / `unmapped-value` / `invalid-result` /
  `out-of-range`。
- 只有 `from` 在来源参数中、目标字段由当前 schema 声明且非只读时才尝试迁移；
  已存在的目标字段不覆盖；后续规则不能覆盖前面规则已产生或修改的目标键。
  改名成功且旧键不再由目标 schema 声明时移除旧键，仍声明时保留；失败时保留
  原值，未知扩展参数始终原样保留。
- 换算结果必须继续通过目标字段的类型、枚举、范围与步进校验；失败不会写入
  结果，只用 `skipped` 说明原因。没有任何 migration 匹配时，结果与旧
  `migrateParameters()` 的同 key 兼容过滤/未知扩展保留语义一致。
- `CameraRecipeManager` 新增 `Q_INVOKABLE migrationPlan(recipe, cameraInfo)`，
  旧 `migrateParameters()` 保留原签名并委托其 `parameters`，兼容旧界面与调用者。
- 边界：规则只支持声明式改名、标量映射与线性数值换算，不执行脚本或任意函数；
  设备侧若需要更复杂的语义转换，应先在 provider 中收敛为可声明的规则。

### 界面与操作

- `CameraPage.migrateRecipe()` 优先读取 `migrationPlan`；旧管理器回退到
  `migrateParameters()`。当计划包含 `applied` 或 `skipped` 项时不直接改草稿，
  而是打开 `CameraMigrationDialog.qml` 预览：展示原预设名、`from → to`、前后
  值、字段改名/值映射/单位换算/clamp 摘要与跳过原因；长列表可滚动，深色/浅色
  与窄窗口自适应。
- 弹窗确认“写入当前草稿”后才把 `plan.parameters` 逐项写入参数表单，并清空
  `selectedRecipeId`、预设名追加“迁移”、重置错误与 dirty 计数；原预设文件
  始终不被改写，真正下发到设备仍需用户再点击“应用参数”。取消、Esc 或关闭
  清理 pending 状态且不改变草稿；全部规则跳过时也打开原因预览，仅禁用写入
  按钮。
- 弹窗使用 Theme 语义令牌、Fluent 组件与共享滚动条，新增文案全部补齐英文
  翻译；`CameraMigrationDialog` 已登记到 `cmake/Application.cmake`。

### 复审修复

- `values` 与 `scale` / `offset` / `clamp` 混用的规则在规范化阶段直接拒绝，
  避免“有 values 时静默忽略数值换算”的隐蔽行为。
- 迁移计划只有 `skipped`、没有可写入参数时仍展示预览与原因，不再只显示
  “没有可迁移的兼容参数”。
- `clamp` 在 applied 摘要中显式展示“超出范围时收敛到目标边界”，用户能区分
  纯改名与范围收敛；应用按钮仅在确有可写入参数且至少有一条迁移规则成功时
  启用，全部跳过时即使未知扩展仍被保留也不会误导用户写入草稿。
- 整数目标在取整前用 `long double` 检查 `qlonglong` 可表示范围，超大有限值
  记为 `out-of-range`，避免溢出成 `LLONG_MIN` 后反而落入目标范围；
  `values` 的 `from` / `to` 数值拒绝 NaN 与正负无穷，非法规则不进入规范化
  结果。
- 只读目标使用独立跳过码 `readonly-target`，弹窗显示“目标字段为只读，不能
  迁移写入”，不再误报为转换结果类型不符。

### 验证与边界

- `CameraParameterSchemaTest` 13/13：覆盖身份匹配/不匹配、改名、scale/offset、
  整数舍入、clamp、越界、枚举映射与未命中、目标冲突、同 key 转换、只读/缺失
  目标、未知扩展保留、非法规则与 16/128 上限、指纹不受 migration 影响；
  `CameraTuningRecipeTest` 16/16：manager 计划报告、旧接口兼容与原预设不变；
  `CameraPageTest` 15/15：预览确认/取消、仅跳过路径、原预设不改与草稿写入。
- 已用 `uiShot` 渲染迁移弹窗的深色、浅色英文与 680px 窄窗：长列表滚动、
  值变化/换算/枚举映射、跳过原因与底部按钮均无裁切；临时预览文件已删除。
- `python3 tools/i18n-check.py .` 2684 条文案全部有英文翻译；`qmllint` 与
  `git diff --check` 无输出；全量 `ctest --test-dir build --output-on-failure`
  5/5 通过（`machinevision_tests` 89 个套件）。
- 边界：本能力不改变 schema 版本号，也不自动推断缺失的旧值；来源身份没有
  匹配规则或目标 schema 未声明目标字段时保持原值并显式跳过，不猜测厂商语义。

## 154. 插件依赖声明、版本约束与安全装载（第 154 轮）

### 问题与契约

- 相机与算法插件此前只能独立发现和加载，无法声明“需要哪个运行时、最低/最高
  版本、是否可选”，也没有循环、缺失依赖和版本不匹配的统一阻断。把依赖写进
  主程序会破坏插件边界，因此约束必须由插件清单声明，核心只解析和执行声明。
- 清单新增可选 `dependencies` 数组，最多 64 项；每项可写插件 ID 字符串，或
  `{ id, version?, minVersion?, maxVersion?, optional? }` 对象。除标准字段外的
  扩展字段在依赖报告中原样保留，供未来工具或插件生态使用。
- 版本由 1–8 段十进制整数组成，总长不超过 32，每段不超过 `2147483647`；
  逐段按数值比较并对缺失段补 0，`1.2` 与 `1.2.0` 等价。`version` 与范围字段
  互斥，范围包含边界，`minVersion > maxVersion` 属于非法规格。
- `optional: true` 只忽略“依赖未安装”；依赖已安装但版本不符、自身声明无效或
  被其依赖阻塞时仍会阻断，避免静默使用不可用的已安装运行时。

### 解析、装载与安全边界

- 依赖状态为 `satisfied`、`missing`、`optional-missing`、`version-mismatch`、
  `unavailable`、`cycle` 或 `invalid`。缺失必需依赖、非法/重复声明、自依赖、
  循环、版本不满足以及传递依赖阻塞都会让插件进入 `blocked`，不会加载其动态库。
- 解析先建立完整依赖图并检测环，再做阻塞的传递闭包：A 依赖 B、B 被缺失的 C
  阻塞时，A 与 B 都进入 `blocked`，A 的 B 依赖行标为 `unavailable` 并携带原因。
- 加载 provider 前递归加载依赖，任一必需步骤失败就不创建当前 provider。卸载
  时动态计算“仍有已加载依赖方”的集合，先卸载依赖方、再卸载被依赖方，避免
  热重载时因库被下游使用时卸载顺序错误。
- `entryInfo()` 新增 `dependencies`、`dependencyIssues`、`dependents` 与
  `dependentRelations`。`dependents` 保持稳定 ID 数组兼容旧调用；
  `dependentRelations` 同时给出 `id`、`optional` 与版本约束，移除保护据此仅
  阻止仍被**必需依赖**引用的插件，仅可选依赖方不阻止移除。
- 安装先拒绝与用户插件目录相互包含的源目录，再拒绝源目录内任何符号链接或
  特殊文件，避免复制递归进入目标目录、跟随链接环或越界。复制并重载后若插件
  直接或传递阻塞，会删除目标目录并重新扫描回滚。

### 界面与反馈

- 插件管理页增加 `blocked` 警告态、顶部阻塞计数、详情“依赖未满足”提示和
  “依赖插件”结构区：展示依赖 ID、可选标记、状态、版本约束、已安装版本和
  原因，长内容在既有详情滚动区内换行/滚动。
- “被以下插件依赖”改用结构化关系，分别显示“必需依赖 / 可选依赖”；英文标题
  修正为 “Dependent plugins”，不再把可选依赖误称为 “Required by”。
- 诊断页复用同一套 `loaded / failed / blocked / discovered` 文案、颜色与标记，
  阻塞插件显示警告而不是原始状态字符串；错误行绑定自身 `modelData`，显示正确
  告警色。
- 后端动态消息继续保留完整中文诊断文本供日志使用，界面统一通过
  `Language.status()` 翻译已知模板片段并保留插件 ID、版本和路径等动态值；
  英文界面不再只翻译标签而把依赖/安装/加载错误原样显示为中文。

### 复审修复

- `copyDirectoryRecursively()` 原实现跟随目录符号链接，且“源目录包含用户插件
  目录”时可复制进自身形成递归。现在双向拒绝包含关系，并拒绝符号链接和特殊文件。
- 非法 `optional` 值原先可得到 `status=satisfied` 与 `blocking=true` 的矛盾组合；
  版本匹配但其余声明无效时现在报告 `invalid`，QML 色调也优先服从 `blocking`。
- 移除保护原先未跳过重复声明，界面只显示有效项而后端却按重复的必需项拒绝移除；
  前后端现在都跳过重复声明并保留声明重复导致的整体阻塞。
- 依赖方原先是无法区分必需/可选的纯 ID 数组；现保留旧字段并新增结构化关系，
  界面和移除保护均按真实关系表达。
- 动态依赖/加载错误原先不随语言切换；补齐模板翻译并应用到插件页、反馈条和
  诊断页全局错误行。
- 诊断页第二个 Repeater 的 Label 原先引用另一个委托的 `pluginRow` 标识；现已
  声明自身 `modelData`，消除 `qmllint` 的未限定访问警告。

### 验证与边界

- `CameraPluginReloadTest` 18/18：覆盖字符串/对象声明、未知扩展保留、精确与
  范围版本、可选缺失/不匹配、非法 `optional`、重复/冲突/倒置规格、自依赖、
  循环、传递阻塞、依赖加载顺序与热重载、双向包含目录与符号链接拒绝、安装回滚、
  必需/可选依赖方关系与移除保护。
- `PagesLoadTest` 5/5：覆盖阻塞状态、依赖约束/状态色调、结构化必需/可选依赖方、
  旧字符串回退与英文动态消息组合翻译。
- 已用 `uiShot` 渲染插件被依赖详情的深色中文与浅色英文界面：必需/可选标签、
  长 ID、详情滚动和底部操作区无裁切；临时预览文件已删除。
- `python3 tools/i18n-check.py .` 2705 条字面量全部有英文翻译；`qmllint` 与
  `git diff --check` 无输出；全量 `ctest --test-dir build --output-on-failure`
  5/5 通过（`machinevision_tests` 仍为 89 个套件，本轮在既有套件内新增用例）。
- 边界：依赖只校验已安装插件，不自动下载或升级；版本语义是数值分段而非完整
  SemVer，不处理预发布/构建元数据。动态后端消息依赖现有 `Language.status()`
  模板片段翻译，未来新增消息需同步添加模板；未匹配文本会保留原文而非隐藏。

## 155. 连接类型描述符与可扩展表单（第 155 轮）

### 问题与契约

- 连接页原先按协议写死字段、默认值和逐协议校验，新增连接字段时必须同时修改
  QML 表单、C++ 创建逻辑、配方参数提取与校验，超出字段很容易在某一层被丢弃。
  本轮把连接类型收敛为 `ConnectionTypeSchema` 描述符，后端校验/默认值、界面
  渲染、配方校验与部署脱敏共用同一份声明。
- 描述符声明 `type`、双语标签、摘要模板和字段数组。字段支持 `string`、
  `password`、`number`、`boolean`、`select` 与 `serialPort`，并声明默认值、
  必填、范围、整数、前缀、候选值、可编辑/可刷新、`runtimeProperty`、`secret`、
  `site` 与 `asset` 等元数据。未知扩展元数据不会阻止读取该字段的已知部分。
- `ConnectionManager` 新增 `connectionTypes`、`connectionTypeInfo()`、
  `validateConnectionParameters()` 与 `normalizeConnectionParameters()`。
  `createConnection()` 先补齐声明默认值再校验；旧
  `validateParameters()` 与全部显式创建接口保持兼容，并把完整参数交给同一
  描述符规则，不再只检查部分字段。
- 未知字段始终原样保留：默认值只补缺失的已声明字段，不删除扩展字段，也不以
  协议切换为由重写不属于新旧描述符的键。连接配置仍使用扁平
  `{ type, ...params }` 格式，不需要迁移磁盘文件。

### 界面与配方链路

- `ConnectionSettingsPanel` 按描述符通用创建文本、密码、数字/可编辑数值、
  开关、下拉与串口控件；相机保留独立的 Provider/Device 分支。旧的连接参数
  属性、代理属性和对象名保持兼容，外部 `setProperty()` 仍会回灌动态表单。
- 连接页的列表摘要、端点、协议名称、配方快照和恢复均由描述符生成；快照以
  同名已保存 `paramsJson` 为基线，再按 `runtimeProperty` 叠加运行值，所以真实
  运行时对象不保存的扩展键也能在“保存→配方快照→恢复”中保留。
- `ApplicationConfig.js` 删除了逐协议参数拼装和类型白名单：配方校验从当前
  `ConnectionManager` 的描述符补齐默认值并把全部扩展字段交给后端，未声明
  类型由描述符目录直接阻断；仅对没有描述符能力的旧管理器替身保留委托校验。
- 面板校验优先读取结构化 `{ ok, field, code }`，用当前描述符的双语字段标签
  本地化必填、类型、整数、前缀、范围和枚举错误，英文界面不再透出 C++ 中文
  消息模板；没有结构化结果的旧管理器仍回退到 `Language.status()`。

### 部署与复审修复

- `ApplicationRecipeManager` 的凭据/站点字段优先使用描述符 `secret` / `site`
  元数据，旧固定敏感键兜底保留并只用于描述符没有声明的情况。
- 连接字段新增 `asset` 元数据，默认 `false`。附件扫描不再按字段名把任意
  `path` 当文件：EtherNet/IP 的 CIP `path="1,0"` 可以正常预检、发布、脱敏与
  打包；依赖预检与部署包文件收集共用同一判定，描述符明确声明 `asset: true`
  的连接字段即使是任意字段名也作为附件，`asset: false` 即使恰好指向存在的
  文件也不会被打包或改写，描述符之外的扩展字段继续使用旧路径兜底。
- 相机 Provider、Device 或 `config` 变化后立即刷新公共 `connectionParams`，
  保存文件、`savedConfigDirty` 与运行时创建不再使用旧相机参数；窄于 560px 时
  相机表单自动改为单列，刷新按钮和设备选择不再横向裁切。
- 面板和连接页监听 `connectionsChanged` / `connectionStateChanged` 并递增状态
  revision，脚本或面板新建连接后，连接/断开按钮、状态文案和列表状态会重新求值。
- 独立复审发现的四项必须修问题全部闭环：CIP 路径附件误判、相机参数不同步、
  连接状态刷新缺口、英文动态校验消息泄漏中文。

### 验证与边界

- `ConnectionValidationTest` 13/13：描述符目录与工业协议开关、字段元数据、
  默认值/范围/选项/前缀/整数错误码、未知字段保留、创建前规范化及各工业协议
  边界。`ConnectionPanelTest` 20/20：整行字段重建、编辑双向同步、自定义连接
  类型、未知扩展落盘、真实 `ConnectionManager` 创建、相机参数刷新、结构化
  英文错误和连接状态 revision。`ConnectionPageTest` 7/7：自定义类型摘要、
  恢复、快照往返、真实运行时未知键基线保留与状态信号。
- `ApplicationRecipeTest` 9/9 与 `ApplicationRecipeVersioningTest` 9/9：
  MQTT/UDP/EtherNet-IP 脱敏、站点绑定、CIP 路径发布、自定义连接描述符校验、
  默认值补齐与未知字段传递；CIP `path` 指向临时真实文件时仍不进入附件清单。
  `GenericConnectionTest` 6/6、
  `IndustrialConnectionTest` 8/8、`PagesLoadTest` 5/5、
  `ConnectionDefaultsTest` 7/7 通过。
- 已用 `uiShot` 检查连接面板/连接页深色、浅色英文与窄窗，以及 400×700 英文
  相机单列表单；字段、刷新按钮和设备选择无裁切。`python3 tools/i18n-check.py .`
  2682 条字面量全部有英文翻译；`qmllint` 与 `git diff --check` 无输出；全量
  `ctest --test-dir build --output-on-failure` 5/5 通过。
- 边界：本轮描述符仍是主程序内置声明，尚未接入可安装的连接 Provider 插件；
  `createConnection()` 的最终对象构造仍按已声明类型选择现有类。后续 Provider
  可复用 `connectionTypes / connectionTypeInfo` 与第 154 轮依赖机制，把“声明”
  和“工厂”一起移入插件。

## 156. 连接 Provider 插件与可扩展连接工厂（第 156 轮）

### 问题与契约

- 第 155 轮把连接字段收敛为描述符，但类型声明、对象工厂和连接实现仍全部内建在
  主程序。外部设备或新协议仍必须修改主程序并重新编译，无法作为独立插件交付。
  本轮新增 `kind: "connection"` 插件和稳定接口 `IConnectionProvider`，把类型
  描述符、工厂与同步销毁一起移到插件侧。
- 内置工业协议继续作为基础连接类型；外部 Provider 只能追加
  `<providerId>/<local-type>` 命名空间内的类型，不能覆盖内置类型。插件清单复用
  现有发现、必需/可选依赖、版本范围、安装回滚、重载和依赖方优先卸载机制。
- Provider 描述符复用第 155 轮字段契约，并由核心校验身份、字段键、默认值、
  选项、范围与保留名称。未知参数和未知描述符扩展始终透传，新增连接字段不需要
  主程序白名单或 QML 分支。

### 运行时、生命周期与界面

- `ConnectionManager` 合并内建协议与已加载 Provider 的类型目录；创建时按完整
  类型路由到对应工厂。外部连接只依赖 Qt 元对象契约，不要求继承主程序的
  `AbstractConnection`：对象须有 `name`、`connected`、`statusText`、
  `connectionType` 属性，对应变更信号及 `connect()` / `disconnect()` 方法。
  协议专有方法以 `Q_INVOKABLE` 保留，脚本、IO 路由和状态机继续动态调用。
- Provider 连接必须属于连接管理器线程，并在 `destroyConnection()` 返回前同步
  析构。移除连接、热重载插件和退出时先撤下目录并销毁实例；若仍有对象存活则拒绝
  卸载库并保留 loader。`QPointer` 与 `destroyed` 信号会清理外部提前析构的对象，
  避免两侧目录保存悬空指针。
- `PluginManager` 校验 Provider 返回的连接身份，记录对象归属，并在描述符异常时
  隔离该 Provider、显示具体错误。插件管理页增加连接插件筛选、统计、类型目录、
  元数据和能力列表，继续显示依赖与阻塞原因。

### 配方、部署与扩展保留

- 配方保存外部连接的 `providerId` 与配置记录的 `providerVersion`，自动把
  `kind=connection` 的 Provider 写入部署依赖；本机升级 Provider 不会悄悄改写
  旧配方记录的版本要求。部署预检按目标环境核验类型与版本，缺失或不满足时阻断。
- `secret`、`site`、`asset` 元数据接入配方脱敏、现场绑定、附件扫描和部署包。
  Provider 缺失时仍保留未知参数；若连接含无法判定敏感性的字符串且没有描述符，
  导出前直接阻断，不按字段名猜测后冒险打包。纯数值、布尔等旧连接仍保持兼容。
- 连接配置切回内置协议时，会删除 `providerId`、`providerVersion` 和遗留
  `pluginId` / `pluginVersion`。运行时 `parameters`、`parameterSchema` 聚合
  对象不进入配方快照，只复制标量扩展属性，避免同一份站点值或凭据以第二份未
  脱敏镜像出现。
- 独立复审发现的两项泄漏已修复：切回内置协议不再残留插件标记；运行时聚合参数
  不再进入配方。复审继续指出的嵌套边界也已收紧：连接顶层保持旧站点兼容规则，
  `parameters` 镜像只检查直接子字段的 `site: true` 声明，进入未知对象或数组后
  不再解释后代同名键；`futureExtension.host/port/endpoint` 与
  `parameters.futureExtension.branches[].endpoint/port` 均有回归保护。

### 验证与边界

- `ConnectionPluginManagerTest` 7/7、`ConnectionProviderTest` 6/6、
  `ConnectionPanelTest` 21/21、`ConnectionPageTest` 7/7、
  `ApplicationRecipeTest` 11/11、`ApplicationRecipeVersioningTest` 9/9 通过；
  覆盖插件发现与工厂路由、未知参数、契约检查、同步销毁、重载顺序、版本依赖、
  描述符隔离、脱敏/站点/附件元数据、切回内置清理及嵌套扩展保留。
- `python3 tools/i18n-check.py .` 2686 条字面量全部有英文翻译；`qmllint`
  检查连接页、连接表单、插件管理页和逻辑脚本无输出；`git diff --check` 通过；
  最终 `ctest --test-dir build --output-on-failure` 5/5 通过。
- 已用 `uiShot` 检查插件管理页深色界面中的连接筛选、计数、元数据和
  `example.connection/demo` 类型列表。示例 Provider 位于
  `plugins/example_connection/`，用于验证目录和契约，不代表生产协议实现。
- 边界：原生插件与应用同进程、同用户权限，不是安全沙箱；API v1 要求连接对象
  位于 GUI 线程并同步销毁。插件依赖仍只解析已安装组件，不自动下载或升级。

## 157. 输出适配器去白名单与输出目标工作台（第 157 轮）

### 问题与边界

- 生产账本的 `configureOutput()` 仍把适配器写死为 `csv`、`mes`、`custom`，
  新项目即使已有自定义投递脚本或现场适配器，也无法保存自己的类型标识；界面又缺少
  输出目标的新建/编辑入口，只能靠脚本配置。这与“内置基础项可以有，但项目可继续
  新增”的约束不一致。
- 适配器标识不是任意代码执行入口。CSV 仍由内置逻辑自动写出；MES、自定义和项目
  新增适配器只创建待投递记录，实际传输由脚本、连接 Provider 或现场适配器完成，
  并通过现有幂等键、投递尝试与重新入队 API 回写结果。

### 后端与界面

- `ProductionJournal::configureOutput()` 移除固定白名单，只要求适配器标识非空并
  符合稳定标识格式：小写字母或数字开头，可继续包含小写字母、数字、点、下划线和
  连字符，最多 128 字符；写入前统一转为小写。输出目标 ID、启用状态和完整
  `configuration` JSON 对象继续原样持久化，嵌套对象、数组与未知键不裁剪。
- 新增 `OutputTargetDialog`：可新建或编辑输出目标，维护 ID、名称、适配器、启用
  状态和配置 JSON；编辑时 ID 只读，避免无意中生成第二份目标；空配置归一为 `{}`，
  非对象 JSON 在提交前阻断。界面提供 `csv`、`mes`、`custom` 基础建议、当前
  “输出目标”数据集中已有的自定义适配器建议，同时允许直接输入新适配器。
- 数据查询页在 `outputTargets` 数据集提供“新增输出目标”入口；右侧“目标配置”
  保留一份配置展示并增加“编辑输出目标”，去掉重复配置区。保存后立即刷新当前查询，
  最近目标记录中的自定义适配器自动进入后续建议列表。

### 验证与边界

- `ProductionJournalTest` 16/16：任意自定义适配器写入并查询、大小写归一为小写、
  嵌套 `configuration.futureRule` 数组保留，含空格非法标识被拒绝，并通过真实
  `PostgresStore` 验证 `outputTargetConfigured` 成功与失败反馈。
- `DataQueryPageTest` 22/22：新建目标时输入混合大小写自定义适配器与嵌套 JSON，
  验证提交内容和未知扩展完整保留；已有目标的自定义适配器进入页面建议。覆盖同步
  成功回执、延迟成功、延迟失败后保留输入并可重试，以及编辑时 ID 只读、字段预填、
  配置扩展保留；成功后先发起刷新再显示“输出目标已保存”，提示不会被查询清空。
  弹窗仅接受与待完成目标 ID 匹配的回执；提交前即进入保存态，直接返回失败或抛错会
  恢复输入，提交期间防止重复提交并锁定关闭、取消与 Esc，避免旧回执与同一 ID 的
  新请求串线。
- QML 弹窗已用 `uiShot` 检查深色、浅色英文和 520px 窄窗：双列表单在宽窗展开为
  单列，按钮建议可换行，配置区和底部操作不重叠；数据查询页在 1280px 下新增入口与
  右侧编辑按钮、单一配置展示正常。
- `python3 tools/i18n-check.py .` 2712 条字面量全部有英文翻译；相关 QML 通过
  `qmllint`，`git diff --check` 无输出；最终全量
  `ctest --test-dir build --output-on-failure` 5/5 通过。
- 边界：本轮不自动发现或调度现场适配器，也不执行适配器名称对应的任意脚本；
  `configuration` 是项目扩展数据，传输实现仍由明确的脚本、连接 Provider 或现场
  适配器负责，继续遵守同一业务幂等键。

## 158. 质量规格扩展与版本派生（第 158 轮）

### 问题与边界

- 质量规格虽然允许添加任意数量的测量项，但持久层归一化只重建 ID、名称、单位、
  目标值与上下限，项目给测量项附加的未来字段会被静默丢掉；规格头也没有保存项目
  级扩展配置的位置。
- 界面只能从空白新增规格。现场要修改已发布规格时，只能手工抄写全部测量项，或者
  尝试覆盖历史版本后被不可变校验拒绝，既容易漏字段，也不符合“基础项可调整、项目
  可继续加扩展”的约定。
- 未知扩展只做无损保存和派生，不被解释成公式、采样策略或判定逻辑；质量判定仍只
  使用目标值、上下限和既有统计规则。

### 数据与迁移

- `normalizedQualityMetrics()` 先移除外层已知的同义键，再写回规范基础字段；其他
  任意对象、数组和未来键保留在测量项内；名称别名同时接受 `name`、`label` 和
  `metricName`，归一后不会把已识别的别名误留为扩展。新增规格头 `metadata` 必须
  是 JSON 对象，空值归一为 `{}`，嵌套内容不裁剪。
- 旧规格没有 `metadata` 且为空时不把它加入摘要对象，因此旧版校验和保持不变；
  非空 `metadata` 与测量项未知字段会进入新版本校验和，同一版本也不能静默改写这些
  扩展。
- 本地生产账本升级到 schema v3：旧 `quality_specs` 补 `metadata_json` 默认 `{}`，
  升级 v2 数据库前创建 `.pre-migration-v2-...bak` 备份；已有 v2 规格行、测量项
  未知字段和旧校验和均保留。PostgreSQL 镜像迁移也从 v2 升到 v3，为
  `mv_quality_specs` 增加 `metadata` JSONB，并在新规格同步时写入完整扩展对象。
- 质量规格查询行现在携带 `metadata` 与完整 `metrics`，即使表格列不直接显示这些
  JSON 内容，所选行仍可供派生和详情使用。
- 真实 PostgreSQL 联调同时暴露并修复两处既有写入缺陷：QPSQL 不接受
  `statement_timeout` 作为 libpq 连接选项，现改为连接后执行会话级
  `SET statement_timeout = 15000`；QPSQL 会把空 `QString` 绑定为 SQL `NULL`，
  导致 NOT NULL 文本列写入失败，运行记录、检测、工件、字段、附件、事件与日志
  写入现统一绑定非空空字符串。

### 界面与发布状态

- 数据查询页在 `qualitySpecs` 增“派生新版本”。版本号由
  `PostgresStore::nextQualitySpecVersion(specId)` 查询该规格全部历史的最大版本后
  `+1`，不受当前产品、工位或文本筛选影响；第 159 轮已改为异步优先，见下节。
  旧存储实现没有该能力时才回退扫描当前结果。规格头、全部基础字段、测量项及扩展
  预填进新草稿；派生态的规格 ID 只读、
  版本最小值锁定，原历史版本不会被改写。重置或从派生态切换为新建时，先清除派生
  标记与最小版本再写入表单版本 1，避免 SpinBox 沿用旧下限。
- 主窗口把扩展配置收成一行摘要（顶层键数量或无效状态），长 JSON 在独立弹窗中
  编辑。编辑器的隐式高度随 `contentHeight` 增长，滚动区因此获得真实内容高度，
  长 JSON 可滚动且光标移到底部会自动跟随；弹窗校验必须为对象并提供明确错误提示。
  “应用配置”只更新草稿，仍需回主窗口点击“发布规格”，避免编辑配置时误发布。
- 质量规格发布改为先将 `pendingSpecId`、`pendingVersion` 与 `publishing` 置位，
  再调用 Store；同步回执、延迟回执、直接返回 `false` 和抛错均不会漏接或覆盖正确
  结果。发布期间锁定关闭、Esc、重置、取消和发布，失败后保留输入并恢复操作。
- 测量项在 `width >= 640` 时保留高密度表格，并在 840px 以下收紧固定列宽；低于
  640px 时隐藏表头，改为每项两行卡片：第一行 ID、显示名称与移除，第二行单位、
  目标值、LSL、USL。规格头与测量项卡片整体放入 `qualitySpecBodyScroll`；宽窗
  保持列表内滚动，窄窗列表高度跟随 `contentHeight` 展开、由外层主体统一滚动，
  因此即使显示错误反馈条，520×700 也能完整看到整张两行卡片并滚到全部测量项与
  Cpk 提示。窄窗同步收紧规格头/测量项卡片内外间距并隐藏被省略的副标题，480 宽
  英文界面首屏也能显示完整卡片；宽窗仍保留副标题与表格密度。窄窗英文标题使用
  短标签并省略过长标题，避免按钮被挤出右边界。

### 验证

- `ProductionJournalTest` 17/17：质量规格 v1/v2 往返、嵌套扩展与测量项未知字段
  保留、`metricName` 别名归一、派生元数据、非法非对象 `metadata` 拒绝；旧版无
  扩展重发仍命中原校验和；含旧规格行的 v2 数据库升级后，验证行、测量项扩展、
  旧 checksum 与默认空 `metadata` 保留，并存在 v2 迁移备份。
- `DataQueryPageTest` 23/23：当前筛选只有 v1/v2 时，后端返回 v4 后派生号必须为 4，
  规格 ID 只读与最小版本锁定、字段预填、追加测量项与 `0` 下限保留、嵌套扩展往返；
  覆盖对象校验、同步/延迟成功、失败、直接返回 `false`、抛错、发布中锁定和失败恢复；
  80 项长 JSON 验证 ScrollView `contentHeight` 大于视口且 `contentY` 可滚到最大位置。
- `PostgresIntegrationTest` 在设置 `MACHINEVISION_TEST_DATABASE_URL` 时连接真实
  PostgreSQL 16 运行 2/2：基础生产数据往返，以及隔离临时库中从 v2 镜像升级到 v3、
  保留旧行 checksum、默认空扩展并镜像 v2 规格的嵌套 `metadata`。两个用例均通过
  `EnvironmentGuard` 恢复 `MACHINEVISION_BASE_DIR` 与全部 `MACHINEVISION_DB_*`，
  不会把临时目录和已删除的临时库名泄漏给后续套件；未配置测试库时按既有约定跳过。
- `uiShot` 检查 520×700 中文/英文窄窗、校验错误反馈条、3 个测量项与 80 项长 JSON
  的深/浅色界面：窄窗两张卡片完整显示两行字段，首卡底部 433px 小于 520 宽主体
  视口 456px（480 宽英文视口 436px），主体 `contentHeight` 大于视口且可滚到末尾；
  宽窗保留高密度表格与列表内滚动。光标移到长 JSON 末尾后编辑区自动滚到
  `field_079`，底部应用按钮保持可见。
- `python3 tools/i18n-check.py .` 2726 条字面量全部有英文翻译；相关 QML
  `qmllint` 与 `git diff --check` 通过。

## 159. 质量规格派生版本查询异步化（第 159 轮）

### 问题与边界

- 派生弹窗需要该 `specId` 全部历史的最大版本 `+1`，不能只扫描当前筛选页。第 158
  轮用 `BlockingQueuedConnection` 同步读取工作线程中的本地账本；若工作线程正在
  执行长查询，QML 主线程最多会被 `statement_timeout=15000` 阻塞 15 秒，点击后
  窗口会无响应。
- 该问题只影响界面响应性，不改变版本语义、规格内容、账本 schema 或 PostgreSQL
  镜像。未知测量项字段与规格头 `metadata` 仍按第 158 轮约定无损保留。

### 实现

- `PostgresStore` 新增 `requestNextQualitySpecVersion(specId)`：主线程递增请求号并
  发出 `qualitySpecNextVersionRequested(requestId, specId)`，立即返回请求 id；不
  等待工作线程。`PostgresWorker::resolveNextQualitySpecVersion()` 在账本线程读取
  `ProductionJournal::nextQualitySpecVersion()`，发出
  `qualitySpecNextVersionResolved(requestId, specId, version)`，由 Store 转发给
  QML。同步 `nextQualitySpecVersion()` 保留为兼容 API，供旧调用方和测试使用。
- 数据查询页点击“派生新版本”时优先异步请求，按钮显示“正在读取…”并暂时禁用；
  pending 记录请求号、规格 ID、数据集与选中行键。选中行或 store 变化会立即取消
  pending，迟到响应按请求号丢弃；仅当响应规格 ID 与当前所选行仍匹配时才打开
  派生弹窗。异步接口不可用、返回 0 或版本无效时，才回退同步查询或当前页最大
  版本 `+1`，不会因回退丢失本地已知版本。读取期间打开新建/任意质量规格弹窗也会
  取消 pending（`openNewQualitySpec()` 与 `aboutToShow` 双重保护），避免迟到响应
  覆盖用户正在填写的表单。
- 请求的规格 ID 在 Store 与 Worker 两端统一去除首尾空白；同一 store 的请求号单调
  递增，旧响应不会覆盖新请求。

### 验证

- `DataQueryPageTest` 24/24：原用例在异步接口返回 0 时仍走同步回退并打开 v4
  派生；新增用例验证异步优先（不调用同步接口）、pending 期间按钮禁用、错误请求
  号不打开弹窗、切换选中行取消 pending 并丢弃旧响应、新请求按版本 8 打开正确行、
  后端返回 0 时使用当前页最大版本 `+1`（v4→5）兜底，以及读取期间打开新建弹窗后
  迟到响应不会改写空表单。
- `ProductionJournalTest` 17/17：在真实 `PostgresStore` 与账本线程上并发请求两个
  `specId`，验证各自收到配对请求号与权威版本（`body.extensible`→3、
  `body.unused`→1），带空白 `specId` 会先裁剪；原同步 API 与迁移用例保持通过。
- `PostgresIntegrationTest` 真实 PostgreSQL 16 运行 4/4 通过（设置
  `MACHINEVISION_TEST_DATABASE_URL` 时）；`ctest` 5/5 通过；`i18n-check` 2726 条
  全部翻译，相关 `qmllint` 与 `git diff --check` 通过。

## 160. 模板驱动的动态字段筛选（第 160 轮）

### 问题与边界

- 生产记录模板已经能把项目字段写入可查询投影，账本查询也已支持通用
  `fieldFilters`、`fieldMin`、`fieldMax`；数据查询页却只显示记录 ID、序列号、
  批次号等固定核心筛选，项目新增的温度、料号、等级等查询字段无法从界面使用。
- 项目字段清单不能写死在前端，也不能只在首次模板发布时缓存。模板版本不可变，
  新版本可能调整类型、单位和枚举；未发布的草稿不应进入可查询字段。后端仍只对
  `queryable: true` 字段建立筛选，界面不能把模板明确标记为不可查询的字段列入
  可选项；敏感字段的读取脱敏继续由既有角色策略处理。

### 实现

- 数据查询页在“工件记录”增加“字段筛选”。首次添加条件时按需异步查询
  `recordTemplates`；汇总全部不可变发布版本，读取
  `schema`/`schema_json` 中的字段定义，保证已移除的历史字段仍可检索。字段键保持大小写敏感，只收入
  `queryable !== false` 的字段；跨模板同名同类型字段合并来源，类型或单位冲突时
  合并为 `mixed`，禁止把该字段误当数值范围。模板发布成功会失效缓存，标题旁刷新
  按钮也可重新读取。
- 字段选择器可检索模板字段，也可直接输入模板清单还没有的字段名，避免前端白名单
  阻断后续自定义字段。精确匹配使用 `fieldFilters`；已知数值字段还可选择 `≥`、
  `≤` 和闭合范围，分别写入 `fieldMin`/`fieldMax`。精确值按字段类型转换布尔或
  数值，范围验证上下界完整且最小值不大于最大值；同一映射槽重复时明确报错并阻止
  查询，不静默覆盖写在前面的条件。手动修正字段名时保留已有比较方式和值，只有从
  下拉清单切换到另一字段时才清空输入，避免逐字编辑时丢失条件。
- 查询条件与已有 `queryPresetExtraCriteria`、上下文 `extraFilters` 合并时，只覆盖
  当前界面操作的字段键，`futureFilter` 等未知扩展继续传递。字段筛选区自身最多显示
  三行，更多条件在 112px 高的独立区域内滚动，不继续撑高筛选卡片或挤压结果表。
- 查询预设保存时把当前条件写入标准筛选映射；再次应用时解析回可编辑行。解析保留
  原值的数据类型，因此模板清单尚未返回时，数值 `36.25` 与布尔 `true` 也不会退化
  为字符串；旧的未知字段以手动字段行保留，范围上下界拆成两条可编辑条件。用户点
  “清空字段”或数据集级“清空筛选”时才显式移除这些键，其他扩展条件继续保留。
- 模板字段查询使用独立请求号并丢弃迟到响应。查询失败保留重试入口；条件输入不合法
  时，运行、保存预设和开始 CSV 导出都会被明确错误阻断，导出不会因界面草稿无效
  而扩大到更宽的数据范围。

### 验证

- `DataQueryPageTest` 26/26：新增用例覆盖汇总多个发布版本、同名跨版本类型/单位
  冲突降级、排除 `queryable: false`、解析对象与 JSON schema、未知类型保留、大小写敏感来源、
  精确/布尔/上下界转换、重复条件阻断、清空，以及预设保存后在不加载模板定义时
  恢复数值和布尔原始类型、保留未知字段与 `futureExtension`，范围映射不丢失。
- `uiShot` 以 1280×820 中文和 1000×760 英文浅色界面检查 5 条动态条件：首屏完整
  显示三行并出现内部滚动条，字段分别显示模板字段名，枚举和布尔候选项可辨，
  结果统计与表格未被挤出。预览文件仅用于检查，未保留在仓库。
- `ProductionJournalTest` 17/17 覆盖动态字段精确与数值范围后端路径；最终
  `ctest` 5/5 通过（164.54 秒）。
- `python3 tools/i18n-check.py .` 2763 条字面量全部翻译；相关 `qmllint` 与
  `git diff --check` 通过。

## 161. 部署包现场绑定配置档与导入预览（第 161 轮）

### 问题与边界

- 部署包有意不携带现场端点和凭据，换工位后需要在每台机器重复填写。此前只能临时
  手填，既不能保存多个站点，也无法在真正写入前核对哪些字段来自配置档、哪些来自
  手填，以及敏感值是否会被误落盘。
- 配置档独立存储为 `<recipeDir>/site-binding-profiles.json`（`schemaVersion=1`），
  不与旧 `site-connections.json` 混用。只保存连接描述符声明为 `site` 且非凭据的
  字段；`secret` 字段值既不落盘也不回显，导入时只接受当次手动输入，并在写入配方前
  剥离。未知描述符、未声明字段与 `values` 中未知键按 opaque 原样保留，但不应用；
  `0`、`false` 等标量保持原类型。
- 配置档按 `connectionName + type + providerId` 大小写敏感匹配，不自动重命名连接；
  部署包内重名连接直接阻断。新接口要求 `recipe.edit`，旧部署导入 API、旧部署包和
  旧整站备份保持兼容。

### 实现

- 新增 `SiteBindingProfileStore`，负责配置档文档的原子读写、schema 校验和修订号
  计算。保存支持补丁语义与 `removeBindings`，`null` 显式清除非凭据字段，未知扩展
  原样保留；stale revision 拒绝覆盖并返回当前修订号。整站备份/恢复纳入
  `siteBindingProfiles`，恢复前校验文档并在失败时回滚。
- `ApplicationRecipeManager` 新增 list/get/save/remove 配置档接口，以及
  `previewDeploymentBindings` / `importDeploymentWithProfile`。预览按描述符生成
  逐字段行，区分 `matched`、`manual`、`missing`、`conflict`、`unsupported`，
  返回 blockers、warnings 与匹配/手动计数；同一连接的手填字段与 secret 合并，
  secret 仅显示掩码和是否已提供。预览返回 `packageChecksum` 与
  `profileRevision`，导入必须回交；部署包或配置档在预览后变化会分别返回
  `package_changed` / `profile_changed`，且不写配方、附件或配置档。
- 配方页的 `BindingPreviewEditor` 接入配置档选择、手动绑定、密码式输入、300ms
  防抖预览与导入守卫，预览行使用稳定 key 更新以避免刷新时重建控件和丢失焦点。
  配置档工作台 `DeploymentBindingProfileDialog` 支持新建、编辑、删除、描述符驱动
  字段编辑和 opaque 只读提示；保存/删除遇到 stale 冲突时保留用户草稿并提示重试，
  配置档切换、被删除或选中档失效时清除旧 secret 与修订号。
- 新增 `Language.qml` 中英文案，`DeploymentBindingProfileDialog.qml` 已登记到
  `cmake/Application.cmake`。

### 验证

- `ApplicationRecipeVersioningTest` 14/14：覆盖配置档 CRUD、损坏文档处理、
  revision 冲突、补丁与 `removeBindings`、未知扩展保留、整站备份往返、描述符身份
  匹配、重名/类型/Provider 冲突、`0`/`false` 与 opaque 保留、secret 脱敏、预览
  校验和与修订号令牌、`package_changed`/`profile_changed` 阻断、草稿导入和
  `recipe.edit` 权限拒绝。
- `RecipePageTest` 20/20：新增用例覆盖手动字段与 secret 合并且按身份合并种子、
  密码输入与稳定预览行模型、配置档加载失败仍打开工作台并保留 stale 草稿、清空
  字段同时保留 `false`/`0`/opaque、配置档选择同步与导入守卫。
- `uiShot` 渲染并检查 1280×820 深色、600×720 浅色英文和滚动状态：配置档工作台、
  导入预览、未声明字段提示、密码输入与窄屏布局均正常；截图保存到
  `docs/images/deployment-binding-*.png`。
- `appMachineVision`、`machinevisionTests`、`uiShot` 构建通过；
  `python3 tools/i18n-check.py .` 2819 条字面量全部翻译；`git diff --check` 通过。

## 162. 签名 OCR 语言包离线分发、预览确认与安装后部署复检（第 162 轮）

### 问题与边界

- 第 61 轮已让配方用 `deploymentRequirements` 声明 OCR 语言与可选 SHA-256，部署前
  也能按目标环境核验并人工确认；但语言包仍是运维手工复制 `tessdata` 文件，
  缺少可信来源、安装前影响预览、原子激活与安装后自动复检。未经签名或哈希不符的
  文件一旦落入运行目录，可能直接破坏 OCR 初始化且无法安全回退。
- 语言包策略不能写死语言清单、来源类型或字节限制：语言名遵循通用合法标识规则，
  来源、信任密钥与 `limits` 由 `policy.json` 声明；未知顶层字段、来源/密钥扩展与
  `metadata` 必须原样保留。内置限制只是默认值，运维可调整条目、单文件、整包与
  保留代数上限，并可在界面编辑未知扩展 JSON。
- 安全边界：只接受 Ed25519 分离签名与严格目录结构（`manifest.json`、
  `manifest.sig`、`traineddata/*.traineddata`），拒绝符号链接、路径逃逸、重复或
  非法语言名、超过策略上限的清单/文件；签名密钥必须由来源显式引用且启用；
  禁止同一语言包降级安装或同发布版本改用不同清单；安装前由 Tesseract 实际初始化
  校验暂存文件；发布经暂存目录、代际目录与原子 `active.json` 切换，失败保留旧生效
  版本并清理代际。预览一次性、带过期时间，并绑定策略版本、已安装版本、登录会话与
  设备运行状态；预览、安装、配置分别校验能力并写入审计。
- 本轮未产品化：远端目录下载/在线轮询、语言裁剪，以及 `urlCatalog` 等扩展来源只
  原样保留策略描述；界面明确提示当前版本仅支持本机目录来源，但不阻断保存扩展来源。

### 实现

- 新增 `src/diagnostics/OcrLanguagePackStore`：负责默认策略与补丁/整档规范化、
  `policy.json` 原子持久化与修订号、PEM/32 字节原始 Ed25519 公钥解析与指纹、
  验签、来源目录扫描（逐段检查符号链接与根目录包含关系，含来源根 `/` 边界）、
  清单结构与策略上限校验、逐语言安装计划（install/replace/retain/unchanged/
  blocked 及冲突/降级阻塞原因）、暂存复制与二次哈希校验、代际目录准备、
  `active.json` 校验加载和原子发布/回滚/代际清理。`TessdataResolver` 在托管模式
  复用 Store 的 active 校验结果，未安装托管包时继续解析继承的外部 tessdata。
- 新增 `src/diagnostics/OcrLanguagePackManager`：在 `QtConcurrent` 工作线程执行
  策略保存、预览与安装；维护预览令牌（10 分钟过期、一次性消费、退休令牌原因）、
  请求号隔离、运行状态/登录会话/策略版本/已安装版本失效；状态查询汇总策略、
  `active.json`、语言包、来源、信任密钥、包记录与警告；权限分别检查
  `ocr.pack.install` 与 `ocr.pack.configure`，预览/安装/配置审计经
  `AuthManager::auditOutcome` 写入。
- `AuthManager` 注册 `ocr.pack.install` / `ocr.pack.configure` 能力并新增静态
  `auditOutcome`；CMake 新增 `OcrLanguagePackCore` 静态库（OpenSSL Ed25519，
  Tesseract 可选）并把管理器接入 `AppCore`；`OcrLanguagePackDialog.qml` 已登记到
  `cmake/Application.cmake`。
- 新增 `ui/qml/dialogs/OcrLanguagePackDialog.qml`：管理器由外部注入，可独立渲染与
  测试；界面包含已安装语言列表、来源选择/目录浏览、生成预览、确认安装/放弃预览、
  逐语言计划行、阻塞项与警告，以及来源、信任密钥、限制与策略扩展 JSON 配置草稿。
  保存时保留未知字段与 `metadata`、剥除派生 `fingerprint`；策略冲突保留草稿并只
  更新基线版本；预览/安装迟到响应按请求号丢弃，阻塞型预览（`ok=true, ready=false`）
  进入错误态且不保留令牌。安装期间锁定关闭、刷新、来源、目录、浏览、放弃预览与
  保存策略并显示锁定提示；结构化阻塞对象不再渲染成 `[object Object]`；英文界面按
  稳定错误码与动态消息规则回退，绝不向英文界面泄漏中文碎片。
- 弹窗按窄屏（<860px）把状态标签换行到标题下方，避免标题被挤压；反馈条高度随
  InfoBar 自动增长；策略限制数值框加宽以完整显示 8–10 位字节上限；内容区滚动到底
  使用 `contentHeight - height` 正确夹取，避免越界空白。
- `DiagnosticsPage.qml` 仅在管理器可用、初始化成功且无错误时显示“托管语言包”，
  损坏的托管目录降级为不可用；按安装/配置能力提供管理入口并在安装后刷新。
  `RecipePage.qml` 在部署 OCR 依赖失败时提供“安装签名语言包”，安装完成自动重新
  检查部署并保留配置档、手工覆盖、凭据草稿与人工确认；部署包在安装期间变化时重新
  检查并清空现场输入，区分 OCR 依赖仍失败、其他阻塞与复检通过。`MainContent.qml`
  创建管理器并把能力传入诊断页与配方页；`Language.qml` 补齐中英文案。
- `docs/vision-software-benchmark.md` 追加第 70 项并更新 P2 OCR 行，`AGENTS.md`
  当前状态更新到第 162 节。

### 验证

- `OcrLanguagePackTest` 15/15：策略与扩展无损往返、非法策略/公钥拒绝、任意语言
  与清单校验、签名/哈希/符号链接/路径逃逸/根 `/` 边界、预览计划与策略上限、
  原子安装与外部语言继承、降级/归属冲突/重复安装、发布失败保留 active 与代际
  清理、Manager 令牌生命周期与策略/会话/运行状态失效、权限与审计、假/真实
  Tesseract 校验器。
- `QmlComponentsLoadTest` 15/15：弹窗未知字段保留与 `fingerprint` 剥离、非法 JSON
  与权限阻断、`policy_changed` 保留草稿、任意自定义语言、未知来源类型提示、预览
  权限、迟到响应丢弃、阻塞预览、安装令牌过期、安装期间交互与控件锁定、结构化
  阻塞项英文渲染与未知错误码回退、成功/已安装信号。
- `RecipePageTest` 22/22：OCR 依赖失败入口、安装后复检、配置档/手工值/凭据/人工
  确认保留、secret 不进入状态、部署包变化重置、OCR 仍失败/其他阻塞/通过分支。
  `PagesLoadTest` 6/6：诊断页托管/外部/损坏模式与刷新。
- 回归：`AuthManagerTest`、`RuntimeRequirementsTest`、`DiagnosticsBundleTest`、
  `ApplicationRecipeFlowTest` 通过；`ctest` 5/5 通过；`gen-test-suite-registry.py`
  生成 92 个套件。
- `uiShot` 渲染并人工检查：1280×820 深色 `ocr-language-pack-preview-dark.png`、
  600×720 浅色英文 `ocr-language-pack-blocked-light-en.png`（滚动后阻塞项、警告与
  确认按钮均可达）、1280×820 浅色英文 `ocr-language-pack-policy-light-en.png`
  （信任密钥扩展、限制数值与策略扩展 JSON、保存按钮）；同时以 600×720 检查了窄屏
  策略区与滚动到底不出现空白。
- `machinevisionTests`、`appMachineVision`、`uiShot` 构建通过；
  `python3 tools/i18n-check.py .` 2910 条字面量全部翻译；`git diff --check` 通过。
  `qmllint` 对 `OcrLanguagePackDialog.qml`、`DiagnosticsPage.qml`、
  `MainContent.qml` 无警告，`RecipePage.qml` 仍只有既有 2 条
  `contentHeight/contentY` 警告。

## 163. 脚本源码级深度调试（第 163 轮）

### 问题与边界

- `docs/vision-software-benchmark.md` 的 P1“脚本深度调试”此前仅具备标签断点、
  错误定位、执行后变量快照与耗时剖面；缺少 HDevelop 式源码单步执行，以及暂停
  现场的参数查看/修改。标签断点还依赖 `ExecutionController` 恢复，无法在脚本
  工作线程内停顿并响应单步命令。
- 继续沿用 JavaScript 作为唯一逻辑组合层，不引入外部调试器协议或改写已保存
  脚本文件；调试只作用于本次运行在插桩副本上的窗口脚本。函数局部变量编辑与
  条件断点本轮未实现。

### 实现

- 新增 `src/algorithms/script/ScriptDebugInstrumenter`：在 Qt QML 私有 JS AST
  解析器可用时按 AST 精确插桩（`MACHINEVISION_HAVE_QML_PRIVATE_PARSER`），否则
  退化为逐行插桩；插桩不插入换行，保持原始行号并记录插入点以重映射列号；为语句、
  分支、循环和函数插入调试钩子，为顶层 `let`/`const` 注入闭包读写绑定并标记
  `const` 只读。
- `AlgorithmScriptEngine` 增加 `evaluateWithDebug()` 与互斥变量保护的调试状态机：
  首个可执行语句暂停、行断点解析与热更新、继续/单步跳过/单步进入/单步跳出/暂停；
  `debugSetVariable()` 用 JSON 解析值并排队到脚本线程应用，保留 `const` 只读并
  隔离暂停-继续-编辑竞态；`stop()` / `setEvaluationCancelled()` 唤醒暂停并中断；
  `debugSnapshot()` 合并全局变量与顶层词法绑定；错误消息按列映射还原原始列号；
  新增 `debugPaused` / `debugResumed` / `debugVariableEdited` 信号。
- `ScriptApi` 转发调试内部钩子；源码调试模式下 legacy `breakpoint(label)` 直接
  返回，不再阻塞 `ExecutionController`。
- `ScriptManager` 增加 `runWindowScriptWithDebug()`、断点热更新与继续/单步/暂停/
  变量编辑接口；调试命令使用 `DirectConnection`，避免脚本线程暂停阻塞事件循环
  导致命令无法入队；转发暂停、恢复与变量编辑信号。同时修复
  `createEngineInternal()` 返回给 QML 的 `QObject*` 未设置 `CppOwnership` 的问题：
  此前 QML GC 或引擎析构可绕过 `ScriptManager` 直接在主线程销毁仍在工作线程执行的
  `AlgorithmScriptEngine`（暂停调试下 `uiShot` 退出 SIGSEGV/139），现由管理器
  统一持有并在线程回收路径释放。
- `ScriptPage.qml` 增加调试入口（F9）与暂停控制条（继续 F8、跳过 F10、进入 F11、
  跳出 Shift+F11、暂停、变量），暂停行高亮并自动滚动定位，调试期间编辑器只读；
  变量弹窗支持完整 JSON 编辑与“应用”回写并显示成功/失败；普通运行与调试运行
  状态统一清理。`Language.qml` 补齐新增中英文案。

### 验证

- `ScriptDebuggerTest` 10/10：AST 插桩保值/保行号/列映射、`const` 只读、断点单步
  与运行时变量编辑（顶层 `let`/`var`、上下文变量、`const` 拒绝）、函数单步进入/
  跳出、断点热更新、暂停中停止、legacy 断点不阻塞、QML 调试控制条与变量弹窗、
  暂停中销毁 `ScriptManager` 唤醒并回收工作线程。
- `ScriptPageInputTest` 23/23、`WindowScriptThreadTest` 6/6；`Script*` 9 个套件中
  `ScriptRegisterIoTest` 仅因本地固定端口 `15022` 监听启动失败
  （`TestModbus::startServer` 返回 FALSE，沙箱网络限制），与本轮改动无关。
- `python3 tools/i18n-check.py .` 2918 条全部翻译；`gen-test-suite-registry.py`
  生成 93 个套件；`appMachineVision`、`uiShot` 构建通过。
- `uiShot` 渲染检查 `/tmp/script-debug-preview-labels.png`（1280×820 深色）：
  “已暂停 · L1:1”与继续/跳过/进入/跳出/暂停/变量按钮不挤压，当前行高亮正常；
  修复所有权后，调试暂停状态下 `uiShot` 预览退出码由 139 恢复为 0。
