import QtQuick
import QtQuick.Controls
import com.lcy.theme
import com.lcy.algorithmManager
pragma ComponentBehavior: Bound

TextArea {
    id: root

    property bool invalid: false
    property string accessibleLabel: ""

    Accessible.name: accessibleLabel

    implicitHeight: 76
    color: enabled ? Theme.textPrimary : Theme.textMuted
    placeholderTextColor: Theme.textMuted
    selectionColor: Theme.selection
    selectedTextColor: Theme.textPrimary
    font.family: Theme.fontFamily
    font.pixelSize: Theme.fontBody
    leftPadding: Theme.inputPaddingH
    rightPadding: Theme.inputPaddingH
    topPadding: 8
    bottomPadding: 8
    wrapMode: TextEdit.Wrap
    horizontalAlignment: TextEdit.AlignLeft
    clip: true
    selectByMouse: true
    hoverEnabled: true

    ScriptHighlighter {
        textDocument: root.textDocument
        darkMode: Theme.darkMode
    }

    background: Rectangle {
        radius: Theme.controlRadius
        color: !root.enabled ? Theme.surfaceMuted
                              : root.activeFocus ? Theme.control : Theme.input
        border.width: 1
        border.color: root.invalid ? Theme.danger
                    : root.activeFocus ? Theme.accentLine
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
            height: root.activeFocus || root.invalid ? 1 : 0
            radius: 0
            color: root.invalid ? Theme.danger : Theme.accent
        }
    }
}
