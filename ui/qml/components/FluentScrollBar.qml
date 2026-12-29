import QtQuick
import QtQuick.Controls
import com.lcy.theme
pragma ComponentBehavior: Bound

// FluentPy-style thin scrollbar. The 12px control lane stays fixed so hover
// never shifts adjacent layouts; only the centered handle changes thickness.
ScrollBar {
    id: root

    readonly property bool activeInteraction: root.hovered || root.pressed
    // ScrollView 的自定义滚动条不会像 Flickable 那样由 attached 属性自动定位，
    // 需要和 Basic 样式一样贴到视口右侧/底部并占满可用长度。
    readonly property ScrollView scrollViewParent: root.parent as ScrollView
    readonly property bool attachedToScrollView: root.scrollViewParent !== null
    property real handleThickness: root.activeInteraction ? 6 : 3

    implicitWidth: 12
    implicitHeight: 12
    padding: 0
    policy: ScrollBar.AsNeeded
    hoverEnabled: true
    minimumSize: {
        const trackLength = root.orientation === Qt.Horizontal ? root.width : root.height
        return trackLength > 0 ? Math.min(1, 48 / trackLength) : 0
    }

    Behavior on handleThickness {
        NumberAnimation { duration: Theme.motionFast }
    }

    Binding {
        target: root
        property: "x"
        when: root.attachedToScrollView
        value: root.scrollViewParent === null
               ? 0
               : root.orientation === Qt.Vertical
                 ? (root.scrollViewParent.mirrored ? 0
                                                   : root.scrollViewParent.width - root.width)
                 : root.scrollViewParent.leftPadding
    }

    Binding {
        target: root
        property: "y"
        when: root.attachedToScrollView
        value: root.scrollViewParent === null
               ? 0
               : root.orientation === Qt.Vertical
                 ? root.scrollViewParent.topPadding
                 : root.scrollViewParent.height - root.height
    }

    Binding {
        target: root
        property: "width"
        when: root.attachedToScrollView
        value: root.scrollViewParent === null
               ? root.implicitWidth
               : root.orientation === Qt.Vertical ? root.implicitWidth
                                                  : root.scrollViewParent.availableWidth
    }

    Binding {
        target: root
        property: "height"
        when: root.attachedToScrollView
        value: root.scrollViewParent === null
               ? root.implicitHeight
               : root.orientation === Qt.Vertical ? root.scrollViewParent.availableHeight
                                                  : root.implicitHeight
    }

    background: Rectangle {
        id: track

        color: Theme.scrollTrack
        radius: Math.min(width, height) / 2
        opacity: root.size < 1 && root.activeInteraction ? 1 : 0

        Behavior on opacity { NumberAnimation { duration: Theme.motionFast } }
    }

    Item {
        id: arrowOverlay

        anchors.fill: parent
        z: 1
        enabled: false
        opacity: root.size < 1 && root.activeInteraction ? 1 : 0

        Behavior on opacity { NumberAnimation { duration: Theme.motionFast } }

        FluentIcon {
            width: 8
            height: 8
            name: "chevronUp"
            color: Theme.scrollArrow
            rotation: root.orientation === Qt.Horizontal ? -90 : 0
            x: root.orientation === Qt.Vertical ? (arrowOverlay.width - width) / 2 : 4
            y: root.orientation === Qt.Vertical ? 4 : (arrowOverlay.height - height) / 2
        }

        FluentIcon {
            width: 8
            height: 8
            name: root.orientation === Qt.Vertical ? "chevronDown" : "chevronUp"
            color: Theme.scrollArrow
            rotation: root.orientation === Qt.Horizontal ? 90 : 0
            x: root.orientation === Qt.Vertical ? (arrowOverlay.width - width) / 2
                                            : arrowOverlay.width - width - 4
            y: root.orientation === Qt.Vertical ? arrowOverlay.height - height - 4
                                            : (arrowOverlay.height - height) / 2
        }
    }

    contentItem: Item {
        id: handleArea

        opacity: root.size < 1 ? 1 : 0

        Behavior on opacity { NumberAnimation { duration: Theme.motionFast } }

        Rectangle {
            id: handle

            anchors.centerIn: parent
            width: root.orientation === Qt.Vertical ? root.handleThickness : parent.width
            height: root.orientation === Qt.Horizontal ? root.handleThickness : parent.height
            radius: root.handleThickness / 2
            color: {
                const alpha = root.pressed ? 0.86 : root.hovered ? 0.72 : 0.6
                return Qt.rgba(Theme.scrollHandle.r, Theme.scrollHandle.g, Theme.scrollHandle.b, alpha)
            }

            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        }
    }
}
