pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"
import "../logic/StructuredValue.js" as StructuredValue

Popup {
    id: root
    objectName: "qualitySpecDialog"

    property var store: null
    property string feedbackText: ""
    property bool feedbackIsError: false
    property bool publishing: false
    property bool publishSucceeded: false
    property string pendingSpecId: ""
    property int pendingVersion: 0
    property bool derivedVersion: false
    property int derivedFromVersion: 0
    property int minimumDerivedVersion: 1
    property string metadataDraft: "{}"
    property string metadataEditorFeedback: ""

    readonly property int metricCount: metricModel.count
    readonly property bool compactMetricColumns: root.width < 840
    readonly property bool narrowMetricRows: root.width < 640
    readonly property real metricIdColumnWidth: compactMetricColumns ? 96 : 144
    readonly property real metricUnitColumnWidth: compactMetricColumns ? 52 : 70
    readonly property real metricNumberColumnWidth: compactMetricColumns ? 74 : 102
    readonly property string metadataSummary: {
        const raw = String(metadataDraft || "").trim()
        if (raw === "")
            return Language.text("未配置")
        const parsed = StructuredValue.parseContainer(raw)
        if (!parsed.ok || Array.isArray(parsed.value))
            return Language.text("JSON 无效")
        return String(Object.keys(parsed.value).length) + " "
                + Language.text("项")
    }

    signal specRegistered(string specId, int version)

    function setFeedback(message, isError) {
        feedbackText = String(message || "")
        feedbackIsError = isError === true
    }

    function resetForm(preset) {
        const source = preset && typeof preset === "object" ? preset : ({})
        derivedVersion = false
        derivedFromVersion = 0
        minimumDerivedVersion = 1
        specIdField.text = String(source.specId || source.spec_id || "")
        specNameField.text = String(source.name || "")
        versionBox.value = Math.max(1, Number(source.version || 1))
        productCodeField.text = String(source.productCode || source.product_code || "")
        recipeIdField.text = String(source.recipeId || source.recipe_id || "")
        recipeVersionField.text = String(source.recipeVersion
                                         || source.recipe_version || "")
        stationNameField.text = String(source.stationName
                                       || source.station_name || "")
        metadataDraft = metadataText(source.metadata || source.metadata_json)
        metadataEditorFeedback = ""
        metricModel.clear()
        const metrics = source.metrics && source.metrics.length
                ? source.metrics : [{
                    id: "", name: "", unit: "", target: "",
                    lowerSpecLimit: "", upperSpecLimit: ""
                }]
        for (var i = 0; i < metrics.length; ++i)
            appendMetric(metrics[i] || ({}))
        feedbackText = ""
        feedbackIsError = false
        publishing = false
        publishSucceeded = false
        pendingSpecId = ""
        pendingVersion = 0
    }

    function openDialog(preset) {
        resetForm(preset)
        open()
    }

    function openDerivedFrom(record, nextVersion) {
        const source = record && typeof record === "object" ? record : ({})
        resetForm(source)
        derivedFromVersion = Math.max(0, Number(source.version || 0))
        derivedVersion = derivedFromVersion > 0
        minimumDerivedVersion = Math.max(1, derivedFromVersion + 1,
                                         Number(nextVersion || 0))
        specIdField.text = String(source.spec_id || source.specId || "")
        versionBox.value = minimumDerivedVersion
        setFeedback(Language.text("已载入历史版本；调整后只创建新版本，不改写原版本"), false)
        open()
        specNameField.forceActiveFocus()
    }

    function optionalText(value) {
        return value === undefined || value === null ? "" : String(value).trim()
    }

    function firstPresent(first, second, third, fourth) {
        const values = [first, second, third, fourth]
        for (let index = 0; index < values.length; ++index) {
            if (values[index] !== undefined && values[index] !== null)
                return values[index]
        }
        return undefined
    }

    function metadataText(value) {
        if (value === undefined || value === null || value === "")
            return "{}"
        const text = typeof value === "string"
                ? value : StructuredValue.stringify(value, true)
        return StructuredValue.prettyText(text)
    }

    function parsedMetadata() {
        const raw = String(metadataDraft || "").trim()
        if (raw === "")
            return ({})
        const parsed = StructuredValue.parseContainer(raw)
        if (!parsed.ok || Array.isArray(parsed.value))
            return null
        return parsed.value
    }

    function openMetadataEditor() {
        metadataEditorArea.text = String(metadataDraft || "{}")
        metadataEditorFeedback = ""
        metadataPopup.open()
        metadataEditorArea.forceActiveFocus()
    }

    function applyMetadataEditor() {
        const raw = metadataEditorArea.text.trim()
        if (raw === "") {
            metadataDraft = "{}"
            metadataEditorFeedback = ""
            metadataPopup.close()
            return true
        }
        const parsed = StructuredValue.parseContainer(raw)
        if (!parsed.ok || Array.isArray(parsed.value)) {
            metadataEditorFeedback = Language.text("扩展配置必须是合法的 JSON 对象")
            return false
        }
        metadataDraft = StructuredValue.stringify(parsed.value, true)
        metadataEditorFeedback = ""
        metadataPopup.close()
        return true
    }

    function appendMetric(source) {
        const input = source && typeof source === "object"
                ? source : ({})
        const recognized = {
            metricId: true, id: true, key: true,
            metricName: true, name: true, label: true,
            unit: true, target: true, nominal: true,
            lowerSpecLimit: true, lsl: true, lowerLimit: true, lower: true,
            upperSpecLimit: true, usl: true, upperLimit: true, upper: true
        }
        const extension = ({})
        const keys = Object.keys(input)
        for (let index = 0; index < keys.length; ++index) {
            const key = keys[index]
            if (recognized[key] !== true && key !== "__proto__"
                    && key !== "prototype" && key !== "constructor")
                extension[key] = input[key]
        }
        metricModel.append({
            metricId: optionalText(firstPresent(input.id, input.metricId,
                                                input.key)),
            metricName: optionalText(firstPresent(input.name, input.metricName,
                                                  input.label)),
            unit: optionalText(input.unit),
            target: optionalText(firstPresent(input.target, input.nominal)),
            lowerLimit: optionalText(firstPresent(input.lowerSpecLimit, input.lsl,
                                                  input.lowerLimit, input.lower)),
            upperLimit: optionalText(firstPresent(input.upperSpecLimit, input.usl,
                                                  input.upperLimit, input.upper)),
            extraJson: JSON.stringify(extension)
        })
    }

    function addMetric() {
        appendMetric({})
    }

    function removeMetric(index) {
        if (metricModel.count <= 1)
            return
        metricModel.remove(index)
    }

    function parseOptionalNumber(text) {
        const raw = String(text || "").trim()
        if (raw === "")
            return { present: false, valid: true, value: Number.NaN }
        const value = Number(raw)
        return { present: true, valid: isFinite(value), value: value }
    }

    function buildSpecification() {
        const specId = specIdField.text.trim()
        const name = specNameField.text.trim()
        const version = Number(versionBox.value)
        if (specId === "") {
            setFeedback(Language.text("请填写规格 ID"), true)
            return null
        }
        if (!/^[A-Za-z0-9._-]+$/.test(specId)) {
            setFeedback(Language.text("规格 ID 只能包含字母、数字、点、下划线和连字符"), true)
            return null
        }
        if (name === "") {
            setFeedback(Language.text("请填写规格名称"), true)
            return null
        }
        if (!isFinite(version) || version < 1 || Math.floor(version) !== version) {
            setFeedback(Language.text("规格版本必须为正整数"), true)
            return null
        }
        const metadata = parsedMetadata()
        if (metadata === null) {
            setFeedback(Language.text("扩展配置必须是合法的 JSON 对象"), true)
            return null
        }
        if (metricModel.count === 0) {
            setFeedback(Language.text("至少需要一个测量项"), true)
            return null
        }
        const metrics = []
        const seenIds = ({})
        for (var i = 0; i < metricModel.count; ++i) {
            const item = metricModel.get(i)
            const metricId = String(item.metricId || "").trim()
            const metricName = String(item.metricName || "").trim()
            if (metricId === "" || metricName === "") {
                setFeedback(Language.text("第") + " " + (i + 1) + " "
                            + Language.text("行测量项缺少 ID 或名称"), true)
                return null
            }
            const key = metricId.toLowerCase()
            if (seenIds[key] === true) {
                setFeedback(Language.text("测量项 ID 不能重复：") + metricId, true)
                return null
            }
            seenIds[key] = true
            const target = parseOptionalNumber(item.target)
            const lower = parseOptionalNumber(item.lowerLimit)
            const upper = parseOptionalNumber(item.upperLimit)
            if (!target.valid || !lower.valid || !upper.valid) {
                setFeedback(Language.text("测量项数值必须是有限数字：") + metricId, true)
                return null
            }
            if (lower.present && upper.present && lower.value >= upper.value) {
                setFeedback(Language.text("规格下限必须小于上限：") + metricId, true)
                return null
            }
            if (target.present && lower.present && target.value < lower.value) {
                setFeedback(Language.text("目标值不能低于规格下限：") + metricId, true)
                return null
            }
            if (target.present && upper.present && target.value > upper.value) {
                setFeedback(Language.text("目标值不能高于规格上限：") + metricId, true)
                return null
            }
            const metric = ({})
            const extensionParsed = StructuredValue.parseContainer(
                        item.extraJson || "{}")
            if (extensionParsed.ok && !Array.isArray(extensionParsed.value)) {
                const extensionKeys = Object.keys(extensionParsed.value)
                for (let keyIndex = 0; keyIndex < extensionKeys.length; ++keyIndex) {
                    const key = extensionKeys[keyIndex]
                    if (key !== "__proto__" && key !== "prototype"
                            && key !== "constructor")
                        metric[key] = extensionParsed.value[key]
                }
            }
            metric.id = metricId
            metric.name = metricName
            metric.unit = String(item.unit || "").trim()
            if (target.present)
                metric.target = target.value
            if (lower.present)
                metric.lowerSpecLimit = lower.value
            if (upper.present)
                metric.upperSpecLimit = upper.value
            metrics.push(metric)
        }
        return {
            specId: specId,
            version: version,
            name: name,
            productCode: productCodeField.text.trim(),
            recipeId: recipeIdField.text.trim(),
            recipeVersion: recipeVersionField.text.trim(),
            stationName: stationNameField.text.trim(),
            metrics: metrics,
            metadata: metadata
        }
    }

    function publishSpecification() {
        clearFeedback()
        if (publishing)
            return false
        if (!store || typeof store.registerQualitySpec !== "function") {
            setFeedback(Language.text("当前存储不支持质量规格发布"), true)
            return false
        }
        const spec = buildSpecification()
        if (!spec)
            return false
        pendingSpecId = spec.specId
        pendingVersion = spec.version
        publishing = true
        setFeedback(Language.text("正在发布规格") + " " + spec.specId
                    + " v" + spec.version, false)
        let accepted = false
        try {
            accepted = store.registerQualitySpec(spec)
        } catch (error) {
            accepted = false
        }
        if (!accepted && publishing
                && pendingSpecId === spec.specId
                && pendingVersion === spec.version) {
            publishing = false
            pendingSpecId = ""
            pendingVersion = 0
            setFeedback(store.lastError
                        ? String(store.lastError)
                        : Language.text("质量规格提交失败"), true)
            return false
        }
        return accepted
    }

    function clearFeedback() {
        feedbackText = ""
        feedbackIsError = false
    }

    function handleRegistered(ok, specId, version, error) {
        if (!publishing)
            return
        if (String(specId) !== pendingSpecId || Number(version) !== pendingVersion)
            return
        publishing = false
        pendingSpecId = ""
        pendingVersion = 0
        if (ok) {
            publishSucceeded = true
            setFeedback(Language.text("已发布")
                        + " " + String(specId) + " v" + String(version)
                        + "；" + Language.text("版本递增，可继续发布下一版本"), false)
            versionBox.value = Number(version) + 1
            specRegistered(String(specId), Number(version))
        } else {
            publishSucceeded = false
            setFeedback(error !== "" ? String(error)
                                     : Language.text("质量规格发布失败"), true)
        }
    }

    modal: true
    padding: 0
    width: Math.min(1020, (Overlay.overlay ? Overlay.overlay.width : 1280) - 40)
    height: Math.min(700, (Overlay.overlay ? Overlay.overlay.height : 820) - 40)
    anchors.centerIn: Overlay.overlay
    closePolicy: root.publishing ? Popup.NoAutoClose : Popup.CloseOnEscape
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
        function onQualitySpecRegistered(ok, specId, version, error) {
            root.handleRegistered(ok, specId, version, error || "")
        }
    }

    component FormField: ColumnLayout {
        id: fieldRoot

        property string labelText: ""
        property bool required: false

        default property alias contentData: fieldContent.data

        Layout.fillWidth: true
        Layout.preferredWidth: Theme.fieldMediumWidth
        spacing: 3

        Label {
            Layout.fillWidth: true
            text: fieldRoot.labelText + (fieldRoot.required ? " *" : "")
            color: Theme.textSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            font.weight: Font.Medium
            elide: Text.ElideRight
        }

        ColumnLayout {
            id: fieldContent
            Layout.fillWidth: true
            spacing: 0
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
                iconName: "outline"
                size: 34
                iconSize: 17
                Accessible.ignored: true
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.derivedVersion
                          ? Language.text("派生质量规格新版本")
                          : Language.text("质量规格与版本")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    visible: !root.narrowMetricRows
                    text: root.derivedVersion
                          ? Language.text("保留原规格与扩展配置；只创建新版本，不改写历史版本")
                          : Language.text("按产品、配方与工位发布不可变规格；已发布版本不可覆盖")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
            }

            FluentTag {
                text: root.derivedVersion
                      ? Language.text("新版本草稿")
                      : Language.text("不可变版本")
                tone: "accent"
            }
            FluentButton {
                objectName: "qualitySpecCloseButton"
                compact: true
                kind: "subtle"
                iconName: "close"
                available: !root.publishing
                ToolTip.text: Language.text("关闭")
                ToolTip.delay: 350
                onClicked: root.close()
            }
        }

        FluentInfoBar {
            Layout.fillWidth: true
            visible: root.feedbackText !== ""
            severity: root.feedbackIsError ? "error" : "info"
            title: root.feedbackIsError ? Language.text("校验或发布失败")
                                           : Language.text("规格状态")
            message: root.feedbackText
            closable: true
            onClosed: root.clearFeedback()
        }

        ScrollView {
            id: bodyScroll
            objectName: "qualitySpecBodyScroll"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical: FluentScrollBar { }

            ColumnLayout {
                width: bodyScroll.availableWidth
                height: Math.max(implicitHeight, bodyScroll.availableHeight)
                spacing: root.narrowMetricRows ? 6 : 10

        Rectangle {
            id: headerCard
            Layout.fillWidth: true
            implicitHeight: metadataColumn.implicitHeight
                            + (root.narrowMetricRows ? 16 : 22)
            radius: Theme.cardRadius
            color: Theme.panel
            border.width: 1
            border.color: Theme.border
            enabled: !root.publishing

            ColumnLayout {
                id: metadataColumn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: root.narrowMetricRows ? 8 : 11
                spacing: root.narrowMetricRows ? 6 : 8

                FluentPanelHeader {
                    title: Language.text("规格头信息")
                    meta: "specId + version"
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: width >= 760 ? 4 : 2
                    columnSpacing: 10
                    rowSpacing: root.narrowMetricRows ? 6 : 8

                    FormField {
                        labelText: Language.text("规格 ID")
                        required: true
                        Layout.preferredWidth: 210
                        FluentTextField {
                            id: specIdField
                            objectName: "qualitySpecIdField"
                            compact: true
                            Layout.fillWidth: true
                            readOnly: root.derivedVersion
                            placeholderText: "body.quality"
                        }
                    }
                    FormField {
                        labelText: Language.text("版本")
                        required: true
                        Layout.preferredWidth: 108
                        FluentSpinBox {
                            id: versionBox
                            objectName: "qualitySpecVersionField"
                            compact: true
                            Layout.fillWidth: true
                            from: root.derivedVersion
                                  ? root.minimumDerivedVersion : 1
                            to: 999999
                            value: 1
                        }
                    }
                    FormField {
                        labelText: Language.text("规格名称")
                        required: true
                        Layout.columnSpan: 2
                        FluentTextField {
                            id: specNameField
                            objectName: "qualitySpecNameField"
                            compact: true
                            Layout.fillWidth: true
                            placeholderText: Language.text("壳体质量规格")
                        }
                    }
                    FormField {
                        labelText: Language.text("产品料号")
                        FluentTextField {
                            objectName: "qualitySpecProductField"
                            id: productCodeField
                            compact: true
                            Layout.fillWidth: true
                        }
                    }
                    FormField {
                        labelText: Language.text("配方 ID")
                        FluentTextField {
                            objectName: "qualitySpecRecipeIdField"
                            id: recipeIdField
                            compact: true
                            Layout.fillWidth: true
                        }
                    }
                    FormField {
                        labelText: Language.text("配方版本")
                        FluentTextField {
                            objectName: "qualitySpecRecipeVersionField"
                            id: recipeVersionField
                            compact: true
                            Layout.fillWidth: true
                        }
                    }
                    FormField {
                        labelText: Language.text("工位")
                        FluentTextField {
                            objectName: "qualitySpecStationField"
                            id: stationNameField
                            compact: true
                            Layout.fillWidth: true
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Label {
                        text: Language.text("扩展配置 JSON")
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.Medium
                    }
                    Label {
                        Layout.fillWidth: true
                        text: root.metadataSummary
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        elide: Text.ElideRight
                    }
                    FluentButton {
                        objectName: "qualitySpecEditMetadataButton"
                        compact: true
                        kind: "subtle"
                        iconName: "edit"
                        label: Language.text("编辑扩展配置")
                        onClicked: root.openMetadataEditor()
                    }
                }
            }
        }

        Rectangle {
            id: metricsCard
            Layout.fillWidth: true
            Layout.fillHeight: !root.narrowMetricRows
            implicitHeight: metricsColumn.implicitHeight
                            + (root.narrowMetricRows ? 18 : 22)
            radius: Theme.cardRadius
            color: Theme.panel
            border.width: 1
            border.color: Theme.border
            enabled: !root.publishing

            ColumnLayout {
                id: metricsColumn
                anchors.fill: parent
                anchors.margins: root.narrowMetricRows ? 9 : 11
                spacing: root.narrowMetricRows ? 6 : 7

                FluentPanelHeader {
                    title: root.narrowMetricRows
                           ? Language.text("测量项")
                           : Language.text("测量项规格")
                    meta: root.narrowMetricRows
                          ? ""
                          : String(root.metricCount) + " " + Language.text("项")
                    FluentButton {
                        compact: true
                        iconName: "plus"
                        label: root.narrowMetricRows
                               ? Language.text("添加")
                               : Language.text("添加测量项")
                        onClicked: root.addMetric()
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    visible: !root.narrowMetricRows

                    Label {
                        Layout.preferredWidth: root.metricIdColumnWidth
                        text: Language.text("测量项 ID")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("显示名称")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.preferredWidth: root.metricUnitColumnWidth
                        text: Language.text("单位")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.preferredWidth: root.metricNumberColumnWidth
                        text: Language.text("目标值")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.preferredWidth: root.metricNumberColumnWidth
                        text: "LSL"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.preferredWidth: root.metricNumberColumnWidth
                        text: "USL"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        font.weight: Font.DemiBold
                    }
                    Item {
                        Layout.preferredWidth: 30
                        Layout.preferredHeight: 1
                    }
                }

                ListView {
                    id: metricList
                    objectName: "qualitySpecMetricList"
                    Layout.fillWidth: true
                    Layout.fillHeight: !root.narrowMetricRows
                    Layout.preferredHeight: root.narrowMetricRows
                                            ? contentHeight : -1
                    implicitHeight: root.narrowMetricRows ? contentHeight : 0
                    interactive: !root.narrowMetricRows
                    clip: true
                    spacing: root.narrowMetricRows ? 8 : 6
                    model: ListModel { id: metricModel }
                    ScrollBar.vertical: FluentScrollBar {
                        policy: root.narrowMetricRows
                                ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded
                    }

                    delegate: Item {
                        id: metricRow
                        required property int index
                        required property string metricId
                        required property string metricName
                        required property string unit
                        required property string target
                        required property string lowerLimit
                        required property string upperLimit

                        width: metricList.width - 7
                        height: root.narrowMetricRows
                                ? narrowMetricCard.implicitHeight
                                : denseMetricRow.implicitHeight

                        Rectangle {
                            id: narrowMetricCard
                            visible: root.narrowMetricRows
                            width: parent.width
                            implicitHeight: narrowMetricLayout.implicitHeight + 18
                            radius: Theme.controlRadius
                            color: Theme.surface
                            border.width: 1
                            border.color: Theme.border

                            ColumnLayout {
                                id: narrowMetricLayout
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 9
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    FluentTextField {
                                        Layout.preferredWidth: 104
                                        compact: true
                                        text: metricRow.metricId
                                        placeholderText: "diameter"
                                        onTextEdited: metricModel.setProperty(
                                                          metricRow.index, "metricId", text)
                                    }
                                    FluentTextField {
                                        Layout.fillWidth: true
                                        compact: true
                                        text: metricRow.metricName
                                        placeholderText: Language.text("外径")
                                        onTextEdited: metricModel.setProperty(
                                                          metricRow.index, "metricName", text)
                                    }
                                    FluentButton {
                                        Layout.preferredWidth: 30
                                        compact: true
                                        kind: "subtle"
                                        iconName: "close"
                                        ToolTip.text: Language.text("移除测量项")
                                        ToolTip.delay: 350
                                        available: root.metricCount > 1
                                        onClicked: root.removeMetric(metricRow.index)
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 7

                                    ColumnLayout {
                                        Layout.preferredWidth: 58
                                        spacing: 3
                                        Label {
                                            Layout.fillWidth: true
                                            text: Language.text("单位")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                        }
                                        FluentTextField {
                                            Layout.fillWidth: true
                                            compact: true
                                            text: metricRow.unit
                                            placeholderText: "mm"
                                            onTextEdited: metricModel.setProperty(
                                                              metricRow.index, "unit", text)
                                        }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3
                                        Label {
                                            Layout.fillWidth: true
                                            text: Language.text("目标值")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                        }
                                        FluentTextField {
                                            Layout.fillWidth: true
                                            compact: true
                                            text: metricRow.target
                                            placeholderText: "—"
                                            inputMethodHints: Qt.ImhFormattedNumbersOnly
                                            onTextEdited: metricModel.setProperty(
                                                              metricRow.index, "target", text)
                                        }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3
                                        Label {
                                            Layout.fillWidth: true
                                            text: "LSL"
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                        }
                                        FluentTextField {
                                            Layout.fillWidth: true
                                            compact: true
                                            text: metricRow.lowerLimit
                                            placeholderText: "—"
                                            inputMethodHints: Qt.ImhFormattedNumbersOnly
                                            onTextEdited: metricModel.setProperty(
                                                              metricRow.index, "lowerLimit", text)
                                        }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3
                                        Label {
                                            Layout.fillWidth: true
                                            text: "USL"
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                        }
                                        FluentTextField {
                                            Layout.fillWidth: true
                                            compact: true
                                            text: metricRow.upperLimit
                                            placeholderText: "—"
                                            inputMethodHints: Qt.ImhFormattedNumbersOnly
                                            onTextEdited: metricModel.setProperty(
                                                              metricRow.index, "upperLimit", text)
                                        }
                                    }
                                }
                            }
                        }

                        RowLayout {
                            id: denseMetricRow
                            visible: !root.narrowMetricRows
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            FluentTextField {
                                Layout.preferredWidth: root.metricIdColumnWidth
                                compact: true
                                text: metricRow.metricId
                                placeholderText: "diameter"
                                onTextEdited: metricModel.setProperty(
                                                  metricRow.index, "metricId", text)
                            }
                            FluentTextField {
                                Layout.fillWidth: true
                                Layout.minimumWidth: root.compactMetricColumns ? 110 : 0
                                compact: true
                                text: metricRow.metricName
                                placeholderText: Language.text("外径")
                                onTextEdited: metricModel.setProperty(
                                                  metricRow.index, "metricName", text)
                            }
                            FluentTextField {
                                Layout.preferredWidth: root.metricUnitColumnWidth
                                compact: true
                                text: metricRow.unit
                                placeholderText: "mm"
                                onTextEdited: metricModel.setProperty(
                                                  metricRow.index, "unit", text)
                            }
                            FluentTextField {
                                Layout.preferredWidth: root.metricNumberColumnWidth
                                compact: true
                                text: metricRow.target
                                placeholderText: "—"
                                inputMethodHints: Qt.ImhFormattedNumbersOnly
                                onTextEdited: metricModel.setProperty(
                                                  metricRow.index, "target", text)
                            }
                            FluentTextField {
                                Layout.preferredWidth: root.metricNumberColumnWidth
                                compact: true
                                text: metricRow.lowerLimit
                                placeholderText: "—"
                                inputMethodHints: Qt.ImhFormattedNumbersOnly
                                onTextEdited: metricModel.setProperty(
                                                  metricRow.index, "lowerLimit", text)
                            }
                            FluentTextField {
                                Layout.preferredWidth: root.metricNumberColumnWidth
                                compact: true
                                text: metricRow.upperLimit
                                placeholderText: "—"
                                inputMethodHints: Qt.ImhFormattedNumbersOnly
                                onTextEdited: metricModel.setProperty(
                                                  metricRow.index, "upperLimit", text)
                            }
                            FluentButton {
                                Layout.preferredWidth: 30
                                compact: true
                                kind: "subtle"
                                iconName: "close"
                                ToolTip.text: Language.text("移除测量项")
                                ToolTip.delay: 350
                                available: root.metricCount > 1
                                onClicked: root.removeMetric(metricRow.index)
                            }
                        }
                    }
                }

                Label {
                    Layout.fillWidth: true
                    text: Language.text("Cp/Cpk 至少需要 5 个样本；只填一侧规格时将按单侧 Cpk 计算。")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }
            }
        }
            }
        }

        FluentFormFooter {
            statusText: root.publishing
                        ? Language.text("正在发布规格...")
                        : root.publishSucceeded
                          ? Language.text("已发布，可继续编辑下一版本")
                          : root.feedbackIsError
                            ? Language.text("请修正后重试")
                            : Language.text("发布后该版本内容不可修改")
            statusTone: root.feedbackIsError ? "danger"
                        : root.publishing ? "warning"
                        : root.publishSucceeded ? "success" : "neutral"

            FluentButton {
                objectName: "qualitySpecResetButton"
                compact: true
                label: Language.text("重置")
                available: !root.publishing
                onClicked: root.resetForm({})
            }
            FluentButton {
                objectName: "qualitySpecCancelButton"
                compact: true
                label: Language.text("取消")
                available: !root.publishing
                onClicked: root.close()
            }
            FluentButton {
                objectName: "qualitySpecPublishButton"
                compact: true
                kind: "primary"
                iconName: "check"
                label: root.publishing ? Language.text("发布中")
                                       : Language.text("发布规格")
                available: !root.publishing
                onClicked: root.publishSpecification()
            }
        }
    }

    Popup {
        id: metadataPopup
        objectName: "qualitySpecMetadataDialog"

        modal: true
        padding: 0
        width: Math.min(620, (Overlay.overlay ? Overlay.overlay.width : 1280) - 32)
        height: Math.min(430, (Overlay.overlay ? Overlay.overlay.height : 820) - 36)
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }

        FluentElevation {
            level: "overlay"
            target: metadataPopup
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "edit"
                    size: 34
                    iconSize: 17
                    Accessible.ignored: true
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("编辑扩展配置 JSON")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("保留任意对象、数组和未知键；保存配置不会发布规格")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }
                }
                FluentButton {
                    objectName: "qualitySpecMetadataCloseButton"
                    compact: true
                    kind: "subtle"
                    iconName: "close"
                    ToolTip.text: Language.text("关闭")
                    ToolTip.delay: 350
                    onClicked: metadataPopup.close()
                }
            }

            FluentInfoBar {
                Layout.fillWidth: true
                visible: root.metadataEditorFeedback !== ""
                severity: "error"
                title: Language.text("扩展配置无效")
                message: root.metadataEditorFeedback
                closable: true
                onClosed: root.metadataEditorFeedback = ""
            }

            ScrollView {
                id: metadataScroll
                objectName: "qualitySpecMetadataScroll"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                ScrollBar.vertical: FluentScrollBar { }

                FluentTextArea {
                    id: metadataEditorArea
                    objectName: "qualitySpecMetadataField"
                    width: Math.max(0, metadataScroll.availableWidth)
                    implicitHeight: contentHeight + topPadding + bottomPadding
                    accessibleLabel: Language.text("质量规格扩展配置 JSON")
                    placeholderText: "{}"
                    invalid: root.metadataEditorFeedback !== ""
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: Language.text("保存后仍需在主窗口点击“发布规格”")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }
                FluentButton {
                    objectName: "qualitySpecMetadataCancelButton"
                    compact: true
                    label: Language.text("取消")
                    onClicked: metadataPopup.close()
                }
                FluentButton {
                    objectName: "qualitySpecMetadataApplyButton"
                    compact: true
                    kind: "primary"
                    iconName: "check"
                    label: Language.text("应用配置")
                    onClicked: root.applyMetadataEditor()
                }
            }
        }
    }
}
