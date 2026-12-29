import QtQuick
import QtQuick.Controls
import com.lcy.theme
pragma ComponentBehavior: Bound

Item {
    id: root

    property string label: ""
    property string iconName: ""
    property bool selected: false
    property bool collapsed: false
    signal activated()

    implicitHeight: collapsed ? 34 : 28
    implicitWidth: 200
    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.onPressAction: root.activated()
    activeFocusOnTab: true

    Keys.onReturnPressed: root.activated()
    Keys.onSpacePressed: root.activated()

    Rectangle {
        id: hoverBackground
        anchors.fill: parent
        radius: Theme.controlRadius
        color: Theme.navigationHover
        border.width: 1
        border.color: Theme.border
        opacity: (!root.selected && navMouse.containsMouse) ? 1 : 0

        Behavior on opacity { NumberAnimation { duration: Theme.motionFast } }
    }

    Rectangle {
        id: selectedBackground
        anchors.fill: parent
        radius: Theme.controlRadius
        color: Theme.navigationSelected
        border.width: 1
        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.36)
        opacity: root.selected ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.motionNormal
                easing.type: Theme.easingEnter
            }
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: 2
        height: Math.max(0, parent.height - 8)
        radius: 0
        color: Theme.accent
        transformOrigin: Item.Center
        scale: root.selected ? 1 : 0.35
        opacity: root.selected ? 1 : 0

        // 选中指示条从中心展开与收起，宽度固定为 2px，不参与布局变化。
        Behavior on scale {
            NumberAnimation {
                duration: Theme.motionNormal
                easing.type: Theme.easingEnter
            }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: Theme.motionNormal
                easing.type: Theme.easingEnter
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -(Theme.focusRingWidth + 1)
        radius: Theme.controlRadius + Theme.focusRingWidth + 1
        color: "transparent"
        visible: root.activeFocus
        border.width: Theme.focusRingWidth
        border.color: Theme.focusRingOuter
        Accessible.ignored: true
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -1
        radius: Theme.controlRadius + 1
        color: "transparent"
        visible: root.activeFocus
        border.width: Theme.focusRingInnerWidth
        border.color: Theme.focusRingInner
        Accessible.ignored: true
    }

    FluentIcon {
        x: root.collapsed ? (root.width - width) / 2 : 10
        anchors.verticalCenter: parent.verticalCenter
        width: root.collapsed ? 17 : 15
        height: width
        name: root.iconName
        color: root.selected
               ? Theme.accentBright
               : Theme.textSecondary
        strokeWidth: root.selected ? 2.0 : 1.8
        Behavior on color { ColorAnimation { duration: Theme.motionFast } }

        Accessible.ignored: true
    }

    Label {
        visible: !root.collapsed
        x: 32
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(0, root.width - x - 8)
        text: root.label
        color: root.selected || navMouse.containsMouse
               ? Theme.textPrimary
               : Theme.textSecondary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontControl
        font.weight: root.selected ? Font.DemiBold : Font.Normal
        font.letterSpacing: 0.1
        elide: Text.ElideRight
        Behavior on color { ColorAnimation { duration: Theme.motionFast } }

        Accessible.ignored: true
    }

    MouseArea {
        id: navMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.activated()
    }

    ToolTip.visible: root.collapsed && (navMouse.containsMouse || root.activeFocus)
    ToolTip.delay: 450
    ToolTip.text: root.label
}
