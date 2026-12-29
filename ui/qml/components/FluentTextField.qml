import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

TextField {
    id: root

    property bool compact: false
    property bool invalid: false
    property bool modified: false
    // 页面通过 FluentFieldLabel 已有可见标签时可留空；无可见标签处（如搜索框）
    // 填此属性给读屏器命名，描述自动取 placeholderText。
    property string accessibleLabel: ""

    Accessible.name: accessibleLabel
    Accessible.description: accessibleLabel !== "" ? placeholderText : ""

    Layout.maximumWidth: Theme.fieldMaxWidth
    implicitHeight: compact ? 28 : 32
    color: enabled ? Theme.textPrimary : Theme.textMuted
    placeholderTextColor: Theme.textMuted
    selectionColor: Theme.selection
    selectedTextColor: Theme.textPrimary
    font.family: Theme.fontFamily
    font.pixelSize: compact ? Theme.fontTable : Theme.fontBodyLarge
    leftPadding: Theme.inputPaddingH
    rightPadding: Theme.inputPaddingH
    topPadding: 0
    bottomPadding: 0
    horizontalAlignment: TextInput.AlignLeft
    verticalAlignment: TextInput.AlignVCenter
    clip: true
    selectByMouse: true
    hoverEnabled: true

    background: Rectangle {
        radius: Theme.controlRadius
        color: !root.enabled ? Theme.surfaceMuted
                              : root.activeFocus ? Theme.control : Theme.input
        border.width: 1
        border.color: root.invalid ? Theme.danger
                    : root.activeFocus ? Theme.accentLine
                    : root.modified ? Theme.warning
                    : root.hovered ? Theme.borderStrong : Theme.border
        opacity: root.enabled ? 1.0 : 0.65

        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: Theme.controlRadius
            anchors.rightMargin: Theme.controlRadius
            height: root.activeFocus || root.invalid || root.modified ? 1 : 0
            radius: 0
            color: root.invalid ? Theme.danger
                 : root.modified ? Theme.warning : Theme.accent
            opacity: root.enabled ? 1 : 0.55
        }
    }
}
