.pragma library

// 整机配置的采集与应用：从 MainContent 抽出，避免页面装配代码与序列化逻辑混在一起。
// 所有外部对象（管理器、页面、FileConfig/Logger 单例）都由调用方显式传入，方便单独测试。

var activeProductionRecord = {
    templateId: "default.workstation",
    templateVersion: 1
}

function defaultProductionRecord() {
    return {
        templateId: "default.workstation",
        templateVersion: 1
    }
}

function productionRecordValidation(value) {
    if (value === undefined || value === null
            || (typeof value === "object" && !isArrayLike(value)
                && Object.keys(value).length === 0)) {
        return {
            ok: true,
            defaulted: true,
            record: defaultProductionRecord(),
            error: ""
        }
    }
    if (typeof value !== "object" || isArrayLike(value)) {
        return {
            ok: false,
            defaulted: false,
            record: null,
            error: "productionRecord 必须是包含 templateId 和 templateVersion 的对象"
        }
    }
    const hasId = Object.prototype.hasOwnProperty.call(value, "templateId")
    const hasVersion = Object.prototype.hasOwnProperty.call(value, "templateVersion")
    if (!hasId || !hasVersion) {
        return {
            ok: false,
            defaulted: false,
            record: null,
            error: "productionRecord 必须同时提供 templateId 与 templateVersion"
        }
    }
    const templateId = String(value.templateId === undefined
                              || value.templateId === null
                              ? "" : value.templateId).trim()
    if (templateId === "") {
        return {
            ok: false,
            defaulted: false,
            record: null,
            error: "productionRecord.templateId 不能为空"
        }
    }
    const rawVersion = value.templateVersion
    if (typeof rawVersion === "boolean" || rawVersion === null
            || rawVersion === undefined || String(rawVersion).trim() === "") {
        return {
            ok: false,
            defaulted: false,
            record: null,
            error: "productionRecord.templateVersion 必须是大于 0 的整数"
        }
    }
    const templateVersion = Number(rawVersion)
    if (!isFinite(templateVersion)
            || Math.floor(templateVersion) !== templateVersion
            || templateVersion <= 0) {
        return {
            ok: false,
            defaulted: false,
            record: null,
            error: "productionRecord.templateVersion 必须是大于 0 的整数"
        }
    }
    return {
        ok: true,
        defaulted: false,
        record: {
            templateId: templateId,
            templateVersion: templateVersion
        },
        error: ""
    }
}

function normalizeProductionRecord(value) {
    const result = productionRecordValidation(value)
    return result.ok ? result.record : null
}

function productionRecordFromConfiguration(configuration) {
    if (!configuration || typeof configuration !== "object"
            || isArrayLike(configuration)) {
        return defaultProductionRecord()
    }
    const result = productionRecordValidation(configuration.productionRecord)
    if (result.ok)
        return result.record
    return defaultProductionRecord()
}

function configurationWithProductionRecord(configuration, record) {
    const result = {}
    if (configuration && typeof configuration === "object"
            && !isArrayLike(configuration)) {
        const keys = Object.keys(configuration)
        for (var i = 0; i < keys.length; ++i)
            result[keys[i]] = configuration[keys[i]]
    }
    result.productionRecord = productionRecordValidation(record).record
            || defaultProductionRecord()
    return result
}

function captureProductionRecord(page) {
    if (page) {
        var source = page.productionRecordConfig !== undefined
                && page.productionRecordConfig !== null
                ? page.productionRecordConfig : page.productionRecord
        if (source !== undefined && source !== null) {
            const result = productionRecordValidation(source)
            if (result.ok)
                return result.record
        }
    }
    const active = productionRecordValidation(activeProductionRecord)
    return active.ok ? active.record : defaultProductionRecord()
}

var maxDeploymentRequirements = 128

function isConfigurationObject(value) {
    return value !== null && value !== undefined
            && typeof value === "object" && !isArrayLike(value)
}

function cloneConfigurationValue(value) {
    if (value === null || value === undefined || typeof value !== "object")
        return value
    if (isArrayLike(value)) {
        const arrayResult = []
        for (var i = 0; i < value.length; ++i)
            arrayResult.push(cloneConfigurationValue(value[i]))
        return arrayResult
    }
    const objectResult = {}
    const keys = Object.keys(value)
    for (var k = 0; k < keys.length; ++k)
        objectResult[keys[k]] = cloneConfigurationValue(value[keys[k]])
    return objectResult
}

function deploymentRequirementsFromConfiguration(configuration) {
    if (!isConfigurationObject(configuration))
        return []
    const source = configuration.deploymentRequirements
    if (source === null || source === undefined || !isArrayLike(source))
        return []
    const result = []
    for (var i = 0; i < source.length; ++i)
        result.push(cloneConfigurationValue(source[i]))
    return result
}

function configurationWithDeploymentRequirements(configuration, requirements) {
    const result = {}
    if (isConfigurationObject(configuration)) {
        const keys = Object.keys(configuration)
        for (var i = 0; i < keys.length; ++i)
            result[keys[i]] = cloneConfigurationValue(configuration[keys[i]])
    }
    const rows = []
    if (requirements !== null && requirements !== undefined
            && isArrayLike(requirements)) {
        for (var r = 0; r < requirements.length; ++r)
            rows.push(cloneConfigurationValue(requirements[r]))
    }
    result.deploymentRequirements = rows
    return result
}

function cloneDeploymentRequirements(requirements) {
    if (requirements === null || requirements === undefined
            || !isArrayLike(requirements))
        return []
    const result = []
    for (var i = 0; i < requirements.length; ++i)
        result.push(cloneConfigurationValue(requirements[i]))
    return result
}

function deploymentRequirementIdValid(value) {
    return /^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/.test(
                String(value === undefined || value === null ? "" : value))
}

