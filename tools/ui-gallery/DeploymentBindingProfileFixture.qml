import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
import "../../ui/qml/pages"

// 部署包现场绑定配置档与导入预览的渲染夹具（uiShot 用）。
// 用一个假的配方管理器提供新接口，把 RecipePage 的导入弹窗推到可滚动到底的状态，
// 同时打开配置档工作台，用来检查窄屏滚动、按钮不被裁切与深/浅色对比度。
Item {
    id: preview

    width: 1280
    height: 820

    // import | importBottom | profileDialog
    property string mode: "import"

    property var fakeManager: fakeRecipeManager

    QtObject {
        id: fakeRecipeManager
        property string lastError: ""
        property var currentRecipeData: ({ id: "recipe-1", name: "壳体检测" })
        property var recipes: []
        property var previewData: preview.previewResult
        property var profileListData: preview.profileList

        function refresh() {}
        function loadRecipe(id) { return currentRecipeData }
        function loadRecipeForRun(id) { return currentRecipeData }
        function canApplyRecipe(id) { return true }
        function preflightRecipe(id) { return ({ ok: true, blockers: [], warnings: [] }) }
        function recipeReleases(id) { return [] }
        function publishRecipe(id) { return ({ ok: true }) }
        function rollbackRecipe(id, version) { return ({ ok: true }) }
        function exportDeploymentPackage(id, version, path) { return ({ ok: true }) }
        function inspectDeploymentPackageDetailed(path, installedPlugins) {
            return preview.inspectResult
        }
        function listSiteBindingProfiles() {
            return ({ ok: true, profiles: preview.profileList.profiles })
        }
        function siteBindingProfile(id) { return ({ ok: true, profile: ({}) }) }
        function saveSiteBindingProfile(profile, expectedRevision) {
            return ({ ok: true, revision: "rev-2",
                      profile: ({ id: "profile-1", label: "工位 A",
                                  revision: "rev-2", bindingCount: 1,
                                  bindings: [] }) })
        }
        function removeSiteBindingProfile(id, expectedRevision) {
            return ({ ok: true, id: String(id), removed: true })
        }
        function previewDeploymentBindings(path, installedPlugins, profileId,
                                          manualBindings, runtimeEnvironment,
                                          confirmedIds) {
            return preview.previewResult
        }
        function importDeploymentWithProfile(path, installedPlugins, profileId,
                                             manualBindings, runtimeEnvironment,
                                             confirmedIds, expectedChecksum,
                                             expectedRevision) {
            return ({ ok: true, recipeId: "imported-1", assetsRestored: 2,
                      missingSiteBindings: [] })
        }
    }

    readonly property var profileList: ({
        ok: true,
        profiles: [
            { id: "profile-1", label: "工位 A · 一号产线", revision: "rev-1",
              bindingCount: 2,
              bindings: [{ connectionName: "plc", type: "modbusTcp",
                           providerId: "", values: ({ ip: "10.0.0.9" }) }] },
            { id: "profile-2", label: "工位 B · 二号产线（长名称用于验证省略行为）",
              revision: "rev-7", bindingCount: 3, bindings: [] }
        ]
    })

    readonly property var inspectResult: ({
        ok: true,
        name: "壳体检测",
        version: 3,
        assetCount: 4,
        blockers: [],
        warnings: [{ code: "bindings.optional.missing",
                     message: "plc 的可选绑定字段 parity 未配置" }],
        runtimeRequirements: [{
            id: "req.manual", kind: "manual", name: "夹具检查",
            description: "确认治具与光源一致",
            required: true, status: "passed", passed: true,
            confirmationRequired: false, confirmed: true, blocking: false
        }],
        runtimeRequirementCount: 1,
        runtimeRequirementPassedCount: 1
    })

    readonly property var previewResult: ({
        ok: true,
        ready: false,
        rows: [
            { connectionName: "plc", connectionIndex: 0, type: "modbusTcp",
              providerId: "", field: "ip", label: "IP 地址",
              descriptor: { key: "ip", type: "string", site: true, required: true,
                             label: "IP 地址",
                             labels: { zh: "IP 地址", en: "IP Address" } },
              required: true, secret: false, site: true, status: "matched",
              source: "profile", value: "10.0.0.9", provided: true,
              masked: false, opaque: false, message: "" },
            { connectionName: "plc", connectionIndex: 0, type: "modbusTcp",
              providerId: "", field: "port", label: "端口号",
              descriptor: { key: "port", type: "number", site: true,
                            required: true, min: 1, max: 65535, integer: true,
                            label: "端口号",
                            labels: { zh: "端口号", en: "Port" } },
              required: true, secret: false, site: true, status: "manual",
              source: "manual", value: 1502, provided: true, masked: false,
              opaque: false, message: "" },
            { connectionName: "plc", connectionIndex: 0, type: "modbusTcp",
              providerId: "", field: "parity", label: "校验位",
              descriptor: { key: "parity", type: "select", site: true,
                            label: "校验位",
                            labels: { zh: "校验位", en: "Parity" },
                            options: [{ value: "None", label: "None" },
                                      { value: "Even", label: "Even" },
                                      { value: "Odd", label: "Odd" }] },
              required: false, secret: false, site: true, status: "missing",
              source: "none", value: undefined, provided: false, masked: false,
              opaque: false, message: "plc 的可选绑定字段 parity 未配置" },
            { connectionName: "plc", connectionIndex: 0, type: "modbusTcp",
              providerId: "", field: "autoReconnect", label: "断线自动重连",
              descriptor: { key: "autoReconnect", type: "boolean", site: true,
                             label: "断线自动重连",
                             labels: { zh: "断线自动重连", en: "Auto-reconnect" } },
              required: false, secret: false, site: true, status: "matched",
              source: "profile", value: false, provided: true, masked: false,
              opaque: false, message: "" },
            { connectionName: "opc", connectionIndex: 1, type: "opcua",
              providerId: "", field: "password", label: "密码",
              descriptor: { key: "password", type: "password", secret: true,
                             label: "密码",
                             labels: { zh: "密码", en: "Password" } },
              required: false, secret: true, site: false, status: "manual",
              source: "manual", value: "", provided: true, masked: true,
              opaque: false, message: "凭据仅支持手工单次输入，不写入磁盘" },
            { connectionName: "opc", connectionIndex: 1, type: "opcua",
              providerId: "", field: "vendorExtra", label: "vendorExtra",
              descriptor: {}, required: false, secret: false, site: false,
              status: "unsupported", source: "none", value: undefined,
              provided: true, masked: false, opaque: true,
              message: "该字段未在当前连接描述符中声明，配置按 opaque 保留且不会应用" }
        ],
        blockers: [{ code: "bindings.required.missing",
                     message: "opc 的必填绑定字段 endpoint 缺失" }],
        warnings: [{ code: "bindings.optional.missing",
                     message: "plc 的可选绑定字段 parity 未配置" }],
        packageChecksum: "3f8a1c",
        profileId: "profile-1",
        profileRevision: "rev-1",
        profileLabel: "工位 A · 一号产线",
        matchedCount: 2,
        manualCount: 2
    })

    Rectangle {
        anchors.fill: parent
        color: Theme.canvas
    }

    // 假的连接管理器：提供连接类型描述符，配置档工作台据此列出字段。
    QtObject {
        id: fakeConnectionManager
        property var connectionTypes: [{
            type: "modbusTcp",
            label: "Modbus TCP",
            labels: { zh: "Modbus TCP", en: "Modbus TCP" },
            summary: "{ip}:{port}",
            fields: [
                { key: "ip", type: "string", label: "IP 地址",
                  labels: { zh: "IP 地址", en: "IP Address" },
                  default: "127.0.0.1", required: true, site: true,
                  editable: true, integer: false, secret: false,
                  help: "IP 地址", tooltip: "IP 地址" },
                { key: "port", type: "number", label: "端口号",
                  labels: { zh: "端口号", en: "Port" },
                  default: 502, required: true, site: true, editable: true,
                  integer: true, min: 1, max: 65535, secret: false,
                  help: "端口号", tooltip: "端口号" },
                { key: "slaveId", type: "number", label: "从站 ID",
                  labels: { zh: "从站 ID", en: "Slave ID" },
                  default: 1, required: true, editable: true, integer: true,
                  min: 1, max: 247, secret: false,
                  help: "从站 ID", tooltip: "从站 ID" },
                { key: "autoReconnect", type: "boolean", label: "断线自动重连",
                  labels: { zh: "断线自动重连", en: "Auto-reconnect" },
                  default: false, editable: true, integer: false, secret: false,
                  site: true, help: "断线自动重连", tooltip: "断线自动重连" }
            ]
        }, {
            type: "opcua",
            label: "OPC UA",
            labels: { zh: "OPC UA", en: "OPC UA" },
            summary: "{endpoint}",
            fields: [
                { key: "endpoint", type: "string", label: "服务地址",
                  labels: { zh: "服务地址", en: "Endpoint" },
                  default: "opc.tcp://127.0.0.1:4840", required: true,
                  site: true, editable: true, integer: false, secret: false,
                  help: "服务地址", tooltip: "服务地址" },
                { key: "username", type: "string", label: "用户名",
                  labels: { zh: "用户名", en: "Username" },
                  default: "", required: false, editable: true, integer: false,
                  secret: true, help: "用户名", tooltip: "用户名" },
                { key: "password", type: "password", label: "密码",
                  labels: { zh: "密码", en: "Password" },
                  default: "", required: false, editable: true, integer: false,
                  secret: true, help: "密码", tooltip: "密码" }
            ]
        }]
    }

    RecipePage {
        id: recipePage
        anchors.fill: parent
        recipeMgr: preview.fakeManager
        connectionMgr: fakeConnectionManager
    }


    function scrollPreviewToBottom() {
        recipePage.scrollDeploymentImportToBottom()
    }

    Component.onCompleted: {
        recipePage.selectRecipe("recipe-1")
        recipePage.inspectDeploymentPackagePath("/tmp/preview-deployment.json")
        recipePage.selectBindingProfile("profile-1")
        if (preview.mode === "profileDialog")
            recipePage.openBindingProfileManager()
        else
            recipePage.openDeploymentImportPopup()
        if (preview.mode === "importBottom")
            Qt.callLater(preview.scrollPreviewToBottom)
    }
}
