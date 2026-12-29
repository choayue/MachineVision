import QtQuick
import QtQuick.Shapes
import com.lcy.theme
pragma ComponentBehavior: Bound

// State marker encoded by shape as well as colour and text:
// run/ok = solid circle, idle = hollow circle, stop = square,
// fault = triangle, offline = slashed ring, busy = thick ring + dot.
Item {
    id: root

    property string status: "idle"
    property real size: 10
    property bool pulse: false
    property color color: root.defaultColorFor(root.status)

    implicitWidth: size
    implicitHeight: size
    Accessible.ignored: true

    function defaultColorFor(value) {
        switch (value) {
        case "run":
        case "ok":
            return Theme.success
        case "fault":
            return Theme.danger
        case "busy":
        case "warning":
            return Theme.warning
        default:
            return Theme.textMuted
        }
    }

    Rectangle {
        visible: root.pulse
        anchors.centerIn: parent
        width: root.size + 5
        height: width
        radius: width / 2
        color: "transparent"
        border.width: 1
        border.color: root.color
        opacity: 0

        SequentialAnimation on opacity {
            running: root.pulse && Theme.motionEnabled
            loops: Animation.Infinite
            NumberAnimation {
                from: 0.0; to: 0.55
                duration: Math.max(1, Math.round(Theme.motionPulseCycle / 2))
                easing.type: Theme.easingPulse
            }
            NumberAnimation {
                from: 0.55; to: 0.0
                duration: Math.max(1, Math.round(Theme.motionPulseCycle / 2))
                easing.type: Theme.easingPulse
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: root.color
        visible: root.status === "run" || root.status === "ok"
    }

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: "transparent"
        border.width: Math.max(1, root.size * 0.14)
        border.color: root.color
        visible: root.status === "idle"
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: Math.max(1, root.size * 0.12)
        radius: Math.max(1, root.size * 0.12)
        color: root.color
        visible: root.status === "stop"
    }

    Shape {
        width: 24
        height: 24
        scale: root.size / 24
        transformOrigin: Item.TopLeft
        visible: root.status === "fault"
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            fillColor: root.color
            strokeColor: "transparent"
            PathSvg { path: "M12 3 L22 20.5 H2 Z" }
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: "transparent"
        border.width: Math.max(1, root.size * 0.14)
        border.color: root.color
        visible: root.status === "offline"
    }

    Rectangle {
        anchors.centerIn: parent
        width: root.size * 0.96
        height: Math.max(1.2, root.size * 0.14)
        radius: height / 2
        color: root.color
        rotation: -45
        visible: root.status === "offline"
    }

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: "transparent"
        border.width: Math.max(1.5, root.size * 0.18)
        border.color: root.color
        visible: root.status === "busy"
    }

    Rectangle {
        anchors.centerIn: parent
        width: Math.max(2, root.size * 0.32)
        height: width
        radius: width / 2
        color: root.color
        visible: root.status === "busy"
    }
}
