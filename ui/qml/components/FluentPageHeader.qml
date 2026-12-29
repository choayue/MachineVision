import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

// Shared page masthead: compact instrument tile, 18px DemiBold title, 12px
// muted context and a trailing action row. Put buttons directly inside this
// component.
RowLayout {
    id: root

    property string title: ""
    property string subtitle: ""
    property string section: ""
    property string iconName: ""
    property string badgeTone: "accent"
    property bool compact: false

    default property alias actions: actionRow.data
    // 标题行内的紧凑状态内容（例如保存状态/告警胶囊）。它与标题同一行，
    // 不参与页面内容的 Layout 高度计算，因此出现或消失时不会推动下方区域。
    property Component titleStatusComponent: null

    Layout.fillWidth: true
    Layout.fillHeight: false
    spacing: root.compact ? 9 : 10

    FluentIconBadge {
        visible: root.iconName !== ""
        iconName: root.iconName
        tone: root.badgeTone
        size: root.compact ? 26 : 30
        Layout.alignment: Qt.AlignVCenter
    }

    ColumnLayout {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignVCenter
        spacing: 1

        RowLayout {
            Layout.fillWidth: true
            spacing: 7

            Label {
                Layout.fillWidth: true
                text: root.title
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontPageTitle
                font.weight: Font.DemiBold
                font.letterSpacing: 0.2
                elide: Text.ElideRight
                Accessible.role: Accessible.Heading
                Accessible.description: root.section
            }

            Loader {
                id: titleStatusLoader
                Layout.alignment: Qt.AlignVCenter
                active: root.titleStatusComponent !== null
                sourceComponent: root.titleStatusComponent
                visible: active && item !== null
            }
        }

        Label {
            Layout.fillWidth: true
            visible: text !== ""
            text: root.subtitle
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontTable
            font.letterSpacing: 0.1
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        }
    }

    RowLayout {
        id: actionRow
        Layout.alignment: Qt.AlignVCenter | Qt.AlignRight
        spacing: Theme.spacingSm
    }
}
