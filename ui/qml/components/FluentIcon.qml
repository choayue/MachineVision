import QtQuick
import QtQuick.Shapes
import com.lcy.theme
import "../logic/IconCatalog.js" as IconCatalog
pragma ComponentBehavior: Bound

Item {
    id: root

    // Shape 图标在 Flickable/ScrollView 裁剪边缘会越界绘制；离屏层让裁剪严格生效。
    layer.enabled: true

    property string name: ""
    property color color: Theme.textPrimary
    // 保留旧接口以兼容现有调用；Fluent 图标路径自身已包含线条粗细。
    property real strokeWidth: 1.8
    readonly property string svgPath: IconCatalog.glyph(name)

    implicitWidth: 16
    implicitHeight: 16

    Item {
        id: opticalBox
        anchors.centerIn: parent
        width: Math.min(root.width, root.height)
        height: width

        Shape {
            width: 24
            height: 24
            scale: opticalBox.width / 24
            transformOrigin: Item.TopLeft
            visible: root.svgPath !== ""
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: root.color
                strokeColor: "transparent"
                fillRule: ShapePath.WindingFill

                PathSvg {
                    path: root.svgPath
                }
            }
        }
    }
}
