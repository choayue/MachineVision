import QtQuick
import com.lcy.theme
pragma ComponentBehavior: Bound

// Industrial blueprint backdrop used by login atmosphere and empty image
// viewports. It is intentionally static: no animated Canvas or shader pass.
Item {
    id: root

    property int gridSize: 24
    property int majorEvery: 4
    property bool showGrid: true
    property bool showAxes: true
    property bool showReticle: false
    property bool showCornerMarks: true
    property bool showRulers: true
    property color background: "transparent"
    property color gridColor: Theme.graphGrid
    property color axisColor: Theme.border
    property color accentColor: Theme.accent
    property real gridOpacity: 0.5
    property real reticleSize: Math.min(width, height) * 0.34
    property real reticleOpacity: 1.0

    Accessible.ignored: true

    Rectangle {
        anchors.fill: parent
        color: root.background
        Accessible.ignored: true
    }

    Item {
        anchors.fill: parent
        visible: root.showGrid
        opacity: root.gridOpacity
        clip: true

        Repeater {
            model: Math.max(0, Math.ceil(root.width / root.gridSize) + 1)

            Rectangle {
                required property int index
                x: index * root.gridSize
                y: 0
                width: 1
                height: root.height
                color: root.gridColor
            }
        }

        Repeater {
            model: Math.max(0, Math.ceil(root.height / root.gridSize) + 1)

            Rectangle {
                required property int index
                x: 0
                y: index * root.gridSize
                width: root.width
                height: 1
                color: root.gridColor
            }
        }
    }

    Item {
        id: axesLayer
        anchors.fill: parent
        visible: root.showAxes
        opacity: 0.42
        clip: true
        readonly property int majorSize: root.gridSize * Math.max(2, root.majorEvery)

        Repeater {
            model: Math.max(0, Math.ceil(root.width / axesLayer.majorSize) + 1)

            Rectangle {
                required property int index
                x: index * axesLayer.majorSize
                y: 0
                width: 1
                height: root.height
                color: root.axisColor
            }
        }

        Repeater {
            model: Math.max(0, Math.ceil(root.height / axesLayer.majorSize) + 1)

            Rectangle {
                required property int index
                x: 0
                y: index * axesLayer.majorSize
                width: root.width
                height: 1
                color: root.axisColor
            }
        }
    }

    Item {
        anchors.fill: parent
        visible: root.showRulers
        opacity: 0.68

        Repeater {
            model: Math.max(0, Math.floor(root.width / (root.gridSize * 4)))

            Rectangle {
                required property int index
                x: index * root.gridSize * 4
                y: 0
                width: 1
                height: index % 2 === 0 ? 7 : 4
                color: root.axisColor
            }
        }

        Repeater {
            model: Math.max(0, Math.floor(root.height / (root.gridSize * 4)))

            Rectangle {
                required property int index
                x: 0
                y: index * root.gridSize * 4
                width: index % 2 === 0 ? 7 : 4
                height: 1
                color: root.axisColor
            }
        }
    }

    Item {
        anchors.fill: parent
        visible: root.showCornerMarks
        opacity: 0.62

        Repeater {
            model: [
                { x: 10, y: 10, h: 18, v: 18 },
                { x: Math.max(10, root.width - 28), y: 10, h: 18, v: 18 },
                { x: 10, y: Math.max(10, root.height - 28), h: 18, v: 18 },
                { x: Math.max(10, root.width - 28), y: Math.max(10, root.height - 28), h: 18, v: 18 }
            ]

            Item {
                required property var modelData
                required property int index
                x: modelData.x
                y: modelData.y
                width: modelData.h
                height: modelData.v

                Rectangle {
                    x: parent.index === 0 || parent.index === 2 ? 0 : parent.width - width
                    y: parent.index < 2 ? 0 : parent.height - height
                    width: parent.width
                    height: 1
                    color: root.accentColor
                }

                Rectangle {
                    x: parent.index === 0 || parent.index === 2 ? 0 : parent.width - width
                    y: parent.index < 2 ? 0 : parent.height - height
                    width: 1
                    height: parent.height
                    color: root.accentColor
                }
            }
        }
    }

    Item {
        id: reticle
        anchors.centerIn: parent
        width: root.reticleSize
        height: root.reticleSize
        visible: root.showReticle
        opacity: root.reticleOpacity

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: "transparent"
            border.width: 1
            border.color: Theme.borderStrong
            opacity: 0.72
        }

        Rectangle {
            anchors.centerIn: parent
            width: parent.width * 0.58
            height: width
            radius: width / 2
            color: "transparent"
            border.width: 1
            border.color: root.accentColor
            opacity: 0.54
        }

        Rectangle {
            anchors.centerIn: parent
            width: parent.width * 1.38
            height: 1
            color: Theme.borderStrong
            opacity: 0.56
        }

        Rectangle {
            anchors.centerIn: parent
            width: 1
            height: parent.height * 1.38
            color: Theme.borderStrong
            opacity: 0.56
        }

        Repeater {
            model: [
                { x: 0.5, y: 0.24 },
                { x: 0.5, y: 0.76 },
                { x: 0.24, y: 0.5 },
                { x: 0.76, y: 0.5 }
            ]

            Rectangle {
                required property var modelData
                x: parent.width * modelData.x - width / 2
                y: parent.height * modelData.y - height / 2
                width: 7
                height: 1
                color: root.accentColor
            }
        }

        Rectangle {
            anchors.centerIn: parent
            width: 9
            height: 9
            color: "transparent"
            border.width: 1
            border.color: root.accentColor

            Rectangle {
                anchors.centerIn: parent
                width: 3
                height: 3
                color: root.accentColor
            }
        }
    }
}
