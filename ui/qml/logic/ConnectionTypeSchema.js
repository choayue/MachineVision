.pragma library

// 连接类型描述符的 QML 侧辅助逻辑。
// 生产路径优先使用 ConnectionManager.connectionTypes / connectionTypeInfo；
// 这里的 built-in 描述符仅作为旧测试替身或预览场景的兼容 fallback，
// 字段、默认值、summary 模板与 src/connections/ConnectionTypeSchema.cpp 保持一致。

function isObject(value) {
    return value !== null && value !== undefined && typeof value === "object"
}

function isArrayLike(value) {
    return Array.isArray(value)
            || (isObject(value) && typeof value.length === "number")
}

function hasOwn(object, key) {
    return isObject(object) && Object.prototype.hasOwnProperty.call(object, key)
}

function cloneValue(value) {
    if (value === null || value === undefined)
        return value
    if (isArrayLike(value)) {
        var list = []
        for (var i = 0; i < value.length; ++i)
            list.push(cloneValue(value[i]))
        return list
    }
    if (isObject(value)) {
        var result = {}
        var keys = Object.keys(value)
        for (var k = 0; k < keys.length; ++k)
            result[keys[k]] = cloneValue(value[keys[k]])
        return result
    }
    return value
}

function canonicalValue(value) {
    if (value === null || value === undefined)
        return String(value)
    if (isArrayLike(value)) {
        var items = []
        for (var i = 0; i < value.length; ++i)
            items.push(canonicalValue(value[i]))
        return "[" + items.join(",") + "]"
    }
    if (isObject(value)) {
        var keys = Object.keys(value).sort()
        var parts = []
        for (var k = 0; k < keys.length; ++k) {
            var child = value[keys[k]]
            if (child === undefined)
                continue
            parts.push(JSON.stringify(keys[k]) + ":" + canonicalValue(child))
        }
        return "{" + parts.join(",") + "}"
    }
    return JSON.stringify(value)
}

function sameValue(left, right) {
    if (left === right)
        return true
    if ((left === null || left === undefined) && (right === null || right === undefined))
        return true
    if ((typeof left === "boolean") || (typeof right === "boolean"))
        return left === right
    if ((typeof left === "number" || typeof left === "string")
            && (typeof right === "number" || typeof right === "string"))
        return String(left) === String(right)
    if (isObject(left) && isObject(right))
        return canonicalValue(left) === canonicalValue(right)
    return false
}

// ---- Built-in descriptor fallback (mirrors ConnectionTypeSchema.cpp) ----

function labels(zh, en) {
    return { zh: zh, en: en }
}

function makeOption(value, zhLabel, enLabel) {
    var zh = zhLabel === undefined || zhLabel === null ? String(value) : zhLabel
    var en = enLabel === undefined || enLabel === null ? zh : enLabel
    return { value: value, label: zh, labels: labels(zh, en) }
}

function makeField(spec) {
    var label = spec.label !== undefined && spec.label !== null
            ? spec.label : String(spec.key)
    var enLabel = spec.enLabel !== undefined && spec.enLabel !== null
            ? spec.enLabel : label
    return {
        key: spec.key,
        type: spec.type,
        label: label,
        labels: labels(label, enLabel),
        default: spec.default,
        required: spec.required === true,
        integer: spec.integer === true,
        prefixes: spec.prefixes || [],
        suggestions: spec.suggestions || [],
        options: spec.options || [],
        editable: spec.editable === true,
        refreshable: spec.refreshable === true,
        secret: spec.secret === true,
        site: spec.site === true,
        asset: spec.asset === true,
        runtimeProperty: spec.runtimeProperty !== undefined
                         ? spec.runtimeProperty : spec.key,
        help: spec.help !== undefined ? spec.help : label,
        tooltip: spec.tooltip !== undefined ? spec.tooltip : label,
        min: spec.min,
        max: spec.max
    }
}

