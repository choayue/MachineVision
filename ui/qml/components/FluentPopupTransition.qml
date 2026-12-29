import QtQuick
import com.lcy.theme
pragma ComponentBehavior: Bound

// Fluent 浮层过渡：入场「淡入 + 上浮 + 轻微放大」，退场「淡出 + 轻微下沉」。
// 只动 transform 与 opacity（GPU 合成），不动 width/height，避免重排。
// 所有 Popup 都应使用这一组过渡，保证全应用浮层手感一致。
//
// 实现说明（Qt 6.10 实测结论，勿轻易改动）：
// - Popup 没有 transform 属性，只有 x/y/z/opacity/scale/transformOrigin。
// - 用 anchors.centerIn 定位的 Popup 会忽略对 Popup.y 的动画，所以不能靠
//   动画 Popup.y 来上浮；而且 y: 定位的 Popup 在 aboutToShow 时定位尚未
//   应用，取到的 y 是 0，动画终点会算错。
// - 可行做法：给 background 与 contentItem 各挂一个 Translate 并同步动画，
//   两者一起位移，背景与内容不会错位，也不受 Popup 定位方式影响。
// - Popup 自身的 scale / opacity 动画在所有定位方式下都有效。
Item {
    id: root

    // 上浮距离（px）与缩放幅度，弹窗越大浮得越少。
    property real riseDistance: 12
    property real scaleFrom: 0.98

    readonly property int enterDuration: Theme.motionNormal
    readonly property int exitDuration: Theme.motionFast

    // 目标弹窗：由使用方赋值。
    property var target: null

    // 上浮位移：背景与内容共用同一个数值，保证同步。
    property real rise: 0

    // 入场：减速曲线，元素“到达”而不是突然出现。
    readonly property Transition enterTransition: Transition {
        ParallelAnimation {
            NumberAnimation {
                target: root.target
                property: "opacity"
                from: 0
                to: 1
                duration: root.enterDuration
                easing.type: Theme.easingEnter
            }
            NumberAnimation {
                target: root.target
                property: "scale"
                from: root.scaleFrom
                to: 1.0
                duration: root.enterDuration
                easing.type: Theme.easingEnter
            }
            NumberAnimation {
                target: root
                property: "rise"
                from: root.riseDistance
                to: 0
                duration: root.enterDuration
                easing.type: Theme.easingEnter
            }
        }
    }

    // 退场：加速曲线，元素“离开”而不是凭空消失。
    readonly property Transition exitTransition: Transition {
        ParallelAnimation {
            NumberAnimation {
                target: root.target
                property: "opacity"
                from: 1
                to: 0
                duration: root.exitDuration
                easing.type: Theme.easingExit
            }
            NumberAnimation {
                target: root.target
                property: "scale"
                from: 1.0
                to: root.scaleFrom
                duration: root.exitDuration
                easing.type: Theme.easingExit
            }
            NumberAnimation {
                target: root
                property: "rise"
                from: 0
                to: -6
                duration: root.exitDuration
                easing.type: Theme.easingExit
            }
        }
    }

    // 背景层位移。
    property var backgroundLift: Translate {
        id: backgroundTranslate
        y: root.rise
    }

    // 内容层位移。
    // 必须与背景层用不同的 Transform 实例：一个 QQuickTransform 同时只能
    // 绑定一个 item，共用实例会导致其中一层没有真正位移。
    property var contentLift: Translate {
        id: contentTranslate
        y: root.rise
    }

    // 把位移挂到弹窗的背景与内容上。
    // Popup 自身没有 transform 属性，只能分别给这两个子项挂。
    function attachLift() {
        if (!target)
            return
        if (target.background)
            target.background.transform = [root.backgroundLift]
        if (target.contentItem)
            target.contentItem.transform = [root.contentLift]
    }

    Component.onCompleted: attachLift()

    Connections {
        target: root.target
        function onBackgroundChanged() {
            root.attachLift()
        }
        function onContentItemChanged() {
            root.attachLift()
        }
    }
}
