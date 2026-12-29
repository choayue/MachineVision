import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import com.lcy.algorithmManager
import "../components"
pragma ComponentBehavior: Bound

Popup {
    id: root
    objectName: "scriptSnippetEditorDialog"

    property string snippetId: ""
    property bool isEditing: false
    property string errorMessage: ""
    property bool nameInvalid: false
    property bool codeInvalid: false

    signal saveRequested(var snippet)

    modal: true
    padding: 0
    width: Math.min(700, (Overlay.overlay ? Overlay.overlay.width : 1280) - 64)
    height: Math.min(600, (Overlay.overlay ? Overlay.overlay.height : 800) - 64)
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

    function openNew(initialCode) {
        snippetId = ""
        isEditing = false
        nameField.text = ""
        categoryField.text = ""
        descriptionField.text = ""
        codeArea.text = initialCode !== undefined && initialCode !== null
                        ? String(initialCode) : ""
        errorMessage = ""
        nameInvalid = false
        codeInvalid = false
        open()
        Qt.callLater(function() {
            if (root.visible)
                nameField.forceActiveFocus()
        })
    }

    function openEdit(snippet) {
        var item = snippet || ({})
        snippetId = item.id !== undefined && item.id !== null ? String(item.id) : ""
        isEditing = true
        nameField.text = item.name !== undefined && item.name !== null ? String(item.name) : ""
        categoryField.text = item.category !== undefined && item.category !== null
                             ? String(item.category) : ""
        descriptionField.text = item.description !== undefined && item.description !== null
                                ? String(item.description) : ""
        codeArea.text = item.code !== undefined && item.code !== null ? String(item.code) : ""
        errorMessage = ""
        nameInvalid = false
        codeInvalid = false
        open()
        Qt.callLater(function() {
            if (root.visible)
                nameField.forceActiveFocus()
        })
    }

    function showSaveError(message, nameConflict) {
        errorMessage = message ? String(message) : ""
        nameInvalid = Boolean(nameConflict)
    }

    function submit() {
        var name = nameField.text.trim()
        if (name === "") {
            nameInvalid = true
            errorMessage = Language.text("请输入片段名称。")
            nameField.forceActiveFocus()
            return
        }
        nameInvalid = false
        if (codeArea.text.trim() === "") {
            codeInvalid = true
            errorMessage = Language.text("请输入或粘贴代码。")
            codeArea.forceActiveFocus()
            return
        }
        codeInvalid = false
        errorMessage = ""
        saveRequested({
            id: snippetId,
            name: name,
            category: categoryField.text.trim(),
            description: descriptionField.text.trim(),
            code: codeArea.text
        })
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
        anchors.margins: 16
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            FluentIconBadge {
                iconName: "edit"
                size: 38
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Label {
                    Layout.fillWidth: true
                    text: root.isEditing ? Language.text("编辑片段") : Language.text("新建片段")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("片段保存在本机脚本目录，可在全局脚本和图像脚本中复用。")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }
            }

            FluentButton {
                objectName: "snippetEditorCloseButton"
                compact: true
                kind: "subtle"
                iconName: "close"
                ToolTip.text: Language.text("关闭")
                ToolTip.delay: 350
                onClicked: root.close()
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                ColumnLayout {
                    Layout.preferredWidth: Theme.fieldMediumWidth
                    Layout.maximumWidth: Theme.fieldMediumWidth
                    spacing: 4

                    FluentFieldLabel {
                        text: Language.text("名称") + " *"
                    }
                    FluentTextField {
                        id: nameField
                        objectName: "snippetNameField"
                        Layout.fillWidth: false
                        Layout.preferredWidth: Theme.fieldMediumWidth
                        Layout.maximumWidth: Theme.fieldMediumWidth
                        placeholderText: Language.text("例如：条码检测与判定")
                        invalid: root.nameInvalid
                        onTextEdited: {
                            if (root.nameInvalid)
                                root.nameInvalid = false
                            if (root.errorMessage !== "")
                                root.errorMessage = ""
                        }
                        onAccepted: root.submit()
                    }
                }

                ColumnLayout {
                    Layout.preferredWidth: Theme.fieldShortWidth
                    Layout.maximumWidth: Theme.fieldShortWidth
                    spacing: 4

                    FluentFieldLabel {
                        text: Language.text("分类（可选）")
                    }
                    FluentTextField {
                        id: categoryField
                        objectName: "snippetCategoryField"
                        Layout.fillWidth: false
                        Layout.preferredWidth: Theme.fieldShortWidth
                        Layout.maximumWidth: Theme.fieldShortWidth
                        placeholderText: Language.text("例如：图像检测")
                        onAccepted: root.submit()
                    }
                }

                Item { Layout.fillWidth: true }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4

                FluentFieldLabel {
                    text: Language.text("说明（可选）")
                }
                FluentTextField {
                    id: descriptionField
                    objectName: "snippetDescriptionField"
                    Layout.fillWidth: false
                    Layout.preferredWidth: Theme.fieldMaxWidth
                    Layout.maximumWidth: Theme.fieldMaxWidth
                    Layout.alignment: Qt.AlignLeft
                    placeholderText: Language.text("用途、输入或前置条件")
                    onAccepted: root.submit()
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 4

                FluentFieldLabel {
                    text: Language.text("代码") + " *"
                }

                Rectangle {
                    id: codeFrame
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 120
                    color: Theme.editor
                    radius: Theme.controlRadius
                    border.width: 1
                    border.color: root.codeInvalid ? Theme.danger
                                : codeArea.activeFocus ? Theme.accentLine
                                : codeArea.hovered ? Theme.borderStrong
                                : Theme.border

                    Behavior on border.color {
                        ColorAnimation { duration: Theme.motionFast }
                    }

                    ScrollView {
                        id: codeScroll
                        anchors.fill: parent
                        anchors.margins: 1
                        padding: 0
                        clip: true
                        contentWidth: availableWidth
                        background: null
                        ScrollBar.vertical: FluentScrollBar {
                            parent: codeScroll
                            x: codeScroll.mirrored ? 0 : codeScroll.width - width
                            y: codeScroll.topPadding
                            height: codeScroll.availableHeight
                        }

                        TextArea {
                            id: codeArea
                            objectName: "snippetCodeField"
                            width: codeScroll.availableWidth
                            height: Math.max(implicitHeight, codeScroll.availableHeight)
                            color: Theme.textPrimary
                            placeholderText: Language.text("粘贴或输入可复用的代码片段…")
                            placeholderTextColor: Theme.textMuted
                            selectionColor: Theme.selection
                            selectedTextColor: Theme.textPrimary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontBody
                            horizontalAlignment: TextEdit.AlignLeft
                            wrapMode: TextEdit.Wrap
                            selectByMouse: true
                            hoverEnabled: true
                            activeFocusOnTab: true
                            leftPadding: Theme.inputPaddingH
                            rightPadding: 18
                            topPadding: 10
                            bottomPadding: 10
                            background: null

                            ScriptHighlighter {
                                textDocument: codeArea.textDocument
                                darkMode: Theme.darkMode
                            }

                            onTextChanged: {
                                if (root.codeInvalid)
                                    root.codeInvalid = false
                                if (root.errorMessage !== "")
                                    root.errorMessage = ""
                            }
                        }
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.leftMargin: Theme.controlRadius
                        anchors.rightMargin: Theme.controlRadius
                        height: 2
                        radius: 1
                        visible: codeArea.activeFocus || root.codeInvalid
                        color: root.codeInvalid ? Theme.danger : Theme.accent
                    }
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 8

            Label {
                objectName: "snippetEditorError"
                Layout.fillWidth: true
                visible: root.errorMessage !== ""
                text: root.errorMessage
                color: Theme.danger
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.WordWrap
                Accessible.role: Accessible.AlertMessage
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item {
                    Layout.fillWidth: true
                }

                FluentButton {
                    objectName: "snippetCancelButton"
                    label: Language.text("取消")
                    onClicked: root.close()
                }
                FluentButton {
                    objectName: "snippetSaveButton"
                    label: Language.text("保存片段")
                    iconName: "save"
                    kind: "primary"
                    onClicked: root.submit()
                }
            }
        }
    }
}
