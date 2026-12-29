import QtQuick
import QtQuick.Controls
import com.lcy.theme
pragma ComponentBehavior: Bound

Switch {
    id: root

    implicitHeight: 28
    spacing: 7
    leftPadding: 0
    rightPadding: 0
    topPadding: 0
    bottomPadding: 0
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    Accessible.role: Accessible.CheckBox
    Accessible.name: text
    font.family: Theme.fontFamily
    font.pixelSize: Theme.fontBody

    indicator: Rectangle {
        x: root.leftPadding
        y: (root.availableHeight - height) / 2
        implicitWidth: 38
        implicitHeight: 22
        radius: Theme.controlRadius
        color: !root.enabled ? Theme.surfaceMuted
                             : root.checked ? (root.hovered ? Theme.accentHover : Theme.accent)
                                            : (root.hovered ? Theme.controlHover : Theme.control)
        border.width: 1
        border.color: root.checked ? Theme.accent
                    : root.hovered ? Theme.textSecondary : Theme.borderStrong
        opacity: root.enabled ? 1.0 : 0.55

        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -(Theme.focusRingWidth + 1)
            radius: (height) / 2
            color: "transparent"
            visible: root.visualFocus && root.enabled
            border.width: Theme.focusRingWidth
            border.color: Theme.focusRingOuter
        }

        Rectangle {
            objectName: "switchKnob"
            width: 16
            height: 16
            radius: 2
            y: (parent.height - height) / 2
            x: root.checked ? parent.width - width - 3 : 3
            color: root.checked ? Theme.textOnAccent
                                : Theme.textMuted

            Behavior on x { NumberAnimation { duration: Theme.motionNormal; easing.type: Theme.easingEnter } }
            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        }
    }

    contentItem: Text {
        leftPadding: root.indicator.width + root.spacing
        text: root.text
        visible: root.text !== ""
        color: root.enabled ? Theme.textSecondary : Theme.textMuted
        font: root.font
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
}
