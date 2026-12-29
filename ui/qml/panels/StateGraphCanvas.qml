pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import com.lcy.language
import com.lcy.theme
import "../components"
import "../logic/StateGraphRouting.js" as GraphRouting

// 状态机图画布：网格、迁移连线、状态节点与空状态提示。
// 通过 page 属性访问页面模型与交互函数（选中、拖动、迁移）。
Flickable {
    id: canvasRoot
    objectName: "stateGraphCanvas"

    property var page: null
    // 视图适配：状态图超出视口时按比例缩小以完整展示；缩放不低于可读下限，
    // 超出下限时用自动平移把选中节点保持在视口内。
    property real viewScale: 1.0
    property bool fitPending: false
    readonly property real fitPadding: 16
    readonly property real minFitScale: 0.58
    readonly property string selectedStateId: page ? String(page.selectedStateId || "") : ""
    readonly property int stateCount: page && page.stateModelRef
                                     ? page.stateModelRef.count : 0

    clip: true
    contentWidth: graphSurface.width * viewScale
    contentHeight: graphSurface.height * viewScale
    boundsBehavior: Flickable.StopAtBounds

    ScrollBar.horizontal: FluentScrollBar { }
    ScrollBar.vertical: FluentScrollBar { }

    onWidthChanged: scheduleFit()
    onHeightChanged: scheduleFit()
    onStateCountChanged: scheduleFit()
    onPageChanged: scheduleFit()
    onSelectedStateIdChanged: {
        if (selectedStateId !== "") {
            Qt.callLater(function() {
                canvasRoot.ensureStateVisible(canvasRoot.selectedStateId)
            })
        }
    }
    Component.onCompleted: scheduleFit()

    function scheduleFit() {
        if (fitPending)
            return
        fitPending = true
        Qt.callLater(function() {
            canvasRoot.fitPending = false
            canvasRoot.fitToContent()
        })
    }

    function contentBounds() {
        if (!page || !page.stateModelRef || page.stateModelRef.count === 0)
            return null
        var bounds = {
            minX: Infinity, minY: Infinity,
            maxX: -Infinity, maxY: -Infinity
        }
        var states = page.stateModelRef
        for (var i = 0; i < states.count; ++i) {
            var state = states.get(i)
            var x = Number(state.nodeX || 0)
            var y = Number(state.nodeY || 0)
            bounds.minX = Math.min(bounds.minX, x)
            bounds.minY = Math.min(bounds.minY, y)
            bounds.maxX = Math.max(bounds.maxX, x + GraphRouting.nodeWidth)
            bounds.maxY = Math.max(bounds.maxY, y + GraphRouting.nodeHeight)
        }
        if (page.transitionModelRef) {
            for (var t = 0; t < page.transitionModelRef.count; ++t) {
                var route = page.transitionRoute(t)
                if (!route || !route.points)
                    continue
                for (var p = 0; p < route.points.length; ++p) {
                    var point = route.points[p]
                    bounds.minX = Math.min(bounds.minX, point.x)
                    bounds.minY = Math.min(bounds.minY, point.y)
                    bounds.maxX = Math.max(bounds.maxX, point.x)
                    bounds.maxY = Math.max(bounds.maxY, point.y)
                }
            }
        }
        // 迁移标签画在竖直段右侧/水平段上方，预留文字宽度与呼吸空间。
        bounds.maxX += 28
        bounds.minY -= 16
        return bounds
    }

    function clampContentX(value, scale) {
        var maxX = Math.max(0, graphSurface.width * scale - width)
        return Math.max(0, Math.min(maxX, value))
    }

    function clampContentY(value, scale) {
        var maxY = Math.max(0, graphSurface.height * scale - height)
        return Math.max(0, Math.min(maxY, value))
    }

    function centerOnBounds(bounds, scale) {
        if (!bounds || width <= 0 || height <= 0)
            return
        var scaledWidth = (bounds.maxX - bounds.minX) * scale
        var scaledHeight = (bounds.maxY - bounds.minY) * scale
        var targetX = bounds.minX * scale + (scaledWidth - width) / 2
        var targetY = bounds.minY * scale + (scaledHeight - height) / 2
        contentX = clampContentX(targetX, scale)
        contentY = clampContentY(targetY, scale)
    }

    function fitToContent() {
        if (width <= 0 || height <= 0)
            return
        var bounds = contentBounds()
        if (!bounds) {
            viewScale = 1.0
            contentX = 0
            contentY = 0
            return
        }
        var boundsWidth = Math.max(1, bounds.maxX - bounds.minX)
        var boundsHeight = Math.max(1, bounds.maxY - bounds.minY)
        var availWidth = Math.max(40, width - fitPadding * 2)
        var availHeight = Math.max(40, height - fitPadding * 2)
        var scale = Math.min(1.0, availWidth / boundsWidth, availHeight / boundsHeight)
        scale = Math.max(minFitScale, Math.floor(scale * 100) / 100)
        viewScale = scale
        centerOnBounds(bounds, scale)
        // 缩放被下限截断时图仍大于视口：把当前选中节点拉回可见区域。
        if (boundsWidth * scale > width + 0.5
                || boundsHeight * scale > height + 0.5) {
            if (selectedStateId !== "")
                ensureStateVisible(selectedStateId)
        }
    }

    function ensureStateVisible(stateId) {
        if (!page || stateId === "" || width <= 0 || height <= 0)
            return
        var states = page.stateModelRef
        if (!states)
            return
        var state = null
        for (var i = 0; i < states.count; ++i) {
            if (states.get(i).stateId === stateId) {
                state = states.get(i)
                break
            }
        }
        if (!state)
            return
        var margin = 24
        var left = Number(state.nodeX || 0) * viewScale
        var top = Number(state.nodeY || 0) * viewScale
        var right = left + GraphRouting.nodeWidth * viewScale
        var bottom = top + GraphRouting.nodeHeight * viewScale
        var targetX = contentX
        if (right > contentX + width - margin)
            targetX = right - width + margin
        else if (left < contentX + margin)
            targetX = left - margin
        var targetY = contentY
        if (bottom > contentY + height - margin)
            targetY = bottom - height + margin
        else if (top < contentY + margin)
            targetY = top - margin
        contentX = clampContentX(targetX, viewScale)
        contentY = clampContentY(targetY, viewScale)
    }

    Item {
        id: graphSurface
        width: 2200
        height: 1400
        transformOrigin: Item.TopLeft
        scale: canvasRoot.viewScale

        Rectangle {
            anchors.fill: parent
            color: Theme.canvas
        }

        // 对齐参考线：拖动节点靠近其它节点同一行/列时显示
        Rectangle {
            x: canvasRoot.page.snapGuideX
            y: 0
            width: 1
            height: parent.height
            color: Theme.accent
            opacity: 0.65
            visible: canvasRoot.page.snapGuideX >= 0
            z: 1.1
        }
        Rectangle {
            x: 0
            y: canvasRoot.page.snapGuideY
            width: parent.width
            height: 1
            color: Theme.accent
            opacity: 0.65
            visible: canvasRoot.page.snapGuideY >= 0
            z: 1.1
        }

        Canvas {
            id: transitionCanvas
            anchors.fill: parent
            z: 1

            property int graphRevision: canvasRoot.page.revision
            // 画布随视图缩放时反向补偿字号与线宽，保证迁移标签和箭头在屏幕上
            // 仍保持可读尺寸，而不是跟着节点一起缩小到看不清。
            property real viewScale: canvasRoot.viewScale
            // Canvas 不会自动响应 Theme.darkMode 的颜色变化，必须显式重绘，
            // 否则切换主题后会保留上一套主题的网格/连线颜色。
            property bool themeDarkMode: Theme.darkMode
            onGraphRevisionChanged: requestPaint()
            onViewScaleChanged: requestPaint()
            onThemeDarkModeChanged: requestPaint()
            Component.onCompleted: requestPaint()

            onPaint: {
                var ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)

                // Mission Control 点阵背景：只保留低对比参考点，避免线网喧宾夺主。
                ctx.fillStyle = Theme.graphGrid
                for (var gy = 12; gy < height; gy += 24) {
                    for (var gx = 12; gx < width; gx += 24)
                        ctx.fillRect(gx, gy, 1.4, 1.4)
                }

                for (var i = 0; i < canvasRoot.page.transitionModelRef.count; ++i) {
                    var route = canvasRoot.page.transitionRoute(i)
                    if (!route)
                        continue
                    var transition = canvasRoot.page.transitionModelRef.get(i)
                    var points = route.points
                    var selected = transition.transitionId === canvasRoot.page.selectedTransitionId
                    var highlight = canvasRoot.page.connectFromId === transition.fromState
                    var inverseScale = 1 / Math.max(0.1, canvasRoot.viewScale)

                    ctx.strokeStyle = selected ? Theme.warning
                        : (highlight ? Theme.accent : Theme.borderStrong)
                    ctx.fillStyle = ctx.strokeStyle
                    ctx.lineWidth = (selected ? 2.5 : 1.5) * inverseScale
                    ctx.beginPath()
                    ctx.moveTo(points[0].x, points[0].y)
                    for (var p = 1; p < points.length; ++p)
                        ctx.lineTo(points[p].x, points[p].y)
                    ctx.stroke()

                    // 箭头方向取最后一段（正交线，因此一定是 0/90/180/270 度）
                    var last = points[points.length - 1]
                    var prev = points[points.length - 2]
                    var angle = Math.atan2(last.y - prev.y, last.x - prev.x)
                    var arrowSize = 8 * inverseScale
                    ctx.beginPath()
                    ctx.moveTo(last.x, last.y)
                    ctx.lineTo(last.x - arrowSize * Math.cos(angle - Math.PI / 6),
                               last.y - arrowSize * Math.sin(angle - Math.PI / 6))
                    ctx.lineTo(last.x - arrowSize * Math.cos(angle + Math.PI / 6),
                               last.y - arrowSize * Math.sin(angle + Math.PI / 6))
                    ctx.closePath()
                    ctx.fill()

                    var label = GraphRouting.labelPosition(route)
                    var fontSize = Math.max(Theme.fontCaption,
                                            Math.round(Theme.fontCaption * inverseScale))
                    ctx.font = fontSize + 'px "' + Theme.fontFamily + '"'
                    ctx.fillStyle = selected ? Theme.warning : Theme.textSecondary
                    const labelWidth = ctx.measureText(transition.eventName).width
                    if (route.orientation === "horizontal"
                            && Math.abs(points[1].y - points[2].y) < 0.5) {
                        const left = Math.min(points[0].x, points[3].x)
                        const right = Math.max(points[0].x, points[3].x)
                        if (labelWidth + 8 * inverseScale <= right - left) {
                            label.x = (left + right - labelWidth) / 2
                        } else {
                            label.x = left + 4 * inverseScale
                            label.y = points[0].y - GraphRouting.nodeHeight / 2
                                      - 8 * inverseScale
                        }
                    }
                    ctx.fillText(transition.eventName, label.x, label.y)
                }
            }
        }

        // 连线命中区域：整张画布可点击选线，右键直接删除。
        // 放在 Canvas 之上、连线拖动把手/状态节点之下，不抢占节点交互。
        MouseArea {
            id: transitionHitArea
            anchors.fill: parent
            z: 1.2
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            hoverEnabled: true

            property int contextTransitionIndex: -1

            function distanceToSegment(px, py, a, b) {
                var dx = b.x - a.x
                var dy = b.y - a.y
                var lengthSquared = dx * dx + dy * dy
                if (lengthSquared === 0)
                    return Math.hypot(px - a.x, py - a.y)
                var t = Math.max(0, Math.min(1,
                            ((px - a.x) * dx + (py - a.y) * dy) / lengthSquared))
                return Math.hypot(px - (a.x + t * dx), py - (a.y + t * dy))
            }

            function transitionAt(x, y) {
                var best = -1
                var bestDistance = 12
                for (var i = 0; i < canvasRoot.page.transitionModelRef.count; ++i) {
                    var route = canvasRoot.page.transitionRoute(i)
                    if (!route)
                        continue
                    for (var p = 1; p < route.points.length; ++p) {
                        var distance = distanceToSegment(x, y, route.points[p - 1],
                                                         route.points[p])
                        if (distance <= bestDistance) {
                            bestDistance = distance
                            best = i
                        }
                    }
                }
                return best
            }

            onClicked: function(mouse) {
                var index = transitionAt(mouse.x, mouse.y)
                if (index < 0) {
                    if (mouse.button === Qt.LeftButton)
                        canvasRoot.page.selectedTransitionId = ""
                    return
                }
                var transition = canvasRoot.page.transitionModelRef.get(index)
                canvasRoot.page.selectedTransitionId = transition.transitionId
                canvasRoot.page.revision += 1
                if (mouse.button === Qt.RightButton) {
                    contextTransitionIndex = index
                    transitionMenu.x = mouse.x
                    transitionMenu.y = mouse.y
                    transitionMenu.open()
                }
            }
        }

        Menu {
            id: transitionMenu
            width: 188
            padding: 4

            background: Rectangle {
                color: Theme.surfaceRaised
                radius: Theme.radiusXLarge
                border.width: 1
                border.color: Theme.borderStrong
            }

            FluentMenuItem {
                text: Language.text("删除迁移")
                enabled: transitionHitArea.contextTransitionIndex >= 0
                onClicked: {
                    var index = transitionHitArea.contextTransitionIndex
                    if (index >= 0 && index < canvasRoot.page.transitionModelRef.count) {
                        var id = canvasRoot.page.transitionModelRef.get(index).transitionId
                        canvasRoot.page.removeTransition(id)
                    }
                }
            }
            FluentMenuItem {
                text: Language.text("恢复默认连线路径")
                enabled: transitionHitArea.contextTransitionIndex >= 0
                onClicked: {
                    canvasRoot.page.resetTransitionRoute(
                                transitionHitArea.contextTransitionIndex)
                }
            }
        }

        // 连线中间段拖动把手：水平路由拖左右、竖直路由拖上下，双击恢复默认
        Repeater {
            model: canvasRoot.page.transitionModelRef

            delegate: Item {
                id: routeHandle
                required property int index
                required property string transitionId

                readonly property var route: {
                    canvasRoot.page.revision
                    return canvasRoot.page.transitionRoute(routeHandle.index)
                }
                readonly property bool horizontalRoute: route !== null
                                                      && route.orientation === "horizontal"

                x: route !== null ? route.drag.x : -1000
                y: route !== null ? route.drag.y : -1000
                width: route !== null ? route.drag.width : 0
                height: route !== null ? route.drag.height : 0
                z: 1.5

                Rectangle {
                    anchors.fill: parent
                    color: Theme.accentSoft
                    opacity: routeHover.containsMouse
                             || canvasRoot.page.selectedTransitionId === routeHandle.transitionId
                             ? 0.35 : 0.0
                    radius: Theme.controlRadius
                }

                MouseArea {
                    id: routeHover
                    anchors.fill: parent
                    hoverEnabled: true
                    preventStealing: true
                    cursorShape: routeHandle.horizontalRoute
                                 ? Qt.SizeHorCursor : Qt.SizeVerCursor

                    property point pressPoint: Qt.point(0, 0)
                    property real startOffset: 0
                    property bool routeDragged: false

                    onPressed: function(mouse) {
                        canvasRoot.page.selectedTransitionId = routeHandle.transitionId
                        canvasRoot.page.revision += 1
                        pressPoint = mapToItem(graphSurface, mouse.x, mouse.y)
                        startOffset = canvasRoot.page.transitionRouteOffset(routeHandle.index)
                        routeDragged = false
                    }
                    onPositionChanged: function(mouse) {
                        if (!pressed || !routeHandle.route)
                            return
                        var current = mapToItem(graphSurface, mouse.x, mouse.y)
                        var delta = routeHandle.horizontalRoute
                                ? current.x - pressPoint.x
                                : current.y - pressPoint.y
                        if (Math.abs(delta) < 2 && !routeDragged)
                            return
                        routeDragged = true
                        canvasRoot.page.setTransitionRouteOffset(routeHandle.index,
                                                                 startOffset + delta)
                    }
                    onReleased: {
                        if (routeDragged)
                            canvasRoot.page.markDirty("已调整连线路径")
                    }
                    onDoubleClicked: canvasRoot.page.resetTransitionRoute(routeHandle.index)
                }
            }
        }

        Repeater {
            model: canvasRoot.page.stateModelRef
            delegate: StateNode {
                id: stateNode
                required property string stateId
                required property string title
                required property real nodeX
                required property real nodeY
                required property bool arrayEnabled
                required property int arrayPointCount

                nodeId: stateNode.stateId
                nodeTitle: stateNode.title
                positionX: stateNode.nodeX
                positionY: stateNode.nodeY
                selected: stateNode.stateId === canvasRoot.page.selectedStateId
                initialState: stateNode.stateId === canvasRoot.page.initialId
                activeState: stateNode.stateId === canvasRoot.page.activeStateId
                             || (canvasRoot.page.activeStateIds
                                 && canvasRoot.page.activeStateIds.indexOf(stateNode.stateId) >= 0)
                connectionSource: stateNode.stateId === canvasRoot.page.connectFromId
                arrayEnabled: stateNode.arrayEnabled
                arrayPointCount: stateNode.arrayPointCount
                snapPosition: function(id, x, y) {
                    return canvasRoot.page.snapStatePosition(id, x, y)
                }
                onNodeClicked: function(id) { canvasRoot.page.selectState(id) }
                onNodeMoved: function(id, x, y) { canvasRoot.page.moveState(id, x, y) }
                onNodeDragFinished: canvasRoot.page.clearSnapGuides()
            }
        }

        FluentEmptyState {
            x: canvasRoot.contentX + Math.max(0, (canvasRoot.width - width) / 2)
            y: canvasRoot.contentY + Math.max(0, (canvasRoot.height - height) / 2)
            width: Math.min(380, Math.max(0, canvasRoot.width - 48))
            visible: canvasRoot.page && canvasRoot.page.stateModelRef.count === 0
            iconName: "state"
            title: Language.text("还没有状态")
            description: Language.text("点击「新增状态」添加第一个状态节点")
        }
    }
}
