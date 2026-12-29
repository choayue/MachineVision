pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import com.lcy.core
import "../components"
import "../logic/StructuredValue.js" as StructuredValue

Popup {
    id: root
    objectName: "productionFieldsDialog"

    property var globalVariableManager: null
    property string feedbackText: ""
    property bool feedbackIsError: false
    property int jsonEditingIndex: -1

    signal fieldsSaved()

    function setFeedback(message, isError) {
        feedbackText = String(message || "")
        feedbackIsError = isError === true
    }

    function fieldNameFromVariable(name) {
        return String(name || "").slice("record.".length)
    }

    function jsonSummary(text) {
        const parsed = StructuredValue.parseContainer(text)
        if (!parsed.ok)
            return Language.text("JSON 无效")
        const isArray = Array.isArray(parsed.value)
        const count = isArray ? parsed.value.length
                              : Object.keys(parsed.value).length
        return (isArray ? Language.text("数组") : Language.text("对象"))
                + " · " + count
    }

    function prepareFieldValue(row) {
        let value = row.valueText
        if (row.fieldType === "number") {
            const raw = String(row.valueText || "").trim()
            if (raw === "" || !isFinite(Number(raw)))
                return { ok: false, value: null,
                         error: Language.text("请填写数字字段：") + row.fieldName }
            value = Number(raw)
        } else if (row.fieldType === "boolean") {
            value = row.boolValue === true
        } else if (row.fieldType === "json") {
            const parsed = StructuredValue.parseContainer(row.valueText)
            if (!parsed.ok) {
                return { ok: false, value: null,
                         error: Language.text("JSON 字段必须是合法的对象或数组：")
                                + row.fieldName }
            }
            value = parsed.value
        } else {
            value = String(row.valueText || "").trim()
        }
        return { ok: true, value: value, error: "" }
    }

    function restoreManagerState(groups, variables) {
        if (!globalVariableManager)
            return
        globalVariableManager.setGroups(groups || [])
        const existing = globalVariableManager.variables || []
        for (let index = 0; index < existing.length; ++index)
            globalVariableManager.removeVariable(existing[index].name)
        for (let index = 0; index < variables.length; ++index) {
            const item = variables[index] || {}
            globalVariableManager.addVariableWithGroup(
                        String(item.name || ""), String(item.type || "string"),
                        item.value, String(item.group || ""))
        }
    }

    function openWith(variables) {
        fieldModel.clear()
        const source = variables && variables.length !== undefined ? variables : []
        for (let index = 0; index < source.length; ++index) {
            const variable = source[index] || ({})
            const name = String(variable.name || "")
            if (!name.startsWith("record.") || fieldNameFromVariable(name) === "")
                continue
            const type = String(variable.type || "string")
            fieldModel.append({
                variableName: name,
                fieldName: fieldNameFromVariable(name),
                fieldType: type,
                group: String(variable.group || ""),
                valueText: type === "json"
                        ? StructuredValue.stringify(variable.value, false)
                        : (variable.value === undefined || variable.value === null
                           ? "" : String(variable.value)),
                boolValue: variable.value === true
                        || String(variable.value).toLowerCase() === "true"
            })
        }
        setFeedback("", false)
        open()
    }

    function saveFields() {
        if (!globalVariableManager || typeof globalVariableManager.addVariableWithGroup
                !== "function") {
            setFeedback(Language.text("全局变量管理器不可用"), true)
            return
        }
        const prepared = []
        for (let index = 0; index < fieldModel.count; ++index) {
            const row = fieldModel.get(index)
            const checked = prepareFieldValue(row)
            if (!checked.ok) {
                setFeedback(checked.error, true)
                return
            }
            prepared.push({
                variableName: row.variableName,
                fieldName: row.fieldName,
                fieldType: row.fieldType,
                group: row.group,
                value: checked.value
            })
        }

        const previousGroups = (globalVariableManager.groups || []).slice()
        const previousVariables = JSON.parse(JSON.stringify(
                    globalVariableManager.variables || []))
        for (let index = 0; index < prepared.length; ++index) {
            const item = prepared[index]
            const added = globalVariableManager.addVariableWithGroup(
                        item.variableName, item.fieldType, item.value, item.group)
            if (added === false) {
                restoreManagerState(previousGroups, previousVariables)
                setFeedback(Language.text("变量值写入失败：") + item.fieldName, true)
                return
            }
        }
        const saved = globalVariableManager.saveToFile(
                    FileConfig.scriptDir() + "/GlobalVars.json")
        if (!saved) {
            restoreManagerState(previousGroups, previousVariables)
            setFeedback(Language.text("字段保存失败，已恢复原值：GlobalVars.json 写入失败"),
                        true)
            return
        }
        fieldsSaved()
        close()
    }

    function openJsonField(index) {
        if (index < 0 || index >= fieldModel.count)
            return
        const row = fieldModel.get(index)
        if (row.fieldType !== "json")
            return
        jsonEditingIndex = index
        jsonValueEditor.openWith(Language.text("编辑 JSON 字段"),
                                 String(row.fieldName), String(row.valueText))
    }

    function applyJsonField(compactText) {
        if (jsonEditingIndex < 0 || jsonEditingIndex >= fieldModel.count)
            return
        fieldModel.setProperty(jsonEditingIndex, "valueText", String(compactText))
        jsonEditingIndex = -1
        setFeedback("", false)
    }

    modal: true
    padding: 0
    width: Math.min(560, (Overlay.overlay ? Overlay.overlay.width : 1280) - 32)
    height: Math.min(480, 196 + Math.max(62, fieldModel.count * 46))
    anchors.centerIn: Overlay.overlay
    closePolicy: Popup.CloseOnEscape
    focus: true

    onClosed: setFeedback("", false)

    FluentPopupTransition {
        id: popupTransition
        target: root
        riseDistance: 10
    }
    enter: popupTransition.enterTransition
    exit: popupTransition.exitTransition

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.color: Theme.borderStrong
        border.width: 1
    }

    FluentElevation {
        level: "overlay"
        target: root
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        anchors.topMargin: 14
        anchors.bottomMargin: 14
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            FluentIconBadge {
                Layout.preferredWidth: 32
                Layout.preferredHeight: 32
                iconName: "variables"
                tone: "accent"
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Label {
                    Layout.fillWidth: true
                    text: Language.text("生产字段")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }

                Label {
                    Layout.fillWidth: true
                    text: Language.text("运行开始时锁定字段值并写入生产记录")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.lineSoft
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            spacing: 12

            Label {
                Layout.preferredWidth: 156
                Layout.maximumWidth: 156
                text: Language.text("字段名")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontMicro
                font.weight: Font.DemiBold
            }

            Label {
                Layout.fillWidth: true
                text: Language.text("当前值")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontMicro
                font.weight: Font.DemiBold
            }

            Label {
                Layout.preferredWidth: 48
                text: Language.text("类型")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontMicro
                font.weight: Font.DemiBold
                horizontalAlignment: Text.AlignRight
            }
        }

        ListView {
            id: fieldList
            objectName: "productionFieldsList"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 46
            clip: true
            spacing: 4
            model: ListModel {
                id: fieldModel
                objectName: "productionFieldsModel"
            }
            ScrollBar.vertical: FluentScrollBar {}

            delegate: Rectangle {
                id: fieldRow
                required property int index
                required property string variableName
                required property string fieldName
                required property string fieldType
                required property string group
                required property string valueText
                required property bool boolValue

                width: fieldList.width
                height: 42
                radius: Theme.controlRadius
                color: rowHover.hovered ? Theme.hover : Theme.surfaceAlt
                border.width: 1
                border.color: Theme.lineSoft

                HoverHandler {
                    id: rowHover
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 12

                    ColumnLayout {
                        Layout.preferredWidth: 156
                        Layout.maximumWidth: 156
                        Layout.fillHeight: true
                        spacing: 0

                        Item { Layout.fillHeight: true }

                        Label {
                            Layout.fillWidth: true
                            text: fieldRow.fieldName
                            color: Theme.textPrimary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }

                        Label {
                            Layout.fillWidth: true
                            visible: fieldRow.group !== ""
                            text: fieldRow.group
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontMicro
                            elide: Text.ElideRight
                        }

                        Item { Layout.fillHeight: true }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 240
                        Layout.minimumWidth: 120
                        Layout.maximumWidth: 240
                        Layout.preferredHeight: 32
                        visible: fieldRow.fieldType !== "boolean"

                        FluentTextField {
                            anchors.fill: parent
                            compact: true
                            rightPadding: fieldRow.fieldType === "json"
                                          ? 32 : Theme.inputPaddingH
                            readOnly: fieldRow.fieldType === "json"
                            text: fieldRow.fieldType === "json"
                                  ? root.jsonSummary(fieldRow.valueText)
                                  : fieldRow.valueText
                            accessibleLabel: fieldRow.fieldName
                            placeholderText: fieldRow.fieldType === "number"
                                             ? Language.text("数字") : ""
                            ToolTip.visible: hovered && fieldRow.fieldType === "json"
                            ToolTip.text: fieldRow.valueText
                            ToolTip.delay: 350
                            onTextEdited: fieldModel.setProperty(fieldRow.index,
                                                                "valueText", text)
                        }

                        FluentButton {
                            anchors.right: parent.right
                            width: 30
                            height: 32
                            visible: fieldRow.fieldType === "json"
                            compact: true
                            kind: "subtle"
                            iconName: "expand"
                            label: ""
                            ToolTip.visible: hovered
                            ToolTip.text: Language.text("编辑 JSON 字段")
                            ToolTip.delay: 350
                            Accessible.name: Language.text("编辑 JSON 字段") + "："
                                             + fieldRow.fieldName
                            onClicked: root.openJsonField(fieldRow.index)
                        }
                    }

                    FluentSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 240
                        Layout.minimumWidth: 120
                        Layout.maximumWidth: 240
                        visible: fieldRow.fieldType === "boolean"
                        checked: fieldRow.boolValue
                        Accessible.name: fieldRow.fieldName
                        onToggled: fieldModel.setProperty(fieldRow.index,
                                                          "boolValue", checked)
                    }

                    Item {
                        Layout.fillWidth: true
                    }

                    Label {
                        Layout.preferredWidth: 48
                        text: fieldRow.fieldType
                        color: Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        horizontalAlignment: Text.AlignRight
                    }
                }
            }
        }

        Label {
            Layout.fillWidth: true
            visible: fieldModel.count === 0
            text: Language.text("在全局变量中创建以 record. 开头的变量，运行时将去掉前缀写入记录")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            wrapMode: Text.WordWrap
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.lineSoft
        }

        FluentFormFooter {
            statusText: root.feedbackText
            statusTone: root.feedbackIsError ? "danger" : "success"

            FluentButton {
                compact: true
                label: Language.text("取消")
                onClicked: root.close()
            }

            FluentButton {
                objectName: "productionFieldsSaveButton"
                compact: true
                kind: "primary"
                label: Language.text("保存")
                available: root.globalVariableManager !== null
                onClicked: root.saveFields()
            }
        }
    }

    JsonValueEditorDialog {
        id: jsonValueEditor
        objectName: "productionFieldsJsonEditor"
        onApplied: function(compactText, value) {
            root.applyJsonField(compactText)
        }
        onClosed: root.jsonEditingIndex = -1
    }
}
