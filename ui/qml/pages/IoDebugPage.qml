pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"

Item {
    id: root

    property var page: null
    property var ioRouter: null
    property var connectionManager: null
    property var bindings: []
    property var outputs: []
    property var inputStates: ({})
    property var outputStates: ({})
    property string connectionName: ""
    property string region: "holding"
    property string resultText: ""
    property var selectedConnection: {
        connectionRevision
        return connectionManager && connectionName !== ""
                && typeof connectionManager.connection === "function"
                ? connectionManager.connection(connectionName) : null
    }
    property int connectionRevision: 0

    readonly property var regionKeys: ["holding", "input", "coil", "discrete"]
    readonly property var regionLabels: [Language.text("保持寄存器"), Language.text("输入寄存器"),
                                         Language.text("线圈"), Language.text("离散输入")]
    readonly property var connectionNames: {
        connectionRevision
        var result = []
        if (!connectionManager)
            return result
        var list = connectionManager.connections || []
        for (var i = 0; i < list.length; ++i) {
            var item = list[i]
            var type = item && item.connectionType !== undefined
                    ? String(item.connectionType || "") : ""
            if (type !== "" && type !== "modbusTcp" && type !== "modbusRtu")
                continue
            var name = item && item.name !== undefined ? String(item.name || "") : ""
            if (name !== "")
                result.push(name)
        }
        return result
    }
    readonly property var allConnectionNames: {
        connectionRevision
        var result = []
        if (!connectionManager)
            return result
        var list = connectionManager.connections || []
        for (var i = 0; i < list.length; ++i) {
            var name = list[i] && list[i].name !== undefined
                    ? String(list[i].name || "") : ""
            if (name !== "" && result.indexOf(name) < 0)
                result.push(name)
        }
        return result
    }
    readonly property var connectionTypeMap: {
        connectionRevision
        var result = {}
        if (!connectionManager)
            return result
        var list = connectionManager.connections || []
        for (var i = 0; i < list.length; ++i) {
            var item = list[i]
            var name = item && item.name !== undefined ? String(item.name || "") : ""
            if (name !== "")
                result[name] = String(item.connectionType || "")
        }
        return result
    }
    readonly property int activeInputCount: countActiveBindings()
    readonly property string headerSubtitle: Language.text("统一管理输入、输出与 Modbus 调试")
    readonly property string headerStatusText: activeInputCount > 0
                                               ? Language.text("信号输入中")
                                               : (connectionNames.length === 0
                                                  ? Language.text("无可用连接")
                                                  : Language.text("就绪"))
    readonly property string headerStatusState: activeInputCount > 0 ? "busy"
                                               : (connectionNames.length === 0 ? "idle" : "ok")

    function countActiveBindings() {
        var count = 0
        for (var i = 0; i < bindings.length; ++i) {
            if (bindingActive(String(bindings[i].id || "")))
                ++count
        }
        return count
    }

    Component.onCompleted: refreshData()

    onVisibleChanged: {
        if (visible)
            refreshData()
    }

    IoMappingDialog {
        id: inputMappingDialog
        objectName: "ioInputMappingDialog"
        onConfigAccepted: function(list) {
            root.applyInputBindings(list)
        }
    }

    IoOutputMappingDialog {
        id: outputMappingDialog
        objectName: "ioOutputMappingDialog"
        onOutputAccepted: function(list) {
            root.applyOutputBindings(list)
        }
    }

    Connections {
        target: root.page
        function onIoBindingsChanged() { root.bindings = root.page.ioBindings || [] }
        function onIoOutputsChanged() {
            root.outputs = root.page.ioOutputs || []
            root.outputStates = ({})
        }
    }

    Connections {
        target: root.connectionManager
        function onConnectionsChanged() { root.refreshData() }
    }

    function refreshData() {
        if (page) {
            bindings = page.ioBindings || []
            outputs = page.ioOutputs || []
        }
        outputStates = ({})
        connectionRevision += 1
        if (connectionName === "" || connectionNames.indexOf(connectionName) < 0)
            connectionName = connectionNames.length > 0 ? connectionNames[0] : ""
        refreshInputStates()
    }

    function openWith(bind, out, router, connections) {
        bindings = bind || []
        outputs = out || []
        ioRouter = router || null
        connectionManager = connections || null
        connectionRevision += 1
        if (connectionNames.length > 0)
            connectionName = connectionNames[0]
        outputStates = ({})
        resultText = ""
        refreshInputStates()
    }

    function refreshInputStates() {
        inputStates = ioRouter ? ioRouter.inputStates : ({})
    }

    function bindingActive(id) {
        return inputStates && inputStates[id] === true
    }

    function forceInput(id, active) {
        if (ioRouter)
            ioRouter.applyDigitalInput(id, active)
    }

    function outputCommandState(output) {
        if (!output)
            return "idle"
        return outputStates[String(output.id || "")] || "idle"
    }

    function writeOutput(output, active) {
        var result = page && typeof page.writeIoOutput === "function"
                ? page.writeIoOutput(output, active)
                : {ok: false, error: Language.text("输出写入不可用")}
        var ok = !!(result && result.ok === true)
        var id = String(output && output.id || "")
        var next = Object.assign({}, root.outputStates)
        next[id] = ok ? (active ? "active" : "inactive") : "error"
        root.outputStates = next
        if (ok) {
            resultText = (active ? Language.text("已发送置位请求：")
                                 : Language.text("已发送复位请求："))
                    + root.outputTitle(output)
        } else {
            resultText = Language.text("输出写入失败：")
                    + String(result && result.error || Language.text("未知错误"))
        }
        return ok
    }

    function stateIdOptions() {
        if (page && typeof page.stateIdOptions === "function")
            return page.stateIdOptions() || []
        return []
    }

    function stateEventOptions() {
        if (page && typeof page.eventNameOptions === "function")
            return page.eventNameOptions() || []
        var result = []
        if (!page)
            return result
        var transitions = page.transitionModelRef
        if (transitions && transitions.count !== undefined) {
            for (var i = 0; i < transitions.count; ++i) {
                var eventName = String(transitions.get(i).eventName || "").trim()
                if (eventName !== "" && result.indexOf(eventName) < 0)
                    result.push(eventName)
            }
        }
        var states = page.stateModelRef
        if (states && states.count !== undefined) {
            for (var stateIndex = 0; stateIndex < states.count; ++stateIndex) {
                var timeoutEvent = String(states.get(stateIndex).timeoutEvent || "").trim()
                if (timeoutEvent !== "" && result.indexOf(timeoutEvent) < 0)
                    result.push(timeoutEvent)
            }
        }
        return result
    }

    function applyInputBindings(list) {
        var ok = true
        if (page && typeof page.applyIoBindings === "function")
            ok = page.applyIoBindings(list || [], true) !== false
        else
            bindings = list || []
        resultText = ok ? Language.text("输入映射已保存")
                        : Language.text("输入映射保存失败")
        return ok
    }

    function applyOutputBindings(list) {
        var ok = true
        if (page && typeof page.applyIoOutputs === "function")
            ok = page.applyIoOutputs(list || [], true) !== false
        else
            outputs = list || []
        resultText = ok ? Language.text("输出映射已保存")
                        : Language.text("输出映射保存失败")
        return ok
    }

    function addInputBinding() {
        inputMappingDialog.eventNames = stateEventOptions()
        inputMappingDialog.openWith(bindings, connectionNames, true)
    }

    function editInputBinding(bindingId) {
        inputMappingDialog.eventNames = stateEventOptions()
        inputMappingDialog.openWith(bindings, connectionNames, false, bindingId)
    }

    function addOutputBinding() {
        outputMappingDialog.openWith(outputs, stateIdOptions(), allConnectionNames, true, "",
                                     connectionTypeMap)
    }

    function editOutputBinding(outputId) {
        outputMappingDialog.openWith(outputs, stateIdOptions(), allConnectionNames,
                                     false, outputId, connectionTypeMap)
    }

    function outputTitle(output) {
        var item = output || {}
        var name = String(item.name || "")
        if (name !== "")
            return name
        var stateId = String(item.stateId || "")
        if (stateId !== "")
            return stateId
        return String(item.id || "")
    }

    function outputSummary(output) {
        var item = output || {}
        var stateId = String(item.stateId || "")
        var target = String(item.target !== undefined ? item.target
                                                      : (item.address || ""))
        var destination = String(item.connection || "") + " · "
                + String(item.region || "holding") + "[" + target + "]"
        return stateId === "" ? destination : stateId + " → " + destination
    }

    function inputSummary(binding) {
        var item = binding || {}
        return String(item.connection || "") + " · "
                + String(item.region || "holding") + "["
                + Number(item.address || 0) + "]."
                + Number(item.bit || 0) + " · "
                + String(item.semantic || "")
    }

    function readNow() {
        if (!selectedConnection) {
            resultText = Language.text("未选择连接")
            return
        }
        if (selectedConnection.connected !== true) {
            resultText = Language.text("连接未建立：") + root.connectionName
            return
        }
        const addressText = String(addressField.text).trim()
        const countText = String(countField.text).trim()
        const address = Number(addressText)
        const count = Number(countText)
        const maxCount = (region === "holding" || region === "input") ? 125 : 2000
        if (addressText === "" || !isFinite(address) || address < 0 || address > 65535
                || Math.floor(address) !== address) {
            resultText = Language.text("地址必须在 0-65535 之间")
            return
        }
        if (countText === "" || !isFinite(count) || count <= 0 || count > maxCount
                || Math.floor(count) !== count) {
            resultText = Language.text("地址或数量无效")
            return
        }
        if (region === "holding")
            selectedConnection.readHoldingRegisters(address, count)
        else if (region === "input")
            selectedConnection.readInputRegisters(address, count)
        else if (region === "coil")
            selectedConnection.readCoils(address, count)
        else
            selectedConnection.readDiscreteInputs(address, count)
        resultText = Language.text("正在读取…")
    }

    function writeNow() {
        if (region !== "holding" && region !== "coil") {
            resultText = Language.text("该区域为只读")
            return
        }
        if (!selectedConnection) {
            resultText = Language.text("未选择连接")
            return
        }
        if (selectedConnection.connected !== true) {
            resultText = Language.text("连接未建立：") + root.connectionName
            return
        }
        const addressText = String(addressField.text).trim()
        const valueText = String(valueField.text).trim()
        const address = Number(addressText)
        const value = Number(valueText)
        if (addressText === "" || !isFinite(address) || address < 0 || address > 65535
                || Math.floor(address) !== address) {
            resultText = Language.text("地址必须在 0-65535 之间")
            return
        }
        if (valueText === "" || !isFinite(value)
                || Math.floor(value) !== value
                || (region === "holding" && (value < 0 || value > 65535))
                || (region === "coil" && value !== 0 && value !== 1)) {
            resultText = Language.text("地址或写入值无效")
            return
        }
        if (region === "coil")
            selectedConnection.writeCoils(address, [value])
        else if (region === "holding")
            selectedConnection.writeHoldingRegister(address, value)
        else {
            resultText = Language.text("该区域为只读")
            return
        }
        resultText = Language.text("正在写入…")
    }

    component DebugButton: FluentButton {
        compact: true
        Layout.preferredHeight: 32
    }

    component RowIconButton: FluentButton {
        compact: true
        label: ""
        Layout.minimumWidth: 32
        Layout.minimumHeight: 32
        Layout.preferredWidth: 32
        Layout.preferredHeight: 32
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 20
        anchors.rightMargin: 20
        anchors.topMargin: 16
        anchors.bottomMargin: 12
        spacing: 10

        FluentPageHeader {
            title: Language.text("IO 配置与调试")
            section: Language.text("设备")
            subtitle: root.headerSubtitle
            iconName: "io"

            FluentStatusPill {
                status: root.headerStatusState
                text: root.headerStatusText
            }
            FluentButton {
                compact: true
                iconName: "refresh"
                label: Language.text("刷新")
                onClicked: root.refreshData()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 430
                Layout.minimumWidth: 380
                Layout.maximumWidth: 460
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8

                    FluentPanelHeader {
                        Layout.fillWidth: true
                        title: Language.text("输入点")
                        meta: root.bindings.length > 0
                              ? root.bindings.length + " " + Language.text("个点") : ""

                        FluentButton {
                            compact: true
                            kind: "subtle"
                            iconName: "plus"
                            label: Language.text("输入点")
                            visible: root.bindings.length > 0
                            onClicked: root.addInputBinding()
                        }
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        model: root.bindings
                        spacing: 4
                        visible: root.bindings.length > 0
                        ScrollBar.vertical: FluentScrollBar { }

                        delegate: Rectangle {
                            id: bindingRow
                            required property var modelData
                            readonly property string bindingId: String(modelData.id || "")
                            readonly property bool active: root.bindingActive(bindingId)
                            readonly property bool hovered: bindingHover.hovered

                            width: Math.max(0, ListView.view.width - 10)
                            height: 60
                            radius: Theme.controlRadius
                            color: bindingRow.active ? Theme.selection
                                   : bindingRow.hovered ? Theme.hover
                                   : Qt.rgba(Theme.hover.r, Theme.hover.g,
                                             Theme.hover.b, 0)
                            Behavior on color { ColorAnimation { duration: Theme.motionFast } }

                            HoverHandler { id: bindingHover }

                            Rectangle {
                                anchors.left: parent.left
                                anchors.leftMargin: 2
                                anchors.verticalCenter: parent.verticalCenter
                                width: 3
                                height: 22
                                radius: 1.5
                                color: Theme.accentBright
                                opacity: bindingRow.active ? 1.0 : 0.0
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 6
                                spacing: 8

                                FluentStateMark {
                                    Layout.alignment: Qt.AlignVCenter
                                    status: bindingRow.active ? "ok" : "idle"
                                    size: 9
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Label {
                                            id: inputNameLabel
                                            Layout.fillWidth: true
                                            text: String(bindingRow.modelData.name
                                                         || bindingRow.modelData.id || "")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontBody
                                            font.weight: Font.Medium
                                            elide: Text.ElideRight
                                            HoverHandler { id: inputNameHover }
                                            ToolTip.visible: inputNameHover.hovered
                                            ToolTip.delay: 500
                                            ToolTip.text: inputNameLabel.text
                                        }
                                        FluentTag {
                                            text: bindingRow.active ? Language.text("ON")
                                                                    : Language.text("OFF")
                                            tone: bindingRow.active ? "success" : "neutral"
                                        }
                                    }
                                    Label {
                                        id: inputSummaryLabel
                                        Layout.fillWidth: true
                                        text: root.inputSummary(bindingRow.modelData)
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontMicro
                                        elide: Text.ElideRight
                                        HoverHandler { id: inputSummaryHover }
                                        ToolTip.visible: inputSummaryHover.hovered
                                        ToolTip.delay: 500
                                        ToolTip.text: inputSummaryLabel.text
                                    }
                                }

                                RowLayout {
                                    spacing: 4

                                    RowIconButton {
                                        iconName: "edit"
                                        kind: "subtle"
                                        Accessible.description: root.inputSummary(bindingRow.modelData)
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 450
                                        ToolTip.text: Language.text("编辑输入点")
                                        onClicked: root.editInputBinding(bindingRow.bindingId)
                                    }
                                    DebugButton {
                                        label: Language.text("强制 ON")
                                        onClicked: root.forceInput(bindingRow.bindingId, true)
                                    }
                                    DebugButton {
                                        kind: "subtle"
                                        label: Language.text("强制 OFF")
                                        onClicked: root.forceInput(bindingRow.bindingId, false)
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: root.bindings.length === 0

                        FluentEmptyState {
                            anchors.centerIn: parent
                            width: Math.min(parent.width - 24, 300)
                            iconName: "plc"
                            title: Language.text("还没有配置输入点")
                            description: Language.text("添加输入点后可在这里调试，并绑定状态机事件")
                            actionText: Language.text("新增输入点")
                            actionVisible: true
                            onActionTriggered: root.addInputBinding()
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8

                    FluentPanelHeader {
                        Layout.fillWidth: true
                        title: Language.text("输出点")
                        meta: root.outputs.length > 0
                              ? root.outputs.length + " " + Language.text("个点") : ""

                        FluentButton {
                            compact: true
                            kind: "subtle"
                            iconName: "plus"
                            label: Language.text("输出点")
                            visible: root.outputs.length > 0
                            onClicked: root.addOutputBinding()
                        }
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        Layout.preferredHeight: Math.min(220, Math.max(48,
                                                                        root.outputs.length * 46))
                        clip: true
                        visible: root.outputs.length > 0
                        model: root.outputs
                        spacing: 2
                        ScrollBar.vertical: FluentScrollBar { }

                        delegate: Rectangle {
                            id: outputRow
                            required property var modelData
                            readonly property bool hovered: outputHover.hovered
                            readonly property string commandState: root.outputCommandState(modelData)

                            width: Math.max(0, ListView.view.width - 10)
                            height: 46
                            radius: Theme.controlRadius
                            color: outputRow.hovered ? Theme.hover
                                   : Qt.rgba(Theme.hover.r, Theme.hover.g,
                                             Theme.hover.b, 0)
                            Behavior on color { ColorAnimation { duration: Theme.motionFast } }

                            HoverHandler { id: outputHover }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 6
                                spacing: 8

                                FluentStateMark {
                                    Layout.alignment: Qt.AlignVCenter
                                    status: outputRow.commandState === "active" ? "ok"
                                            : outputRow.commandState === "error" ? "fault"
                                            : "idle"
                                    size: 9
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    Label {
                                        id: outputTitleLabel
                                        Layout.fillWidth: true
                                        text: root.outputTitle(outputRow.modelData)
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontTable
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                        HoverHandler { id: outputTitleHover }
                                        ToolTip.visible: outputTitleHover.hovered
                                        ToolTip.delay: 500
                                        ToolTip.text: outputTitleLabel.text
                                    }
                                    Label {
                                        id: outputSummaryLabel
                                        Layout.fillWidth: true
                                        text: root.outputSummary(outputRow.modelData)
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontCaption
                                        elide: Text.ElideMiddle
                                        HoverHandler { id: outputSummaryHover }
                                        ToolTip.visible: outputSummaryHover.hovered
                                        ToolTip.delay: 500
                                        ToolTip.text: outputSummaryLabel.text
                                    }
                                }
                                RowIconButton {
                                    iconName: "edit"
                                    kind: "subtle"
                                    Accessible.description: root.outputSummary(outputRow.modelData)
                                    ToolTip.visible: hovered
                                    ToolTip.delay: 450
                                    ToolTip.text: Language.text("编辑输出点")
                                    onClicked: root.editOutputBinding(
                                                   String(outputRow.modelData.id || ""))
                                }
                                DebugButton {
                                    label: Language.text("置位")
                                    onClicked: root.writeOutput(outputRow.modelData, true)
                                }
                                DebugButton {
                                    kind: "subtle"
                                    label: Language.text("复位")
                                    onClicked: root.writeOutput(outputRow.modelData, false)
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 132
                        Layout.fillHeight: false
                        visible: root.outputs.length === 0

                        FluentEmptyState {
                            anchors.centerIn: parent
                            width: Math.min(parent.width - 24, 300)
                            iconName: "network"
                            title: Language.text("还没有配置输出点")
                            description: Language.text("添加输出点后，状态进入和离开时会自动写入")
                            actionText: Language.text("新增输出点")
                            actionVisible: true
                            onActionTriggered: root.addOutputBinding()
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                    }

                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

                    FluentDetailSection {
                        Layout.fillWidth: true
                        title: Language.text("Modbus 原始读写")
                        tagText: root.connectionName !== "" ? root.connectionName
                                                            : Language.text("未选择连接")
                        tagTone: root.selectedConnection && root.selectedConnection.connected === true
                                 ? "success" : "neutral"
                        showDivider: false
                        contentSpacing: 8

                        Flow {
                            Layout.fillWidth: true
                            spacing: 12

                            RowLayout {
                                spacing: 6
                                Label {
                                    text: Language.text("连接")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                }
                                FluentComboBox {
                                    Layout.preferredWidth: Theme.fieldMediumWidth
                                    Layout.preferredHeight: 32
                                    compact: true
                                    model: root.connectionNames
                                    Binding on currentIndex {
                                        value: Math.max(0, root.connectionNames.indexOf(root.connectionName))
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onActivated: root.connectionName = currentText
                                }
                            }
                            RowLayout {
                                spacing: 6
                                Label {
                                    text: Language.text("区域")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                }
                                FluentComboBox {
                                    Layout.preferredWidth: Language.english
                                                           ? Theme.fieldMediumWidth
                                                           : Theme.fieldShortWidth
                                    Layout.preferredHeight: 32
                                    compact: true
                                    model: root.regionLabels
                                    Binding on currentIndex {
                                        value: Math.max(0, root.regionKeys.indexOf(root.region))
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onActivated: root.region = root.regionKeys[currentIndex]
                                }
                            }
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: 12

                            RowLayout {
                                spacing: 8

                                Label {
                                    text: Language.text("地址")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                }
                                FluentTextField {
                                    id: addressField
                                    Layout.preferredWidth: Theme.fieldNumericWidth
                                    compact: true
                                    text: "0"
                                    font.family: Theme.fontFamilyMono
                                    horizontalAlignment: TextInput.AlignLeft
                                }
                                Label {
                                    text: Language.text("数量")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                }
                                FluentTextField {
                                    id: countField
                                    Layout.preferredWidth: Theme.fieldNumericWidth
                                    compact: true
                                    text: "1"
                                    font.family: Theme.fontFamilyMono
                                    horizontalAlignment: TextInput.AlignLeft
                                }
                            }
                            RowLayout {
                                spacing: 8

                                Label {
                                    text: Language.text("写入值")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                }
                                FluentTextField {
                                    id: valueField
                                    Layout.preferredWidth: Theme.fieldNumericWidth
                                    compact: true
                                    placeholderText: "0"
                                    font.family: Theme.fontFamilyMono
                                    horizontalAlignment: TextInput.AlignLeft
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            DebugButton {
                                label: Language.text("读取")
                                onClicked: root.readNow()
                            }
                            DebugButton {
                                label: Language.text("写入")
                                kind: "primary"
                                available: root.region === "holding" || root.region === "coil"
                                onClicked: root.writeNow()
                            }
                            Item { Layout.fillWidth: true }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.max(40, resultLabel.implicitHeight + 16)
                            radius: Theme.controlRadius
                            color: Theme.surface
                            border.width: 1
                            border.color: Theme.border

                            Label {
                                id: resultLabel
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                text: root.resultText !== "" ? root.resultText
                                                              : Language.text("等待读取或写入")
                                color: root.resultText !== "" ? Theme.textSecondary
                                                              : Theme.textMuted
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            }
                        }
                    }
                }
            }
        }
    }

    Connections {
        target: root.ioRouter
        function onInputStatesChanged() { root.refreshInputStates() }
    }

    Connections {
        target: root.selectedConnection
        function onRegistersRead(address, values) { root.resultText = JSON.stringify(values) }
        function onInputRegistersRead(address, values) { root.resultText = JSON.stringify(values) }
        function onCoilsRead(address, values) { root.resultText = JSON.stringify(values) }
        function onDiscreteInputsRead(address, values) { root.resultText = JSON.stringify(values) }
        function onRegisterWritten(address, value) { root.resultText = Language.text("写入成功") + " [" + address + "]=" + value }
        function onOperationFailed(error) { root.resultText = error }
    }
}