function deploymentRequirementsValidation(requirements) {
    const issues = []
    if (!isArrayLike(requirements)) {
        issues.push({index: -1, code: "not-array",
                     message: "deploymentRequirements 必须是数组"})
        return {ok: false, issues: issues}
    }
    if (requirements.length > maxDeploymentRequirements) {
        issues.push({index: -1, code: "too-many",
                     message: "运行依赖最多允许 "
                              + String(maxDeploymentRequirements) + " 项"})
    }
    const seen = Object.create(null)
    for (var i = 0; i < requirements.length; ++i) {
        const requirement = requirements[i]
        if (!isConfigurationObject(requirement)) {
            issues.push({index: i, code: "not-object",
                         message: "运行依赖项必须是对象"})
            continue
        }
        const id = typeof requirement.id === "string"
                ? requirement.id.trim() : ""
        if (typeof requirement.id !== "string") {
            issues.push({index: i, code: "invalid-id-type",
                         message: "稳定 ID 必须是字符串"})
        } else if (!deploymentRequirementIdValid(id)) {
            issues.push({index: i, code: "invalid-id",
                         message: "稳定 ID 只允许字母、数字、点、下划线和连字符，长度 1–128"})
        } else {
            const folded = id.toLowerCase()
            if (Object.prototype.hasOwnProperty.call(seen, folded)) {
                issues.push({index: i, code: "duplicate-id",
                             message: "稳定 ID 重复：" + id})
            } else {
                seen[folded] = i
            }
        }
        const kind = typeof requirement.kind === "string"
                ? requirement.kind.trim() : ""
        if (requirement.kind !== undefined && requirement.kind !== null
                && typeof requirement.kind !== "string") {
            issues.push({index: i, code: "invalid-kind-type",
                         message: "依赖类型必须是字符串"})
            continue
        }
        if (kind === "") {
            issues.push({index: i, code: "empty-kind",
                         message: "依赖类型不能为空"})
            continue
        }
        if (kind.length > 64) {
            issues.push({index: i, code: "invalid-kind",
                         message: "依赖类型长度不能超过 64 个字符"})
            continue
        }
        if (requirement.required !== undefined
                && requirement.required !== null
                && typeof requirement.required !== "boolean") {
            issues.push({index: i, code: "invalid-required",
                         message: "必需状态必须是布尔值"})
        }
        if (requirement.target !== undefined && requirement.target !== null
                && typeof requirement.target !== "string") {
            issues.push({index: i, code: "invalid-target-type",
                         message: "依赖目标必须是字符串"})
            continue
        }
        const target = typeof requirement.target === "string"
                ? requirement.target.trim() : ""
        if (kind === "ocrLanguage" || kind === "capability") {
            if (target === "") {
                issues.push({index: i, code: "missing-target",
                             message: "该依赖类型必须填写目标"})
            }
        }
        if (kind === "ocrLanguage" && target !== ""
                && (!/^[A-Za-z0-9][A-Za-z0-9_.+-]{0,127}$/.test(target)
                    || target === "." || target === ".."
                    || target.indexOf("..") >= 0
                    || target.indexOf("/") >= 0 || target.indexOf("\\") >= 0
                    || target.indexOf("\0") >= 0)) {
            issues.push({index: i, code: "unsafe-ocr-target",
                         message: "OCR 语言名只能包含字母、数字、点、下划线、加号和连字符，且不能包含 .."})
        }
        if (kind === "capability" && target !== "") {
            const parts = target.split(".")
            var capabilityInvalid = target.length > 256
                    || /[\u0000-\u001f\u007f]/.test(target)
                    || parts.some(function(part) { return part.trim() === "" })
            if (capabilityInvalid) {
                issues.push({index: i, code: "unsafe-capability-target",
                             message: "能力路径不能为空段、不能含控制字符且长度不能超过 256"})
            }
        }
        if (requirement.sha256 !== undefined && requirement.sha256 !== null
                && typeof requirement.sha256 !== "string") {
            issues.push({index: i, code: "invalid-sha256-type",
                         message: "SHA-256 必须是字符串"})
            continue
        }
        const digest = typeof requirement.sha256 === "string"
                ? requirement.sha256.trim() : ""
        if (kind === "ocrLanguage" && digest !== ""
                && !/^[A-Fa-f0-9]{64}$/.test(digest)) {
            issues.push({index: i, code: "invalid-sha256",
                         message: "SHA-256 必须是 64 位十六进制字符串"})
        }
    }
    return {ok: issues.length === 0, issues: issues}
}

function newDeploymentRequirementId(requirements, kind) {
    const existing = ({})
    if (isArrayLike(requirements)) {
        for (var i = 0; i < requirements.length; ++i) {
            const id = requirements[i] && requirements[i].id !== undefined
                    && requirements[i].id !== null
                    ? String(requirements[i].id).toLowerCase() : ""
            if (id !== "")
                existing[id] = true
        }
    }
    var prefix = String(kind || "requirement")
            .replace(/[^A-Za-z0-9_-]+/g, "-")
            .replace(/^[-.]+|[-.]+$/g, "")
            .substring(0, 48)
    if (prefix === "")
        prefix = "requirement"
    const stamp = Date.now().toString(36)
    var attempt = 0
    while (true) {
        const suffix = attempt === 0 ? stamp
                : stamp + "-" + attempt.toString(36)
        const candidate = "req." + prefix + "." + suffix
        if (existing[candidate.toLowerCase()] === undefined)
            return candidate
        ++attempt
    }
}

function newDeploymentRequirement(requirements, kind) {
    const normalizedKind = String(kind || "manual").trim() || "manual"
    return {
        id: newDeploymentRequirementId(requirements, normalizedKind),
        kind: normalizedKind,
        name: "",
        target: "",
        required: true,
        description: "",
        metadata: {}
    }
}

function appendDeploymentRequirement(requirements, kind) {
    const result = isArrayLike(requirements)
            ? cloneConfigurationValue(requirements) : []
    result.push(newDeploymentRequirement(result, kind))
    return result
}

function duplicateDeploymentRequirement(requirements, index) {
    const result = isArrayLike(requirements)
            ? cloneConfigurationValue(requirements) : []
    if (index < 0 || index >= result.length
            || !isConfigurationObject(result[index]))
        return result
    const copy = cloneConfigurationValue(result[index])
    copy.id = newDeploymentRequirementId(result, copy.kind)
    result.push(copy)
    return result
}

function removeDeploymentRequirement(requirements, index) {
    const result = isArrayLike(requirements)
            ? cloneConfigurationValue(requirements) : []
    if (index >= 0 && index < result.length)
        result.splice(index, 1)
    return result
}

function updateDeploymentRequirement(requirements, index, changes, removeKeys) {
    const result = isArrayLike(requirements)
            ? cloneConfigurationValue(requirements) : []
    if (index < 0 || index >= result.length
            || !isConfigurationObject(result[index]))
        return result
    const merged = cloneConfigurationValue(result[index])
    if (isConfigurationObject(changes)) {
        const keys = Object.keys(changes)
        for (var i = 0; i < keys.length; ++i)
            merged[keys[i]] = cloneConfigurationValue(changes[keys[i]])
    }
    if (isArrayLike(removeKeys)) {
        for (var r = 0; r < removeKeys.length; ++r)
            delete merged[String(removeKeys[r])]
    }
    result[index] = merged
    return result
}

// 脚本文件名统一以 .js 落盘；配置里只写基础名时自动补齐，重复后缀只保留一个。
function scriptFileName(value, fallback) {
    const base = String(value || "").trim().replace(/(?:\.js)+$/i, "")
    const name = base === "" ? String(fallback || "").trim() : base
    return name === "" ? "" : name + ".js"
}

function isArrayLike(value) {
    return Array.isArray(value)
            || (value !== null && value !== undefined
                && typeof value === "object"
                && typeof value.length === "number")
}

function isArchiveSecretField(key) {
    const normalized = String(key || "").toLowerCase().replace(/[_-]/g, "")
    return normalized === "password" || normalized === "passwd"
            || normalized === "secret" || normalized === "clientsecret"
            || normalized === "apikey" || normalized === "token"
            || normalized === "accesstoken" || normalized === "refreshtoken"
            || normalized === "authorization" || normalized === "privatekey"
}

function archiveConfigurationValue(value) {
    if (!value || typeof value !== "object")
        return value
    if (isArrayLike(value)) {
        const result = []
        for (var index = 0; index < value.length; ++index)
            result.push(archiveConfigurationValue(value[index]))
        return result
    }
    const result = {}
    const keys = Object.keys(value)
    for (var i = 0; i < keys.length; ++i)
        result[keys[i]] = archiveConfigurationValue(value[keys[i]])
    return result
}

// 离线归档可跨机器导出，因此冻结整机配置时移除凭据，只在当前现场应用时回填。
function captureArchivedConfiguration(configuration) {
    const redactedFields = []
    function sanitize(value, path) {
        if (value === null || value === undefined
                || typeof value !== "object")
            return value
        if (isArrayLike(value)) {
            const result = []
            for (var i = 0; i < value.length; ++i)
                result.push(sanitize(value[i], path.concat(i)))
            return result
        }
        const result = {}
        const keys = Object.keys(value)
        for (var k = 0; k < keys.length; ++k) {
            const key = keys[k]
            if (isArchiveSecretField(key)) {
                result[key] = ""
                redactedFields.push({
                    path: path.concat(key),
                    field: key
                })
            } else {
                result[key] = sanitize(value[key], path.concat(key))
            }
        }
        return result
    }
    return {
        schemaVersion: 1,
        configuration: sanitize(configuration || ({ }), []),
        redactedFields: redactedFields,
        credentialsRedacted: redactedFields.length > 0
    }
}

