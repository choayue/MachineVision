import QtQuick
import QtQuick.Shapes
import com.lcy.theme
pragma ComponentBehavior: Bound

// Fluent progress ring. Determinate when `indeterminate` is false: `value`
// runs 0..1. Indeterminate spins a quarter arc instead of reporting progress.
Item {
    id: root

    property real value: 0
    property bool indeterminate: false
    property int thickness: 3
    property color ringColor: Theme.accent
    property color trackColor: Theme.surfaceMuted
    property int diameter: 32

    readonly property int size: Math.min(width > 0 ? width : diameter,
                                          height > 0 ? height : diameter)

    implicitWidth: diameter
    implicitHeight: diameter
    Accessible.role: Accessible.ProgressBar
    Accessible.name: qsTr("Progress")

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            strokeWidth: root.thickness
            strokeColor: root.trackColor
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: root.width / 2
                centerY: root.height / 2
                radiusX: (root.size - root.thickness) / 2
                radiusY: (root.size - root.thickness) / 2
                startAngle: 0
                sweepAngle: 359.9
            }
        }

        ShapePath {
            strokeWidth: root.thickness
            strokeColor: root.ringColor
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: root.width / 2
                centerY: root.height / 2
                radiusX: (root.size - root.thickness) / 2
                radiusY: (root.size - root.thickness) / 2
                startAngle: -90
                sweepAngle: root.indeterminate
                            ? 90
                            : Math.max(0.01, Math.min(1, root.value) * 360)
            }
        }
    }

    RotationAnimator on rotation {
        running: root.indeterminate && root.visible && Theme.motionEnabled
        from: 0
        to: 360
        // 约 900ms/圈，随 motionScale 缩放；关闭动效时停转并回到静态角。
        duration: Theme.motionSlow * 3
        loops: Animation.Infinite
        onRunningChanged: if (!running) root.rotation = 0
    }

    Behavior on ringColor { ColorAnimation { duration: Theme.motionFast } }
}
