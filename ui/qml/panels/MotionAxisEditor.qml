pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"

// 运动页中间的「轴参数 / 寄存器映射」表单。
// 通过 page 属性读取选中轴与连接列表，写回也走页面函数。
Rectangle {
    id: panel

    property var page: null

    // 避免根物件带上 ScrollView 内容的隐式尺寸，在 RowLayout 里被压缩
    implicitWidth: 0
    implicitHeight: 0

    readonly property string selectedConnectionName: {
        panel.page ? panel.page.revision : 0
        return panel.page ? String(panel.page.axisValue("connectionName", "")) : ""
    }
    readonly property bool usingNamedConnection: selectedConnectionName !== ""
    readonly property var selectedConnection: {
        panel.page ? panel.page.revision : 0
        if (!panel.page || !panel.page.motionManager)
            return null
        var manager = panel.page.motionManager.connectionManager
        var connections = manager ? manager.connections || [] : []
        for (var i = 0; i < connections.length; ++i) {
            if (connections[i] && String(connections[i].name || "") === panel.selectedConnectionName)
                return connections[i]
        }
        return null
    }

    function effectiveIp() {
        if (panel.usingNamedConnection)
            return panel.selectedConnection ? String(panel.selectedConnection.ipAddress || "") : ""
        return String(panel.page ? panel.page.axisValue("ip", "127.0.0.1") : "")
    }

    function effectivePort() {
        if (panel.usingNamedConnection)
            return panel.selectedConnection ? Number(panel.selectedConnection.port || 502) : 502
        return Number(panel.page ? panel.page.axisValue("port", 502) : 502)
    }

    function effectiveSlaveId() {
        if (panel.usingNamedConnection)
            return panel.selectedConnection ? Number(panel.selectedConnection.slaveId || 1) : 1
        return Number(panel.page ? panel.page.axisValue("slaveId", 1) : 1)
    }

    component FieldLabel: FluentFieldLabel {
    }

    color: Theme.panel
    radius: Theme.cardRadius
    border.width: 1
    border.color: Theme.border

    ScrollView {
        id: axisScroll
        anchors.fill: parent
        anchors.margins: 12
        clip: true
        contentWidth: availableWidth
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical: FluentScrollBar { }

        ColumnLayout {
            width: Math.max(0, axisScroll.availableWidth - 10)
            spacing: 10

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: jogColumn.implicitHeight
                color: "transparent"

                ColumnLayout {
                    id: jogColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    spacing: 6

                    FluentPanelHeader {
                        Layout.fillWidth: true
                        title: Language.text("点动")
                        meta: Language.text("作用轴") + " "
                              + (panel.page.selectedAxisIndex >= 0
                                 ? String(panel.page.axisValue("id", "")) : "--")

                        // 始终保留按钮槽位，避免运行态按钮出现时撑高标题行、
                        // 把下方参数区向下顶动。
                        Item {
                            objectName: "motionJogStopSlot"
                            Layout.preferredWidth: 58
                            Layout.preferredHeight: 24

                            FluentButton {
                                objectName: "motionJogStopButton"
                                anchors.centerIn: parent
                                width: 58
                                height: 24
                                compact: true
                                kind: "danger"
                                iconName: "stop"
                                label: Language.text("停止")
                                visible: panel.page.busy
                                onClicked: panel.page.stopJog()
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
                        spacing: 8
                        FieldLabel { text: Language.text("步距") }
                        FluentTextField {
                            id: jogStepField
                            objectName: "motionJogStepField"
                            property bool edited: false
                            Layout.preferredWidth: 96
                            Layout.preferredHeight: 32
                            horizontalAlignment: TextInput.AlignLeft
                            Binding on text {
                                value: Number(panel.page.jogStep).toFixed(3)
                                when: !jogStepField.activeFocus
                                restoreMode: Binding.RestoreNone
                            }
                            onTextEdited: edited = true
                            onEditingFinished: {
                                if (!edited)
                                    return
                                edited = false
                                const value = Math.abs(Number(text))
                                panel.page.jogStep = isFinite(value) && value > 0 ? value : 0.01
                            }
                        }
                        Label {
                            text: "mm"
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                        Item { Layout.fillWidth: true }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        FieldLabel { text: Language.text("速度") }
                        FluentTextField {
                            id: jogSpeedField
                            objectName: "motionJogSpeedField"
                            Layout.preferredWidth: 72
                            Layout.preferredHeight: 32
                            horizontalAlignment: TextInput.AlignLeft
                            Binding on text {
                                value: String(panel.page.jogSpeed)
                                when: !jogSpeedField.activeFocus
                                restoreMode: Binding.RestoreNone
                            }
                            onEditingFinished: {
                                var value = Math.round(Number(text))
                                panel.page.jogSpeed = isNaN(value) || value < 0 ? 0 : value
                            }
                        }
                        Label {
                            text: Language.text("0=轴配置")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                        Item { Layout.fillWidth: true }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        FluentButton {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            compact: true
                            label: "− " + Language.text("单步")
                            available: !panel.page.busy && panel.page.selectedAxisIndex >= 0
                            onClicked: panel.page.jogSelectedAxis(-1, false)
                        }
                        FluentButton {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            compact: true
                            label: "+ " + Language.text("单步")
                            available: !panel.page.busy && panel.page.selectedAxisIndex >= 0
                            onClicked: panel.page.jogSelectedAxis(1, false)
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        FluentButton {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            compact: true
                            label: "− " + Language.text("连续")
                            available: panel.page.selectedAxisIndex >= 0
                            onPressed: panel.page.jogSelectedAxis(-1, true)
                            onReleased: panel.page.stopJog()
                        }
                        FluentButton {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            compact: true
                            label: "+ " + Language.text("连续")
                            available: panel.page.selectedAxisIndex >= 0
                            onPressed: panel.page.jogSelectedAxis(1, true)
                            onReleased: panel.page.stopJog()
                        }
                    }
                }
            }

            Rectangle {
                objectName: "motionAxisParamsSection"
                Layout.fillWidth: true
                Layout.preferredHeight: axisParamsColumn.implicitHeight
                color: "transparent"

                ColumnLayout {
                    id: axisParamsColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    spacing: 6

                    FluentPanelHeader {
                        Layout.fillWidth: true
                        title: Language.text("轴参数")
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: width < 620 ? 2 : 4
                        columnSpacing: 10
                        rowSpacing: 6

                        FieldLabel { text: Language.text("轴 ID") }
                        FluentTextField {
                            id: axisIdField
                            objectName: "motionAxisIdField"
                            property bool editing: false
                            property string editingAxisId: ""
                            Layout.preferredWidth: Theme.fieldMediumWidth
                            Layout.maximumWidth: Theme.fieldMediumWidth
                            Layout.fillWidth: false
                            compact: true
                            onActiveFocusChanged: {
                                if (activeFocus) {
                                    editing = true
                                    editingAxisId = String(panel.page.axisValue("id", ""))
                                } else if (editing) {
                                    var value = text
                                    var sameAxis = editingAxisId === String(panel.page.axisValue("id", ""))
                                    editing = false
                                    if (sameAxis)
                                        panel.page.setAxis("id", value.trim().toUpperCase())
                                }
                            }
                            Binding on text {
                                value: panel.page.axisValue("id", "")
                                when: !axisIdField.editing
                                restoreMode: Binding.RestoreNone
                            }
                        }
                        FieldLabel { text: Language.text("显示名称") }
                        FluentTextField {
                            id: axisNameField
                            objectName: "motionAxisNameField"
                            property bool editing: false
                            property string editingAxisId: ""
                            Layout.preferredWidth: Theme.fieldMediumWidth
                            Layout.maximumWidth: Theme.fieldMediumWidth
                            Layout.fillWidth: false
                            compact: true
                            onActiveFocusChanged: {
                                if (activeFocus) {
                                    editing = true
                                    editingAxisId = String(panel.page.axisValue("id", ""))
                                } else if (editing) {
                                    var value = text
                                    var sameAxis = editingAxisId === String(panel.page.axisValue("id", ""))
                                    editing = false
                                    if (sameAxis)
                                        panel.page.setAxis("name", value)
                                }
                            }
                            Binding on text {
                                value: panel.page.axisValue("name", "")
                                when: !axisNameField.editing
                                restoreMode: Binding.RestoreNone
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 18
                        FieldLabel { text: Language.text("启用") }
                        FluentSwitch {
                            Layout.preferredWidth: 40
                            Layout.preferredHeight: 22
                            checked: Boolean(panel.page.axisValue("enabled", true))
                            onToggled: panel.page.setAxis("enabled", checked)
                        }
                        FieldLabel { text: Language.text("模拟轴") }
                        FluentSwitch {
                            Layout.preferredWidth: 40
                            Layout.preferredHeight: 22
                            checked: Boolean(panel.page.axisValue("simulate", true))
                            onToggled: panel.page.setAxis("simulate", checked)
                        }
                        Item { Layout.fillWidth: true }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: modbusColumn.implicitHeight
                color: "transparent"

                ColumnLayout {
                    id: modbusColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    spacing: 6

                    FluentPanelHeader {
                        Layout.fillWidth: true
                        title: Language.text("Modbus TCP 连接")
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: 10
                        rowSpacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            FieldLabel { text: Language.text("连接") }
                            FluentComboBox {
                                id: axisConnectionCombo
                                objectName: "motionAxisConnectionCombo"
                                readonly property var connectionChoices: {
                                    panel.page ? panel.page.revision : 0
                                    if (!panel.page)
                                        return [{
                                            value: "",
                                            label: Language.text("直接配置"),
                                            unavailable: false
                                        }]
                                    return panel.page.axisConnectionChoices(
                                        String(panel.page.axisValue("connectionName", "")))
                                }
                                Layout.preferredWidth: Theme.fieldMediumWidth
                                Layout.maximumWidth: Theme.fieldMediumWidth
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                compact: true
                                model: connectionChoices
                                textRole: "label"
                                valueRole: "value"
                                accessibleLabel: Language.text("连接")
                                modified: panel.page
                                          && panel.page.isAxisConnectionUnavailable(
                                              String(panel.page.axisValue("connectionName", "")))
                                Binding on currentIndex {
                                    value: {
                                        panel.page.revision
                                        var name = String(panel.page.axisValue("connectionName", ""))
                                        return panel.page.axisConnectionChoiceIndex(
                                            axisConnectionCombo.connectionChoices, name)
                                    }
                                    restoreMode: Binding.RestoreBindingOrValue
                                }
                                onActivated: function(index) {
                                    var option = connectionChoices[index]
                                    if (option)
                                        panel.page.setAxis("connectionName", option.value)
                                }
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            FieldLabel { text: "IP" }
                            FluentTextField {
                                id: axisIpField
                                objectName: "motionAxisIpField"
                                property bool editing: false
                                property string editingAxisId: ""
                                Layout.preferredWidth: Theme.fieldMediumWidth
                                Layout.maximumWidth: Theme.fieldMediumWidth
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                compact: true
                                enabled: !panel.usingNamedConnection
                                onActiveFocusChanged: {
                                    if (activeFocus) {
                                        editing = true
                                        editingAxisId = String(panel.page.axisValue("id", ""))
                                    } else if (editing) {
                                        var value = text
                                        var sameAxis = editingAxisId === String(panel.page.axisValue("id", ""))
                                        editing = false
                                        if (sameAxis)
                                            panel.page.setAxis("ip", value.trim())
                                    }
                                }
                                Binding on text {
                                    value: {
                                        panel.page ? panel.page.revision : 0
                                        return panel.effectiveIp()
                                    }
                                    when: !axisIpField.editing
                                    restoreMode: Binding.RestoreNone
                                }
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            FieldLabel { text: Language.text("端口") }
                            FluentSpinBox {
                                objectName: "motionAxisPortField"
                                Layout.preferredWidth: Theme.fieldNumericWidth
                                Layout.maximumWidth: Theme.fieldNumericWidth
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                compact: true
                                enabled: !panel.usingNamedConnection
                                from: 1
                                to: 65535
                                Binding on value {
                                    value: {
                                        panel.page ? panel.page.revision : 0
                                        return panel.effectivePort()
                                    }
                                    restoreMode: Binding.RestoreBindingOrValue
                                }
                                onValueModified: panel.page.setAxisNumber("port", value)
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            FieldLabel { text: Language.text("从站号") }
                            FluentSpinBox {
                                objectName: "motionAxisSlaveField"
                                Layout.preferredWidth: Theme.fieldNumericWidth
                                Layout.maximumWidth: Theme.fieldNumericWidth
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                compact: true
                                enabled: !panel.usingNamedConnection
                                from: 0
                                to: 255
                                Binding on value {
                                    value: {
                                        panel.page ? panel.page.revision : 0
                                        return panel.effectiveSlaveId()
                                    }
                                    restoreMode: Binding.RestoreBindingOrValue
                                }
                                onValueModified: panel.page.setAxisNumber("slaveId", value)
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: panel.usingNamedConnection
                        text: panel.selectedConnection
                              ? Language.text("IP、端口与从站号由所选连接提供")
                              : Language.text("所选连接已不存在，请重新选择或改为直接配置")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: positionColumn.implicitHeight
                color: "transparent"

                ColumnLayout {
                    id: positionColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    spacing: 6

                    FluentPanelHeader {
                        Layout.fillWidth: true
                        title: Language.text("位置与比例")
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: width < 470 ? 2 : 4
                        columnSpacing: 10
                        rowSpacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            FieldLabel { text: Language.text("目标位置寄存器") }
                            FluentSpinBox {
                                objectName: "motionAxisPositionRegisterField"
                                Layout.preferredWidth: Theme.fieldNumericWidth
                                Layout.minimumWidth: Theme.fieldNumericWidth
                                Layout.maximumWidth: Theme.fieldNumericWidth
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                compact: true
                                from: -1
                                to: 65535
                                Binding on value {
                                    value: Number(panel.page.axisValue("positionRegister", -1))
                                    restoreMode: Binding.RestoreBindingOrValue
                                }
                                onValueModified: panel.page.setAxisNumber("positionRegister", value)
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            FieldLabel { text: Language.text("位置字数") }
                            FluentComboBox {
                                Layout.preferredWidth: Theme.fieldNumericWidth
                                Layout.minimumWidth: Theme.fieldNumericWidth
                                Layout.maximumWidth: Theme.fieldNumericWidth
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                compact: true
                                model: ["1", "2"]
                                Binding on currentIndex {
                                    value: Number(panel.page.axisValue("positionWords", 2)) === 1 ? 0 : 1
                                    restoreMode: Binding.RestoreBindingOrValue
                                }
                                onActivated: panel.page.setAxisNumber("positionWords", Number(currentText))
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            FieldLabel { text: Language.text("字序") }
                            FluentComboBox {
                                Layout.preferredWidth: Theme.fieldShortWidth
                                Layout.minimumWidth: Theme.fieldShortWidth
                                Layout.maximumWidth: Theme.fieldShortWidth
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                compact: true
                                model: [Language.text("高字在前"), Language.text("低字在前")]
                                Binding on currentIndex {
                                    value: String(panel.page.axisValue("wordOrder", "highFirst")) === "lowFirst" ? 1 : 0
                                    restoreMode: Binding.RestoreBindingOrValue
                                }
                                onActivated: panel.page.setAxis("wordOrder",
                                                          currentIndex === 1 ? "lowFirst" : "highFirst")
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            FieldLabel { text: Language.text("比例 脉冲/单位") }
                            FluentTextField {
                                id: positionScaleField
                                objectName: "motionAxisPositionScaleField"
                                property bool editing: false
                                property string editingAxisId: ""
                                Layout.preferredWidth: Theme.fieldShortWidth
                                Layout.minimumWidth: Theme.fieldShortWidth
                                Layout.maximumWidth: Theme.fieldShortWidth
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                compact: true
                                onActiveFocusChanged: {
                                    if (activeFocus) {
                                        editing = true
                                        editingAxisId = String(panel.page.axisValue("id", ""))
                                    } else if (editing) {
                                        var value = text
                                        var sameAxis = editingAxisId === String(panel.page.axisValue("id", ""))
                                        editing = false
                                        if (sameAxis)
                                            panel.page.setAxisNumber("positionScale", value)
                                    }
                                }
                                Binding on text {
                                    value: Number(panel.page.axisValue("positionScale", 1))
                                    when: !positionScaleField.editing
                                    restoreMode: Binding.RestoreNone
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: registerColumn.implicitHeight
                color: "transparent"

                ColumnLayout {
                    id: registerColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    spacing: 6

                    FluentPanelHeader {
                        Layout.fillWidth: true
                        title: Language.text("寄存器映射")
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 3
                        columnSpacing: 10
                        rowSpacing: 8

                        Repeater {
                            model: [
                                { key: "speedRegister", label: Language.text("速度寄存器"), fallback: -1 },
                                { key: "speed", label: Language.text("速度值"), fallback: 0 },
                                { key: "accelerationRegister", label: Language.text("加速度寄存器"), fallback: -1 },
                                { key: "acceleration", label: Language.text("加速度值"), fallback: 0 },
                                { key: "commandRegister", label: Language.text("命令寄存器"), fallback: -1 },
                                { key: "homeCommand", label: Language.text("回零命令值"), fallback: 1 },
                                { key: "moveCommand", label: Language.text("移动命令值"), fallback: 2 },
                                { key: "stopCommand", label: Language.text("停止命令值"), fallback: 3 },
                                { key: "doneRegister", label: Language.text("完成信号寄存器"), fallback: -1 },
                                { key: "doneValue", label: Language.text("完成信号值"), fallback: 1 },
                                { key: "alarmRegister", label: Language.text("报警寄存器"), fallback: -1 },
                                { key: "alarmMask", label: Language.text("报警掩码"), fallback: 0 },
                                { key: "feedbackRegister", label: Language.text("反馈位置寄存器"), fallback: -1 }
                            ]

                            delegate: Item {
                                id: registerField
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: 52

                                ColumnLayout {
                                    anchors.fill: parent
                                    spacing: 4
                                    FieldLabel {
                                        Layout.fillWidth: true
                                        text: registerField.modelData.label
                                        elide: Text.ElideRight
                                    }
                                    FluentSpinBox {
                                        objectName: "motionAxisRegister_" + registerField.modelData.key
                                        Layout.preferredWidth: Theme.fieldNumericWidth
                                        Layout.minimumWidth: Theme.fieldNumericWidth
                                        Layout.maximumWidth: Theme.fieldNumericWidth
                                        Layout.fillWidth: false
                                        Layout.alignment: Qt.AlignLeft
                                        compact: true
                                        from: -1
                                        to: 65535
                                        Binding on value {
                                            value: {
                                                panel.page ? panel.page.revision : 0
                                                return Number(panel.page.axisValue(
                                                    registerField.modelData.key,
                                                    registerField.modelData.fallback))
                                            }
                                            restoreMode: Binding.RestoreBindingOrValue
                                        }
                                        onValueModified: panel.page.setAxisNumber(
                                                             registerField.modelData.key, value)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: timingColumn.implicitHeight
                color: "transparent"

                ColumnLayout {
                    id: timingColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    spacing: 6

                    FluentPanelHeader {
                        Layout.fillWidth: true
                        title: Language.text("时序")
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 3
                        columnSpacing: 10
                        rowSpacing: 6

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            FieldLabel { text: Language.text("动作超时 ms") }
                            FluentSpinBox {
                                objectName: "motionAxisTimeoutField"
                                Layout.preferredWidth: Theme.fieldNumericWidth
                                Layout.minimumWidth: Theme.fieldNumericWidth
                                Layout.maximumWidth: Theme.fieldNumericWidth
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                compact: true
                                from: 100
                                to: 300000
                                stepSize: 100
                                Binding on value {
                                    value: {
                                        panel.page ? panel.page.revision : 0
                                        return Number(panel.page.axisValue("timeoutMs", 30000))
                                    }
                                    restoreMode: Binding.RestoreBindingOrValue
                                }
                                onValueModified: panel.page.setAxisNumber("timeoutMs", value)
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            FieldLabel { text: Language.text("稳定等待 ms") }
                            FluentSpinBox {
                                Layout.preferredWidth: Theme.fieldNumericWidth
                                Layout.minimumWidth: Theme.fieldNumericWidth
                                Layout.maximumWidth: Theme.fieldNumericWidth
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                compact: true
                                from: 0
                                to: 10000
                                stepSize: 10
                                Binding on value {
                                    value: {
                                        panel.page ? panel.page.revision : 0
                                        return Number(panel.page.axisValue("settleMs", 80))
                                    }
                                    restoreMode: Binding.RestoreBindingOrValue
                                }
                                onValueModified: panel.page.setAxisNumber("settleMs", value)
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            FieldLabel { text: Language.text("连接超时 ms") }
                            FluentSpinBox {
                                Layout.preferredWidth: Theme.fieldNumericWidth
                                Layout.minimumWidth: Theme.fieldNumericWidth
                                Layout.maximumWidth: Theme.fieldNumericWidth
                                Layout.fillWidth: false
                                Layout.alignment: Qt.AlignLeft
                                compact: true
                                from: 100
                                to: 30000
                                stepSize: 100
                                Binding on value {
                                    value: {
                                        panel.page ? panel.page.revision : 0
                                        return Number(panel.page.axisValue("connectTimeoutMs", 3000))
                                    }
                                    restoreMode: Binding.RestoreBindingOrValue
                                }
                                onValueModified: panel.page.setAxisNumber("connectTimeoutMs", value)
                            }
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    Layout.preferredWidth: 3
                    Layout.preferredHeight: 30
                    radius: 1.5
                    color: Theme.borderStrong
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("寄存器地址必须按伺服或 PLC 手册填写。模拟轴用于没有设备时验证状态机点位流程。")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: 8
            }
        }
    }
}