function serialFrameFields() {
    return [
        makeField({
            key: "port", type: "serialPort", label: "端口号", enLabel: "Port",
            default: "COM1", required: true, editable: true, refreshable: true,
            site: true, help: "串口端口",
            tooltip: "可选择探测到的端口，或直接输入自定义端口路径"
        }),
        makeField({
            key: "baudRate", type: "number", label: "波特率", enLabel: "Baud Rate",
            default: 115200, editable: true, min: 1, max: 2000000, integer: true,
            suggestions: [2400, 4800, 9600, 14400, 19200, 38400, 57600,
                          115200, 230400, 460800, 921600],
            tooltip: "可选择常用波特率，或直接输入 1 到 2000000 的整数"
        }),
        makeField({
            key: "dataBits", type: "select", label: "数据位", enLabel: "Data Bits",
            default: 8, min: 5, max: 8, integer: true,
            options: [makeOption(5), makeOption(6), makeOption(7), makeOption(8)]
        }),
        makeField({
            key: "stopBits", type: "select", label: "停止位", enLabel: "Stop Bits",
            default: "1",
            options: [makeOption("1"), makeOption("1.5"), makeOption("2")]
        }),
        makeField({
            key: "parity", type: "select", label: "校验位", enLabel: "Parity",
            default: "None",
            options: [makeOption("None"), makeOption("Even"), makeOption("Odd"),
                      makeOption("Mark"), makeOption("Space")]
        })
    ]
}

function makeDescriptor(type, label, enLabel, summary, fields) {
    return {
        type: type,
        label: label,
        labels: labels(label, enLabel),
        summary: summary,
        fields: fields
    }
}

