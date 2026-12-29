import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.language
import com.lcy.theme
import com.lcy.core
import com.lcy.authManager
import "../components"
pragma ComponentBehavior: Bound

// 统一管理相机、算法与连接插件：查看插件状态、安装目录、移除用户插件并热重载。
// 算法实例仍由脚本或整机配方创建，这里只负责插件本身的生命周期。
Item {
    id: root
    objectName: "pluginManagementPage"

    property var pluginManager: null
    property bool executionActive: false
    property string selectedPluginId: ""
    property string feedbackMessage: ""
    property string feedbackSeverity: "success"
    property var selectedAlgorithmTypes: []
    property var selectedConnectionTypes: []
    property string searchQuery: ""
    property string kindFilterValue: "all"

    readonly property var plugins: pluginManager ? (pluginManager.plugins || []) : []
    readonly property string userPluginDirectory: pluginManager
        ? String(pluginManager.userPluginDirectory || "") : ""
    readonly property int cameraCount: countKind("camera")
    readonly property int algorithmCount: countKind("algorithm")
    readonly property int connectionCount: countKind("connection")
    readonly property bool canManagePlugins: pluginManager !== null && !executionActive
                                             && AuthManager.authenticated
                                             && AuthManager.can("camera.configure")
    readonly property var filteredPlugins: {
        const result = []
        const query = String(root.searchQuery || "").trim().toLowerCase()
        const kind = String(root.kindFilterValue || "all")
        for (let i = 0; i < root.plugins.length; ++i) {
            const plugin = root.plugins[i] || ({})
            if (kind !== "all" && String(plugin.kind || "") !== kind)
                continue
            if (query !== "") {
                const haystack = [plugin.name, plugin.id, plugin.version, plugin.kind]
                    .join(" ").toLowerCase()
                if (haystack.indexOf(query) < 0)
                    continue
            }
            result.push(plugin)
        }
        return result
    }
    readonly property var selectedPlugin: {
        const targetId = String(root.selectedPluginId || "")
        for (let i = 0; i < root.plugins.length; ++i) {
            if (String(root.plugins[i].id || "") === targetId)
                return root.plugins[i]
        }
        return null
    }
    readonly property bool canRemoveSelected: selectedPlugin !== null
                                                  && selectedPlugin.removable === true
                                                  && requiredDependents.length === 0
                                                  && canManagePlugins
    readonly property int failedPlugins: {
        var count = 0
        for (var i = 0; i < plugins.length; ++i) {
            if (String(plugins[i].status || "").toLowerCase() === "failed")
                ++count
        }
        return count
    }
    readonly property int blockedPlugins: {
        var count = 0
        for (var i = 0; i < plugins.length; ++i) {
            if (String(plugins[i].status || "").toLowerCase() === "blocked")
                ++count
        }
        return count
    }
    readonly property int loadedPlugins: {
        var count = 0
        for (var i = 0; i < plugins.length; ++i) {
            if (String(plugins[i].status || "").toLowerCase() === "loaded")
                ++count
        }
        return count
    }
    readonly property var selectedDependencies: {
        const plugin = root.selectedPlugin
        return plugin ? root.normalizedDependencyRows(plugin.dependencies) : []
    }
    readonly property var selectedDependentRows: {
        const plugin = root.selectedPlugin
        if (!plugin)
            return []
        const rows = root.normalizedDependentRows(plugin.dependentRelations)
        const legacy = root.normalizedDependentRows(plugin.dependents)
        for (let i = 0; i < legacy.length; ++i) {
            let exists = false
            for (let j = 0; j < rows.length; ++j) {
                if (rows[j].id === legacy[i].id) {
                    exists = true
                    break
                }
            }
            if (!exists)
                rows.push(legacy[i])
        }
        return rows
    }
    readonly property var selectedDependents: {
        const result = []
        for (let i = 0; i < selectedDependentRows.length; ++i) {
            const id = String(selectedDependentRows[i].id || "")
            if (id !== "" && result.indexOf(id) < 0)
                result.push(id)
        }
        return result
    }
    readonly property var requiredDependents: {
        const targetId = String(root.selectedPluginId || "")
        const result = []
        if (targetId === "")
            return result
        for (let i = 0; i < root.plugins.length; ++i) {
            const plugin = root.plugins[i] || ({})
            const pluginId = String(plugin.id || "")
            if (pluginId === "" || pluginId === targetId)
                continue
            const dependencies = root.normalizedDependencyRows(plugin.dependencies)
            for (let j = 0; j < dependencies.length; ++j) {
                if (dependencies[j].id === targetId
                        && dependencies[j].optional !== true) {
                    result.push(pluginId)
                    break
                }
            }
        }
        return result
    }
    readonly property bool hasBlockingDependency: {
        for (let i = 0; i < selectedDependencies.length; ++i) {
            if (selectedDependencies[i].blocking === true)
                return true
        }
        return false
    }
    readonly property string headerStatus: failedPlugins > 0 ? "fault"
                                          : blockedPlugins > 0 ? "busy"
                                          : loadedPlugins > 0 ? "ok" : "idle"
    readonly property string headerStatusText: failedPlugins > 0
                                               ? failedPlugins + " " + Language.text("个加载失败")
                                               : blockedPlugins > 0
                                                 ? blockedPlugins + " " + Language.text("个依赖未满足")
                                                 : loadedPlugins > 0
                                                   ? Language.text("运行正常")
                                                   : Language.text("未发现插件")
    readonly property string removeHint: {
        if (executionActive)
            return Language.text("请先停止运行")
        if (!AuthManager.authenticated || !AuthManager.can("camera.configure"))
            return Language.text("当前用户无权管理插件")
        if (selectedPlugin !== null && selectedPlugin.removable !== true)
            return Language.text("随应用提供的插件不可在此移除")
        if (selectedPlugin !== null && requiredDependents.length > 0)
            return Language.text("该插件被其他插件依赖，不能移除")
        if (selectedPlugin !== null)
            return Language.text("仅用户安装的插件可以移除")
        return ""
    }

    function countKind(kind) {
        let count = 0
        for (let i = 0; i < root.plugins.length; ++i) {
            if (String(root.plugins[i].kind || "") === kind)
                count += 1
        }
        return count
    }

    function urlToPath(url) {
        return decodeURIComponent(String(url).replace(/^file:\/\//, ""))
    }

    function pluginKindLabel(kind) {
        if (String(kind) === "algorithm")
            return Language.text("算法插件")
        if (String(kind) === "connection")
            return Language.text("连接插件")
        return Language.text("相机插件")
    }

    function kindFilterLabel(key) {
        switch (String(key || "all")) {
        case "camera":
            return Language.text("相机插件")
        case "algorithm":
            return Language.text("算法插件")
        case "connection":
            return Language.text("连接插件")
        default:
            return Language.text("全部")
        }
    }

    function pluginStatusLabel(status) {
        switch (String(status || "").toLowerCase()) {
        case "loaded":
            return Language.text("已加载")
        case "failed":
            return Language.text("加载失败")
        case "blocked":
            return Language.text("依赖未满足")
        case "discovered":
            return Language.text("已发现")
        default:
            return Language.text("未知状态")
        }
    }

    function pluginStatusColor(status) {
        switch (String(status || "").toLowerCase()) {
        case "loaded":
            return Theme.success
        case "failed":
            return Theme.danger
        case "blocked":
            return Theme.warning
        case "discovered":
            return Theme.accent
        default:
            return Theme.textMuted
        }
    }

    function pluginPillStatus(status) {
        switch (String(status || "").toLowerCase()) {
        case "loaded":
            return "ok"
        case "failed":
            return "fault"
        case "blocked":
            return "busy"
        default:
            return "idle"
        }
    }

    function normalizedDependencyRows(source) {
        const rows = []
        if (source === null || source === undefined)
            return rows
        const count = Number(source.length)
        if (!isFinite(count) || count <= 0)
            return rows
        for (let i = 0; i < count; ++i) {
            const raw = source[i]
            if (raw === null || raw === undefined)
                continue
            const item = typeof raw === "object" ? raw : ({})
            rows.push({
                "id": String(item.id || ""),
                "optional": item.optional === true,
                "version": String(item.version || ""),
                "minVersion": String(item.minVersion || ""),
                "maxVersion": String(item.maxVersion || ""),
                "installedVersion": String(item.installedVersion || ""),
                "installedStatus": String(item.installedStatus || ""),
                "status": String(item.status || ""),
                "blocking": item.blocking === true,
                "message": String(item.message || "")
            })
        }
        return rows
    }

    function normalizedDependentRows(source) {
        const rows = []
        if (source === null || source === undefined)
            return rows
        const count = Number(source.length)
        if (!isFinite(count) || count <= 0)
            return rows
        for (let i = 0; i < count; ++i) {
            const raw = source[i]
            if (raw === null || raw === undefined)
                continue
            const object = typeof raw === "object"
            const id = object ? String(raw.id || "") : String(raw)
            if (id === "")
                continue
            const relationKnown = object && typeof raw.optional === "boolean"
            const optional = relationKnown ? raw.optional === true : false
            let existing = -1
            for (let j = 0; j < rows.length; ++j) {
                if (rows[j].id === id) {
                    existing = j
                    break
                }
            }
            if (existing >= 0) {
                if (relationKnown) {
                    rows[existing].relationKnown = true
                    rows[existing].optional =
                            rows[existing].optional && optional
                }
                continue
            }
            rows.push({
                "id": id,
                "optional": optional,
                "relationKnown": relationKnown
            })
        }
        return rows
    }

    function dependencyStatusLabel(status) {
        switch (String(status || "").toLowerCase()) {
        case "satisfied":
            return Language.text("已满足")
        case "missing":
            return Language.text("必需插件缺失")
        case "optional-missing":
            return Language.text("可选插件缺失")
        case "version-mismatch":
            return Language.text("版本不匹配")
        case "unavailable":
            return Language.text("依赖不可用")
        case "invalid":
            return Language.text("声明无效")
        case "cycle":
            return Language.text("循环依赖")
        default:
            return Language.text("未知状态")
        }
    }

    function dependencyStatusTone(status, blocking) {
        if (blocking === true)
            return "danger"
        switch (String(status || "").toLowerCase()) {
        case "satisfied":
            return "success"
        case "optional-missing":
            return "warning"
        default:
            return "neutral"
        }
    }

    function dependencyVersionConstraint(dependency) {
        const item = dependency || ({})
        const exact = String(item.version || "").trim()
        const minimum = String(item.minVersion || "").trim()
        const maximum = String(item.maxVersion || "").trim()
        if (exact !== "")
            return Language.text("精确版本") + " " + exact
        if (minimum !== "" && maximum !== "")
            return Language.text("最低版本") + " " + minimum + " · "
                    + Language.text("最高版本") + " " + maximum
        if (minimum !== "")
            return Language.text("最低版本") + " " + minimum
        if (maximum !== "")
            return Language.text("最高版本") + " " + maximum
        return Language.text("任意版本")
    }

    function dependencyInstalledText(dependency) {
        const item = dependency || ({})
        const installed = String(item.installedVersion || "").trim()
        if (installed !== "")
            return Language.text("已安装版本") + " " + installed
        const status = String(item.status || "").toLowerCase()
        if (status === "missing" || status === "optional-missing")
            return Language.text("未安装")
        return ""
    }

    function dependencyMetaText(dependency) {
        const parts = [root.dependencyVersionConstraint(dependency)]
        const installed = root.dependencyInstalledText(dependency)
        if (installed !== "")
            parts.push(installed)
        return parts.join("  ·  ")
    }

    function sourceLabel(source) {
        return String(source) === "user"
                ? Language.text("用户安装")
                : Language.text("随应用提供")
    }

    function pluginKindTone(kind) {
        if (String(kind) === "algorithm")
            return "accent"
        if (String(kind) === "connection")
            return "success"
        return "neutral"
    }

    function report(ok, message) {
        root.feedbackSeverity = ok ? "success" : "error"
        root.feedbackMessage = message
    }

    function refreshSelectedAlgorithmTypes() {
        const plugin = root.selectedPlugin
        if (!root.pluginManager || !plugin) {
            root.selectedAlgorithmTypes = []
            root.selectedConnectionTypes = []
            return
        }
        if (String(plugin.kind || "") === "algorithm") {
            root.selectedAlgorithmTypes =
                    root.pluginManager.algorithmTypesForProvider(
                        root.selectedPluginId) || []
        } else {
            root.selectedAlgorithmTypes = []
        }
        if (String(plugin.kind || "") === "connection") {
            const descriptors =
                    root.pluginManager.connectionTypeDescriptors() || []
            const rows = []
            for (let i = 0; i < descriptors.length; ++i) {
                const descriptor = descriptors[i] || ({})
                if (String(descriptor.providerId || "") !== String(plugin.id || ""))
                    continue
                rows.push({
                    "type": String(descriptor.type || ""),
                    "label": String(descriptor.label || descriptor.type || ""),
                    "summary": String(descriptor.summary || "")
                })
            }
            root.selectedConnectionTypes = rows
        } else {
            root.selectedConnectionTypes = []
        }
    }

    function selectPlugin(pluginId) {
        root.selectedPluginId = String(pluginId || "")
        root.refreshSelectedAlgorithmTypes()
    }

    function ensureSelection() {
        const available = root.filteredPlugins
        if (available.length === 0) {
            root.selectedPluginId = ""
            root.selectedAlgorithmTypes = []
            root.selectedConnectionTypes = []
            return
        }
        for (let i = 0; i < available.length; ++i) {
            if (String(available[i].id || "") === root.selectedPluginId) {
                root.refreshSelectedAlgorithmTypes()
                return
            }
        }
        root.selectPlugin(String(available[0].id || ""))
    }

    function clearFilters() {
        root.searchQuery = ""
        root.kindFilterValue = "all"
        if (typeof pluginSearchField !== "undefined")
            pluginSearchField.text = ""
        if (typeof pluginKindFilter !== "undefined")
            pluginKindFilter.currentIndex = 0
    }

    function installPluginFolder(folderUrl) {
        if (!root.pluginManager)
            return
        if (root.executionActive) {
            root.report(false, Language.text("运行中不能添加插件，请先停止执行。"))
            return
        }
        if (!AuthManager.authenticated || !AuthManager.can("camera.configure")) {
            root.report(false, Language.text("当前用户无权管理插件"))
            return
        }
        const result = root.pluginManager.installPlugin(root.urlToPath(folderUrl)) || ({})
        if (result.ok === true) {
            root.clearFilters()
            root.selectedPluginId = String(result.id || "")
            root.ensureSelection()
            root.report(true, Language.text("插件安装成功：")
                        + String(result.name || result.id || ""))
        } else {
            root.report(false, String(result.error || root.pluginManager.lastError
                                      || Language.text("插件安装失败")))
        }
    }

    function reloadPlugins() {
        if (!root.pluginManager)
            return
        if (root.executionActive) {
            root.report(false, Language.text("运行中不能重新加载插件，请先停止执行。"))
            return
        }
        if (!AuthManager.authenticated || !AuthManager.can("camera.configure")) {
            root.report(false, Language.text("当前用户无权管理插件"))
            return
        }
        const ok = root.pluginManager.reloadPlugins()
        root.ensureSelection()
        root.report(ok, ok ? Language.text("插件已重新加载")
                           : String(root.pluginManager.lastError
                                    || Language.text("插件重新加载失败")))
    }

    function removeSelectedPlugin() {
        if (!root.pluginManager || !root.selectedPluginId)
            return
        if (root.executionActive) {
            root.report(false, Language.text("运行中不能移除插件，请先停止执行。"))
            return
        }
        if (!AuthManager.authenticated || !AuthManager.can("camera.configure")) {
            root.report(false, Language.text("当前用户无权管理插件"))
            return
        }
        const pluginId = root.selectedPluginId
        const result = root.pluginManager.removePlugin(pluginId) || ({})
        if (result.ok === true) {
            root.selectedPluginId = ""
            root.ensureSelection()
            root.report(true, Language.text("插件已移除"))
        } else {
            root.report(false, String(result.error || root.pluginManager.lastError
                                      || Language.text("插件移除失败")))
        }
    }

    function requestRemoveSelectedPlugin() {
        if (!root.canRemoveSelected)
            return
        removePluginDialog.open()
    }

    Component.onCompleted: {
        Logger.setStatus("插件管理页初始化完成")
        if (root.visible)
            Qt.callLater(root.ensureSelection)
    }

    onVisibleChanged: {
        if (visible)
            Qt.callLater(root.ensureSelection)
    }

    Connections {
        target: root.pluginManager
        function onPluginsChanged() {
            Qt.callLater(root.ensureSelection)
        }
    }

    component InfoRow: RowLayout {
        id: infoRow

        property string labelText: ""
        property string valueText: ""
        property bool mono: false

        Layout.fillWidth: true
        spacing: 10

        Label {
            Layout.preferredWidth: 92
            text: infoRow.labelText
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            elide: Text.ElideRight
        }
        Label {
            id: valueLabel
            Layout.fillWidth: true
            text: infoRow.valueText !== "" ? infoRow.valueText : "—"
            color: Theme.textPrimary
            font.family: infoRow.mono ? Theme.fontFamilyMono : Theme.fontFamily
            font.pixelSize: Theme.fontBody
            elide: Text.ElideMiddle

            HoverHandler { id: valueHover }
            ToolTip.visible: valueHover.hovered && infoRow.valueText !== ""
            ToolTip.delay: 500
            ToolTip.text: infoRow.valueText
        }
    }

    component DependencyRow: Rectangle {
        id: dependencyRow
        objectName: "pluginDependencyRow"

        property var dependency: ({})

        readonly property string dependencyId: String(
            dependency && dependency.id !== undefined && dependency.id !== null
            ? dependency.id : "")
        readonly property string dependencyStatus: String(
            dependency && dependency.status !== undefined && dependency.status !== null
            ? dependency.status : "")
        readonly property bool optional: dependency && dependency.optional === true
        readonly property bool blocking: dependency && dependency.blocking === true
        readonly property string statusTone: root.dependencyStatusTone(
            dependencyStatus, blocking)
        readonly property bool dangerRow: blocking || statusTone === "danger"
        readonly property color railColor: dangerRow ? Theme.danger
                                            : statusTone === "warning" ? Theme.warning
                                            : statusTone === "success" ? Theme.success
                                            : Theme.textMuted

        Layout.fillWidth: true
        Layout.preferredHeight: contentColumn.implicitHeight + 18
        radius: Theme.controlRadius
        color: dangerRow ? Theme.dangerSoft : Theme.surface
        border.width: 1
        border.color: dangerRow
                      ? Qt.rgba(Theme.danger.r, Theme.danger.g,
                                Theme.danger.b, 0.55)
                      : statusTone === "warning"
                        ? Qt.rgba(Theme.warning.r, Theme.warning.g,
                                  Theme.warning.b, 0.45)
                        : Theme.border

        Rectangle {
            x: 1
            y: 1
            width: 3
            height: dependencyRow.height - 2
            radius: Theme.radiusSmall
            color: dependencyRow.railColor
            Accessible.ignored: true
        }

        ColumnLayout {
            id: contentColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: 12
            anchors.rightMargin: 10
            anchors.topMargin: 9
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Label {
                    Layout.fillWidth: true
                    text: dependencyRow.dependencyId !== ""
                          ? dependencyRow.dependencyId : "—"
                    color: Theme.textPrimary
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontBody
                    font.weight: Font.DemiBold
                    elide: Text.ElideMiddle

                    HoverHandler { id: dependencyIdHover }
                    ToolTip.visible: dependencyIdHover.hovered
                                     && dependencyRow.dependencyId !== ""
                    ToolTip.delay: 500
                    ToolTip.text: dependencyRow.dependencyId
                }

                FluentTag {
                    visible: dependencyRow.optional
                    text: Language.text("可选")
                    tone: "neutral"
                }

                FluentTag {
                    text: root.dependencyStatusLabel(
                              dependencyRow.dependencyStatus)
                    tone: dependencyRow.statusTone
                }
            }

            Label {
                Layout.fillWidth: true
                text: root.dependencyMetaText(dependencyRow.dependency)
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }

            Label {
                Layout.fillWidth: true
                visible: text !== ""
                text: dependencyRow.dependency
                      && dependencyRow.dependency.message !== undefined
                      && dependencyRow.dependency.message !== null
                      ? Language.status(
                            String(dependencyRow.dependency.message)) : ""
                color: dependencyRow.dangerRow
                       ? Theme.textPrimary : Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 14

        FluentPageHeader {
            title: Language.text("插件管理")
            section: Language.text("系统")
            subtitle: Language.text("统一管理相机、算法与连接插件；安装、移除或重载会重建插件运行时")
            iconName: "settings"

            FluentStatusPill {
                visible: root.plugins.length > 0
                status: root.headerStatus
                text: root.headerStatusText
            }
            FluentButton {
                objectName: "addPluginButton"
                compact: true
                kind: "primary"
                label: Language.text("添加插件")
                iconName: "plus"
                available: root.canManagePlugins
                onClicked: pluginFolderDialog.open()
                ToolTip.visible: hovered
                ToolTip.delay: 450
                ToolTip.text: Language.text("选择包含插件清单和动态库的目录")
            }
            FluentButton {
                objectName: "reloadPluginsButton"
                compact: true
                label: Language.text("重新加载")
                iconName: "refresh"
                available: root.canManagePlugins
                onClicked: root.reloadPlugins()
            }
            FluentButton {
                objectName: "openPluginDirectoryButton"
                compact: true
                kind: "subtle"
                label: Language.text("打开目录")
                iconName: "folder"
                available: root.userPluginDirectory !== ""
                onClicked: FileConfig.revealPath(root.userPluginDirectory)
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 12

            FluentInfoBar {
                Layout.fillWidth: true
                visible: root.executionActive
                severity: "warning"
                closable: false
                title: Language.text("运行中")
                message: Language.text("运行期间不能添加、移除或重载插件，请先停止运行。")
            }

            FluentInfoBar {
                objectName: "pluginFeedbackBar"
                Layout.fillWidth: true
                visible: root.feedbackMessage !== ""
                severity: root.feedbackSeverity
                title: root.feedbackSeverity === "error"
                       ? Language.text("操作失败") : Language.text("操作完成")
                message: Language.status(root.feedbackMessage)
                onClosed: root.feedbackMessage = ""
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 12

                Rectangle {
                    Layout.preferredWidth: 288
                    Layout.minimumWidth: 260
                    Layout.fillHeight: true
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 8

                        FluentPanelHeader {
                            title: Language.text("插件")
                            meta: root.filteredPlugins.length + " / " + root.plugins.length
                        }

                        FluentTextField {
                            id: pluginSearchField
                            objectName: "pluginSearchField"
                            Layout.fillWidth: true
                            compact: true
                            placeholderText: Language.text("搜索插件")
                            accessibleLabel: Language.text("搜索插件")
                            onTextChanged: root.searchQuery = text
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            FluentComboBox {
                                id: pluginKindFilter
                                objectName: "pluginKindFilter"
                                Layout.fillWidth: true
                                compact: true
                                model: ["all", "camera", "algorithm", "connection"]
                                currentIndex: 0
                                displayText: root.kindFilterLabel(currentValue)
                                textFormatter: function(value) {
                                    return root.kindFilterLabel(value)
                                }
                                accessibleLabel: Language.text("插件类型")
                                onCurrentValueChanged: {
                                    root.kindFilterValue =
                                            String(currentValue || "all")
                                }
                            }
                            Label {
                                Layout.fillWidth: true
                                text: Language.text("相机") + " " + root.cameraCount
                                      + " · " + Language.text("算法") + " "
                                      + root.algorithmCount + " · "
                                      + Language.text("连接") + " "
                                      + root.connectionCount
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                elide: Text.ElideRight
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.border
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ListView {
                                id: pluginList
                                objectName: "pluginList"
                                anchors.fill: parent
                                clip: true
                                spacing: 2
                                boundsBehavior: Flickable.StopAtBounds
                                model: root.filteredPlugins
                                ScrollBar.vertical: FluentScrollBar { }

                                delegate: FluentListItem {
                                    id: pluginRow

                                    required property var modelData

                                    readonly property string pluginId:
                                        String(modelData.id || "")
                                    readonly property string pluginName:
                                        String(modelData.name || pluginId)
                                    readonly property string pluginStatus:
                                        String(modelData.status || "discovered")

                                    width: Math.max(0, pluginList.width - 10)
                                    title: pluginRow.pluginName
                                    subtitle: pluginRow.pluginId
                                              + (String(pluginRow.modelData.version || "") !== ""
                                                 ? " · " + pluginRow.modelData.version : "")
                                    tagText: root.pluginKindLabel(pluginRow.modelData.kind)
                                    tagTone: root.pluginKindTone(pluginRow.modelData.kind)
                                    markStatus: root.pluginPillStatus(pluginRow.pluginStatus)
                                    selected: root.selectedPluginId === pluginRow.pluginId
                                    tooltipText: root.pluginKindLabel(pluginRow.modelData.kind)
                                                 + " · " + root.pluginStatusLabel(pluginRow.pluginStatus)
                                                 + " · " + root.sourceLabel(pluginRow.modelData.source)
                                    onActivated: root.selectPlugin(pluginRow.pluginId)
                                }
                            }

                            FluentEmptyState {
                                anchors.centerIn: parent
                                width: Math.min(260, Math.max(160, parent.width - 16))
                                visible: root.filteredPlugins.length === 0
                                iconName: "folder"
                                title: root.plugins.length === 0
                                       ? Language.text("没有发现插件")
                                       : Language.text("没有匹配的插件")
                                description: root.plugins.length === 0
                                             ? Language.text("点击右上角「添加插件」，选择包含插件清单和动态库的目录")
                                             : Language.text("调整搜索或类型筛选，查看已安装的插件")
                                actionText: root.plugins.length === 0
                                            ? "" : Language.text("清除筛选")
                                onActionTriggered: root.clearFilters()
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
                        anchors.margins: 16
                        spacing: 8

                        FluentEmptyState {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: root.selectedPlugin === null
                            iconName: "settings"
                            title: root.plugins.length === 0
                                   ? Language.text("插件详情")
                                   : Language.text("选择一个插件查看详情")
                            description: root.plugins.length === 0
                                         ? Language.text("添加或安装插件后在此查看版本、路径与能力")
                                         : Language.text("从左侧选择插件；新增请点击右上角「添加插件」")
                        }

                        ScrollView {
                            id: detailScroll
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: root.selectedPlugin !== null
                            clip: true
                            contentWidth: availableWidth
                            ScrollBar.vertical: FluentScrollBar { }

                            ColumnLayout {
                                width: Math.max(0, detailScroll.availableWidth - 6)
                                spacing: 16

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Label {
                                            Layout.fillWidth: true
                                            text: root.selectedPlugin
                                                  ? String(root.selectedPlugin.name
                                                           || root.selectedPlugin.id || "")
                                                  : ""
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontTitle
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: root.selectedPlugin
                                                  ? String(root.selectedPlugin.id || "") : ""
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideMiddle
                                        }
                                    }

                                    FluentTag {
                                        visible: root.selectedPlugin !== null
                                        text: root.selectedPlugin
                                              ? root.pluginKindLabel(root.selectedPlugin.kind) : ""
                                        tone: root.selectedPlugin
                                              ? root.pluginKindTone(root.selectedPlugin.kind)
                                              : "neutral"
                                    }
                                    FluentStatusPill {
                                        visible: root.selectedPlugin !== null
                                        status: root.selectedPlugin
                                                ? root.pluginPillStatus(
                                                      root.selectedPlugin.status)
                                                : "idle"
                                        text: root.selectedPlugin
                                              ? root.pluginStatusLabel(root.selectedPlugin.status) : ""
                                    }
                                }

                                FluentInfoBar {
                                    objectName: "pluginErrorBar"
                                    Layout.fillWidth: true
                                    visible: root.selectedPlugin !== null
                                             && String(root.selectedPlugin.error || "") !== ""
                                    severity: root.selectedPlugin !== null
                                              && String(root.selectedPlugin.status || "").toLowerCase()
                                                 === "blocked"
                                              ? "warning" : "error"
                                    closable: false
                                    title: root.selectedPlugin !== null
                                           && String(root.selectedPlugin.status || "").toLowerCase()
                                              === "blocked"
                                           ? Language.text("插件依赖未满足")
                                           : Language.text("插件加载失败")
                                    message: root.selectedPlugin !== null
                                             ? Language.status(
                                                   String(root.selectedPlugin.error || "")) : ""
                                }

                                FluentDetailSection {
                                    title: Language.text("插件信息")

                                    InfoRow {
                                        labelText: Language.text("版本")
                                        valueText: root.selectedPlugin
                                                   ? String(root.selectedPlugin.version || "") : ""
                                    }
                                    InfoRow {
                                        labelText: Language.text("接口版本")
                                        valueText: root.selectedPlugin
                                                   ? "API " + String(root.selectedPlugin.apiVersion || "") : ""
                                    }
                                    InfoRow {
                                        labelText: Language.text("来源")
                                        valueText: root.selectedPlugin
                                                   ? root.sourceLabel(root.selectedPlugin.source) : ""
                                    }
                                    InfoRow {
                                        labelText: Language.text("安装目录")
                                        valueText: root.selectedPlugin
                                                   ? String(root.selectedPlugin.installDirectory || "") : ""
                                        mono: true
                                    }
                                    InfoRow {
                                        labelText: Language.text("清单文件")
                                        valueText: root.selectedPlugin
                                                   ? String(root.selectedPlugin.manifestPath || "") : ""
                                        mono: true
                                    }
                                    InfoRow {
                                        labelText: Language.text("插件库")
                                        valueText: root.selectedPlugin
                                                   ? String(root.selectedPlugin.libraryPath || "") : ""
                                        mono: true
                                    }
                                }

                                FluentDetailSection {
                                    objectName: "pluginDependenciesSection"
                                    Layout.fillWidth: true
                                    visible: root.selectedDependencies.length > 0
                                    title: Language.text("依赖插件")
                                    tagText: root.selectedDependencies.length > 0
                                             ? String(root.selectedDependencies.length) : ""
                                    tagTone: root.hasBlockingDependency
                                             ? "danger" : "neutral"
                                    contentSpacing: 7

                                    Repeater {
                                        model: root.selectedDependencies

                                        delegate: DependencyRow {
                                            id: dependencyItem
                                            required property var modelData
                                            dependency: dependencyItem.modelData || ({})
                                        }
                                    }
                                }

                                FluentDetailSection {
                                    objectName: "pluginDependentsSection"
                                    Layout.fillWidth: true
                                    visible: root.selectedDependentRows.length > 0
                                    title: Language.text("被以下插件依赖")
                                    tagText: root.selectedDependentRows.length > 0
                                             ? String(root.selectedDependentRows.length) : ""

                                    Flow {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Repeater {
                                            model: root.selectedDependentRows

                                            delegate: Row {
                                                id: dependentRow
                                                required property var modelData
                                                spacing: 4

                                                FluentTag {
                                                    text: dependentRow.modelData.id
                                                    tone: "neutral"
                                                    mono: true
                                                }
                                                FluentTag {
                                                    visible: dependentRow.modelData.relationKnown
                                                             === true
                                                    text: dependentRow.modelData.optional
                                                          ? Language.text("可选依赖")
                                                          : Language.text("必需依赖")
                                                    tone: dependentRow.modelData.optional
                                                          ? "neutral" : "accent"
                                                }
                                            }
                                        }
                                    }
                                }

                                FluentDetailSection {
                                    visible: root.selectedPlugin !== null
                                             && String(root.selectedPlugin.kind) === "algorithm"
                                    title: Language.text("算法类型")
                                    tagText: root.selectedAlgorithmTypes.length > 0
                                             ? String(root.selectedAlgorithmTypes.length) : ""

                                    Flow {
                                        Layout.fillWidth: true
                                        visible: root.selectedAlgorithmTypes.length > 0
                                        spacing: 6

                                        Repeater {
                                            model: root.selectedAlgorithmTypes
                                            delegate: FluentTag {
                                                required property string modelData
                                                text: modelData
                                                tone: "accent"
                                                mono: true
                                            }
                                        }
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        visible: root.selectedAlgorithmTypes.length === 0
                                        text: Language.text("未发现算法类型")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontBody
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("脚本通过 createAlgorithm() / callProcess() 使用这些算法类型，整机配方也会保存和恢复插件算法实例。")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                    }
                                }

                                FluentDetailSection {
                                    visible: root.selectedPlugin !== null
                                             && String(root.selectedPlugin.kind) === "connection"
                                    title: Language.text("连接类型")
                                    tagText: root.selectedConnectionTypes.length > 0
                                             ? String(root.selectedConnectionTypes.length) : ""

                                    Flow {
                                        Layout.fillWidth: true
                                        visible: root.selectedConnectionTypes.length > 0
                                        spacing: 6

                                        Repeater {
                                            model: root.selectedConnectionTypes
                                            delegate: FluentTag {
                                                required property var modelData
                                                text: String(modelData.label || modelData.type || "")
                                                tone: "success"
                                            }
                                        }
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        visible: root.selectedConnectionTypes.length > 0
                                        text: {
                                            const parts = []
                                            for (let i = 0; i < root.selectedConnectionTypes.length; ++i)
                                                parts.push(String(root.selectedConnectionTypes[i].type || ""))
                                            return parts.join(" · ")
                                        }
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        visible: root.selectedConnectionTypes.length === 0
                                        text: Language.text("未发现连接类型")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontBody
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("在连接页面选择该插件提供的连接类型，再配置由插件声明的字段。未知扩展参数会原样保留。")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                    }
                                }

                                Label {
                                    Layout.fillWidth: true
                                    visible: root.selectedPlugin !== null
                                             && String(root.selectedPlugin.kind) === "camera"
                                    text: Language.text("在连接或相机页面选择该插件提供的相机类型，再配置设备、连接和相机参数预设。")
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontBody
                                    lineHeight: Theme.lineHeightBody
                                    lineHeightMode: Text.FixedHeight
                                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                }
                            }
                        }

                        FluentFormFooter {
                            visible: root.selectedPlugin !== null
                            statusText: root.removeHint
                            statusTone: root.executionActive
                                        || (root.selectedPlugin !== null
                                            && root.selectedPlugin.removable !== true)
                                        || root.requiredDependents.length > 0
                                        ? "warning" : "neutral"

                            FluentButton {
                                objectName: "removePluginButton"
                                compact: true
                                label: Language.text("移除插件")
                                iconName: "minus"
                                kind: "danger"
                                available: root.canRemoveSelected
                                onClicked: root.requestRemoveSelectedPlugin()
                                ToolTip.visible: hovered
                                ToolTip.delay: 450
                                ToolTip.text: root.selectedPlugin !== null
                                              && root.selectedPlugin.removable !== true
                                              ? Language.text("随应用提供的插件不可在此移除")
                                              : root.requiredDependents.length > 0
                                                ? Language.text("该插件被其他插件依赖，不能移除")
                                                : root.executionActive
                                                  ? Language.text("运行中不能移除插件")
                                                  : Language.text("从用户插件目录删除该插件")
                            }
                        }
                    }
                }
            }
        }
    }

    FolderDialog {
        id: pluginFolderDialog
        objectName: "pluginInstallDialog"
        title: Language.text("选择插件目录")
        onAccepted: root.installPluginFolder(selectedFolder)
    }

    Popup {
        id: removePluginDialog
        objectName: "removePluginDialog"
        anchors.centerIn: Overlay.overlay
        width: Math.min(440, Overlay.overlay ? Overlay.overlay.width - 40 : 440)
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 20

        // 统一浮层过渡：淡入 + 上浮 + 轻微放大
        FluentPopupTransition {
            id: popupTransition
            target: removePluginDialog
            riseDistance: 10
        }
        enter: popupTransition.enterTransition
        exit: popupTransition.exitTransition

        background: Rectangle {
            color: Theme.panel
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
            // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
            FluentElevation {
                level: "overlay"
                target: removePluginDialog
            }
        }

        contentItem: ColumnLayout {
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Label {
                    Layout.fillWidth: true
                    text: Language.text("移除插件？")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
            }

            Label {
                Layout.fillWidth: true
                text: Language.text("将从用户插件目录删除该插件，并重新扫描全部插件：")
                      + "\n"
                      + (root.selectedPlugin
                         ? String(root.selectedPlugin.name || root.selectedPlugin.id || "")
                         : root.selectedPluginId)
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }

            Label {
                Layout.fillWidth: true
                text: Language.text("插件重载会释放当前由插件创建的相机和算法实例；已安装的文件无法恢复。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }
                FluentButton {
                    objectName: "cancelRemovePluginButton"
                    label: Language.text("取消")
                    onClicked: removePluginDialog.close()
                }
                FluentButton {
                    objectName: "confirmRemovePluginButton"
                    kind: "danger"
                    label: Language.text("移除")
                    iconName: "minus"
                    available: root.canRemoveSelected
                    onClicked: {
                        removePluginDialog.close()
                        root.removeSelectedPlugin()
                    }
                }
            }
        }
    }
}