function configurationValueAtPath(value, path) {
    var current = value
    for (var i = 0; i < path.length; ++i) {
        if (current === null || current === undefined
                || typeof current !== "object")
            return undefined
        current = current[path[i]]
    }
    return current
}

function setConfigurationValueAtPath(value, path, replacement) {
    if (!path || path.length === 0)
        return
    var current = value
    for (var i = 0; i < path.length - 1; ++i) {
        if (current === null || current === undefined
                || typeof current !== "object")
            return
        current = current[path[i]]
    }
    if (current !== null && current !== undefined
            && typeof current === "object")
        current[path[path.length - 1]] = replacement
}

function connectionKey(value) {
    if (!value || typeof value !== "object")
        return ""
    return String(value.name || "") + "\u0000" + String(value.type || "")
}

function prepareArchivedConfigurationForApply(archive, currentConfiguration) {
    const source = archive && typeof archive === "object"
            && !isArrayLike(archive) ? archive : ({})
    if (!source.configuration || typeof source.configuration !== "object"
            || isArrayLike(source.configuration)) {
        return {
            ok: false,
            configuration: null,
            missingCredentials: [],
            redactedCount: 0,
            error: "归档配置快照为空或格式无效"
        }
    }
    const configuration = archiveConfigurationValue(source.configuration)
    const current = currentConfiguration || ({})
    const currentConnections = {}
    const connectionList = current.connections || []
    for (var i = 0; i < connectionList.length; ++i) {
        const item = connectionList[i] || ({})
        const key = connectionKey(item)
        if (key !== "\u0000")
            currentConnections[key] = item
    }
    const redactedFields = isArrayLike(source.redactedFields)
            ? source.redactedFields : []
    const missing = []
    const seenMissing = ({})
    for (var r = 0; r < redactedFields.length; ++r) {
        const entry = redactedFields[r] || ({})
        const path = isArrayLike(entry.path) ? entry.path : []
        if (path.length === 0)
            continue
        if (String(path[0] || "") === "connections" && path.length === 3) {
            const archivedConnections = configuration.connections || []
            const archivedConnection = archivedConnections[Number(path[1])]
            if (!archivedConnection)
                continue
            const field = String(path[2] || entry.field || "")
            const siteConnection =
                    currentConnections[connectionKey(archivedConnection)]
            if (siteConnection && field !== ""
                    && siteConnection[field] !== undefined
                    && siteConnection[field] !== null
                    && String(siteConnection[field]) !== "") {
                archivedConnection[field] = siteConnection[field]
            } else {
                const name = String(archivedConnection.name || "")
                        || "connections[" + String(path[1]) + "]"
                if (!seenMissing[name]) {
                    seenMissing[name] = true
                    missing.push(name)
                }
            }
            continue
        }
        const replacement = configurationValueAtPath(current, path)
        if (replacement !== undefined && replacement !== null
                && String(replacement) !== "")
            setConfigurationValueAtPath(configuration, path, replacement)
    }
    return {
        ok: true,
        configuration: configuration,
        missingCredentials: missing,
        redactedCount: redactedFields.length,
        error: ""
    }
}

function readPropertyOrMethod(object, key) {
    if (!object)
        return undefined
    const value = object[key]
    if (typeof value !== "function")
        return value
    try {
        return value.call(object)
    } catch (error) {
        return undefined
    }
}

function pluginManagerFor(page) {
    if (!page)
        return null
    if (page.cameraManager && page.cameraManager.pluginManager)
        return page.cameraManager.pluginManager
    return page.pluginManager || null
}

function providerEntries(page, expectedKind) {
    var result = []
    var seen = {}
    const addEntries = function(entries, fallbackKind) {
        if (!isArrayLike(entries))
            return false
        for (var i = 0; i < entries.length; ++i) {
            const entry = entries[i] || {}
            const id = String(entry.id || "")
            const kind = String(entry.kind || fallbackKind || "")
            if (id === "" || (expectedKind && kind && kind !== expectedKind))
                continue
            if (seen[id])
                continue
            seen[id] = true
            result.push(entry)
        }
        return true
    }

    var inventoryAvailable = false
    if (page && page.cameraManager
            && (!expectedKind || expectedKind === "camera")) {
        inventoryAvailable = addEntries(
                    readPropertyOrMethod(page.cameraManager, "cameraProviders"),
                    "camera") || inventoryAvailable
    }
    const pluginManager = pluginManagerFor(page)
    if (pluginManager) {
        inventoryAvailable = addEntries(
                    readPropertyOrMethod(pluginManager, "plugins"), "")
                    || inventoryAvailable
    }
    return {available: inventoryAvailable, entries: result}
}

function findProviderEntry(page, providerId, kind) {
    const inventory = providerEntries(page, kind)
    for (var i = 0; i < inventory.entries.length; ++i) {
        if (String(inventory.entries[i].id || "") === providerId)
            return {available: true, entry: inventory.entries[i]}
    }
    const pluginManager = pluginManagerFor(page)
    if (pluginManager && typeof pluginManager.providerInfo === "function") {
        try {
            const info = pluginManager.providerInfo(providerId)
            if (info && String(info.id || "") === providerId) {
                const infoKind = String(info.kind || "")
                if (infoKind === "" || infoKind === kind)
                    return {available: true, entry: info}
            }
            return {available: true, entry: null}
        } catch (error) {}
    }
    return {available: inventory.available, entry: null}
}

function providerVersion(page, providerId, kind) {
    if (!providerId)
        return ""
    const found = findProviderEntry(page, providerId, kind || "")
    return found.entry ? String(found.entry.version || "").trim() : ""
}

function connectionManagerFor(page) {
    if (!page)
        return null
    if (page.connectionPage && page.connectionPage.connMgr)
        return page.connectionPage.connMgr
    return page.connectionManager || null
}

function captureCameras(page) {
    var result = []
    var names = page.cameraManager.cameraNames()
    for (var i = 0; i < names.length; ++i) {
        var info = page.cameraManager.cameraInfo(names[i])
        if (!info)
            continue
        var providerId = String(info.providerId || "").trim()
        var item = {
            name: names[i],
            providerId: providerId,
            deviceId: info.deviceId || "",
            parameters: info.parameters || {},
            autoConnect: info.connected === true
        }
        var version = providerVersion(page, providerId, "camera")
        if (version !== "")
            item.providerVersion = version
        result.push(item)
    }
    return result
}

function captureAlgorithms(page) {
    var result = []
    var algorithms = page.algorithmManager.algorithms || []
    for (var i = 0; i < algorithms.length; ++i) {
        var algorithm = algorithms[i]
        var item = {
            name: algorithm.name || "",
            type: algorithm.algorithmType || "",
            config: page.algorithmManager.algorithmConfiguration(algorithm.name || "") || {}
        }
        var providerId = ""
        if (typeof page.algorithmManager.algorithmProvider === "function")
            providerId = String(page.algorithmManager.algorithmProvider(algorithm.name || "")
                               || "").trim()
        if (providerId !== "") {
            item.providerId = providerId
            var version = providerVersion(page, providerId, "algorithm")
            if (version !== "")
                item.providerVersion = version
        }
        if (algorithm.threshold !== undefined)
            item.threshold = Number(algorithm.threshold)
        result.push(item)
    }
    return result
}

function captureScripts(page, fileConfig) {
    var windows = []
    for (var i = 0; i < page.runPage.windowCount; ++i) {
        var key = "Algo" + i
        var fileName = scriptFileName(fileConfig.loadSetting(key), "")
        var source = fileName === ""
                ? "" : fileConfig.readFile(fileConfig.scriptDir() + "/" + fileName)
        windows.push({ index: i, fileName: fileName, source: source })
    }
    return {
        global: page.scriptPage.scriptText(),
        windows: windows
    }
}

