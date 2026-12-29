.pragma library

// Pure helpers for schema-driven camera parameter forms. No parameter key,
// provider name, numeric range, or option list is hardcoded here.

function isArrayLike(value) {
    if (Array.isArray(value))
        return true
    if (value === null || value === undefined || typeof value !== "object"
            || Object.prototype.hasOwnProperty.call(value, "length"))
        return false
    var length = value.length
    if (typeof length !== "number" || !isFinite(length)
            || Math.floor(length) !== length || length < 0)
        return false
    var prototype = Object.getPrototypeOf(value)
    return prototype !== null && prototype !== undefined
            && Object.prototype.hasOwnProperty.call(prototype, "length")
}

function numberValue(text, fallback) {
    var value = Number(text)
    return isNaN(value) ? fallback : value
}

function formatValue(value, fallback) {
    var number = Number(value)
    return isNaN(number) ? String(fallback) : String(number)
}

function positiveValue(value, fallback) {
    var number = Number(value)
    return isNaN(number) || number <= 0 ? fallback : number
}

function formatDisplayValue(field, value, fallback) {
    if (value === undefined || value === null || value === "")
        return fallback === undefined || fallback === null ? "" : String(fallback)
    if (field && (field.type === "number" || field.type === "integer")) {
        var number = Number(value)
        if (isFinite(number))
            return String(number)
    }
    if (typeof value === "boolean")
        return value ? "true" : "false"
    if (typeof value === "object")
        return JSON.stringify(value)
    return String(value)
}

function parseFieldText(field, text) {
    if (field && field.type === "string")
        return String(text === undefined || text === null ? "" : text)
    var raw = String(text === undefined || text === null ? "" : text).trim()
    if (raw === "")
        return null
    if (field && (field.type === "number" || field.type === "integer")) {
        var number = Number(raw)
        return isFinite(number) ? number : raw
    }
    return raw
}

function stepValue(field, currentValue, direction) {
    var current = Number(currentValue)
    if (!isFinite(current)) {
        current = Number(field && field.default !== undefined ? field.default : 0)
        if (!isFinite(current))
            current = 0
    }
    var step = Number(field && field.step !== undefined ? field.step : 1)
    if (!isFinite(step) || step <= 0)
        step = 1
    var next = current + direction * step
    if (field && field.minimum !== undefined)
        next = Math.max(Number(field.minimum), next)
    if (field && field.maximum !== undefined)
        next = Math.min(Number(field.maximum), next)
    if (field && field.type === "integer")
        return Math.round(next)
    var decimals = field && field.decimals !== undefined
        ? Math.max(0, Math.min(9, Number(field.decimals))) : 3
    var scale = Math.pow(10, decimals)
    return Math.round(next * scale) / scale
}

function optionValueEqual(left, right) {
    return left === right
}

function optionLabel(option, tr) {
    if (!option)
        return ""
    if (option.labelKey)
        return tr(option.labelKey)
    if (option.label !== undefined && option.label !== null
            && String(option.label) !== "")
        return tr(String(option.label))
    return String(option.value)
}

function optionIndex(field, value) {
    var options = field && field.options ? field.options : []
    for (var i = 0; i < options.length; i++) {
        var option = options[i]
        if (optionValueEqual(option ? option.value : undefined, value))
            return i
    }
    return -1
}

function comboOptions(field, currentValue, tr) {
    var options = []
    var declared = field && field.options ? field.options : []
    for (var i = 0; i < declared.length; i++) {
        var item = declared[i] || {}
        options.push({
            value: item.value,
            label: optionLabel(item, tr)
        })
    }
    if (currentValue !== undefined && currentValue !== null
            && optionIndex(field, currentValue) < 0) {
        var display = typeof currentValue === "object"
            ? JSON.stringify(currentValue) : String(currentValue)
        options.push({
            value: currentValue,
            label: tr("当前值（未识别）") + ": " + display,
            unrecognized: true
        })
    }
    return options
}

function fieldLabel(field, tr) {
    if (!field)
        return ""
    if (field.labelKey)
        return tr(field.labelKey)
    if (field.label)
        return tr(field.label)
    return String(field.key || "")
}

function groupLabel(group, tr) {
    if (!group)
        return tr("通用")
    if (group.labelKey)
        return tr(group.labelKey)
    if (group.label)
        return tr(group.label)
    return String(group.id || "")
}

