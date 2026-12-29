import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import com.lcy.algorithmManager
import "../components"
import "../logic/ScriptParameterAssist.js" as Assist
pragma ComponentBehavior: Bound

// 动作脚本放大编辑：用于状态进入/退出、迁移动作等长脚本。
Popup {
    id: root

    property string dialogTitle: ""
    property string scriptText: ""
    property string helperText: Language.text("放大编辑动作脚本 · Esc 取消 · Ctrl/Cmd + Enter 保存")
    property var cameraManager: null
    property var activeAssistCall: ({})
    property var returnFocusItem: null
    signal acceptedText(string text)

    modal: true
    padding: 0
    readonly property real viewportWidth: Overlay.overlay ? Overlay.overlay.width : 1280
    readonly property real viewportHeight: Overlay.overlay ? Overlay.overlay.height : 800
    width: Math.min(Math.max(760, viewportWidth * 0.72), Math.max(0, viewportWidth - Theme.spacingLg * 2))
    height: Math.min(Math.max(520, viewportHeight * 0.78), Math.max(0, viewportHeight - Theme.spacingLg * 2))
    anchors.centerIn: Overlay.overlay
    closePolicy: Popup.CloseOnEscape
    focus: true

    // 统一浮层过渡：淡入 + 上浮 + 轻微放大
    FluentPopupTransition {
        id: popupTransition
        target: root
        riseDistance: 14
    }
    enter: popupTransition.enterTransition
    exit: popupTransition.exitTransition

    function openFor(title, text) {
        dialogTitle = title
        scriptText = text || ""
        editor.text = scriptText
        var overlay = Overlay.overlay
        var win = overlay ? overlay.Window.window : null
        returnFocusItem = win ? win.activeFocusItem : null
        open()
    }

    function acceptAndClose() {
        if (!root.opened)
            return
        root.acceptedText(editor.text)
        root.close()
    }

    onOpened: editor.forceActiveFocus()
    onClosed: {
        if (returnFocusItem && returnFocusItem.visible)
            returnFocusItem.forceActiveFocus()
        returnFocusItem = null
    }

    Shortcut {
        enabled: root.opened
        sequence: "Ctrl+Return"
        onActivated: root.acceptAndClose()
    }

    Shortcut {
        enabled: root.opened
        sequence: "Meta+Return"
        onActivated: root.acceptAndClose()
    }

    function assistImagePath() {
        if (!cameraManager)
            return ""
        var names = cameraManager.cameraNames()
        if (names.length === 0)
            return ""
        return String(cameraManager.cameraInfo(names[0]).imagePath || "")
    }

    function tryOpenParameterAssist(x, y) {
        var position = editor.positionAt(x, y)
        var call = Assist.callInfoAt(editor.text, position)
        if (!call)
            return
        activeAssistCall = call
        parameterDialog.openFor(call.kind, call.values, assistImagePath(),
                                cameraManager,
                                cameraManager && cameraManager.cameraNames().length > 0
                                ? cameraManager.cameraNames()[0] : "")
    }

    function applyParameterAssist(values) {
        if (!activeAssistCall || activeAssistCall.start === undefined)
            return
        var replacement = Assist.formatCall(activeAssistCall, values)
        editor.remove(replacement.start, replacement.end)
        editor.insert(replacement.start, replacement.text)
        editor.cursorPosition = replacement.start + replacement.text.length
        editor.forceActiveFocus()
        activeAssistCall = ({})
    }

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.color: Theme.borderStrong
        border.width: 1
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 18
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            FluentIconBadge {
                iconName: "scripts"
                size: 38
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Label {
                    Layout.fillWidth: true
                    text: root.dialogTitle
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: root.helperText
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "functions"
                label: Language.text("函数")
                onClicked: actionHelpDialog.open()
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "close"
                onClicked: root.close()
            }
        }

        // 用 TextArea 而不是只读 TextEdit，保证可以直接编辑并保持语法高亮
        ScrollView {
            id: editorScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical: FluentScrollBar { }

            TextArea {
                id: editor
                objectName: "scriptActionEditor"
                width: editorScroll.availableWidth
                text: root.scriptText
                color: Theme.textPrimary
                selectionColor: Theme.selection
                selectedTextColor: Theme.textPrimary
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontBody
                horizontalAlignment: TextEdit.AlignLeft
                wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                selectByMouse: true
                leftPadding: Theme.inputPaddingH
                rightPadding: 12
                topPadding: 10
                bottomPadding: 10
                background: Rectangle {
                    color: Theme.editor
                    radius: Theme.cardRadius
                    border.color: editor.activeFocus ? Theme.accentLine : Theme.border
                    border.width: 1

                    Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: Theme.controlRadius
                    anchors.rightMargin: Theme.controlRadius
                    height: editor.activeFocus ? 2 : 0
                    radius: 1
                    color: Theme.accent
                }
                }

                ScriptHighlighter {
                    textDocument: editor.textDocument
                    darkMode: Theme.darkMode
                }
                TapHandler {
                    onTapped: function(eventPoint) {
                        editor.forceActiveFocus()
                        root.tryOpenParameterAssist(eventPoint.position.x,
                                                    eventPoint.position.y)
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: Language.text("行数：") + editor.lineCount
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
            }
            FluentButton {
                label: Language.text("取消")
                onClicked: root.close()
            }
            FluentButton {
                objectName: "scriptActionSaveButton"
                label: Language.text("保存")
                kind: "primary"
                onClicked: root.acceptAndClose()
            }
        }
    }

    ScriptHelpDialog {
        id: actionHelpDialog
    }

    ScriptParameterDialog {
        id: parameterDialog
        onAcceptedValues: function(values) { root.applyParameterAssist(values) }
    }
}
