import QtQuick
import QtQuick.Controls
import com.lcy.theme
pragma ComponentBehavior: Bound

// Fluent slider. Deterministic styling: 4px track, 20px handle, 2px focus ring.
Slider {
    id: root

    implicitHeight: 34
    focusPolicy: Qt.StrongFocus
    Accessible.role: Accessible.Slider

    background: Rectangle {
        x: root.leftPadding
        y: root.topPadding + root.availableHeight / 2 - height / 2
        width: root.availableWidth
        height: 4
        radius: Theme.radiusSmall
        color: Theme.surfaceMuted

        Rectangle {
            id: filledTrack
            width: root.visualPosition * parent.width
            height: parent.height
            radius: Theme.radiusSmall
            color: Theme.accent

            // 填充轨随值平滑增长，拖动时不会一格一格跳。
            Behavior on width { NumberAnimation { duration: Theme.motionFast
                                                easing.type: Theme.easingStandard } }
            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        }
    }

    handle: Rectangle {
        id: sliderHandle
        x: root.leftPadding + root.visualPosition * (root.availableWidth - width)
        y: root.topPadding + root.availableHeight / 2 - height / 2
        width: 18
        height: 18
        radius: 9
        color: root.pressed ? Theme.accentPressed
                            : root.hovered ? Theme.accentHover : Theme.control
        border.width: 2
        border.color: root.enabled ? Theme.accent : Theme.border
        opacity: root.enabled ? 1.0 : 0.48

        // 手柄位置用减速曲线跟随，避免线性移动显得生硬。
        Behavior on x { NumberAnimation { duration: Theme.motionFast
                                          easing.type: Theme.easingStandard } }
        Behavior on color { ColorAnimation { duration: Theme.motionFast } }

        // Fluent two-tone focus ring around the handle.
        Rectangle {
            anchors.fill: parent
            anchors.margins: -(Theme.focusRingWidth + 1)
            radius: width / 2
            color: "transparent"
            visible: root.visualFocus
            border.width: Theme.focusRingWidth
            border.color: Theme.focusRingOuter
        }
    }
}