function buildFormRows(schema) {
    var result = []
    if (!schema || !schema.parameters)
        return result
    var groupMap = ({})
    var groups = schema.groups || []
    for (var g = 0; g < groups.length; g++)
        groupMap[groups[g].id] = groups[g]

    var regular = []
    var advanced = []
    for (var i = 0; i < schema.parameters.length; i++) {
        var parameter = schema.parameters[i]
        if (!parameter || !parameter.key)
            continue
        if (parameter.advanced)
            advanced.push(parameter)
        else
            regular.push(parameter)
    }

    function compare(left, right) {
        var leftGroup = groupMap[left.group] || { order: 1000000 }
        var rightGroup = groupMap[right.group] || { order: 1000000 }
        var leftGroupOrder = Number(leftGroup.order || 0)
        var rightGroupOrder = Number(rightGroup.order || 0)
        if (leftGroupOrder !== rightGroupOrder)
            return leftGroupOrder - rightGroupOrder
        var leftOrder = Number(left.order || 0)
        var rightOrder = Number(right.order || 0)
        if (leftOrder !== rightOrder)
            return leftOrder - rightOrder
        return String(left.key).localeCompare(String(right.key))
    }
    regular.sort(compare)
    advanced.sort(compare)

    var lastGroup = null
    for (var r = 0; r < regular.length; r++) {
        var field = regular[r]
        var groupId = field.group || "__general"
        if (groupId !== lastGroup) {
            var group = groupMap[groupId] || {
                id: groupId,
                label: groupId === "__general" ? "" : groupId,
                order: 1000000
            }
            result.push({
                kind: "group",
                rowId: "group:" + groupId,
                groupId: groupId,
                label: group.label || "",
                labelKey: group.labelKey || ""
            })
            lastGroup = groupId
        }
        result.push({
            kind: "field",
            rowId: "field:" + field.key,
            parameter: field,
            advanced: false
        })
    }

    if (advanced.length > 0) {
        result.push({
            kind: "advanced",
            rowId: "advanced",
            count: advanced.length
        })
    }
    return result
}

function advancedRows(schema) {
    var result = []
    if (!schema || !schema.parameters)
        return result
    var advanced = []
    for (var i = 0; i < schema.parameters.length; i++) {
        if (schema.parameters[i] && schema.parameters[i].advanced)
            advanced.push(schema.parameters[i])
    }
    advanced.sort(function(left, right) {
        var leftOrder = Number(left.order || 0)
        var rightOrder = Number(right.order || 0)
        return leftOrder !== rightOrder
            ? leftOrder - rightOrder
            : String(left.key).localeCompare(String(right.key))
    })
    for (var a = 0; a < advanced.length; a++) {
        result.push({
            kind: "field",
            rowId: "field:" + advanced[a].key,
            parameter: advanced[a],
            advanced: true
        })
    }
    return result
}

function validateFieldErrors(schema, values, tr, baseline) {
    var errors = ({})
    if (!schema || !schema.supported || !schema.parameters)
        return errors
    values = values || ({})
    baseline = baseline || ({})

    for (var i = 0; i < schema.parameters.length; i++) {
        var field = schema.parameters[i]
        if (!field || !field.key || field.type === "unsupported"
                || field.readOnly || field.readOnlyReason === "invalidRange")
            continue
        var key = field.key
        var present = Object.prototype.hasOwnProperty.call(values, key)
        if (!present) {
            if (field.required)
                errors[key] = tr("此参数为必填项")
            continue
        }
        var value = values[key]
        if (value === undefined || value === null) {
            if (!field.nullable)
                errors[key] = tr("此参数不能清空")
            continue
        }
        var label = fieldLabel(field, tr)
        var unit = field.unit ? " " + field.unit : ""
        if (field.type === "number" || field.type === "integer") {
            if (typeof value !== "number" || !isFinite(value)) {
                errors[key] = tr("参数不是有效数字") + "：" + label
                continue
            }
            if (field.type === "integer" && Math.floor(value) !== value) {
                errors[key] = label + " " + tr("必须为整数")
                continue
            }
            if (field.minimum !== undefined && value < Number(field.minimum)) {
                errors[key] = label + " " + tr("不能小于") + " "
                    + field.minimum + unit
                continue
            }
            if (field.maximum !== undefined && value > Number(field.maximum)) {
                errors[key] = label + " " + tr("不能大于") + " "
                    + field.maximum + unit
                continue
            }
            if (field.step !== undefined && Number(field.step) > 0) {
                var step = Number(field.step)
                var base = field.minimum !== undefined ? Number(field.minimum) : 0
                var ratio = (value - base) / step
                if (Math.abs(ratio - Math.round(ratio)) > 0.0001)
                    errors[key] = label + " " + tr("必须符合步进") + " "
                        + step + unit
            }
            continue
        }
        if (field.type === "boolean") {
            if (typeof value !== "boolean")
                errors[key] = label + " " + tr("必须为布尔值")
            continue
        }
        if (field.type === "string") {
            if (typeof value !== "string") {
                errors[key] = label + " " + tr("必须为文本")
                continue
            }
            if (field.minLength !== undefined
                    && value.length < Number(field.minLength)) {
                errors[key] = label + " " + tr("文本过短")
                continue
            }
            if (field.maxLength !== undefined
                    && value.length > Number(field.maxLength)) {
                errors[key] = label + " " + tr("文本过长")
                continue
            }
            if (field.pattern) {
                try {
                    if (!(new RegExp(field.pattern)).test(value)) {
                        errors[key] = label + " " + tr("格式不匹配")
                        continue
                    }
                } catch (error) {
                }
            }
            continue
        }
        if (field.type === "enum") {
            if (optionIndex(field, value) < 0
                    && !(Object.prototype.hasOwnProperty.call(baseline, key)
                         && optionValueEqual(baseline[key], value)))
                errors[key] = label + " " + tr("不是支持的枚举值")
        }
    }
    return errors
}

