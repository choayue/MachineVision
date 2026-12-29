.pragma library

var EXPORT_FORMAT = "MachineVisionRecordTemplates"
var EXPORT_SCHEMA_VERSION = 1
var MAX_IMPORT_CHARACTERS = 4 * 1024 * 1024
var MAX_IMPORT_VERSIONS = 1000
var MAX_ID_LENGTH = 128
var MAX_NAME_LENGTH = 200
var ID_PATTERN = /^[A-Za-z0-9][A-Za-z0-9_.-]*$/

function isArrayLike(value) {
    return Array.isArray(value)
            || (value !== null && value !== undefined
                && typeof value === "object"
                && typeof value.length === "number")
}

function cloneJson(value) {
    return JSON.parse(JSON.stringify(value))
}

function canonicalJson(value) {
    if (value === null || value === undefined)
        return "null"
    if (typeof value !== "object")
        return JSON.stringify(value)
    if (isArrayLike(value)) {
        const items = []
        for (var i = 0; i < value.length; ++i)
            items.push(canonicalJson(value[i]))
        return "[" + items.join(",") + "]"
    }
    const keys = Object.keys(value).sort()
    const fields = []
    for (var k = 0; k < keys.length; ++k) {
        if (value[keys[k]] === undefined)
            continue
        fields.push(JSON.stringify(keys[k]) + ":" + canonicalJson(value[keys[k]]))
    }
    return "{" + fields.join(",") + "}"
}

function validTemplateId(value) {
    const id = String(value === undefined || value === null ? "" : value).trim()
    return id !== "" && id.length <= MAX_ID_LENGTH && ID_PATTERN.test(id)
}

function validSchema(value) {
    return value !== null && typeof value === "object" && !isArrayLike(value)
            && isArrayLike(value.fields) && value.fields.length <= 10000
}

function reservedTemplateId(value) {
    return String(value || "").trim().toLowerCase().indexOf("default.") === 0
}

function normalizedVersion(raw, withChecksum) {
    if (!raw || typeof raw !== "object" || isArrayLike(raw))
        return null
    const version = Number(raw.version !== undefined
                           ? raw.version : raw.templateVersion)
    const name = String(raw.name === undefined || raw.name === null
                       ? "" : raw.name).trim()
    if (!isFinite(version) || Math.floor(version) !== version || version < 1)
        return null
    if (name === "" || name.length > MAX_NAME_LENGTH || !validSchema(raw.schema))
        return null
    const result = {
        version: version,
        name: name,
        schema: cloneJson(raw.schema)
    }
    if (withChecksum === true) {
        const checksum = String(raw.checksum === undefined || raw.checksum === null
                                ? "" : raw.checksum).trim().toLowerCase()
        if (checksum !== "")
            result.checksum = checksum
    }
    return result
}

function groupRows(rows) {
    const groups = []
    const source = isArrayLike(rows) ? rows : []
    for (var i = 0; i < source.length; ++i) {
        const raw = source[i] || ({})
        const templateId = String(raw.templateId !== undefined
                                  ? raw.templateId
                                  : (raw.template_id || "")).trim()
        if (!validTemplateId(templateId))
            continue
        const builtIn = raw.builtIn === true
                || raw.built_in === true || Number(raw.built_in) === 1
        const version = normalizedVersion(raw, true)
        if (!version)
            continue
        var group = null
        for (var g = 0; g < groups.length; ++g) {
            if (groups[g].templateId === templateId) {
                group = groups[g]
                break
            }
        }
        if (!group) {
            group = { templateId: templateId, builtIn: builtIn, versions: [] }
            groups.push(group)
        } else if (builtIn) {
            group.builtIn = true
        }
        var duplicate = false
        for (var v = 0; v < group.versions.length; ++v) {
            if (group.versions[v].version === version.version) {
                duplicate = true
                break
            }
        }
        if (!duplicate)
            group.versions.push(version)
    }
    groups.sort(function(left, right) {
        return left.templateId.localeCompare(right.templateId)
    })
    for (var index = 0; index < groups.length; ++index) {
        groups[index].versions.sort(function(left, right) {
            return left.version - right.version
        })
    }
    return groups
}

function buildExport(rows, exportedAt) {
    const customGroups = []
    const groups = groupRows(rows)
    for (var i = 0; i < groups.length; ++i) {
        if (!groups[i].builtIn
                && !reservedTemplateId(groups[i].templateId)) {
            customGroups.push({
                templateId: groups[i].templateId,
                versions: groups[i].versions
            })
        }
    }
    return {
        format: EXPORT_FORMAT,
        schemaVersion: EXPORT_SCHEMA_VERSION,
        exportedAt: String(exportedAt || ""),
        templates: customGroups
    }
}

function serializeExport(rows, exportedAt) {
    return JSON.stringify(buildExport(rows, exportedAt), null, 2)
}

function templateStats(rows) {
    const groups = groupRows(rows)
    var customTemplates = 0
    var customVersions = 0
    for (var i = 0; i < groups.length; ++i) {
        if (groups[i].builtIn
                || reservedTemplateId(groups[i].templateId))
            continue
        customTemplates += 1
        customVersions += groups[i].versions.length
    }
    return {
        templates: customTemplates,
        versions: customVersions,
        allTemplates: groups.length
    }
}