function allDescriptors() {
    var serialFields = serialFrameFields()
    var modbusRtuFields = serialFields.slice(0)
    modbusRtuFields.push(makeField({
        key: "slaveId", type: "number", label: "从站 ID", enLabel: "Slave ID",
        default: 1, editable: true, min: 1, max: 247, integer: true
    }))
    modbusRtuFields.push(makeField({
        key: "autoReconnect", type: "boolean", label: "断线自动重连",
        enLabel: "Auto-reconnect on disconnect", default: false
    }))

    var modbusTcpFields = [
        makeField({
            key: "ip", type: "string", label: "IP 地址", enLabel: "IP Address",
            default: "127.0.0.1", required: true, editable: true, site: true,
            runtimeProperty: "ipAddress"
        }),
        makeField({
            key: "port", type: "number", label: "端口号", enLabel: "Port",
            default: 502, required: true, editable: true, min: 1, max: 65535,
            integer: true, site: true
        }),
        makeField({
            key: "slaveId", type: "number", label: "从站 ID", enLabel: "Slave ID",
            default: 1, required: true, editable: true, min: 1, max: 247,
            integer: true
        }),
        makeField({
            key: "autoReconnect", type: "boolean", label: "断线自动重连",
            enLabel: "Auto-reconnect on disconnect", default: false
        })
    ]
    var tcpFields = [
        makeField({
            key: "ip", type: "string", label: "IP 地址", enLabel: "IP Address",
            default: "127.0.0.1", required: true, editable: true, site: true,
            runtimeProperty: "ipAddress"
        }),
        makeField({
            key: "port", type: "number", label: "端口号", enLabel: "Port",
            default: 9000, editable: true, min: 1, max: 65535, integer: true,
            site: true
        }),
        makeField({
            key: "autoReconnect", type: "boolean", label: "自动重连",
            enLabel: "Auto reconnect", default: false
        })
    ]
    var udpFields = [
        makeField({
            key: "targetIp", type: "string", label: "目标 IP", enLabel: "Target IP",
            default: "127.0.0.1", required: true, editable: true, site: true
        }),
        makeField({
            key: "targetPort", type: "number", label: "目标端口",
            enLabel: "Target port", default: 9001, editable: true, min: 1,
            max: 65535, integer: true, site: true
        }),
        makeField({
            key: "localPort", type: "number", label: "本机端口",
            enLabel: "Local port", default: 0, editable: true, min: 0,
            max: 65535, integer: true, site: true
        })
    ]
    var websocketFields = [
        makeField({
            key: "url", type: "string", label: "地址", enLabel: "Address",
            default: "ws://127.0.0.1:8080", required: true, editable: true,
            prefixes: ["ws://", "wss://"], site: true
        }),
        makeField({
            key: "autoReconnect", type: "boolean", label: "自动重连",
            enLabel: "Auto reconnect", default: false
        })
    ]
    var opcSecurityHelp = "安全策略：None（匿名或用户名密码）；加密策略需另装 open62541 加密后端"
    var opcUaFields = [
        makeField({
            key: "endpoint", type: "string", label: "地址", enLabel: "Address",
            default: "opc.tcp://127.0.0.1:4840", required: true, editable: true,
            prefixes: ["opc.tcp://"], site: true, help: opcSecurityHelp,
            tooltip: opcSecurityHelp
        }),
        makeField({
            key: "username", type: "string", label: "用户名", enLabel: "Username",
            default: "", editable: true, secret: true
        }),
        makeField({
            key: "password", type: "password", label: "密码", enLabel: "Password",
            default: "", editable: true, secret: true
        })
    ]
    var plcTagHelp = "基于 libplctag；标签读写需在脚本/页面里指定标签名（如 MyTag 或 Program:MainProgram.Tag）"
    var etherNetIpFields = [
        makeField({
            key: "gateway", type: "string", label: "网关 IP", enLabel: "Gateway IP",
            default: "192.168.1.10", required: true, editable: true, site: true
        }),
        makeField({
            key: "path", type: "string", label: "路径", enLabel: "Path",
            default: "1,0", required: true, editable: true, help: plcTagHelp,
            tooltip: plcTagHelp
        }),
        makeField({
            key: "plcType", type: "select", label: "PLC 类型", enLabel: "PLC type",
            default: "ControlLogix",
            options: [makeOption("ControlLogix"), makeOption("CompactLogix"),
                      makeOption("PLC5"), makeOption("SLC")]
        }),
        makeField({
            key: "timeoutMs", type: "number", label: "超时 ms",
            enLabel: "Timeout (ms)", default: 3000, editable: true, min: 100,
            max: 60000, integer: true
        })
    ]
    var mqttFields = [
        makeField({
            key: "host", type: "string", label: "Broker", enLabel: "Broker",
            default: "127.0.0.1", required: true, editable: true, site: true
        }),
        makeField({
            key: "port", type: "number", label: "端口号", enLabel: "Port",
            default: 1883, editable: true, min: 1, max: 65535, integer: true,
            site: true
        }),
        makeField({
            key: "clientId", type: "string", label: "Client ID",
            enLabel: "Client ID", default: "machinevision", required: true,
            editable: true
        }),
        makeField({
            key: "username", type: "string", label: "用户名", enLabel: "Username",
            default: "", editable: true, secret: true
        }),
        makeField({
            key: "password", type: "password", label: "密码", enLabel: "Password",
            default: "", editable: true, secret: true
        }),
        makeField({
            key: "keepAlive", type: "number", label: "Keep Alive s",
            enLabel: "Keep alive (s)", default: 60, editable: true, min: 5,
            max: 3600, integer: true, runtimeProperty: "keepAliveSeconds"
        })
    ]
    var httpFields = [
        makeField({
            key: "baseUrl", type: "string", label: "地址", enLabel: "Address",
            default: "http://127.0.0.1:8080", required: true, editable: true,
            prefixes: ["http://", "https://"], site: true
        }),
        makeField({
            key: "timeoutMs", type: "number", label: "超时 ms",
            enLabel: "Timeout (ms)", default: 5000, editable: true, min: 100,
            max: 60000, integer: true
        })
    ]

    return [
        makeDescriptor("serial", "串口", "Serial Port",
                       "{port} · {baudRate}", serialFields),
        makeDescriptor("modbusRtu", "Modbus RTU", "Modbus RTU",
                       "{port} · {baudRate}", modbusRtuFields),
        makeDescriptor("modbusTcp", "Modbus TCP", "Modbus TCP",
                       "{ip}:{port}", modbusTcpFields),
        makeDescriptor("tcp", "TCP", "TCP", "{ip}:{port}", tcpFields),
        makeDescriptor("udp", "UDP", "UDP", "{targetIp}:{targetPort}", udpFields),
        makeDescriptor("websocket", "WebSocket", "WebSocket", "{url}", websocketFields),
        makeDescriptor("opcua", "OPC UA", "OPC UA", "{endpoint}", opcUaFields),
        makeDescriptor("ethernetip", "EtherNet/IP", "EtherNet/IP", "{gateway}",
                       etherNetIpFields),
        makeDescriptor("mqtt", "MQTT", "MQTT", "{host}:{port}", mqttFields),
        makeDescriptor("http", "HTTP", "HTTP", "{baseUrl}", httpFields)
    ]
}

