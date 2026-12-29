import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.core
import "../components"
import "../logic/ConnectionTypeSchema.js" as ConnectionSchema
pragma ComponentBehavior: Bound

// 连接配置面板 —— 用于配置单个连接的参数
// 设备连接表单由 ConnectionManager 提供的描述符驱动；相机保留专用
// provider/device 选择分支。未知扩展字段在加载、切换类型与保存时原样保留。
Rectangle {
    id: root
    color: Theme.panel
    radius: Theme.cardRadius
    border.color: Theme.border
    border.width: 1

    component FormLabel: Label {
        color: Theme.textSecondary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontBody
        verticalAlignment: Text.AlignVCenter
        Layout.preferredWidth: root.formLabelWidth
    }

    readonly property int formLabelWidth: Language.english ? 132 : 84

    // 连接管理器对象，负责创建、管理和销毁连接实例
    property var connMgr: null
    readonly property bool industrialProtocolsEnabled: connMgr
            && connMgr.industrialProtocolsEnabled !== undefined
            ? Boolean(connMgr.industrialProtocolsEnabled) : true
    // 相机管理器对象，负责创建、管理和销毁相机实例
    property var cameraMgr: null
    // 当前连接在列表中的索引
    property int connectionIndex: 0
    // 配置文件名称（磁盘名含 .json 扩展名；界面输入与展示只用基础名）
    property string fileName: ""
    // 已落盘的配置文件名；空字符串表示尚未保存的新建草稿
    property string originalFileName: ""
    property string savedSnapshot: ""
    // 当前选中的连接类型："serial"、"modbusTcp" 或 "camera" 等描述符类型
    property string connectionType: "serial"
    // 是否启用自动连接（应用启动时自动建立连接）
    property bool autoConnect: false
    // 当前相机 provider 和已选设备
    property string cameraProviderId: ""
    property string cameraDeviceId: ""
    property var cameraDevices: []
    property string cameraStatus: ""
    property string pendingCameraDeviceId: ""
    property var cameraConfig: ({})
    // 本机可用串口列表；控件初始化时按平台枚举，避免写死 COM1..COM6
    property var serialPortOptions: []

    // 通用表单状态：当前 descriptor 的已知字段值 + 不在描述符内的扩展字段
    property var formValues: ({})
    property var extensionValues: ({})
    // 对外只读语义的参数对象；外部 setProperty("connectionParams", ...) 时回灌表单
    property var connectionParams: ({})
    property int formRevision: 0
    // 描述符字段由 Component.createObject 同步创建，保证控件挂在面板 QObject 树内
    property var fieldRowItems: []
    property int fieldRowCount: 0
    property string fieldRowsSignature: ""
    property bool fieldRowsReady: false
    // 代理属性（保留旧接口；外部 setProperty 会同步回 formValues/connectionParams）
    property string portName: ""
    property int baudRate: 0
    property int dataBits: 8
    property string stopBits: "1"
    property string parity: "None"
    property string ipAddress: ""
    property int tcpPort: 0
    property int slaveId: 1

    // 内部状态同步标记
    property bool stateReady: false
    property string stateConnectionType: "serial"
    property bool syncingState: false
    property bool updatingParams: false
    property bool ingestingParams: false

    // 保存成功信号 —— 连接配置保存到文件后发射
    // 参数：index 连接索引, fileName 文件名, paramsJson 参数 JSON 字符串
    signal saved(int index, string fileName, string paramsJson)
    // 删除成功信号 —— 连接配置文件被删除后发射
    // 参数：index 被删除的连接索引
    signal deleted(int index)

    // 连接状态快照：相机对象在 CameraWorker 线程，QML 绑定其属性会跨线程崩溃
    // 相机状态变化时刷新状态行
    property int cameraRevision: 0
    property int connectionRevision: 0

    readonly property string persistedFileName: root.originalFileName !== ""
                                                 ? root.originalFileName : root.fileName
    readonly property bool savedConfigDirty: root.originalFileName !== ""
                                              && root.savedSnapshot !== ""
                                              && root.configurationSnapshot() !== root.savedSnapshot
    readonly property string footerStatusText: root.originalFileName === ""
                                               ? Language.text("请先保存连接配置后再建立连接")
                                               : root.savedConfigDirty
                                                 ? Language.text("连接使用当前表单参数，保存后写入配置文件")
                                                 : ""

    readonly property var connectionTypesList:
        ConnectionSchema.connectionTypesFrom(root.connMgr, root.industrialProtocolsEnabled)
    readonly property var currentDescriptor:
        ConnectionSchema.descriptorFor(root.connMgr, root.connectionType,
                                       root.industrialProtocolsEnabled)
    readonly property var fields: root.currentDescriptor
                                  && root.currentDescriptor.fields
                                  ? root.currentDescriptor.fields : []
    readonly property bool isCamera: root.connectionType === "camera"
    readonly property var protocolOptions: {
        var list = root.connectionTypesList
        var options = []
        for (var i = 0; i < list.length; ++i) {
            var descriptor = list[i]
            var type = String(descriptor.type || "")
            if (type === "")
                continue
            options.push({
                type: type,
                label: ConnectionSchema.descriptorLabel(
                           descriptor, Language.language, Language.text)
            })
        }
        var hasCamera = false
        for (var c = 0; c < options.length; ++c) {
            if (options[c].type === "camera")
                hasCamera = true
        }
        if (!hasCamera) {
            var camera = ConnectionSchema.cameraDescriptor()
            options.push({
                type: "camera",
                label: ConnectionSchema.descriptorLabel(
                           camera, Language.language, Language.text)
            })
        }
        var hasCurrent = false
        for (var k = 0; k < options.length; ++k) {
            if (options[k].type === root.connectionType)
                hasCurrent = true
        }
        if (!hasCurrent && root.connectionType !== "") {
            options.push({
                type: root.connectionType,
                label: ConnectionSchema.descriptorLabel(
                           root.currentDescriptor, Language.language, Language.text)
            })
        }
        return options
    }
    readonly property bool supportsSimulatorProbe:
        ConnectionSchema.fieldByKey(root.currentDescriptor, "ip") !== null
        && ConnectionSchema.fieldByKey(root.currentDescriptor, "slaveId") !== null

    onPortNameChanged: root.handleProxyChange("portName", root.portName)
    onBaudRateChanged: root.handleProxyChange("baudRate", root.baudRate)
    onDataBitsChanged: root.handleProxyChange("dataBits", root.dataBits)
    onStopBitsChanged: root.handleProxyChange("stopBits", root.stopBits)
    onParityChanged: root.handleProxyChange("parity", root.parity)
    onIpAddressChanged: root.handleProxyChange("ipAddress", root.ipAddress)
    onTcpPortChanged: root.handleProxyChange("tcpPort", root.tcpPort)
    onSlaveIdChanged: root.handleProxyChange("slaveId", root.slaveId)
    onCameraProviderIdChanged: root.refreshCameraParamsIfNeeded()
    onCameraDeviceIdChanged: root.refreshCameraParamsIfNeeded()
    onCameraConfigChanged: root.refreshCameraParamsIfNeeded()

    onConnectionTypeChanged: {
        if (!root.stateReady || root.syncingState || root.ingestingParams)
            return
        if (root.connectionType === root.stateConnectionType)
            return
        var snapshot = root.stateSnapshotFor(root.stateConnectionType)
        root.applyStateForType(root.connectionType, snapshot)
    }

    onFieldsChanged: {
        if (root.fieldRowsReady)
            root.rebuildFieldRows()
    }

    onConnectionParamsChanged: {
        if (root.updatingParams || !root.stateReady || root.ingestingParams)
            return
        root.ingestExternalParams(root.connectionParams)
    }

    function connectionFileExists(name) {
        if (name === "")
            return false
        var files = FileConfig.listFiles(FileConfig.connDir()) || []
        return files.indexOf(name) >= 0
    }

    function runtimeConnectionExists(name, type) {
        if (name === "")
            return false
        if (root.connMgr && typeof root.connMgr.connection === "function"
                && root.connMgr.connection(name))
            return true
        if (root.cameraMgr && typeof root.cameraMgr.cameraInfo === "function") {
            var camera = root.cameraMgr.cameraInfo(name)
            if (camera && camera.available === true)
                return true
        }
        return false
    }

    function removeRuntimeConnection(name) {
        if (name === "")
            return
        if (root.cameraMgr && typeof root.cameraMgr.removeCamera === "function")
            root.cameraMgr.removeCamera(name)
        if (root.connMgr && typeof root.connMgr.removeConnection === "function")
            root.connMgr.removeConnection(name)
    }

    function restoreRuntimeConnection(name, storedParams) {
        if (!storedParams || !storedParams.type)
            return
        if (storedParams.type === "camera") {
            if (!root.cameraMgr
                    || typeof root.cameraMgr.createCamera !== "function")
                return
            var providerId = String(storedParams.pluginId
                                    || storedParams.providerId || "").trim()
            if (providerId === "")
                return
            root.cameraMgr.createCamera(
                name,
                providerId,
                storedParams.deviceId || "",
                storedParams.config || {})
            return
        }
        if (root.connMgr && typeof root.connMgr.createConnection === "function")
            root.connMgr.createConnection(name, storedParams.type, storedParams)
    }

    function connectionState() {
        cameraRevision
        connectionRevision   // 连接增删后重新求值，避免按钮状态陈旧
        var connName = root.persistedFileName.replace(/\.json$/, "")
        if (root.connectionType === "camera") {
            var info = root.cameraMgr
                    && typeof root.cameraMgr.cameraInfo === "function"
                    ? root.cameraMgr.cameraInfo(connName || "") : ({})
            return {
                available: info.available === true,
                connected: info.connected === true,
                busy: false,
                statusText: info.statusText || ""
            }
        }
        var conn = root.connMgr
                && typeof root.connMgr.connection === "function"
                ? root.connMgr.connection(connName || "") : null
        if (!conn)
            return { available: false, connected: false, busy: false, statusText: "" }
        return {
            available: true,
            connected: conn.connected === true,
            busy: conn.busy === true,
            statusText: conn.statusText || ""
        }
    }

    readonly property var liveState: connectionState()
    readonly property bool liveConnected: liveState.connected === true
    readonly property bool liveBusy: liveState.busy === true
    readonly property string baseName: root.stripJsonSuffix(root.fileName)
    readonly property string detailTitle: root.baseName === ""
                                           ? Language.text("新建连接") : root.baseName
    readonly property string protocolLabel: {
        for (var i = 0; i < root.protocolOptions.length; ++i) {
            if (root.protocolOptions[i].type === root.connectionType)
                return root.protocolOptions[i].label
        }
        return ConnectionSchema.descriptorLabel(
                    root.currentDescriptor, Language.language, Language.text)
    }
    readonly property string statusSummary: {
        if (liveBusy)
            return Language.text("正在连接...")
        if (liveState.statusText)
            return Language.status(liveState.statusText)
        if (liveConnected)
            return Language.text("已连接")
        return (fileName === "" || originalFileName === "")
                ? Language.text("未保存") : Language.text("未连接")
    }
    function protocolIndex(type) {
        for (var i = 0; i < protocolOptions.length; ++i) {
            if (protocolOptions[i].type === type)
                return i
        }
        return -1
    }

    // ---- 通用表单状态 ----

    function fieldValue(key) {
        root.formRevision
        var values = root.formValues || ({})
        if (Object.prototype.hasOwnProperty.call(values, key))
            return values[key]
        var field = ConnectionSchema.fieldByKey(root.currentDescriptor, key)
        return field ? ConnectionSchema.fieldDefault(field) : undefined
    }

    function textFieldValue(key) {
        root.formRevision
        return ConnectionSchema.formValueText(root.fieldValue(key))
    }

    function boolFieldValue(key) {
        root.formRevision
        return root.fieldValue(key) === true
    }

    function numberFieldValue(key) {
        root.formRevision
        var field = ConnectionSchema.fieldByKey(root.currentDescriptor, key)
        var value = root.fieldValue(key)
        var parsed = Number(value)
        if (isFinite(parsed))
            return parsed
        return field && field.min !== undefined ? Number(field.min) : 0
    }

    function setFieldValue(key, value) {
        var field = ConnectionSchema.fieldByKey(root.currentDescriptor, key)
        if (!field)
            return
        var values = root.formValues || ({})
        var current = values[key]
        if (Object.prototype.hasOwnProperty.call(values, key)
                && ConnectionSchema.sameValue(current, value))
            return
        var next = ConnectionSchema.cloneValue(values)
        next[key] = value
        root.formValues = next
        var extensions = root.extensionValues || ({})
        if (Object.prototype.hasOwnProperty.call(extensions, key)) {
            var nextExtensions = ConnectionSchema.cloneValue(extensions)
            nextExtensions[key] = ConnectionSchema.paramValue(field, value)
            root.extensionValues = nextExtensions
        }
        root.formRevision += 1
        root.syncProxies()
        root.refreshConnectionParams()
    }

    function fieldRowsSignatureFor(list) {
        var parts = []
        for (var i = 0; i < list.length; ++i) {
            var field = list[i] || ({})
            parts.push(String(field.key || "") + ":" + String(field.type || ""))
        }
        return parts.join("|")
    }

    function rebuildFieldRows() {
        if (!root.fieldRowsReady)
            return
        var list = root.isCamera ? [] : root.fields
        var signature = ConnectionSchema.canonicalValue(list)
        if (signature === root.fieldRowsSignature)
            return
        root.fieldRowsSignature = signature
        for (var i = 0; i < root.fieldRowItems.length; ++i) {
            root.retireFieldRow(root.fieldRowItems[i])
        }
        root.fieldRowItems = []
        root.fieldRowCount = 0
        var nextItems = []
        for (var j = 0; j < list.length; ++j) {
            var field = list[j] || ({})
            var key = String(field.key || "")
            var item = fieldRowComponent.createObject(fieldsContainer, {
                field: field,
                fieldKey: key,
                active: true
            })
            if (item) {
                ConnectionSchema.invoke(item, "syncInitialValues")
                item.ready = true
                nextItems.push(item)
            }
        }
        root.fieldRowItems = nextItems
        root.fieldRowCount = root.fieldRowItems.length
    }

    function syncFieldRowsFromState() {
        for (var i = 0; i < root.fieldRowItems.length; ++i) {
            var item = root.fieldRowItems[i]
            if (item && typeof item.refreshFromState === "function")
                item.refreshFromState()
        }
    }

    function retireFieldRow(item) {
        if (!item)
            return
        item.active = false
        item.fieldKey = "__retired__"
        item.field = {}
        item.visible = false
        item.enabled = false
        item.objectName = ""
        item.destroy()
    }

    function proxyFieldKey(proxyName) {
        if (proxyName === "portName") {
            var serialField = ConnectionSchema.serialPortField(root.currentDescriptor)
            return serialField ? String(serialField.key || "") : ""
        }
        if (proxyName === "tcpPort") {
            var portField = ConnectionSchema.fieldByKey(root.currentDescriptor, "port")
            return portField && ConnectionSchema.fieldType(portField) === "number"
                    ? String(portField.key || "") : ""
        }
        var key = proxyName === "ipAddress" ? "ip" : proxyName
        return ConnectionSchema.fieldByKey(root.currentDescriptor, key) ? key : ""
    }

    function handleProxyChange(proxyName, value) {
        if (!root.stateReady || root.syncingState || root.ingestingParams)
            return
        var key = root.proxyFieldKey(proxyName)
        if (key === "")
            return
        var current = root.fieldValue(key)
        if (ConnectionSchema.sameValue(current, value))
            return
        root.setFieldValue(key, value)
    }

    function syncProxies() {
        root.syncingState = true
        var values = root.formValues || ({})
        var hasValue = function(key) {
            return Object.prototype.hasOwnProperty.call(values, key)
        }
        var serialField = ConnectionSchema.serialPortField(root.currentDescriptor)
        var serialKey = serialField ? String(serialField.key || "") : ""
        root.portName = serialKey !== "" && hasValue(serialKey)
                ? ConnectionSchema.formValueText(values[serialKey]).trim() : ""
        var baudValue = Number(hasValue("baudRate") ? values["baudRate"] : 0)
        root.baudRate = isFinite(baudValue) && Math.floor(baudValue) === baudValue
                ? baudValue : 0
        var dataValue = Number(hasValue("dataBits") ? values["dataBits"] : 8)
        root.dataBits = isFinite(dataValue) ? Math.floor(dataValue) : 8
        root.stopBits = hasValue("stopBits")
                ? ConnectionSchema.formValueText(values["stopBits"]) : "1"
        root.parity = hasValue("parity")
                ? ConnectionSchema.formValueText(values["parity"]) : "None"
        root.ipAddress = hasValue("ip")
                ? ConnectionSchema.formValueText(values["ip"]) : ""
        var portValue = Number(hasValue("port") ? values["port"] : 0)
        root.tcpPort = isFinite(portValue) ? Math.floor(portValue) : 0
        var slaveValue = Number(hasValue("slaveId") ? values["slaveId"] : 1)
        root.slaveId = isFinite(slaveValue) ? Math.floor(slaveValue) : 1
        root.syncingState = false
    }

    function buildConnectionParams() {
        if (root.connectionType === "camera") {
            var cameraParams = ConnectionSchema.cloneValue(root.extensionValues || ({}))
            cameraParams.type = "camera"
            cameraParams.pluginId = root.cameraProviderId
            cameraParams.deviceId = root.cameraDeviceId
            cameraParams.config = ConnectionSchema.cloneValue(root.cameraConfig || ({}))
            return cameraParams
        }
        return ConnectionSchema.buildParams(
                    root.connectionType, root.currentDescriptor,
                    root.formValues, root.extensionValues)
    }

    function refreshConnectionParams() {
        if (!root.stateReady)
            return
        var next = root.buildConnectionParams()
        if (ConnectionSchema.canonicalValue(root.connectionParams || ({}))
                === ConnectionSchema.canonicalValue(next))
            return
        root.updatingParams = true
        root.connectionParams = next
        root.updatingParams = false
    }

    function refreshCameraParamsIfNeeded() {
        if (!root.stateReady || root.ingestingParams || root.updatingParams
                || root.connectionType !== "camera")
            return
        root.refreshConnectionParams()
    }

    function effectiveConnectionParams() {
        var base = root.connectionParams
        if (!base || typeof base !== "object")
            base = root.buildConnectionParams()
        base = ConnectionSchema.cloneValue(base)
        if (root.connectionType === "camera")
            return base
        if (root.connMgr && typeof root.connMgr.normalizeConnectionParameters === "function") {
            var normalized = root.connMgr.normalizeConnectionParameters(
                        root.connectionType, base)
            if (normalized && typeof normalized === "object") {
                base = ConnectionSchema.mergeNormalized(
                            base, normalized, root.currentDescriptor,
                            root.extensionValues, root.connectionType)
            }
        } else if (root.currentDescriptor) {
            base = ConnectionSchema.fillDefaults(base, root.currentDescriptor)
        }
        base.type = root.connectionType
        return base
    }

    function loadStateForParams(type, params, captureSnapshot) {
        var descriptor = ConnectionSchema.descriptorFor(
                    root.connMgr, type, root.industrialProtocolsEnabled)
        root.ingestingParams = true
        root.connectionType = type
        root.stateConnectionType = type
        if (type === "camera") {
            root.cameraProviderId = String(params.pluginId || params.providerId || "").trim()
            root.cameraDeviceId = params.deviceId || ""
            root.cameraConfig = params.config && typeof params.config === "object"
                    && !ConnectionSchema.isArrayLike(params.config)
                    ? ConnectionSchema.cloneValue(params.config) : ({})
            root.formValues = ({})
            root.extensionValues = ConnectionSchema.extensionsFrom(
                        { fields: [] }, params,
                        ["type", "autoConnect", "createdAt", "pluginId",
                         "providerId", "deviceId", "config"])
            root.ingestingParams = false
            root.syncProxies()
            root.formRevision += 1
            root.refreshConnectionParams()
            root.refreshCameraDevices(root.cameraDeviceId)
        } else {
            var serialField = ConnectionSchema.serialPortField(descriptor)
            if (serialField) {
                var preferred = ConnectionSchema.hasOwn(params, String(serialField.key))
                        && params[serialField.key] !== undefined
                        && params[serialField.key] !== null
                        ? String(params[serialField.key]) : ""
                root.refreshSerialPorts(preferred)
            }
            root.formValues = ConnectionSchema.formValuesFor(
                        descriptor, params, root.serialPortOptions)
            root.extensionValues = ConnectionSchema.extensionsFrom(descriptor, params)
            root.ingestingParams = false
            root.syncProxies()
            root.formRevision += 1
            root.refreshConnectionParams()
        }
        root.rebuildFieldRows()
        root.syncFieldRowsFromState()
        if (captureSnapshot !== false)
            root.captureSavedSnapshot()
    }

    function stateSnapshotFor(type) {
        if (type === "camera") {
            var cameraParams = ConnectionSchema.cloneValue(root.extensionValues || ({}))
            cameraParams.type = "camera"
            cameraParams.pluginId = root.cameraProviderId
            cameraParams.deviceId = root.cameraDeviceId
            cameraParams.config = ConnectionSchema.cloneValue(root.cameraConfig || ({}))
            return cameraParams
        }
        var descriptor = ConnectionSchema.descriptorFor(
                    root.connMgr, type, root.industrialProtocolsEnabled)
        return ConnectionSchema.buildParams(
                    type, descriptor, root.formValues, root.extensionValues)
    }

    function applyStateForType(type, snapshot) {
        var descriptor = ConnectionSchema.descriptorFor(
                    root.connMgr, type, root.industrialProtocolsEnabled)
        root.ingestingParams = true
        root.connectionType = type
        root.stateConnectionType = type
        if (type === "camera") {
            root.formValues = ({})
            if (root.cameraProviderId === "") {
                var providers = root.cameraMgr && root.cameraMgr.cameraProviders
                        ? root.cameraMgr.cameraProviders : []
                if (providers.length > 0)
                    root.cameraProviderId = String(providers[0].id || "")
            }
            root.ingestingParams = false
            root.syncProxies()
            root.formRevision += 1
            root.refreshConnectionParams()
            root.refreshCameraDevices(root.cameraDeviceId)
            root.rebuildFieldRows()
            root.syncFieldRowsFromState()
            return
        }
        var serialField = ConnectionSchema.serialPortField(descriptor)
        if (serialField) {
            var preferred = snapshot
                    && ConnectionSchema.hasOwn(snapshot, String(serialField.key))
                    && typeof snapshot[String(serialField.key)] === "string"
                    ? String(snapshot[String(serialField.key)]) : ""
            root.refreshSerialPorts(preferred)
        }
        var nextForm = {}
        var fieldList = ConnectionSchema.fieldsOf(descriptor)
        for (var i = 0; i < fieldList.length; ++i) {
            var field = fieldList[i]
            if (!field || field.key === undefined)
                continue
            var key = String(field.key)
            if (snapshot !== null && snapshot !== undefined
                    && ConnectionSchema.hasOwn(snapshot, key)
                    && ConnectionSchema.isFieldCompatible(field, snapshot[key])) {
                nextForm[key] = ConnectionSchema.coerceFormValue(field, snapshot[key])
            } else {
                nextForm[key] = ConnectionSchema.defaultForField(
                            field, root.serialPortOptions)
            }
        }
        root.formValues = nextForm
        root.ingestingParams = false
        root.syncProxies()
        root.formRevision += 1
        root.refreshConnectionParams()
        root.rebuildFieldRows()
        root.syncFieldRowsFromState()
    }

    function switchToType(type) {
        var next = String(type || "")
        if (next === "" || next === root.stateConnectionType)
            return
        var snapshot = root.stateSnapshotFor(root.stateConnectionType)
        root.applyStateForType(next, snapshot)
    }

    function selectConnectionType(type) {
        root.switchToType(type)
    }

    function ingestExternalParams(params) {
        if (!params || typeof params !== "object"
                || ConnectionSchema.isArrayLike(params))
            return
        if (root.ingestingParams || root.updatingParams)
            return
        var type = params.type !== undefined && String(params.type) !== ""
                ? String(params.type) : root.connectionType
        root.ingestingParams = true
        root.connectionType = type
        root.stateConnectionType = type
        if (type === "camera") {
            root.cameraProviderId = String(
                        params.pluginId || params.providerId
                        || root.cameraProviderId).trim()
            if (params.deviceId !== undefined)
                root.cameraDeviceId = params.deviceId
            root.cameraConfig = params.config && typeof params.config === "object"
                    && !ConnectionSchema.isArrayLike(params.config)
                    ? ConnectionSchema.cloneValue(params.config) : ({})
            root.formValues = ({})
            root.extensionValues = ConnectionSchema.extensionsFrom(
                        { fields: [] }, params,
                        ["type", "autoConnect", "createdAt", "pluginId",
                         "providerId", "deviceId", "config"])
        } else {
            var descriptor = ConnectionSchema.descriptorFor(
                        root.connMgr, type, root.industrialProtocolsEnabled)
            var serialField = ConnectionSchema.serialPortField(descriptor)
            if (serialField) {
                var preferred = ConnectionSchema.hasOwn(params, String(serialField.key))
                        ? String(params[serialField.key]) : ""
                root.refreshSerialPorts(preferred)
            }
            root.formValues = ConnectionSchema.formValuesFor(
                        descriptor, params, root.serialPortOptions)
            root.extensionValues = ConnectionSchema.extensionsFrom(descriptor, params)
        }
        if (params.autoConnect !== undefined)
            root.autoConnect = params.autoConnect === true
        root.ingestingParams = false
        root.syncProxies()
        root.formRevision += 1
        root.refreshConnectionParams()
        root.rebuildFieldRows()
        root.syncFieldRowsFromState()
    }

    // 去掉用户顺带输入的 .json 后缀（可重复、大小写不敏感），只保留基础名
    function stripJsonSuffix(value) {
        return String(value || "").trim().replace(/(?:\.json)+$/i, "")
    }

    // 规范化配置文件名：基础名自动补 .json、拒绝空名与路径分隔符
    function normalizedFileName() {
        const base = root.stripJsonSuffix(fileNameField.text)
        if (base === "" || base.indexOf("/") >= 0 || base.indexOf("\\") >= 0)
            return ""
        return base + ".json"
    }

    function normalizedSnapshotFileName() {
        const base = root.stripJsonSuffix(root.fileName)
        if (base === "" || base.indexOf("/") >= 0 || base.indexOf("\\") >= 0)
            return ""
        return base + ".json"
    }

    function configurationSnapshot() {
        return JSON.stringify({
            fileName: root.normalizedSnapshotFileName(),
            autoConnect: root.autoConnect,
            params: root.connectionParams
        })
    }

    function captureSavedSnapshot() {
        root.savedSnapshot = root.configurationSnapshot()
    }

    function validationError() {
        if (!root.connMgr)
            return Language.text("连接管理器不可用")
        var params = root.effectiveConnectionParams()
        if (typeof root.connMgr.validateConnectionParameters === "function") {
            var result = root.connMgr.validateConnectionParameters(
                        root.connectionType, params)
            if (result && typeof result === "object") {
                if (result.ok === true)
                    return ""
                if (result.code !== undefined && String(result.code) !== "")
                    return ConnectionSchema.validationMessage(
                                result, root.currentDescriptor,
                                Language.language, Language.text)
                var message = result.error !== undefined && String(result.error) !== ""
                        ? String(result.error) : String(result.message || "")
                return message === "" ? Language.text("连接参数无效")
                                      : Language.status(message)
            }
            if (typeof result === "string")
                return result === "" ? "" : Language.status(result)
        }
        if (typeof root.connMgr.validateParameters === "function") {
            var error = root.connMgr.validateParameters(root.connectionType, params)
            return error === undefined || error === null || String(error) === ""
                    ? "" : Language.status(String(error))
        }
        return Language.text("连接管理器不可用")
    }

    // 保存当前配置：先校验参数与文件名，再写盘，最后才替换运行时连接；
    // 任一步失败都不会改动已有连接，也不会留下半套状态
    function applySettings() {
        var name = root.normalizedFileName()
        if (name === "") {
            Logger.setStatus(Language.text("连接名称不能为空，且不能包含路径分隔符"))
            return false
        }
        var connName = name.replace(/\.json$/, "")
        var effective = root.effectiveConnectionParams()
        var fileParams = ConnectionSchema.cloneValue(effective)
        fileParams.autoConnect = root.autoConnect

        // 1. 参数校验（相机分支校验管理器是否存在，其它分支走描述符校验）
        if (root.connectionType === "camera") {
            if (!root.cameraMgr) {
                Logger.setStatus(Language.text("相机管理器不可用"))
                return false
            }
        } else {
            var paramError = root.validationError()
            if (paramError !== "") {
                Logger.setStatus(paramError)
                return false
            }
        }

        var previousName = root.originalFileName
        var renaming = previousName !== "" && previousName !== name
        if (previousName !== name) {
            if (root.connectionFileExists(name)) {
                Logger.setStatus(Language.text("目标连接配置已存在：") + root.stripJsonSuffix(name))
                return false
            }
            if (root.runtimeConnectionExists(connName, root.connectionType)) {
                Logger.setStatus(Language.text("目标连接名称已被占用：") + connName)
                return false
            }
        }

        var previousPath = previousName !== ""
                ? FileConfig.connDir() + "/" + previousName : ""
        var path = FileConfig.connDir() + "/" + name
        var previousRaw = previousPath !== "" && root.connectionFileExists(previousName)
                ? FileConfig.readFile(previousPath) : ""
        var previousParams = null
        if (previousRaw !== "") {
            try { previousParams = JSON.parse(previousRaw) } catch (previousError) {}
        }
        var targetRaw = (previousName === name && previousRaw !== "")
                ? previousRaw
                : (root.connectionFileExists(name) ? FileConfig.readFile(path) : "")

        // 保留已有 createdAt，避免每次保存重新生成导致连接列表排序跳动
        if (!fileParams.createdAt && targetRaw !== "") {
            try {
                var existing = JSON.parse(targetRaw)
                if (existing && existing.createdAt)
                    fileParams.createdAt = existing.createdAt
            } catch (e) {
            }
        }
        if (!fileParams.createdAt && previousParams && previousParams.createdAt)
            fileParams.createdAt = previousParams.createdAt
        if (!fileParams.createdAt)
            fileParams.createdAt = Date.now()

        // 2. 写盘：失败时运行时连接保持原样
        if (!FileConfig.writeFile(path, JSON.stringify(fileParams, null, 2))) {
            Logger.logError(Language.text("连接配置写入失败：") + path)
            return false
        }
        root.fileName = name

        // 3. 替换运行时对象。同名保存先移走旧实例；改名保存保留旧实例，
        //    待新文件与新实例都成功后再清理旧文件，失败时可完整回滚
        var replacedRuntime = (previousName === "" || previousName === name)
                && root.runtimeConnectionExists(connName, root.connectionType)
        if (replacedRuntime)
            root.removeRuntimeConnection(connName)
        var runtime = null
        var runtimeError = ""
        if (root.connectionType === "camera") {
            runtime = root.cameraMgr.createCamera(
                connName,
                root.cameraProviderId,
                root.cameraDeviceId,
                effective.config || {})
            if (!runtime) {
                runtimeError = root.cameraMgr.lastError
            }
        } else {
            if (!root.connMgr
                    || typeof root.connMgr.createConnection !== "function") {
                runtimeError = Language.text("连接管理器不可用")
            } else {
                runtime = root.connMgr.createConnection(
                    connName, root.connectionType, effective)
                if (!runtime)
                    runtimeError = root.connMgr.lastError || Language.text("连接创建失败")
            }
        }

        if (!runtime) {
            if (previousName === name && previousRaw !== "")
                FileConfig.writeFile(path, previousRaw)
            else
                FileConfig.deleteFile(path)
            if (replacedRuntime)
                root.restoreRuntimeConnection(connName, previousParams)
            Logger.setStatus(runtimeError || Language.text("连接创建失败"))
            return false
        }

        // 4. 改名保存：先删旧文件，删除失败则回滚新文件与新实例
        if (renaming) {
            var oldConnName = previousName.replace(/\.json$/, "")
            if (!FileConfig.deleteFile(previousPath)) {
                root.removeRuntimeConnection(connName)
                FileConfig.deleteFile(path)
                Logger.logError(Language.text("连接配置删除失败：") + previousPath)
                return false
            }
            root.removeRuntimeConnection(oldConnName)
        }
        root.originalFileName = name
        root.captureSavedSnapshot()
        root.saved(root.connectionIndex, root.fileName, JSON.stringify(fileParams))
        return true
    }

    function deleteSelectedConnection() {
        var savedName = root.originalFileName !== ""
                ? root.originalFileName : root.normalizedFileName()
        if (savedName === "")
            return
        var savedPath = FileConfig.connDir() + "/" + savedName
        // 以配置文件里记录的类型为准，避免改了页签后删错管理器
        var storedType = root.connectionType
        if (root.connectionFileExists(savedName)) {
            var stored = FileConfig.readFile(savedPath)
            if (stored !== "") {
                try {
                    var parsed = JSON.parse(stored)
                    if (parsed && parsed.type)
                        storedType = String(parsed.type)
                } catch (error) {
                    // 文件损坏时沿用当前页签类型
                }
            }
            if (!FileConfig.deleteFile(savedPath)) {
                Logger.logError(Language.text("连接配置删除失败：") + savedPath)
                return   // 删盘失败保留运行时连接与列表行，避免半状态/重启复活
            }
        }
        var connName = savedName.replace(/\.json$/, "")
        if (storedType === "camera") {
            if (root.cameraMgr && typeof root.cameraMgr.removeCamera === "function")
                root.cameraMgr.removeCamera(connName)
            if (root.connMgr && typeof root.connMgr.removeConnection === "function")
                root.connMgr.removeConnection(connName)
        } else {
            if (root.connMgr && typeof root.connMgr.removeConnection === "function")
                root.connMgr.removeConnection(connName)
            if (root.cameraMgr && typeof root.cameraMgr.removeCamera === "function")
                root.cameraMgr.removeCamera(connName)
        }
        root.originalFileName = ""
        root.deleted(root.connectionIndex)
    }

    // 连接/断开当前配置。未保存的新建草稿没有对应配置文件，不能建立运行时连接，
    // 否则会留下重启后消失、切换列表后仍残留的孤儿对象。
    function toggleConnection() {
        if (root.originalFileName === "" && !root.liveConnected) {
            Logger.setStatus(Language.text("请先保存连接配置后再建立连接"))
            return false
        }
        var cn = root.persistedFileName.replace(/\.json$/, "")
        if (root.connectionType === "camera") {
            if (!root.cameraMgr
                    || typeof root.cameraMgr.cameraInfo !== "function"
                    || typeof root.cameraMgr.createCamera !== "function"
                    || typeof root.cameraMgr.connectCamera !== "function"
                    || typeof root.cameraMgr.disconnectCamera !== "function") {
                Logger.setStatus(Language.text("相机管理器不可用"))
                return false
            }
            // 相机连接/断开必须走 CameraManager 的异步 API，
            // 不能直接调用采集线程里的相机对象
            var info = root.cameraMgr.cameraInfo(cn) || ({})
            if (info.available !== true) {
                var created = root.cameraMgr.createCamera(
                            cn, root.cameraProviderId, root.cameraDeviceId,
                            root.cameraConfig || {})
                if (!created) {
                    Logger.setStatus(root.cameraMgr.lastError
                                     || Language.text("连接创建失败"))
                    return false
                }
                info = root.cameraMgr.cameraInfo(cn) || ({})
            }
            if (info.connected === true)
                root.cameraMgr.disconnectCamera(cn)
            else
                root.cameraMgr.connectCamera(cn)
            return true
        }
        if (!root.connMgr
                || typeof root.connMgr.connection !== "function"
                || typeof root.connMgr.createConnection !== "function") {
            Logger.setStatus(Language.text("连接管理器不可用"))
            return false
        }
        var c = root.connMgr.connection(cn)
        if (!c) {
            c = root.connMgr.createConnection(
                        cn, root.connectionType, root.effectiveConnectionParams())
            if (!c) {
                Logger.setStatus(root.connMgr.lastError || Language.text("连接创建失败"))
                return false
            }
        }
        if (c.connected) c.disconnect()
        else c.connect()
        return true
    }

    // 串口候选：优先用管理器枚举到的真实端口，并保留已保存的自定义端口
    function refreshSerialPorts(current) {
        var detected = (root.connMgr && root.connMgr.serialPorts)
                ? root.connMgr.serialPorts() : []
        var ports = []
        if (detected) {
            for (var index = 0; index < detected.length; ++index) {
                var port = String(detected[index] === undefined
                                  || detected[index] === null
                                  ? "" : detected[index]).trim()
                if (port !== "" && ports.indexOf(port) < 0)
                    ports.push(port)
            }
        }
        var preferred = String(current === undefined || current === null
                               ? "" : current).trim()
        if (preferred !== "" && ports.indexOf(preferred) < 0)
            ports.unshift(preferred)
        if (ports.length === 0)
            ports = [Qt.platform.os === "windows" ? "COM1" : "/dev/ttyS0"]
        root.serialPortOptions = ports
        return ports
    }

    function selectSerialPort(value) {
        const port = String(value === undefined || value === null
                            ? "" : value).trim()
        const ports = root.refreshSerialPorts(port)
        var serialField = ConnectionSchema.serialPortField(root.currentDescriptor)
        if (serialField)
            root.setFieldValue(String(serialField.key || "port"), port)
        return ports
    }

    function selectBaudRate(value) {
        const numeric = Number(value)
        const normalized = isFinite(numeric) && numeric > 0
                ? Math.floor(numeric) : 115200
        if (ConnectionSchema.fieldByKey(root.currentDescriptor, "baudRate"))
            root.setFieldValue("baudRate", normalized)
    }

    function refreshSerialPortsKeepingSelection() {
        const serialField = ConnectionSchema.serialPortField(root.currentDescriptor)
        const key = serialField ? String(serialField.key || "") : ""
        const current = key !== "" ? root.textFieldValue(key) : ""
        return root.refreshSerialPorts(current)
    }

    Connections {
        target: root.cameraMgr
        ignoreUnknownSignals: true
        function onCameraStateChanged(cameraName) { root.cameraRevision += 1 }
    }

    Connections {
        target: root.connMgr
        ignoreUnknownSignals: true
        function onConnectionsChanged() { root.connectionRevision += 1 }
        function onConnectionStateChanged(connectionName) {
            root.connectionRevision += 1
        }
    }

    Connections {
        target: root.cameraMgr
        ignoreUnknownSignals: true
        function onDevicesEnumerated(providerId, devices, error) {
            if (providerId !== root.cameraProviderId)
                return
            root.cameraDevices = devices || []
            root.cameraStatus = error || ""
            const preferred = root.pendingCameraDeviceId
            root.pendingCameraDeviceId = ""
            if (preferred !== "" && root.deviceIndex(preferred) >= 0) {
                root.cameraDeviceId = preferred
            } else if (root.cameraDevices.length > 0) {
                root.cameraDeviceId = root.cameraDevices[0].id
            } else {
                root.cameraDeviceId = ""
            }
        }
    }

    Component.onCompleted: {
        root.fieldRowsReady = true
        root.initializeState()
        Logger.setStatus("连接设置初始化完成")
        refreshCameraDevices(cameraDeviceId)
    }

    function initializeState() {
        root.stateReady = false
        root.ingestingParams = true
        var type = root.connectionType === "" ? "serial" : root.connectionType
        var descriptor = ConnectionSchema.descriptorFor(
                    root.connMgr, type, root.industrialProtocolsEnabled)
        root.stateConnectionType = type
        if (type === "camera") {
            root.formValues = ({})
            root.extensionValues = ({})
        } else {
            root.refreshSerialPorts("")
            root.formValues = ConnectionSchema.formValuesFor(
                        descriptor, {}, root.serialPortOptions)
            root.extensionValues = ({})
        }
        root.ingestingParams = false
        root.syncProxies()
        root.formRevision += 1
        root.stateReady = true
        root.refreshConnectionParams()
        root.rebuildFieldRows()
        root.syncFieldRowsFromState()
        root.captureSavedSnapshot()
    }

    // 重置所有参数到当前描述符默认值（新建草稿 / 删除后回到串口默认）
    function resetParams() {
        root.ingestingParams = true
        root.connectionType = "serial"
        root.stateConnectionType = "serial"
        var descriptor = ConnectionSchema.descriptorFor(
                    root.connMgr, "serial", root.industrialProtocolsEnabled)
        root.refreshSerialPorts("")
        root.formValues = ConnectionSchema.formValuesFor(
                    descriptor, {}, root.serialPortOptions)
        root.extensionValues = ({})
        root.cameraConfig = ({})
        var providers = root.cameraMgr && root.cameraMgr.cameraProviders
                ? root.cameraMgr.cameraProviders : []
        root.cameraProviderId = providers.length > 0
                ? String(providers[0].id || "") : ""
        root.cameraDeviceId = ""
        root.cameraDevices = []
        root.cameraStatus = ""
        root.autoConnect = false
        root.ingestingParams = false
        root.syncProxies()
        root.formRevision += 1
        root.refreshConnectionParams()
        root.rebuildFieldRows()
        root.syncFieldRowsFromState()
        root.captureSavedSnapshot()
    }

    // 从参数对象加载配置到通用表单；未知扩展键原样保留
    function loadParams(params) {
        if (!params || !params.type)
            return
        root.autoConnect = params.autoConnect === true
        root.loadStateForParams(String(params.type), params, true)
    }

    // 探测本机默认端口上的设备模拟器，命中后直接填入连接参数
    function detectDeviceSimulator() {
        if (!root.connMgr)
            return false
        const found = root.connMgr.probeTcpPort("127.0.0.1", 15020, 300)
        if (!found) {
            Logger.setStatus(Language.text("未检测到设备模拟器（默认端口 15020）"))
            return false
        }
        root.selectConnectionType("modbusTcp")
        root.ipAddress = "127.0.0.1"
        root.tcpPort = 15020
        root.slaveId = 1
        Logger.setStatus(Language.text("检测到设备模拟器，已填入 127.0.0.1:15020"))
        return true
    }

    function providerIndex(providerId) {
        var providers = cameraMgr && cameraMgr.cameraProviders
                ? cameraMgr.cameraProviders : []
        for (var i = 0; i < providers.length; i++) {
            if (providers[i].id === providerId) return i
        }
        return 0
    }

    function deviceIndex(deviceId) {
        for (var i = 0; i < cameraDevices.length; i++) {
            if (cameraDevices[i].id === deviceId) return i
        }
        return -1
    }

    function refreshCameraDevices(preferredDeviceId) {
        if (!cameraMgr) {
            cameraDevices = []
            cameraStatus = Language.text("相机管理器不可用")
            return
        }
        pendingCameraDeviceId = preferredDeviceId || ""
        if (String(cameraProviderId || "").trim() === "") {
            cameraDevices = []
            cameraStatus = Language.text("没有发现相机插件")
            return
        }
        cameraStatus = Language.text("正在扫描相机...")
        if (!cameraMgr.refreshDevicesForProvider(cameraProviderId)) {
            cameraStatus = cameraMgr.lastError
            if (cameraStatus === "")
                cameraStatus = Language.text("相机设备枚举进行中，请稍后再试")
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Label {
                Layout.fillWidth: true
                text: root.detailTitle
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSubtitle
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            FluentStatusPill {
                status: root.liveBusy ? "busy" : root.liveConnected ? "ok" : "idle"
                text: root.statusSummary
            }
            FluentTag {
                text: root.protocolLabel
                tone: "accent"
            }
        }

        ScrollView {
            id: settingsScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical: FluentScrollBar { }

            ColumnLayout {
                width: Math.min(600, Math.max(0, settingsScroll.availableWidth - 10))
                spacing: 16

                FluentDetailSection {
                    title: Language.text("连接参数")

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        FormLabel { text: Language.text("协议") }
                        FluentComboBox {
                            id: protocolBox
                            objectName: "connectionProtocolCombo"
                            Layout.preferredWidth: Theme.fieldMediumWidth
                            Layout.maximumWidth: Theme.fieldMediumWidth
                            Layout.preferredHeight: 32
                            model: root.protocolOptions
                            textRole: "label"
                            valueRole: "type"
                            Binding on currentIndex {
                                value: root.protocolIndex(root.connectionType)
                                restoreMode: Binding.RestoreBindingOrValue
                            }
                            onActivated: function(index) {
                                if (index < 0 || index >= root.protocolOptions.length)
                                    return
                                root.selectConnectionType(
                                            root.protocolOptions[index].type)
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }

                    // 描述符驱动通用字段：text/password/number/boolean/select/serialPort
                    ColumnLayout {
                        id: fieldsContainer
                        Layout.fillWidth: true
                        spacing: 9
                        visible: root.fieldRowCount > 0
                    }

                    Component {
                        id: fieldRowComponent
                        ColumnLayout {
                            id: fieldRow
                            property var field: ({})
                            property string fieldKey: ""
                            property bool active: true
                            property bool ready: false

                            readonly property string fieldType:
                                ConnectionSchema.fieldType(fieldRow.field)
                            readonly property string labelText:
                                ConnectionSchema.fieldLabel(
                                    fieldRow.field, Language.language, Language.text)
                            readonly property string helpText:
                                ConnectionSchema.fieldHelp(
                                    fieldRow.field, Language.language, Language.text)
                            readonly property string tooltipText:
                                ConnectionSchema.fieldTooltip(
                                    fieldRow.field, Language.language, Language.text)
                            readonly property bool requiredField: field.required === true
                            readonly property bool isBoolean: fieldType === "boolean"
                            readonly property bool isNumber: fieldType === "number"
                            readonly property bool isSelect: fieldType === "select"
                            readonly property bool isPassword: fieldType === "password"
                            readonly property bool isSerialPort: fieldType === "serialPort"
                            readonly property var optionValues:
                                ConnectionSchema.optionValues(fieldRow.field)
                            readonly property var optionLabels:
                                ConnectionSchema.optionLabels(
                                    fieldRow.field, Language.language, Language.text)
                            readonly property var suggestionValues:
                                ConnectionSchema.suggestionValues(fieldRow.field)
                            readonly property bool numberUsesCombo:
                                isNumber && field.editable === true
                                && suggestionValues.length > 0
                            readonly property bool textUsesCombo:
                                !isBoolean && !isNumber && !isSelect && !isSerialPort
                                && !isPassword && field.editable === true
                                && suggestionValues.length > 0
                            readonly property bool selectEditable:
                                isSelect && field.editable === true
                            readonly property int selectedIndex:
                                ConnectionSchema.optionIndex(
                                    fieldRow.field,
                                    root.fieldValue(fieldRow.fieldKey))
                            readonly property bool integerField: field.integer === true
                            readonly property real minValue:
                                field.min !== undefined && field.min !== null
                                ? Number(field.min) : -2147483647
                            readonly property real maxValue:
                                field.max !== undefined && field.max !== null
                                ? Number(field.max) : 2147483647
                            readonly property real controlWidth: {
                                if (isBoolean)
                                    return 0
                                if (isNumber)
                                    return numberUsesCombo ? Theme.fieldShortWidth
                                                           : Theme.fieldNumericWidth
                                if (isSelect) {
                                    var longest = 0
                                    for (var i = 0; i < optionLabels.length; ++i)
                                        longest = Math.max(longest,
                                                           String(optionLabels[i]).length)
                                    return longest > 10 ? Theme.fieldMediumWidth
                                                        : Theme.fieldShortWidth
                                }
                                if (isPassword)
                                    return Theme.fieldMediumWidth
                                return Theme.fieldWideWidth
                            }
                            readonly property string controlObjectName:
                                "connectionFieldControl_" + fieldRow.fieldKey

                            function syncInitialValues() {
                                var textValue = root.textFieldValue(fieldRow.fieldKey)
                                textControl.text = textValue
                                textSuggestionControl.editText = textValue
                                numberCombo.editText = textValue
                                editableSelectControl.editText = textValue
                                serialPortControl.editText = textValue
                                numberControl.value =
                                        root.numberFieldValue(fieldRow.fieldKey)
                                booleanControl.checked =
                                        root.boolFieldValue(fieldRow.fieldKey)
                                selectControl.currentIndex = fieldRow.selectedIndex
                            }

                            function refreshFromState() {
                                var wasReady = fieldRow.ready
                                fieldRow.ready = false
                                fieldRow.syncInitialValues()
                                fieldRow.ready = wasReady
                            }

                            objectName: "connectionFieldRow_" + fieldRow.fieldKey
                            Layout.fillWidth: true
                            spacing: 4

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 12

                                RowLayout {
                                    Layout.preferredWidth: root.formLabelWidth
                                    Layout.maximumWidth: root.formLabelWidth
                                    Layout.alignment: Qt.AlignTop
                                    spacing: 3

                                    Label {
                                        id: fieldLabelItem
                                        objectName: "connectionFieldLabel_" + fieldRow.fieldKey
                                        Layout.fillWidth: true
                                        text: fieldRow.labelText
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontBody
                                        verticalAlignment: Text.AlignVCenter
                                        wrapMode: Text.Wrap
                                        maximumLineCount: 2
                                        elide: Text.ElideRight
                                        Accessible.name: fieldRow.labelText
                                        HoverHandler { id: labelHover }
                                        ToolTip.visible: labelHover.hovered
                                                         && fieldRow.tooltipText !== ""
                                        ToolTip.delay: 500
                                        ToolTip.text: fieldRow.tooltipText
                                    }
                                    Label {
                                        objectName: "connectionFieldRequired_" + fieldRow.fieldKey
                                        visible: fieldRow.requiredField
                                        Layout.alignment: Qt.AlignTop
                                        text: "*"
                                        color: Theme.danger
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontBody
                                        font.weight: Font.DemiBold
                                        Accessible.description: Language.text("必填")
                                        HoverHandler { id: requiredHover }
                                        ToolTip.visible: requiredHover.hovered
                                        ToolTip.delay: 350
                                        ToolTip.text: Language.text("必填")
                                    }
                                }

                                FluentSwitch {
                                    id: booleanControl
                                    objectName: fieldRow.isBoolean
                                                ? fieldRow.controlObjectName : ""
                                    visible: fieldRow.isBoolean
                                    Layout.alignment: Qt.AlignVCenter
                                    Binding on checked {
                                        value: root.boolFieldValue(fieldRow.fieldKey)
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onCheckedChanged: {
                                        if (!fieldRow.active || !fieldRow.ready
                                                || !fieldRow.isBoolean)
                                            return
                                        if (root.boolFieldValue(fieldRow.fieldKey) !== checked)
                                            root.setFieldValue(fieldRow.fieldKey, checked)
                                    }
                                    Accessible.name: fieldRow.labelText
                                }

                                FluentTextField {
                                    id: textControl
                                    objectName: (fieldRow.fieldType === "string"
                                                 && !fieldRow.textUsesCombo)
                                                || fieldRow.isPassword
                                                ? fieldRow.controlObjectName : ""
                                    visible: (fieldRow.fieldType === "string"
                                              && !fieldRow.textUsesCombo)
                                             || fieldRow.isPassword
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 80
                                    Layout.maximumWidth: fieldRow.controlWidth
                                    Layout.preferredHeight: 32
                                    echoMode: fieldRow.isPassword
                                              ? TextInput.Password : TextInput.Normal
                                    Binding on text {
                                        value: root.textFieldValue(fieldRow.fieldKey)
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onTextChanged: {
                                        if (!fieldRow.active || !fieldRow.ready
                                                || !((fieldRow.fieldType === "string"
                                                      && !fieldRow.textUsesCombo)
                                                     || fieldRow.isPassword))
                                            return
                                        if (text !== root.textFieldValue(fieldRow.fieldKey))
                                            root.setFieldValue(fieldRow.fieldKey, text)
                                    }
                                    Accessible.name: fieldRow.labelText
                                    HoverHandler { id: textHover }
                                    ToolTip.visible: textHover.hovered
                                                     && fieldRow.tooltipText !== ""
                                    ToolTip.delay: 500
                                    ToolTip.text: fieldRow.tooltipText
                                }

                                FluentComboBox {
                                    id: textSuggestionControl
                                    objectName: fieldRow.textUsesCombo
                                                ? fieldRow.controlObjectName : ""
                                    visible: fieldRow.textUsesCombo
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 80
                                    Layout.maximumWidth: fieldRow.controlWidth
                                    Layout.preferredHeight: 32
                                    model: fieldRow.suggestionValues
                                    editable: true
                                    Binding on editText {
                                        value: root.textFieldValue(fieldRow.fieldKey)
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onEditTextChanged: {
                                        if (!fieldRow.active || !fieldRow.ready
                                                || !fieldRow.textUsesCombo)
                                            return
                                        if (editText !== root.textFieldValue(fieldRow.fieldKey))
                                            root.setFieldValue(fieldRow.fieldKey, editText)
                                    }
                                    onActivated: function(index) {
                                        if (index < 0 || index >= fieldRow.suggestionValues.length)
                                            return
                                        root.setFieldValue(fieldRow.fieldKey,
                                                           fieldRow.suggestionValues[index])
                                    }
                                    Accessible.name: fieldRow.labelText
                                    HoverHandler { id: textComboHover }
                                    ToolTip.visible: textComboHover.hovered
                                                     && fieldRow.tooltipText !== ""
                                    ToolTip.delay: 500
                                    ToolTip.text: fieldRow.tooltipText
                                }

                                FluentComboBox {
                                    id: numberCombo
                                    objectName: fieldRow.numberUsesCombo
                                                ? (fieldRow.fieldKey === "baudRate"
                                                   ? "connectionSerialBaudRateCombo"
                                                   : fieldRow.controlObjectName)
                                                : ""
                                    visible: fieldRow.numberUsesCombo
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 80
                                    Layout.maximumWidth: fieldRow.controlWidth
                                    Layout.preferredHeight: 32
                                    model: fieldRow.suggestionValues
                                    editable: true
                                    validator: fieldRow.integerField
                                               ? intValidator : doubleValidator
                                    Binding on editText {
                                        value: root.textFieldValue(fieldRow.fieldKey)
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onEditTextChanged: {
                                        if (!fieldRow.active || !fieldRow.ready
                                                || !fieldRow.numberUsesCombo)
                                            return
                                        if (editText !== root.textFieldValue(fieldRow.fieldKey))
                                            root.setFieldValue(fieldRow.fieldKey, editText)
                                    }
                                    onActivated: function(index) {
                                        if (index < 0 || index >= fieldRow.suggestionValues.length)
                                            return
                                        root.setFieldValue(fieldRow.fieldKey,
                                                           fieldRow.suggestionValues[index])
                                    }
                                    IntValidator {
                                        id: intValidator
                                        bottom: Math.floor(fieldRow.minValue)
                                        top: Math.ceil(fieldRow.maxValue)
                                    }
                                    DoubleValidator {
                                        id: doubleValidator
                                        bottom: fieldRow.minValue
                                        top: fieldRow.maxValue
                                        decimals: 6
                                    }
                                    Accessible.name: fieldRow.labelText
                                    HoverHandler { id: numberComboHover }
                                    ToolTip.visible: numberComboHover.hovered
                                                     && fieldRow.tooltipText !== ""
                                    ToolTip.delay: 500
                                    ToolTip.text: fieldRow.tooltipText
                                }

                                FluentSpinBox {
                                    id: numberControl
                                    objectName: fieldRow.isNumber
                                                && !fieldRow.numberUsesCombo
                                                ? fieldRow.controlObjectName : ""
                                    visible: fieldRow.isNumber
                                             && !fieldRow.numberUsesCombo
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 72
                                    Layout.maximumWidth: fieldRow.controlWidth
                                    Layout.preferredHeight: 32
                                    from: fieldRow.minValue
                                    to: fieldRow.maxValue
                                    stepSize: fieldRow.integerField ? 1 : 0.1
                                    editable: true
                                    Connections {
                                        target: root
                                        function onFormRevisionChanged() {
                                            if (!fieldRow.active || !fieldRow.ready)
                                                return
                                            var next = root.numberFieldValue(
                                                        fieldRow.fieldKey)
                                            if (!ConnectionSchema.sameValue(
                                                        numberControl.value, next))
                                                numberControl.value = next
                                        }
                                    }
                                    onValueChanged: {
                                        if (!fieldRow.active || !fieldRow.ready
                                                || !fieldRow.isNumber
                                                || fieldRow.numberUsesCombo)
                                            return
                                        if (root.ingestingParams || root.syncingState)
                                            return
                                        if (!ConnectionSchema.sameValue(
                                                    value,
                                                    root.fieldValue(fieldRow.fieldKey)))
                                            root.setFieldValue(fieldRow.fieldKey, value)
                                    }
                                    Accessible.name: fieldRow.labelText
                                    HoverHandler { id: numberHover }
                                    ToolTip.visible: numberHover.hovered
                                                     && fieldRow.tooltipText !== ""
                                    ToolTip.delay: 500
                                    ToolTip.text: fieldRow.tooltipText
                                }

                                FluentComboBox {
                                    id: selectControl
                                    objectName: fieldRow.isSelect
                                                && !fieldRow.selectEditable
                                                ? fieldRow.controlObjectName : ""
                                    visible: fieldRow.isSelect
                                             && !fieldRow.selectEditable
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 80
                                    Layout.maximumWidth: fieldRow.controlWidth
                                    Layout.preferredHeight: 32
                                    model: fieldRow.optionLabels
                                    Binding on currentIndex {
                                        value: fieldRow.selectedIndex
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onActivated: function(index) {
                                        if (index < 0
                                                || index >= fieldRow.optionValues.length)
                                            return
                                        root.setFieldValue(
                                                    fieldRow.fieldKey,
                                                    fieldRow.optionValues[index])
                                    }
                                    onCurrentIndexChanged: {
                                        if (!fieldRow.active || !fieldRow.ready
                                                || !fieldRow.isSelect
                                                || fieldRow.selectEditable
                                                || currentIndex < 0
                                                || currentIndex >= fieldRow.optionValues.length)
                                            return
                                        var option = fieldRow.optionValues[currentIndex]
                                        if (!ConnectionSchema.sameValue(
                                                    option,
                                                    root.fieldValue(fieldRow.fieldKey)))
                                            root.setFieldValue(fieldRow.fieldKey, option)
                                    }
                                    Accessible.name: fieldRow.labelText
                                    HoverHandler { id: selectHover }
                                    ToolTip.visible: selectHover.hovered
                                                     && fieldRow.tooltipText !== ""
                                    ToolTip.delay: 500
                                    ToolTip.text: fieldRow.tooltipText
                                }

                                FluentComboBox {
                                    id: editableSelectControl
                                    objectName: fieldRow.selectEditable
                                                ? fieldRow.controlObjectName : ""
                                    visible: fieldRow.isSelect
                                             && fieldRow.selectEditable
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 80
                                    Layout.maximumWidth: fieldRow.controlWidth
                                    Layout.preferredHeight: 32
                                    model: fieldRow.optionLabels
                                    editable: true
                                    Binding on editText {
                                        value: root.textFieldValue(fieldRow.fieldKey)
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onEditTextChanged: {
                                        if (!fieldRow.active || !fieldRow.ready
                                                || !fieldRow.isSelect
                                                || !fieldRow.selectEditable)
                                            return
                                        if (editText !== root.textFieldValue(fieldRow.fieldKey))
                                            root.setFieldValue(
                                                        fieldRow.fieldKey,
                                                        ConnectionSchema.coerceSelectValue(
                                                            fieldRow.field, editText))
                                    }
                                    onActivated: function(index) {
                                        if (index < 0
                                                || index >= fieldRow.optionValues.length)
                                            return
                                        root.setFieldValue(
                                                    fieldRow.fieldKey,
                                                    fieldRow.optionValues[index])
                                    }
                                    Accessible.name: fieldRow.labelText
                                    HoverHandler { id: editableSelectHover }
                                    ToolTip.visible: editableSelectHover.hovered
                                                     && fieldRow.tooltipText !== ""
                                    ToolTip.delay: 500
                                    ToolTip.text: fieldRow.tooltipText
                                }

                                RowLayout {
                                    visible: fieldRow.isSerialPort
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    Layout.maximumWidth: Theme.fieldWideWidth
                                    spacing: 6

                                    FluentComboBox {
                                        id: serialPortControl
                                        objectName: fieldRow.isSerialPort
                                                    ? (fieldRow.fieldKey === "port"
                                                       ? "connectionSerialPortCombo"
                                                       : fieldRow.controlObjectName)
                                                    : ""
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 72
                                        Layout.preferredWidth: Theme.fieldWideWidth
                                        Layout.preferredHeight: 32
                                        model: root.serialPortOptions
                                        editable: fieldRow.field.editable !== false
                                        Binding on editText {
                                            value: root.textFieldValue(fieldRow.fieldKey)
                                            restoreMode: Binding.RestoreBindingOrValue
                                        }
                                        onEditTextChanged: {
                                            if (!fieldRow.active || !fieldRow.ready
                                                    || !fieldRow.isSerialPort)
                                                return
                                            if (editText !== root.textFieldValue(fieldRow.fieldKey))
                                                root.setFieldValue(fieldRow.fieldKey, editText)
                                        }
                                        onActivated: function(index) {
                                            if (index < 0
                                                    || index >= root.serialPortOptions.length)
                                                return
                                            root.setFieldValue(
                                                        fieldRow.fieldKey,
                                                        String(root.serialPortOptions[index]))
                                        }
                                        Accessible.name: fieldRow.labelText
                                        HoverHandler { id: serialHover }
                                        ToolTip.visible: serialHover.hovered
                                                         && fieldRow.tooltipText !== ""
                                        ToolTip.delay: 350
                                        ToolTip.text: fieldRow.tooltipText
                                    }
                                    FluentButton {
                                        objectName: fieldRow.isSerialPort
                                                    ? (fieldRow.fieldKey === "port"
                                                       ? "connectionSerialPortRefreshButton"
                                                       : "connectionFieldRefresh_"
                                                         + fieldRow.fieldKey)
                                                    : ""
                                        visible: fieldRow.isSerialPort
                                                 && fieldRow.field.refreshable !== false
                                        compact: true
                                        kind: "subtle"
                                        iconName: "refresh"
                                        ToolTip.text: Language.text("重新探测串口端口")
                                        ToolTip.delay: 350
                                        onClicked: root.refreshSerialPortsKeepingSelection()
                                    }
                                }
                            }

                            Label {
                                objectName: "connectionFieldHelp_" + fieldRow.fieldKey
                                visible: fieldRow.helpText !== ""
                                Layout.leftMargin: root.formLabelWidth + 12
                                Layout.fillWidth: true
                                text: fieldRow.helpText
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.Wrap
                            }
                        }
                    }

                    // 相机参数 —— 选择相机插件与设备（保留专用分支）
                    GridLayout {
                        id: cameraGrid
                        Layout.fillWidth: true
                        visible: root.connectionType === "camera"
                        readonly property bool singleColumn:
                            width > 0 && width < 560
                        columns: singleColumn ? 1 : 3
                        rowSpacing: 10
                        columnSpacing: 12

                        FormLabel { text: Language.text("相机插件") }
                        FluentComboBox {
                            id: cameraProviderBox
                            Layout.fillWidth: cameraGrid.singleColumn
                            Layout.preferredWidth: Math.min(
                                                      Theme.fieldMediumWidth,
                                                      cameraGrid.width)
                            Layout.maximumWidth: cameraGrid.singleColumn
                                                 ? cameraGrid.width
                                                 : Theme.fieldMediumWidth
                            Layout.preferredHeight: 32
                            model: root.cameraMgr ? root.cameraMgr.cameraProviders : []
                            textRole: "name"
                            valueRole: "id"
                            currentIndex: root.providerIndex(root.cameraProviderId)
                            onActivated: {
                                root.cameraProviderId = currentValue
                                root.cameraDeviceId = ""
                                root.refreshCameraDevices("")
                            }
                        }
                        FluentButton {
                            Layout.preferredWidth: 72
                            Layout.preferredHeight: 32
                            compact: true
                            kind: "subtle"
                            label: Language.text("刷新")
                            iconName: "refresh"
                            available: !root.cameraMgr
                                       || root.cameraMgr.enumeratingProviderId === ""
                            onClicked: root.refreshCameraDevices(root.cameraDeviceId)
                        }

                        FormLabel { text: Language.text("设备") }
                        FluentComboBox {
                            id: cameraDeviceBox
                            Layout.fillWidth: cameraGrid.singleColumn
                            Layout.preferredWidth: Math.min(
                                                      Theme.fieldWideWidth,
                                                      cameraGrid.width)
                            Layout.maximumWidth: cameraGrid.singleColumn
                                                 ? cameraGrid.width
                                                 : Theme.fieldWideWidth
                            Layout.preferredHeight: 32
                            Layout.columnSpan: cameraGrid.singleColumn ? 1 : 2
                            model: root.cameraDevices
                            textRole: "name"
                            valueRole: "id"
                            currentIndex: root.deviceIndex(root.cameraDeviceId)
                            displayText: count > 0 && currentIndex >= 0
                                         ? currentText : Language.text("未发现设备")
                            onActivated: root.cameraDeviceId = currentValue
                        }

                        Label {
                            Layout.columnSpan: cameraGrid.singleColumn ? 1 : 3
                            Layout.fillWidth: true
                            visible: root.cameraStatus !== ""
                            text: Language.status(root.cameraStatus)
                            wrapMode: Text.Wrap
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            color: Theme.warning
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        visible: root.supportsSimulatorProbe
                        spacing: 0

                        Item { Layout.preferredWidth: root.formLabelWidth + 12 }
                        FluentButton {
                            compact: true
                            kind: "subtle"
                            label: Language.text("检测本机模拟器")
                            onClicked: root.detectDeviceSimulator()
                        }
                        Item { Layout.fillWidth: true }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: root.fields.length === 0 && !root.isCamera
                        text: Language.text("当前连接类型没有可编辑参数")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.Wrap
                    }
                }

                FluentDetailSection {
                    title: Language.text("连接选项")
                    Layout.fillWidth: true

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("自动连接")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                        }
                        FluentSwitch {
                            checked: root.autoConnect
                            onToggled: root.autoConnect = checked
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        FormLabel { text: Language.text("连接名称") }
                        FluentTextField {
                            id: fileNameField
                            objectName: "connectionFileNameField"
                            Layout.preferredWidth: Theme.fieldWideWidth
                            Layout.maximumWidth: Theme.fieldWideWidth
                            Layout.preferredHeight: 32
                            placeholderText: Language.text("例如：modbus_1")
                            onTextEdited: root.fileName = text
                            Binding on text {
                                value: root.baseName
                                when: !fileNameField.activeFocus
                                restoreMode: Binding.RestoreNone
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }
                }
            }
        }

        FluentFormFooter {
            objectName: "connectionFooter"
            statusText: root.footerStatusText

            FluentButton {
                compact: true
                label: Language.text("删除")
                kind: "danger"
                objectName: "connectionDeleteButton"
                onClicked: root.deleteSelectedConnection()
            }

            FluentButton {
                compact: true
                label: Language.text("保存")
                iconName: "save"
                kind: "primary"
                objectName: "connectionSaveButton"
                onClicked: root.applySettings()
            }

            FluentButton {
                compact: true
                label: root.liveConnected ? Language.text("断开连接") : Language.text("建立连接")
                kind: root.liveConnected ? "danger" : "secondary"
                objectName: "connectionToggleButton"
                available: root.liveConnected || root.originalFileName !== ""
                onClicked: root.toggleConnection()
            }
        }
    }
}
