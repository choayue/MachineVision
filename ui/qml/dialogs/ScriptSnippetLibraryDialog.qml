import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.algorithmManager
import com.lcy.language
import com.lcy.theme
import "../components"
pragma ComponentBehavior: Bound

Popup {
    id: root
    objectName: "scriptSnippetLibraryDialog"

    property string initialCode: ""
    property string query: ""
    property string selectedId: ""
    property string feedbackText: ""
    property bool feedbackIsError: false
    property string deleteTargetId: ""

    signal insertRequested(string code)

    property var allSnippets: []

    readonly property var filteredSnippets: {
        var source = allSnippets
        var needle = String(query || "").trim().toLowerCase()
        if (needle === "")
            return source
        var result = []
        for (var i = 0; i < source.length; ++i) {
            var snippet = source[i]
            var haystack = (String(snippet.name || "") + "\n"
                            + String(snippet.category || "") + "\n"
                            + String(snippet.description || "") + "\n"
                            + String(snippet.code || "")).toLowerCase()
            if (haystack.indexOf(needle) >= 0)
                result.push(snippet)
        }
        return result
    }

    readonly property var selectedSnippet: snippetById(filteredSnippets, selectedId)

    modal: true
    padding: 0
    width: Math.min(920, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
    height: Math.min(620, (Overlay.overlay ? Overlay.overlay.height : 800) - 48)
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

    function snippetById(items, id) {
        if (!items)
            return null
        for (var i = 0; i < items.length; ++i) {
            if (String(items[i].id || "") === id)
                return items[i]
        }
        return null
    }

    function ensureSelection() {
        var items = snippetStore.snippets()
        if (items.length === 0) {
            selectedId = ""
            return
        }
        if (snippetById(items, selectedId) !== null)
            return
        selectedId = String(items[0].id || "")
    }

    function reloadSnippets() {
        allSnippets = snippetStore.snippets()
    }

    function openFor(code) {
        initialCode = code !== undefined && code !== null ? String(code) : ""
        query = ""
        feedbackText = ""
        feedbackIsError = false
        snippetStore.refresh()
        ensureSelection()
        open()
        Qt.callLater(function() {
            if (searchField && root.visible)
                searchField.forceActiveFocus()
        })
    }

    function selectSnippet(id) {
        var target = String(id || "")
        if (snippetById(filteredSnippets, target) === null)
            return
        selectedId = target
        feedbackText = ""
        feedbackIsError = false
    }

    function clearSearch() {
        query = ""
        feedbackText = ""
        feedbackIsError = false
        ensureSelection()
    }

    function createFromSelection() {
        editorDialog.openNew(initialCode)
    }

    function createBlank() {
        editorDialog.openNew("")
    }

    function editSelected() {
        if (!selectedSnippet)
            return
        editorDialog.openEdit(selectedSnippet)
    }

    function saveErrorMessage(errorCode) {
        switch (String(errorCode || "")) {
        case "nameRequired":
            return Language.text("请填写片段名称")
        case "codeRequired":
            return Language.text("片段代码不能为空")
        case "duplicateName":
            return Language.text("已存在同名片段，请更换名称")
        case "invalidId":
            return Language.text("片段标识无效，请重试")
        case "notFound":
            return Language.text("片段不存在或已被删除")
        default:
            return Language.text("保存失败，请检查片段目录是否可写")
        }
    }

    function saveFromEditor(snippet) {
        var result = snippetStore.saveSnippet(snippet || ({}))
        if (!result || !result.ok) {
            var errorCode = result ? String(result.error || "") : ""
            editorDialog.showSaveError(saveErrorMessage(errorCode),
                                       errorCode === "duplicateName"
                                       || errorCode === "nameRequired")
            return
        }
        var savedId = String(result.id || "")
        query = ""
        selectedId = savedId
        feedbackIsError = false
        feedbackText = Language.text("片段已保存")
        editorDialog.close()
    }

    function insertSelected() {
        if (!selectedSnippet)
            return
        insertRequested(String(selectedSnippet.code || ""))
        close()
    }

    function copySelected() {
        if (!selectedSnippet)
            return
        clipboardHelper.text = String(selectedSnippet.code || "")
        clipboardHelper.selectAll()
        clipboardHelper.copy()
        feedbackIsError = false
        feedbackText = Language.text("已复制到剪贴板")
    }

    function deleteSelected() {
        if (!selectedSnippet)
            return
        deleteTargetId = String(selectedSnippet.id || "")
        deleteDialog.open()
    }

    function confirmDelete() {
        var targetId = deleteTargetId !== "" ? deleteTargetId : selectedId
        if (targetId === "") {
            deleteDialog.close()
            return
        }
        var position = -1
        for (var i = 0; i < filteredSnippets.length; ++i) {
            if (String(filteredSnippets[i].id || "") === targetId) {
                position = i
                break
            }
        }
        var removed = snippetStore.removeSnippet(targetId)
        deleteTargetId = ""
        deleteDialog.close()
        if (!removed) {
            feedbackIsError = true
            feedbackText = Language.text("删除失败")
            return
        }
        var remaining = filteredSnippets
        if (remaining.length > 0) {
            var nextIndex = position < 0 ? 0 : Math.min(position, remaining.length - 1)
            selectedId = String(remaining[nextIndex].id || "")
        } else {
            selectedId = ""
        }
        feedbackIsError = false
        feedbackText = Language.text("片段已删除")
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
                iconName: "copy"
                size: 38
                Accessible.ignored: true
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Label {
                    Layout.fillWidth: true
                    text: Language.text("片段库")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("把常用代码整理成片段，在全局脚本和图像脚本中随时插入。")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
            }

            FluentButton {
                objectName: "snippetLibraryCloseButton"
                compact: true
                kind: "subtle"
                iconName: "close"
                ToolTip.text: Language.text("关闭")
                ToolTip.delay: 350
                onClicked: root.close()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: 36

                FluentTextField {
                    id: searchField
                    objectName: "snippetSearchField"
                    anchors.fill: parent
                    leftPadding: 36
                    text: root.query
                    placeholderText: Language.text("搜索片段名称、分类或代码…")
                    accessibleLabel: Language.text("搜索片段")
                    onTextEdited: {
                        root.query = text
                        root.feedbackText = ""
                        root.feedbackIsError = false
                    }
                    Keys.onEscapePressed: function(event) {
                        if (searchField.text !== "")
                            root.clearSearch()
                        else
                            root.close()
                        event.accepted = true
                    }
                }

                FluentIcon {
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16
                    height: 16
                    name: "search"
                    color: Theme.textMuted
                    Accessible.ignored: true
                }
            }

            FluentButton {
                objectName: "saveSelectionSnippetButton"
                visible: root.initialCode.trim() !== ""
                kind: "primary"
                iconName: "save"
                label: Language.text("保存所选")
                onClicked: root.createFromSelection()
            }
            FluentButton {
                objectName: "newSnippetButton"
                kind: "secondary"
                iconName: "plus"
                label: Language.text("新建片段")
                onClicked: root.createBlank()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 12

            ScriptSnippetListPanel {
                Layout.preferredWidth: 246
                Layout.minimumWidth: 246
                Layout.maximumWidth: 246
                Layout.fillHeight: true
                allSnippets: root.allSnippets
                filteredSnippets: root.filteredSnippets
                selectedId: root.selectedId
                queryText: root.query
                hasInitialCode: root.initialCode.trim() !== ""
                onSnippetActivated: function(id) { root.selectSnippet(id) }
                onSaveSelectionRequested: root.createFromSelection()
                onNewSnippetRequested: root.createBlank()
                onClearSearchRequested: root.clearSearch()
            }

            ScriptSnippetDetailPanel {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumWidth: 0
                allSnippets: root.allSnippets
                filteredSnippets: root.filteredSnippets
                selectedSnippet: root.selectedSnippet
                feedbackText: root.feedbackText
                feedbackIsError: root.feedbackIsError
                onInsertClicked: root.insertSelected()
                onCopyClicked: root.copySelected()
                onEditClicked: root.editSelected()
                onDeleteClicked: root.deleteSelected()
            }
        }
    }

    TextEdit {
        id: clipboardHelper
        visible: false
        width: 1
        height: 1
        readOnly: true
    }

    ScriptSnippetStore {
        id: snippetStore
        objectName: "scriptSnippetStore"
        onRevisionChanged: root.reloadSnippets()
    }

    ScriptSnippetEditorDialog {
        id: editorDialog
        onSaveRequested: function(snippet) { root.saveFromEditor(snippet) }
    }

    Popup {
        id: deleteDialog
        objectName: "scriptSnippetDeleteDialog"

        readonly property var targetSnippet: root.snippetById(root.allSnippets,
                                                              root.deleteTargetId)

        modal: true
        padding: 0
        width: Math.min(420, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

        enter: Transition {
            NumberAnimation { property: "opacity"; from: 0; to: 1
                              duration: Theme.motionFast; easing.type: Theme.easingEnter }
        }
        exit: Transition {
            NumberAnimation { property: "opacity"; from: 1; to: 0
                              duration: Theme.motionFast; easing.type: Theme.easingExit }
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
            target: deleteDialog
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                FluentIconBadge {
                    iconName: "warning"
                    tone: "danger"
                    size: 38
                    Accessible.ignored: true
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("删除片段？")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("将从本机片段库删除该片段，且无法恢复：")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: deleteNameLabel.implicitHeight + 20
                color: Theme.surface
                radius: Theme.controlRadius
                border.width: 1
                border.color: Theme.border

                Label {
                    id: deleteNameLabel
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    text: deleteDialog.targetSnippet
                          ? String(deleteDialog.targetSnippet.name || "") : ""
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontBody
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item {
                    Layout.fillWidth: true
                }

                FluentButton {
                    objectName: "snippetCancelDeleteButton"
                    label: Language.text("取消")
                    onClicked: deleteDialog.close()
                }
                FluentButton {
                    objectName: "snippetConfirmDeleteButton"
                    kind: "danger"
                    iconName: "clear"
                    label: Language.text("删除")
                    onClicked: root.confirmDelete()
                }
            }
        }
    }
}
