pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"
import "../logic/ApplicationConfig.js" as ApplicationConfig

// 可扩展运行依赖编辑器：内置建议类型只作输入辅助，不限制自定义 kind 或扩展字段。
Popup {
    id: root
    objectName: "deploymentRequirementsDialog"

    property var requirements: []
    property var draftRequirements: []
    property int selectedIndex: -1
    property string feedbackText: ""
    property bool metadataInvalid: false
    property string metadataError: ""
    property bool expectedInvalid: false
    property string expectedError: ""
    property bool loadingEditor: false

    signal saveRequested(var requirements)

    readonly property bool compact: width < 760
    readonly property bool editorSingleColumn: compact || width < 900
    readonly property var validation:
        ApplicationConfig.deploymentRequirementsValidation(draftRequirements)
    readonly property var selectedRequirement: {
        draftRequirements
        if (selectedIndex < 0 || selectedIndex >= draftRequirements.length)
            return ({})
        const value = draftRequirements[selectedIndex]
        return value !== null && value !== undefined
                && typeof value === "object"
                && !ApplicationConfig.isArrayLike(value) ? value : ({})
    }
    readonly property bool selectionEditable:
        selectedIndex >= 0 && selectedIndex < draftRequirements.length
        && draftRequirements[selectedIndex] !== null
        && draftRequirements[selectedIndex] !== undefined
        && typeof draftRequirements[selectedIndex] === "object"
        && !ApplicationConfig.isArrayLike(draftRequirements[selectedIndex])
    readonly property bool editingOcrLanguage:
        String(selectedRequirement.kind || "") === "ocrLanguage"
    readonly property bool editingCapability:
        String(selectedRequirement.kind || "") === "capability"
    readonly property bool saveAllowed: validation.ok && !metadataInvalid
                                            && !expectedInvalid
    readonly property string validationStatusText: {
        if (feedbackText !== "")
            return feedbackText
        if (!validation.ok) {
            const issue = preferredIssue()
            const text = issueText(issue)
            const extra = validation.issues.length > 1
                    ? (Language.english ? " (+" : "（另有 ")
                      + String(validation.issues.length - 1)
                      + (Language.english ? " more)" : " 项）") : ""
            return text + extra
        }
        if (metadataInvalid)
            return Language.text("扩展元数据不是有效 JSON")
        if (expectedInvalid)
            return expectedError !== "" ? expectedError
                                        : Language.text("期望值类型或内容无效")
        if (draftRequirements.length === 0)
            return Language.text("未配置额外运行依赖；自动依赖仍会在部署包中生成")
        return Language.text("定义有效") + " · " + String(draftRequirements.length)
                + " " + Language.text("项运行依赖")
    }
    readonly property string validationStatusTone:
        validation.ok && !metadataInvalid && !expectedInvalid ? "neutral" : "danger"

    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    width: Math.min(980, (Overlay.overlay ? Overlay.overlay.width : 1280) - 24)
    height: Math.min(700, (Overlay.overlay ? Overlay.overlay.height : 820) - 24)
    padding: 0

    function stringValue(value) {
        return value === undefined || value === null ? "" : String(value)
    }

    function parseMetadataText(text) {
        const source = String(text || "").trim()
        if (source === "")
            return {ok: true, value: {}}
        try {
            return {ok: true, value: JSON.parse(source)}
        } catch (error) {
            return {ok: false, value: null, error: String(error)}
        }
    }

    function expectedKind(value, present) {
        if (!present)
            return "unset"
        if (typeof value === "string")
            return "string"
        if (typeof value === "number")
            return "number"
        if (typeof value === "boolean")
            return "boolean"
        return "json"
    }

    function expectedKindIndex(kind) {
        switch (String(kind || "")) {
        case "string":
            return 1
        case "number":
            return 2
        case "boolean":
            return 3
        case "json":
            return 4
        default:
            return 0
        }
    }

    function expectedKindName(index) {
        switch (Number(index)) {
        case 1:
            return "string"
        case 2:
            return "number"
        case 3:
            return "boolean"
        case 4:
            return "json"
        default:
            return "unset"
        }
    }

    function expectedText(value, present) {
        if (!present)
            return ""
        if (typeof value === "string")
            return value
        if (typeof value === "number" || typeof value === "boolean")
            return String(value)
        return JSON.stringify(value)
    }

    function parseExpectedText(kind, text) {
        const source = String(text || "").trim()
        if (kind === "unset")
            return {ok: true, remove: true}
        if (kind === "string")
            return {ok: true, value: text === undefined || text === null
                                           ? "" : String(text)}
        if (kind === "number") {
            if (source === "")
                return {ok: false, error: Language.text("数字期望值不能为空")}
            const number = Number(source)
            return Number.isFinite(number)
                    ? {ok: true, value: number}
                    : {ok: false, error: Language.text("期望值不是有效数字")}
        }
        if (kind === "boolean") {
            if (source === "true")
                return {ok: true, value: true}
            if (source === "false")
                return {ok: true, value: false}
            return {ok: false,
                    error: Language.text("布尔期望值必须填写 true 或 false")}
        }
        if (source === "")
            return {ok: false, error: Language.text("JSON 期望值不能为空")}
        try {
            return {ok: true, value: JSON.parse(source)}
        } catch (error) {
            return {ok: false, error: Language.text("期望值不是有效 JSON：")
                                           + String(error)}
        }
    }

    function applyExpectedText() {
        if (loadingEditor || !selectionEditable)
            return true
        const kind = expectedKindName(expectedTypeCombo.currentIndex)
        const parsed = parseExpectedText(kind, expectedField.text)
        expectedInvalid = !parsed.ok
        expectedError = parsed.ok ? "" : String(parsed.error || "")
        if (!parsed.ok)
            return false
        const changes = ({})
        const removeKeys = []
        if (parsed.remove === true)
            removeKeys.push("expected")
        else
            changes.expected = parsed.value
        draftRequirements = ApplicationConfig.updateDeploymentRequirement(
                    draftRequirements, selectedIndex, changes, removeKeys)
        feedbackText = ""
        return true
    }

    function changeExpectedType(index) {
        if (loadingEditor || !selectionEditable)
            return
        const normalizedIndex = Number(index)
        expectedTypeCombo.currentIndex = normalizedIndex
        const kind = expectedKindName(normalizedIndex)
        if (kind === "unset") {
            expectedField.text = ""
        } else if (expectedField.text === "") {
            if (kind === "number")
                expectedField.text = "0"
            else if (kind === "boolean")
                expectedField.text = "true"
            else if (kind === "json")
                expectedField.text = "{}"
        }
        applyExpectedText()
    }

    function issueText(issue) {
        const item = issue || ({})
        switch (String(item.code || "")) {
        case "not-array":
            return Language.text("运行依赖必须是数组")
        case "too-many":
            return Language.text("运行依赖最多允许 128 项")
        case "not-object":
            return Language.text("运行依赖项必须是对象")
        case "invalid-id":
            return Language.text("稳定 ID 只允许字母、数字、点、下划线和连字符，长度 1–128")
        case "invalid-id-type":
            return Language.text("稳定 ID 必须是字符串")
        case "duplicate-id":
            return Language.text("稳定 ID 重复") + "："
                    + String(item.message || "").split("：").pop()
        case "empty-kind":
            return Language.text("依赖类型不能为空")
        case "invalid-kind":
            return Language.text("依赖类型长度不能超过 64 个字符")
        case "invalid-kind-type":
            return Language.text("依赖类型必须是字符串")
        case "invalid-required":
            return Language.text("必需状态必须是布尔值")
        case "missing-target":
            return Language.text("该依赖类型必须填写目标")
        case "unsafe-ocr-target":
            return Language.text("OCR 语言名只能包含字母、数字、点、下划线、加号和连字符，且不能包含 ..")
        case "unsafe-capability-target":
            return Language.text("能力路径不能为空段、不能含控制字符且长度不能超过 256")
        case "invalid-target-type":
            return Language.text("依赖目标必须是字符串")
        case "invalid-sha256-type":
            return Language.text("SHA-256 必须是字符串")
        case "invalid-sha256":
            return Language.text("SHA-256 必须是 64 位十六进制字符")
        default:
            return String(item.message || Language.text("运行依赖定义无效"))
        }
    }

    function preferredIssue() {
        if (!validation.issues || validation.issues.length === 0)
            return ({})
        for (var i = 0; i < validation.issues.length; ++i) {
            if (Number(validation.issues[i].index) === selectedIndex)
                return validation.issues[i]
        }
        return validation.issues[0]
    }

    function loadDraft() {
        draftRequirements =
                ApplicationConfig.cloneDeploymentRequirements(requirements)
        feedbackText = ""
        metadataInvalid = false
        metadataError = ""
        expectedInvalid = false
        expectedError = ""
        selectedIndex = draftRequirements.length > 0 ? 0 : -1
        syncEditorFields()
    }

    function openWith(values) {
        requirements = values || []
        if (visible)
            loadDraft()
        else
            open()
    }

    function selectRequirement(index) {
        if (index < 0 || index >= draftRequirements.length)
            return
        if (metadataInvalid) {
            feedbackText = Language.text(
                        "请先修正当前项的扩展元数据 JSON")
            return
        }
        if (expectedInvalid) {
            feedbackText = Language.text("请先修正当前项的期望值")
            return
        }
        selectedIndex = index
        feedbackText = ""
        metadataInvalid = false
        metadataError = ""
        expectedInvalid = false
        expectedError = ""
        syncEditorFields()
    }

    function syncEditorFields() {
        loadingEditor = true
        const selected = selectedRequirement
        const kind = stringValue(selected.kind)
        kindCombo.editText = kind
        kindCombo.currentIndex = kindCombo.find(kind)
        nameField.text = stringValue(selected.name)
        targetField.text = stringValue(selected.target)
        const hasExpected = Object.prototype.hasOwnProperty.call(
                    selected, "expected")
        expectedTypeCombo.currentIndex = expectedKindIndex(
                    expectedKind(selected.expected, hasExpected))
        expectedField.text = expectedText(selected.expected, hasExpected)
        expectedInvalid = false
        expectedError = ""
        sha256Field.text = stringValue(selected.sha256)
        descriptionField.text = stringValue(selected.description)
        requiredSwitch.checked = selected.required !== false
        const metadata = selected.metadata
        metadataField.text = metadata === undefined
                ? "{}" : JSON.stringify(metadata, null, 2)
        metadataInvalid = false
        metadataError = ""
        expectedInvalid = false
        expectedError = ""
        loadingEditor = false
    }

    function updateField(key, value) {
        if (loadingEditor || !selectionEditable)
            return
        const changes = ({})
        changes[key] = value
        draftRequirements = ApplicationConfig.updateDeploymentRequirement(
                    draftRequirements, selectedIndex, changes)
        feedbackText = ""
    }

    function addRequirement() {
        draftRequirements =
                ApplicationConfig.appendDeploymentRequirement(
                    draftRequirements, "ocrLanguage")
        selectedIndex = draftRequirements.length - 1
        feedbackText = ""
        syncEditorFields()
        Qt.callLater(function() {
            if (root.visible && nameField.enabled)
                nameField.forceActiveFocus()
        })
    }

    function duplicateSelected() {
        if (!selectionEditable)
            return
        draftRequirements =
                ApplicationConfig.duplicateDeploymentRequirement(
                    draftRequirements, selectedIndex)
        selectedIndex = draftRequirements.length - 1
        feedbackText = ""
        metadataInvalid = false
        metadataError = ""
        expectedInvalid = false
        expectedError = ""
        syncEditorFields()
    }

    function removeSelected() {
        if (selectedIndex < 0 || selectedIndex >= draftRequirements.length)
            return
        const removed = selectedIndex
        draftRequirements = ApplicationConfig.removeDeploymentRequirement(
                    draftRequirements, removed)
        selectedIndex = draftRequirements.length === 0
                ? -1 : Math.min(removed, draftRequirements.length - 1)
        feedbackText = ""
        metadataInvalid = false
        metadataError = ""
        expectedInvalid = false
        expectedError = ""
        syncEditorFields()
    }

    function metadataTextChanged() {
        if (loadingEditor)
            return
        const parsed = parseMetadataText(metadataField.text)
        metadataInvalid = !parsed.ok
        metadataError = parsed.ok ? "" : parsed.error
        feedbackText = ""
        if (parsed.ok && selectionEditable) {
            draftRequirements = ApplicationConfig.updateDeploymentRequirement(
                        draftRequirements, selectedIndex,
                        ({ metadata: parsed.value }))
        }
    }

    function commitMetadata() {
        if (!selectionEditable)
            return true
        const parsed = parseMetadataText(metadataField.text)
        metadataInvalid = !parsed.ok
        metadataError = parsed.ok ? "" : parsed.error
        if (!parsed.ok)
            return false
        draftRequirements = ApplicationConfig.updateDeploymentRequirement(
                    draftRequirements, selectedIndex,
                    ({ metadata: parsed.value }))
        return true
    }

    function saveDraft() {
        if (!commitMetadata())
            return
        if (!applyExpectedText())
            return
        const finalValidation =
                ApplicationConfig.deploymentRequirementsValidation(
                    draftRequirements)
        if (!finalValidation.ok) {
            feedbackText = issueText(finalValidation.issues[0])
            return
        }
        saveRequested(
                    ApplicationConfig.cloneDeploymentRequirements(
                        draftRequirements))
        close()
    }

    onAboutToShow: loadDraft()
    onClosed: {
        feedbackText = ""
        metadataInvalid = false
        metadataError = ""
        expectedInvalid = false
        expectedError = ""
    }

    background: Rectangle {
        radius: Theme.dialogRadius
        color: Theme.surfaceRaised
        border.width: 1
        border.color: Theme.borderStrong
    }

    contentItem: Item {
        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 58
                color: Theme.panel
                radius: Theme.dialogRadius

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spacingLg
                    anchors.rightMargin: Theme.spacingLg
                    spacing: 10

                    FluentIconBadge {
                        iconName: "settings"
                        tone: "accent"
                        size: 34
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("运行依赖")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontTitle
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("内置插件、相机、脚本、标定与附件自动纳入部署检查；此处可追加目标工位依赖")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }
                    }

                    FluentTag {
                        text: String(root.draftRequirements.length)
                              + " / " + String(
                                  ApplicationConfig.maxDeploymentRequirements)
                        tone: root.validation.ok ? "neutral" : "danger"
                    }

                    FluentButton {
                        compact: true
                        kind: "subtle"
                        iconName: "close"
                        label: Language.text("关闭")
                        onClicked: root.close()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Theme.border
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: Theme.spacingMd
                Layout.rightMargin: Theme.spacingMd
                Layout.topMargin: Theme.spacingMd
                Layout.bottomMargin: Theme.spacingSm
                columns: root.compact ? 1 : 2
                columnSpacing: Theme.spacingMd
                rowSpacing: Theme.spacingMd

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: !root.compact
                    Layout.preferredWidth: root.compact ? -1 : 272
                    Layout.preferredHeight: root.compact ? 166 : -1
                    Layout.minimumWidth: root.compact ? 0 : 230
                    Layout.maximumWidth: root.compact ? Number.POSITIVE_INFINITY
                                                      : 330
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 9
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Label {
                                Layout.fillWidth: true
                                text: Language.text("依赖清单")
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontBody
                                font.weight: Font.DemiBold
                            }
                            FluentButton {
                                objectName: "deploymentRequirementAddButton"
                                compact: true
                                kind: "primary"
                                iconName: "plus"
                                label: Language.text("添加依赖项")
                                onClicked: root.addRequirement()
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 5

                            FluentButton {
                                objectName: "deploymentRequirementDuplicateButton"
                                Layout.fillWidth: true
                                compact: true
                                iconName: "copy"
                                label: Language.text("复制")
                                available: root.selectionEditable
                                onClicked: root.duplicateSelected()
                            }
                            FluentButton {
                                objectName: "deploymentRequirementRemoveButton"
                                Layout.fillWidth: true
                                compact: true
                                kind: "danger"
                                iconName: "clear"
                                label: Language.text("删除")
                                available: root.selectedIndex >= 0
                                onClicked: root.removeSelected()
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.border
                        }

                        ListView {
                            id: requirementList
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 3
                            model: root.draftRequirements
                            ScrollBar.vertical: FluentScrollBar { }

                            delegate: FluentListItem {
                                id: requirementRow
                                required property int index
                                required property var modelData

                                readonly property bool objectRow:
                                    modelData !== null && modelData !== undefined
                                    && typeof modelData === "object"
                                    && !ApplicationConfig.isArrayLike(modelData)
                                readonly property string rowKind:
                                    objectRow ? root.stringValue(modelData.kind) : ""
                                readonly property string rowTarget:
                                    objectRow ? root.stringValue(modelData.target) : ""

                                width: ListView.view.width
                                compact: true
                                title: objectRow
                                       ? (root.stringValue(modelData.name)
                                          || root.stringValue(modelData.id)
                                          || Language.text("未命名依赖"))
                                       : Language.text("无效依赖项")
                                subtitle: objectRow
                                          ? rowKind
                                            + (rowTarget !== "" ? " · " + rowTarget : "")
                                            + " · " + root.stringValue(modelData.id)
                                          : Language.text("必须是对象，请删除或修正原始配置")
                                tagText: !objectRow ? Language.text("无效")
                                        : modelData.required === false
                                          ? Language.text("可选")
                                          : Language.text("必填")
                                tagTone: !objectRow ? "danger"
                                        : modelData.required === false
                                          ? "neutral" : "accent"
                                markStatus: !objectRow ? "fault"
                                            : modelData.required === false
                                              ? "idle" : "busy"
                                selected: root.selectedIndex === index
                                onActivated: root.selectRequirement(index)
                            }
                        }

                        FluentEmptyState {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: root.draftRequirements.length === 0
                            iconName: "settings"
                            title: Language.text("尚未追加运行依赖")
                            description: Language.text("可添加 OCR 语言包、能力路径、人工确认项，或任意自定义类型")
                            actionText: Language.text("添加第一项")
                            onActionTriggered: root.addRequirement()
                        }
                    }
                }

                Rectangle {
                    id: editorPanel
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border

                    FluentEmptyState {
                        anchors.centerIn: parent
                        width: Math.min(parent.width - 40, 420)
                        visible: !root.selectionEditable
                        iconName: "edit"
                        title: root.draftRequirements.length === 0
                               ? Language.text("选择或新增一项")
                               : Language.text("选择有效依赖项")
                        description: root.draftRequirements.length === 0
                                     ? Language.text("每一项都有稳定 ID，名称和展示顺序可随时调整")
                                     : Language.text("非对象项无法编辑，请先删除后重新创建")
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8
                        visible: root.selectionEditable

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Label {
                                    Layout.fillWidth: true
                                    text: root.stringValue(root.selectedRequirement.name)
                                          || Language.text("编辑运行依赖")
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontBody
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: Language.text("稳定 ID") + " · "
                                          + root.stringValue(
                                              root.selectedRequirement.id)
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontCaption
                                    elide: Text.ElideMiddle
                                }
                            }

                            FluentTag {
                                visible: root.stringValue(
                                             root.selectedRequirement.kind) !== ""
                                text: root.stringValue(
                                          root.selectedRequirement.kind)
                                tone: root.editingOcrLanguage ? "accent"
                                      : "neutral"
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.border
                        }

                        ScrollView {
                            id: editorScroll
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            contentWidth: availableWidth
                            ScrollBar.vertical: FluentScrollBar { }

                            ColumnLayout {
                                width: Math.max(0, editorScroll.availableWidth - 10)
                                spacing: 9

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: root.editorSingleColumn ? 1 : 2
                                    columnSpacing: 10
                                    rowSpacing: 8

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3

                                        Label {
                                            text: Language.text("依赖类型") + " *"
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            font.weight: Font.Medium
                                        }
                                        FluentComboBox {
                                            id: kindCombo
                                            objectName: "deploymentRequirementKind"
                                            Layout.fillWidth: true
                                            compact: true
                                            editable: true
                                            model: ["ocrLanguage", "capability", "manual"]
                                            onTextEdited: function(text) {
                                                root.updateField("kind", text)
                                            }
                                            onActivated: function(index) {
                                                root.updateField(
                                                    "kind",
                                                    String(kindCombo.textAt(index)))
                                            }
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: Language.text("可直接输入任意自定义类型")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3

                                        Label {
                                            text: Language.text("显示名称")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            font.weight: Font.Medium
                                        }
                                        FluentTextField {
                                            id: nameField
                                            objectName: "deploymentRequirementName"
                                            Layout.fillWidth: true
                                            compact: true
                                            placeholderText: Language.text("例如：中文 OCR 语言包")
                                            onTextEdited: root.updateField(
                                                "name", text)
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3

                                        Label {
                                            text: root.editingOcrLanguage
                                                  ? Language.text("OCR 语言名") + " *"
                                                  : root.editingCapability
                                                    ? Language.text("能力路径") + " *"
                                                    : Language.text("目标")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            font.weight: Font.Medium
                                        }
                                        FluentTextField {
                                            id: targetField
                                            objectName: "deploymentRequirementTarget"
                                            Layout.fillWidth: true
                                            compact: true
                                            placeholderText: root.editingOcrLanguage
                                                ? Language.text("填写语言包 basename，不带 .traineddata")
                                                : root.editingCapability
                                                  ? Language.text("例如：ocr.available")
                                                  : Language.text("可选，由依赖类型自行解释")
                                            onTextEdited: root.updateField(
                                                "target", text)
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3

                                        Label {
                                            text: Language.text("期望值")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            font.weight: Font.Medium
                                        }
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 5

                                            FluentComboBox {
                                                id: expectedTypeCombo
                                                objectName: "deploymentRequirementExpectedType"
                                                Layout.preferredWidth: 94
                                                Layout.maximumWidth: 94
                                                compact: true
                                                model: [
                                                    Language.text("未设置"),
                                                    Language.text("文本"),
                                                    Language.text("数字"),
                                                    Language.text("布尔"),
                                                    "JSON"
                                                ]
                                                onActivated: function(index) {
                                                    root.changeExpectedType(index)
                                                }
                                            }
                                            FluentTextField {
                                                id: expectedField
                                                objectName: "deploymentRequirementExpected"
                                                Layout.fillWidth: true
                                                compact: true
                                                invalid: root.expectedInvalid
                                                placeholderText: {
                                                    const kind = root.expectedKindName(
                                                                expectedTypeCombo.currentIndex)
                                                    if (kind === "boolean")
                                                        return "true / false"
                                                    if (kind === "json")
                                                        return "{} / [] / 0 / true"
                                                    if (kind === "unset")
                                                        return Language.text("只要求存在且为真")
                                                    return Language.text("可选，由依赖类型自行解释")
                                                }
                                                onTextEdited: root.applyExpectedText()
                                            }
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            visible: root.expectedInvalid
                                            text: root.expectedError
                                            color: Theme.danger
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            wrapMode: Text.Wrap
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3

                                        Label {
                                            text: Language.text("SHA-256")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            font.weight: Font.Medium
                                        }
                                        FluentTextField {
                                            id: sha256Field
                                            objectName: "deploymentRequirementSha256"
                                            Layout.fillWidth: true
                                            compact: true
                                            placeholderText: root.editingOcrLanguage
                                                ? Language.text(
                                                    "可选；64 位十六进制，核验实际语言包文件")
                                                : Language.text(
                                                    "可选；自定义类型可自行定义校验语义")
                                            onTextEdited: root.updateField(
                                                "sha256", text)
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    FluentSwitch {
                                        id: requiredSwitch
                                        objectName: "deploymentRequirementRequired"
                                        text: Language.text("必需项（缺失或不符时阻断导入）")
                                        onToggled: function() {
                                            root.updateField(
                                                "required", checked)
                                        }
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("关闭后只作为告警提示，不会阻止部署")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                        horizontalAlignment: Text.AlignRight
                                        elide: Text.ElideRight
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
                                    FluentTextField {
                                        id: descriptionField
                                        objectName: "deploymentRequirementDescription"
                                        Layout.fillWidth: true
                                        compact: true
                                        placeholderText: Language.text(
                                            "说明该依赖为何必需以及目标工位如何处理")
                                        onTextEdited: root.updateField(
                                            "description", text)
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        Label {
                                            Layout.fillWidth: true
                                            text: Language.text("扩展元数据（JSON）")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            font.weight: Font.Medium
                                        }
                                        Label {
                                            text: Language.text("未在界面展示的字段会原样保留")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                        }
                                    }
                                    FluentTextArea {
                                        id: metadataField
                                        objectName: "deploymentRequirementMetadata"
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 94
                                        invalid: root.metadataInvalid
                                        placeholderText: "{}"
                                        onTextChanged: root.metadataTextChanged()
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("扩展元数据会随部署包导出，请勿存放账号或凭据。")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                        wrapMode: Text.Wrap
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        visible: root.metadataInvalid
                                        text: Language.text("JSON 无效：")
                                              + root.metadataError
                                        color: Theme.danger
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontMicro
                                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                    }
                                }
                            }
                        }
                    }
                }
            }

            FluentFormFooter {
                Layout.leftMargin: Theme.spacingMd
                Layout.rightMargin: Theme.spacingMd
                statusText: root.validationStatusText
                statusTone: root.validationStatusTone

                FluentButton {
                    objectName: "deploymentRequirementCancelButton"
                    compact: true
                    kind: "subtle"
                    label: Language.text("取消")
                    onClicked: root.close()
                }
                FluentButton {
                    objectName: "deploymentRequirementSaveButton"
                    compact: true
                    kind: "primary"
                    iconName: "check"
                    label: Language.text("保存到配方草稿")
                    available: root.saveAllowed
                    onClicked: root.saveDraft()
                }
            }
        }
    }
}
