pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"

Popup {
    id: root
    objectName: "acceptanceChecklistDialog"

    property var checklist: null
    property string selectedId: ""
    property bool creating: false
    property string draftId: ""
    property string draftLabel: ""
    property string draftCategory: ""
    property string draftDescription: ""
    property bool draftRequired: false
    property string feedbackText: ""
    property bool feedbackIsError: false
    property string confirmAction: ""
    property bool syncing: false

    readonly property var checks: checklist ? (checklist.checks || []) : []
    readonly property var selectedCheck: findCheck(selectedId)
    readonly property bool selectedBuiltIn: selectedCheck.kind === "builtIn"
    readonly property int customCount: countCustomChecks()

    function findCheck(checkId) {
        for (var i = 0; i < checks.length; ++i) {
            if (String(checks[i].id || "") === String(checkId || ""))
                return checks[i]
        }
        return ({})
    }

    function countCustomChecks() {
        var total = 0
        for (var i = 0; i < checks.length; ++i) {
            if (String(checks[i].kind || "") === "custom")
                ++total
        }
        return total
    }

    function statusText(status) {
        switch (String(status || "")) {
        case "pass": return Language.text("通过")
        case "fail": return Language.text("失败")
        case "blocked": return Language.text("阻塞")
        case "warn": return Language.text("警告")
        default: return Language.text("待验收")
        }
    }

    function statusMark(status) {
        switch (String(status || "")) {
        case "pass": return "ok"
        case "fail":
        case "blocked": return "fault"
        case "warn": return "busy"
        default: return "idle"
        }
    }

    function statusTone(status) {
        switch (String(status || "")) {
        case "pass": return "success"
        case "fail":
        case "blocked": return "danger"
        case "warn": return "warning"
        default: return "neutral"
        }
    }

    function nextCustomId() {
        for (var sequence = 1; sequence < 10000; ++sequence) {
            var suffix = sequence < 10 ? "0" + sequence : String(sequence)
            var candidate = "custom.check_" + suffix
            var exists = false
            for (var i = 0; i < checks.length; ++i) {
                if (String(checks[i].id || "").toLowerCase()
                        === candidate.toLowerCase()) {
                    exists = true
                    break
                }
            }
            if (!exists)
                return candidate
        }
        return "custom.check_" + Date.now()
    }

    function clearFeedback() {
        feedbackText = ""
        feedbackIsError = false
    }

    function setFeedback(message, isError) {
        feedbackText = String(message || "")
        feedbackIsError = isError === true
    }

    function loadEditor(source) {
        syncing = true
        draftId = String(source.id || "")
        draftLabel = String(source.label || "")
        draftCategory = String(source.category || "")
        draftDescription = String(source.description || "")
        draftRequired = source.required === true
        idField.text = draftId
        labelField.text = draftLabel
        categoryField.text = draftCategory
        descriptionField.text = draftDescription
        requiredBox.checked = draftRequired
        syncing = false
    }

    function selectCheck(checkId) {
        var source = findCheck(checkId)
        if (!source.id)
            return
        creating = false
        selectedId = String(source.id)
        confirmAction = ""
        loadEditor(source)
        Qt.callLater(root.revealSelected)
    }

    function revealSelected() {
        for (var index = 0; index < checks.length; ++index) {
            if (String(checks[index].id || "") === selectedId) {
                checkList.positionViewAtIndex(index, ListView.Contain)
                return
            }
        }
    }

    function startNew() {
        creating = true
        selectedId = ""
        confirmAction = ""
        clearFeedback()
        syncing = true
        draftId = nextCustomId()
        draftLabel = ""
        draftCategory = "custom"
        draftDescription = ""
        draftRequired = false
        idField.text = draftId
        labelField.text = draftLabel
        categoryField.text = draftCategory
        descriptionField.text = draftDescription
        requiredBox.checked = false
        syncing = false
        Qt.callLater(function() {
            labelField.forceActiveFocus()
        })
    }

    function openDialog() {
        clearFeedback()
        confirmAction = ""
        creating = false
        if (!findCheck(selectedId).id && checks.length > 0)
            selectCheck(String(checks[0].id || ""))
        else if (findCheck(selectedId).id)
            loadEditor(findCheck(selectedId))
        open()
        Qt.callLater(root.revealSelected)
    }

    function buildDefinition() {
        return {
            id: draftId.trim(),
            label: draftLabel.trim(),
            category: draftCategory.trim(),
            description: draftDescription.trim(),
            required: draftRequired === true
        }
    }

    function saveEditor() {
        if (!checklist)
            return
        clearFeedback()
        var definition = buildDefinition()
        if (creating && !/^[A-Za-z0-9._-]{1,128}$/.test(definition.id)) {
            setFeedback(Language.text("验收项 ID 只能包含字母、数字、点、下划线和连字符"),
                        true)
            return
        }
        if (definition.label === "") {
            setFeedback(Language.text("验收项名称不能为空"), true)
            return
        }
        var result = creating
                ? checklist.addCustomCheck(definition)
                : checklist.updateCustomCheck(selectedId, definition)
        if (result.ok !== true) {
            setFeedback(String(result.error
                               || checklist.lastError
                               || Language.text("保存失败")), true)
            return
        }
        var savedId = String((result.check || {}).id || definition.id)
        creating = false
        selectCheck(savedId)
        setFeedback(Language.text("验收项已保存"), false)
    }

    function handleRequiredToggle(checked) {
        draftRequired = checked === true
        if (creating || !selectedBuiltIn)
            return
        var previous = selectedCheck.required === true
        if (!checklist || !checklist.setRequired(selectedId, checked === true)) {
            draftRequired = previous
            requiredBox.checked = previous
            setFeedback(String((checklist && checklist.lastError)
                               || Language.text("保存失败")), true)
            return
        }
        clearFeedback()
    }

    function requestDelete() {
        if (creating || selectedBuiltIn)
            return
        confirmAction = "delete"
    }

    function confirmDelete() {
        if (!checklist)
            return
        var result = checklist.removeCustomCheck(selectedId)
        if (result.ok !== true) {
            setFeedback(String(result.error
                               || checklist.lastError
                               || Language.text("删除失败")), true)
            confirmAction = ""
            return
        }
        confirmAction = ""
        creating = false
        selectedId = ""
        if (checks.length > 0)
            selectCheck(String(checks[0].id || ""))
        setFeedback(Language.text("验收项已删除"), false)
    }

    function requestReset() {
        confirmAction = "reset"
    }

    function confirmReset() {
        if (!checklist)
            return
        var result = checklist.resetAllResults()
        if (result.ok !== true) {
            setFeedback(String(result.error
                               || checklist.lastError
                               || Language.text("重置失败")), true)
            confirmAction = ""
            return
        }
        confirmAction = ""
        setFeedback(Language.text("验收结果已清空，定义保持不变"), false)
    }

    function closeDialog() {
        confirmAction = ""
        close()
    }

    modal: true
    padding: 0
    width: Math.min(940, (Overlay.overlay ? Overlay.overlay.width : 1280) - 32)
    height: Math.min(680, (Overlay.overlay ? Overlay.overlay.height : 820) - 32)
    anchors.centerIn: Overlay.overlay
    closePolicy: Popup.CloseOnEscape
    focus: true

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.width: 1
        border.color: Theme.borderStrong
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            FluentIconBadge {
                iconName: "diagnostics"
                size: 34
                iconSize: 17
                Accessible.ignored: true
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Label {
                    Layout.fillWidth: true
                    text: Language.text("验收项管理")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("内置基础项保留，自定义项可自由增删；定义与最新结果自动保存")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
            }

            FluentTag {
                text: Language.text("验收项") + " " + String(root.checks.length)
                tone: "neutral"
            }
            FluentTag {
                text: Language.text("自定义") + " " + String(root.customCount)
                tone: "accent"
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "close"
                ToolTip.text: Language.text("关闭")
                ToolTip.delay: 350
                onClicked: root.closeDialog()
            }
        }

        FluentInfoBar {
            Layout.fillWidth: true
            visible: root.feedbackText !== ""
            severity: root.feedbackIsError ? "error" : "info"
            title: root.feedbackIsError ? Language.text("操作失败")
                                           : Language.text("验收项状态")
            message: root.feedbackText
            closable: true
            onClosed: root.clearFeedback()
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 12

            Rectangle {
                Layout.preferredWidth: 348
                Layout.minimumWidth: 320
                Layout.maximumWidth: 380
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 7

                    FluentPanelHeader {
                        title: Language.text("验收项")
                        meta: String(root.checks.length)

                        FluentButton {
                            objectName: "acceptanceAddCheckButton"
                            compact: true
                            iconName: "plus"
                            label: Language.text("新增")
                            onClicked: root.startNew()
                        }
                    }

                    ListView {
                        id: checkList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 3
                        model: root.checks
                        ScrollBar.vertical: FluentScrollBar { }

                        delegate: FluentListItem {
                            required property var modelData

                            width: ListView.view.width
                            compact: true
                            title: Language.text(String(modelData.label || ""))
                            subtitle: (modelData.kind === "builtIn"
                                       ? Language.text("内置基础项")
                                       : Language.text("自定义"))
                                      + " · " + String(modelData.category || "")
                            tagText: modelData.required === true
                                     ? Language.text("必需") : ""
                            tagTone: modelData.required === true
                                     ? "warning" : "neutral"
                            markStatus: root.statusMark(modelData.status)
                            selected: !root.creating
                                      && String(root.selectedId)
                                         === String(modelData.id || "")
                            onActivated: root.selectCheck(
                                             String(modelData.id || ""))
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

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            Label {
                                Layout.fillWidth: true
                                text: Language.text("存储位置")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMicro
                            }
                            Label {
                                Layout.fillWidth: true
                                text: root.checklist
                                      ? String(root.checklist.storagePath || "")
                                      : ""
                                color: Theme.textSecondary
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: 9
                                elide: Text.ElideMiddle
                            }
                        }

                        FluentButton {
                            objectName: "acceptanceResetResultsButton"
                            compact: true
                            kind: "subtle"
                            iconName: "clear"
                            label: Language.text("重置结果")
                            onClicked: root.requestReset()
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
                    spacing: 9

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            Label {
                                Layout.fillWidth: true
                                text: root.creating
                                      ? Language.text("新建验收项")
                                      : Language.text(String(
                                            root.selectedCheck.label || ""))
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontTitle
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            Label {
                                Layout.fillWidth: true
                                visible: !root.creating
                                text: root.selectedBuiltIn
                                      ? Language.text("内置基础项")
                                      : Language.text("自定义")
                                color: Theme.textMuted
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontCaption
                            }
                        }

                        FluentTag {
                            visible: !root.creating
                            text: root.statusText(
                                      root.selectedCheck.status)
                            tone: root.statusTone(
                                      root.selectedCheck.status)
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    ScrollView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: availableWidth

                        ScrollBar.vertical: FluentScrollBar { }

                        ColumnLayout {
                            width: Math.max(0, parent.width - 10)
                            spacing: 10

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 2
                                columnSpacing: 10
                                rowSpacing: 8

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    Label {
                                        text: Language.text("验收项 ID")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                    }
                                    FluentTextField {
                                        id: idField
                                        objectName: "acceptanceCheckIdField"
                                        compact: true
                                        Layout.fillWidth: true
                                        enabled: root.creating
                                        placeholderText: "custom.check_01"
                                        onTextEdited: {
                                            root.draftId = idField.text
                                        }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    Label {
                                        text: Language.text("名称") + " *"
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                    }
                                    FluentTextField {
                                        id: labelField
                                        objectName: "acceptanceCheckLabelField"
                                        compact: true
                                        Layout.fillWidth: true
                                        enabled: root.creating
                                                 || !root.selectedBuiltIn
                                        placeholderText: Language.text("请输入名称")
                                        onTextEdited: {
                                            root.draftLabel = labelField.text
                                        }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    Label {
                                        text: Language.text("分类")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                    }
                                    FluentTextField {
                                        id: categoryField
                                        compact: true
                                        Layout.fillWidth: true
                                        enabled: root.creating
                                                 || !root.selectedBuiltIn
                                        placeholderText: Language.text("请输入分类")
                                        onTextEdited: {
                                            root.draftCategory = categoryField.text
                                        }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    Label {
                                        text: Language.text("是否必需")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                    }
                                    FluentCheckBox {
                                        id: requiredBox
                                        objectName: "acceptanceRequiredCheckBox"
                                        text: Language.text("未通过时阻止发布")
                                        onClicked: root.handleRequiredToggle(checked)
                                    }
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 3

                                Label {
                                    text: Language.text("说明")
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    font.weight: Font.Medium
                                }
                                ScrollView {
                                    id: descriptionScroll
                                    Layout.fillWidth: true
                                    implicitHeight: 104
                                    clip: true
                                    contentWidth: availableWidth

                                    ScrollBar.vertical: FluentScrollBar { }

                                    FluentTextArea {
                                        id: descriptionField
                                        objectName: "acceptanceCheckDescriptionField"
                                        width: descriptionScroll.availableWidth
                                        height: Math.max(
                                                    descriptionScroll.availableHeight,
                                                    contentHeight + topPadding
                                                    + bottomPadding)
                                        enabled: root.creating
                                                 || !root.selectedBuiltIn
                                        placeholderText: Language.text(
                                            "验收标准、记录要求或客户约定")
                                        onTextChanged: {
                                            if (!root.syncing)
                                                root.draftDescription = text
                                        }
                                    }
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                visible: root.selectedBuiltIn
                                text: Language.text("内置项不可改名或删除，只能调整是否必需")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.Wrap
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                visible: !root.creating
                                implicitHeight: latestColumn.implicitHeight + 18
                                radius: Theme.controlRadius
                                color: Theme.surfaceAlt

                                ColumnLayout {
                                    id: latestColumn
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 9
                                    spacing: 4

                                    RowLayout {
                                        Layout.fillWidth: true

                                        Label {
                                            Layout.fillWidth: true
                                            text: Language.text("最新结果")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            font.weight: Font.DemiBold
                                        }
                                        Label {
                                            text: String(
                                                      root.selectedCheck.tester
                                                      || "—")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                        }
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        text: String(
                                                  root.selectedCheck.detail || "")
                                              || Language.text("尚未记录结果")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        visible: root.confirmAction !== ""
                        implicitHeight: confirmRow.implicitHeight + 16
                        radius: Theme.controlRadius
                        color: Theme.warningSoft
                        border.width: 1
                        border.color: Theme.warning

                        RowLayout {
                            id: confirmRow
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            spacing: 8

                            Label {
                                Layout.fillWidth: true
                                text: root.confirmAction === "delete"
                                      ? Language.text("将删除此自定义验收项及其最新结果")
                                      : Language.text("将清空所有验收项的最新结果，保留内置项和自定义定义")
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.Wrap
                            }
                            FluentButton {
                                compact: true
                                kind: "subtle"
                                label: Language.text("取消")
                                onClicked: root.confirmAction = ""
                            }
                            FluentButton {
                                objectName: "acceptanceConfirmActionButton"
                                compact: true
                                kind: root.confirmAction === "delete"
                                      ? "danger" : "primary"
                                label: Language.text("确认")
                                onClicked: {
                                    if (root.confirmAction === "delete")
                                        root.confirmDelete()
                                    else
                                        root.confirmReset()
                                }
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

                        FluentButton {
                            visible: !root.creating && !root.selectedBuiltIn
                            kind: "danger"
                            compact: true
                            iconName: "clear"
                            label: Language.text("删除")
                            onClicked: root.requestDelete()
                        }

                        Item { Layout.fillWidth: true }

                        FluentButton {
                            compact: true
                            kind: "subtle"
                            label: root.creating
                                   ? Language.text("取消")
                                   : Language.text("关闭")
                            onClicked: {
                                if (root.creating && root.checks.length > 0)
                                    root.selectCheck(
                                                String(root.checks[0].id || ""))
                                else
                                    root.closeDialog()
                            }
                        }

                        FluentButton {
                            objectName: "acceptanceSaveCheckButton"
                            visible: root.creating || !root.selectedBuiltIn
                            compact: true
                            kind: "primary"
                            label: Language.text("保存")
                            onClicked: root.saveEditor()
                        }
                    }
                }
            }
        }
    }
}
