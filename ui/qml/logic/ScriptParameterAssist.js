.pragma library

// 脚本编辑器参数辅助：识别 roi / lineCaliper / circleCaliper 调用，
// 以及 findLine/findCircle 内部嵌套的卡尺调用。

const DEFINITIONS = {
    "roi": { kind: "roi", count: 4 },
    "lineCaliper": { kind: "line", count: 5 },
    "circleCaliper": { kind: "circle", count: 5 },
    "findLine": { kind: "line", nested: "lineCaliper" },
    "findCircle": { kind: "circle", nested: "circleCaliper" }
}

function isIdentifierChar(ch) {
    return /[A-Za-z0-9_$]/.test(ch)
}

function findMatchingParen(text, open) {
    let depth = 0
    let quote = ""
    let escaped = false
    for (let i = open; i < text.length; ++i) {
        const ch = text[i]
        if (quote !== "") {
            if (escaped) {
                escaped = false
            } else if (ch === "\\") {
                escaped = true
            } else if (ch === quote) {
                quote = ""
            }
            continue
        }
        if (ch === '"' || ch === "'" || ch === "`") {
            quote = ch
            continue
        }
        if (ch === "(") {
            ++depth
        } else if (ch === ")") {
            --depth
            if (depth === 0)
                return i
        }
    }
    return -1
}

function splitTopLevel(text) {
    const result = []
    let start = 0
    let depth = 0
    let quote = ""
    let escaped = false
    for (let i = 0; i < text.length; ++i) {
        const ch = text[i]
        if (quote !== "") {
            if (escaped) {
                escaped = false
            } else if (ch === "\\") {
                escaped = true
            } else if (ch === quote) {
                quote = ""
            }
            continue
        }
        if (ch === '"' || ch === "'" || ch === "`") {
            quote = ch
            continue
        }
        if (ch === "(" || ch === "[" || ch === "{") {
            ++depth
        } else if (ch === ")" || ch === "]" || ch === "}") {
            --depth
        } else if (ch === "," && depth === 0) {
            result.push(text.slice(start, i))
            start = i + 1
        }
    }
    result.push(text.slice(start))
    return result
}

function numericValue(text) {
    const value = text.trim()
    if (!/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$/.test(value))
        return null
    const number = Number(value)
    return isFinite(number) ? number : null
}

function callInfoAt(text, position) {
    if (position < 0 || position >= text.length)
        return null
    let start = position
    while (start > 0 && isIdentifierChar(text[start - 1]))
        --start
    let end = position
    while (end < text.length && isIdentifierChar(text[end]))
        ++end
    const name = text.slice(start, end)
    const definition = DEFINITIONS[name]
    if (!definition)
        return null

    let open = end
    while (open < text.length && /\s/.test(text[open]))
        ++open
    if (text[open] !== "(")
        return null
    const close = findMatchingParen(text, open)
    if (close < 0)
        return null

    if (definition.nested) {
        const nestedNeedle = definition.nested + "("
        const nestedIndex = text.indexOf(nestedNeedle, open + 1)
        if (nestedIndex < 0 || nestedIndex > close)
            return null
        return callInfoAt(text, nestedIndex)
    }

    const argsText = text.slice(open + 1, close)
    const args = splitTopLevel(argsText)
    const values = []
    const prefix = []
    for (let i = 0; i < args.length; ++i) {
        const value = numericValue(args[i])
        const targetCount = definition.count
        if (value !== null && i >= args.length - targetCount)
            values.push(value)
        else
            prefix.push(args[i].trim())
    }
    while (values.length < definition.count)
        values.unshift(NaN)

    return {
        name: name,
        kind: definition.kind,
        start: start,
        end: close + 1,
        open: open,
        close: close,
        prefix: prefix,
        values: values
    }
}

function formatNumber(value) {
    if (!isFinite(value))
        return "0"
    const rounded = Math.round(Number(value) * 100) / 100
    return String(rounded)
}

function formatCall(info, values) {
    const numbers = []
    for (let i = 0; i < values.length; ++i)
        numbers.push(formatNumber(values[i]))
    const prefix = info.prefix && info.prefix.length > 0
            ? info.prefix.join(", ") + ", " : ""
    return {
        start: info.start,
        end: info.end,
        text: info.name + "(" + prefix + numbers.join(", ") + ")"
    }
}
