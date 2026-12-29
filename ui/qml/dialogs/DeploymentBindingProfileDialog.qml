pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"
import "../logic/ConnectionTypeSchema.js" as ConnectionSchema

// 部署包现场绑定配置档工作台：查看/新建/编辑/删除配置档。
//
// 约束（与后端契约一致）：
// - 配置档只保存描述符声明的非凭据 site 字段；secret 与 opaque 值不写入。
// - 保存携带 expectedRevision；stale 提示并重新加载，不静默覆盖。
// - 删除绑定通过 removeBindings 传给 saveSiteBindingProfile。
// - 连接/字段全部来自 connectionManager 的描述符，不在界面写死清单。
Popup {
    id: root
    objectName: "deploymentBindingProfileDialog"

    // 配方管理器（提供 list/save/remove API）
    property var recipeMgr: null
    // 连接管理器（提供连接类型描述符）
    property var connectionMgr: null

    property var profiles: []
    property bool profilesLoaded: false
    property string selectedProfileId: ""
    property string selectedRevision: ""
    // 导入弹窗当前使用的配置档；用来判断是否需要通知父页面切换。
    property string importSelectedProfileId: ""
    property string draftLabel: ""
    property string feedbackText: ""
    property bool feedbackIsError: false
    property bool busy: false

    // 草稿绑定：[{connectionName, type, providerId, values:{field:value}}]
    property var draftBindings: []
    // 已从草稿里删除的绑定：保存时通过 removeBindings 传给后端
    property var removedBindings: []
    // 新增绑定时选择的连接名称与类型
    property string draftConnectionName: ""
    property string draftConnectionType: ""

    readonly property bool compact: width < 760
    readonly property var selectedProfile: root.profileById(root.selectedProfileId)
    readonly property var connectionDescriptors: {
        var source = null
        if (root.connectionMgr) {
            try {
                source = root.connectionMgr.connectionTypes
            } catch (error) {
                source = null
            }
        }
        var normalized = ConnectionSchema.normalizeDescriptorList(source, true)
        var result = []
        for (var i = 0; i < normalized.length; ++i) {
            var item = normalized[i] || ({})
            if (String(item.type || "") === "")
                continue
            result.push(item)
        }
        return result
    }
    readonly property var connectionTypeOptions: {
        var result = []
        for (var i = 0; i < root.connectionDescriptors.length; ++i) {
            var item = root.connectionDescriptors[i] || ({})
            var type = String(item.type || "")
            if (type === "")
                continue
            result.push({
                type: type,
                label: ConnectionSchema.descriptorLabel(item, Language.language,
                                                        root.translate)
            })
        }
        return result
    }
    readonly property bool canSave: String(root.draftLabel || "").trim() !== ""
            && !root.busy

    signal profileSelected(string profileId)
    signal profileListChanged()

    function translate(text) {
        return Language.text(text)
    }

    function setFeedback(message, isError) {
        feedbackText = Language.status(String(message || ""))
        feedbackIsError = isError === true
    }

    function clearFeedback() {
        feedbackText = ""
        feedbackIsError = false
    }

    function profileById(id) {
        for (var i = 0; i < root.profiles.length; ++i) {
            var item = root.profiles[i] || ({})
            if (String(item.id || "") === String(id || ""))
                return item
        }
        return ({})
    }

    function descriptorForType(type) {
        return ConnectionSchema.descriptorFor(root.connectionMgr, type, true)
    }

    function bindingProviderId(binding) {
        const item = binding || ({})
        const declared = String(item.providerId || item.pluginId || "").trim()
        if (declared !== "")
            return declared
        const descriptor = root.descriptorForType(String(item.type || ""))
        return String(descriptor.providerId || descriptor.pluginId || "").trim()
    }

    function bindingIdentity(binding) {
        const item = binding || ({})
        return String(item.connectionName || "") + "\u001f"
                + String(item.type || "") + "\u001f"
                + root.bindingProviderId(item)
    }

    function siteFieldsForType(type) {
        var result = []
        var fields = ConnectionSchema.fieldsOf(descriptorForType(type))
        for (var i = 0; i < fields.length; ++i) {
            var field = fields[i] || ({})
            if (field.site !== true || field.secret === true)
                continue
            result.push(field)
        }
        return result
    }

    function siteFieldsForBinding(binding) {
        if (binding && binding.supported === false)
            return []
        return root.siteFieldsForType(String((binding || ({})).type || ""))
    }

    function fieldLabel(field) {
        return ConnectionSchema.fieldLabel(field, Language.language, root.translate)
    }

    function bindingsFromProfile(profile) {
        // publicProfile.bindings[] 里 values 只包含非凭据 site 字段
        var result = []
        var list = profile && profile.bindings ? profile.bindings : []
        var allFields = profile && profile.fields ? profile.fields : []
        for (var i = 0; i < list.length; ++i) {
            var binding = list[i] || ({})
            const connectionName = String(binding.connectionName || "")
            const type = String(binding.type || "")
            const providerId = root.bindingProviderId(binding)
            const opaqueFields = []
            for (var f = 0; f < allFields.length; ++f) {
                const info = allFields[f] || ({})
                if (info.opaque !== true)
                    continue
                if (String(info.connectionName || "") !== connectionName
                        || String(info.type || "") !== type
                        || String(info.providerId || "") !== providerId)
                    continue
                opaqueFields.push({
                    field: String(info.field || ""),
                    label: String(info.label || info.field || ""),
                    message: String(info.message || "")
                })
            }
            const values = {}
            const sourceValues = binding.values || ({})
            for (var key in sourceValues)
                values[key] = sourceValues[key]
            result.push({
                connectionName: connectionName,
                type: type,
                providerId: providerId,
                supported: binding.supported !== false,
                opaque: binding.opaque === true || opaqueFields.length > 0,
                opaqueFields: opaqueFields,
                values: values
            })
        }
        return result
    }

    function bindingOpaqueSummary(binding) {
        if (!binding)
            return ""
        if (binding.supported === false) {
            return Language.text(
                "当前工位缺少该连接类型的描述符，配置将原样保留且不会应用")
        }
        const fields = binding.opaqueFields || []
        if (fields.length === 0)
            return ""
        const names = []
        for (var i = 0; i < fields.length; ++i) {
            const item = fields[i] || ({})
            const label = String(item.label || "")
            const field = String(item.field || "")
            if (label !== "" && label !== field)
                names.push(label + " (" + field + ")")
            else if (field !== "" || label !== "")
                names.push(field !== "" ? field : label)
        }
        return Language.text("未声明字段将原样保留且不会应用：")
                + names.join(Language.english ? ", " : "、")
    }

    function upsertProfile(profile) {
        const incoming = profile || ({})
        const id = String(incoming.id || "")
        if (id === "")
            return
        var next = []
        var replaced = false
        for (var i = 0; i < root.profiles.length; ++i) {
            const item = root.profiles[i] || ({})
            if (String(item.id || "") === id) {
                next.push(incoming)
                replaced = true
            } else {
                next.push(item)
            }
        }
        if (!replaced)
            next.push(incoming)
        root.profiles = next
    }

    function loadProfilesInternal(emitListChanged) {
        root.profilesLoaded = true
        if (!root.recipeMgr
                || typeof root.recipeMgr.listSiteBindingProfiles !== "function") {
            root.setFeedback(Language.text("当前配方管理器不支持现场绑定配置档"), true)
            return false
        }
        var result = root.recipeMgr.listSiteBindingProfiles() || ({})
        if (result.ok !== true) {
            root.setFeedback(result.error || root.recipeMgr.lastError
                             || Language.text("配置档列表读取失败"), true)
            root.profiles = []
            return false
        }
        root.profiles = result.profiles || []
        if (root.selectedProfileId !== ""
                && !root.profileById(root.selectedProfileId).id) {
            root.setFeedback(
                Language.text("当前选中的配置档已被删除，已回到手动填写"), true)
            root.selectedProfileId = ""
            root.selectedRevision = ""
        } else {
            root.clearFeedback()
        }
        if (emitListChanged !== false)
            root.profileListChanged()
        return true
    }

    function loadProfiles() {
        return root.loadProfilesInternal(true)
    }

    function loadProfileIntoDraft(id, emitSelection) {
        var profile = root.profileById(id)
        if (!profile.id)
            return false
        root.selectedProfileId = String(profile.id || "")
        root.selectedRevision = String(profile.revision || "")
        root.draftLabel = String(profile.label || "")
        root.draftBindings = root.bindingsFromProfile(profile)
        root.removedBindings = []
        root.draftConnectionName = ""
        root.draftConnectionType = ""
        root.clearFeedback()
        if (emitSelection === true) {
            root.importSelectedProfileId = root.selectedProfileId
            root.profileSelected(root.selectedProfileId)
        }
        return true
    }

    function selectProfile(id) {
        return root.loadProfileIntoDraft(id, true)
    }

    function newBlankProfile() {
        root.selectedProfileId = ""
        root.selectedRevision = ""
        root.draftLabel = ""
        root.draftBindings = []
        root.removedBindings = []
        root.draftConnectionName = ""
        root.draftConnectionType = ""
        root.clearFeedback()
    }

    function createFromSeed(bindings, label) {
        // 从当前导入的合规非凭据绑定值创建配置档
        var result = []
        var grouped = {}
        var list = bindings || []
        for (var i = 0; i < list.length; ++i) {
            var item = list[i] || ({})
            var type = String(item.type || "")
            var values = item.values ? item.values : ({})
            var safeValues = {}
            var declared = root.siteFieldsForType(type)
            for (var k = 0; k < declared.length; ++k) {
                var key = String(declared[k].key || "")
                if (key === "")
                    continue
                if (!Object.prototype.hasOwnProperty.call(values, key))
                    continue
                var value = values[key]
                if (value === undefined || value === null || value === "")
                    continue
                safeValues[key] = value
            }
            if (Object.keys(safeValues).length === 0)
                continue
            var candidate = {
                connectionName: String(item.connectionName || ""),
                type: type,
                providerId: root.bindingProviderId(item),
                values: safeValues
            }
            var identity = root.bindingIdentity(candidate)
            var existing = grouped[identity]
            if (!existing) {
                grouped[identity] = candidate
                result.push(candidate)
                continue
            }
            for (var fieldKey in safeValues)
                existing.values[fieldKey] = safeValues[fieldKey]
        }
        root.selectedProfileId = ""
        root.selectedRevision = ""
        root.draftLabel = String(label || "")
        root.draftBindings = result
        root.removedBindings = []
        root.draftConnectionName = ""
        root.draftConnectionType = ""
        root.setFeedback(result.length > 0
                         ? Language.text("已从当前导入值创建草稿，确认后保存")
                         : Language.text("配置档里没有可用的现场字段"),
                         result.length === 0)
    }

    function removeDraftBinding(index) {
        if (index < 0 || index >= root.draftBindings.length)
            return
        var removed = root.draftBindings[index] || ({})
        // 删除绑定必须走 removeBindings：后端保存时会把 bindings 与已有绑定合并，
        // 只从草稿里删掉并不会真的删除磁盘上的绑定。
        var removals = root.removedBindings.slice()
        removals.push({
            connectionName: String(removed.connectionName || ""),
            type: String(removed.type || ""),
            providerId: root.bindingProviderId(removed)
        })
        root.removedBindings = removals
        var next = []
        for (var i = 0; i < root.draftBindings.length; ++i) {
            if (i !== index)
                next.push(root.draftBindings[i])
        }
        root.draftBindings = next
    }

    function draftBindingValue(binding, fieldKey) {
        var values = binding && binding.values ? binding.values : ({})
        if (!Object.prototype.hasOwnProperty.call(values, fieldKey))
            return ""
        var value = values[fieldKey]
        return value === undefined || value === null ? "" : value
    }

    function setDraftBindingValue(index, fieldKey, value) {
        if (index < 0 || index >= root.draftBindings.length)
            return
        var bindings = root.draftBindings.slice()
        var binding = bindings[index] || ({})
        var values = binding.values ? binding.values : ({})
        var next = {}
        for (var key in values)
            next[key] = values[key]
        if (value === undefined || value === null || value === "") {
            delete next[fieldKey]
        } else {
            next[fieldKey] = value
        }
        binding.values = next
        bindings[index] = binding
        root.draftBindings = bindings
    }

    function addDraftBinding() {
        const name = String(root.draftConnectionName || "").trim()
        const type = String(root.draftConnectionType || "").trim()
        if (name === "" || type === "") {
            root.setFeedback(
                Language.text("新增的绑定需要先选择连接名称和连接类型"), true)
            return
        }
        const providerId = root.bindingProviderId({ type: type })
        for (var i = 0; i < root.draftBindings.length; ++i) {
            var existing = root.draftBindings[i] || ({})
            if (String(existing.connectionName || "") === name
                    && String(existing.type || "") === type
                    && root.bindingProviderId(existing) === providerId) {
                root.setFeedback(Language.text("配置档包含重复绑定"), true)
                return
            }
        }
        var next = root.draftBindings.slice()
        next.push({
            connectionName: name,
            type: type,
            providerId: providerId,
            supported: true,
            opaque: false,
            opaqueFields: [],
            values: ({})
        })
        root.draftBindings = next
        // 重新添加同名绑定时取消待删除项（后端先删后 upsert）。
        var removals = []
        for (var r = 0; r < root.removedBindings.length; ++r) {
            var removal = root.removedBindings[r] || ({})
            if (String(removal.connectionName || "") === name
                    && String(removal.type || "") === type
                    && root.bindingProviderId(removal) === providerId)
                continue
            removals.push(removal)
        }
        root.removedBindings = removals
        root.clearFeedback()
    }

    function bindingPayload() {
        var result = []
        for (var i = 0; i < root.draftBindings.length; ++i) {
            var binding = root.draftBindings[i] || ({})
            var values = {}
            var source = binding.values ? binding.values : ({})
            var declared = root.siteFieldsForBinding(binding)
            for (var k = 0; k < declared.length; ++k) {
                var key = String(declared[k].key || "")
                if (key === "")
                    continue
                var value = Object.prototype.hasOwnProperty.call(source, key)
                        ? source[key] : undefined
                // 后端是补丁语义：显式 null 才会删除旧值，省略表示保留。
                // false 与 0 都是有效值，不能当作空值处理。
                if (value === undefined || value === null || value === "")
                    values[key] = null
                else
                    values[key] = value
            }
            var entry = {
                connectionName: String(binding.connectionName || ""),
                type: String(binding.type || ""),
                values: values
            }
            const providerId = root.bindingProviderId(binding)
            if (providerId !== "")
                entry.providerId = providerId
            result.push(entry)
        }
        return result
    }

    function saveProfile() {
        if (!root.recipeMgr
                || typeof root.recipeMgr.saveSiteBindingProfile !== "function") {
            root.setFeedback(Language.text("当前配方管理器不支持现场绑定配置档"), true)
            return
        }
        if (root.busy)
            return
        const label = String(root.draftLabel || "").trim()
        if (label === "") {
            root.setFeedback(Language.text("配置档名称不能为空"), true)
            return
        }
        root.busy = true
        var payload = ({
            label: label,
            bindings: root.bindingPayload()
        })
        if (root.removedBindings.length > 0)
            payload.removeBindings = root.removedBindings.slice()
        if (root.selectedProfileId !== "")
            payload.id = String(root.selectedProfileId)
        var expected = root.selectedProfileId !== ""
                ? String(root.selectedRevision || "") : ""
        var result = root.recipeMgr.saveSiteBindingProfile(payload, expected) || ({})
        root.busy = false
        if (result.ok !== true) {
            const code = String(result.code || "")
            if (code === "stale") {
                const message = String(
                    result.error
                    || Language.text("现场绑定配置档已被其他操作修改，请刷新后重试"))
                root.loadProfilesInternal(false)
                const refreshed = root.profileById(root.selectedProfileId)
                if (refreshed.id) {
                    const latestRevision = String(
                        result.currentRevision || refreshed.revision || "")
                    if (latestRevision !== "")
                        root.selectedRevision = latestRevision
                    root.setFeedback(
                        Language.status(message) + " "
                        + Language.text("已更新修订号，草稿已保留，请再次保存"),
                        true)
                } else {
                    root.selectedProfileId = ""
                    root.selectedRevision = ""
                    root.removedBindings = []
                    root.setFeedback(
                        Language.status(message) + " "
                        + Language.text("配置档已被删除，当前草稿将另存为新配置档"),
                        true)
                }
                root.profileListChanged()
            } else {
                root.setFeedback(result.error || root.recipeMgr.lastError
                                 || Language.text("配置档保存失败"), true)
            }
            return
        }
        const savedProfile = result.profile && result.profile.id
                ? result.profile : ({})
        const savedId = String(savedProfile.id || root.selectedProfileId || "")
        root.loadProfilesInternal(false)
        if (savedProfile.id)
            root.upsertProfile(savedProfile)
        root.removedBindings = []
        root.selectedProfileId = savedId
        root.selectedRevision = String(
            result.revision || savedProfile.revision
            || root.selectedRevision || "")
        root.draftLabel = label
        root.setFeedback(Language.text("配置档已保存，修订号已更新"), false)
        root.profileListChanged()
        if (savedId !== "" && savedId !== root.importSelectedProfileId) {
            root.importSelectedProfileId = savedId
            root.profileSelected(savedId)
        }
    }

    function deleteProfile() {
        if (!root.recipeMgr
                || typeof root.recipeMgr.removeSiteBindingProfile !== "function") {
            root.setFeedback(Language.text("当前配方管理器不支持现场绑定配置档"), true)
            return
        }
        const id = String(root.selectedProfileId || "")
        if (id === "" || root.busy)
            return
        root.busy = true
        var result = root.recipeMgr.removeSiteBindingProfile(
                    id, String(root.selectedRevision || "")) || ({})
        root.busy = false
        if (result.ok !== true) {
            const code = String(result.code || "")
            if (code === "stale") {
                const message = String(
                    result.error
                    || Language.text("现场绑定配置档已被其他操作修改，请刷新后重试"))
                root.loadProfilesInternal(false)
                const refreshed = root.profileById(root.selectedProfileId)
                const latestRevision = String(
                    result.currentRevision
                    || (refreshed.id ? refreshed.revision : "")
                    || root.selectedRevision || "")
                if (latestRevision !== "")
                    root.selectedRevision = latestRevision
                root.setFeedback(
                    Language.status(message) + " "
                    + Language.text("已更新修订号，草稿已保留，请确认后重试"),
                    true)
                root.profileListChanged()
            } else {
                root.setFeedback(result.error || root.recipeMgr.lastError
                                 || Language.text("配置档删除失败"), true)
            }
            return
        }
        root.selectedProfileId = ""
        root.selectedRevision = ""
        root.draftLabel = ""
        root.draftBindings = []
        root.removedBindings = []
        root.loadProfilesInternal(false)
        root.setFeedback(Language.text("配置档已删除"), false)
        root.profileListChanged()
        if (root.importSelectedProfileId !== "") {
            root.importSelectedProfileId = ""
            root.profileSelected("")
        }
    }

    function openManagerWithPreferred(preferredProfileId) {
        root.importSelectedProfileId = String(preferredProfileId || "")
        root.newBlankProfile()
        if (root.loadProfilesInternal(false) && root.profiles.length > 0) {
            var target = root.importSelectedProfileId
            if (target === "" || !root.profileById(target).id)
                target = String((root.profiles[0] || ({})).id || "")
            if (target !== "")
                root.loadProfileIntoDraft(target, false)
        }
        root.open()
    }

    function openManager() {
        root.openManagerWithPreferred("")
    }

    function openForNew() {
        root.importSelectedProfileId = ""
        root.newBlankProfile()
        root.loadProfilesInternal(false)
        root.open()
    }

    function openForSeedWithPreferred(bindings, label, preferredProfileId) {
        root.importSelectedProfileId = String(preferredProfileId || "")
        root.newBlankProfile()
        root.loadProfilesInternal(false)
        root.createFromSeed(bindings, label)
        root.open()
    }

    function openForSeed(bindings, label) {
        root.openForSeedWithPreferred(bindings, label, "")
    }

    onAboutToShow: {
        if (!root.profilesLoaded)
            root.loadProfilesInternal(false)
    }
    onClosed: {
        root.clearFeedback()
        root.busy = false
    }

    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    width: Math.min(960, (Overlay.overlay ? Overlay.overlay.width : 1280) - 24)
    height: Math.min(760, (Overlay.overlay ? Overlay.overlay.height : 820) - 24)
    padding: 0

    background: Rectangle {
        radius: Theme.dialogRadius
        color: Theme.surfaceRaised
        border.width: 1
        border.color: Theme.borderStrong
    }

    contentItem: Item {
        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 58
                color: Theme.panel
                radius: Theme.dialogRadius

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spacingLg
                    anchors.rightMargin: Theme.spacingLg
                    spacing: 10

                    FluentIconBadge {
                        iconName: "settings"
                        tone: "accent"
                        size: 34
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("现场绑定配置档")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontTitle
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("配置档只保存描述符声明的非凭据现场字段；凭据仅在导入时临时输入。")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }
                    }

                    FluentTag {
                        text: String(root.profiles.length) + " "
                              + Language.text("个配置档")
                        tone: "neutral"
                    }

                    FluentButton {
                        compact: true
                        kind: "subtle"
                        iconName: "close"
                        label: Language.text("关闭")
                        onClicked: root.close()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Theme.border
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: Theme.spacingMd
                Layout.rightMargin: Theme.spacingMd
                Layout.topMargin: Theme.spacingMd
                Layout.bottomMargin: Theme.spacingSm
                columns: root.compact ? 1 : 2
                columnSpacing: Theme.spacingMd
                rowSpacing: Theme.spacingMd

                Rectangle {
                    Layout.fillWidth: root.compact
                    Layout.fillHeight: !root.compact
                    Layout.preferredWidth: root.compact ? -1 : 268
                    Layout.maximumWidth: root.compact ? -1 : 300
                    Layout.minimumWidth: root.compact ? 0 : 220
                    Layout.preferredHeight: root.compact ? 176 : -1
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: Theme.spacingSm
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Label {
                                Layout.fillWidth: true
                                text: Language.text("现场绑定配置档")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                            FluentButton {
                                objectName: "deploymentBindingProfileRefresh"
                                compact: true
                                kind: "subtle"
                                iconName: "refresh"
                                label: Language.text("刷新")
                                onClicked: root.loadProfiles()
                            }
                        }

                        ScrollView {
                            id: profileListScroll
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            contentWidth: availableWidth
                            ScrollBar.vertical: FluentScrollBar { }

                            ColumnLayout {
                                width: profileListScroll.availableWidth
                                spacing: 3

                                Repeater {
                                    model: root.profiles
                                    delegate: Rectangle {
                                        id: profileRow
                                        required property var modelData
                                        required property int index

                                        readonly property bool selected:
                                            String(profileRow.modelData.id || "")
                                            === String(root.selectedProfileId || "")

                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 40
                                        radius: Theme.controlRadius
                                        color: profileRow.selected
                                               ? Theme.selection : Theme.surface
                                        border.width: 1
                                        border.color: profileRow.selected
                                                      ? Theme.accentLine : Theme.border

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 8
                                            anchors.rightMargin: 8
                                            spacing: 6

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 0

                                                Label {
                                                    Layout.fillWidth: true
                                                    text: String(profileRow.modelData.label
                                                                 || profileRow.modelData.id || "")
                                                    color: Theme.textPrimary
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fontCaption
                                                    font.weight: Font.Medium
                                                    elide: Text.ElideRight
                                                }
                                                Label {
                                                    Layout.fillWidth: true
                                                    text: String(profileRow.modelData.id || "")
                                                    color: Theme.textMuted
                                                    font.family: Theme.fontFamilyMono
                                                    font.pixelSize: Theme.fontMicro
                                                    elide: Text.ElideMiddle
                                                }
                                            }

                                            FluentTag {
                                                text: Number(profileRow.modelData.bindingCount || 0)
                                                      + " " + Language.text("项绑定")
                                                tone: "neutral"
                                            }
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.selectProfile(
                                                          String(profileRow.modelData.id || ""))
                                        }
                                    }
                                }

                                Label {
                                    Layout.fillWidth: true
                                    visible: root.profiles.length === 0
                                    text: Language.text("还没有现场绑定配置档")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.Wrap
                                }
                            }
                        }

                        FluentButton {
                            objectName: "deploymentBindingProfileNew"
                            Layout.fillWidth: true
                            compact: true
                            kind: "secondary"
                            iconName: "plus"
                            label: Language.text("新建空白配置档")
                            onClicked: root.newBlankProfile()
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: root.compact ? 0 : 320
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: Theme.spacingSm
                        spacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3

                            Label {
                                text: Language.text("配置档名称")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.Medium
                            }
                            FluentTextField {
                                id: labelField
                                objectName: "deploymentBindingProfileLabel"
                                Layout.fillWidth: true
                                compact: true
                                placeholderText: Language.text("配置档名称")
                                onTextEdited: root.draftLabel = text
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Label {
                                Layout.fillWidth: true
                                text: Language.text("配置档修订号")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMicro
                                elide: Text.ElideRight
                            }
                            Label {
                                text: String(root.selectedRevision || "—")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontMicro
                                elide: Text.ElideMiddle
                                Layout.maximumWidth: 150
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.border
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Label {
                                Layout.fillWidth: true
                                text: Language.text("绑定")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                        }

                        ScrollView {
                            id: bindingScroll
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            contentWidth: availableWidth
                            ScrollBar.vertical: FluentScrollBar { }

                            ColumnLayout {
                                width: bindingScroll.availableWidth
                                spacing: 6

                                Repeater {
                                    model: root.draftBindings
                                    delegate: Rectangle {
                                        id: bindingCard
                                        required property var modelData
                                        required property int index

                                        Layout.fillWidth: true
                                        Layout.preferredHeight:
                                                bindingCardLayout.implicitHeight + 14
                                        radius: Theme.controlRadius
                                        color: Theme.surface
                                        border.width: 1
                                        border.color: Theme.border

                                        ColumnLayout {
                                            id: bindingCardLayout
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.leftMargin: 8
                                            anchors.rightMargin: 8
                                            anchors.topMargin: 7
                                            spacing: 5

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 6

                                                Label {
                                                    Layout.fillWidth: true
                                                    text: String(bindingCard.modelData.connectionName || "")
                                                    color: Theme.textPrimary
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fontCaption
                                                    font.weight: Font.Medium
                                                    elide: Text.ElideRight
                                                }
                                                FluentTag {
                                                    text: String(bindingCard.modelData.type || "")
                                                    tone: "accent"
                                                    mono: true
                                                }
                                                FluentTag {
                                                    visible: String(bindingCard.modelData.providerId
                                                                    || "") !== ""
                                                    text: String(bindingCard.modelData.providerId || "")
                                                    tone: "neutral"
                                                    mono: true
                                                }
                                                FluentButton {
                                                    compact: true
                                                    kind: "subtle"
                                                    iconName: "close"
                                                    label: Language.text("删除绑定")
                                                    onClicked: root.removeDraftBinding(
                                                                      bindingCard.index)
                                                }
                                            }

                                            Repeater {
                                                model: root.siteFieldsForBinding(
                                                           bindingCard.modelData)
                                                delegate: GridLayout {
                                                    id: fieldRow
                                                    required property var modelData

                                                    Layout.fillWidth: true
                                                    columns: root.compact ? 1 : 2
                                                    columnSpacing: 8
                                                    rowSpacing: 4

                                                    Label {
                                                        Layout.fillWidth: root.compact
                                                        Layout.preferredWidth: root.compact ? -1 : 132
                                                        text: root.fieldLabel(fieldRow.modelData)
                                                        color: Theme.textSecondary
                                                        font.family: Theme.fontFamily
                                                        font.pixelSize: Theme.fontMicro
                                                        elide: Text.ElideRight
                                                    }

                                                    BindingValueEditor {
                                                        Layout.fillWidth: true
                                                        Layout.preferredHeight: 26
                                                        field: fieldRow.modelData
                                                        value: root.draftBindingValue(
                                                                   bindingCard.modelData,
                                                                   String(fieldRow.modelData.key || ""))
                                                        onValueEdited: function(newValue) {
                                                            root.setDraftBindingValue(
                                                                bindingCard.index,
                                                                String(fieldRow.modelData.key || ""),
                                                                newValue)
                                                        }
                                                    }
                                                }
                                            }

                                            Label {
                                                Layout.fillWidth: true
                                                visible: root.siteFieldsForBinding(
                                                             bindingCard.modelData).length === 0
                                                         && root.bindingOpaqueSummary(
                                                             bindingCard.modelData) === ""
                                                text: Language.text("配置档里没有可用的现场字段")
                                                color: Theme.textMuted
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontMicro
                                                wrapMode: Text.Wrap
                                            }

                                            Label {
                                                Layout.fillWidth: true
                                                visible: root.bindingOpaqueSummary(
                                                             bindingCard.modelData) !== ""
                                                text: root.bindingOpaqueSummary(
                                                          bindingCard.modelData)
                                                color: Theme.textMuted
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontMicro
                                                wrapMode: Text.Wrap
                                            }
                                        }
                                    }
                                }

                                Label {
                                    Layout.fillWidth: true
                                    visible: root.draftBindings.length === 0
                                    text: Language.text("没有可保存的绑定")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.Wrap
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 1
                                    color: Theme.border
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: Language.text("新增绑定")
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    font.weight: Font.DemiBold
                                }

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: root.compact ? 1 : 2
                                    columnSpacing: 8
                                    rowSpacing: 5

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3

                                        Label {
                                            text: Language.text("连接名称")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                        }
                                        FluentTextField {
                                            id: connectionNameField
                                            objectName: "deploymentBindingProfileConnectionName"
                                            Layout.fillWidth: true
                                            compact: true
                                            placeholderText: Language.text("连接名称")
                                            onTextEdited: root.draftConnectionName = text
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3

                                        Label {
                                            text: Language.text("连接类型")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                        }
                                        FluentComboBox {
                                            id: connectionTypeCombo
                                            objectName: "deploymentBindingProfileConnectionType"
                                            Layout.fillWidth: true
                                            compact: true
                                            model: root.connectionTypeOptions
                                            textRole: "label"
                                            onActivated: function(index) {
                                                var option = root.connectionTypeOptions[index]
                                                root.draftConnectionType = option
                                                        ? String(option.type || "") : ""
                                            }
                                        }
                                    }
                                }

                                FluentButton {
                                    objectName: "deploymentBindingProfileAddBinding"
                                    Layout.fillWidth: true
                                    compact: true
                                    kind: "secondary"
                                    iconName: "plus"
                                    label: Language.text("新增绑定")
                                    onClicked: root.addDraftBinding()
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: Language.text("字段值只允许填写描述符声明的非凭据现场字段")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontMicro
                                    wrapMode: Text.Wrap
                                }
                            }
                        }
                    }
                }
            }

            FluentFormFooter {
                Layout.leftMargin: Theme.spacingMd
                Layout.rightMargin: Theme.spacingMd
                statusText: root.feedbackText
                statusTone: root.feedbackIsError ? "danger"
                           : root.feedbackText !== "" ? "success" : "neutral"

                FluentButton {
                    objectName: "deploymentBindingProfileDelete"
                    compact: true
                    kind: "danger"
                    iconName: "close"
                    label: Language.text("删除配置档")
                    available: root.selectedProfileId !== "" && !root.busy
                    onClicked: root.deleteProfile()
                }
                FluentButton {
                    objectName: "deploymentBindingProfileCancel"
                    compact: true
                    kind: "subtle"
                    label: Language.text("取消")
                    onClicked: root.close()
                }
                FluentButton {
                    objectName: "deploymentBindingProfileSave"
                    compact: true
                    kind: "primary"
                    iconName: "check"
                    label: Language.text("保存配置档")
                    available: root.canSave
                    onClicked: root.saveProfile()
                }
            }
        }
    }

    // 绑定值编辑器：按描述符类型提供文本/数值/布尔/枚举控件。
    component BindingValueEditor: Item {
        id: editor

        property var field: ({})
        property var value: ""
        signal valueEdited(var newValue)

        readonly property string fieldType: ConnectionSchema.fieldType(editor.field)
        readonly property var options: ConnectionSchema.optionValues(editor.field)
        readonly property var optionLabels:
            ConnectionSchema.optionLabels(editor.field, Language.language,
                                          root.translate)
        readonly property real fieldMinimum:
            editor.field.min !== undefined ? Number(editor.field.min) : -1e12
        readonly property real fieldMaximum:
            editor.field.max !== undefined ? Number(editor.field.max) : 1e12

        function emitValue(newValue) {
            editor.valueEdited(newValue)
        }

        FluentTextField {
            id: textInput
            objectName: "deploymentBindingValueText"
            anchors.fill: parent
            visible: editor.fieldType === "string"
                     || editor.fieldType === "serialPort"
                     || editor.fieldType === "password"
            compact: true
            echoMode: editor.fieldType === "password"
                      ? TextInput.Password : TextInput.Normal
            text: editor.value === undefined ? "" : String(editor.value)
            onEditingFinished: editor.emitValue(text)
        }

        FluentTextField {
            id: numberInput
            objectName: "deploymentBindingValueNumber"
            anchors.fill: parent
            visible: editor.fieldType === "number"
            compact: true
            text: editor.value === undefined || editor.value === null
                  ? "" : String(editor.value)
            validator: editor.field.integer === true
                       ? integerValidator : doubleValidator
            IntValidator {
                id: integerValidator
                bottom: Math.floor(editor.fieldMinimum)
                top: Math.ceil(editor.fieldMaximum)
            }
            DoubleValidator {
                id: doubleValidator
                bottom: editor.fieldMinimum
                top: editor.fieldMaximum
                decimals: 6
            }
            onEditingFinished: {
                var source = String(text).trim()
                if (source === "") {
                    editor.emitValue("")
                    return
                }
                var number = Number(source)
                editor.emitValue(isFinite(number) ? number : source)
            }
        }

        FluentSwitch {
            id: booleanInput
            objectName: "deploymentBindingValueBoolean"
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            visible: editor.fieldType === "boolean"
            text: editor.value === true ? Language.text("开启")
                                       : Language.text("关闭")
            checked: editor.value === true
            onToggled: editor.emitValue(checked)
        }

        FluentComboBox {
            id: selectInput
            objectName: "deploymentBindingValueSelect"
            anchors.fill: parent
            visible: editor.fieldType === "select"
            compact: true
            model: editor.optionLabels
            currentIndex: {
                var index = -1
                for (var i = 0; i < editor.options.length; ++i) {
                    if (ConnectionSchema.optionValuesEqual(editor.options[i],
                                                          editor.value)) {
                        index = i
                        break
                    }
                }
                return index
            }
            onActivated: function(index) {
                if (index < 0 || index >= editor.options.length)
                    return
                editor.emitValue(editor.options[index])
            }
        }
    }
}
