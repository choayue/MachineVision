.pragma library

function isContainer(value) {
    return value !== null && typeof value === "object"
}

function parseContainer(text) {
    const raw = String(text === undefined || text === null ? "" : text).trim()
    if (raw === "")
        return { ok: false, value: null, error: "empty" }
    try {
        const value = JSON.parse(raw)
        if (!isContainer(value))
            return { ok: false, value: null, error: "container" }
        return { ok: true, value: value, error: "" }
    } catch (error) {
        return { ok: false, value: null, error: "syntax" }
    }
}

function stringify(value, pretty) {
    if (value === undefined || value === null)
        return ""
    if (typeof value === "string") {
        const parsed = parseContainer(value)
        return parsed.ok
                ? JSON.stringify(parsed.value, null, pretty === true ? 2 : 0)
                : value
    }
    try {
        const text = JSON.stringify(value, null, pretty === true ? 2 : 0)
        return text === undefined ? String(value) : text
    } catch (error) {
        return String(value)
    }
}

function prettyText(text) {
    const parsed = parseContainer(text)
    return parsed.ok ? JSON.stringify(parsed.value, null, 2) : String(text || "")
}