function validateParameters(schema, values, tr, baseline) {
    var fieldErrors = validateFieldErrors(schema, values, tr, baseline)
    var issues = []
    var keys = Object.keys(fieldErrors)
    for (var i = 0; i < keys.length; i++)
        issues.push(fieldErrors[keys[i]])
    return issues
}

function mergePatch(base, patch) {
    var merged = ({})
    base = base || ({})
    patch = patch || ({})
    var baseKeys = Object.keys(base)
    for (var i = 0; i < baseKeys.length; i++)
        merged[baseKeys[i]] = base[baseKeys[i]]
    var patchKeys = Object.keys(patch)
    for (var p = 0; p < patchKeys.length; p++)
        merged[patchKeys[p]] = patch[patchKeys[p]]
    return merged
}

function cloneValue(value) {
    if (isArrayLike(value)) {
        var result = []
        for (var i = 0; i < value.length; ++i)
            result.push(cloneValue(value[i]))
        return result
    }
    if (value && typeof value === "object") {
        var result = ({})
        var keys = Object.keys(value)
        for (var i = 0; i < keys.length; ++i)
            result[keys[i]] = cloneValue(value[keys[i]])
        return result
    }
    return value
}

function canonicalValue(value) {
    if (value === undefined)
        return "u"
    if (value === null)
        return "n"
    if (typeof value === "number")
        return isFinite(value) ? "d:" + String(value) : "d:" + String(value)
    if (typeof value === "boolean")
        return value ? "b:1" : "b:0"
    if (typeof value === "string")
        return "s:" + value
    if (isArrayLike(value)) {
        var items = []
        for (var a = 0; a < value.length; ++a)
            items.push(canonicalValue(value[a]))
        return "[" + items.join(",") + "]"
    }
    if (typeof value === "object") {
        var keys = Object.keys(value).sort()
        var parts = []
        for (var k = 0; k < keys.length; ++k)
            parts.push(JSON.stringify(keys[k]) + ":" + canonicalValue(value[keys[k]]))
        return "{" + parts.join(",") + "}"
    }
    return "x:" + String(value)
}

function valuesEqual(left, right) {
    return canonicalValue(left) === canonicalValue(right)
}

function parameterByKey(schema, key) {
    var parameters = schema && schema.parameters ? schema.parameters : []
    for (var i = 0; i < parameters.length; ++i) {
        if (parameters[i] && parameters[i].key === key)
            return parameters[i]
    }
    return null
}

function fieldDisplayText(field, value) {
    if (value === undefined || value === null)
        return ""
    if (typeof value === "boolean")
        return value ? "true" : "false"
    if (typeof value === "object")
        return JSON.stringify(value)
    return String(value)
}

function supportsNullableNull(field) {
    return !!field && field.nullable === true && field.readOnly !== true
        && (field.type === "string" || field.type === "boolean"
            || field.type === "enum")
}

