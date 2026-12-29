.pragma library

var SETTING_KEY = "production.queryFilterPresets"
var MAX_NAME_LENGTH = 80
var MAX_PRESETS_PER_DATASET = 2000
var MAX_CRITERIA_CHARACTERS = 64 * 1024
var MAX_CRITERIA_KEYS = 128
var MAX_CRITERIA_VALUES = 512
var MAX_CRITERIA_DEPTH = 8

var TRANSIENT_KEYS = [
    "page", "currentpage", "selectedrowindex", "selectedrow", "selection",
    "includesensitive"
]

var UNSAFE_KEYS = ["__proto__", "constructor", "prototype"]

function hasOwn(object, key) {
    return object !== null && object !== undefined
            && Object.prototype.hasOwnProperty.call(object, key)
}

function ownValue(object, key) {
    return hasOwn(object, key) ? object[key] : undefined
}

function isArrayLike(value) {
    if (Array.isArray(value))
        return true
    if (value === null || value === undefined || typeof value !== "object"
            || hasOwn(value, "length"))
        return false
    const length = value.length
    if (typeof length !== "number" || !isFinite(length)
            || Math.floor(length) !== length || length < 0)
        return false
    const prototype = Object.getPrototypeOf(value)
    return prototype !== null && prototype !== undefined
            && hasOwn(prototype, "length")
}

function isRecord(value) {
    return value !== null && value !== undefined
            && typeof value === "object" && !isArrayLike(value)
}

function normalizedKey(value) {
    const text = String(value === undefined || value === null ? "" : value).trim()
    if (text === "" || text.length > 128)
        return ""
    const lower = text.toLowerCase()
    if (UNSAFE_KEYS.indexOf(lower) >= 0 || TRANSIENT_KEYS.indexOf(lower) >= 0)
        return ""
    return text
}

function normalizeValue(value, depth, budget) {
    if (budget.exceeded === true || depth > MAX_CRITERIA_DEPTH) {
        budget.exceeded = true
        return undefined
    }
    budget.values += 1
    if (budget.values > MAX_CRITERIA_VALUES) {
        budget.exceeded = true
        return undefined
    }
    if (value === null)
        return null
    const type = typeof value
    if (type === "string") {
        const text = value.trim()
        return text === "" ? undefined : text
    }
    if (type === "number")
        return isFinite(value) ? value : undefined
    if (type === "boolean")
        return value
    if (isArrayLike(value)) {
        if (value.length > MAX_CRITERIA_VALUES - budget.values) {
            budget.exceeded = true
            return undefined
        }
        const result = []
        for (var i = 0; i < value.length; ++i) {
            const item = normalizeValue(value[i], depth + 1, budget)
            if (item !== undefined)
                result.push(item)
        }
        return result.length > 0 ? result : undefined
    }
    if (isRecord(value)) {
        const result = {}
        const keys = Object.keys(value).sort()
        for (var k = 0; k < keys.length; ++k) {
            const key = normalizedKey(keys[k])
            if (key === "")
                continue
            budget.keys += 1
            if (budget.keys > MAX_CRITERIA_KEYS) {
                budget.exceeded = true
                return undefined
            }
            const item = normalizeValue(value[keys[k]], depth + 1, budget)
            if (item !== undefined)
                result[key] = item
        }
        return Object.keys(result).length > 0 ? result : undefined
    }
    return undefined
}

function sanitizeCriteria(value) {
    if (!isRecord(value)) {
        return {
            ok: false,
            errorCode: "criteria",
            criteria: {}
        }
    }
    const budget = { keys: 0, values: 0, exceeded: false }
    const criteria = normalizeValue(value, 0, budget)
    if (budget.exceeded === true) {
        return {
            ok: false,
            errorCode: "criteriaTooLarge",
            criteria: {}
        }
    }
    if (!isRecord(criteria) || Object.keys(criteria).length === 0) {
        return {
            ok: false,
            errorCode: "criteria",
            criteria: {}
        }
    }
    if (JSON.stringify(criteria).length > MAX_CRITERIA_CHARACTERS) {
        return {
            ok: false,
            errorCode: "criteriaTooLarge",
            criteria: {}
        }
    }
    return {
        ok: true,
        errorCode: "",
        criteria: criteria
    }
}

function normalizeCriteria(value) {
    const sanitized = sanitizeCriteria(value)
    return sanitized.ok ? sanitized.criteria : {}
}

