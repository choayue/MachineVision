import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

// 详情面板内的分区：小号分组标题 + 可选标签 + 内容 + 细分隔线。
ColumnLayout {
    id: root

    property string title: ""
    property string tagText: ""
    property string tagTone: "neutral"
    property bool showDivider: true
    property int contentSpacing: 9

    default property alias contentData: sectionContent.data

    Layout.fillWidth: true
    Layout.fillHeight: false
    spacing: 9

    RowLayout {
        Layout.fillWidth: true
        Layout.fillHeight: false
        visible: root.title !== "" || root.tagText !== ""
        spacing: 8

        Label {
            Layout.alignment: Qt.AlignVCenter
            visible: root.title !== ""
            text: root.title
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            font.weight: Font.DemiBold
            font.letterSpacing: 0.7
        }

        FluentTag {
            Layout.alignment: Qt.AlignVCenter
            visible: root.tagText !== ""
            text: root.tagText
            tone: root.tagTone
        }

        Item { Layout.fillWidth: true }
    }

    ColumnLayout {
        id: sectionContent
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: root.contentSpacing
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 1
        visible: root.showDivider
        color: Theme.border
    }
}