function nullableFallbackValue(field, baselineValue) {
    if (baselineValue !== undefined && baselineValue !== null)
        return cloneValue(baselineValue)
    if (field && field.default !== undefined && field.default !== null)
        return cloneValue(field.default)
    if (!field)
        return null
    if (field.type === "string")
        return ""
    if (field.type === "boolean")
        return false
    if (field.type === "enum" && field.options && field.options.length > 0)
        return cloneValue(field.options[0].value)
    return null
}

function comboIndex(options, value) {
    options = options || []
    for (var i = 0; i < options.length; ++i) {
        var option = options[i]
        if (option && !option.unrecognized && optionValueEqual(option.value, value))
            return i
    }
    for (var j = 0; j < options.length; ++j) {
        if (options[j] && options[j].unrecognized
                && optionValueEqual(options[j].value, value))
            return j
    }
    return -1
}

function buildFormSections(schema) {
    var rows = buildFormRows(schema)
    var sections = []
    var current = null
    for (var i = 0; i < rows.length; ++i) {
        var row = rows[i]
        if (row.kind === "group") {
            current = {
                groupId: row.groupId,
                label: row.label || "",
                labelKey: row.labelKey || "",
                fields: []
            }
            sections.push(current)
        } else if (row.kind === "field" && current) {
            current.fields.push(row.parameter)
        }
    }
    return sections
}

function advancedParameters(schema) {
    var rows = advancedRows(schema)
    var result = []
    for (var i = 0; i < rows.length; ++i) {
        if (rows[i].parameter)
            result.push(rows[i].parameter)
    }
    return result
}

function inferFieldType(value) {
    if (typeof value === "boolean")
        return "boolean"
    if (typeof value === "number")
        return Math.floor(value) === value ? "integer" : "number"
    if (typeof value === "string")
        return "string"
    return "unsupported"
}

// Fallback only: legacy providers without a schema get a read/write form
// inferred from the raw parameter map. Unknown value types stay read-only.
function inferSchema(values) {
    values = values && typeof values === "object" ? values : ({})
    var keys = Object.keys(values).sort()
    var parameters = []
    for (var i = 0; i < keys.length; ++i) {
        var key = keys[i]
        if (!key || parameters.length >= 128)
            continue
        var type = inferFieldType(values[key])
        var field = {
            key: key,
            type: type,
            label: key,
            labelKey: "",
            description: "",
            unit: "",
            group: "inferred",
            order: parameters.length,
            required: false,
            advanced: false,
            nullable: false,
            readOnly: type === "unsupported",
            default: values[key]
        }
        if (type === "number" || type === "integer")
            field.decimals = type === "integer" ? 0 : 3
        if (type === "unsupported")
            field.readOnlyReason = "unsupportedType"
        parameters.push(field)
    }
    return {
        schemaVersion: 1,
        supported: true,
        id: "camera.inferred",
        revision: 1,
        title: "",
        inferred: true,
        groups: [{
            id: "inferred",
            label: "扩展参数",
            labelKey: "",
            order: 1000,
            collapsedByDefault: false
        }],
        parameters: parameters,
        issues: []
    }
}

function resolveSchema(cameraInfo, values) {
    var schema = cameraInfo ? cameraInfo.parameterSchema : null
    if (schema && typeof schema === "object"
            && isArrayLike(schema.parameters))
        return schema
    return inferSchema(values || {})
}

function schemaTypeCompatible(field, value) {
    if (!field || value === undefined || value === null)
        return false
    switch (field.type) {
    case "number":
        if (typeof value !== "number" || !isFinite(value))
            return false
        if (field.minimum !== undefined && value < Number(field.minimum))
            return false
        if (field.maximum !== undefined && value > Number(field.maximum))
            return false
        if (field.step !== undefined && Number(field.step) > 0) {
            var base = field.minimum !== undefined ? Number(field.minimum) : 0
            var ratio = (value - base) / Number(field.step)
            if (Math.abs(ratio - Math.round(ratio)) > 0.0001)
                return false
        }
        return true
    case "integer":
        return typeof value === "number" && isFinite(value)
                && Math.floor(value) === value
                && schemaTypeCompatible({ type: "number",
                                          minimum: field.minimum,
                                          maximum: field.maximum,
                                          step: field.step }, value)
    case "boolean":
        return typeof value === "boolean"
    case "string":
        if (typeof value !== "string")
            return false
        if (field.minLength !== undefined
                && value.length < Number(field.minLength))
            return false
        if (field.maxLength !== undefined
                && value.length > Number(field.maxLength))
            return false
        if (field.pattern) {
            try {
                if (!(new RegExp(field.pattern)).test(value))
                    return false
            } catch (error) {
                return false
            }
        }
        return true
    case "enum":
        return optionIndex(field, value) >= 0
    default:
        return false
    }
}

