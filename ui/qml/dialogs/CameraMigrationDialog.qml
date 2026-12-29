pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"

Popup {
    id: root

    property var plan: ({})
    property string recipeName: ""
    property var appliedRows: []
    property var skippedRows: []

    readonly property int appliedCount: appliedRows.length
    readonly property int skippedCount: skippedRows.length
    readonly property bool hasParameters: {
        if (!plan || typeof plan !== "object" || !plan.parameters)
            return false
        return Object.keys(plan.parameters).length > 0
    }
    readonly property string displayRecipeName:
        recipeName !== "" ? recipeName : Language.text("当前预设")
    readonly property string summaryText: {
        if (appliedCount > 0 && skippedCount > 0)
            return appliedCount + " " + Language.text("项已迁移") + " · "
                    + skippedCount + " " + Language.text("项已跳过")
        if (appliedCount > 0)
            return appliedCount + " " + Language.text("项已迁移")
        if (skippedCount > 0)
            return skippedCount + " " + Language.text("项已跳过")
        return Language.text("没有语义迁移变化")
    }
    readonly property real overlayWidth:
        Overlay.overlay ? Overlay.overlay.width : 1280
    readonly property real overlayHeight:
        Overlay.overlay ? Overlay.overlay.height : 820
    readonly property real estimatedHeight:
        196
        + (appliedCount > 0 ? 32 + appliedCount * 78 : 0)
        + (skippedCount > 0 ? 32 + skippedCount * 78 : 0)

    signal applyRequested()

    function arrayLikeRows(value) {
        var rows = []
        if (!value || typeof value !== "object")
            return rows
        var length = Number(value.length || 0)
        for (var i = 0; i < length; ++i)
            rows.push(value[i])
        return rows
    }

    function loadPlan(values, name) {
        plan = values && typeof values === "object" ? values : ({})
        recipeName = String(name || "")
        appliedRows = arrayLikeRows(plan.applied)
        skippedRows = arrayLikeRows(plan.skipped)
    }

    function openWith(values, name) {
        loadPlan(values, name)
        if (!visible)
            open()
    }

    function formatValue(value) {
        if (value === undefined)
            return ""
        if (value === null)
            return "null"
        if (typeof value === "string")
            return value
        if (typeof value === "number" || typeof value === "boolean")
            return String(value)
        try {
            return JSON.stringify(value)
        } catch (error) {
            return String(value)
        }
    }

    function rulePath(row) {
        if (!row || typeof row !== "object")
            return ""
        const from = String(row.from || "")
        const to = String(row.to || from)
        return from === to ? from : from + " → " + to
    }

    function valueChangeText(row) {
        if (!row || typeof row !== "object")
            return ""
        const before = formatValue(row.fromValue)
        const after = formatValue(row.toValue)
        if (row.renamed === true && before === after)
            return Language.text("值保持不变")
        if (before === "" && after === "")
            return ""
        return before + " → " + after
    }

    function transformText(row) {
        if (!row || typeof row !== "object")
            return ""
        const parts = []
        if (row.renamed === true)
            parts.push(Language.text("字段改名"))
        if (row.mapped === true)
            parts.push(Language.text("值映射"))
        const hasScale = row.scale !== undefined && row.scale !== null
        const hasOffset = row.offset !== undefined && row.offset !== null
        const scale = hasScale ? Number(row.scale) : 1
        const offset = hasOffset ? Number(row.offset) : 0
        if ((hasScale && scale !== 1) || (hasOffset && offset !== 0)) {
            let expression = ""
            if (scale !== 1)
                expression = "×" + String(scale)
            if (offset > 0)
                expression += (expression !== "" ? " " : "") + "+ " + String(offset)
            else if (offset < 0)
                expression += (expression !== "" ? " " : "") + "− "
                        + String(Math.abs(offset))
            parts.push(Language.text("按规则换算") + " · " + expression)
        }
        if (row.clamp === true)
            parts.push(Language.text("超出范围时收敛到目标边界"))
        if (parts.length === 0)
            parts.push(Language.text("值保持不变"))
        return parts.join(" · ")
    }

    function skipMessage(row) {
        const item = row && typeof row === "object" ? row : ({})
        switch (String(item.code || "")) {
        case "missing-target":
            return Language.text("目标字段未在当前 schema 中声明")
        case "target-present":
            return Language.text("目标字段已存在，保留现有值")
        case "unmapped-value":
            return Language.text("当前值没有匹配的映射规则")
        case "invalid-result":
            return Language.text("转换结果不符合目标字段约束")
        case "out-of-range":
            return Language.text("转换结果超出目标字段范围")
        case "readonly-target":
            return Language.text("目标字段为只读，不能迁移写入")
        default:
            return String(item.message || Language.text("迁移规则无法应用"))
        }
    }

    function skippedValueText(row) {
        if (!row || typeof row !== "object" || row.value === undefined)
            return ""
        return Language.text("当前值") + " · " + formatValue(row.value)
    }

    objectName: "cameraMigrationDialog"
    anchors.centerIn: Overlay.overlay
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    padding: 0
    width: Math.min(680, overlayWidth - 24)
    height: Math.min(overlayHeight - 24, Math.max(300, estimatedHeight))

    onClosed: {
        plan = ({})
        recipeName = ""
        appliedRows = []
        skippedRows = []
    }

    background: Rectangle {
        radius: Theme.dialogRadius
        color: Theme.surfaceRaised
        border.width: 1
        border.color: Theme.borderStrong
    }

    contentItem: ColumnLayout {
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
                    iconName: "refresh"
                    tone: "accent"
                    size: 34
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("迁移相机参数预设")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("只写入当前参数草稿，不修改原预设文件")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideRight
                    }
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

        ScrollView {
            id: migrationScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            ScrollBar.vertical: FluentScrollBar { }

            ColumnLayout {
                width: Math.max(0, migrationScroll.availableWidth - 20)
                x: 10
                spacing: 10

                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: 14
                    Layout.preferredHeight: introColumn.implicitHeight + 18
                    radius: Theme.controlRadius
                    color: Theme.surface
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        id: introColumn
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 9
                        spacing: 3

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("原预设") + " · "
                                  + root.displayRecipeName
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("未声明扩展参数会原样保留；请确认后将结果写入当前草稿")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            wrapMode: Text.Wrap
                        }
                    }
                }

                Label {
                    Layout.fillWidth: true
                    visible: root.appliedCount > 0
                    text: Language.text("将执行") + " · "
                          + String(root.appliedCount)
                    color: Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    font.weight: Font.DemiBold
                }

                Repeater {
                    model: root.appliedRows

                    delegate: Rectangle {
                        id: appliedRow
                        required property var modelData
                        required property int index

                        Layout.fillWidth: true
                        Layout.preferredHeight: appliedContent.implicitHeight + 16
                        radius: Theme.controlRadius
                        color: Theme.surface
                        border.width: 1
                        border.color: Theme.border

                        ColumnLayout {
                            id: appliedContent
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 8
                            spacing: 3

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Label {
                                    Layout.fillWidth: true
                                    text: root.rulePath(appliedRow.modelData)
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontCaption
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideMiddle
                                }
                                FluentTag {
                                    text: Language.text("已迁移")
                                    tone: "success"
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                visible: text !== ""
                                text: root.valueChangeText(appliedRow.modelData)
                                color: Theme.textSecondary
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontMicro
                                wrapMode: Text.WrapAnywhere
                            }
                            Label {
                                Layout.fillWidth: true
                                visible: text !== ""
                                text: root.transformText(appliedRow.modelData)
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
                    visible: root.skippedCount > 0
                    text: Language.text("将跳过") + " · "
                          + String(root.skippedCount)
                    color: Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    font.weight: Font.DemiBold
                }

                Repeater {
                    model: root.skippedRows

                    delegate: Rectangle {
                        id: skippedRow
                        required property var modelData
                        required property int index

                        Layout.fillWidth: true
                        Layout.preferredHeight: skippedContent.implicitHeight + 16
                        radius: Theme.controlRadius
                        color: Theme.surface
                        border.width: 1
                        border.color: Theme.warning

                        ColumnLayout {
                            id: skippedContent
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 8
                            spacing: 3

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Label {
                                    Layout.fillWidth: true
                                    text: root.rulePath(skippedRow.modelData)
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontCaption
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideMiddle
                                }
                                FluentTag {
                                    text: Language.text("跳过")
                                    tone: "warning"
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                text: root.skipMessage(skippedRow.modelData)
                                color: Theme.warning
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.Wrap
                            }
                            Label {
                                Layout.fillWidth: true
                                visible: text !== ""
                                text: root.skippedValueText(skippedRow.modelData)
                                color: Theme.textMuted
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontMicro
                                wrapMode: Text.WrapAnywhere
                            }
                        }
                    }
                }

                Label {
                    Layout.fillWidth: true
                    Layout.bottomMargin: 12
                    visible: root.appliedCount === 0 && root.skippedCount === 0
                    text: Language.text("没有语义迁移变化")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.Wrap
                }
            }
        }

        FluentFormFooter {
            Layout.leftMargin: Theme.spacingMd
            Layout.rightMargin: Theme.spacingMd
            statusText: root.summaryText
            statusTone: root.appliedCount > 0 ? "success" : "warning"

            FluentButton {
                objectName: "cameraMigrationCancelButton"
                compact: true
                kind: "subtle"
                label: Language.text("取消")
                onClicked: root.close()
            }
            FluentButton {
                objectName: "cameraMigrationApplyButton"
                compact: true
                kind: "primary"
                iconName: "check"
                label: Language.text("写入当前草稿")
                available: root.hasParameters && root.appliedCount > 0
                onClicked: root.applyRequested()
            }
        }
    }
}