function builtinDescriptors(industrialEnabled) {
    var all = allDescriptors()
    if (industrialEnabled !== false)
        return all
    var result = []
    for (var i = 0; i < all.length; ++i) {
        if (all[i].type !== "opcua" && all[i].type !== "ethernetip")
            result.push(all[i])
    }
    return result
}

function builtinDescriptor(type, industrialEnabled) {
    if (industrialEnabled === false
            && (type === "opcua" || type === "ethernetip"))
        return null
    var all = allDescriptors()
    for (var i = 0; i < all.length; ++i) {
        if (all[i].type === type)
            return all[i]
    }
    return null
}

function cameraDescriptor() {
    return {
        type: "camera",
        label: "相机",
        labels: labels("相机", "Camera"),
        summary: "{deviceId}",
        fields: []
    }
}

function normalizeDescriptorList(raw, industrialEnabled) {
    var result = []
    if (raw !== undefined && raw !== null) {
        var source = typeof raw === "function" ? raw() : raw
        if (isArrayLike(source)) {
            for (var i = 0; i < source.length; ++i) {
                var entry = source[i]
                if (typeof entry === "string") {
                    if (entry !== "") {
                        result.push({
                            type: entry,
                            label: entry,
                            labels: {},
                            summary: "",
                            fields: []
                        })
                    }
                    continue
                }
                if (isObject(entry) && String(entry.type || "") !== "")
                    result.push(entry)
            }
        }
    }
    if (result.length === 0)
        return builtinDescriptors(industrialEnabled === false ? false : true)
    return result
}

function connectionTypesFrom(manager, industrialEnabled) {
    var raw = null
    if (manager) {
        try { raw = manager.connectionTypes } catch (error) { raw = null }
    }
    return normalizeDescriptorList(raw, industrialEnabled)
}

function descriptorFor(manager, type, industrialEnabled) {
    var kind = String(type || "")
    if (kind === "")
        return { type: "", label: "", labels: {}, summary: "", fields: [] }
    if (kind === "camera")
        return cameraDescriptor()
    var list = connectionTypesFrom(manager, industrialEnabled)
    for (var i = 0; i < list.length; ++i) {
        if (String(list[i].type || "") === kind)
            return list[i]
    }
    if (manager && typeof manager.connectionTypeInfo === "function") {
        try {
            var info = manager.connectionTypeInfo(kind)
            if (isObject(info) && String(info.type || "") !== "")
                return info
        } catch (error) {
        }
    }
    var fallback = builtinDescriptor(kind, industrialEnabled === false ? false : true)
    if (fallback)
        return fallback
    return {
        type: kind,
        label: kind,
        labels: {},
        summary: "",
        fields: []
    }
}

// ---- Localization ----

function localize(value, language, translate) {
    if (value === undefined || value === null)
        return ""
    if (typeof value === "string")
        return translate ? translate(value) : value
    if (isObject(value)) {
        if (isObject(value.labels)) {
            var localized = value.labels[language]
            if (localized !== undefined && localized !== null
                    && String(localized) !== "")
                return String(localized)
        }
        if (value.label !== undefined && value.label !== null
                && String(value.label) !== "")
            return translate ? translate(String(value.label))
                             : String(value.label)
    }
    return ""
}

function descriptorLabel(descriptor, language, translate) {
    if (!isObject(descriptor))
        return ""
    var text = localize(descriptor, language, translate)
    if (text !== "")
        return text
    return String(descriptor.type || "")
}

function fieldLabel(field, language, translate) {
    if (!isObject(field))
        return ""
    var text = localize(field, language, translate)
    return text !== "" ? text : String(field.key || "")
}

