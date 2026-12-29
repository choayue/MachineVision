pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme

ComboBox {
    id: root

    property bool compact: false
    property bool modified: false
    property bool invalid: false
    property var textFormatter: null
    property string accessibleLabel: ""
    property real popupMinimumWidth: 0
    signal textEdited(string text)

    Accessible.role: Accessible.ComboBox
    Accessible.name: accessibleLabel

    Layout.maximumWidth: Theme.fieldMaxWidth
    function formattedText(value) {
        var text = value === undefined || value === null ? "" : String(value)
        return textFormatter ? String(textFormatter(text)) : text
    }

    implicitHeight: compact ? 28 : 32
    font.family: Theme.fontFamily
    font.pixelSize: compact ? Theme.fontTable : Theme.fontBodyLarge
    leftPadding: Theme.inputPaddingH
    rightPadding: 32
    hoverEnabled: true

    contentItem: Item {
        // ComboBox 的 contentItem 已经由控件按 leftPadding/rightPadding 摆放，
        // 这里再加一层 padding 会让文字比 TextField/SpinBox 多缩进 10px。
        implicitWidth: Math.max(displayTextItem.implicitWidth, contentInput.implicitWidth)
        implicitHeight: Math.max(displayTextItem.implicitHeight, contentInput.implicitHeight)

        Text {
            id: displayTextItem
            anchors.fill: parent
            visible: !root.editable
            text: root.displayText
            color: root.enabled ? Theme.textPrimary : Theme.textMuted
            font: root.font
            horizontalAlignment: Text.AlignLeft
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }

        TextInput {
            id: contentInput

            anchors.fill: parent
            visible: root.editable
            text: root.editable ? root.editText : ""
            color: root.enabled ? Theme.textPrimary : Theme.textMuted
            font: root.font
            horizontalAlignment: TextInput.AlignLeft
            verticalAlignment: Text.AlignVCenter
            clip: true
            enabled: root.editable
            readOnly: !root.editable
            selectByMouse: true
            activeFocusOnTab: root.editable
            onTextEdited: {
                root.editText = text
                root.textEdited(text)
            }
            onAccepted: root.accepted()
        }
    }

    indicator: FluentIcon {
        x: root.width - width - 10
        y: (root.height - height) / 2
        width: 14
        height: 14
        name: "chevronDown"
        color: root.enabled ? Theme.textSecondary : Theme.textMuted
        rotation: root.popup.visible ? 180 : 0

        Behavior on rotation { NumberAnimation { duration: Theme.motionFast } }
    }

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
            height: root.activeFocus || root.modified || root.invalid ? 1 : 0
            radius: 0
            color: root.invalid ? Theme.danger
                 : root.modified ? Theme.warning : Theme.accent
        }
    }

    popup: Popup {
        id: popupRoot
        y: root.height + 4
        // 统一浮层过渡：淡入 + 上浮 + 轻微放大
        FluentPopupTransition {
            id: popupTransition
            target: popupRoot
            riseDistance: 12
        }
        enter: popupTransition.enterTransition
        exit: popupTransition.exitTransition
        width: Math.max(root.width, root.popupMinimumWidth)
        implicitHeight: Math.min(contentItem.implicitHeight + 8, 280)
        padding: 4

        contentItem: ListView {
            clip: true
            implicitHeight: contentHeight
            model: root.delegateModel
            currentIndex: root.highlightedIndex
            ScrollIndicator.vertical: ScrollIndicator { }
        }

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.radiusXLarge
            border.width: 1
            border.color: Theme.borderStrong
        }
    }

    delegate: ItemDelegate {
        id: item

        required property int index
        required property var modelData

        readonly property string itemText: root.textRole === ""
                                            ? String(modelData || "")
                                            : String(modelData ? modelData[root.textRole] || "" : "")

        width: ListView.view ? ListView.view.width : root.width
        height: 28
        highlighted: root.highlightedIndex === index
        padding: 0

        contentItem: Text {
            leftPadding: 12
            rightPadding: 12
            text: root.formattedText(item.itemText)
            color: Theme.textPrimary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontControl
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }

        background: Rectangle {
            radius: Theme.controlRadius
            color: item.highlighted ? Theme.selection
                                    : item.hovered ? Theme.hover : "transparent"
        }
    }
}
