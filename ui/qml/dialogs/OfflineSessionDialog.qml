pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.core
import com.lcy.language
import com.lcy.theme
import "../components"
import "../logic/ApplicationConfig.js" as AppConfig

Popup {
    id: root
    objectName: "offlineSessionDialog"

    property var store: null
    property var images: []
    property var captureConfiguration: null
    property var applyArchivedConfiguration: null
    property string imagePath: ""
    property string selectedScriptFile: ""
    property string scriptCode: ""
    property string recipeId: ""
    property string recipeName: ""
    property string configurationVersion: ""

    property var sessionRows: []
    property string sessionFilterText: ""
    property string selectedSessionId: ""
    property var selectedSessionData: ({})
    property string feedbackText: ""
    property bool feedbackIsError: false
    property bool feedbackIsWarning: false

    property string newTitle: ""
    property int newScopeIndex: 0
    property string newExpectedText: ""
    property string newFeedbackText: ""
    property bool newFeedbackIsError: false

    property int compareLeftIndex: 0
    property int compareRightIndex: 0
    property var comparisonResult: ({})
    property int comparePage: 0
    property string compareFeedbackText: ""
    property string exportSessionId: ""
    property var exportSelectionIds: []
    property var batchExportIds: []
    property string deleteSessionId: ""
    property int cleanupKeepLatest: 10
    property bool cleanupPreserveBaselines: true
    property bool cleanupIncludeOpen: false
    property string cleanupFeedbackText: ""
    property bool cleanupFeedbackIsError: false
    property bool applyingArchivedConfiguration: false

    signal runRequested(string sessionId, var inputs, var expectedByInput,
                        string scriptFile, string scriptCode,
                        string configurationVersion)

    readonly property var selectedSummary: selectedSessionData.summary || ({})
    readonly property var archivedConfigurationPayload:
        selectedSessionData.archivedConfiguration || ({})
    readonly property bool hasArchivedConfiguration: {
        const payload = archivedConfigurationPayload
        return !!(payload && payload.configuration
                  && typeof payload.configuration === "object"
                  && Object.keys(payload.configuration).length > 0)
    }
    readonly property int archivedCredentialCount: {
        const fields = archivedConfigurationPayload.redactedFields || []
        return fields.length
    }
    readonly property int exportSelectionCount: exportSelectionIds.length
    readonly property var filteredSessionRows: {
        const query = String(sessionFilterText || "").trim().toLowerCase()
        if (query === "")
            return sessionRows
        const result = []
        for (var i = 0; i < sessionRows.length; ++i) {
            const row = sessionRows[i] || ({})
            const searchable = [
                row.id, row.title, row.recipeId, row.recipeName,
                row.configurationVersion, row.status, row.verdict
            ].map(function(value) {
                return String(value || "")
            }).join(" ").toLowerCase()
            if (searchable.indexOf(query) >= 0)
                result.push(row)
        }
        return result
    }
    readonly property int exportTargetCount: exportTargetIds().length
    readonly property int inputCount: selectedSessionData.inputs
                                                 ? selectedSessionData.inputs.length : 0
    readonly property int resultCount: selectedSessionData.results
                                                 ? selectedSessionData.results.length : 0
    readonly property bool allInputsCompleted: inputCount > 0 && resultCount >= inputCount
    readonly property bool selectedOpen: String(selectedSessionData.status || "") === "open"
    readonly property string recipeBaselineSessionId: {
        const rows = sessionRows
        const info = selectedSessionData
        if (!store || typeof store.baselineSessionId !== "function"
                || selectedSessionId === "" || rows === undefined || !info)
            return ""
        return String(store.baselineSessionId(
                           String(info.recipeId || "")) || "")
    }
    readonly property bool selectedBaseline: selectedSessionId !== ""
                                             && recipeBaselineSessionId === selectedSessionId
    readonly property var cleanupCandidateIds: {
        const rows = sessionRows
        if (!store || typeof store.cleanupCandidates !== "function"
                || rows === undefined)
            return []
        return store.cleanupCandidates(cleanupKeepLatest,
                                       cleanupPreserveBaselines,
                                       cleanupIncludeOpen) || []
    }
    readonly property int cleanupCandidateCount: cleanupCandidateIds.length
    readonly property var currentStats: {
        if (!selectedOpen)
            return selectedSummary
        var passed = 0
        var failed = 0
        var errors = 0
        var mismatches = 0
        const results = selectedSessionData.results || []
        for (var i = 0; i < results.length; ++i) {
            const item = results[i] || {}
            const matched = item.matchesExpected !== false
            if (!matched)
                mismatches += 1
            if (item.ok === true && matched)
                passed += 1
            else if (String(item.error || "") !== "")
                errors += 1
            else
                failed += 1
        }
        return { total: inputCount, passed: passed, failed: failed,
                 errors: errors, mismatches: mismatches }
    }
    readonly property string scriptDisplayName: String(selectedScriptFile || "")
                                                .replace(/(?:\.js)+$/i, "")
    readonly property string scriptFingerprint: fingerprintScript(scriptCode)
    readonly property bool hasScriptComparison: {
        const result = comparisonResult || ({})
        return String(result.leftScriptFingerprint || "") !== ""
                || String(result.rightScriptFingerprint || "") !== ""
                || Number(result.leftScriptLines || 0) > 0
                || Number(result.rightScriptLines || 0) > 0
    }
    readonly property string scriptComparisonSummary: {
        const result = comparisonResult || ({})
        if (result.ok !== true || !hasScriptComparison)
            return ""
        const leftFingerprint =
                String(result.leftScriptFingerprint || "—") || "—"
        const rightFingerprint =
                String(result.rightScriptFingerprint || "—") || "—"
        const leftLines = Number(result.leftScriptLines || 0)
        const rightLines = Number(result.rightScriptLines || 0)
        const lineDelta = Number(result.scriptLineDelta || 0)
        const deltaSuffix = lineDelta === 0
                ? "" : " (" + (lineDelta > 0 ? "+" : "") + String(lineDelta) + ")"
        return Language.text("脚本指纹") + " " + leftFingerprint
                + " → " + rightFingerprint
                + " · " + Language.text("脚本行数") + " "
                + String(leftLines) + " → " + String(rightLines) + deltaSuffix
                + " · " + (result.scriptChanged === true
                           ? Language.text("内容已变化") : Language.text("一致"))
    }
    readonly property var statModel: [
        { label: Language.text("固定输入"), value: String(inputCount),
          tone: inputCount > 0 ? "accent" : "neutral" },
        { label: Language.text("已完成"), value: String(resultCount),
          tone: resultCount >= inputCount && inputCount > 0 ? "success" : "neutral" },
        { label: Language.text("通过"), value: String(currentStats.passed || 0),
          tone: Number(currentStats.passed || 0) > 0 ? "success" : "neutral" },
        { label: Language.text("失败 / 差异"),
          value: String(Number(currentStats.failed || 0)
                        + Number(currentStats.errors || 0)) + " / "
                 + String(Number(currentStats.mismatches || 0)),
          tone: Number(currentStats.failed || 0)
                + Number(currentStats.errors || 0) > 0 ? "danger" : "neutral" }
    ]

    modal: true
    padding: 0
    width: Math.min(1160, (Overlay.overlay ? Overlay.overlay.width : 1280) - 40)
    height: Math.min(740, (Overlay.overlay ? Overlay.overlay.height : 800) - 40)
    anchors.centerIn: Overlay.overlay
    closePolicy: Popup.CloseOnEscape
    focus: true

    FluentPopupTransition {
        id: popupTransition
        target: root
        riseDistance: 14
    }
    enter: popupTransition.enterTransition
    exit: popupTransition.exitTransition

    function urlToPath(url) {
        return decodeURIComponent(String(url || "").replace(/^file:\/\//, ""))
    }

    function fileBaseName(path) {
        const normalized = String(path || "").replace(/\\/g, "/")
        const name = normalized.split("/").pop() || ""
        return name.replace(/\.[^.]+$/, "")
    }

    function safeInputId(path, used) {
        var id = fileBaseName(path)
                .replace(/[^A-Za-z0-9._-]/g, "_")
                .replace(/^\.+/, "")
        if (id === "")
            id = "input"
        var candidate = id
        var suffix = 2
        while (used[candidate]) {
            candidate = id + "-" + suffix
            suffix += 1
        }
        used[candidate] = true
        return candidate
    }

    function fingerprintScript(source) {
        const value = String(source || "")
        var hash = 2166136261
        for (var i = 0; i < value.length; ++i) {
            hash ^= value.charCodeAt(i)
            hash = Math.imul(hash, 16777619) >>> 0
        }
        const rendered = ("00000000" + hash.toString(16)).slice(-8)
        return rendered
    }

    function shortTime(value) {
        const text = String(value || "").replace("T", " ").replace("Z", "")
        return text.length >= 19 ? text.substring(0, 19) : text
    }

    function sessionById(id) {
        for (var i = 0; i < sessionRows.length; ++i) {
            if (String(sessionRows[i].id || "") === String(id || ""))
                return sessionRows[i]
        }
        return null
    }

    function sessionOptionLabel(index) {
        if (index < 0 || index >= sessionRows.length)
            return ""
        const row = sessionRows[index]
        return String(row.title || row.id || "") + " · "
                + statusLabel(String(row.status || ""))
                + (row.isBaseline === true
                   ? " · " + Language.text("基线") : "")
    }

    function statusLabel(status) {
        switch (String(status || "")) {
        case "open":
            return Language.text("进行中")
        case "completed":
            return Language.text("已完成")
        default:
            return String(status || "—")
        }
    }

    function statusTone(status) {
        switch (String(status || "")) {
        case "completed":
            return "success"
        case "open":
            return "accent"
        default:
            return "neutral"
        }
    }

    function verdictLabel(verdict) {
        switch (String(verdict || "")) {
        case "passed":
            return Language.text("通过")
        case "failed":
            return Language.text("未通过")
        case "":
            return Language.text("待完成")
        default:
            return String(verdict)
        }
    }

    function verdictTone(verdict) {
        switch (String(verdict || "")) {
        case "passed":
            return "success"
        case "failed":
            return "danger"
        default:
            return "neutral"
        }
    }

    function formatValue(value) {
        if (value === undefined || value === null)
            return "—"
        if (typeof value === "object") {
            try {
                return JSON.stringify(value)
            } catch (error) {
                return String(value)
            }
        }
        return String(value)
    }

    function formatConfigurationValue(value, present) {
        if (present !== true)
            return "—"
        return formatValue(value)
    }

    function resultForInput(inputId) {
        const results = selectedSessionData.results || []
        for (var i = 0; i < results.length; ++i) {
            if (String(results[i].inputId || "") === String(inputId || ""))
                return results[i]
        }
        return ({})
    }

    function refreshSessions(preferredId) {
        const previous = preferredId !== undefined && preferredId !== null
                ? String(preferredId) : selectedSessionId
        if (store)
            store.refresh()
        sessionRows = store ? (store.sessions || []) : []
        pruneExportSelection()
        var target = previous
        if (target === "" || sessionById(target) === null)
            target = sessionRows.length > 0 ? String(sessionRows[0].id || "") : ""
        selectedSessionId = target
        loadSelectedSession()
        if (compareRightIndex >= sessionRows.length)
            compareRightIndex = Math.max(0, sessionRows.length - 1)
        if (compareLeftIndex >= sessionRows.length)
            compareLeftIndex = 0
    }

    function loadSelectedSession() {
        if (!store || selectedSessionId === "") {
            selectedSessionData = ({})
            return
        }
        selectedSessionData = store.loadSession(selectedSessionId) || ({})
    }

    function selectSession(id) {
        const target = String(id || "")
        if (sessionById(target) === null)
            return
        selectedSessionId = target
        comparisonResult = ({})
        feedbackText = ""
        feedbackIsError = false
        feedbackIsWarning = false
        loadSelectedSession()
    }

    function openDialog(preferredId) {
        feedbackText = ""
        feedbackIsError = false
        feedbackIsWarning = false
        comparisonResult = ({})
        comparePage = 0
        refreshSessions(preferredId)
        open()
    }

    function openNewSession() {
        newTitle = Language.text("离线验收") + " "
                + shortTime(new Date().toISOString()).substring(0, 16)
        newScopeIndex = 0
        newExpectedText = ""
        newFeedbackText = ""
        newFeedbackIsError = false
        newSessionPopup.open()
        Qt.callLater(function() {
            if (newSessionPopup.visible)
                newTitleField.forceActiveFocus()
        })
    }

    function parseExpectedMap() {
        const text = String(newExpectedText || "").trim()
        if (text === "")
            return ({})
        var parsed
        try {
            parsed = JSON.parse(text)
        } catch (error) {
            return null
        }
        if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed))
            return null
        return parsed
    }

    function scopePaths() {
        var result = []
        if (newScopeIndex === 1 && images.length > 0) {
            for (var i = 0; i < images.length; ++i)
                result.push(String(root.imagePathForImage(images[i]) || ""))
        } else if (imagePath !== "") {
            result.push(imagePath)
        }
        return result.filter(function(path) { return path !== "" })
    }

    function imagePathForImage(name) {
        const value = String(name || "")
        if (value === "")
            return ""
        if (value.startsWith("/") || /^[A-Za-z]:\//.test(value))
            return value
        const normalized = imagePath.replace(/\\/g, "/")
        const slash = normalized.lastIndexOf("/")
        const directory = slash > 0 ? normalized.substring(0, slash) : FileConfig.tempDir()
        return directory + "/" + value
    }

    function createInputs(paths) {
        const used = ({})
        var inputs = []
        for (var i = 0; i < paths.length; ++i) {
            inputs.push({
                id: safeInputId(paths[i], used),
                path: paths[i]
            })
        }
        return inputs
    }

    function validateExpectedKeys(expectedMap, inputs) {
        const keys = Object.keys(expectedMap)
        for (var i = 0; i < keys.length; ++i) {
            var matched = false
            for (var j = 0; j < inputs.length; ++j) {
                if (keys[i] === inputs[j].id || keys[i] === inputs[j].path) {
                    matched = true
                    break
                }
            }
            if (!matched)
                return keys[i]
        }
        return ""
    }

    function createAndRunSession() {
        newFeedbackText = ""
        newFeedbackIsError = false
        if (!store) {
            newFeedbackText = Language.text("离线会话存储不可用")
            newFeedbackIsError = true
            return
        }
        if (selectedScriptFile === "" || String(scriptCode || "").trim() === "") {
            newFeedbackText = Language.text("请先在图像浏览页选择非空窗口脚本")
            newFeedbackIsError = true
            return
        }
        const paths = scopePaths()
        if (paths.length === 0) {
            newFeedbackText = Language.text("请先选择至少一张固定输入图像")
            newFeedbackIsError = true
            return
        }
        const expectedMap = parseExpectedMap()
        if (expectedMap === null) {
            newFeedbackText = Language.text("期望值必须是 JSON 对象，例如 {\"input-1\":\"OK\"}")
            newFeedbackIsError = true
            return
        }
        const inputs = createInputs(paths)
        const invalidKey = validateExpectedKeys(expectedMap, inputs)
        if (invalidKey !== "") {
            newFeedbackText = Language.text("期望值键未匹配输入 ID 或路径：") + invalidKey
            newFeedbackIsError = true
            return
        }
        const baseVersion = configurationVersion !== ""
                ? configurationVersion : "draft"
        const version = baseVersion
        const snapshot = {
            source: "imageBrowser",
            recipeName: recipeName,
            scriptFile: selectedScriptFile,
            scriptCode: scriptCode,
            scriptFingerprint: scriptFingerprint,
            imageDirectory: imagePath.replace(/\\/g, "/").split("/").slice(0, -1).join("/")
        }
        var archivedConfiguration = ({})
        if (typeof captureConfiguration === "function") {
            try {
                archivedConfiguration = AppConfig.captureArchivedConfiguration(
                            captureConfiguration() || ({}))
            } catch (error) {
                archivedConfiguration = ({})
            }
        }
        const sessionId = store.beginSession(
                    String(newTitle || "").trim(),
                    recipeId !== "" ? recipeId : "offline-retest",
                    version, inputs, snapshot, expectedMap,
                    archivedConfiguration)
        if (String(sessionId || "") === "") {
            newFeedbackText = String(store.lastError || "")
                    || Language.text("创建离线验收会话失败")
            newFeedbackIsError = true
            return
        }
        refreshSessions(sessionId)
        newSessionPopup.close()
        runRequested(sessionId, inputs, expectedMap, selectedScriptFile,
                     scriptCode, version)
        close()
    }

    function finishSelectedSession() {
        feedbackText = ""
        feedbackIsError = false
        feedbackIsWarning = false
        if (!store || selectedSessionId === "")
            return
        const result = store.finishSession(selectedSessionId) || ({})
        if (result.ok !== true) {
            feedbackIsError = true
            feedbackText = String(result.error || store.lastError || "")
                    || Language.text("完成会话失败")
            return
        }
        refreshSessions(selectedSessionId)
        feedbackIsError = result.verdict === "failed"
        feedbackIsWarning = false
        const archivedText = result.verdict === "passed"
                ? Language.text("验收会话已通过并归档")
                : Language.text("验收会话已归档，存在未通过或预期差异项")
        feedbackText = result.baselineAssigned === true
                ? archivedText + " · " + Language.text("已自动设为该配方基线")
                : archivedText
    }

    function toggleBaseline() {
        feedbackText = ""
        feedbackIsError = false
        feedbackIsWarning = false
        if (!store || selectedSessionId === "")
            return
        const enabled = !root.selectedBaseline
        const result = store.setBaseline(selectedSessionId, enabled) || ({})
        if (result.ok !== true) {
            feedbackIsError = true
            feedbackText = String(result.error || store.lastError || "")
                    || Language.text(enabled ? "设置基线失败" : "取消基线失败")
            return
        }
        refreshSessions(selectedSessionId)
        feedbackIsError = false
        feedbackIsWarning = false
        feedbackText = enabled
                ? Language.text("已将当前会话设为基线")
                : Language.text("已取消基线")
    }

    function rerunSelectedSession() {
        feedbackText = ""
        feedbackIsError = false
        feedbackIsWarning = false
        if (!store || selectedSessionId === "")
            return
        const plan = store.rerunPlan(selectedSessionId) || ({})
        if (plan.ok !== true) {
            feedbackIsError = true
            feedbackText = String(plan.error || store.lastError || "")
                    || Language.text("无法生成复跑计划")
            return
        }
        const planned = plan.inputs || []
        const used = ({})
        var inputs = []
        var expectedByInput = ({})
        for (var i = 0; i < planned.length; ++i) {
            const item = planned[i] || {}
            const path = String(item.rerunPath || item.originalPath || "")
            if (path === "")
                continue
            var originalId = String(item.id || "")
                    .replace(/[^A-Za-z0-9._-]/g, "_")
                    .replace(/^\.+/, "")
            var id = originalId !== "" ? originalId : safeInputId(path, used)
            if (used[id]) {
                var suffix = 2
                var base = id
                while (used[base + "-" + suffix])
                    suffix += 1
                id = base + "-" + suffix
            }
            used[id] = true
            const input = { id: id, path: path, notes: String(item.notes || "") }
            inputs.push(input)
            if (item.hasExpected === true)
                expectedByInput[id] = item.expected
        }
        if (inputs.length === 0) {
            feedbackIsError = true
            feedbackText = Language.text("归档输入不存在，无法复跑")
            return
        }
        const snapshot = plan.configurationSnapshot || ({})
        const archivedScriptFile = String(snapshot.scriptFile || "")
        const archivedScriptCode = String(snapshot.scriptCode || "")
        const rerunScriptFile = archivedScriptFile !== ""
                ? archivedScriptFile : selectedScriptFile
        const rerunScriptCode = archivedScriptCode.trim() !== ""
                ? archivedScriptCode : scriptCode
        if (rerunScriptFile === "" || String(rerunScriptCode || "").trim() === "") {
            feedbackIsError = true
            feedbackText = Language.text("归档会话缺少脚本快照，无法按原配置复跑")
            return
        }
        const archivedVersion = String(plan.configurationVersion || "")
        const rerunVersion = archivedVersion !== "" ? archivedVersion : "draft"
        snapshot.rerunOfSessionId = selectedSessionId
        const sessionId = store.beginSession(
                    String(plan.title || "") + " · " + Language.text("复跑"),
                    String(plan.recipeId || ""),
                    rerunVersion,
                    inputs, snapshot, expectedByInput,
                    plan.archivedConfiguration || ({}))
        if (String(sessionId || "") === "") {
            feedbackIsError = true
            feedbackText = String(store.lastError || "")
                    || Language.text("创建复跑会话失败")
            return
        }
        refreshSessions(sessionId)
        runRequested(sessionId, inputs, expectedByInput, rerunScriptFile,
                     rerunScriptCode, rerunVersion)
        close()
    }

    function requestExport() {
        if (selectedSessionId === "" || !store)
            return
        exportSessionId = selectedSessionId
        exportDialog.open()
    }

    function exportToPath(path) {
        const result = store.exportSession(exportSessionId, urlToPath(path)) || ({})
        if (result.ok !== true) {
            feedbackIsError = true
            feedbackText = String(result.error || store.lastError || "")
                    || Language.text("导出验收会话失败")
            return
        }
        feedbackIsError = false
        feedbackIsWarning = false
        feedbackText = Language.text("验收会话已导出") + " · "
                + Language.text("附件") + " " + String(result.artifactCount || 0)
    }

    function importFromPath(path) {
        const result = store ? (store.importSession(urlToPath(path)) || ({})) : ({})
        if (result.ok !== true) {
            feedbackIsError = true
            feedbackText = String(result.error || (store ? store.lastError : ""))
                    || Language.text("导入验收会话失败")
            return
        }
        refreshSessions(String(result.sessionId || ""))
        feedbackIsError = false
        feedbackIsWarning = false
        feedbackText = Language.text("验收会话已导入") + " · "
                + Language.text("附件") + " " + String(result.artifactCount || 0)
    }

    function requestBatchExport() {
        feedbackText = ""
        feedbackIsError = false
        feedbackIsWarning = false
        if (!store || exportTargetCount === 0)
            return
        batchExportIds = exportTargetIds()
        batchExportDialog.open()
    }

    function isExportSelected(sessionId) {
        return exportSelectionIds.indexOf(String(sessionId || "")) >= 0
    }

    function setExportSelected(sessionId, selected) {
        const id = String(sessionId || "")
        if (id === "")
            return
        const next = []
        for (var i = 0; i < exportSelectionIds.length; ++i) {
            if (String(exportSelectionIds[i] || "") !== id)
                next.push(exportSelectionIds[i])
        }
        if (selected === true)
            next.push(id)
        exportSelectionIds = next
    }

    function pruneExportSelection() {
        const retained = []
        for (var i = 0; i < exportSelectionIds.length; ++i) {
            const id = String(exportSelectionIds[i] || "")
            if (id !== "" && sessionById(id) !== null)
                retained.push(id)
        }
        exportSelectionIds = retained
    }

    function selectedExportIds() {
        const result = []
        for (var i = 0; i < sessionRows.length; ++i) {
            const id = String(sessionRows[i].id || "")
            if (id !== "" && isExportSelected(id))
                result.push(id)
        }
        return result
    }

    function exportTargetIds() {
        const selected = selectedExportIds()
        if (selected.length > 0)
            return selected
        const result = []
        for (var i = 0; i < filteredSessionRows.length; ++i) {
            const id = String(filteredSessionRows[i].id || "")
            if (id !== "")
                result.push(id)
        }
        return result
    }

    function clearSessionFilter() {
        sessionFilterText = ""
    }

    function exportBatchToDirectory(folderUrl) {
        const directory = urlToPath(folderUrl)
        if (directory === "" || !store)
            return
        const ids = batchExportIds.length > 0
                ? batchExportIds : exportTargetIds()
        const result = store.exportSessionsToDirectory(ids, directory) || ({})
        if (result.ok !== true) {
            feedbackIsError = true
            const failed = (result.failedIds || []).length
            feedbackText = failed > 0
                    ? Language.text("部分会话导出失败") + " · "
                      + Language.text("失败") + " " + String(failed)
                    : String(result.error || store.lastError || "")
                      || Language.text("批量导出失败")
            return
        }
        feedbackIsError = false
        feedbackIsWarning = false
        feedbackText = Language.text("已导出") + " "
                + String(result.exportedCount || 0) + " "
                + Language.text("个会话") + " · " + directory
        exportSelectionIds = []
    }

    function archivedConfigurationRecipeName() {
        const snapshot = selectedSessionData.configurationSnapshot || ({})
        return String(snapshot.recipeName
                      || selectedSessionData.recipeId || "")
    }

    function requestApplyArchivedConfiguration() {
        if (!hasArchivedConfiguration || applyingArchivedConfiguration
                || typeof applyArchivedConfiguration !== "function")
            return
        applyConfigurationConfirmDialog.open()
    }

    function confirmApplyArchivedConfiguration() {
        if (!hasArchivedConfiguration || applyingArchivedConfiguration
                || typeof applyArchivedConfiguration !== "function") {
            applyConfigurationConfirmDialog.close()
            return
        }
        applyingArchivedConfiguration = true
        feedbackIsWarning = false
        var currentConfiguration = ({})
        if (typeof captureConfiguration === "function") {
            try {
                currentConfiguration = captureConfiguration() || ({})
            } catch (error) {
                currentConfiguration = ({})
            }
        }
        const prepared = AppConfig.prepareArchivedConfigurationForApply(
                    archivedConfigurationPayload, currentConfiguration)
        if (prepared.ok !== true) {
            applyingArchivedConfiguration = false
            applyConfigurationConfirmDialog.close()
            feedbackIsError = true
            feedbackText = String(prepared.error || "")
                    || Language.text("归档配置快照无效")
            return
        }
        const report = applyArchivedConfiguration(
                    prepared.configuration) || ({})
        applyingArchivedConfiguration = false
        applyConfigurationConfirmDialog.close()
        if (report.ok !== true) {
            feedbackIsError = true
            const detail = String(report.error || "")
                    || Language.text("应用归档配置失败")
            const rollback = report.rolledBack === true
                    ? " · " + Language.text("已自动回滚")
                    : (report.snapshotCaptured === true
                       && String(report.rollbackError || "") !== ""
                       ? " · " + Language.text("回滚失败：")
                         + String(report.rollbackError || "")
                       : "")
            feedbackText = detail + rollback
            return
        }
        feedbackIsError = false
        feedbackIsWarning = prepared.missingCredentials.length > 0
        feedbackText = Language.text("已应用归档配置")
                + (String(selectedSessionData.configurationVersion || "") !== ""
                   ? " · " + String(selectedSessionData.configurationVersion)
                   : "")
        if (prepared.missingCredentials.length > 0)
            feedbackText += " · " + Language.text("以下连接未回填现场凭据：")
                    + prepared.missingCredentials.join(", ")
    }

    function requestDelete() {
        if (selectedSessionId === "")
            return
        deleteSessionId = selectedSessionId
        deletePopup.open()
    }

    function confirmDelete() {
        const target = deleteSessionId !== "" ? deleteSessionId : selectedSessionId
        if (target === "" || !store) {
            deletePopup.close()
            return
        }
        if (!store.discardSession(target)) {
            feedbackIsError = true
            feedbackText = String(store.lastError || "")
                    || Language.text("删除验收会话失败")
            deletePopup.close()
            return
        }
        deleteSessionId = ""
        deletePopup.close()
        refreshSessions("")
        feedbackIsError = false
        feedbackIsWarning = false
        feedbackText = Language.text("验收会话已删除")
    }

    function openCleanup() {
        cleanupFeedbackText = ""
        cleanupFeedbackIsError = false
        refreshSessions(selectedSessionId)
        cleanupPopup.open()
    }

    function cleanupPreviewText() {
        const ids = cleanupCandidateIds
        if (ids.length === 0)
            return ""
        const titles = []
        for (var i = 0; i < ids.length && i < 3; ++i) {
            const row = sessionById(String(ids[i]))
            if (row)
                titles.push(String(row.title || ids[i]))
        }
        if (ids.length > 3)
            titles.push("…")
        return titles.join(" · ")
    }

    function confirmCleanup() {
        cleanupFeedbackText = ""
        cleanupFeedbackIsError = false
        if (!store || cleanupCandidateCount === 0)
            return
        const result = store.pruneSessions(cleanupKeepLatest,
                                           cleanupPreserveBaselines,
                                           cleanupIncludeOpen) || ({})
        if (result.ok !== true) {
            cleanupFeedbackIsError = true
            cleanupFeedbackText = String(result.error || store.lastError || "")
                    || Language.text("清理会话失败")
            return
        }
        cleanupPopup.close()
        refreshSessions(selectedSessionId)
        feedbackIsError = false
        feedbackIsWarning = false
        feedbackText = Language.text("已清理旧会话") + " · "
                + String(result.removedCount || 0)
    }

    function openCompare() {
        if (sessionRows.length < 2) {
            feedbackIsError = true
            feedbackText = Language.text("至少需要两个离线会话才能比较")
            return
        }
        compareFeedbackText = ""
        comparisonResult = ({})
        comparePage = 0
        const selectedIndex = sessionRows.findIndex(function(row) {
            return String(row.id || "") === selectedSessionId
        })
        const baselineIndex = sessionRows.findIndex(function(row) {
            return row.isBaseline === true
        })
        if (baselineIndex >= 0) {
            compareLeftIndex = baselineIndex
            compareRightIndex = selectedIndex >= 0 && selectedIndex !== baselineIndex
                    ? selectedIndex
                    : (baselineIndex === 0 ? 1 : 0)
        } else {
            compareLeftIndex = Math.max(0, selectedIndex)
            compareRightIndex = compareLeftIndex === 0 ? 1 : 0
        }
        comparePopup.open()
    }

    function runComparison() {
        compareFeedbackText = ""
        comparePage = 0
        if (compareLeftIndex < 0 || compareRightIndex < 0
                || compareLeftIndex >= sessionRows.length
                || compareRightIndex >= sessionRows.length)
            return
        const leftId = String(sessionRows[compareLeftIndex].id || "")
        const rightId = String(sessionRows[compareRightIndex].id || "")
        const result = store.compareSessions(leftId, rightId) || ({})
        if (result.ok !== true) {
            comparisonResult = ({})
            compareFeedbackText = String(result.error || store.lastError || "")
                    || Language.text("会话比较失败")
            return
        }
        comparisonResult = result
    }

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.width: 1
        border.color: Theme.borderStrong
    }

    FluentElevation {
        level: "overlay"
        target: root
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            FluentIconBadge {
                iconName: "history"
                size: 36
                iconSize: 18
                Accessible.ignored: true
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Label {
                    Layout.fillWidth: true
                    text: Language.text("离线验收会话")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("固定输入、配置版本、结果与附件归档后，可完成验收、复跑和跨会话比较")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
            }

            FluentButton {
                objectName: "offlineSessionNewButton"
                compact: true
                kind: "primary"
                iconName: "plus"
                label: Language.text("新建验收")
                onClicked: root.openNewSession()
            }
            FluentButton {
                objectName: "offlineSessionImportButton"
                compact: true
                iconName: "folder"
                label: Language.text("导入")
                onClicked: importDialog.open()
            }
            FluentButton {
                objectName: "offlineSessionCompareButton"
                compact: true
                iconName: "copy"
                label: Language.text("比较")
                available: root.sessionRows.length >= 2
                onClicked: root.openCompare()
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "refresh"
                ToolTip.text: Language.text("刷新会话")
                ToolTip.delay: 350
                onClicked: root.refreshSessions(root.selectedSessionId)
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "close"
                ToolTip.text: Language.text("关闭")
                ToolTip.delay: 350
                onClicked: root.close()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 12

            Rectangle {
                Layout.preferredWidth: 286
                Layout.minimumWidth: 260
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    FluentPanelHeader {
                        title: Language.text("会话归档")
                        meta: root.exportSelectionCount > 0
                              ? Language.text("已选") + " "
                                + String(root.exportSelectionCount)
                              : String(root.sessionFilterText || "").trim() !== ""
                                ? String(root.filteredSessionRows.length) + " / "
                                  + String(root.sessionRows.length)
                              : String(root.sessionRows.length)
                        FluentButton {
                            objectName: "offlineSessionExportAllButton"
                            compact: true
                            kind: "subtle"
                            iconName: "save"
                            ToolTip.text: root.exportSelectionCount > 0
                                          ? Language.text("导出所选会话")
                                          : Language.text("导出全部会话")
                            ToolTip.delay: 350
                            available: root.exportTargetCount > 0
                            onClicked: root.requestBatchExport()
                        }
                        FluentButton {
                            objectName: "offlineSessionCleanupButton"
                            compact: true
                            kind: "subtle"
                            iconName: "clear"
                            ToolTip.text: Language.text("清理旧会话")
                            ToolTip.delay: 350
                            available: root.sessionRows.length > 0
                            onClicked: root.openCleanup()
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        FluentTextField {
                            objectName: "offlineSessionFilterField"
                            compact: true
                            Layout.fillWidth: true
                            placeholderText: Language.text("筛选会话标题、配方或版本")
                            accessibleLabel: placeholderText
                            text: root.sessionFilterText
                            onTextEdited: root.sessionFilterText = text
                        }
                        FluentButton {
                            objectName: "offlineSessionClearFilterButton"
                            compact: true
                            kind: "subtle"
                            iconName: "close"
                            visible: root.sessionFilterText !== ""
                            ToolTip.text: Language.text("清除筛选")
                            ToolTip.delay: 350
                            onClicked: root.clearSessionFilter()
                        }
                    }

                    ListView {
                        id: sessionList
                        objectName: "offlineSessionList"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 6
                        model: root.filteredSessionRows
                        visible: root.filteredSessionRows.length > 0
                        ScrollBar.vertical: FluentScrollBar { }

                        delegate: Rectangle {
                            id: sessionDelegate
                            required property var modelData
                            readonly property bool selected: root.selectedSessionId
                                                                     === String(modelData.id || "")

                            width: sessionList.width - 8
                            height: 84
                            radius: Theme.controlRadius
                            color: selected ? Theme.selection
                                            : sessionHover.containsMouse ? Theme.hover
                                                                         : Theme.surface
                            border.width: 1
                            border.color: selected ? Theme.accent : Theme.border

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 8
                                anchors.leftMargin: 30
                                spacing: 3

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Label {
                                        Layout.fillWidth: true
                                        text: String(sessionDelegate.modelData.title || "")
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontTable
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                    }
                                    FluentTag {
                                        visible: sessionDelegate.modelData.isBaseline === true
                                        text: Language.text("基线")
                                        tone: "accent"
                                    }
                                    FluentTag {
                                        text: root.statusLabel(String(
                                                   sessionDelegate.modelData.status || ""))
                                        tone: root.statusTone(String(
                                                  sessionDelegate.modelData.status || ""))
                                    }
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: String(sessionDelegate.modelData.configurationVersion || "—")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                    elide: Text.ElideMiddle
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Label {
                                        text: Language.text("输入")
                                              + " " + String(sessionDelegate.modelData.inputCount || 0)
                                              + " · " + Language.text("结果")
                                              + " " + String(sessionDelegate.modelData.resultCount || 0)
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                    }
                                    Item { Layout.fillWidth: true }
                                    Label {
                                        text: root.shortTime(String(
                                                   sessionDelegate.modelData.updatedAt || ""))
                                              .substring(5, 16)
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontMicro
                                    }
                                }
                            }

                            MouseArea {
                                id: sessionHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectSession(
                                               String(sessionDelegate.modelData.id || ""))
                            }

                            FluentCheckBox {
                                objectName: "offlineSessionExportCheck"
                                z: 2
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.leftMargin: 3
                                anchors.topMargin: 5
                                width: 20
                                height: 20
                                padding: 0
                                spacing: 0
                                text: ""
                                checked: root.isExportSelected(String(
                                                                  sessionDelegate.modelData.id || ""))
                                Accessible.name: Language.text("选择导出此会话")
                                                 + " " + String(
                                                     sessionDelegate.modelData.title || "")
                                ToolTip.text: Language.text("选择导出此会话")
                                ToolTip.delay: 350
                                onClicked: root.setExportSelected(
                                               String(sessionDelegate.modelData.id || ""),
                                               checked)
                            }
                        }
                    }

                    FluentEmptyState {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: root.filteredSessionRows.length === 0
                        iconName: "history"
                        title: root.sessionRows.length === 0
                               ? Language.text("暂无离线验收会话")
                               : Language.text("没有匹配的会话")
                        description: root.sessionRows.length === 0
                                     ? Language.text("新建会话后会冻结输入图像与脚本指纹，并归档结果")
                                     : Language.text("调整关键词或清除筛选")
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8
                    visible: root.selectedSessionId !== ""

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: String(root.selectedSessionData.title || "")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSubtitle
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        FluentTag {
                            text: root.statusLabel(String(
                                       root.selectedSessionData.status || ""))
                            tone: root.statusTone(String(
                                      root.selectedSessionData.status || ""))
                        }
                        FluentTag {
                            text: root.verdictLabel(String(
                                       root.selectedSessionData.verdict || ""))
                            tone: root.verdictTone(String(
                                      root.selectedSessionData.verdict || ""))
                        }
                        FluentTag {
                            objectName: "offlineSessionBaselineTag"
                            visible: root.selectedBaseline
                            text: Language.text("基线")
                            tone: "accent"
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("配方") + " "
                                  + (String(root.selectedSessionData.recipeId || "")
                                     || "—")
                                  + " · " + Language.text("版本") + " "
                                  + (String(root.selectedSessionData.configurationVersion || "")
                                     || "—")
                            color: Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            elide: Text.ElideMiddle
                        }
                        Label {
                            text: root.shortTime(String(
                                       root.selectedSessionData.startedAt || ""))
                            color: Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                        }
                    }

                    Rectangle {
                        objectName: "offlineSessionArchivedConfigurationBar"
                        Layout.fillWidth: true
                        Layout.preferredHeight: 40
                        visible: root.hasArchivedConfiguration
                        radius: Theme.controlRadius
                        color: Theme.surfaceAlt
                        border.width: 1
                        border.color: Theme.border

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            spacing: 8

                            FluentIcon {
                                name: "settings"
                                Layout.preferredWidth: 16
                                Layout.preferredHeight: 16
                                color: Theme.data
                                Accessible.ignored: true
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                Label {
                                    Layout.fillWidth: true
                                    text: Language.text("归档整机配置")
                                          + (root.archivedCredentialCount > 0
                                             ? " · " + Language.text("已脱敏")
                                               + " " + String(root.archivedCredentialCount)
                                             : "")
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: Language.text("应用仅替换当前工作区，不切换或覆盖已保存配方")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontMicro
                                    elide: Text.ElideRight
                                }
                            }
                            FluentButton {
                                objectName: "offlineSessionApplyConfigurationButton"
                                compact: true
                                iconName: "settings"
                                label: root.applyingArchivedConfiguration
                                       ? Language.text("正在应用…")
                                       : Language.text("应用归档配置")
                                available: root.hasArchivedConfiguration
                                           && !root.applyingArchivedConfiguration
                                           && typeof root.applyArchivedConfiguration
                                              === "function"
                                ToolTip.text: typeof root.applyArchivedConfiguration
                                              === "function"
                                              ? Language.text("确认后把归档整机配置应用到当前工作区")
                                              : Language.text("当前页面不支持应用归档配置")
                                ToolTip.delay: 350
                                onClicked: root.requestApplyArchivedConfiguration()
                            }
                        }
                    }

                    FluentStatStrip {
                        Layout.fillWidth: true
                        model: root.statModel
                        cellHeight: 50
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 28
                        Layout.leftMargin: 6
                        Layout.rightMargin: 6
                        spacing: 8

                        Label {
                            Layout.preferredWidth: 144
                            text: Language.text("固定输入")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                            horizontalAlignment: Text.AlignLeft
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("实际值 / 错误")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                            horizontalAlignment: Text.AlignLeft
                        }
                        Label {
                            Layout.preferredWidth: 90
                            text: Language.text("期望 / 判定")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                            horizontalAlignment: Text.AlignLeft
                        }
                        Label {
                            Layout.preferredWidth: 64
                            text: Language.text("耗时")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                            horizontalAlignment: Text.AlignRight
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    Flickable {
                        id: inputResultFlick
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: width
                        contentHeight: inputResultColumn.height
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: FluentScrollBar { }

                        Column {
                            id: inputResultColumn
                            width: Math.max(0, inputResultFlick.width - 8)

                            Repeater {
                                model: root.selectedSessionData.inputs || []

                                Rectangle {
                                    id: inputRow
                                    required property var modelData
                                    readonly property var resultData:
                                        root.resultForInput(String(modelData.id || ""))
                                    readonly property bool hasMismatch:
                                        resultData.hasExpected === true
                                        && resultData.matchesExpected === false

                                    width: inputResultColumn.width
                                    height: 48
                                    color: resultData.ok === true
                                           ? (hasMismatch ? Theme.warningSoft
                                                          : Theme.tableRow)
                                           : resultData.inputId !== undefined
                                             ? Theme.dangerSoft
                                             : Theme.surface

                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        height: 1
                                        color: Theme.border
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 6
                                        anchors.rightMargin: 6
                                        spacing: 8

                                        ColumnLayout {
                                            Layout.fillWidth: false
                                            Layout.minimumWidth: 144
                                            Layout.preferredWidth: 144
                                            Layout.maximumWidth: 144
                                            spacing: 1

                                            Label {
                                                Layout.fillWidth: true
                                                text: String(inputRow.modelData.id || "")
                                                color: Theme.textPrimary
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontCaption
                                                font.weight: Font.DemiBold
                                                elide: Text.ElideRight
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                text: root.fileBaseName(String(
                                                           inputRow.modelData.originalPath || ""))
                                                color: Theme.textMuted
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontMicro
                                                elide: Text.ElideMiddle
                                            }
                                        }

                                        Label {
                                            Layout.fillWidth: true
                                            text: inputRow.resultData.inputId === undefined
                                                  ? Language.text("尚未执行")
                                                  : String(inputRow.resultData.error || "")
                                                    !== ""
                                                    ? String(inputRow.resultData.error)
                                                    : root.formatValue(
                                                          inputRow.resultData.actual)
                                            color: String(inputRow.resultData.error || "") !== ""
                                                   ? Theme.danger : Theme.textSecondary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideRight
                                            horizontalAlignment: Text.AlignLeft
                                        }

                                        Label {
                                            Layout.preferredWidth: 90
                                            text: inputRow.modelData.hasExpected === true
                                                  ? root.formatValue(
                                                        inputRow.modelData.expected)
                                                    + (inputRow.resultData.inputId !== undefined
                                                       ? (inputRow.resultData.matchesExpected
                                                          ? " · " + Language.text("匹配")
                                                          : " · " + Language.text("差异"))
                                                       : "")
                                                  : Language.text("无期望值")
                                            color: inputRow.hasMismatch ? Theme.warning
                                                 : inputRow.resultData.ok === true
                                                   ? Theme.success : Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideRight
                                            horizontalAlignment: Text.AlignLeft
                                        }

                                        Label {
                                            Layout.preferredWidth: 58
                                            text: inputRow.resultData.inputId === undefined
                                                  ? "—"
                                                  : String(inputRow.resultData.elapsedMs || 0)
                                                    + " ms"
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            horizontalAlignment: Text.AlignRight
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: root.inputCount === 0

                        FluentEmptyState {
                            anchors.centerIn: parent
                            width: Math.min(parent.width - 40, 360)
                            iconName: "history"
                            title: Language.text("会话没有固定输入")
                            description: Language.text("删除后重新创建包含固定输入图像的验收会话")
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    FluentInfoBar {
                        objectName: "offlineSessionFeedbackBar"
                        Layout.fillWidth: true
                        visible: root.feedbackText !== ""
                        severity: root.feedbackIsError ? "error"
                                  : root.feedbackIsWarning ? "warning" : "success"
                        title: root.feedbackIsError
                               ? Language.text("操作未完成")
                               : root.feedbackIsWarning
                                 ? Language.text("需要检查")
                                 : Language.text("操作已完成")
                        message: root.feedbackText
                        closable: true
                        onClosed: {
                            root.feedbackText = ""
                            root.feedbackIsError = false
                            root.feedbackIsWarning = false
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Item { Layout.fillWidth: true }

                        FluentButton {
                            objectName: "offlineSessionBaselineButton"
                            compact: true
                            iconName: root.selectedBaseline ? "clear" : "check"
                            label: root.selectedBaseline
                                   ? Language.text("取消基线")
                                   : Language.text("设为基线")
                            available: root.selectedSessionId !== ""
                                       && (root.selectedBaseline || !root.selectedOpen)
                            onClicked: root.toggleBaseline()
                        }
                        FluentButton {
                            objectName: "offlineSessionRerunButton"
                            compact: true
                            iconName: "run"
                            label: Language.text("按归档脚本复跑")
                            available: root.selectedSessionId !== ""
                            onClicked: root.rerunSelectedSession()
                        }
                        FluentButton {
                            objectName: "offlineSessionFinishButton"
                            compact: true
                            kind: "primary"
                            iconName: "check"
                            label: Language.text("完成验收")
                            available: root.selectedOpen && root.allInputsCompleted
                            onClicked: root.finishSelectedSession()
                        }
                        FluentButton {
                            compact: true
                            iconName: "save"
                            label: Language.text("导出")
                            available: root.selectedSessionId !== ""
                            onClicked: root.requestExport()
                        }
                        FluentButton {
                            compact: true
                            kind: "danger"
                            iconName: "clear"
                            label: Language.text("删除")
                            available: root.selectedSessionId !== ""
                            onClicked: root.requestDelete()
                        }
                    }
                }

                Item {
                    anchors.fill: parent
                    visible: root.selectedSessionId === ""

                    FluentEmptyState {
                        anchors.centerIn: parent
                        width: Math.min(parent.width - 60, 420)
                        iconName: "history"
                        title: Language.text("选择一个离线验收会话")
                        description: Language.text("查看固定输入、逐项结果、预期差异和归档信息")
                    }
                }
            }
        }
    }

    FileDialog {
        id: exportDialog
        objectName: "offlineSessionExportDialog"
        title: Language.text("导出离线验收会话")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [Language.text("离线验收会话") + " (*.json)"]
        onAccepted: root.exportToPath(selectedFile)
    }

    FileDialog {
        id: importDialog
        objectName: "offlineSessionImportDialog"
        title: Language.text("导入离线验收会话")
        fileMode: FileDialog.OpenFile
        nameFilters: [Language.text("离线验收会话") + " (*.json)"]
        onAccepted: root.importFromPath(selectedFile)
    }

    FolderDialog {
        id: batchExportDialog
        objectName: "offlineSessionBatchExportDialog"
        title: Language.text("选择批量导出文件夹")
        onAccepted: root.exportBatchToDirectory(selectedFolder)
    }

    Popup {
        id: newSessionPopup
        objectName: "offlineSessionCreatePopup"

        modal: true
        padding: 0
        width: Math.min(680, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
        height: Math.min(460, (Overlay.overlay ? Overlay.overlay.height : 800) - 48)
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

        FluentPopupTransition {
            id: newSessionTransition
            target: newSessionPopup
            riseDistance: 12
        }
        enter: newSessionTransition.enterTransition
        exit: newSessionTransition.exitTransition

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }
        FluentElevation {
            level: "overlay"
            target: newSessionPopup
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "history"
                    size: 34
                    iconSize: 17
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Label {
                        text: Language.text("新建离线验收会话")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                    }
                    Label {
                        text: Language.text("冻结输入与脚本指纹，随后在独立离线引擎中逐张执行")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                    }
                }
                FluentButton {
                    compact: true
                    kind: "subtle"
                    iconName: "close"
                    onClicked: newSessionPopup.close()
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 58
                radius: Theme.controlRadius
                color: Theme.surface
                border.width: 1
                border.color: Theme.border

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 10

                    FluentIcon {
                        name: "scripts"
                        color: Theme.accentBright
                        Layout.preferredWidth: 16
                        Layout.preferredHeight: 16
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Label {
                            Layout.fillWidth: true
                            text: root.scriptDisplayName !== ""
                                  ? root.scriptDisplayName : Language.text("未选择脚本")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontTable
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Label {
                            Layout.fillWidth: true
                            text: root.recipeName !== ""
                                  ? root.recipeName + " · " + String(
                                        root.configurationVersion || "draft")
                                    + " · " + root.scriptFingerprint
                                  : String(root.configurationVersion || "draft")
                                    + " · " + root.scriptFingerprint
                            color: Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            elide: Text.ElideMiddle
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    Label {
                        text: Language.text("会话名称")
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                    }
                    FluentTextField {
                        id: newTitleField
                        objectName: "offlineSessionTitleField"
                        Layout.fillWidth: true
                        text: root.newTitle
                        placeholderText: Language.text("输入验收批次名称")
                        accessibleLabel: Language.text("会话名称")
                        onTextEdited: root.newTitle = text
                    }
                }

                ColumnLayout {
                    Layout.preferredWidth: 196
                    spacing: 4

                    Label {
                        text: Language.text("固定输入范围")
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                    }
                    FluentComboBox {
                        objectName: "offlineSessionScopeCombo"
                        Layout.fillWidth: true
                        model: [
                            Language.text("仅当前图像"),
                            Language.text("目录内全部图像") + " (" + root.images.length + ")"
                        ]
                        currentIndex: root.newScopeIndex
                        onActivated: function(index) { root.newScopeIndex = index }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("期望值 JSON（可选）")
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                    }
                    Label {
                        text: Language.text("键为输入 ID 或完整路径，值为期望结果")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                    }
                }

                FluentTextArea {
                    objectName: "offlineSessionExpectedArea"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 76
                    text: root.newExpectedText
                    placeholderText: "{\"input-1\": \"OK\"}"
                    accessibleLabel: Language.text("期望值 JSON")
                    onTextChanged: {
                        if (text !== root.newExpectedText)
                            root.newExpectedText = text
                    }
                }
            }

            Label {
                Layout.fillWidth: true
                visible: root.newFeedbackText !== ""
                text: root.newFeedbackText
                color: Theme.danger
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.WordWrap
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: root.scriptDisplayName === ""
                          ? Language.text("需先在图像浏览页选择窗口脚本")
                          : Language.text("输入会复制到会话目录，运行期间不再依赖原路径")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
                FluentButton {
                    compact: true
                    label: Language.text("取消")
                    onClicked: newSessionPopup.close()
                }
                FluentButton {
                    objectName: "offlineSessionBeginButton"
                    compact: true
                    kind: "primary"
                    iconName: "run"
                    label: Language.text("固定输入并开始")
                    available: root.scriptDisplayName !== ""
                               && String(root.scriptCode || "").trim() !== ""
                               && root.scopePaths().length > 0
                    onClicked: root.createAndRunSession()
                }
            }
        }
    }

    Popup {
        id: comparePopup
        objectName: "offlineSessionComparePopup"

        modal: true
        padding: 0
        width: Math.min(920, (Overlay.overlay ? Overlay.overlay.width : 1280) - 56)
        height: Math.min(600, (Overlay.overlay ? Overlay.overlay.height : 800) - 56)
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

        FluentPopupTransition {
            id: compareTransition
            target: comparePopup
            riseDistance: 12
        }
        enter: compareTransition.enterTransition
        exit: compareTransition.exitTransition

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }
        FluentElevation {
            level: "overlay"
            target: comparePopup
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "copy"
                    size: 34
                    iconSize: 17
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Label {
                        text: Language.text("比较离线验收会话")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                    }
                    Label {
                        text: Language.text("核对输入哈希、实际值、判定与耗时差异")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                    }
                }
                FluentButton {
                    compact: true
                    kind: "subtle"
                    iconName: "close"
                    onClicked: comparePopup.close()
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                FluentComboBox {
                    objectName: "offlineCompareLeftCombo"
                    Layout.fillWidth: true
                    model: root.sessionRows
                    textFormatter: function(value) {
                        for (var i = 0; i < root.sessionRows.length; ++i) {
                            const row = root.sessionRows[i]
                            if (String(row.id || "") === String(value || ""))
                                return String(row.title || "") + " · "
                                        + root.statusLabel(String(row.status || ""))
                        }
                        return String(value || "")
                    }
                    currentIndex: root.compareLeftIndex
                    displayText: root.sessionOptionLabel(root.compareLeftIndex)
                    onActivated: function(index) {
                        root.compareLeftIndex = index
                        root.comparisonResult = ({})
                        root.comparePage = 0
                    }
                }

                Label {
                    text: "vs"
                    color: Theme.textMuted
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontCaption
                }

                FluentComboBox {
                    objectName: "offlineCompareRightCombo"
                    Layout.fillWidth: true
                    model: root.sessionRows
                    textFormatter: function(value) {
                        for (var i = 0; i < root.sessionRows.length; ++i) {
                            const row = root.sessionRows[i]
                            if (String(row.id || "") === String(value || ""))
                                return String(row.title || "") + " · "
                                        + root.statusLabel(String(row.status || ""))
                        }
                        return String(value || "")
                    }
                    currentIndex: root.compareRightIndex
                    displayText: root.sessionOptionLabel(root.compareRightIndex)
                    onActivated: function(index) {
                        root.compareRightIndex = index
                        root.comparisonResult = ({})
                        root.comparePage = 0
                    }
                }

                FluentButton {
                    objectName: "offlineCompareRunButton"
                    kind: "primary"
                    iconName: "copy"
                    label: Language.text("比较")
                    onClicked: root.runComparison()
                }
            }

            Label {
                objectName: "offlineCompareBaselineNote"
                Layout.fillWidth: true
                visible: root.comparisonResult.ok === true
                         && root.comparisonResult.leftIsBaseline === true
                text: Language.text("左侧为当前配方基线，右侧为对照会话")
                color: Theme.accent
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                elide: Text.ElideRight
            }

            Label {
                Layout.fillWidth: true
                visible: root.compareFeedbackText !== ""
                text: root.compareFeedbackText
                color: Theme.danger
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.WordWrap
            }

            FluentStatStrip {
                Layout.fillWidth: true
                visible: root.comparisonResult.ok === true
                cellHeight: 52
                model: root.comparisonResult.ok === true ? [
                    { label: Language.text("输入一致"),
                      value: root.comparisonResult.inputsMatch === true
                             ? Language.text("一致") : Language.text("有差异"),
                      tone: root.comparisonResult.inputsMatch === true
                            ? "success" : "warning" },
                    { label: Language.text("变化项"),
                      value: String(root.comparisonResult.changedCount || 0),
                      tone: Number(root.comparisonResult.changedCount || 0) > 0
                            ? "warning" : "success" },
                    { label: Language.text("配置版本"),
                      value: root.comparisonResult.sameConfigurationVersion === true
                             ? Language.text("相同") : Language.text("不同"),
                      tone: root.comparisonResult.sameConfigurationVersion === true
                            ? "success" : "warning" },
                    { label: Language.text("判定"),
                      value: root.verdictLabel(String(
                                 root.comparisonResult.leftVerdict || ""))
                             + " → " + root.verdictLabel(String(
                                 root.comparisonResult.rightVerdict || "")),
                      tone: "accent" }
                ] : []
            }

            RowLayout {
                objectName: "offlineComparePageTabs"
                Layout.fillWidth: true
                visible: root.comparisonResult.ok === true
                spacing: 4

                FluentTabButton {
                    objectName: "offlineCompareResultsTab"
                    checkable: false
                    checked: root.comparePage === 0
                    text: Language.text("结果差异")
                    onClicked: root.comparePage = 0
                }
                FluentTabButton {
                    objectName: "offlineCompareConfigurationTab"
                    checkable: false
                    checked: root.comparePage === 1
                    text: Language.text("配置与脚本")
                    onClicked: root.comparePage = 1
                }
                Item { Layout.fillWidth: true }
                Label {
                    objectName: "offlineCompareConfigurationCount"
                    visible: root.comparePage === 1
                    text: Language.text("配置变化") + " "
                          + String(Number(
                                root.comparisonResult.changedConfigurationCount || 0))
                    color: Number(root.comparisonResult.changedConfigurationCount || 0) > 0
                           ? Theme.warning : Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    font.weight: Font.DemiBold
                }
            }

            Rectangle {
                objectName: "offlineCompareResultsPage"
                visible: root.comparePage === 0
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 0

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 32
                        spacing: 8

                        Label {
                            Layout.preferredWidth: 130
                            text: Language.text("输入")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.preferredWidth: 78
                            text: Language.text("输入哈希")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("实际值差异")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.preferredWidth: 70
                            text: Language.text("判定")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.preferredWidth: 62
                            text: Language.text("耗时差")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                            horizontalAlignment: Text.AlignRight
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    Flickable {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: width
                        contentHeight: compareRows.height
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: FluentScrollBar { }

                        Column {
                            id: compareRows
                            width: Math.max(0, parent.width - 8)

                            Repeater {
                                model: root.comparisonResult.rows || []

                                Rectangle {
                                    id: compareRow
                                    required property var modelData

                                    width: compareRows.width
                                    height: 42
                                    color: modelData.changed === true
                                           ? Theme.warningSoft : Theme.tableRow

                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        height: 1
                                        color: Theme.border
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 6
                                        anchors.rightMargin: 6
                                        spacing: 8

                                        Label {
                                            Layout.preferredWidth: 122
                                            text: String(compareRow.modelData.inputId || "")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.preferredWidth: 78
                                            text: compareRow.modelData.inputMatches === true
                                                  ? Language.text("一致")
                                                  : Language.text("不同")
                                            color: compareRow.modelData.inputMatches === true
                                                   ? Theme.success : Theme.warning
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: root.formatValue(
                                                      compareRow.modelData.leftActual)
                                                  + " → " + root.formatValue(
                                                      compareRow.modelData.rightActual)
                                            color: compareRow.modelData.actualChanged === true
                                                   ? Theme.warning : Theme.textSecondary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideMiddle
                                        }
                                        Label {
                                            Layout.preferredWidth: 66
                                            text: (compareRow.modelData.leftOk === true
                                                   ? "OK" : "NG")
                                                  + " → "
                                                  + (compareRow.modelData.rightOk === true
                                                     ? "OK" : "NG")
                                            color: compareRow.modelData.okChanged === true
                                                   ? Theme.warning : Theme.textSecondary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        Label {
                                            Layout.preferredWidth: 56
                                            text: (Number(
                                                       compareRow.modelData.elapsedDeltaMs || 0) > 0
                                                   ? "+" : "")
                                                  + String(Number(
                                                       compareRow.modelData.elapsedDeltaMs || 0))
                                                  + " ms"
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            horizontalAlignment: Text.AlignRight
                                        }
                                    }
                                }
                            }
                        }
                    }

                    FluentEmptyState {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: root.comparisonResult.ok !== true
                        iconName: "copy"
                        title: Language.text("选择两个会话后开始比较")
                        description: Language.text("比较结果会标注输入哈希变化、实际值差异和耗时差")
                    }
                }
            }

            Rectangle {
                objectName: "offlineCompareConfigurationPage"
                visible: root.comparePage === 1
                         && root.comparisonResult.ok === true
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 8

                    FluentInfoBar {
                        objectName: "offlineCompareScriptSummary"
                        Layout.fillWidth: true
                        visible: root.hasScriptComparison
                        severity: root.comparisonResult.scriptChanged === true
                                  ? "warning" : "info"
                        title: Language.text("脚本指纹与行数")
                        message: root.scriptComparisonSummary
                        closable: false
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 32
                        spacing: 8

                        Label {
                            Layout.preferredWidth: 230
                            text: Language.text("配置项")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("左侧")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("右侧")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.preferredWidth: 52
                            text: Language.text("状态")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                            horizontalAlignment: Text.AlignRight
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    Flickable {
                        id: compareConfigurationScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: (root.comparisonResult.configurationRows || []).length > 0
                        clip: true
                        contentWidth: width
                        contentHeight: compareConfigurationRows.height
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: FluentScrollBar { }

                        Column {
                            id: compareConfigurationRows
                            width: Math.max(0, parent.width - (compareConfigurationScroll.contentHeight
                                                               > compareConfigurationScroll.height
                                                               ? 8 : 0))

                            Repeater {
                                model: root.comparisonResult.configurationRows || []

                                Rectangle {
                                    id: configurationRow
                                    objectName: "offlineCompareConfigurationRow"
                                    required property var modelData

                                    width: compareConfigurationRows.width
                                    height: 42
                                    color: modelData.changed === true
                                           ? Theme.warningSoft : Theme.tableRow

                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        height: 1
                                        color: Theme.border
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 6
                                        anchors.rightMargin: 6
                                        spacing: 8

                                        Label {
                                            Layout.preferredWidth: 230
                                            text: String(configurationRow.modelData.key || "")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideMiddle
                                            ToolTip.visible: keyHover.hovered
                                            ToolTip.text: text
                                            ToolTip.delay: 450
                                            HoverHandler { id: keyHover }
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: root.formatConfigurationValue(
                                                      configurationRow.modelData.left,
                                                      configurationRow.modelData.leftPresent)
                                            color: configurationRow.modelData.changed === true
                                                   ? Theme.textPrimary : Theme.textSecondary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideRight
                                            ToolTip.visible: leftHover.hovered
                                            ToolTip.text: text
                                            ToolTip.delay: 450
                                            HoverHandler { id: leftHover }
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: root.formatConfigurationValue(
                                                      configurationRow.modelData.right,
                                                      configurationRow.modelData.rightPresent)
                                            color: configurationRow.modelData.changed === true
                                                   ? Theme.warning : Theme.textSecondary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideRight
                                            ToolTip.visible: rightHover.hovered
                                            ToolTip.text: text
                                            ToolTip.delay: 450
                                            HoverHandler { id: rightHover }
                                        }
                                        Label {
                                            Layout.preferredWidth: 52
                                            text: configurationRow.modelData.changed === true
                                                  ? Language.text("变化")
                                                  : Language.text("一致")
                                            color: configurationRow.modelData.changed === true
                                                   ? Theme.warning : Theme.success
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            font.weight: Font.DemiBold
                                            horizontalAlignment: Text.AlignRight
                                        }
                                    }
                                }
                            }
                        }
                    }

                    FluentEmptyState {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: (root.comparisonResult.configurationRows || []).length === 0
                        iconName: "check"
                        title: Language.text("没有可比较的配置项")
                        description: Language.text("会话未保存配置快照或脚本元数据")
                    }
                }
            }
        }
    }

    Popup {
        id: cleanupPopup
        objectName: "offlineSessionCleanupPopup"

        modal: true
        padding: 0
        width: Math.min(500, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
        height: Math.min(340, (Overlay.overlay ? Overlay.overlay.height : 800) - 48)
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

        FluentPopupTransition {
            id: cleanupTransition
            target: cleanupPopup
            riseDistance: 10
        }
        enter: cleanupTransition.enterTransition
        exit: cleanupTransition.exitTransition

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }
        FluentElevation {
            level: "overlay"
            target: cleanupPopup
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "warning"
                    tone: "danger"
                    size: 34
                    iconSize: 17
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Label {
                        text: Language.text("清理旧会话")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("按最近更新时间保留指定数量，删除更早的会话及其固定输入、结果附件。")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Label {
                    text: Language.text("保留最近会话数")
                    color: Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                }
                Item { Layout.fillWidth: true }
                FluentSpinBox {
                    objectName: "offlineSessionCleanupKeepCount"
                    compact: true
                    Layout.preferredWidth: 118
                    from: 0
                    to: 999
                    value: root.cleanupKeepLatest
                    onValueModified: root.cleanupKeepLatest = value
                }
            }

            FluentCheckBox {
                objectName: "offlineSessionCleanupPreserveBaseline"
                text: Language.text("保留每个配方的基线会话")
                checked: root.cleanupPreserveBaselines
                onClicked: root.cleanupPreserveBaselines = checked
            }
            FluentCheckBox {
                objectName: "offlineSessionCleanupIncludeOpen"
                text: Language.text("同时清理进行中的会话")
                checked: root.cleanupIncludeOpen
                onClicked: root.cleanupIncludeOpen = checked
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Theme.border
            }

            Label {
                objectName: "offlineSessionCleanupSummary"
                Layout.fillWidth: true
                text: root.cleanupCandidateCount > 0
                      ? Language.text("将删除") + " "
                        + String(root.cleanupCandidateCount)
                        + " · " + Language.text("保留") + " "
                        + String(root.sessionRows.length - root.cleanupCandidateCount)
                      : Language.text("当前设置下没有需要清理的会话")
                color: root.cleanupCandidateCount > 0 ? Theme.warning
                                                       : Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                visible: root.cleanupCandidateCount > 0
                text: Language.text("待清理") + "：" + root.cleanupPreviewText()
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                elide: Text.ElideRight
            }
            Label {
                Layout.fillWidth: true
                visible: root.cleanupFeedbackText !== ""
                text: root.cleanupFeedbackText
                color: root.cleanupFeedbackIsError ? Theme.danger
                                                   : Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.WordWrap
            }

            Item { Layout.fillHeight: true }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }
                FluentButton {
                    compact: true
                    label: Language.text("取消")
                    onClicked: cleanupPopup.close()
                }
                FluentButton {
                    objectName: "offlineSessionConfirmCleanupButton"
                    compact: true
                    kind: "danger"
                    iconName: "clear"
                    label: Language.text("清理")
                    available: root.cleanupCandidateCount > 0
                    onClicked: root.confirmCleanup()
                }
            }
        }
    }

    Popup {
        id: applyConfigurationConfirmDialog
        objectName: "offlineSessionApplyConfigurationConfirmPopup"

        modal: true
        padding: 0
        width: Math.min(560, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
        height: Math.min(310, (Overlay.overlay ? Overlay.overlay.height : 800) - 48)
        anchors.centerIn: Overlay.overlay
        closePolicy: root.applyingArchivedConfiguration
                     ? Popup.NoAutoClose : Popup.CloseOnEscape
        focus: true

        FluentPopupTransition {
            id: applyConfigurationTransition
            target: applyConfigurationConfirmDialog
            riseDistance: 10
        }
        enter: applyConfigurationTransition.enterTransition
        exit: applyConfigurationTransition.exitTransition

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }
        FluentElevation {
            level: "overlay"
            target: applyConfigurationConfirmDialog
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "settings"
                    tone: "accent"
                    size: 36
                    iconSize: 18
                    Accessible.ignored: true
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("应用归档配置到当前工作区？")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: (root.archivedConfigurationRecipeName() !== ""
                               ? Language.text("归档来源：")
                                 + root.archivedConfigurationRecipeName()
                               : Language.text("归档来源未命名"))
                              + (String(root.selectedSessionData.configurationVersion
                                        || "") !== ""
                                 ? " · "
                                   + String(root.selectedSessionData.configurationVersion)
                                 : "")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideMiddle
                    }
                }
            }

            Label {
                Layout.fillWidth: true
                text: Language.text("将用归档内容替换相机、连接、算法、脚本、变量、布局与状态机等当前工作区配置。不会切换或覆盖已保存配方，也不会自动启动设备；设备运行中需先停止。应用失败时会恢复应用前快照。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
            }

            FluentInfoBar {
                Layout.fillWidth: true
                visible: root.archivedCredentialCount > 0
                severity: "warning"
                title: Language.text("凭据不会随归档写入")
                message: Language.text("归档已移除")
                         + " " + String(root.archivedCredentialCount) + " "
                         + Language.text("项凭据。应用时会从当前现场同名且同类型的连接回填，无法匹配的连接将在结果中列出。")
                closable: false
            }

            Item { Layout.fillHeight: true }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }
                FluentButton {
                    compact: true
                    label: Language.text("取消")
                    available: !root.applyingArchivedConfiguration
                    onClicked: applyConfigurationConfirmDialog.close()
                }
                FluentButton {
                    objectName: "offlineSessionConfirmApplyConfigurationButton"
                    compact: true
                    kind: "primary"
                    iconName: "check"
                    label: root.applyingArchivedConfiguration
                           ? Language.text("正在应用…")
                           : Language.text("确认应用")
                    available: !root.applyingArchivedConfiguration
                    onClicked: root.confirmApplyArchivedConfiguration()
                }
            }
        }
    }

    Popup {
        id: deletePopup
        objectName: "offlineSessionDeletePopup"

        modal: true
        padding: 0
        width: Math.min(430, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
        height: Math.min(210, (Overlay.overlay ? Overlay.overlay.height : 800) - 48)
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

        FluentPopupTransition {
            id: deleteTransition
            target: deletePopup
            riseDistance: 10
        }
        enter: deleteTransition.enterTransition
        exit: deleteTransition.exitTransition

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }
        FluentElevation {
            level: "overlay"
            target: deletePopup
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "warning"
                    tone: "danger"
                    size: 34
                    iconSize: 17
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Label {
                        text: Language.text("删除离线验收会话？")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("固定输入、结果图和会话记录会一并删除，无法恢复。")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }
                FluentButton {
                    compact: true
                    label: Language.text("取消")
                    onClicked: deletePopup.close()
                }
                FluentButton {
                    objectName: "offlineSessionConfirmDeleteButton"
                    compact: true
                    kind: "danger"
                    iconName: "clear"
                    label: Language.text("删除")
                    onClicked: root.confirmDelete()
                }
            }
        }
    }
}
