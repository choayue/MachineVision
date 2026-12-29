import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
pragma ComponentBehavior: Bound

Item {
    id: root

    width: 196
    height: 90

    property string nodeId: ""
    property string nodeTitle: ""
    // 位置属性刻意不叫 nodeX/nodeY：委托里 required property nodeX/nodeY 必须
    // 与 ListModel 角色同名，重名会让委托位置绑定失效。
    property real positionX: 0
    property real positionY: 0
    property bool selected: false
    property bool initialState: false
    property bool activeState: false
    property bool connectionSource: false
    property bool arrayEnabled: false
    property int arrayPointCount: 0
    // 拖动时由页面提供吸附函数：返回 { x, y }；null 表示不吸附
    property var snapPosition: null

    signal nodeClicked(string nodeId)
    signal nodeMoved(string nodeId, real x, real y)
    signal nodeDragFinished()

    x: positionX
    y: positionY
    z: 2

    Rectangle {
        id: body
        anchors.fill: parent
        radius: Theme.cardRadius
        color: root.activeState ? Theme.successSoft : (hoverArea.containsMouse ? Theme.surfaceRaised : Theme.panel)
        border.width: root.selected || root.activeState || root.connectionSource ? 2 : 1
        border.color: root.activeState ? Theme.success
                     : (root.connectionSource ? Theme.warning
                     : (root.selected ? Theme.accent : Theme.border))

        scale: root.activeState ? 1.015 : 1.0
        Behavior on scale { NumberAnimation { duration: Theme.motionFast; easing.type: Theme.easingEnter } }
        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 3
            topLeftRadius: Theme.cardRadius
            topRightRadius: Theme.cardRadius
            color: root.activeState ? Theme.success : Theme.accentBright
        }

        Label {
            id: titleLabel
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: 14
            anchors.rightMargin: root.arrayEnabled ? 70 : 14
            anchors.topMargin: 17
            text: Language.text(root.nodeTitle)
            color: Theme.textPrimary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSubtitle
            font.weight: Font.DemiBold
            elide: Text.ElideRight
        }

        Label {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.leftMargin: 14
            anchors.bottomMargin: 14
            text: root.nodeId
            color: Theme.textMuted
            font.family: Theme.fontFamilyMono
            font.pixelSize: Theme.fontMicro
            elide: Text.ElideRight
            width: parent.width - (initialBadge.visible ? 90 : 28)
        }

        Rectangle {
            id: initialBadge
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: 12
            anchors.bottomMargin: 10
            width: 46
            height: 22
            radius: Theme.controlRadius
            visible: root.initialState
            color: Theme.accentSoft
            border.color: Theme.accent
            border.width: 1

            Label {
                anchors.centerIn: parent
                text: "INIT"
                color: Theme.accentBright
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontMicro
                font.weight: Font.DemiBold
            }
        }

        Rectangle {
            id: arrayBadge
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.rightMargin: 10
            anchors.topMargin: 9
            width: 64
            height: 20
            radius: Theme.controlRadius
            visible: root.arrayEnabled
            color: Theme.accentSoft
            border.color: Theme.accent
            border.width: 1

            Label {
                anchors.centerIn: parent
                text: "ARRAY " + root.arrayPointCount
                color: Theme.accentBright
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontMicro
                font.weight: Font.DemiBold
            }
        }

        Rectangle {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.rightMargin: root.arrayEnabled ? 75 : 12
            anchors.topMargin: 14
            width: 7
            height: 7
            radius: 3.5
            color: root.activeState ? Theme.success : Theme.textMuted
        }
    }

    MouseArea {
        id: hoverArea
        anchors.fill: parent
        hoverEnabled: true
        // 拖动节点时必须阻止外层 Flickable 抢走拖拽（否则节点会抖动/拖不动）
        preventStealing: true
        cursorShape: Qt.OpenHandCursor

        // 以父坐标计算位移：鼠标跟随移动中的 item 时，mouse.x 是相对自身坐标，
        // 直接拿它做增量会形成反馈回路，节点就会抖或粘住。
        property point pressPoint: Qt.point(0, 0)
        property real startX: 0
        property real startY: 0
        property bool dragStarted: false

        onPressed: function(mouse) {
            pressPoint = mapToItem(root.parent, mouse.x, mouse.y)
            startX = root.positionX
            startY = root.positionY
            dragStarted = false
            root.nodeClicked(root.nodeId)
            cursorShape = Qt.ClosedHandCursor
        }

        onPositionChanged: function(mouse) {
            if (!pressed || !root.parent)
                return
            var current = mapToItem(root.parent, mouse.x, mouse.y)
            var dx = current.x - pressPoint.x
            var dy = current.y - pressPoint.y
            // 小于 3px 视为点击，避免选中状态时轻微抖动就改坐标
            if (!dragStarted && Math.abs(dx) + Math.abs(dy) < 3)
                return
            dragStarted = true
            var nextX = Math.max(0, Math.min(root.parent.width - root.width,
                                             startX + dx))
            var nextY = Math.max(0, Math.min(root.parent.height - root.height,
                                             startY + dy))
            if (root.snapPosition) {
                var snapped = root.snapPosition(root.nodeId, nextX, nextY)
                if (snapped) {
                    nextX = snapped.x
                    nextY = snapped.y
                }
            }
            root.positionX = nextX
            root.positionY = nextY
            root.nodeMoved(root.nodeId, nextX, nextY)
        }

        onReleased: {
            cursorShape = Qt.OpenHandCursor
            root.nodeDragFinished()
        }
        onCanceled: {
            cursorShape = Qt.OpenHandCursor
            root.nodeDragFinished()
        }
    }
}
