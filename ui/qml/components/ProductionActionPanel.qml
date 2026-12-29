pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme

// 生产记录上下文面板：工件的身份/返修/MES 入队、投递回执、附件与模板检查。
Rectangle {
    id: root

    property var store: null
    property string dataset: ""
    property var record: null
    property string message: ""
    property bool messageIsError: false
    property bool reworkArmed: false

    readonly property bool isWorkpiece: dataset === "workpieces"
    readonly property bool isAttachment: dataset === "attachments"
    readonly property bool isTemplate: dataset === "recordTemplates"
    readonly property bool isOutputTarget: dataset === "outputTargets"
    readonly property bool isDelivery: dataset === "outputDeliveries"
                                             || dataset === "mesDeliveries"
    readonly property string recordId: record
                                      ? String(record.record_id || record.run_id || "") : ""
    readonly property string deliveryId: record
                                        ? String(record.delivery_id || "") : ""
    readonly property string statusValue: record ? String(record.status || "") : ""
    readonly property string verdictValue: record ? String(record.verdict || "") : ""
    readonly property bool attachmentMissing: !!(record && record.missing === true)
    readonly property bool targetEnabled: !!(record && record.enabled === true)
    readonly property bool deliveryAcknowledged: statusValue === "acknowledged"
    readonly property bool deliveryFailed: statusValue === "failed"
    readonly property var dynamicFields: record ? objectValue(record.dynamic_fields) : ({})
    readonly property var dynamicKeys: Object.keys(dynamicFields)
    readonly property var templateFields: {
        if (!record)
            return []
        const schema = objectValue(record.schema)
        return schema && schema.fields && schema.fields.length !== undefined
                ? schema.fields : []
    }

    signal openDatasetRequested(string targetDataset, var options, string label)
    signal imageRequested(string path)
    signal revealRequested(string path)
    signal editOutputTargetRequested(var record)
    signal changed()

    function objectValue(value) {
        if (value === undefined || value === null || value === "")
            return ({})
        if (typeof value === "object")
            return value
        try {
            const parsed = JSON.parse(String(value))
            return parsed && typeof parsed === "object" ? parsed : ({})
        } catch (error) {
            return ({})
        }
    }

    function prettyJson(value) {
        if (value === undefined || value === null || value === "")
            return "{}"
        try {
            const parsed = typeof value === "string" ? JSON.parse(value) : value
            return JSON.stringify(parsed, null, 2)
        } catch (error) {
            return String(value)
        }
    }

    function parseReceipt() {
        const text = receiptField.text.trim()
        if (text === "")
            return ({})
        try {
            const parsed = JSON.parse(text)
            if (!parsed || typeof parsed !== "object" || Array.isArray(parsed))
                return null
            return parsed
        } catch (error) {
            return null
        }
    }

    function formatBytes(value) {
        const bytes = Number(value)
        if (!isFinite(bytes) || bytes < 0)
            return "—"
        if (bytes < 1024)
            return String(Math.round(bytes)) + " B"
        if (bytes < 1024 * 1024)
            return (bytes / 1024).toFixed(1) + " KB"
        return (bytes / (1024 * 1024)).toFixed(1) + " MB"
    }

    function toneForVerdict(value) {
        const normalized = String(value || "").toUpperCase()
        if (normalized === "OK")
            return "success"
        if (normalized === "NG")
            return "danger"
        if (normalized === "ACKNOWLEDGED")
            return "success"
        if (normalized === "FAILED")
            return "danger"
        if (normalized === "PENDING")
            return "warning"
        return "neutral"
    }

    function dynamicValue(key) {
        const value = dynamicFields[key]
        return value === undefined || value === null ? "" : String(value)
    }

    function resetForRecord() {
        reworkArmed = false
        message = ""
        messageIsError = false
        if (isWorkpiece) {
            serialField.text = record ? String(record.serial_number || "") : ""
            batchField.text = record ? String(record.batch_number || "") : ""
            serialField.cursorPosition = 0
            batchField.cursorPosition = 0
            mesTargetField.text = "mes"
            mesTargetField.cursorPosition = 0
        }
        if (isDelivery) {
            receiptField.text = record ? prettyJson(record.receipt) : "{}"
            errorField.text = record ? String(record.last_error || "") : ""
            receiptField.cursorPosition = 0
            errorField.cursorPosition = 0
        }
    }

    function report(text, error) {
        message = text
        messageIsError = error === true
    }

    function saveIdentity() {
        if (!store || recordId === "")
            return
        if (typeof store.setWorkpieceIdentity !== "function") {
            report(Language.text("当前存储不支持修改工件身份"), true)
            return
        }
        store.setWorkpieceIdentity(recordId, serialField.text.trim(),
                                   batchField.text.trim())
        report(Language.text("工件身份已提交保存"), false)
        changed()
    }

    function createRework() {
        if (!store || recordId === "")
            return
        if (typeof store.createRework !== "function") {
            report(Language.text("当前存储不支持创建返修"), true)
            return
        }
        const newRecordId = store.createRework(recordId, ({}))
        reworkArmed = false
        report(Language.text("已创建返修记录") + " " + String(newRecordId || ""), false)
        changed()
    }

    function queueMes() {
        if (!store || recordId === "")
            return
        const target = mesTargetField.text.trim()
        if (target === "") {
            report(Language.text("请填写 MES 目标"), true)
            return
        }
        if (typeof store.queueMesDelivery !== "function") {
            report(Language.text("当前存储不支持 MES 投递"), true)
            return
        }
        const payload = objectValue(record ? record.payload : ({}))
        store.queueMesDelivery(recordId, target, payload)
        report(Language.text("已加入 MES 投递队列"), false)
        changed()
    }

    function recordDeliverySuccess() {
        const receipt = parseReceipt()
        if (receipt === null) {
            report(Language.text("回执必须是合法的 JSON 对象"), true)
            return
        }
        if (!store || deliveryId === "") {
            report(Language.text("当前没有可回执的投递记录"), true)
            return
        }
        if (dataset === "mesDeliveries"
                && typeof store.recordMesDeliveryAttempt === "function") {
            store.recordMesDeliveryAttempt(deliveryId, true, receipt, "", 30)
        } else if (typeof store.recordOutputDeliveryAttempt === "function") {
            store.recordOutputDeliveryAttempt(deliveryId, true, receipt, "", 30)
        } else {
            report(Language.text("当前存储不支持记录投递回执"), true)
            return
        }
        report(Language.text("已记录成功回执"), false)
        changed()
    }

    function recordDeliveryFailure() {
        const errorText = errorField.text.trim()
        if (errorText === "") {
            report(Language.text("请填写投递失败原因"), true)
            return
        }
        const receipt = parseReceipt()
        if (receipt === null) {
            report(Language.text("回执必须是合法的 JSON 对象"), true)
            return
        }
        if (!store || deliveryId === "") {
            report(Language.text("当前没有可回执的投递记录"), true)
            return
        }
        if (dataset === "mesDeliveries"
                && typeof store.recordMesDeliveryAttempt === "function") {
            store.recordMesDeliveryAttempt(deliveryId, false, receipt, errorText, 30)
        } else if (typeof store.recordOutputDeliveryAttempt === "function") {
            store.recordOutputDeliveryAttempt(deliveryId, false, receipt, errorText, 30)
        } else {
            report(Language.text("当前存储不支持记录投递回执"), true)
            return
        }
        report(Language.text("已记录失败并安排重试"), false)
        changed()
    }

    function requeueDelivery() {
        if (!store || deliveryId === "") {
            report(Language.text("当前没有可补传的投递记录"), true)
            return
        }
        if (dataset === "mesDeliveries"
                && typeof store.requeueMesDelivery === "function") {
            store.requeueMesDelivery(deliveryId)
        } else if (typeof store.requeueOutputDelivery === "function") {
            store.requeueOutputDelivery(deliveryId)
        } else {
            report(Language.text("当前存储不支持重新入队"), true)
            return
        }
        report(Language.text("投递记录已重新入队"), false)
        changed()
    }

    function pruneAttachments() {
        if (!store || typeof store.pruneAttachmentArchive !== "function") {
            report(Language.text("当前存储不支持附件清理"), true)
            return
        }
        store.pruneAttachmentArchive()
        report(Language.text("已触发过期附件清理"), false)
        changed()
    }

    onDatasetChanged: resetForRecord()
    onRecordChanged: resetForRecord()

    Layout.preferredWidth: 308
    Layout.fillHeight: true
    radius: Theme.cardRadius
    color: Theme.panel
    border.width: 1
    border.color: Theme.border

    component DetailLine: RowLayout {
        id: detailLine

        property string labelText: ""
        property string valueText: ""
        property bool mono: true
        property int wrapMode: Text.WrapAnywhere

        Layout.fillWidth: true
        spacing: 8

        Label {
            Layout.preferredWidth: 68
            Layout.alignment: Qt.AlignTop
            text: detailLine.labelText
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            topPadding: 1
        }
        Label {
            Layout.fillWidth: true
            text: detailLine.valueText !== "" ? detailLine.valueText : "—"
            color: Theme.textSecondary
            font.family: detailLine.mono ? Theme.fontFamilyMono : Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            wrapMode: detailLine.wrapMode
        }
    }

    component PanelButton: FluentButton {
        compact: true
        Layout.fillWidth: true
    }

    component FieldLabel: Label {
        color: Theme.textSecondary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontCaption
        font.weight: Font.Medium
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 8

        FluentPanelHeader {
            title: root.isWorkpiece ? Language.text("工件操作")
                   : root.isAttachment ? Language.text("附件信息")
                   : root.isTemplate ? Language.text("模板定义")
                   : root.isOutputTarget ? Language.text("输出目标")
                   : Language.text("投递操作")
            meta: root.isWorkpiece ? root.recordId
                  : root.isAttachment ? String(root.record ? root.record.attachment_id || "" : "")
                  : root.isTemplate ? (root.record
                                       ? String(root.record.template_id || "") + " v"
                                         + String(root.record.version || "") : "")
                  : root.isOutputTarget ? String(root.record
                                                 ? root.record.output_id || "" : "")
                  : root.deliveryId
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.border
        }

        ScrollView {
            id: panelScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical: FluentScrollBar { }

            ColumnLayout {
                width: Math.max(0, panelScroll.availableWidth - 6)
                spacing: 10

                FluentDetailSection {
                    title: Language.text("记录概览")
                    contentSpacing: 5

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        FluentTag {
                            visible: root.record && (root.verdictValue !== ""
                                                     || root.statusValue !== "")
                            text: root.verdictValue !== "" ? root.verdictValue
                                                           : root.statusValue
                            tone: root.toneForVerdict(root.verdictValue !== ""
                                                      ? root.verdictValue
                                                      : root.statusValue)
                        }
                        FluentTag {
                            visible: root.isWorkpiece && root.record
                                     && String(root.record.mode || "") !== ""
                            text: root.record ? String(root.record.mode || "") : ""
                            tone: "accent"
                            mono: true
                        }
                        FluentTag {
                            visible: root.isAttachment && root.attachmentMissing
                            text: Language.text("归档文件缺失")
                            tone: "danger"
                        }
                        FluentTag {
                            visible: root.isTemplate && root.record && root.record.built_in === true
                            text: Language.text("内置")
                            tone: "accent"
                        }
                        FluentTag {
                            visible: root.isOutputTarget
                            text: root.targetEnabled ? Language.text("已启用")
                                                     : Language.text("已停用")
                            tone: root.targetEnabled ? "success" : "neutral"
                        }
                        Item { Layout.fillWidth: true }
                    }

                    DetailLine {
                        visible: root.isWorkpiece || root.isDelivery
                        labelText: Language.text("记录")
                        valueText: root.isDelivery
                                   ? String(root.record ? root.record.record_id || "" : "")
                                   : root.recordId
                    }
                    DetailLine {
                        visible: root.isWorkpiece
                        labelText: Language.text("批次")
                        valueText: root.record
                                   ? String(root.record.batch_number || "") : ""
                    }
                    DetailLine {
                        visible: root.isWorkpiece
                        labelText: Language.text("周期")
                        valueText: root.record && root.record.cycle_ms !== null
                                   && root.record.cycle_ms !== undefined
                                   ? String(root.record.cycle_ms) + " ms" : "—"
                    }
                    DetailLine {
                        visible: root.isDelivery
                        labelText: Language.text("目标")
                        valueText: root.record
                                   ? String(root.record.target_name || "")
                                     + " · " + String(root.record.adapter || "") : ""
                    }
                    DetailLine {
                        visible: root.isDelivery
                        labelText: Language.text("尝试次数")
                        valueText: root.record ? String(root.record.attempts || 0) : ""
                    }
                    DetailLine {
                        visible: root.isAttachment
                        labelText: Language.text("来源记录")
                        valueText: root.record
                                   ? String(root.record.record_id || "") : ""
                    }
                    DetailLine {
                        visible: root.isAttachment
                        labelText: Language.text("大小")
                        valueText: root.record
                                   ? root.formatBytes(root.record.byte_size) : ""
                    }
                    DetailLine {
                        visible: root.isAttachment
                        labelText: "SHA256"
                        valueText: root.record
                                   ? String(root.record.sha256 || "") : ""
                    }
                    DetailLine {
                        visible: root.isTemplate
                        labelText: Language.text("名称")
                        valueText: root.record ? String(root.record.name || "") : ""
                        mono: false
                    }
                    DetailLine {
                        visible: root.isTemplate
                        labelText: Language.text("校验和")
                        valueText: root.record
                                   ? String(root.record.checksum || "") : ""
                    }
                    DetailLine {
                        visible: root.isOutputTarget
                        labelText: Language.text("适配器")
                        valueText: root.record
                                   ? String(root.record.adapter || "") : ""
                    }
                    DetailLine {
                        visible: root.isDelivery && String(root.record
                                                           ? root.record.last_error || "" : "")
                                 !== ""
                        labelText: Language.text("最近错误")
                        valueText: root.record
                                   ? String(root.record.last_error || "") : ""
                        mono: false
                        wrapMode: Text.Wrap
                    }
                }

                FluentDetailSection {
                    visible: root.isWorkpiece && root.record
                    title: Language.text("工件身份")
                    contentSpacing: 7

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            FieldLabel { text: Language.text("序列号") }
                            FluentTextField {
                                id: serialField
                                objectName: "productionSerialField"
                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                accessibleLabel: Language.text("序列号")
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            FieldLabel { text: Language.text("批次号") }
                            FluentTextField {
                                id: batchField
                                objectName: "productionBatchField"
                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                accessibleLabel: Language.text("批次号")
                            }
                        }
                    }

                    PanelButton {
                        iconName: "save"
                        label: Language.text("保存身份")
                        kind: "primary"
                        available: root.store && root.recordId !== ""
                        onClicked: root.saveIdentity()
                    }
                }

                FluentDetailSection {
                    visible: root.isWorkpiece && root.record
                    title: Language.text("流转与返修")
                    contentSpacing: 7

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        PanelButton {
                            iconName: "image"
                            label: Language.text("查看附件")
                            onClicked: root.openDatasetRequested(
                                           "attachments", { "recordId": root.recordId },
                                           "record_id: " + root.recordId)
                        }
                        PanelButton {
                            iconName: "history"
                            label: Language.text("流转历史")
                            onClicked: root.openDatasetRequested(
                                           "workpieceHistory", { "recordId": root.recordId },
                                           "record_id: " + root.recordId)
                        }
                    }

                    PanelButton {
                        visible: !root.reworkArmed
                        iconName: "copy"
                        label: Language.text("创建返修")
                        onClicked: root.reworkArmed = true
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        visible: root.reworkArmed
                        implicitHeight: reworkConfirm.implicitHeight + 18
                        radius: Theme.controlRadius
                        color: Theme.warningSoft
                        border.width: 1
                        border.color: Theme.warning

                        ColumnLayout {
                            id: reworkConfirm
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 9
                            spacing: 7

                            Label {
                                Layout.fillWidth: true
                                text: Language.text("将按原记录参数创建新的返修工件，是否继续？")
                                color: Theme.warning
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.Wrap
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 7

                                PanelButton {
                                    label: Language.text("确认返修")
                                    kind: "danger"
                                    onClicked: root.createRework()
                                }
                                PanelButton {
                                    label: Language.text("取消")
                                    kind: "subtle"
                                    onClicked: root.reworkArmed = false
                                }
                            }
                        }
                    }
                }

                FluentDetailSection {
                    visible: root.isWorkpiece && root.record
                    title: Language.text("MES 投递")
                    contentSpacing: 7

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 7

                        FluentTextField {
                            id: mesTargetField
                            objectName: "productionMesTargetField"
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            placeholderText: Language.text("MES 目标")
                            accessibleLabel: Language.text("MES 目标")
                        }
                        FluentButton {
                            compact: true
                            iconName: "export"
                            label: Language.text("入队")
                            kind: "primary"
                            available: root.store && root.recordId !== ""
                            onClicked: root.queueMes()
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("目标不存在时自动创建 MES 输出目标；重复入队会复用同一投递。")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }
                }

                FluentDetailSection {
                    visible: root.isWorkpiece && root.record
                    title: Language.text("扩展字段")
                    tagText: String(root.dynamicKeys.length)
                    contentSpacing: 5

                    Repeater {
                        model: root.dynamicKeys

                        DetailLine {
                            required property string modelData
                            labelText: modelData
                            valueText: root.dynamicValue(modelData)
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        visible: root.dynamicKeys.length === 0
                        text: Language.text("该记录没有扩展字段")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                    }
                }

                FluentDetailSection {
                    visible: root.isDelivery && root.record
                    title: Language.text("回执与重试")
                    contentSpacing: 7

                    FieldLabel { text: Language.text("回执 JSON") }
                    FluentTextArea {
                        id: receiptField
                        objectName: "productionReceiptField"
                        Layout.fillWidth: true
                        Layout.preferredHeight: 88
                        accessibleLabel: Language.text("回执 JSON")
                        placeholderText: "{}"
                    }

                    FieldLabel { text: Language.text("失败原因") }
                    FluentTextArea {
                        id: errorField
                        objectName: "productionErrorField"
                        Layout.fillWidth: true
                        Layout.preferredHeight: 64
                        accessibleLabel: Language.text("失败原因")
                        placeholderText: Language.text("记录外部系统返回的错误")
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 7

                        PanelButton {
                            iconName: "check"
                            label: Language.text("回执成功")
                            kind: "primary"
                            available: root.store && root.deliveryId !== ""
                                       && !root.deliveryAcknowledged
                            onClicked: root.recordDeliverySuccess()
                        }
                        PanelButton {
                            iconName: "warning"
                            label: Language.text("记录失败")
                            kind: "danger"
                            available: root.store && root.deliveryId !== ""
                                       && !root.deliveryAcknowledged
                            onClicked: root.recordDeliveryFailure()
                        }
                    }
                    PanelButton {
                        iconName: "refresh"
                        label: Language.text("重新入队")
                        available: root.store && root.deliveryId !== ""
                                   && (root.deliveryFailed || !root.deliveryAcknowledged)
                        onClicked: root.requeueDelivery()
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("成功回执会确认投递；失败记录将在 30 秒后进入重试队列。")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }
                }

                FluentDetailSection {
                    visible: root.isAttachment && root.record
                    title: Language.text("归档文件")
                    contentSpacing: 7

                    DetailLine {
                        labelText: Language.text("归档路径")
                        valueText: root.record
                                   ? String(root.record.path || "") : ""
                    }
                    DetailLine {
                        labelText: Language.text("原始路径")
                        valueText: root.record
                                   ? String(root.record.original_path || "") : ""
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 7

                        PanelButton {
                            iconName: "image"
                            label: Language.text("查看图像")
                            available: root.record && !root.attachmentMissing
                                       && String(root.record.path || "") !== ""
                            onClicked: root.imageRequested(String(root.record.path || ""))
                        }
                        PanelButton {
                            iconName: "folder"
                            label: Language.text("目录")
                            available: root.record
                                       && String(root.record.path || "") !== ""
                            onClicked: root.revealRequested(String(root.record.path || ""))
                        }
                    }
                    PanelButton {
                        iconName: "clear"
                        label: Language.text("清理过期附件")
                        kind: "danger"
                        available: root.store
                        onClicked: root.pruneAttachments()
                    }
                    PanelButton {
                        iconName: "history"
                        label: Language.text("查看来源记录")
                        available: root.record && String(root.record.record_id || "") !== ""
                        onClicked: root.openDatasetRequested(
                                       "workpieces",
                                       { "recordId": String(root.record.record_id || "") },
                                       "record_id: " + String(root.record.record_id || ""))
                    }
                }

                FluentDetailSection {
                    visible: root.isTemplate && root.record
                    title: Language.text("字段定义")
                    tagText: String(root.templateFields.length)
                    contentSpacing: 6

                    Label {
                        Layout.fillWidth: true
                        visible: root.record
                                 && String(root.record.schema
                                           ? root.record.schema.description || "" : "") !== ""
                        text: root.record && root.record.schema
                              ? String(root.record.schema.description || "") : ""
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }

                    Repeater {
                        model: root.templateFields

                        Rectangle {
                            id: fieldRow
                            required property var modelData

                            Layout.fillWidth: true
                            implicitHeight: fieldColumn.implicitHeight + 14
                            radius: Theme.controlRadius
                            color: Theme.surface
                            border.width: 1
                            border.color: Theme.border

                            ColumnLayout {
                                id: fieldColumn
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 7
                                spacing: 3

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Label {
                                        Layout.fillWidth: true
                                        text: String(fieldRow.modelData.name || "")
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                    }
                                    FluentTag {
                                        text: String(fieldRow.modelData.type || "string")
                                        tone: "accent"
                                        mono: true
                                    }
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: {
                                        const flags = []
                                        if (fieldRow.modelData.required === true)
                                            flags.push(Language.text("必填"))
                                        if (fieldRow.modelData.sensitive === true)
                                            flags.push(Language.text("敏感"))
                                        if (fieldRow.modelData.queryable === false)
                                            flags.push(Language.text("不可查询"))
                                        const standard = String(fieldRow.modelData.standard || "")
                                        if (standard !== "")
                                            flags.push("standard=" + standard)
                                        const unit = String(fieldRow.modelData.unit || "")
                                        if (unit !== "")
                                            flags.push(unit)
                                        return flags.join(" · ")
                                    }
                                    visible: text !== ""
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontMicro
                                    wrapMode: Text.Wrap
                                }
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: root.templateFields.length === 0
                        text: Language.text("该模板没有定义扩展字段")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                    }
                }

                FluentDetailSection {
                    visible: root.isOutputTarget && root.record
                    title: Language.text("目标配置")
                    contentSpacing: 7

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: configLabel.implicitHeight + 16
                        radius: Theme.controlRadius
                        color: Theme.surfaceSunken
                        border.width: 1
                        border.color: Theme.border

                        Label {
                            id: configLabel
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 8
                            text: root.record
                                  ? root.prettyJson(root.record.configuration) : "{}"
                            color: Theme.textSecondary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            wrapMode: Text.WrapAnywhere
                        }
                    }

                    PanelButton {
                        iconName: "edit"
                        label: Language.text("编辑输出目标")
                        available: root.store && root.record
                        onClicked: root.editOutputTargetRequested(root.record)
                    }
                    PanelButton {
                        iconName: "export"
                        label: Language.text("查看投递记录")
                        available: root.record
                                   && String(root.record.output_id || "") !== ""
                        onClicked: root.openDatasetRequested(
                                       "outputDeliveries",
                                       { "outputId": String(root.record.output_id || "") },
                                       "output_id: " + String(root.record.output_id || ""))
                    }
                }

                FluentDetailSection {
                    visible: root.isDelivery && root.record
                    title: Language.text("投递载荷")
                    contentSpacing: 5

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: payloadLabel.implicitHeight + 16
                        radius: Theme.controlRadius
                        color: Theme.surfaceSunken
                        border.width: 1
                        border.color: Theme.border

                        Label {
                            id: payloadLabel
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 8
                            text: root.record ? root.prettyJson(root.record.payload) : "{}"
                            color: Theme.textSecondary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            wrapMode: Text.WrapAnywhere
                        }
                    }
                    PanelButton {
                        iconName: "history"
                        label: Language.text("查看来源记录")
                        available: root.record && String(root.record.record_id || "") !== ""
                        onClicked: root.openDatasetRequested(
                                       "workpieces",
                                       { "recordId": String(root.record.record_id || "") },
                                       "record_id: " + String(root.record.record_id || ""))
                    }
                }

                Item { Layout.preferredHeight: 4 }
            }
        }

        Label {
            Layout.fillWidth: true
            visible: root.message !== ""
            text: root.message
            color: root.messageIsError ? Theme.danger : Theme.success
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            wrapMode: Text.WrapAnywhere
        }
    }
}