function fieldHelp(field, language, translate) {
    if (!isObject(field))
        return ""
    var help = localize(field.help, language, translate)
    var label = fieldLabel(field, language, translate)
    if (help === label)
        return ""
    return help
}

function fieldTooltip(field, language, translate) {
    if (!isObject(field))
        return ""
    var parts = []
    var tooltip = localize(field.tooltip, language, translate)
    var label = fieldLabel(field, language, translate)
    if (tooltip !== "" && tooltip !== label)
        parts.push(tooltip)
    if (isArrayLike(field.prefixes) && field.prefixes.length > 0) {
        var prefixes = []
        for (var i = 0; i < field.prefixes.length; ++i)
            prefixes.push(String(field.prefixes[i]))
        parts.push(prefixes.join(" / "))
    }
    var hasMinimum = field.min !== undefined && field.min !== null
    var hasMaximum = field.max !== undefined && field.max !== null
    if (hasMinimum && hasMaximum)
        parts.push(String(field.min) + " – " + String(field.max))
    else if (hasMinimum)
        parts.push("≥ " + String(field.min))
    else if (hasMaximum)
        parts.push("≤ " + String(field.max))
    if (parts.length === 0)
        parts.push(label)
    return parts.join("\n")
}

// ---- Field values / options ----

function fieldsOf(descriptor) {
    if (!isObject(descriptor) || !isArrayLike(descriptor.fields))
        return []
    return descriptor.fields
}

function fieldByKey(descriptor, key) {
    var list = fieldsOf(descriptor)
    for (var i = 0; i < list.length; ++i) {
        if (isObject(list[i]) && String(list[i].key || "") === String(key || ""))
            return list[i]
    }
    return null
}

function serialPortField(descriptor) {
    var list = fieldsOf(descriptor)
    for (var i = 0; i < list.length; ++i) {
        if (isObject(list[i]) && String(list[i].type || "") === "serialPort")
            return list[i]
    }
    return null
}

function fieldType(field) {
    if (!isObject(field))
        return "string"
    var type = String(field.type || "string")
    if (type === "password" || type === "number" || type === "boolean"
            || type === "select" || type === "serialPort")
        return type
    return "string"
}

function optionValue(option) {
    if (isObject(option) && !isArrayLike(option)
            && hasOwn(option, "value"))
        return option.value
    return option
}

function optionLabel(option, language, translate) {
    if (isObject(option) && !isArrayLike(option)) {
        var text = localize(option, language, translate)
        if (text !== "")
            return text
        var value = optionValue(option)
        return value === undefined || value === null ? "" : String(value)
    }
    return option === undefined || option === null ? "" : String(option)
}

function optionValues(field) {
    var result = []
    if (!isObject(field) || !isArrayLike(field.options))
        return result
    for (var i = 0; i < field.options.length; ++i)
        result.push(optionValue(field.options[i]))
    return result
}

function optionLabels(field, language, translate) {
    var result = []
    if (!isObject(field) || !isArrayLike(field.options))
        return result
    for (var i = 0; i < field.options.length; ++i)
        result.push(optionLabel(field.options[i], language, translate))
    return result
}

function suggestionValues(field) {
    var result = []
    if (!isObject(field) || !isArrayLike(field.suggestions))
        return result
    for (var i = 0; i < field.suggestions.length; ++i) {
        var entry = field.suggestions[i]
        result.push(isObject(entry) && hasOwn(entry, "value")
                    ? entry.value : entry)
    }
    return result
}

function optionValuesEqual(left, right) {
    if (typeof left === "boolean" || typeof right === "boolean")
        return typeof left === "boolean" && typeof right === "boolean"
                && left === right
    if ((left !== null && left !== undefined && left !== "")
            && (right !== null && right !== undefined && right !== "")) {
        var leftNumber = Number(left)
        var rightNumber = Number(right)
        if (isFinite(leftNumber) && isFinite(rightNumber)
                && String(left).trim() !== "" && String(right).trim() !== "")
            return leftNumber === rightNumber
    }
    return String(left) === String(right)
}

