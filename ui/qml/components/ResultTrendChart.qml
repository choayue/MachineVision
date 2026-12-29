pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme

Item {
    id: root

    property var points: []
    property real lowerLimit: Number.NaN
    property real upperLimit: Number.NaN
    property real centerLine: Number.NaN
    property real specificationLower: Number.NaN
    property real specificationUpper: Number.NaN
    property real specificationTarget: Number.NaN
    property string unit: ""

    readonly property int pointCount: points ? points.length : 0
    readonly property bool hasSpecificationLimits: finite(specificationLower)
                                                    || finite(specificationUpper)

    function finite(value) {
        return value !== undefined && value !== null && isFinite(Number(value))
    }

    function plotGeometry() {
        return { left: 48, right: 14, top: 16, bottom: 30,
                 width: Math.max(1, width - 62), height: Math.max(1, height - 46) }
    }

    function valueRange() {
        var values = []
        for (var i = 0; i < pointCount; ++i) {
            var value = Number(points[i].value)
            if (isFinite(value))
                values.push(value)
        }
        if (finite(lowerLimit))
            values.push(Number(lowerLimit))
        if (finite(upperLimit))
            values.push(Number(upperLimit))
        if (finite(centerLine))
            values.push(Number(centerLine))
        if (finite(specificationLower))
            values.push(Number(specificationLower))
        if (finite(specificationUpper))
            values.push(Number(specificationUpper))
        if (finite(specificationTarget))
            values.push(Number(specificationTarget))
        if (values.length === 0)
            return { minimum: 0, maximum: 1 }

        var minimum = values[0]
        var maximum = values[0]
        for (var j = 1; j < values.length; ++j) {
            minimum = Math.min(minimum, values[j])
            maximum = Math.max(maximum, values[j])
        }
        var span = maximum - minimum
        if (span <= 0.0000001) {
            span = Math.max(1, Math.abs(maximum) * 0.02)
            minimum -= span / 2
            maximum += span / 2
        } else {
            var padding = span * 0.1
            minimum -= padding
            maximum += padding
        }
        return { minimum: minimum, maximum: maximum }
    }

    function pointX(index) {
        var geometry = plotGeometry()
        if (pointCount <= 1)
            return geometry.left + geometry.width / 2
        return geometry.left + geometry.width * index / (pointCount - 1)
    }

    function pointY(value) {
        var geometry = plotGeometry()
        var range = valueRange()
        var span = Math.max(0.0000001, range.maximum - range.minimum)
        return geometry.top + geometry.height * (1 - (Number(value) - range.minimum) / span)
    }

    function formatTick(value) {
        var magnitude = Math.abs(Number(value))
        if (magnitude >= 1000)
            return Number(value).toFixed(0)
        if (magnitude >= 100)
            return Number(value).toFixed(1)
        if (magnitude >= 1)
            return Number(value).toFixed(2)
        return Number(value).toFixed(4)
    }

    Canvas {
        id: chart
        anchors.fill: parent
        property bool themeDarkMode: Theme.darkMode
        onThemeDarkModeChanged: requestPaint()

        Connections {
            target: root
            function onPointsChanged() { chart.requestPaint() }
            function onLowerLimitChanged() { chart.requestPaint() }
            function onUpperLimitChanged() { chart.requestPaint() }
            function onCenterLineChanged() { chart.requestPaint() }
            function onSpecificationLowerChanged() { chart.requestPaint() }
            function onSpecificationUpperChanged() { chart.requestPaint() }
            function onSpecificationTargetChanged() { chart.requestPaint() }
        }

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        Component.onCompleted: requestPaint()

        onPaint: {
            var ctx = getContext("2d")
            var geometry = root.plotGeometry()
            var range = root.valueRange()
            ctx.clearRect(0, 0, width, height)

            ctx.strokeStyle = Theme.graphGrid.toString()
            ctx.lineWidth = 1
            for (var gx = 0; gx <= 4; ++gx) {
                var gridX = geometry.left + geometry.width * gx / 4
                ctx.beginPath()
                ctx.moveTo(gridX, geometry.top)
                ctx.lineTo(gridX, geometry.top + geometry.height)
                ctx.stroke()
            }
            for (var gy = 0; gy <= 4; ++gy) {
                var gridY = geometry.top + geometry.height * gy / 4
                ctx.beginPath()
                ctx.moveTo(geometry.left, gridY)
                ctx.lineTo(geometry.left + geometry.width, gridY)
                ctx.stroke()
            }

            ctx.fillStyle = Theme.textMuted.toString()
            ctx.font = Theme.fontCaption + 'px "' + Theme.fontFamily + '"'
            ctx.textAlign = "right"
            ctx.textBaseline = "middle"
            for (var tick = 0; tick <= 4; ++tick) {
                var tickValue = range.maximum - (range.maximum - range.minimum) * tick / 4
                var tickY = geometry.top + geometry.height * tick / 4
                ctx.fillText(root.formatTick(tickValue), geometry.left - 7, tickY)
            }

            function drawLimit(value, color, pattern, lineWidth) {
                if (!root.finite(value))
                    return
                var y = root.pointY(value)
                if (y < geometry.top || y > geometry.top + geometry.height)
                    return
                ctx.save()
                ctx.strokeStyle = color
                ctx.lineWidth = lineWidth || 1.2
                ctx.setLineDash(pattern || [])
                ctx.beginPath()
                ctx.moveTo(geometry.left, y)
                ctx.lineTo(geometry.left + geometry.width, y)
                ctx.stroke()
                ctx.restore()
            }

            // 控制限、规格限与中心线使用不同颜色和线型，避免统计控制边界
            // 与工程规格边界被误读为同一组阈值。
            drawLimit(root.specificationUpper, Theme.danger.toString(), [7, 4], 1.4)
            drawLimit(root.specificationLower, Theme.danger.toString(), [7, 4], 1.4)
            drawLimit(root.specificationTarget, Theme.data.toString(), [2, 3], 1)
            drawLimit(root.upperLimit, Theme.data.toString(), [2, 3], 1.2)
            drawLimit(root.lowerLimit, Theme.data.toString(), [2, 3], 1.2)
            drawLimit(root.centerLine, Theme.warning.toString(), [], 1.2)

            if (root.pointCount === 0)
                return

            ctx.strokeStyle = Theme.accent.toString()
            ctx.lineWidth = 1.7
            ctx.beginPath()
            for (var i = 0; i < root.pointCount; ++i) {
                var value = Number(root.points[i].value)
                if (!isFinite(value))
                    continue
                var x = root.pointX(i)
                var y = root.pointY(value)
                if (i === 0)
                    ctx.moveTo(x, y)
                else
                    ctx.lineTo(x, y)
            }
            ctx.stroke()

            for (var p = 0; p < root.pointCount; ++p) {
                var pointValue = Number(root.points[p].value)
                if (!isFinite(pointValue))
                    continue
                var pointX = root.pointX(p)
                var pointY = root.pointY(pointValue)
                ctx.beginPath()
                ctx.fillStyle = root.points[p].out_of_spec === true
                        || root.points[p].ok === false
                        ? Theme.danger.toString() : Theme.accent.toString()
                ctx.arc(pointX, pointY, root.pointCount > 80 ? 2 : 3.2, 0, Math.PI * 2)
                ctx.fill()
            }

            ctx.fillStyle = Theme.textMuted.toString()
            ctx.textBaseline = "top"
            if (root.pointCount > 0) {
                ctx.textAlign = "left"
                ctx.fillText(String(root.points[0].label || ""), geometry.left,
                             geometry.top + geometry.height + 8)
                ctx.textAlign = "right"
                ctx.fillText(String(root.points[root.pointCount - 1].label || ""),
                             geometry.left + geometry.width, geometry.top + geometry.height + 8)
            }
        }
    }

    Label {
        anchors.centerIn: parent
        visible: root.pointCount === 0
        text: Language.text("暂无趋势数据")
        color: Theme.textMuted
        font.pixelSize: Theme.fontBody
    }

    RowLayout {
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: 9
        Rectangle { Layout.preferredWidth: 16; Layout.preferredHeight: 2; color: Theme.accent }
        Label { text: Language.text("实测"); color: Theme.textMuted; font.pixelSize: Theme.fontCaption }
        Rectangle { Layout.preferredWidth: 16; Layout.preferredHeight: 2; color: Theme.warning }
        Label { text: Language.text("中心线"); color: Theme.textMuted; font.pixelSize: Theme.fontCaption }
        Rectangle { Layout.preferredWidth: 16; Layout.preferredHeight: 2; color: Theme.data }
        Label { text: Language.text("控制限"); color: Theme.textMuted; font.pixelSize: Theme.fontCaption }
        Rectangle {
            visible: root.hasSpecificationLimits
            Layout.preferredWidth: 16
            Layout.preferredHeight: 2
            color: Theme.danger
        }
        Label {
            visible: root.hasSpecificationLimits
            text: Language.text("规格限")
            color: Theme.textMuted
            font.pixelSize: Theme.fontCaption
        }
    }
}
