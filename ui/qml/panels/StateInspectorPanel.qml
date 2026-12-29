pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"
import "../dialogs"

// 状态机页右栏：状态属性、动作、运动、迁移与 IO 配置。
// 通过 page 属性访问页面模型与业务函数，避免把页面状态复制一份出来。
Rectangle {
    id: panel
    objectName: "stateInspectorPanel"

    property var page: null

    color: Theme.panel
    radius: Theme.cardRadius
    border.width: 1
    border.color: Theme.border

    // 引用型字段只提供当前流程中已创建的值；遗留值保留并明确标记为不可用。
    function linkedValueOptions(values, current, allowEmpty) {
        var source = values || []
        var selected = String(current === undefined || current === null ? "" : current).trim()
        var result = []
        var selectedFound = false
        if (allowEmpty) {
            result.push({
                value: "",
                label: source.length === 0 ? Language.text("暂无已创建事件")
                                           : Language.text("未关联"),
                unavailable: false
            })
            selectedFound = selected === ""
        }
        if (selected !== "" && source.indexOf(selected) < 0) {
            result.push({
                value: selected,
                label: Language.text("不可用") + " · " + selected,
                unavailable: true
            })
            selectedFound = true
        }
        for (var i = 0; i < source.length; ++i) {
            var value = String(source[i] || "").trim()
            if (value === "")
                continue
            result.push({ value: value, label: value, unavailable: false })
            if (value === selected)
                selectedFound = true
        }
        return result
    }

    function linkedValueIndex(options, current) {
        var selected = String(current === undefined || current === null ? "" : current).trim()
        for (var i = 0; i < options.length; ++i) {
            var value = options[i].value
            if (String(value === undefined || value === null ? "" : value) === selected)
                return i
        }
        return -1
    }

    component EditorButton: FluentActionButton {
    }

    component FieldLabel: FluentFieldLabel {
    }

    component CaptionLabel: Label {
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontCaption
    }

    component FormRow: RowLayout {
        id: formRow

        property string label: ""

        Layout.fillWidth: true
        spacing: 8

        FieldLabel {
            Layout.preferredWidth: 68
            Layout.maximumWidth: 68
            Layout.alignment: Qt.AlignVCenter
            text: formRow.label
            elide: Text.ElideRight
        }
    }

    component InspectorSection: ColumnLayout {
        id: section

        property string title: ""
        property string sectionKey: ""
        property bool expanded: true
        default property alias content: body.data

        Layout.fillWidth: true
        spacing: 0

        AbstractButton {
            id: sectionHeader
            objectName: "inspectorSectionHeader_" + section.sectionKey
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            padding: 0
            leftPadding: 2
            rightPadding: 8
            hoverEnabled: true
            focusPolicy: Qt.StrongFocus

            Accessible.role: Accessible.Button
            Accessible.name: section.title
            Accessible.description: section.expanded ? Language.text("收起")
                                                      : Language.text("展开")
            Accessible.onPressAction: section.expanded = !section.expanded
            onClicked: section.expanded = !section.expanded
            // AbstractButton 自带空格激活，但回车在 Basic 风格下不触发点击。
            Keys.onReturnPressed: section.expanded = !section.expanded
            Keys.onEnterPressed: section.expanded = !section.expanded

            // 鼠标点击会接管焦点（让正在编辑的字段失焦提交），但只有键盘/读屏
            // 导航才显示焦点环（visualFocus），不再常驻橙色描边；焦点环画在
            // 标题矩形内部，不会外扩覆盖分隔线或探出右栏内容边界。
            background: Rectangle {
                radius: Theme.controlRadius
                color: sectionHeader.hovered ? Theme.hover : "transparent"

                Behavior on color { ColorAnimation { duration: Theme.motionFast } }

                Rectangle {
                    objectName: "inspectorSectionFocusRing"
                    anchors.fill: parent
                    radius: parent.radius
                    color: "transparent"
                    visible: sectionHeader.visualFocus
                    border.width: Theme.focusRingWidth
                    border.color: Theme.focusRingOuter
                }
            }

            contentItem: RowLayout {
                spacing: 6

                Label {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    text: section.title
                    color: Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTable
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.5
                    elide: Text.ElideRight
                }

                FluentIcon {
                    name: "chevronDown"
                    color: Theme.textMuted
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: 14
                    Layout.preferredHeight: 14
                    rotation: section.expanded ? 0 : -90

                    Behavior on rotation {
                        NumberAnimation {
                            duration: Theme.motionFast
                            easing.type: Theme.easingStandard
                        }
                    }
                }
            }
        }

        ColumnLayout {
            id: body
            Layout.fillWidth: true
            Layout.leftMargin: 2
            Layout.rightMargin: 2
            Layout.topMargin: 2
            Layout.bottomMargin: 12
            spacing: 8
            visible: section.expanded
        }
    }

    component CodePreview: ColumnLayout {
        id: preview

        property string label: ""
        property string source: ""

        signal editRequested()

        Layout.fillWidth: true
        spacing: 5

        function previewText(value) {
            var text = String(value || "").replace(/\r\n/g, "\n")
            if (text.trim() === "")
                return Language.text("未设置动作")
            var lines = text.split("\n")
            if (lines.length > 3)
                return lines.slice(0, 3).join("\n") + "\n…"
            return text
        }

        function lineCount(value) {
            var text = String(value || "").replace(/\r\n/g, "\n")
            if (text.trim() === "")
                return 0
            return text.split("\n").length
        }

        Label {
            text: preview.label
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
        }

        Rectangle {
            id: codeBox
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(46, codeLabel.implicitHeight + 16)
            radius: Theme.controlRadius
            color: codeHover.containsMouse ? Theme.controlHover : Theme.surfaceSunken
            border.width: 1
            border.color: codeHover.containsMouse ? Theme.borderStrong : Theme.border
            clip: true

            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
            Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

            Label {
                id: codeLabel
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.topMargin: 8
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                text: preview.previewText(preview.source)
                color: String(preview.source || "").trim() === "" ? Theme.textMuted
                                                                 : Theme.textSecondary
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontMicro
                // 代码预览按词边界换行，避免窄栏下把标识符从中间截断；
                // 代码框高度跟随内容增长，滚动面板保证完整可读。
                lineHeight: 1.35
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }

            MouseArea {
                id: codeHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: preview.editRequested()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "scripts"
                label: Language.text("编辑")
                onClicked: preview.editRequested()
            }

            Item { Layout.fillWidth: true }

            CaptionLabel {
                Layout.alignment: Qt.AlignVCenter
                text: preview.lineCount(preview.source) + Language.text(" 行")
                font.family: Theme.fontFamilyMono
            }
        }
    }

    function selectTransition(transitionId) {
        if (!panel.page || transitionId === "")
            return
        panel.page.selectedTransitionId = transitionId
        panel.page.revision += 1
    }

    function stateActionText(field) {
        if (!panel.page)
            return ""
        panel.page.revision
        var index = panel.page.stateIndexFor(panel.page.selectedStateId)
        if (index < 0)
            return ""
        return panel.page.stateModelRef.get(index)[field] || ""
    }

    function transitionActionText() {
        if (!panel.page)
            return ""
        panel.page.revision
        var index = panel.page.transitionIndexFor(panel.page.selectedTransitionId)
        if (index < 0)
            return ""
        return panel.page.transitionModelRef.get(index).action || ""
    }

    function ioInputCount() {
        return panel.page && panel.page.ioBindings ? panel.page.ioBindings.length : 0
    }

    function ioOutputCount() {
        return panel.page && panel.page.ioOutputs ? panel.page.ioOutputs.length : 0
    }

    Connections {
        target: panel.page

        function onSelectedStateIdChanged() {
            if (titleField.activeFocus)
                titleField.focus = false
        }

        function onSelectedTransitionIdChanged() {
            if (eventNameField.activeFocus)
                eventNameField.focus = false
            if (conditionField.activeFocus)
                conditionField.focus = false
        }
    }

    ScrollView {
        id: inspectorScroll
        objectName: "stateInspectorScroll"
        anchors.fill: parent
        anchors.margins: 12
        clip: true
        // 右栏只允许上下滚动：内容宽度跟随视口，关闭水平滚动条/横向拖动
        contentWidth: availableWidth
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical: FluentScrollBar { }

        ColumnLayout {
            // 用视口可用宽度，而不是内容项隐式宽度；扣除 FluentScrollBar 的
            // 12px 专用通道，保证滚动条手柄和按钮焦点环都不会压到内容。
            width: Math.max(0, inspectorScroll.availableWidth - 12)
            spacing: 12

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: ioSummaryRow.implicitHeight + 16
                radius: Theme.cardRadius
                color: Theme.surface
                border.width: 1
                border.color: Theme.border

                RowLayout {
                    id: ioSummaryRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 8
                    spacing: 8

                    FluentIcon {
                        name: "io"
                        color: Theme.accent
                        Layout.preferredWidth: 18
                        Layout.preferredHeight: 18
                        Layout.alignment: Qt.AlignVCenter
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("IO 映射")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontTable
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("输入点") + " " + panel.ioInputCount()
                                  + " · " + Language.text("输出点") + " " + panel.ioOutputCount()
                            color: Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }
                    }

                    EditorButton {
                        compact: true
                        kind: "subtle"
                        // 与导航栏同名，比「前往 IO 调试」短，窄栏下给左侧计数留出空间。
                        label: Language.text("IO 调试")
                        available: panel.page !== null
                        onClicked: panel.page.openIoManagement()
                        ToolTip.visible: hovered
                        ToolTip.delay: 450
                        ToolTip.text: Language.text("在 IO 调试页统一管理")
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 32
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: Language.text("状态属性")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontBodyLarge
                    font.weight: Font.DemiBold
                }

                CaptionLabel {
                    text: panel.page.stateModelRef.count + Language.text(" 个状态")
                    Layout.alignment: Qt.AlignVCenter
                }
            }

            CaptionLabel {
                Layout.fillWidth: true
                visible: panel.page.stateIndexFor(panel.page.selectedStateId) < 0
                text: Language.text("选择一个状态节点后可编辑动作。")
                font.pixelSize: Theme.fontBody
                wrapMode: Text.WordWrap
            }

            ColumnLayout {
                id: stateEditorColumn
                Layout.fillWidth: true
                visible: panel.page.stateIndexFor(panel.page.selectedStateId) >= 0
                spacing: 0

                InspectorSection {
                    sectionKey: "basic"
                    title: Language.text("基本")
                    expanded: true

                    FormRow {
                        label: Language.text("名称")
                        FluentTextField {
                            id: titleField
                            objectName: "stateTitleField"
                            property bool editing: false
                            Layout.fillWidth: true
                            compact: true
                            onTextEdited: {
                                if (editing)
                                    panel.page.setStateField("title", text)
                            }
                            onActiveFocusChanged: editing = activeFocus
                            // 编辑期间保留当前文本；RestoreBindingOrValue 会把内容
                            // 回退到绑定前的空串，点一下输入框就清空。
                            Binding on text {
                                value: {
                                    panel.page.revision
                                    var index = panel.page.stateIndexFor(panel.page.selectedStateId)
                                    return index >= 0 ? panel.page.stateModelRef.get(index).title : ""
                                }
                                when: !titleField.editing
                                restoreMode: Binding.RestoreNone
                            }
                        }
                    }

                    FormRow {
                        label: "ID"
                        FluentTextField {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            compact: true
                            readOnly: true
                            text: panel.page.selectedStateId
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                        }
                    }

                    FormRow {
                        label: Language.text("初始状态")
                        EditorButton {
                            Layout.fillWidth: true
                            label: panel.page.selectedStateId === panel.page.initialId
                                   ? Language.text("当前初始状态")
                                   : Language.text("设为初始状态")
                            selected: panel.page.selectedStateId === panel.page.initialId
                            onClicked: panel.page.setInitialState()
                        }
                    }

                    FormRow {
                        label: Language.text("父状态")
                        FluentComboBox {
                            Layout.fillWidth: true
                            compact: true
                            model: panel.page.parentStateEntries()
                            textRole: "title"
                            valueRole: "id"
                            currentIndex: {
                                panel.page.revision
                                var index = panel.page.stateIndexFor(panel.page.selectedStateId)
                                if (index < 0)
                                    return 0
                                var value = panel.page.stateModelRef.get(index).parentId || ""
                                var entries = panel.page.parentStateEntries()
                                for (var i = 0; i < entries.length; ++i)
                                    if (entries[i].id === value)
                                        return i
                                return 0
                            }
                            onActivated: panel.page.setStateField("parentId", currentValue)
                        }
                    }

                    FormRow {
                        label: Language.text("并行状态")
                        visible: panel.page.initialChildEntries().length > 0
                        FluentSwitch {
                            Layout.preferredWidth: 40
                            Layout.preferredHeight: 22
                            Layout.alignment: Qt.AlignLeft
                            checked: {
                                panel.page.revision
                                var index = panel.page.stateIndexFor(panel.page.selectedStateId)
                                return index >= 0 ? panel.page.stateModelRef.get(index).parallel === true : false
                            }
                            onToggled: panel.page.setStateField("parallel", checked)
                        }
                    }

                    FormRow {
                        label: Language.text("初始子状态")
                        visible: panel.page.initialChildEntries().length > 0
                                 && !(panel.page.selectedStateValue("parallel", false) === true)
                        FluentComboBox {
                            Layout.fillWidth: true
                            compact: true
                            model: panel.page.initialChildEntries()
                            textRole: "title"
                            valueRole: "id"
                            currentIndex: {
                                panel.page.revision
                                var index = panel.page.stateIndexFor(panel.page.selectedStateId)
                                if (index < 0)
                                    return 0
                                var value = panel.page.stateModelRef.get(index).initialChildId || ""
                                var entries = panel.page.initialChildEntries()
                                for (var i = 0; i < entries.length; ++i)
                                    if (entries[i].id === value)
                                        return i
                                return 0
                            }
                            onActivated: panel.page.setStateField("initialChildId", currentValue)
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    Layout.topMargin: 2
                    Layout.bottomMargin: 2
                    color: Theme.border
                }

                InspectorSection {
                    sectionKey: "timing"
                    title: Language.text("时序")
                    expanded: false

                    FormRow {
                        label: Language.text("周期")
                        Label {
                            Layout.fillWidth: true
                            text: panel.page.stateMachineRunner
                                  ? "#" + panel.page.stateMachineRunner.cycleCount
                                    + "  ·  " + Language.text("进入 ")
                                    + ((panel.page.stateMachineRunner.stateVisitCounts || {})[panel.page.selectedStateId] || 0)
                                    + " " + Language.text("次")
                                  : "-"
                            color: Theme.textSecondary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontCaption
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        FieldLabel { text: Language.text("状态超时(ms)") }
                        FluentSpinBox {
                            Layout.fillWidth: false
                            Layout.preferredWidth: 120
                            Layout.maximumWidth: 120
                            Layout.alignment: Qt.AlignLeft
                            compact: true
                            from: 0
                            to: 3600000
                            stepSize: 100
                            editable: true
                            Binding on value {
                                value: {
                                    panel.page.revision
                                    var index = panel.page.stateIndexFor(panel.page.selectedStateId)
                                    return index >= 0 ? Number(panel.page.stateModelRef.get(index).timeoutMs || 0) : 0
                                }
                                restoreMode: Binding.RestoreBindingOrValue
                            }
                            onValueModified: panel.page.setStateField("timeoutMs", value)
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        FieldLabel { text: Language.text("超时事件") }
                        FluentComboBox {
                            id: timeoutEventBox
                            objectName: "stateTimeoutEventCombo"
                            Layout.fillWidth: false
                            Layout.preferredWidth: Theme.fieldMediumWidth
                            Layout.maximumWidth: Theme.fieldMediumWidth
                            Layout.alignment: Qt.AlignLeft
                            compact: true
                            accessibleLabel: Language.text("超时事件")
                            model: {
                                panel.page.revision
                                var index = panel.page.stateIndexFor(panel.page.selectedStateId)
                                var current = index >= 0
                                        ? panel.page.stateModelRef.get(index).timeoutEvent : ""
                                return panel.linkedValueOptions(panel.page.eventNameOptions(),
                                                                current, true)
                            }
                            textRole: "label"
                            valueRole: "value"
                            currentIndex: {
                                panel.page.revision
                                var index = panel.page.stateIndexFor(panel.page.selectedStateId)
                                var current = index >= 0
                                        ? panel.page.stateModelRef.get(index).timeoutEvent : ""
                                return panel.linkedValueIndex(model, current)
                            }
                            onActivated: function(index) {
                                var option = model[index]
                                if (option)
                                    panel.page.setStateField("timeoutEvent", option.value)
                            }
                            modified: {
                                panel.page.revision
                                var index = panel.page.stateIndexFor(panel.page.selectedStateId)
                                var current = index >= 0
                                        ? String(panel.page.stateModelRef.get(index).timeoutEvent || "")
                                        : ""
                                return current !== ""
                                        && panel.page.eventNameOptions().indexOf(current) < 0
                            }
                            displayText: currentIndex >= 0 ? currentText : Language.text("未关联")
                            ToolTip.visible: hovered && modified
                            ToolTip.delay: 450
                            ToolTip.text: Language.text("该事件未在当前流程的迁移中创建")
                        }
                        CaptionLabel {
                            Layout.fillWidth: true
                            text: Language.text("事件在迁移的「事件」字段中创建")
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    Layout.topMargin: 2
                    Layout.bottomMargin: 2
                    color: Theme.border
                }

                InspectorSection {
                    sectionKey: "actions"
                    title: Language.text("动作")
                    expanded: true

                    // 标签在上、下拉在下并跟随栏宽：并排固定 200px 下拉在窄窗口
                    // （属性栏 272px）下会把整列撑到 410px 以上，导致右侧全部被裁切；
                    // 窄标签列也放不下英文标签。
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        FieldLabel { text: Language.text("图像窗口脚本") }
                        FluentComboBox {
                            objectName: "stateWindowScriptIndexCombo"
                            Layout.fillWidth: true
                            compact: true
                            accessibleLabel: Language.text("图像窗口脚本")
                            textRole: "label"
                            valueRole: "value"
                            model: {
                                panel.page.revision
                                var options = [{
                                    label: Language.text("不绑定"),
                                    value: -1
                                }]
                                for (var i = 0; i < panel.page.imageWindowCount; ++i) {
                                    options.push({
                                        label: Language.text("图像窗口 ") + (i + 1),
                                        value: i
                                    })
                                }
                                return options
                            }
                            currentIndex: {
                                panel.page.revision
                                var index = panel.page.stateIndexFor(
                                            panel.page.selectedStateId)
                                var current = index >= 0
                                        ? Number(panel.page.stateModelRef.get(index)
                                                 .windowScriptIndex)
                                        : -1
                                if (!isFinite(current))
                                    current = -1
                                return panel.linkedValueIndex(model, current)
                            }
                            onActivated: function(index) {
                                var option = model[index]
                                if (option)
                                    panel.page.setStateField(
                                                "windowScriptIndex",
                                                Number(option.value))
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        visible: {
                            panel.page.revision
                            var index = panel.page.stateIndexFor(
                                        panel.page.selectedStateId)
                            return index >= 0
                                    && Number(panel.page.stateModelRef.get(index)
                                              .windowScriptIndex) >= 0
                        }
                        FieldLabel { text: Language.text("脚本完成事件") }
                        FluentComboBox {
                            objectName: "stateWindowScriptEventCombo"
                            Layout.fillWidth: true
                            compact: true
                            accessibleLabel: Language.text("脚本完成事件")
                            model: {
                                panel.page.revision
                                var index = panel.page.stateIndexFor(
                                            panel.page.selectedStateId)
                                var current = index >= 0
                                        ? panel.page.stateModelRef.get(index)
                                          .windowScriptDoneEvent : ""
                                return panel.linkedValueOptions(
                                            panel.page.eventNameOptions(),
                                            current, true)
                            }
                            textRole: "label"
                            valueRole: "value"
                            currentIndex: {
                                panel.page.revision
                                var index = panel.page.stateIndexFor(
                                            panel.page.selectedStateId)
                                var current = index >= 0
                                        ? panel.page.stateModelRef.get(index)
                                          .windowScriptDoneEvent : ""
                                return panel.linkedValueIndex(model, current)
                            }
                            onActivated: function(index) {
                                var option = model[index]
                                if (option)
                                    panel.page.setStateField(
                                                "windowScriptDoneEvent",
                                                option.value)
                            }
                        }
                    }

                    CaptionLabel {
                        Layout.fillWidth: true
                        text: Language.text("状态机只编排运动、IO 与流转；采图和视觉工具写在运行页对应图像窗口脚本中。")
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }

                    CodePreview {
                        label: Language.text("进入动作")
                        source: {
                            panel.page.revision
                            return panel.stateActionText("entryAction")
                        }
                        onEditRequested: {
                            entryActionDialog.targetId = panel.page.selectedStateId
                            entryActionDialog.openFor(Language.text("编辑进入动作"),
                                                      panel.stateActionText("entryAction"))
                        }
                    }

                    CodePreview {
                        label: Language.text("退出动作")
                        source: {
                            panel.page.revision
                            return panel.stateActionText("exitAction")
                        }
                        onEditRequested: {
                            exitActionDialog.targetId = panel.page.selectedStateId
                            exitActionDialog.openFor(Language.text("编辑退出动作"),
                                                     panel.stateActionText("exitAction"))
                        }
                    }

                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

                RowLayout {
                    Layout.fillWidth: true
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("运动动作")
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontBody
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.maximumWidth: 170
                        text: panel.page.motionActionCode() || Language.text("未选择")
                        color: panel.page.motionActionCode() === "" ? Theme.textMuted : Theme.accent
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        elide: Text.ElideRight
                        horizontalAlignment: Text.AlignRight
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 8
                    rowSpacing: 5

                    FieldLabel {
                        Layout.preferredWidth: 68
                        Layout.maximumWidth: 68
                        text: Language.text("动作")
                    }
                    FluentComboBox {
                        Layout.fillWidth: true
                        compact: true
                        model: [Language.text("移动到点位"), Language.text("全部轴回零"),
                                Language.text("单轴回零"), Language.text("停止全部轴"),
                                Language.text("移动指定轴")]
                        currentIndex: panel.page.motionActionType === "movePoint" ? 0
                                      : panel.page.motionActionType === "homeAll" ? 1
                                      : panel.page.motionActionType === "homeAxis" ? 2
                                      : panel.page.motionActionType === "stopMotion" ? 3
                                      : panel.page.motionActionType === "moveAxes" ? 4 : 0
                        onActivated: {
                            panel.page.motionActionType = currentIndex === 0 ? "movePoint"
                                    : currentIndex === 1 ? "homeAll"
                                    : currentIndex === 2 ? "homeAxis"
                                    : currentIndex === 3 ? "stopMotion" : "moveAxes"
                        }
                    }

                    ColumnLayout {
                        Layout.columnSpan: 2
                        Layout.fillWidth: true
                        Layout.topMargin: 4
                        spacing: 5
                        visible: panel.page.motionActionType === "moveAxes"

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("勾选要移动的轴并填写目标位置，未勾选的轴保持不动")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontMicro
                            wrapMode: Text.WordWrap
                        }

                        Repeater {
                            model: panel.page.motionAxisIds()
                            RowLayout {
                                id: axisRow
                                required property string modelData
                                Layout.fillWidth: true
                                spacing: 8

                                FluentCheckBox {
                                    Layout.preferredWidth: 85
                                    text: axisRow.modelData
                                    checked: {
                                        panel.page.motionRevision
                                        return panel.page.motionAxisSelected(axisRow.modelData)
                                    }
                                    onToggled: panel.page.setMotionAxisSelected(axisRow.modelData, checked)
                                }
                                Label {
                                    text: Language.text("目标位置")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontMicro
                                }
                                FluentTextField {
                                    id: motionTargetField
                                    property bool editing: false
                                    Layout.fillWidth: true
                                    compact: true
                                    onTextChanged: {
                                        if (editing)
                                            panel.page.setMotionAxisTarget(axisRow.modelData, text)
                                    }
                                    onActiveFocusChanged: editing = activeFocus
                                    // 编辑期间保留当前文本（RestoreBindingOrValue 会清空）。
                                    Binding on text {
                                        value: {
                                            panel.page.motionRevision
                                            return panel.page.motionAxisTarget(axisRow.modelData)
                                        }
                                        when: !motionTargetField.editing
                                        restoreMode: Binding.RestoreNone
                                    }
                                }
                            }
                        }
                    }

                    FieldLabel {
                        Layout.preferredWidth: 68
                        Layout.maximumWidth: 68
                        text: Language.text("轴")
                        visible: panel.page.motionActionType === "homeAxis"
                    }
                    FluentComboBox {
                        Layout.fillWidth: true
                        compact: true
                        visible: panel.page.motionActionType === "homeAxis"
                        model: panel.page.motionAxisIds()
                        currentIndex: {
                            panel.page.motionRevision
                            var index = panel.page.motionAxisIds().indexOf(panel.page.motionAxisId)
                            return index < 0 && panel.page.motionAxisIds().length > 0 ? 0 : index
                        }
                        onActivated: panel.page.motionAxisId = currentText
                    }

                    FieldLabel {
                        Layout.preferredWidth: 68
                        Layout.maximumWidth: 68
                        text: Language.text("点位")
                        visible: panel.page.motionActionType === "movePoint"
                    }
                    FluentComboBox {
                        Layout.fillWidth: true
                        compact: true
                        visible: panel.page.motionActionType === "movePoint"
                        model: panel.page.motionPointIds()
                        currentIndex: {
                            panel.page.motionRevision
                            var index = panel.page.motionPointIds().indexOf(panel.page.motionPointId)
                            return index < 0 && panel.page.motionPointIds().length > 0 ? 0 : index
                        }
                        onActivated: panel.page.motionPointId = currentText
                    }

                    FieldLabel {
                        Layout.preferredWidth: 68
                        Layout.maximumWidth: 68
                        text: Language.text("写入位置")
                    }
                    FluentComboBox {
                        Layout.fillWidth: true
                        compact: true
                        model: [Language.text("进入动作"), Language.text("退出动作"), Language.text("迁移动作")]
                        currentIndex: panel.page.motionTargetField === "entry" ? 0
                                      : panel.page.motionTargetField === "exit" ? 1 : 2
                        onActivated: panel.page.motionTargetField = currentIndex === 0 ? "entry"
                                      : currentIndex === 1 ? "exit" : "transition"
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    FieldLabel {
                        text: Language.text("追加")
                    }
                    FluentSwitch {
                        Layout.preferredWidth: 40
                        Layout.preferredHeight: 22
                        checked: panel.page.motionAppend
                        onToggled: panel.page.motionAppend = checked
                    }
                    Item { Layout.fillWidth: true }
                }

                // 动作按钮单独一行：英文标签较长，与「追加」开关同排会在窄属性栏溢出。
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Item { Layout.fillWidth: true }
                    EditorButton {
                        label: Language.text("试运行")
                        available: panel.page.motionManager !== null
                                && !panel.page.motionManager.busy
                                && panel.page.motionActionCode() !== ""
                        onClicked: panel.page.runMotionPreview()
                    }
                    EditorButton {
                        label: Language.text("加入动作")
                        available: panel.page.motionActionCode() !== ""
                        onClicked: panel.page.applyMotionAction()
                    }
                }

                // 寄存器写入生成器：把 writeReg(...) 追加到选中的进入/退出/迁移动作
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    Layout.topMargin: 2
                    color: Theme.border
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    spacing: 6

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("寄存器写入")
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontBody
                        font.weight: Font.DemiBold
                    }
                }

                FormRow {
                    label: Language.text("连接")
                    FluentComboBox {
                        id: registerConnectionBox
                        Layout.fillWidth: true
                        compact: true
                        accessibleLabel: Language.text("连接")
                        model: panel.page.ioConnectionNames()
                        enabled: count > 0
                        displayText: count > 0 && currentIndex >= 0
                                     ? currentText : Language.text("暂无已创建连接")
                    }
                }

                FormRow {
                    label: Language.text("地址")
                    FluentSpinBox {
                        id: registerAddressBox
                        from: 0; to: 65535; value: 0
                        Layout.fillWidth: false
                        Layout.preferredWidth: Theme.fieldNumericWidth
                        Layout.maximumWidth: Theme.fieldNumericWidth
                        Layout.alignment: Qt.AlignLeft
                        compact: true
                    }
                }

                FormRow {
                    label: Language.text("值")
                    FluentSpinBox {
                        id: registerValueBox
                        from: 0; to: 65535; value: 0
                        Layout.fillWidth: false
                        Layout.preferredWidth: Theme.fieldNumericWidth
                        Layout.maximumWidth: Theme.fieldNumericWidth
                        Layout.alignment: Qt.AlignLeft
                        compact: true
                    }
                }
                EditorButton {
                    Layout.fillWidth: true
                    label: Language.text("加入动作")
                    available: registerConnectionBox.currentText !== ""
                    onClicked: panel.page.appendActionSnippet(
                        panel.page.motionTargetField,
                        "writeReg(\"" + registerConnectionBox.currentText + "\", "
                            + registerAddressBox.value + ", " + registerValueBox.value + ");")
                }

                ArrayScanEditor {
                    Layout.fillWidth: true
                    arrayEnabled: panel.page.selectedStateValue("arrayEnabled", false)
                    pointCount: panel.page.selectedStateValue("arrayPointCount", 0)
                    onFieldEdited: function(field, value) {
                        panel.page.setArrayField(field, value)
                        if (field === "enabled" && value)
                            panel.page.openArrayEditor()
                    }
                    onEditRequested: panel.page.openArrayEditor()
                }

                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    spacing: 8

                    EditorButton {
                        Layout.fillWidth: true
                        label: Language.text("复制状态")
                        onClicked: panel.page.duplicateState()
                    }

                    EditorButton {
                        Layout.fillWidth: true
                        label: Language.text("删除状态")
                        danger: true
                        onClicked: panel.page.removeSelectedState()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: transitionSectionColumn.implicitHeight + 20
                radius: Theme.cardRadius
                color: Theme.surface
                border.width: 0

                ColumnLayout {
                    id: transitionSectionColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("迁移")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBodyLarge
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        CaptionLabel {
                            text: panel.page.transitionModelRef.count + Language.text(" 条")
                        }
                    }

                    // 通配迁移按钮另起一行，避免英文标签把「迁移」标题挤成省略号。
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Item { Layout.fillWidth: true }
                        EditorButton {
                            label: Language.text("+ 通配迁移")
                            compactButton: true
                            onClicked: panel.page.addGlobalTransition("event")
                        }
                    }

                    // 迁移列表不再嵌套滚动：全部展开，由外层检查器统一滚动。
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: transitionColumn.implicitHeight + 12
                        radius: Theme.radiusLarge
                        color: Theme.surfaceSunken
                        border.width: 0

                        ColumnLayout {
                            id: transitionColumn
                            anchors.fill: parent
                            anchors.margins: 6
                            spacing: 2

                            Repeater {
                                model: panel.page.transitionModelRef

                                Rectangle {
                                    id: transitionRow
                                    required property string transitionId
                                    required property string eventName
                                    required property string fromState
                                    required property string toState
                                    Layout.fillWidth: true
                                    height: 34
                                    radius: Theme.controlRadius
                                    color: transitionRow.transitionId === panel.page.selectedTransitionId
                                        ? Theme.selection
                                        : (transitionHover.containsMouse ? Theme.hover : "transparent")
                                    border.color: transitionRow.transitionId === panel.page.selectedTransitionId
                                                  ? Theme.accentLine : "transparent"
                                    border.width: 1
                                    activeFocusOnTab: true
                                    // 与折叠区标题一致：焦点环只在键盘导航时显示，鼠标点击
                                    // 只负责选中，不留下粗橙色描边。
                                    property bool keyboardFocus: false
                                    onActiveFocusChanged: {
                                        if (!activeFocus)
                                            keyboardFocus = false
                                        else if (!transitionHover.pressed)
                                            keyboardFocus = true
                                    }
                                    Accessible.role: Accessible.Button
                                    Accessible.name: transitionRow.eventName + " "
                                                      + Language.text(panel.page.stateTitleFor(transitionRow.fromState))
                                                      + " → "
                                                      + Language.text(panel.page.stateTitleFor(transitionRow.toState))
                                    Accessible.onPressAction: panel.selectTransition(transitionRow.transitionId)
                                    Keys.onReturnPressed: panel.selectTransition(transitionRow.transitionId)
                                    Keys.onSpacePressed: panel.selectTransition(transitionRow.transitionId)
                                    Behavior on color { ColorAnimation { duration: Theme.motionFast } }
                                    Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

                                    MouseArea {
                                        id: transitionHover
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onPressed: transitionRow.keyboardFocus = false
                                        onClicked: panel.selectTransition(transitionRow.transitionId)
                                    }
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 6
                                        spacing: 6
                                        Label {
                                            Layout.fillWidth: true
                                            text: transitionRow.eventName + "   "
                                                  + Language.text(panel.page.stateTitleFor(transitionRow.fromState))
                                                  + " → " + Language.text(panel.page.stateTitleFor(transitionRow.toState))
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideRight
                                        }
                                        FluentIcon {
                                            name: "close"
                                            Layout.preferredWidth: 12
                                            Layout.preferredHeight: 12
                                            color: transitionDelete.containsMouse ? Theme.danger : Theme.textMuted
                                            MouseArea {
                                                id: transitionDelete
                                                anchors.fill: parent
                                                anchors.margins: -5
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: panel.page.removeTransition(transitionRow.transitionId)
                                            }
                                        }
                                    }
                                    Rectangle {
                                        objectName: "transitionRowFocusRing"
                                        anchors.fill: parent
                                        radius: parent.radius
                                        color: "transparent"
                                        visible: transitionRow.keyboardFocus && transitionRow.activeFocus
                                        border.width: Theme.focusRingWidth
                                        border.color: Theme.focusRingOuter
                                    }
                                }
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        visible: panel.page.transitionIndexFor(panel.page.selectedTransitionId) >= 0
                        spacing: 8

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.border
                        }

                        FormRow {
                            label: Language.text("起始状态")
                            FluentComboBox {
                                Layout.fillWidth: true
                                compact: true
                                model: panel.page.transitionFromEntries()
                                textRole: "title"
                                valueRole: "id"
                                currentIndex: {
                                    panel.page.revision
                                    var index = panel.page.transitionIndexFor(panel.page.selectedTransitionId)
                                    if (index < 0)
                                        return 0
                                    var from = panel.page.transitionModelRef.get(index).fromState
                                    var entries = panel.page.transitionFromEntries()
                                    for (var i = 0; i < entries.length; ++i) {
                                        if (entries[i].id === from)
                                            return i
                                    }
                                    return 0
                                }
                                onActivated: function(index) {
                                    panel.page.setTransitionFrom(currentValue)
                                }
                            }
                        }

                        FormRow {
                            label: Language.text("事件")
                            FluentTextField {
                                id: eventNameField
                                objectName: "stateTransitionEventNameField"
                                property bool editing: false
                                property string editingTransitionId: ""
                                Layout.fillWidth: true
                                compact: true
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontMicro
                                onEditingFinished: {
                                    if (editing)
                                        panel.page.setTransitionFieldFor(editingTransitionId, "eventName", text)
                                }
                                onActiveFocusChanged: {
                                    if (activeFocus) {
                                        editing = true
                                        editingTransitionId = panel.page.selectedTransitionId
                                    } else if (editing) {
                                        panel.page.setTransitionFieldFor(editingTransitionId, "eventName", text)
                                        editing = false
                                    }
                                }
                                // 编辑期间保留当前文本（RestoreBindingOrValue 会清空）。
                                Binding on text {
                                    value: {
                                        panel.page.revision
                                        var index = panel.page.transitionIndexFor(panel.page.selectedTransitionId)
                                        return index >= 0 ? panel.page.transitionModelRef.get(index).eventName : ""
                                    }
                                    when: !eventNameField.editing
                                    restoreMode: Binding.RestoreNone
                                }
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                FieldLabel {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    text: Language.text("条件")
                                    elide: Text.ElideRight
                                }

                                // 条件脚本可能很长：内联框按内容自动增高（到上限后内部
                                // 滚动），需要更大的编辑区时在同一弹窗里放大编辑。
                                EditorButton {
                                    objectName: "stateTransitionConditionExpandButton"
                                    compact: true
                                    kind: "subtle"
                                    iconName: "expand"
                                    label: Language.text("放大编辑")
                                    onClicked: {
                                        conditionDialog.targetId = panel.page.selectedTransitionId
                                        conditionDialog.openFor(Language.text("编辑迁移条件"),
                                                                conditionField.text)
                                    }
                                    ToolTip.visible: hovered
                                    ToolTip.delay: 450
                                    ToolTip.text: Language.text("放大编辑条件")
                                }
                            }

                            Rectangle {
                                id: conditionFrame
                                Layout.fillWidth: true
                                // 边框上下各 1px：内容高度 + 2，封顶后由内部 ScrollView 滚动。
                                Layout.preferredHeight: Math.min(Math.max(conditionScroll.contentHeight + 2, 46), 140)
                                clip: true
                                radius: Theme.controlRadius
                                color: conditionField.activeFocus ? Theme.control : Theme.input
                                border.width: 1
                                border.color: conditionField.activeFocus ? Theme.accentLine : Theme.border

                                Behavior on color { ColorAnimation { duration: Theme.motionFast } }
                                Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

                                ScrollView {
                                    id: conditionScroll
                                    objectName: "stateTransitionConditionScroll"
                                    anchors.fill: parent
                                    anchors.margins: 1
                                    clip: true
                                    contentWidth: availableWidth
                                    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                                    ScrollBar.vertical: FluentScrollBar {
                                        objectName: "stateTransitionConditionScrollBar"
                                    }

                                    FluentTextArea {
                                        id: conditionField
                                        objectName: "stateTransitionConditionField"
                                        width: conditionScroll.availableWidth
                                        // 边框由外层 conditionFrame 画，避免封顶滚动时
                                        // 底边和圆角被裁掉；这里按内容行数自适应高度。
                                        background: null
                                        implicitHeight: Math.max(42, contentHeight + topPadding + bottomPadding)
                                        property bool editing: false
                                        property string editingTransitionId: ""
                                        accessibleLabel: Language.text("条件")
                                        placeholderText: Language.text("例如 servoReady")
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontMicro
                                        // 内联条件框属于表单字段：Tab 切到下一个控件
                                        // （需要缩进的长脚本用放大编辑窗口）。
                                        Keys.onTabPressed: function(event) {
                                            var next = conditionField.nextItemInFocusChain(true)
                                            if (next && next !== conditionField)
                                                next.forceActiveFocus(Qt.TabFocusReason)
                                            event.accepted = true
                                        }
                                        Keys.onBacktabPressed: function(event) {
                                            var previous = conditionField.nextItemInFocusChain(false)
                                            if (previous && previous !== conditionField)
                                                previous.forceActiveFocus(Qt.BacktabFocusReason)
                                            event.accepted = true
                                        }
                                        onActiveFocusChanged: {
                                            if (activeFocus) {
                                                editing = true
                                                editingTransitionId = panel.page.selectedTransitionId
                                            } else if (editing) {
                                                panel.page.setTransitionFieldFor(editingTransitionId, "condition", text)
                                                editing = false
                                            }
                                        }
                                        // 编辑期间保留当前文本（RestoreBindingOrValue 会清空）。
                                        Binding on text {
                                            value: {
                                                panel.page.revision
                                                var index = panel.page.transitionIndexFor(panel.page.selectedTransitionId)
                                                return index >= 0 ? panel.page.transitionModelRef.get(index).condition : ""
                                            }
                                            when: !conditionField.editing
                                            restoreMode: Binding.RestoreNone
                                        }
                                    }
                                }

                                // 聚焦底部的强调线跟随外框固定显示，不随文本滚走。
                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.leftMargin: Theme.controlRadius
                                    anchors.rightMargin: Theme.controlRadius
                                    height: conditionField.activeFocus ? 1 : 0
                                    color: Theme.accent
                                }
                            }
                        }

                        CodePreview {
                            label: Language.text("动作")
                            source: {
                                panel.page.revision
                                return panel.transitionActionText()
                            }
                            onEditRequested: {
                                transitionActionDialog.targetId = panel.page.selectedTransitionId
                                transitionActionDialog.openFor(Language.text("编辑迁移动作"),
                                                               panel.transitionActionText())
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: eventDebugColumn.implicitHeight + 20
                radius: Theme.cardRadius
                color: Theme.surface
                border.width: 0

                ColumnLayout {
                    id: eventDebugColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("事件调试")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBodyLarge
                            font.weight: Font.DemiBold
                        }
                        FluentStateMark {
                            Layout.alignment: Qt.AlignVCenter
                            size: 9
                            status: panel.page.activeStateId === "" ? "idle"
                                    : (panel.page.executionController
                                       && panel.page.executionController.mode !== 1
                                       && panel.page.executionController.mode !== 4) ? "busy" : "run"
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("流程：") + (panel.page.activeStateId === "" ? Language.text("未启动")
                              : Language.text(panel.page.stateTitleFor(panel.page.activeStateId)))
                              + Language.text("  ·  执行：") + (panel.page.executionController
                                                              ? Language.text(panel.page.executionController.modeText)
                                                              : Language.text("未连接"))
                        color: panel.page.executionController
                               && panel.page.executionController.mode !== 1
                               && panel.page.executionController.mode !== 4
                               ? Theme.warning : Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        FluentComboBox {
                            id: eventDebugCombo
                            objectName: "stateEventDebugCombo"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 80
                            Layout.maximumWidth: Theme.fieldMediumWidth
                            Layout.alignment: Qt.AlignLeft
                            compact: true
                            accessibleLabel: Language.text("事件调试")
                            model: panel.linkedValueOptions(panel.page.eventNameOptions(),
                                                            "", false)
                            textRole: "label"
                            valueRole: "value"
                            currentIndex: panel.linkedValueIndex(model, panel.page.eventInput)
                            enabled: model.length > 0
                            onActivated: function(index) {
                                var option = model[index]
                                if (option)
                                    panel.page.eventInput = option.value
                            }
                            displayText: {
                                if (currentIndex >= 0)
                                    return currentText
                                if (model.length === 0)
                                    return Language.text("暂无已创建事件")
                                return Language.text("选择事件")
                            }
                            ToolTip.visible: hovered
                            ToolTip.delay: 450
                            ToolTip.text: Language.text("仅列出当前流程已创建的事件")
                        }
                        Item { Layout.fillWidth: true }
                        EditorButton {
                            objectName: "stateEventSendButton"
                            label: Language.text("发送")
                            available: eventDebugCombo.currentIndex >= 0
                            onClicked: panel.page.fireEvent()
                        }
                        EditorButton {
                            label: Language.text("复位")
                            onClicked: panel.page.resetSimulation()
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.topMargin: 2
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("最近事件")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                            font.weight: Font.DemiBold
                        }
                        EditorButton {
                            label: Language.text("清空")
                            onClicked: panel.page.eventHistory = []
                        }
                    }

                    Repeater {
                        model: panel.page.recentEventHistory()
                        delegate: Rectangle {
                            id: eventRow
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: 30
                            radius: Theme.controlRadius
                            color: Theme.surfaceSunken
                            border.width: 0

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 6

                                Label {
                                    text: eventRow.modelData.time
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                }
                                FluentStateMark {
                                    Layout.alignment: Qt.AlignVCenter
                                    size: 8
                                    status: eventRow.modelData.accepted ? "ok" : "stop"
                                    color: eventRow.modelData.accepted ? Theme.success : Theme.warning
                                }
                                Label {
                                    text: eventRow.modelData.event
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontCaption
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: eventRow.modelData.message
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }

                    CaptionLabel {
                        Layout.fillWidth: true
                        visible: panel.page.eventHistory.length === 0
                        text: Language.text("还没有事件；运行流程后可在这里看到事件处理结果")
                        wrapMode: Text.Wrap
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: faultDebugColumn.implicitHeight + 20
                radius: Theme.cardRadius
                color: Theme.surface
                border.width: 0

                ColumnLayout {
                    id: faultDebugColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        FluentStateMark {
                            Layout.alignment: Qt.AlignVCenter
                            size: 9
                            status: "fault"
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("最近故障")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBodyLarge
                            font.weight: Font.DemiBold
                        }
                        EditorButton {
                            label: Language.text("清空")
                            onClicked: panel.page.clearFaultHistory()
                        }
                    }

                    Repeater {
                        model: panel.page.recentFaultHistory()
                        delegate: RowLayout {
                            id: faultRow
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 6

                            Label {
                                text: faultRow.modelData.time
                                color: Theme.textMuted
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontMicro
                            }
                            Label {
                                text: faultRow.modelData.code
                                color: Theme.danger
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                            Label {
                                Layout.fillWidth: true
                                text: faultRow.modelData.message
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                elide: Text.ElideRight
                            }
                            Label {
                                text: Language.text(faultRow.modelData.state)
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                            }
                        }
                    }

                    CaptionLabel {
                        Layout.fillWidth: true
                        visible: panel.page.recentFaultHistory().length === 0
                        text: Language.text("暂无故障记录")
                    }
                }
            }

            // 底部留白：滚到最底时最后一张卡片与面板边缘保持间距，避免贴边裁切。
            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: 24
            }
        }
    }

    ScriptActionDialog {
        id: entryActionDialog
        property string targetId: ""
        cameraManager: panel.page.cameraManager
        onAcceptedText: function(text) {
            panel.page.setStateFieldFor(targetId, "entryAction", text)
        }
    }

    ScriptActionDialog {
        id: exitActionDialog
        property string targetId: ""
        cameraManager: panel.page.cameraManager
        onAcceptedText: function(text) {
            panel.page.setStateFieldFor(targetId, "exitAction", text)
        }
    }

    ScriptActionDialog {
        id: transitionActionDialog
        property string targetId: ""
        cameraManager: panel.page.cameraManager
        onAcceptedText: function(text) {
            panel.page.setTransitionFieldFor(targetId, "action", text)
        }
    }

    ScriptActionDialog {
        id: conditionDialog
        property string targetId: ""
        objectName: "stateTransitionConditionDialog"
        cameraManager: panel.page.cameraManager
        helperText: Language.text("条件为 JavaScript 表达式，返回真值时通过迁移 · Esc 取消 · Ctrl/Cmd + Enter 保存")
        onAcceptedText: function(text) {
            panel.page.setTransitionFieldFor(targetId, "condition", text)
        }
    }
}
