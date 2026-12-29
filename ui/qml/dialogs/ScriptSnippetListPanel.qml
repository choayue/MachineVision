import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"
pragma ComponentBehavior: Bound

Rectangle {
    id: root

    property var allSnippets: []
    property var filteredSnippets: []
    property string selectedId: ""
    property string queryText: ""
    property bool hasInitialCode: false

    signal snippetActivated(string id)
    signal saveSelectionRequested()
    signal newSnippetRequested()
    signal clearSearchRequested()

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

    component SnippetRow: Rectangle {
        id: row

        required property var modelData
        required property int index

        readonly property bool isSelected: String(row.modelData.id || "") === root.selectedId
        readonly property bool isHovered: rowHover.hovered
        readonly property bool hasCategory: String(row.modelData.category || "").trim() !== ""

        signal activated()

        height: 58
        radius: Theme.controlRadius
        color: row.isSelected ? Theme.selection : row.isHovered ? Theme.hover : "transparent"
        border.width: activeFocus ? 2 : 1
        border.color: activeFocus ? Theme.focusRingOuter
                    : row.isSelected ? Theme.accentLine
                    : "transparent"
        activeFocusOnTab: true
        Accessible.role: Accessible.ListItem
        Accessible.selectable: true
        Accessible.selected: row.isSelected
        Accessible.name: String(row.modelData.name || "")
        Accessible.description: root.categoryLabel(row.modelData) + " · "
                                + root.lineLabel(root.lineCount(row.modelData.code))
        Accessible.onPressAction: row.activated()
        Keys.onReturnPressed: row.activated()
        Keys.onEnterPressed: row.activated()
        Keys.onSpacePressed: row.activated()

        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

        Rectangle {
            visible: row.isSelected
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.topMargin: 9
            anchors.bottomMargin: 9
            width: 3
            radius: 1.5
            color: Theme.accent
            Accessible.ignored: true
        }

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: 13
            anchors.rightMargin: 8
            spacing: 2

            Label {
                Layout.fillWidth: true
                text: String(row.modelData.name || "")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 0

                Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.categoryLabel(row.modelData)
                    color: row.hasCategory ? Theme.accentBright : Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
                Label {
                    text: " · " + root.lineLabel(root.lineCount(row.modelData.code))
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                }
            }
        }

        TapHandler {
            onTapped: {
                row.forceActiveFocus()
                row.activated()
            }
        }

        HoverHandler {
            id: rowHover
            cursorShape: Qt.PointingHandCursor
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        Label {
            Layout.fillWidth: true
            visible: root.allSnippets.length > 0
            text: String(root.queryText || "").trim() === ""
                  ? Language.text("共 ") + root.allSnippets.length + Language.text(" 个片段")
                  : root.filteredSnippets.length + " / " + root.allSnippets.length
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            elide: Text.ElideRight
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: snippetList
                objectName: "snippetList"
                anchors.fill: parent
                visible: root.filteredSnippets.length > 0
                model: root.filteredSnippets
                spacing: 4
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: FluentScrollBar { }

                delegate: SnippetRow {
                    width: ListView.view.width - 8
                    onActivated: root.snippetActivated(String(modelData.id || ""))
                }
            }

            ColumnLayout {
                anchors.centerIn: parent
                width: Math.min(206, Math.max(0, parent.width - 12))
                visible: root.allSnippets.length === 0
                spacing: 8

                FluentIconBadge {
                    iconName: "copy"
                    size: 36
                    Layout.alignment: Qt.AlignHCenter
                    Accessible.ignored: true
                }
                Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: Language.text("还没有片段")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontBodyLarge
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: Language.text("在脚本中选中独立代码，\n点击“保存所选”即可整理到这里。")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    lineHeight: Theme.lineHeightBody
                    lineHeightMode: Text.FixedHeight
                    wrapMode: Text.WordWrap
                }
                FluentButton {
                    objectName: "emptySaveSelectionSnippetButton"
                    visible: root.hasInitialCode
                    Layout.alignment: Qt.AlignHCenter
                    compact: true
                    kind: "secondary"
                    iconName: "save"
                    label: Language.text("保存所选片段")
                    onClicked: root.saveSelectionRequested()
                }
                FluentButton {
                    objectName: "emptyNewSnippetButton"
                    visible: !root.hasInitialCode
                    Layout.alignment: Qt.AlignHCenter
                    compact: true
                    kind: "secondary"
                    iconName: "plus"
                    label: Language.text("新建片段")
                    onClicked: root.newSnippetRequested()
                }
            }

            ColumnLayout {
                anchors.centerIn: parent
                width: Math.min(190, Math.max(0, parent.width - 12))
                visible: root.allSnippets.length > 0
                         && root.filteredSnippets.length === 0
                spacing: 8

                FluentIconBadge {
                    iconName: "search"
                    tone: "neutral"
                    size: 34
                    Layout.alignment: Qt.AlignHCenter
                    Accessible.ignored: true
                }
                Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: Language.text("没有匹配的片段")
                    color: Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontBody
                    font.weight: Font.DemiBold
                }
                FluentButton {
                    objectName: "snippetClearSearchButton"
                    Layout.alignment: Qt.AlignHCenter
                    compact: true
                    kind: "subtle"
                    label: Language.text("清除搜索")
                    onClicked: root.clearSearchRequested()
                }
            }
        }
    }
}
