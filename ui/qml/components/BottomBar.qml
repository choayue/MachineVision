import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.systemMonitor
import com.lcy.core
import com.lcy.authManager
pragma ComponentBehavior: Bound

// 底部状态栏 —— 左侧系统资源，中间应用状态（级别色点 + 最近状态文本），
// 右侧关键状态摘要（用户 / 生产数据 / 状态机）与版本号。
Item {
    id: root

    // 由主窗口注入的应用对象；为 null 时显示"未启用/未加载"
    property var productionStore: null
    property var stateMachineRunner: null

    // 操作员看到告警后可以一键跳到诊断页
    signal diagnosticsRequested()

    SystemMonitor {
        id: sysMonitor
    }


    component ResourceMeter: RowLayout {
        id: meter
        property string title: ""
        property int percent: 0

        spacing: 4
        Layout.alignment: Qt.AlignVCenter
        visible: percent >= 0

        Label {
            text: meter.title
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            color: Theme.textMuted
            font.letterSpacing: 0.3
        }
        Rectangle {
            Layout.preferredWidth: 42
            Layout.preferredHeight: 2
            radius: 0
            color: Theme.border

            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: meter.percent <= 0
                       ? 0
                       : Math.max(2, parent.width * Math.min(1, meter.percent / 100))
                radius: 0
                color: meter.percent > 80 ? Theme.danger
                       : meter.percent > 60 ? Theme.warning : Theme.data
                Behavior on width { NumberAnimation { duration: Theme.motionSlow; easing.type: Theme.easingEnter } }
                Behavior on color { ColorAnimation { duration: Theme.motionSlow } }
            }
        }
        Label {
            text: meter.percent + "%"
            font.family: Theme.fontFamilyMono
            font.pixelSize: Theme.fontCaption
            font.weight: Font.Medium
            color: meter.percent > 80 ? Theme.danger
                   : meter.percent > 60 ? Theme.warning : Theme.textSecondary
        }
    }

    Component.onCompleted: Logger.setStatus("状态栏初始化完成")

    // 状态级别 → 颜色/动画：info 用强调色并呼吸，warning/error 静态醒目
    readonly property color statusColor: {
        switch (Logger.statusLevel) {
        case "warning": return Theme.warning
        case "error":
        case "critical": return Theme.danger
        case "success": return Theme.success
        default: return Theme.accent
        }
    }
    readonly property bool statusBusy: Logger.statusLevel === "info"

    readonly property bool databaseEnabled: productionStore ? productionStore.enabled === true : false
    readonly property bool databaseConnected: productionStore ? productionStore.connected === true : false
    readonly property bool databaseConnecting: productionStore ? productionStore.connecting === true : false
    readonly property int databasePending: productionStore ? productionStore.pendingCount : 0

    readonly property string machineText: {
        if (!stateMachineRunnerVisible())
            return Language.text("未加载")
        if (stateMachineRunner.running === true)
            return stateMachineRunner.actionBusy === true
                    ? Language.text("动作执行中") : Language.text("运行中")
        return stateMachineRunner.loaded === true
                ? Language.text("已停止") : Language.text("未加载")
    }
    readonly property color machineColor: {
        if (!stateMachineRunnerVisible())
            return Theme.textMuted
        if (stateMachineRunner.faulted === true)
            return Theme.danger
        if (stateMachineRunner.running === true)
            return Theme.success
        return stateMachineRunner.loaded === true ? Theme.textSecondary : Theme.textMuted
    }
    readonly property string machineStatus: {
        if (!stateMachineRunnerVisible())
            return "idle"
        if (stateMachineRunner.faulted === true)
            return "fault"
        if (stateMachineRunner.running === true)
            return "run"
        return stateMachineRunner.loaded === true ? "stop" : "idle"
    }
    readonly property string statusShape: {
        switch (Logger.statusLevel) {
        case "error":
        case "critical":
            return "fault"
        case "warning":
            return "busy"
        case "success":
            return "run"
        default:
            return "idle"
        }
    }
    // ---- 状态详情：底栏只显示首行摘要，完整文本在底栏上方的浮层里滚动查看 ----
    readonly property string statusDetailText: Language.status(Logger.statusText || "")
    readonly property string statusDetailFirstLine: {
        var text = root.statusDetailText.replace(/\r\n?/g, "\n").trim()
        var breakIndex = text.indexOf("\n")
        return (breakIndex >= 0 ? text.slice(0, breakIndex) : text).trim()
    }
    readonly property string statusDetailExtraText: {
        var text = root.statusDetailText.replace(/\r\n?/g, "\n").trim()
        var breakIndex = text.indexOf("\n")
        return breakIndex >= 0 ? text.slice(breakIndex + 1).trim() : ""
    }
    readonly property bool statusHasMoreLines: root.statusDetailExtraText !== ""
    readonly property string statusDetailTitle: {
        switch (Logger.statusLevel) {
        case "error":
        case "critical":
            return Language.text("错误详情")
        case "warning":
            return Language.text("告警详情")
        default:
            return Language.text("状态详情")
        }
    }
    readonly property color statusDetailTone: {
        switch (Logger.statusLevel) {
        case "error":
        case "critical":
            return Theme.danger
        case "warning":
            return Theme.warning
        default:
            return Theme.textPrimary
        }
    }
    readonly property bool statusHasAlerts: Logger.errorCount > 0 || Logger.warningCount > 0
    readonly property int statusDetailMaxHeight: {
        var windowHeight = Overlay.overlay ? Overlay.overlay.height : 720
        return Math.max(72, Math.min(176, windowHeight - 160))
    }
    readonly property bool statusDetailScrollable:
        statusDetailScroll.contentHeight + 2 > root.statusDetailMaxHeight
    property bool statusDetailCopied: false
    property bool statusDetailPressedWithPopup: false

    function openStatusDetail() {
        if (root.statusDetailText === "")
            return
        root.statusDetailCopied = false
        statusDetailPopup.open()
    }

    function toggleStatusDetail() {
        if (statusDetailPopup.opened)
            statusDetailPopup.close()
        else
            root.openStatusDetail()
    }

    function copyStatusDetail() {
        statusClipboard.text = root.statusDetailText
        statusClipboard.selectAll()
        statusClipboard.copy()
        root.statusDetailCopied = true
        statusCopyResetTimer.restart()
    }

    readonly property string machineTooltip: {
        if (!stateMachineRunnerVisible())
            return Language.text("未加载状态机")
        return Language.text("状态机状态") + "：" + machineText
    }

    function stateMachineRunnerVisible() {
        return stateMachineRunner !== null && stateMachineRunner !== undefined
    }

    // 紧凑状态摘要：色点 + 短文本 + 悬停提示
    component StatusChip: Item {
        id: chip
        property string status: "idle"
        property color dotColor: Theme.textMuted
        property string text: ""
        property string tooltip: ""
        property bool clickable: false
        signal clicked()

        Layout.alignment: Qt.AlignVCenter
        implicitWidth: chipRow.implicitWidth
        implicitHeight: chipRow.implicitHeight
        // 可点击芯片补键盘/读屏器支持；不可点击时保持 NoRole 不抢焦点
        Accessible.role: clickable ? Accessible.Button : Accessible.NoRole
        Accessible.name: chip.text
        Accessible.onPressAction: if (chip.clickable) chip.clicked()
        activeFocusOnTab: chip.clickable
        Keys.onReturnPressed: if (chip.clickable) chip.clicked()
        Keys.onSpacePressed: if (chip.clickable) chip.clicked()

        RowLayout {
            id: chipRow
            anchors.fill: parent
            spacing: 5

            FluentStateMark {
                Layout.preferredWidth: 9
                Layout.preferredHeight: 9
                Layout.alignment: Qt.AlignVCenter
                size: 8
                status: chip.status
                color: chip.dotColor
            }
            Label {
                text: chip.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                color: Theme.textSecondary
                elide: Text.ElideRight
                Layout.maximumWidth: 150
            }
        }
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: chip.clickable ? Qt.LeftButton : Qt.NoButton
            cursorShape: chip.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: chip.clicked()
            ToolTip.visible: containsMouse && chip.tooltip !== ""
            ToolTip.delay: 400
            ToolTip.text: chip.tooltip
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.header

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 1
            color: Theme.border
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            anchors.topMargin: 1
            spacing: Theme.spacingMd

            // ---- 左：CPU / 内存 / 磁盘 ----
            RowLayout {
                spacing: 10
                Layout.alignment: Qt.AlignVCenter

                ResourceMeter { title: "CPU"; percent: sysMonitor.cpuUsagePercent }
                ResourceMeter { title: Language.text("内存"); percent: sysMonitor.memoryUsagePercent }
                ResourceMeter { title: Language.text("磁盘"); percent: sysMonitor.diskUsagePercent }
            }

            Rectangle {
                Layout.preferredWidth: 1
                Layout.preferredHeight: 14
                color: Theme.border
            }

            // ---- 中：应用状态（首行摘要；被截断或多行时可点击展开滚动查看）----
            AbstractButton {
                id: statusArea
                objectName: "statusArea"
                Layout.fillWidth: true
                Layout.preferredHeight: 22
                Layout.alignment: Qt.AlignVCenter
                padding: 0
                leftPadding: 5
                rightPadding: 5
                hoverEnabled: true
                focusPolicy: statusArea.hasDetail ? Qt.StrongFocus : Qt.NoFocus
                activeFocusOnTab: statusArea.hasDetail

                readonly property bool hasDetail: root.statusHasMoreLines || statusLabel.truncated

                Accessible.role: hasDetail ? Accessible.Button : Accessible.NoRole
                Accessible.name: root.statusDetailFirstLine
                Accessible.description: hasDetail ? Language.text("点击查看完整信息") : ""
                Accessible.onPressAction: if (hasDetail) root.toggleStatusDetail()

                HoverHandler {
                    cursorShape: statusArea.hasDetail ? Qt.PointingHandCursor : Qt.ArrowCursor
                }
                onPressed: root.statusDetailPressedWithPopup = statusDetailPopup.opened
                onClicked: {
                    if (root.statusDetailPressedWithPopup)
                        statusDetailPopup.close()
                    else if (statusArea.hasDetail)
                        root.openStatusDetail()
                }
                // AbstractButton 自带空格激活，但回车在 Basic 风格下不触发点击。
                Keys.onReturnPressed: if (statusArea.hasDetail) root.toggleStatusDetail()
                Keys.onEnterPressed: if (statusArea.hasDetail) root.toggleStatusDetail()

                ToolTip.visible: hovered && hasDetail
                ToolTip.delay: 450
                ToolTip.text: Language.text("点击查看完整信息")

                background: Rectangle {
                    radius: Theme.controlRadius
                    color: statusArea.hovered && statusArea.hasDetail ? Theme.hover : "transparent"

                    Behavior on color { ColorAnimation { duration: Theme.motionFast } }

                    Rectangle {
                        objectName: "statusAreaFocusRing"
                        anchors.fill: parent
                        radius: parent.radius
                        color: "transparent"
                        visible: statusArea.visualFocus
                        border.width: Theme.focusRingWidth
                        border.color: Theme.focusRingOuter
                    }
                }

                contentItem: RowLayout {
                    spacing: 6

                    FluentStateMark {
                        id: statusDot
                        objectName: "statusDot"
                        Layout.preferredWidth: 8
                        Layout.preferredHeight: 8
                        Layout.alignment: Qt.AlignVCenter
                        size: 8
                        status: root.statusShape
                        color: root.statusColor
                        pulse: root.statusBusy
                    }

                    Label {
                        id: statusLabel
                        objectName: "statusLabel"
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        text: root.statusDetailFirstLine
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        color: Logger.statusLevel === "warning"
                               || Logger.statusLevel === "error"
                               || Logger.statusLevel === "critical"
                               ? root.statusColor : Theme.textSecondary
                        wrapMode: Text.NoWrap
                        maximumLineCount: 1
                        elide: Text.ElideRight
                        verticalAlignment: Text.AlignVCenter
                    }

                    FluentIcon {
                        objectName: "statusDetailIndicator"
                        visible: statusArea.hasDetail
                        name: "chevronUp"
                        color: statusArea.hovered ? Theme.textSecondary : Theme.textMuted
                        Layout.preferredWidth: 12
                        Layout.preferredHeight: 12
                        Layout.alignment: Qt.AlignVCenter
                    }
                }
            }

            Rectangle {
                Layout.preferredWidth: 1
                Layout.preferredHeight: 14
                color: Theme.border
            }

            // ---- 右：关键状态摘要 ----
            RowLayout {
                spacing: 10
                Layout.alignment: Qt.AlignVCenter

                StatusChip {
                    objectName: "errorChip"
                    visible: Logger.errorCount > 0 || Logger.warningCount > 0
                    status: Logger.errorCount > 0 ? "fault" : "busy"
                    dotColor: Logger.errorCount > 0 ? Theme.danger : Theme.warning
                    text: Logger.errorCount > 0
                          ? Language.text("错误") + " " + Logger.errorCount
                          : Language.text("警告") + " " + Logger.warningCount
                    tooltip: Language.text("点击打开诊断页")
                    clickable: AuthManager.can("system.diagnose")
                    onClicked: {
                        statusDetailPopup.close()
                        root.diagnosticsRequested()
                    }
                }

                StatusChip {
                    objectName: "userChip"
                    visible: AuthManager.authenticated
                    status: "run"
                    dotColor: Theme.data
                    text: AuthManager.currentDisplayName !== ""
                          ? AuthManager.currentDisplayName : AuthManager.currentUsername
                    tooltip: Language.text("当前用户") + "：" + AuthManager.currentUsername
                             + " · " + Language.status(AuthManager.currentRoleLabel)
                }

                StatusChip {
                    objectName: "databaseChip"
                    status: !root.databaseEnabled ? "offline"
                            : root.databasePending > 0 ? "busy"
                            : root.databaseConnected ? "run"
                            : root.databaseConnecting ? "busy"
                            : "offline"
                    dotColor: !root.databaseEnabled ? Theme.textMuted
                             : root.databasePending > 0 ? Theme.warning
                             : root.databaseConnected ? Theme.success
                             : root.databaseConnecting ? Theme.warning
                             : Theme.danger
                    text: !root.databaseEnabled ? Language.text("生产数据关闭")
                          : root.databasePending > 0
                            ? Language.text("待写入") + " " + root.databasePending
                            : root.databaseConnected ? Language.text("数据库已连接")
                            : root.databaseConnecting ? Language.text("数据库连接中")
                            : Language.text("数据库离线")
                    tooltip: root.productionStore
                             ? (root.productionStore.statusText || "") + (root.productionStore.lastError
                                ? "\n" + root.productionStore.lastError : "")
                             : Language.text("生产数据未启用")
                }

                StatusChip {
                    objectName: "machineChip"
                    status: root.machineStatus
                    dotColor: root.machineColor
                    text: root.machineText
                    tooltip: root.machineTooltip
                }
            }

            Rectangle {
                Layout.preferredWidth: 1
                Layout.preferredHeight: 14
                color: Theme.border
            }

            Label {
                text: "v0.1"
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontMicro
                color: Theme.textMuted
                Layout.alignment: Qt.AlignVCenter
            }
        }
    }

    // 完整状态 / 错误文本：底栏上方浮层，长文本封顶后内部滚动，
    // 支持选中、复制与跳转诊断页；Esc 或点击空白处关闭。
    Popup {
        id: statusDetailPopup

        FluentPopupTransition {
            id: statusDetailTransition
            target: statusDetailPopup
            riseDistance: 6
        }
        enter: statusDetailTransition.enterTransition
        exit: statusDetailTransition.exitTransition

        objectName: "statusDetailPopup"
        parent: root
        width: Math.min(560, Math.max(300, root.width - 16))
        x: {
            var anchor = statusArea.mapToItem(root, 0, 0).x
            return Math.max(8, Math.min(anchor, Math.max(8, root.width - width - 8)))
        }
        y: -height - 6
        padding: 12
        modal: false
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        onOpened: {
            root.statusDetailCopied = false
            Qt.callLater(function() {
                if (statusDetailScroll.contentItem)
                    statusDetailScroll.contentItem.contentY = 0
            })
        }
        onClosed: {
            statusCopyResetTimer.stop()
            root.statusDetailCopied = false
        }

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

                FluentStateMark {
                    Layout.preferredWidth: 9
                    Layout.preferredHeight: 9
                    Layout.alignment: Qt.AlignVCenter
                    size: 9
                    status: root.statusShape
                    color: root.statusColor
                }

                Label {
                    objectName: "statusDetailTitle"
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    text: root.statusDetailTitle
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTable
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.5
                    elide: Text.ElideRight
                }

                FluentButton {
                    objectName: "statusDetailCopyButton"
                    compact: true
                    kind: "subtle"
                    iconName: "copy"
                    label: root.statusDetailCopied
                           ? Language.text("已复制") : Language.text("复制")
                    onClicked: root.copyStatusDetail()
                }

                FluentButton {
                    objectName: "statusDetailCloseButton"
                    compact: true
                    kind: "subtle"
                    iconName: "close"
                    onClicked: statusDetailPopup.close()
                    ToolTip.visible: hovered
                    ToolTip.delay: 450
                    ToolTip.text: Language.text("关闭")
                }
            }

            Rectangle {
                id: statusDetailFrame
                objectName: "statusDetailFrame"
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(
                    Math.max(statusDetailScroll.contentHeight + 2, 44),
                    root.statusDetailMaxHeight)
                clip: true
                radius: Theme.controlRadius
                color: Theme.editor
                border.width: 1
                border.color: Theme.border

                ScrollView {
                    id: statusDetailScroll
                    objectName: "statusDetailScroll"
                    anchors.fill: parent
                    anchors.margins: 1
                    clip: true
                    contentWidth: availableWidth
                    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                    ScrollBar.vertical: FluentScrollBar {
                        objectName: "statusDetailScrollBar"
                    }

                    ColumnLayout {
                        width: statusDetailScroll.availableWidth
                        spacing: 6

                        Text {
                            objectName: "statusDetailSummary"
                            Layout.fillWidth: true
                            Layout.leftMargin: 10
                            Layout.rightMargin: 10
                            Layout.topMargin: 8
                            Layout.bottomMargin: root.statusHasMoreLines ? 0 : 8
                            text: root.statusDetailFirstLine
                            color: root.statusDetailTone
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontTable
                            lineHeight: 18
                            lineHeightMode: Text.FixedHeight
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            textFormat: Text.PlainText
                        }

                        Text {
                            objectName: "statusDetailExtra"
                            Layout.fillWidth: true
                            Layout.leftMargin: 10
                            Layout.rightMargin: 10
                            Layout.topMargin: 0
                            Layout.bottomMargin: 8
                            visible: root.statusHasMoreLines
                            text: root.statusDetailExtraText
                            color: Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontCaption
                            lineHeight: 16
                            lineHeightMode: Text.FixedHeight
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            textFormat: Text.PlainText
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                visible: root.statusDetailScrollable || statusDetailDiagnosticsButton.visible

                Label {
                    objectName: "statusDetailHint"
                    visible: root.statusDetailScrollable
                    text: Language.text("滚动查看完整内容")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }

                Item { Layout.fillWidth: true }

                FluentButton {
                    id: statusDetailDiagnosticsButton
                    objectName: "statusDetailDiagnosticsButton"
                    compact: true
                    kind: "secondary"
                    iconName: "diagnostics"
                    label: Language.text("打开诊断页")
                    visible: root.statusHasAlerts && AuthManager.can("system.diagnose")
                    onClicked: {
                        statusDetailPopup.close()
                        root.diagnosticsRequested()
                    }
                }
            }
        }
    }

    // TextEdit.copy() 需要真实的文本控件；离屏保存，不参与布局。
    TextEdit {
        id: statusClipboard
        visible: false
        width: 1
        height: 1
        readOnly: true
    }

    Timer {
        id: statusCopyResetTimer
        interval: 1400
        onTriggered: root.statusDetailCopied = false
    }

}
