import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import com.lcy.core
import "../components"
import "../logic/StructuredValue.js" as StructuredValue
pragma ComponentBehavior: Bound

// 全局变量管理页：左侧按分组筛选，右侧只编辑当前组内的变量。
Item {
    id: root

    property var globalVarMgr: null
    property string errorText: ""
    property var pendingRemovals: []
    property bool dirty: false
    property string selectedGroupKey: "__all__"
    property var groupOrder: []
    property string groupEditorMode: "add"
    property string groupError: ""
    property int stateRevision: 0
    property bool suppressManagerSync: false
    property int jsonEditingIndex: -1
    readonly property var variableTypes: ["string", "number", "boolean", "json"]

    readonly property int filteredCount: {
        stateRevision
        return countVisibleVars()
    }
    readonly property string selectedGroupTitle: {
        stateRevision
        if (selectedGroupKey === "__all__")
            return Language.text("全部变量")
        if (selectedGroupKey === "")
            return Language.text("未分组")
        return selectedGroupKey
    }
    readonly property string headerSubtitle: Language.text("变量可在脚本中直接使用同名标识符读写；保存后写入 GlobalVars.json")
    readonly property string footerStatus: errorText !== "" ? errorText
                                            : dirty ? Language.text("有未保存的修改")
                                            : Language.text("所有更改已保存")
    readonly property string footerTone: errorText !== "" ? "danger"
                                         : dirty ? "warning" : "success"
    readonly property bool customGroupSelected: selectedGroupKey !== "__all__"
                                                && selectedGroupKey !== ""
                                                && groupOrder.indexOf(selectedGroupKey) >= 0
    readonly property var moveTargets: {
        stateRevision
        var result = [{ key: "", label: Language.text("未分组") }]
        for (var i = 0; i < groupOrder.length; ++i)
            result.push({ key: groupOrder[i], label: groupOrder[i] })
        return result
    }

    Component.onDestruction: {
        if (dirty && globalVarMgr)
            saveVars()
    }

    Component.onCompleted: syncFromManager()

    onVisibleChanged: {
        if (visible && !dirty)
            syncFromManager()
    }

    Connections {
        target: root.globalVarMgr
        function onVariablesChanged() {
            if (!root.suppressManagerSync && !root.dirty)
                root.syncFromManager()
        }
        function onGroupsChanged() {
            if (!root.suppressManagerSync && !root.dirty)
                root.syncFromManager()
        }
    }

    Connections {
        target: Language
        function onLanguageRevisionChanged() {
            root.refreshGroupModel()
        }
    }

    function normalizedGroup(value) {
        return String(value === undefined || value === null ? "" : value).trim()
    }

    function editorValue(type, value) {
        if (type === "json")
            return StructuredValue.stringify(value, false)
        if (value !== null && typeof value === "object")
            return StructuredValue.stringify(value, false)
        return String(value === undefined || value === null ? "" : value)
    }

    function jsonSummary(text) {
        var parsed = StructuredValue.parseContainer(text)
        if (!parsed.ok)
            return Language.text("JSON 无效")
        var isArray = Array.isArray(parsed.value)
        var count = isArray ? parsed.value.length
                            : Object.keys(parsed.value).length
        return (isArray ? Language.text("数组") : Language.text("对象"))
                + " · " + count
    }

    function typeChoicesFor(currentType) {
        var choices = variableTypes.slice()
        var type = String(currentType || "")
        if (type !== "" && choices.indexOf(type) < 0)
            choices.push(type)
        return choices
    }

    function typeChoiceIndex(currentType) {
        return typeChoicesFor(currentType).indexOf(String(currentType || ""))
    }

    function changeVarType(index, newType) {
        if (index < 0 || index >= varModel.count)
            return
        var row = varModel.get(index)
        var type = String(newType || "string")
        var value = String(row.varValue === undefined || row.varValue === null
                           ? "" : row.varValue)
        var structured = row.varStructured === true
        if (type === "json") {
            var parsed = StructuredValue.parseContainer(value)
            value = parsed.ok ? StructuredValue.stringify(parsed.value, false) : "{}"
            structured = true
        } else {
            structured = false
        }
        varModel.setProperty(index, "varType", type)
        varModel.setProperty(index, "varValue", value)
        varModel.setProperty(index, "varStructured", structured)
        dirty = true
    }

    function openJsonEditor(index) {
        if (index < 0 || index >= varModel.count)
            return false
        var row = varModel.get(index)
        if (String(row.varType) !== "json")
            return false
        jsonEditingIndex = index
        jsonValueEditor.openWith(Language.text("编辑 JSON 变量"),
                                 String(row.varName), String(row.varValue))
        return true
    }

    function applyJsonEditor(compactText) {
        if (jsonEditingIndex < 0 || jsonEditingIndex >= varModel.count)
            return false
        var model = varModel
        model.setProperty(jsonEditingIndex, "varValue", String(compactText))
        model.setProperty(jsonEditingIndex, "varStructured", true)
        dirty = true
        jsonEditingIndex = -1
        return true
    }

    function groupDisplayLabel(groupKey) {
        var key = normalizedGroup(groupKey)
        return key === "" ? Language.text("未分组") : key
    }

    function groupChoiceIndex(groupKey) {
        var key = normalizedGroup(groupKey)
        for (var i = 0; i < moveTargets.length; ++i) {
            if (moveTargets[i].key === key)
                return i
        }
        return 0
    }

    function groupChoiceKey(index) {
        return index >= 0 && index < moveTargets.length ? moveTargets[index].key : ""
    }

    function countVisibleVars() {
        if (selectedGroupKey === "__all__")
            return varModel.count
        var count = 0
        for (var i = 0; i < varModel.count; ++i) {
            if (varModel.get(i).varGroup === selectedGroupKey)
                ++count
        }
        return count
    }

    function groupCount(groupKey) {
        var count = 0
        for (var i = 0; i < varModel.count; ++i) {
            if (String(varModel.get(i).varGroup || "") === groupKey)
                ++count
        }
        return count
    }

    function refreshGroupModel() {
        groupModel.clear()
        groupModel.append({
            key: "__all__",
            name: Language.text("全部"),
            count: varModel.count
        })
        groupModel.append({
            key: "",
            name: Language.text("未分组"),
            count: groupCount("")
        })
        for (var i = 0; i < groupOrder.length; ++i) {
            groupModel.append({
                key: groupOrder[i],
                name: groupOrder[i],
                count: groupCount(groupOrder[i])
            })
        }
        if (selectedGroupKey !== "__all__" && selectedGroupKey !== ""
                && groupOrder.indexOf(selectedGroupKey) < 0)
            selectedGroupKey = "__all__"
        stateRevision += 1
    }

    function syncFromManager() {
        varModel.clear()
        groupOrder = []
        if (!globalVarMgr) {
            pendingRemovals = []
            errorText = ""
            dirty = false
            refreshGroupModel()
            return
        }
        var managerGroups = globalVarMgr.groups || []
        for (var g = 0; g < managerGroups.length; ++g) {
            var groupName = normalizedGroup(managerGroups[g])
            if (groupName !== "" && groupOrder.indexOf(groupName) < 0)
                groupOrder.push(groupName)
        }
        var vars = globalVarMgr.variables || []
        for (var i = 0; i < vars.length; ++i) {
            var groupKey = normalizedGroup(vars[i].group)
            if (groupKey !== "" && groupOrder.indexOf(groupKey) < 0)
                groupOrder.push(groupKey)
            varModel.append({
                origName: vars[i].name,
                varName: vars[i].name,
                varType: vars[i].type,
                varValue: editorValue(vars[i].type, vars[i].value),
                varStructured: vars[i].value !== null
                                && typeof vars[i].value === "object",
                varGroup: groupKey
            })
        }
        pendingRemovals = []
        errorText = ""
        dirty = false
        refreshGroupModel()
    }

    function nextVarName() {
        var taken = {}
        for (var i = 0; i < varModel.count; ++i)
            taken[varModel.get(i).varName] = true
        var index = varModel.count + 1
        while (taken["var" + index] === true)
            ++index
        return "var" + index
    }

    function addVar() {
        var name = nextVarName()
        var groupKey = selectedGroupKey === "__all__" ? "" : selectedGroupKey
        varModel.append({
            origName: name,
            varName: name,
            varType: "number",
            varValue: "0",
            varStructured: false,
            varGroup: groupKey
        })
        dirty = true
        refreshGroupModel()
        return name
    }

    function removeVar(index) {
        if (index < 0 || index >= varModel.count)
            return false
        var removed = varModel.get(index).origName
        if (removed !== undefined && removed !== "" && pendingRemovals.indexOf(removed) < 0)
            pendingRemovals.push(removed)
        varModel.remove(index)
        dirty = true
        refreshGroupModel()
        return true
    }

    function moveVar(index, groupKey) {
        if (index < 0 || index >= varModel.count)
            return false
        var key = normalizedGroup(groupKey)
        if (key !== "" && groupOrder.indexOf(key) < 0)
            return false
        if (varModel.get(index).varGroup === key)
            return false
        varModel.setProperty(index, "varGroup", key)
        dirty = true
        refreshGroupModel()
        return true
    }

    function validateVars() {
        var seen = {}
        for (var i = 0; i < varModel.count; ++i) {
            var row = varModel.get(i)
            var name = String(row.varName).trim()
            if (name === "") {
                errorText = Language.text("变量名不能为空")
                return false
            }
            if (seen[name] === true) {
                errorText = Language.text("变量名重复：") + name
                return false
            }
            seen[name] = true
            var rawValue = String(row.varValue === undefined || row.varValue === null
                                  ? "" : row.varValue).trim()
            if (row.varType === "number"
                    && (rawValue === "" || !isFinite(Number(rawValue)))) {
                errorText = Language.text("变量值必须是数字：") + name
                return false
            }
            if (row.varType === "boolean") {
                var boolValue = String(row.varValue).trim().toLowerCase()
                if (boolValue !== "true" && boolValue !== "false"
                        && boolValue !== "1" && boolValue !== "0") {
                    errorText = Language.text("布尔值必须是 true/false/1/0：") + name
                    return false
                }
            }
            if (row.varType === "json"
                    && !StructuredValue.parseContainer(row.varValue).ok) {
                errorText = Language.text("JSON 值必须是合法的对象或数组：") + name
                return false
            }
        }
        errorText = ""
        return true
    }

    function typedValue(item) {
        if (item.varType === "number")
            return Number(item.varValue)
        if (item.varType === "boolean") {
            var boolValue = String(item.varValue).trim().toLowerCase()
            return boolValue === "true" || boolValue === "1"
        }
        if (item.varType === "json")
            return StructuredValue.parseContainer(item.varValue).value
        if (item.varStructured === true) {
            var parsed = StructuredValue.parseContainer(item.varValue)
            if (parsed.ok)
                return parsed.value
        }
        return item.varValue
    }

    function replaceManagerContents(groups, variables) {
        if (!globalVarMgr)
            return
        globalVarMgr.setGroups(groups || [])
        var existing = globalVarMgr.variables || []
        for (var i = 0; i < existing.length; ++i)
            globalVarMgr.removeVariable(existing[i].name)
        var list = variables || []
        for (var j = 0; j < list.length; ++j) {
            var item = list[j]
            globalVarMgr.addVariableWithGroup(
                String(item.name || ""),
                String(item.type || "string"),
                item.value === undefined ? "" : item.value,
                String(item.group || ""))
        }
    }

    function syncToManager() {
        if (!globalVarMgr)
            return false
        var previousSuppress = root.suppressManagerSync
        root.suppressManagerSync = true
        try {
            globalVarMgr.setGroups(groupOrder)
            var desired = {}
            for (var m = 0; m < varModel.count; ++m)
                desired[String(varModel.get(m).varName).trim()] = true
            var existing = globalVarMgr.variables || []
            for (var i = 0; i < existing.length; ++i) {
                if (desired[existing[i].name] !== true)
                    globalVarMgr.removeVariable(existing[i].name)
            }
            for (var j = 0; j < varModel.count; ++j) {
                var item = varModel.get(j)
                var name = String(item.varName).trim()
                var added = globalVarMgr.addVariableWithGroup(
                            name, item.varType, typedValue(item), item.varGroup)
                if (added === false) {
                    errorText = Language.text("变量值写入失败：") + name
                    return false
                }
                varModel.setProperty(j, "origName", name)
                varModel.setProperty(j, "varName", name)
            }
            pendingRemovals = []
            return true
        } finally {
            root.suppressManagerSync = previousSuppress
        }
    }

    function saveVars() {
        if (!globalVarMgr || !validateVars())
            return false
        var previousGroups = (globalVarMgr.groups || []).slice()
        var previousVariables = JSON.parse(JSON.stringify(globalVarMgr.variables || []))
        if (!syncToManager()) {
            root.replaceManagerContents(previousGroups, previousVariables)
            return false
        }
        var path = FileConfig.scriptDir() + "/GlobalVars.json"
        if (!globalVarMgr.saveToFile(path)) {
            var previousSuppress = root.suppressManagerSync
            root.suppressManagerSync = true
            try {
                root.replaceManagerContents(previousGroups, previousVariables)
            } finally {
                root.suppressManagerSync = previousSuppress
            }
            errorText = Language.text("全局变量保存失败：") + path
            Logger.setStatus(errorText)
            return false
        }
        dirty = false
        stateRevision += 1
        refreshGroupModel()
        Logger.setStatus(Language.status("全局变量已保存"))
        return true
    }

    function reloadVars() {
        pendingRemovals = []
        errorText = ""
        syncFromManager()
        Logger.setStatus(Language.status("已重新载入全局变量"))
    }

    function selectGroup(key) {
        if (key !== "__all__" && key !== "" && groupOrder.indexOf(key) < 0)
            return
        selectedGroupKey = key
        stateRevision += 1
    }

    function openAddGroup() {
        groupEditorMode = "add"
        groupNameField.text = ""
        groupError = ""
        groupEditor.open()
        Qt.callLater(function() {
            if (groupEditor.visible)
                groupNameField.forceActiveFocus()
        })
    }

    function openRenameGroup() {
        if (!customGroupSelected)
            return
        groupEditorMode = "rename"
        groupNameField.text = selectedGroupKey
        groupError = ""
        groupEditor.open()
        Qt.callLater(function() {
            if (groupEditor.visible) {
                groupNameField.forceActiveFocus()
                groupNameField.selectAll()
            }
        })
    }

    function submitGroupEditor() {
        var name = normalizedGroup(groupNameField.text)
        if (name === "") {
            groupError = Language.text("分组名不能为空")
            return
        }
        if (name === "__all__") {
            groupError = Language.text("该分组名称为系统保留")
            return
        }
        if (groupEditorMode === "add") {
            if (groupOrder.indexOf(name) >= 0) {
                groupError = Language.text("分组已存在：") + name
                return
            }
            groupOrder.push(name)
            selectedGroupKey = name
        } else {
            var oldName = selectedGroupKey
            if (name !== oldName && groupOrder.indexOf(name) >= 0) {
                groupError = Language.text("分组已存在：") + name
                return
            }
            if (name !== oldName) {
                var groupIndex = groupOrder.indexOf(oldName)
                if (groupIndex < 0)
                    return
                groupOrder[groupIndex] = name
                for (var i = 0; i < varModel.count; ++i) {
                    if (varModel.get(i).varGroup === oldName)
                        varModel.setProperty(i, "varGroup", name)
                }
                selectedGroupKey = name
            }
        }
        dirty = true
        groupError = ""
        groupEditor.close()
        refreshGroupModel()
    }

    function requestRemoveGroup() {
        if (customGroupSelected)
            removeGroupConfirm.open()
    }

    function confirmRemoveGroup() {
        if (!customGroupSelected) {
            removeGroupConfirm.close()
            return
        }
        var name = selectedGroupKey
        var index = groupOrder.indexOf(name)
        if (index >= 0)
            groupOrder.splice(index, 1)
        for (var i = 0; i < varModel.count; ++i) {
            if (varModel.get(i).varGroup === name)
                varModel.setProperty(i, "varGroup", "")
        }
        selectedGroupKey = ""
        dirty = true
        removeGroupConfirm.close()
        refreshGroupModel()
    }

    ListModel { id: varModel; objectName: "globalVarModel" }
    ListModel { id: groupModel }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 14

        FluentPageHeader {
            title: Language.text("全局变量")
            section: Language.text("开发")
            subtitle: root.headerSubtitle
            iconName: "variables"

            FluentButton {
                label: Language.text("新建变量")
                iconName: "plus"
                kind: "primary"
                available: root.globalVarMgr !== null
                onClicked: root.addVar()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 196
                Layout.minimumWidth: 184
                Layout.maximumWidth: 220
                Layout.fillHeight: true
                color: Theme.panel
                radius: Theme.cardRadius
                border.color: Theme.border
                border.width: 1

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8

                    FluentPanelHeader {
                        Layout.fillWidth: true
                        title: Language.text("分组")
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 5

                        FluentButton {
                            Layout.fillWidth: true
                            compact: true
                            label: Language.text("新增分组")
                            iconName: "plus"
                            onClicked: root.openAddGroup()
                        }
                        FluentButton {
                            Layout.preferredWidth: 30
                            compact: true
                            kind: "subtle"
                            iconName: "edit"
                            label: ""
                            available: root.customGroupSelected
                            ToolTip.visible: hovered
                            ToolTip.text: Language.text("重命名分组")
                            ToolTip.delay: 350
                            Accessible.name: Language.text("重命名分组")
                            onClicked: root.openRenameGroup()
                        }
                        FluentButton {
                            Layout.preferredWidth: 30
                            compact: true
                            kind: "subtle"
                            iconName: "clear"
                            label: ""
                            available: root.customGroupSelected
                            ToolTip.visible: hovered
                            ToolTip.text: Language.text("删除分组")
                            ToolTip.delay: 350
                            Accessible.name: Language.text("删除分组")
                            onClicked: root.requestRemoveGroup()
                        }
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 2
                        model: groupModel
                        ScrollBar.vertical: FluentScrollBar { }

                        delegate: FluentListItem {
                            id: groupRow
                            required property string key
                            required property string name
                            required property int count

                            width: Math.max(0, ListView.view.width - 8)
                            compact: true
                            selected: root.selectedGroupKey === groupRow.key
                            title: groupRow.name
                            tagText: String(groupRow.count)
                            tagTone: groupRow.selected ? "accent" : "neutral"
                            onActivated: root.selectGroup(groupRow.key)
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: Theme.panel
                radius: Theme.cardRadius
                border.color: Theme.border
                border.width: 1

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    FluentPanelHeader {
                        Layout.fillWidth: true
                        title: root.selectedGroupTitle
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 36
                        visible: root.filteredCount > 0
                        radius: Theme.controlRadius
                        color: Theme.tableHeader

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 0
                            anchors.rightMargin: 8
                            spacing: 8

                            Label {
                                Layout.preferredWidth: 156
                                text: Language.text("变量名")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                            Label {
                                Layout.preferredWidth: 112
                                text: Language.text("类型")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                            Label {
                                Layout.preferredWidth: 136
                                text: Language.text("值")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                            Label {
                                Layout.preferredWidth: 120
                                text: Language.text("所属分组")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                            Item { Layout.fillWidth: true }
                            Label {
                                Layout.preferredWidth: 56
                                text: Language.text("操作")
                                horizontalAlignment: Text.AlignRight
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                        }
                    }

                    ScrollView {
                        id: variableScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        visible: root.filteredCount > 0
                        contentWidth: availableWidth
                        rightPadding: 8
                        ScrollBar.vertical: FluentScrollBar { }
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        ColumnLayout {
                            width: Math.max(0, variableScroll.availableWidth)
                            spacing: 7

                            Repeater {
                                model: varModel
                                RowLayout {
                                    id: varRow
                                    required property int index
                                    required property string varName
                                    required property string varType
                                    required property string varValue
                                    required property bool varStructured
                                    required property string varGroup
                                    readonly property bool groupVisible: root.selectedGroupKey === "__all__"
                                                                          || varGroup === root.selectedGroupKey

                                    Layout.fillWidth: true
                                    visible: groupVisible
                                    spacing: 8

                                    FluentTextField {
                                        Layout.preferredWidth: 156
                                        Layout.preferredHeight: 36
                                        text: varRow.varName
                                        onTextEdited: {
                                            varModel.setProperty(varRow.index, "varName", text)
                                            root.dirty = true
                                        }
                                    }
                                    FluentComboBox {
                                        id: typeCombo
                                        Layout.preferredWidth: 112
                                        Layout.preferredHeight: 36
                                        model: root.typeChoicesFor(varRow.varType)
                                        Binding on currentIndex {
                                            value: root.typeChoiceIndex(varRow.varType)
                                            restoreMode: Binding.RestoreBindingOrValue
                                        }
                                        onActivated: {
                                            root.changeVarType(varRow.index, currentText)
                                        }
                                    }
                                    Item {
                                        Layout.preferredWidth: 136
                                        Layout.preferredHeight: 36

                                        FluentTextField {
                                            anchors.fill: parent
                                            rightPadding: varRow.varType === "json"
                                                          ? 32 : Theme.inputPaddingH
                                            readOnly: varRow.varType === "json"
                                            text: varRow.varType === "json"
                                                  ? root.jsonSummary(varRow.varValue)
                                                  : varRow.varValue
                                            onTextEdited: {
                                                varModel.setProperty(varRow.index,
                                                                     "varValue", text)
                                                varModel.setProperty(varRow.index,
                                                                     "varStructured", false)
                                                root.dirty = true
                                            }
                                            ToolTip.visible: hovered
                                                             && varRow.varType === "json"
                                            ToolTip.text: varRow.varValue
                                            ToolTip.delay: 350
                                        }

                                        FluentButton {
                                            anchors.right: parent.right
                                            width: 30
                                            height: 36
                                            visible: varRow.varType === "json"
                                            compact: true
                                            kind: "subtle"
                                            iconName: "expand"
                                            label: ""
                                            objectName: "globalJsonEditButton_" + varRow.index
                                            available: root.globalVarMgr !== null
                                            ToolTip.visible: hovered
                                            ToolTip.text: Language.text("编辑 JSON 值")
                                            ToolTip.delay: 350
                                            Accessible.name: Language.text("编辑 JSON 值") + "："
                                                             + varRow.varName
                                            onClicked: root.openJsonEditor(varRow.index)
                                        }
                                    }
                                    FluentComboBox {
                                        id: groupCombo
                                        objectName: "globalVariableGroup_" + varRow.index
                                        Layout.preferredWidth: 120
                                        Layout.preferredHeight: 36
                                        model: root.moveTargets
                                        textRole: "label"
                                        currentIndex: root.groupChoiceIndex(varRow.varGroup)
                                        accessibleLabel: Language.text("移动到分组") + "："
                                                         + varRow.varName + " ("
                                                         + root.groupDisplayLabel(varRow.varGroup) + ")"
                                        ToolTip.visible: hovered
                                        ToolTip.text: Language.text("移动到分组") + "："
                                                      + root.groupDisplayLabel(varRow.varGroup)
                                        ToolTip.delay: 350
                                        onActivated: function(index) {
                                            root.moveVar(varRow.index, root.groupChoiceKey(index))
                                        }
                                    }
                                    Item { Layout.fillWidth: true }

                                    Item {
                                        Layout.preferredWidth: 56
                                        Layout.preferredHeight: 36

                                        FluentButton {
                                            anchors.right: parent.right
                                            width: 30
                                            height: 36
                                            compact: true
                                            kind: "subtle"
                                            iconName: "close"
                                            label: ""
                                            available: root.globalVarMgr !== null
                                            ToolTip.visible: hovered
                                            ToolTip.text: Language.text("删除变量")
                                            ToolTip.delay: 350
                                            Accessible.name: Language.text("删除变量")
                                            onClicked: root.removeVar(varRow.index)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    FluentEmptyState {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: varModel.count === 0
                        iconName: "variables"
                        title: Language.text("还没有全局变量")
                        description: Language.text("添加第一个变量；保存后可在脚本中通过 global 对象读写。")
                        actionText: Language.text("新建变量")
                        actionVisible: root.globalVarMgr !== null
                        onActionTriggered: root.addVar()
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 120
                        visible: varModel.count > 0 && root.filteredCount === 0

                        FluentEmptyState {
                            anchors.centerIn: parent
                            width: Math.min(parent.width - 20, 300)
                            iconName: "variables"
                            title: Language.text("当前分组暂无变量")
                            description: Language.text("新建的变量会自动归入当前分组。")
                            actionText: Language.text("新建变量")
                            actionVisible: root.globalVarMgr !== null
                            onActionTriggered: root.addVar()
                        }
                    }

                    Item { Layout.fillHeight: true; visible: root.filteredCount > 0 }

                    FluentFormFooter {
                        statusText: Language.status(root.footerStatus)
                        statusTone: root.footerTone

                        FluentButton {
                            compact: true
                            label: Language.text("重新载入")
                            iconName: "refresh"
                            onClicked: root.reloadVars()
                        }
                        FluentButton {
                            compact: true
                            label: Language.text("保存")
                            iconName: "save"
                            available: root.globalVarMgr !== null
                            onClicked: root.saveVars()
                        }
                    }
                }
            }
        }
    }

    JsonValueEditorDialog {
        id: jsonValueEditor
        objectName: "globalJsonValueEditor"
        onApplied: function(compactText, value) {
            root.applyJsonEditor(compactText)
        }
        onClosed: root.jsonEditingIndex = -1
    }

    Popup {
        id: groupEditor
        objectName: "globalVariableGroupEditor"
        anchors.centerIn: Overlay.overlay
        width: 360
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 18

        FluentPopupTransition {
            target: groupEditor
            riseDistance: 10
        }

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.color: Theme.borderStrong
            border.width: 1
            FluentElevation {
                level: "overlay"
                target: groupEditor
            }
        }

        contentItem: ColumnLayout {
            spacing: 12

            Label {
                Layout.fillWidth: true
                text: root.groupEditorMode === "add"
                      ? Language.text("新增分组") : Language.text("重命名分组")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
            }
            FluentTextField {
                id: groupNameField
                objectName: "globalVariableGroupNameField"
                Layout.preferredWidth: Theme.fieldWideWidth
                Layout.preferredHeight: 34
                placeholderText: Language.text("分组名称")
                onTextEdited: root.groupError = ""
                onAccepted: root.submitGroupEditor()
            }
            Label {
                Layout.fillWidth: true
                visible: root.groupError !== ""
                text: root.groupError
                color: Theme.danger
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.WordWrap
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                FluentButton {
                    compact: true
                    label: Language.text("取消")
                    onClicked: groupEditor.close()
                }
                FluentButton {
                    compact: true
                    kind: "primary"
                    label: Language.text("确定")
                    onClicked: root.submitGroupEditor()
                }
            }
        }
    }

    Popup {
        id: removeGroupConfirm
        anchors.centerIn: Overlay.overlay
        width: 380
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 18

        FluentPopupTransition {
            target: removeGroupConfirm
            riseDistance: 10
        }

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.color: Theme.borderStrong
            border.width: 1
            FluentElevation {
                level: "overlay"
                target: removeGroupConfirm
            }
        }

        contentItem: ColumnLayout {
            spacing: 12

            Label {
                Layout.fillWidth: true
                text: Language.text("删除分组？")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("组内变量不会删除，会移到“未分组”。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                wrapMode: Text.WordWrap
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                FluentButton {
                    compact: true
                    label: Language.text("取消")
                    onClicked: removeGroupConfirm.close()
                }
                FluentButton {
                    compact: true
                    kind: "danger"
                    label: Language.text("删除")
                    onClicked: root.confirmRemoveGroup()
                }
            }
        }
    }
}
