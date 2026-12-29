pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../logic/StructuredValue.js" as StructuredValue

Popup {
    id: root

    property string titleText: Language.text("编辑 JSON 变量")
    property string contextText: ""
    property string errorText: ""

    signal applied(string compactText, var value)

    function openWith(title, context, text) {
        titleText = String(title || Language.text("编辑 JSON 变量"))
        contextText = String(context || "")
        errorText = ""
        editor.text = StructuredValue.prettyText(text)
        open()
        Qt.callLater(function() {
            if (visible)
                editor.forceActiveFocus()
        })
    }

    function applyEditor() {
        const parsed = StructuredValue.parseContainer(editor.text)
        if (!parsed.ok) {
            errorText = Language.text("JSON 值必须是合法的对象或数组")
            return false
        }
        const compact = StructuredValue.stringify(parsed.value, false)
        errorText = ""
        applied(compact, parsed.value)
        close()
        return true
    }

    modal: true
    padding: 18
    width: Math.min(720, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
    height: Math.min(580, (Overlay.overlay ? Overlay.overlay.height : 820) - 48)
    anchors.centerIn: Overlay.overlay
    closePolicy: Popup.CloseOnEscape

    FluentPopupTransition {
        id: popupTransition
        target: root
        riseDistance: 12
    }
    enter: popupTransition.enterTransition
    exit: popupTransition.exitTransition

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.color: Theme.borderStrong
        border.width: 1

        FluentElevation {
            level: "overlay"
            target: root
        }
    }

    contentItem: ColumnLayout {
        spacing: 12

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 3

            Label {
                Layout.fillWidth: true
                text: root.titleText
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }

            Label {
                Layout.fillWidth: true
                visible: root.contextText !== ""
                text: root.contextText
                color: Theme.textSecondary
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontCaption
                elide: Text.ElideRight
            }
        }

        Label {
            Layout.fillWidth: true
            text: Language.text("JSON 类型用于对象或数组；内容会作为结构化对象注入脚本，而不是字符串。")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            wrapMode: Text.WordWrap
        }

        ScrollView {
            id: editorScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 220
            clip: true
            ScrollBar.vertical: FluentScrollBar { }
            ScrollBar.horizontal: FluentScrollBar {
                policy: ScrollBar.AsNeeded
            }

            FluentTextArea {
                id: editor
                objectName: "jsonValueEditorText"
                width: Math.max(editorScroll.availableWidth,
                                contentWidth + leftPadding + rightPadding)
                height: Math.max(editorScroll.availableHeight,
                                 contentHeight + topPadding + bottomPadding)
                invalid: root.errorText !== ""
                accessibleLabel: root.titleText
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.NoWrap
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontBody
                selectByMouse: true
                persistentSelection: true
                onTextChanged: root.errorText = ""
                Keys.onPressed: function(event) {
                    if ((event.modifiers & (Qt.ControlModifier | Qt.MetaModifier)) !== 0
                            && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                        root.applyEditor()
                        event.accepted = true
                    }
                }
            }
        }

        Label {
            Layout.fillWidth: true
            visible: root.errorText !== ""
            text: root.errorText
            color: Theme.danger
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            wrapMode: Text.WordWrap
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Label {
                Layout.fillWidth: true
                text: Language.text("Ctrl/Cmd + Enter 应用")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
            }

            FluentButton {
                compact: true
                label: Language.text("取消")
                onClicked: root.close()
            }
            FluentButton {
                objectName: "jsonValueEditorApplyButton"
                compact: true
                kind: "primary"
                label: Language.text("应用")
                onClicked: root.applyEditor()
            }
        }
    }
}
