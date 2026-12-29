pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"

Popup {
    id: root
    objectName: "outputTargetDialog"

    property var store: null
    property var adapterSuggestions: []
    property bool editingExisting: false
    property string editingOutputId: ""
    property string feedbackText: ""
    property bool feedbackIsError: false
    property bool saving: false
    property string pendingOutputId: ""

    readonly property var suggestionIds: {
        const items = []
        const seen = ({})
        function add(value) {
            const text = String(value || "").trim().toLowerCase()
            if (text === "" || seen[text] === true)
                return
            seen[text] = true
            items.push(text)
        }
        add("csv")
        add("mes")
        add("custom")
        const source = adapterSuggestions || []
        for (let index = 0; index < source.length; ++index)
            add(source[index])
        return items
    }

    signal saved(string outputId)

    function setFeedback(message, isError) {
        feedbackText = String(message || "")
        feedbackIsError = isError === true
    }

    function clearFeedback() {
        feedbackText = ""
        feedbackIsError = false
    }

    function prettyJson(value) {
        if (value === undefined || value === null || value === "")
            return "{}"
        let source = value
        if (typeof value === "string") {
            try {
                source = JSON.parse(value)
            } catch (error) {
                return value
            }
        }
        try {
            return JSON.stringify(source, null, 2)
        } catch (error) {
            return String(value)
        }
    }

    function resetForm(record) {
        const source = record && typeof record === "object" ? record : ({})
        editingExisting = record !== null && record !== undefined
        editingOutputId = editingExisting ? String(source.output_id || "") : ""
        outputIdField.text = editingExisting ? String(source.output_id || "") : ""
        nameField.text = editingExisting ? String(source.name || "") : ""
        adapterField.text = editingExisting ? String(source.adapter || "") : "custom"
        configField.text = prettyJson(source.configuration)
        enabledSwitch.checked = editingExisting ? source.enabled === true : true
        outputIdField.cursorPosition = 0
        nameField.cursorPosition = 0
        adapterField.cursorPosition = 0
        saving = false
        pendingOutputId = ""
        clearFeedback()
    }

    function openForCreate() {
        resetForm(null)
        open()
        outputIdField.forceActiveFocus()
    }

    function openForEdit(record) {
        resetForm(record || ({}))
        open()
        nameField.forceActiveFocus()
    }

    function parsedConfiguration() {
        const raw = configField.text.trim()
        if (raw === "")
            return ({})
        try {
            const parsed = JSON.parse(raw)
            if (!parsed || typeof parsed !== "object" || Array.isArray(parsed))
                return null
            return parsed
        } catch (error) {
            return null
        }
    }

    function saveTarget() {
        clearFeedback()
        if (saving)
            return
        const outputId = outputIdField.text.trim()
        const name = nameField.text.trim()
        const adapter = adapterField.text.trim().toLowerCase()
        if (outputId === "") {
            setFeedback(Language.text("请填写输出目标 ID"), true)
            return
        }
        if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/.test(outputId)) {
            setFeedback(Language.text("输出目标 ID 只能包含字母、数字、点、下划线和连字符"),
                        true)
            return
        }
        if (adapter === "") {
            setFeedback(Language.text("请填写或选择输出适配器"), true)
            return
        }
        if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/.test(adapter)) {
            setFeedback(Language.text("适配器标识只能包含字母、数字、点、下划线和连字符"),
                        true)
            return
        }
        const configuration = parsedConfiguration()
        if (configuration === null) {
            setFeedback(Language.text("配置必须是合法的 JSON 对象"), true)
            return
        }
        if (!store || typeof store.configureOutputTarget !== "function") {
            setFeedback(Language.text("当前存储不支持保存输出目标"), true)
            return
        }
        pendingOutputId = outputId
        saving = true
        setFeedback(Language.text("正在保存输出目标"), false)
        let accepted = false
        try {
            accepted = store.configureOutputTarget(outputId, name, adapter,
                                                   configuration,
                                                   enabledSwitch.checked)
        } catch (error) {
            accepted = false
        }
        if (!accepted && saving && pendingOutputId === outputId) {
            saving = false
            pendingOutputId = ""
            setFeedback(store.lastError
                        ? String(store.lastError)
                        : Language.text("输出目标提交失败"), true)
        }
    }

    function handleOutputTargetConfigured(ok, outputId, error) {
        if (!saving || String(outputId) !== pendingOutputId)
            return
        saving = false
        pendingOutputId = ""
        if (ok) {
            root.saved(String(outputId))
            root.close()
        } else {
            setFeedback(error !== "" ? String(error)
                                     : Language.text("输出目标提交失败"), true)
        }
    }

    modal: true
    padding: 0
    width: Math.min(620, (Overlay.overlay ? Overlay.overlay.width : 1280) - 32)
    height: Math.min(620, (Overlay.overlay ? Overlay.overlay.height : 820) - 36)
    anchors.centerIn: Overlay.overlay
    closePolicy: root.saving ? Popup.NoAutoClose : Popup.CloseOnEscape
    focus: true

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.width: 1
        border.color: Theme.borderStrong
    }

    FluentElevation {
        level: "overlay"
        target: root
    }

    Connections {
        target: root.store
        ignoreUnknownSignals: true
        function onOutputTargetConfigured(ok, outputId, error) {
            root.handleOutputTargetConfigured(ok, outputId, error || "")
        }
    }

    component FormField: ColumnLayout {
        id: fieldRoot

        property string labelText: ""
        property string hintText: ""

        default property alias contentData: fieldContent.data

        Layout.fillWidth: true
        spacing: 4

        Label {
            Layout.fillWidth: true
            text: fieldRoot.labelText
            color: Theme.textSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            font.weight: Font.Medium
        }
        ColumnLayout {
            id: fieldContent
            Layout.fillWidth: true
            spacing: 4
        }
        Label {
            Layout.fillWidth: true
            visible: fieldRoot.hintText !== ""
            text: fieldRoot.hintText
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMicro
            wrapMode: Text.WordWrap
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            FluentIconBadge {
                iconName: root.editingExisting ? "edit" : "plus"
                size: 34
                iconSize: 17
                Accessible.ignored: true
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Label {
                    Layout.fillWidth: true
                    text: root.editingExisting
                          ? Language.text("编辑输出目标")
                          : Language.text("新建输出目标")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("内置适配器仅作建议；可输入自定义适配器并保留任意配置")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
            }
            FluentButton {
                objectName: "outputTargetCloseButton"
                compact: true
                kind: "subtle"
                iconName: "close"
                available: !root.saving
                ToolTip.text: Language.text("关闭")
                ToolTip.delay: 350
                onClicked: root.close()
            }
        }

        FluentInfoBar {
            Layout.fillWidth: true
            visible: root.feedbackText !== ""
            severity: root.feedbackIsError ? "error" : "info"
            title: root.feedbackIsError
                   ? Language.text("校验或保存失败")
                   : Language.text("输出目标状态")
            message: root.feedbackText
            closable: true
            onClosed: root.clearFeedback()
        }

        ScrollView {
            id: contentScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical: FluentScrollBar { }

            ColumnLayout {
                width: Math.max(0, contentScroll.availableWidth - 6)
                spacing: 10

                FluentCard {
                    id: identityCard
                    Layout.fillWidth: true
                    padding: 11
                    contentSpacing: 8

                    FluentPanelHeader {
                        title: Language.text("目标身份")
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: width >= 500 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 8

                        FormField {
                            labelText: Language.text("输出目标 ID")
                            Layout.fillWidth: true
                            Layout.preferredWidth: 230

                            FluentTextField {
                                id: outputIdField
                                objectName: "outputTargetIdField"
                                compact: true
                                Layout.fillWidth: true
                                readOnly: root.editingExisting
                                placeholderText: "erp.production"
                                accessibleLabel: Language.text("输出目标 ID")
                            }
                        }
                        FormField {
                            labelText: Language.text("名称")
                            Layout.fillWidth: true
                            Layout.preferredWidth: 230

                            FluentTextField {
                                id: nameField
                                objectName: "outputTargetNameField"
                                compact: true
                                Layout.fillWidth: true
                                placeholderText: Language.text("ERP 生产记录")
                                accessibleLabel: Language.text("名称")
                            }
                        }
                    }

                    FormField {
                        labelText: Language.text("输出适配器")
                        hintText: Language.text("可直接输入自定义适配器标识；保存时统一为小写")

                        FluentTextField {
                            id: adapterField
                            objectName: "outputTargetAdapterField"
                            compact: true
                            Layout.fillWidth: true
                            placeholderText: "acme.erp.rest"
                            accessibleLabel: Language.text("输出适配器")
                        }
                        Flow {
                            Layout.fillWidth: true
                            spacing: 6

                            Repeater {
                                model: root.suggestionIds

                                FluentButton {
                                    required property string modelData
                                    compact: true
                                    kind: "subtle"
                                    label: modelData
                                    onClicked: adapterField.text = modelData
                                }
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        FluentSwitch {
                            id: enabledSwitch
                            objectName: "outputTargetEnabledSwitch"
                            text: Language.text("启用自动投递")
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("停用后保留配置，但新记录不会创建投递")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontMicro
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                    }
                }

                FluentCard {
                    id: configCard
                    Layout.fillWidth: true
                    padding: 11
                    contentSpacing: 8

                    FluentPanelHeader {
                        title: Language.text("适配器配置 JSON")
                        meta: Language.text("任意对象键均保留")
                    }

                    FluentTextArea {
                        id: configField
                        objectName: "outputTargetConfigField"
                        Layout.fillWidth: true
                        Layout.preferredHeight: 168
                        accessibleLabel: Language.text("适配器配置 JSON")
                        placeholderText: "{}"
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("这里只保存项目配置；实际传输由脚本、连接 Provider 或现场适配器使用该配置并回写投递结果。")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Label {
                Layout.fillWidth: true
                text: Language.text("未知字段与未来扩展不会被界面删改")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            FluentButton {
                objectName: "outputTargetCancelButton"
                compact: true
                kind: "subtle"
                label: Language.text("取消")
                available: !root.saving
                onClicked: root.close()
            }
            FluentButton {
                objectName: "outputTargetSaveButton"
                compact: true
                kind: "primary"
                iconName: "save"
                label: Language.text("保存目标")
                available: !root.saving
                onClicked: root.saveTarget()
            }
        }
    }
}