function optionIndex(field, value) {
    if (value === undefined || value === null)
        return -1
    var values = optionValues(field)
    for (var i = 0; i < values.length; ++i) {
        if (optionValuesEqual(values[i], value))
            return i
    }
    return -1
}

function coerceSelectValue(field, value) {
    var index = optionIndex(field, value)
    if (index >= 0)
        return optionValues(field)[index]
    return value
}

function fieldDefault(field) {
    if (!isObject(field))
        return ""
    if (hasOwn(field, "default") && field.default !== undefined)
        return cloneValue(field.default)
    switch (fieldType(field)) {
    case "boolean":
        return false
    case "number":
        return field.min !== undefined ? Number(field.min) : 0
    case "select": {
        var values = optionValues(field)
        return values.length > 0 ? values[0] : ""
    }
    default:
        return ""
    }
}

function defaultForField(field, serialPortOptions) {
    if (fieldType(field) === "serialPort"
            && isArrayLike(serialPortOptions) && serialPortOptions.length > 0
            && String(serialPortOptions[0]) !== "")
        return String(serialPortOptions[0])
    return fieldDefault(field)
}

function coerceFormValue(field, value) {
    if (value === undefined || value === null)
        return fieldDefault(field)
    switch (fieldType(field)) {
    case "boolean":
        return value === true || value === "true" || value === 1 || value === "1"
    case "number": {
        if (typeof value === "number")
            return value
        var number = Number(value)
        return String(value).trim() !== "" && isFinite(number) ? number : value
    }
    case "select":
        return coerceSelectValue(field, value)
    case "password":
    case "serialPort":
    case "string":
        return String(value)
    default:
        return cloneValue(value)
    }
}

function paramValue(field, value) {
    if (!isObject(field))
        return cloneValue(value)
    switch (fieldType(field)) {
    case "boolean":
        return value === true || value === "true" || value === 1 || value === "1"
    case "number": {
        if (typeof value === "number")
            return isFinite(value) ? value : 0
        var text = String(value === undefined || value === null ? "" : value).trim()
        if (text === "")
            return 0
        var number = Number(text)
        return isFinite(number) ? number : 0
    }
    case "select": {
        var index = optionIndex(field, value)
        if (index >= 0)
            return optionValues(field)[index]
        return value === undefined || value === null ? "" : value
    }
    case "password":
    case "serialPort":
    case "string":
        return value === undefined || value === null ? "" : String(value)
    default:
        return cloneValue(value)
    }
}

function formValueText(value) {
    if (value === undefined || value === null)
        return ""
    return String(value)
}

function formValuesFor(descriptor, params, serialPortOptions) {
    var result = {}
    var fields = fieldsOf(descriptor)
    var source = isObject(params) ? params : {}
    for (var i = 0; i < fields.length; ++i) {
        var field = fields[i]
        if (!isObject(field))
            continue
        var key = String(field.key || "")
        if (key === "")
            continue
        if (hasOwn(source, key) && source[key] !== undefined && source[key] !== null)
            result[key] = coerceFormValue(field, source[key])
        else
            result[key] = defaultForField(field, serialPortOptions)
    }
    return result
}

function extensionsFrom(descriptor, params, excludedKeys) {
    var result = {}
    if (!isObject(params))
        return result
    var skip = {
        type: true,
        autoConnect: true,
        createdAt: true,
        providerId: true,
        providerVersion: true,
        pluginId: true,
        pluginVersion: true
    }
    if (isArrayLike(excludedKeys)) {
        for (var e = 0; e < excludedKeys.length; ++e)
            skip[String(excludedKeys[e])] = true
    }
    var fields = fieldsOf(descriptor)
    for (var i = 0; i < fields.length; ++i) {
        if (isObject(fields[i]))
            skip[String(fields[i].key || "")] = true
    }
    var keys = Object.keys(params)
    for (var k = 0; k < keys.length; ++k) {
        if (!skip[keys[k]])
            result[keys[k]] = cloneValue(params[keys[k]])
    }
    return result
}

