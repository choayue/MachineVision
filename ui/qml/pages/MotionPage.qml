pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import com.lcy.core
import "../components"
import "../panels"

Item {
    id: root

    property var motionManager: null
    property var cameraManager: null
    property var workingAxes: []
    property var workingPoints: []
    property var connectionNames: []
    property int selectedAxisIndex: -1
    property int selectedPointIndex: -1
    property int revision: 0
    property int positionRevision: 0
    property bool dirty: false
    property bool captureAfterRead: false
    property string statusText: Language.text("轴配置和点位库")
    property real jogStep: 0.01
    property int jogSpeed: 0
    property string homeTargetMode: "all"

    signal cameraPageRequested()

    readonly property bool busy: motionManager ? motionManager.busy : false
    readonly property var currentPositions: {
        positionRevision
        return motionManager ? motionManager.currentPositions : ({})
    }
    readonly property int enabledAxisCount: {
        revision
        var count = 0
        for (var i = 0; i < workingAxes.length; ++i) {
            if (workingAxes[i].enabled !== false)
                ++count
        }
        return count
    }
    readonly property string headerSummary: workingAxes.length + " " + Language.text("轴")
                                            + " · " + enabledAxisCount + " " + Language.text("已使能")
                                            + " · " + workingPoints.length + " " + Language.text("个点位")
    readonly property bool faulted: motionManager !== null
                                    && String(motionManager.lastError || "") !== ""
    readonly property string headerStatusText: busy ? Language.text("运动中")
                                               : (faulted ? Language.text("异常") : Language.text("就绪"))
    readonly property string headerStatusState: busy ? "busy" : (faulted ? "fault" : "ok")
    readonly property int previewHeight: Math.max(188, Math.min(256,
                                                                 Math.round(root.height * 0.33)))

    // 关闭应用/切换账号时，未显式保存的运动配置不应静默丢失
    Component.onDestruction: {
        if (dirty && motionManager)
            saveAll()
    }

    component EditorButton: FluentActionButton {
        enabledButton: root.motionManager !== null
    }

    component FieldLabel: FluentFieldLabel {
    }

    component SectionTitle: FluentSectionTitle {
    }

    function clone(value) {
        return JSON.parse(JSON.stringify(value === undefined ? null : value))
    }

    function axisValue(key, fallback) {
        revision
        if (selectedAxisIndex < 0 || selectedAxisIndex >= workingAxes.length)
            return fallback
        var value = workingAxes[selectedAxisIndex][key]
        return value === undefined ? fallback : value
    }

    function pointValue(key, fallback) {
        revision
        if (selectedPointIndex < 0 || selectedPointIndex >= workingPoints.length)
            return fallback
        var value = workingPoints[selectedPointIndex][key]
        return value === undefined ? fallback : value
    }

    function pointCoordinate(axis, fallback) {
        revision
        if (selectedPointIndex < 0 || selectedPointIndex >= workingPoints.length)
            return fallback
        var point = workingPoints[selectedPointIndex]
        var coordinates = point.coordinates || ({})
        var key = String(axis).toUpperCase()
        var value = coordinates[key]
        if (value === undefined)
            value = point[String(axis).toLowerCase()]
        return value === undefined ? fallback : Number(value)
    }

    function markDirty(message) {
        dirty = true
        revision += 1
        statusText = message
    }

    function setAxis(key, value) {
        if (selectedAxisIndex < 0 || selectedAxisIndex >= workingAxes.length)
            return
        var next = clone(workingAxes)
        if (next[selectedAxisIndex][key] === value)
            return
        next[selectedAxisIndex][key] = value
        workingAxes = next
        markDirty(Language.text("轴参数已修改"))
    }

    function setAxisNumber(key, value) {
        var number = Number(value)
        setAxis(key, isNaN(number) ? 0 : number)
    }

    function axisConnectionChoices(current) {
        const value = String(current === undefined || current === null ? "" : current).trim()
        var result = [{ value: "", label: Language.text("直接配置"), unavailable: false }]
        if (value !== "" && connectionNames.indexOf(value) < 0) {
            result.push({
                value: value,
                label: Language.text("不可用") + " · " + value,
                unavailable: true
            })
        }
        for (var i = 0; i < connectionNames.length; ++i) {
            const name = String(connectionNames[i] || "").trim()
            if (name !== "")
                result.push({ value: name, label: name, unavailable: false })
        }
        return result
    }

    function axisConnectionChoiceIndex(options, current) {
        const value = String(current === undefined || current === null ? "" : current).trim()
        for (var i = 0; i < options.length; ++i) {
            if (String(options[i].value || "") === value)
                return i
        }
        return 0
    }

    function isAxisConnectionUnavailable(value) {
        const current = String(value === undefined || value === null ? "" : value).trim()
        return current !== "" && connectionNames.indexOf(current) < 0
    }

    function setPointField(key, value) {
        if (selectedPointIndex < 0 || selectedPointIndex >= workingPoints.length)
            return
        var next = clone(workingPoints)
        if (next[selectedPointIndex][key] === value)
            return
        next[selectedPointIndex][key] = value
        workingPoints = next
        markDirty(Language.text("点位已修改"))
    }

    function setPointCoordinate(axis, value) {
        if (selectedPointIndex < 0 || selectedPointIndex >= workingPoints.length)
            return
        var number = Number(value)
        var next = clone(workingPoints)
        var coordinates = next[selectedPointIndex].coordinates || ({})
        coordinates[String(axis).toUpperCase()] = isNaN(number) ? 0 : number
        next[selectedPointIndex].coordinates = coordinates
        next[selectedPointIndex][String(axis).toLowerCase()] = isNaN(number) ? 0 : number
        workingPoints = next
        markDirty(Language.text("点位坐标已修改"))
    }

    function batchOffsetPoints(offsets) {
        if (!offsets || workingPoints.length === 0)
            return false
        var next = clone(workingPoints)
        for (var i = 0; i < next.length; ++i) {
            var point = next[i]
            var coordinates = clone(point.coordinates || ({}))
            for (var a = 0; a < workingAxes.length; ++a) {
                var axis = String(workingAxes[a].id || "").toUpperCase()
                if (axis === "")
                    continue
                var delta = Number(offsets[axis] || 0)
                if (!isFinite(delta) || delta === 0)
                    continue
                var lower = axis.toLowerCase()
                var current = coordinates[axis]
                if (current === undefined)
                    current = point[lower]
                current = current === undefined ? 0 : Number(current)
                coordinates[axis] = current + delta
                point[lower] = current + delta
            }
            point.coordinates = coordinates
            point.x = Number(coordinates.X !== undefined ? coordinates.X : (point.x || 0))
            point.y = Number(coordinates.Y !== undefined ? coordinates.Y : (point.y || 0))
            point.z = Number(coordinates.Z !== undefined ? coordinates.Z : (point.z || 0))
            point.r = Number(coordinates.R !== undefined ? coordinates.R : (point.r || 0))
        }
        workingPoints = next
        markDirty(Language.text("已批量偏移") + " " + next.length + " " + Language.text("个点位"))
        return true
    }

    function nextAxisId() {
        var letters = ["X", "Y", "Z", "R", "A", "B", "C"]
        for (var i = 0; i < letters.length; ++i) {
            var used = false
            for (var j = 0; j < workingAxes.length; ++j) {
                if (String(workingAxes[j].id).toUpperCase() === letters[i]) {
                    used = true
                    break
                }
            }
            if (!used)
                return letters[i]
        }
        return "A" + (workingAxes.length + 1)
    }

    function makeAxis(id, index) {
        return {
            id: id,
            name: id + Language.text(" 轴"),
            enabled: true,
            simulate: true,
            connectionName: "",
            ip: "127.0.0.1",
            port: 502,
            slaveId: 1,
            positionRegister: 100 + index * 20,
            positionWords: 2,
            wordOrder: "highFirst",
            positionScale: 1,
            speedRegister: -1,
            speed: 0,
            accelerationRegister: -1,
            acceleration: 0,
            commandRegister: 200 + index,
            homeCommand: 1,
            moveCommand: 2,
            stopCommand: 3,
            doneRegister: 300 + index,
            doneValue: 1,
            alarmRegister: -1,
            alarmMask: 0,
            feedbackRegister: -1,
            timeoutMs: 30000,
            settleMs: 80,
            connectTimeoutMs: 3000
        }
    }

    function addAxis() {
        var next = clone(workingAxes)
        var axis = makeAxis(nextAxisId(), next.length)
        next.push(axis)
        workingAxes = next
        selectedAxisIndex = next.length - 1
        markDirty(Language.text("已添加轴"))
    }

    function removeSelectedAxis() {
        if (selectedAxisIndex < 0 || workingAxes.length <= 1)
            return
        var next = clone(workingAxes)
        next.splice(selectedAxisIndex, 1)
        workingAxes = next
        selectedAxisIndex = Math.min(selectedAxisIndex, next.length - 1)
        markDirty(Language.text("已删除轴"))
    }

    function addPoint() {
        var next = clone(workingPoints)
        var number = next.length + 1
        var id = "P" + number
        while (pointIndexById(id) >= 0) {
            number += 1
            id = "P" + number
        }
        next.push({
            id: id,
            name: Language.text("点位 ") + number,
            coordinates: { X: 0, Y: 0, Z: 0, R: 0 },
            x: 0, y: 0, z: 0, r: 0
        })
        workingPoints = next
        selectedPointIndex = next.length - 1
        markDirty(Language.text("已添加点位"))
    }

    function pointIndexById(id) {
        for (var i = 0; i < workingPoints.length; ++i) {
            if (String(workingPoints[i].id).toUpperCase() === String(id).toUpperCase())
                return i
        }
        return -1
    }

    function removeSelectedPoint() {
        if (selectedPointIndex < 0)
            return
        var next = clone(workingPoints)
        next.splice(selectedPointIndex, 1)
        workingPoints = next
        selectedPointIndex = Math.min(selectedPointIndex, next.length - 1)
        markDirty(Language.text("已删除点位"))
    }

    function reload() {
        if (!motionManager)
            return
        workingAxes = clone(motionManager.axes || [])
        workingPoints = clone(motionManager.points || [])
        var names = []
        var connections = motionManager.connectionManager
                ? motionManager.connectionManager.connections || [] : []
        for (var i = 0; i < connections.length; ++i) {
            if (connections[i].connectionType === "modbusTcp")
                names.push(connections[i].name)
        }
        connectionNames = names
        if (selectedAxisIndex < 0 && workingAxes.length > 0)
            selectedAxisIndex = 0
        if (selectedPointIndex < 0 && workingPoints.length > 0)
            selectedPointIndex = 0
        revision += 1
        dirty = false
    }

    function saveAll() {
        if (!motionManager)
            return false
        // 先收集全部阻塞问题：只显示第一条，其余写进运行日志，便于一次改完
        var issues = motionManager.validateConfiguration(workingAxes, workingPoints) || []
        var blocking = []
        for (var i = 0; i < issues.length; ++i) {
            if (issues[i].blocking)
                blocking.push(issues[i].text)
        }
        if (blocking.length > 0) {
            statusText = blocking[0]
            for (var j = 1; j < blocking.length; ++j)
                Logger.logWarning(Language.text("运动配置问题") + "：" + blocking[j])
            return false
        }
        if (!motionManager.saveConfiguration(workingAxes, workingPoints)) {
            statusText = motionManager.lastError
            return false
        }
        dirty = false
        statusText = Language.text("轴和点位配置已保存")
        return true
    }

    function persistIfDirty() {
        return !dirty || saveAll()
    }

    function homeAllAxes() {
        if (!persistIfDirty())
            return
        motionManager.homeAll()
        statusText = Language.text("正在执行全部轴回零")
    }

    function homeSelectedAxis() {
        if (!persistIfDirty() || selectedAxisIndex < 0)
            return
        var id = String(workingAxes[selectedAxisIndex].id)
        motionManager.homeAxis(id)
        statusText = id + Language.text(" 轴正在回零")
    }

    function moveSelectedPoint() {
        if (!persistIfDirty() || selectedPointIndex < 0)
            return
        var id = String(workingPoints[selectedPointIndex].id)
        motionManager.moveToPoint(id)
        statusText = Language.text("正在移动到点位 ") + id
    }

    function readCurrentPositions() {
        if (!persistIfDirty())
            return false
        if (!motionManager.readPositions()) {
            statusText = motionManager.lastError || Language.text("无法读取当前位置")
            return false
        }
        statusText = Language.text("正在读取当前位置")
        return true
    }

    function jogSelectedAxis(direction, continuous) {
        if (!motionManager)
            return
        if (selectedAxisIndex < 0 || selectedAxisIndex >= workingAxes.length) {
            statusText = Language.text("请先在左侧选择要点动的轴")
            return
        }
        var step = Math.abs(Number(jogStep))
        if (!(step > 0)) {
            statusText = Language.text("点动步距必须大于 0")
            return
        }
        // 点动使用的是已保存的轴配置；有未保存修改时先落盘
        if (!persistIfDirty())
            return
        var id = String(workingAxes[selectedAxisIndex].id || "").toUpperCase()
        if (!continuous && busy) {
            statusText = Language.text("请等待当前运动结束")
            return
        }
        if (!motionManager.jogAxis(id, direction * step, jogSpeed, continuous)) {
            statusText = motionManager.lastError || Language.text("点动启动失败")
            return
        }
        statusText = continuous ? Language.text("连续点动中…") : Language.text("点动中…")
    }

    function stopJog() {
        if (motionManager)
            motionManager.stopAll()
    }

    function captureCurrentPosition() {
        if (selectedPointIndex < 0)
            return
        if (!currentPositions || Object.keys(currentPositions).length === 0) {
            captureAfterRead = true
            // 同步被拒（忙/未就绪）时不会发 positionsRead，需在此复位意图
            if (!readCurrentPositions())
                captureAfterRead = false
            return
        }
        applyCurrentPositionToPoint()
    }

    function applyCurrentPositionToPoint(reportedPositions) {
        if (selectedPointIndex < 0)
            return
        var source = reportedPositions
        if (!source || Object.keys(source).length === 0)
            source = currentPositions
        var next = clone(workingPoints)
        var point = next[selectedPointIndex]
        var coordinates = clone(point.coordinates || {})
        // 遍历实际配置的轴，保留控制器未报告的轴（第 5+ 轴）坐标
        for (var i = 0; i < workingAxes.length; ++i) {
            var key = String(workingAxes[i].id).toUpperCase()
            var reported = source[key]
            if (reported === undefined)
                reported = source[key.toLowerCase()]
            if (reported !== undefined)
                coordinates[key] = Number(reported)
        }
        point.coordinates = coordinates
        point.x = Number(coordinates.X || 0)
        point.y = Number(coordinates.Y || 0)
        point.z = Number(coordinates.Z || 0)
        point.r = Number(coordinates.R || 0)
        workingPoints = next
        markDirty(Language.text("已采集当前位置到点位"))
    }

    function positionText(axisId) {
        positionRevision
        var value = currentPositions ? currentPositions[axisId] : undefined
        if (value === undefined && currentPositions)
            value = currentPositions[String(axisId).toLowerCase()]
        return value === undefined ? "--" : Number(value).toFixed(3)
    }

    function axisSummary(point) {
        var coordinates = point.coordinates || ({})
        var parts = []
        for (var i = 0; i < workingAxes.length; ++i) {
            var axisId = String(workingAxes[i].id || "").toUpperCase()
            if (axisId === "")
                continue
            var value = coordinates[axisId]
            if (value === undefined)
                value = point[axisId.toLowerCase()]
            if (value === undefined)
                value = 0
            parts.push(axisId + " " + Number(value).toFixed(2))
        }
        return parts.join("  ")
    }

    Connections {
        target: root.motionManager

        function onConfigurationChanged() {
            root.reload()
        }

        function onCurrentPositionsChanged() {
            root.positionRevision += 1
        }

        function onPositionsRead(ok, message, positions) {
            if (!ok) {
                // 读取失败即消费掉这次采集意图，避免之后某次成功读取静默改写点位
                if (root.captureAfterRead) {
                    root.captureAfterRead = false
                    root.statusText = Language.text("读取位置失败，未采集当前点位：") + message
                } else {
                    root.statusText = message
                }
                return
            }
            if (root.captureAfterRead) {
                root.captureAfterRead = false
                root.applyCurrentPositionToPoint(positions)
            } else {
                root.statusText = message || Language.text("当前位置读取完成")
            }
        }

        function onOperationFinished(action, target, ok, message) {
            root.statusText = message
            if (!ok)
                Logger.logError(Language.text("运动：") + message)
        }
    }

    Component.onCompleted: reload()

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        anchors.topMargin: 14
        anchors.bottomMargin: 12
        spacing: 10

        FluentPageHeader {
            title: Language.text("运动控制")
            section: Language.text("设备")
            subtitle: root.headerSummary + " · "
                      + (root.motionManager && root.motionManager.lastError !== ""
                         ? root.motionManager.lastError : Language.status(root.statusText))
            iconName: "motion"
            badgeTone: root.motionManager && root.motionManager.lastError !== "" ? "danger" : "accent"

            FluentStatusPill {
                status: root.headerStatusState
                text: root.headerStatusText
            }
            EditorButton {
                label: Language.text("全部回零")
                iconName: "home"
                available: root.motionManager !== null && !root.busy
                onClicked: {
                    root.homeTargetMode = "all"
                    homeConfirm.open()
                }
            }
            EditorButton {
                label: Language.text("读取位置")
                iconName: "refresh"
                available: root.motionManager !== null && !root.busy
                onClicked: root.readCurrentPositions()
            }
            EditorButton {
                label: Language.text("停止全部")
                iconName: "stop"
                danger: true
                available: root.motionManager !== null
                onClicked: root.motionManager.stopAll()
            }
            EditorButton {
                label: root.dirty ? Language.text("保存 *") : Language.text("保存")
                iconName: "save"
                primary: true
                available: root.motionManager !== null && !root.busy
                onClicked: root.saveAll()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            Rectangle {
                Layout.preferredWidth: Math.max(220, Math.min(230, root.width * 0.20))
                Layout.minimumWidth: 210
                Layout.maximumWidth: 230
                Layout.fillHeight: true
                color: Theme.panel
                radius: Theme.cardRadius
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    FluentPanelHeader {
                        title: Language.text("电机轴")
                        meta: String(root.workingAxes.length)
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 2
                        model: root.workingAxes
                        ScrollBar.vertical: FluentScrollBar { }

                        delegate: FluentListItem {
                            id: axisRow
                            required property var modelData
                            required property int index

                            width: Math.max(0, ListView.view.width - 8)
                            selected: axisRow.index === root.selectedAxisIndex
                            markStatus: axisRow.modelData.enabled === false ? "idle" : "ok"
                            title: String(axisRow.modelData.id || "") + "  "
                                   + String(axisRow.modelData.name || "")
                            subtitle: Language.text("位置 ") + root.positionText(axisRow.modelData.id)
                            tagText: axisRow.modelData.simulate ? Language.text("模拟")
                                                                 : Language.text("设备")
                            tagTone: axisRow.modelData.simulate ? "warning" : "success"
                            onActivated: {
                                root.selectedAxisIndex = axisRow.index
                                root.revision += 1
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        EditorButton {
                            Layout.fillWidth: true
                            label: Language.text("+ 轴")
                            available: root.motionManager !== null
                            onClicked: root.addAxis()
                        }
                        EditorButton {
                            Layout.fillWidth: true
                            label: Language.text("删除")
                            danger: true
                            available: root.workingAxes.length > 1
                            onClicked: root.removeSelectedAxis()
                        }
                    }

                    EditorButton {
                        Layout.fillWidth: true
                        label: Language.text("当前轴回零")
                        iconName: "home"
                        available: root.motionManager !== null && !root.busy && root.selectedAxisIndex >= 0
                        onClicked: {
                            root.homeTargetMode = "axis"
                            homeConfirm.open()
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 8

                MotionCameraPreview {
                    Layout.fillWidth: true
                    Layout.preferredHeight: root.previewHeight
                    Layout.minimumHeight: 188
                    Layout.maximumHeight: 256
                    Layout.fillHeight: false
                    cameraManager: root.cameraManager
                    active: root.visible
                    onCameraPageRequested: root.cameraPageRequested()
                }

                MotionAxisEditor {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    page: root
                }
            }

            MotionPointPanel {
                Layout.preferredWidth: 300
                Layout.minimumWidth: 300
                Layout.maximumWidth: 300
                Layout.fillHeight: true
                page: root
            }
        }
    }

    Popup {
        id: homeConfirm

        anchors.centerIn: Overlay.overlay
        width: 360
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 20

        // 统一浮层过渡：淡入 + 上浮 + 轻微放大
        FluentPopupTransition {
            id: popupTransition
            target: homeConfirm
            riseDistance: 12
        }
        enter: popupTransition.enterTransition
        exit: popupTransition.exitTransition

        contentItem: ColumnLayout {
            spacing: 12
            Label {
                Layout.fillWidth: true
                text: root.homeTargetMode === "all"
                      ? Language.text("确定全部轴回零？")
                      : Language.text("确定当前轴回零？")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("回零会让轴运动到原点，请确认设备内无人、无干涉、急停可用。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                EditorButton {
                    label: Language.text("取消")
                    onClicked: homeConfirm.close()
                }
                EditorButton {
                    label: Language.text("回零")
                    primary: true
                    onClicked: {
                        homeConfirm.close()
                        if (root.homeTargetMode === "all")
                            root.homeAllAxes()
                        else
                            root.homeSelectedAxis()
                    }
                }
            }
        }
        background: Rectangle {
            color: Theme.panel
            radius: Theme.dialogRadius
            border.color: Theme.borderStrong
            border.width: 1
            // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
            FluentElevation {
                level: "overlay"
                target: homeConfirm
            }
        }
    }
}
