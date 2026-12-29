import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
pragma ComponentBehavior: Bound

// 状态机 IO 输出映射：状态进入时写激活值，离开时写复位值。
// 目前支持 Modbus holding/coil、OPC UA node、EtherNet/IP tag。
Popup {
    id: root

    // 统一浮层过渡：淡入 + 上浮 + 轻微放大
    FluentPopupTransition {
        id: popupTransition
        target: root
        riseDistance: 12
    }
    enter: popupTransition.enterTransition
    exit: popupTransition.exitTransition

    property var stateOptions: []
    property var connectionOptions: []
    property var connectionTypes: ({})
    property bool dirty: false
    property string errorText: ""
    property string focusOutputId: ""
    signal outputAccepted(var outputs)

    modal: true
    padding: 18
    width: 780
    height: 580
    anchors.centerIn: Overlay.overlay
    closePolicy: Popup.CloseOnEscape

    function uniqueOutputId() {
        var id = ""
        var next = outputModel.count + 1
        do {
            id = "output" + next
            ++next
        } while (outputIndexFor(id) >= 0)
        return id
    }

    function stateChoices(current) {
        const value = String(current === undefined || current === null ? "" : current).trim()
        const source = stateOptions || []
        const result = [{
            value: "",
            label: source.length === 0 ? Language.text("暂无已创建状态")
                                      : Language.text("未关联状态"),
            unavailable: false
        }]
        if (value !== "" && source.indexOf(value) < 0) {
            result.push({
                value: value,
                label: Language.text("不可用") + " · " + value,
                unavailable: true
            })
        }
        for (var i = 0; i < source.length; ++i) {
            const stateId = String(source[i] || "").trim()
            if (stateId !== "")
                result.push({ value: stateId, label: stateId, unavailable: false })
        }
        return result
    }

    function stateChoiceIndex(options, current) {
        const value = String(current === undefined || current === null ? "" : current).trim()
        for (var i = 0; i < options.length; ++i) {
            if (String(options[i].value || "") === value)
                return i
        }
        return 0
    }

    function isStateUnavailable(value) {
        const current = String(value === undefined || value === null ? "" : value).trim()
        return current === "" || (stateOptions || []).indexOf(current) < 0
    }

    function connectionChoices(current) {
        const value = String(current === undefined || current === null ? "" : current).trim()
        const source = connectionOptions || []
        const result = []
        if (value === "") {
            result.push({
                value: "",
                label: source.length === 0 ? Language.text("暂无已创建连接")
                                           : Language.text("请选择连接"),
                unavailable: true
            })
        } else if (source.indexOf(value) < 0) {
            result.push({
                value: value,
                label: Language.text("不可用") + " · " + value,
                unavailable: true
            })
        }
        for (var i = 0; i < source.length; ++i) {
            const name = String(source[i] || "").trim()
            if (name !== "")
                result.push({ value: name, label: name, unavailable: false })
        }
        return result
    }

    function connectionChoiceIndex(options, current) {
        const value = String(current === undefined || current === null ? "" : current).trim()
        for (var i = 0; i < options.length; ++i) {
            if (String(options[i].value || "") === value)
                return i
        }
        return 0
    }

    function isConnectionUnavailable(value) {
        const current = String(value === undefined || value === null ? "" : value).trim()
        return current === "" || (connectionOptions || []).indexOf(current) < 0
    }

    function outputIndexFor(id) {
        for (var i = 0; i < outputModel.count; ++i) {
            if (outputModel.get(i).outputId === id)
                return i
        }
        return -1
    }

    function updateOutput(index, field, value) {
        if (index < 0 || index >= outputModel.count)
            return
        outputModel.setProperty(index, field, value)
        dirty = true
        errorText = ""
    }

    function compatibleRegions(connectionName) {
        if (!connectionTypes || Object.keys(connectionTypes).length === 0)
            return ["holding", "coil", "opcua", "ethernetip"]
        var type = String(connectionTypes[connectionName] || "")
        if (type === "modbusTcp" || type === "modbusRtu")
            return ["holding", "coil"]
        if (type === "opcua")
            return ["opcua"]
        if (type === "ethernetip")
            return ["ethernetip"]
        return []
    }

    function regionChoices(connectionName, current) {
        const region = String(current === undefined || current === null ? "" : current).trim()
        const valid = compatibleRegions(connectionName)
        const result = [{
            value: "",
            label: valid.length === 0 ? Language.text("暂无可用区域")
                                      : Language.text("选择区域"),
            unavailable: false
        }]
        if (region !== "" && valid.indexOf(region) < 0) {
            result.push({
                value: region,
                label: Language.text("不可用") + " · " + region,
                unavailable: true
            })
        }
        for (var i = 0; i < valid.length; ++i)
            result.push({ value: valid[i], label: valid[i], unavailable: false })
        return result
    }

    function regionChoiceIndex(options, current) {
        const region = String(current === undefined || current === null ? "" : current).trim()
        for (var i = 0; i < options.length; ++i) {
            if (String(options[i].value || "") === region)
                return i
        }
        return 0
    }

    function isRegionUnavailable(connectionName, value) {
        const region = String(value === undefined || value === null ? "" : value).trim()
        return region === "" || compatibleRegions(connectionName).indexOf(region) < 0
    }

    function setOutputConnection(index, connectionName) {
        if (index < 0 || index >= outputModel.count)
            return
        updateOutput(index, "connection", connectionName)
        var options = compatibleRegions(connectionName)
        if (options.length > 0 && options.indexOf(String(outputModel.get(index).region)) < 0)
            updateOutput(index, "region", options[0])
    }

    function removeOutput(index) {
        if (index < 0 || index >= outputModel.count)
            return
        outputModel.remove(index)
        dirty = true
    }

    function openWith(outputs, states, connections, startNew, focusId, types) {
        stateOptions = states || []
        connectionOptions = connections || []
        connectionTypes = types || ({})
        errorText = ""
        outputModel.clear()
        var list = outputs || []
        for (var i = 0; i < list.length; ++i) {
            var item = list[i] || {}
            outputModel.append({
                outputId: item.id || ("output" + (i + 1)),
                outputName: String(item.name || ""),
                stateId: item.stateId || (stateOptions.length > 0 ? stateOptions[0] : ""),
                connection: item.connection || (connectionOptions.length > 0 ? connectionOptions[0] : ""),
                region: item.region || "holding",
                target: String(item.target !== undefined ? item.target : (item.address !== undefined ? item.address : "0")),
                activeValue: String(item.activeValue !== undefined ? item.activeValue : "1"),
                inactiveValue: String(item.inactiveValue !== undefined ? item.inactiveValue : "0")
            })
        }
        dirty = false
        focusOutputId = focusId || ""
        if (startNew === true)
            addOutput()
        var focusIndex = outputIndexFor(focusOutputId)
        if (focusIndex >= 0)
            Qt.callLater(function() {
                if (outputsList)
                    outputsList.positionViewAtIndex(focusIndex, ListView.Contain)
            })
        open()
    }

    function collect() {
        var result = []
        for (var i = 0; i < outputModel.count; ++i) {
            var item = outputModel.get(i)
            result.push({
                id: item.outputId,
                name: item.outputName,
                stateId: item.stateId,
                connection: item.connection,
                region: item.region,
                target: item.target,
                activeValue: item.activeValue,
                inactiveValue: item.inactiveValue
            })
        }
        return result
    }

    function addOutput() {
        var id = uniqueOutputId()
        var defaultConnection = connectionOptions.length > 0 ? connectionOptions[0] : ""
        var defaultRegions = compatibleRegions(defaultConnection)
        outputModel.append({
            outputId: id,
            outputName: "",
            stateId: stateOptions.length > 0 ? stateOptions[0] : "",
            connection: defaultConnection,
            region: defaultRegions.length > 0 ? defaultRegions[0] : "holding",
            target: "0",
            activeValue: "1",
            inactiveValue: "0"
        })
        dirty = true
        errorText = ""
        focusOutputId = id
        return id
    }

    function validateOutputs() {
        for (var i = 0; i < outputModel.count; ++i) {
            var item = outputModel.get(i)
            var stateId = String(item.stateId || "").trim()
            var connection = String(item.connection || "").trim()
            var region = String(item.region || "").trim()
            var target = String(item.target || "").trim()
            var activeValue = String(item.activeValue === undefined ? "" : item.activeValue).trim()
            var inactiveValue = String(item.inactiveValue === undefined ? "" : item.inactiveValue).trim()

            if (stateId === "") {
                errorText = Language.text("输出映射缺少状态")
                return false
            }
            if (stateOptions.length > 0 && stateOptions.indexOf(stateId) < 0) {
                errorText = Language.text("状态不存在：") + stateId
                return false
            }
            if (connection === "") {
                errorText = Language.text("输出映射缺少连接")
                return false
            }
            if (connectionOptions.length > 0 && connectionOptions.indexOf(connection) < 0) {
                errorText = Language.text("连接不存在：") + connection
                return false
            }
            if (region === "") {
                errorText = Language.text("输出映射缺少区域")
                return false
            }
            if (compatibleRegions(connection).indexOf(region) < 0) {
                errorText = Language.text("输出区域与连接不匹配：") + region + " / " + connection
                return false
            }
            if (target === "") {
                errorText = Language.text("输出目标不能为空")
                return false
            }
            if (region === "holding" || region === "coil") {
                var address = Number(target)
                if (!isFinite(address) || address < 0 || address > 65535
                        || Math.floor(address) !== address) {
                    errorText = Language.text("地址必须是 0-65535 的整数")
                    return false
                }
            }
            if (region === "holding") {
                var activeNumber = Number(activeValue)
                var inactiveNumber = Number(inactiveValue)
                if (activeValue === "" || inactiveValue === ""
                        || !isFinite(activeNumber) || !isFinite(inactiveNumber)
                        || activeNumber < 0 || activeNumber > 65535
                        || inactiveNumber < 0 || inactiveNumber > 65535
                        || Math.floor(activeNumber) !== activeNumber
                        || Math.floor(inactiveNumber) !== inactiveNumber) {
                    errorText = Language.text("保持寄存器值必须是 0-65535 的整数")
                    return false
                }
            } else if (region === "coil") {
                var allowed = ["0", "1", "true", "false"]
                if (allowed.indexOf(activeValue.toLowerCase()) < 0
                        || allowed.indexOf(inactiveValue.toLowerCase()) < 0) {
                    errorText = Language.text("线圈值必须是 0/1 或 true/false")
                    return false
                }
            } else if (activeValue === "" || inactiveValue === "") {
                errorText = Language.text("激活值和复位值不能为空")
                return false
            }
        }
        errorText = ""
        return true
    }

    function acceptChanges() {
        if (!validateOutputs())
            return
        outputAccepted(collect())
        close()
    }

    ListModel { id: outputModel }

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.color: Theme.borderStrong
        border.width: 1
    }
    // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
    FluentElevation {
        level: "overlay"
        target: root
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            FluentIconBadge {
                iconName: "plc"
                tone: "success"
                size: 38
            }

            Label {
                Layout.fillWidth: true
                text: Language.text("IO 输出映射")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
            }
            FluentButton {
                compact: true
                label: Language.text("+ 输出")
                kind: "subtle"
                onClicked: root.addOutput()
            }
        }

        Label {
            Layout.fillWidth: true
                text: root.dirty ? Language.text("有未应用的修改")
                                 : Language.text("状态进入时写激活值，离开时写复位值；总览/停止时全部写复位值")
                color: root.dirty ? Theme.warning : Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            wrapMode: Text.Wrap
        }
        Label {
            Layout.fillWidth: true
            visible: root.errorText !== ""
            text: root.errorText
            color: Theme.danger
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            wrapMode: Text.Wrap
        }

        ListView {
            id: outputsList
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 6
            boundsBehavior: Flickable.StopAtBounds
            model: outputModel

            delegate: Rectangle {
                id: outputRow
                required property int index
                required property string outputId
                required property string outputName
                required property string stateId
                required property string connection
                required property string region
                required property string target
                required property string activeValue
                required property string inactiveValue

                width: outputsList.width
                height: 94
                color: Theme.surface
                radius: Theme.cardRadius
                border.color: outputRow.outputId === root.focusOutputId
                              ? Theme.accent : Theme.border
                border.width: outputRow.outputId === root.focusOutputId ? 2 : 1

                Column {
                    id: cardColumn
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    RowLayout {
                        width: parent.width
                        spacing: 6

                        FluentComboBox {
                            id: stateSelector
                            Layout.preferredWidth: 150
                            compact: true
                            property var stateModel: root.stateChoices(outputRow.stateId)
                            model: stateModel
                            textRole: "label"
                            valueRole: "value"
                            popupMinimumWidth: 190
                            accessibleLabel: Language.text("状态")
                            modified: root.isStateUnavailable(outputRow.stateId)
                            Binding on currentIndex {
                                value: root.stateChoiceIndex(stateSelector.stateModel,
                                                             outputRow.stateId)
                                restoreMode: Binding.RestoreBindingOrValue
                            }
                            onActivated: function(index) {
                                var option = stateModel[index]
                                if (option)
                                    root.updateOutput(outputRow.index, "stateId", option.value)
                            }
                        }
                        FluentComboBox {
                            id: connectionSelector
                            readonly property var connectionChoices:
                                root.connectionChoices(outputRow.connection)
                            Layout.preferredWidth: 130
                            compact: true
                            model: connectionChoices
                            textRole: "label"
                            valueRole: "value"
                            popupMinimumWidth: 190
                            accessibleLabel: Language.text("连接")
                            modified: root.isConnectionUnavailable(outputRow.connection)
                            Binding on currentIndex {
                                value: root.connectionChoiceIndex(connectionSelector.connectionChoices,
                                                                  outputRow.connection)
                                restoreMode: Binding.RestoreBindingOrValue
                            }
                            onActivated: function(index) {
                                var option = connectionChoices[index]
                                if (option)
                                    root.setOutputConnection(outputRow.index, option.value)
                            }
                        }
                        FluentComboBox {
                            id: regionSelector
                            readonly property var regionChoices:
                                root.regionChoices(outputRow.connection, outputRow.region)
                            Layout.preferredWidth: 120
                            compact: true
                            model: regionChoices
                            textRole: "label"
                            valueRole: "value"
                            popupMinimumWidth: 150
                            accessibleLabel: Language.text("区域")
                            modified: root.isRegionUnavailable(outputRow.connection,
                                                               outputRow.region)
                            Binding on currentIndex {
                                value: root.regionChoiceIndex(regionSelector.regionChoices,
                                                              outputRow.region)
                                restoreMode: Binding.RestoreBindingOrValue
                            }
                            onActivated: function(index) {
                                var option = regionChoices[index]
                                if (option)
                                    root.updateOutput(outputRow.index, "region", option.value)
                            }
                        }
                        FluentTextField {
                            Layout.fillWidth: false
                            Layout.preferredWidth: Theme.fieldMediumWidth
                            Layout.maximumWidth: Theme.fieldMediumWidth
                            Layout.preferredHeight: 30
                            compact: true
                            text: outputRow.target
                            placeholderText: Language.text("地址/节点/tag")
                            onTextEdited: root.updateOutput(outputRow.index,
                                                             "target", text)
                        }
                        Item { Layout.fillWidth: true }
                        FluentButton {
                            Layout.preferredWidth: 30
                            Layout.minimumWidth: 30
                            Layout.preferredHeight: 30
                            Layout.minimumHeight: 30
                            compact: true
                            kind: "subtle"
                            iconName: "close"
                            ToolTip.visible: hovered
                            ToolTip.delay: 450
                            ToolTip.text: Language.text("删除输出映射")
                            onClicked: root.removeOutput(outputRow.index)
                        }
                    }

                    RowLayout {
                        width: parent.width
                        spacing: 8
                        Label { text: Language.text("名称"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                        FluentTextField {
                            Layout.preferredWidth: 150
                            Layout.preferredHeight: 30
                            compact: true
                            text: outputRow.outputName
                            placeholderText: outputRow.stateId
                            onTextEdited: root.updateOutput(outputRow.index,
                                                             "outputName", text)
                        }
                        Label { text: Language.text("激活值"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                        FluentTextField {
                            Layout.preferredWidth: Theme.fieldNumericWidth
                            Layout.preferredHeight: 30
                            compact: true
                            text: outputRow.activeValue
                            onTextEdited: root.updateOutput(outputRow.index,
                                                             "activeValue", text)
                        }
                        Label { text: Language.text("复位值"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                        FluentTextField {
                            Layout.preferredWidth: Theme.fieldNumericWidth
                            Layout.preferredHeight: 30
                            compact: true
                            text: outputRow.inactiveValue
                            onTextEdited: root.updateOutput(outputRow.index,
                                                             "inactiveValue", text)
                        }
                        Item { Layout.fillWidth: true }
                    }
                }
            }

            footer: Label {
                width: outputsList.width
                visible: outputModel.count === 0
                text: Language.text("还没有输出映射，点右上角「+ 输出」添加")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            FluentButton {
                label: Language.text("取消")
                onClicked: root.close()
            }
            FluentButton {
                label: Language.text("保存")
                kind: "primary"
                onClicked: root.acceptChanges()
            }
        }
    }
}
