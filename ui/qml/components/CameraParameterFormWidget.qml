import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../logic/CameraParameters.js" as CameraParameters
pragma ComponentBehavior: Bound

ColumnLayout {
    id: form

    property var schema: ({})
    property var values: ({})
    property var fieldErrors: ({})
    property int resetRevision: 0

    property var draftValues: ({})
    property var editedKeys: ({})
    property var backendErrors: ({})
    property var collapsedGroups: ({})
    property int draftRevision: 0
    property bool advancedExpanded: false
    property bool initialized: false

    readonly property bool hasDeclaredSchema: schema && typeof schema === "object"
                                              && CameraParameters.isArrayLike(schema.parameters)
    readonly property bool inferred: !hasDeclaredSchema
                                     && values && typeof values === "object"
                                     && Object.keys(values).length > 0
    readonly property var effectiveSchema: hasDeclaredSchema
        ? schema
        : inferred
          ? CameraParameters.inferSchema(values || ({}))
          : ({ schemaVersion: 1, supported: true, id: "", parameters: [],
               groups: [], issues: [], inferred: false })
    readonly property string schemaSignature: CameraParameters.canonicalValue(effectiveSchema)
    readonly property var sections: CameraParameters.buildFormSections(effectiveSchema)
    readonly property var advancedFields: CameraParameters.advancedParameters(effectiveSchema)
    readonly property var localErrors: CameraParameters.validateFieldErrors(
                                           effectiveSchema, draftValues,
                                           Language.text, values || ({}))
    readonly property var activeErrors: combinedErrors()
    readonly property string errorSummary: CameraParameters.errorSummary(
                                               activeErrors, Language.text, 3)
    readonly property int errorCount: Object.keys(activeErrors).length
    readonly property int dirtyCount: Object.keys(editedKeys || ({})).length
    readonly property int columnCount: width >= 420 ? 2 : 1
    readonly property bool unsupportedSchema: effectiveSchema.supported === false
    readonly property int parameterCount: effectiveSchema.parameters
                                          ? effectiveSchema.parameters.length : 0
    readonly property int schemaIssueCount: effectiveSchema.issues
                                            ? effectiveSchema.issues.length : 0

    signal draftChanged()
    signal fieldEdited(string key)
    signal resetPerformed()

    spacing: 8

    function combinedErrors() {
        var result = ({})
        var local = localErrors || ({})
        var localKeys = Object.keys(local)
        for (var i = 0; i < localKeys.length; ++i)
            result[localKeys[i]] = local[localKeys[i]]
        var backend = backendErrors || ({})
        var backendKeys = Object.keys(backend)
        for (var b = 0; b < backendKeys.length; ++b) {
            if (result[backendKeys[b]] === undefined)
                result[backendKeys[b]] = backend[backendKeys[b]]
        }
        return result
    }

    function errorFor(key) {
        draftRevision
        var errors = activeErrors || ({})
        if (errors[key] === undefined)
            return ""
        return CameraParameters.localizedFieldError(errors[key], Language.text)
    }

    function initializeFromSchema() {
        var groups = effectiveSchema && effectiveSchema.groups
                ? effectiveSchema.groups : []
        var collapsed = ({})
        for (var i = 0; i < groups.length; ++i) {
            if (groups[i] && groups[i].collapsedByDefault === true)
                collapsed[String(groups[i].id || "")] = true
        }
        collapsedGroups = collapsed
        advancedExpanded = false
    }

    function resetFromSource() {
        draftValues = CameraParameters.cloneValue(values || ({}))
        editedKeys = ({})
        backendErrors = ({})
        draftRevision += 1
        resetPerformed()
        draftChanged()
    }

    function applyBaselineUpdate() {
        var nextDraft = CameraParameters.cloneValue(values || ({}))
        var previousDraft = draftValues || ({})
        var edited = editedKeys || ({})
        var editedList = Object.keys(edited)
        for (var i = 0; i < editedList.length; ++i) {
            var key = editedList[i]
            if (Object.prototype.hasOwnProperty.call(previousDraft, key))
                nextDraft[key] = CameraParameters.cloneValue(previousDraft[key])
        }
        draftValues = nextDraft
        draftRevision += 1
        draftChanged()
    }

    function applySchemaUpdate() {
        initializeFromSchema()
        applyBaselineUpdate()
    }

    function setDraftValue(key, value) {
        if (!key)
            return
        var draft = CameraParameters.cloneValue(draftValues || ({}))
        draft[key] = value
        var edited = ({})
        var existing = Object.keys(editedKeys || ({}))
        for (var i = 0; i < existing.length; ++i)
            edited[existing[i]] = true
        var source = values || ({})
        if (Object.prototype.hasOwnProperty.call(source, key)
                && CameraParameters.valuesEqual(value, source[key])) {
            delete edited[key]
        } else {
            edited[key] = true
        }
        draftValues = draft
        editedKeys = edited
        if (backendErrors && backendErrors[key] !== undefined) {
            var remaining = ({})
            var backendKeys = Object.keys(backendErrors)
            for (var b = 0; b < backendKeys.length; ++b) {
                if (backendKeys[b] !== key)
                    remaining[backendKeys[b]] = backendErrors[backendKeys[b]]
            }
            backendErrors = remaining
        }
        draftRevision += 1
        fieldEdited(key)
        draftChanged()
    }

    function patch() {
        var result = ({})
        var keys = Object.keys(editedKeys || ({}))
        for (var i = 0; i < keys.length; ++i) {
            if (draftValues && Object.prototype.hasOwnProperty.call(draftValues, keys[i]))
                result[keys[i]] = draftValues[keys[i]]
        }
        return result
    }

    function mergedValues() {
        var merged = CameraParameters.cloneValue(values || ({}))
        var keys = Object.keys(editedKeys || ({}))
        for (var i = 0; i < keys.length; ++i) {
            if (draftValues && Object.prototype.hasOwnProperty.call(draftValues, keys[i]))
                merged[keys[i]] = draftValues[keys[i]]
        }
        return merged
    }

    function valueForKey(key, fallback) {
        draftRevision
        var draft = draftValues || ({})
        if (Object.prototype.hasOwnProperty.call(draft, key)) {
            var current = draft[key]
            if (current !== undefined && current !== null && current !== "")
                return current
        }
        var source = values || ({})
        if (Object.prototype.hasOwnProperty.call(source, key)) {
            var original = source[key]
            if (original !== undefined && original !== null && original !== "")
                return original
        }
        return fallback
    }

    function groupTitle(section) {
        if (!section)
            return ""
        if (section.groupId === "__general" && !section.label && !section.labelKey)
            return ""
        return CameraParameters.groupLabel({
            id: section.groupId,
            label: section.label,
            labelKey: section.labelKey
        }, Language.text)
    }

    function isGroupCollapsed(groupId) {
        collapsedGroups
        return collapsedGroups && collapsedGroups[groupId] === true
    }

    function toggleGroup(groupId) {
        var next = ({})
        var keys = Object.keys(collapsedGroups || ({}))
        for (var i = 0; i < keys.length; ++i)
            next[keys[i]] = collapsedGroups[keys[i]]
        next[groupId] = !next[groupId]
        collapsedGroups = next
    }

    function readOnlyReasonText(reason) {
        switch (String(reason || "")) {
        case "unsupportedSchemaVersion": return Language.text("Schema 版本不受支持")
        case "unsupportedType": return Language.text("不支持的类型")
        case "invalidRange": return Language.text("范围定义无效")
        case "invalidPattern": return Language.text("格式定义无效")
        case "noOptions": return Language.text("枚举选项为空")
        default: return Language.text("只读参数")
        }
    }

    onFieldErrorsChanged: {
        backendErrors = CameraParameters.cloneValue(fieldErrors || ({}))
    }
    onSchemaSignatureChanged: {
        if (!initialized)
            return
        applySchemaUpdate()
    }
    onResetRevisionChanged: {
        if (initialized)
            resetFromSource()
    }
    onValuesChanged: {
        if (initialized)
            applyBaselineUpdate()
    }
    Component.onCompleted: {
        initialized = true
        initializeFromSchema()
        resetFromSource()
        backendErrors = CameraParameters.cloneValue(fieldErrors || ({}))
    }

    FluentInfoBar {
        Layout.fillWidth: true
        visible: form.unsupportedSchema
        severity: "error"
        title: Language.text("参数 schema 不受支持")
        message: Language.text("当前插件声明的 schema 版本无法识别，所有参数仅显示为只读；原始参数值不会被丢弃。")
        closable: false
    }

    FluentInfoBar {
        Layout.fillWidth: true
        visible: form.inferred
        severity: "info"
        title: Language.text("按当前值推断参数")
        message: Language.text("该相机未提供参数 schema，表单由原始参数推断生成。")
        closable: false
    }

    FluentInfoBar {
        Layout.fillWidth: true
        visible: !form.unsupportedSchema && form.schemaIssueCount > 0
        severity: "warning"
        title: Language.text("参数定义包含告警")
        message: Language.text("部分无效定义已降级为只读或忽略，其余参数仍可正常编辑。")
        closable: false
    }

    Label {
        Layout.fillWidth: true
        visible: form.parameterCount === 0
        text: Language.text("当前相机未声明可调参数")
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontCaption
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
    }

    Repeater {
        model: form.sections.length

        delegate: ColumnLayout {
            id: sectionRow
            required property int index

            Layout.fillWidth: true
            spacing: 6

            readonly property var section: form.sections[sectionRow.index] || ({})
            readonly property string title: form.groupTitle(section)
            readonly property bool hasHeader: title !== ""
            readonly property bool collapsed: hasHeader && form.isGroupCollapsed(section.groupId)

            Rectangle {
                objectName: "cameraParamGroup_" + sectionRow.section.groupId
                Layout.fillWidth: true
                Layout.preferredHeight: 26
                visible: sectionRow.hasHeader
                radius: Theme.radiusSmall
                color: Theme.surfaceMuted
                border.width: 1
                border.color: Theme.border

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    spacing: 6

                    FluentIcon {
                        name: "chevronDown"
                        Layout.preferredWidth: 11
                        Layout.preferredHeight: 11
                        color: Theme.textSecondary
                        rotation: sectionRow.collapsed ? -90 : 0
                        Behavior on rotation {
                            NumberAnimation { duration: Theme.motionFast }
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        text: sectionRow.title
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Label {
                        text: String(sectionRow.section.fields.length)
                        color: Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: form.toggleGroup(sectionRow.section.groupId)
                }
            }

            GridLayout {
                Layout.fillWidth: true
                visible: !sectionRow.collapsed
                columns: form.columnCount
                columnSpacing: 10
                rowSpacing: 8

                Repeater {
                    model: sectionRow.section.fields
                           ? sectionRow.section.fields.length : 0
                    delegate: ParameterField {
                        required property int index
                        parameter: sectionRow.section.fields[index]
                    }
                }
            }
        }
    }

    Rectangle {
        objectName: "cameraAdvancedToggle"
        Layout.fillWidth: true
        Layout.preferredHeight: 26
        visible: form.advancedFields.length > 0
        radius: Theme.radiusSmall
        color: Theme.surfaceMuted
        border.width: 1
        border.color: Theme.border

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 6
            anchors.rightMargin: 6
            spacing: 6

            FluentIcon {
                name: "chevronDown"
                Layout.preferredWidth: 11
                Layout.preferredHeight: 11
                color: Theme.textSecondary
                rotation: form.advancedExpanded ? 0 : -90
                Behavior on rotation {
                    NumberAnimation { duration: Theme.motionFast }
                }
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("高级参数")
                      + " (" + form.advancedFields.length + ")"
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: form.advancedExpanded = !form.advancedExpanded
        }
    }

    GridLayout {
        objectName: "cameraAdvancedSection"
        Layout.fillWidth: true
        visible: form.advancedExpanded && form.advancedFields.length > 0
        columns: form.columnCount
        columnSpacing: 10
        rowSpacing: 8

        Repeater {
            model: form.advancedFields.length
            delegate: ParameterField {
                required property int index
                parameter: form.advancedFields[index]
            }
        }
    }

    component ParameterField: ColumnLayout {
        id: fieldRoot

        property var parameter: null
        property bool editingText: false
        property string localText: ""

        readonly property string key: parameter ? String(parameter.key || "") : ""
        readonly property string type: parameter ? String(parameter.type || "unsupported") : "unsupported"
        readonly property bool isReadOnly: !parameter || parameter.readOnly === true
            || type === "unsupported"
        readonly property bool supportsNullableNull:
            CameraParameters.supportsNullableNull(parameter)
        readonly property bool isNullValue: {
            form.draftRevision
            var draft = form.draftValues || ({})
            return Object.prototype.hasOwnProperty.call(draft, key)
                && (draft[key] === null || draft[key] === undefined)
        }
        readonly property string labelText: parameter
            ? CameraParameters.fieldLabel(parameter, Language.text) : ""
        readonly property string descriptionText: parameter && parameter.description
            ? Language.text(String(parameter.description)) : ""
        readonly property string unitText: parameter && parameter.unit
            ? String(parameter.unit) : ""
        readonly property string errorText: {
            form.draftRevision
            form.activeErrors
            return form.errorFor(key)
        }
        readonly property bool invalid: errorText !== ""
        readonly property string rawText: {
            form.draftRevision
            if (!parameter)
                return ""
            return CameraParameters.fieldDisplayText(parameter, form.draftValues[key])
        }
        readonly property var comboList: {
            form.draftRevision
            if (!parameter || type !== "enum")
                return []
            return CameraParameters.comboOptions(
                        parameter, form.draftValues[key], Language.text)
        }
        readonly property bool enumUnrecognized: {
            form.draftRevision
            if (type !== "enum" || !parameter
                    || form.draftValues[key] === undefined
                    || form.draftValues[key] === null)
                return false
            return CameraParameters.optionIndex(parameter, form.draftValues[key]) < 0
        }

        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.preferredWidth: 1
        spacing: 3

        function applyStep(direction) {
            if (isReadOnly || !parameter)
                return
            editingText = false
            var current = form.draftValues[key]
            form.setDraftValue(key, CameraParameters.stepValue(
                                      parameter, current, direction))
        }

        function readOnlyText() {
            form.draftRevision
            if (!parameter)
                return ""
            var value = form.draftValues[key]
            if (value === undefined)
                return "—"
            if (value === null)
                return "null"
            if (type === "enum") {
                var options = CameraParameters.comboOptions(parameter, value, Language.text)
                var index = CameraParameters.comboIndex(options, value)
                return index >= 0 ? options[index].label
                                  : CameraParameters.fieldDisplayText(parameter, value)
            }
            return CameraParameters.fieldDisplayText(parameter, value)
        }

        function syncEnumIndex() {
            form.draftRevision
            if (type !== "enum" || !enumCombo)
                return
            var index = CameraParameters.comboIndex(
                        comboList, form.draftValues[key])
            if (enumCombo.currentIndex !== index)
                enumCombo.currentIndex = index
        }

        Connections {
            target: form
            function onResetPerformed() {
                fieldRoot.editingText = false
                fieldRoot.localText = ""
                fieldRoot.syncEnumIndex()
            }
        }
        Connections {
            target: fieldRoot
            function onComboListChanged() {
                Qt.callLater(fieldRoot.syncEnumIndex)
            }
        }
        Component.onCompleted: {
            syncEnumIndex()
            Qt.callLater(syncEnumIndex)
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 4

            Label {
                id: fieldLabelItem
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: fieldRoot.labelText
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                font.weight: Font.Medium
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                Accessible.role: Accessible.StaticText
                Accessible.name: fieldRoot.labelText

                HoverHandler { id: labelHover }
                ToolTip.visible: labelHover.hovered
                                 && (fieldLabelItem.truncated
                                     || fieldRoot.descriptionText !== ""
                                     || fieldRoot.unitText !== "")
                ToolTip.delay: 500
                ToolTip.text: fieldRoot.labelText
                              + (fieldRoot.unitText !== ""
                                 ? " (" + fieldRoot.unitText + ")" : "")
                              + (fieldRoot.descriptionText !== ""
                                 ? "\n" + fieldRoot.descriptionText : "")
            }

            Label {
                visible: fieldRoot.parameter && fieldRoot.parameter.required === true
                Layout.alignment: Qt.AlignVCenter
                text: "*"
                color: Theme.danger
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                font.weight: Font.DemiBold
            }
            FluentTag {
                visible: fieldRoot.unitText !== ""
                Layout.alignment: Qt.AlignVCenter
                text: fieldRoot.unitText
                tone: "neutral"
                mono: true
            }
            FluentTag {
                visible: fieldRoot.isReadOnly
                Layout.alignment: Qt.AlignVCenter
                text: Language.text("只读")
                tone: "neutral"
            }
            FluentTag {
                visible: fieldRoot.enumUnrecognized && !fieldRoot.isReadOnly
                Layout.alignment: Qt.AlignVCenter
                text: Language.text("未识别")
                tone: "warning"
            }
        }

        Label {
            Layout.fillWidth: true
            visible: fieldRoot.descriptionText !== ""
            text: fieldRoot.descriptionText
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMicro
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }

        FluentCheckBox {
            id: nullableCheck
            objectName: fieldRoot.supportsNullableNull
                       ? "cameraParamNullable_" + fieldRoot.key : ""
            visible: fieldRoot.supportsNullableNull
            checked: fieldRoot.isNullValue
            text: Language.text("设为空值（null）")
            onCheckedChanged: {
                var nextValue
                if (checked) {
                    if (fieldRoot.isNullValue)
                        return
                    nextValue = null
                } else {
                    var source = form.values || ({})
                    var baseline = Object.prototype.hasOwnProperty.call(source, fieldRoot.key)
                            ? source[fieldRoot.key] : undefined
                    nextValue = CameraParameters.nullableFallbackValue(
                                fieldRoot.parameter, baseline)
                }
                if (!CameraParameters.valuesEqual(
                            form.draftValues[fieldRoot.key], nextValue)) {
                    form.setDraftValue(fieldRoot.key, nextValue)
                }
            }
        }

        Label {
            objectName: fieldRoot.supportsNullableNull
                        ? "cameraParamNullState_" + fieldRoot.key : ""
            Layout.fillWidth: true
            visible: fieldRoot.supportsNullableNull && fieldRoot.isNullValue
            text: Language.text("当前值为空值（null）")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMicro
            wrapMode: Text.Wrap
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 4
            visible: (fieldRoot.type === "number" || fieldRoot.type === "integer")
                     && !fieldRoot.isReadOnly

            FluentTextField {
                id: numberInput
                objectName: (fieldRoot.type === "number"
                             || fieldRoot.type === "integer")
                            ? "cameraParamControl_" + fieldRoot.key : ""
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredHeight: 28
                compact: true
                invalid: fieldRoot.invalid
                text: fieldRoot.editingText ? fieldRoot.localText : fieldRoot.rawText
                inputMethodHints: Qt.ImhFormattedNumbersOnly
                Accessible.name: fieldRoot.labelText
                Accessible.description: {
                    var parts = []
                    if (fieldRoot.parameter && fieldRoot.parameter.minimum !== undefined)
                        parts.push("min " + fieldRoot.parameter.minimum)
                    if (fieldRoot.parameter && fieldRoot.parameter.maximum !== undefined)
                        parts.push("max " + fieldRoot.parameter.maximum)
                    if (fieldRoot.parameter && fieldRoot.parameter.step !== undefined)
                        parts.push("step " + fieldRoot.parameter.step)
                    return parts.join(", ")
                }
                onTextEdited: {
                    fieldRoot.editingText = true
                    fieldRoot.localText = text
                    form.setDraftValue(fieldRoot.key,
                                       CameraParameters.parseFieldText(
                                           fieldRoot.parameter, text))
                }
                onEditingFinished: fieldRoot.editingText = false
                onActiveFocusChanged: {
                    if (!activeFocus)
                        fieldRoot.editingText = false
                }
            }
            FluentButton {
                compact: true
                iconName: "minus"
                label: ""
                available: !fieldRoot.isReadOnly
                Layout.preferredWidth: 28
                Layout.preferredHeight: 28
                Accessible.name: Language.text("减小") + " " + fieldRoot.labelText
                ToolTip.visible: hovered
                ToolTip.delay: 450
                ToolTip.text: Language.text("减小") + " "
                              + (fieldRoot.parameter
                                 && fieldRoot.parameter.step !== undefined
                                 ? String(fieldRoot.parameter.step) : "1")
                onClicked: fieldRoot.applyStep(-1)
            }
            FluentButton {
                compact: true
                iconName: "plus"
                label: ""
                available: !fieldRoot.isReadOnly
                Layout.preferredWidth: 28
                Layout.preferredHeight: 28
                Accessible.name: Language.text("增大") + " " + fieldRoot.labelText
                ToolTip.visible: hovered
                ToolTip.delay: 450
                ToolTip.text: Language.text("增大") + " "
                              + (fieldRoot.parameter
                                 && fieldRoot.parameter.step !== undefined
                                 ? String(fieldRoot.parameter.step) : "1")
                onClicked: fieldRoot.applyStep(1)
            }
        }

        FluentTextField {
            objectName: fieldRoot.type === "string"
                        ? "cameraParamControl_" + fieldRoot.key : ""
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredHeight: 28
            compact: true
            visible: fieldRoot.type === "string" && !fieldRoot.isReadOnly
            enabled: !fieldRoot.isNullValue
            invalid: fieldRoot.invalid
            placeholderText: fieldRoot.isNullValue
                             ? Language.text("空值（null）")
                             : (fieldRoot.parameter && fieldRoot.parameter.nullable
                                ? Language.text("可留空") : "")
            text: fieldRoot.editingText ? fieldRoot.localText : fieldRoot.rawText
            Accessible.name: fieldRoot.labelText
            onTextEdited: {
                fieldRoot.editingText = true
                fieldRoot.localText = text
                form.setDraftValue(fieldRoot.key, text)
            }
            onEditingFinished: fieldRoot.editingText = false
            onActiveFocusChanged: {
                if (!activeFocus)
                    fieldRoot.editingText = false
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 8
            visible: fieldRoot.type === "boolean" && !fieldRoot.isReadOnly

            FluentSwitch {
                id: boolSwitch
                objectName: fieldRoot.type === "boolean"
                            ? "cameraParamControl_" + fieldRoot.key : ""
                Layout.alignment: Qt.AlignVCenter
                enabled: !fieldRoot.isNullValue
                checked: form.draftValues[fieldRoot.key] === true
                onToggled: form.setDraftValue(fieldRoot.key, checked)
                Accessible.name: fieldRoot.labelText
            }
            Label {
                Layout.fillWidth: true
                text: fieldRoot.isNullValue
                      ? Language.text("空值（null）")
                      : (form.draftValues[fieldRoot.key] === true
                         ? Language.text("开启") : Language.text("关闭"))
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
            }
        }

        FluentComboBox {
            id: enumCombo
            objectName: fieldRoot.type === "enum" && !fieldRoot.isReadOnly
                        ? "cameraParamControl_" + fieldRoot.key : ""
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredHeight: 28
            compact: true
            visible: fieldRoot.type === "enum" && !fieldRoot.isReadOnly
            enabled: !fieldRoot.isNullValue
            invalid: fieldRoot.invalid
            model: fieldRoot.comboList
            textRole: "label"
            Accessible.name: fieldRoot.labelText
            onActivated: function(index) {
                if (index < 0 || !fieldRoot.parameter)
                    return
                var option = fieldRoot.comboList[index]
                if (!option || option.unrecognized) {
                    // Keep the original wire value when the unknown sentinel
                    // row is selected again.
                    fieldRoot.syncEnumIndex()
                    return
                }
                form.setDraftValue(fieldRoot.key, option.value)
            }
            HoverHandler { id: enumHover }
            ToolTip.visible: enumHover.hovered && enumCombo.displayText !== ""
            ToolTip.delay: 600
            ToolTip.text: enumCombo.displayText
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredHeight: 28
            visible: fieldRoot.isReadOnly
            radius: Theme.controlRadius
            color: Theme.surfaceMuted
            border.width: 1
            border.color: Theme.border

            Text {
                id: readOnlyValue
                objectName: fieldRoot.isReadOnly
                            ? "cameraParamControl_" + fieldRoot.key : ""
                anchors.fill: parent
                anchors.leftMargin: Theme.inputPaddingH
                anchors.rightMargin: Theme.inputPaddingH
                text: {
                    form.draftRevision
                    return fieldRoot.readOnlyText()
                }
                color: Theme.textSecondary
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontTable
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                HoverHandler { id: readOnlyHover }
                ToolTip.visible: readOnlyHover.hovered && readOnlyValue.text !== ""
                ToolTip.delay: 600
                ToolTip.text: readOnlyValue.text
            }
        }

        Label {
            Layout.fillWidth: true
            visible: fieldRoot.isReadOnly
                     && fieldRoot.parameter
                     && String(fieldRoot.parameter.readOnlyReason || "") !== ""
            text: form.readOnlyReasonText(
                      fieldRoot.parameter && fieldRoot.parameter.readOnlyReason)
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMicro
            wrapMode: Text.Wrap
        }

        Label {
            objectName: "cameraParamError_" + fieldRoot.key
            Layout.fillWidth: true
            visible: fieldRoot.errorText !== ""
            text: fieldRoot.errorText
            color: Theme.danger
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMicro
            wrapMode: Text.Wrap
            Accessible.role: Accessible.AlertMessage
            Accessible.name: fieldRoot.errorText
        }
    }
}