function cloneStore(value) {
    const result = {}
    if (!isRecord(value))
        return result
    const datasets = Object.keys(value).sort()
    for (var d = 0; d < datasets.length; ++d) {
        const dataset = normalizedKey(datasets[d])
        if (dataset === "" || !isArrayLike(value[datasets[d]]))
            continue
        const rows = []
        const names = ({})
        const source = value[datasets[d]]
        const limit = Math.min(source.length, MAX_PRESETS_PER_DATASET)
        for (var i = 0; i < limit; ++i) {
            const item = isRecord(source[i]) ? source[i] : ({})
            const name = String(item.name === undefined || item.name === null
                                ? "" : item.name).trim()
            const normalizedName = name.toLowerCase()
            const nameKey = "name:" + normalizedName
            const sanitized = sanitizeCriteria(item.criteria)
            if (name === "" || name.length > MAX_NAME_LENGTH
                    || normalizedName === "" || names[nameKey] === true
                    || !sanitized.ok)
                continue
            names[nameKey] = true
            rows.push({ name: name, criteria: sanitized.criteria })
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
    const datasetKey = normalizedKey(dataset)
    if (datasetKey === "" || !isRecord(store)
            || !isArrayLike(ownValue(store, datasetKey)))
        return []
    const wrapper = {}
    wrapper[datasetKey] = ownValue(store, datasetKey)
    return cloneStore(wrapper)[datasetKey] || []
}

function choicesFor(store, dataset, placeholderLabel) {
    const choices = [{
        name: String(placeholderLabel || ""),
        builtin: true,
        placeholder: true,
        criteria: {}
    }]
    const presets = datasetPresets(store, dataset)
    for (var i = 0; i < presets.length; ++i) {
        choices.push({
            name: presets[i].name,
            builtin: false,
            placeholder: false,
            criteria: presets[i].criteria
        })
    }
    return choices
}

function presetAt(store, dataset, index) {
    const presets = datasetPresets(store, dataset)
    const position = Number(index)
    if (!isFinite(position) || Math.floor(position) !== position
            || position < 0 || position >= presets.length)
        return null
    return presets[position]
}

function savePreset(store, dataset, name, criteria, selectedName) {
    const datasetKey = normalizedKey(dataset)
    const trimmedName = String(name === undefined || name === null ? "" : name).trim()
    const sanitized = sanitizeCriteria(criteria)
    if (datasetKey === "") {
        return {
            ok: false,
            errorCode: "dataset",
            store: cloneStore(store),
            index: -1
        }
    }
    if (trimmedName === "") {
        return {
            ok: false,
            errorCode: "name",
            store: cloneStore(store),
            index: -1
        }
    }
    if (trimmedName.length > MAX_NAME_LENGTH) {
        return {
            ok: false,
            errorCode: "nameLength",
            store: cloneStore(store),
            index: -1
        }
    }
    if (!sanitized.ok) {
        return {
            ok: false,
            errorCode: sanitized.errorCode,
            store: cloneStore(store),
            index: -1
        }
    }

    const nextStore = cloneStore(store)
    const existingRows = ownValue(nextStore, datasetKey)
    const rows = isArrayLike(existingRows) ? existingRows.slice() : []
    const lowerName = trimmedName.toLowerCase()
    const selectedLower = String(selectedName === undefined || selectedName === null
                                 ? "" : selectedName).trim().toLowerCase()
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
    if (duplicateIndex < 0 && rows.length >= MAX_PRESETS_PER_DATASET) {
        return {
            ok: false,
            errorCode: "tooMany",
            store: cloneStore(store),
            index: -1
        }
    }
    var index = duplicateIndex
    const row = {
        name: trimmedName,
        criteria: sanitized.criteria
    }
    if (duplicateIndex >= 0) {
        rows[duplicateIndex] = row
    } else {
        rows.push(row)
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
    const datasetKey = normalizedKey(dataset)
    const lowerName = String(name === undefined || name === null
                             ? "" : name).trim().toLowerCase()
    const nextStore = cloneStore(store)
    if (datasetKey === "" || lowerName === "") {
        return {
            ok: false,
            errorCode: "missing",
            store: nextStore
        }
    }
    const existingRows = ownValue(nextStore, datasetKey)
    const rows = isArrayLike(existingRows) ? existingRows.slice() : []
    var found = -1
    for (var i = 0; i < rows.length; ++i) {
        if (String(rows[i].name || "").toLowerCase() === lowerName) {
            found = i
            break
        }
    }
    if (found < 0) {
        return {
            ok: false,
            errorCode: "missing",
            store: cloneStore(store)
        }
    }
    rows.splice(found, 1)
    if (rows.length === 0)
        delete nextStore[datasetKey]
    else
        nextStore[datasetKey] = rows
    return {
        ok: true,
        errorCode: "",
        store: nextStore
    }
}

function storeStats(store) {
    const normalized = cloneStore(store)
    const datasets = Object.keys(normalized)
    var presets = 0
    for (var i = 0; i < datasets.length; ++i)
        presets += normalized[datasets[i]].length
    return { datasets: datasets.length, presets: presets }
}
