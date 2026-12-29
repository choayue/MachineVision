pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.authManager
import com.lcy.language
import com.lcy.theme
import "../components"

Popup {
    id: root
    objectName: "roleManagementDialog"

    property string selectedRoleId: ""
    property string previousRoleId: ""
    property bool creating: false
    property string draftLabel: ""
    property string draftDescription: ""
    property var draftCapabilities: ({})
    property var roleList: []
    property var capabilityRows: []
    property string feedbackText: ""
    property bool feedbackIsError: false
    property string confirmAction: ""
    property bool syncing: false

    readonly property var selectedRole: findRole(selectedRoleId)
    readonly property bool selectedBuiltIn: selectedRole.builtIn === true
    readonly property bool selectedRetired: selectedRole.retired === true
    readonly property int customCount: countCustomRoles()
    readonly property int retiredCount: countRetiredRoles()
    readonly property int selectedCapabilityCount: countSelectedCapabilities()

    function findRole(roleId) {
        for (var i = 0; i < roleList.length; ++i) {
            if (String(roleList[i].roleId || roleList[i].id || "")
                    === String(roleId || ""))
                return roleList[i]
        }
        return ({})
    }

    function countCustomRoles() {
        var total = 0
        for (var i = 0; i < roleList.length; ++i) {
            if (roleList[i].builtIn !== true && roleList[i].retired !== true)
                ++total
        }
        return total
    }

    function countRetiredRoles() {
        var total = 0
        for (var i = 0; i < roleList.length; ++i) {
            if (roleList[i].retired === true)
                ++total
        }
        return total
    }

    function buildCapabilityRows(catalog) {
        const rows = []
        var previousGroup = ""
        for (var i = 0; i < catalog.length; ++i) {
            const item = catalog[i] || ({})
            const group = String(item.group || "")
            rows.push({
                id: String(item.id || ""),
                group: group,
                label: String(item.label || ""),
                description: String(item.description || ""),
                firstInGroup: group !== previousGroup
            })
            previousGroup = group
        }
        return rows
    }

    function countSelectedCapabilities() {
        var total = 0
        for (var i = 0; i < capabilityRows.length; ++i) {
            const id = String(capabilityRows[i].id || "")
            if (id !== "roles.manage" && draftCapabilities[id] === true)
                ++total
        }
        return total
    }

    function clearFeedback() {
        feedbackText = ""
        feedbackIsError = false
    }

    function setFeedback(message, isError) {
        feedbackText = String(message || "")
        feedbackIsError = isError === true
    }

    function loadDraft(role) {
        syncing = true
        draftLabel = String(role.label || "")
        draftDescription = String(role.description || "")
        const selected = ({})
        const capabilities = role.capabilities || []
        for (var i = 0; i < capabilities.length; ++i)
            selected[String(capabilities[i])] = true
        draftCapabilities = selected
        labelField.text = draftLabel
        descriptionField.text = draftDescription
        syncing = false
    }

    function refreshRoles() {
        const active = AuthManager.roles() || []
        const historical = AuthManager.historicalRoles() || []
        const combined = []
        for (var i = 0; i < active.length; ++i)
            combined.push(active[i])
        for (var j = 0; j < historical.length; ++j)
            combined.push(historical[j])
        roleList = combined
        if (capabilityRows.length === 0) {
            capabilityRows = buildCapabilityRows(
                AuthManager.capabilityCatalog() || [])
        }
    }

    function selectRole(roleId) {
        const role = findRole(roleId)
        if (role.roleId === undefined)
            return
        creating = false
        selectedRoleId = String(role.roleId)
        confirmAction = ""
        loadDraft(role)
    }

    function openDialog() {
        refreshRoles()
        clearFeedback()
        confirmAction = ""
        creating = false
        if (roleList.length > 0) {
            const exists = findRole(selectedRoleId).roleId !== undefined
            selectRole(exists ? selectedRoleId
                              : String(roleList[0].roleId || ""))
        } else {
            startNew()
        }
        open()
    }

    function startNew() {
        previousRoleId = selectedRoleId
        creating = true
        selectedRoleId = ""
        confirmAction = ""
        clearFeedback()
        syncing = true
        draftLabel = ""
        draftDescription = ""
        draftCapabilities = ({})
        labelField.text = ""
        descriptionField.text = ""
        syncing = false
        Qt.callLater(function() {
            labelField.forceActiveFocus()
        })
    }

    function startDuplicate() {
        const role = findRole(selectedRoleId)
        if (role.roleId === undefined)
            return
        previousRoleId = selectedRoleId
        creating = true
        selectedRoleId = ""
        confirmAction = ""
        clearFeedback()
        syncing = true
        draftLabel = String(role.label || "") + " " + Language.text("副本")
        draftDescription = String(role.description || "")
        const selected = ({})
        const capabilities = role.capabilities || []
        for (var i = 0; i < capabilities.length; ++i) {
            if (String(capabilities[i]) !== "roles.manage")
                selected[String(capabilities[i])] = true
        }
        draftCapabilities = selected
        labelField.text = draftLabel
        descriptionField.text = draftDescription
        syncing = false
        Qt.callLater(function() {
            labelField.forceActiveFocus()
        })
    }

    function toggleCapability(capabilityId, enabled) {
        if (syncing)
            return
        const next = ({})
        for (const key in draftCapabilities)
            next[key] = draftCapabilities[key]
        next[String(capabilityId)] = enabled === true
        draftCapabilities = next
    }

    function saveSelected() {
        clearFeedback()
        const label = String(draftLabel || "").trim()
        if (label === "") {
            setFeedback(Language.text("角色名称不能为空"), true)
            return
        }
        const capabilities = []
        for (var i = 0; i < capabilityRows.length; ++i) {
            const capability = String(capabilityRows[i].id || "")
            if (capability !== "roles.manage"
                    && draftCapabilities[capability] === true)
                capabilities.push(capability)
        }
        const description = String(draftDescription || "").trim()
        const result = creating
                ? AuthManager.createRole(label, description, capabilities)
                : AuthManager.updateRole(selectedRoleId, label, description,
                                         capabilities)
        if (!result || result.ok !== true) {
            setFeedback(String((result && result.error)
                               || AuthManager.lastError
                               || Language.text("角色保存失败")), true)
            return
        }
        const savedId = String(result.roleId || selectedRoleId)
        refreshRoles()
        creating = false
        selectRole(savedId)
        setFeedback(Language.text("角色已保存"), false)
    }

    function requestDelete() {
        if (creating || selectedBuiltIn)
            return
        confirmAction = "delete"
    }

    function confirmDelete() {
        const retiredId = selectedRoleId
        const result = AuthManager.removeRole(selectedRoleId)
        if (!result || result.ok !== true) {
            setFeedback(String((result && result.error)
                               || AuthManager.lastError
                               || Language.text("角色删除失败")), true)
            confirmAction = ""
            return
        }
        confirmAction = ""
        refreshRoles()
        selectRole(retiredId)
        setFeedback(Language.text("角色已删除；历史模板与审计引用已保留"), false)
    }

    function closeDialog() {
        confirmAction = ""
        close()
    }

    modal: true
    padding: 0
    width: Math.min(1000, (Overlay.overlay ? Overlay.overlay.width : 1280) - 32)
    height: Math.min(700, (Overlay.overlay ? Overlay.overlay.height : 820) - 32)
    anchors.centerIn: Overlay.overlay
    closePolicy: Popup.CloseOnEscape
    focus: true

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.width: 1
        border.color: Theme.borderStrong
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            FluentIconBadge {
                iconName: "permissions"
                size: 34
                iconSize: 17
                Accessible.ignored: true
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Label {
                    Layout.fillWidth: true
                    text: Language.text("角色与能力管理")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("内置角色保持只读，自定义角色可自由组合能力；用户按稳定角色 ID 分配")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
            }

            FluentTag {
                text: Language.text("角色") + " " + String(root.roleList.length)
                tone: "neutral"
            }
            FluentTag {
                text: Language.text("自定义") + " " + String(root.customCount)
                tone: "accent"
            }
            FluentTag {
                visible: root.retiredCount > 0
                text: Language.text("历史") + " " + String(root.retiredCount)
                tone: "neutral"
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "close"
                ToolTip.text: Language.text("关闭")
                ToolTip.delay: 350
                onClicked: root.closeDialog()
            }
        }

        FluentInfoBar {
            Layout.fillWidth: true
            visible: AuthManager.roleCatalogWarning !== ""
            severity: "warning"
            title: Language.text("角色目录告警")
            message: Language.status(AuthManager.roleCatalogWarning)
        }

        FluentInfoBar {
            Layout.fillWidth: true
            visible: root.feedbackText !== ""
            severity: root.feedbackIsError ? "error" : "info"
            title: root.feedbackIsError ? Language.text("操作失败")
                                        : Language.text("角色管理状态")
            message: Language.status(root.feedbackText)
            closable: true
            onClosed: root.clearFeedback()
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 12

            Rectangle {
                Layout.preferredWidth: 320
                Layout.minimumWidth: 290
                Layout.maximumWidth: 360
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 7

                    FluentPanelHeader {
                        title: Language.text("角色")
                        meta: String(root.roleList.length)

                        FluentButton {
                            objectName: "roleAddButton"
                            compact: true
                            iconName: "plus"
                            label: Language.text("新建")
                            onClicked: root.startNew()
                        }
                    }

                    ListView {
                        id: roleListView
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 3
                        model: root.roleList
                        ScrollBar.vertical: FluentScrollBar { }

                        delegate: FluentListItem {
                            id: roleRow
                            required property var modelData

                            width: ListView.view.width
                            compact: true
                            title: Language.text(String(modelData.label || ""))
                            subtitle: (modelData.builtIn === true
                                       ? Language.text("内置角色")
                                       : (modelData.retired === true
                                          ? Language.text("历史角色")
                                          : Language.text("自定义角色")))
                                      + " · " + String(modelData.roleId || "")
                            tagText: modelData.builtIn === true
                                     ? Language.text("只读")
                                     : (modelData.retired === true
                                        ? Language.text("历史保留")
                                        : (Number(modelData.userCount || 0) > 0
                                           ? String(modelData.userCount) + " "
                                             + Language.text("账号")
                                           : ""))
                            tagTone: modelData.builtIn === true
                                     ? "neutral"
                                     : (modelData.retired === true
                                        ? "neutral"
                                        : (Number(modelData.userCount || 0) > 0
                                           ? "accent" : "neutral"))
                            markStatus: modelData.builtIn === true
                                        ? "ok"
                                        : (modelData.retired === true
                                           ? "idle" : "busy")
                            selected: !root.creating
                                      && String(root.selectedRoleId)
                                         === String(modelData.roleId || "")
                            onActivated: root.selectRole(
                                             String(modelData.roleId || ""))
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("存储位置")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontMicro
                        }
                        Label {
                            Layout.fillWidth: true
                            text: AuthManager.roleStoragePath || ""
                            color: Theme.textSecondary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            elide: Text.ElideMiddle
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 9

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            Label {
                                Layout.fillWidth: true
                                text: root.creating
                                      ? Language.text("新建自定义角色")
                                      : Language.text(String(
                                            root.selectedRole.label || ""))
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontTitle
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            Label {
                                Layout.fillWidth: true
                                text: root.creating
                                      ? Language.text("保存后自动生成稳定角色 ID")
                                      : String(root.selectedRole.roleId || "")
                                color: Theme.textMuted
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontCaption
                                elide: Text.ElideMiddle
                            }
                        }

                        FluentTag {
                            visible: !root.creating
                            text: root.selectedBuiltIn
                                  ? Language.text("内置角色")
                                  : (root.selectedRetired
                                     ? Language.text("历史角色")
                                     : Language.text("自定义角色"))
                            tone: root.selectedBuiltIn || root.selectedRetired
                                  ? "neutral" : "accent"
                        }
                        FluentTag {
                            visible: root.creating || !root.selectedBuiltIn
                            text: Language.text("已选能力") + " "
                                  + String(root.selectedCapabilityCount)
                            tone: "neutral"
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    ScrollView {
                        id: editorScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: availableWidth
                        ScrollBar.vertical: FluentScrollBar { }

                        ColumnLayout {
                            width: Math.max(0, editorScroll.availableWidth - 10)
                            spacing: 10

                            Rectangle {
                                Layout.fillWidth: true
                                visible: !root.creating
                                         && (root.selectedBuiltIn || root.selectedRetired)
                                implicitHeight: builtInNote.implicitHeight + 16
                                radius: Theme.controlRadius
                                color: Theme.surfaceAlt
                                border.width: 1
                                border.color: Theme.border

                                Label {
                                    id: builtInNote
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.margins: 8
                                    text: root.selectedRetired
                                          ? Language.text("历史角色不可修改、删除或重新分配；保留用于既有模板与审计记录")
                                          : Language.text("内置角色不可修改或删除；可复制为自定义角色后调整能力组合")
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.Wrap
                                }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 2
                                columnSpacing: 10
                                rowSpacing: 8

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    Label {
                                        text: Language.text("角色名称") + " *"
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                    }
                                    FluentTextField {
                                        id: labelField
                                        objectName: "roleLabelField"
                                        compact: true
                                        Layout.fillWidth: true
                                        enabled: root.creating
                                                 || (!root.selectedBuiltIn
                                                     && !root.selectedRetired)
                                        placeholderText: Language.text("例如：质检员、设备维护")
                                        onTextEdited: {
                                            if (!root.syncing)
                                                root.draftLabel = labelField.text
                                        }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    Label {
                                        text: Language.text("角色 ID")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                    }
                                    FluentTextField {
                                        compact: true
                                        Layout.fillWidth: true
                                        enabled: false
                                        text: root.creating
                                              ? Language.text("保存后自动生成")
                                              : String(root.selectedRole.roleId || "")
                                    }
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 3

                                Label {
                                    text: Language.text("角色说明")
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    font.weight: Font.Medium
                                }
                                ScrollView {
                                    id: descriptionScroll
                                    Layout.fillWidth: true
                                    implicitHeight: 68
                                    clip: true
                                    contentWidth: availableWidth
                                    ScrollBar.vertical: FluentScrollBar { }

                                    FluentTextArea {
                                        id: descriptionField
                                        objectName: "roleDescriptionField"
                                        width: descriptionScroll.availableWidth
                                        height: Math.max(
                                                    descriptionScroll.availableHeight,
                                                    contentHeight + topPadding
                                                    + bottomPadding)
                                        enabled: root.creating
                                                 || (!root.selectedBuiltIn
                                                     && !root.selectedRetired)
                                        placeholderText: Language.text("说明该角色适用岗位与职责边界")
                                        onTextChanged: {
                                            if (!root.syncing)
                                                root.draftDescription = text
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 1
                                color: Theme.border
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Label {
                                    Layout.fillWidth: true
                                    text: Language.text("能力组合")
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontBody
                                    font.weight: Font.DemiBold
                                }
                                Label {
                                    text: Language.text("全部取消将得到只能登录的只读角色")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontMicro
                                }
                            }

                            Repeater {
                                model: root.capabilityRows

                                ColumnLayout {
                                    id: capabilityRow
                                    required property var modelData
                                    Layout.fillWidth: true
                                    spacing: 2

                                    Label {
                                        Layout.fillWidth: true
                                        Layout.topMargin: capabilityRow.modelData.firstInGroup
                                                          ? 8 : 0
                                        visible: capabilityRow.modelData.firstInGroup
                                        text: Language.text(
                                                  String(capabilityRow.modelData.group))
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.DemiBold
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 10

                                        FluentCheckBox {
                                            Layout.preferredWidth: 210
                                            text: Language.text(
                                                      String(capabilityRow.modelData.label))
                                            checked: root.draftCapabilities[
                                                         String(capabilityRow.modelData.id)]
                                                     === true
                                            enabled: (root.creating
                                                      || (!root.selectedBuiltIn
                                                          && !root.selectedRetired))
                                                     && String(capabilityRow.modelData.id)
                                                        !== "roles.manage"
                                            onClicked: root.toggleCapability(
                                                           String(capabilityRow.modelData.id),
                                                           checked)
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: Language.text(
                                                      String(capabilityRow.modelData.description))
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            wrapMode: Text.WordWrap
                                        }
                                    }
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                text: Language.text("“管理角色”能力只能由内置管理员持有，自定义角色无法勾选。内置管理员始终拥有完整能力目录。")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.Wrap
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        visible: root.confirmAction === "delete"
                        implicitHeight: confirmRow.implicitHeight + 16
                        radius: Theme.controlRadius
                        color: Theme.warningSoft
                        border.width: 1
                        border.color: Theme.warning

                        RowLayout {
                            id: confirmRow
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            spacing: 8

                            Label {
                                Layout.fillWidth: true
                                text: Language.text("将从此可选角色中删除；仍被账号使用时会被拒绝，历史模板与审计引用会保留")
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.Wrap
                            }
                            FluentButton {
                                compact: true
                                kind: "subtle"
                                label: Language.text("取消")
                                onClicked: root.confirmAction = ""
                            }
                            FluentButton {
                                objectName: "roleConfirmDeleteButton"
                                compact: true
                                kind: "danger"
                                label: Language.text("确认")
                                onClicked: root.confirmDelete()
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        FluentButton {
                            objectName: "roleCopyButton"
                            visible: !root.creating && root.selectedRole.roleId !== undefined
                            compact: true
                            iconName: "save"
                            label: Language.text("复制为自定义")
                            onClicked: root.startDuplicate()
                        }
                        FluentButton {
                            objectName: "roleDeleteButton"
                            visible: !root.creating
                                     && !root.selectedBuiltIn
                                     && !root.selectedRetired
                            kind: "danger"
                            compact: true
                            iconName: "clear"
                            label: Language.text("删除")
                            onClicked: root.requestDelete()
                        }

                        Item { Layout.fillWidth: true }

                        FluentButton {
                            compact: true
                            kind: "subtle"
                            label: root.creating
                                   ? Language.text("取消")
                                   : Language.text("关闭")
                            onClicked: {
                                if (root.creating && root.roleList.length > 0)
                                    root.selectRole(String(
                                        root.previousRoleId !== ""
                                        ? root.previousRoleId
                                        : root.roleList[0].roleId))
                                else
                                    root.closeDialog()
                            }
                        }

                        FluentButton {
                            objectName: "roleSaveButton"
                            visible: root.creating
                                     || (!root.selectedBuiltIn
                                         && !root.selectedRetired)
                            compact: true
                            kind: "primary"
                            label: Language.text("保存")
                            onClicked: root.saveSelected()
                        }
                    }
                }
            }
        }
    }
}
