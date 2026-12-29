pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import com.lcy.authManager
import com.lcy.core
import com.lcy.systemMonitor
import "../components"
import "../dialogs"

// 现场诊断：把插件加载、相机、连接、数据库与系统资源的当前状态集中在一页，
// 全部只读。排障时先看这里，再去对应页面改配置。
Item {
    id: root

    property var cameraMgr: null
    property var connectionMgr: null
    property var productionStore: null
    property var recipeMgr: null
    property var bundleManager: null
    property var scriptManager: null
    property var stationReadiness: null
    property var stationHandshake: null
    property var acquisitionDiagnostics: null
    property var captureJobCoordinator: null
    property var acceptanceChecklist: null
    property var ocrPackManager: null
    property bool ocrPackCanInstall: false
    property bool ocrPackCanConfigure: false
    property string ocrPackStatusText: ""
    property bool executionActive: false
    property var visionEnvironment: ({})
    property bool visionEnvironmentLoaded: false
    readonly property int alertCount: Number(Logger.errorCount || 0)
                                      + Number(Logger.warningCount || 0)
    readonly property string headerStatusText: alertCount > 0
                                               ? alertCount + " " + Language.text("条告警")
                                               : Language.text("运行正常")
    readonly property string headerStatusState: alertCount > 0 ? "busy" : "ok"
    readonly property var acceptanceEvaluation: acceptanceChecklist
                                                ? (acceptanceChecklist.evaluation || ({})) : ({})
    readonly property var acceptanceChecks: acceptanceChecklist
                                            ? (acceptanceChecklist.checks || []) : []
    readonly property var acceptanceCounts: acceptanceEvaluation.counts || ({})
    readonly property bool acceptanceReady: acceptanceEvaluation.releaseReady === true
    readonly property string acceptanceStateWarning: acceptanceChecklist
                                                    ? String(acceptanceChecklist.stateWarning
                                                             || "") : ""
    readonly property var acquisitionSnapshot: acquisitionDiagnostics
                                               ? (acquisitionDiagnostics.snapshot || ({})) : ({})
    readonly property var acquisitionTotals: acquisitionSnapshot.totals || ({})
    readonly property var readinessEvaluation: stationReadiness
                                               ? (stationReadiness.evaluation || ({})) : ({})
    readonly property bool ocrPackCanOpen: root.ocrPackManager !== null
                                           && (root.ocrPackCanInstall
                                               || root.ocrPackCanConfigure
                                               || (AuthManager.authenticated
                                                   && AuthManager.can("system.diagnose")))

    // 相机与连接的状态来自 C++ 方法调用，用一个低频 revision 驱动刷新
    property int revision: 0
    property string pluginMessage: ""

    readonly property var barcodeEnvironment: visionEnvironment
                                               && visionEnvironment.barcode
                                               ? visionEnvironment.barcode : ({})
    readonly property var ocrEnvironment: visionEnvironment
                                           && visionEnvironment.ocr
                                           ? visionEnvironment.ocr : ({})

    function environmentList(value) {
        var result = []
        if (!value || value.length === undefined)
            return result
        for (var i = 0; i < value.length; ++i)
            result.push(String(value[i]))
        return result
    }

    function barcodeAvailable() {
        return barcodeEnvironment.available === true
    }

    function barcodeFormats() {
        return environmentList(barcodeEnvironment.formats)
    }

    function ocrAvailable() {
        return ocrEnvironment.available === true
    }

    function ocrLanguages() {
        return environmentList(ocrEnvironment.languages)
    }

    function ocrVersionText() {
        const version = String(ocrEnvironment.version || "")
        return version !== "" ? "Tesseract " + version : Language.text("未检测到")
    }

    function ocrDataPath() {
        return String(ocrEnvironment.dataPath || "")
    }

    function ocrErrorText() {
        if (!visionEnvironmentLoaded)
            return Language.text("打开诊断页后检测")
        if (!scriptManager)
            return Language.text("脚本管理器不可用")
        return String(ocrEnvironment.error || "")
    }

    function ocrLanguagesText() {
        const languages = ocrLanguages()
        return languages.length > 0 ? languages.join(", ")
                                    : Language.text("未发现语言包")
    }

    function ocrManaged() {
        return ocrEnvironment.managed === true
    }

    function ocrEnvironmentModeText() {
        if (!visionEnvironmentLoaded)
            return "—"
        if (!scriptManager)
            return Language.text("脚本管理器不可用")
        const usable = root.ocrAvailable()
                && root.ocrEnvironment.initialized === true
                && String(root.ocrEnvironment.error || "") === ""
        if (root.ocrManaged())
            return usable ? Language.text("托管语言包")
                          : Language.text("托管语言包（不可用）")
        return usable ? Language.text("外部 tessdata")
                      : Language.text("未检测到")
    }

    function ocrActiveRevisionText() {
        return String(ocrEnvironment.activeRevision || "")
    }

    function openOcrPackManager() {
        if (!root.ocrPackManager) {
            root.ocrPackStatusText = Language.text("语言包管理器未就绪")
            return false
        }
        root.ocrPackStatusText = ""
        return ocrLanguagePackDialog.openManager()
    }

    function handleOcrPackInstalled(activeRevision) {
        root.refreshVisionEnvironment()
        root.ocrPackStatusText = Language.text("语言包已安装，环境已刷新")
    }

    function refreshVisionEnvironment() {
        if (scriptManager)
            visionEnvironment = scriptManager.visionEnvironment() || ({})
        else
            visionEnvironment = ({})
        visionEnvironmentLoaded = true
    }

    function ensureVisionEnvironmentLoaded() {
        if (!visionEnvironmentLoaded)
            refreshVisionEnvironment()
    }

    onVisibleChanged: {
        if (visible)
            Qt.callLater(root.ensureVisionEnvironmentLoaded)
    }
    onVisionEnvironmentChanged: {
        if (visionEnvironmentLoaded)
            root.revealVisionEnvironment()
    }
    onVisionEnvironmentLoadedChanged: {
        if (visionEnvironmentLoaded)
            root.revealVisionEnvironment()
    }

    function revealVisionEnvironment() {
        if (!root.visible)
            return
        visionReveal.stop()
        if (!Theme.motionEnabled) {
            visionEnvironmentCard.opacity = 1
            return
        }
        visionEnvironmentCard.opacity = 0
        visionReveal.start()
    }

    function createFaultBundle() {
        if (!bundleManager)
            return
        refreshVisionEnvironment()
        // 运行时快照的扩展部分：本页已持有相机/连接/数据库状态，导出前一并交给
        // 故障包写入 snapshot.json（检测结果与状态机状态由 C++ 侧注入来源读取）。
        var cameraRows = []
        for (var i = 0; i < root.cameras.length; ++i) {
            var info = root.cameraInfo(root.cameras[i]) || {}
            cameraRows.push({
                name: String(root.cameras[i]),
                connected: info.connected === true,
                statusText: String(info.statusText || "")
            })
        }
        var connectionRows = []
        for (var j = 0; j < root.connections.length; ++j) {
            var conn = root.connections[j] || {}
            connectionRows.push({
                name: String(conn.name || ""),
                connected: conn.connected === true,
                statusText: String(conn.statusText || "")
            })
        }
        bundleManager.snapshotExtras = {
            cameras: cameraRows,
            connections: connectionRows,
            production: root.productionStore ? {
                enabled: root.productionStore.enabled === true,
                connected: root.productionStore.connected === true,
                pendingCount: Number(root.productionStore.pendingCount || 0),
                storedCount: Number(root.productionStore.storedCount || 0),
                lastError: String(root.productionStore.lastError || "")
            } : {},
            readiness: root.readinessEvaluation,
            handshake: root.stationHandshake ? {
                state: root.stationHandshake.state,
                stateText: root.stationHandshake.stateText,
                pendingWorkpieceId: root.stationHandshake.pendingWorkpieceId,
                pendingJobId: root.stationHandshake.pendingJobId,
                duplicateCount: root.stationHandshake.duplicateCount,
                faultCode: root.stationHandshake.faultCode,
                faultMessage: root.stationHandshake.faultMessage
            } : {},
            acquisition: root.acquisitionSnapshot,
            acceptance: root.acceptanceEvaluation,
            visionEnvironment: root.visionEnvironment
        }
        var path = bundleManager.createBundle()
        pluginMessage = path !== "" ? Language.text("故障包已生成：") + path
                                    : (bundleManager.lastError || Language.text("故障包生成失败"))
        if (path !== "")
            FileConfig.revealPath(path)
    }

    function runAcceptanceEnvironment() {
        if (!root.acceptanceChecklist)
            return
        var result = root.acceptanceChecklist.runEnvironmentChecks("")
        root.pluginMessage = result.ok === true
                ? Language.text("环境检查已完成")
                : String(result.error || Language.text("环境检查失败"))
    }

    function exportAcceptanceReport() {
        if (!root.acceptanceChecklist)
            return
        var result = root.acceptanceChecklist.exportReport("")
        if (result.ok !== true) {
            root.pluginMessage = String(result.error
                                        || Language.text("验收报告导出失败"))
            return
        }
        const path = String(result.markdownPath || result.jsonPath || "")
        root.pluginMessage = path !== ""
                ? Language.text("验收报告已生成：") + path
                : Language.text("验收报告已生成")
        if (path !== "")
            FileConfig.revealPath(path)
    }

    function recordAcceptanceResult(checkId, passed) {
        if (!root.acceptanceChecklist)
            return
        const result = root.acceptanceChecklist.recordResult(checkId, {
            status: passed ? "pass" : "fail",
            detail: passed ? Language.text("操作员现场确认通过")
                           : Language.text("操作员现场确认未通过"),
            tester: AuthManager.currentDisplayName
        })
        root.pluginMessage = result.ok === true
                ? (passed ? Language.text("验收项已标记为通过")
                          : Language.text("验收项已标记为失败"))
                : String(result.error || Language.text("验收结果保存失败"))
    }

    readonly property var plugins: cameraMgr && cameraMgr.pluginManager
                                   ? (cameraMgr.pluginManager.plugins || []) : []
    readonly property var pluginPaths: cameraMgr && cameraMgr.pluginManager
                                       ? (cameraMgr.pluginManager.searchPaths || []) : []
    readonly property var cameras: {
        root.revision
        return cameraMgr ? (cameraMgr.cameraNames() || []) : []
    }
    readonly property var connections: connectionMgr ? (connectionMgr.connections || []) : []

    function cameraInfo(name) {
        return cameraMgr ? (cameraMgr.cameraInfo(name) || {}) : ({})
    }

    Component.onCompleted: {
        Logger.setStatus("诊断页初始化完成")
        if (root.visible)
            Qt.callLater(root.ensureVisionEnvironmentLoaded)
    }

    SystemMonitor { id: monitor }

    // 只读快照也要跟随设备状态缓慢刷新
    Timer {
        interval: 2000
        running: root.visible
        repeat: true
        onTriggered: root.revision += 1
    }

    NumberAnimation {
        id: visionReveal
        target: visionEnvironmentCard
        property: "opacity"
        from: 0
        to: 1
        duration: Theme.motionNormal
        easing.type: Theme.easingEnter
    }

    Connections {
        target: Theme
        function onMotionEnabledChanged() {
            if (!Theme.motionEnabled) {
                visionReveal.stop()
                visionEnvironmentCard.opacity = 1
            }
        }
    }

    function pluginStatusColor(status) {
        switch (String(status || "").toLowerCase()) {
        case "loaded":
            return Theme.success
        case "failed":
            return Theme.danger
        case "blocked":
            return Theme.warning
        case "discovered":
            return Theme.accent
        default:
            // disabled、unknown 等非故障状态保持中性，避免被误判为错误
            return Theme.textMuted
        }
    }

    function pluginMarkStatus(status) {
        switch (String(status || "").toLowerCase()) {
        case "loaded":
            return "ok"
        case "failed":
            return "fault"
        case "blocked":
            return "busy"
        case "discovered":
            return "busy"
        default:
            return "idle"
        }
    }

    function usageTone(value) {
        var number = Number(value)
        return number >= 90 ? "danger" : number >= 75 ? "warning" : "neutral"
    }

    function pluginStatusLabel(status) {
        switch (String(status || "").toLowerCase()) {
        case "loaded":
            return Language.text("已加载")
        case "failed":
            return Language.text("加载失败")
        case "blocked":
            return Language.text("依赖未满足")
        case "discovered":
            return Language.text("已发现")
        default:
            return Language.text("未知状态")
        }
    }

    function environmentMarkStatus(available, failed) {
        if (!visionEnvironmentLoaded)
            return "idle"
        if (failed)
            return "fault"
        return available ? "ok" : "busy"
    }

    function acceptanceStatusText(status) {
        switch (String(status || "")) {
        case "pass": return Language.text("通过")
        case "fail": return Language.text("失败")
        case "blocked": return Language.text("阻塞")
        case "warn": return Language.text("警告")
        default: return Language.text("待验收")
        }
    }

    function acceptanceStatusTone(status) {
        switch (String(status || "")) {
        case "pass": return "success"
        case "fail": return "danger"
        case "blocked": return "warning"
        case "warn": return "warning"
        default: return "neutral"
        }
    }

    function acceptanceStatusMark(status) {
        switch (String(status || "")) {
        case "pass": return "ok"
        case "fail": return "fault"
        case "blocked":
        case "warn": return "busy"
        default: return "idle"
        }
    }

    component InfoCard: FluentCard {
        Layout.fillWidth: true
        padding: 12
        contentSpacing: 8
        variant: "outlined"
    }

    component InfoRow: RowLayout {
        property string label: ""
        property string value: ""
        property bool mono: false

        Layout.fillWidth: true
        spacing: 8

        Label {
            Layout.preferredWidth: 118
            text: parent.label
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            elide: Text.ElideRight
        }
        Label {
            Layout.fillWidth: true
            text: parent.value
            color: Theme.textPrimary
            font.family: parent.mono ? Theme.fontFamilyMono : Theme.fontFamily
            font.pixelSize: parent.mono ? Theme.fontCaption : Theme.fontBody
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
        }
    }

    // 路径行：左侧标签 + 等宽路径 + 打开按钮
    component PathRow: RowLayout {
        property string label: ""
        property string path: ""

        Layout.fillWidth: true
        spacing: 8

        Label {
            Layout.preferredWidth: 98
            text: parent.label
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            elide: Text.ElideRight
        }
        Label {
            Layout.fillWidth: true
            text: parent.path
            color: Theme.textSecondary
            font.family: Theme.fontFamilyMono
            font.pixelSize: Theme.fontMicro
            elide: Text.ElideMiddle
        }
        FluentButton {
            compact: true
            kind: "subtle"
            label: Language.text("打开")
            available: parent.path !== ""
            onClicked: FileConfig.revealPath(parent.path)
        }
    }

    component DeviceRow: RowLayout {
        id: deviceRow

        property string title: ""
        property string subtitle: ""
        property string markStatus: "idle"
        property color markColor: Theme.textMuted
        property string meta: ""
        property string tagText: ""
        property string tagTone: "neutral"

        Layout.fillWidth: true
        implicitHeight: subtitle !== "" ? 40 : 34
        spacing: 8

        FluentStateMark {
            Layout.alignment: Qt.AlignVCenter
            status: deviceRow.markStatus
            color: deviceRow.markColor
            size: 9
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 1

            Label {
                Layout.fillWidth: true
                text: deviceRow.title
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                font.weight: Font.Medium
                elide: Text.ElideRight
            }
            Label {
                Layout.fillWidth: true
                visible: deviceRow.subtitle !== ""
                text: deviceRow.subtitle
                color: Theme.textMuted
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontCaption
                elide: Text.ElideMiddle
            }
        }
        Label {
            visible: deviceRow.meta !== ""
            text: deviceRow.meta
            color: Theme.textMuted
            font.family: Theme.fontFamilyMono
            font.pixelSize: Theme.fontCaption
            elide: Text.ElideRight
        }
        FluentTag {
            visible: deviceRow.tagText !== ""
            text: deviceRow.tagText
            tone: deviceRow.tagTone
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 20
        anchors.rightMargin: 20
        anchors.topMargin: 16
        anchors.bottomMargin: 12
        spacing: 10

        FluentPageHeader {
            title: Language.text("诊断")
            section: Language.text("系统")
            subtitle: root.pluginMessage !== ""
                      ? root.pluginMessage
                      : Language.text("只读快照：插件、相机、连接、数据库与系统资源")
            iconName: "diagnostics"

            FluentStatusPill {
                status: root.headerStatusState
                text: root.headerStatusText
            }
            FluentButton {
                compact: true
                label: Language.text("重新加载插件")
                iconName: "refresh"
                available: !root.executionActive && AuthManager.authenticated
                           && AuthManager.can("camera.configure")
                onClicked: {
                    if (!root.cameraMgr)
                        return
                    var ok = root.cameraMgr.reloadCameraPlugins()
                    root.pluginMessage = ok
                            ? Language.text("插件已热重载")
                            : (root.cameraMgr.lastError
                               || Language.text("插件热重载失败"))
                    root.revision += 1
                }
            }
            FluentButton {
                compact: true
                kind: "primary"
                label: Language.text("导出故障包")
                iconName: "export"
                available: root.bundleManager !== null
                onClicked: root.createFaultBundle()
            }
        }

        FluentStatStrip {
            cellHeight: 64
            model: [
                { label: "CPU", value: monitor.cpuUsagePercent + "%",
                  tone: root.usageTone(monitor.cpuUsagePercent) },
                { label: Language.text("内存"), value: monitor.memoryUsagePercent + "%",
                  tone: root.usageTone(monitor.memoryUsagePercent) },
                { label: Language.text("磁盘"), value: monitor.diskUsagePercent + "%",
                  tone: root.usageTone(monitor.diskUsagePercent) },
                { label: Language.text("插件"), value: String(root.plugins.length) },
                { label: Language.text("相机"), value: String(root.cameras.length) },
                { label: Language.text("告警"), value: String(root.alertCount),
                  tone: root.alertCount > 0 ? "warning" : "neutral" }
            ]
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth

                ScrollBar.vertical: FluentScrollBar { }

                ColumnLayout {
                    x: 0
                    width: Math.max(0, parent.width - 10)
                    spacing: 10

                InfoCard {
                    FluentPanelHeader {
                        title: Language.text("插件")
                        meta: String(root.plugins.length)
                    }
                    Repeater {
                        model: root.plugins
                        delegate: DeviceRow {
                            id: pluginRow
                            required property var modelData

                            title: String(pluginRow.modelData.name || pluginRow.modelData.id || "")
                            subtitle: [String(pluginRow.modelData.version || ""),
                                       String(pluginRow.modelData.kind || ""),
                                       String(pluginRow.modelData.id || "")]
                                      .filter(function(part) { return part !== "" }).join(" · ")
                            markStatus: root.pluginMarkStatus(pluginRow.modelData.status)
                            markColor: root.pluginStatusColor(pluginRow.modelData.status)
                            tagText: root.pluginStatusLabel(pluginRow.modelData.status)
                            tagTone: pluginRow.modelData.status === "loaded" ? "success"
                                     : pluginRow.modelData.status === "failed" ? "danger"
                                     : pluginRow.modelData.status === "blocked" ? "warning"
                                     : pluginRow.modelData.status === "discovered" ? "accent"
                                     : "neutral"
                        }
                    }
                    FluentEmptyState {
                        Layout.fillWidth: true
                        visible: root.plugins.length === 0
                        iconName: "settings"
                        title: Language.text("没有发现插件")
                        description: Language.text("请在插件管理页加载相机或算法插件")
                    }
                    Repeater {
                        model: root.plugins
                        delegate: Label {
                            required property var modelData
                            Layout.fillWidth: true
                            visible: (modelData.error || "") !== ""
                            text: Language.status(
                                      String(modelData.id || "") + ": "
                                      + String(modelData.error || ""))
                            color: String(modelData.status || "").toLowerCase()
                                   === "blocked"
                                   ? Theme.warning : Theme.danger
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }
                    }
                }

                InfoCard {
                    FluentPanelHeader {
                        title: Language.text("相机")
                        meta: String(root.cameras.length)
                    }
                    Repeater {
                        model: root.cameras
                        delegate: DeviceRow {
                            id: cameraStatusRow
                            required property string modelData

                            title: cameraStatusRow.modelData
                            markStatus: {
                                root.revision
                                return root.cameraInfo(cameraStatusRow.modelData).connected === true
                                        ? "ok" : "idle"
                            }
                            markColor: {
                                root.revision
                                return root.cameraInfo(cameraStatusRow.modelData).connected === true
                                        ? Theme.success : Theme.neutral
                            }
                            meta: {
                                root.revision
                                return Language.status(
                                            root.cameraInfo(cameraStatusRow.modelData).statusText || "")
                            }
                        }
                    }
                    FluentEmptyState {
                        Layout.fillWidth: true
                        visible: root.cameras.length === 0
                        iconName: "camera"
                        title: Language.text("还没有创建相机")
                        description: Language.text("在相机页添加相机后即可采集图像")
                    }
                }

                InfoCard {
                    FluentPanelHeader {
                        title: Language.text("连接")
                        meta: String(root.connections.length)
                    }
                    Repeater {
                        model: root.connections
                        delegate: DeviceRow {
                            id: connectionRow
                            required property var modelData

                            title: String(connectionRow.modelData.name || "")
                            markStatus: connectionRow.modelData.connected === true ? "ok" : "idle"
                            markColor: connectionRow.modelData.connected === true
                                       ? Theme.success : Theme.neutral
                            meta: Language.status(connectionRow.modelData.statusText || "")
                        }
                    }
                    FluentEmptyState {
                        Layout.fillWidth: true
                        visible: root.connections.length === 0
                        iconName: "connections"
                        title: Language.text("还没有创建连接")
                        description: Language.text("在连接页添加设备连接后即可收发数据")
                    }
                }

                InfoCard {
                    FluentPanelHeader {
                        title: Language.text("生产数据库")
                    }
                    InfoRow {
                        label: Language.text("状态")
                        value: root.productionStore
                               ? (root.productionStore.connected === true
                                  ? Language.text("已连接")
                                  : (root.productionStore.enabled === true
                                     ? Language.text("已启用但未连接")
                                     : Language.text("未启用")))
                               : Language.text("不可用")
                    }
                    InfoRow {
                        label: Language.text("待写入 / 已写入")
                        value: root.productionStore
                               ? (root.productionStore.pendingCount + " / "
                                  + root.productionStore.storedCount)
                               : "-"
                    }
                    Label {
                        Layout.fillWidth: true
                        visible: root.productionStore
                                 && (root.productionStore.lastError || "") !== ""
                        text: root.productionStore ? root.productionStore.lastError : ""
                        color: Theme.danger
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
                }

                InfoCard {
                    objectName: "acceptanceChecklistCard"

                    FluentPanelHeader {
                        title: Language.text("交付验收")
                        meta: Language.text("通过") + " " + String(root.acceptanceCounts.pass || 0)
                              + " / " + String(root.acceptanceCounts.total || 0)

                        FluentTag {
                            text: root.acceptanceReady
                                  ? Language.text("可发布")
                                  : Language.text("未完成")
                            tone: root.acceptanceReady ? "success" : "warning"
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        FluentButton {
                            objectName: "acceptanceEnvironmentButton"
                            compact: true
                            label: Language.text("检查环境")
                            iconName: "check"
                            onClicked: root.runAcceptanceEnvironment()
                        }
                        FluentButton {
                            objectName: "acceptanceExportButton"
                            compact: true
                            kind: "subtle"
                            label: Language.text("导出报告")
                            iconName: "export"
                            onClicked: root.exportAcceptanceReport()
                        }
                        FluentButton {
                            objectName: "acceptanceManageButton"
                            compact: true
                            kind: "subtle"
                            label: Language.text("管理验收项")
                            iconName: "settings"
                            onClicked: acceptanceDialog.openDialog()
                        }
                        Item { Layout.fillWidth: true }
                        Label {
                            text: Language.text("失败") + " " + String(root.acceptanceCounts.fail || 0)
                                  + " · " + Language.text("待验收") + " "
                                  + String(root.acceptanceCounts.notRun || 0)
                            color: Number(root.acceptanceCounts.fail || 0) > 0
                                   ? Theme.warning : Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontCaption
                        }
                    }

                    FluentInfoBar {
                        Layout.fillWidth: true
                        visible: root.acceptanceStateWarning !== ""
                        severity: "warning"
                        title: Language.text("验收配置未完整恢复")
                        message: root.acceptanceStateWarning
                        closable: false
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 4
                        radius: 2
                        color: Theme.disabledSurface

                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: parent.width
                                   * Math.min(1, Number(root.acceptanceCounts.pass || 0)
                                                / Math.max(1, Number(
                                                      root.acceptanceCounts.total || 0)))
                            radius: 2
                            color: root.acceptanceReady ? Theme.success : Theme.accent
                        }
                    }

                    Repeater {
                        model: root.acceptanceChecks

                        Rectangle {
                            id: acceptanceRow
                            required property var modelData

                            Layout.fillWidth: true
                            Layout.preferredHeight: 40
                            radius: Theme.controlRadius
                            color: Theme.surfaceAlt

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 5
                                spacing: 7

                                FluentStateMark {
                                    status: root.acceptanceStatusMark(
                                                acceptanceRow.modelData.status)
                                    size: 8
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 0

                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text(String(
                                                  acceptanceRow.modelData.label || ""))
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        text: String(acceptanceRow.modelData.category || "")
                                              + (String(acceptanceRow.modelData.detail || "") !== ""
                                                 ? " · " + Language.text(String(
                                                       acceptanceRow.modelData.detail || ""))
                                                 : "")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: 9
                                        elide: Text.ElideRight
                                    }
                                }
                                FluentTag {
                                    text: root.acceptanceStatusText(
                                              acceptanceRow.modelData.status)
                                    tone: root.acceptanceStatusTone(
                                              acceptanceRow.modelData.status)
                                }
                                FluentTag {
                                    visible: acceptanceRow.modelData.required === true
                                    text: Language.text("必需")
                                    tone: "warning"
                                }
                                FluentButton {
                                    compact: true
                                    kind: "subtle"
                                    iconName: "check"
                                    Accessible.name: Language.text("标记通过")
                                    onClicked: root.recordAcceptanceResult(
                                                   String(acceptanceRow.modelData.id), true)
                                }
                                FluentButton {
                                    compact: true
                                    kind: "subtle"
                                    iconName: "close"
                                    Accessible.name: Language.text("标记失败")
                                    onClicked: root.recordAcceptanceResult(
                                                   String(acceptanceRow.modelData.id), false)
                                }
                            }
                        }
                    }
                }

                InfoCard {
                    objectName: "runtimeHealthCard"

                    FluentPanelHeader {
                        title: Language.text("运行健康")
                        meta: root.stationReadiness
                              ? Language.text("检查项") + " " + String(
                                    (root.readinessEvaluation.checks || []).length)
                              : ""

                        FluentTag {
                            text: root.stationReadiness
                                  && root.stationReadiness.ready === true
                                  ? Language.text("可开工")
                                  : Language.text("存在阻塞")
                            tone: root.stationReadiness
                                  && root.stationReadiness.ready === true
                                  ? "success" : "warning"
                        }
                    }

                    InfoRow {
                        label: Language.text("开工阻塞")
                        value: root.stationReadiness
                               && String(root.stationReadiness.primaryBlockingReason || "") !== ""
                               ? Language.text(String(
                                     root.stationReadiness.primaryBlockingReason))
                               : Language.text("无")
                    }
                    InfoRow {
                        label: Language.text("工位握手")
                        value: root.stationHandshake
                               ? Language.status(String(root.stationHandshake.stateText || ""))
                                 + " · " + Language.text("待确认") + " "
                                 + String(root.stationHandshake.transientCount || 0)
                               : "—"
                    }
                    InfoRow {
                        label: Language.text("PLC")
                        value: root.stationHandshake
                               && root.stationHandshake.plcConnected === true
                               ? Language.text("在线") : Language.text("本地模拟")
                    }
                    InfoRow {
                        label: Language.text("采集 请求 / 有效 / 超时 / 丢帧")
                        value: String(Number(root.acquisitionTotals.requested || 0))
                               + " / " + String(Number(root.acquisitionTotals.valid || 0))
                               + " / " + String(Number(root.acquisitionTotals.timeout || 0))
                               + " / " + String(Number(root.acquisitionTotals.dropped || 0))
                        mono: true
                    }

                    Repeater {
                        model: root.acquisitionSnapshot.cameras || []

                        Rectangle {
                            id: diagnosticCameraRow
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

                                FluentStateMark {
                                    status: diagnosticCameraRow.modelData.recoveryState
                                            === "ready" ? "ok"
                                            : diagnosticCameraRow.modelData.recoveryState
                                              === "recovering" ? "busy" : "idle"
                                    size: 8
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: String(diagnosticCameraRow.modelData.name || "")
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamilyMono
                                    elide: Text.ElideMiddle
                                }
                                Label {
                                    text: Language.status(String(
                                              diagnosticCameraRow.modelData.recoveryState || ""))
                                          + " · " + String(
                                              diagnosticCameraRow.modelData.valid || 0)
                                          + "/" + String(
                                              diagnosticCameraRow.modelData.requested || 0)
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontCaption
                                }
                            }
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        visible: (root.acquisitionSnapshot.cameras || []).length === 0
                        text: Language.text("当前没有采集时序样本")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                    }
                }

                InfoCard {
                    id: visionEnvironmentCard
                    objectName: "visionEnvironmentCard"
                    opacity: 1

                    FluentPanelHeader {
                        title: Language.text("视觉运行环境")

                        FluentButton {
                            objectName: "diagnosticsManageOcrPacksButton"
                            compact: true
                            kind: "subtle"
                            iconName: "settings"
                            label: Language.text("管理语言包…")
                            visible: root.ocrPackCanOpen
                            onClicked: root.openOcrPackManager()
                        }

                        FluentButton {
                            objectName: "visionEnvironmentRefreshButton"
                            compact: true
                            kind: "subtle"
                            iconName: "refresh"
                            label: Language.text("重新检测")
                            onClicked: root.refreshVisionEnvironment()
                        }
                    }

                    RowLayout {
                        objectName: "visionEnvironmentBarcodeRow"
                        Layout.fillWidth: true
                        spacing: 8

                        FluentStateMark {
                            Layout.alignment: Qt.AlignVCenter
                            status: root.environmentMarkStatus(root.barcodeAvailable(), false)
                            color: !root.visionEnvironmentLoaded
                                   ? Theme.textMuted
                                   : root.barcodeAvailable() ? Theme.success : Theme.warning
                            size: 9
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("条码 / 二维码")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                        }
                        Label {
                            Layout.preferredWidth: 230
                            horizontalAlignment: Text.AlignRight
                            text: !root.visionEnvironmentLoaded
                                  ? "—"
                                  : !root.scriptManager
                                    ? Language.text("脚本管理器不可用")
                                  : root.barcodeAvailable()
                                    ? String(root.barcodeEnvironment.engine || "ZXing-C++")
                                    : Language.text("当前构建未启用")
                            color: !root.visionEnvironmentLoaded || !root.scriptManager
                                   ? Theme.textMuted
                                   : root.barcodeAvailable() ? Theme.textSecondary : Theme.warning
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }
                    }

                    InfoRow {
                        visible: root.barcodeAvailable() && root.barcodeFormats().length > 0
                        label: Language.text("支持格式")
                        value: root.barcodeFormats().join(", ")
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    RowLayout {
                        objectName: "visionEnvironmentOcrRow"
                        Layout.fillWidth: true
                        spacing: 8

                        FluentStateMark {
                            Layout.alignment: Qt.AlignVCenter
                            status: root.environmentMarkStatus(root.ocrAvailable(),
                                                               root.ocrErrorText() !== "")
                            color: !root.visionEnvironmentLoaded
                                   ? Theme.textMuted
                                   : root.ocrAvailable() && root.ocrErrorText() === ""
                                     ? Theme.success : Theme.warning
                            size: 9
                        }
                        Label {
                            Layout.fillWidth: true
                            text: "OCR"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                        }
                        Label {
                            Layout.preferredWidth: 230
                            horizontalAlignment: Text.AlignRight
                            text: !root.visionEnvironmentLoaded
                                  ? "—"
                                  : !root.scriptManager
                                    ? Language.text("脚本管理器不可用")
                                  : root.ocrAvailable()
                                    ? root.ocrVersionText()
                                    : Language.text("当前构建未启用")
                            color: !root.visionEnvironmentLoaded || !root.scriptManager
                                   ? Theme.textMuted
                                   : root.ocrAvailable() ? Theme.textSecondary : Theme.warning
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }
                    }

                    InfoRow {
                        label: Language.text("OCR 数据目录")
                        value: root.ocrDataPath() !== "" ? root.ocrDataPath() : "—"
                    }
                    InfoRow {
                        label: Language.text("OCR 语言包")
                        value: root.ocrLanguagesText()
                    }
                    InfoRow {
                        objectName: "diagnosticsOcrEnvironmentMode"
                        label: Language.text("语言包模式")
                        value: root.ocrEnvironmentModeText()
                    }
                    InfoRow {
                        visible: root.visionEnvironmentLoaded
                                 && root.scriptManager !== null
                                 && root.ocrManaged()
                        label: Language.text("生效版本")
                        value: root.ocrActiveRevisionText() !== ""
                               ? root.ocrActiveRevisionText() : "—"
                        mono: true
                    }

                    Label {
                        objectName: "visionEnvironmentRequirementsNote"
                        Layout.fillWidth: true
                        visible: root.visionEnvironmentLoaded
                                 && root.scriptManager !== null
                        text: Language.text("已发现语言包仅描述当前环境；具体必需语言由配方运行依赖清单声明")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }

                    Label {
                        objectName: "visionEnvironmentError"
                        Layout.fillWidth: true
                        visible: root.ocrErrorText() !== ""
                        text: root.ocrErrorText()
                        color: root.visionEnvironmentLoaded ? Theme.danger : Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }

                    Label {
                        objectName: "diagnosticsOcrPackStatus"
                        Layout.fillWidth: true
                        visible: root.ocrPackStatusText !== ""
                        text: root.ocrPackStatusText
                        color: Theme.success
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.Wrap
                    }
                }

                InfoCard {
                    FluentPanelHeader {
                        title: Language.text("最近告警")
                        meta: String(root.alertCount)

                        FluentButton {
                            label: Language.text("清空告警")
                            compact: true
                            kind: "subtle"
                            visible: Logger.errorCount > 0 || Logger.warningCount > 0
                            onClicked: Logger.clearAlerts()
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("本次运行最近 20 条警告/错误")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                    }
                    Repeater {
                        model: Logger.recentAlerts
                        delegate: Label {
                            required property string modelData
                            Layout.fillWidth: true
                            text: modelData
                            color: modelData.indexOf("[error]") >= 0
                                   || modelData.indexOf("[critical]") >= 0
                                   ? Theme.danger : Theme.warning
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        visible: Logger.recentAlerts.length === 0
                        text: Language.text("暂无告警")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                    }
                }

                Item { Layout.preferredHeight: 12 }
            }
        }

            ScrollView {
                Layout.preferredWidth: 390
                Layout.minimumWidth: 340
                Layout.maximumWidth: 430
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth

                ScrollBar.vertical: FluentScrollBar { }

                ColumnLayout {
                    x: 0
                    width: Math.max(0, parent.width - 10)
                    spacing: 10

                    CaptureJobPanel {
                        objectName: "diagnosticsCaptureJobPanel"
                        Layout.fillWidth: true
                        Layout.preferredHeight: 456
                        Layout.minimumHeight: 420
                        coordinator: root.captureJobCoordinator
                    }

                    InfoCard {
                        FluentPanelHeader {
                            title: Language.text("应用与系统")
                        }
                        InfoRow {
                            label: Language.text("应用版本")
                            value: Qt.application.name + " " + Qt.application.version
                        }
                        InfoRow {
                            label: Language.text("运行平台")
                            value: Qt.platform.os
                        }
                        InfoRow {
                            label: Language.text("内存占用")
                            value: monitor.memoryUsagePercent + " %"
                            mono: true
                        }
                        InfoRow {
                            label: Language.text("当前用户")
                            value: AuthManager.currentDisplayName + " · "
                                   + Language.text(AuthManager.currentRoleLabel)
                        }
                    }

                    InfoCard {
                        FluentPanelHeader {
                            title: Language.text("数据目录")
                        }
                        PathRow { label: Language.text("应用数据"); path: FileConfig.dataRoot() }
                        PathRow { label: Language.text("状态机文件"); path: FileConfig.stateMachineDir() }
                        PathRow { label: Language.text("连接目录"); path: FileConfig.connDir() }
                        PathRow { label: Language.text("脚本"); path: FileConfig.scriptDir() }
                        PathRow { label: Language.text("日志目录"); path: Logger.logDirectory }
                        PathRow {
                            label: Language.text("配方目录")
                            path: root.recipeMgr ? (root.recipeMgr.storageDirectory || "") : ""
                        }
                        PathRow {
                            label: Language.text("账号目录")
                            path: AuthManager.storageDirectory || ""
                        }
                        PathRow {
                            label: Language.text("数据库配置")
                            path: root.productionStore
                                  ? (root.productionStore.configurationPath || "") : ""
                        }
                        PathRow {
                            label: Language.text("验收配置")
                            path: root.acceptanceChecklist
                                  ? String(root.acceptanceChecklist.storagePath || "")
                                  : ""
                        }
                    }

                    InfoCard {
                        FluentPanelHeader {
                            title: Language.text("插件搜索路径")
                            meta: String(root.pluginPaths.length)
                        }
                        Repeater {
                            model: root.pluginPaths
                            delegate: Label {
                                required property string modelData
                                Layout.fillWidth: true
                                text: modelData
                                color: Theme.textSecondary
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontMicro
                                elide: Text.ElideMiddle
                            }
                        }
                        Label {
                            Layout.fillWidth: true
                            visible: root.pluginPaths.length === 0
                            text: Language.text("没有可用的插件搜索路径")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                    }

                    Item { Layout.preferredHeight: 2 }
                }
            }
        }
    }

    AcceptanceChecklistDialog {
        id: acceptanceDialog
        checklist: root.acceptanceChecklist
    }

    OcrLanguagePackDialog {
        id: ocrLanguagePackDialog
        manager: root.ocrPackManager
        canInstall: root.ocrPackCanInstall
        canConfigure: root.ocrPackCanConfigure
        autoOpen: false
        onPackInstalled: function(activeRevision) {
            root.handleOcrPackInstalled(activeRevision)
        }
    }
}