function filterCompatible(schema, values) {
    var result = ({})
    if (!schema || !schema.parameters)
        return result
    values = values || ({})
    for (var i = 0; i < schema.parameters.length; ++i) {
        var field = schema.parameters[i]
        if (!field || !field.key || field.readOnly)
            continue
        if (!Object.prototype.hasOwnProperty.call(values, field.key))
            continue
        if ((values[field.key] === undefined || values[field.key] === null)
                && field.nullable === true) {
            result[field.key] = values[field.key]
            continue
        }
        if (schemaTypeCompatible(field, values[field.key]))
            result[field.key] = values[field.key]
    }
    return result
}

function migrateParameters(schema, values) {
    var result = ({})
    if (!schema || !schema.parameters)
        return result
    values = values || ({})
    var compatible = filterCompatible(schema, values)
    var keys = Object.keys(values)
    for (var i = 0; i < keys.length; ++i) {
        var key = keys[i]
        if (parameterByKey(schema, key)) {
            if (Object.prototype.hasOwnProperty.call(compatible, key))
                result[key] = cloneValue(compatible[key])
        } else {
            result[key] = cloneValue(values[key])
        }
    }
    return result
}

function errorSummary(errors, tr, limit) {
    var result = []
    var maxItems = limit === undefined ? 3 : limit
    var keys = Object.keys(errors || {})
    for (var i = 0; i < keys.length && result.length < maxItems; ++i)
        result.push(localizedFieldError(errors[keys[i]], tr))
    return result.join("；")
}

function localizedFieldError(error, tr) {
    if (error === undefined || error === null || error === "")
        return ""
    if (typeof error === "string")
        return error
    var code = error.code || ""
    var unit = error.unit ? " " + error.unit : ""
    switch (code) {
    case "required": return tr("此参数为必填项")
    case "nullable": return tr("此参数不能清空")
    case "minimum": return tr("不能小于") + " " + error.minimum + unit
    case "maximum": return tr("不能大于") + " " + error.maximum + unit
    case "step": return tr("必须符合步进") + " " + error.step + unit
    case "integer": return tr("必须为整数")
    case "type": return tr("参数类型无效")
    case "finite": return tr("参数不是有效数字")
    case "option": return tr("不是支持的枚举值")
    case "readOnly": return tr("此参数为只读")
    case "minLength": return tr("文本过短")
    case "maxLength": return tr("文本过长")
    case "pattern": return tr("格式不匹配")
    default: return error.message ? String(error.message) : tr("参数无效")
    }
}

function normalizedFormat(value) {
    return String(value || "").toLowerCase().replace(/[\s_-]+/g, "")
}

function pixelFormats(capabilities) {
    var declared = capabilities && capabilities.pixelFormats
        ? capabilities.pixelFormats : []
    var result = []
    for (var i = 0; i < declared.length; i++) {
        var item = declared[i]
        if (typeof item === "string") {
            result.push({ display: item, value: item })
            continue
        }
        var display = item && (item.display || item.label || item.value)
        var wire = item && (item.value || item.wire || item.display)
        if (display && wire)
            result.push({ display: String(display), value: String(wire) })
    }
    return result
}

function pixelFormatDisplay(value, capabilities) {
    var format = normalizedFormat(value)
    if (format === "")
        return ""
    var formats = pixelFormats(capabilities)
    for (var i = 0; i < formats.length; i++) {
        if (normalizedFormat(formats[i].value) === format
                || normalizedFormat(formats[i].display) === format) {
            return formats[i].display
        }
    }
    return String(value)
}

function pixelFormatWireValue(value, capabilities) {
    var display = pixelFormatDisplay(value, capabilities)
    var formats = pixelFormats(capabilities)
    for (var i = 0; i < formats.length; i++) {
        if (normalizedFormat(formats[i].display) === normalizedFormat(display))
            return formats[i].value
    }
    return display
}

function pixelFormatOptions(capabilities) {
    var formats = pixelFormats(capabilities)
    var result = []
    for (var i = 0; i < formats.length; i++)
        result.push(formats[i].display)
    return result
}
