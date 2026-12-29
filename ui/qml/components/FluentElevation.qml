import QtQuick
pragma ComponentBehavior: Bound

// 全站浮层采用无光晕的工业平面层级：靠 1px 语义边框、surface 色阶和模态遮罩
// 分隔，不再用多层外扩描边模拟投影（大尺寸弹窗上会形成明显灰色环带）。
// 保留组件名与参数，避免各弹窗调用点引入无意义的纯重命名；该层始终不绘制。
Item {
    id: root

    property string level: "flyout"
    property int verticalOffset: 0
    property color shadowColor: "transparent"
    property var target: null

    width: 0
    height: 0
    visible: false
    Accessible.ignored: true
}
