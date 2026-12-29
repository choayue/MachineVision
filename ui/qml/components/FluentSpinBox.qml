import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

SpinBox {
    id: root

    // 端口、寄存器地址等数值不要千分位分组（15020 不能显示成 15,020）
    locale: Qt.locale("C")

    property bool compact: false

    Layout.maximumWidth: Theme.fieldMaxWidth
    implicitHeight: compact ? 28 : 32
    // 与 FluentTextField / FluentComboBox / FluentTextArea 使用同一左内边距；
    // 右内边距只在这里留出加减按钮区域，contentItem 不再重复叠加 padding，
    // 否则 88px 数值框留给数字的宽度不足，1883 这样的端口号会被裁掉首位。
    padding: 0
    leftPadding: Theme.inputPaddingH
    rightPadding: 30
    topPadding: 0
    bottomPadding: 0
    editable: true
    font.family: Theme.fontFamily
    font.pixelSize: compact ? Theme.fontTable : Theme.fontBodyLarge
    hoverEnabled: true

    background: Rectangle {
        radius: Theme.controlRadius
        color: !root.enabled ? Theme.surfaceMuted : Theme.input
        border.width: 1
        border.color: root.activeFocus ? Theme.accentLine
                    : root.hovered ? Theme.borderStrong : Theme.border
        opacity: root.enabled ? 1.0 : 0.65

        Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: Theme.controlRadius
            anchors.rightMargin: Theme.controlRadius
            height: root.activeFocus ? 1 : 0
            radius: 0
            color: Theme.accent
        }
    }

    contentItem: TextInput {
        id: valueInput

        leftPadding: 0
        rightPadding: 0
        text: root.textFromValue(root.value, root.locale)
        color: root.enabled ? Theme.textPrimary : Theme.textMuted
        font: root.font
        horizontalAlignment: TextInput.AlignLeft
        verticalAlignment: TextInput.AlignVCenter
        clip: true
        selectByMouse: true
        readOnly: !root.editable
        validator: root.validator
        inputMethodHints: Qt.ImhFormattedNumbersOnly

        onEditingFinished: {
            root.value = root.valueFromText(text, root.locale)
            text = root.textFromValue(root.value, root.locale)
        }

        Connections {
            target: root
            function onValueChanged() {
                if (!valueInput.activeFocus)
                    valueInput.text = root.textFromValue(root.value, root.locale)
            }
        }
    }

    up.indicator: Rectangle {
        x: root.width - width - 1
        y: 1
        width: 22
        height: (root.height - 3) / 2
        color: root.up.pressed ? Theme.controlPressed
                              : root.up.hovered ? Theme.controlHover : "transparent"
        radius: Theme.radiusSmall

        FluentIcon {
            anchors.centerIn: parent
            width: 10
            height: 10
            name: "chevronUp"
            color: root.enabled ? Theme.textSecondary : Theme.textMuted
        }
    }

    down.indicator: Rectangle {
        x: root.width - width - 1
        y: root.height / 2 + 0.5
        width: 22
        height: (root.height - 3) / 2
        color: root.down.pressed ? Theme.controlPressed
                                : root.down.hovered ? Theme.controlHover : "transparent"
        radius: Theme.radiusSmall

        FluentIcon {
            anchors.centerIn: parent
            width: 10
            height: 10
            name: "chevronDown"
            color: root.enabled ? Theme.textSecondary : Theme.textMuted
        }
    }
}
