import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

// 面板标题栏：2px 橙色仪器刻度 + 12px 标题在左，等宽元数据与操作靠右。
RowLayout {
    id: root

    property string title: ""
    property string meta: ""

    default property alias actions: actionRow.data

    Layout.fillWidth: true
    Layout.fillHeight: false
    spacing: 7

    Rectangle {
        Layout.alignment: Qt.AlignVCenter
        Layout.preferredWidth: 2
        Layout.preferredHeight: 11
        radius: 0
        color: Theme.accent
        Accessible.ignored: true
    }

    Label {
        Layout.alignment: Qt.AlignVCenter
        text: root.title
        color: Theme.textPrimary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontTable
        font.weight: Font.DemiBold
        font.letterSpacing: 0.7
        elide: Text.ElideRight
    }

    Item { Layout.fillWidth: true }

    Label {
        Layout.alignment: Qt.AlignVCenter
        visible: root.meta !== ""
        text: root.meta
        color: Theme.textMuted
        font.family: Theme.fontFamilyMono
        font.pixelSize: Theme.fontCaption
        elide: Text.ElideRight
    }

    RowLayout {
        id: actionRow
        Layout.alignment: Qt.AlignVCenter | Qt.AlignRight
        Layout.fillWidth: false
        Layout.preferredWidth: implicitWidth
        Layout.maximumWidth: implicitWidth
        visible: children.length > 0
        spacing: 6
    }
}