function captureConfiguration(page, fileConfig) {
    return {
        schemaVersion: 1,
        cameras: captureCameras(page),
        calibration: page.calibrationManager ? page.calibrationManager.configuration() : {},
        connections: page.connectionPage.snapshotConnections(),
        algorithms: captureAlgorithms(page),
        scripts: captureScripts(page, fileConfig),
        variables: page.globalVariableManager.variables,
        variableGroups: page.globalVariableManager.groups,
        layout: page.runPage.layoutConfiguration(),
        execution: {
            autoResumeOnHoldClear: page.executionController.autoResumeOnHoldClear
        },
        motion: {
            axes: page.motionManager.axes,
            points: page.motionManager.points
        },
        handshake: page.stationHandshake
                   && typeof page.stationHandshake.configuration === "function"
                   ? page.stationHandshake.configuration() : {},
        productionRecord: captureProductionRecord(page),
        stateMachine: page.stateMachinePage.machineDocument()
    }
}

function connectionDescriptor(manager, type) {
    if (!manager || type === "")
        return null
    if (typeof manager.connectionTypeInfo === "function") {
        try {
            const info = manager.connectionTypeInfo(type)
            if (isConfigurationObject(info) && String(info.type || "") !== "")
                return info
        } catch (error) {
        }
    }
    var descriptors = []
    try {
        if (isArrayLike(manager.connectionTypes))
            descriptors = manager.connectionTypes
    } catch (error) {
    }
    for (var i = 0; i < descriptors.length; ++i) {
        if (isConfigurationObject(descriptors[i])
                && String(descriptors[i].type || "") === type)
            return descriptors[i]
    }
    return null
}

function connectionParameters(item, descriptor) {
    const metadata = {
        name: true,
        type: true,
        autoConnect: true,
        createdAt: true
    }
    const params = {}
    const itemKeys = Object.keys(item)
    for (var i = 0; i < itemKeys.length; ++i) {
        const key = itemKeys[i]
        if (metadata[key] !== true)
            params[key] = cloneConfigurationValue(item[key])
    }
    const fields = descriptor && isArrayLike(descriptor.fields)
                 ? descriptor.fields : []
    for (var f = 0; f < fields.length; ++f) {
        const field = fields[f]
        if (!isConfigurationObject(field))
            continue
        const key = String(field.key || "")
        if (key === "" || Object.prototype.hasOwnProperty.call(params, key)
                || !Object.prototype.hasOwnProperty.call(field, "default"))
            continue
        params[key] = cloneConfigurationValue(field.default)
    }
    return params
}

function appendDependencyResult(blockers, warnings, checks, status, code, section,
                                message) {
    if (status === "blocked")
        blockers.push({code: code, section: section, message: message,
                       severity: "blocker"})
    else if (status === "warning")
        warnings.push({code: code, section: section, message: message,
                       severity: "warning"})
    checks.push({key: code, status: status, section: section, detail: message})
}

function validateProviderDependency(page, providerId, expectedVersion, kind, label,
                                    blockers, warnings, checks) {
    const found = findProviderEntry(page, providerId, kind)
    if (!found.available) {
        appendDependencyResult(blockers, warnings, checks, "warning",
                               kind + ".provider.inventory", label,
                               "当前环境无法盘点插件，未能校验 " + providerId
                               + " 的可用性与版本")
        return
    }
    if (!found.entry) {
        const kindLabel = kind === "camera" ? "相机"
                        : kind === "connection" ? "连接" : "算法"
        appendDependencyResult(blockers, warnings, checks, "blocked",
                               kind + ".provider.missing", label,
                               "缺少" + kindLabel
                               + "插件：" + providerId)
        return
    }
    const entry = found.entry
    if (String(entry.status || "") === "failed") {
        appendDependencyResult(
                    blockers, warnings, checks, "blocked",
                    kind + ".provider.failed", label,
                    "插件加载失败：" + providerId
                    + (String(entry.error || "") !== ""
                       ? "（" + String(entry.error) + "）" : ""))
        return
    }
    const actualVersion = String(entry.version || "").trim()
    if (expectedVersion !== "") {
        if (actualVersion === "") {
            appendDependencyResult(blockers, warnings, checks, "blocked",
                                   kind + ".provider.versionUnknown", label,
                                   "插件 " + providerId + " 未报告版本，无法满足版本 "
                                   + expectedVersion)
            return
        }
        if (actualVersion !== expectedVersion) {
            appendDependencyResult(blockers, warnings, checks, "blocked",
                                   kind + ".provider.version", label,
                                   "插件 " + providerId + " 版本不匹配：需要 "
                                   + expectedVersion + "，当前 " + actualVersion)
            return
        }
    } else if (actualVersion !== "") {
        appendDependencyResult(blockers, warnings, checks, "warning",
                               kind + ".provider.versionUnpinned", label,
                               "配方未记录插件 " + providerId + " 的版本，目标工位使用 "
                               + actualVersion)
    }
    appendDependencyResult(blockers, warnings, checks, "passed",
                           kind + ".provider." + providerId, label,
                           "插件 " + providerId
                           + (actualVersion !== "" ? " v" + actualVersion : "")
                           + " 可用")
}