function parseImport(raw) {
    function failure(errorCode) {
        return { ok: false, errorCode: errorCode, templates: [],
                 templateCount: 0, versionCount: 0 }
    }
    const text = String(raw === undefined || raw === null ? "" : raw)
    if (text.trim() === "")
        return failure("emptyFile")
    if (text.length > MAX_IMPORT_CHARACTERS)
        return failure("tooLarge")
    var parsed
    try {
        parsed = JSON.parse(text)
    } catch (error) {
        return failure("invalidJson")
    }
    if (!parsed || typeof parsed !== "object" || isArrayLike(parsed)
            || String(parsed.format || "") !== EXPORT_FORMAT
            || !isArrayLike(parsed.templates))
        return failure("invalidFormat")
    const version = Number(parsed.schemaVersion)
    if (!isFinite(version) || Math.floor(version) !== version || version < 1)
        return failure("invalidFormat")
    if (version > EXPORT_SCHEMA_VERSION)
        return failure("unsupportedVersion")
    if (parsed.templates.length === 0)
        return failure("noTemplates")

    const templates = []
    const seenIds = ({})
    var totalVersions = 0
    for (var i = 0; i < parsed.templates.length; ++i) {
        const rawGroup = parsed.templates[i]
        if (!rawGroup || typeof rawGroup !== "object"
                || isArrayLike(rawGroup)
                || !validTemplateId(rawGroup.templateId)
                || !isArrayLike(rawGroup.versions)
                || rawGroup.versions.length === 0)
            return failure("invalidTemplate")
        const templateId = String(rawGroup.templateId).trim()
        if (reservedTemplateId(templateId))
            return failure("reservedTemplate")
        const lowerId = templateId.toLowerCase()
        if (seenIds["id:" + lowerId])
            return failure("duplicateTemplate")
        seenIds["id:" + lowerId] = true
        const versions = []
        const seenVersions = ({})
        for (var v = 0; v < rawGroup.versions.length; ++v) {
            const normalized = normalizedVersion(rawGroup.versions[v], true)
            if (!normalized)
                return failure("invalidTemplateVersion")
            if (seenVersions["v:" + String(normalized.version)])
                return failure("duplicateTemplateVersion")
            seenVersions["v:" + String(normalized.version)] = true
            versions.push(normalized)
            totalVersions += 1
            if (totalVersions > MAX_IMPORT_VERSIONS)
                return failure("tooMany")
        }
        versions.sort(function(left, right) {
            return left.version - right.version
        })
        templates.push({ templateId: templateId, versions: versions })
    }
    return {
        ok: true,
        errorCode: "",
        templates: templates,
        templateCount: templates.length,
        versionCount: totalVersions
    }
}

function versionsEquivalent(left, right) {
    return canonicalJson(left.schema) === canonicalJson(right.schema)
}

function groupFullyExists(incoming, existing) {
    if (!existing)
        return false
    for (var i = 0; i < incoming.versions.length; ++i) {
        const source = incoming.versions[i]
        var matched = false
        for (var j = 0; j < existing.versions.length; ++j) {
            const target = existing.versions[j]
            if (target.version === source.version
                    && versionsEquivalent(source, target)) {
                matched = true
                break
            }
        }
        if (!matched)
            return false
    }
    return true
}

function nextAvailableTemplateId(usedIds, baseId) {
    const used = ({})
    for (var i = 0; i < usedIds.length; ++i)
        used["id:" + String(usedIds[i]).toLowerCase()] = true
    var attempt = 1
    while (attempt < 10000) {
        const suffix = attempt === 1
                ? ".imported" : ".imported" + String(attempt)
        const baseLength = Math.max(1, MAX_ID_LENGTH - suffix.length)
        const candidate = String(baseId).substring(0, baseLength) + suffix
        if (!used["id:" + candidate.toLowerCase()])
            return candidate
        attempt += 1
    }
    return String(baseId).substring(0, MAX_ID_LENGTH)
}

function planImport(existingRows, incomingTemplates) {
    const existingGroups = groupRows(existingRows)
    const usedIds = []
    for (var e = 0; e < existingGroups.length; ++e) {
        usedIds.push(existingGroups[e].templateId)
    }
    const incoming = isArrayLike(incomingTemplates) ? incomingTemplates : []
    const queue = []
    var newTemplates = 0
    var renamedTemplates = 0
    var skippedTemplates = 0
    for (var i = 0; i < incoming.length; ++i) {
        const group = incoming[i]
        var existing = null
        for (var j = 0; j < existingGroups.length; ++j) {
            if (existingGroups[j].templateId.toLowerCase()
                    === group.templateId.toLowerCase()) {
                existing = existingGroups[j]
                break
            }
        }
        var targetId = group.templateId
        var status = "new"
        if (existing && groupFullyExists(group, existing)) {
            skippedTemplates += 1
            continue
        }
        if (existing) {
            targetId = nextAvailableTemplateId(usedIds, group.templateId)
            usedIds.push(targetId)
            renamedTemplates += 1
            status = "renamed"
        } else {
            usedIds.push(targetId)
            newTemplates += 1
        }
        for (var v = 0; v < group.versions.length; ++v) {
            const version = group.versions[v]
            queue.push({
                sourceTemplateId: group.templateId,
                templateId: targetId,
                version: version.version,
                name: version.name,
                schema: cloneJson(version.schema),
                status: status
            })
        }
    }
    return {
        queue: queue,
        versionCount: queue.length,
        newTemplates: newTemplates,
        renamedTemplates: renamedTemplates,
        skippedTemplates: skippedTemplates
    }
}
