.pragma library

function objectMap(value) {
    if (!value || typeof value !== "object" || Array.isArray(value))
        return ({})
    return value
}

function normalizeFields(value) {
    if (!value || typeof value !== "object" || Array.isArray(value))
        return ({})
    const tag = Object.prototype.toString.call(value)
    if (tag === "[object Array]" || tag === "[object V4Sequence]")
        return ({})
    if (tag !== "[object Object]" && tag !== "[object V4ReferenceObject]")
        return ({})
    const result = ({})
    const keys = Object.keys(value)
    for (let index = 0; index < keys.length; ++index) {
        const sourceKey = String(keys[index] || "")
        const key = sourceKey.trim()
        if (key === "" || key === "__proto__")
            continue
        result[key] = value[sourceKey]
    }
    return result
}

function copyInto(target, source) {
    const values = objectMap(source)
    const keys = Object.keys(values)
    for (let index = 0; index < keys.length; ++index) {
        const key = String(keys[index] || "").trim()
        if (key !== "")
            target[key] = values[keys[index]]
    }
    return target
}

function fieldsFromCycle(cycle) {
    const result = ({})
    const source = objectMap(cycle)
    copyInto(result, source.fields)
    copyInto(result, source.dynamicFields)
    return result
}

function fieldsFromVariables(variables) {
    const result = ({})
    const list = variables && variables.length !== undefined ? variables : []
    for (let index = 0; index < list.length; ++index) {
        const variable = objectMap(list[index])
        const name = String(variable.name || "").trim()
        if (!name.startsWith("record."))
            continue
        const fieldName = name.slice("record.".length).trim()
        if (fieldName !== "")
            result[fieldName] = variable.value
    }
    return result
}

function snapshot(cycle, variables) {
    const result = fieldsFromVariables(variables)
    copyInto(result, fieldsFromCycle(cycle))
    return result
}

function merge(base, cycle) {
    const result = ({})
    copyInto(result, base)
    copyInto(result, fieldsFromCycle(cycle))
    return result
}