function validateConfiguration(page, configuration, fileConfig) {
    var blockers = []
    var warnings = []
    var checks = []
    const block = function(code, section, message) {
        appendDependencyResult(blockers, warnings, checks, "blocked",
                               code, section, message)
    }
    const warn = function(code, section, message) {
        appendDependencyResult(blockers, warnings, checks, "warning",
                               code, section, message)
    }
    const pass = function(code, section, message) {
        appendDependencyResult(blockers, warnings, checks, "passed",
                               code, section, message)
    }

    if (!configuration || typeof configuration !== "object"
            || isArrayLike(configuration)) {
        block("configuration.invalid", "配置", "配方配置不是有效对象")
        return {ok: false, blockers: blockers, warnings: warnings, checks: checks}
    }
    pass("configuration.present", "配置",
         "配置包含 " + Object.keys(configuration).length + " 个分区")

    const productionRecordResult =
            productionRecordValidation(configuration.productionRecord)
    if (!productionRecordResult.ok) {
        block("productionRecord.invalid", "生产记录",
              productionRecordResult.error)
    } else if (productionRecordResult.defaulted) {
        warn("productionRecord.defaulted", "生产记录",
             "旧配方未指定生产记录模板，将使用 default.workstation v1")
    } else {
        pass("productionRecord.present", "生产记录",
             "生产记录模板：" + productionRecordResult.record.templateId
             + " v" + productionRecordResult.record.templateVersion)
    }

    // 连接：先把目标和类型校验干净，供运动与状态机核对引用。
    var connectionNames = {}
    const connections = isArrayLike(configuration.connections)
                      ? configuration.connections : []
    if (configuration.connections !== undefined
            && !isArrayLike(configuration.connections)) {
        block("connections.invalid", "连接", "连接配置必须是数组")
    }
    const connectionManager = connectionManagerFor(page)
    var connectionsValid = true
    for (var ci = 0; ci < connections.length; ++ci) {
        const item = connections[ci] || {}
        const name = String(item.name || "").trim()
        const type = String(item.type || "").trim()
        if (name === "") {
            block("connections.name.missing", "连接",
                  "连接第 " + (ci + 1) + " 项缺少名称")
            connectionsValid = false
            continue
        }
        if (connectionNames[name]) {
            block("connections.name.duplicate", "连接",
                  "连接名称重复：" + name)
            connectionsValid = false
            continue
        }
        connectionNames[name] = true
        const descriptor = connectionDescriptor(connectionManager, type)
        let providerId = String(item.providerId || item.pluginId || "").trim()
        if (providerId === "" && descriptor)
            providerId = String(descriptor.providerId || "").trim()
        if (providerId === "" && type.indexOf("/") > 0)
            providerId = type.substring(0, type.indexOf("/"))
        if (providerId !== "") {
            let providerVersion = String(
                        item.providerVersion || item.pluginVersion || "").trim()
            if (providerVersion === "" && descriptor) {
                providerVersion = String(
                            descriptor.providerVersion || "").trim()
            }
            validateProviderDependency(
                        page, providerId, providerVersion, "connection",
                        "连接 " + name, blockers, warnings, checks)
        }
        var hasDescriptorCatalog = false
        try {
            hasDescriptorCatalog = connectionManager
                    && isArrayLike(connectionManager.connectionTypes)
                    && connectionManager.connectionTypes.length > 0
        } catch (error) {
        }
        if (hasDescriptorCatalog && !descriptor) {
            block("connections.type.unsupported", "连接",
                  "连接 " + name + " 的类型不受支持：" + type)
            connectionsValid = false
            continue
        }
        const params = connectionParameters(item, descriptor)
        if (connectionManager
                && typeof connectionManager.validateParameters === "function") {
            var error = ""
            try {
                error = String(connectionManager.validateParameters(type, params)
                               || "")
            } catch (exception) {
                error = String(exception)
            }
            if (error !== "") {
                block("connections.parameters", "连接",
                      "连接 " + name + " 参数无效：" + error)
                connectionsValid = false
            }
        }
    }
    if (connectionsValid)
        pass("connections.valid", "连接",
             connections.length > 0
             ? "连接配置有效：" + connections.length + " 个"
             : "未配置外部连接")

    // 相机：逻辑名称、插件存在性、加载状态及记录版本。
    var cameras = configuration.cameras
    if (cameras === undefined)
        cameras = []
    if (!isArrayLike(cameras)) {
        block("cameras.invalid", "相机", "相机配置必须是数组")
        cameras = []
    }
    var cameraNames = {}
    var camerasValid = true
    for (var cami = 0; cami < cameras.length; ++cami) {
        const item = cameras[cami] || {}
        const name = String(item.name || "").trim()
        if (name === "") {
            block("cameras.name.missing", "相机",
                  "相机第 " + (cami + 1) + " 项缺少逻辑名称")
            camerasValid = false
            continue
        }
        if (cameraNames[name]) {
            block("cameras.name.duplicate", "相机",
                  "相机逻辑名称重复：" + name)
            camerasValid = false
            continue
        }
        cameraNames[name] = true
        const providerId = String(item.providerId || "").trim()
        if (providerId === "") {
            block("cameras.provider.missing", "相机",
                  "相机 " + name + " 缺少插件类型")
            camerasValid = false
            continue
        }
        validateProviderDependency(
                    page, providerId,
                    String(item.providerVersion || item.pluginVersion || "").trim(),
                    "camera", "相机 " + name, blockers, warnings, checks)
    }
    if (camerasValid)
        pass("cameras.valid", "相机",
             cameras.length > 0 ? "相机配置有效：" + cameras.length + " 台"
                                : "未配置相机")

    // 算法：内置或插件类型、插件版本及名称唯一性。
    var algorithms = configuration.algorithms
    if (algorithms === undefined)
        algorithms = []
    if (!isArrayLike(algorithms)) {
        block("algorithms.invalid", "算法", "算法配置必须是数组")
        algorithms = []
    }
    var algorithmTypesKnown = []
    var algorithmTypesAvailable = false
    if (page && page.algorithmManager) {
        try {
            const knownTypes = readPropertyOrMethod(page.algorithmManager,
                                                    "algorithmTypes")
            if (isArrayLike(knownTypes)) {
                algorithmTypesKnown = knownTypes
                algorithmTypesAvailable = true
            }
        } catch (error) {}
    }
    if (!algorithmTypesAvailable) {
        warn("algorithms.type.inventory", "算法",
             "当前环境无法盘点算法类型，应用阶段将实际验证可创建性")
    }
    var algorithmNames = {}
    var algorithmsValid = true
    for (var ai = 0; ai < algorithms.length; ++ai) {
        const item = algorithms[ai] || {}
        const name = String(item.name || "").trim()
        const type = String(item.type || "").trim()
        if (name === "") {
            block("algorithms.name.missing", "算法",
                  "算法第 " + (ai + 1) + " 项缺少名称")
            algorithmsValid = false
            continue
        }
        if (algorithmNames[name]) {
            block("algorithms.name.duplicate", "算法",
                  "算法名称重复：" + name)
            algorithmsValid = false
            continue
        }
        algorithmNames[name] = true
        if (type === "") {
            block("algorithms.type.missing", "算法",
                  "算法 " + name + " 缺少类型")
            algorithmsValid = false
            continue
        }
        if (algorithmTypesAvailable
                && algorithmTypesKnown.indexOf(type) < 0) {
            block("algorithms.type.missing", "算法",
                  "算法 " + name + " 的类型未安装：" + type)
            algorithmsValid = false
            continue
        }
        const providerId = String(item.providerId || item.pluginId || "").trim()
        if (providerId !== "") {
            validateProviderDependency(
                        page, providerId,
                        String(item.providerVersion || item.pluginVersion || "").trim(),
                        "algorithm", "算法 " + name, blockers, warnings, checks)
        }
    }
    if (algorithmsValid)
        pass("algorithms.valid", "算法",
             algorithms.length > 0 ? "算法配置有效：" + algorithms.length + " 个"
                                   : "未配置算法")

    // 脚本：窗口索引唯一，源码内嵌或磁盘文件至少存在其一。
    var scripts = configuration.scripts
    if (scripts === undefined)
        scripts = {}
    if (!scripts || typeof scripts !== "object" || isArrayLike(scripts)) {
        block("scripts.invalid", "脚本", "脚本配置不是有效对象")
        scripts = {}
    }
    var windows = isArrayLike(scripts.windows) ? scripts.windows : []
    if (scripts.windows !== undefined && !isArrayLike(scripts.windows))
        block("scripts.windows.invalid", "脚本", "窗口脚本列表必须是数组")
    var windowIndexes = {}
    var scriptsValid = true
    for (var wi = 0; wi < windows.length; ++wi) {
        const item = windows[wi] || {}
        const index = Number(item.index)
        if (isNaN(index) || index < 0 || Math.floor(index) !== index) {
            block("scripts.window.index", "脚本",
                  "窗口脚本第 " + (wi + 1) + " 项索引无效")
            scriptsValid = false
            continue
        }
        if (windowIndexes[index]) {
            block("scripts.window.duplicateIndex", "脚本",
                  "窗口脚本索引重复：" + index)
            scriptsValid = false
            continue
        }
        windowIndexes[index] = true
        const declaredFileName = String(item.fileName || "").trim()
        const fileName = scriptFileName(declaredFileName, "algo" + index)
        const source = String(item.source || "")
        var exists = source.trim() !== ""
        if (!exists && fileConfig
                && typeof fileConfig.scriptDir === "function") {
            const scriptDir = String(fileConfig.scriptDir() || "")
            if (typeof fileConfig.listFiles === "function") {
                try {
                    const files = fileConfig.listFiles(scriptDir) || []
                    exists = isArrayLike(files) && files.indexOf(fileName) >= 0
                } catch (error) {}
            }
            if (!exists && typeof fileConfig.readFile === "function") {
                try {
                    exists = String(fileConfig.readFile(scriptDir + "/" + fileName)
                                    || "") !== ""
                } catch (error) {}
            }
        }
        if (!exists) {
            if (declaredFileName !== "") {
                block("scripts.window.missing", "脚本",
                      "窗口 " + index + " 的脚本 " + fileName
                      + " 既无内嵌源码，也不存在于工位")
                scriptsValid = false
            } else {
                warn("scripts.window.empty", "脚本",
                     "窗口 " + index + " 尚未配置脚本，将使用空脚本 " + fileName)
            }
        }
    }
    if (scriptsValid)
        pass("scripts.valid", "脚本",
             windows.length > 0 ? "窗口脚本可解析：" + windows.length + " 个"
                                : "未配置窗口脚本")

    // 全局变量：名称非空且唯一，避免应用阶段静默丢弃。
    var variables = configuration.variables
    if (variables === undefined)
        variables = []
    if (!isArrayLike(variables)) {
        block("variables.invalid", "变量", "全局变量配置必须是数组")
        variables = []
    }
    var variableNames = {}
    var variablesValid = true
    for (var vi = 0; vi < variables.length; ++vi) {
        const item = variables[vi] || {}
        const name = String(item.name || "").trim()
        if (name === "") {
            block("variables.name.missing", "变量",
                  "全局变量第 " + (vi + 1) + " 项缺少名称")
            variablesValid = false
            continue
        }
        if (variableNames[name]) {
            block("variables.name.duplicate", "变量",
                  "全局变量名称重复：" + name)
            variablesValid = false
            continue
        }
        variableNames[name] = true
    }
    if (variablesValid)
        pass("variables.valid", "变量",
             "全局变量配置有效：" + variables.length + " 个")

    // 运动：沿用 MotionManager 校验，并核对轴到连接的依赖。
    if (configuration.motion !== undefined) {
        const motion = configuration.motion
        if (!motion || typeof motion !== "object" || isArrayLike(motion)) {
            block("motion.invalid", "运动", "运动配置不是有效对象")
        } else {
            const axes = isArrayLike(motion.axes) ? motion.axes : []
            const points = isArrayLike(motion.points) ? motion.points : []
            if (motion.axes !== undefined && !isArrayLike(motion.axes))
                block("motion.axes.invalid", "运动", "轴配置必须是数组")
            if (motion.points !== undefined && !isArrayLike(motion.points))
                block("motion.points.invalid", "运动", "点位配置必须是数组")
            var motionValid = true
            if (page && page.motionManager
                    && typeof page.motionManager.validateConfiguration
                    === "function") {
                var issues = []
                try {
                    issues = page.motionManager.validateConfiguration(axes, points)
                            || []
                } catch (error) {
                    block("motion.validate", "运动",
                          "运动配置校验失败：" + String(error))
                    motionValid = false
                }
                if (isArrayLike(issues)) {
                    for (var mi = 0; mi < issues.length; ++mi) {
                        const issue = issues[mi] || {}
                        if (issue.blocking === true) {
                            block("motion.validation", "运动",
                                  String(issue.text || "运动配置无效"))
                            motionValid = false
                        } else if (String(issue.text || "") !== "") {
                            warn("motion.warning", "运动", String(issue.text))
                        }
                    }
                }
            }
            for (var axisIndex = 0; axisIndex < axes.length; ++axisIndex) {
                const axis = axes[axisIndex] || {}
                const connectionName =
                        String(axis.connectionName || "").trim()
                if (connectionName !== "" && !connectionNames[connectionName]) {
                    block("motion.connection.missing", "运动",
                          "轴 " + String(axis.id || (axisIndex + 1))
                          + " 引用的连接不存在：" + connectionName)
                    motionValid = false
                }
            }
            if (motionValid)
                pass("motion.valid", "运动",
                     "运动配置有效：" + axes.length + " 轴 / "
                     + points.length + " 点位")
        }
    }

    // 标定：只检查结构；详细设备匹配仍由 CalibrationManager 负责。
    if (configuration.calibration !== undefined) {
        const calibration = configuration.calibration
        if (!calibration || typeof calibration !== "object"
                || isArrayLike(calibration)) {
            block("calibration.invalid", "标定", "标定配置不是有效对象")
        } else {
            var calibrationValid = true
            var profileNames = {}
            const profiles = isArrayLike(calibration.profiles)
                           ? calibration.profiles : []
            for (var pi = 0; pi < profiles.length; ++pi) {
                const name = String(profiles[pi].name || "").trim()
                if (name === "") {
                    block("calibration.profile.name", "标定",
                          "标定配置第 " + (pi + 1) + " 项缺少名称")
                    calibrationValid = false
                } else if (profileNames[name]) {
                    block("calibration.profile.duplicate", "标定",
                          "标定配置名称重复：" + name)
                    calibrationValid = false
                }
                profileNames[name] = true
            }
            if (calibrationValid)
                pass("calibration.valid", "标定",
                     "标定配置结构有效：" + profiles.length + " 个方案")
        }
    }

    // 状态机：状态/迁移引用完整，窗口脚本与 IO 连接可解析。
    const stateMachine = configuration.stateMachine
    if (!stateMachine || typeof stateMachine !== "object"
            || isArrayLike(stateMachine)) {
        block("stateMachine.invalid", "状态机", "配方缺少有效状态机配置")
    } else {
        var stateMachineValid = true
        const states = isArrayLike(stateMachine.states)
                     ? stateMachine.states : []
        if (states.length === 0) {
            block("stateMachine.states.empty", "状态机",
                  "状态机至少需要一个状态")
            stateMachineValid = false
        }
        var stateIds = {}
        for (var si = 0; si < states.length; ++si) {
            const state = states[si] || {}
            const id = String(state.id || "").trim()
            if (id === "") {
                block("stateMachine.state.id", "状态机",
                      "状态机第 " + (si + 1) + " 个状态缺少 ID")
                stateMachineValid = false
                continue
            }
            if (stateIds[id]) {
                block("stateMachine.state.duplicate", "状态机",
                      "状态机 ID 重复：" + id)
                stateMachineValid = false
                continue
            }
            stateIds[id] = true
            const windowScriptIndex = Number(state.windowScriptIndex)
            if (!isNaN(windowScriptIndex) && windowScriptIndex >= 0
                    && !windowIndexes[windowScriptIndex]) {
                block("stateMachine.script.missing", "状态机",
                      "状态 " + id + " 引用的窗口脚本不存在："
                      + windowScriptIndex)
                stateMachineValid = false
            }
        }
        const initialState = String(stateMachine.initialState || "").trim()
        if (initialState === "") {
            warn("stateMachine.initial.missing", "状态机",
                 "状态机未显式设置初始状态")
        } else if (!stateIds[initialState]) {
            block("stateMachine.initial.missing", "状态机",
                  "状态机初始状态不存在：" + initialState)
            stateMachineValid = false
        }
        const transitions = isArrayLike(stateMachine.transitions)
                          ? stateMachine.transitions : []
        if (stateMachine.transitions !== undefined
                && !isArrayLike(stateMachine.transitions)) {
            block("stateMachine.transitions.invalid", "状态机",
                  "状态机迁移列表必须是数组")
            stateMachineValid = false
        }
        var transitionIds = {}
        for (var ti = 0; ti < transitions.length; ++ti) {
            const transition = transitions[ti] || {}
            const id = String(transition.id || "").trim()
            if (id !== "") {
                if (transitionIds[id]) {
                    block("stateMachine.transition.duplicate", "状态机",
                          "迁移 ID 重复：" + id)
                    stateMachineValid = false
                }
                transitionIds[id] = true
            }
            const fromState = String(transition.from || "").trim()
            const toState = String(transition.to || "").trim()
            if (fromState !== "" && !stateIds[fromState]) {
                block("stateMachine.transition.from", "状态机",
                      "迁移起点不存在：" + fromState)
                stateMachineValid = false
            }
            if (toState !== "" && !stateIds[toState]) {
                block("stateMachine.transition.to", "状态机",
                      "迁移终点不存在：" + toState)
                stateMachineValid = false
            }
        }
        const ioSignals = isArrayLike(stateMachine.ioSignals)
                       ? stateMachine.ioSignals : []
        for (var ii = 0; ii < ioSignals.length; ++ii) {
            const signal = ioSignals[ii] || {}
            const connectionName =
                    String(signal.connection || "").trim()
            if (connectionName !== "" && !connectionNames[connectionName]) {
                block("stateMachine.connection.missing", "状态机",
                      "IO 信号 " + String(signal.name || signal.id || (ii + 1))
                      + " 引用的连接不存在：" + connectionName)
                stateMachineValid = false
            }
        }
        if (stateMachineValid)
            pass("stateMachine.valid", "状态机",
                 "状态机配置有效：" + states.length + " 个状态 / "
                 + transitions.length + " 条迁移")
    }

    // 布局只校验对象和窗口标识唯一性，兼容旧配方缺省 widgets 的情况。
    if (configuration.layout !== undefined) {
        const layout = configuration.layout
        if (!layout || typeof layout !== "object" || isArrayLike(layout)) {
            block("layout.invalid", "布局", "运行布局配置不是有效对象")
        } else if (layout.widgets !== undefined
                   && !isArrayLike(layout.widgets)) {
            block("layout.widgets.invalid", "布局", "看板窗口列表必须是数组")
        } else {
            const widgets = isArrayLike(layout.widgets) ? layout.widgets : []
            var widgetIds = {}
            var layoutValid = true
            for (var di = 0; di < widgets.length; ++di) {
                const widget = widgets[di] || {}
                const id = Number(widget.id || (di + 1))
                if (widgetIds[id]) {
                    block("layout.widget.duplicate", "布局",
                          "看板窗口 ID 重复：" + id)
                    layoutValid = false
                    continue
                }
                widgetIds[id] = true
            }
            if (layoutValid)
                pass("layout.valid", "布局",
                     "运行布局有效：" + widgets.length + " 个图像窗口")
        }
    }

    return {
        ok: blockers.length === 0,
        blockers: blockers,
        warnings: warnings,
        checks: checks
    }
}