function buildParams(type, descriptor, formValues, extensions) {
    var result = { type: String(type || "") }
    var fields = fieldsOf(descriptor)
    var known = {}
    for (var i = 0; i < fields.length; ++i) {
        if (isObject(fields[i]))
            known[String(fields[i].key || "")] = true
    }
    var ext = isObject(extensions) ? extensions : {}
    var extKeys = Object.keys(ext)
    for (var e = 0; e < extKeys.length; ++e) {
        var extKey = extKeys[e]
        if (extKey !== "type" && extKey !== "providerId"
                && extKey !== "providerVersion" && extKey !== "pluginId"
                && extKey !== "pluginVersion" && !known[extKey])
            result[extKeys[e]] = cloneValue(ext[extKeys[e]])
    }
    var values = isObject(formValues) ? formValues : {}
    for (var f = 0; f < fields.length; ++f) {
        var field = fields[f]
        if (!isObject(field))
            continue
        var key = String(field.key || "")
        if (key === "")
            continue
        var value = hasOwn(values, key) ? values[key] : fieldDefault(field)
        result[key] = paramValue(field, value)
    }
    return result
}

function fillDefaults(params, descriptor) {
    var result = cloneValue(isObject(params) ? params : {})
    var fields = fieldsOf(descriptor)
    for (var i = 0; i < fields.length; ++i) {
        var field = fields[i]
        if (!isObject(field))
            continue
        var key = String(field.key || "")
        if (key !== "" && !hasOwn(result, key))
            result[key] = fieldDefault(field)
    }
    return result
}

function mergeNormalized(base, normalized, descriptor, extensions, type) {
    var result = cloneValue(isObject(base) ? base : {})
    if (isObject(normalized)) {
        var keys = Object.keys(normalized)
        for (var i = 0; i < keys.length; ++i)
            result[keys[i]] = cloneValue(normalized[keys[i]])
    }
    var fields = fieldsOf(descriptor)
    var known = {}
    for (var f = 0; f < fields.length; ++f) {
        if (!isObject(fields[f]))
            continue
        var key = String(fields[f].key || "")
        known[key] = true
        var defaultValue = fieldDefault(fields[f])
        if (!hasOwn(result, key))
            result[key] = cloneValue(defaultValue)
    }
    var ext = isObject(extensions) ? extensions : {}
    var extKeys = Object.keys(ext)
    for (var e = 0; e < extKeys.length; ++e) {
        var extKey = extKeys[e]
        if (extKey !== "type" && extKey !== "providerId"
                && extKey !== "providerVersion" && extKey !== "pluginId"
                && extKey !== "pluginVersion" && !known[extKey])
            result[extKey] = cloneValue(ext[extKey])
    }
    result.type = String(type || result.type || "")
    delete result.pluginId
    delete result.pluginVersion
    var providerId = isObject(descriptor)
            ? String(descriptor.providerId || "").trim() : ""
    if (providerId === "") {
        delete result.providerId
        delete result.providerVersion
    } else {
        result.providerId = providerId
        var providerVersion = isObject(normalized)
                && hasOwn(normalized, "providerVersion")
                ? String(normalized.providerVersion || "").trim()
                : (isObject(descriptor)
                   ? String(descriptor.providerVersion || "").trim() : "")
        if (providerVersion === "")
            delete result.providerVersion
        else
            result.providerVersion = providerVersion
    }
    return result
}

function isFieldCompatible(field, value) {
    if (value === undefined || value === null)
        return false
    switch (fieldType(field)) {
    case "boolean":
        return typeof value === "boolean"
    case "number":
        if (typeof value === "number")
            return isFinite(value)
        return typeof value === "string" && value.trim() !== ""
                && isFinite(Number(value))
    case "select": {
        var values = optionValues(field)
        if (values.length === 0)
            return typeof value === "string" || typeof value === "number"
        return optionIndex(field, value) >= 0
    }
    case "password":
    case "serialPort":
    case "string":
        return typeof value === "string"
    default:
        return false
    }
}

function invoke(object, method, args) {
    if (!isObject(object) || typeof object[method] !== "function")
        return undefined
    return object[method].apply(object, args || [])
}

