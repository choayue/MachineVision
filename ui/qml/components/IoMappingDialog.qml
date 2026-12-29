import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
pragma ComponentBehavior: Bound

Dialog {
    id: root

    // 统一浮层过渡：淡入 + 上浮 + 轻微放大
    FluentPopupTransition {
        id: popupTransition
        target: root
        riseDistance: 12
    }
    enter: popupTransition.enterTransition
    exit: popupTransition.exitTransition

    modal: true
    padding: 0
    anchors.centerIn: Overlay.overlay
    width: Math.min(1200, Overlay.overlay ? Overlay.overlay.width - 32 : 1020)
    height: Math.min(640, Overlay.overlay ? Overlay.overlay.height - 32 : 640)
    closePolicy: Popup.CloseOnEscape

    property var connectionNames: []
    property var eventNames: []
    property bool dirty: false
    property string validationMessage: ""
    property int bindingCounter: 0
    property string focusBindingId: ""
    property var semantics: ["start", "pause", "resume", "stop", "hold"]
    property var semanticSourceLabels: ["启动（上升沿）",
                                        "暂停（上升沿）",
                                        "继续（上升沿）",
                                        "停止（上升沿）",
                                        "保持条件（电平）"]
    property var activeLevelSourceLabels: ["高电平有效", "低电平有效"]
    property var regions: ["holding", "input", "coil", "discrete"]
    property var regionSourceLabels: ["保持寄存器", "输入寄存器", "线圈", "离散输入"]

    signal configAccepted(var bindings)

    ListModel { id: bindingModel }

    function semanticIndex(value) {
        var index = semantics.indexOf(value)
        return index >= 0 ? index : 0
    }

    function normalizedSemantic(value) {
        return value === "safety" ? "hold" : value
    }

    function normalizedRegion(value) {
        return regions.indexOf(value) >= 0 ? value : "holding"
    }

    function regionIndex(value) {
        const index = regions.indexOf(value)
        return index >= 0 ? index : 0
    }

    function isConnectionAvailable(name) {
        const value = String(name === undefined || name === null ? "" : name).trim()
        return value !== "" && connectionNames.indexOf(value) >= 0
    }

    function connectionOptions(current) {
        const value = String(current === undefined || current === null ? "" : current).trim()
        var result = []
        if (value === "")
            result.push({ value: "", label: Language.text("请选择连接"), unavailable: true })
        else if (!isConnectionAvailable(value))
            result.push({ value: value,
                          label: Language.text("不可用") + " · " + value,
                          unavailable: true })
        for (var i = 0; i < connectionNames.length; ++i) {
            const name = String(connectionNames[i] || "")
            if (name !== "")
                result.push({ value: name, label: name, unavailable: false })
        }
        return result
    }

    function connectionOptionIndex(options, current) {
        const value = String(current === undefined || current === null ? "" : current).trim()
        for (var i = 0; i < options.length; ++i) {
            if (String(options[i].value || "") === value)
                return i
        }
        return 0
    }

    function normalizedEventNames() {
        const result = []
        const source = eventNames || []
        for (var i = 0; i < source.length; ++i) {
            const value = String(source[i] || "").trim()
            if (value !== "" && result.indexOf(value) < 0)
                result.push(value)
        }
        return result
    }

    function eventOptions(current) {
        const names = normalizedEventNames()
        const value = String(current === undefined || current === null ? "" : current).trim()
        const result = [{
            value: "",
            label: names.length === 0 ? Language.text("暂无已创建事件")
                                      : Language.text("未关联"),
            unavailable: false
        }]
        if (value !== "" && names.indexOf(value) < 0) {
            result.push({
                value: value,
                label: Language.text("不可用") + " · " + value,
                unavailable: true
            })
        }
        for (var i = 0; i < names.length; ++i)
            result.push({ value: names[i], label: names[i], unavailable: false })
        return result
    }

    function eventOptionIndex(options, current) {
        const value = String(current === undefined || current === null ? "" : current).trim()
        for (var i = 0; i < options.length; ++i) {
            if (String(options[i].value || "") === value)
                return i
        }
        return 0
    }

    function isEventUnavailable(value) {
        const current = String(value === undefined || value === null ? "" : value).trim()
        return current !== "" && normalizedEventNames().indexOf(current) < 0
    }

    function uniqueId() {
        var id = ""
        do {
            bindingCounter += 1
            id = "IO" + bindingCounter
        } while (indexFor(id) >= 0)
        return id
    }

    function indexFor(id) {
        for (var i = 0; i < bindingModel.count; ++i) {
            if (bindingModel.get(i).bindingId === id)
                return i
        }
        return -1
    }

    function updateBinding(index, field, value) {
        if (index < 0 || index >= bindingModel.count)
            return
        bindingModel.setProperty(index, field, value)
        dirty = true
        validationMessage = ""
    }

    function addBinding() {
        var id = uniqueId()
        bindingModel.append({
            bindingId: id,
            bindingName: "IO " + (bindingModel.count + 1),
            connection: connectionNames.length > 0 ? connectionNames[0] : "",
            address: 0,
            bitIndex: 0,
            semantic: "start",
            eventName: "",
            region: "holding",
            activeHigh: true,
            autoResume: true,
            autoReset: false,
            enabled: true
        })
        dirty = true
        validationMessage = ""
        focusBindingId = id
        return id
    }

    function removeBinding(index) {
        if (index < 0 || index >= bindingModel.count)
            return
        bindingModel.remove(index)
        dirty = true
        validationMessage = ""
    }

    function applyAllConnection(name) {
        const target = String(name === undefined || name === null ? "" : name).trim()
        if (!isConnectionAvailable(target))
            return false
        for (var i = 0; i < bindingModel.count; ++i)
            bindingModel.setProperty(i, "connection", target)
        dirty = true
        validationMessage = ""
        return true
    }

    function applyAllSemantic(value) {
        for (var i = 0; i < bindingModel.count; ++i)
            bindingModel.setProperty(i, "semantic", value)
        dirty = true
        validationMessage = ""
    }

    function setAllEnabled(enabled) {
        for (var i = 0; i < bindingModel.count; ++i)
            bindingModel.setProperty(i, "enabled", enabled)
        dirty = true
        validationMessage = ""
    }

    function rebaseAddresses(startAddress, step) {
        const startText = String(startAddress === undefined || startAddress === null
                ? "" : startAddress).trim()
        const stepText = String(step === undefined || step === null ? "" : step).trim()
        const start = Number(startText)
        const stride = Number(stepText)
        if (startText === "" || stepText === "" || !isFinite(start) || !isFinite(stride)
                || Math.floor(start) !== start || Math.floor(stride) !== stride) {
            validationMessage = Language.text("起始地址和步长必须是整数")
            return false
        }
        if (bindingModel.count > 0) {
            const last = start + (bindingModel.count - 1) * stride
            if (start < 0 || last < 0 || start > 65535 || last > 65535) {
                validationMessage = Language.text("重排后的地址必须在 0-65535 之间")
                return false
            }
        }
        for (var i = 0; i < bindingModel.count; ++i)
            bindingModel.setProperty(i, "address", start + i * stride)
        dirty = true
        validationMessage = ""
        return true
    }

    function openWith(bindings, connections, startNew, focusId) {
        connectionNames = connections || []
        bindingModel.clear()
        bindingCounter = 0
        validationMessage = ""
        var source = bindings || []
        for (var i = 0; i < source.length; ++i) {
            var item = source[i]
            var savedSemantic = normalizedSemantic(item.semantic)
            bindingCounter += 1
            bindingModel.append({
                bindingId: item.id || ("IO" + bindingCounter),
                bindingName: item.name || ("IO " + (i + 1)),
                connection: item.connection || "",
                address: Number(item.address || 0),
                bitIndex: Math.max(0, Math.min(31, Number(item.bit || 0))),
                semantic: semantics.indexOf(savedSemantic) >= 0 ? savedSemantic : "start",
                eventName: item.eventName || "",
                region: normalizedRegion(item.region),
                activeHigh: item.activeHigh !== false,
                autoResume: item.autoResume !== false,
                autoReset: item.autoReset === true,
                enabled: item.enabled !== false
            })
        }
        dirty = false
        focusBindingId = focusId || ""
        if (startNew === true)
            addBinding()
        var focusIndex = indexFor(focusBindingId)
        if (focusIndex >= 0)
            Qt.callLater(function() {
                if (bindingList)
                    bindingList.positionViewAtIndex(focusIndex, ListView.Contain)
            })
        open()
    }

    function acceptChanges() {
        if (!validateBindings())
            return false
        configAccepted(exportBindings())
        close()
        return true
    }

    function validateBindings() {
        for (var i = 0; i < bindingModel.count; ++i) {
            var item = bindingModel.get(i)
            if (!item.enabled)
                continue
            var connection = String(item.connection || "").trim()
            if (connection === "") {
                validationMessage = Language.text("启用的输入点必须填写连接")
                return false
            }
            if (connectionNames.indexOf(connection) < 0) {
                validationMessage = Language.text("所选连接不可用，请重新选择 Modbus 连接：")
                        + connection
                return false
            }
            var address = Number(item.address)
            if (!isFinite(address) || Math.floor(address) !== address
                    || address < 0 || address > 65535) {
                validationMessage = Language.text("地址必须是 0-65535 的整数")
                return false
            }
        }
        validationMessage = ""
        return true
    }

    function exportBindings() {
        var result = []
        for (var i = 0; i < bindingModel.count; ++i) {
            var item = bindingModel.get(i)
            result.push({
                id: item.bindingId,
                name: item.bindingName,
                connection: item.connection,
                address: item.address,
                bit: item.bitIndex,
                semantic: item.semantic,
                eventName: item.eventName,
                region: item.region,
                activeHigh: item.activeHigh,
                autoResume: item.autoResume,
                autoReset: item.autoReset,
                enabled: item.enabled
            })
        }
        return result
    }

    component ActionButton: FluentActionButton {
    }

    background: Rectangle {
        color: Theme.panel
        radius: Theme.dialogRadius
        border.color: Theme.borderStrong
        border.width: 1
    }
    // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
    FluentElevation {
        level: "overlay"
        target: root
    }

    contentItem: Item {
        implicitWidth: 1120
        implicitHeight: 580

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 64
                color: Theme.panel

                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 1
                    color: Theme.border
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 18
                    anchors.rightMargin: 16
                    spacing: 12

                    FluentIconBadge {
                        iconName: "plc"
                        size: 38
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Label {
                            text: Language.text("IO 语义映射")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontTitle
                            font.weight: Font.DemiBold
                        }
                        Label {
                            text: root.dirty ? Language.text("有未应用的修改") : Language.text("每个输入点独立配置语义、地址、有效电平和状态机事件")
                            color: root.dirty ? Theme.warning : Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                    }

                    ActionButton {
                        label: Language.text("+ IO 点")
                        onClicked: root.addBinding()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 46
                Layout.leftMargin: 6
                Layout.rightMargin: 6
                Layout.topMargin: 8
                color: Theme.surface
                radius: Theme.controlRadius
                border.width: 1
                border.color: Theme.border

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    spacing: 4
                    Label { text: Language.text("批量"); color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                    FluentComboBox {
                        id: batchConnectionBox
                        Layout.preferredWidth: 110
                        Layout.preferredHeight: 30
                        compact: true
                        model: root.connectionNames
                    }
                    ActionButton {
                        label: Language.text("应用连接")
                        available: root.connectionNames.length > 0
                        onClicked: root.applyAllConnection(batchConnectionBox.currentText)
                    }
                    FluentComboBox {
                        id: batchSemanticBox
                        Layout.preferredWidth: Theme.fieldShortWidth
                        Layout.preferredHeight: 30
                        compact: true
                        model: root.semanticSourceLabels
                        displayText: Language.text(currentText)
                        textFormatter: function(value) { return Language.text(value) }
                    }
                    ActionButton {
                        label: Language.text("应用语义")
                        onClicked: root.applyAllSemantic(root.semantics[batchSemanticBox.currentIndex])
                    }
                    Item { Layout.fillWidth: true }
                    Label { text: Language.text("起始地址"); color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                    FluentTextField {
                        id: batchStartAddressField
                        Layout.preferredWidth: 48
                        Layout.preferredHeight: 30
                        text: "0"
                        horizontalAlignment: TextInput.AlignLeft
                    }
                    Label { text: Language.text("步长"); color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                    FluentTextField {
                        id: batchAddressStepField
                        Layout.preferredWidth: 44
                        Layout.preferredHeight: 30
                        text: "1"
                        horizontalAlignment: TextInput.AlignLeft
                    }
                    ActionButton {
                        label: Language.text("地址重排")
                        onClicked: root.rebaseAddresses(batchStartAddressField.text,
                                                         batchAddressStepField.text)
                    }
                    ActionButton { label: Language.text("全启用"); onClicked: root.setAllEnabled(true) }
                    ActionButton { label: Language.text("全停用"); onClicked: root.setAllEnabled(false) }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 38
                Layout.leftMargin: 6
                Layout.rightMargin: 6
                Layout.topMargin: 10
                color: Theme.tableHeader
                radius: Theme.controlRadius

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 4

                    Label { text: Language.text("启用"); Layout.preferredWidth: 44; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold }
                    Label { text: Language.text("名称"); Layout.preferredWidth: 80; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold }
                    Label { text: Language.text("连接"); Layout.preferredWidth: 112; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold }
                    Label { text: Language.text("地址"); Layout.preferredWidth: 64; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold }
                    Label { text: Language.text("位"); Layout.preferredWidth: 54; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold }
                    Label { text: Language.text("语义"); Layout.preferredWidth: Theme.fieldShortWidth; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold }
                    Label { text: Language.text("区域"); Layout.preferredWidth: 100; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold }
                    Label { text: Language.text("状态机事件"); Layout.preferredWidth: 92; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold }
                    Label { text: Language.text("有效电平"); Layout.preferredWidth: 100; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold }
                    Label { text: Language.text("自动恢复"); Layout.preferredWidth: 76; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold }
                    Label { text: Language.text("触发后复位"); Layout.preferredWidth: 76; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption; font.weight: Font.DemiBold }
                    Item { Layout.fillWidth: true }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: 6
                Layout.rightMargin: 6
                Layout.topMargin: 4
                color: Theme.editor
                radius: Theme.cardRadius
                border.color: Theme.border
                border.width: 1
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 4
                    spacing: 4

                    ListView {
                        id: bindingList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 4
                        model: bindingModel

                        delegate: Rectangle {
                            id: bindingRow
                            required property int index
                            required property string bindingId
                            required property bool enabled
                            required property string bindingName
                            required property string connection
                            required property string eventName
                            required property int address
                            required property int bitIndex
                            required property string semantic
                            required property string region
                            required property bool activeHigh
                            required property bool autoResume
                            required property bool autoReset
                            readonly property var connectionChoices: root.connectionOptions(bindingRow.connection)
                            readonly property var eventChoices: root.eventOptions(bindingRow.eventName)
                            width: ListView.view.width
                            height: 42
                            radius: Theme.controlRadius
                            color: enabled ? Theme.surface : Theme.canvas
                            border.color: bindingRow.bindingId === root.focusBindingId
                                          ? Theme.accent
                                          : (enabled ? Theme.border : Theme.borderStrong)
                            border.width: bindingRow.bindingId === root.focusBindingId ? 2 : 1

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 4
                                anchors.rightMargin: 4
                                spacing: 4

                                FluentCheckBox {
                                    Layout.preferredWidth: 44
                                    checked: bindingRow.enabled
                                    onToggled: root.updateBinding(bindingRow.index, "enabled", checked)
                                }

                                FluentTextField {
                                    Layout.preferredWidth: 80
                                    Layout.preferredHeight: 30
                                    text: bindingRow.bindingName
                                    compact: true
                                    font.pixelSize: Theme.fontCaption
                                    onTextEdited: root.updateBinding(bindingRow.index, "bindingName", text)
                                }

                                FluentComboBox {
                                    id: connectionSelector
                                    objectName: "inputConnectionCombo"
                                    Layout.preferredWidth: 112
                                    Layout.preferredHeight: 30
                                    compact: true
                                    model: bindingRow.connectionChoices
                                    textRole: "label"
                                    popupMinimumWidth: 190
                                    modified: bindingRow.enabled
                                              && !root.isConnectionAvailable(bindingRow.connection)
                                    accessibleLabel: Language.text("连接")
                                    Binding on currentIndex {
                                        value: root.connectionOptionIndex(
                                                   bindingRow.connectionChoices,
                                                   bindingRow.connection)
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onActivated: {
                                        var option = bindingRow.connectionChoices[currentIndex]
                                        if (option)
                                            root.updateBinding(bindingRow.index, "connection",
                                                               option.value)
                                    }
                                    ToolTip.visible: connectionSelector.hovered
                                                     && bindingRow.connection !== ""
                                                     && !root.isConnectionAvailable(
                                                         bindingRow.connection)
                                    ToolTip.delay: 450
                                    ToolTip.text: bindingRow.connection + " · "
                                                  + Language.text("不可用")
                                }

                                FluentSpinBox {
                                    Layout.preferredWidth: 64
                                    Layout.preferredHeight: 30
                                    compact: true
                                    from: 0
                                    to: 65535
                                    Binding on value {
                                        value: bindingRow.address
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onValueModified: root.updateBinding(bindingRow.index, "address", value)
                                }

                                FluentSpinBox {
                                    Layout.preferredWidth: 54
                                    Layout.preferredHeight: 30
                                    compact: true
                                    enabled: bindingRow.region === "holding" || bindingRow.region === "input"
                                    from: 0
                                    to: 31
                                    Binding on value {
                                        value: bindingRow.bitIndex
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onValueModified: root.updateBinding(bindingRow.index, "bitIndex", value)
                                }

                                FluentComboBox {
                                    Layout.preferredWidth: Theme.fieldShortWidth
                                    Layout.preferredHeight: 30
                                    compact: true
                                    model: root.semanticSourceLabels
                                    Binding on currentIndex {
                                        value: root.semanticIndex(bindingRow.semantic)
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onActivated: root.updateBinding(bindingRow.index, "semantic",
                                                                    root.semantics[currentIndex])
                                    displayText: Language.text(currentText)
                                    textFormatter: function(value) { return Language.text(value) }
                                }

                                FluentComboBox {
                                    Layout.preferredWidth: 100
                                    Layout.preferredHeight: 30
                                    compact: true
                                    model: root.regionSourceLabels
                                    Binding on currentIndex {
                                        value: root.regionIndex(bindingRow.region)
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onActivated: root.updateBinding(bindingRow.index, "region",
                                                                    root.regions[currentIndex])
                                    displayText: Language.text(currentText)
                                    textFormatter: function(value) { return Language.text(value) }
                                }

                                FluentComboBox {
                                    id: stateEventSelector
                                    objectName: "inputEventCombo"
                                    Layout.preferredWidth: 92
                                    Layout.preferredHeight: 30
                                    compact: true
                                    model: bindingRow.eventChoices
                                    textRole: "label"
                                    valueRole: "value"
                                    popupMinimumWidth: 190
                                    accessibleLabel: Language.text("状态机事件")
                                    modified: bindingRow.enabled
                                              && root.isEventUnavailable(bindingRow.eventName)
                                    Binding on currentIndex {
                                        value: root.eventOptionIndex(bindingRow.eventChoices,
                                                                     bindingRow.eventName)
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onActivated: function(index) {
                                        var option = bindingRow.eventChoices[index]
                                        if (option)
                                            root.updateBinding(bindingRow.index, "eventName",
                                                               option.value)
                                    }
                                    ToolTip.visible: hovered
                                                     && root.isEventUnavailable(bindingRow.eventName)
                                    ToolTip.delay: 450
                                    ToolTip.text: bindingRow.eventName + " · "
                                                  + Language.text("不可用")
                                }

                                FluentComboBox {
                                    Layout.preferredWidth: 100
                                    Layout.preferredHeight: 30
                                    compact: true
                                    model: root.activeLevelSourceLabels
                                    Binding on currentIndex {
                                        value: bindingRow.activeHigh ? 0 : 1
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onActivated: root.updateBinding(bindingRow.index, "activeHigh", currentIndex === 0)
                                    displayText: Language.text(currentText)
                                    textFormatter: function(value) { return Language.text(value) }
                                }

                                FluentCheckBox {
                                    Layout.preferredWidth: 76
                                    checked: bindingRow.autoResume
                                    enabled: bindingRow.semantic === "hold"
                                    onToggled: root.updateBinding(bindingRow.index, "autoResume", checked)
                                }

                                FluentCheckBox {
                                    Layout.preferredWidth: 76
                                    checked: bindingRow.autoReset
                                    enabled: bindingRow.region === "holding"
                                    onToggled: root.updateBinding(bindingRow.index, "autoReset", checked)
                                }

                                Item { Layout.fillWidth: true }

                                ActionButton {
                                    label: Language.text("删除")
                                    danger: true
                                    onClicked: root.removeBinding(bindingRow.index)
                                }
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: bindingModel.count === 0
                        text: Language.text("尚未配置 IO 语义")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontBody
                        horizontalAlignment: Text.AlignHCenter
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 56
                color: Theme.surface

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14

                    Label {
                        Layout.fillWidth: true
                        text: root.validationMessage !== ""
                              ? root.validationMessage
                              : Language.text("“保持条件”使用电平语义；其余语义使用上升沿触发")
                        color: root.validationMessage !== ""
                               ? Theme.danger : Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideRight
                    }
                    ActionButton {
                        label: Language.text("取消")
                        onClicked: root.close()
                    }
                    ActionButton {
                        label: Language.text("应用 IO 语义")
                        primary: true
                        onClicked: root.acceptChanges()
                    }
                }
            }
        }
    }
}