function applyVariables(page, items, fileConfig, groups) {
    const manager = page.globalVariableManager
    if (!manager || !fileConfig
            || typeof fileConfig.scriptDir !== "function") {
        return {ok: false, error: "全局变量管理器或配置目录不可用"}
    }
    manager.setGroups(groups || [])
    const existing = manager.variables || []
    const existingNames = []
    for (var i = 0; i < existing.length; ++i)
        existingNames.push(String(existing[i].name || ""))
    for (var existingIndex = 0; existingIndex < existingNames.length;
         ++existingIndex) {
        if (existingNames[existingIndex] !== "")
            manager.removeVariable(existingNames[existingIndex])
    }
    const variables = isArrayLike(items) ? items : []
    for (var j = 0; j < variables.length; ++j) {
        const item = variables[j] || {}
        if (String(item.name || "") !== "") {
            manager.addVariableWithGroup(String(item.name), item.type || "string",
                                         item.value, item.group || "")
        }
    }
    if ((manager.variables || []).length !== variables.length)
        return {ok: false, error: "全局变量写入数量不匹配"}
    if (!manager.saveToFile(fileConfig.scriptDir() + "/GlobalVars.json"))
        return {ok: false, error: "全局变量保存失败"}
    return {ok: true, error: ""}
}

function applyCameras(page, items) {
    const cameraManager = page.cameraManager
    if (!cameraManager)
        return {ok: false, error: "相机管理器不可用"}
    const existing = cameraManager.cameraNames()
    for (var i = 0; i < existing.length; ++i)
        cameraManager.removeCamera(existing[i])

    const cameras = isArrayLike(items) ? items : []
    for (var j = 0; j < cameras.length; ++j) {
        const item = cameras[j] || {}
        const name = String(item.name || "").trim()
        const providerId = String(item.providerId || "").trim()
        if (name === "" || providerId === "") {
            return {ok: false, error: "相机配置缺少名称或插件类型"}
        }
        const camera = cameraManager.createCamera(
                    name, providerId, item.deviceId || "",
                    item.parameters || {})
        if (!camera) {
            return {
                ok: false,
                error: "相机 " + name + " 创建失败："
                       + String(cameraManager.lastError || providerId)
            }
        }
        if (item.autoConnect === true)
            cameraManager.connectCamera(name)
    }
    if ((cameraManager.cameraNames() || []).length !== cameras.length)
        return {ok: false, error: "相机实际创建数量与配方不一致"}
    return {ok: true, error: ""}
}

