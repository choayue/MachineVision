pragma ComponentBehavior: Bound

import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.core
import "../logic/ExportUtils.js" as ExportUtils
import "../logic/ProductionRecordFields.js" as ProductionRecordFields
import com.lcy.authManager
import "../components"
import "../dialogs"

Item {
    id: root

    signal modifyScriptMgr(int index)

    property int columns: 2
    property int windowCount: 2
    property real rowSpacing: 8
    property real columnSpacing: 8
    property string dashboardMode: "freeform"
    property bool editMode: false
    // 图像专注检查只放大一个已有图像槽与结果栏，不修改配方布局。
    property int focusedWidgetId: -1
    property int focusedImageSlot: -1
    property string focusedWidgetTitle: ""
    property string recipeName: ""
    // 窗口脚本编辑器是模态弹窗；打开时屏蔽底层 F5，避免与编辑器执行快捷键冲突。
    property bool scriptEditorOpen: false
    readonly property bool focusMode: focusedWidgetId > 0
    readonly property var focusedEngine: focusMode
                                                ? imageEngineForSlot(focusedImageSlot)
                                                : null
    readonly property string focusedVerdict: focusedEngine && focusedEngine.verdict
                                              ? String(focusedEngine.verdict) : ""
    readonly property string focusedNormalizedVerdict: focusedVerdict.toLowerCase()
    property bool dashboardInitialized: false
    // 默认双图布局由画布托管：首次初始化可能早于 Layout 完成，真实画布尺寸
    // 到达或窗口继续缩放时都要重新贴合，避免第二个图像窗口被裁到画布外。
    // 用户手动拖动/缩放/增删窗口后置为 false，不再自动接管。
    property bool defaultDashboardAutoFit: false
    // 布局改动只存在内存里，必须通过配方页"保存当前状态"才持久化
    property bool layoutDirty: false
    // 运行布局提示允许本次会话关闭；布局保存或恢复到干净状态后重新启用
    property bool layoutAlertDismissed: false
    // 图像窗口拖动/缩放时的对齐参考线（-1 表示隐藏）
    property real snapGuideX: -1
    property real snapGuideY: -1
    onLayoutDirtyChanged: {
        if (!layoutDirty)
            layoutAlertDismissed = false
    }
    onEditModeChanged: {
        if (!editMode)
            clearSnapGuides()
    }
    // 操作员常用动作的键盘快捷方式：F5 启动、Shift+F5 停止、Ctrl+Shift+E 切换编辑
    Shortcut {
        sequence: "F5"
        enabled: root.visible && root.startAvailable
                 && !exportResultsDialog.visible && !root.scriptEditorOpen
        onActivated: root.startOrResume()
    }
    Shortcut {
        sequence: "Shift+F5"
        enabled: root.visible
        onActivated: root.stopAll()
    }
    Shortcut {
        sequence: "Ctrl+Shift+E"
        enabled: root.visible && root.layoutEditable && !root.focusMode
                 && !exportResultsDialog.visible && !root.scriptEditorOpen
        onActivated: root.editMode = !root.editMode
    }
    Shortcut {
        sequence: "Escape"
        enabled: root.visible && root.focusMode
        onActivated: root.exitFocusMode()
    }
    property var scriptMgr: null
    // 状态机脚本引擎在动作线程，QML 不能直接绑定；结果图通过 runner 的镜像属性暴露
    property var executionController: null
    property var stateMachineRunner: null
    property var motionManager: null
    // IO 轮询健康状态：PLC 掉线时在顶部显示红条，而不是只留一条日志
    property var ioRouter: null
    property bool ioAlertDismissed: false
    // 当前物料的检测项结果（脚本 addInspectionItem 写入）
    property var inspectionStore: null
    property var cameraManager: null
    property var stationReadiness: null
    property var stationHandshake: null
    property var acquisitionDiagnostics: null
    property var captureJobCoordinator: null
    // 生产数据落库状态：数据库断开时，内存队列里的数据退出即丢失
    property var productionStore: null
    property var globalVariableManager: null
    property bool storeAlertDismissed: false
    // 急停是软件侧锁存：必须经过确认才能解除；普通停止只暂停当前状态。
    property bool emergencyLatched: false
    property bool pausedWithoutController: false
    property bool windowScriptsStartedForRun: false
    // 状态驱动窗口脚本的一次调用握手：进入状态时启动，完成后只唤醒原状态。
    property int pendingWindowScriptIndex: -1
    property string pendingWindowScriptDoneEvent: ""
    property string controlFeedback: ""
    readonly property string effectiveOperationMode: {
        if (stateMachineRunner && stateMachineRunner.dryRun === true)
            return "dryRun"
        if (stateMachineRunner
                && String(stateMachineRunner.operationMode || "") === "debug")
            return "debug"
        return "production"
    }
    readonly property var productionFieldVariables: {
        const selected = []
        const source = globalVariableManager && globalVariableManager.variables
                ? globalVariableManager.variables : []
        for (let index = 0; index < source.length; ++index) {
            const variable = source[index] || ({})
            const name = String(variable.name || "")
            if (name.startsWith("record.") && name.length > "record.".length)
                selected.push(variable)
        }
        return selected
    }
    readonly property string operationModeLabel: {
        if (effectiveOperationMode === "dryRun")
            return Language.text("空跑模式")
        return effectiveOperationMode === "debug"
                ? Language.text("调试模式") : Language.text("生产模式")
    }
    readonly property string lastImageOriginLabel: {
        const origin = stateMachineRunner
                ? String(stateMachineRunner.lastImageOrigin || "") : ""
        switch (origin) {
        case "device": return Language.text("图像来源") + " " + Language.text("设备")
        case "simulated": return Language.text("图像来源") + " " + Language.text("模拟")
        case "sample": return Language.text("图像来源") + " " + Language.text("样图")
        case "offline": return Language.text("图像来源") + " " + Language.text("离线")
        case "dryRun": return Language.text("图像来源") + " " + Language.text("空跑")
        default: return origin === "" ? ""
                                      : Language.text("图像来源") + " " + origin
        }
    }

    readonly property bool layoutAlertActive: layoutDirty && !layoutAlertDismissed
    readonly property int activeRunAlertCount: (ioAlertVisible ? 1 : 0)
                                               + (layoutAlertActive ? 1 : 0)
                                               + (storeAlertVisible ? 1 : 0)
    readonly property string runAlertStatus: ioAlertVisible ? "fault" : "warning"
    readonly property string runAlertSummary: {
        var title = ioAlertVisible
                ? Language.text("IO 映射已失效")
                : layoutAlertActive
                  ? Language.text("运行布局未保存")
                  : storeAlertVisible
                    ? Language.text("生产数据未写入数据库")
                    : ""
        if (title === "" || activeRunAlertCount <= 1)
            return title
        return title + " +" + (activeRunAlertCount - 1)
    }
    onActiveRunAlertCountChanged: {
        if (activeRunAlertCount === 0 && runAlertPopup.opened)
            runAlertPopup.close()
    }

    readonly property bool canEditLayout: AuthManager.authenticated
                                          && AuthManager.can("layout.configure")
    // 布局是否可编辑：运行中一律禁止（编辑按钮、快捷键、重置共用这一处真值）
    readonly property bool layoutEditable: canEditLayout && !executionActive
    readonly property int resultCount: stateMachineRunner
                                       && stateMachineRunner.scanResults
                                       ? stateMachineRunner.scanResults.length : 0
    // 导出实际写出的是 inspectionStore.items，按钮可用性必须按它计数
    readonly property int inspectionCount: inspectionStore && inspectionStore.items
                                           ? inspectionStore.items.length : 0
    // 运行统计：阵列结果优先，否则回退到当前物料的检测项
    readonly property var aggregateResults: {
        if (stateMachineRunner && stateMachineRunner.scanResults
                && stateMachineRunner.scanResults.length > 0)
            return stateMachineRunner.scanResults
        if (inspectionStore && inspectionStore.items)
            return inspectionStore.items
        return []
    }
    readonly property int aggregateCount: aggregateResults.length
    readonly property int aggregateOk: {
        var count = 0
        for (var i = 0; i < aggregateResults.length; ++i) {
            if (aggregateResults[i] && aggregateResults[i].ok === true)
                ++count
        }
        return count
    }
    readonly property int aggregateNg: Math.max(0, aggregateCount - aggregateOk)
    readonly property int passRate: aggregateCount > 0
                                    ? Math.round(aggregateOk * 100 / aggregateCount) : -1
    readonly property var recentResultFlags: {
        var start = Math.max(0, aggregateCount - 16)
        var flags = []
        for (var i = start; i < aggregateCount; ++i)
            flags.push(aggregateResults[i] && aggregateResults[i].ok === true)
        return flags
    }
    readonly property bool ioAlertVisible: ioRouter !== null
                                          && (ioRouter.lastPollError || "") !== ""
                                          && !ioAlertDismissed
    readonly property bool storeAlertVisible: productionStore !== null
                                             && productionStore.enabled === true
                                             && productionStore.connected !== true
                                             && (productionStore.pendingCount || 0) > 0
                                             && !storeAlertDismissed
    readonly property bool executionPaused: executionController !== null
                                            && (executionController.mode === 2
                                                || executionController.mode === 3)
    readonly property bool executionResuming: executionController !== null
                                              && executionController.mode === 4
    readonly property bool alertGuardActive: executionController !== null
                                             && executionController.resumeBlocked === true
    readonly property bool executionActive: (executionController !== null
                                             && executionController.mode !== 0)
                                            || (stateMachineRunner !== null
                                                && stateMachineRunner.running === true)
    readonly property bool runnerLoaded: stateMachineRunner !== null
                                         && stateMachineRunner.loaded === true
    readonly property bool runnerRunning: stateMachineRunner !== null
                                          && stateMachineRunner.running === true
    readonly property bool runnerActionBusy: stateMachineRunner !== null
                                             && stateMachineRunner.actionBusy === true
    readonly property bool runnerStartReady: stateMachineRunner === null
                                              || stateMachineRunner.startReady !== false
    // 动作失败/超时会让 runner 锁存 faulted，与急停锁存是两套独立的锁存：
    // 复位急停不会清除它，必须操作员确认后才允许重新启动。
    readonly property bool runnerFaulted: runnerLoaded
                                          && stateMachineRunner.faulted === true
    readonly property var readinessEvaluation: stationReadiness
                                               ? (stationReadiness.evaluation || ({})) : ({})
    readonly property var readinessChecks: readinessEvaluation.checks || []
    readonly property bool stationStartReady: !runnerLoaded || stationReadiness === null
                                              || readinessEvaluation.ready === true
    readonly property bool stationResumeReady: !runnerLoaded || stationReadiness === null
                                               || readinessEvaluation.canResume === true
    readonly property string stationBlockingReason: stationReadiness
                                                    ? String(stationReadiness.primaryBlockingReason || "")
                                                    : ""
    readonly property string handshakeStateText: stationHandshake
                                                  ? String(stationHandshake.stateText || "")
                                                  : ""
    readonly property int handshakePending: stationHandshake
                                            ? Number(stationHandshake.transientCount || 0) : 0
    readonly property var acquisitionSnapshot: acquisitionDiagnostics
                                               ? (acquisitionDiagnostics.snapshot || ({})) : ({})
    readonly property var acquisitionTotals: acquisitionSnapshot.totals || ({})
    readonly property int acquisitionValid: Number(acquisitionTotals.valid || 0)
    readonly property int acquisitionDropped: Number(acquisitionTotals.dropped || 0)
    readonly property string readinessSummaryText: !runnerLoaded
                                                   ? Language.text("仅窗口脚本")
                                                   : stationStartReady
                                                     ? Language.text("可开工")
                                                     : (stationBlockingReason
                                                        || Language.text("检查未通过"))
    readonly property string readinessMarkStatus: !runnerLoaded ? "idle"
                                                  : stationStartReady ? "ok" : "fault"
    readonly property string handshakeTone: {
        if (!stationHandshake)
            return "neutral"
        switch (Number(stationHandshake.state || 0)) {
        case 1: return "success"
        case 2: return "accent"
        case 3: return "warning"
        case 4: return "danger"
        default: return "neutral"
        }
    }
    readonly property string runnerFaultMessage: {
        if (!runnerFaulted)
            return ""
        var reason = String(stateMachineRunner.lastError || "").trim()
        return reason !== "" ? reason : Language.text("状态机处于故障状态")
    }
    readonly property bool resumeBlockedNow: executionPaused
                                             && executionController.resumeBlocked === true
    readonly property bool controlRunning: executionActive || pausedWithoutController
    readonly property bool controllerEmergencyStopActive: executionController !== null
                                                          && executionController.emergencyStopActive === true
    readonly property bool emergencyStopLatched: emergencyLatched
                                                 || controllerEmergencyStopActive
    readonly property bool hasRunnableContent: (stateMachineRunner && stateMachineRunner.loaded)
                                                || windowCount > 0
    readonly property bool startAvailable: {
        if (editMode || emergencyStopLatched || executionResuming)
            return false
        if (executionPaused)
            return alertGuardActive || stationResumeReady
        if (runnerLoaded) {
            // 故障锁存时仍允许点击：先弹确认框，确认排除故障后再从初始状态启动。
            // 不再静默禁用、点了没反应。
            if (stateMachineRunner.faulted === true)
                return true
            // 告警守卫同样允许点击：先弹出确认告警框，确认后清空告警并继续。
            if (alertGuardActive)
                return true
            if (!runnerRunning)
                return stationStartReady
                        && (!stateMachineRunner.cycleEnabled || runnerStartReady)
            // 流程回到 wait 后 runner 仍在运行；动作结束后可再次发送 start
            // 触发下一周期，无需先急停或重载状态机。
            return !runnerActionBusy && stationStartReady
                    && (!stateMachineRunner.cycleEnabled || runnerStartReady)
        }
        if (executionActive)
            return false
        return windowCount > 0
    }
    readonly property string executeUnavailableReason: {
        if (editMode)
            return Language.text("正在编辑布局，完成后再启动")
        if (emergencyStopLatched)
            return Language.text("急停已锁存，请先复位")
        if (executionPaused) {
            if (resumeBlockedNow)
                return executionController.resumeBlockedReason
                        || Language.text("存在未确认告警，无法恢复运行")
            if (!stationResumeReady)
                return root.stationBlockingReason
            return ""
        }
        if (runnerLoaded && !runnerFaulted && !stationStartReady)
            return root.stationBlockingReason || Language.text("开工检查尚未通过")
        if (executionResuming)
            return Language.text("正在恢复运行")
        if (runnerLoaded && runnerRunning && runnerActionBusy)
            return Language.text("动作执行中")
        if (runnerLoaded && stateMachineRunner.cycleEnabled && !runnerStartReady)
            return stateMachineRunner.activeCycleId !== ""
                    ? Language.text("当前工件尚未结算，不能启动下一件")
                    : Language.text("流程尚未回到可启动状态")
        if (!runnerLoaded && executionActive)
            return Language.text("正在运行")
        return hasRunnableContent
                ? "" : Language.text("当前配方没有图像窗口，无法执行")
    }
    readonly property string executeActionHint: runnerFaulted
        ? Language.text("状态机故障未复位，点击确认后重新启动")
        : alertGuardActive
          ? (String(executionController.resumeBlockedReason || "").trim() !== ""
             ? executionController.resumeBlockedReason
             : Language.text("存在未确认告警，无法恢复运行"))
          : hasRunnableContent
            ? (startAvailable ? "F5" : executeUnavailableReason)
            : executeUnavailableReason
    readonly property bool executeAvailable: startAvailable
    readonly property string startButtonLabel: executionPaused
                                               ? Language.text("继续")
                                               : Language.text("启动")
    readonly property bool pauseStopAvailable: controlRunning && !executionPaused
                                               && !emergencyStopLatched
    readonly property string controlNotice: {
        if (controlFeedback !== "")
            return controlFeedback
        if (resumeBlockedNow)
            return executionController.resumeBlockedReason
                    || Language.text("存在未确认告警，无法恢复运行")
        if (alertGuardActive)
            return executionController.resumeBlockedReason
                    || Language.text("存在未确认告警，无法恢复运行")
        if (emergencyStopLatched)
            return Language.text("急停已锁存，请先复位")
        if (runnerFaulted)
            return Language.text("状态机故障未复位，点击「启动」确认后重新启动")
        return ""
    }
    function readinessTone(status) {
        switch (String(status || "")) {
        case "pass": return "success"
        case "warn": return "warning"
        case "fail": return "danger"
        default: return "neutral"
        }
    }
    function readinessMark(status) {
        switch (String(status || "")) {
        case "pass": return "ok"
        case "warn": return "busy"
        case "fail": return "fault"
        default: return "idle"
        }
    }
    function readinessStatusText(status) {
        switch (String(status || "")) {
        case "pass": return Language.text("通过")
        case "warn": return Language.text("警告")
        case "fail": return Language.text("阻塞")
        default: return Language.text("待验证")
        }
    }
    function requestRunnerStart(eventName) {
        if (!stateMachineRunner)
            return false
        if (typeof stateMachineRunner.requestStart === "function")
            return stateMachineRunner.requestStart(eventName || "")
        if (!runnerRunning && typeof stateMachineRunner.start === "function"
                && !stateMachineRunner.start())
            return false
        const event = String(eventName || stateMachineRunner.startEvent || "start")
        if (typeof stateMachineRunner.postEvent === "function")
            return stateMachineRunner.postEvent(event)
        return true
    }
    readonly property string runStatus: {
        if (root.emergencyStopLatched)
            return "fault"
        if (stateMachineRunner && stateMachineRunner.faulted)
            return "fault"
        if (executionPaused)
            return "stop"
        if (executionActive)
            return stateMachineRunner && stateMachineRunner.actionBusy ? "busy" : "run"
        if (stateMachineRunner && stateMachineRunner.loaded)
            return "stop"
        return "idle"
    }
    readonly property string runStateText: {
        if (root.emergencyStopLatched)
            return Language.text("已急停")
        if (stateMachineRunner && stateMachineRunner.faulted)
            return Language.text("故障锁存")
        if (executionPaused)
            return Language.text("已暂停")
        if (executionActive) {
            if (stateMachineRunner && stateMachineRunner.actionBusy)
                return Language.text("动作执行中")
            return Language.text("运行中")
        }
        if (stateMachineRunner && stateMachineRunner.loaded)
            return Language.text("已停止")
        return Language.text("就绪")
    }

    property int nextWidgetId: 1

    ListModel { id: dashboardModel }

    component HeaderButton: FluentActionButton {
        compactButton: false
    }

    component CompactButton: FluentActionButton {
        compactButton: true
    }

    component StatusPill: FluentStatusPill {
        property bool active: false
        status: root.runStatus !== "idle" ? root.runStatus : (active ? "run" : "idle")
        text: root.runStateText
    }

    Component.onCompleted: {
        Logger.setStatus("运行看板初始化完成")
        Qt.callLater(function() {
            if (!root.dashboardInitialized)
                root.createDefaultDashboard(true)
        })
    }

    function clamp(value, minimum, maximum) {
        return Math.max(minimum, Math.min(maximum, value))
    }

    function numberOr(value, fallback) {
        if (value === undefined || value === null || value === "")
            return fallback
        var number = Number(value)
        return isFinite(number) ? number : fallback
    }

    function clearSnapGuides() {
        snapGuideX = -1
        snapGuideY = -1
    }

    // 在一组“移动参考边”和“目标参考线”之间选择最近的一条；阈值内修正
    // 坐标并返回参考线所在位置。0 距离也显示参考线，操作者能确认已对齐。
    function snapAxis(raw, anchors, targets, threshold) {
        var bestDistance = threshold + 1
        var bestDelta = 0
        var guide = -1
        for (var i = 0; i < anchors.length; ++i) {
            for (var j = 0; j < targets.length; ++j) {
                var delta = targets[j] - anchors[i]
                var distance = Math.abs(delta)
                if (distance <= threshold && distance < bestDistance) {
                    bestDistance = distance
                    bestDelta = delta
                    guide = targets[j]
                }
            }
        }
        if (guide < 0)
            return { value: raw, guide: -1 }
        return { value: raw + bestDelta, guide: guide }
    }

    function snapWidgetPosition(widgetId, x, y, width, height) {
        var surfaceWidth = dashboardSurface.width > 0
                ? dashboardSurface.width : estimatedDashboardWidth()
        var surfaceHeight = dashboardSurface.height > 0
                ? dashboardSurface.height : estimatedDashboardHeight()
        var maxX = Math.max(0, surfaceWidth - width)
        var maxY = Math.max(0, surfaceHeight - height)
        var nextX = clamp(x, 0, maxX)
        var nextY = clamp(y, 0, maxY)
        var xTargets = [0, surfaceWidth / 2, surfaceWidth]
        var yTargets = [0, surfaceHeight / 2, surfaceHeight]

        for (var i = 0; i < dashboardModel.count; ++i) {
            var other = dashboardModel.get(i)
            if (Number(other.dashboardWidgetId) === Number(widgetId))
                continue
            var otherX = Number(other.dashboardX || 0)
            var otherY = Number(other.dashboardY || 0)
            var otherWidth = Number(other.dashboardWidth || 0)
            var otherHeight = Number(other.dashboardHeight || 0)
            xTargets.push(otherX, otherX + otherWidth / 2, otherX + otherWidth)
            yTargets.push(otherY, otherY + otherHeight / 2, otherY + otherHeight)
        }

        var xSnap = snapAxis(nextX, [nextX, nextX + width / 2, nextX + width],
                             xTargets, 8)
        var ySnap = snapAxis(nextY, [nextY, nextY + height / 2, nextY + height],
                             yTargets, 8)
        syncSnapGuides(xSnap.guide, ySnap.guide)
        return {
            x: clamp(xSnap.value, 0, maxX),
            y: clamp(ySnap.value, 0, maxY),
            guideX: xSnap.guide,
            guideY: ySnap.guide
        }
    }

    function snapWidgetResize(widgetId, x, y, width, height) {
        var surfaceWidth = dashboardSurface.width > 0
                ? dashboardSurface.width : estimatedDashboardWidth()
        var surfaceHeight = dashboardSurface.height > 0
                ? dashboardSurface.height : estimatedDashboardHeight()
        var maxWidth = Math.max(160, surfaceWidth - x)
        var maxHeight = Math.max(120, surfaceHeight - y)
        var nextWidth = clamp(width, 160, maxWidth)
        var nextHeight = clamp(height, 120, maxHeight)
        var xTargets = [surfaceWidth / 2, surfaceWidth]
        var yTargets = [surfaceHeight / 2, surfaceHeight]

        for (var i = 0; i < dashboardModel.count; ++i) {
            var other = dashboardModel.get(i)
            if (Number(other.dashboardWidgetId) === Number(widgetId))
                continue
            var otherX = Number(other.dashboardX || 0)
            var otherY = Number(other.dashboardY || 0)
            var otherWidth = Number(other.dashboardWidth || 0)
            var otherHeight = Number(other.dashboardHeight || 0)
            xTargets.push(otherX, otherX + otherWidth / 2, otherX + otherWidth,
                          x + otherWidth)
            yTargets.push(otherY, otherY + otherHeight / 2, otherY + otherHeight,
                          y + otherHeight)
        }

        var widthSnap = snapAxis(nextWidth,
                                 [x + nextWidth / 2, x + nextWidth],
                                 xTargets, 8)
        var heightSnap = snapAxis(nextHeight,
                                  [y + nextHeight / 2, y + nextHeight],
                                  yTargets, 8)
        syncSnapGuides(widthSnap.guide, heightSnap.guide)
        return {
            width: clamp(widthSnap.value, 160, maxWidth),
            height: clamp(heightSnap.value, 120, maxHeight),
            guideX: widthSnap.guide,
            guideY: heightSnap.guide
        }
    }

    function syncSnapGuides(guideX, guideY) {
        snapGuideX = guideX
        snapGuideY = guideY
    }

    // C++ 传入的 QVariantList 在 QML 中不一定满足 Array.isArray()，但具备
    // length 与下标访问；用它区分“缺少 widgets 字段”和“显式空数组”。
    function isArrayLike(value) {
        return Array.isArray(value)
                || (value !== null && value !== undefined
                    && typeof value === "object"
                    && typeof value.length === "number")
    }

    // 默认看板在首次布局完成前创建时，用页面尺寸估算可用画布，避免回退到
    // 固定 900×620 后在小窗口里把第二个图像窗口挤出可视区域。
    function estimatedDashboardWidth() {
        return root.width > 334 ? Math.max(320, root.width - 334) : 900
    }

    function estimatedDashboardHeight() {
        return root.height > 200 ? Math.max(220, root.height - 90) : 620
    }

    function widgetIndexById(widgetId) {
        for (var i = 0; i < dashboardModel.count; ++i) {
            if (Number(dashboardModel.get(i).dashboardWidgetId) === Number(widgetId))
                return i
        }
        return -1
    }

    function enterFocusMode(widgetId) {
        if (editMode)
            return
        const index = widgetIndexById(widgetId)
        if (index < 0)
            return
        const item = dashboardModel.get(index)
        if (String(item.dashboardType || "") !== "image")
            return
        focusedImageSlot = Number(item.imageSlot)
        focusedWidgetTitle = String(item.dashboardTitle || "")
        focusedWidgetId = Number(item.dashboardWidgetId)
    }

    function exitFocusMode() {
        focusedWidgetId = -1
        focusedImageSlot = -1
        focusedWidgetTitle = ""
    }

    function nextImageSlot() {
        var slot = 0
        for (var i = 0; i < dashboardModel.count; ++i) {
            var index = Number(dashboardModel.get(i).imageSlot)
            if (dashboardModel.get(i).dashboardType === "image" && index >= slot)
                slot = index + 1
        }
        return slot
    }

    // 状态机只有一路结果图：优先显示在布局中编号最小的图像窗口。
    function primaryImageSlot() {
        var firstSlot = -1
        for (var i = 0; i < dashboardModel.count; ++i) {
            var item = dashboardModel.get(i)
            if ((item.dashboardType || item.type) !== "image")
                continue
            var slot = Number(item.imageSlot)
            if (!isFinite(slot))
                continue
            if (firstSlot < 0 || slot < firstSlot)
                firstSlot = slot
        }
        return firstSlot
    }

    function imageEngineForSlot(slot) {
        var imageSlot = Number(slot)
        // 状态机引擎在后台线程，直接给 ImageWindow 绑定会跨线程崩溃；
        // 改绑 runner 的主线程镜像属性（resultImageUrl / verdict）。
        if (stateMachineRunner && stateMachineRunner.loaded
                && imageSlot === primaryImageSlot())
            if (!(stateMachineRunner.isWindowScriptStateDriven
                  && stateMachineRunner.isWindowScriptStateDriven(imageSlot)))
                return stateMachineRunner
        // 窗口脚本引擎可能在脚本工作线程执行；QML 只能绑定主线程镜像
        return scriptMgr ? scriptMgr.viewAt(imageSlot) : null
    }

    function imageWidgetCount() {
        var count = 0
        for (var i = 0; i < dashboardModel.count; ++i) {
            if (dashboardModel.get(i).dashboardType === "image")
                ++count
        }
        return count
    }

    function normalizeImageSlots() {
        var slot = 0
        for (var i = 0; i < dashboardModel.count; ++i) {
            if (dashboardModel.get(i).dashboardType !== "image")
                continue
            if (Number(dashboardModel.get(i).imageSlot) !== slot)
                dashboardModel.setProperty(i, "imageSlot", slot)
            ++slot
        }
    }

    function syncImageWindowCount() {
        normalizeImageSlots()
        windowCount = imageWidgetCount()
        if (scriptMgr)
            scriptMgr.ensureCount(windowCount + 1)
        // 约定：索引 0..windowCount-1 是各图像窗口，索引 windowCount 是全局脚本引擎
        modifyScriptMgr(windowCount)
    }

    function appendWidget(widgetType, title, x, y, width, height, imageSlot, widgetId) {
        var assignedId = Number(widgetId || 0)
        if (assignedId > 0)
            nextWidgetId = Math.max(nextWidgetId, assignedId + 1)
        else
            assignedId = nextWidgetId++

        layoutDirty = true
        dashboardModel.append({
            dashboardWidgetId: assignedId,
            dashboardType: widgetType,
            dashboardTitle: title,
            dashboardX: Number(x),
            dashboardY: Number(y),
            dashboardWidth: Number(width),
            dashboardHeight: Number(height),
            imageSlot: Number(imageSlot || 0)
        })
    }

    function addWidget(widgetType) {
        if (!layoutEditable)
            return

        var surfaceWidth = dashboardSurface.width > 200
                ? dashboardSurface.width : estimatedDashboardWidth()
        var surfaceHeight = dashboardSurface.height > 200
                ? dashboardSurface.height : estimatedDashboardHeight()
        var width = widgetType === "image"
                ? clamp(surfaceWidth * 0.46, 220, 520)
                : clamp(surfaceWidth * 0.46, 300, 540)
        var height = widgetType === "image"
                ? clamp(surfaceHeight * 0.38, 150, 270)
                : clamp(surfaceHeight * 0.36, 170, 280)
        var columnCount = Math.max(1, Math.floor((surfaceWidth - 12) / (width + 10)))
        var slot = dashboardModel.count
        var x = 8 + (slot % columnCount) * (width + 10)
        var y = 8 + Math.floor(slot / columnCount) * (height + 10)
        x = clamp(x, 0, Math.max(0, surfaceWidth - width))
        y = clamp(y, 0, Math.max(0, surfaceHeight - height))

        var imageSlot = 0
        var title = ""
        if (widgetType === "image") {
            imageSlot = nextImageSlot()
            title = "图像窗口 " + (imageSlot + 1)
        } else if (widgetType === "table") {
            title = "运行数据"
        } else {
            title = "状态机状态"
        }
        defaultDashboardAutoFit = false
        appendWidget(widgetType, title, x, y, width, height, imageSlot)
        syncImageWindowCount()
    }

    function removeWidget(widgetId) {
        if (!layoutEditable)
            return
        var index = widgetIndexById(widgetId)
        if (index < 0)
            return
        dashboardModel.remove(index)
        layoutDirty = true
        defaultDashboardAutoFit = false
        syncImageWindowCount()
    }

    function moveWidget(widgetId, x, y) {
        if (!layoutEditable)
            return
        var index = widgetIndexById(widgetId)
        if (index < 0)
            return
        dashboardModel.setProperty(index, "dashboardX", Number(x))
        dashboardModel.setProperty(index, "dashboardY", Number(y))
        layoutDirty = true
        defaultDashboardAutoFit = false
    }

    function resizeWidget(widgetId, width, height) {
        if (!layoutEditable)
            return
        var index = widgetIndexById(widgetId)
        if (index < 0)
            return
        dashboardModel.setProperty(index, "dashboardWidth", Number(width))
        dashboardModel.setProperty(index, "dashboardHeight", Number(height))
        layoutDirty = true
        defaultDashboardAutoFit = false
    }

    function clearDashboard() {
        exitFocusMode()
        scriptEditorOpen = false
        defaultDashboardAutoFit = false
        dashboardModel.clear()
        nextWidgetId = 1
    }

    function dashboardFitsSurface(surfaceWidth, surfaceHeight) {
        for (var i = 0; i < dashboardModel.count; ++i) {
            var item = dashboardModel.get(i)
            var x = Number(item.dashboardX || 0)
            var y = Number(item.dashboardY || 0)
            var right = x + Number(item.dashboardWidth || 0)
            var bottom = y + Number(item.dashboardHeight || 0)
            if (x < -0.5 || y < -0.5
                    || right > surfaceWidth + 0.5
                    || bottom > surfaceHeight + 0.5)
                return false
        }
        return true
    }

    function fitDefaultDashboardToSurface() {
        // 只调整模型几何（不重建模型/脚本引擎），所以运行中改窗口尺寸也可以贴合。
        if (!defaultDashboardAutoFit || layoutDirty)
            return
        var surfaceWidth = dashboardSurface.width
        var surfaceHeight = dashboardSurface.height
        if (surfaceWidth <= 200 || surfaceHeight <= 200)
            return
        if (dashboardModel.count !== 2) {
            defaultDashboardAutoFit = false
            return
        }
        // 若双窗布局已经能完整放进当前画布，就尊重当前坐标/尺寸（窗口放大后不
        // 强行拉伸）；只有溢出时才自动排成一行双窗，避免小窗口裁掉窗口。
        // 贴合后保持托管状态，窗口再次缩小时仍能重新贴合。
        if (dashboardFitsSurface(surfaceWidth, surfaceHeight))
            return
        var gap = 12
        var itemWidth = Math.max(220, (surfaceWidth - gap * 3) / 2)
        var itemHeight = Math.max(150, surfaceHeight - gap * 2)
        dashboardModel.setProperty(0, "dashboardX", gap)
        dashboardModel.setProperty(0, "dashboardY", gap)
        dashboardModel.setProperty(0, "dashboardWidth", itemWidth)
        dashboardModel.setProperty(0, "dashboardHeight", itemHeight)
        dashboardModel.setProperty(1, "dashboardX", gap * 2 + itemWidth)
        dashboardModel.setProperty(1, "dashboardY", gap)
        dashboardModel.setProperty(1, "dashboardWidth", itemWidth)
        dashboardModel.setProperty(1, "dashboardHeight", itemHeight)
    }

    function createDefaultDashboard(force) {
        // 运行中禁止重建看板：会销毁脚本引擎并中断生产。
        // force 只用于启动时初始化（此时还没有生产流程，避免用户手快先点了运行
        // 导致看板永远为空）。
        if (!force && root.executionActive)
            return
        clearDashboard()
        dashboardInitialized = true
        var surfaceWidth = dashboardSurface.width > 200
                ? dashboardSurface.width : estimatedDashboardWidth()
        var surfaceHeight = dashboardSurface.height > 200
                ? dashboardSurface.height : estimatedDashboardHeight()
        // 默认双窗布局始终由画布托管：先按当前/估算尺寸摆好，真实画布或窗口
        // 尺寸变化后由 fitDefaultDashboardToSurface 兜底贴合。
        defaultDashboardAutoFit = true
        var gap = 12
        var itemWidth = Math.max(220, (surfaceWidth - gap * 3) / 2)
        // 右栏已承载运行数据/状态机状态，看板默认只有一行图像窗口
        var itemHeight = Math.max(150, surfaceHeight - gap * 2)

        appendWidget("image", "图像窗口 1", gap, gap,
                     itemWidth, itemHeight, 0)
        appendWidget("image", "图像窗口 2", gap * 2 + itemWidth, gap,
                     itemWidth, itemHeight, 1)
        // 运行数据/状态机状态已固定显示在右栏，不再进入可移动看板
        columns = 2
        windowCount = 2
        dashboardMode = "freeform"
        syncImageWindowCount()
        layoutDirty = false
    }

    function createImageGrid(count, columnCount) {
        // 运行中禁止重建看板：会销毁脚本引擎并中断生产（与 createDefaultDashboard 一致）
        if (root.executionActive)
            return
        dashboardInitialized = true
        var safeCount = clamp(Number(count || 1), 1, 16)
        var safeColumns = clamp(Number(columnCount || 2), 1, 6)
        var surfaceWidth = dashboardSurface.width > 200
                ? dashboardSurface.width : estimatedDashboardWidth()
        var surfaceHeight = dashboardSurface.height > 200
                ? dashboardSurface.height : estimatedDashboardHeight()
        var rows = Math.ceil(safeCount / safeColumns)
        var gap = 12
        var itemWidth = Math.max(160, (surfaceWidth - gap * (safeColumns + 1)) / safeColumns)
        var itemHeight = Math.max(120, (surfaceHeight - gap * (rows + 1)) / rows)

        clearDashboard()
        for (var i = 0; i < safeCount; ++i) {
            var x = gap + (i % safeColumns) * (itemWidth + gap)
            var y = gap + Math.floor(i / safeColumns) * (itemHeight + gap)
            appendWidget("image", "图像窗口 " + (i + 1), x, y,
                         itemWidth, itemHeight, i)
        }
        columns = safeColumns
        windowCount = safeCount
        dashboardMode = "freeform"
        syncImageWindowCount()
    }

    // 配方保存成功后由 MainContent 调用
    function markLayoutSaved() {
        layoutDirty = false
    }

    // 把当前检测结果导出为 CSV，便于带离设备做报表
    function resultsCsv() {
        var items = root.inspectionStore ? (root.inspectionStore.items || []) : []
        var lines = ["Index,Item,Value,Unit,Result"]
        for (var i = 0; i < items.length; ++i) {
            var item = items[i] || {}
            lines.push([
                i + 1,
                ExportUtils.csvEscape(item.name),
                ExportUtils.csvEscape(item.value),
                ExportUtils.csvEscape(item.unit),
                item.ok === true ? "OK" : "NG"
            ].join(","))
        }
        return lines.join("\n") + "\n"
    }

    function exportResults(url) {
        var path = ExportUtils.localPath(url)
        if (path === "")
            return
        if (FileConfig.writeFile(path, resultsCsv()))
            Logger.setStatus("检测结果已导出：" + path)
        else
            Logger.logError("导出检测结果失败：" + path)
    }

    function layoutConfiguration() {
        var widgets = []
        for (var i = 0; i < dashboardModel.count; ++i) {
            var item = dashboardModel.get(i)
            widgets.push({
                id: Number(item.dashboardWidgetId),
                type: item.dashboardType,
                title: item.dashboardTitle,
                x: Number(item.dashboardX),
                y: Number(item.dashboardY),
                width: Number(item.dashboardWidth),
                height: Number(item.dashboardHeight),
                imageIndex: Number(item.imageSlot)
            })
        }
        return {
            mode: dashboardMode,
            columns: columns,
            windowCount: windowCount,
            rowSpacing: rowSpacing,
            columnSpacing: columnSpacing,
            widgets: widgets
        }
    }

    function applyLayoutConfiguration(configuration) {
        dashboardInitialized = true
        editMode = false
        layoutDirty = false
        if (!configuration) {
            createDefaultDashboard()
            layoutDirty = false
            return
        }

        // 旧配方可能没有 layout.widgets 字段：维持默认双窗兼容。
        // 只有明确给出 widgets 数组（包括空数组）时才按配方原样恢复，允许 0 窗口。
        if (!isArrayLike(configuration.widgets)) {
            createDefaultDashboard()
            layoutDirty = false
            return
        }

        columns = clamp(numberOr(configuration.columns, 2), 1, 6)
        rowSpacing = numberOr(configuration.rowSpacing, 8)
        columnSpacing = numberOr(configuration.columnSpacing, 8)
        dashboardMode = configuration.mode || "freeform"

        var widgets = configuration.widgets
        clearDashboard()
        var highestId = 0
        for (var i = 0; i < widgets.length; ++i) {
            var widget = widgets[i] || {}
            // 看板只承载图像窗口；运行数据/状态机状态固定在右栏
            if (widget.type !== undefined && widget.type !== "image")
                continue
            var id = Number(widget.id || (i + 1))
            highestId = Math.max(highestId, id)
            appendWidget("image",
                         widget.title || ("图像窗口 " + (Number(widget.imageIndex || i) + 1)),
                         numberOr(widget.x, 8), numberOr(widget.y, 8),
                         Math.max(160, numberOr(widget.width, 360)),
                         Math.max(120, numberOr(widget.height, 220)),
                         numberOr(widget.imageIndex, 0), id)
        }
        nextWidgetId = highestId + 1
        syncImageWindowCount()
        layoutDirty = false
        defaultDashboardAutoFit = dashboardModel.count === 2 && !executionActive
        if (defaultDashboardAutoFit)
            Qt.callLater(root.fitDefaultDashboardToSurface)
    }

    // Setting 里的 AlgoN 可能只写了基础名：执行前统一规范为 .js 路径
    function savedWindowScriptPath(index) {
        const base = String(FileConfig.loadSetting("Algo" + index) || "").trim()
                .replace(/(?:\.js)+$/i, "")
        if (base === "")
            return ""
        return FileConfig.scriptDir() + "/" + base + ".js"
    }

    function launchSavedWindowScripts() {
        if (!scriptMgr)
            return false
        var launched = false
        for (var i = 0; i < windowCount; ++i) {
            // 由状态机状态显式驱动的窗口脚本，等进入对应状态后再逐轮启动。
            if (runnerLoaded && stateMachineRunner.isWindowScriptStateDriven
                    && stateMachineRunner.isWindowScriptStateDriven(i))
                continue
            const path = savedWindowScriptPath(i)
            var code = path === "" ? "" : FileConfig.readFile(path)
            if (code === "")
                continue
            var result = scriptMgr.runWindowScript(i, code)
            if (result === false)
                Logger.logError("图像窗口 " + (i + 1) + " 脚本启动失败")
            else
                launched = true
        }
        return launched
    }

    function finishStateDrivenWindowScript(index, ok, message, detail) {
        if (root.pendingWindowScriptIndex !== index)
            return
        const doneEvent = root.pendingWindowScriptDoneEvent
        root.pendingWindowScriptIndex = -1
        root.pendingWindowScriptDoneEvent = ""
        const scriptResult = detail && typeof detail === "object"
                ? detail : ({})
        const scriptFields = ProductionRecordFields.normalizeFields(
                    scriptResult.fields)
        const hasResultOk = Object.prototype.hasOwnProperty.call(scriptResult, "ok")
        const effectiveOk = hasResultOk ? scriptResult.ok === true : ok === true
        const errorText = String(scriptResult.error || message || "")
        if (!ok || !effectiveOk) {
            Logger.logError("图像窗口 " + (index + 1) + " 脚本执行失败："
                            + (errorText || "未知错误"))
        }
        if (!runnerLoaded || !stateMachineRunner.running)
            return
        const payload = {
            ok: effectiveOk,
            scriptOk: ok === true,
            error: errorText,
            operationMode: String(scriptResult.operationMode
                                  || root.effectiveOperationMode),
            imageOrigin: String(scriptResult.imageOrigin || "unknown"),
            originalImagePath: String(scriptResult.originalImagePath || ""),
            overlayImagePath: String(scriptResult.overlayImagePath || ""),
            verdict: String(scriptResult.verdict || ""),
            captureError: String(scriptResult.captureError || "")
        }
        if (Object.keys(scriptFields).length > 0)
            payload.fields = scriptFields
        if (!stateMachineRunner.postEvent(doneEvent, payload)) {
            Logger.logError("图像窗口脚本完成，但无法继续状态机："
                            + (stateMachineRunner.lastError || doneEvent))
        }
    }

    function launchWindowScriptForState(index, doneEvent, dryRun) {
        if (!runnerLoaded || !stateMachineRunner.running)
            return false
        if (!isFinite(index) || index < 0)
            return false
        if (!scriptMgr || index >= windowCount)
            return false
        if (root.pendingWindowScriptIndex >= 0) {
            Logger.logError("上一图像窗口脚本尚未结束，无法启动窗口 "
                            + (Number(index) + 1))
            return false
        }
        const path = savedWindowScriptPath(index)
        const code = path === "" ? "" : FileConfig.readFile(path)
        root.focusedImageSlot = Number(index)
        root.pendingWindowScriptIndex = index
        root.pendingWindowScriptDoneEvent = String(doneEvent || "inspected")
        if (code === "") {
            Qt.callLater(function() {
                root.finishStateDrivenWindowScript(
                            index, false,
                            "状态绑定的图像窗口脚本不存在", {})
            })
            return false
        }
        const launched = scriptMgr.runWindowScriptWithContext(
                    index, code, {
                        dryRun: dryRun === true,
                        operationMode: dryRun === true ? "dryRun"
                                                      : root.effectiveOperationMode
                    })
        if (launched === false) {
            Qt.callLater(function() {
                root.finishStateDrivenWindowScript(
                            index, false, "窗口脚本启动失败", {})
            })
            return false
        }
        return true
    }

    function stopWindowScripts() {
        root.pendingWindowScriptIndex = -1
        root.pendingWindowScriptDoneEvent = ""
        if (!scriptMgr)
            return
        for (var i = 0; i < windowCount; ++i)
            scriptMgr.stopWindowScript(i)
    }

    function triggerWindowScriptsForRun() {
        if (windowScriptsStartedForRun)
            return
        windowScriptsStartedForRun = true
        launchSavedWindowScripts()
    }

    function executeWindowScriptsOnly() {
        if (windowCount === 0) {
            Logger.logWarning(Language.text("运行看板没有图像窗口，未执行窗口脚本"))
            return false
        }
        if (!scriptMgr)
            return false
        if (executionController) {
            if (executionController.mode === 0)
                executionController.start()
            if (!executionController.waitForExecute(-1))
                return false
        }
        Logger.clear()
        for (var i = 0; i < windowCount; ++i) {
            if (executionController && !executionController.waitForExecute(-1))
                return false
            const path = savedWindowScriptPath(i)
            var code = path === "" ? "" : FileConfig.readFile(path)
            if (code !== "")
                scriptMgr.runWindowScript(i, code)
        }
        return true
    }

    function finishResume() {
        pausedWithoutController = false
        controlFeedback = ""
        // 默认流程回到 wait 后 runner 仍在运行；从等待态继续时补发 start
        // 开始下一周期。动作中的暂停只恢复执行控制器，不重复发事件。
        if (runnerLoaded && stateMachineRunner.currentState === "wait") {
            if (!requestRunnerStart())
                controlFeedback = stateMachineRunner.lastError
                        || Language.text("继续后未能触发下一周期")
        }
        return true
    }

    function resumeExecution() {
        if (executionController) {
            if (executionController.resumeBlocked === true) {
                controlFeedback = executionController.resumeBlockedReason
                        || Language.text("存在未确认告警，无法恢复运行")
                return false
            }
            var previousMode = executionController.mode
            executionController.requestResume()
            if (executionController.mode === previousMode
                    && executionController.mode !== 1) {
                controlFeedback = executionController.pauseReason
                        || Language.text("当前条件不允许恢复运行")
                return false
            }
            return finishResume()
        }
        if (pausedWithoutController && runnerLoaded) {
            if (!stateMachineRunner.resumeFromCurrentState()) {
                controlFeedback = stateMachineRunner.lastError
                        || Language.text("恢复当前状态失败")
                return false
            }
            windowScriptsStartedForRun = true
            return finishResume()
        }
        return false
    }

    function startOrResume() {
        if (!startAvailable) {
            controlFeedback = executeUnavailableReason
            if (!runnerLoaded && windowCount === 0)
                Logger.logWarning(Language.text("运行看板没有图像窗口，未执行窗口脚本"))
            return false
        }
        if (runnerFaulted) {
            controlFeedback = ""
            faultResetPopup.open()
            return false
        }
        if (alertGuardActive) {
            controlFeedback = ""
            alertResetPopup.open()
            return false
        }
        return launchRun()
    }

    // 操作员在弹窗里确认故障原因已排除后：解除状态机 fault 锁存，再从初始状态重新启动。
    // 与急停复位分开：复位急停只解除急停锁存，不会越过故障确认。
    function confirmFaultResetAndStart() {
        faultResetPopup.close()
        if (!runnerFaulted)
            return launchRun()
        var acknowledged = false
        if (stateMachineRunner
                && typeof stateMachineRunner.acknowledgeFault === "function")
            acknowledged = stateMachineRunner.acknowledgeFault() === true
        if (!acknowledged) {
            controlFeedback = Language.text("当前用户无权确认故障")
            return false
        }
        if (stateMachineRunner
                && typeof stateMachineRunner.resetToInitialState === "function")
            stateMachineRunner.resetToInitialState()
        Logger.append(Language.text("操作员确认状态机故障，故障锁存已解除，重新启动流程"))
        controlFeedback = ""
        return launchRun()
    }

    function launchRun() {
        if (!startAvailable) {
            controlFeedback = executeUnavailableReason
            return false
        }
        if (alertGuardActive) {
            controlFeedback = ""
            alertResetPopup.open()
            return false
        }
        controlFeedback = ""
        if (executionPaused)
            return resumeExecution()
        if (runnerLoaded) {
            if (!requestRunnerStart()) {
                controlFeedback = stateMachineRunner.lastError
                        || Language.text("流程启动失败")
                Logger.logError("流程启动失败：" + controlFeedback)
                return false
            }
            if (!windowScriptsStartedForRun)
                triggerWindowScriptsForRun()
            Logger.append("状态机流程已启动，当前状态："
                          + stateMachineRunner.currentStateTitle
                          + "。只有状态进入动作、迁移事件或已启用的阵列表才会驱动相机和电机。")
            return true
        }
        return executeWindowScriptsOnly()
    }

    // 与状态机页“恢复前确认告警”一致：操作员确认后清空告警与恢复守卫，
    // 再根据当前是否暂停继续恢复或启动流程。
    function confirmAlertResetAndContinue() {
        alertResetPopup.close()
        Logger.clearAlerts()
        if (executionController
                && typeof executionController.clearResumeGuard === "function")
            executionController.clearResumeGuard()
        controlFeedback = ""
        if (executionPaused)
            return resumeExecution()
        return launchRun()
    }

    // 保留旧入口，F5/主启动按钮统一走“暂停恢复优先”的语义。
    function executeAll() {
        return startOrResume()
    }

    function pauseExecution() {
        if (emergencyStopLatched || executionPaused)
            return false
        controlFeedback = ""
        if (executionController && executionController.mode !== 0) {
            executionController.requestPause(Language.text("操作员停止"))
            controlFeedback = Language.text("已暂停，按「继续」恢复当前状态")
            return true
        }
        // 测试或嵌入式场景可能没有 ExecutionController；此时只能停 runner，
        // 保留 currentState，下一次继续走 resumeFromCurrentState。
        if (runnerRunning && stateMachineRunner) {
            pausedWithoutController = true
            stateMachineRunner.stop()
            controlFeedback = Language.text("已暂停，按「继续」恢复当前状态")
            return true
        }
        return false
    }

    function triggerEmergencyStop() {
        emergencyLatched = true
        pausedWithoutController = false
        controlFeedback = Language.text("急停已触发，运动与流程已停止并锁存")
        // 急停是操作员主动触发的安全事件，由急停锁存本身阻止重启；
        // 记入运行日志但不累计为未确认告警，避免复位后又被告警守卫拦截。
        Logger.append("急停已触发：运动、状态机与图像窗口脚本已停止并锁存")
        Logger.setStatus(controlFeedback)
        if (motionManager)
            motionManager.stopAll()
        if (stateMachineRunner) {
            if (typeof stateMachineRunner.resetToInitialState === "function")
                stateMachineRunner.resetToInitialState()
            else
                stateMachineRunner.stop()
        }
        if (executionController) {
            if (typeof executionController.latchEmergencyStop === "function")
                executionController.latchEmergencyStop()
            else if (typeof executionController.stop === "function")
                executionController.stop()
        }
        stopWindowScripts()
        windowScriptsStartedForRun = false
        return true
    }

    function resetEmergencyStop() {
        if (!emergencyStopLatched)
            return false
        if (executionController
                && typeof executionController.clearEmergencyStop === "function")
            executionController.clearEmergencyStop()
        emergencyLatched = false
        controlFeedback = runnerFaulted
                ? Language.text("急停锁存已解除；状态机故障未复位，点击「启动」确认后重新启动")
                : Language.text("急停锁存已解除")
        Logger.append("操作员确认安全，软件急停锁存已解除")
        return true
    }

    function stopAll() {
        controlFeedback = ""
        pausedWithoutController = false
        if (motionManager)
            motionManager.stopAll()
        if (stateMachineRunner) {
            if (typeof stateMachineRunner.resetToInitialState === "function")
                stateMachineRunner.resetToInitialState()
            else
                stateMachineRunner.stop()
        }
        if (executionController)
            executionController.stop()
        stopWindowScripts()
        windowScriptsStartedForRun = false
    }

    Connections {
        target: root.stateMachineRunner
        function onRunningChanged() {
            if (root.stateMachineRunner.running && root.editMode)
                root.editMode = false
        }
        function onWindowScriptRequested(index, doneEvent, dryRun) {
            root.launchWindowScriptForState(index, doneEvent, dryRun)
        }
    }

    Connections {
        target: root.scriptMgr

        function onWindowScriptFinished(index, ok, result, error,
                                        verdict, resultImageUrl) {
            if (root.pendingWindowScriptIndex === index)
                root.finishStateDrivenWindowScript(index, ok, error, result)
        }
    }

    Connections {
        target: root.productionStore
        // 队列清空后重置"已忽略"，下次积压重新提示
        function onPendingCountChanged() {
            if (!root.productionStore)
                return
            if ((root.productionStore.pendingCount || 0) === 0)
                root.storeAlertDismissed = false
        }
    }

    Connections {
        target: root.ioRouter

        function onPollFailed(connection, error) {
            root.ioAlertDismissed = false
        }

        function onStopRequested() {
            root.triggerEmergencyStop()
        }
    }

    Connections {
        target: root.executionController

        function onEmergencyStopActiveChanged() {
            if (root.executionController
                    && root.executionController.emergencyStopActive === true
                    && !root.emergencyLatched)
                root.triggerEmergencyStop()
        }
    }

    FileDialog {
        id: exportResultsDialog
        title: Language.text("导出检测结果")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "csv"
        nameFilters: [Language.text("CSV 文件") + " (*.csv)"]
        onAccepted: root.exportResults(selectedFile)
    }

    Menu {
        id: addWidgetMenu
        width: 190
        x: Math.max(8, root.width - 460)
        y: 52
        padding: 4

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.controlRadius
            border.width: 1
            border.color: Theme.borderStrong
        }

        FluentMenuItem {
            text: Language.text("图像窗口")
            iconName: "camera"
            onTriggered: root.addWidget("image")
        }
    }

    ProductionFieldsDialog {
        id: productionFieldsDialog
        globalVariableManager: root.globalVariableManager
    }

    // 告警详情放在轻量浮层中，状态胶囊常驻页头；提示出现或消失都不改变
    // 页面 ColumnLayout 的高度，因此图像画布不会上下跳动。
    Popup {
        id: runAlertPopup

        FluentPopupTransition {
            id: runAlertPopupTransition
            target: runAlertPopup
            riseDistance: 8
        }
        enter: runAlertPopupTransition.enterTransition
        exit: runAlertPopupTransition.exitTransition

        objectName: "runAlertPopup"
        parent: root
        width: Math.min(460, Math.max(280, root.width - 32))
        x: Math.max(8, root.width - width - 16)
        y: 52
        padding: 10
        modal: false
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }

        contentItem: ColumnLayout {
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: Language.text("运行提醒")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSubtitle
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                FluentButton {
                    compact: true
                    kind: "subtle"
                    iconName: "close"
                    Accessible.name: Language.text("关闭")
                    onClicked: runAlertPopup.close()
                }
            }

            FluentInfoBar {
                objectName: "ioAlertDetails"
                Layout.fillWidth: true
                visible: root.ioAlertVisible
                severity: "error"
                title: Language.text("IO 映射已失效")
                message: root.ioRouter ? root.ioRouter.lastPollError : ""
                onClosed: root.ioAlertDismissed = true
            }

            FluentInfoBar {
                objectName: "layoutAlertDetails"
                Layout.fillWidth: true
                visible: root.layoutAlertActive
                severity: "warning"
                title: Language.text("运行布局未保存")
                message: Language.text("布局改动只在内存中；到「配方」页用「保存当前状态」写入配方，否则重启后丢失。")
                onClosed: root.layoutAlertDismissed = true
            }

            FluentInfoBar {
                objectName: "storeAlertDetails"
                Layout.fillWidth: true
                visible: root.storeAlertVisible
                severity: "warning"
                title: Language.text("生产数据未写入数据库")
                message: Language.text("数据库未连接，待写入 ")
                         + (root.productionStore ? root.productionStore.pendingCount : 0)
                         + Language.text(" 条；退出应用将丢失。")
                onClosed: root.storeAlertDismissed = true
            }
        }
    }

    Popup {
        id: captureJobsPopup

        FluentPopupTransition {
            id: captureJobsPopupTransition
            target: captureJobsPopup
            riseDistance: 8
        }
        enter: captureJobsPopupTransition.enterTransition
        exit: captureJobsPopupTransition.exitTransition

        objectName: "captureJobsPopup"
        anchors.centerIn: Overlay.overlay
        width: Math.min(380, Math.max(320, root.width - 32))
        height: Math.min(500, Math.max(360, root.height - 48))
        padding: 0
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        background: Rectangle {
            color: "transparent"
        }

        contentItem: CaptureJobPanel {
            objectName: "runCaptureJobPanel"
            coordinator: root.captureJobCoordinator
            showCloseButton: true
            onCloseRequested: captureJobsPopup.close()
        }
    }

    Popup {
        id: stationStatusPopup
        objectName: "stationStatusPopup"
        anchors.centerIn: Overlay.overlay
        width: Math.min(620, Math.max(340, root.width - 28))
        height: Math.min(500, Math.max(320, root.height - 36))
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape
        padding: 16

        FluentPopupTransition {
            target: stationStatusPopup
            riseDistance: 8
        }

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }

        contentItem: ColumnLayout {
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: Language.text("工位状态")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                FluentTag {
                    text: root.stationStartReady
                          ? Language.text("可开工") : Language.text("禁止开工")
                    tone: root.stationStartReady ? "success" : "danger"
                }
            }

            ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                ScrollBar.vertical: FluentScrollBar { }

                ColumnLayout {
                    width: Math.max(0, parent.width - 10)
                    spacing: 10

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: readinessHeader.implicitHeight + 16
                        radius: Theme.controlRadius
                        color: Theme.surfaceAlt

                        RowLayout {
                            id: readinessHeader
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 8

                            Label {
                                Layout.fillWidth: true
                                text: Language.text("开工检查")
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSubtitle
                                font.weight: Font.DemiBold
                            }
                            Label {
                                text: String(root.readinessChecks.length)
                                      + " " + Language.text("项")
                                color: Theme.textMuted
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontCaption
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: root.readinessChecks.length === 0
                        text: root.runnerLoaded
                              ? Language.text("当前没有开工阻塞项")
                              : Language.text("当前未加载状态机，仅运行图像窗口脚本")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.Wrap
                    }

                    Repeater {
                        model: root.readinessChecks

                        Rectangle {
                            id: readinessRow
                            required property var modelData

                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.max(42, readinessText.implicitHeight + 14)
                            radius: Theme.controlRadius
                            color: Theme.panel
                            border.width: 1
                            border.color: readinessRow.modelData.status === "fail"
                                          ? Theme.warning : Theme.lineSoft

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 8

                                FluentStateMark {
                                    Layout.alignment: Qt.AlignTop
                                    Layout.topMargin: 3
                                    status: root.readinessMark(
                                                readinessRow.modelData.status)
                                    size: 8
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    Label {
                                        Layout.fillWidth: true
                                        text: String(readinessRow.modelData.title
                                                     || readinessRow.modelData.label || "")
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontBody
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                    }
                                    Label {
                                        id: readinessText
                                        Layout.fillWidth: true
                                        text: String(readinessRow.modelData.reason || "")
                                              + (String(readinessRow.modelData.action || "") !== ""
                                                 ? " · " + String(readinessRow.modelData.action || "")
                                                 : "")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                    }
                                }
                                FluentTag {
                                    Layout.alignment: Qt.AlignTop
                                    text: root.readinessStatusText(
                                              readinessRow.modelData.status)
                                    tone: root.readinessTone(
                                              readinessRow.modelData.status)
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.lineSoft
                    }

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("PLC 工位握手")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSubtitle
                        font.weight: Font.DemiBold
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: 12
                        rowSpacing: 5

                        Label {
                            text: Language.text("当前状态")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                        Label {
                            Layout.fillWidth: true
                            text: root.stationHandshake
                                  ? Language.status(root.handshakeStateText) : "—"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamilyMono
                            horizontalAlignment: Text.AlignRight
                        }
                        Label { text: Language.text("活动工件"); color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                        Label {
                            Layout.fillWidth: true
                            text: root.stationHandshake
                                  ? String(root.stationHandshake.pendingWorkpieceId || "—") : "—"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamilyMono
                            horizontalAlignment: Text.AlignRight
                            elide: Text.ElideMiddle
                        }
                        Label { text: Language.text("重复触发"); color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                        Label {
                            text: root.stationHandshake
                                  ? String(root.stationHandshake.duplicateCount || 0) : "0"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamilyMono
                        }
                        Label { text: Language.text("握手故障"); color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                        Label {
                            Layout.fillWidth: true
                            text: root.stationHandshake
                                  && String(root.stationHandshake.faultMessage || "") !== ""
                                  ? String(root.stationHandshake.faultMessage) : "—"
                            color: root.stationHandshake
                                   && root.stationHandshake.faultMessage !== ""
                                   ? Theme.danger : Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            horizontalAlignment: Text.AlignRight
                            wrapMode: Text.Wrap
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.lineSoft
                    }

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("采集时序")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSubtitle
                        font.weight: Font.DemiBold
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: 4
                        columnSpacing: 14
                        rowSpacing: 4

                        Label { text: Language.text("请求"); color: Theme.textMuted }
                        Label { text: String(Number(root.acquisitionTotals.requested || 0)); color: Theme.textPrimary; font.family: Theme.fontFamilyMono }
                        Label { text: Language.text("有效帧"); color: Theme.textMuted }
                        Label { text: String(root.acquisitionValid); color: Theme.success; font.family: Theme.fontFamilyMono }
                        Label { text: Language.text("超时"); color: Theme.textMuted }
                        Label { text: String(Number(root.acquisitionTotals.timeout || 0)); color: Theme.warning; font.family: Theme.fontFamilyMono }
                        Label { text: Language.text("丢帧"); color: Theme.textMuted }
                        Label { text: String(root.acquisitionDropped); color: Theme.warning; font.family: Theme.fontFamilyMono }
                    }
                    Repeater {
                        model: root.acquisitionSnapshot.cameras || []

                        Rectangle {
                            id: acquisitionRow
                            required property var modelData

                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            radius: Theme.controlRadius
                            color: Theme.surfaceAlt

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 8

                                Label {
                                    Layout.fillWidth: true
                                    text: String(acquisitionRow.modelData.name || "")
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamilyMono
                                    elide: Text.ElideMiddle
                                }
                                Label {
                                    text: String(acquisitionRow.modelData.recoveryState || "")
                                          + " · " + String(acquisitionRow.modelData.valid || 0)
                                          + "/" + String(acquisitionRow.modelData.requested || 0)
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontCaption
                                }
                            }
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Label {
                    Layout.fillWidth: true
                    text: Language.text("检查结果随设备状态实时更新")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
                FluentButton {
                    compact: true
                    kind: "primary"
                    label: Language.text("关闭")
                    onClicked: stationStatusPopup.close()
                }
            }
        }
    }

    Popup {
        id: emergencyResetPopup

        FluentPopupTransition {
            id: emergencyResetPopupTransition
            target: emergencyResetPopup
            riseDistance: 8
        }
        enter: emergencyResetPopupTransition.enterTransition
        exit: emergencyResetPopupTransition.exitTransition

        objectName: "emergencyResetPopup"
        anchors.centerIn: Overlay.overlay
        width: Math.min(420, Math.max(300, root.width - 32))
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape
        padding: 18

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.danger
        }

        contentItem: ColumnLayout {
            spacing: 12

            Label {
                Layout.fillWidth: true
                text: Language.text("解除急停锁存？")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
            }

            Label {
                Layout.fillWidth: true
                text: Language.text("请确认设备内无人、无干涉，安全回路已恢复后再复位软件急停。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                wrapMode: Text.WordWrap
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }

                FluentButton {
                    compact: true
                    label: Language.text("取消")
                    onClicked: emergencyResetPopup.close()
                }

                FluentButton {
                    objectName: "confirmEmergencyResetButton"
                    compact: true
                    kind: "primary"
                    label: Language.text("确认复位")
                    onClicked: {
                        emergencyResetPopup.close()
                        root.resetEmergencyStop()
                    }
                }
            }
        }
    }

    Popup {
        id: faultResetPopup

        FluentPopupTransition {
            id: faultResetPopupTransition
            target: faultResetPopup
            riseDistance: 8
        }
        enter: faultResetPopupTransition.enterTransition
        exit: faultResetPopupTransition.exitTransition

        objectName: "faultResetPopup"
        anchors.centerIn: Overlay.overlay
        width: Math.min(460, Math.max(300, root.width - 32))
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape
        padding: 18

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }

        contentItem: ColumnLayout {
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "warning"
                    tone: "warning"
                    size: 36
                    Layout.alignment: Qt.AlignVCenter
                }

                Label {
                    Layout.fillWidth: true
                    text: Language.text("确认状态机故障")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
            }

            Label {
                Layout.fillWidth: true
                text: Language.text("状态机因上一次动作失败而锁存。请确认故障原因已排除；确认后将解除故障锁存，并从初始状态重新启动流程。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WordWrap
            }

            Rectangle {
                objectName: "faultResetReasonBox"
                Layout.fillWidth: true
                visible: root.runnerFaultMessage !== ""
                Layout.preferredHeight: Math.min(
                    Math.max(faultResetReasonScroll.contentHeight + 2, 30), 78)
                clip: true
                radius: Theme.controlRadius
                color: Theme.dangerSoft
                border.color: Theme.border
                border.width: 1

                ScrollView {
                    id: faultResetReasonScroll
                    objectName: "faultResetReasonScroll"
                    anchors.fill: parent
                    anchors.margins: 1
                    clip: true
                    contentWidth: availableWidth
                    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                    ScrollBar.vertical: FluentScrollBar {
                        objectName: "faultResetReasonScrollBar"
                    }

                    Text {
                        objectName: "faultResetReasonText"
                        width: faultResetReasonScroll.availableWidth
                        text: root.runnerFaultMessage
                        color: Theme.danger
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontCaption
                        lineHeight: 16
                        lineHeightMode: Text.FixedHeight
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        textFormat: Text.PlainText
                        leftPadding: 10
                        rightPadding: 10
                        topPadding: 6
                        bottomPadding: 6
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }

                FluentButton {
                    objectName: "cancelFaultResetButton"
                    compact: true
                    label: Language.text("取消")
                    onClicked: faultResetPopup.close()
                }

                FluentButton {
                    objectName: "confirmFaultResetButton"
                    compact: true
                    kind: "primary"
                    label: Language.text("确认并启动")
                    onClicked: root.confirmFaultResetAndStart()
                }
            }
        }
    }

    Popup {
        id: alertResetPopup

        FluentPopupTransition {
            id: alertResetPopupTransition
            target: alertResetPopup
            riseDistance: 8
        }
        enter: alertResetPopupTransition.enterTransition
        exit: alertResetPopupTransition.exitTransition

        objectName: "alertResetPopup"
        anchors.centerIn: Overlay.overlay
        width: Math.min(460, Math.max(300, root.width - 32))
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape
        padding: 18

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }

        contentItem: ColumnLayout {
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "warning"
                    tone: "warning"
                    size: 36
                    Layout.alignment: Qt.AlignVCenter
                }

                Label {
                    Layout.fillWidth: true
                    text: Language.text("确认运行告警")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
            }

            Label {
                Layout.fillWidth: true
                text: Language.text("本轮运行存在未确认的告警。请确认异常已处理；确认后将清空告警并继续执行。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WordWrap
            }

            Label {
                Layout.fillWidth: true
                text: Language.text("存在未处理的告警，确认后才能恢复执行：")
                      + " " + Language.text("错误") + " " + Logger.errorCount
                      + "  ·  " + Language.text("警告") + " " + Logger.warningCount
                color: Theme.warning
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.WordWrap
            }

            Rectangle {
                objectName: "alertResetLastErrorBox"
                Layout.fillWidth: true
                visible: Logger.lastErrorMessage !== ""
                Layout.preferredHeight: Math.min(
                    Math.max(alertResetLastErrorScroll.contentHeight + 2, 30), 78)
                clip: true
                radius: Theme.controlRadius
                color: Theme.dangerSoft
                border.color: Theme.border
                border.width: 1

                ScrollView {
                    id: alertResetLastErrorScroll
                    objectName: "alertResetLastErrorScroll"
                    anchors.fill: parent
                    anchors.margins: 1
                    clip: true
                    contentWidth: availableWidth
                    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                    ScrollBar.vertical: FluentScrollBar {}

                    Text {
                        objectName: "alertResetLastErrorText"
                        width: alertResetLastErrorScroll.availableWidth
                        text: Logger.lastErrorMessage
                        color: Theme.danger
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontCaption
                        lineHeight: 16
                        lineHeightMode: Text.FixedHeight
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        textFormat: Text.PlainText
                        leftPadding: 10
                        rightPadding: 10
                        topPadding: 6
                        bottomPadding: 6
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }

                FluentButton {
                    objectName: "cancelAlertResetButton"
                    compact: true
                    label: Language.text("取消")
                    onClicked: alertResetPopup.close()
                }

                FluentButton {
                    objectName: "confirmAlertResetButton"
                    compact: true
                    kind: "primary"
                    label: Language.text("确认并继续")
                    onClicked: root.confirmAlertResetAndContinue()
                }
            }
        }
    }

    ColumnLayout {
        id: runWorkspace
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        anchors.topMargin: 10
        anchors.bottomMargin: 12
        spacing: 10
        visible: !root.focusMode

        FluentPageHeader {
            compact: true
            iconName: "run"
            badgeTone: root.emergencyStopLatched ? "danger"
                       : root.executionPaused ? "warning"
                         : root.executionActive ? "success" : "accent"
            title: Language.text("运行看板")
            section: Language.text("工作台")
            subtitle: root.editMode
                      ? Language.text("编辑布局")
                      : (root.recipeName !== "" ? root.recipeName + " · " : "")
                        + Language.text("生产视图")
            titleStatusComponent: Component {
                FluentStatusPill {
                    objectName: "runAlertPill"
                    visible: root.activeRunAlertCount > 0
                    status: root.runAlertStatus
                    text: root.runAlertSummary

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: runAlertPopup.open()
                        ToolTip.visible: containsMouse
                        ToolTip.delay: 450
                        ToolTip.text: Language.text("查看运行提醒")
                    }
                }
            }

            HeaderButton {
                objectName: "captureJobsButton"
                label: Language.english ? "Capture jobs" : "采集作业"
                iconName: "camera"
                onClicked: captureJobsPopup.open()
                ToolTip.visible: hovered
                ToolTip.delay: 500
                ToolTip.text: Language.english
                              ? "Inspect multi-view capture jobs and evidence"
                              : "查看多视角采集作业与证据"
            }

            HeaderButton {
                label: Language.text("导出结果")
                iconName: "export"
                available: root.inspectionCount > 0
                onClicked: exportResultsDialog.open()
            }

            HeaderButton {
                label: root.editMode ? Language.text("完成") : Language.text("编辑")
                ToolTip.visible: hovered
                ToolTip.delay: 600
                ToolTip.text: "Ctrl+Shift+E"
                iconName: root.editMode ? "check" : "edit"
                primary: root.editMode
                available: root.layoutEditable
                onClicked: root.editMode = !root.editMode
            }

            HeaderButton {
                label: Language.text("添加")
                iconName: "plus"
                visible: root.editMode
                available: root.layoutEditable
                onClicked: addWidgetMenu.open()
            }

            HeaderButton {
                label: Language.text("重置")
                iconName: "refresh"
                visible: root.editMode
                available: root.layoutEditable
                onClicked: {
                    if (!root.layoutEditable)
                        return
                    root.createDefaultDashboard()
                }
            }
        }

        FluentStatStrip {
            objectName: "runMetricStrip"
            Layout.fillWidth: true
            cellHeight: 56
            visible: !root.editMode
            model: [
                {
                    label: Language.text("已检"),
                    value: String(root.aggregateCount)
                },
                {
                    label: Language.text("OK"),
                    value: String(root.aggregateOk),
                    tone: "success"
                },
                {
                    label: Language.text("NG"),
                    value: String(root.aggregateNg),
                    tone: root.aggregateNg > 0 ? "danger" : "data"
                },
                {
                    label: Language.text("通过率"),
                    value: root.passRate >= 0 ? root.passRate + "%" : "—"
                },
                {
                    label: Language.text("周期"),
                    value: root.stateMachineRunner
                           ? String(root.stateMachineRunner.cycleCount || 0) : "0"
                }
            ]
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                spacing: 8

                Rectangle {
                    id: dashboardSurface
                    objectName: "dashboardSurface"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: Theme.cardRadius
                    color: root.editMode ? Theme.surface : "transparent"
                    border.width: root.editMode ? 1 : 0
                    border.color: Theme.accent
                    clip: true
                    onWidthChanged: root.fitDefaultDashboardToSurface()
                    onHeightChanged: root.fitDefaultDashboardToSurface()

                    Repeater {
                        model: dashboardModel

                        RunDashboardWidget {
                            id: dashboardWidget
                            required property int dashboardWidgetId
                            required property string dashboardType
                            required property string dashboardTitle
                            required property real dashboardX
                            required property real dashboardY
                            required property real dashboardWidth
                            required property real dashboardHeight
                            required property int imageSlot

                            objectName: "dashboardWidget_" + dashboardWidgetId
                            x: dashboardX
                            y: dashboardY
                            width: dashboardWidth
                            height: dashboardHeight
                            widgetId: dashboardWidgetId
                            widgetType: dashboardType
                            widgetTitle: dashboardTitle
                            editMode: root.editMode
                            imageIndex: imageSlot
                            imageEngine: root.imageEngineForSlot(imageSlot)
                            dataSource: root.stateMachineRunner
                            resultStore: root.inspectionStore
                            cameraManager: root.cameraManager
                            scriptManager: root.scriptMgr
                            opacity: 1
                            transform: Translate { id: dashboardWidgetLift; y: 0 }

                            Component.onCompleted: {
                                if (!Theme.motionEnabled)
                                    return
                                dashboardWidget.opacity = 0
                                dashboardWidgetLift.y = 4
                                dashboardWidgetEnter.start()
                            }

                            ParallelAnimation {
                                id: dashboardWidgetEnter

                                NumberAnimation {
                                    target: dashboardWidget
                                    property: "opacity"
                                    from: 0
                                    to: 1
                                    duration: Theme.motionNormal
                                    easing.type: Theme.easingEnter
                                }
                                NumberAnimation {
                                    target: dashboardWidgetLift
                                    property: "y"
                                    from: 4
                                    to: 0
                                    duration: Theme.motionNormal
                                    easing.type: Theme.easingEnter
                                }
                            }

                            Connections {
                                target: Theme
                                function onMotionEnabledChanged() {
                                    if (!Theme.motionEnabled) {
                                        dashboardWidgetEnter.stop()
                                        dashboardWidget.opacity = 1
                                        dashboardWidgetLift.y = 0
                                    }
                                }
                            }

                            onMoveRequested: function(x, y) {
                                root.moveWidget(dashboardWidgetId, x, y)
                            }
                            onResizeRequested: function(width, height) {
                                root.resizeWidget(dashboardWidgetId, width, height)
                            }
                            snapPosition: function(id, x, y, width, height) {
                                return root.snapWidgetPosition(id, x, y, width, height)
                            }
                            snapSize: function(id, x, y, width, height) {
                                return root.snapWidgetResize(id, x, y, width, height)
                            }
                            onGeometryInteractionFinished: root.clearSnapGuides()
                            onRemoveRequested: root.removeWidget(dashboardWidgetId)
                            onFocusRequested: root.enterFocusMode(dashboardWidgetId)
                            onEditorVisibilityChanged: function(open) {
                                root.scriptEditorOpen = open
                            }
                        }
                    }

                    // 吸附参考线只存在于看板表面坐标系中，不参与布局计算。
                    Rectangle {
                        objectName: "snapGuideVertical"
                        x: root.snapGuideX
                        y: 0
                        width: 1
                        height: parent.height
                        visible: root.editMode && root.snapGuideX >= 0
                        color: Theme.accent
                        opacity: 0.9
                        z: 200
                        antialiasing: true
                    }

                    Rectangle {
                        objectName: "snapGuideHorizontal"
                        x: 0
                        y: root.snapGuideY
                        width: parent.width
                        height: 1
                        visible: root.editMode && root.snapGuideY >= 0
                        color: Theme.accent
                        opacity: 0.9
                        z: 200
                        antialiasing: true
                    }

                    FluentEmptyState {
                        objectName: "dashboardEmptyState"
                        anchors.centerIn: parent
                        visible: dashboardModel.count === 0
                        iconName: "camera"
                        title: Language.text("暂无运行组件")
                        description: root.layoutEditable
                                     ? Language.text("点击「编辑」添加图像窗口，或先在状态机页加载流程")
                                     : Language.text("当前配方没有图像窗口，请联系工程师配置布局")
                        actionText: root.layoutEditable && !root.editMode
                                    ? Language.text("编辑布局") : ""
                        onActionTriggered: root.editMode = true
                    }
                }
            }

            ColumnLayout {
                Layout.preferredWidth: 300
                Layout.maximumWidth: 300
                Layout.fillWidth: false
                Layout.fillHeight: true
                spacing: 8

                Rectangle {
                    id: runControlPanel
                    objectName: "runControlPanel"
                    Layout.fillWidth: true
                    implicitHeight: runControlContent.implicitHeight + 21
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border
                    clip: true

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: 2
                        color: Theme.accent
                    }

                    ColumnLayout {
                        id: runControlContent
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        anchors.topMargin: 11
                        anchors.bottomMargin: 10
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("运行控制")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontMicro
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.9
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.lineSoft
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 38

                            FluentButton {
                                objectName: "runStartButton"
                                anchors.fill: parent
                                label: root.startButtonLabel
                                iconName: "run"
                                kind: "primary"
                                available: root.startAvailable
                                onClicked: root.startOrResume()
                                Accessible.description: root.executeActionHint
                                ToolTip.visible: hovered
                                ToolTip.delay: 600
                                ToolTip.text: root.executeActionHint
                            }

                            // 禁用按钮在部分平台不接收 hover；由同级代理层保证原因提示可见。
                            MouseArea {
                                objectName: "runStartUnavailableOverlay"
                                anchors.fill: parent
                                visible: root.executeUnavailableReason !== ""
                                hoverEnabled: true
                                ToolTip.visible: containsMouse
                                ToolTip.delay: 300
                                ToolTip.text: root.executeUnavailableReason
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 30
                            spacing: 6

                            FluentButton {
                                objectName: "pauseStopButton"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                compact: true
                                label: Language.text("停止")
                                iconName: "stop"
                                kind: "secondary"
                                available: root.pauseStopAvailable
                                onClicked: root.pauseExecution()
                                ToolTip.visible: hovered
                                ToolTip.delay: 450
                                ToolTip.text: Language.text("暂停并保留当前状态，按「继续」恢复")
                            }

                            FluentButton {
                                objectName: "emergencyStopButton"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                compact: true
                                label: root.emergencyStopLatched
                                       ? Language.text("复位急停") : Language.text("急停")
                                iconName: root.emergencyStopLatched ? "refresh" : ""
                                kind: root.emergencyStopLatched ? "secondary" : "danger"
                                available: true
                                onClicked: {
                                    if (root.emergencyStopLatched)
                                        emergencyResetPopup.open()
                                    else
                                        root.triggerEmergencyStop()
                                }
                                ToolTip.visible: hovered
                                ToolTip.delay: 450
                                ToolTip.text: Language.text("立即停止并锁存，确认安全后再复位")
                            }
                        }

                        Rectangle {
                            objectName: "runStationStatus"
                            Layout.fillWidth: true
                            readonly property bool available: root.stationReadiness !== null
                                                              || root.stationHandshake !== null
                                                              || root.acquisitionDiagnostics !== null
                            visible: available
                            Layout.preferredHeight: available ? 58 : 0
                            radius: Theme.controlRadius
                            color: Theme.surfaceAlt
                            border.width: 1
                            border.color: root.runnerLoaded && !root.stationStartReady
                                          ? Theme.warning : Theme.lineSoft

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 5
                                anchors.topMargin: 6
                                anchors.bottomMargin: 5
                                spacing: 4

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    FluentStateMark {
                                        Layout.alignment: Qt.AlignVCenter
                                        status: root.readinessMarkStatus
                                        size: 8
                                    }
                                    Label {
                                        text: Language.text("开工检查")
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.DemiBold
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        text: root.readinessSummaryText
                                        color: root.runnerLoaded && !root.stationStartReady
                                               ? Theme.warning : Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                        elide: Text.ElideRight
                                    }
                                    FluentTag {
                                        objectName: "runOperationModeTag"
                                        text: root.operationModeLabel
                                        tone: root.effectiveOperationMode === "debug"
                                              ? "warning"
                                              : root.effectiveOperationMode === "dryRun"
                                                ? "accent" : "neutral"
                                    }
                                    FluentTag {
                                        objectName: "runImageOriginTag"
                                        text: root.lastImageOriginLabel
                                        mono: true
                                        tone: String(root.stateMachineRunner
                                                     ? root.stateMachineRunner.lastImageOrigin : "")
                                              === "unknown"
                                              ? "danger" : "neutral"
                                    }
                                    FluentButton {
                                        objectName: "runOperationModeButton"
                                        compact: true
                                        kind: "subtle"
                                        available: root.stateMachineRunner !== null
                                                   && !root.executionActive
                                                   && root.stateMachineRunner.dryRun !== true
                                        label: root.effectiveOperationMode === "debug"
                                               ? Language.text("生产模式")
                                               : Language.text("调试模式")
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 450
                                        ToolTip.text: root.effectiveOperationMode === "debug"
                                                      ? Language.text("切回生产模式，禁止样图回退")
                                                      : Language.text("调试模式允许样图回退，结果不写入生产统计")
                                        onClicked: {
                                            root.stateMachineRunner.operationMode =
                                                    root.effectiveOperationMode === "debug"
                                                    ? "production" : "debug"
                                        }
                                    }
                                    FluentTag {
                                        visible: root.stationHandshake !== null
                                        text: Language.status(root.handshakeStateText)
                                        tone: root.handshakeTone
                                    }
                                    FluentButton {
                                        objectName: "runStationStatusDetailsButton"
                                        compact: true
                                        kind: "subtle"
                                        label: Language.text("详情")
                                        onClicked: stationStatusPopup.open()
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 14
                                    spacing: 12

                                    Label {
                                        text: Language.text("待确认") + " "
                                              + root.handshakePending
                                        color: root.handshakePending > 0
                                               ? Theme.warning : Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontMicro
                                    }
                                    Label {
                                        text: Language.text("有效帧") + " "
                                              + root.acquisitionValid
                                              + "  ·  " + Language.text("丢帧") + " "
                                              + root.acquisitionDropped
                                        color: root.acquisitionDropped > 0
                                               ? Theme.warning : Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontMicro
                                    }
                                    Item { Layout.fillWidth: true }
                                    Label {
                                        text: root.stationHandshake
                                              && root.stationHandshake.plcConnected === true
                                              ? "PLC ONLINE" : "PLC LOCAL"
                                        color: root.stationHandshake
                                               && root.stationHandshake.plcConnected === true
                                               ? Theme.success : Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: 9
                                        font.letterSpacing: 0.5
                                    }
                                }
                            }
                        }

                        FluentButton {
                            objectName: "productionFieldsButton"
                            visible: root.productionFieldVariables.length > 0
                            Layout.fillWidth: true
                            compact: true
                            kind: "secondary"
                            iconName: "variables"
                            label: Language.text("生产字段") + " · "
                                   + root.productionFieldVariables.length
                            available: !root.executionActive
                            onClicked: productionFieldsDialog.openWith(
                                           root.productionFieldVariables)
                            ToolTip.visible: hovered
                            ToolTip.delay: 450
                            ToolTip.text: Language.text("编辑 record. 变量；运行开始时锁定")
                        }

                        ScrollView {
                            id: controlNoticeScroll
                            objectName: "runControlNoticeScroll"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.preferredHeight: Math.min(controlNoticeText.contentHeight, 48)
                            visible: root.controlNotice !== ""
                            clip: true
                            contentWidth: availableWidth
                            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                            ScrollBar.vertical: FluentScrollBar {
                                id: controlNoticeBar
                                minimumSize: 0.25
                            }

                            TextArea {
                                id: controlNoticeText
                                objectName: "runControlNoticeText"
                                text: root.controlNotice
                                textFormat: TextEdit.PlainText
                                readOnly: true
                                selectByMouse: true
                                activeFocusOnTab: true
                                Accessible.name: root.controlNotice
                                background: null
                                padding: 0
                                rightPadding: controlNoticeBar.implicitWidth
                                color: root.resumeBlockedNow || root.emergencyStopLatched
                                       || root.runnerFaulted
                                       ? Theme.danger : Theme.warning
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: TextEdit.Wrap
                                onTextChanged: {
                                    const viewport = controlNoticeScroll.contentItem as Flickable
                                    if (viewport)
                                        viewport.contentY = 0
                                }
                                Keys.onPressed: function(event) {
                                    if (event.key !== Qt.Key_PageUp && event.key !== Qt.Key_PageDown)
                                        return
                                    const viewport = controlNoticeScroll.contentItem as Flickable
                                    if (!viewport || viewport.contentHeight <= viewport.height)
                                        return
                                    const direction = event.key === Qt.Key_PageUp ? -1 : 1
                                    viewport.contentY = Math.max(0, Math.min(
                                        viewport.contentHeight - viewport.height,
                                        viewport.contentY + direction * viewport.height))
                                    event.accepted = true
                                }
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("F5 启动/继续 · Shift+F5 全部停止 · Ctrl+Shift+E 编辑布局")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            lineHeight: 16
                            lineHeightMode: Text.FixedHeight
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                // 状态机状态放在控制区下方，结果流吃掉剩余高度。
                RunDashboardWidget {
                    objectName: "sidebarMachineStateWidget"
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 142
                    Layout.minimumHeight: 132
                    widgetType: "state"
                    widgetTitle: Language.text("状态机状态")
                    editMode: false
                    dataSource: root.stateMachineRunner
                }

                ArrayScanResultWidget {
                    objectName: "sidebarRunDataWidget"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 104
                    widgetType: "table"
                    widgetTitle: Language.text("运行数据")
                    editMode: false
                    showHeaderCounts: false
                    runner: root.stateMachineRunner
                    inspectionStore: root.inspectionStore
                    runAvailable: false
                }
            }
        }
    }

    // 图像专注检查：不重排或改写看板，只把选中图像槽保持为同一脚本引擎，
    // 并将检测结果和状态机状态放在固定的右侧检查栏。
    Loader {
        id: focusInspectionLoader
        objectName: "focusInspectionLoader"
        anchors.fill: parent
        anchors.margins: 14
        z: 100
        active: root.focusMode

        sourceComponent: Component {
            Rectangle {
                id: focusSurface
                objectName: "focusInspectionView"
                color: Theme.surface
                radius: Theme.cardRadius
                border.width: 1
                border.color: Theme.borderStrong
                opacity: 1
                transform: Translate { id: focusSurfaceLift; y: 0 }

                Component.onCompleted: {
                    if (!Theme.motionEnabled)
                        return
                    focusSurface.opacity = 0
                    focusSurfaceLift.y = 6
                    focusEnter.start()
                }

                ParallelAnimation {
                    id: focusEnter

                    NumberAnimation {
                        target: focusSurface
                        property: "opacity"
                        from: 0
                        to: 1
                        duration: Theme.motionNormal
                        easing.type: Theme.easingEnter
                    }
                    NumberAnimation {
                        target: focusSurfaceLift
                        property: "y"
                        from: 6
                        to: 0
                        duration: Theme.motionNormal
                        easing.type: Theme.easingEnter
                    }
                }

                Connections {
                    target: Theme
                    function onMotionEnabledChanged() {
                        if (!Theme.motionEnabled) {
                            focusEnter.stop()
                            focusSurface.opacity = 1
                            focusSurfaceLift.y = 0
                        }
                    }
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 10

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 52
                        radius: Theme.cardRadius
                        color: Theme.panel
                        border.width: 1
                        border.color: Theme.border

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 12
                            spacing: 10

                            CompactButton {
                                objectName: "exitFocusModeButton"
                                kind: "subtle"
                                iconName: "close"
                                label: Language.text("返回看板")
                                onClicked: root.exitFocusMode()
                                ToolTip.visible: hovered
                                ToolTip.delay: 450
                                ToolTip.text: Language.text("退出图像专注检查")
                            }

                            FluentIconBadge {
                                iconName: "expand"
                                size: 34
                            }

                            Label {
                                text: Language.text("图像专注检查")
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSubtitle
                                font.weight: Font.DemiBold
                            }

                            Label {
                                Layout.fillWidth: true
                                text: Language.text(root.focusedWidgetTitle)
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                elide: Text.ElideRight
                            }

                            StatusPill {
                                active: root.executionActive
                            }

                            Rectangle {
                                visible: root.width >= 900
                                Layout.preferredWidth: escKey.implicitWidth + 14
                                Layout.preferredHeight: 24
                                radius: Theme.controlRadius
                                color: Theme.surfaceAlt
                                border.width: 1
                                border.color: Theme.border

                                Label {
                                    id: escKey
                                    anchors.centerIn: parent
                                    text: "Esc"
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 12

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumWidth: 260
                            radius: Theme.cardRadius
                            color: Theme.imageCanvas
                            border.width: 1
                            border.color: Theme.border

                            ImageWindow {
                                objectName: "focusedImageWindow"
                                anchors.fill: parent
                                anchors.margins: 6
                                windowIndex: root.focusedImageSlot
                                windowTitle: root.focusedWidgetTitle
                                windowScriptEngine: root.focusedEngine
                                cameraManager: root.cameraManager
                                scriptManager: root.scriptMgr
                                frameless: true
                                // 专注检查聚焦观察；参数配置留在常规图像卡片，
                                // 避免弹出配置对话框时 Esc 同时退出专注模式。
                                showConfigButton: false
                                showViewerControls: true
                                showFocusButton: false
                            }
                        }

                        ColumnLayout {
                            Layout.preferredWidth: root.width < 1180 ? 288 : 340
                            Layout.maximumWidth: root.width < 1180 ? 288 : 340
                            Layout.minimumWidth: 270
                            Layout.fillWidth: false
                            Layout.fillHeight: true
                            spacing: 10

                            Rectangle {
                                id: verdictCard
                                readonly property string verdictTone:
                                    root.focusedNormalizedVerdict === "ok" ? "success"
                                    : root.focusedNormalizedVerdict === "ng" ? "danger" : "neutral"
                                readonly property color verdictColor:
                                    root.focusedNormalizedVerdict === "ok" ? Theme.success
                                    : root.focusedNormalizedVerdict === "ng"
                                      ? Theme.danger : Theme.textSecondary
                                readonly property color verdictSoft:
                                    root.focusedNormalizedVerdict === "ok" ? Theme.successSoft
                                    : root.focusedNormalizedVerdict === "ng"
                                      ? Theme.dangerSoft : Theme.surface
                                readonly property color verdictBorder:
                                    root.focusedNormalizedVerdict === "ok" ? Theme.success
                                    : root.focusedNormalizedVerdict === "ng"
                                      ? Theme.danger : Theme.border

                                Layout.fillWidth: true
                                Layout.preferredHeight: 82
                                radius: Theme.cardRadius
                                color: verdictCard.verdictSoft
                                border.width: 1
                                border.color: verdictCard.verdictBorder

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 12

                                    FluentIconBadge {
                                        iconName: root.focusedNormalizedVerdict === "ok" ? "check"
                                                  : root.focusedNormalizedVerdict === "ng"
                                                    ? "error" : "info"
                                        tone: verdictCard.verdictTone
                                        size: 42
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1

                                        Label {
                                            text: Language.text("当前图像判定")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: root.focusedVerdict !== ""
                                                  ? root.focusedVerdict.toUpperCase()
                                                  : Language.text("待检测")
                                            color: verdictCard.verdictColor
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontTitle
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }
                                    }

                                    Label {
                                        text: "#" + (root.focusedImageSlot + 1)
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontCaption
                                    }
                                }
                            }

                            ArrayScanResultWidget {
                                objectName: "focusResultWidget"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.minimumHeight: 160
                                widgetType: "table"
                                widgetTitle: Language.text("运行数据")
                                editMode: false
                                runner: root.stateMachineRunner
                                inspectionStore: root.inspectionStore
                                runAvailable: !root.executionActive
                                onRunRequested: root.executeAll()
                            }

                            RunDashboardWidget {
                                objectName: "focusMachineStateWidget"
                                Layout.fillWidth: true
                                Layout.fillHeight: false
                                Layout.preferredHeight: 144
                                Layout.minimumHeight: 130
                                widgetType: "state"
                                widgetTitle: Language.text("状态机状态")
                                editMode: false
                                dataSource: root.stateMachineRunner
                            }
                        }
                    }
                }
            }
        }
    }
}
