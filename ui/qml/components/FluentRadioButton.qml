import QtQuick
import QtQuick.Controls
import com.lcy.theme
pragma ComponentBehavior: Bound

// Fluent radio button: 20px circular indicator, accent fill when checked,
// two-tone focus ring for keyboard navigation.
RadioButton {
    id: root

    implicitHeight: 34
    spacing: Theme.spacingSm
    padding: 0
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    Accessible.role: Accessible.RadioButton
    Accessible.name: text

    indicator: Rectangle {
        implicitWidth: 20
        implicitHeight: 20
        x: root.leftPadding
        y: root.topPadding + (root.availableHeight - height) / 2
        radius: width / 2
        color: root.checked ? Theme.accent
                            : root.hovered ? Theme.controlHover : Theme.control
        border.width: 1
        border.color: root.checked ? Theme.accent : Theme.borderStrong
        opacity: root.enabled ? 1.0 : 0.48

        Rectangle {
            anchors.centerIn: parent
            width: 8
            height: 8
            radius: 4
            color: Theme.textOnAccent
            visible: root.checked

            // 内点从中心长出来，与 Fluent 的一致性反馈一致。
            scale: root.checked ? 1.0 : 0.2
            opacity: root.checked ? 1.0 : 0.0
            Behavior on scale { NumberAnimation { duration: Theme.motionFast
                                                easing.type: Theme.easingEnter } }
            Behavior on opacity { NumberAnimation { duration: Theme.motionFast } }
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -(Theme.focusRingWidth + 1)
            radius: width / 2
            color: "transparent"
            visible: root.visualFocus
            border.width: Theme.focusRingWidth
            border.color: Theme.focusRingOuter
        }

        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
    }

    contentItem: Label {
        text: root.text
        leftPadding: root.indicator.width + root.spacing
        color: root.enabled ? Theme.textPrimary : Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontBodyLarge
        lineHeight: Theme.lineHeightBody
        lineHeightMode: Text.FixedHeight
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
}
