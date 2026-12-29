pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.authManager
import com.lcy.core
import com.lcy.language
import com.lcy.theme
import "../components"
import "../logic/ExportUtils.js" as ExportUtils
import "../logic/RecordTemplateExchange.js" as RecordTemplates

// 项目生产记录模板工作台：已发布版本只读，修改通过复制并发布新版本完成。
Popup {
    id: root
    objectName: "productionTemplateDialog"

    property var store: null
    property var templateRows: []
    property bool loadingTemplates: false
    property int queryRequestId: 0
    property string pendingSelectionKey: ""
    property string selectedKey: ""
    property var selectedTemplate: ({})
    property string editorMode: "view"
    property var baseFields: []
    property string baseVersionLabel: ""
    property int draftRevision: 0
    property int selectedFieldIndex: -1
    property bool publishing: false
    property bool importing: false
    property var importQueue: []
    property int importIndex: 0
    property int importSuccessCount: 0
    property int importFailureCount: 0
    property int importRenamedCount: 0
    property int importSkippedCount: 0
    property string importFirstError: ""
    property string importCurrentKey: ""
    property var importSuccessfulTemplateIds: []
    property string feedbackText: ""
    property bool feedbackIsError: false
    property bool publishConfirmVisible: false
    property var pendingPublication: ({})
    property string pendingTemplateId: ""
    property int pendingVersion: 0
    property bool pendingPreserveFeedback: false
    property var roleOptions: []
    property var historicalRoleOptions: []

    readonly property bool editing: editorMode === "edit" || editorMode === "new"
    readonly property bool canEditTemplate: AuthManager.authenticated
                                           && AuthManager.can("recipe.edit")
    readonly property bool canPublishTemplate: AuthManager.authenticated
                                              && AuthManager.can("recipe.publish")
    readonly property bool busy: publishing || importing
    readonly property var customTemplateStats: RecordTemplates.templateStats(templateRows)
    readonly property bool hasCustomTemplates: customTemplateStats.templates > 0
    readonly property var fieldTypes: [
        "string", "number", "boolean", "enum", "datetime", "json"
    ]
    readonly property var typeLabels: [
        Language.text("文本"), Language.text("数值"), Language.text("布尔"),
        Language.text("枚举"), Language.text("日期时间"), Language.text("JSON")
    ]
    readonly property var standardOptions: [
        { value: "", label: Language.text("不映射") },
        { value: "serialNumber", label: "serialNumber" },
        { value: "batchNumber", label: "batchNumber" },
        { value: "productCode", label: "productCode" },
        { value: "stationName", label: "stationName" },
        { value: "machineName", label: "machineName" },
        { value: "recipeName", label: "recipeName" },
        { value: "recipeVersion", label: "recipeVersion" },
        { value: "operatorId", label: "operatorId" },
        { value: "operatorName", label: "operatorName" },
        { value: "jobId", label: "jobId" },
        { value: "itemId", label: "itemId" },
        { value: "cameraId", label: "cameraId" },
        { value: "source", label: "source" },
        { value: "imageOrigin", label: "imageOrigin" }
    ]
    readonly property int fieldCount: fieldModel.count
    readonly property string compatibilitySummary: {
        root.draftRevision
        if (root.editorMode === "view")
            return root.selectedTemplate && root.selectedTemplate.templateId
                    ? Language.text("已发布版本只读；复制后才能修改")
                    : Language.text("选择模板查看字段定义")
        if (root.editorMode === "new") {
            const base = root.baseTemplateRow()
            const source = base
                    ? Language.text("基础模板") + " " + base.templateId
                      + " v" + base.version
                    : Language.text("空白模板")
            return source + " · " + root.fieldCount + " "
                    + Language.text("个字段")
        }
        var built = root.buildFieldsForPublish()
        if (!built.ok)
            return root.fieldCount + " " + Language.text("个字段")
                    + " · " + Language.text("存在待修正项")
        var diff = root.computeDiff(built.fields)
        return Language.text("基于") + " " + root.baseVersionLabel + " · "
                + Language.text("新增") + " " + diff.added.length + " · "
                + Language.text("变更") + " " + diff.changed.length + " · "
                + Language.text("移除") + " " + diff.removed.length
    }
    readonly property string footerSummary: {
        root.draftRevision
        if (root.importing)
            return Language.text("正在导入记录模板...")
        if (root.publishing)
            return Language.text("正在发布不可变版本...")
        if (root.feedbackIsError)
            return Language.text("请修正后重试")
        if (root.editorMode === "view")
            return Language.text("发布后版本内容不可修改；历史记录继续按旧版本解释")
        if (root.editorMode === "new")
            return root.baseTemplateRow()
                    ? Language.text("已载入基础字段；可继续添加或调整项目字段")
                    : Language.text("填写字段后发布首个版本")
        return root.compatibilitySummary
    }
    readonly property string footerTone:
        root.feedbackIsError ? "danger"
        : root.busy ? "warning"
        : root.editorMode === "view" ? "neutral" : "accent"

    signal templatePublished(string templateId, int version, string checksum)

    function setFeedback(message, isError) {
        feedbackText = String(message || "")
        feedbackIsError = isError === true
    }

    function clearFeedback() {
        feedbackText = ""
        feedbackIsError = false
    }

    function resetState() {
        templateRows = []
        loadingTemplates = false
        queryRequestId = 0
        pendingSelectionKey = ""
        selectedKey = ""
        selectedTemplate = ({})
        editorMode = "view"
        baseFields = []
        baseVersionLabel = ""
        selectedFieldIndex = -1
        publishing = false
        importing = false
        importQueue = []
        importIndex = 0
        importSuccessCount = 0
        importFailureCount = 0
        importRenamedCount = 0
        importSkippedCount = 0
        importFirstError = ""
        importCurrentKey = ""
        importSuccessfulTemplateIds = []
        publishConfirmVisible = false
        pendingPublication = ({})
        pendingTemplateId = ""
        pendingVersion = 0
        pendingPreserveFeedback = false
        clearFeedback()
    }

    function openDialog() {
        resetState()
        open()
        loadTemplates()
    }

    function loadTemplates(preferredKey) {
        if (preferredKey !== undefined)
            pendingSelectionKey = String(preferredKey || "")
        if (!store || typeof store.queryData !== "function") {
            loadingTemplates = false
            setFeedback(Language.text("当前存储不支持读取记录模板"), true)
            return
        }
        loadingTemplates = true
        const requestId = Number(store.queryData("recordTemplates", {}))
        queryRequestId = requestId
        if (requestId <= 0) {
            loadingTemplates = false
            setFeedback(Language.text("记录模板查询未启动"), true)
        }
    }

    function templateKey(templateId, version) {
        return String(templateId || "") + "@" + Number(version || 0)
    }

    function decodeSchema(row) {
        if (row && row.schema && typeof row.schema === "object")
            return row.schema
        const source = row ? (row.schema_json || row.schema) : null
        if (typeof source === "string" && source.trim() !== "") {
            try {
                const parsed = JSON.parse(source)
                if (parsed && typeof parsed === "object")
                    return parsed
            } catch (error) {
                return ({ fields: [] })
            }
        }
        return ({ fields: [] })
    }

    function normalizedTemplateRows(rows) {
        const result = []
        const source = rows || []
        for (var i = 0; i < source.length; ++i) {
            const raw = source[i] || ({})
            const templateId = String(raw.template_id !== undefined
                                      ? raw.template_id : (raw.templateId || "")).trim()
            const version = Number(raw.version !== undefined
                                   ? raw.version : raw.templateVersion)
            if (templateId === "" || !isFinite(version) || version < 1)
                continue
            const schema = decodeSchema(raw)
            const fields = Array.isArray(schema.fields) ? schema.fields : []
            result.push({
                templateId: templateId,
                version: version,
                name: String(raw.name || "").trim(),
                builtIn: raw.built_in === true || Number(raw.built_in) === 1,
                checksum: String(raw.checksum || ""),
                createdAt: String(raw.created_at || ""),
                fields: fields,
                schema: schema,
                key: templateKey(templateId, version)
            })
        }
        result.sort(function(left, right) {
            const idOrder = left.templateId.localeCompare(right.templateId)
            if (idOrder !== 0)
                return idOrder
            return right.version - left.version
        })
        return result
    }

    function handleTemplateQuery(requestId, ok, result, error) {
        if (!loadingTemplates || Number(requestId) !== Number(queryRequestId))
            return
        loadingTemplates = false
        queryRequestId = 0
        if (!ok) {
            templateRows = []
            showEmpty()
            setFeedback(Language.text("记录模板读取失败：") + String(error || ""), true)
            return
        }
        const rows = normalizedTemplateRows((result || ({})).rows || [])
        templateRows = rows
        const preserveFeedback = pendingPreserveFeedback
        pendingPreserveFeedback = false
        const wantedKey = pendingSelectionKey !== "" ? pendingSelectionKey : selectedKey
        pendingSelectionKey = ""
        var wantedIndex = -1
        for (var i = 0; i < rows.length; ++i) {
            if (rows[i].key === wantedKey) {
                wantedIndex = i
                break
            }
        }
        if (wantedIndex >= 0)
            viewTemplate(wantedIndex, preserveFeedback)
        else if (rows.length > 0)
            viewTemplate(0, preserveFeedback)
        else
            showEmpty()
    }

    function showEmpty() {
        selectedKey = ""
        selectedTemplate = ({})
        editorMode = "view"
        baseFields = []
        baseVersionLabel = ""
        templateIdField.text = ""
        nameField.text = ""
        versionField.text = ""
        fieldModel.clear()
        selectedFieldIndex = -1
    }

    function viewTemplate(index, preserveFeedback) {
        if (editing)
            return
        const row = templateRows[index] || null
        if (!row)
            return
        selectedKey = row.key
        selectedTemplate = row
        editorMode = "view"
        baseFields = copyFields(row.fields)
        baseVersionLabel = ""
        templateIdField.text = row.templateId
        nameField.text = row.name
        versionField.text = String(row.version)
        loadFields(row.fields)
        selectedFieldIndex = -1
        if (preserveFeedback !== true)
            clearFeedback()
    }

    function copyFields(fields) {
        if (!fields || fields.length === undefined)
            return []
        const result = []
        for (var i = 0; i < fields.length; ++i) {
            const field = fields[i]
            result.push(field && typeof field === "object"
                        ? JSON.parse(JSON.stringify(field)) : field)
        }
        return result
    }

    function baseTemplateRow() {
        for (var i = 0; i < templateRows.length; ++i) {
            const row = templateRows[i] || ({})
            if (row.builtIn === true && row.fields
                    && row.fields.length !== undefined
                    && row.fields.length > 0)
                return row
        }
        return null
    }

    function maxVersionFor(templateId) {
        var maxVersion = 0
        for (var i = 0; i < templateRows.length; ++i) {
            if (templateRows[i].templateId === templateId)
                maxVersion = Math.max(maxVersion, Number(templateRows[i].version || 0))
        }
        return maxVersion
    }

    function nextVersionFor(templateId) {
        return maxVersionFor(String(templateId || "").trim()) + 1
    }

    function initializeNewTemplate() {
        selectedKey = ""
        selectedTemplate = ({})
        editorMode = "new"
        const base = baseTemplateRow()
        baseFields = base ? copyFields(base.fields) : []
        baseVersionLabel = base
                ? base.templateId + " v" + base.version : ""
        templateIdField.text = ""
        nameField.text = ""
        versionField.text = "1"
        if (baseFields.length > 0) {
            loadFields(baseFields)
        } else {
            fieldModel.clear()
            appendField({})
        }
        selectedFieldIndex = 0
        Qt.callLater(function() {
            if (root.visible)
                templateIdField.forceActiveFocus()
        })
    }

    function newTemplate() {
        clearFeedback()
        if (!canEditTemplate) {
            setFeedback(Language.text("当前用户无权编辑记录模板"), true)
            return
        }
        initializeNewTemplate()
    }

    function cloneSelected() {
        clearFeedback()
        if (!canEditTemplate) {
            setFeedback(Language.text("当前用户无权编辑记录模板"), true)
            return
        }
        const row = selectedTemplate || ({})
        if (!row.templateId)
            return
        editorMode = "edit"
        baseFields = copyFields(row.fields)
        baseVersionLabel = row.templateId + " v" + row.version
        templateIdField.text = row.templateId
        nameField.text = row.name
        versionField.text = String(nextVersionFor(row.templateId))
        loadFields(row.fields)
        selectedFieldIndex = fieldModel.count > 0 ? 0 : -1
        Qt.callLater(function() {
            if (root.visible)
                nameField.forceActiveFocus()
        })
    }

    function returnToView() {
        publishConfirmVisible = false
        clearFeedback()
        var index = -1
        for (var i = 0; i < templateRows.length; ++i) {
            if (templateRows[i].key === selectedKey) {
                index = i
                break
            }
        }
        if (index >= 0) {
            editorMode = "view"
            viewTemplate(index)
        } else if (templateRows.length > 0) {
            editorMode = "view"
            viewTemplate(0)
        } else {
            showEmpty()
        }
    }

    function canonicalStandard(value) {
        const raw = String(value || "").trim()
        const aliases = {
            "serial_number": "serialNumber",
            "batch_number": "batchNumber",
            "machine_name": "machineName",
            "station_name": "stationName",
            "recipe_name": "recipeName",
            "recipe_version": "recipeVersion",
            "product_code": "productCode",
            "operator_id": "operatorId",
            "operator_name": "operatorName",
            "job_id": "jobId",
            "item_id": "itemId",
            "camera_id": "cameraId",
            "image_origin": "imageOrigin"
        }
        return aliases[raw] || raw
    }

    function standardIndex(value) {
        const canonical = canonicalStandard(value)
        for (var i = 0; i < standardOptions.length; ++i) {
            if (standardOptions[i].value === canonical)
                return i
        }
        return 0
    }

    function formatDefault(value, type) {
        if (value === undefined || value === null)
            return ""
        if (type === "boolean")
            return value === true ? "true" : "false"
        if (type === "json")
            return typeof value === "string" ? value : JSON.stringify(value)
        return String(value)
    }

    function appendField(source) {
        const field = source || ({})
        const type = fieldTypes.indexOf(String(field.type || "string")) >= 0
                ? String(field.type || "string") : "string"
        const choices = Array.isArray(field.enum)
                ? field.enum.join(", ") : String(field.enumText || "")
        fieldModel.append({
            name: String(field.name || ""),
            type: type,
            standard: canonicalStandard(field.standard || ""),
            unit: String(field.unit || ""),
            required: field.required === true,
            queryable: field.queryable !== false,
            sensitive: field.sensitive === true,
            precision: field.precision === undefined || field.precision === null
                       ? "" : String(field.precision),
            minimum: field.minimum === undefined || field.minimum === null
                     ? (field.min === undefined || field.min === null ? "" : String(field.min))
                     : String(field.minimum),
            maximum: field.maximum === undefined || field.maximum === null
                     ? (field.max === undefined || field.max === null ? "" : String(field.max))
                     : String(field.maximum),
            target: field.target === undefined || field.target === null
                    ? "" : String(field.target),
            minLength: field.minLength === undefined || field.minLength === null
                       ? "" : String(field.minLength),
            maxLength: field.maxLength === undefined || field.maxLength === null
                       ? "" : String(field.maxLength),
            pattern: String(field.pattern || ""),
            enumText: choices,
            defaultText: formatDefault(field.default, type),
            retentionPolicy: String(field.retentionPolicy || "record"),
            sensitiveRoles: Array.isArray(field.sensitiveRoles)
                            ? field.sensitiveRoles.join(", ")
                            : String(field.sensitiveRoles || "")
        })
        draftRevision += 1
    }

    function loadFields(fields) {
        fieldModel.clear()
        const source = Array.isArray(fields) ? fields : []
        for (var i = 0; i < source.length; ++i)
            appendField(source[i] || ({}))
        draftRevision += 1
    }

    function addField() {
        if (!editing)
            return
        appendField({})
        selectedFieldIndex = fieldModel.count - 1
        Qt.callLater(function() {
            fieldList.positionViewAtEnd()
        })
    }

    function removeField(index) {
        if (!editing || index < 0 || index >= fieldModel.count || fieldModel.count <= 1)
            return
        fieldModel.remove(index)
        if (selectedFieldIndex === index)
            selectedFieldIndex = Math.min(index, fieldModel.count - 1)
        else if (selectedFieldIndex > index)
            selectedFieldIndex -= 1
        draftRevision += 1
    }

    function moveField(index, delta) {
        if (!editing)
            return
        const target = index + delta
        if (index < 0 || target < 0 || target >= fieldModel.count)
            return
        fieldModel.move(index, target, 1)
        if (selectedFieldIndex === index)
            selectedFieldIndex = target
        else if (selectedFieldIndex === target)
            selectedFieldIndex = index
        draftRevision += 1
    }

    function updateField(index, key, value) {
        if (!editing || index < 0 || index >= fieldModel.count)
            return
        fieldModel.setProperty(index, key, value)
        draftRevision += 1
    }

    function changeFieldType(index, nextType) {
        if (!editing || index < 0 || index >= fieldModel.count)
            return
        fieldModel.setProperty(index, "type", nextType)
        const clearKeys = ["precision", "minimum", "maximum", "target",
                           "minLength", "maxLength", "pattern", "enumText",
                           "defaultText"]
        for (var i = 0; i < clearKeys.length; ++i)
            fieldModel.setProperty(index, clearKeys[i], "")
        draftRevision += 1
    }

    function updateNewTemplateId(value) {
        if (editorMode !== "new")
            return
        versionField.text = String(nextVersionFor(String(value || "").trim()))
    }

    function parseChoiceText(text) {
        const seen = ({})
        const choices = []
        const parts = String(text || "").split(/[,;\n]+/)
        for (var i = 0; i < parts.length; ++i) {
            const choice = parts[i].trim()
            if (choice === "" || seen[choice] === true)
                continue
            seen[choice] = true
            choices.push(choice)
        }
        return choices
    }

    function refreshRoleOptions() {
        root.roleOptions = AuthManager.roles() || []
        root.historicalRoleOptions = AuthManager.historicalRoles() || []
    }

    function roleNames() {
        const names = []
        for (var i = 0; i < root.roleOptions.length; ++i) {
            const role = root.roleOptions[i]
            names.push(String(role.roleId || role.id || role.name))
        }
        for (var j = 0; j < root.historicalRoleOptions.length; ++j) {
            const historical = root.historicalRoleOptions[j]
            const roleId = String(historical.roleId || historical.id
                                  || historical.name)
            if (names.indexOf(roleId) < 0)
                names.push(roleId)
        }
        return names
    }

    function parseRoleText(value) {
        var parts = []
        if (Array.isArray(value))
            parts = value
        else
            parts = String(value || "").split(/[,;\n]+/)
        const seen = ({})
        const roles = []
        for (var i = 0; i < parts.length; ++i) {
            const role = String(parts[i] === undefined || parts[i] === null
                                ? "" : parts[i]).trim().toLowerCase()
            if (role === "" || seen[role] === true)
                continue
            seen[role] = true
            roles.push(role)
        }
        roles.sort()
        return roles
    }

    function roleSelected(value, name) {
        return root.parseRoleText(value).indexOf(String(name).toLowerCase()) >= 0
    }

    function unknownSensitiveRoles(value) {
        const known = root.roleNames()
        const current = root.parseRoleText(value)
        const unknown = []
        for (var i = 0; i < current.length; ++i) {
            if (known.indexOf(current[i]) < 0)
                unknown.push(current[i])
        }
        return unknown
    }

    function retiredSensitiveRoles(value) {
        const historical = []
        for (var i = 0; i < root.historicalRoleOptions.length; ++i) {
            const role = root.historicalRoleOptions[i]
            historical.push(String(role.roleId || role.id || role.name)
                            .toLowerCase())
        }
        const current = root.parseRoleText(value)
        const retired = []
        for (var j = 0; j < current.length; ++j) {
            if (historical.indexOf(current[j]) >= 0)
                retired.push(current[j])
        }
        return retired
    }

    function toggleSensitiveRole(index, name, enabled) {
        if (!editing || index < 0 || index >= fieldModel.count)
            return
        const current = root.parseRoleText(fieldModel.get(index).sensitiveRoles)
        const role = String(name).toLowerCase()
        const existing = current.indexOf(role)
        if (enabled === true && existing < 0)
            current.push(role)
        else if (enabled !== true && existing >= 0)
            current.splice(existing, 1)
        current.sort()
        fieldModel.setProperty(index, "sensitiveRoles", current.join(","))
        draftRevision += 1
    }

    function optionalNumber(text) {
        const raw = String(text === undefined || text === null ? "" : text).trim()
        if (raw === "")
            return { present: false, valid: true, value: 0 }
        const value = Number(raw)
        return { present: true, valid: isFinite(value), value: value }
    }

    function optionalInteger(text) {
        const parsed = optionalNumber(text)
        if (!parsed.present)
            return parsed
        parsed.valid = parsed.valid && Math.floor(parsed.value) === parsed.value
        return parsed
    }

    function buildFieldsForPublish() {
        const fields = []
        const seenNames = ({})
        const seenStandards = ({})
        if (fieldModel.count < 1)
            return ({ ok: false, message: Language.text("记录模板至少需要一个字段") })
        if (fieldModel.count > 256)
            return ({ ok: false, message: Language.text("记录模板最多支持 256 个字段") })
        for (var i = 0; i < fieldModel.count; ++i) {
            const item = fieldModel.get(i)
            const name = String(item.name || "").trim()
            if (name === "" || name.length > 128
                    || !/^[A-Za-z_][A-Za-z0-9_.-]*$/.test(name)) {
                return ({ ok: false, message: Language.text("第") + " " + (i + 1)
                           + " " + Language.text("行字段名无效；需以字母或下划线开头，只能包含字母、数字、点、下划线和连字符") })
            }
            const lowerName = name.toLowerCase()
            if (seenNames[lowerName] === true)
                return ({ ok: false, message: Language.text("字段名不能重复：") + name })
            seenNames[lowerName] = true

            const type = String(item.type || "string")
            if (fieldTypes.indexOf(type) < 0)
                return ({ ok: false, message: Language.text("字段类型无效：") + name })
            const standard = canonicalStandard(item.standard || "")
            if (standard !== "" && standardIndex(standard) <= 0)
                return ({ ok: false, message: Language.text("字段映射了不支持的标准列：")
                           + standard })
            if (standard !== "" && type !== "string" && type !== "enum")
                return ({ ok: false, message: Language.text("只有文本或枚举字段可以映射标准列：")
                           + name })
            if (standard !== "") {
                if (seenStandards[standard] === true)
                    return ({ ok: false, message: Language.text("多个字段重复映射标准列：")
                               + standard })
                seenStandards[standard] = true
            }
            const retentionPolicy = String(item.retentionPolicy || "").trim() || "record"
            if (retentionPolicy.length > 64)
                return ({ ok: false, message: Language.text("保留策略名称不能超过 64 个字符：")
                           + name })
            const field = {
                name: name,
                type: type,
                standard: standard,
                unit: String(item.unit || "").trim(),
                required: item.required === true,
                queryable: item.queryable !== false,
                sensitive: item.sensitive === true,
                retentionPolicy: retentionPolicy
            }
            if (field.sensitive === true) {
                const allowedRoles = root.roleNames()
                const sensitiveRoles = root.parseRoleText(item.sensitiveRoles)
                for (var roleIndex = 0; roleIndex < sensitiveRoles.length;
                     ++roleIndex) {
                    if (allowedRoles.indexOf(sensitiveRoles[roleIndex]) < 0) {
                        return ({ ok: false, message: Language.text("敏感读取角色无效：")
                                   + sensitiveRoles[roleIndex] + "（" + name + "）" })
                    }
                }
                if (sensitiveRoles.length > 0)
                    field.sensitiveRoles = sensitiveRoles
            }

            if (type === "number") {
                const precision = optionalInteger(item.precision)
                if (precision.present && (!precision.valid
                                          || precision.value < 0 || precision.value > 12))
                    return ({ ok: false, message: Language.text("数值精度必须是 0 到 12 的整数：")
                               + name })
                const minimum = optionalNumber(item.minimum)
                const maximum = optionalNumber(item.maximum)
                const target = optionalNumber(item.target)
                if (!minimum.valid || !maximum.valid || !target.valid)
                    return ({ ok: false, message: Language.text("数值上下限或目标值不是有限数字：")
                               + name })
                if (minimum.present && maximum.present && minimum.value > maximum.value)
                    return ({ ok: false, message: Language.text("数值下限不能大于上限：")
                               + name })
                if (target.present && minimum.present && target.value < minimum.value)
                    return ({ ok: false, message: Language.text("目标值不能低于下限：") + name })
                if (target.present && maximum.present && target.value > maximum.value)
                    return ({ ok: false, message: Language.text("目标值不能高于上限：") + name })
                if (precision.present)
                    field.precision = precision.value
                if (minimum.present)
                    field.minimum = minimum.value
                if (maximum.present)
                    field.maximum = maximum.value
                if (target.present)
                    field.target = target.value
                if (String(item.defaultText || "").trim() !== "") {
                    const parsedDefault = optionalNumber(item.defaultText)
                    if (!parsedDefault.valid)
                        return ({ ok: false, message: Language.text("默认值不是有限数字：")
                                   + name })
                    if (minimum.present && parsedDefault.value < minimum.value)
                        return ({ ok: false, message: Language.text("默认值不能低于下限：")
                                   + name })
                    if (maximum.present && parsedDefault.value > maximum.value)
                        return ({ ok: false, message: Language.text("默认值不能高于上限：")
                                   + name })
                    field.default = parsedDefault.value
                }
            } else if (type === "string") {
                const minLength = optionalInteger(item.minLength)
                const maxLength = optionalInteger(item.maxLength)
                if ((minLength.present && (!minLength.valid || minLength.value < 0))
                        || (maxLength.present && (!maxLength.valid || maxLength.value < 0)))
                    return ({ ok: false, message: Language.text("字符串长度限制必须是非负整数：")
                               + name })
                if (minLength.present && maxLength.present
                        && minLength.value > maxLength.value)
                    return ({ ok: false, message: Language.text("最小长度不能大于最大长度：")
                               + name })
                const pattern = String(item.pattern || "")
                if (pattern !== "") {
                    try {
                        new RegExp(pattern)
                    } catch (error) {
                        return ({ ok: false, message: Language.text("正则表达式无效：")
                                   + name })
                    }
                    if (pattern.length > 512)
                        return ({ ok: false, message: Language.text("正则表达式不能超过 512 个字符：")
                                   + name })
                    field.pattern = pattern
                }
                if (minLength.present)
                    field.minLength = minLength.value
                if (maxLength.present)
                    field.maxLength = maxLength.value
                if (String(item.defaultText || "") !== "")
                    field.default = String(item.defaultText)
            } else if (type === "boolean") {
                const defaultText = String(item.defaultText || "").trim().toLowerCase()
                if (defaultText !== "") {
                    if (defaultText !== "true" && defaultText !== "false")
                        return ({ ok: false, message: Language.text("布尔默认值只能是 true 或 false：")
                                   + name })
                    field.default = defaultText === "true"
                }
            } else if (type === "enum") {
                const choices = parseChoiceText(item.enumText)
                if (choices.length < 1 || choices.length > 256)
                    return ({ ok: false, message: Language.text("枚举字段必须包含 1 到 256 个非空值：")
                               + name })
                field.enum = choices
                const defaultText = String(item.defaultText || "").trim()
                if (defaultText !== "") {
                    if (choices.indexOf(defaultText) < 0)
                        return ({ ok: false, message: Language.text("枚举默认值必须位于候选值中：")
                                   + name })
                    field.default = defaultText
                }
            } else if (type === "datetime") {
                const minimum = String(item.minimum || "").trim()
                const maximum = String(item.maximum || "").trim()
                if (minimum !== "")
                    field.minimum = minimum
                if (maximum !== "")
                    field.maximum = maximum
                if (minimum !== "" && maximum !== "" && minimum > maximum)
                    return ({ ok: false, message: Language.text("日期时间最小值不能晚于最大值：")
                               + name })
                if (String(item.defaultText || "").trim() !== "")
                    field.default = String(item.defaultText).trim()
            } else if (type === "json") {
                const defaultText = String(item.defaultText || "").trim()
                if (defaultText !== "") {
                    try {
                        field.default = JSON.parse(defaultText)
                    } catch (error) {
                        return ({ ok: false, message: Language.text("JSON 默认值格式无效：")
                                   + name })
                    }
                }
            }
            fields.push(field)
        }
        return ({ ok: true, fields: fields })
    }

    function stableObject(value) {
        if (Array.isArray(value))
            return value.map(stableObject)
        if (value && typeof value === "object") {
            const result = ({})
            const keys = Object.keys(value).sort()
            for (var i = 0; i < keys.length; ++i)
                result[keys[i]] = stableObject(value[keys[i]])
            return result
        }
        return value
    }

    function fieldComparable(field) {
        const result = {
            name: String(field.name || "").trim(),
            type: String(field.type || "string"),
            standard: canonicalStandard(field.standard || ""),
            unit: String(field.unit || "").trim(),
            required: field.required === true,
            queryable: field.queryable !== false,
            sensitive: field.sensitive === true,
            retentionPolicy: String(field.retentionPolicy || "record")
        }
        if (field.sensitive === true) {
            const sensitiveRoles = root.parseRoleText(field.sensitiveRoles)
            if (sensitiveRoles.length > 0)
                result.sensitiveRoles = sensitiveRoles
        }
        const optionalKeys = ["precision", "minimum", "maximum", "target",
                              "minLength", "maxLength", "pattern", "enum", "default"]
        for (var i = 0; i < optionalKeys.length; ++i) {
            const key = optionalKeys[i]
            if (field[key] !== undefined && field[key] !== null && field[key] !== "")
                result[key] = field[key]
        }
        return stableObject(result)
    }

    function computeDiff(fields) {
        const baseByName = ({})
        const currentByName = ({})
        for (var i = 0; i < baseFields.length; ++i) {
            const key = String(baseFields[i].name || "").toLowerCase()
            baseByName[key] = baseFields[i]
        }
        for (var j = 0; j < fields.length; ++j) {
            const key = String(fields[j].name || "").toLowerCase()
            currentByName[key] = fields[j]
        }
        const added = []
        const changed = []
        const removed = []
        for (var k = 0; k < fields.length; ++k) {
            const name = String(fields[k].name || "")
            const key = name.toLowerCase()
            if (!baseByName[key]) {
                added.push(name)
            } else if (JSON.stringify(fieldComparable(baseByName[key]))
                       !== JSON.stringify(fieldComparable(fields[k]))) {
                changed.push(name)
            }
        }
        for (var m = 0; m < baseFields.length; ++m) {
            const name = String(baseFields[m].name || "")
            if (!currentByName[name.toLowerCase()])
                removed.push(name)
        }
        return ({ added: added, changed: changed, removed: removed })
    }

    function diffDetailText(fields) {
        if (baseFields.length === 0)
            return Language.text("新模板：没有可比较的历史版本")
        const diff = computeDiff(fields)
        const parts = []
        if (diff.added.length > 0)
            parts.push(Language.text("新增字段：") + diff.added.join(", "))
        if (diff.changed.length > 0)
            parts.push(Language.text("变更字段：") + diff.changed.join(", "))
        if (diff.removed.length > 0)
            parts.push(Language.text("移除字段：") + diff.removed.join(", "))
        return parts.length > 0 ? parts.join("\n")
                                : Language.text("字段集合与基准版本完全一致")
    }

    function recordTemplateFileErrorText(errorCode) {
        switch (String(errorCode || "")) {
        case "emptyFile":
            return Language.text("模板文件为空")
        case "tooLarge":
            return Language.text("模板文件超过 4 MB 上限")
        case "invalidJson":
            return Language.text("模板文件不是合法 JSON")
        case "unsupportedVersion":
            return Language.text("模板文件版本高于当前程序支持范围")
        case "noTemplates":
            return Language.text("模板文件中没有可导入的记录模板")
        case "tooMany":
            return Language.text("模板文件中的版本数量超过上限")
        case "reservedTemplate":
            return Language.text("模板文件包含保留的内置模板标识")
        case "invalidTemplate":
            return Language.text("模板文件包含无效的模板标识或版本列表")
        case "invalidTemplateVersion":
            return Language.text("模板版本、名称或字段定义无效")
        case "duplicateTemplate":
            return Language.text("模板文件包含重复模板")
        case "duplicateTemplateVersion":
            return Language.text("模板文件包含重复的模板版本")
        default:
            return Language.text("模板文件格式无效")
        }
    }

    function requestExportRecordTemplates() {
        clearFeedback()
        if (!hasCustomTemplates) {
            setFeedback(Language.text("当前没有可导出的自定义记录模板"), true)
            return
        }
        recordTemplateExportDialog.open()
    }

    function exportRecordTemplates(url) {
        const path = ExportUtils.localPath(url)
        if (path === "")
            return
        const stats = RecordTemplates.templateStats(templateRows)
        if (stats.templates === 0) {
            setFeedback(Language.text("当前没有可导出的自定义记录模板"), true)
            return
        }
        const content = RecordTemplates.serializeExport(
                    templateRows, new Date().toISOString())
        if (!FileConfig.writeFile(path, content)) {
            setFeedback(Language.text("记录模板导出写入失败"), true)
            return
        }
        setFeedback(Language.text("已导出") + " " + String(stats.templates) + " "
                    + Language.text("个模板、") + String(stats.versions) + " "
                    + Language.text("个模板版本") + "：" + path, false)
    }

    function requestImportRecordTemplates() {
        clearFeedback()
        if (editing || busy)
            return
        if (!canPublishTemplate) {
            setFeedback(Language.text("当前用户无权导入记录模板"), true)
            return
        }
        if (!store || typeof store.registerRecordTemplate !== "function") {
            setFeedback(Language.text("当前存储不支持导入记录模板"), true)
            return
        }
        recordTemplateImportDialog.open()
    }

    function importRecordTemplates(url) {
        const path = ExportUtils.localPath(url)
        if (path === "")
            return
        const parsed = RecordTemplates.parseImport(FileConfig.readFile(path))
        if (parsed.ok !== true) {
            setFeedback(recordTemplateFileErrorText(parsed.errorCode), true)
            return
        }
        const plan = RecordTemplates.planImport(templateRows, parsed.templates)
        if (plan.queue.length === 0) {
            setFeedback(Language.text("导入完成：没有新增版本")
                        + (plan.skippedTemplates > 0
                           ? "，" + String(plan.skippedTemplates) + " "
                             + Language.text("个模板已存在")
                           : ""), false)
            return
        }
        importQueue = plan.queue
        importIndex = 0
        importSuccessCount = 0
        importFailureCount = 0
        importRenamedCount = plan.renamedTemplates
        importSkippedCount = plan.skippedTemplates
        importFirstError = ""
        importCurrentKey = ""
        importSuccessfulTemplateIds = []
        importing = true
        advanceRecordTemplateImport()
    }

    function noteRecordTemplateImportFailure(templateId, version, error) {
        importFailureCount += 1
        const detail = String(error || "").trim()
        if (importFirstError === "" && detail !== "")
            importFirstError = String(templateId || "") + " v"
                    + String(version || "") + "：" + detail
    }

    function advanceRecordTemplateImport() {
        if (!importing)
            return
        if (importIndex >= importQueue.length) {
            finishRecordTemplateImport()
            return
        }
        const operation = importQueue[importIndex] || ({})
        if (!operation.templateId) {
            noteRecordTemplateImportFailure("", 0,
                                            Language.text("待导入模板为空"))
            importIndex += 1
            Qt.callLater(root.advanceRecordTemplateImport)
            return
        }
        importCurrentKey = operation.templateId + "@"
                + String(Number(operation.version || 0))
        setFeedback(Language.text("正在导入") + " " + operation.templateId
                    + " v" + String(Number(operation.version || 0)), false)
        const accepted = store.registerRecordTemplate(
                    operation.templateId, Number(operation.version || 0),
                    operation.name, operation.schema)
        if (!accepted) {
            noteRecordTemplateImportFailure(
                        operation.templateId, operation.version,
                        store.lastError
                        ? String(store.lastError)
                        : Language.text("记录模板导入提交失败"))
            importIndex += 1
            Qt.callLater(root.advanceRecordTemplateImport)
        }
    }

    function handleImportRegistered(ok, templateId, version, error) {
        if (!importing)
            return
        const operation = importQueue[importIndex] || ({})
        if (String(templateId) !== String(operation.templateId || "")
                || Number(version) !== Number(operation.version || 0))
            return
        if (ok) {
            importSuccessCount += 1
            if (importSuccessfulTemplateIds.indexOf(operation.templateId) < 0)
                importSuccessfulTemplateIds = importSuccessfulTemplateIds.concat(
                            [operation.templateId])
        } else {
            noteRecordTemplateImportFailure(
                        operation.templateId, operation.version, error)
        }
        importIndex += 1
        advanceRecordTemplateImport()
    }

    function importRenameSummary() {
        const seen = []
        const pairs = []
        for (var i = 0; i < importQueue.length; ++i) {
            const operation = importQueue[i] || ({})
            if (operation.status !== "renamed")
                continue
            if (seen.indexOf(operation.templateId) >= 0)
                continue
            seen.push(operation.templateId)
            pairs.push(String(operation.sourceTemplateId || "") + " → "
                       + String(operation.templateId || ""))
        }
        if (pairs.length <= 3)
            return pairs.join("；")
        return pairs.slice(0, 3).join("；") + " " + Language.text("等")
    }

    function finishRecordTemplateImport() {
        importing = false
        importCurrentKey = ""
        var message = Language.text("已导入") + " "
                + String(importSuccessCount) + " " + Language.text("个模板版本")
                + "（" + String(importSuccessfulTemplateIds.length) + " "
                + Language.text("个模板）")
        if (importRenamedCount > 0) {
            message += "，" + String(importRenamedCount) + " "
                    + Language.text("个同名模板已重命名")
            const renamed = importRenameSummary()
            if (renamed !== "")
                message += "（" + Language.text("重命名：") + renamed + "）"
        }
        if (importSkippedCount > 0) {
            message += "，" + String(importSkippedCount) + " "
                    + Language.text("个模板已存在已跳过")
        }
        if (importFailureCount > 0) {
            message += "，" + String(importFailureCount) + " "
                    + Language.text("个模板版本失败")
            if (importFirstError !== "")
                message += "；" + Language.text("首个错误：") + importFirstError
        }
        setFeedback(message, importFailureCount > 0)
        pendingPreserveFeedback = true
        loadTemplates(selectedKey)
    }

    function requestPublish() {
        clearFeedback()
        if (!editing)
            return
        if (!canPublishTemplate) {
            setFeedback(Language.text("当前用户无权发布记录模板"), true)
            return
        }
        const templateId = templateIdField.text.trim()
        const name = nameField.text.trim()
        const version = Number(versionField.text)
        if (templateId === ""
                || !/^[A-Za-z0-9][A-Za-z0-9_.-]*$/.test(templateId)
                || templateId.length > 128) {
            setFeedback(Language.text("模板 ID 无效；需以字母或数字开头，只能包含字母、数字、点、下划线和连字符"), true)
            return
        }
        if (editorMode === "new"
                && templateId.toLowerCase().indexOf("default.") === 0) {
            setFeedback(Language.text("新建自定义模板不能使用 default. 保留前缀"), true)
            return
        }
        if (name === "" || name.length > 200) {
            setFeedback(Language.text("请填写不超过 200 个字符的模板名称"), true)
            return
        }
        if (!isFinite(version) || version < 1 || Math.floor(version) !== version) {
            setFeedback(Language.text("模板版本必须为正整数"), true)
            return
        }
        const built = buildFieldsForPublish()
        if (!built.ok) {
            setFeedback(built.message, true)
            return
        }
        pendingPublication = {
            templateId: templateId,
            name: name,
            version: version,
            schema: { fields: built.fields }
        }
        publishConfirmVisible = true
    }

    function confirmPublish() {
        publishConfirmVisible = false
        if (!store || typeof store.registerRecordTemplate !== "function") {
            setFeedback(Language.text("当前存储不支持发布记录模板"), true)
            return
        }
        const publication = pendingPublication || ({})
        if (!publication.templateId) {
            setFeedback(Language.text("待发布模板为空"), true)
            return
        }
        if (!store.registerRecordTemplate(publication.templateId,
                                          Number(publication.version),
                                          publication.name,
                                          publication.schema)) {
            setFeedback(store.lastError
                        ? String(store.lastError)
                        : Language.text("记录模板提交失败"), true)
            return
        }
        pendingTemplateId = publication.templateId
        pendingVersion = Number(publication.version)
        publishing = true
        setFeedback(Language.text("正在发布")
                    + " " + pendingTemplateId + " v" + pendingVersion, false)
    }

    function handleRegistered(ok, templateId, version, checksum, error) {
        if (!publishing) {
            if (importing)
                handleImportRegistered(ok, templateId, version, error)
            return
        }
        if (String(templateId) !== pendingTemplateId
                || Number(version) !== pendingVersion)
            return
        publishing = false
        if (!ok) {
            setFeedback(String(error || "") !== ""
                        ? String(error)
                        : Language.text("记录模板发布失败"), true)
            return
        }
        const key = templateKey(templateId, version)
        setFeedback(Language.text("已发布不可变模板")
                    + " " + String(templateId) + " v" + String(version), false)
        templatePublished(String(templateId), Number(version), String(checksum || ""))
        pendingPreserveFeedback = true
        loadTemplates(key)
    }

    modal: true
    padding: 0
    width: Math.min(1160, (Overlay.overlay ? Overlay.overlay.width : 1280) - 40)
    height: Math.min(780, (Overlay.overlay ? Overlay.overlay.height : 820) - 40)
    anchors.centerIn: Overlay.overlay
    closePolicy: root.busy ? Popup.NoAutoClose : Popup.CloseOnEscape
    focus: true

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.width: 1
        border.color: Theme.borderStrong
    }

    FluentElevation {
        level: "overlay"
        target: root
    }

    Connections {
        target: root.store
        ignoreUnknownSignals: true
        function onDataQueryFinished(requestId, ok, result, error) {
            root.handleTemplateQuery(requestId, ok, result, error || "")
        }
        function onRecordTemplateRegistered(ok, templateId, version, checksum, error) {
            root.handleRegistered(ok, templateId, version, checksum || "", error || "")
        }
    }

    Connections {
        target: AuthManager
        function onRolesChanged() {
            root.refreshRoleOptions()
            root.draftRevision += 1
        }
    }

    component FormField: ColumnLayout {
        id: formField

        property string labelText: ""
        property bool required: false

        default property alias contentData: formContent.data

        Layout.fillWidth: true
        spacing: 3

        Label {
            Layout.fillWidth: true
            text: formField.labelText + (formField.required ? " *" : "")
            color: Theme.textSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            font.weight: Font.Medium
            elide: Text.ElideRight
        }

        ColumnLayout {
            id: formContent
            Layout.fillWidth: true
            spacing: 0
        }
    }

    component HintLabel: Label {
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontCaption
        wrapMode: Text.WordWrap
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            FluentIconBadge {
                iconName: "file"
                size: 34
                iconSize: 17
                Accessible.ignored: true
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Label {
                    Layout.fillWidth: true
                    text: Language.text("生产记录模板")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("浏览已发布版本，复制为新版本后编辑字段并发布")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
            }

            FluentTag {
                text: root.editing ? Language.text("草稿") : Language.text("不可变版本")
                tone: root.editing ? "warning" : "accent"
            }
            FluentButton {
                objectName: "productionTemplateImportButton"
                compact: true
                kind: "subtle"
                iconName: "folder"
                available: !root.editing && !root.busy && !root.loadingTemplates
                         && root.canPublishTemplate
                ToolTip.text: Language.text("从 JSON 文件导入记录模板")
                ToolTip.delay: 350
                onClicked: root.requestImportRecordTemplates()
            }
            FluentButton {
                objectName: "productionTemplateExportButton"
                compact: true
                kind: "subtle"
                iconName: "export"
                available: !root.editing && !root.busy && !root.loadingTemplates
                         && root.hasCustomTemplates
                ToolTip.text: Language.text("导出全部自定义记录模板")
                ToolTip.delay: 350
                onClicked: root.requestExportRecordTemplates()
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "close"
                available: !root.busy
                ToolTip.text: Language.text("关闭")
                ToolTip.delay: 350
                onClicked: root.close()
            }
        }

        FluentInfoBar {
            Layout.fillWidth: true
            visible: root.feedbackText !== ""
            severity: root.feedbackIsError ? "error" : "info"
            title: root.feedbackIsError ? Language.text("模板校验、导入或发布失败")
                                           : Language.text("模板状态")
            message: root.feedbackText
            closable: true
            onClosed: root.clearFeedback()
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 246
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    FluentPanelHeader {
                        title: Language.text("模板版本")
                        meta: root.templateRows.length + " " + Language.text("个版本")
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        FluentButton {
                            objectName: "productionTemplateNewButton"
                            Layout.fillWidth: true
                            compact: true
                            iconName: "plus"
                            label: Language.text("新建模板")
                            available: !root.editing && !root.busy
                                     && root.canEditTemplate
                            onClicked: root.newTemplate()
                        }
                        FluentButton {
                            objectName: "productionTemplateRefreshButton"
                            compact: true
                            kind: "subtle"
                            iconName: "refresh"
                            available: !root.editing && !root.busy
                                     && !root.loadingTemplates
                            ToolTip.text: Language.text("刷新模板")
                            ToolTip.delay: 350
                            onClicked: root.loadTemplates()
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        ListView {
                            id: templateList
                            objectName: "productionTemplateVersionList"
                            anchors.fill: parent
                            clip: true
                            spacing: 4
                            model: root.templateRows
                            enabled: !root.editing && !root.busy
                            opacity: enabled ? 1.0 : 0.55
                            ScrollBar.vertical: FluentScrollBar { }

                            delegate: FluentListItem {
                                required property var modelData
                                required property int index

                                width: templateList.width - 7
                                compact: true
                                title: modelData.templateId + " v" + modelData.version
                                subtitle: modelData.name
                                tagText: modelData.builtIn ? Language.text("内置") : ""
                                tagTone: modelData.builtIn ? "accent" : "neutral"
                                selected: modelData.key === root.selectedKey
                                enabledItem: !root.editing
                                ToolTip.text: modelData.checksum
                                ToolTip.delay: 500
                                onActivated: root.viewTemplate(index)
                            }
                        }

                        FluentEmptyState {
                            anchors.centerIn: parent
                            width: parent.width - 20
                            visible: root.templateRows.length === 0
                                     && !root.loadingTemplates
                            title: Language.text("暂无模板")
                            description: Language.text("新建模板后发布首个不可变版本")
                        }

                        Label {
                            anchors.centerIn: parent
                            visible: root.loadingTemplates
                            text: Language.text("正在读取模板...")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: metadataColumn.implicitHeight + 22
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        id: metadataColumn
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 11
                        spacing: 8

                        FluentPanelHeader {
                            title: Language.text("模板头信息")
                            meta: root.editorMode === "view"
                                  ? Language.text("只读预览")
                                  : Language.text("待发布草稿")
                        }

                        GridLayout {
                            id: metadataGrid
                            Layout.fillWidth: true
                            columns: 3
                            columnSpacing: 10
                            rowSpacing: 8

                            FormField {
                                Layout.preferredWidth: 236
                                labelText: Language.text("模板 ID")
                                required: true
                                FluentTextField {
                                    id: templateIdField
                                    objectName: "productionTemplateIdField"
                                    compact: true
                                    Layout.fillWidth: true
                                    placeholderText: "body.quality"
                                    readOnly: root.editorMode === "view"
                                              || root.editorMode === "edit"
                                    onTextEdited: root.updateNewTemplateId(text)
                                }
                            }
                            FormField {
                                Layout.preferredWidth: 320
                                labelText: Language.text("模板名称")
                                required: true
                                FluentTextField {
                                    id: nameField
                                    objectName: "productionTemplateNameField"
                                    compact: true
                                    Layout.fillWidth: true
                                    placeholderText: Language.text("壳体检测记录")
                                    readOnly: root.editorMode === "view"
                                }
                            }
                            FormField {
                                Layout.preferredWidth: 82
                                labelText: Language.text("版本")
                                required: true
                                FluentTextField {
                                    id: versionField
                                    objectName: "productionTemplateVersionField"
                                    compact: true
                                    Layout.fillWidth: true
                                    readOnly: true
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                text: Language.text("兼容差异")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.Medium
                            }
                            Label {
                                Layout.fillWidth: true
                                text: root.compatibilitySummary
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                elide: Text.ElideRight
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
                        anchors.margins: 11
                        spacing: 7

                        FluentPanelHeader {
                            title: Language.text("字段定义")
                            meta: root.fieldCount + " " + Language.text("个字段")

                            RowLayout {
                                spacing: 6

                                FluentButton {
                                    objectName: "productionTemplateCloneButton"
                                    visible: !root.editing
                                    compact: true
                                    iconName: "copy"
                                    label: Language.text("复制为新版本")
                                    available: !root.editing && !root.busy
                                             && root.canEditTemplate
                                             && root.selectedTemplate
                                             && !!root.selectedTemplate.templateId
                                    onClicked: root.cloneSelected()
                                }
                                FluentButton {
                                    objectName: "productionTemplateAddFieldButton"
                                    compact: true
                                    kind: "subtle"
                                    iconName: "plus"
                                    label: Language.text("添加字段")
                                    available: root.editing && !root.busy
                                    onClicked: root.addField()
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            visible: root.fieldCount > 0

                            Label {
                                Layout.preferredWidth: 174
                                text: Language.text("字段名")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMicro
                                font.weight: Font.DemiBold
                            }
                            Label {
                                Layout.preferredWidth: 104
                                text: Language.text("类型")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMicro
                                font.weight: Font.DemiBold
                            }
                            Label {
                                Layout.preferredWidth: 42
                                horizontalAlignment: Text.AlignHCenter
                                text: Language.text("必填")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMicro
                                font.weight: Font.DemiBold
                            }
                            Label {
                                Layout.preferredWidth: 42
                                horizontalAlignment: Text.AlignHCenter
                                text: Language.text("可查")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMicro
                                font.weight: Font.DemiBold
                            }
                            Label {
                                Layout.preferredWidth: 42
                                horizontalAlignment: Text.AlignHCenter
                                text: Language.text("脱敏")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMicro
                                font.weight: Font.DemiBold
                            }
                            Label {
                                Layout.fillWidth: true
                                text: Language.text("顺序 / 移除")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMicro
                                font.weight: Font.DemiBold
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ListView {
                                id: fieldList
                                objectName: "productionTemplateFieldList"
                                anchors.fill: parent
                                clip: true
                                spacing: 6
                                model: ListModel { id: fieldModel }
                                ScrollBar.vertical: FluentScrollBar { }

                                delegate: Rectangle {
                                id: fieldRow
                                required property int index
                                required property string name
                                required property string type
                                required property string standard
                                required property string unit
                                required property bool required
                                required property bool queryable
                                required property bool sensitive
                                required property string precision
                                required property string minimum
                                required property string maximum
                                required property string target
                                required property string minLength
                                required property string maxLength
                                required property string pattern
                                required property string enumText
                                required property string defaultText
                                required property string retentionPolicy
                                required property string sensitiveRoles

                                width: fieldList.width - 7
                                implicitHeight: fieldBody.implicitHeight + 16
                                radius: Theme.controlRadius
                                color: root.selectedFieldIndex === index
                                       ? Theme.selection
                                       : root.editing ? Theme.surface
                                                      : Theme.surfaceMuted
                                border.width: 1
                                border.color: root.selectedFieldIndex === index
                                              ? Theme.accent
                                              : Theme.border

                                TapHandler {
                                    onTapped: root.selectedFieldIndex = fieldRow.index
                                }

                                ColumnLayout {
                                    id: fieldBody
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 8
                                    spacing: 7

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        FluentTextField {
                                            Layout.preferredWidth: 174
                                            compact: true
                                            text: fieldRow.name
                                            readOnly: !root.editing
                                            placeholderText: "measurement.diameter_mm"
                                            onTextEdited: {
                                                root.updateField(fieldRow.index, "name", text)
                                                root.selectedFieldIndex = fieldRow.index
                                            }
                                            onActiveFocusChanged: {
                                                if (activeFocus)
                                                    root.selectedFieldIndex = fieldRow.index
                                            }
                                        }
                                        FluentComboBox {
                                            Layout.preferredWidth: 104
                                            compact: true
                                            enabled: root.editing
                                            model: root.typeLabels
                                            currentIndex: Math.max(0,
                                                root.fieldTypes.indexOf(fieldRow.type))
                                            accessibleLabel: Language.text("字段类型")
                                            onActivated: function(index) {
                                                root.changeFieldType(fieldRow.index,
                                                    root.fieldTypes[index])
                                                root.selectedFieldIndex = fieldRow.index
                                            }
                                        }
                                        FluentCheckBox {
                                            Layout.preferredWidth: 42
                                            Layout.alignment: Qt.AlignHCenter
                                            enabled: root.editing
                                            checked: fieldRow.required
                                            Accessible.name: Language.text("必填")
                                            onToggled: {
                                                root.updateField(fieldRow.index,
                                                                 "required", checked)
                                                root.selectedFieldIndex = fieldRow.index
                                            }
                                        }
                                        FluentCheckBox {
                                            Layout.preferredWidth: 42
                                            Layout.alignment: Qt.AlignHCenter
                                            enabled: root.editing
                                            checked: fieldRow.queryable
                                            Accessible.name: Language.text("可查询")
                                            onToggled: {
                                                root.updateField(fieldRow.index,
                                                                 "queryable", checked)
                                                root.selectedFieldIndex = fieldRow.index
                                            }
                                        }
                                        FluentCheckBox {
                                            Layout.preferredWidth: 42
                                            Layout.alignment: Qt.AlignHCenter
                                            enabled: root.editing
                                            checked: fieldRow.sensitive
                                            Accessible.name: Language.text("敏感字段")
                                            onToggled: {
                                                root.updateField(fieldRow.index,
                                                                 "sensitive", checked)
                                                if (!checked)
                                                    root.updateField(fieldRow.index,
                                                                     "sensitiveRoles", "")
                                                root.selectedFieldIndex = fieldRow.index
                                            }
                                        }
                                        Item { Layout.fillWidth: true }
                                        FluentButton {
                                            compact: true
                                            kind: "subtle"
                                            iconName: "chevronUp"
                                            available: root.editing && fieldRow.index > 0
                                            ToolTip.text: Language.text("上移字段")
                                            ToolTip.delay: 350
                                            onClicked: root.moveField(fieldRow.index, -1)
                                        }
                                        FluentButton {
                                            compact: true
                                            kind: "subtle"
                                            iconName: "chevronDown"
                                            available: root.editing
                                                     && fieldRow.index < root.fieldCount - 1
                                            ToolTip.text: Language.text("下移字段")
                                            ToolTip.delay: 350
                                            onClicked: root.moveField(fieldRow.index, 1)
                                        }
                                        FluentButton {
                                            compact: true
                                            kind: "subtle"
                                            iconName: "close"
                                            available: root.editing && root.fieldCount > 1
                                            ToolTip.text: Language.text("移除字段")
                                            ToolTip.delay: 350
                                            onClicked: root.removeField(fieldRow.index)
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: root.selectedFieldIndex === fieldRow.index
                                        spacing: 6

                                        GridLayout {
                                            Layout.fillWidth: true
                                            columns: 4
                                            columnSpacing: 8
                                            rowSpacing: 6

                                            FormField {
                                                labelText: Language.text("标准列映射")
                                                FluentComboBox {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    enabled: root.editing
                                                    model: root.standardOptions
                                                    textRole: "label"
                                                    currentIndex:
                                                        root.standardIndex(fieldRow.standard)
                                                    accessibleLabel:
                                                        Language.text("标准列映射")
                                                    onActivated: function(index) {
                                                        const option =
                                                            root.standardOptions[index]
                                                        root.updateField(fieldRow.index,
                                                            "standard",
                                                            option ? option.value : "")
                                                    }
                                                }
                                            }
                                            FormField {
                                                labelText: Language.text("单位")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.unit
                                                    readOnly: !root.editing
                                                    placeholderText: "mm"
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index, "unit", text)
                                                }
                                            }
                                            FormField {
                                                labelText: Language.text("保留策略")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.retentionPolicy
                                                    readOnly: !root.editing
                                                    placeholderText: "record"
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index,
                                                        "retentionPolicy", text)
                                                }
                                            }
                                            FormField {
                                                labelText: Language.text("默认值")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.defaultText
                                                    readOnly: !root.editing
                                                    placeholderText: Language.text("可选")
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index,
                                                        "defaultText", text)
                                                }
                                            }
                                        }

                                        FormField {
                                            Layout.fillWidth: true
                                            visible: fieldRow.sensitive
                                            labelText: Language.text("敏感读取角色")

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 10

                                                Repeater {
                                                    model: root.roleOptions

                                                    FluentCheckBox {
                                                        required property var modelData
                                                        text: Language.text(String(
                                                            modelData.label
                                                            || modelData.roleId
                                                            || modelData.name))
                                                        enabled: root.editing
                                                        checked: root.roleSelected(
                                                            fieldRow.sensitiveRoles,
                                                            String(modelData.roleId
                                                                   || modelData.id
                                                                   || modelData.name))
                                                        onToggled: root.toggleSensitiveRole(
                                                            fieldRow.index,
                                                            String(modelData.roleId
                                                                   || modelData.id
                                                                   || modelData.name),
                                                            checked)
                                                    }
                                                }
                                                Repeater {
                                                    model: root.retiredSensitiveRoles(
                                                               fieldRow.sensitiveRoles)

                                                    FluentCheckBox {
                                                        required property string modelData
                                                        text: Language.text("历史角色") + "："
                                                              + Language.text(
                                                                  AuthManager.roleLabelForId(
                                                                      modelData))
                                                        enabled: root.editing
                                                        checked: true
                                                        onToggled: root.toggleSensitiveRole(
                                                            fieldRow.index,
                                                            modelData, checked)
                                                    }
                                                }
                                                Repeater {
                                                    model: root.unknownSensitiveRoles(
                                                               fieldRow.sensitiveRoles)

                                                    FluentCheckBox {
                                                        required property string modelData
                                                        text: Language.text("未知角色") + "："
                                                              + modelData
                                                        enabled: root.editing
                                                        checked: true
                                                        onToggled: root.toggleSensitiveRole(
                                                            fieldRow.index,
                                                            modelData, checked)
                                                    }
                                                }
                                                Item { Layout.fillWidth: true }
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                text: Language.text("勾选后仅所选角色可读取该字段原值；全部取消则沿用默认敏感读取权限（需 production.sensitive.read 能力）。已退役角色作为历史授权保留，可显式取消但不可重新勾选。")
                                                color: Theme.textMuted
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontMicro
                                                wrapMode: Text.WordWrap
                                            }
                                        }

                                        GridLayout {
                                            Layout.fillWidth: true
                                            columns: 4
                                            columnSpacing: 8
                                            rowSpacing: 6

                                            FormField {
                                                visible: fieldRow.type === "number"
                                                labelText: Language.text("精度")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.precision
                                                    readOnly: !root.editing
                                                    placeholderText: "0 - 12"
                                                    inputMethodHints:
                                                        Qt.ImhFormattedNumbersOnly
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index, "precision", text)
                                                }
                                            }
                                            FormField {
                                                visible: fieldRow.type === "number"
                                                labelText: Language.text("最小值")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.minimum
                                                    readOnly: !root.editing
                                                    inputMethodHints:
                                                        Qt.ImhFormattedNumbersOnly
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index, "minimum", text)
                                                }
                                            }
                                            FormField {
                                                visible: fieldRow.type === "number"
                                                labelText: Language.text("最大值")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.maximum
                                                    readOnly: !root.editing
                                                    inputMethodHints:
                                                        Qt.ImhFormattedNumbersOnly
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index, "maximum", text)
                                                }
                                            }
                                            FormField {
                                                visible: fieldRow.type === "number"
                                                labelText: Language.text("目标值")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.target
                                                    readOnly: !root.editing
                                                    inputMethodHints:
                                                        Qt.ImhFormattedNumbersOnly
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index, "target", text)
                                                }
                                            }
                                            FormField {
                                                visible: fieldRow.type === "string"
                                                labelText: Language.text("最小长度")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.minLength
                                                    readOnly: !root.editing
                                                    inputMethodHints:
                                                        Qt.ImhFormattedNumbersOnly
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index, "minLength", text)
                                                }
                                            }
                                            FormField {
                                                visible: fieldRow.type === "string"
                                                labelText: Language.text("最大长度")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.maxLength
                                                    readOnly: !root.editing
                                                    inputMethodHints:
                                                        Qt.ImhFormattedNumbersOnly
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index, "maxLength", text)
                                                }
                                            }
                                            FormField {
                                                visible: fieldRow.type === "string"
                                                Layout.columnSpan: 2
                                                labelText: Language.text("正则约束")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.pattern
                                                    readOnly: !root.editing
                                                    placeholderText: "^[A-Z0-9-]+$"
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index, "pattern", text)
                                                }
                                            }
                                            FormField {
                                                visible: fieldRow.type === "enum"
                                                Layout.columnSpan: 4
                                                labelText: Language.text("枚举候选值")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.enumText
                                                    readOnly: !root.editing
                                                    placeholderText: "A, B, NG"
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index, "enumText", text)
                                                }
                                            }
                                            FormField {
                                                visible: fieldRow.type === "datetime"
                                                labelText: Language.text("最早时间")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.minimum
                                                    readOnly: !root.editing
                                                    placeholderText: "2026-01-01T00:00:00Z"
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index, "minimum", text)
                                                }
                                            }
                                            FormField {
                                                visible: fieldRow.type === "datetime"
                                                Layout.columnSpan: 3
                                                labelText: Language.text("最晚时间")
                                                FluentTextField {
                                                    compact: true
                                                    Layout.fillWidth: true
                                                    text: fieldRow.maximum
                                                    readOnly: !root.editing
                                                    placeholderText: "2026-12-31T23:59:59Z"
                                                    onTextEdited: root.updateField(
                                                        fieldRow.index, "maximum", text)
                                                }
                                            }
                                            HintLabel {
                                                visible: fieldRow.type === "boolean"
                                                Layout.columnSpan: 4
                                                Layout.fillWidth: true
                                                text: Language.text(
                                                    "布尔字段默认值只填 true 或 false；留空表示没有默认值")
                                            }
                                            HintLabel {
                                                visible: fieldRow.type === "json"
                                                Layout.columnSpan: 4
                                                Layout.fillWidth: true
                                                text: Language.text(
                                                    "JSON 默认值需是合法 JSON 对象或数组；留空表示没有默认值")
                                            }
                                        }
                                    }
                                }
                                }
                            }

                            FluentEmptyState {
                                anchors.centerIn: parent
                                width: Math.min(parent.width - 48, 380)
                                visible: root.fieldCount === 0
                                         && !root.loadingTemplates
                                title: Language.text("暂无字段定义")
                                description: root.canEditTemplate
                                             ? Language.text("新建模板或选择版本后可查看字段")
                                             : Language.text("当前用户没有模板编辑权限")
                            }
                        }
                    }
                }
            }
        }

        FluentFormFooter {
            statusText: root.footerSummary
            statusTone: root.footerTone

            FluentButton {
                objectName: "productionTemplateCancelEditButton"
                visible: root.editing
                compact: true
                label: Language.text("放弃编辑")
                available: !root.busy
                onClicked: root.returnToView()
            }
            FluentButton {
                visible: !root.editing
                compact: true
                label: Language.text("关闭")
                available: !root.busy
                onClicked: root.close()
            }
            FluentButton {
                visible: !root.editing
                compact: true
                kind: "secondary"
                iconName: "copy"
                label: Language.text("复制为新版本")
                available: root.canEditTemplate && !root.busy
                         && root.selectedTemplate
                         && !!root.selectedTemplate.templateId
                onClicked: root.cloneSelected()
            }
            FluentButton {
                objectName: "productionTemplatePublishButton"
                visible: root.editing
                compact: true
                kind: "primary"
                iconName: "check"
                label: root.publishing ? Language.text("发布中")
                                       : Language.text("发布新版本")
                available: root.canPublishTemplate && !root.busy
                onClicked: root.requestPublish()
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        z: 20
        visible: root.publishConfirmVisible
        color: Qt.rgba(Theme.textPrimary.r, Theme.textPrimary.g,
                       Theme.textPrimary.b, 0.28)

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onClicked: root.publishConfirmVisible = false
        }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(560, parent.width - 48)
            height: confirmationColumn.implicitHeight + 32
            radius: Theme.cardRadius
            color: Theme.surfaceRaised
            border.width: 1
            border.color: Theme.borderStrong
            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: confirmationColumn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 16
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    FluentIconBadge {
                        iconName: "save"
                        size: 34
                        iconSize: 17
                        Accessible.ignored: true
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Label {
                            text: Language.text("发布不可变模板版本")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontControl
                            font.weight: Font.DemiBold
                        }
                        Label {
                            text: String(root.pendingPublication.templateId || "")
                                  + " v"
                                  + String(root.pendingPublication.version || "")
                            color: Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontCaption
                        }
                    }
                }

                Label {
                    Layout.fillWidth: true
                    text: Language.text("发布后该版本不能修改；后续变更需继续发布新版本，历史生产记录不会改写。")
                    color: Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: diffLabel.implicitHeight + 18
                    radius: Theme.controlRadius
                    color: Theme.surface
                    border.width: 1
                    border.color: Theme.border

                    Label {
                        id: diffLabel
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 9
                        text: root.pendingPublication.schema
                              ? root.diffDetailText(root.pendingPublication.schema.fields)
                              : ""
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Item { Layout.fillWidth: true }
                    FluentButton {
                        compact: true
                        label: Language.text("返回检查")
                        onClicked: root.publishConfirmVisible = false
                    }
                    FluentButton {
                        objectName: "productionTemplateConfirmPublishButton"
                        compact: true
                        kind: "primary"
                        iconName: "check"
                        label: Language.text("确认发布")
                        onClicked: root.confirmPublish()
                    }
                }
            }
        }
    }

    FileDialog {
        id: recordTemplateExportDialog
        objectName: "productionTemplateExportFileDialog"
        title: Language.text("导出记录模板")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [Language.text("JSON 文件") + " (*.json)"]
        onAccepted: root.exportRecordTemplates(selectedFile)
    }

    FileDialog {
        id: recordTemplateImportDialog
        objectName: "productionTemplateImportFileDialog"
        title: Language.text("导入记录模板")
        fileMode: FileDialog.OpenFile
        nameFilters: [Language.text("JSON 文件") + " (*.json)"]
        onAccepted: root.importRecordTemplates(selectedFile)
    }

    Component.onCompleted: refreshRoleOptions()
}
