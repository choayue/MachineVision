import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.algorithmManager
import com.lcy.language
import com.lcy.theme
import "../components"
pragma ComponentBehavior: Bound

Rectangle {
    id: root

    property var allSnippets: []
    property var filteredSnippets: []
    property var selectedSnippet: null
    property string feedbackText: ""
    property bool feedbackIsError: false

    signal insertClicked()
    signal copyClicked()
    signal editClicked()
    signal deleteClicked()

    readonly property bool hasSnippets: root.allSnippets.length > 0
    readonly property bool hasSelected: root.selectedSnippet !== null
    readonly property bool hasNoResults: root.hasSnippets && !root.hasSelected
                                           && root.filteredSnippets.length === 0

    function categoryLabel(snippet) {
        if (!snippet)
            return Language.text("未分类")
        const category = String(snippet.category || "").trim()
        return category !== "" ? category : Language.text("未分类")
    }

    function lineCount(code) {
        const text = String(code || "")
        if (text === "")
            return 0
        return text.split(/\r\n|\r|\n/).length
    }

    function lineLabel(count) {
        if (count === 1)
            return Language.text("1 行")
        return count + Language.text(" 行")
    }

    color: Theme.surface
    border.width: 1
    border.color: Theme.border
    radius: Theme.cardRadius
    clip: true

    onSelectedSnippetChanged: {
        codeFlick.contentX = 0
        codeFlick.contentY = 0
    }

    component StepChip: Rectangle {
        id: chip
        property string stepText: ""

        implicitHeight: 26
        implicitWidth: stepLabel.implicitWidth + 20
        radius: Theme.controlRadius
        color: Theme.control
        border.width: 1
        border.color: Theme.border

        Label {
            id: stepLabel
            anchors.centerIn: parent
            text: chip.stepText
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
        }
    }

    Item {
        anchors.fill: parent
        anchors.margins: 14

        ColumnLayout {
            anchors.centerIn: parent
            width: Math.min(440, Math.max(0, parent.width - 24))
            visible: !root.hasSnippets
            spacing: 10

            FluentIconBadge {
                iconName: "copy"
                size: 44
                Layout.alignment: Qt.AlignHCenter
                Accessible.ignored: true
            }
            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: Language.text("整理第一段可复用代码")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSubtitle
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: Language.text("在任一脚本中选中独立代码并保存为片段，\n之后在目标脚本中打开片段库即可搜索并插入。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WordWrap
            }
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 4
                spacing: 6

                StepChip { stepText: Language.text("1 选中片段") }
                StepChip { stepText: Language.text("2 保存命名") }
                StepChip { stepText: Language.text("3 在目标脚本中插入") }
            }
        }

        ColumnLayout {
            anchors.centerIn: parent
            width: Math.min(320, Math.max(0, parent.width - 24))
            visible: root.hasSnippets && !root.hasSelected && !root.hasNoResults
            spacing: 10

            FluentIconBadge {
                iconName: "copy"
                tone: "neutral"
                size: 38
                Layout.alignment: Qt.AlignHCenter
                Accessible.ignored: true
            }
            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: Language.text("从左侧选择一个片段，查看并插入代码。")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                wrapMode: Text.WordWrap
            }
        }

        ColumnLayout {
            anchors.centerIn: parent
            width: Math.min(300, Math.max(0, parent.width - 24))
            visible: root.hasNoResults
            spacing: 10

            FluentIconBadge {
                iconName: "search"
                tone: "neutral"
                size: 38
                Layout.alignment: Qt.AlignHCenter
                Accessible.ignored: true
            }
            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: Language.text("调整搜索关键词，或清除搜索后重新选择片段。")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WordWrap
            }
        }

        ColumnLayout {
            anchors.fill: parent
            visible: root.hasSelected
            spacing: 10

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                Label {
                    Layout.fillWidth: true
                    text: root.selectedSnippet
                          ? String(root.selectedSnippet.name || "") : ""
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        Layout.preferredHeight: 22
                        Layout.preferredWidth: Math.min(categoryPillLabel.implicitWidth, 260) + 18
                        radius: Theme.controlRadius
                        color: Theme.accentTint
                        border.width: 1
                        border.color: Theme.accentLine

                        Label {
                            id: categoryPillLabel
                            anchors.centerIn: parent
                            width: Math.min(implicitWidth, 260)
                            text: root.selectedSnippet
                                  ? root.categoryLabel(root.selectedSnippet) : ""
                            color: Theme.accentBright
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        text: root.selectedSnippet
                              ? root.lineLabel(root.lineCount(root.selectedSnippet.code)) : ""
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                    }
                }

                Label {
                    Layout.fillWidth: true
                    visible: root.selectedSnippet
                             && String(root.selectedSnippet.description || "").trim() !== ""
                    text: root.selectedSnippet
                          ? String(root.selectedSnippet.description || "").trim() : ""
                    color: Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontBody
                    lineHeight: Theme.lineHeightBody
                    lineHeightMode: Text.FixedHeight
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 72
                color: Theme.editor
                radius: Theme.cardRadius
                border.width: 1
                border.color: codeText.activeFocus ? Theme.accentLine : Theme.border
                clip: true

                Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

                Flickable {
                    id: codeFlick
                    anchors.fill: parent
                    anchors.margins: 1
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    contentWidth: codeText.width
                    contentHeight: codeText.height
                    ScrollBar.vertical: FluentScrollBar { }
                    ScrollBar.horizontal: FluentScrollBar { }

                    TextEdit {
                        id: codeText
                        objectName: "snippetCodePreview"
                        width: Math.max(implicitWidth, codeFlick.width)
                        height: Math.max(implicitHeight, codeFlick.height)
                        readOnly: true
                        text: root.selectedSnippet
                              ? String(root.selectedSnippet.code || "") : ""
                        textFormat: TextEdit.PlainText
                        wrapMode: TextEdit.NoWrap
                        color: Theme.textPrimary
                        selectionColor: Theme.selection
                        selectedTextColor: Theme.textPrimary
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontBody
                        leftPadding: Theme.inputPaddingH
                        rightPadding: 12
                        topPadding: 12
                        bottomPadding: 12
                        tabStopDistance: 32
                        selectByMouse: true
                        activeFocusOnTab: true
                        persistentSelection: true
                        Accessible.role: Accessible.EditableText
                        Accessible.name: Language.text("片段代码预览")

                        ScriptHighlighter {
                            textDocument: codeText.textDocument
                            darkMode: Theme.darkMode
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: root.feedbackText !== ""
                    text: root.feedbackText
                    color: root.feedbackIsError ? Theme.danger : Theme.success
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                    Accessible.role: Accessible.AlertMessage
                }
                Item {
                    Layout.fillWidth: true
                    visible: root.feedbackText === ""
                }
                FluentButton {
                    objectName: "snippetInsertButton"
                    compact: true
                    kind: "primary"
                    iconName: "plus"
                    label: Language.text("插入")
                    onClicked: root.insertClicked()
                    ToolTip.visible: hovered
                    ToolTip.text: Language.text("插入到当前光标位置")
                    ToolTip.delay: 450
                }
                FluentButton {
                    objectName: "snippetCopyButton"
                    compact: true
                    iconName: "copy"
                    label: Language.text("复制")
                    onClicked: root.copyClicked()
                }
                FluentButton {
                    objectName: "snippetEditButton"
                    compact: true
                    kind: "subtle"
                    iconName: "edit"
                    label: Language.text("编辑")
                    onClicked: root.editClicked()
                }
                FluentButton {
                    objectName: "snippetDeleteButton"
                    compact: true
                    kind: "danger"
                    iconName: "clear"
                    label: Language.text("删除")
                    onClicked: root.deleteClicked()
                }
            }
        }
    }
}
