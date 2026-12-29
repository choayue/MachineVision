import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

MenuItem {
    id: root

    property string iconName: ""

    implicitHeight: 36
    leftPadding: 12
    rightPadding: 12
    hoverEnabled: true

    contentItem: RowLayout {
        spacing: 8

        FluentIcon {
            visible: root.iconName !== ""
            name: root.iconName
            color: root.enabled ? (root.highlighted ? Theme.textPrimary : Theme.textSecondary)
                               : Theme.textMuted
            Layout.preferredWidth: 14
            Layout.preferredHeight: 14

            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        }

        Text {
            Layout.fillWidth: true
            text: root.text
            color: root.enabled ? Theme.textPrimary : Theme.textMuted
            font.weight: root.highlighted ? Font.Medium : Font.Normal
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontBody
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight

            Behavior on font.weight { NumberAnimation { duration: Theme.motionFast } }
        }
    }

    background: Rectangle {
        radius: Theme.controlRadius
        color: root.highlighted ? Theme.selection
                                : root.hovered ? Theme.hover : "transparent"

        Behavior on color { ColorAnimation { duration: Theme.motionFast } }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -1
            radius: Theme.controlRadius + 1
            color: "transparent"
            visible: root.visualFocus
            border.width: Theme.focusRingWidth
            border.color: Theme.focusRingOuter
        }
}
}
