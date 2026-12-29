pragma ComponentBehavior: Bound

import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.authManager
import com.lcy.core
import "../logic/ExportUtils.js" as ExportUtils
import "../components"
import "../dialogs"

Item {
    id: root

    property string selectedUserId: ""
    property string selectedUsername: ""
    property bool selectedRoleMissing: false
    property string createUserError: ""
    property string statusText: ""
    property int tabIndex: 0
    property var detailRoleOptions: []
    property var createRoleOptions: []

    ListModel { id: userModel }
    ListModel { id: auditModel }

    component PanelField: FluentTextField {
        Layout.fillWidth: true
        Layout.preferredHeight: 38
        font.pixelSize: Theme.fontBodyLarge
    }

    component ActionButton: FluentActionButton {
        compactButton: false
    }

    component FieldLabel: FluentFieldLabel {
    }

    readonly property bool canReadAudit: AuthManager.authenticated
                                        && AuthManager.can("audit.read")
    // 与后端 AuthManager 的能力检查保持一致：只有管理员能管理账号
    readonly property bool canManageUsers: AuthManager.authenticated
                                          && AuthManager.can("users.manage")
    readonly property bool canManageRoles: AuthManager.authenticated
                                           && AuthManager.can("roles.manage")
    readonly property string statusTone: {
        var text = String(statusText)
        if (text.indexOf("失败") >= 0 || text.indexOf("不能") >= 0
                || text.indexOf("无权") >= 0 || text.indexOf("至少") >= 0
                || text.indexOf("已存在") >= 0 || text.indexOf("不正确") >= 0
                || text.indexOf("错误") >= 0 || text.indexOf("无效") >= 0
                || text.indexOf("不一致") >= 0 || text.indexOf("不存在") >= 0
                || text.indexOf("无法") >= 0 || text.indexOf("没有") >= 0
                || text.indexOf("请选择") >= 0 || text.indexOf("不包含") >= 0)
            return "danger"
        if (text.indexOf("已") >= 0 || text.indexOf("成功") >= 0)
            return "success"
        return "neutral"
    }

    // 导出最近的安全审计记录为 CSV，供质量追溯或合规留档
    function auditCsv() {
        var records = AuthManager.recentAudit(500)
        var lines = ["Timestamp,User,Username,Action,Result,Capability,Details"]
        for (var i = 0; i < records.length; ++i) {
            var record = records[i] || {}
            lines.push([
                ExportUtils.csvEscape(record.timestamp),
                ExportUtils.csvEscape(record.displayName),
                ExportUtils.csvEscape(record.username),
                ExportUtils.csvEscape(record.action),
                ExportUtils.csvEscape(record.result),
                ExportUtils.csvEscape(record.capability),
                ExportUtils.csvEscape(record.details)
            ].join(","))
        }
        return lines.join("\n") + "\n"
    }

    function exportAudit(url) {
        var path = ExportUtils.localPath(url)
        if (path === "")
            return
        if (FileConfig.writeFile(path, auditCsv()))
            Logger.setStatus("审计记录已导出：" + path)
        else
            Logger.logError("导出审计记录失败：" + path)
    }

    function refreshUsers() {
        userModel.clear()
        root.createRoleOptions = root.buildRoleOptions("")
        const users = AuthManager.users || []
        for (let i = 0; i < users.length; ++i) {
            const user = users[i]
            userModel.append({
                userId: user.id || "",
                username: user.username || "",
                displayName: user.displayName || "",
                roleId: user.roleId || user.roleName || "",
                role: Number(user.role || 1),
                roleLabel: user.roleLabel || "",
                roleMissing: user.roleMissing === true,
                active: user.active === true,
                mustChangePassword: user.mustChangePassword === true,
                isCurrent: user.isCurrent === true
            })
        }
        if (root.selectedUserId === "" && userModel.count > 0)
            root.selectUser(userModel.get(0).userId)
        else
            root.selectUser(root.selectedUserId)
    }

    function selectUser(userId) {
        let foundIndex = -1
        for (let i = 0; i < userModel.count; ++i) {
            if (userModel.get(i).userId === userId) {
                foundIndex = i
                break
            }
        }
        if (foundIndex < 0 && userModel.count > 0)
            foundIndex = 0
        if (foundIndex < 0) {
            root.selectedUserId = ""
            return
        }

        const user = userModel.get(foundIndex)
        root.selectedUserId = user.userId
        root.selectedRoleMissing = user.roleMissing === true
        userList.currentIndex = foundIndex
        displayNameField.text = user.displayName
        root.detailRoleOptions = root.buildRoleOptions(
            user.roleMissing ? user.roleId : "")
        roleBox.currentIndex = Math.max(
            0, root.roleIndex(root.detailRoleOptions, user.roleId))
        activeCheck.checked = user.active
        activeCheck.enabled = !user.isCurrent
        resetPasswordField.text = ""
        root.selectedUsername = user.username
    }

    function buildRoleOptions(missingRoleId) {
        const roles = AuthManager.roles() || []
        const options = []
        if (String(missingRoleId || "") !== "") {
            options.push({
                roleId: String(missingRoleId),
                label: Language.text("未知角色"),
                description: Language.text("角色目录中已不存在该角色"),
                builtIn: false,
                missing: true
            })
        }
        for (let i = 0; i < roles.length; ++i) {
            options.push({
                roleId: String(roles[i].roleId || roles[i].id || ""),
                label: String(roles[i].label || ""),
                description: String(roles[i].description || ""),
                builtIn: roles[i].builtIn === true,
                missing: false
            })
        }
        return options
    }

    function roleIndex(options, roleId) {
        for (let i = 0; i < options.length; ++i) {
            if (String(options[i].roleId) === String(roleId))
                return i
        }
        return -1
    }

    function saveSelectedUser() {
        if (root.selectedUserId === "")
            return
        if (!AuthManager.updateUserWithRole(root.selectedUserId, displayNameField.text,
                                            roleBox.currentValue, activeCheck.checked)) {
            root.statusText = AuthManager.lastError
            return
        }
        root.statusText = "用户资料已更新"
        root.refreshUsers()
    }

    function resetSelectedPassword() {
        if (root.selectedUserId === "")
            return
        if (!AuthManager.resetPassword(root.selectedUserId, resetPasswordField.text)) {
            root.statusText = AuthManager.lastError
            return
        }
        resetPasswordField.text = ""
        root.statusText = "临时密码已重置，用户下次登录必须修改"
        root.refreshUsers()
    }

    function createNewUser() {
        if (!AuthManager.createUserWithRole(newUsernameField.text, newDisplayNameField.text,
                                            newRoleBox.currentValue,
                                            newPasswordField.text)) {
            root.createUserError = AuthManager.lastError
            return
        }
        newUsernameField.text = ""
        newDisplayNameField.text = ""
        newPasswordField.text = ""
        root.createUserError = ""
        createUserPopup.close()
        root.statusText = "用户已创建"
        root.refreshUsers()
    }

    function refreshAudit() {
        auditModel.clear()
        const records = AuthManager.recentAudit(250) || []
        for (let i = 0; i < records.length; ++i) {
            const item = records[i]
            auditModel.append({
                timestamp: String(item.timestamp || ""),
                username: item.username || "unknown",
                displayName: item.displayName || "",
                role: item.role || "",
                action: item.action || "",
                result: item.result || "",
                details: item.details || "",
                capability: item.capability || ""
            })
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 14

        FluentPageHeader {
            title: Language.text("用户与审计")
            section: Language.text("系统")
            subtitle: Language.text("管理账号、角色权限与安全审计")
            iconName: "users"

            ActionButton {
                label: Language.text("角色管理")
                iconName: "permissions"
                visible: root.canManageRoles
                onClicked: roleDialog.openDialog()
            }

            ActionButton {
                label: Language.text("新增用户")
                iconName: "plus"
                visible: root.canManageUsers
                primary: true
                onClicked: {
                    root.createUserError = ""
                    createUserPopup.open()
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                Layout.preferredWidth: tabRow.implicitWidth + 8
                Layout.preferredHeight: 36
                radius: Theme.controlRadius
                color: Theme.surface
                border.width: 1
                border.color: Theme.border

                Row {
                    id: tabRow
                    anchors.centerIn: parent
                    spacing: 2

                    FluentTabButton {
                        implicitHeight: 30
                        text: Language.text("账号")
                        checked: root.tabIndex === 0
                        onClicked: root.tabIndex = 0
                    }
                    FluentTabButton {
                        implicitHeight: 30
                        text: Language.text("安全审计")
                        checked: root.tabIndex === 1
                        onClicked: {
                            root.tabIndex = 1
                            root.refreshAudit()
                        }
                    }
                }
            }
            Item { Layout.fillWidth: true }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.tabIndex === 0

            RowLayout {
                anchors.fill: parent
                spacing: 14

                Rectangle {
                    Layout.preferredWidth: 300
                    Layout.fillHeight: true
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 10

                        FluentPanelHeader {
                            title: Language.text("账号")
                            meta: String(userModel.count)
                        }

                        ListView {
                            id: userList
                            Layout.fillWidth: true
                            Layout.fillHeight: visible
                            visible: userModel.count > 0
                            clip: true
                            model: userModel
                            spacing: 2
                            ScrollBar.vertical: FluentScrollBar { }

                            delegate: FluentListItem {
                                id: userRow
                                required property string userId
                                required property string username
                                required property string displayName
                                required property string roleLabel
                                required property bool active
                                required property bool isCurrent

                                width: ListView.view.width
                                title: userRow.displayName
                                subtitle: userRow.username + " · "
                                          + Language.text(userRow.roleLabel)
                                tagText: userRow.isCurrent ? Language.text("当前")
                                                           : !userRow.active ? Language.text("停用") : ""
                                tagTone: userRow.isCurrent ? "accent"
                                                         : !userRow.active ? "danger" : "neutral"
                                markStatus: userRow.active ? "ok" : "stop"
                                selected: root.selectedUserId === userRow.userId
                                tooltipText: userRow.username + " · "
                                             + Language.text(userRow.roleLabel) + " · "
                                             + (userRow.active ? Language.text("启用") : Language.text("停用"))
                                onActivated: {
                                    root.statusText = ""
                                    root.selectUser(userRow.userId)
                                }
                            }
                        }

                        FluentEmptyState {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
                            visible: userList.count === 0
                            iconName: "users"
                            title: Language.text("暂无账号")
                            description: root.canManageUsers
                                         ? Language.text("为不同角色创建账号并分配权限")
                                         : Language.text("当前账号没有管理用户的权限")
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
                        anchors.margins: 16
                        spacing: 8

                        FluentEmptyState {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: root.selectedUserId === ""
                            iconName: "users"
                            title: userModel.count === 0
                                   ? Language.text("账号资料")
                                   : Language.text("未选择账号")
                            description: userModel.count === 0
                                         ? Language.text("创建账号后在此编辑资料与权限")
                                         : Language.text("从左侧列表选择账号以编辑资料")
                        }

                        ScrollView {
                            id: userDetailScroll
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: root.selectedUserId !== ""
                            clip: true
                            contentWidth: availableWidth
                            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                            ScrollBar.vertical: FluentScrollBar { }

                            ColumnLayout {
                                x: Math.max(0, (userDetailScroll.availableWidth - width) / 2)
                                width: Math.min(560, Math.max(0, userDetailScroll.availableWidth - 6))
                                spacing: 16

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                        Label {
                                            Layout.fillWidth: true
                                            text: displayNameField.text !== ""
                                                  ? displayNameField.text : root.selectedUsername
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontTitle
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: Language.text("账号：") + root.selectedUsername
                                            color: Theme.accentBright
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                        }
                                    }
                                }

                                FluentDetailSection {
                                    title: Language.text("账号资料")
                                    contentSpacing: 10

                                    FieldLabel { text: Language.text("显示名称") }
                                    PanelField {
                                        id: displayNameField
                                        Layout.fillWidth: false
                                        Layout.preferredWidth: Theme.fieldWideWidth
                                        placeholderText: Language.text("操作员姓名或岗位名称")
                                    }

                                    FieldLabel { text: Language.text("角色") }
                                    FluentComboBox {
                                        id: roleBox
                                        objectName: "userRoleComboBox"
                                        Layout.fillWidth: false
                                        Layout.preferredWidth: 240
                                        Layout.preferredHeight: 38
                                        font.pixelSize: Theme.fontBodyLarge
                                        model: root.detailRoleOptions
                                        textRole: "label"
                                        valueRole: "roleId"
                                        displayText: currentIndex >= 0 ? Language.text(currentText) : ""
                                        textFormatter: function(value) { return Language.text(value) }
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        visible: root.selectedRoleMissing
                                        text: Language.text("该账号的角色已缺失，请重新分配有效角色")
                                        color: Theme.warning
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.Wrap
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 10

                                        FluentCheckBox {
                                            id: activeCheck
                                            text: Language.text("允许登录")
                                            checked: true
                                        }
                                        Item { Layout.fillWidth: true }
                                    }
                                }

                                FluentDetailSection {
                                    title: Language.text("重置临时密码")
                                    contentSpacing: 10

                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("重置后的账号会在下次登录时被要求修改密码。")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.Wrap
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 10
                                        PanelField {
                                            id: resetPasswordField
                                            Layout.fillWidth: false
                                            Layout.preferredWidth: 280
                                            placeholderText: Language.text("至少 8 个字符")
                                            echoMode: TextInput.Password
                                        }
                                        ActionButton {
                                            label: Language.text("重置")
                                            visible: root.canManageUsers
                                            onClicked: root.resetSelectedPassword()
                                        }
                                        Item { Layout.fillWidth: true }
                                    }
                                }
                            }
                        }

                        FluentFormFooter {
                            visible: root.selectedUserId !== ""
                            Layout.fillWidth: false
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredWidth: Math.min(560, parent.width)
                            statusText: root.statusText !== ""
                                        ? Language.status(root.statusText)
                                        : ""
                            statusTone: root.statusTone

                            ActionButton {
                                label: Language.text("保存资料")
                                iconName: "save"
                                visible: root.canManageUsers
                                primary: true
                                onClicked: root.saveSelectedUser()
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.tabIndex === 1
            radius: Theme.cardRadius
            color: Theme.panel
            border.width: 1
            border.color: Theme.border

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 10

                        FluentPanelHeader {
                            title: Language.text("最近 250 条安全操作")
                            meta: String(auditModel.count)

                            FluentButton {
                                compact: true
                                label: Language.text("刷新")
                                iconName: "refresh"
                                onClicked: root.refreshAudit()
                            }
                            FluentButton {
                                compact: true
                                label: Language.text("导出审计")
                                iconName: "export"
                                visible: root.canReadAudit
                                onClicked: auditExportDialog.open()
                            }
                        }

                        ListView {
                            id: auditList
                            Layout.fillWidth: true
                            Layout.fillHeight: visible
                            visible: auditModel.count > 0
                            clip: true
                            model: auditModel
                            spacing: 2
                            ScrollBar.vertical: FluentScrollBar { }

                            delegate: Rectangle {
                                id: auditRow
                                required property string timestamp
                                required property string username
                                required property string displayName
                                required property string action
                                required property string result
                                required property string details
                                required property string capability

                                width: ListView.view.width
                                height: auditColumn.implicitHeight + 18
                                radius: Theme.controlRadius
                                color: result === "denied" ? Theme.dangerSoft : "transparent"

                                ColumnLayout {
                                    id: auditColumn
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 10
                                    spacing: 3

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        Label {
                                            text: auditRow.timestamp.replace("T", " ").substring(0, 19)
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        Label {
                                            text: auditRow.displayName === "" ? auditRow.username : auditRow.displayName
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            font.weight: Font.DemiBold
                                        }
                                        FluentTag {
                                            text: Language.auditText(auditRow.action)
                                            tone: "accent"
                                        }
                                        FluentTag {
                                            text: Language.auditText(auditRow.result)
                                            tone: auditRow.result === "denied" ? "danger" : "success"
                                        }
                                        Item { Layout.fillWidth: true }
                                        Label {
                                            text: auditRow.capability
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                        }
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        visible: auditRow.details !== ""
                                        text: Language.text(auditRow.details)
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        elide: Text.ElideRight
                                    }
                                }
                            }
                        }

                FluentEmptyState {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
                    visible: auditList.count === 0
                    iconName: "table"
                    title: Language.text("暂无审计记录")
                }
            }
        }
    }

    FileDialog {
        id: auditExportDialog
        title: Language.text("导出审计记录")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "csv"
        nameFilters: [Language.text("CSV 文件") + " (*.csv)"]
        onAccepted: root.exportAudit(selectedFile)
    }

    Popup {
        id: createUserPopup

        // 统一浮层过渡：淡入 + 上浮 + 轻微放大
        FluentPopupTransition {
            id: popupTransition
            target: createUserPopup
            riseDistance: 12
        }
        enter: popupTransition.enterTransition
        exit: popupTransition.exitTransition
        anchors.centerIn: Overlay.overlay
        width: 400
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 20

        contentItem: ColumnLayout {
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Label {
                    Layout.fillWidth: true
                    text: Language.text("新增用户")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
            }
            FieldLabel { text: Language.text("用户名") }
            PanelField {
                id: newUsernameField
                Layout.fillWidth: false
                Layout.preferredWidth: Theme.fieldWideWidth
                placeholderText: Language.text("登录用户名")
            }
            FieldLabel { text: Language.text("显示名称") }
            PanelField {
                id: newDisplayNameField
                Layout.fillWidth: false
                Layout.preferredWidth: Theme.fieldWideWidth
                placeholderText: Language.text("姓名或岗位")
            }
            FieldLabel { text: Language.text("角色") }
            FluentComboBox {
                id: newRoleBox
                objectName: "newUserRoleComboBox"
                Layout.fillWidth: false
                Layout.preferredWidth: 240
                Layout.preferredHeight: 38
                font.pixelSize: Theme.fontBodyLarge
                model: root.createRoleOptions
                textRole: "label"
                valueRole: "roleId"
                currentIndex: 0
                displayText: currentIndex >= 0 ? Language.text(currentText) : ""
                textFormatter: function(value) { return Language.text(value) }
            }
            FieldLabel { text: Language.text("临时密码") }
            PanelField {
                id: newPasswordField
                Layout.fillWidth: false
                Layout.preferredWidth: Theme.fieldWideWidth
                placeholderText: Language.text("至少 8 个字符")
                echoMode: TextInput.Password
            }
            Label {
                id: newUserMessage
                Layout.fillWidth: true
                visible: root.createUserError !== ""
                text: Language.status(root.createUserError)
                color: Theme.danger
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                ActionButton { label: Language.text("取消"); onClicked: createUserPopup.close() }
                ActionButton {
                    label: Language.text("创建")
                    primary: true
                    visible: root.canManageUsers
                    onClicked: root.createNewUser()
                }
            }
        }
        background: Rectangle {
            color: Theme.panel
            radius: Theme.dialogRadius
            border.color: Theme.borderStrong
            border.width: 1
            // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
            FluentElevation {
                level: "overlay"
                target: createUserPopup
            }
        }
    }

    Connections {
        target: AuthManager
        function onUsersChanged() { root.refreshUsers() }
        function onRolesChanged() { root.refreshUsers() }
    }

    RoleManagementDialog {
        id: roleDialog
    }

    Component.onCompleted: refreshUsers()
}
