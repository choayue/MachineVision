import QtQuick
import QtQuick.Controls
import com.lcy.theme
pragma ComponentBehavior: Bound

TabButton {
    id: root

    implicitHeight: 30
    leftPadding: 12
    rightPadding: 12
    hoverEnabled: true
    Accessible.role: Accessible.PageTab
    Accessible.name: text

    contentItem: Text {
        text: root.text
        color: root.checked || root.hovered ? Theme.textPrimary : Theme.textSecondary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontTable
        font.weight: root.checked ? Font.DemiBold : Font.Normal
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter

        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
    }

    background: Item {
        Rectangle {
            anchors.fill: parent
            radius: Theme.controlRadius
            color: root.checked ? Theme.surfaceRaised
                                : root.hovered ? Theme.hover
                                : Qt.rgba(Theme.hover.r, Theme.hover.g, Theme.hover.b, 0)

            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1
            color: root.checked ? Theme.accent : "transparent"

            // 选中指示条用宽度从中间展开，避免闪现。
            width: parent.width
            opacity: root.checked ? 1.0 : 0.0
            Behavior on opacity { NumberAnimation { duration: Theme.motionFast
                                                 easing.type: Theme.easingEnter } }
        }

        // 键盘焦点必须可见：外圈 + 内圈，和 FluentButton 保持一致
        Rectangle {
            anchors.fill: parent
            anchors.margins: -(Theme.focusRingWidth + 1)
            radius: Theme.controlRadius + Theme.focusRingWidth + 1
            color: "transparent"
            visible: root.visualFocus
            border.width: Theme.focusRingWidth
            border.color: Theme.focusRingOuter
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -1
            radius: Theme.controlRadius + 1
            color: "transparent"
            visible: root.visualFocus
            border.width: Theme.focusRingInnerWidth
            border.color: Theme.focusRingInner
        }
    }
}
