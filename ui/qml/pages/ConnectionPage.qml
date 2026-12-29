pragma ComponentBehavior: Bound

import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.core
import "../panels"
import "../components"
import "../logic/ConnectionTypeSchema.js" as ConnectionSchema

// 连接管理视图 —— 管理所有连接配置的列表和详情面板
// 左侧为连接列表侧边栏，右侧为连接配置面板或空状态提示
// 支持新建、选择和切换连接配置
Item {
    id: root

    // 连接管理器对象，从外部传入，用于创建和管理连接实例
    property var connMgr: null
    // 相机管理器对象，从外部传入，用于创建和管理相机实例
    property var cameraMgr: null
    // 相机的连接状态不在 QML 线程，通过 revision 驱动状态点刷新
    property int cameraRevision: 0
    property int connectionRevision: 0
    // 当前选中的连接索引，-1 表示未选中
    property int selectedIndex: -1
    // MainContent 负责统一初始化时关闭自动加载，由 ensureDefaultConnections() 只加载一次
    property bool autoLoadOnCompleted: true

    readonly property int totalConnections: connListModel.count
    readonly property string defaultsSeededKey: "connections.defaultsSeeded"
    readonly property bool industrialProtocolsEnabled: connMgr
            && connMgr.industrialProtocolsEnabled !== undefined
            ? Boolean(connMgr.industrialProtocolsEnabled) : true

    // 连接列表数据模型，存储每个连接的文件名、显示名称和参数
    ListModel { id: connListModel }

    // 从磁盘加载所有已保存的连接配置，创建连接实例并自动连接标记为 autoConnect 的连接
    function loadAllConnections() {
        connListModel.clear()
        var dirPath = FileConfig.connDir()
        var files = FileConfig.listFiles(dirPath)
        if (!files)
            files = []

        var entries = []
        // 遍历配置目录下的所有 JSON 文件
        for (var i = 0; i < files.length; i++) {
            if (!/\.json$/i.test(files[i])) continue
            var path = dirPath + "/" + files[i]
            var jsonStr = FileConfig.readFile(path)
            if (jsonStr === "") continue
            var params = {}
            try { params = JSON.parse(jsonStr) } catch (e) { continue }
            if (!params || Array.isArray(params) || !params.type) continue

            entries.push({
                fileName: files[i],
                displayName: files[i].replace(/\.json$/i, ""),
                paramsJson: jsonStr,
                params: params,
                createdAt: params.createdAt || 0
            })
        }

        // 按创建时间升序排列
        entries.sort(function(a, b) { return a.createdAt - b.createdAt })

        // 磁盘是连接配置的唯一事实源：重建前先清掉运行时旧对象，
        // 避免重复加载时同名创建失败，或列表与运行时出现两套结果
        if (connMgr) {
            var existing = connMgr.connections || []
            var existingNames = []
            for (var existingIndex = 0; existingIndex < existing.length; ++existingIndex)
                existingNames.push(String(existing[existingIndex].name || ""))
            for (var oldIndex = 0; oldIndex < existingNames.length; ++oldIndex) {
                var oldName = existingNames[oldIndex]
                if (oldName === "")
                    continue
                var oldConnection = connMgr.connection(oldName)
                if (oldConnection && oldConnection.disconnect)
                    oldConnection.disconnect()
                connMgr.removeConnection(oldName)
            }
        }

        // 将排序后的连接条目添加到列表模型，并为每个连接创建连接实例
        for (var j = 0; j < entries.length; j++) {
            var e = entries[j]
            connListModel.append({
                fileName: e.fileName,
                displayName: e.displayName,
                paramsJson: e.paramsJson
            })

            var conn = null
            var isCamera = e.params.type === "camera"
            if (isCamera && cameraMgr) {
                var info = cameraMgr.cameraInfo(e.displayName)
                var alreadyAvailable = info && info.available === true
                if (!alreadyAvailable) {
                    var providerId = String(e.params.pluginId || e.params.providerId || "").trim()
                    if (providerId !== "") {
                        conn = cameraMgr.createCamera(
                            e.displayName,
                            providerId,
                            e.params.deviceId || "",
                            e.params.config || {})
                    } else if (cameraMgr) {
                        Logger.setStatus(e.displayName + "：" + Language.text("没有发现相机插件"))
                    }
                }
                // 相机对象在采集线程，自动连接必须走 CameraManager 的异步接口
                if (e.params.autoConnect === true && (alreadyAvailable || conn))
                    cameraMgr.connectCamera(e.displayName)
            } else if (connMgr) {
                conn = connMgr.createConnection(e.displayName, e.params.type, e.params)
                if (conn && e.params.autoConnect === true)
                    conn.connect()
            }
            if (!conn && !isCamera && connMgr && connMgr.lastError !== "")
                Logger.setStatus(e.displayName + "：" + connMgr.lastError)
        }
    }

    // 是否有任何已保存的连接配置（相机或设备）
    function hasConnectionConfigFiles() {
        var files = FileConfig.listFiles(FileConfig.connDir()) || []
        for (var i = 0; i < files.length; ++i) {
            if (/\.json$/i.test(files[i]))
                return true
        }
        return false
    }

    // 首次初始化：把默认连接落盘为普通可编辑配置，再由 loadAllConnections() 建立运行时对象。
    // Setting.json 标记保证用户删除全部连接后重启不会复活默认配置；已有配置文件时不注入。
    function ensureDefaultConnections() {
        if (FileConfig.loadSetting(defaultsSeededKey) !== "1") {
            var seeded = true
            if (!hasConnectionConfigFiles()) {
                var now = Date.now()
                var defaults = [
                    {
                        name: "modbus1",
                        params: {
                            type: "modbusTcp",
                            ip: "127.0.0.1",
                            port: 15020,
                            slaveId: 1,
                            autoConnect: false,
                            createdAt: now
                        }
                    },
                    {
                        name: "serial1",
                        params: {
                            type: "serial",
                            port: "COM1",
                            baudRate: 115200,
                            dataBits: 8,
                            stopBits: "1",
                            parity: "None",
                            autoConnect: false,
                            createdAt: now + 1
                        }
                    }
                ]
                var writtenPaths = []
                for (var i = 0; i < defaults.length; ++i) {
                    var path = FileConfig.connDir() + "/" + defaults[i].name + ".json"
                    writtenPaths.push(path)
                    if (!FileConfig.writeFile(path, JSON.stringify(defaults[i].params, null, 2))) {
                        // 半失败时回滚本次已写文件且不落完成标记，下次启动可完整重试
                        for (var r = 0; r < writtenPaths.length; ++r)
                            FileConfig.deleteFile(writtenPaths[r])
                        seeded = false
                        break
                    }
                }
            }
            if (seeded)
                FileConfig.saveSetting(defaultsSeededKey, "1")
        }
        loadAllConnections()
    }

    // 连接状态快照：相机对象由 CameraWorker 线程持有，QML 直接绑定它的属性会触发
    // "Illegal attempt to connect ... different thread" 崩溃，所以相机走 cameraInfo()。
    function connectionState(displayName, paramsJson) {
        cameraRevision   // 相机状态变化的刷新依赖
        connectionRevision
        var params = {}
        try { params = JSON.parse(paramsJson) } catch (error) {}
        if (params.type === "camera") {
            var info = cameraMgr ? cameraMgr.cameraInfo(displayName) : ({})
            return {
                available: info.available === true,
                connected: info.connected === true,
                busy: false,
                statusText: info.statusText || ""
            }
        }
        var conn = connMgr ? connMgr.connection(displayName) : null
        if (!conn)
            return { available: false, connected: false, busy: false, statusText: "" }
        return {
            available: true,
            connected: conn.connected === true,
            busy: conn.busy === true,
            statusText: conn.statusText || "",
            latencyMs: conn.latencyMs || 0,
            reconnectCount: conn.reconnectCount || 0
        }
    }

    function connectionDescriptor(type) {
        return ConnectionSchema.descriptorFor(
                    root.connMgr, String(type || ""),
                    root.industrialProtocolsEnabled)
    }

    function snapshotConnections() {
        var result = []
        if (!connMgr)
            return result
        var connections = connMgr.connections || []
        // 运行时连接对象不一定保存未知扩展键；以列表中同名的已保存
        // paramsJson 作为基线，再用描述符声明的运行时属性覆盖已知字段。
        var savedByName = {}
        for (var r = 0; r < connListModel.count; ++r) {
            var row = connListModel.get(r)
            var rowName = String(row.displayName || "")
            if (rowName === "")
                continue
            var rowParams = null
            try { rowParams = JSON.parse(String(row.paramsJson || "")) } catch (error) {}
            if (rowParams && typeof rowParams === "object"
                    && !ConnectionSchema.isArrayLike(rowParams))
                savedByName[rowName] = rowParams
        }
        var runtimeMeta = {
            objectName: true,
            name: true,
            connected: true,
            statusText: true,
            connectionType: true,
            busy: true,
            latencyMs: true,
            reconnectCount: true,
            receiveBuffer: true,
            parameters: true,
            parameterSchema: true,
            autoConnect: true,
            type: true,
            createdAt: true
        }
        for (var i = 0; i < connections.length; ++i) {
            var conn = connections[i]
            if (!conn)
                continue
            var connName = String(conn.name || "")
            var baseline = savedByName[connName]
                    ? ConnectionSchema.cloneValue(savedByName[connName]) : {}
            var type = String(conn.connectionType || baseline.type || "")
            var descriptor = root.connectionDescriptor(type)
            var item = baseline
            item.name = connName
            item.type = type
            item.autoConnect = conn.connected === true
            var fields = ConnectionSchema.fieldsOf(descriptor)
            var skip = {}
            var metaKeys = Object.keys(runtimeMeta)
            for (var m = 0; m < metaKeys.length; ++m)
                skip[metaKeys[m]] = true
            for (var f = 0; f < fields.length; ++f) {
                var field = fields[f]
                if (!field || field.key === undefined || field.key === null)
                    continue
                var key = String(field.key)
                var runtimeProperty = field.runtimeProperty !== undefined
                        && field.runtimeProperty !== null
                        && String(field.runtimeProperty) !== ""
                        ? String(field.runtimeProperty) : key
                var value = conn[runtimeProperty]
                if (value !== undefined && value !== null)
                    value = ConnectionSchema.paramValue(field, value)
                else if (ConnectionSchema.hasOwn(item, key)
                         && item[key] !== undefined && item[key] !== null)
                    value = ConnectionSchema.paramValue(field, item[key])
                else
                    value = ConnectionSchema.fieldDefault(field)
                item[key] = value
                skip[key] = true
                skip[runtimeProperty] = true
            }
            if (ConnectionSchema.isObject(item.parameters)
                    && !ConnectionSchema.isArrayLike(item.parameters)) {
                for (var parameterField = 0;
                     parameterField < fields.length; ++parameterField) {
                    var parameterKey =
                            String(fields[parameterField].key || "")
                    if (parameterKey !== ""
                            && ConnectionSchema.hasOwn(
                                item.parameters, parameterKey)) {
                        delete item.parameters
                        break
                    }
                }
            }
            // 只叠加标量运行时扩展；聚合属性可能含整包参数，不能直接写入配方
            var properties = Object.keys(conn)
            for (var p = 0; p < properties.length; ++p) {
                var prop = String(properties[p])
                if (prop === "" || skip[prop] === true)
                    continue
                if (prop.length > 7 && prop.slice(-7) === "Changed")
                    continue
                var raw = conn[prop]
                if (raw === undefined || raw === null
                        || typeof raw === "function")
                    continue
                if (typeof raw === "string" || typeof raw === "number"
                        || typeof raw === "boolean")
                    item[prop] = ConnectionSchema.cloneValue(raw)
            }
            result.push(item)
        }
        return result
    }

    function replaceConnections(items) {
        if (!connMgr)
            return false

        var existing = connMgr.connections || []
        var existingNames = []
        for (var i = 0; i < existing.length; ++i)
            existingNames.push(String(existing[i].name || ""))
        for (var existingIndex = 0; existingIndex < existingNames.length; ++existingIndex) {
            var oldName = existingNames[existingIndex]
            if (oldName === "")
                continue
            var oldConnection = connMgr.connection(oldName)
            if (oldConnection)
                oldConnection.disconnect()
            connMgr.removeConnection(oldName)
        }

        connListModel.clear()
        selectedIndex = -1
        stackLayout.currentIndex = 1

        var list = items || []
        for (var j = 0; j < list.length; ++j) {
            var item = list[j]
            if (!item || typeof item !== "object")
                continue
            var name = String(item.name || "")
            var type = String(item.type || "")
            if (name === "" || type === "" || type === "camera")
                continue
            var descriptor = root.connectionDescriptor(type)
            var params = {}
            var itemKeys = Object.keys(item)
            for (var k = 0; k < itemKeys.length; ++k) {
                var itemKey = String(itemKeys[k])
                if (itemKey === "name" || itemKey === "type"
                        || itemKey === "autoConnect")
                    continue
                params[itemKey] = ConnectionSchema.cloneValue(item[itemKey])
            }
            // 描述符已知字段做类型/默认值归一化；未知扩展字段原样保留
            var extensions = ConnectionSchema.extensionsFrom(descriptor, params)
            var formValues = ConnectionSchema.formValuesFor(descriptor, params)
            params = ConnectionSchema.buildParams(
                        type, descriptor, formValues, extensions)
            if (typeof connMgr.normalizeConnectionParameters === "function") {
                var normalized = connMgr.normalizeConnectionParameters(type, params)
                if (normalized && typeof normalized === "object") {
                    var normalizedKeys = Object.keys(normalized)
                    for (var n = 0; n < normalizedKeys.length; ++n) {
                        var normalizedKey = String(normalizedKeys[n])
                        params[normalizedKey] = ConnectionSchema.cloneValue(
                                    normalized[normalizedKey])
                    }
                }
            }
            params = ConnectionSchema.mergeNormalized(
                        params, {}, descriptor,
                        ConnectionSchema.extensionsFrom(descriptor, params), type)

            var connection = connMgr.createConnection(name, type, params)
            if (!connection)
                continue
            if (item.autoConnect === true)
                connection.connect()
            var storedParams = ConnectionSchema.cloneValue(params)
            storedParams.type = type
            storedParams.autoConnect = item.autoConnect === true
            if (item.createdAt !== undefined && item.createdAt !== null)
                storedParams.createdAt = item.createdAt
            connListModel.append({
                fileName: name + ".json",
                displayName: name,
                paramsJson: JSON.stringify(storedParams)
            })
        }
        appendCameraRows()
        return true
    }

    // 列表里是否已有同名行
    function hasConnectionRow(name) {
        for (var i = 0; i < connListModel.count; ++i) {
            if (connListModel.get(i).displayName === name)
                return true
        }
        return false
    }

    // 从磁盘补齐相机配置行：配方恢复只重建 Modbus/串口，会丢掉相机行
    function appendCameraRows() {
        var dir = FileConfig.connDir()
        var files = FileConfig.listFiles(dir)
        for (var i = 0; i < files.length; ++i) {
            var file = files[i]
            var raw = FileConfig.readFile(dir + "/" + file)
            if (raw === "")
                continue
            var params = {}
            try { params = JSON.parse(raw) } catch (error) { continue }
            if (params.type !== "camera")
                continue
            var name = file.replace(/\.json$/i, "")
            if (hasConnectionRow(name))
                continue
            connListModel.append({
                fileName: file,
                displayName: name,
                paramsJson: raw
            })
        }
    }

    function connectionProtocolName(paramsJson) {
        var params = {}
        try { params = JSON.parse(paramsJson) } catch (error) {}
        var type = params && params.type ? String(params.type) : ""
        if (type === "")
            return Language.text("未配置")
        var label = ConnectionSchema.descriptorLabel(
                    root.connectionDescriptor(type),
                    Language.language, Language.text)
        return label !== "" ? label : Language.text("未配置")
    }

    function connectionEndpoint(paramsJson) {
        var params = {}
        try { params = JSON.parse(paramsJson) } catch (error) {}
        var type = params && params.type ? String(params.type) : ""
        if (type === "")
            return Language.text("未配置")
        if (type === "camera")
            return String(params.deviceId || params.pluginId || "—")
        var summary = ConnectionSchema.renderSummary(
                    root.connectionDescriptor(type), params,
                    Language.language, Language.text)
        return summary !== "" ? summary : Language.text("未配置")
    }

    function connectionSubtitle(paramsJson) {
        return connectionProtocolName(paramsJson) + " · " + connectionEndpoint(paramsJson)
    }

    function connectionRowNames() {
        var names = []
        for (var i = 0; i < connListModel.count; ++i)
            names.push(connListModel.get(i).displayName)
        return names
    }

    // 选中一个连接，加载其配置到右侧面板
    function selectConnection(index) {
        selectedIndex = index
        var item = connListModel.get(index)
        connectionSettings.connectionIndex = index
        connectionSettings.fileName = item.fileName
        connectionSettings.originalFileName = item.fileName
        var parsed = JSON.parse(item.paramsJson)
        // 草稿行 paramsJson 为 "{}"，loadParams 会提前返回留下上一连接的参数，
        // 保存即把旧连接复制成新连接；无 type 时重置表单
        if (!parsed || !parsed.type)
            connectionSettings.resetParams()
        else
            connectionSettings.loadParams(parsed)
        stackLayout.currentIndex = 0
    }

    // 新建一个空白连接配置，使用默认参数
    // 下一个可用的连接名：同时避开列表行与磁盘文件，避免覆盖已有配置
    function nextConnectionName() {
        var taken = {}
        for (var i = 0; i < connListModel.count; ++i)
            taken[connListModel.get(i).displayName] = true
        var files = FileConfig.listFiles(FileConfig.connDir())
        for (var f = 0; f < files.length; ++f)
            taken[files[f].replace(/\.json$/i, "")] = true
        var index = 1
        while (taken["conn" + index] === true)
            ++index
        return "conn" + index
    }

    function addNewConnection() {
        var name = nextConnectionName()
        var defaultName = name + ".json"

        connListModel.append({
            fileName: defaultName,
            displayName: name,
            paramsJson: "{}"
        })

        selectedIndex = connListModel.count - 1
        connectionSettings.connectionIndex = connListModel.count - 1
        connectionSettings.fileName = defaultName
        connectionSettings.originalFileName = ""
        connectionSettings.resetParams()
        stackLayout.currentIndex = 0
    }

    Connections {
        target: root.cameraMgr
        ignoreUnknownSignals: true
        function onCamerasChanged() { root.appendCameraRows() }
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

    // 组件初始化完成，加载所有连接配置并记录日志
    Component.onCompleted: {
        if (autoLoadOnCompleted)
            loadAllConnections()
        Logger.setStatus("连接视图初始化完成")
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 14

        FluentPageHeader {
            title: Language.text("连接")
            section: Language.text("设备")
            subtitle: Language.text("管理设备与相机连接配置")
            iconName: "connections"

            FluentButton {
                compact: true
                label: Language.text("新建连接")
                iconName: "plus"
                onClicked: root.addNewConnection()
            }
        }

        // 左右分栏布局：左侧连接列表 + 右侧详情面板
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            // 左侧边栏 —— 连接列表
            Rectangle {
                Layout.preferredWidth: 264
                Layout.fillHeight: true
                color: Theme.panel
                radius: Theme.cardRadius
                border.color: Theme.border
                border.width: 1

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    FluentPanelHeader {
                        title: Language.text("连接列表")
                        meta: String(root.totalConnections)
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: visible
                        visible: connListModel.count > 0
                        model: connListModel
                        clip: true
                        spacing: 2
                        ScrollBar.vertical: FluentScrollBar { }

                        populate: Transition {
                            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.motionNormal }
                        }
                        add: Transition {
                            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.motionNormal }
                        }
                        remove: Transition {
                            NumberAnimation { property: "opacity"; to: 0; duration: Theme.motionFast }
                        }
                        displaced: Transition {
                            NumberAnimation { properties: "x,y"; duration: Theme.motionNormal; easing.type: Theme.easingEnter }
                        }

                        delegate: FluentListItem {
                            id: connectionRow
                            required property int index
                            required property string fileName
                            required property string displayName
                            required property string paramsJson
                            property var cstate: root.connectionState(connectionRow.displayName,
                                                                      connectionRow.paramsJson)
                            width: ListView.view.width
                            title: connectionRow.displayName
                            subtitle: root.connectionSubtitle(connectionRow.paramsJson)
                            markStatus: connectionRow.cstate.connected ? "ok"
                                        : connectionRow.cstate.busy ? "busy" : "idle"
                            selected: root.selectedIndex === connectionRow.index
                            tooltipText: {
                                var text = Language.status(connectionRow.cstate.statusText || "")
                                if (text === "")
                                    text = connectionRow.cstate.connected
                                            ? Language.text("已连接")
                                            : connectionRow.cstate.busy
                                              ? Language.text("正在连接")
                                              : Language.text("未连接")
                                if (connectionRow.cstate.connected)
                                    text += "\n" + Language.text("时延") + " " + connectionRow.cstate.latencyMs + " ms"
                                            + " · " + Language.text("重连") + " " + connectionRow.cstate.reconnectCount
                                return text
                            }
                            onActivated: root.selectConnection(connectionRow.index)
                        }
                    }

                    FluentEmptyState {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
                        visible: connListModel.count === 0
                        iconName: "connections"
                        title: Language.text("还没有连接")
                        description: Language.text("添加设备连接或相机连接后，会显示在这里")
                    }
                }
            }

        // 右侧面板 —— 使用 StackLayout 在配置面板和空状态之间切换
        StackLayout {
            id: stackLayout
            Layout.fillWidth: true
            Layout.fillHeight: true
            // 默认显示空状态页
            currentIndex: 1

            // 连接配置面板（页面 0）
            ConnectionSettingsPanel {
                id: connectionSettings
                objectName: "connectionSettingsPanel"
                connMgr: root.connMgr
                cameraMgr: root.cameraMgr
                Layout.fillWidth: true
                Layout.fillHeight: true

                // 当连接保存成功后，更新列表模型中的对应条目
                onSaved: (index, fileName, paramsJson) => {
                    if (index >= 0 && index < connListModel.count) {
                        connListModel.setProperty(index, "fileName", fileName)
                        connListModel.setProperty(index, "displayName", fileName.replace(/\.json$/i, ""))
                        connListModel.setProperty(index, "paramsJson", paramsJson)
                    }
                    connectionSettings.originalFileName = fileName
                    root.selectedIndex = index
                }

                // 当连接删除成功后，从列表模型中移除并切换到空状态
                onDeleted: (index) => {
                    if (index >= 0 && index < connListModel.count) {
                        connListModel.remove(index)
                    }
                    root.selectedIndex = -1
                    connectionSettings.originalFileName = ""
                    connectionSettings.resetParams()
                    stackLayout.currentIndex = 1
                }
            }

            // 空状态提示（页面 1） —— 当没有选中任何连接时显示
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: Theme.panel
                radius: Theme.cardRadius
                border.color: Theme.border
                border.width: 1

                FluentEmptyState {
                    anchors.centerIn: parent
                    width: Math.min(parent.width - 48, 420)
                    iconName: "connections"
                    title: root.totalConnections === 0
                           ? Language.text("连接配置")
                           : Language.text("未选择连接")
                    description: root.totalConnections === 0
                                 ? Language.text("新建连接后在此编辑连接参数")
                                 : Language.text("从左侧列表选择一个连接，查看并编辑它的参数")
                }
            }
        }
    }
}
}