function formatTemplate(template, values, translate) {
    var text = translate ? translate(template) : template
    var keys = Object.keys(values || {})
    for (var i = 0; i < keys.length; ++i)
        text = text.split("{" + keys[i] + "}").join(String(values[keys[i]]))
    return text
}

function validationMessage(result, descriptor, language, translate) {
    if (!isObject(result) || result.ok === true)
        return ""
    var field = fieldByKey(descriptor, String(result.field || ""))
    var label = field
            ? fieldLabel(field, language, translate)
            : String(result.field || descriptorLabel(descriptor, language, translate))
    var code = String(result.code || "")
    if (code === "unsupported")
        return formatTemplate("不支持的连接类型：{type}",
                              { type: descriptor ? descriptor.type : result.field },
                              translate)
    if (field) {
        if (code === "required")
            return formatTemplate("{field} 不能为空", { field: label }, translate)
        if (code === "type")
            return formatTemplate("{field} 格式无效", { field: label }, translate)
        if (code === "integer")
            return formatTemplate("{field} 必须是整数", { field: label }, translate)
        if (code === "prefix") {
            var prefixes = isArrayLike(field.prefixes) ? field.prefixes : []
            return formatTemplate("{field} 必须以 {values} 开头", {
                field: label,
                values: prefixes.join(" / ")
            }, translate)
        }
        if (code === "min" || code === "max") {
            var hasMin = field.min !== undefined && field.min !== null
            var hasMax = field.max !== undefined && field.max !== null
            if (hasMin && hasMax) {
                return formatTemplate("{field} 必须在 {min} 到 {max} 之间", {
                    field: label,
                    min: field.min,
                    max: field.max
                }, translate)
            }
            if (hasMin) {
                return formatTemplate("{field} 不能小于 {min}", {
                    field: label,
                    min: field.min
                }, translate)
            }
            if (hasMax) {
                return formatTemplate("{field} 不能大于 {max}", {
                    field: label,
                    max: field.max
                }, translate)
            }
        }
        if (code === "option") {
            return formatTemplate("{field} 必须是以下值之一：{values}", {
                field: label,
                values: optionValues(field).join(" / ")
            }, translate)
        }
    }
    var fallback = result.error !== undefined && String(result.error) !== ""
            ? String(result.error) : String(result.message || "")
    return fallback === "" && translate ? translate("连接参数无效") : fallback
}

// ---- Summary / endpoint rendering ----

function renderSummary(descriptor, params, language, translate) {
    if (!isObject(descriptor))
        return ""
    var source = isObject(params) ? params : {}
    var fields = fieldsOf(descriptor)
    var byKey = {}
    for (var i = 0; i < fields.length; ++i) {
        if (isObject(fields[i]))
            byKey[String(fields[i].key || "")] = fields[i]
    }
    function valueFor(key) {
        var value = hasOwn(source, key)
                ? source[key] : (byKey[key] ? fieldDefault(byKey[key]) : undefined)
        if (value === undefined || value === null || String(value).trim() === "")
            return "—"
        return String(value)
    }
    var template = typeof descriptor.summary === "string"
            ? descriptor.summary.trim() : ""
    if (template !== "") {
        return template.replace(/\{([A-Za-z0-9_.-]+)\}/g, function(match, key) {
            return valueFor(key)
        })
    }
    var siteParts = []
    var fallbackParts = []
    for (var f = 0; f < fields.length; ++f) {
        var field = fields[f]
        if (!isObject(field))
            continue
        var fieldTypeValue = fieldType(field)
        if (fieldTypeValue === "boolean" || fieldTypeValue === "password"
                || field.secret === true)
            continue
        var text = valueFor(String(field.key || ""))
        if (text === "—")
            continue
        if (field.site === true) {
            if (siteParts.indexOf(text) < 0)
                siteParts.push(text)
        } else if (fallbackParts.length < 2 && fallbackParts.indexOf(text) < 0) {
            fallbackParts.push(text)
        }
    }
    var parts = siteParts.length > 0 ? siteParts : fallbackParts
    if (parts.length > 0)
        return parts.join(" · ")
    return translate ? translate("未配置") : "未配置"
}
