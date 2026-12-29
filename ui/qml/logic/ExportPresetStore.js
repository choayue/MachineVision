.pragma library

var SETTING_KEY = "production.exportColumnPresets"
var MAX_NAME_LENGTH = 80
var EXPORT_FORMAT = "MachineVisionExportPresets"
var EXPORT_SCHEMA_VERSION = 1
var MAX_IMPORT_CHARACTERS = 2 * 1024 * 1024
var MAX_IMPORT_PRESETS = 2000

function isArrayLike(value) {
    return Array.isArray(value)
            || (value !== null && value !== undefined
                && typeof value === "object"
                && typeof value.length === "number")
}

function normalizeColumnList(value) {
    const result = []
    const seen = ({})
    const source = isArrayLike(value) ? value : []
    for (var i = 0; i < source.length; ++i) {
        const column = String(source[i] === undefined || source[i] === null
                              ? "" : source[i]).trim()
        if (column === "" || seen[column])
            continue
        seen[column] = true
        result.push(column)
    }
    return result
}

function cloneStore(value) {
    const result = {}
    if (!value || typeof value !== "object" || isArrayLike(value))
        return result
    const datasets = Object.keys(value)
    for (var d = 0; d < datasets.length; ++d) {
        const dataset = String(datasets[d] || "").trim()
        if (dataset === "" || !isArrayLike(value[datasets[d]]))
            continue
        const rows = []
        const names = ({})
        const source = value[datasets[d]]
        for (var i = 0; i < source.length; ++i) {
            const item = source[i] || ({})
            const name = String(item.name === undefined || item.name === null
                                ? "" : item.name).trim()
            const columns = normalizeColumnList(item.columns)
            const normalizedName = name.toLowerCase()
            if (name === "" || name.length > MAX_NAME_LENGTH
                    || normalizedName === "" || names[normalizedName]
                    || columns.length === 0)
                continue
            names[normalizedName] = true
            rows.push({ name: name, columns: columns })
        }
        if (rows.length > 0)
            result[dataset] = rows
    }
    return result
}

function parseStore(raw) {
    if (String(raw || "").trim() === "")
        return ({})
    try {
        return cloneStore(JSON.parse(String(raw)))
    } catch (error) {
        return ({})
    }
}

function serializeStore(store) {
    return JSON.stringify(cloneStore(store))
}

function datasetPresets(store, dataset) {
    const normalized = String(dataset || "").trim()
    if (normalized === "" || !store || typeof store !== "object"
            || !isArrayLike(store[normalized]))
        return []
    const wrapper = ({})
    wrapper[normalized] = store[normalized]
    return cloneStore(wrapper)[normalized] || []
}

function choicesFor(store, dataset, availableColumns, allColumnsLabel) {
    const choices = [{
        name: String(allColumnsLabel || ""),
        builtin: true,
        columns: normalizeColumnList(availableColumns)
    }]
    const presets = datasetPresets(store, dataset)
    for (var i = 0; i < presets.length; ++i) {
        choices.push({
            name: presets[i].name,
            builtin: false,
            columns: presets[i].columns.slice()
        })
    }
    return choices
}

function applyPresetColumns(presetColumns, availableColumns) {
    const available = normalizeColumnList(availableColumns)
    const availableSet = ({})
    for (var a = 0; a < available.length; ++a)
        availableSet[available[a]] = true
    const desired = normalizeColumnList(presetColumns)
    const columns = []
    for (var i = 0; i < desired.length; ++i) {
        if (availableSet[desired[i]])
            columns.push(desired[i])
    }
    return {
        columns: columns,
        ignoredCount: desired.length - columns.length
    }
}

function savePreset(store, dataset, name, columns, selectedName) {
    const datasetKey = String(dataset || "").trim()
    const trimmedName = String(name || "").trim()
    const normalizedColumns = normalizeColumnList(columns)
    if (datasetKey === "")
        return { ok: false, errorCode: "dataset", store: cloneStore(store), index: -1 }
    if (trimmedName === "")
        return { ok: false, errorCode: "name", store: cloneStore(store), index: -1 }
    if (trimmedName.length > MAX_NAME_LENGTH)
        return { ok: false, errorCode: "nameLength", store: cloneStore(store), index: -1 }
    if (normalizedColumns.length === 0)
        return { ok: false, errorCode: "columns", store: cloneStore(store), index: -1 }

    const nextStore = cloneStore(store)
    const rows = nextStore[datasetKey] ? nextStore[datasetKey].slice() : []
    const lowerName = trimmedName.toLowerCase()
    const selectedLower = String(selectedName || "").trim().toLowerCase()
    var duplicateIndex = -1
    for (var i = 0; i < rows.length; ++i) {
        if (String(rows[i].name || "").toLowerCase() === lowerName) {
            duplicateIndex = i
            break
        }
    }
    if (duplicateIndex >= 0 && selectedLower !== lowerName) {
        return {
            ok: false,
            errorCode: "duplicate",
            store: cloneStore(store),
            index: -1
        }
    }
    var index = duplicateIndex
    if (duplicateIndex >= 0) {
        rows[duplicateIndex] = { name: trimmedName, columns: normalizedColumns }
    } else {
        rows.push({ name: trimmedName, columns: normalizedColumns })
        index = rows.length - 1
    }
    nextStore[datasetKey] = rows
    return {
        ok: true,
        errorCode: "",
        store: nextStore,
        index: index + 1
    }
}

