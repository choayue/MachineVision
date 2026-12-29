import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

Button {
    id: root

    property string label: ""
    property string glyph: ""
    property string iconName: ""
    property string kind: "secondary"
    property bool selected: false
    property bool compact: false
    property bool available: true

    // 本组件用自定义 label 显示文字（标准 text 恒空），读屏器名称须经此桥接：
    // 有 label 用 label；纯图标按钮退回 ToolTip 文本；两者都有时 ToolTip 作描述。
    Accessible.role: Accessible.Button
    Accessible.name: label !== "" ? label : ToolTip.text
    Accessible.description: label !== "" ? ToolTip.text : ""

    readonly property bool isPrimary: kind === "primary"
    readonly property bool isDanger: kind === "danger"
    readonly property bool isSubtle: kind === "subtle"
    // 禁用态的 primary 底会变成 Theme.control（亮色下是白色），
    // 因此内容颜色必须一起退回 muted，否则出现白底白字
    readonly property color contentColor: !enabled ? Theme.disabled
                                         : isPrimary ? Theme.textOnAccent
                                         : isDanger ? Theme.danger
                                         : selected ? Theme.accentBright : Theme.textPrimary

    enabled: available
    // 按下时轻微回弹，让所有按钮有一致的触感
    scale: root.down ? 0.975 : 1.0
    Behavior on scale { NumberAnimation { duration: Theme.motionFast; easing.type: Theme.easingEnter } }
    implicitWidth: contentRow.implicitWidth + (root.compact ? 20 : 24)
    implicitHeight: compact ? 30 : 36
    Layout.preferredHeight: implicitHeight
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    padding: 0

    background: Rectangle {
        radius: Theme.controlRadius
        color: {
            // 透明基准色用目标色的 alpha=0 版本，避免 ColorAnimation 从黑色透明
            // 插值导致 hover 时先闪一下深灰。
            const hoverClear = Qt.rgba(Theme.hover.r, Theme.hover.g, Theme.hover.b, 0)
            const dangerClear = Qt.rgba(Theme.dangerSoft.r, Theme.dangerSoft.g,
                                        Theme.dangerSoft.b, 0)
            if (!root.enabled) {
                if (root.isPrimary)
                    return Theme.disabledSurface
                return root.isSubtle ? hoverClear : Theme.control
            }
            if (root.isPrimary)
                return root.down ? Theme.accentPressed : root.hovered ? Theme.accentHover : Theme.accent
            if (root.isDanger)
                return root.down ? Theme.dangerSoft : root.hovered ? Theme.dangerSoft : dangerClear
            if (root.selected)
                return root.hovered ? Theme.accentSoft : Theme.selection
            if (root.isSubtle)
                return root.down ? Theme.pressed : root.hovered ? Theme.hover : hoverClear
            return root.down ? Theme.controlPressed : root.hovered ? Theme.controlHover : Theme.control
        }
        border.width: root.isSubtle ? 0 : 1
        border.color: {
            if (!root.enabled)
                return root.isPrimary ? "transparent" : Theme.border
            if (root.isPrimary)
                return root.down ? Theme.accentPressed : Theme.accent
            if (root.isDanger)
                return root.hovered || root.down ? Theme.danger : Theme.border
            if (root.selected)
                return Theme.accentBright
            return root.hovered || root.down ? Theme.borderStrong : Theme.border
        }
        opacity: root.enabled || root.isPrimary ? 1.0 : 0.56

        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

        // Fluent focus visual: 2px contrast ring outside the control and a 1px
        // opposite-colour ring inside it, so focus reads on light and dark.
        Rectangle {
            anchors.fill: parent
            anchors.margins: -(Theme.focusRingWidth + 1)
            radius: parent.radius + Theme.focusRingWidth + 1
            color: "transparent"
            visible: root.visualFocus && root.enabled
            border.width: Theme.focusRingWidth
            border.color: Theme.focusRingOuter
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -1
            radius: parent.radius + 1
            color: "transparent"
            visible: root.visualFocus && root.enabled
            border.width: Theme.focusRingInnerWidth
            border.color: Theme.focusRingInner
        }
    }

    contentItem: Item {
        // The control sizes contentItem to the padded area; centre the
        // icon+label group inside it so wide buttons do not spread them apart.
        RowLayout {
            id: contentRow
            anchors.centerIn: parent
            // 布局宽度不足时把内容限制在按钮背景内，避免长标签/图标溢出到
            // 相邻控件或卡片边框之外（hover 时尤其明显）
            width: Math.min(implicitWidth, parent.width)
            spacing: root.compact ? 6 : 7

            FluentIcon {
                visible: root.iconName !== ""
                name: root.iconName
                color: root.contentColor
                Layout.preferredWidth: root.compact ? 14 : 15
                Layout.preferredHeight: root.compact ? 14 : 15
            }

            Label {
                visible: root.glyph !== ""
                text: root.glyph
                color: root.contentColor
                font.family: Theme.fontFamily
                font.pixelSize: root.compact ? Theme.fontTable : Theme.fontControl
            }

            Label {
                visible: root.label !== ""
                Layout.fillWidth: true
                text: root.label
                color: root.contentColor
                font.family: Theme.fontFamily
                font.pixelSize: root.compact ? Theme.fontTable : Theme.fontControl
                font.weight: root.isPrimary ? Font.DemiBold : Font.Medium
                font.letterSpacing: 0.2
                elide: Text.ElideRight
            }
        }
    }
}
