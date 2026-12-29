pragma ComponentBehavior: Bound

import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    property int widgetId: 0
    property string widgetType: "image"
    property string widgetTitle: ""
    property bool editMode: false
    property int imageIndex: 0
    property var imageEngine: null
    property var dataSource: null
    // 当前物料的检测项结果（InspectionResultStore）
    property var resultStore: null
    property var cameraManager: null
    property var scriptManager: null
    property real minimumWidth: widgetType === "image" ? 160 : 240
    property real minimumHeight: widgetType === "image" ? 120 : 150
    // 由运行看板注入：返回吸附后的位置/尺寸，并由页面显示对齐参考线。
    property var snapPosition: null
    property var snapSize: null

    signal moveRequested(real x, real y)
    signal resizeRequested(real width, real height)
    signal geometryInteractionFinished()
    signal removeRequested()
    signal focusRequested()
    signal editorVisibilityChanged(bool open)

    width: 360
    height: 240
    z: dragArea.pressed || resizeArea.dragging ? 20 : 0

    Rectangle {
        anchors.fill: parent
        radius: Theme.cardRadius
        color: Theme.panel
        clip: true
        border.width: root.editMode || root.widgetType !== "image" ? 1 : 0
        border.color: root.editMode
                      ? (dragArea.pressed || resizeArea.dragging
                         ? Theme.accent : Theme.borderStrong)
                      : Theme.border

        Rectangle {
            id: header
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            // 图像窗口的标题移到图像区域内部的序号旁边，非编辑模式下不再
            // 保留一整行空白 header；编辑模式仍保留拖动/删除操作条。
            visible: root.editMode
            height: !root.editMode ? 0 : 38
            topLeftRadius: Theme.cardRadius
            topRightRadius: Theme.cardRadius
            bottomLeftRadius: 0
            bottomRightRadius: 0
            color: root.editMode ? Theme.surfaceRaised : Theme.surfaceAlt

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 1
                color: Theme.border
            }

            Label {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 12
                text: root.widgetType === "image" ? "" : Language.text(root.widgetTitle)
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                width: parent.width - (root.editMode ? 72 : 24)
            }

            // 用父坐标系位移计算拖动，避免鼠标跟随移动中的 item 时形成
            // 局部坐标反馈回路；吸附结果在释放时作为最终几何提交。
            MouseArea {
                id: dragArea
                objectName: "dashboardDragArea_" + root.widgetId
                anchors.fill: parent
                enabled: root.editMode
                preventStealing: true
                hoverEnabled: true
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor

                property point pressPoint: Qt.point(0, 0)
                property real startX: 0
                property real startY: 0
                property bool dragStarted: false

                onPressed: function(mouse) {
                    if (!root.parent)
                        return
                    pressPoint = mapToItem(root.parent, mouse.x, mouse.y)
                    startX = root.x
                    startY = root.y
                    dragStarted = false
                }

                onPositionChanged: function(mouse) {
                    if (!pressed || !root.parent)
                        return
                    var current = mapToItem(root.parent, mouse.x, mouse.y)
                    var dx = current.x - pressPoint.x
                    var dy = current.y - pressPoint.y
                    if (!dragStarted && Math.abs(dx) + Math.abs(dy) < 3)
                        return
                    dragStarted = true
                    var nextX = Math.max(0, Math.min(root.parent.width - root.width,
                                                     startX + dx))
                    var nextY = Math.max(0, Math.min(root.parent.height - root.height,
                                                     startY + dy))
                    if (root.snapPosition) {
                        var snapped = root.snapPosition(root.widgetId, nextX, nextY,
                                                        root.width, root.height)
                        if (snapped) {
                            nextX = snapped.x
                            nextY = snapped.y
                        }
                    }
                    if (Math.abs(nextX - root.x) > 0.01 || Math.abs(nextY - root.y) > 0.01)
                        root.moveRequested(nextX, nextY)
                }

                onReleased: {
                    root.geometryInteractionFinished()
                }
                onCanceled: {
                    root.geometryInteractionFinished()
                }
            }

            Rectangle {
                id: removeButton
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.rightMargin: 8
                width: 22
                height: 22
                radius: Theme.controlRadius
                visible: root.editMode
                color: removeMouse.containsMouse ? Theme.dangerSoft : "transparent"

                FluentIcon {
                    anchors.centerIn: parent
                    name: "close"
                    width: 12
                    height: 12
                    color: removeMouse.containsMouse ? Theme.danger : Theme.textSecondary
                }

                MouseArea {
                    id: removeMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.removeRequested()
                }
            }
        }

        // 按类型惰性加载：非图像部件不创建 ImageWindow（含定时器/动画）
        Loader {
            objectName: "imageLoader"
            anchors.fill: parent
            anchors.topMargin: header.height + 1
            anchors.margins: 2
            active: root.widgetType === "image"
            sourceComponent: Component {
                ImageWindow {
                    anchors.fill: parent
                    windowIndex: root.imageIndex
                    windowTitle: root.widgetTitle
                    windowScriptEngine: root.imageEngine
                    cameraManager: root.cameraManager
                    scriptManager: root.scriptManager
                    frameless: true
                    showConfigButton: !root.editMode
                    showViewerControls: true
                    showFocusButton: !root.editMode
                    onFocusRequested: root.focusRequested()
                    onEditorVisibilityChanged: function(open) {
                        root.editorVisibilityChanged(open)
                    }
                }
            }
        }

        // 表格部件仅在选中该类型时创建
        Loader {
            objectName: "tableLoader"
            anchors.fill: parent
            active: root.widgetType === "table"
            sourceComponent: Component {
            Item {
                id: tableBody
                anchors.fill: parent
                anchors.topMargin: header.height + 1
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                anchors.bottomMargin: 10
                readonly property var rows: root.resultStore ? (root.resultStore.items || []) : []
                property int okCount: 0
                property int ngCount: 0

                function refreshCounts() {
                    var ok = 0
                    var ng = 0
                    for (var i = 0; i < rows.length; ++i) {
                        if (rows[i].ok === true)
                            ++ok
                        else
                            ++ng
                    }
                    okCount = ok
                    ngCount = ng
                }

                onRowsChanged: refreshCounts()
                Component.onCompleted: refreshCounts()

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("检测结果")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Label {
                            text: "OK " + tableBody.okCount
                            color: Theme.success
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                        Label {
                            text: "NG " + tableBody.ngCount
                            color: Theme.danger
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 30
                        radius: Theme.controlRadius
                        color: Theme.tableHeader

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 7
                            anchors.rightMargin: 7
                            spacing: 4

                            Label { text: Language.text("序号"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold; Layout.preferredWidth: 28 }
                            Label { text: Language.text("检测项"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold; Layout.fillWidth: true; Layout.minimumWidth: 44; elide: Text.ElideRight }
                            Label { text: Language.text("值"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold; Layout.preferredWidth: 62; horizontalAlignment: Text.AlignRight }
                            Label { text: Language.text("单位"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold; Layout.preferredWidth: 32; horizontalAlignment: Text.AlignRight }
                            Label { text: Language.text("结果"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold; Layout.preferredWidth: 38; horizontalAlignment: Text.AlignRight }
                        }
                    }

                    ListView {
                        id: resultList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        model: tableBody.rows
                        spacing: 2

                        delegate: Rectangle {
                            id: resultRow

                            required property int index
                            required property var modelData

                            width: ListView.view.width
                            height: 31
                            radius: Theme.controlRadius
                            color: resultRow.modelData.ok !== true
                                   ? Theme.dangerSoft
                                   : (index % 2 === 0 ? Theme.tableRow : Theme.tableRowAlt)
                            border.width: resultRow.modelData.ok !== true ? 1 : 0
                            border.color: Theme.danger

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 7
                                anchors.rightMargin: 7
                                spacing: 4

                                Label {
                                    text: resultRow.index + 1
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    Layout.preferredWidth: 28
                                }
                                Label {
                                    text: resultRow.modelData.name || "-"
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                }
                                Label {
                                    text: String(resultRow.modelData.value !== undefined
                                                 ? resultRow.modelData.value : "-")
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    Layout.preferredWidth: 62
                                    horizontalAlignment: Text.AlignRight
                                    elide: Text.ElideLeft
                                }
                                Label {
                                    text: resultRow.modelData.unit || ""
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    Layout.preferredWidth: 32
                                    horizontalAlignment: Text.AlignRight
                                }
                                Label {
                                    text: resultRow.modelData.ok === true ? "OK" : "NG"
                                    color: resultRow.modelData.ok === true ? Theme.success : Theme.danger
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    font.weight: Font.DemiBold
                                    Layout.preferredWidth: 38
                                    horizontalAlignment: Text.AlignRight
                                }
                            }
                        }

                        Label {
                            anchors.centerIn: parent
                            visible: resultList.count === 0
                            text: Language.text("等待运行数据")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                    }
                }
            }
            }
        }

        // 状态部件仅在选中该类型时创建
        Loader {
            objectName: "stateLoader"
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            anchors.topMargin: (root.editMode ? header.height + 1 : 0) + 8
            anchors.bottomMargin: 9
            active: root.widgetType === "state"
            sourceComponent: Component {
            Item {
                id: stateBody
                anchors.fill: parent
                readonly property bool active: root.dataSource ? root.dataSource.running === true : false
                readonly property bool busy: root.dataSource ? root.dataSource.actionBusy === true : false
                readonly property bool faulted: root.dataSource ? root.dataSource.faulted === true : false
                readonly property bool loaded: root.dataSource ? root.dataSource.loaded === true : false
                readonly property int pointIndex: root.dataSource ? root.dataSource.currentPointIndex : 0
                readonly property int totalPoints: root.dataSource ? root.dataSource.pointCount : 0
                readonly property real progress: totalPoints > 0
                                              ? Math.max(0, Math.min(1, pointIndex / totalPoints))
                                              : 0
                readonly property string statusLabel: faulted ? Language.text("故障锁存")
                                                     : busy ? Language.text("执行动作")
                                                     : active ? Language.text("运行中")
                                                     : loaded ? Language.text("已停止")
                                                     : Language.text("未加载")
                readonly property color statusColor: faulted ? Theme.danger
                                                   : busy ? Theme.warning
                                                   : active ? Theme.success
                                                   : Theme.textMuted
                readonly property string stateTitle: {
                    if (!root.dataSource || !stateBody.loaded)
                        return Language.text("未加载状态机")
                    var title = root.dataSource.currentStateTitle
                            || root.dataSource.currentState
                    return title ? Language.text(title) : "—"
                }
                readonly property string stateId: stateBody.loaded
                                                  && root.dataSource
                                                  && root.dataSource.currentState
                                                  ? String(root.dataSource.currentState)
                                                  : "—"
                readonly property string actionText: !stateBody.loaded
                                                     ? "—"
                                                     : stateBody.busy
                                                       ? Language.text("执行中")
                                                       : Language.text("等待事件")

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        FluentStateMark {
                            Layout.alignment: Qt.AlignVCenter
                            size: 9
                            status: stateBody.faulted ? "fault"
                                    : stateBody.active
                                      ? (stateBody.busy ? "busy" : "run")
                                      : stateBody.loaded ? "stop" : "idle"
                            pulse: stateBody.busy
                        }

                        Label {
                            Layout.fillWidth: true
                            text: root.dataSource
                                  ? (Language.text(root.dataSource.machineName) || Language.text("状态机"))
                                  : Language.text("状态机")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.4
                            elide: Text.ElideRight
                        }
                        Label {
                            text: stateBody.statusLabel
                            color: stateBody.statusColor
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        text: stateBody.stateTitle
                        color: stateBody.faulted ? Theme.danger
                               : stateBody.active ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSubtitle
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                        horizontalAlignment: Text.AlignLeft

                        Behavior on color { ColorAnimation { duration: Theme.motionNormal } }
                    }

                    Label {
                        Layout.fillWidth: true
                        text: stateBody.stateId
                        color: stateBody.loaded ? Theme.data : Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 4
                        Layout.topMargin: 2
                        radius: Theme.radiusSmall
                        color: Theme.border

                        Rectangle {
                            width: parent.width * stateBody.progress
                            height: parent.height
                            radius: Theme.radiusSmall
                            color: Theme.data
                            opacity: 0.55
                            Behavior on width { NumberAnimation { duration: Theme.motionNormal; easing.type: Theme.easingEnter } }
                        }

                        Rectangle {
                            id: flowDot
                            width: 18
                            height: parent.height
                            radius: Theme.radiusSmall
                            color: Theme.data
                            opacity: stateBody.active ? 1 : 0

                            SequentialAnimation on x {
                                running: stateBody.active && Theme.motionEnabled
                                loops: Animation.Infinite
                                NumberAnimation {
                                    from: 0
                                    to: Math.max(0, flowDot.parent.width - flowDot.width)
                                    duration: Theme.motionSlow
                                    easing.type: Theme.easingPulse
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Layout.topMargin: 1

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Label { text: Language.text("点位进度"); color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontMicro }
                            Label {
                                text: stateBody.totalPoints > 0
                                      ? stateBody.pointIndex + " / " + stateBody.totalPoints
                                      : "—"
                                color: Theme.textPrimary
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                        }
                        Rectangle {
                            Layout.preferredWidth: 1
                            Layout.preferredHeight: 26
                            color: Theme.lineSoft
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Label { text: Language.text("当前动作"); color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontMicro }
                            Label {
                                Layout.fillWidth: true
                                text: stateBody.actionText
                                color: stateBody.busy ? Theme.warning : Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }
                }

                Rectangle {
                    id: transitionFlash
                    anchors.fill: parent
                    radius: Theme.controlRadius
                    color: "transparent"
                    border.width: 2
                    border.color: Theme.accent
                    opacity: 0

                    SequentialAnimation {
                        id: flashAnimation
                        NumberAnimation { target: transitionFlash; property: "opacity"; from: 0; to: 1; duration: Theme.motionFast }
                        NumberAnimation { target: transitionFlash; property: "opacity"; from: 1; to: 0; duration: Theme.motionNormal }
                    }
                }

                Connections {
                    target: root.dataSource

                    function onTransitionTriggered(fromState, toState, event) {
                        flashAnimation.restart()
                    }
                }
            }
            }
        }
    }

    Rectangle {
        id: resizeHandle
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 3
        width: 20
        height: 20
        radius: Theme.controlRadius
        visible: root.editMode
        color: resizeArea.dragging ? Theme.accent : (resizeArea.containsMouse ? Theme.borderStrong : Theme.surfaceRaised)

        Label {
            anchors.centerIn: parent
            text: "⌟"
            color: Theme.textSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontBody
        }

        MouseArea {
            id: resizeArea
            objectName: "dashboardResizeArea_" + root.widgetId

            property point pressPoint: Qt.point(0, 0)
            property real startWidth: 0
            property real startHeight: 0
            property bool resizeStarted: false
            readonly property bool dragging: pressed

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.SizeFDiagCursor

            onPressed: function(mouse) {
                pressPoint = root.parent
                        ? mapToItem(root.parent, mouse.x, mouse.y)
                        : Qt.point(mouse.x, mouse.y)
                startWidth = root.width
                startHeight = root.height
                resizeStarted = false
            }

            onPositionChanged: function(mouse) {
                if (!pressed || !root.parent)
                    return
                var current = mapToItem(root.parent, mouse.x, mouse.y)
                var dx = current.x - pressPoint.x
                var dy = current.y - pressPoint.y
                if (!resizeStarted && Math.abs(dx) + Math.abs(dy) < 3)
                    return
                resizeStarted = true
                var nextWidth = Math.max(root.minimumWidth,
                                         Math.min(root.parent.width - root.x,
                                                  startWidth + dx))
                var nextHeight = Math.max(root.minimumHeight,
                                          Math.min(root.parent.height - root.y,
                                                   startHeight + dy))
                if (root.snapSize) {
                    var snapped = root.snapSize(root.widgetId, root.x, root.y,
                                                nextWidth, nextHeight)
                    if (snapped) {
                        nextWidth = snapped.width
                        nextHeight = snapped.height
                    }
                }
                if (Math.abs(nextWidth - root.width) > 0.01
                        || Math.abs(nextHeight - root.height) > 0.01)
                    root.resizeRequested(nextWidth, nextHeight)
            }

            onReleased: {
                root.geometryInteractionFinished()
            }
            onCanceled: {
                root.geometryInteractionFinished()
            }
        }
    }
}