function applyAlgorithms(page, items) {
    const algorithmManager = page.algorithmManager
    if (!algorithmManager)
        return {ok: false, error: "算法管理器不可用"}
    while (algorithmManager.algorithmCount > 0)
        algorithmManager.removeAlgorithmAt(0)
    const algorithms = isArrayLike(items) ? items : []
    for (var i = 0; i < algorithms.length; ++i) {
        const item = algorithms[i] || {}
        const config = item.config || {}
        if (item.threshold !== undefined && config.threshold === undefined)
            config.threshold = Number(item.threshold)
        const name = String(item.name || ("算法" + (i + 1)))
        const type = String(item.type || "").trim()
        if (type === "")
            return {ok: false, error: "算法 " + name + " 缺少类型"}
        const algorithm = algorithmManager.createAlgorithm(name, type, config)
        if (!algorithm) {
            return {
                ok: false,
                error: "算法 " + name + " 创建失败："
                       + String(algorithmManager.lastError || type)
            }
        }
        if (algorithmManager.configureAlgorithm
                && algorithmManager.configureAlgorithm(name, config) === false) {
            return {
                ok: false,
                error: "算法 " + name + " 配置失败："
                       + String(algorithmManager.lastError || "")
            }
        }
    }
    if (algorithmManager.algorithmCount !== algorithms.length)
        return {ok: false, error: "算法实际创建数量与配方不一致"}
    return {ok: true, error: ""}
}

function applyScripts(page, scripts, fileConfig) {
    if (!scripts)
        return {ok: true, error: ""}
    if (!page.scriptPage || !fileConfig
            || typeof fileConfig.scriptDir !== "function") {
        return {ok: false, error: "脚本页面或配置目录不可用"}
    }
    page.scriptPage.setScriptText(scripts.global || "")
    const windows = isArrayLike(scripts.windows) ? scripts.windows : []
    for (var i = 0; i < windows.length; ++i) {
        const item = windows[i] || {}
        const index = Number(item.index)
        if (isNaN(index) || index < 0) {
            return {ok: false, error: "窗口脚本索引无效：" + i}
        }
        const key = "Algo" + index
        const fileName = scriptFileName(item.fileName, "algo" + index)
        if (fileConfig.saveSetting(key, fileName) === false)
            return {ok: false, error: "窗口脚本配置保存失败：" + fileName}
        if (fileConfig.writeFile(fileConfig.scriptDir() + "/" + fileName,
                                 item.source || "") === false)
            return {ok: false, error: "窗口脚本写入失败：" + fileName}
    }
    return {ok: true, error: ""}
}

// 启动时只恢复无法由各自管理器落盘的视图型状态。设备连接、相机、变量、
// 运动与标定仍以各自持久文件为准，避免“打开上次配方”复活用户已删除的配置。
function applyHandshake(page, configuration) {
    if (!page.stationHandshake)
        return {ok: true, error: ""}
    if (typeof page.stationHandshake.configure !== "function") {
        if (!configuration || Object.keys(configuration).length === 0)
            return {ok: true, error: ""}
        return {ok: false, error: "工位握手对象不支持配置"}
    }
    const effectiveConfiguration = configuration
            && Object.keys(configuration).length > 0 ? configuration
                                                    : {outputBindings: {}}
    const result = page.stationHandshake.configure(effectiveConfiguration) || ({})
    return result.ok === false
            ? {ok: false, error: String(result.error || "工位握手配置失败")}
            : {ok: true, error: ""}
}

