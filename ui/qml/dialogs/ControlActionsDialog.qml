pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"

Popup {
    id: root

    property var actions: ({})
    property var cameraManager: null
    property string editTarget: ""

    signal acceptedActions(var actions)

    modal: true
    padding: 0
    width: Math.min(920, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
    height: Math.min(660, (Overlay.overlay ? Overlay.overlay.height : 800) - 48)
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

    component ActionCard: Rectangle {
        id: card
        required property string titleText
        required property string fieldKey
        property alias text: editor.text
        Layout.fillWidth: true
        Layout.fillHeight: true
        color: Theme.surface
        radius: Theme.cardRadius
        border.width: 1
        border.color: Theme.border

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 8
            RowLayout {
                Layout.fillWidth: true
                Label {
                    Layout.fillWidth: true
                    text: card.titleText
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontBody
                    font.weight: Font.DemiBold
                }
                FluentButton {
                    compact: true
                    kind: "subtle"
                    iconName: "expand"
                    onClicked: {
                        root.editAction(card.titleText, card.text, card.fieldKey)
                    }
                }
            }
            FluentTextArea {
                id: editor
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 90
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontBody
                wrapMode: TextEdit.Wrap
            }
        }
    }

    function fieldFor(key) {
        if (key === "stopEntry") return stopEntryField
        if (key === "stopExit") return stopExitField
        if (key === "resumeEntry") return resumeEntryField
        return resumeExitField
    }

    function openWith(values, camera) {
        actions = values || ({})
        cameraManager = camera || null
        stopEntryField.text = String(actions.stopEntry || "")
        stopExitField.text = String(actions.stopExit || "")
        resumeEntryField.text = String(actions.resumeEntry || "")
        resumeExitField.text = String(actions.resumeExit || "")
        open()
    }

    function collectActions() {
        return {
            stopEntry: stopEntryField.text,
            stopExit: stopExitField.text,
            resumeEntry: resumeEntryField.text,
            resumeExit: resumeExitField.text
        }
    }

    function editAction(title, text, fieldKey) {
        editTarget = fieldKey
        actionEditor.openFor(title, text)
    }

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.color: Theme.borderStrong
        border.width: 1
    }
    // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
    FluentElevation {
        level: "overlay"
        target: root
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 18
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            FluentIconBadge {
                iconName: "control"
                size: 38
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Label {
                    text: Language.text("运行控制动作")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("停止：进入=暂停时执行，退出=继续前执行；恢复：进入=继续时执行，退出=暂停或停止前执行。脚本异步执行，不阻塞 UI。")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "close"
                onClicked: root.close()
            }
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: 2
            columnSpacing: 12
            rowSpacing: 12

            ActionCard {
                titleText: Language.text("停止进入动作")
                fieldKey: "stopEntry"
                id: stopEntryField
            }
            ActionCard {
                titleText: Language.text("停止退出动作")
                fieldKey: "stopExit"
                id: stopExitField
            }
            ActionCard {
                titleText: Language.text("恢复进入动作")
                fieldKey: "resumeEntry"
                id: resumeEntryField
            }
            ActionCard {
                titleText: Language.text("恢复退出动作")
                fieldKey: "resumeExit"
                id: resumeExitField
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            FluentButton { label: Language.text("取消"); onClicked: root.close() }
            FluentButton {
                label: Language.text("应用")
                kind: "primary"
                onClicked: {
                    root.acceptedActions(root.collectActions())
                    root.close()
                }
            }
        }
    }

    ScriptActionDialog {
        id: actionEditor
        cameraManager: root.cameraManager
        helperText: Language.text("放大编辑运行控制动作 · Esc 取消 · Ctrl/Cmd + Enter 保存")
        onAcceptedText: function(text) {
            var field = root.fieldFor(root.editTarget)
            if (field)
                field.text = text
        }
    }
}
