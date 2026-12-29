import QtQuick
import QtQuick.Controls
import com.lcy.theme
pragma ComponentBehavior: Bound

CheckBox {
    id: root

    implicitHeight: 28
    spacing: 7
    hoverEnabled: true
    Accessible.role: Accessible.CheckBox
    Accessible.name: text

    indicator: Rectangle {
        x: root.leftPadding
        y: (root.height - height) / 2
        width: 16
        height: 16
        radius: Theme.radiusSmall
        // Fluent unchecked box is an outline, not a filled control surface.
        color: root.checked ? Theme.accent
                            : root.hovered ? Theme.controlHover
                            : Qt.rgba(Theme.controlHover.r, Theme.controlHover.g,
                                      Theme.controlHover.b, 0)
        border.width: 1
        border.color: root.checked ? Theme.accent
                    : root.hovered ? Theme.textSecondary : Theme.borderStrong
        opacity: root.enabled ? 1.0 : 0.55

        Behavior on color { ColorAnimation { duration: Theme.motionFast } }

        FluentIcon {
            anchors.centerIn: parent
            width: 13
            height: 13
            visible: root.checked
            name: "check"
            color: Theme.textOnAccent
            strokeWidth: 2.2

            // 勾选标记从中心展开，配合底色过渡形成 Fluent 的确认反馈。
            scale: root.checked ? 1.0 : 0.4
            opacity: root.checked ? 1.0 : 0.0
            Behavior on scale { NumberAnimation { duration: Theme.motionFast
                                                easing.type: Theme.easingEnter } }
            Behavior on opacity { NumberAnimation { duration: Theme.motionFast } }
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -(Theme.focusRingWidth + 1)
            radius: parent.radius + Theme.focusRingWidth + 1
            color: "transparent"
            visible: root.visualFocus && root.enabled
            border.width: Theme.focusRingWidth
            border.color: Theme.focusRingOuter
        }
    }

    contentItem: Text {
        leftPadding: root.indicator.width + root.spacing
        text: root.text
        color: root.enabled ? Theme.textSecondary : Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontBodyLarge
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
}