function applyStartupView(page, configuration, logger) {
    if (!configuration)
        return false
    page.runPage.applyLayoutConfiguration(configuration.layout || {})
    page.scriptManagerInstance.ensureCount(page.runPage.windowCount + 1)
    const handshake = applyHandshake(page, configuration.handshake || {})
    if (!handshake.ok && logger && typeof logger.logError === "function")
        logger.logError("启动时恢复工位握手配置失败：" + handshake.error)
    const result = applyAlgorithms(page, configuration.algorithms || [])
    if (!result.ok && logger && typeof logger.logError === "function")
        logger.logError("启动时恢复算法失败：" + result.error)
    return handshake.ok && result.ok
}

function applyMotion(page, configuration) {
    if (!configuration || !configuration.axes)
        return {ok: true, error: ""}
    if (!page.motionManager
            || !page.motionManager.saveConfiguration(configuration.axes || [],
                                                     configuration.points || [])) {
        return {
            ok: false,
            error: "运动配置恢复失败："
                   + String(page.motionManager
                            ? (page.motionManager.lastError || "") : "管理器不可用")
        }
    }
    return {ok: true, error: ""}
}

function applyStateMachine(page, document, fileConfig) {
    if (!document || !page.stateMachinePage || !fileConfig)
        return {ok: false, error: "状态机页面或配置目录不可用"}
    const path = page.stateMachinePage.machinePath()
    if (!fileConfig.writeFile(path, JSON.stringify(document, null, 2)))
        return {ok: false, error: "状态机文件写入失败"}
    const loaded = page.stateMachinePage.loadMachine()
    if (loaded === false)
        return {ok: false, error: "状态机文件已写入但重新加载失败"}
    return {ok: true, error: ""}
}

function applyConnections(page, items) {
    if (!page.connectionPage
            || typeof page.connectionPage.replaceConnections !== "function")
        return {ok: false, error: "连接页面不可用"}
    if (page.connectionPage.replaceConnections(items || []) === false)
        return {ok: false, error: "连接配置替换失败"}
    const manager = connectionManagerFor(page)
    const expected = isArrayLike(items) ? items : []
    if (manager && isArrayLike(manager.connections)
            && manager.connections.length !== expected.length) {
        return {ok: false, error: "连接实际创建数量与配方不一致"}
    }
    if (manager && typeof manager.connection === "function") {
        for (var i = 0; i < expected.length; ++i) {
            const name = String(expected[i].name || "")
            if (name !== "" && !manager.connection(name))
                return {ok: false, error: "连接创建失败：" + name}
        }
    }
    return {ok: true, error: ""}
}

function applyCalibration(page, configuration) {
    if (!page.calibrationManager || configuration === undefined
            || configuration === null)
        return {ok: true, error: ""}
    if (page.calibrationManager.applyConfiguration(configuration) === false) {
        return {
            ok: false,
            error: "标定配置恢复失败："
                   + String(page.calibrationManager.lastError || "")
        }
    }
    return {ok: true, error: ""}
}

function applyConfigurationSnapshot(page, configuration, fileConfig, logger) {
    try {
        page.executionController.stop()
        page.stateMachineRunner.stop()
        page.runPage.stopAll()
    } catch (error) {
        return {ok: false, stage: "stop", error: "停止当前运行失败：" + String(error)}
    }

    page.runPage.applyLayoutConfiguration(configuration.layout || {})
    // 与 RunPage 的约定一致：窗口引擎 + 1 个全局脚本引擎
    page.scriptManagerInstance.ensureCount(page.runPage.windowCount + 1)

    var result = applyVariables(page, configuration.variables || [], fileConfig,
                                configuration.variableGroups || [])
    if (!result.ok)
        return {ok: false, stage: "variables", error: result.error}

    result = applyConnections(page, configuration.connections || [])
    if (!result.ok)
        return {ok: false, stage: "connections", error: result.error}

    result = applyHandshake(page, configuration.handshake)
    if (!result.ok)
        return {ok: false, stage: "handshake", error: result.error}

    result = applyCameras(page, configuration.cameras || [])
    if (!result.ok)
        return {ok: false, stage: "cameras", error: result.error}

    result = applyCalibration(page, configuration.calibration)
    if (!result.ok)
        return {ok: false, stage: "calibration", error: result.error}

    result = applyAlgorithms(page, configuration.algorithms || [])
    if (!result.ok)
        return {ok: false, stage: "algorithms", error: result.error}

    result = applyScripts(page, configuration.scripts || {}, fileConfig)
    if (!result.ok)
        return {ok: false, stage: "scripts", error: result.error}

    const execution = configuration.execution || {}
    page.executionController.autoResumeOnHoldClear =
            execution.autoResumeOnHoldClear !== false

    result = applyMotion(page, configuration.motion)
    if (!result.ok)
        return {ok: false, stage: "motion", error: result.error}

    result = applyStateMachine(page, configuration.stateMachine, fileConfig)
    if (!result.ok)
        return {ok: false, stage: "stateMachine", error: result.error}

    return {ok: true, stage: "complete", error: ""}
}

function logApplyError(logger, message) {
    if (logger && typeof logger.logError === "function")
        logger.logError(message)
    else if (typeof console !== "undefined" && console.warn)
        console.warn(message)
}

function logApplyStatus(logger, message) {
    if (logger && typeof logger.setStatus === "function")
        logger.setStatus(message)
}

function applyConfigurationDetailed(page, configuration, fileConfig, logger) {
    const validation = validateConfiguration(page, configuration, fileConfig)
    if (!validation.ok) {
        const first = validation.blockers.length > 0
                    ? validation.blockers[0].message : "依赖校验未通过"
        logApplyError(logger, "整机配方应用前检查未通过：" + first)
        return {
            ok: false,
            validation: validation,
            stage: "validation",
            error: first,
            snapshotCaptured: false,
            rolledBack: false,
            rollbackError: ""
        }
    }
    const targetProductionRecord =
            productionRecordFromConfiguration(configuration)
    const appliedConfiguration =
            configurationWithProductionRecord(configuration, targetProductionRecord)

    var snapshot = null
    var snapshotCaptured = false
    try {
        snapshot = captureConfiguration(page, fileConfig)
        snapshotCaptured = true
    } catch (error) {
        logApplyError(logger, "整机配方应用前采集回滚快照失败：" + String(error))
        return {
            ok: false,
            validation: validation,
            stage: "snapshot",
            error: "无法采集当前配置快照：" + String(error),
            snapshotCaptured: false,
            rolledBack: false,
            rollbackError: ""
        }
    }

    const applied = applyConfigurationSnapshot(page, appliedConfiguration,
                                              fileConfig, logger)
    if (applied.ok) {
        activeProductionRecord = targetProductionRecord
        logApplyStatus(logger, "整机配方已应用")
        return {
            ok: true,
            validation: validation,
            stage: "complete",
            error: "",
            productionRecord: targetProductionRecord,
            snapshotCaptured: true,
            rolledBack: false,
            rollbackError: ""
        }
    }
    logApplyError(logger, "整机配方应用失败（" + applied.stage + "）：" + applied.error)

    const rollback = applyConfigurationSnapshot(page, snapshot, fileConfig, logger)
    if (rollback.ok) {
        logApplyError(logger, "已自动回滚到应用前的配置")
        return {
            ok: false,
            validation: validation,
            stage: applied.stage,
            error: applied.error,
            productionRecord: targetProductionRecord,
            snapshotCaptured: snapshotCaptured,
            rolledBack: true,
            rollbackError: ""
        }
    }
    logApplyError(logger, "自动回滚失败（" + rollback.stage + "）："
                  + rollback.error)
    return {
        ok: false,
        validation: validation,
        stage: applied.stage,
        error: applied.error,
        productionRecord: targetProductionRecord,
        snapshotCaptured: snapshotCaptured,
        rolledBack: false,
        rollbackError: rollback.error
    }
}

function applyConfiguration(page, configuration, fileConfig, logger) {
    return applyConfigurationDetailed(page, configuration, fileConfig, logger).ok
}