function deletePreset(store, dataset, name) {
    const datasetKey = String(dataset || "").trim()
    const lowerName = String(name || "").trim().toLowerCase()
    const nextStore = cloneStore(store)
    const rows = nextStore[datasetKey] ? nextStore[datasetKey].slice() : []
    var found = -1
    for (var i = 0; i < rows.length; ++i) {
        if (String(rows[i].name || "").toLowerCase() === lowerName) {
            found = i
            break
        }
    }
    if (found < 0)
        return { ok: false, errorCode: "missing", store: cloneStore(store) }
    rows.splice(found, 1)
    if (rows.length === 0)
        delete nextStore[datasetKey]
    else
        nextStore[datasetKey] = rows
    return { ok: true, errorCode: "", store: nextStore }
}

function storeStats(store) {
    const normalized = cloneStore(store)
    const datasets = Object.keys(normalized)
    var presets = 0
    for (var i = 0; i < datasets.length; ++i)
        presets += normalized[datasets[i]].length
    return { datasets: datasets.length, presets: presets }
}

function buildExportObject(store, exportedAt) {
    const normalized = cloneStore(store)
    const datasets = {}
    const keys = Object.keys(normalized).sort()
    for (var i = 0; i < keys.length; ++i)
        datasets[keys[i]] = normalized[keys[i]]
    return {
        format: EXPORT_FORMAT,
        schemaVersion: EXPORT_SCHEMA_VERSION,
        exportedAt: String(exportedAt || ""),
        datasets: datasets
    }
}

function serializeExport(store, exportedAt) {
    return JSON.stringify(buildExportObject(store, exportedAt), null, 2)
}

function parseImport(raw) {
    const text = String(raw === undefined || raw === null ? "" : raw)
    function failure(errorCode) {
        return { ok: false, errorCode: errorCode, store: {},
                 datasets: 0, presets: 0, skipped: 0 }
    }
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
    if (!parsed || typeof parsed !== "object" || isArrayLike(parsed))
        return failure("invalidFormat")
    var source = parsed
    if (parsed.format !== undefined || parsed.schemaVersion !== undefined) {
        if (String(parsed.format || "") !== EXPORT_FORMAT
                || !parsed.datasets || typeof parsed.datasets !== "object"
                || isArrayLike(parsed.datasets))
            return failure("invalidFormat")
        const version = Number(parsed.schemaVersion)
        if (!isFinite(version) || Math.floor(version) !== version || version < 1)
            return failure("invalidFormat")
        if (version > EXPORT_SCHEMA_VERSION)
            return failure("unsupportedVersion")
        source = parsed.datasets
    }
    var rawPresets = 0
    const sourceKeys = Object.keys(source)
    for (var i = 0; i < sourceKeys.length; ++i) {
        const list = source[sourceKeys[i]]
        if (isArrayLike(list))
            rawPresets += list.length
    }
    if (rawPresets === 0)
        return failure("noPresets")
    if (rawPresets > MAX_IMPORT_PRESETS)
        return failure("tooMany")
    const store = cloneStore(source)
    const stats = storeStats(store)
    if (stats.presets === 0)
        return failure("noPresets")
    return {
        ok: true,
        errorCode: "",
        store: store,
        datasets: stats.datasets,
        presets: stats.presets,
        skipped: Math.max(0, rawPresets - stats.presets)
    }
}

function nextAvailableName(rows, baseName) {
    const base = String(baseName || "").trim()
    var attempt = 2
    while (attempt < 10000) {
        const suffix = " (" + String(attempt) + ")"
        const limit = Math.max(1, MAX_NAME_LENGTH - suffix.length)
        const candidate = base.substring(0, limit) + suffix
        var found = false
        for (var i = 0; i < rows.length; ++i) {
            if (String(rows[i].name || "").toLowerCase() === candidate.toLowerCase()) {
                found = true
                break
            }
        }
        if (!found)
            return candidate
        attempt += 1
    }
    return base.substring(0, MAX_NAME_LENGTH)
}

function mergeStore(current, incoming) {
    const nextStore = cloneStore(current)
    const sourceStore = cloneStore(incoming)
    const datasetKeys = Object.keys(sourceStore)
    var added = 0
    var renamed = 0
    var skipped = 0
    for (var d = 0; d < datasetKeys.length; ++d) {
        const datasetKey = datasetKeys[d]
        const rows = nextStore[datasetKey] ? nextStore[datasetKey].slice() : []
        const incomingRows = sourceStore[datasetKey]
        for (var i = 0; i < incomingRows.length; ++i) {
            const preset = incomingRows[i]
            var existingIndex = -1
            for (var j = 0; j < rows.length; ++j) {
                if (rows[j].name.toLowerCase() === preset.name.toLowerCase()) {
                    existingIndex = j
                    break
                }
            }
            if (existingIndex < 0) {
                rows.push({ name: preset.name, columns: preset.columns.slice() })
                added += 1
                continue
            }
            if (rows[existingIndex].columns.join("\u0000")
                    === preset.columns.join("\u0000")) {
                skipped += 1
                continue
            }
            rows.push({
                name: nextAvailableName(rows, preset.name),
                columns: preset.columns.slice()
            })
            added += 1
            renamed += 1
        }
        if (rows.length > 0)
            nextStore[datasetKey] = rows
    }
    return { store: nextStore, added: added, renamed: renamed, skipped: skipped }
}
