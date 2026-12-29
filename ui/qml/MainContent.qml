// 主内容区：创建全局管理器，承载各功能页面，并处理页面之间的信号。

import QtQuick
import QtQuick.Layouts
import com.lcy.connectionManager
import com.lcy.algorithmManager
import com.lcy.core
import com.lcy.cameraManager
import com.lcy.calibrationManager
import com.lcy.motionManager
import com.lcy.executionManager
import com.lcy.recipeManager
import com.lcy.productionStore
import com.lcy.authManager
import com.lcy.language
import com.lcy.theme
import com.lcy.systemMonitor
import "pages"
import "./logic/Focus.js" as Focus
import "./logic/ApplicationConfig.js" as AppConfig
import "./logic/ProductionRecordFields.js" as ProductionRecordFields
import "./logic/DefaultWorkspace.js" as DefaultWorkspace
pragma ComponentBehavior: Bound

Item {
    id: root
    objectName: "mainContent"

    property string activeRecipeName: ""
    property string activeProductCode: ""
    readonly property var recipeManagerRef: applicationRecipeManager
    property bool ocrPackCanInstall: false
    property bool ocrPackCanConfigure: false
    property string productionRunId: ""
    property string productionRunStartedAt: ""
    property var productionRunFields: ({})
    property string activeCycleId: ""
    property int activeCyclePointCount: 0
    property bool activeCycleInspectionRecorded: false
    property bool activeCycleProduction: false
    property var activeCycleSummary: ({})
    property var activeCalibrationContext: ({
        calibrationVersion: "",
        calibrationFingerprint: "",
        calibrationStamps: []
    })
    property string activeHandshakeJobId: ""
    property string acceptancePausedCycleId: ""
    property real acceptancePauseStartedAt: 0
    property bool acceptanceEmergencyActive: false
    property string acceptanceEmergencyCycleId: ""
    property real acceptanceEmergencyStartedAt: 0
    property bool acceptanceOfflineObserved: false
    property var activeProductionRecord: ({
        templateId: "default.workstation",
        templateVersion: 1
    })
    property string arrayScanCycleId: ""
    property var settledCycleIds: ({})
    // 运行/暂停都算“运行中”，期间禁止切换配方或重载插件
    readonly property bool executionActive: (executionController && executionController.mode !== 0)
                                            || (stateMachineRunner && stateMachineRunner.running)
    readonly property real cameraAcceptanceRefreshMs: 60000

    // 底部状态栏显示应用状态所需的引用（页面内 id 不是属性）
    readonly property var productionStoreRef: productionStore
    readonly property var stateMachineRunnerRef: stateMachineRunner
    readonly property var inspectionResultStoreRef: inspectionResultStore
    readonly property var stationCameraDiagnostics: cameraManager
                                                      ? cameraManager.acquisitionDiagnostics
                                                      : null
    readonly property var stationReadinessRef: stationReadiness
    readonly property var stationHandshakeRef: stationHandshake
    readonly property var acceptanceChecklistRef: acceptanceChecklist
    readonly property var offlineSessionStoreRef: offlineSessionStore
    readonly property var stationInventoryStoreRef: stationInventoryStore
    readonly property var acquisitionDiagnosticsRef: stationCameraDiagnostics
    readonly property var captureJobCoordinatorRef: captureJobCoordinator
    property bool initialized: false
    property int startupPage: -1
    // 本轮运行开始时的告警计数；只拦截本轮运行产生的告警/错误
    property int runStartErrorCount: 0
    property int runStartWarningCount: 0
    property bool shutdownDone: false
    property real pageEnterOffset: 0
    property int lastExecutionMode: 0
    property bool lastStateMachineRunning: false
    readonly property int currentPage: contentLayout.currentIndex

    // ---------------------------------------------------------------------
    // Managers
    // ---------------------------------------------------------------------

    PluginManager {
        id: pluginManager
        objectName: "pluginManager"
    }

    ConnectionManager {
        id: connectionManager
        objectName: "connectionManager"
        pluginManager: pluginManager
    }

    MotionManager {
        id: motionManager
        objectName: "motionManager"
        connectionManager: connectionManager
    }

    CameraManager {
        id: cameraManager
        objectName: "cameraManager"
        pluginManager: pluginManager
    }

    CalibrationManager {
        id: calibrationManager
        objectName: "calibrationManager"
    }

    property var cameraRecipeManager: CameraRecipeManager {
        id: cameraRecipeManagerInstance
    }

    ApplicationRecipeManager {
        id: applicationRecipeManager
        objectName: "applicationRecipeManager"
        connectionManager: connectionManager
    }

    PostgresStore {
        id: productionStore
        objectName: "productionStore"
    }

    ExecutionController {
        id: executionController
        objectName: "executionController"
        stationReadiness: stationReadiness
    }

    StationReadiness {
        id: stationReadiness
        objectName: "stationReadiness"
    }

    StationHandshake {
        id: stationHandshake
        objectName: "stationHandshake"
        connectionManager: connectionManager
        resultTimeoutMs: 30000
        acknowledgementRequired: true
        faultOnTimeout: false
    }

    Connections {
        target: stationReadiness
        function onEvaluationChanged() {
            if (stationHandshake)
                stationHandshake.readyAllowed = stationReadiness.ready
        }
    }

    CaptureJobCoordinator {
        id: captureJobCoordinator
        objectName: "captureJobCoordinator"
        acquisitionDiagnostics: cameraManager.acquisitionDiagnostics
    }

    CaptureViewExecutionService {
        id: captureViewExecutionService
        objectName: "captureViewExecutionService"
        coordinator: captureJobCoordinator
        cameraManager: cameraManager
        scriptManager: scriptManagerInstance
        scriptResolver: function(index, scriptName) {
            return root.captureViewScriptSource(index, scriptName)
        }
    }

    AcceptanceChecklist {
        id: acceptanceChecklist
        objectName: "acceptanceChecklist"
    }

    OfflineSessionStore {
        id: offlineSessionStore
        objectName: "offlineSessionStore"
    }

    StationInventoryStore {
        id: stationInventoryStore
        objectName: "stationInventoryStore"
    }

    property var stateMachineScriptEngine: null

    StateMachineRunner {
        id: stateMachineRunner
        objectName: "stateMachineRunner"
        scriptEngine: root.stateMachineScriptEngine
        executionController: executionController
        inspectionStore: inspectionResultStore
    }

    IoSignalRouter {
        id: ioSignalRouter
        executionController: executionController
        // pause/resume/stop 交由状态机页执行控制动作，安全停机由页面先做
        delegateRuntimeControl: true
        // IO 映射需要真实读取 PLC 寄存器；没有绑定或连接未就绪时轮询会直接跳过。
        connectionManager: connectionManager
        polling: true
    }

    DiagnosticsBundle {
        id: diagnosticsBundle
        objectName: "diagnosticsBundle"
        inspectionStore: inspectionResultStore
        stateMachineRunner: stateMachineRunner
        stationReadiness: stationReadiness
        stationHandshake: stationHandshake
        acquisitionDiagnostics: root.stationCameraDiagnostics
        acceptanceChecklist: acceptanceChecklist
    }

    OcrLanguagePackManager {
        id: ocrLanguagePackManager
        objectName: "ocrLanguagePackManager"
        executionController: executionController
    }

    Connections {
        target: AuthManager
        function onSessionChanged() {
            root.refreshOcrPackPermissions()
        }
        function onRolesChanged() {
            root.refreshOcrPackPermissions()
        }
    }

    Connections {
        target: ioSignalRouter
        // 掉线或读取超时会让 IO 映射静默失效，必须进运行日志让操作员看到。
        function onPollFailed(connection, error) {
            Logger.logError("IO 轮询失败：" + connection + " " + error)
        }

        function onBindingsChanged() {
            Logger.logInfo("IO 映射已加载：" + ioSignalRouter.bindings.length + " 条")
        }

        function onSemanticTriggered(bindingId, semantic, active) {
            if (!active || semantic !== "acknowledge")
                return
            if (root.acknowledgeStationResult())
                Logger.append("PLC 已确认上一件检测结果")
        }

        // IO 绑定的「状态机事件」：完全由 IO 语义设置里的 eventName 决定，
        // 代码不写死事件名。上升沿时自动启动（若未运行）并投递该事件。
        function onStateEventTriggered(bindingId, eventName, active) {
            if (!active || eventName === "")
                return
            Logger.logInfo("IO 事件：" + eventName)
            if (executionController && executionController.emergencyStopActive) {
                Logger.logWarning("急停锁存中，忽略状态机事件：" + eventName)
                return
            }
            if (!stateMachineRunner || !stateMachineRunner.loaded)
                return
            if (stateMachineRunner.faulted) {
                Logger.logWarning("状态机故障未确认，忽略启动事件：" + eventName)
                return
            }
            if (inspectionResultStore)
                inspectionResultStore.clear()
            if (!stateMachineRunner.requestStart(eventName)) {
                Logger.logWarning("启动事件被拒绝："
                                  + (stateMachineRunner.lastError || eventName))
            }
        }
    }

    Connections {
        target: connectionManager
        function onConnectionsChanged() {
            root.syncStationHandshakeConnection()
            root.refreshStationReadiness()
        }

        function onConnectionStateChanged(name) {
            root.syncStationHandshakeConnection()
            root.refreshStationReadiness()
            if (stationReadiness)
                stationReadiness.refresh()
        }
    }

    Connections {
        target: stationHandshake
        function onStateChanged() {
            root.refreshStationReadiness()
        }
    }

    Timer {
        interval: 1000
        running: root.initialized
        repeat: true
        onTriggered: root.refreshStationReadiness()
    }

    property var algoManager: AlgorithmManager {
        id: algorithmManager
        objectName: "algorithmManager"
        pluginManager: pluginManager
    }

    property var globalVarMgr: GlobalVariableManager {
        id: globalVariableManager
        objectName: "globalVariableManager"
    }

    property var inspectionResultStore: InspectionResultStore {
        id: inspectionResultStore
        objectName: "inspectionResultStore"
    }

    property var scriptManager: ScriptManager {
        id: scriptManagerInstance
        objectName: "scriptManager"
        algorithmManager: algorithmManager
        connectionMgr: connectionManager
        cameraManager: cameraManager
        globalVariableManager: globalVariableManager
        logger: Logger
        executionController: executionController
        productionStore: productionStore
        motionManager: motionManager
        calibrationManager: calibrationManager
    }

    // ---------------------------------------------------------------------
    // Lifecycle and public functions
    // ---------------------------------------------------------------------

    Component.onCompleted: {
        initializeDefaults()
        refreshOcrPackPermissions()
        // 仅应用主程序注入 startupPage（测试/截图工具没有该属性）
        if (startupPage >= 0 && startupPage <= 15)
            changeIndex(startupPage)
        initialized = true
        updateResumeGuard()
        refreshStationReadiness()
        if (stationHandshake)
            stationHandshake.readyAllowed = stationReadiness.ready
        Qt.callLater(function() {
            root.runGlobalHook("onApplicationStart", {
                source: "application",
                timestamp: Date.now()
            })
        })
    }

    function runGlobalHook(name, payload) {
        if (scriptPage)
            scriptPage.runGlobalHook(name, payload || ({}))
    }

    function refreshOcrPackPermissions() {
        root.ocrPackCanInstall = AuthManager.authenticated
                && AuthManager.can("ocr.pack.install")
        root.ocrPackCanConfigure = AuthManager.authenticated
                && AuthManager.can("ocr.pack.configure")
    }

    function updateResumeGuard() {
        if (!executionController)
            return
        // 告警被清空后重新建立基线，之后新产生的告警仍然会拦截恢复
        if (Logger.errorCount === 0 && Logger.warningCount === 0) {
            runStartErrorCount = 0
            runStartWarningCount = 0
        }
        var newErrors = Logger.errorCount - root.runStartErrorCount
        var newWarnings = Logger.warningCount - root.runStartWarningCount
        if (newErrors > 0) {
            executionController.setResumeGuard(
                        Language.text("本轮运行存在未处理的错误，请先确认/清空告警再恢复执行"))
        } else if (newWarnings > 0) {
            executionController.setResumeGuard(
                        Language.text("本轮运行存在未确认的警告，请先确认/清空告警再恢复执行"))
        } else {
            executionController.clearResumeGuard()
        }
    }

    function connectionConnected(name) {
        const target = String(name || "").trim()
        if (target === "")
            return true
        const items = connectionManager.connections || []
        for (var i = 0; i < items.length; ++i) {
            if (String(items[i].name || "") === target)
                return items[i].connected === true
        }
        return false
    }

    function calibrationReadinessForCurrentCameras() {
        const cameras = cameraManager ? (cameraManager.cameraNames() || []) : []
        if (!calibrationManager || cameras.length === 0) {
            return ({
                productionReady: true,
                status: "no-cameras",
                stamps: [],
                blockers: [],
                calibrationVersion: "",
                calibrationFingerprint: ""
            })
        }
        return calibrationManager.productionReadiness(cameras, true) || ({
            productionReady: false,
            status: "blocked",
            stamps: [],
            blockers: [{message: "标定就绪检查结果无效"}],
            calibrationVersion: "",
            calibrationFingerprint: ""
        })
    }

    function calibrationProductionContext(report) {
        const readiness = report || calibrationReadinessForCurrentCameras()
        const stamps = readiness.stamps || []
        const versions = []
        const fingerprints = []
        for (var i = 0; i < stamps.length; ++i) {
            const stamp = stamps[i] || {}
            if (String(stamp.calibrationVersion || "") !== "")
                versions.push(String(stamp.cameraName || "")
                              + "=" + String(stamp.calibrationVersion))
            if (String(stamp.deviceFingerprint || "") !== "")
                fingerprints.push(String(stamp.cameraName || "")
                                   + "=" + String(stamp.deviceFingerprint))
        }
        return ({
            calibrationVersion: String(readiness.calibrationVersion
                                       || versions.join(";")),
            calibrationFingerprint: String(readiness.calibrationFingerprint
                                           || fingerprints.join(";")),
            calibrationStamps: stamps
        })
    }

    function installedPluginInventory() {
        const inventory = AppConfig.providerEntries(applicationConfigContext(), "")
        const plugins = {}
        for (var i = 0; i < inventory.entries.length; ++i) {
            const entry = inventory.entries[i] || {}
            const id = String(entry.id || "")
            if (id === "")
                continue
            plugins[id] = {
                id: id,
                version: String(entry.version || ""),
                status: String(entry.status || "loaded"),
                available: entry.status !== "failed"
            }
        }
        return plugins
    }

    function refreshStationReadiness() {
        if (!stationReadiness)
            return

        const windowCount = runPage ? Number(runPage.windowCount || 0) : 0
        const configuredCameras = cameraManager
                ? (cameraManager.cameraNames() || []) : []
        if (windowCount > 0) {
            const cameras = configuredCameras
            const offline = []
            for (var i = 0; i < cameras.length; ++i) {
                const info = cameraManager.cameraInfo(cameras[i]) || {}
                if (info.connected !== true)
                    offline.push(String(cameras[i]))
            }
            const cameraConfigured = cameras.length > 0
            const cameraOk = cameraConfigured && offline.length === 0
            stationReadiness.setRequirement("application.camera.ready", {
                title: Language.text("相机采集链路"),
                category: "device",
                status: cameraOk ? "pass"
                                 : cameraConfigured ? "fail" : "warn",
                actions: ["start", "resume", "home"],
                reason: !cameraConfigured
                        ? Language.text("未配置相机，脚本需使用离线样图或模拟输入")
                        : offline.length === 0
                          ? Language.text("全部相机已连接")
                          : Language.text("相机未连接：") + offline.join("、"),
                action: cameraOk ? ""
                        : !cameraConfigured
                          ? Language.text("配置相机或确认脚本可离线运行")
                          : Language.text("检查相机连接与触发源"),
                source: "application",
                blocking: cameraConfigured,
                priority: 35
            })
        } else {
            stationReadiness.removeRequirement("application.camera.ready")
        }

        if (configuredCameras.length > 0) {
            const calibration = calibrationReadinessForCurrentCameras()
            const calibrationReady = calibration.productionReady === true
            const calibrationBlockers = calibration.blockers || []
            stationReadiness.setRequirement("application.calibration.ready", {
                title: Language.text("相机标定与设备一致性"),
                category: "device",
                status: calibrationReady ? "pass" : "fail",
                actions: ["start", "resume"],
                reason: calibrationReady
                        ? Language.text("全部生产相机的标定版本与设备一致")
                        : String(calibrationBlockers.length > 0
                                 ? (calibrationBlockers[0].message
                                    || calibrationBlockers[0].code)
                                 : (calibration.error
                                    || Language.text("标定尚未通过生产核验"))),
                action: calibrationReady
                        ? ""
                        : Language.text("在标定页完成独立样本核验或更新设备指纹"),
                source: "application",
                blocking: true,
                priority: 36
            })
        } else {
            stationReadiness.removeRequirement("application.calibration.ready")
        }

        const bindings = ioSignalRouter ? (ioSignalRouter.bindings || []) : []
        if (bindings.length > 0) {
            const required = []
            for (var j = 0; j < bindings.length; ++j) {
                const binding = bindings[j] || {}
                if (binding.enabled === false)
                    continue
                const name = String(binding.connection || "")
                if (name !== "" && required.indexOf(name) < 0)
                    required.push(name)
            }
            const offlineConnections = required.filter(function(name) {
                return !root.connectionConnected(name)
            })
            const pollError = String(ioSignalRouter.lastPollError || "")
            const ioOk = offlineConnections.length === 0 && pollError === ""
            stationReadiness.setRequirement("application.io.ready", {
                title: Language.text("关键 IO 与 PLC"),
                category: "device",
                status: ioOk ? "pass" : "fail",
                actions: ["start", "resume", "home"],
                reason: pollError !== ""
                        ? pollError
                        : offlineConnections.length > 0
                          ? Language.text("IO 连接未就绪：")
                            + offlineConnections.join("、")
                          : Language.text("已配置 IO 连接正常"),
                action: ioOk ? "" : Language.text("检查 PLC 连接与 IO 轮询"),
                source: "application",
                blocking: true,
                priority: 40
            })
        } else {
            stationReadiness.removeRequirement("application.io.ready")
        }

        if (stationHandshakeConfigured()) {
            const handshakeState = Number(stationHandshake.state)
            const handshakeBlocked = handshakeState === 3 || handshakeState === 4
            if (handshakeBlocked) {
                const waitingAck = handshakeState === 3
                stationReadiness.setRequirement("application.handshake.ready", {
                    title: Language.text("PLC 工位握手"),
                    category: "device",
                    status: "fail",
                    actions: ["start"],
                    reason: waitingAck
                            ? Language.text("上一件结果尚未收到 PLC 确认")
                            : (String(stationHandshake.faultMessage || "")
                               || Language.text("PLC 工位握手处于故障状态")),
                    action: waitingAck
                            ? Language.text("确认 PLC 已接收结果后复位结果信号")
                            : Language.text("检查 PLC 握手与故障原因"),
                    source: "application",
                    blocking: true,
                    priority: 38
                })
            } else {
                stationReadiness.removeRequirement(
                            "application.handshake.ready")
            }
        } else {
            stationReadiness.removeRequirement("application.handshake.ready")
        }

        const axes = motionManager ? (motionManager.axes || []) : []
        const requiredAxisConnections = []
        for (var k = 0; k < axes.length; ++k) {
            const axis = axes[k] || {}
            if (axis.enabled === false || axis.simulate === true)
                continue
            const name = String(axis.connectionName || "")
            if (name !== "" && requiredAxisConnections.indexOf(name) < 0)
                requiredAxisConnections.push(name)
        }
        if (requiredAxisConnections.length > 0) {
            const offlineAxes = requiredAxisConnections.filter(function(name) {
                return !root.connectionConnected(name)
            })
            stationReadiness.setRequirement("application.motion.ready", {
                title: Language.text("运动控制链路"),
                category: "device",
                status: offlineAxes.length === 0 ? "pass" : "fail",
                actions: ["start", "resume", "home"],
                reason: offlineAxes.length === 0
                        ? Language.text("轴连接全部在线")
                        : Language.text("轴连接未就绪：") + offlineAxes.join("、"),
                action: offlineAxes.length === 0 ? ""
                                                  : Language.text("检查轴连接并确认无报警"),
                source: "application",
                blocking: true,
                priority: 45
            })
        } else {
            stationReadiness.removeRequirement("application.motion.ready")
        }
    }

    function shutdown() {
        if (shutdownDone)
            return
        shutdownDone = true
        AuthManager.setSessionBusy(false)
        // 回收窗口脚本线程可能处理阻塞调用事件；必须在 QML 树销毁前完成，
        // 否则嵌套事件循环会重入对象析构并打乱 Layout 父子关系。
        if (scriptManagerInstance && scriptManagerInstance.shutdownWindowScripts)
            scriptManagerInstance.shutdownWindowScripts()
        // 先停 IO 轮询：析构/退出过程中 stop() 会处理事件，避免定时器回调碰已销毁对象
        if (ioSignalRouter)
            ioSignalRouter.polling = false
        if (algorithmManager)
            algorithmManager.removePluginAlgorithms()
        if (stateMachineRunner)
            stateMachineRunner.stop()
        if (executionController)
            executionController.stop()
        Logger.setStatus(Language.text("主工作区资源已回收"))
    }

    Component.onDestruction: root.shutdown()

    // 页面索引：0 运行，1 配方，2 连接，3 相机，4 运动，5 脚本，6 状态机，
    // 7 数据库，8 用户，9 诊断，10 全局变量，11 标定，12 生产数据查询，
    // 13 IO 调试，14 图像浏览，15 插件管理。
    function changeIndex(index) {
        if (contentLayout.currentIndex === index)
            return
        // 先清掉旧页面的焦点，否则隐藏页面里的输入框仍会接收键盘输入
        Focus.clearActiveFocus(contentLayout.Window.window)
        const forward = index > contentLayout.currentIndex
        if (!Theme.motionEnabled) {
            pageEnterAnimation.stop()
            pageContainer.opacity = 1
            root.pageEnterOffset = 0
            contentLayout.currentIndex = index
            return
        }
        // 可感知但快速的方向性切页：前进时新页自下而上、后退时自上而下，
        // 用纯渲染位移与淡入建立空间连续性，不延迟业务切换或拦截交互。
        pageContainer.opacity = 0
        root.pageEnterOffset = forward ? 12 : -12
        contentLayout.currentIndex = index
        pageEnterAnimation.restart()
    }

    ParallelAnimation {
        id: pageEnterAnimation
        NumberAnimation {
            target: pageContainer
            property: "opacity"
            to: 1
            duration: Theme.motionSlow
            easing.type: Theme.easingEnter
        }
        NumberAnimation {
            target: root
            property: "pageEnterOffset"
            to: 0
            duration: Theme.motionSlow
            easing.type: Theme.easingEnter
        }
    }

    Connections {
        target: Theme
        function onMotionEnabledChanged() {
            if (!Theme.motionEnabled) {
                pageEnterAnimation.stop()
                pageContainer.opacity = 1
                root.pageEnterOffset = 0
            }
        }
    }

    function initializeDefaults() {
        // 先注入状态机运行器与检测结果存储：执行引擎创建时才能拿到对应依赖
        scriptManagerInstance.setStateMachineRunner(stateMachineRunner)
        scriptManagerInstance.setInspectionResultStore(inspectionResultStore)
        stateMachineScriptEngine = scriptManagerInstance.createExecutionEngine()
        executionController.stationReadiness = stationReadiness
        stationReadiness.executionController = executionController
        stationReadiness.stateMachineRunner = stateMachineRunner

        // 默认连接只在首次启动落盘（modbus1 指向设备模拟器端口），
        // 运行时对象统一由连接页从磁盘建立；删除后重启不会复活。
        const workspaceAlreadyConfigured =
                FileConfig.loadSetting("connections.defaultsSeeded") === "1"
                || connectionPage.hasConnectionConfigFiles()
        connectionPage.ensureDefaultConnections()
        syncStationHandshakeConnection()

        const globalVarsPath = FileConfig.scriptDir() + "/GlobalVars.json"
        if (FileConfig.readFile(globalVarsPath) !== "")
            globalVariableManager.loadFromFile(globalVarsPath)

        const seededDefaultWorkspace = DefaultWorkspace.seedWorkspace({
            runPage: runPage,
            scriptManagerInstance: scriptManagerInstance,
            motionManager: motionManager,
            algorithmManager: algorithmManager,
            calibrationManager: calibrationManager,
            calibrationPage: calibrationPage,
            stateMachinePage: stateMachinePage,
            recipeManager: applicationRecipeManager,
            preserveExistingWorkspace: workspaceAlreadyConfigured,
            configureDefaultHandshake: function() {
                return root.configureDefaultHandshake()
            },
            captureConfiguration: function() {
                return root.captureApplicationConfiguration()
            }
        }, FileConfig, Logger)

        const activeRecipeSetting = seededDefaultWorkspace
                ? DefaultWorkspace.DEFAULT_RECIPE_ID
                : FileConfig.loadSetting("application.activeRecipeId")
        if (activeRecipeSetting !== "" && AuthManager.can("recipe.select")) {
            if (seededDefaultWorkspace)
                FileConfig.saveSetting("application.activeRecipeId",
                                       activeRecipeSetting)
            recipePage.reloadRecipes()
            recipePage.selectRecipe(activeRecipeSetting)
            if (recipePage.currentRecipe) {
                AppConfig.applyStartupView(
                            applicationConfigContext(),
                            recipePage.currentRecipe.configuration || {}, Logger)
                loadProductionRecordForRecipe(activeRecipeSetting)
                root.activeRecipeName = String(
                            recipePage.currentRecipe.name || "")
                root.activeProductCode = String(
                            recipePage.currentRecipe.productCode || "")
            } else {
                Logger.logWarning("启动时载入当前配方失败："
                                  + (applicationRecipeManager.lastError
                                     || recipePage.statusText || ""))
            }
        }

        Logger.setStatus("连接管理初始化完成")
        if (productionStore.enabled)
            productionStore.connectDatabase()
    }

    function syncStationHandshakeConnection() {
        if (!stationHandshake || !connectionManager)
            return
        var preferred = connectionManager.connection("modbus1")
        if (!preferred) {
            var list = connectionManager.connections || []
            preferred = list.length > 0 ? connectionManager.connection(
                                              String(list[0].name || "")) : null
        }
        stationHandshake.plcConnection = preferred
    }

    function captureViewScriptSource(index, scriptName) {
        if (!runPage || typeof runPage.savedWindowScriptPath !== "function") {
            return {
                error: Language.text("图像窗口脚本路径不可用")
            }
        }
        const path = String(runPage.savedWindowScriptPath(Number(index)) || "")
        if (path === "") {
            return {
                error: Language.text("图像窗口脚本尚未配置：")
                       + String(scriptName || ("#" + (Number(index) + 1)))
            }
        }
        const code = String(FileConfig.readFile(path) || "")
        if (code.trim() === "") {
            return {
                error: Language.text("图像窗口脚本内容为空：") + path
            }
        }
        return {code: code}
    }

    function configureDefaultHandshake() {
        const result = stationHandshake.configure({
            resultTimeoutMs: 30000,
            acknowledgementRequired: true,
            faultOnTimeout: false,
            outputBindings: {
                ready: { connection: "modbus1", region: "holding", address: 10 },
                busy: { connection: "modbus1", region: "holding", address: 11 },
                done: { connection: "modbus1", region: "holding", address: 12 },
                fault: { connection: "modbus1", region: "holding", address: 13 },
                resultCode: { connection: "modbus1", region: "holding", address: 20 },
                workpieceNumber: { connection: "modbus1", region: "holding", address: 21 }
            }
        }) || ({})
        return result.ok === true
    }

    // 页面内 id 不是属性，显式组装成对象交给序列化模块
    function applicationConfigContext() {
        return {
            cameraManager: cameraManager,
            calibrationManager: calibrationManager,
            algorithmManager: algorithmManager,
            globalVariableManager: globalVariableManager,
            executionController: executionController,
            stateMachineRunner: stateMachineRunner,
            motionManager: motionManager,
            runPage: runPage,
            connectionPage: connectionPage,
            stateMachinePage: stateMachinePage,
            scriptPage: scriptPage,
            scriptManagerInstance: scriptManagerInstance,
            stationHandshake: stationHandshake,
            pluginManager: pluginManager,
            productionRecordConfig: activeProductionRecord
        }
    }

    function captureApplicationConfiguration() {
        return AppConfig.captureConfiguration(applicationConfigContext(), FileConfig)
    }

    function cycleOperationMode(cycle) {
        if (!cycle)
            return "production"
        if (cycle.dryRun === true)
            return "dryRun"
        return String(cycle.operationMode || "production")
    }

    function setActiveProductionRecord(record) {
        const normalized = AppConfig.normalizeProductionRecord(record)
        activeProductionRecord = normalized || ({
            templateId: "default.workstation",
            templateVersion: 1
        })
    }

    function loadProductionRecordForRecipe(recipeId) {
        const id = String(recipeId || "")
        if (id === "" || !applicationRecipeManager)
            return setActiveProductionRecord(null)
        const release = applicationRecipeManager.loadRecipeForRun(id)
        if (release && Object.keys(release).length > 0) {
            setActiveProductionRecord(
                        AppConfig.productionRecordFromConfiguration(
                            release.configuration || {}))
            return
        }
        setActiveProductionRecord(
                    AppConfig.productionRecordFromConfiguration(
                        recipePage.currentRecipe
                        ? recipePage.currentRecipe.configuration : {}))
    }

    function stationHandshakeConfigured() {
        return stationHandshake
                && Object.keys(stationHandshake.outputBindings || {}).length > 0
    }

    function startStationHandshake(cycle) {
        activeHandshakeJobId = ""
        if (!stationHandshakeConfigured())
            return ({})
        const cycleId = String(cycle && cycle.cycleId || "")
        const workpieceId = String(cycle && cycle.workpieceId || cycleId)
        const result = stationHandshake.requestStart(workpieceId, cycleId) || ({})
        if (result.ok === true
                && (result.accepted === true || result.duplicate === true)) {
            activeHandshakeJobId = String(result.jobId || "")
            return result
        }
        Logger.logError("PLC 工位握手拒绝开工："
                        + String(result.error || result.code || "未知错误"))
        if (stateMachineRunner && stateMachineRunner.running)
            Qt.callLater(function() { root.stateMachineRunnerRef.stop() })
        return result
    }

    function completeStationHandshake(ok, cycle, aborted) {
        if (!stationHandshakeConfigured())
            return ({})
        const jobId = activeHandshakeJobId
        if (jobId === "")
            return ({})
        const details = Object.assign({}, cycle || {}, {
            cycleId: String(cycle && cycle.cycleId || ""),
            workpieceId: String(cycle && cycle.workpieceId || ""),
            aborted: aborted === true,
            reason: String(cycle && (cycle.reason || cycle.code) || "")
        })
        const result = stationHandshake.completeWorkpiece(
                    ok === true && aborted !== true, details, jobId) || ({})
        const response = Object.assign({}, result, {jobId: jobId})
        activeHandshakeJobId = ""
        if (result.ok !== true) {
            Logger.logError("PLC 工位结果发布失败："
                            + String(result.error || result.code || "未知错误"))
        }
        return response
    }

    function acknowledgeStationResult() {
        if (!stationHandshakeConfigured())
            return false
        const result = stationHandshake.acknowledgeResult() || ({})
        if (result.ok !== true) {
            Logger.logWarning("PLC 结果确认未执行："
                              + String(result.error || result.code || "未知错误"))
            return false
        }
        refreshStationReadiness()
        return result.accepted === true
    }

    function shouldRecordCameraAcceptance(status) {
        if (!root.acceptanceChecklistRef)
            return false
        const existing = root.acceptanceChecklistRef.check(
                    "acceptance.cameraCapture") || ({})
        if (String(existing.status || "notRun") !== String(status || ""))
            return true
        const lastRecordedAt = Date.parse(String(existing.updatedAt || ""))
        return !isFinite(lastRecordedAt)
                || Date.now() - lastRecordedAt
                   >= root.cameraAcceptanceRefreshMs
    }

    function checkOfflineRecoveryAcceptance() {
        const pending = Number(productionStore.pendingCount || 0)
        const failed = Number(productionStore.failedCount || 0)
        if (pending > 0 && productionStore.connected !== true)
            acceptanceOfflineObserved = true
        if (!acceptanceOfflineObserved)
            return
        if (pending === 0 && productionStore.journalHealthy === true
                && failed === 0) {
            acceptanceChecklist.recordAutomatedEvidence(
                        "offlineRecovery", true, {
                            localSaved: Number(productionStore.localSavedCount || 0),
                            synced: Number(productionStore.syncedCount || 0),
                            stored: Number(productionStore.storedCount || 0),
                            failed: failed,
                            journalPath: String(productionStore.journalPath || "")
                        },
                        "断网期间待同步任务已从本地账本清空且无失败项")
            acceptanceOfflineObserved = false
        } else if (pending === 0 && failed > 0) {
            acceptanceChecklist.recordAutomatedStatus(
                        "offlineRecovery", "fail", {
                            pending: pending,
                            failed: failed,
                            localSaved: Number(productionStore.localSavedCount || 0),
                            synced: Number(productionStore.syncedCount || 0)
                        },
                        "本地待同步任务清空但仍有失败项")
            acceptanceOfflineObserved = false
        }
    }

    function startProductionRun(pointCount, cycle) {
        if (!productionStore.enabled)
            return false
        if (cycle && cycleOperationMode(cycle) !== "production")
            return false
        if (productionRunId !== "")
            finishProductionRun([], false, true)

        const startedAt = cycle && String(cycle.startedAt || "") !== ""
                ? String(cycle.startedAt) : productionStore.currentTimestamp()
        const cycleId = cycle ? String(cycle.cycleId || "") : ""
        activeCalibrationContext = calibrationProductionContext()
        productionRunId = productionStore.newRunId()
        productionRunStartedAt = startedAt
        productionRunFields = ProductionRecordFields.snapshot(
                    cycle, globalVarMgr ? globalVarMgr.variables : [])
        const request = {
            runId: productionRunId,
            jobId: cycleId !== "" ? cycleId : productionRunId,
            machineName: productionStore.machineName,
            stationName: productionStore.stationName,
            recipeName: activeRecipeName,
            productCode: activeProductCode,
            operatorId: AuthManager.currentUserId,
            operatorName: AuthManager.currentDisplayName,
            startedAt: productionRunStartedAt,
            totalPoints: pointCount,
            templateId: activeProductionRecord.templateId,
            templateVersion: activeProductionRecord.templateVersion,
            fields: productionRunFields,
            calibrationVersion: activeCalibrationContext.calibrationVersion,
            calibrationFingerprint: activeCalibrationContext.calibrationFingerprint,
            calibrationStamps: activeCalibrationContext.calibrationStamps
        }
        if (cycle) {
            request.idempotencyKey = String(cycle.idempotencyKey || productionRunId)
            request.serialNumber = String(cycle.workpieceId || "")
            request.modeName = "production"
            request.imageOrigin = String(cycle.imageOrigin || "unknown")
            request.payload = {
                cycleId: cycleId,
                workpieceId: String(cycle.workpieceId || ""),
                operationMode: cycleOperationMode(cycle),
                imageOrigin: String(cycle.imageOrigin || "unknown")
            }
        }
        productionStore.beginProductionRun(request)
        return true
    }

    function recordProductionPoint(result) {
        if (!productionStore.enabled)
            return
        if (stateMachineRunner.cycleEnabled && activeCycleId !== ""
                && !activeCycleProduction)
            return
        if (productionRunId === "") {
            if (!startProductionRun(stateMachineRunner.pointCount,
                                    activeCycleId !== "" ? activeCycleSummary : null))
                return
        }
        if (activeCycleId !== "")
            activeCyclePointCount += 1
        const mode = stateMachineRunner.operationMode || "production"
        const origin = stateMachineRunner.lastImageOrigin || "unknown"
        const recordFields = ProductionRecordFields.merge(
                    productionRunFields,
                    activeCycleId !== "" ? activeCycleSummary : null)
        const record = {
            runId: productionRunId,
            jobId: activeCycleId !== "" ? activeCycleId : productionRunId,
            machineName: productionStore.machineName,
            stationName: productionStore.stationName,
            recipeName: activeRecipeName,
            productCode: activeProductCode,
            operatorId: AuthManager.currentUserId,
            operatorName: AuthManager.currentDisplayName,
            pointId: result.id || "",
            pointIndex: Number(result.index),
            x: Number(result.x),
            y: Number(result.y),
            z: Number(result.z),
            verdict: result.verdict || (result.ok ? "OK" : "NG"),
            ok: result.ok === true,
            error: result.error || "",
            imagePath: result.imagePath || "",
            imageOrigin: origin,
            measuredAt: productionStore.currentTimestamp(),
            startedAt: productionRunStartedAt,
            templateId: activeProductionRecord.templateId,
            templateVersion: activeProductionRecord.templateVersion,
            fields: recordFields,
            calibrationVersion: activeCalibrationContext.calibrationVersion,
            calibrationFingerprint: activeCalibrationContext.calibrationFingerprint,
            calibrationStamps: activeCalibrationContext.calibrationStamps,
            payload: {
                machineState: stateMachineRunner.currentState,
                phase: result.phase || "",
                imageWidth: result.imageWidth || 0,
                imageHeight: result.imageHeight || 0,
                imageOrigin: origin,
                operationMode: mode,
                cycleId: activeCycleId,
                items: result.items || []
            }
        }
        if (activeCycleId !== "") {
            record.idempotencyKey = activeCycleId + ":point:"
                    + String(Number(result.index))
        }
        productionStore.recordInspection(record)
    }

    function recordCycleInspection(cycle) {
        if (!productionStore.enabled || !activeCycleProduction
                || activeCycleInspectionRecorded
                || productionRunId === "")
            return false
        activeCycleInspectionRecorded = true
        // 阵列点位已逐点入库；普通单工位循环补一条整件检测汇总。
        if (activeCyclePointCount > 0)
            return true
        const cycleId = String(cycle.cycleId || activeCycleId)
        const verdictValue = String(cycle.verdict || "")
        const ok = cycle.ok === true
        const originalPath = String(cycle.originalImagePath || "")
        const overlayPath = String(cycle.overlayImagePath || "")
        const imageOrigin = String(cycle.imageOrigin || "unknown")
        const operationMode = cycleOperationMode(cycle)
        const recordFields = ProductionRecordFields.merge(productionRunFields, cycle)
        productionStore.recordInspection({
            runId: productionRunId,
            jobId: cycleId,
            idempotencyKey: cycleId + ":inspection",
            machineName: productionStore.machineName,
            stationName: productionStore.stationName,
            recipeName: activeRecipeName,
            productCode: activeProductCode,
            operatorId: AuthManager.currentUserId,
            operatorName: AuthManager.currentDisplayName,
            pointId: "inspection",
            pointIndex: 0,
            x: 0,
            y: 0,
            z: 0,
            verdict: verdictValue !== "" ? verdictValue.toUpperCase()
                                          : (ok ? "OK" : "NG"),
            ok: ok,
            error: String(cycle.captureError || cycle.error || ""),
            imagePath: overlayPath !== "" ? overlayPath : originalPath,
            imageOrigin: imageOrigin,
            measuredAt: productionStore.currentTimestamp(),
            startedAt: productionRunStartedAt,
            templateId: activeProductionRecord.templateId,
            templateVersion: activeProductionRecord.templateVersion,
            fields: recordFields,
            calibrationVersion: activeCalibrationContext.calibrationVersion,
            calibrationFingerprint: activeCalibrationContext.calibrationFingerprint,
            calibrationStamps: activeCalibrationContext.calibrationStamps,
            payload: {
                cycleId: cycleId,
                workpieceId: String(cycle.workpieceId || ""),
                machineState: String(cycle.inspectionTrigger
                                     || stateMachineRunner.currentState || ""),
                imageOrigin: imageOrigin,
                operationMode: operationMode,
                originalImagePath: originalPath,
                overlayImagePath: overlayPath,
                captureError: String(cycle.captureError || ""),
                items: cycle.items || []
            }
        })
        return true
    }

    function rememberSettledCycle(cycleId) {
        if (!cycleId)
            return
        settledCycleIds[cycleId] = true
        const keys = Object.keys(settledCycleIds)
        if (keys.length > 256)
            delete settledCycleIds[keys[0]]
    }

    function finishProductionRun(results, success, aborted, summary) {
        if (!productionStore.enabled || productionRunId === "")
            return
        var okPoints = 0
        var items = results || []
        for (var i = 0; i < items.length; ++i) {
            if (items[i].ok === true)
                okPoints += 1
        }
        var totalPoints = items.length
        if (summary) {
            totalPoints = activeCyclePointCount > 0 ? activeCyclePointCount : 1
            if (activeCyclePointCount > 0 && items.length === 0)
                okPoints = success === true ? totalPoints : 0
            else if (activeCyclePointCount === 0)
                okPoints = success === true ? 1 : 0
        }
        const cycleId = summary ? String(summary.cycleId || activeCycleId)
                                : activeCycleId
        const recordFields = ProductionRecordFields.merge(
                    productionRunFields, summary || activeCycleSummary)
        const finish = {
            runId: productionRunId,
            jobId: cycleId !== "" ? cycleId : productionRunId,
            machineName: productionStore.machineName,
            stationName: productionStore.stationName,
            recipeName: activeRecipeName,
            productCode: activeProductCode,
            operatorId: AuthManager.currentUserId,
            operatorName: AuthManager.currentDisplayName,
            startedAt: productionRunStartedAt,
            finishedAt: productionStore.currentTimestamp(),
            totalPoints: totalPoints,
            okPoints: okPoints,
            ngPoints: Math.max(0, totalPoints - okPoints),
            success: success === true,
            aborted: aborted === true,
            templateId: activeProductionRecord.templateId,
            templateVersion: activeProductionRecord.templateVersion,
            fields: recordFields,
            calibrationVersion: activeCalibrationContext.calibrationVersion,
            calibrationFingerprint: activeCalibrationContext.calibrationFingerprint,
            calibrationStamps: activeCalibrationContext.calibrationStamps
        }
        if (cycleId !== "") {
            finish.idempotencyKey = cycleId + ":finish"
            finish.serialNumber = String(summary
                                         ? summary.workpieceId || ""
                                         : activeCycleSummary.workpieceId || "")
            finish.abortReason = aborted === true
                    ? String(summary ? summary.reason || summary.code || "" : "")
                    : ""
            finish.imageOrigin = String(summary
                                        ? summary.imageOrigin || "unknown"
                                        : activeCycleSummary.imageOrigin || "unknown")
            finish.payload = summary || activeCycleSummary
        }
        productionStore.finishProductionRun(finish)
        if (cycleId !== "")
            rememberSettledCycle(cycleId)
        productionRunId = ""
        productionRunStartedAt = ""
        productionRunFields = ({})
    }

    function resetActiveCycle() {
        activeCycleId = ""
        activeCyclePointCount = 0
        activeCycleInspectionRecorded = false
        activeCycleProduction = false
        activeCycleSummary = ({})
    }

    function finishCycleProductionRun(cycle, aborted) {
        const cycleId = String(cycle.cycleId || activeCycleId)
        if (cycleId === "" || settledCycleIds[cycleId] === true)
            return
        if (activeCycleProduction && productionStore.enabled) {
            if (!activeCycleInspectionRecorded && cycle.inspectionCompleted === true)
                recordCycleInspection(cycle)
            finishProductionRun([], cycle.ok === true && aborted !== true,
                                aborted === true, cycle)
        }
        rememberSettledCycle(cycleId)
        if (cycleId === activeCycleId)
            resetActiveCycle()
    }

    function applyApplicationConfigurationDetailed(configuration) {
        if (executionActive) {
            Logger.logError(Language.text("运行中不能切换配方，请先停止"))
            return {
                ok: false,
                stage: "stop",
                error: Language.text("运行中不能切换配方，请先停止"),
                validation: {blockers: [], warnings: [], checks: []},
                rolledBack: false,
                rollbackError: ""
            }
        }
        const report = AppConfig.applyConfigurationDetailed(
                    applicationConfigContext(), configuration, FileConfig, Logger)
        if (report && report.snapshotCaptured === true
                && report.ok !== true) {
            acceptanceChecklist.recordAutomatedEvidence(
                        "recipeRollback", report.rolledBack === true, {
                            stage: String(report.stage || ""),
                            error: String(report.error || ""),
                            rolledBack: report.rolledBack === true,
                            rollbackError: String(report.rollbackError || "")
                        },
                        report.rolledBack === true
                        ? "配方应用失败后已恢复应用前快照"
                        : "配方应用失败且未能恢复应用前快照")
        } else if (report && report.ok === true)
            setActiveProductionRecord(report.productionRecord
                                      || AppConfig.productionRecordFromConfiguration(
                                          configuration))
        return report
    }

    function applyApplicationConfiguration(configuration) {
        return applyApplicationConfigurationDetailed(configuration).ok === true
    }

    function applyArchivedApplicationConfiguration(configuration) {
        return applyApplicationConfigurationDetailed(configuration)
    }

    function applyRecipeById(recipeId) {
        if (executionActive) {
            Logger.logError(Language.text("运行中不能切换配方，请先停止"))
            return false
        }
        const id = String(recipeId || "")
        if (id === "" || !applicationRecipeManager.canApplyRecipe(id)) {
            Logger.logError(applicationRecipeManager.lastError
                            || Language.text("该配方尚未发布，不能投入生产"))
            return false
        }
        recipePage.selectRecipe(id)
        if (recipePage.selectedRecipeId !== id) {
            Logger.logError(recipePage.statusText
                            || Language.text("配方内容无效"))
            return false
        }
        const recipeName = recipePage.currentRecipe
                         ? String(recipePage.currentRecipe.name || "") : ""
        recipePage.applySelectedRecipe()
        if (activeRecipeName !== recipeName)
            return false
        loadProductionRecordForRecipe(id)
        FileConfig.saveSetting("application.activeRecipeId", id)
        return true
    }

    function openIoDebug() {
        changeIndex(13)
    }

    function openImageBrowser(path) {
        if (String(path || "") !== "")
            imageBrowserPage.openFile(path)
        changeIndex(14)
    }

    function openPluginManagement() {
        changeIndex(15)
    }

    // ---------------------------------------------------------------------
    // Pages
    // ---------------------------------------------------------------------

    Item {
        id: pageContainer
        anchors.fill: parent
        opacity: 1
        transform: Translate { y: root.pageEnterOffset }

        StackLayout {
            id: contentLayout
            anchors.fill: parent
            currentIndex: 0

        RunPage {
            id: runPage
            objectName: "runPage"
            recipeName: root.activeRecipeName
            ioRouter: ioSignalRouter
            productionStore: productionStore
            globalVariableManager: globalVariableManager
            scriptMgr: scriptManagerInstance
            executionController: executionController
            stateMachineRunner: stateMachineRunner
            motionManager: motionManager
            inspectionStore: inspectionResultStore
            cameraManager: cameraManager
            stationReadiness: stationReadiness
            stationHandshake: stationHandshake
            acquisitionDiagnostics: root.stationCameraDiagnostics
            captureJobCoordinator: captureJobCoordinator
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        RecipePage {
            id: recipePage
            objectName: "recipePage"
            recipeMgr: applicationRecipeManager
            ocrPackManager: ocrLanguagePackManager
            ocrPackCanInstall: root.ocrPackCanInstall
            ocrPackCanConfigure: root.ocrPackCanConfigure
            executionActive: root.executionActive
            onRecipeSaved: runPage.markLayoutSaved()
            captureConfiguration: function() {
                return root.captureApplicationConfiguration()
            }
            applyConfiguration: function(configuration) {
                return root.applyApplicationConfiguration(configuration)
            }
            applyConfigurationDetailed: function(configuration) {
                return root.applyApplicationConfigurationDetailed(configuration)
            }
            productionStore: productionStore
            installedPlugins: root.installedPluginInventory()
            scriptManager: scriptManagerInstance
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        ConnectionPage {
            id: connectionPage
            objectName: "connectionPage"
            connMgr: connectionManager
            cameraMgr: cameraManager
            // 由 initializeDefaults() 统一完成默认配置落盘与唯一一次加载
            autoLoadOnCompleted: false
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        CameraPage {
            cameraMgr: cameraManager
            recipeMgr: root.cameraRecipeManager
            executionActive: root.executionActive
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        MotionPage {
            id: motionPage
            objectName: "motionPage"
            motionManager: motionManager
            cameraManager: cameraManager
            Layout.fillWidth: true
            Layout.fillHeight: true
            onCameraPageRequested: root.changeIndex(3)
        }

        ScriptPage {
            id: scriptPage
            objectName: "scriptPage"
            scriptManager: scriptManagerInstance
            cameraManager: cameraManager
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        StateMachinePage {
            id: stateMachinePage
            objectName: "stateMachinePage"
            executionController: executionController
            stateMachineRunner: stateMachineRunner
            inspectionStore: inspectionResultStore
            ioRouter: ioSignalRouter
            connectionManager: connectionManager
            motionManager: motionManager
            cameraManager: cameraManager
            imageWindowCount: runPage.windowCount
            onRequestIoManagement: root.openIoDebug()
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        DatabasePage {
            id: databasePage
            objectName: "databasePage"
            store: productionStore
            stationStore: stationInventoryStore
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        UsersPage {
            id: usersPage
            objectName: "usersPage"
            Layout.fillWidth: true
            Layout.fillHeight: true
        }
        DiagnosticsPage {
            id: diagnosticsPage
            recipeMgr: applicationRecipeManager
            ocrPackManager: ocrLanguagePackManager
            ocrPackCanInstall: root.ocrPackCanInstall
            ocrPackCanConfigure: root.ocrPackCanConfigure
            cameraMgr: cameraManager
            connectionMgr: connectionManager
            productionStore: productionStore
            bundleManager: diagnosticsBundle
            scriptManager: scriptManagerInstance
            stationReadiness: stationReadiness
            stationHandshake: stationHandshake
            acquisitionDiagnostics: root.stationCameraDiagnostics
            captureJobCoordinator: captureJobCoordinator
            acceptanceChecklist: acceptanceChecklist
            executionActive: root.executionActive
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        GlobalVariablesPage {
            id: globalVariablesPage
            objectName: "globalVariablesPage"
            globalVarMgr: globalVariableManager
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        // page 11：标定页追加在末尾，保持既有页面索引稳定
        CalibrationPage {
            id: calibrationPage
            objectName: "calibrationPage"
            cameraMgr: cameraManager
            calibrationMgr: calibrationManager
            motionManager: motionManager
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        // page 12：生产数据查询
        DataQueryPage {
            id: dataQueryPage
            objectName: "dataQueryPage"
            store: productionStore
            onImageRequested: function(path) {
                root.openImageBrowser(path)
            }
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        // page 13：IO 调试
        IoDebugPage {
            id: ioDebugPage
            objectName: "ioDebugPage"
            page: stateMachinePage
            ioRouter: ioSignalRouter
            connectionManager: connectionManager
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        // page 14：图像浏览
        ImageBrowserPage {
            id: imageBrowserPage
            objectName: "imageBrowserPage"
            scriptManager: scriptManagerInstance
            cameraManager: cameraManager
            offlineSessionStore: offlineSessionStore
            captureConfiguration: function() {
                return root.captureApplicationConfiguration()
            }
            applyArchivedConfiguration: function(configuration) {
                return root.applyArchivedApplicationConfiguration(configuration)
            }
            recipeId: recipePage ? String(recipePage.selectedRecipeId || "") : ""
            recipeName: root.activeRecipeName
            configurationVersion: recipePage && recipePage.currentRecipe
                                  ? String(recipePage.currentRecipe.publishedVersion
                                           || recipePage.currentRecipe.version
                                           || "draft")
                                  : ""
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        // page 15：插件管理
        PluginManagementPage {
            id: pluginManagementPage
            objectName: "pluginManagementPage"
            pluginManager: pluginManager
            executionActive: root.executionActive
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        }
    }

    // ---------------------------------------------------------------------
    // Signal wiring
    // ---------------------------------------------------------------------

    Connections {
        target: Logger
        function onCountersChanged() {
            root.updateResumeGuard()
        }
    }

    Connections {
        target: runPage

        function onModifyScriptMgr(count) {
            scriptPage.scriptEngine = scriptManagerInstance.engineAt(count)
            scriptPage.scriptEngineIndex = count
        }
    }

    Connections {
        target: recipePage

        function onRecipeApplied(recipeName, productCode) {
            root.activeRecipeName = recipeName
            root.activeProductCode = productCode
            if (recipePage.selectedRecipeId !== "")
                FileConfig.saveSetting("application.activeRecipeId",
                                       recipePage.selectedRecipeId)
            Logger.setStatus("已应用整机配方：" + recipeName)
        }
    }

    Connections {
        target: executionController

        function onModeChanged() {
            var reason = executionController.pauseReason
            var mode = executionController.mode
            var previous = root.lastExecutionMode
            var context = {
                source: "executionController",
                mode: mode,
                previousMode: previous,
                pauseReason: reason,
                action: executionController.currentAction
            }
            if (mode === 1 && previous === 0)
                root.runGlobalHook("onRunStart", context)
            else if ((mode === 2 || mode === 3) && (previous === 1 || previous === 4)) {
                if (root.activeCycleId !== "" && root.activeCycleProduction)
                    root.acceptancePausedCycleId = root.activeCycleId
                if (root.acceptancePauseStartedAt <= 0)
                    root.acceptancePauseStartedAt = Date.now()
                root.runGlobalHook("onRunPause", context)
            } else if ((mode === 1 || mode === 4) && (previous === 2 || previous === 3)) {
                if (root.acceptancePauseStartedAt > 0) {
                    const duration = Math.max(
                                0, Date.now() - root.acceptancePauseStartedAt)
                    root.acceptanceChecklistRef.recordAutomatedEvidence(
                                "pauseResume", true, {
                                    cycleId: root.acceptancePausedCycleId,
                                    resumeMode: mode,
                                    pauseReason: reason
                                },
                                "暂停后恢复当前状态且未重新开始工件", duration)
                    root.acceptancePauseStartedAt = 0
                    root.acceptancePausedCycleId = ""
                }
                root.runGlobalHook("onRunResume", context)
            } else if (mode === 0 && previous !== 0)
                root.runGlobalHook("onRunStop", context)
            root.lastExecutionMode = mode
            AuthManager.setSessionBusy(executionController.mode !== 0)
            Logger.setStatus("执行模式：" + executionController.modeText
                             + (reason === "" ? "" : " · " + reason))
        }

        function onActionRejected(action, reason) {
            if (action === "resume")
                Logger.setStatus(reason)
        }

        function onEmergencyStopActiveChanged() {
            const active = executionController
                    && executionController.emergencyStopActive === true
            if (active) {
                if (!root.acceptanceEmergencyActive) {
                    root.acceptanceEmergencyActive = true
                    root.acceptanceEmergencyStartedAt = Date.now()
                    root.acceptanceEmergencyCycleId = root.activeCycleId
                }
                return
            }
            if (!root.acceptanceEmergencyActive)
                return
            root.acceptanceEmergencyActive = false
            const duration = Math.max(
                        0, Date.now() - root.acceptanceEmergencyStartedAt)
            root.acceptanceChecklistRef.recordAutomatedStatus(
                        "emergencyStop", "warn", {
                            cycleId: root.acceptanceEmergencyCycleId,
                            runnerFaulted: stateMachineRunner
                                           ? stateMachineRunner.faulted === true
                                           : false,
                            motionStopped: true
                        },
                        "急停已停止动作并完成软件锁存复位；物理安全回路仍需现场验收",
                        duration)
            root.acceptanceEmergencyCycleId = ""
            root.acceptanceEmergencyStartedAt = 0
        }
    }

    Connections {
        target: stateMachineRunner

        function onRunningChanged() {
            if (!stateMachineRunner.cycleEnabled
                    && root.lastStateMachineRunning && !stateMachineRunner.running) {
                var context = {
                    source: "stateMachine",
                    cycleCount: stateMachineRunner.cycleCount,
                    stateId: stateMachineRunner.currentState,
                    stateTitle: stateMachineRunner.currentStateTitle
                }
                root.runGlobalHook("onCycleComplete", context)
                root.runGlobalHook("onInspectionComplete", {
                    source: "stateMachine",
                    cycleCount: stateMachineRunner.cycleCount,
                    items: inspectionResultStore ? inspectionResultStore.items : []
                })
            }
            root.lastStateMachineRunning = stateMachineRunner.running
            if (stateMachineRunner.running) {
                root.runStartErrorCount = Logger.errorCount
                root.runStartWarningCount = Logger.warningCount
                root.updateResumeGuard()
            }
        }

        function onWorkpieceStarted(cycle) {
            const cycleId = String(cycle.cycleId || "")
            if (cycleId === "" || root.settledCycleIds[cycleId] === true)
                return
            root.activeCycleId = cycleId
            const handshake = root.startStationHandshake(cycle)
            const handshakeAllowed = !root.stationHandshakeConfigured()
                    || handshake.accepted === true
                    || handshake.duplicate === true
            root.activeCycleSummary = Object.assign({}, cycle, {
                stationHandshakeJobId: String(handshake.jobId || ""),
                stationHandshake: handshake
            })
            root.activeCyclePointCount = 0
            root.activeCycleInspectionRecorded = false
            root.activeCycleProduction = !cycle.dryRun
                    && root.cycleOperationMode(cycle) === "production"
                    && handshakeAllowed
            if (root.activeCycleProduction) {
                root.startProductionRun(1, cycle)
            } else {
                if (!handshakeAllowed) {
                    Logger.logWarning("工件 " + cycleId
                                      + " 未通过 PLC 工位握手，不写入生产统计")
                } else {
                    Logger.append("调试/空跑工件 " + cycleId
                                  + " 不写入生产统计（模式："
                                  + root.cycleOperationMode(cycle) + "）")
                }
            }
        }

        function onInspectionCompleted(cycle) {
            const cycleId = String(cycle.cycleId || root.activeCycleId)
            if (root.settledCycleIds[cycleId] === true)
                return
            root.activeCycleSummary = Object.assign({}, root.activeCycleSummary, cycle)
            if (root.activeCycleProduction)
                root.recordCycleInspection(cycle)
        }

        function onWorkpieceFinished(cycle) {
            const cycleId = String(cycle.cycleId || root.activeCycleId)
            if (cycleId === "" || root.settledCycleIds[cycleId] === true)
                return
            const handshake = root.completeStationHandshake(true, cycle, false)
            const summary = Object.assign({}, cycle, {
                stationHandshakeJobId: String(handshake.jobId
                                              || root.activeHandshakeJobId || ""),
                stationHandshake: handshake
            })
            root.finishCycleProductionRun(summary, false)
            if (root.cycleOperationMode(cycle) !== "dryRun") {
                const origin = String(cycle.imageOrigin || "unknown")
                const captureError = String(cycle.captureError || cycle.error || "")
                const accepted = captureError === "" && origin === "device"
                const status = captureError !== "" ? "fail"
                        : (accepted ? "pass" : "warn")
                if (root.shouldRecordCameraAcceptance(status)) {
                    root.acceptanceChecklistRef.recordAutomatedStatus(
                                "cameraCapture", status, {
                                    cycleId: cycleId,
                                    workpieceId: String(cycle.workpieceId || ""),
                                    handshakeJobId: String(summary.stationHandshakeJobId || ""),
                                    operationMode: root.cycleOperationMode(cycle),
                                    imageOrigin: origin,
                                    originalImagePath: String(cycle.originalImagePath || ""),
                                    overlayImagePath: String(cycle.overlayImagePath || ""),
                                    captureError: captureError
                                },
                                accepted ? "实拍采集完成并与工件循环关联"
                                         : (captureError !== ""
                                            ? "采集失败：" + captureError
                                            : "本轮使用样图/离线来源，尚未完成实机采集验收"))
                }
            }
            root.runGlobalHook("onCycleComplete", {
                source: "stateMachine",
                cycleId: cycleId,
                workpieceId: String(cycle.workpieceId || ""),
                handshakeJobId: String(summary.stationHandshakeJobId || ""),
                cycleCount: stateMachineRunner.cycleCount,
                stateId: stateMachineRunner.currentState,
                stateTitle: stateMachineRunner.currentStateTitle,
                ok: cycle.ok === true,
                aborted: false
            })
            root.runGlobalHook("onInspectionComplete", {
                source: "stateMachine",
                cycleId: cycleId,
                workpieceId: String(cycle.workpieceId || ""),
                cycleCount: stateMachineRunner.cycleCount,
                ok: cycle.ok === true,
                items: cycle.items || []
            })
        }

        function onWorkpieceAborted(cycle) {
            const cycleId = String(cycle.cycleId || root.activeCycleId)
            if (cycleId === "" || root.settledCycleIds[cycleId] === true)
                return
            const handshake = root.completeStationHandshake(false, cycle, true)
            const summary = Object.assign({}, cycle, {
                stationHandshakeJobId: String(handshake.jobId || ""),
                stationHandshake: handshake
            })
            root.finishCycleProductionRun(summary, true)
            if (root.cycleOperationMode(cycle) !== "dryRun"
                    && String(cycle.captureError || "") !== "") {
                root.acceptanceChecklistRef.recordAutomatedStatus(
                            "cameraCapture", "fail", {
                                cycleId: cycleId,
                                workpieceId: String(cycle.workpieceId || ""),
                                operationMode: root.cycleOperationMode(cycle),
                                captureError: String(cycle.captureError || "")
                            },
                            "工件在采集阶段中止")
            }
            root.runGlobalHook("onCycleComplete", {
                source: "stateMachine",
                cycleId: cycleId,
                workpieceId: String(cycle.workpieceId || ""),
                handshakeJobId: String(summary.stationHandshakeJobId || ""),
                cycleCount: stateMachineRunner.cycleCount,
                stateId: stateMachineRunner.currentState,
                stateTitle: stateMachineRunner.currentStateTitle,
                ok: false,
                aborted: true,
                reason: String(cycle.reason || "")
            })
            if (cycle.inspectionCompleted === true) {
                root.runGlobalHook("onInspectionComplete", {
                    source: "stateMachine",
                    cycleId: cycleId,
                    workpieceId: String(cycle.workpieceId || ""),
                    cycleCount: stateMachineRunner.cycleCount,
                    ok: false,
                    aborted: true,
                    items: cycle.items || []
                })
            }
        }

        function onLogMessage(message) {
            Logger.append(message)
        }

        function onErrorOccurred(message) {
            Logger.logError("状态机：" + message)
        }

        function onArrayScanStarted(pointCount) {
            const cycleId = stateMachineRunner.activeCycleId || ""
            if (cycleId !== "") {
                root.arrayScanCycleId = cycleId
                return
            }
            root.arrayScanCycleId = ""
            root.startProductionRun(pointCount)
        }

        function onArrayPointCompleted(result) {
            root.recordProductionPoint(result)
        }

        function onArrayScanFinished(results, success, aborted) {
            if (root.arrayScanCycleId !== "") {
                root.arrayScanCycleId = ""
                return
            }
            root.finishProductionRun(results, success, aborted)
        }
    }

    Connections {
        target: Logger

        function onEntryLogged(timestamp, level, source, message) {
            if (productionStore.enabled)
                productionStore.recordLog(timestamp, level, source, message)
        }
    }

    Connections {
        target: productionStore

        function onPendingCountChanged() {
            root.checkOfflineRecoveryAcceptance()
        }

        function onJournalCountsChanged() {
            root.checkOfflineRecoveryAcceptance()
        }

        function onConnectionStateChanged() {
            root.checkOfflineRecoveryAcceptance()
        }
    }

}
