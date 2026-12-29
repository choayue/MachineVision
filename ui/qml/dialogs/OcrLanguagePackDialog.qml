pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.language
import com.lcy.theme
import "../components"

// OCR 语言包管理器弹窗（可独立渲染）。
//
// 设计约束：
// - 不依赖 AuthManager / OcrLanguagePackManager 单例，manager 由外部注入，
//   便于 uiShot 离线渲染与单元测试。
// - 界面不写死任何语言清单、来源清单或限制值，全部来自 manager.state()。
// - 只使用 Theme.* 语义色，禁止十六进制颜色。
Popup {
    id: root

    objectName: "ocrLanguagePackDialog"

    // 后端管理器：提供 state/savePolicyPatch/requestPreview/requestInstall/
    // discardPreview 以及 previewFinished / installFinished 信号。
    property var manager: null
    // 是否允许编辑来源、信任密钥与限制策略。
    property bool canConfigure: false
    // 是否允许执行安装动作。
    property bool canInstall: false
    // 独立渲染（uiShot 直接加载本文件）时自动打开；被页面内嵌时由调用方
    // 调 openManager()，并把 autoOpen 设为 false 以免页面加载即弹出。
    property bool autoOpen: true

    signal packInstalled(string activeRevision)

    // ---------------------------------------------------------------- 状态
    property var snapshot: ({})
    property bool loading: false
    property bool previewBusy: false
    property bool installBusy: false
    readonly property bool busy: root.previewBusy || root.installBusy
    property string feedbackText: ""
    property string feedbackSeverity: "info"

    property string selectedSourceId: ""
    property string packageDirectory: ""

    property var previewReport: ({})
    property string previewToken: ""
    property var previewRows: []
    property var previewBlockers: []
    property var previewWarnings: []

    property string previewRequestId: ""
    property string installRequestId: ""

    // 配置草稿（编辑中的来源 / 密钥 / 限制）。
    property var draftSources: []
    property var draftKeys: []
    property var draftLimits: ({})
    property string policyExtraJson: ""
    property bool draftDirty: false

    readonly property bool hasManager: manager !== null
    readonly property bool compact: width < 860
    readonly property bool previewReady: previewToken !== ""
        && previewReport && previewReport.ready === true
    readonly property var installedList: root.asArray(
        snapshot && snapshot.installed ? snapshot.installed : [])
    readonly property var sourceList: root.asArray(
        snapshot && snapshot.sources ? snapshot.sources : [])
    readonly property var keyList: root.asArray(
        snapshot && snapshot.trustedKeys ? snapshot.trustedKeys : [])
    readonly property var packageList: root.asArray(
        snapshot && snapshot.packages ? snapshot.packages : [])
    readonly property var stateWarnings: root.asArray(
        snapshot && snapshot.warnings ? snapshot.warnings : [])
    readonly property var selectedSource: root.sourceById(root.selectedSourceId)
    readonly property bool selectedSourceKindSupported:
        root.sourceList.length === 0
            || String(root.selectedSource.kind || "") === "localDirectory"
    readonly property real overlayWidth:
        Overlay.overlay ? Overlay.overlay.width : 1280
    readonly property real overlayHeight:
        Overlay.overlay ? Overlay.overlay.height : 820

    // ------------------------------------------------------------ 通用工具
    function asArray(value) {
        if (!value || typeof value !== "object")
            return []
        var length = Number(value.length !== undefined ? value.length : 0)
        var result = []
        for (var i = 0; i < length; ++i)
            result.push(value[i])
        return result
    }

    function asObject(value) {
        return value && typeof value === "object" ? value : ({})
    }

    function jsonText(value) {
        if (value === undefined || value === null)
            return ""
        try {
            return JSON.stringify(value, null, 2)
        } catch (error) {
            return ""
        }
    }

    function parseJson(text) {
        const raw = String(text || "").trim()
        if (raw === "")
            return { ok: true, value: ({}) }
        try {
            const parsed = JSON.parse(raw)
            if (!parsed || typeof parsed !== "object" || Array.isArray(parsed))
                return { ok: false, error: Language.text("必须是 JSON 对象") }
            return { ok: true, value: parsed }
        } catch (error) {
            return { ok: false, error: Language.text("JSON 解析失败") }
        }
    }

    function formatBytes(value) {
        const bytes = Number(value || 0)
        if (!isFinite(bytes) || bytes <= 0)
            return "0 B"
        if (bytes < 1024)
            return bytes + " B"
        if (bytes < 1024 * 1024)
            return (bytes / 1024).toFixed(1) + " KB"
        return (bytes / (1024 * 1024)).toFixed(2) + " MB"
    }

    function shortHash(value) {
        const raw = String(value || "")
        return raw.length > 16 ? raw.substring(0, 16) + "…" : raw
    }

    function setFeedback(message, severity) {
        feedbackText = Language.status(String(message || ""))
        feedbackSeverity = severity || "info"
    }

    function clearFeedback() {
        feedbackText = ""
        feedbackSeverity = "info"
    }

    // 稳定错误码 -> 中文基础提示。英文界面通过 Language.text() 翻译；
    // 无法逐字翻译的后端细节不会让英文界面回退成中文。
    readonly property var errorCodeMessages: ({
        "verification_unavailable": "当前构建未启用 Ed25519 验签",
        "ocr_unavailable": "当前构建未启用 Tesseract OCR",
        "tesseract_unavailable": "当前构建缺少 Tesseract OCR 引擎",
        "policy_invalid": "语言包策略无效",
        "policy_changed": "语言包策略已变化，请重新生成预览",
        "permission": "当前账号没有安装权限",
        "execution_active": "设备运行中，请稍后重新生成预览",
        "session_changed": "登录会话已变化，请重新生成预览",
        "source_not_found": "未找到所选语言包来源",
        "source_disabled": "所选语言包来源已停用",
        "unsupported_source_kind": "当前版本仅支持本机目录语言包来源",
        "invalid_path": "语言包路径无效",
        "unsupported_feature": "语言包需要当前不支持的清单特性",
        "manifest_invalid": "语言包清单无效",
        "manifest_mismatch": "语言包清单与语言文件不一致",
        "hash_mismatch": "语言文件哈希不匹配",
        "no_trusted_key": "来源未配置信任密钥",
        "untrusted_signing_key": "签名密钥不在来源的信任密钥列表中",
        "untested_signing_key": "无法验证签名密钥",
        "invalid_signature": "语言包签名验证失败",
        "limit_exceeded": "超出语言包策略限制",
        "staging_failed": "语言包暂存失败",
        "preview_invalid": "预览令牌无效或已使用",
        "preview_changed": "暂存清单在预览后发生变化",
        "preview_expired": "预览已过期，请重新生成预览",
        "active_changed": "已安装语言包状态已变化，请重新生成预览",
        "package_conflict": "语言包归属冲突",
        "rollback_blocked": "禁止降级安装同一语言包",
        "generation_failed": "创建语言包代际目录失败",
        "generation_missing": "待发布语言包代际目录不存在",
        "generation_corrupt": "语言包代际文件校验失败",
        "validation_failed": "语言包未能通过 OCR 引擎初始化校验",
        "active_invalid": "已安装语言包状态无效",
        "active_corrupt": "托管语言包文件与 active.json 不一致",
        "storage_unavailable": "语言包存储目录不可用",
        "storage_invalid": "语言包存储目录结构无效",
        "locked": "语言包管理正在被其他操作占用",
        "io": "语言包文件写入失败",
        "install_failed": "语言包安装失败",
        "publish_failed": "语言包发布失败",
        "already_installed": "语言包已安装，无需重复安装",
        "preview_failed": "语言包预览失败"
    })

    function containsCjk(value) {
        return /[\u3000-\u303f\u3400-\u9fff\uf900-\ufaff\uff00-\uffef]/.test(
                    String(value || ""))
    }

    // 带动态语言的错误文本：英文界面按规则保留语言名/路径等细节。
    function translateDynamicMessage(source) {
        const original = String(source || "")
        if (original === "")
            return ""
        const translated = Language.status(original)
        if (!root.containsCjk(translated))
            return translated
        const rules = [
            [/^禁止降级安装同一语言包：当前 (.+)，目标 (.+)$/,
             "Downgrading the same language pack is blocked: current $1, target $2"],
            [/^语言包 (.+) 已被其他包 (.+) 占用$/,
             "Language pack $1 is already owned by package $2"],
            [/^manifest\.json 解析失败：(.*)$/,
             "Failed to parse manifest.json: $1"],
            [/^policy\.json 解析失败：(.*)$/,
             "Failed to parse policy.json: $1"],
            [/^active\.json 解析失败：(.*)$/,
             "Failed to parse active.json: $1"],
            [/^策略 limits 缺少 (.+)$/, "Policy limits is missing $1"],
            [/^策略 limits\.(.+) 超出允许范围$/,
             "Policy limits.$1 is out of the allowed range"],
            [/^语言包条目数超过策略上限：(.+)$/,
             "Language pack entry count exceeds the policy limit: $1"],
            [/^语言文件 (.+) 超过单文件字节上限$/,
             "Language file $1 exceeds the per-file byte limit"],
            [/^语言包 (.+) 的文件缺失或大小不符$/,
             "Language file $1 is missing or has an unexpected size"],
            [/^语言包 (.+) 的文件哈希不匹配$/,
             "Language file $1 hash mismatch"],
            [/^manifest\.json 语言 (.+) 的大小无效或超限$/,
             "Manifest language $1 has an invalid or oversized entry"],
            [/^manifest\.json 语言 (.+) 缺少有效 sha256$/,
             "Manifest language $1 is missing a valid sha256"],
            [/^语言包目录不存在或不是目录：(.*)$/,
             "Language pack directory does not exist or is not a directory: $1"],
            [/^来源根目录不存在或不是目录：(.*)$/,
             "Source root directory does not exist or is not a directory: $1"],
            [/^拒绝读取符号链接：(.*)$/,
             "Refusing to read symbolic link: $1"],
            [/^语言包包含符号链接：(.+)$/,
             "Language pack contains a symbolic link: $1"],
            [/^traineddata 中存在无效条目：(.*)$/,
             "Invalid entry in traineddata: $1"],
            [/^语言包中存在重复语言文件：(.+)$/,
             "Duplicate language file in language pack: $1"]
        ]
        for (var i = 0; i < rules.length; ++i) {
            if (!rules[i][0].test(original))
                continue
            const replaced = original.replace(rules[i][0], rules[i][1])
            if (!root.containsCjk(replaced))
                return replaced
        }
        return original
    }

    function errorText(code, message) {
        const key = String(code || "")
        const raw = String(message || "")
        if (!Language.english)
            return raw !== "" ? raw : key
        if (raw !== "") {
            const translated = root.translateDynamicMessage(raw)
            if (!root.containsCjk(translated))
                return translated
        }
        if (key !== "" && root.errorCodeMessages[key] !== undefined)
            return Language.text(root.errorCodeMessages[key])
        if (key !== "")
            return Language.text("语言包操作失败：") + key
        return Language.text("语言包操作失败")
    }

    // ------------------------------------------------------- 后端交互封装
    function callManager(method, args) {
        if (!root.hasManager)
            return null
        try {
            if (typeof manager[method] !== "function")
                return null
            return manager[method].apply(manager, args || [])
        } catch (error) {
            root.setFeedback(String(error && error.message ? error.message : error),
                             "error")
            return null
        }
    }

    function refresh() {
        if (!root.hasManager) {
            root.snapshot = ({})
            return
        }
        root.loading = true
        const result = root.callManager("state", [])
        root.loading = false
        if (!result || typeof result !== "object") {
            root.setFeedback(Language.text("无法读取语言包状态"), "error")
            return
        }
        root.snapshot = result
        if (result.ok === false)
            root.setFeedback(root.errorText(String(result.code || ""),
                                            String(result.error || "")),
                             "error")
        root.syncSelection()
        root.syncDrafts()
    }

    function openManager() {
        root.clearFeedback()
        root.resetPreview()
        root.refresh()
        if (!root.visible)
            root.open()
        return true
    }

    // 把内容区滚到底（供测试与预览夹具检查底部策略与按钮可达）。
    function scrollBodyToBottom() {
        const flickable = bodyScroll.contentItem
        if (!flickable)
            return false
        // qmllint disable missing-property
        const contentHeight = Number(flickable["contentHeight"])
        // qmllint enable missing-property
        const viewportHeight = Number(flickable["height"])
        if (!isFinite(contentHeight) || !isFinite(viewportHeight))
            return false
        // 不能直接写 contentHeight：部分平台会保留越界值，导致底部只看到空白。
        flickable["contentY"] = Math.max(0, contentHeight - viewportHeight)
        return true
    }

    function syncSelection() {
        if (root.sourceList.length === 0) {
            root.selectedSourceId = ""
            return
        }
        var found = false
        for (var i = 0; i < root.sourceList.length; ++i) {
            if (String(root.sourceList[i].id || "") === root.selectedSourceId) {
                found = true
                break
            }
        }
        if (!found)
            root.selectedSourceId = String(root.sourceList[0].id || "")
    }

    function sourceById(id) {
        for (var i = 0; i < root.sourceList.length; ++i) {
            if (String(root.sourceList[i].id || "") === String(id || ""))
                return root.sourceList[i]
        }
        return ({})
    }

    // --------------------------------------------------------- 预览 / 安装
    function resetPreview() {
        // 安装提交后到完成前，预览令牌与来源由后端锁定，界面不得放弃或改写。
        if (root.installBusy)
            return
        if (root.previewToken !== "")
            root.callManager("discardPreview", [root.previewToken])
        root.previewRequestId = ""
        root.previewBusy = false
        root.previewToken = ""
        root.previewReport = ({})
        root.previewRows = []
        root.previewBlockers = []
        root.previewWarnings = []
    }

    function requestPreview() {
        if (!root.hasManager) {
            root.setFeedback(Language.text("语言包管理器未就绪"), "error")
            return
        }
        if (!root.canInstall) {
            root.setFeedback(Language.text("当前账号没有安装权限"), "error")
            return
        }
        if (root.busy)
            return
        if (root.selectedSourceId === "") {
            root.setFeedback(Language.text("请选择安装来源"), "error")
            return
        }
        if (String(root.packageDirectory || "").trim() === "") {
            root.setFeedback(Language.text("请填写语言包目录"), "error")
            return
        }
        root.resetPreview()
        root.previewBusy = true
        root.setFeedback(Language.text("正在生成预览…"), "info")
        const requestId = root.callManager("requestPreview",
                                           [root.selectedSourceId,
                                            String(root.packageDirectory).trim()])
        root.previewRequestId = requestId !== null && requestId !== undefined
                ? String(requestId) : ""
        if (root.previewRequestId === "")
            root.previewBusy = false
    }

    function handlePreviewFinished(requestId, report) {
        if (root.previewRequestId === ""
                || String(requestId) !== root.previewRequestId)
            return
        root.previewRequestId = ""
        root.previewBusy = false
        const data = root.asObject(report)
        root.previewReport = data
        root.previewRows = root.asArray(data.rows)
        root.previewBlockers = root.asArray(data.blockers)
        root.previewWarnings = root.asArray(data.warnings)
        root.previewToken = String(data.previewToken || "")
        if (data.ok === false || data.ready !== true) {
            const message = String(data.error || "")
            const code = String(data.code || "")
            root.setFeedback(message !== "" || code !== ""
                             ? root.errorText(code, message)
                             : Language.text("预览存在阻塞项，无法安装"),
                             "error")
            return
        }
        root.setFeedback(Language.text("预览已生成，等待确认安装"), "success")
    }

    function requestInstall() {
        if (!root.canInstall) {
            root.setFeedback(Language.text("当前账号没有安装权限"), "error")
            return
        }
        if (root.previewToken === "") {
            root.setFeedback(Language.text("请先生成预览"), "error")
            return
        }
        if (root.busy)
            return
        root.installBusy = true
        root.setFeedback(Language.text("正在安装语言包…"), "info")
        const requestId = root.callManager("requestInstall", [root.previewToken])
        root.installRequestId = requestId !== null && requestId !== undefined
                ? String(requestId) : ""
        if (root.installRequestId === "")
            root.installBusy = false
    }

    function handleInstallFinished(requestId, result) {
        if (root.installRequestId === ""
                || String(requestId) !== root.installRequestId)
            return
        root.installRequestId = ""
        root.installBusy = false
        const data = root.asObject(result)
        if (data.ok === false) {
            const code = String(data.code || "")
            root.setFeedback(root.errorText(code, String(data.error || "")),
                             "error")
            if (code === "preview_expired" || code === "policy_changed"
                    || code === "active_changed" || code === "session_changed"
                    || code === "permission") {
                root.resetPreview()
            }
            root.refresh()
            return
        }
        root.previewToken = ""
        root.previewReport = ({})
        root.previewRows = []
        const revision = String(data.activeRevision || "")
        root.setFeedback(Language.text(
                             data.alreadyInstalled === true
                             || String(data.code || "") === "already_installed"
                             ? "语言包已安装，无需重复安装"
                             : "语言包安装完成"), "success")
        root.packInstalled(revision)
        root.refresh()
    }

    function onSourceChanged() {
        if (root.installBusy)
            return
        root.resetPreview()
    }

    function browseDirectory() {
        if (root.installBusy)
            return
        folderDialog.open()
    }

    function urlToPath(url) {
        const raw = String(url || "")
        if (raw.startsWith("file://"))
            return decodeURIComponent(raw.substring(7))
        return raw
    }

    // ---------------------------------------------------------- 配置草稿
    function syncDrafts() {
        if (root.draftDirty)
            return
        root.draftSources = root.buildSourceDrafts(root.sourceList)
        root.draftKeys = root.buildKeyDrafts(root.keyList)
        root.draftLimits = root.buildLimits(root.snapshot)
        root.policyExtraJson = root.buildPolicyExtraJson(root.snapshot)
    }

    function buildPolicyExtraJson(state) {
        const policy = root.asObject(state ? state.policy : null)
        const known = ["schemaVersion", "revision", "sources", "trustedKeys", "limits"]
        const extra = ({})
        for (var key in policy) {
            if (!Object.prototype.hasOwnProperty.call(policy, key))
                continue
            if (known.indexOf(key) >= 0)
                continue
            extra[key] = policy[key]
        }
        return root.jsonText(extra)
    }

    function buildLimits(state) {
        const policy = root.asObject(state ? state.policy : null)
        const limits = root.asObject(policy.limits ? policy.limits : null)
        const result = ({})
        const keys = ["maxEntries", "maxFileBytes", "maxPackageBytes", "maxGenerations"]
        for (var i = 0; i < keys.length; ++i)
            result[keys[i]] = Number(limits[keys[i]] !== undefined
                                     ? limits[keys[i]] : 0)
        return result
    }

    function buildSourceDrafts(sources) {
        const known = ["id", "label", "kind", "rootPath", "enabled",
                       "trustedKeyIds", "metadata"]
        var result = []
        for (var i = 0; i < sources.length; ++i) {
            const source = root.asObject(sources[i])
            const extra = ({})
            for (var key in source) {
                if (!Object.prototype.hasOwnProperty.call(source, key))
                    continue
                if (known.indexOf(key) >= 0)
                    continue
                extra[key] = source[key]
            }
            result.push({
                id: String(source.id || ""),
                label: String(source.label || ""),
                kind: String(source.kind || ""),
                rootPath: String(source.rootPath || ""),
                enabled: source.enabled !== false,
                trustedKeyIds: root.asArray(source.trustedKeyIds).join(", "),
                metadataJson: root.jsonText(source.metadata),
                extraJson: root.jsonText(extra),
                existing: true
            })
        }
        return result
    }

    function buildKeyDrafts(keys) {
        const known = ["id", "label", "publicKey", "enabled", "metadata", "fingerprint"]
        var result = []
        for (var i = 0; i < keys.length; ++i) {
            const key = root.asObject(keys[i])
            const extra = ({})
            for (var name in key) {
                if (!Object.prototype.hasOwnProperty.call(key, name))
                    continue
                if (known.indexOf(name) >= 0)
                    continue
                extra[name] = key[name]
            }
            result.push({
                id: String(key.id || ""),
                label: String(key.label || ""),
                publicKey: String(key.publicKey || ""),
                enabled: key.enabled !== false,
                metadataJson: root.jsonText(key.metadata),
                extraJson: root.jsonText(extra),
                existing: true
            })
        }
        return result
    }

    function addDraftSource() {
        const list = root.draftSources.slice()
        list.push({
            id: "",
            label: "",
            kind: "",
            rootPath: "",
            enabled: true,
            trustedKeyIds: "",
            metadataJson: "",
            extraJson: "",
            existing: false
        })
        root.draftSources = list
        root.draftDirty = true
    }

    function removeDraftSource(index) {
        const list = root.draftSources.slice()
        list.splice(index, 1)
        root.draftSources = list
        root.draftDirty = true
    }

    function addDraftKey() {
        const list = root.draftKeys.slice()
        list.push({
            id: "",
            label: "",
            publicKey: "",
            enabled: true,
            metadataJson: "",
            extraJson: "",
            existing: false
        })
        root.draftKeys = list
        root.draftDirty = true
    }

    function removeDraftKey(index) {
        const list = root.draftKeys.slice()
        list.splice(index, 1)
        root.draftKeys = list
        root.draftDirty = true
    }

    function markDirty() {
        root.draftDirty = true
    }

    function buildPolicyPatch() {
        const extra = root.parseJson(root.policyExtraJson)
        if (!extra.ok)
            return { ok: false, error: extra.error }
        const patch = ({})
        for (var extraKey in extra.value)
            patch[extraKey] = extra.value[extraKey]

        var sources = []
        for (var i = 0; i < root.draftSources.length; ++i) {
            const draft = root.asObject(root.draftSources[i])
            const extra = root.parseJson(draft.extraJson)
            const metadata = root.parseJson(draft.metadataJson)
            if (!extra.ok)
                return { ok: false, error: extra.error }
            if (!metadata.ok)
                return { ok: false, error: metadata.error }
            const source = ({})
            for (var key in extra.value)
                source[key] = extra.value[key]
            source.id = String(draft.id || "").trim()
            source.label = String(draft.label || "").trim()
            source.kind = String(draft.kind || "").trim()
            source.rootPath = String(draft.rootPath || "").trim()
            source.enabled = draft.enabled !== false
            const keyIds = String(draft.trustedKeyIds || "").split(",")
            var ids = []
            for (var k = 0; k < keyIds.length; ++k) {
                const trimmed = keyIds[k].trim()
                if (trimmed !== "")
                    ids.push(trimmed)
            }
            source.trustedKeyIds = ids
            source.metadata = metadata.value
            sources.push(source)
        }

        var keys = []
        for (var j = 0; j < root.draftKeys.length; ++j) {
            const draft = root.asObject(root.draftKeys[j])
            const extra = root.parseJson(draft.extraJson)
            const metadata = root.parseJson(draft.metadataJson)
            if (!extra.ok)
                return { ok: false, error: extra.error }
            if (!metadata.ok)
                return { ok: false, error: metadata.error }
            const key = ({})
            for (var name in extra.value)
                key[name] = extra.value[name]
            key.id = String(draft.id || "").trim()
            key.label = String(draft.label || "").trim()
            key.publicKey = String(draft.publicKey || "")
            key.enabled = draft.enabled !== false
            key.metadata = metadata.value
            // fingerprint 是后端派生字段，保存前必须剥除。
            delete key.fingerprint
            keys.push(key)
        }

        const limits = ({})
        const limitsDraft = root.asObject(root.draftLimits)
        const limitKeys = ["maxEntries", "maxFileBytes", "maxPackageBytes",
                           "maxGenerations"]
        for (var l = 0; l < limitKeys.length; ++l)
            limits[limitKeys[l]] = Number(limitsDraft[limitKeys[l]] || 0)

        patch.sources = sources
        patch.trustedKeys = keys
        patch.limits = limits
        return { ok: true, patch: patch }
    }

    function savePolicy() {
        if (!root.canConfigure) {
            root.setFeedback(Language.text("当前账号没有配置权限"), "error")
            return
        }
        if (root.installBusy) {
            root.setFeedback(Language.text("正在安装语言包，请稍后再保存策略"),
                             "warning")
            return
        }
        const built = root.buildPolicyPatch()
        if (built.ok !== true) {
            root.setFeedback(built.error, "error")
            return
        }
        const revision = root.snapshot ? root.snapshot.policyRevision : ""
        const expected = revision === undefined || revision === null
                ? "" : String(revision)
        const result = root.callManager("savePolicyPatch",
                                        [built.patch, expected])
        if (!result || typeof result !== "object") {
            root.setFeedback(Language.text("策略保存失败"), "error")
            return
        }
        if (result.ok === false) {
            const code = String(result.code || "")
            if (code === "policy_changed") {
                // 策略已被他人修改：保留草稿，仅刷新基线版本号。
                root.setFeedback(Language.text("策略已被修改，草稿已保留，请确认后重新保存"),
                                 "warning")
                const next = root.asObject(root.snapshot)
                next.policyRevision = String(result.policyRevision || "")
                root.snapshot = next
                return
            }
            root.setFeedback(code === "permission"
                             ? Language.text("当前账号没有配置权限")
                             : root.errorText(code, String(result.error || "")),
                             "error")
            return
        }
        root.draftDirty = false
        root.setFeedback(Language.text("策略已保存"), "success")
        root.refresh()
    }

    function discardDraft() {
        root.draftDirty = false
        root.draftSources = root.buildSourceDrafts(root.sourceList)
        root.draftKeys = root.buildKeyDrafts(root.keyList)
        root.draftLimits = root.buildLimits(root.snapshot)
        root.policyExtraJson = root.buildPolicyExtraJson(root.snapshot)
        root.setFeedback(Language.text("已放弃未保存的改动"), "info")
    }

    // ------------------------------------------------------------ 展示辅助
    function sourceLabel(id) {
        const source = root.sourceById(id)
        const label = String(source.label || "")
        if (label !== "")
            return label
        return String(source.id || "")
    }

    function actionLabel(action) {
        switch (String(action || "")) {
        case "install":
            return Language.text("安装")
        case "replace":
            return Language.text("替换")
        case "retain":
            return Language.text("保留")
        case "unchanged":
            return Language.text("无变化")
        case "blocked":
            return Language.text("阻塞")
        default:
            return Language.text("未知")
        }
    }

    function actionTone(action) {
        switch (String(action || "")) {
        case "install":
            return "accent"
        case "replace":
            return "warning"
        case "blocked":
            return "danger"
        default:
            return "neutral"
        }
    }

    function rowMessage(row) {
        const item = root.asObject(row)
        const message = String(item.message || "")
        if (message !== "") {
            const translated = Language.status(message)
            if (!Language.english || !root.containsCjk(translated))
                return translated
        }
        return root.errorText(String(item.code || ""), message)
    }

    function statusText(value) {
        if (value && typeof value === "object") {
            const item = root.asObject(value)
            const label = root.errorText(String(item.code || ""),
                                         String(item.message || ""))
            const language = String(item.language || "")
            // 后端详情通常已含语言名；仅当提示经过错误码兜底时补上语言上下文。
            return language !== "" && label.indexOf(language) < 0
                    ? label + " (" + language + ")" : label
        }
        return Language.status(String(value || ""))
    }

    // ------------------------------------------------------------ 弹窗配置
    modal: true
    focus: true
    padding: 0
    closePolicy: root.installBusy ? Popup.NoAutoClose : Popup.CloseOnEscape
    anchors.centerIn: Overlay.overlay
    width: Math.min(1060, root.overlayWidth - 24)
    height: Math.min(840, root.overlayHeight - 24)

    onVisibleChanged: {
        if (!visible) {
            root.resetPreview()
            return
        }
        // 直接 open() 时（未走 openManager）也要拉一次状态。
        if (root.hasManager && Object.keys(root.snapshot || {}).length === 0)
            root.refresh()
    }

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.width: 1
        border.color: Theme.borderStrong

        FluentElevation {
            level: "overlay"
            target: root
        }
    }

    contentItem: ColumnLayout {
        spacing: 0

        // ------------------------------------------------------------ 头部
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: headerColumn.implicitHeight + 20
            color: Theme.panel

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: Theme.border
            }

            ColumnLayout {
                id: headerColumn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Theme.spacingLg
                spacing: Theme.spacingSm

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingMd

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("OCR 语言包")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontPageTitle
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    RowLayout {
                        visible: !root.compact
                        spacing: Theme.spacingSm

                        FluentStatusPill {
                            text: root.snapshot && root.snapshot.available === true
                                ? Language.text("可用") : Language.text("不可用")
                            status: root.snapshot && root.snapshot.available === true
                                ? "ok" : "fault"
                        }

                        FluentStatusPill {
                            visible: root.snapshot
                                     && root.snapshot.verificationAvailable === true
                            text: Language.text("可验签")
                            status: "ok"
                        }

                        FluentStatusPill {
                            visible: root.snapshot
                                     && root.snapshot.tesseractAvailable === true
                            text: Language.text("OCR 引擎就绪")
                            status: "ok"
                        }
                    }

                    FluentButton {
                        label: Language.text("刷新")
                        iconName: "refresh"
                        compact: true
                        available: root.hasManager && !root.loading
                                   && !root.installBusy
                        onClicked: root.refresh()
                    }
                }

                Flow {
                    Layout.fillWidth: true
                    Layout.preferredHeight: visible ? implicitHeight : 0
                    visible: root.compact
                    spacing: Theme.spacingSm

                    FluentStatusPill {
                        text: root.snapshot && root.snapshot.available === true
                            ? Language.text("可用") : Language.text("不可用")
                        status: root.snapshot && root.snapshot.available === true
                            ? "ok" : "fault"
                    }

                    FluentStatusPill {
                        visible: root.snapshot
                                 && root.snapshot.verificationAvailable === true
                        text: Language.text("可验签")
                        status: "ok"
                    }

                    FluentStatusPill {
                        visible: root.snapshot
                                 && root.snapshot.tesseractAvailable === true
                        text: Language.text("OCR 引擎就绪")
                        status: "ok"
                    }
                }

                Label {
                    Layout.fillWidth: true
                    text: {
                        const state = root.snapshot
                        if (!state || !state.dataPath)
                            return Language.text("有效目录：未连接管理器")
                        return Language.text("有效目录：") + String(state.dataPath)
                    }
                    color: Theme.textSecondary
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }

                Label {
                    Layout.fillWidth: true
                    text: {
                        const state = root.snapshot
                        if (!state)
                            return ""
                        const revision = state.policyRevision
                                ? String(state.policyRevision) : "-"
                        const active = state.activeRevision
                                ? String(state.activeRevision) : "-"
                        return Language.text("策略版本：") + revision
                                + "   "
                                + Language.text("生效版本：") + active
                                + "   "
                                + Language.text("语言包：")
                                + String(root.packageList.length)
                    }
                    color: Theme.textMuted
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
            }
        }

        // -------------------------------------------------------- 反馈信息
        Rectangle {
            Layout.fillWidth: true
            // 窄屏错误信息会换行，高度必须跟随 InfoBar，不能固定 44px。
            Layout.preferredHeight: root.feedbackText !== ""
                                    ? feedbackBar.implicitHeight + 12 : 0
            visible: root.feedbackText !== ""
            color: "transparent"

            FluentInfoBar {
                id: feedbackBar
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: Theme.spacingLg
                anchors.rightMargin: Theme.spacingLg
                anchors.topMargin: 6
                severity: root.feedbackSeverity
                title: root.feedbackText
                closable: false
                showIcon: true
            }
        }

        // ---------------------------------------------------------- 内容区
        ScrollView {
            id: bodyScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            ScrollBar.vertical: FluentScrollBar { }

            ColumnLayout {
                width: Math.max(0, bodyScroll.availableWidth - 20)
                spacing: Theme.spacingMd

                // ------------------------------------------------ 已安装语言
                FluentDetailSection {
                    Layout.fillWidth: true
                    title: Language.text("已安装语言")
                    tagText: String(root.installedList.length)

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spacingSm

                        Label {
                            Layout.fillWidth: true
                            visible: root.installedList.length === 0
                            text: Language.text("尚未安装任何语言包")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                        }

                        Repeater {
                            model: root.installedList
                            delegate: Rectangle {
                                id: installedCard
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: installedColumn.implicitHeight + 16
                                radius: Theme.controlRadius
                                color: Theme.surfaceAlt
                                border.width: 1
                                border.color: Theme.border

                                ColumnLayout {
                                    id: installedColumn
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 8
                                    spacing: 4

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: Theme.spacingSm

                                        Label {
                                            Layout.fillWidth: true
                                            text: String(installedCard.modelData.language || "")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontBody
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }

                                        FluentTag {
                                            text: root.formatBytes(installedCard.modelData.size)
                                            tone: "neutral"
                                        }

                                        FluentTag {
                                            visible: installedCard.modelData.inherited === true
                                            text: Language.text("继承")
                                            tone: "accent"
                                        }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: root.shortHash(installedCard.modelData.sha256)
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontCaption
                                        elide: Text.ElideRight
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("包：")
                                            + String(installedCard.modelData.packageId || "-")
                                            + "   "
                                            + Language.text("发布：")
                                            + String(installedCard.modelData.release || "-")
                                            + "   "
                                            + Language.text("签名密钥：")
                                            + String(installedCard.modelData.signerKeyId || "-")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.WrapAnywhere
                                    }
                                }
                            }
                        }
                    }
                }

                // -------------------------------------------------- 安装预览
                FluentDetailSection {
                    Layout.fillWidth: true
                    title: Language.text("安装预览")
                    tagText: root.previewReady
                        ? Language.text("可安装") : Language.text("待预览")

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spacingSm

                        GridLayout {
                            Layout.fillWidth: true
                            columns: root.compact ? 1 : 2
                            columnSpacing: Theme.spacingMd
                            rowSpacing: Theme.spacingSm

                            Label {
                                text: Language.text("来源")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontTable
                            }

                            FluentComboBox {
                                objectName: "ocrPackSourceCombo"
                                Layout.fillWidth: true
                                compact: true
                                enabled: !root.installBusy
                                model: {
                                    var ids = []
                                    for (var i = 0; i < root.sourceList.length; ++i)
                                        ids.push(String(root.sourceList[i].id || ""))
                                    return ids
                                }
                                currentIndex: {
                                    for (var i = 0; i < root.sourceList.length; ++i) {
                                        if (String(root.sourceList[i].id || "")
                                            === root.selectedSourceId)
                                            return i
                                    }
                                    return 0
                                }
                                displayText: root.sourceLabel(root.selectedSourceId)
                                onActivated: {
                                    if (root.installBusy)
                                        return
                                    const selected = currentIndex
                                    if (selected < 0 || selected >= root.sourceList.length)
                                        return
                                    root.selectedSourceId =
                                            String(root.sourceList[selected].id || "")
                                    root.onSourceChanged()
                                }
                            }

                            Label {
                                text: Language.text("语言包目录")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontTable
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Theme.spacingSm

                                FluentTextField {
                                    id: directoryField
                                    objectName: "ocrPackDirectoryField"
                                    Layout.fillWidth: true
                                    Layout.maximumWidth: Theme.fieldMaxWidth
                                    compact: true
                                    enabled: !root.installBusy
                                    text: root.packageDirectory
                                    placeholderText: Language.text("选择语言包目录")
                                    onTextEdited: {
                                        if (root.installBusy)
                                            return
                                        root.packageDirectory = text
                                        root.resetPreview()
                                    }
                                }

                                FluentButton {
                                    label: Language.text("浏览")
                                    iconName: "folder"
                                    compact: true
                                    available: !root.installBusy
                                    onClicked: root.browseDirectory()
                                }
                            }
                        }

                        Label {
                            objectName: "ocrPackUnsupportedSourceHint"
                            Layout.fillWidth: true
                            visible: !root.selectedSourceKindSupported
                            text: Language.text("当前版本仅支持本机目录语言包来源")
                            color: Theme.warning
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            wrapMode: Text.Wrap
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingSm

                            FluentButton {
                                objectName: "ocrPackPreviewButton"
                                label: Language.text("生成预览")
                                kind: "primary"
                                iconName: "search"
                                available: root.hasManager && root.canInstall && !root.busy
                                onClicked: root.requestPreview()
                            }

                            FluentButton {
                                objectName: "ocrPackInstallButton"
                                label: Language.text("确认安装")
                                kind: "primary"
                                iconName: "download"
                                available: root.canInstall && root.previewReady && !root.busy
                                onClicked: root.requestInstall()
                            }

                            FluentButton {
                                objectName: "ocrPackDiscardPreviewButton"
                                label: Language.text("放弃预览")
                                kind: "subtle"
                                compact: true
                                available: root.previewToken !== ""
                                           && !root.installBusy
                                onClicked: root.resetPreview()
                            }
                        }

                        Label {
                            objectName: "ocrPackInstallLockHint"
                            Layout.fillWidth: true
                            visible: root.installBusy
                            text: Language.text("正在安装语言包，来源与预览已锁定")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            wrapMode: Text.Wrap
                        }

                        Label {
                            Layout.fillWidth: true
                            visible: root.previewReport
                                    && root.previewReport.sourceLabel !== undefined
                            text: {
                                const report = root.previewReport
                                if (!report)
                                    return ""
                                return Language.text("来源：")
                                        + String(report.sourceLabel || "-")
                                        + "   "
                                        + Language.text("包：")
                                        + String(report.packageId || "-")
                                        + "   "
                                        + Language.text("发布：")
                                        + String(report.release || "-")
                            }
                            color: Theme.textSecondary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontCaption
                            wrapMode: Text.WrapAnywhere
                        }

                        Label {
                            Layout.fillWidth: true
                            visible: root.previewReport
                                    && root.previewReport.manifestSha256 !== undefined
                            text: Language.text("清单摘要：")
                                    + root.shortHash(root.previewReport.manifestSha256)
                                    + "   "
                                    + Language.text("签名指纹：")
                                    + root.shortHash(root.previewReport.signerFingerprint)
                            color: Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }

                        Repeater {
                            model: root.previewRows
                            delegate: Rectangle {
                                id: previewCard
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: previewRowColumn.implicitHeight + 14
                                radius: Theme.controlRadius
                                color: Theme.surfaceAlt
                                border.width: 1
                                border.color: Theme.border

                                ColumnLayout {
                                    id: previewRowColumn
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 7
                                    spacing: 3

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: Theme.spacingSm

                                        Label {
                                            Layout.fillWidth: true
                                            text: String(previewCard.modelData.language || "")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontTable
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }

                                        FluentTag {
                                            text: root.actionLabel(previewCard.modelData.action)
                                            tone: root.actionTone(previewCard.modelData.action)
                                        }

                                        Label {
                                            text: root.formatBytes(previewCard.modelData.size)
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                        }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        visible: root.rowMessage(previewCard.modelData) !== ""
                                        text: root.rowMessage(previewCard.modelData)
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.WrapAnywhere
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        visible: previewCard.modelData.currentSha256 !== undefined
                                                  && previewCard.modelData.currentSha256 !== null
                                                  && String(previewCard.modelData.currentSha256) !== ""
                                        text: Language.text("当前版本：")
                                                + root.shortHash(previewCard.modelData.currentSha256)
                                                + "   "
                                                + Language.text("当前包：")
                                                + String(previewCard.modelData.currentPackageId || "-")
                                                + "   "
                                                + Language.text("当前发布：")
                                                + String(previewCard.modelData.currentRelease || "-")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.Wrap
                                    }
                                }
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            visible: root.previewBlockers.length > 0
                            text: Language.text("阻塞项：")
                                    + root.previewBlockers.length
                            color: Theme.danger
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }

                        Repeater {
                            model: root.previewBlockers
                            delegate: Label {
                                id: blockerLabel
                                required property var modelData
                                Layout.fillWidth: true
                                text: root.statusText(blockerLabel.modelData)
                                color: Theme.danger
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.WrapAnywhere
                            }
                        }

                        Repeater {
                            model: root.previewWarnings
                            delegate: Label {
                                id: warningLabel
                                required property var modelData
                                Layout.fillWidth: true
                                text: root.statusText(warningLabel.modelData)
                                color: Theme.warning
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.WrapAnywhere
                            }
                        }
                    }
                }

                // -------------------------------------------- 来源与信任配置
                FluentDetailSection {
                    Layout.fillWidth: true
                    visible: root.canConfigure
                    title: Language.text("来源与信任配置")
                    tagText: root.draftDirty ? Language.text("未保存") : ""

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spacingSm

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("来源")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontTable
                            font.weight: Font.DemiBold
                        }

                        Repeater {
                            model: root.draftSources
                            delegate: Rectangle {
                                id: sourceCard
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                implicitHeight: sourceColumn.implicitHeight + 16
                                radius: Theme.controlRadius
                                color: Theme.surfaceAlt
                                border.width: 1
                                border.color: Theme.border

                                ColumnLayout {
                                    id: sourceColumn
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 8
                                    spacing: 6

                                    GridLayout {
                                        Layout.fillWidth: true
                                        columns: root.compact ? 1 : 2
                                        columnSpacing: Theme.spacingMd
                                        rowSpacing: 6

                                        Label {
                                            text: Language.text("标识")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        FluentTextField {
                                            Layout.fillWidth: true
                                            Layout.maximumWidth: Theme.fieldMaxWidth
                                            compact: true
                                            text: sourceCard.modelData.id
                                            onTextEdited: {
                                                sourceCard.modelData.id = text
                                                root.markDirty()
                                            }
                                        }

                                        Label {
                                            text: Language.text("名称")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        FluentTextField {
                                            Layout.fillWidth: true
                                            Layout.maximumWidth: Theme.fieldMaxWidth
                                            compact: true
                                            text: sourceCard.modelData.label
                                            onTextEdited: {
                                                sourceCard.modelData.label = text
                                                root.markDirty()
                                            }
                                        }

                                        Label {
                                            text: Language.text("类型")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        FluentTextField {
                                            Layout.fillWidth: true
                                            Layout.maximumWidth: Theme.fieldMaxWidth
                                            compact: true
                                            text: sourceCard.modelData.kind
                                            onTextEdited: {
                                                sourceCard.modelData.kind = text
                                                root.markDirty()
                                            }
                                        }

                                        Label {
                                            text: Language.text("根目录")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        FluentTextField {
                                            Layout.fillWidth: true
                                            Layout.maximumWidth: Theme.fieldMaxWidth
                                            compact: true
                                            text: sourceCard.modelData.rootPath
                                            onTextEdited: {
                                                sourceCard.modelData.rootPath = text
                                                root.markDirty()
                                            }
                                        }

                                        Label {
                                            text: Language.text("信任密钥")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        FluentTextField {
                                            Layout.fillWidth: true
                                            Layout.maximumWidth: Theme.fieldMaxWidth
                                            compact: true
                                            text: sourceCard.modelData.trustedKeyIds
                                            placeholderText: Language.text("密钥标识，逗号分隔")
                                            onTextEdited: {
                                                sourceCard.modelData.trustedKeyIds = text
                                                root.markDirty()
                                            }
                                        }

                                        Label {
                                            text: Language.text("启用")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        FluentSwitch {
                                            checked: sourceCard.modelData.enabled === true
                                            onToggled: {
                                                sourceCard.modelData.enabled = checked
                                                root.markDirty()
                                            }
                                        }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("metadata JSON")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }

                                    FluentTextArea {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 56
                                        text: sourceCard.modelData.metadataJson
                                        onTextChanged: {
                                            if (text === sourceCard.modelData.metadataJson)
                                                return
                                            sourceCard.modelData.metadataJson = text
                                            root.markDirty()
                                        }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("扩展字段 JSON（未知字段原样保留）")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }

                                    FluentTextArea {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 56
                                        text: sourceCard.modelData.extraJson
                                        onTextChanged: {
                                            if (text === sourceCard.modelData.extraJson)
                                                return
                                            sourceCard.modelData.extraJson = text
                                            root.markDirty()
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: Theme.spacingSm

                                        Label {
                                            Layout.fillWidth: true
                                            text: Language.text("来源")
                                                    + String(sourceCard.modelData.id || "")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideRight
                                        }

                                        FluentButton {
                                            label: Language.text("删除来源")
                                            kind: "danger"
                                            compact: true
                                            onClicked: root.removeDraftSource(sourceCard.index)
                                        }
                                    }
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingSm

                            FluentButton {
                                label: Language.text("添加来源")
                                iconName: "add"
                                compact: true
                                onClicked: root.addDraftSource()
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("信任密钥")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontTable
                            font.weight: Font.DemiBold
                        }

                        Repeater {
                            model: root.draftKeys
                            delegate: Rectangle {
                                id: keyCard
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                implicitHeight: keyColumn.implicitHeight + 16
                                radius: Theme.controlRadius
                                color: Theme.surfaceAlt
                                border.width: 1
                                border.color: Theme.border

                                ColumnLayout {
                                    id: keyColumn
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 8
                                    spacing: 6

                                    GridLayout {
                                        Layout.fillWidth: true
                                        columns: root.compact ? 1 : 2
                                        columnSpacing: Theme.spacingMd
                                        rowSpacing: 6

                                        Label {
                                            text: Language.text("标识")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        FluentTextField {
                                            Layout.fillWidth: true
                                            Layout.maximumWidth: Theme.fieldMaxWidth
                                            compact: true
                                            text: keyCard.modelData.id
                                            onTextEdited: {
                                                keyCard.modelData.id = text
                                                root.markDirty()
                                            }
                                        }

                                        Label {
                                            text: Language.text("名称")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        FluentTextField {
                                            Layout.fillWidth: true
                                            Layout.maximumWidth: Theme.fieldMaxWidth
                                            compact: true
                                            text: keyCard.modelData.label
                                            onTextEdited: {
                                                keyCard.modelData.label = text
                                                root.markDirty()
                                            }
                                        }

                                        Label {
                                            text: Language.text("启用")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        FluentSwitch {
                                            checked: keyCard.modelData.enabled === true
                                            onToggled: {
                                                keyCard.modelData.enabled = checked
                                                root.markDirty()
                                            }
                                        }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("公钥")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }

                                    FluentTextArea {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 64
                                        text: keyCard.modelData.publicKey
                                        onTextChanged: {
                                            if (text === keyCard.modelData.publicKey)
                                                return
                                            keyCard.modelData.publicKey = text
                                            root.markDirty()
                                        }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("metadata JSON")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }

                                    FluentTextArea {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 56
                                        text: keyCard.modelData.metadataJson
                                        onTextChanged: {
                                            if (text === keyCard.modelData.metadataJson)
                                                return
                                            keyCard.modelData.metadataJson = text
                                            root.markDirty()
                                        }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("扩展字段 JSON（未知字段原样保留）")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }

                                    FluentTextArea {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 56
                                        text: keyCard.modelData.extraJson
                                        onTextChanged: {
                                            if (text === keyCard.modelData.extraJson)
                                                return
                                            keyCard.modelData.extraJson = text
                                            root.markDirty()
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: Theme.spacingSm

                                        Label {
                                            Layout.fillWidth: true
                                            text: Language.text("密钥")
                                                    + String(keyCard.modelData.id || "")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideRight
                                        }

                                        FluentButton {
                                            label: Language.text("删除密钥")
                                            kind: "danger"
                                            compact: true
                                            onClicked: root.removeDraftKey(keyCard.index)
                                        }
                                    }
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingSm

                            FluentButton {
                                label: Language.text("添加密钥")
                                iconName: "add"
                                compact: true
                                onClicked: root.addDraftKey()
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("策略限制")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontTable
                            font.weight: Font.DemiBold
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: root.compact ? 1 : 2
                            columnSpacing: Theme.spacingMd
                            rowSpacing: 6

                            Label {
                                text: Language.text("条目上限")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                            }
                            FluentSpinBox {
                                Layout.fillWidth: true
                                Layout.maximumWidth: root.compact ? 1000000 : 140
                                compact: true
                                from: 0
                                to: 1000000
                                value: Number(root.draftLimits.maxEntries || 0)
                                onValueChanged: {
                                    if (value === Number(root.draftLimits.maxEntries || 0))
                                        return
                                    root.draftLimits.maxEntries = value
                                    root.markDirty()
                                }
                            }

                            Label {
                                text: Language.text("单文件字节上限")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                            }
                            FluentSpinBox {
                                Layout.fillWidth: true
                                Layout.maximumWidth: root.compact ? 1000000 : 140
                                compact: true
                                from: 0
                                to: 2000000000
                                value: Number(root.draftLimits.maxFileBytes || 0)
                                onValueChanged: {
                                    if (value === Number(root.draftLimits.maxFileBytes || 0))
                                        return
                                    root.draftLimits.maxFileBytes = value
                                    root.markDirty()
                                }
                            }

                            Label {
                                text: Language.text("整包字节上限")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                            }
                            FluentSpinBox {
                                Layout.fillWidth: true
                                Layout.maximumWidth: root.compact ? 1000000 : 140
                                compact: true
                                from: 0
                                to: 2000000000
                                value: Number(root.draftLimits.maxPackageBytes || 0)
                                onValueChanged: {
                                    if (value === Number(root.draftLimits.maxPackageBytes || 0))
                                        return
                                    root.draftLimits.maxPackageBytes = value
                                    root.markDirty()
                                }
                            }

                            Label {
                                text: Language.text("保留代数")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                            }
                            FluentSpinBox {
                                Layout.fillWidth: true
                                Layout.maximumWidth: root.compact ? 1000000 : 140
                                compact: true
                                from: 0
                                to: 1000
                                value: Number(root.draftLimits.maxGenerations || 0)
                                onValueChanged: {
                                    if (value === Number(root.draftLimits.maxGenerations || 0))
                                        return
                                    root.draftLimits.maxGenerations = value
                                    root.markDirty()
                                }
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("策略扩展字段 JSON")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontTable
                            font.weight: Font.DemiBold
                        }

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("未知顶层字段与 metadata 原样保留，可在此扩展")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            wrapMode: Text.Wrap
                        }

                        FluentTextArea {
                            objectName: "ocrPackPolicyExtraJsonField"
                            Layout.fillWidth: true
                            Layout.preferredHeight: 88
                            text: root.policyExtraJson
                            placeholderText: "{}"
                            onTextChanged: {
                                if (text === root.policyExtraJson)
                                    return
                                root.policyExtraJson = text
                                root.markDirty()
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingSm

                            FluentButton {
                                objectName: "ocrPackSavePolicyButton"
                                label: Language.text("保存策略")
                                kind: "primary"
                                iconName: "save"
                                available: root.canConfigure && root.hasManager
                                           && !root.installBusy
                                onClicked: root.savePolicy()
                            }

                            FluentButton {
                                label: Language.text("放弃改动")
                                kind: "subtle"
                                compact: true
                                available: root.draftDirty
                                onClicked: root.discardDraft()
                            }
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Theme.spacingSm
                }
            }
        }

        // ------------------------------------------------------------ 底部
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 56
            color: Theme.panel

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.border
            }

            RowLayout {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Theme.spacingLg
                anchors.rightMargin: Theme.spacingLg
                spacing: Theme.spacingSm

                Label {
                    Layout.fillWidth: true
                    text: root.stateWarnings.length > 0
                        ? Language.text("提示：") + String(root.stateWarnings.length)
                        : ""
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }

                FluentButton {
                    objectName: "ocrPackCloseButton"
                    label: Language.text("关闭")
                    kind: "subtle"
                    available: !root.installBusy
                    onClicked: root.close()
                }
            }
        }
    }

    // ------------------------------------------------------------ 后端信号
    Connections {
        target: root.manager
        ignoreUnknownSignals: true

        function onPreviewFinished(requestId, report) {
            root.handlePreviewFinished(requestId, report)
        }

        function onInstallFinished(requestId, result) {
            root.handleInstallFinished(requestId, result)
        }

        function onStateChanged() {
            root.refresh()
        }

        function onInventoryChanged(activeRevision) {
            root.refresh()
        }
    }

    FolderDialog {
        id: folderDialog
        title: Language.text("选择语言包目录")
        onAccepted: {
            if (root.installBusy)
                return
            root.packageDirectory = root.urlToPath(selectedFolder)
            root.resetPreview()
        }
    }

    Component.onCompleted: {
        if (root.autoOpen && !root.visible)
            root.open()
    }
}
