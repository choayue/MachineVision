import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
import QtQml.Models
import com.lcy.algorithmManager
import com.lcy.core
import "../components"
import "../dialogs"
import "../logic/ScriptParameterAssist.js" as Assist
pragma ComponentBehavior: Bound

// 脚本编辑器 —— 全局模式用于 MES/外部通信/生命周期钩子；窗口模式用于图像检测脚本。
// 两种模式复用控制台、变量和断点能力，但图像工具只在窗口脚本中出现。
Item {
    id: root

    property string scriptMode: "global"
    property bool showCloseButton: false
    // 脚本引擎对象，用于执行编辑器中的 JavaScript 代码
    property var scriptEngine: null
    property var scriptManager: null
    property int scriptEngineIndex: -1
    property var cameraManager: null
    property var activeAssistCall: ({})
    property bool showConsole: true
    property string consoleText: ""
    property bool running: false
    property real runStartedAt: 0
    property int lastElapsedMs: 0
    property string lastRunStatus: ""
    property var variableSnapshot: ({})
    property bool validationRunning: false
    property int editorRevision: 0
    property list<string> scriptLinesCache: [""]
    property string activeBreakpointLabel: ""
    property int activeHookRuns: 0
    property int historyRevision: 0
    readonly property int historyKeepCount: 20
    property bool findVisible: false
    property bool findReplaceMode: false
    property var findMatches: []
    property int findMatchIndex: -1
    property bool suppressFindRefresh: false
    property int outlineRevision: 0
    property int cursorLine: 1
    property int cursorColumn: 1
    property int errorLine: -1
    property int errorColumn: -1
    property string errorMessage: ""
    property string baselineText: ""
    property bool baselineInitialized: false
    property string selectedVariableName: ""
    property string variableDetailStatus: ""
    property bool variableDetailError: false
    property bool debugRunning: false
    property bool debugPaused: false
    property int debugLine: -1
    property int debugColumn: -1
    property int debugDepth: 0
    property string debugReason: ""
    property bool debugPauseRequested: false
    property string pendingDiscardAction: ""
    property string pendingDiscardPath: ""
    // 最近运行记录只保存在当前编辑器会话内，不落盘。
    property var runHistory: []
    property int runHistoryRevision: 0
    property int runSequence: 0
    property bool activeRunRecordPending: false
    readonly property int runHistoryMax: 10
    // 最近一次脚本执行的逐 API 耗时剖面；由 ScriptManager 在完成信号前更新。
    property var lastApiProfile: []
    property int profileRevision: 0

    // 界面只展示基础名；磁盘与运行路径仍使用带 .js 的真实文件名
    function scriptDisplayName(value) {
        return String(value || "").replace(/(?:\.js)+$/i, "")
    }

    readonly property string currentFileName: root.scriptMode === "window"
                                              ? root.windowScriptFileName()
                                              : "global.js"
    readonly property string currentDisplayName: root.scriptDisplayName(root.currentFileName)
    readonly property var historyEntries: {
        root.historyRevision
        return root.scriptHistoryEntries()
    }
    readonly property int historyCount: historyEntries.length
    readonly property var variableNames: {
        root.variableSnapshot
        return Object.keys(root.variableSnapshot || ({}))
    }
    readonly property var latestRun: {
        root.runHistoryRevision
        const entries = root.runHistory || []
        return entries.length > 0 ? entries[0] : null
    }
    readonly property var latestProfile: {
        root.runHistoryRevision
        root.profileRevision
        if (root.latestRun && root.latestRun.profile)
            return root.latestRun.profile
        return root.sanitizeApiProfile(root.lastApiProfile)
    }
    readonly property string latestVerdictText: root.latestRun
                                                 ? String(root.latestRun.verdict || "")
                                                 : ""
    readonly property string latestElapsedText: {
        if (root.latestRun)
            return String(root.latestRun.elapsedMs) + " ms"
        return root.lastElapsedMs > 0 ? root.lastElapsedMs + " ms" : "—"
    }
    readonly property string latestProfileText: {
        const summary = root.profileSummaryCompact(root.latestProfile, 2)
        return summary !== "" ? summary : "—"
    }
    readonly property int latestCallCount: root.profileCallCount(root.latestProfile)
    readonly property string runStatusText: root.running
                                            ? Language.text("运行中")
                                            : root.validationRunning
                                              ? Language.text("检查中")
                                              : root.lastRunStatus !== ""
                                                ? root.lastRunStatus
                                                : Language.text("未运行")
    readonly property string runStatusTone: {
        if (root.running)
            return "accent"
        if (root.validationRunning)
            return "warning"
        if (root.lastRunStatus === Language.text("执行失败")
                || root.lastRunStatus === Language.text("启动失败")
                || root.lastRunStatus === Language.text("检查失败"))
            return "danger"
        if (root.lastRunStatus === Language.text("执行完成")
                || root.lastRunStatus === Language.text("检查通过")
                || root.lastRunStatus === Language.text("脚本已保存")
                || root.lastRunStatus === Language.text("脚本已载入")
                || root.lastRunStatus === Language.text("历史版本已载入"))
            return "success"
        return "neutral"
    }
    readonly property string engineStatusText: root.running
                                               ? Language.text("运行中")
                                               : root.validationRunning
                                                 ? Language.text("检查中")
                                                 : Language.text("引擎就绪")
    readonly property string engineStatusKind: root.running
                                               ? "run"
                                               : root.validationRunning ? "busy" : "ok"
    readonly property string fileFooterStatus: root.scriptDirty
                                               ? Language.text("未保存")
                                               : Language.text("已保存")
    readonly property string findCountText: findMatches.length === 0
                                             ? "0 / 0"
                                             : (findMatchIndex + 1) + " / " + findMatches.length
    readonly property bool scriptDirty: baselineInitialized && codeEdit.text !== baselineText
    readonly property bool hasErrorLocation: errorLine > 0
                                             && errorLine <= Math.max(1, codeEdit.lineCount)
    readonly property string errorLocationLabel: Language.text("定位错误")
                                                + (hasErrorLocation
                                                   ? " L" + errorLine + ":" + Math.max(1, errorColumn)
                                                   : "")
    readonly property string cursorLocationText: {
        outlineRevision
        cursorLine
        cursorColumn
        const name = currentFunctionName()
        return "L" + cursorLine + ":" + cursorColumn + (name !== "" ? " · " + name : "")
    }
    readonly property bool imageToolsAvailable: scriptMode === "window"
    readonly property bool debugSupported: scriptManager !== null
                                             && scriptEngineIndex >= 0
    readonly property string debugStatusText: {
        if (root.debugPaused)
            return Language.text("已暂停") + " · L"
                   + Math.max(1, root.debugLine) + ":"
                   + Math.max(1, root.debugColumn)
        if (root.debugPauseRequested)
            return Language.text("暂停") + "…"
        return Language.text("调试中")
    }
    readonly property bool hasOpenOverlay: findVisible || variableDrawer.visible
                                           || variableValueDialog.visible
                                           || discardDialog.visible
                                           || scriptHelpDialog.visible
                                           || snippetLibraryDialog.visible
                                           || parameterDialog.visible
                                           || toolBenchDialog.visible
                                           || batchImageDialog.visible
                                           || runHistoryPopup.visible
                                           || scriptHistoryPopup.visible

    signal closeRequested()

    // 组件初始化完成，记录日志
    Component.onCompleted: {
        Logger.setStatus(root.scriptMode === "window"
                         ? "窗口脚本初始化完成" : "全局脚本初始化完成")
        if (codeEdit.text === "")
            loadCurrentScript(false)
        if (!baselineInitialized)
            syncBaseline()
    }

    Shortcut {
        sequences: [StandardKey.Save]
        enabled: root.visible && !root.running
        onActivated: root.saveCurrentScript()
    }
    Shortcut {
        sequences: [StandardKey.Find]
        enabled: root.visible
        onActivated: root.openFind(false)
    }
    Shortcut {
        sequence: Qt.platform.os === "osx" ? "Ctrl+Alt+F" : "Ctrl+H"
        enabled: root.visible
        onActivated: root.openFind(true)
    }
    Shortcut {
        objectName: "scriptRunShortcut"
        sequence: "F5"
        enabled: root.visible && !root.running
        onActivated: root.executeCurrentScript()
    }
    Shortcut {
        objectName: "scriptStopShortcut"
        sequence: "Shift+F5"
        enabled: root.visible && root.running
        onActivated: root.stopCurrentScript()
    }
    Shortcut {
        objectName: "scriptValidateShortcut"
        sequence: "F6"
        enabled: root.visible && !root.running && !root.validationRunning
        onActivated: root.validateCurrentScript()
    }
    Shortcut {
        objectName: "scriptBreakpointShortcut"
        sequence: "F7"
        enabled: root.visible && !root.running
        onActivated: root.toggleBreakpointAtCurrentLine()
    }
    Shortcut {
        objectName: "scriptDebugShortcut"
        sequence: "F9"
        enabled: root.visible && !root.running && !root.validationRunning
                 && root.debugSupported
        onActivated: root.startDebugging()
    }
    Shortcut {
        objectName: "scriptDebugContinueShortcut"
        sequence: "F8"
        enabled: root.visible && root.debugPaused
        onActivated: root.continueDebugging()
    }
    Shortcut {
        objectName: "scriptDebugStepOverShortcut"
        sequence: "F10"
        enabled: root.visible && root.debugPaused
        onActivated: root.stepOverDebugging()
    }
    Shortcut {
        objectName: "scriptDebugStepIntoShortcut"
        sequence: "F11"
        enabled: root.visible && root.debugPaused
        onActivated: root.stepIntoDebugging()
    }
    Shortcut {
        objectName: "scriptDebugStepOutShortcut"
        sequence: "Shift+F11"
        enabled: root.visible && root.debugPaused
        onActivated: root.stepOutDebugging()
    }
    Shortcut {
        objectName: "scriptEscapeShortcut"
        sequence: "Escape"
        enabled: root.visible
                 && (root.findVisible
                     || (root.showCloseButton && !root.hasOpenOverlay))
        onActivated: {
            if (root.findVisible)
                root.closeFind()
            else
                root.requestClose()
        }
    }

    function scriptText() {
        return codeEdit.text
    }

    function setScriptText(text) {
        codeEdit.text = text || ""
    }

    function syncBaseline() {
        baselineText = codeEdit.text
        baselineInitialized = true
    }

    function clearErrorLocation() {
        errorLine = -1
        errorColumn = -1
        errorMessage = ""
    }

    function setErrorLocation(line, column, message) {
        const lineCount = Math.max(1, codeEdit.lineCount)
        const parsedLine = Math.round(Number(line))
        const parsedColumn = Math.round(Number(column))
        if (!isFinite(parsedLine) || parsedLine < 1 || parsedLine > lineCount) {
            clearErrorLocation()
            return false
        }
        errorLine = parsedLine
        errorColumn = isFinite(parsedColumn) && parsedColumn > 0 ? parsedColumn : 1
        errorMessage = String(message || "")
        return true
    }

    function applyValidationError(result) {
        const message = result ? String(result.error || "") : ""
        if (result && setErrorLocation(result.line, result.column, message))
            return true
        return applyErrorFromMessage(message)
    }

    function applyErrorFromMessage(message) {
        const text = String(message || "")
        const match = text.match(/\bLine\s+(\d+)(?:,\s*column\s+(\d+))?/i)
                      || text.match(/(?:行|第)\s*(\d+)\s*(?:行)?(?:[,，:：]\s*(?:列|column)\s*(\d+))?/i)
        if (!match)
            return false
        return setErrorLocation(match[1], match[2] || 1, text)
    }

    function locateError() {
        if (!hasErrorLocation)
            return
        jumpToLine(errorLine, Math.max(1, errorColumn))
    }

    function formattedVariableValue(name) {
        const key = String(name || "")
        const value = variableSnapshot ? variableSnapshot[key] : undefined
        if (value !== undefined && value !== null && typeof value === "object") {
            try { return JSON.stringify(value, null, 2) }
            catch (error) { return String(value) }
        }
        return formatConsoleValue(value)
    }

    function editableVariableValue(name) {
        const key = String(name || "")
        const value = variableSnapshot ? variableSnapshot[key] : undefined
        if (value === undefined || value === null)
            return "null"
        try { return JSON.stringify(value, null, 2) }
        catch (error) { return "null" }
    }

    function openVariableValue(name) {
        selectedVariableName = String(name || "")
        variableDetailStatus = ""
        variableDetailError = false
        variableValueDialog.open()
        Qt.callLater(function() {
            variableValueArea.cursorPosition = 0
        })
    }

    function copyVariableValue() {
        if (selectedVariableName === "")
            return
        variableValueArea.selectAll()
        variableValueArea.copy()
        variableDetailStatus = Language.text("已复制")
        variableDetailError = false
    }

    function openFind(replaceMode) {
        findVisible = true
        findReplaceMode = replaceMode === true
        findField.forceActiveFocus()
        findField.selectAll()
        refreshFindMatches(false)
    }

    function closeFind() {
        findVisible = false
        findReplaceMode = false
        findMatches = []
        findMatchIndex = -1
        codeEdit.forceActiveFocus()
    }

    function updateCursorInfo() {
        const before = codeEdit.text.substring(0, codeEdit.cursorPosition)
        const lines = before.split("\n")
        cursorLine = lines.length
        cursorColumn = lines[lines.length - 1].length + 1
    }

    function outlinePattern() {
        return /^\s*(?:function\s+([A-Za-z_$][\w$]*)|(?:var|let|const)\s+([A-Za-z_$][\w$]*)\s*=\s*(?:function\b|(?:\([^)]*\)|[A-Za-z_$][\w$]*)\s*=>))/
    }

    function outlineEntries() {
        outlineRevision
        const lines = scriptLines()
        const pattern = outlinePattern()
        const entries = []
        for (let i = 0; i < lines.length; ++i) {
            const match = lines[i].match(pattern)
            if (match)
                entries.push({ line: i + 1, name: match[1] || match[2] || "" })
        }
        return entries
    }

    function currentFunctionName() {
        const lines = codeEdit.text.split("\n")
        const lineIndex = Math.max(0, Math.min(lines.length - 1, cursorLine - 1))
        const pattern = outlinePattern()
        for (let i = lineIndex; i >= 0; --i) {
            const match = lines[i].match(pattern)
            if (match)
                return match[1] || match[2] || ""
        }
        return ""
    }

    function refreshFindMatches(keepCurrent) {
        const query = String(findField.text || "")
        if (!findVisible || query === "") {
            findMatches = []
            findMatchIndex = -1
            return
        }
        const caseSensitive = caseButton.checked
        const original = codeEdit.text
        const source = caseSensitive ? original : original.toLowerCase()
        const needle = caseSensitive ? query : query.toLowerCase()
        const matches = []
        if (caseSensitive || source.length === original.length) {
            let pos = source.indexOf(needle)
            while (pos >= 0) {
                matches.push(pos)
                pos = source.indexOf(needle, pos + needle.length)
            }
        } else {
            // 少数 Unicode 字符小写化后长度会变化（如 İ），逐位置比较避免下标错位
            for (let i = 0; i + query.length <= original.length; ++i) {
                if (original.substr(i, query.length).toLowerCase() === needle)
                    matches.push(i)
            }
        }
        findMatches = matches
        if (matches.length === 0) {
            findMatchIndex = -1
            return
        }
        if (keepCurrent) {
            const caret = codeEdit.cursorPosition
            let next = -1
            for (let i = 0; i < matches.length; ++i) {
                if (matches[i] >= caret) {
                    next = i
                    break
                }
            }
            findMatchIndex = next >= 0 ? next : matches.length - 1
            return
        }
        findMatchIndex = 0
        selectFindMatch(0)
    }

    function selectFindMatch(index) {
        if (index < 0 || index >= findMatches.length)
            return
        const query = String(findField.text || "")
        if (query === "")
            return
        const start = findMatches[index]
        codeEdit.select(start, start + query.length)
        const rect = codeEdit.positionToRectangle(start)
        const flick = scrollView.contentItem
        if (flick) {
            const target = Math.max(0, rect.y - flick.height / 2)
            flick.contentY = Math.min(target, Math.max(0, editorRow.height - flick.height))
            const targetX = Math.max(0, codeEdit.x + rect.x - flick.width / 3)
            flick.contentX = Math.min(targetX, Math.max(0, editorRow.width - flick.width))
        }
    }

    function findNext() {
        if (findMatches.length === 0) {
            refreshFindMatches(false)
            return
        }
        findMatchIndex = (findMatchIndex + 1) % findMatches.length
        selectFindMatch(findMatchIndex)
    }

    function findPrevious() {
        if (findMatches.length === 0) {
            refreshFindMatches(false)
            return
        }
        findMatchIndex = (findMatchIndex - 1 + findMatches.length) % findMatches.length
        selectFindMatch(findMatchIndex)
    }

    function replaceCurrent() {
        if (!findReplaceMode || findMatches.length === 0)
            return
        const query = String(findField.text || "")
        if (query === "")
            return
        refreshFindMatches(true)
        if (findMatches.length === 0)
            return
        let start = -1
        const selected = codeEdit.selectedText
        const caseSensitive = caseButton.checked
        const selectedMatches = selected.length > 0
                && (caseSensitive ? selected === query
                                  : selected.toLowerCase() === query.toLowerCase())
        if (selectedMatches) {
            start = codeEdit.selectionStart
        } else if (findMatchIndex >= 0 && findMatchIndex < findMatches.length) {
            start = findMatches[findMatchIndex]
        } else {
            start = findMatches[0]
        }
        suppressFindRefresh = true
        codeEdit.remove(start, start + query.length)
        codeEdit.insert(start, String(replaceField.text || ""))
        suppressFindRefresh = false
        refreshFindMatches(true)
        if (findMatches.length > 0) {
            selectFindMatch(findMatchIndex)
        }
    }

    function replaceAllMatches() {
        if (!findReplaceMode)
            return
        const query = String(findField.text || "")
        if (query === "")
            return
        refreshFindMatches(true)
        if (findMatches.length === 0)
            return
        const matches = findMatches.slice()
        const replacement = String(replaceField.text || "")
        suppressFindRefresh = true
        for (let i = matches.length - 1; i >= 0; --i) {
            codeEdit.remove(matches[i], matches[i] + query.length)
            codeEdit.insert(matches[i], replacement)
        }
        suppressFindRefresh = false
        refreshFindMatches(false)
    }

    function globalScriptPath() {
        return FileConfig.scriptDir() + "/global.js"
    }

    function windowScriptBaseName() {
        const stored = String(FileConfig.loadSetting("Algo" + scriptEngineIndex) || "").trim()
        const base = stored.replace(/(?:\.js)+$/i, "")
        return base === "" ? "algo" + scriptEngineIndex : base
    }

    function windowScriptFileName() {
        return windowScriptBaseName() + ".js"
    }

    function persistWindowScriptBinding() {
        if (scriptMode !== "window" || scriptEngineIndex < 0)
            return
        const key = "Algo" + scriptEngineIndex
        const base = windowScriptBaseName()
        if (String(FileConfig.loadSetting(key) || "") !== base)
            FileConfig.saveSetting(key, base)
    }

    function currentScriptPath() {
        if (scriptMode === "window")
            return FileConfig.scriptDir() + "/" + windowScriptFileName()
        return globalScriptPath()
    }

    function scriptTitle() {
        if (scriptMode === "window")
            return Language.text("窗口脚本") + " " + (scriptEngineIndex + 1)
        return Language.text("全局脚本")
    }

    function historyDirectory() {
        return FileConfig.scriptDir() + "/.history"
    }

    function historyStem() {
        const name = scriptMode === "window" ? windowScriptFileName() : "global.js"
        return String(name).replace(/[^A-Za-z0-9_.-]/g, "_")
    }

    function historyPrefix() {
        return historyStem() + "."
    }

    function backupCurrentScript() {
        const oldText = FileConfig.readFile(currentScriptPath())
        if (oldText === "" || oldText === codeEdit.text)
            return
        const directory = historyDirectory()
        const prefix = historyPrefix()
        const baseStamp = Date.now()
        var stamp = baseStamp
        var path = directory + "/" + prefix + stamp + ".js"
        while (FileConfig.readFile(path) !== "")
            path = directory + "/" + prefix + (++stamp) + ".js"
        if (FileConfig.writeFile(path, oldText)) {
            historyRevision += 1
            pruneScriptHistory()
        }
    }

    function scriptHistoryEntries() {
        historyRevision
        const prefix = historyPrefix()
        const names = FileConfig.listFiles(historyDirectory()).filter(function(name) {
            return name.startsWith(prefix) && /\.js$/i.test(name)
        })
        const entries = []
        for (var i = 0; i < names.length; ++i) {
            const name = names[i]
            const stampText = name.slice(prefix.length, -3)
            const stamp = Number(stampText)
            entries.push({
                fileName: name,
                displayName: root.currentDisplayName,
                path: historyDirectory() + "/" + name,
                stamp: stamp,
                label: isFinite(stamp)
                       ? new Date(stamp).toLocaleString() : name
            })
        }
        entries.sort(function(a, b) { return b.stamp - a.stamp })
        return entries
    }

    function pruneScriptHistory() {
        const entries = scriptHistoryEntries()
        for (var i = historyKeepCount; i < entries.length; ++i)
            FileConfig.deleteFile(entries[i].path)
        historyRevision += 1
    }

    function loadScriptHistory(path) {
        const text = FileConfig.readFile(String(path || ""))
        if (text === "")
            return false
        codeEdit.text = text
        codeEdit.cursorPosition = 0
        if (!baselineInitialized) {
            baselineText = FileConfig.readFile(currentScriptPath())
            baselineInitialized = true
        }
        lastRunStatus = Language.text("历史版本已载入") + " · " + Language.text("未保存")
        appendConsole("info", lastRunStatus + ": " + path)
        codeEdit.forceActiveFocus()
        return true
    }

    function clearScriptHistory() {
        const entries = scriptHistoryEntries()
        var removed = 0
        for (var i = 0; i < entries.length; ++i) {
            if (FileConfig.deleteFile(entries[i].path))
                removed += 1
        }
        historyRevision += 1
        appendConsole("info", Language.text("已清除脚本历史") + ": " + removed)
    }

    function openScriptHistoryPopup() {
        if (!scriptHistoryPopup.visible)
            scriptHistoryPopup.open()
    }

    function saveCurrentScript() {
        const path = currentScriptPath()
        backupCurrentScript()
        if (!FileConfig.writeFile(path, codeEdit.text)) {
            appendConsole("error", Language.text("脚本保存失败") + ": " + path)
            return false
        }
        persistWindowScriptBinding()
        syncBaseline()
        lastRunStatus = Language.text("脚本已保存")
        appendConsole("info", lastRunStatus + ": " + path)
        return true
    }

    function loadCurrentScript(showMessage) {
        const path = currentScriptPath()
        const text = FileConfig.readFile(path)
        if (text === "") {
            if (showMessage)
                appendConsole("warn", Language.text("没有已保存的脚本"))
            if (!baselineInitialized)
                syncBaseline()
            return false
        }
        codeEdit.text = text
        syncBaseline()
        if (showMessage) {
            lastRunStatus = Language.text("脚本已载入")
            appendConsole("info", lastRunStatus + ": " + path)
        }
        return true
    }

    function openDiscardConfirmation(action, path) {
        pendingDiscardAction = String(action || "")
        pendingDiscardPath = String(path || "")
        discardDialog.open()
    }

    function cancelDiscard() {
        pendingDiscardAction = ""
        pendingDiscardPath = ""
        discardDialog.close()
    }

    function confirmDiscard() {
        const action = pendingDiscardAction
        const path = pendingDiscardPath
        pendingDiscardAction = ""
        pendingDiscardPath = ""
        discardDialog.close()
        if (action === "loadCurrent") {
            loadCurrentScript(true)
        } else if (action === "loadHistory") {
            if (loadScriptHistory(path))
                codeEdit.forceActiveFocus()
        } else if (action === "close") {
            closeRequested()
        }
    }

    function requestLoadCurrentScript() {
        if (scriptDirty) {
            openDiscardConfirmation("loadCurrent", "")
            return
        }
        loadCurrentScript(true)
    }

    function requestLoadHistory(path) {
        if (scriptDirty) {
            openDiscardConfirmation("loadHistory", path)
            return
        }
        loadScriptHistory(path)
    }

    function requestClose() {
        if (scriptDirty) {
            openDiscardConfirmation("close", "")
            return
        }
        closeRequested()
    }

    function runGlobalHook(name, payload) {
        if (scriptMode !== "global" || running || !scriptManager || scriptEngineIndex < 0)
            return false
        const source = FileConfig.readFile(globalScriptPath())
        if (String(source || "").trim() === "")
            return false
        const accepted = scriptManager.runHook(scriptEngineIndex, source,
                                               String(name || ""), payload || ({}))
        if (accepted)
            activeHookRuns += 1
        return accepted
    }

    function formatConsoleValue(value) {
        if (value === undefined || value === null)
            return ""
        if (typeof value === "object") {
            try { return JSON.stringify(value) }
            catch (error) { return String(value) }
        }
        return String(value)
    }

    function clipSummary(value, maxLength) {
        const text = String(value === undefined || value === null ? "" : value)
        const limit = Math.max(16, Number(maxLength) || 160)
        return text.length > limit ? text.substring(0, limit - 1) + "…" : text
    }

    function summarizeRunResult(result) {
        if (result === undefined || result === null)
            return ""
        return clipSummary(formatConsoleValue(result), 180)
    }

    function sanitizeApiProfile(profile) {
        profileRevision
        var result = []
        if (!profile || profile.length === undefined)
            return result
        for (var i = 0; i < profile.length; ++i) {
            var item = profile[i] || {}
            var name = String(item.name || "")
            var calls = Math.max(0, Math.round(Number(item.calls) || 0))
            if (name === "" || calls <= 0)
                continue
            var total = Math.max(0, Number(item.totalMs) || 0)
            var average = Number(item.averageMs)
            if (!isFinite(average))
                average = total / calls
            result.push({
                name: name,
                calls: calls,
                totalMs: total,
                minMs: Math.max(0, Number(item.minMs) || 0),
                maxMs: Math.max(0, Number(item.maxMs) || 0),
                averageMs: Math.max(0, average)
            })
        }
        result.sort(function(a, b) {
            if (b.totalMs !== a.totalMs)
                return b.totalMs - a.totalMs
            if (b.calls !== a.calls)
                return b.calls - a.calls
            return a.name.localeCompare(b.name)
        })
        return result
    }

    function profileSummary(profile, limit) {
        const entries = sanitizeApiProfile(profile)
        if (entries.length === 0)
            return ""
        const requested = limit === undefined ? 3 : Math.round(Number(limit) || 3)
        const count = Math.max(1, Math.min(entries.length, requested))
        const parts = []
        for (let i = 0; i < count; ++i) {
            const item = entries[i]
            let text = item.name + " " + Math.round(item.totalMs) + " ms"
            if (item.calls > 1)
                text += " ×" + item.calls
            parts.push(text)
        }
        if (entries.length > count)
            parts.push("+" + (entries.length - count))
        return parts.join(" · ")
    }

    function profileSummaryCompact(profile, limit) {
        const entries = sanitizeApiProfile(profile)
        if (entries.length === 0)
            return ""
        const requested = limit === undefined ? 2 : Math.round(Number(limit) || 2)
        const count = Math.max(1, Math.min(entries.length, requested))
        const parts = []
        for (let i = 0; i < count; ++i)
            parts.push(entries[i].name + " " + Math.round(entries[i].totalMs))
        if (entries.length > count)
            parts.push("+" + (entries.length - count))
        return parts.join(" · ")
    }

    function profileTotalMs(profile) {
        const entries = sanitizeApiProfile(profile)
        let total = 0
        for (let i = 0; i < entries.length; ++i)
            total += entries[i].totalMs
        return Math.round(total)
    }

    function profileCallCount(profile) {
        const entries = sanitizeApiProfile(profile)
        let calls = 0
        for (let i = 0; i < entries.length; ++i)
            calls += entries[i].calls
        return calls
    }

    function beginRunRecord() {
        runStartedAt = Date.now()
        activeRunRecordPending = true
        lastApiProfile = []
        profileRevision += 1
    }

    function recordRunCompleted(ok, status, verdict, error, result, resultImageUrl) {
        if (!activeRunRecordPending)
            return false
        const now = Date.now()
        const elapsed = Math.max(0, now - runStartedAt)
        root.lastElapsedMs = elapsed
        const errorText = String(error || "")
        const entry = {
            id: ++runSequence,
            timestamp: now,
            timeLabel: new Date(now).toTimeString().slice(0, 8),
            elapsedMs: elapsed,
            ok: ok === true,
            status: String(status || ""),
            verdict: String(verdict || ""),
            error: errorText,
            errorSummary: clipSummary(errorText, 160),
            errorLine: root.hasErrorLocation ? root.errorLine : -1,
            errorColumn: root.hasErrorLocation ? Math.max(1, root.errorColumn) : 1,
            resultSummary: summarizeRunResult(result),
            resultImageUrl: String(resultImageUrl || ""),
            profile: sanitizeApiProfile(root.lastApiProfile)
        }
        runHistory = [entry].concat(runHistory || []).slice(0, runHistoryMax)
        activeRunRecordPending = false
        runHistoryRevision += 1
        return true
    }

    function runHistoryEntries() {
        runHistoryRevision
        return runHistory || []
    }

    function runHistorySummary() {
        runHistoryRevision
        const entries = runHistory || []
        if (entries.length === 0) {
            return { count: 0, averageMs: 0, minMs: 0, maxMs: 0,
                     okCount: 0, errorCount: 0 }
        }
        let total = 0
        let minimum = Number(entries[0].elapsedMs) || 0
        let maximum = minimum
        let okCount = 0
        let errorCount = 0
        for (let i = 0; i < entries.length; ++i) {
            const elapsed = Math.max(0, Number(entries[i].elapsedMs) || 0)
            total += elapsed
            minimum = Math.min(minimum, elapsed)
            maximum = Math.max(maximum, elapsed)
            if (entries[i].ok === true)
                ++okCount
            else
                ++errorCount
        }
        return { count: entries.length, averageMs: Math.round(total / entries.length),
                 minMs: minimum, maxMs: maximum, okCount: okCount, errorCount: errorCount }
    }

    function runHistorySummaryText() {
        const summary = runHistorySummary()
        if (summary.count === 0)
            return Language.text("暂无运行记录")
        return Language.text("运行记录") + " " + summary.count + " · "
                + Language.text("平均耗时") + " " + summary.averageMs + " ms · "
                + Language.text("最快") + " " + summary.minMs + " ms · "
                + Language.text("最慢") + " " + summary.maxMs + " ms"
    }

    function clearRunHistory() {
        runHistory = []
        runHistoryRevision += 1
    }

    function openRunHistoryPopup() {
        if (!runHistoryPopup.visible)
            runHistoryPopup.open()
    }

    function selectRunHistory(index) {
        const entries = runHistoryEntries()
        if (index < 0 || index >= entries.length)
            return false
        const entry = entries[index]
        showConsole = true
        clearErrorLocation()
        let header = Language.text("运行记录摘要") + ": " + entry.timeLabel
                + " · " + entry.elapsedMs + " ms · " + entry.status
        if (entry.verdict !== "")
            header += " · " + Language.text("判定") + ": " + entry.verdict
        appendConsole(entry.ok ? "info" : "error", header)
        if (entry.error !== "") {
            appendConsole("error", entry.error)
            if (entry.errorLine > 0) {
                setErrorLocation(entry.errorLine, entry.errorColumn, entry.error)
                Qt.callLater(function() {
                    if (root.hasErrorLocation)
                        root.locateError()
                })
            }
        } else {
            if (entry.resultSummary !== "")
                appendConsole("info", Language.text("结果") + ": " + entry.resultSummary)
            if (entry.resultImageUrl !== "")
                appendConsole("info", Language.text("结果图") + ": " + entry.resultImageUrl)
        }
        const profileText = profileSummary(entry.profile, 5)
        if (profileText !== "") {
            appendConsole("info", Language.text("功能耗时") + ": "
                          + Language.text("总耗时") + " "
                          + profileTotalMs(entry.profile) + " ms · "
                          + profileCallCount(entry.profile) + " "
                          + Language.text("次调用") + " · " + profileText)
        }
        return true
    }

    function appendConsole(level, message) {
        const now = new Date().toTimeString().slice(0, 8)
        const prefix = level === "error" ? "[ERROR]"
                     : level === "warn" ? "[WARN]" : "[INFO]"
        consoleText += now + " " + prefix + " " + String(message || "") + "\n"
    }

    function clearConsole() {
        consoleText = ""
        lastRunStatus = ""
        lastElapsedMs = 0
        clearErrorLocation()
    }

    function debugReasonText() {
        if (root.debugReason === "entry")
            return Language.text("开始")
        if (root.debugReason === "breakpoint")
            return Language.text("断点")
        if (root.debugReason === "pause")
            return Language.text("暂停")
        if (root.debugReason === "step")
            return Language.text("单步")
        return ""
    }

    function resetDebugState() {
        debugRunning = false
        debugPaused = false
        debugLine = -1
        debugColumn = -1
        debugDepth = 0
        debugReason = ""
        debugPauseRequested = false
    }

    function debugBreakpointLines() {
        const entries = root.breakpointEntries()
        const lines = []
        for (var i = 0; i < entries.length; ++i) {
            const line = Math.round(Number(entries[i].line))
            if (isFinite(line) && line > 0)
                lines.push(line)
        }
        return lines
    }

    function startDebugging() {
        if (root.running || root.validationRunning)
            return
        if (!root.debugSupported) {
            root.showConsole = true
            root.lastRunStatus = Language.text("脚本引擎不可用")
            root.appendConsole("error", root.lastRunStatus)
            return
        }
        root.showConsole = true
        root.activeBreakpointLabel = ""
        root.clearErrorLocation()
        root.resetDebugState()
        root.variableDetailStatus = ""
        root.variableDetailError = false
        root.appendConsole("info", Language.text("开始") + " " + Language.text("调试"))
        root.running = true
        root.debugRunning = true
        root.beginRunRecord()
        root.lastElapsedMs = 0
        root.lastRunStatus = Language.text("调试中")
        if (!root.scriptManager.runWindowScriptWithDebug(
                    root.scriptEngineIndex, codeEdit.text, ({}),
                    root.debugBreakpointLines())) {
            root.running = false
            root.resetDebugState()
            root.lastRunStatus = Language.text("启动失败")
            root.appendConsole("error", Language.text("脚本启动失败"))
            root.recordRunCompleted(false, root.lastRunStatus, "",
                                    Language.text("脚本启动失败"), null, "")
        }
    }

    function resumeDebug(mode) {
        if (!root.debugPaused || !root.debugSupported)
            return
        root.debugPaused = false
        root.debugPauseRequested = false
        root.debugReason = ""
        if (mode === "into")
            root.scriptManager.stepIntoWindowScriptDebug(root.scriptEngineIndex)
        else if (mode === "over")
            root.scriptManager.stepOverWindowScriptDebug(root.scriptEngineIndex)
        else if (mode === "out")
            root.scriptManager.stepOutWindowScriptDebug(root.scriptEngineIndex)
        else
            root.scriptManager.continueWindowScriptDebug(root.scriptEngineIndex)
    }

    function continueDebugging() {
        root.resumeDebug("continue")
    }

    function stepOverDebugging() {
        root.resumeDebug("over")
    }

    function stepIntoDebugging() {
        root.resumeDebug("into")
    }

    function stepOutDebugging() {
        root.resumeDebug("out")
    }

    function pauseDebugging() {
        if (!root.debugRunning || root.debugPaused || !root.debugSupported)
            return
        root.debugPauseRequested = true
        root.scriptManager.pauseWindowScriptDebug(root.scriptEngineIndex)
    }

    function applyVariableEdit() {
        if (!root.debugPaused || root.selectedVariableName === ""
                || !root.debugSupported)
            return
        root.variableDetailStatus = ""
        root.variableDetailError = false
        root.scriptManager.setWindowScriptDebugVariable(
                    root.scriptEngineIndex, root.selectedVariableName,
                    variableValueArea.text)
    }

    function executeCurrentScript() {
        if (running)
            return
        showConsole = true
        activeBreakpointLabel = ""
        clearErrorLocation()
        resetDebugState()
        appendConsole("info", Language.text("开始执行"))
        running = true
        beginRunRecord()
        lastElapsedMs = 0
        lastRunStatus = Language.text("运行中")
        if (scriptManager && scriptEngineIndex >= 0) {
            if (!scriptManager.runWindowScript(scriptEngineIndex, codeEdit.text)) {
                running = false
                lastRunStatus = Language.text("启动失败")
                appendConsole("error", Language.text("脚本启动失败"))
                recordRunCompleted(false, lastRunStatus, "",
                                   Language.text("脚本启动失败"), null, "")
            }
            return
        }
        if (scriptEngine) {
            const result = scriptEngine.evaluate(codeEdit.text)
            running = false
            const error = String(scriptEngine.lastError || "")
            const verdict = scriptEngine.verdict ? String(scriptEngine.verdict) : ""
            if (error !== "") {
                lastRunStatus = Language.text("执行失败")
                applyErrorFromMessage(error)
                appendConsole("error", error)
            } else {
                lastRunStatus = Language.text("执行完成")
                appendConsole("info", Language.text("结果") + ": " + formatConsoleValue(result))
            }
            variableSnapshot = scriptEngine.snapshotGlobals()
            recordRunCompleted(error === "", lastRunStatus, verdict, error, result, "")
            return
        }
        running = false
        lastRunStatus = Language.text("脚本引擎不可用")
        appendConsole("error", lastRunStatus)
        recordRunCompleted(false, lastRunStatus, "", lastRunStatus, null, "")
    }

    function validateCurrentScript() {
        if (running || validationRunning)
            return
        showConsole = true
        clearErrorLocation()
        appendConsole("info", Language.text("开始语法检查"))
        validationRunning = true
        lastRunStatus = Language.text("检查中")
        if (scriptManager && scriptEngineIndex >= 0) {
            if (!scriptManager.validateWindowScript(scriptEngineIndex, codeEdit.text)) {
                validationRunning = false
                lastRunStatus = Language.text("检查失败")
                appendConsole("error", Language.text("脚本引擎不可用"))
            }
            return
        }
        if (scriptEngine) {
            const result = scriptEngine.validateScript(codeEdit.text)
            validationRunning = false
            if (result && result.ok === true) {
                lastRunStatus = Language.text("检查通过")
                appendConsole("info", Language.text("语法检查通过"))
            } else {
                lastRunStatus = Language.text("检查失败")
                applyValidationError(result)
                appendConsole("error", result ? result.error : Language.text("检查失败"))
            }
            return
        }
        validationRunning = false
        lastRunStatus = Language.text("脚本引擎不可用")
        appendConsole("error", lastRunStatus)
    }

    function stopCurrentScript() {
        if (!running)
            return
        appendConsole("warn", Language.text("正在停止…"))
        if (scriptManager && scriptEngineIndex >= 0)
            scriptManager.stopWindowScript(scriptEngineIndex)
        else if (scriptEngine)
            scriptEngine.stop()
    }

    function variableValueText(name) {
        const value = variableSnapshot ? variableSnapshot[name] : undefined
        return formatConsoleValue(value)
    }

    function openVariableInspector() {
        variableDrawer.open()
    }

    function insertCodeSnippet(snippet) {
        if (!snippet)
            return
        var position = codeEdit.selectedText.length > 0
                ? codeEdit.selectionStart : codeEdit.cursorPosition
        if (codeEdit.selectedText.length > 0)
            codeEdit.remove(codeEdit.selectionStart,
                            codeEdit.selectionStart + codeEdit.selectedText.length)
        var prefix = position > 0 ? "\n" : ""
        codeEdit.insert(position, prefix + snippet)
        codeEdit.cursorPosition = position + prefix.length + snippet.length
        codeEdit.forceActiveFocus()
    }

    function openSnippetLibrary() {
        if (running)
            return
        snippetLibraryDialog.openFor(codeEdit.selectedText)
    }

    function globalHookEntries() {
        return [
            { name: "onApplicationStart", label: Language.text("应用启动") },
            { name: "onRunStart", label: Language.text("运行开始") },
            { name: "onRunPause", label: Language.text("运行暂停") },
            { name: "onRunResume", label: Language.text("运行恢复") },
            { name: "onRunStop", label: Language.text("运行停止") },
            { name: "onCycleComplete", label: Language.text("循环完成") },
            { name: "onInspectionComplete", label: Language.text("检测完成") }
        ]
    }

    function insertGlobalHook(name) {
        if (name === "")
            return
        insertCodeSnippet("function " + name + "(context) {\n"
                          + "    // context 由运行生命周期异步传入\n"
                          + "}\n")
    }

    function insertBreakpoint() {
        insertCodeSnippet("breakpoint('检查点')")
    }

    function scriptLines() {
        return scriptLinesCache.slice()
    }

    function lineHasBreakpoint(index) {
        if (index < 0 || index >= scriptLinesCache.length)
            return false
        return /^\s*breakpoint\s*\(/.test(scriptLinesCache[index])
    }

    function toggleBreakpointAtLine(index) {
        const lines = scriptLines()
        if (index < 0 || index >= lines.length)
            return
        if (/^\s*breakpoint\s*\(/.test(lines[index])) {
            lines.splice(index, 1)
        } else {
            const indentation = (lines[index].match(/^\s*/) || [""])[0]
            lines.splice(index, 0, indentation + "breakpoint('line " + (index + 1) + "')")
        }
        codeEdit.text = lines.join("\n")
        codeEdit.cursorPosition = 0
        for (let i = 0; i <= Math.min(index, lines.length - 1); ++i)
            codeEdit.cursorPosition += lines[i].length + 1
        codeEdit.forceActiveFocus()
        editorRevision += 1
    }

    function toggleBreakpointAtCurrentLine() {
        const lines = scriptLines()
        if (lines.length === 0)
            return
        const index = Math.max(0, Math.min(lines.length - 1, cursorLine - 1))
        toggleBreakpointAtLine(index)
    }

    function breakpointEntries() {
        editorRevision
        const lines = scriptLines()
        const entries = []
        const pattern = /^\s*breakpoint\s*\(\s*['"]([^'"]*)['"]\s*\)/
        for (let i = 0; i < lines.length; ++i) {
            const match = lines[i].match(pattern)
            if (match)
                entries.push({ line: i + 1, label: match[1], text: lines[i].trim() })
        }
        return entries
    }

    function jumpToLine(lineNumber, columnNumber) {
        const lines = scriptLines()
        if (lines.length === 0)
            return
        const requestedLine = Number(lineNumber)
        if (!isFinite(requestedLine))
            return
        const index = Math.max(0, Math.min(lines.length - 1, Math.round(requestedLine) - 1))
        let position = 0
        for (let i = 0; i < index; ++i)
            position += lines[i].length + 1
        const lineLength = lines[index].length
        const requestedColumn = Number(columnNumber)
        const columnOffset = isFinite(requestedColumn) && requestedColumn > 0
                ? Math.min(lineLength, Math.max(0, Math.round(requestedColumn) - 1)) : 0
        const selectionStart = position + columnOffset
        const selectionEnd = Math.max(selectionStart, position + lineLength)
        codeEdit.cursorPosition = selectionStart
        codeEdit.select(selectionStart, selectionEnd)
        const rect = codeEdit.positionToRectangle(selectionStart)
        const flick = scrollView.contentItem
        if (flick) {
            const targetY = Math.max(0, rect.y - flick.height / 2)
            flick.contentY = Math.min(targetY, Math.max(0, editorRow.height - flick.height))
            const targetX = Math.max(0, codeEdit.x + rect.x - flick.width / 3)
            flick.contentX = Math.min(targetX, Math.max(0, editorRow.width - flick.width))
        }
        codeEdit.forceActiveFocus()
    }

    function clearAllBreakpoints() {
        const lines = scriptLines()
        const kept = []
        for (let i = 0; i < lines.length; ++i) {
            if (!/^\s*breakpoint\s*\(/.test(lines[i]))
                kept.push(lines[i])
        }
        codeEdit.text = kept.join("\n")
        editorRevision += 1
    }

    function assistImagePath() {
        if (!cameraManager)
            return ""
        var names = cameraManager.cameraNames()
        if (names.length === 0)
            return ""
        return String(cameraManager.cameraInfo(names[0]).imagePath || "")
    }

    function tryOpenParameterAssist(x, y) {
        if (!imageToolsAvailable)
            return
        var position = codeEdit.positionAt(x, y)
        var call = Assist.callInfoAt(codeEdit.text, position)
        if (!call)
            return
        activeAssistCall = call
        parameterDialog.openFor(call.kind, call.values, assistImagePath(),
                                cameraManager,
                                cameraManager && cameraManager.cameraNames().length > 0
                                ? cameraManager.cameraNames()[0] : "")
    }

    function applyParameterAssist(values) {
        if (!activeAssistCall || activeAssistCall.start === undefined)
            return
        var replacement = Assist.formatCall(activeAssistCall, values)
        codeEdit.remove(replacement.start, replacement.end)
        codeEdit.insert(replacement.start, replacement.text)
        codeEdit.cursorPosition = replacement.start + replacement.text.length
        codeEdit.forceActiveFocus()
        activeAssistCall = ({})
    }

    component TreeGroupLabel: Label {
        Layout.topMargin: 8
        Layout.leftMargin: 8
        Layout.bottomMargin: 2
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontCaption
        font.weight: Font.DemiBold
        font.letterSpacing: 0.7
    }

    component MetricRow: RowLayout {
        id: metricRow
        property string label: ""
        property string value: ""
        property color valueColor: Theme.textPrimary
        property string toolTipText: ""

        Layout.fillWidth: true
        spacing: 8

        HoverHandler { id: metricHover }
        ToolTip.visible: metricHover.hovered && metricRow.toolTipText !== ""
        ToolTip.text: metricRow.toolTipText
        ToolTip.delay: 450

        Label {
            text: metricRow.label
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            elide: Text.ElideRight
        }
        Label {
            Layout.fillWidth: true
            text: metricRow.value
            color: metricRow.valueColor
            horizontalAlignment: Text.AlignRight
            font.family: Theme.fontFamilyMono
            font.pixelSize: Theme.fontCaption
            elide: Text.ElideRight
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        anchors.topMargin: 12
        anchors.bottomMargin: 12
        spacing: 10

        FluentPageHeader {
            title: Language.text("脚本")
            section: Language.text("开发")
            subtitle: Language.text("编辑、检查与运行 JavaScript 自动化脚本")
            iconName: "scripts"

            FluentStatusPill {
                status: root.engineStatusKind
                text: root.width >= 700 ? root.engineStatusText : ""
            }

            Rectangle {
                Layout.preferredWidth: 1
                Layout.preferredHeight: 18
                Layout.alignment: Qt.AlignVCenter
                color: Theme.border
            }

            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "save"
                label: root.width >= 900 ? Language.text("保存") : ""
                available: !root.running
                onClicked: root.saveCurrentScript()
                ToolTip.visible: hovered
                ToolTip.text: Language.text("保存脚本")
                ToolTip.delay: 450
            }

            FluentButton {
                objectName: "scriptStopButton"
                compact: true
                kind: "subtle"
                iconName: "stop"
                label: root.width >= 900 ? Language.text("停止") : ""
                available: root.running
                onClicked: root.stopCurrentScript()
                ToolTip.visible: hovered
                ToolTip.text: Language.text("停止") + " · Shift+F5"
                ToolTip.delay: 450
            }

            FluentButton {
                objectName: "scriptHistoryButton"
                compact: true
                kind: "subtle"
                iconName: "history"
                label: root.width >= 900 ? Language.text("历史") : ""
                onClicked: root.openScriptHistoryPopup()
                ToolTip.visible: hovered
                ToolTip.text: Language.text("脚本历史")
                ToolTip.delay: 450
            }

            FluentButton {
                objectName: "scriptRunButton"
                compact: true
                kind: "primary"
                iconName: "run"
                label: Language.text("运行")
                available: !root.running
                onClicked: root.executeCurrentScript()
                ToolTip.visible: hovered
                ToolTip.text: Language.text("运行") + " · F5"
                ToolTip.delay: 450
            }

            FluentButton {
                visible: root.showCloseButton
                compact: true
                kind: "subtle"
                iconName: "close"
                onClicked: root.requestClose()
                ToolTip.visible: hovered
                ToolTip.text: Language.text("关闭")
                ToolTip.delay: 450
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            // 左栏：当前脚本、片段库、生命周期钩子 / 视觉工具与历史版本
            Rectangle {
                objectName: "scriptFilePanel"
                Layout.preferredWidth: Math.max(224, Math.min(232, root.width * 0.19))
                Layout.minimumWidth: 220
                Layout.maximumWidth: 232
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    FluentPanelHeader {
                        title: Language.text("文件")

                        FluentButton {
                            compact: true
                            kind: "subtle"
                            iconName: "folder"
                            available: !root.running
                            onClicked: root.requestLoadCurrentScript()
                            ToolTip.visible: hovered
                            ToolTip.text: Language.text("载入")
                            ToolTip.delay: 450
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    Flickable {
                        id: fileTreeFlick
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: width
                        contentHeight: fileTreeColumn.height
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: FluentScrollBar { }

                        ColumnLayout {
                            id: fileTreeColumn
                            width: fileTreeFlick.width
                            spacing: 2

                            TreeGroupLabel { text: Language.text("脚本") }

                            FluentListItem {
                                Layout.fillWidth: true
                                title: root.currentDisplayName
                                subtitle: root.scriptTitle()
                                markStatus: "ok"
                                selected: true
                                onActivated: codeEdit.forceActiveFocus()
                            }

                            TreeGroupLabel { text: Language.text("片段库") }

                            FluentListItem {
                                objectName: "scriptLibraryButton"
                                Layout.fillWidth: true
                                title: Language.text("管理片段库")
                                subtitle: Language.text("插入、保存与维护代码片段")
                                trailingIconName: "chevronUp"
                                trailingIconRotation: 90
                                enabledItem: !root.running
                                onActivated: root.openSnippetLibrary()
                            }

                            TreeGroupLabel {
                                text: root.scriptMode === "global"
                                      ? Language.text("生命周期钩子")
                                      : Language.text("视觉工具")
                            }

                            Repeater {
                                model: root.scriptMode === "global"
                                       ? root.globalHookEntries() : []

                                delegate: FluentListItem {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    compact: true
                                    title: modelData.label
                                    subtitle: modelData.name
                                    trailingIconName: "plus"
                                    enabledItem: !root.running
                                    onActivated: root.insertGlobalHook(modelData.name)
                                }
                            }

                            FluentListItem {
                                visible: root.imageToolsAvailable
                                Layout.fillWidth: true
                                compact: true
                                title: Language.text("视觉工具台")
                                subtitle: Language.text("灰度统计与 ROI 工具")
                                trailingIconName: "chevronUp"
                                trailingIconRotation: 90
                                onActivated: toolBenchDialog.openTool(
                                                  "grayStats", root.assistImagePath(),
                                                  root.scriptManager,
                                                  root.scriptEngineIndex,
                                                  root.cameraManager,
                                                  root.cameraManager
                                                  && root.cameraManager.cameraNames().length > 0
                                                  ? root.cameraManager.cameraNames()[0] : "")
                            }

                            FluentListItem {
                                visible: root.imageToolsAvailable
                                Layout.fillWidth: true
                                compact: true
                                title: Language.text("批量图片")
                                subtitle: Language.text("离线批量执行当前脚本")
                                trailingIconName: "chevronUp"
                                trailingIconRotation: 90
                                onActivated: batchImageDialog.openFor(root.scriptText(),
                                                                      root.scriptManager,
                                                                      root.scriptEngineIndex)
                            }

                            TreeGroupLabel { text: Language.text("脚本历史") }

                            Label {
                                Layout.fillWidth: true
                                Layout.leftMargin: 8
                                visible: root.historyEntries.length === 0
                                text: Language.text("暂无历史版本")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.WordWrap
                            }

                            Repeater {
                                model: root.historyEntries.slice(0, 4)

                                delegate: FluentListItem {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    compact: true
                                    title: modelData.label
                                    subtitle: modelData.displayName
                                    trailingIconName: "chevronUp"
                                    trailingIconRotation: 90
                                    tooltipText: Language.text("载入历史版本")
                                    onActivated: root.requestLoadHistory(modelData.path)
                                }
                            }
                        }
                    }

                    FluentFormFooter {
                        statusText: root.fileFooterStatus
                        statusTone: root.scriptDirty ? "warning" : "neutral"

                        FluentButton {
                            objectName: "scriptValidateButton"
                            compact: true
                            kind: "subtle"
                            iconName: "check"
                            label: Language.text("语法检查")
                            available: !root.running && !root.validationRunning
                            onClicked: root.validateCurrentScript()
                            ToolTip.visible: hovered
                            ToolTip.text: Language.text("语法检查") + " · F6"
                            ToolTip.delay: 450
                        }
                    }
                }
            }

            // 中栏：页签 + 查找替换 + 代码编辑区
            Rectangle {
                objectName: "scriptEditorPanel"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumWidth: 280
                radius: Theme.cardRadius
                color: Theme.editor
                border.width: 1
                border.color: Theme.border
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    Rectangle {
                        id: codeTabs
                        Layout.fillWidth: true
                        Layout.preferredHeight: 36
                        color: Theme.surface

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 1
                            color: Theme.border
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 6
                            spacing: 4

                            FluentTabButton {
                                implicitHeight: 30
                                Layout.preferredHeight: 30
                                leftPadding: 12
                                rightPadding: 12
                                text: root.currentDisplayName
                                checkable: false
                                checked: true
                                onClicked: codeEdit.forceActiveFocus()
                            }

                            Label {
                                objectName: "scriptDirtyIndicator"
                                visible: root.scriptDirty
                                text: Language.text("未保存")
                                color: Theme.warning
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }

                            Item { Layout.fillWidth: true }

                            Label {
                                objectName: "scriptCursorLabel"
                                visible: codeTabs.width >= 520
                                text: root.cursorLocationText
                                color: Theme.textMuted
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontCaption
                                elide: Text.ElideRight
                                Layout.maximumWidth: 150
                            }

                            FluentButton {
                                compact: true
                                kind: "subtle"
                                iconName: "search"
                                selected: root.findVisible
                                onClicked: {
                                    if (root.findVisible)
                                        root.closeFind()
                                    else
                                        root.openFind(false)
                                }
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("查找")
                                ToolTip.delay: 450
                            }

                            FluentButton {
                                id: outlineButton
                                objectName: "scriptOutlineButton"
                                compact: true
                                kind: "subtle"
                                iconName: "outline"
                                onClicked: outlineMenu.open()
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("大纲")
                                ToolTip.delay: 450

                                Menu {
                                    id: outlineMenu
                                    y: outlineButton.height + 4
                                    width: 250
                                    padding: 4
                                    background: Rectangle {
                                        color: Theme.surfaceRaised
                                        radius: Theme.radiusXLarge
                                        border.width: 1
                                        border.color: Theme.borderStrong
                                    }
                                    FluentMenuItem {
                                        text: Language.text("没有函数")
                                        enabled: false
                                        visible: root.outlineEntries().length === 0
                                    }
                                    Instantiator {
                                        model: root.outlineEntries()
                                        delegate: FluentMenuItem {
                                            required property var modelData
                                            width: outlineMenu.width - 8
                                            text: "L" + modelData.line + " · " + modelData.name
                                            iconName: "scripts"
                                            onTriggered: root.jumpToLine(modelData.line)
                                        }
                                        onObjectAdded: function(index, object) {
                                            outlineMenu.insertItem(index + 1, object)
                                        }
                                        onObjectRemoved: function(index, object) {
                                            outlineMenu.removeItem(object)
                                        }
                                    }
                                }
                            }

                            FluentButton {
                                id: breakpointButton
                                objectName: "scriptBreakpointButton"
                                compact: true
                                kind: "subtle"
                                iconName: "breakpoint"
                                onClicked: breakpointMenu.open()
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("断点") + " · F7"
                                ToolTip.delay: 450

                                Menu {
                                    id: breakpointMenu
                                    y: breakpointButton.height + 4
                                    width: 250
                                    padding: 4
                                    background: Rectangle {
                                        color: Theme.surfaceRaised
                                        radius: Theme.radiusXLarge
                                        border.width: 1
                                        border.color: Theme.borderStrong
                                    }
                                    FluentMenuItem {
                                        text: Language.text("插入断点") + " · F7"
                                        iconName: "plus"
                                        onTriggered: root.insertBreakpoint()
                                    }
                                    FluentMenuItem {
                                        text: Language.text("没有断点")
                                        enabled: false
                                        visible: root.breakpointEntries().length === 0
                                    }
                                    Instantiator {
                                        model: root.breakpointEntries()
                                        delegate: FluentMenuItem {
                                            required property var modelData
                                            width: breakpointMenu.width - 8
                                            text: "L" + modelData.line + " · " + modelData.label
                                            iconName: "breakpoint"
                                            onTriggered: root.jumpToLine(modelData.line)
                                        }
                                        onObjectAdded: function(index, object) {
                                            breakpointMenu.insertItem(index + 1, object)
                                        }
                                        onObjectRemoved: function(index, object) {
                                            breakpointMenu.removeItem(object)
                                        }
                                    }
                                    FluentMenuItem {
                                        text: Language.text("清除全部断点")
                                        iconName: "clear"
                                        enabled: root.breakpointEntries().length > 0
                                        onTriggered: root.clearAllBreakpoints()
                                    }
                                }
                            }

                            FluentButton {
                                objectName: "scriptDebugButton"
                                compact: true
                                kind: "subtle"
                                iconName: "debug"
                                available: !root.running && !root.validationRunning
                                           && root.debugSupported
                                onClicked: root.startDebugging()
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("调试") + " · F9"
                                ToolTip.delay: 450
                            }

                            FluentButton {
                                id: viewButton
                                compact: true
                                kind: "subtle"
                                iconName: "debug"
                                onClicked: viewMenu.open()
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("调试")
                                ToolTip.delay: 450

                                Menu {
                                    id: viewMenu
                                    y: viewButton.height + 4
                                    width: 210
                                    padding: 4
                                    background: Rectangle {
                                        color: Theme.surfaceRaised
                                        radius: Theme.radiusXLarge
                                        border.width: 1
                                        border.color: Theme.borderStrong
                                    }
                                    FluentMenuItem {
                                        text: Language.text("函数")
                                        iconName: "functions"
                                        onTriggered: scriptHelpDialog.open()
                                    }
                                    FluentMenuItem {
                                        text: Language.text("控制台")
                                        iconName: root.showConsole ? "check" : "console"
                                        onTriggered: root.showConsole = !root.showConsole
                                    }
                                    FluentMenuItem {
                                        text: Language.text("变量")
                                        iconName: "variables"
                                        onTriggered: root.openVariableInspector()
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        id: debugBar
                        objectName: "scriptDebugBar"
                        readonly property bool showButtonLabels: width >= 600
                        Layout.fillWidth: true
                        Layout.preferredHeight: visible ? 38 : 0
                        visible: root.debugRunning || root.debugPaused
                        color: Theme.accentSoft

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 1
                            color: Theme.border
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 6

                            Rectangle {
                                Layout.preferredWidth: 8
                                Layout.preferredHeight: 8
                                radius: 4
                                color: root.debugPaused ? Theme.warning : Theme.accent
                                Accessible.ignored: true
                            }

                            Label {
                                objectName: "scriptDebugStatusLabel"
                                Layout.fillWidth: true
                                text: root.debugStatusText
                                color: Theme.textPrimary
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }

                            FluentButton {
                                objectName: "scriptDebugContinueButton"
                                compact: true
                                kind: "primary"
                                iconName: "run"
                                label: debugBar.showButtonLabels ? Language.text("继续") : ""
                                available: root.debugPaused
                                onClicked: root.continueDebugging()
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("继续") + " · F8"
                                ToolTip.delay: 450
                            }

                            FluentButton {
                                objectName: "scriptDebugStepOverButton"
                                compact: true
                                iconName: "chevronDown"
                                label: debugBar.showButtonLabels ? Language.text("跳过") : ""
                                available: root.debugPaused
                                onClicked: root.stepOverDebugging()
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("单步") + " "
                                               + Language.text("跳过") + " · F10"
                                ToolTip.delay: 450
                            }

                            FluentButton {
                                objectName: "scriptDebugStepIntoButton"
                                compact: true
                                iconName: "motion"
                                label: debugBar.showButtonLabels ? Language.text("进入") : ""
                                available: root.debugPaused
                                onClicked: root.stepIntoDebugging()
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("单步进入") + " · F11"
                                ToolTip.delay: 450
                            }

                            FluentButton {
                                objectName: "scriptDebugStepOutButton"
                                compact: true
                                iconName: "chevronUp"
                                label: debugBar.showButtonLabels ? Language.text("跳出") : ""
                                available: root.debugPaused && root.debugDepth > 0
                                onClicked: root.stepOutDebugging()
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("单步跳出") + " · Shift+F11"
                                ToolTip.delay: 450
                            }

                            FluentButton {
                                objectName: "scriptDebugPauseButton"
                                compact: true
                                iconName: "pause"
                                label: debugBar.showButtonLabels ? Language.text("暂停") : ""
                                available: root.debugRunning && !root.debugPaused
                                           && !root.debugPauseRequested
                                onClicked: root.pauseDebugging()
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("暂停")
                                ToolTip.delay: 450
                            }

                            FluentButton {
                                objectName: "scriptDebugVariablesButton"
                                compact: true
                                iconName: "variables"
                                label: debugBar.showButtonLabels ? Language.text("变量") : ""
                                available: root.debugPaused
                                onClicked: root.openVariableInspector()
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("变量")
                                ToolTip.delay: 450
                            }
                        }
                    }

                    Rectangle {
                        id: findBar
                        Layout.fillWidth: true
                        Layout.preferredHeight: root.findVisible
                                                ? (root.findReplaceMode ? 78 : 40) : 0
                        visible: root.findVisible
                        color: Theme.surface
                        clip: true

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 1
                            color: Theme.border
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            anchors.topMargin: 4
                            anchors.bottomMargin: 4
                            spacing: 4

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                FluentTextField {
                                    id: findField
                                    objectName: "scriptFindField"
                                    compact: true
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 140
                                    Layout.preferredWidth: Theme.fieldMaxWidth
                                    Layout.maximumWidth: Theme.fieldMaxWidth
                                    placeholderText: Language.text("查找")
                                    onTextChanged: {
                                        if (!root.suppressFindRefresh)
                                            root.refreshFindMatches(false)
                                    }
                                    onAccepted: root.findNext()
                                }
                                Item { Layout.fillWidth: true }

                                Label {
                                    text: root.findCountText
                                    color: root.findMatches.length === 0 && findField.text !== ""
                                           ? Theme.danger : Theme.textMuted
                                    font.pixelSize: Theme.fontCaption
                                    font.family: Theme.fontFamilyMono
                                }

                                FluentButton {
                                    compact: true
                                    kind: "subtle"
                                    iconName: "chevronUp"
                                    onClicked: root.findPrevious()
                                    ToolTip.visible: hovered
                                    ToolTip.text: Language.text("上一个")
                                    ToolTip.delay: 450
                                }
                                FluentButton {
                                    compact: true
                                    kind: "subtle"
                                    iconName: "chevronDown"
                                    onClicked: root.findNext()
                                    ToolTip.visible: hovered
                                    ToolTip.text: Language.text("下一个")
                                    ToolTip.delay: 450
                                }
                                FluentButton {
                                    id: caseButton
                                    objectName: "scriptFindCaseButton"
                                    compact: true
                                    kind: "subtle"
                                    checkable: true
                                    label: "Aa"
                                    selected: checked
                                    onCheckedChanged: root.refreshFindMatches(false)
                                    ToolTip.visible: hovered
                                    ToolTip.text: Language.text("区分大小写")
                                    ToolTip.delay: 450
                                }

                                FluentButton {
                                    compact: true
                                    kind: "subtle"
                                    iconName: "close"
                                    onClicked: root.closeFind()
                                    ToolTip.visible: hovered
                                    ToolTip.text: Language.text("关闭")
                                    ToolTip.delay: 450
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                visible: root.findReplaceMode
                                spacing: 6

                                FluentTextField {
                                    id: replaceField
                                    objectName: "scriptReplaceField"
                                    compact: true
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 140
                                    Layout.preferredWidth: Theme.fieldMaxWidth
                                    Layout.maximumWidth: Theme.fieldMaxWidth
                                    placeholderText: Language.text("替换")
                                    onAccepted: root.replaceCurrent()
                                }
                                Item { Layout.fillWidth: true }
                                FluentButton {
                                    compact: true
                                    kind: "subtle"
                                    label: Language.text("替换")
                                    onClicked: root.replaceCurrent()
                                }
                                FluentButton {
                                    compact: true
                                    kind: "subtle"
                                    label: Language.text("全部替换")
                                    onClicked: root.replaceAllMatches()
                                }
                            }
                        }
                    }

                    // 代码编辑区域
                    Item {
                        id: editorBody
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true

                        ScrollView {
                            id: scrollView
                            anchors.fill: parent
                            clip: true
                            ScrollBar.vertical: FluentScrollBar { }
                            ScrollBar.horizontal: FluentScrollBar { }

                            // 内容尺寸由编辑器行组件决定
                            contentWidth: editorRow.width
                            contentHeight: editorRow.height

                            // 编辑器行组件：行号侧栏 + 分隔线 + 代码编辑器
                            Row {
                                id: editorRow
                                // 编辑区填满可视高度，点击空白处也能聚焦输入（文本超长时随内容增高）
                                height: Math.max(codeEdit.contentHeight
                                                 + codeEdit.topPadding
                                                 + codeEdit.bottomPadding,
                                                 editorBody.height)

                                // 行号侧栏 —— 显示每一行的行号（1-based）
                                Rectangle {
                                    id: gutter
                                    width: 44
                                    height: editorRow.height
                                    color: Theme.editor

                                    Column {
                                        anchors.right: parent.right
                                        anchors.rightMargin: 6
                                        anchors.top: parent.top
                                        anchors.topMargin: codeEdit.topPadding

                                        // 使用 Repeater 根据代码行数动态生成行号标签
                                        Repeater {
                                            model: Math.max(codeEdit.lineCount, 1)

                                            Item {
                                                id: lineNumberItem
                                                required property int index
                                                readonly property bool isErrorLine: root.errorLine === index + 1
                                                            && root.errorLine <= Math.max(1, codeEdit.lineCount)
                                                readonly property bool isDebugLine: root.debugPaused
                                                            && root.debugLine === index + 1
                                                width: 30
                                                height: codeEdit.lineCount > 0
                                                        ? codeEdit.contentHeight / codeEdit.lineCount
                                                        : 20

                                                Rectangle {
                                                    anchors.fill: parent
                                                    visible: lineNumberItem.isErrorLine
                                                    color: Theme.dangerSoft
                                                }

                                                Rectangle {
                                                    anchors.fill: parent
                                                    visible: lineNumberItem.isDebugLine
                                                    color: Theme.accentSoft
                                                }

                                                Rectangle {
                                                    visible: lineNumberItem.isDebugLine
                                                    width: 3
                                                    anchors.left: parent.left
                                                    anchors.top: parent.top
                                                    anchors.bottom: parent.bottom
                                                    color: Theme.accent
                                                }

                                                Rectangle {
                                                    visible: root.lineHasBreakpoint(lineNumberItem.index)
                                                    width: 7
                                                    height: 7
                                                    radius: 3.5
                                                    color: Theme.danger
                                                    anchors.left: parent.left
                                                    anchors.leftMargin: 3
                                                    anchors.verticalCenter: parent.verticalCenter
                                                }

                                                Label {
                                                    anchors.fill: parent
                                                    text: (lineNumberItem.isErrorLine ? "! " : "")
                                                          + (lineNumberItem.index + 1)
                                                    color: lineNumberItem.isErrorLine
                                                           ? Theme.danger
                                                           : (lineNumberItem.isDebugLine
                                                              || root.lineHasBreakpoint(lineNumberItem.index))
                                                             ? Theme.textPrimary : Theme.textMuted
                                                    font.family: Theme.fontFamilyMono
                                                    font.pixelSize: Theme.fontBody
                                                    font.weight: lineNumberItem.isErrorLine
                                                                 ? Font.DemiBold : Font.Normal
                                                    horizontalAlignment: Text.AlignRight
                                                    verticalAlignment: Text.AlignVCenter
                                                }

                                                MouseArea {
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        if (!root.running)
                                                            root.toggleBreakpointAtLine(lineNumberItem.index)
                                                    }
                                                    ToolTip.visible: containsMouse && lineNumberItem.isErrorLine
                                                    ToolTip.delay: 350
                                                    ToolTip.text: Language.text("错误位置") + ": L"
                                                                  + root.errorLine + ":" + Math.max(1, root.errorColumn)
                                                }
                                            }
                                        }
                                    }
                                }

                                // 行号与编辑器之间的分隔线
                                Rectangle {
                                    width: 1
                                    height: editorRow.height
                                    color: Theme.border
                                }

                                // 代码编辑器主体 —— 多行纯文本编辑器，支持等宽字体、Tab 缩进和鼠标选中
                                TextEdit {
                                    id: codeEdit
                                    objectName: "scriptCodeEdit"
                                    ScriptHighlighter {
                                        textDocument: codeEdit.textDocument
                                        darkMode: Theme.darkMode
                                    }
                                    // 宽度取可用宽度减去行号栏宽度与较大值（至少包含右侧 32px 内边距）
                                    width: Math.max(scrollView.availableWidth - 45,
                                                    contentWidth + 32)
                                    height: Math.max(contentHeight + topPadding + bottomPadding,
                                                     editorBody.height)
                                    leftPadding: Theme.inputPaddingH
                                    topPadding: 8
                                    bottomPadding: 8
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontBody
                                    horizontalAlignment: TextEdit.AlignLeft
                                    text: ""
                                    // Tab 键缩进距离
                                    tabStopDistance: 32
                                    selectByMouse: true
                                    readOnly: root.debugRunning
                                    focus: root.visible
                                    activeFocusOnTab: true
                                    persistentSelection: true
                                    wrapMode: TextEdit.NoWrap
                                    selectionColor: Theme.selection
                                    selectedTextColor: Theme.textPrimary
                                    cursorVisible: true
                                    activeFocusOnPress: true
                                    onTextChanged: {
                                        root.scriptLinesCache = codeEdit.text.split("\n")
                                        root.editorRevision += 1
                                        root.outlineRevision += 1
                                        root.clearErrorLocation()
                                        root.updateCursorInfo()
                                        if (root.findVisible && !root.suppressFindRefresh)
                                            root.refreshFindMatches(true)
                                    }
                                    onCursorPositionChanged: root.updateCursorInfo()

                                    // 点击编辑器任意位置时显式抢回焦点，避免页面切换后第一次点击只选中文本/
                                    // 只移动光标但不进入编辑状态。
                                    TapHandler {
                                        onTapped: function(eventPoint) {
                                            codeEdit.forceActiveFocus()
                                            root.tryOpenParameterAssist(eventPoint.position.x,
                                                                        eventPoint.position.y)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 右栏：变量、最近一次运行摘要与输出
            Rectangle {
                id: rightPanel
                objectName: "scriptRightPanel"
                Layout.preferredWidth: Math.max(268, Math.min(304, root.width * 0.27))
                Layout.minimumWidth: 260
                Layout.maximumWidth: 312
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 44
                        color: Theme.panel

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 1
                            color: Theme.border
                        }

                        FluentPanelHeader {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 8
                            anchors.topMargin: 6
                            anchors.bottomMargin: 6
                            title: Language.text("参数与输出")

                            FluentButton {
                                id: runHistoryButton
                                objectName: "scriptRunHistoryButton"
                                compact: true
                                kind: "subtle"
                                iconName: "history"
                                label: rightPanel.width >= 296
                                       ? Language.text("运行记录") : ""
                                onClicked: root.openRunHistoryPopup()
                                ToolTip.visible: hovered
                                ToolTip.text: Language.text("运行记录与耗时摘要")
                                ToolTip.delay: 450
                            }
                        }
                    }

                    Flickable {
                        id: rightFlick
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: width
                        contentHeight: rightColumn.height
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: FluentScrollBar { }

                        ColumnLayout {
                            id: rightColumn
                            width: rightFlick.width
                            height: Math.max(rightFlick.height, implicitHeight)
                            spacing: 0

                            FluentDetailSection {
                                Layout.fillWidth: true
                                Layout.leftMargin: 12
                                Layout.rightMargin: 12
                                Layout.topMargin: 10
                                Layout.bottomMargin: 2
                                title: Language.text("变量")
                                tagText: root.variableNames.length > 0
                                         ? String(root.variableNames.length) : ""
                                contentSpacing: 4

                                Repeater {
                                    model: root.variableNames.slice(0, 4)

                                    delegate: Rectangle {
                                        id: variableSummaryRow
                                        required property string modelData
                                        Layout.fillWidth: true
                                        implicitHeight: 28
                                        radius: Theme.controlRadius
                                        color: variableSummaryMouse.containsMouse
                                               ? Theme.hover : "transparent"

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 6
                                            anchors.rightMargin: 6
                                            spacing: 8

                                            Label {
                                                Layout.fillWidth: true
                                                text: variableSummaryRow.modelData
                                                color: Theme.textSecondary
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontCaption
                                                elide: Text.ElideRight
                                            }
                                            Label {
                                                Layout.maximumWidth: variableSummaryRow.width * 0.56
                                                text: root.variableValueText(variableSummaryRow.modelData)
                                                color: Theme.textPrimary
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontCaption
                                                horizontalAlignment: Text.AlignRight
                                                elide: Text.ElideRight
                                            }
                                        }

                                        MouseArea {
                                            id: variableSummaryMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.openVariableValue(variableSummaryRow.modelData)
                                        }
                                    }
                                }

                                Label {
                                    Layout.fillWidth: true
                                    visible: root.variableNames.length === 0
                                    text: Language.text("执行脚本后显示变量")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.WordWrap
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    visible: root.variableNames.length > 0

                                    Item { Layout.fillWidth: true }

                                    FluentButton {
                                        compact: true
                                        kind: "subtle"
                                        iconName: "variables"
                                        label: Language.text("全部变量")
                                        onClicked: root.openVariableInspector()
                                    }
                                }
                            }

                            FluentDetailSection {
                                Layout.fillWidth: true
                                Layout.leftMargin: 12
                                Layout.rightMargin: 12
                                Layout.bottomMargin: 2
                                title: Language.text("最近一次运行")
                                contentSpacing: 6

                                MetricRow {
                                    label: Language.text("判定")
                                    value: root.latestVerdictText !== ""
                                           ? root.latestVerdictText : "—"
                                    valueColor: root.latestVerdictText.toUpperCase() === "OK"
                                                ? Theme.success
                                                : root.latestVerdictText.toUpperCase() === "NG"
                                                  ? Theme.danger : Theme.textPrimary
                                }
                                MetricRow {
                                    label: Language.text("总耗时")
                                    value: root.latestElapsedText
                                }
                                MetricRow {
                                    label: Language.text("功能耗时")
                                    value: root.latestProfileText
                                    toolTipText: root.profileSummary(root.latestProfile, 8)
                                }
                                MetricRow {
                                    label: Language.text("调用次数")
                                    value: root.latestCallCount > 0
                                           ? String(root.latestCallCount) : "—"
                                }
                            }

                            FluentDetailSection {
                                visible: root.showConsole
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.leftMargin: 12
                                Layout.rightMargin: 12
                                Layout.bottomMargin: 10
                                title: Language.text("输出")
                                tagText: root.runStatusText
                                tagTone: root.runStatusTone
                                contentSpacing: 6
                                showDivider: false

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    FluentButton {
                                        objectName: "scriptLocateErrorButton"
                                        visible: root.errorLine > 0
                                        compact: true
                                        kind: "subtle"
                                        iconName: "warning"
                                        label: root.errorLocationLabel
                                        available: root.hasErrorLocation
                                        onClicked: root.locateError()
                                        ToolTip.visible: hovered
                                        ToolTip.text: Language.text("定位错误")
                                        ToolTip.delay: 450
                                    }

                                    Item { Layout.fillWidth: true }

                                    FluentButton {
                                        compact: true
                                        kind: "subtle"
                                        iconName: "clear"
                                        label: Language.text("清空")
                                        onClicked: root.clearConsole()
                                    }
                                    FluentButton {
                                        compact: true
                                        kind: "subtle"
                                        iconName: "chevronDown"
                                        onClicked: root.showConsole = false
                                        ToolTip.visible: hovered
                                        ToolTip.text: Language.text("收起输出")
                                        ToolTip.delay: 450
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 176
                                    Layout.minimumHeight: 176
                                    Layout.fillHeight: true
                                    radius: Theme.controlRadius
                                    color: Theme.editor
                                    border.width: 1
                                    border.color: Theme.border
                                    clip: true

                                    ScrollView {
                                        id: consoleScroll
                                        anchors.fill: parent
                                        clip: true
                                        ScrollBar.vertical: FluentScrollBar { }

                                        TextArea {
                                            id: consoleArea
                                            width: consoleScroll.availableWidth
                                            readOnly: true
                                            text: root.consoleText
                                            color: Theme.textSecondary
                                            selectionColor: Theme.selection
                                            selectedTextColor: Theme.textPrimary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                            horizontalAlignment: TextEdit.AlignLeft
                                            leftPadding: Theme.inputPaddingH
                                            rightPadding: Theme.inputPaddingH
                                            topPadding: 8
                                            bottomPadding: 8
                                            wrapMode: TextEdit.Wrap
                                            selectByMouse: true
                                            background: Rectangle { color: "transparent" }
                                            onTextChanged: {
                                                cursorPosition = length
                                                Qt.callLater(function() {
                                                    if (!consoleScroll.contentItem)
                                                        return
                                                    consoleScroll.contentItem.contentY = Math.max(
                                                        0, consoleScroll.contentHeight
                                                        - consoleScroll.height)
                                                })
                                            }
                                        }
                                    }

                                    Label {
                                        anchors.centerIn: parent
                                        visible: root.consoleText === ""
                                        text: Language.text("运行脚本后在此查看输出")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.WordWrap
                                        horizontalAlignment: Text.AlignHCenter
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Connections {
        target: root.scriptManager
        function onWindowScriptOutput(index, message) {
            if (index === root.scriptEngineIndex)
                root.appendConsole("info", message)
        }
        function onWindowScriptError(index, message) {
            if (index === root.scriptEngineIndex) {
                root.applyErrorFromMessage(message)
                root.appendConsole("error", message)
            }
        }
        function onWindowScriptProfile(index, profile) {
            if (index !== root.scriptEngineIndex)
                return
            root.lastApiProfile = root.sanitizeApiProfile(profile)
            root.profileRevision += 1
        }
        function onWindowScriptFinished(index, ok, result, error, verdict, resultImageUrl) {
            if (index !== root.scriptEngineIndex)
                return
            if (root.debugRunning || root.debugPaused)
                root.resetDebugState()
            const resultObject = result && typeof result === "object" ? result : ({})
            if (!root.running && root.activeHookRuns > 0) {
                root.activeHookRuns = Math.max(0, root.activeHookRuns - 1)
                if (!ok && error !== "")
                    root.appendConsole("error", error)
                return
            }
            if (!root.running && ok && resultObject.skipped === true)
                return
            root.running = false
            root.lastElapsedMs = Math.max(0, Date.now() - root.runStartedAt)
            if (!ok) {
                root.lastRunStatus = Language.text("执行失败")
                if (error !== "") {
                    root.applyErrorFromMessage(error)
                    root.appendConsole("error", error)
                }
                root.recordRunCompleted(false, root.lastRunStatus, verdict,
                                        error !== "" ? error : root.lastRunStatus,
                                        result, resultImageUrl)
                return
            }
            root.clearErrorLocation()
            root.lastRunStatus = Language.text("执行完成")
            root.appendConsole("info", Language.text("判定") + ": "
                               + (verdict !== "" ? verdict : "—"))
            root.appendConsole("info", Language.text("结果") + ": "
                               + root.formatConsoleValue(result))
            if (resultImageUrl !== "")
                root.appendConsole("info", Language.text("结果图") + ": " + resultImageUrl)
            root.recordRunCompleted(true, root.lastRunStatus, verdict, "",
                                    result, resultImageUrl)
        }
        function onWindowScriptVariables(index, variables) {
            if (index === root.scriptEngineIndex)
                root.variableSnapshot = variables
        }
        function onWindowScriptValidated(index, result) {
            if (index !== root.scriptEngineIndex)
                return
            root.validationRunning = false
            if (result && result.ok === true) {
                root.clearErrorLocation()
                root.lastRunStatus = Language.text("检查通过")
                root.appendConsole("info", Language.text("语法检查通过"))
            } else {
                root.lastRunStatus = Language.text("检查失败")
                root.applyValidationError(result)
                root.appendConsole("error", result ? result.error : Language.text("检查失败"))
            }
        }
        function onWindowScriptBreakpoint(index, label) {
            if (index !== root.scriptEngineIndex)
                return
            root.activeBreakpointLabel = label
            root.lastRunStatus = Language.text("断点") + ": " + label
            const lineMatch = String(label).match(/line\s+(\d+)/i)
            if (lineMatch)
                root.jumpToLine(Number(lineMatch[1]))
            root.showConsole = true
        }
        function onWindowScriptDebugPaused(index, line, column, depth, reason, variables) {
            if (index !== root.scriptEngineIndex)
                return
            root.running = true
            root.debugRunning = true
            root.debugPaused = true
            root.debugPauseRequested = false
            root.debugLine = Number(line)
            root.debugColumn = Math.max(1, Number(column))
            root.debugDepth = Number(depth)
            root.debugReason = String(reason || "")
            root.variableSnapshot = variables || ({})
            root.variableDetailStatus = ""
            root.variableDetailError = false
            root.lastRunStatus = Language.text("已暂停") + " · L"
                                  + root.debugLine + ":" + root.debugColumn
            const reasonText = root.debugReasonText()
            root.appendConsole("info", root.lastRunStatus
                               + (reasonText !== "" ? " · " + reasonText : ""))
            root.jumpToLine(root.debugLine, root.debugColumn)
            root.showConsole = true
        }
        function onWindowScriptDebugResumed(index, mode) {
            if (index !== root.scriptEngineIndex)
                return
            root.debugPaused = false
            root.debugPauseRequested = false
            root.debugReason = ""
            root.lastRunStatus = Language.text("调试中")
            var modeText = ""
            if (mode === "stepInto")
                modeText = Language.text("单步进入")
            else if (mode === "stepOver")
                modeText = Language.text("单步") + " " + Language.text("跳过")
            else if (mode === "stepOut")
                modeText = Language.text("单步跳出")
            else
                modeText = Language.text("继续")
            root.appendConsole("info", Language.text("继续执行") + " · " + modeText)
        }
        function onWindowScriptDebugVariableEdited(index, name, ok, error, variables) {
            if (index !== root.scriptEngineIndex)
                return
            if (variables && Object.keys(variables).length > 0)
                root.variableSnapshot = variables
            root.variableDetailStatus = ok
                    ? Language.text("已应用")
                    : (String(error || "") || Language.text("执行失败"))
            root.variableDetailError = !ok
            root.appendConsole(ok ? "info" : "error",
                               String(name || "") + ": " + root.variableDetailStatus)
        }
    }

    Popup {
        id: runHistoryPopup
        objectName: "scriptRunHistoryPopup"
        modal: false
        padding: 0
        width: Math.min(600, Math.max(280, root.width - 24))
        height: Math.min(440, Math.max(260, root.height - 80))
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        focus: true

        // 统一浮层过渡：淡入 + 上浮 + 轻微放大
        FluentPopupTransition {
            id: popupTransition
            target: runHistoryPopup
            riseDistance: 8
        }
        enter: popupTransition.enterTransition
        exit: popupTransition.exitTransition

        readonly property var entries: root.runHistoryEntries()
        readonly property var summary: root.runHistorySummary()

        x: Math.max(8, Math.min(root.width - runHistoryPopup.width - 8,
               runHistoryButton.mapToItem(root, runHistoryButton.width, 0).x
               - runHistoryPopup.width))
        y: Math.max(8, Math.min(root.height - runHistoryPopup.height - 8,
                    runHistoryButton.mapToItem(root, 0,
                                               runHistoryButton.height).y + 6))

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }
        // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
        FluentElevation {
            level: "overlay"
            target: runHistoryPopup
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
                    Layout.alignment: Qt.AlignVCenter
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("运行记录")
                    color: Theme.textPrimary
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                Label {
                    text: runHistoryPopup.entries.length + " / " + root.runHistoryMax
                    color: Theme.textMuted
                    font.pixelSize: Theme.fontCaption
                    font.family: Theme.fontFamilyMono
                }
                FluentButton {
                    objectName: "scriptRunHistoryCloseButton"
                    compact: true
                    kind: "subtle"
                    iconName: "close"
                    onClicked: runHistoryPopup.close()
                    ToolTip.visible: hovered
                    ToolTip.text: Language.text("关闭")
                    ToolTip.delay: 450
                }
            }

            Label {
                Layout.fillWidth: true
                text: root.runHistorySummaryText()
                color: Theme.textSecondary
                font.pixelSize: Theme.fontBody
                wrapMode: Text.WordWrap
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Theme.border
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.surface
                border.width: 1
                border.color: Theme.border
                clip: true

                ListView {
                    id: runHistoryList
                    anchors.fill: parent
                    anchors.margins: 6
                    clip: true
                    spacing: 6
                    boundsBehavior: Flickable.StopAtBounds
                    model: runHistoryPopup.entries
                    ScrollBar.vertical: FluentScrollBar { }

                    delegate: Rectangle {
                        id: runHistoryRow
                        required property int index
                        required property var modelData
                        readonly property string detailText: modelData.errorSummary !== ""
                                                             ? modelData.errorSummary
                                                             : (modelData.resultSummary !== ""
                                                                ? modelData.resultSummary
                                                                : (modelData.resultImageUrl !== ""
                                                                   ? Language.text("结果图") + ": "
                                                                     + modelData.resultImageUrl
                                                                   : "—"))
                        readonly property string profileText: root.profileSummary(modelData.profile, 3)
                        readonly property string accessibleDetailText: detailText
                                + (profileText !== ""
                                   ? " · " + Language.text("功能耗时") + ": " + profileText : "")

                        width: ListView.view.width
                        height: profileText !== "" ? 90 : 70
                        radius: Theme.controlRadius
                        color: rowMouse.containsMouse ? Theme.hover
                               : modelData.ok ? Theme.surface : Theme.dangerSoft
                        border.width: activeFocus ? 2 : 1
                        border.color: activeFocus ? Theme.focusRingOuter
                                      : modelData.ok ? Theme.border : Theme.danger
                        activeFocusOnTab: true
                        Accessible.role: Accessible.Button
                        Accessible.name: modelData.timeLabel + " · " + modelData.elapsedMs
                                         + " ms · " + modelData.status
                        Accessible.description: accessibleDetailText
                        Accessible.onPressAction: runHistoryRow.activate()
                        Keys.onReturnPressed: runHistoryRow.activate()
                        Keys.onEnterPressed: runHistoryRow.activate()
                        Keys.onSpacePressed: runHistoryRow.activate()

                        function activate() {
                            root.selectRunHistory(runHistoryRow.index)
                            runHistoryPopup.close()
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 10

                            Rectangle {
                                Layout.preferredWidth: 8
                                Layout.preferredHeight: 8
                                radius: 4
                                color: runHistoryRow.modelData.ok ? Theme.success : Theme.danger
                                Accessible.ignored: true
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 3

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Label {
                                        text: runHistoryRow.modelData.timeLabel
                                        color: Theme.textPrimary
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.DemiBold
                                        font.family: Theme.fontFamilyMono
                                    }
                                    Label {
                                        text: runHistoryRow.modelData.elapsedMs + " ms"
                                        color: Theme.textMuted
                                        font.pixelSize: Theme.fontCaption
                                        font.family: Theme.fontFamilyMono
                                    }
                                    Item { Layout.fillWidth: true }
                                    Label {
                                        visible: runHistoryRow.modelData.verdict !== ""
                                        text: runHistoryRow.modelData.verdict
                                        color: runHistoryRow.modelData.verdict.toUpperCase() === "OK"
                                               ? Theme.success
                                               : runHistoryRow.modelData.verdict.toUpperCase() === "NG"
                                                 ? Theme.danger : Theme.textSecondary
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.DemiBold
                                    }
                                    Label {
                                        text: runHistoryRow.modelData.ok
                                              ? Language.text("完成")
                                              : Language.text("执行失败")
                                        color: runHistoryRow.modelData.ok ? Theme.success : Theme.danger
                                        font.pixelSize: Theme.fontCaption
                                    }
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: runHistoryRow.detailText
                                    color: runHistoryRow.modelData.ok ? Theme.textSecondary : Theme.danger
                                    font.pixelSize: Theme.fontBody
                                    elide: Text.ElideRight
                                }

                                Label {
                                    objectName: "scriptRunHistoryProfile_" + runHistoryRow.index
                                    Layout.fillWidth: true
                                    visible: runHistoryRow.profileText !== ""
                                    text: Language.text("功能耗时") + ": " + runHistoryRow.profileText
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                runHistoryRow.forceActiveFocus()
                                runHistoryRow.activate()
                            }
                        }
                    }
                }

                Label {
                    anchors.centerIn: parent
                    visible: runHistoryPopup.entries.length === 0
                    text: Language.text("暂无运行记录")
                    color: Theme.textMuted
                    font.pixelSize: Theme.fontCaption
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Label {
                    Layout.fillWidth: true
                    visible: runHistoryPopup.entries.length > 0
                    text: Language.text("成功") + " " + runHistoryPopup.summary.okCount
                          + " · " + Language.text("执行失败") + " " + runHistoryPopup.summary.errorCount
                    color: Theme.textMuted
                    font.pixelSize: Theme.fontCaption
                }
                FluentButton {
                    objectName: "scriptRunHistoryClearButton"
                    compact: true
                    kind: "subtle"
                    iconName: "clear"
                    label: Language.text("清空记录")
                    available: runHistoryPopup.entries.length > 0
                    onClicked: root.clearRunHistory()
                }
            }
        }
    }

    Popup {
        id: scriptHistoryPopup
        objectName: "scriptHistoryPopup"
        modal: true
        padding: 0
        width: Math.min(520, Math.max(300,
                   (Overlay.overlay ? Overlay.overlay.width : 1280) - 40))
        height: Math.min(480, Math.max(260,
                    (Overlay.overlay ? Overlay.overlay.height : 800) - 56))
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

        readonly property var entries: {
            root.historyRevision
            return root.scriptHistoryEntries()
        }

        FluentPopupTransition {
            id: historyPopupTransition
            target: scriptHistoryPopup
            riseDistance: 14
        }
        enter: historyPopupTransition.enterTransition
        exit: historyPopupTransition.exitTransition

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }
        FluentElevation {
            level: "overlay"
            target: scriptHistoryPopup
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "history"
                    size: 36
                    Layout.alignment: Qt.AlignVCenter
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("脚本历史")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Label {
                        Layout.fillWidth: true
                        text: root.currentDisplayName + " · " + Language.text("最多保留")
                              + " " + root.historyKeepCount + " " + Language.text("份")
                        color: Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideMiddle
                    }
                }
                FluentButton {
                    compact: true
                    kind: "subtle"
                    iconName: "close"
                    onClicked: scriptHistoryPopup.close()
                    ToolTip.visible: hovered
                    ToolTip.text: Language.text("关闭")
                    ToolTip.delay: 450
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Theme.border
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.surface
                border.width: 1
                border.color: Theme.border
                clip: true

                ListView {
                    id: scriptHistoryList
                    anchors.fill: parent
                    anchors.margins: 6
                    clip: true
                    spacing: 4
                    boundsBehavior: Flickable.StopAtBounds
                    model: scriptHistoryPopup.entries
                    ScrollBar.vertical: FluentScrollBar { }

                    delegate: FluentListItem {
                        required property var modelData
                        width: ListView.view.width
                        title: modelData.label
                        subtitle: modelData.displayName
                        trailingIconName: "chevronUp"
                        trailingIconRotation: 90
                        tooltipText: Language.text("载入历史版本")
                        onActivated: {
                            scriptHistoryPopup.close()
                            root.requestLoadHistory(modelData.path)
                        }
                    }
                }

                FluentEmptyState {
                    anchors.centerIn: parent
                    visible: scriptHistoryPopup.entries.length === 0
                    iconName: "history"
                    title: Language.text("暂无历史版本")
                    description: Language.text("保存脚本时自动保留最近的版本")
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: scriptHistoryPopup.entries.length + " / " + root.historyKeepCount
                    color: Theme.textMuted
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontCaption
                }
                FluentButton {
                    compact: true
                    kind: "subtle"
                    iconName: "clear"
                    label: Language.text("清除历史")
                    available: scriptHistoryPopup.entries.length > 0
                    onClicked: root.clearScriptHistory()
                }
            }
        }
    }

    Drawer {
        id: variableDrawer
        objectName: "scriptVariableDrawer"
        edge: Qt.RightEdge
        width: Math.min(340, root.width * 0.38)
        height: root.height
        modal: false
        interactive: true
        padding: 0

        background: Rectangle {
            color: Theme.surfaceRaised
            border.width: 1
            border.color: Theme.borderStrong
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                FluentIconBadge {
                    iconName: "variables"
                    size: 36
                    Layout.alignment: Qt.AlignVCenter
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("变量检查")
                    color: Theme.textPrimary
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                FluentButton {
                    compact: true
                    kind: "subtle"
                    iconName: "close"
                    onClicked: variableDrawer.close()
                }
            }
            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }
            Flickable {
                id: variableFlick
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: width
                contentHeight: variableColumn.height
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: FluentScrollBar { }
                Column {
                    id: variableColumn
                    width: Math.max(0, variableFlick.width - 8)
                    spacing: 6
                    Repeater {
                        model: Object.keys(root.variableSnapshot || ({}))
                        Rectangle {
                            id: variableRow
                            required property string modelData
                            width: variableColumn.width
                            height: 52
                            radius: Theme.controlRadius
                            color: variableRowMouse.containsMouse ? Theme.hover : Theme.surface
                            border.width: variableRow.activeFocus ? 2 : 1
                            border.color: variableRow.activeFocus ? Theme.focusRingOuter : Theme.border
                            activeFocusOnTab: true
                            Accessible.role: Accessible.Button
                            Accessible.name: variableRow.modelData
                            Accessible.description: Language.text("查看完整值")
                            Accessible.onPressAction: root.openVariableValue(variableRow.modelData)
                            Keys.onReturnPressed: root.openVariableValue(variableRow.modelData)
                            Keys.onEnterPressed: root.openVariableValue(variableRow.modelData)
                            Keys.onSpacePressed: root.openVariableValue(variableRow.modelData)
                            Column {
                                anchors.fill: parent
                                anchors.margins: 8
                                spacing: 2
                                Label {
                                    width: parent.width
                                    text: variableRow.modelData
                                    color: Theme.textSecondary
                                    font.pixelSize: Theme.fontCaption
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }
                                Label {
                                    width: parent.width
                                    text: root.variableValueText(variableRow.modelData)
                                    color: Theme.textMuted
                                    font.pixelSize: Theme.fontMicro
                                    font.family: Theme.fontFamilyMono
                                    elide: Text.ElideRight
                                }
                            }
                            MouseArea {
                                id: variableRowMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    variableRow.forceActiveFocus()
                                    root.openVariableValue(variableRow.modelData)
                                }
                                ToolTip.visible: containsMouse
                                ToolTip.delay: 450
                                ToolTip.text: Language.text("查看完整值")
                            }
                        }
                    }
                    Label {
                        width: variableColumn.width
                        visible: Object.keys(root.variableSnapshot || ({})).length === 0
                        text: Language.text("执行脚本后显示变量")
                        color: Theme.textMuted
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }

    Dialog {
        id: discardDialog
        objectName: "scriptDiscardDialog"
        modal: true
        padding: 0
        width: Math.min(430, (Overlay.overlay ? Overlay.overlay.width : 1280) - 32)
        height: 184
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.width: 1
        border.color: Theme.borderStrong
    }
        // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
        FluentElevation {
            level: "overlay"
            target: discardDialog
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 20
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                FluentIconBadge {
                    iconName: "warning"
                    tone: "warning"
                    size: 36
                    Layout.alignment: Qt.AlignVCenter
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("放弃未保存修改？")
                    color: Theme.textPrimary
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
            }
            Label {
                Layout.fillWidth: true
                Layout.fillHeight: true
                text: Language.text("当前脚本有尚未保存的修改。继续将丢弃这些修改。")
                color: Theme.textSecondary
                font.pixelSize: Theme.fontBodyLarge
                lineHeight: Theme.lineHeightBodyLarge
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WordWrap
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Item { Layout.fillWidth: true }
                FluentButton {
                    objectName: "scriptDiscardCancelButton"
                    compact: true
                    label: Language.text("取消")
                    onClicked: root.cancelDiscard()
                }
                FluentButton {
                    objectName: "scriptDiscardConfirmButton"
                    compact: true
                    kind: "danger"
                    label: Language.text("放弃修改")
                    onClicked: root.confirmDiscard()
                }
            }
        }

        onClosed: {
            if (root.pendingDiscardAction !== "") {
                root.pendingDiscardAction = ""
                root.pendingDiscardPath = ""
            }
        }
    }

    Dialog {
        id: variableValueDialog
        objectName: "scriptVariableValueDialog"
        modal: true
        padding: 0
        width: Math.min(640, (Overlay.overlay ? Overlay.overlay.width : 1280) - 40)
        height: Math.min(500, (Overlay.overlay ? Overlay.overlay.height : 800) - 40)
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.width: 1
        border.color: Theme.borderStrong
    }
        // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
        FluentElevation {
            level: "overlay"
            target: variableValueDialog
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                FluentIconBadge {
                    iconName: "variables"
                    size: 36
                    Layout.alignment: Qt.AlignVCenter
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("变量完整值")
                        color: Theme.textPrimary
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Label {
                        Layout.fillWidth: true
                        visible: root.selectedVariableName !== ""
                        text: root.selectedVariableName
                        color: Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontBody
                        elide: Text.ElideMiddle
                    }
                }
                FluentButton {
                    compact: true
                    kind: "subtle"
                    iconName: "close"
                    onClicked: variableValueDialog.close()
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Theme.border
            }

            Label {
                Layout.fillWidth: true
                visible: root.debugPaused
                text: Language.text("调试时编辑 JSON 值，继续执行后生效")
                color: Theme.textMuted
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.WordWrap
            }

            FluentTextArea {
                id: variableValueArea
                objectName: "scriptVariableValueArea"
                Layout.fillWidth: true
                Layout.fillHeight: true
                readOnly: !root.debugPaused
                accessibleLabel: Language.text("变量完整值")
                text: root.debugPaused
                      ? root.editableVariableValue(root.selectedVariableName)
                      : root.formattedVariableValue(root.selectedVariableName)
                color: Theme.textPrimary
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontBody
                wrapMode: TextEdit.Wrap
                selectByMouse: true
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Label {
                    Layout.fillWidth: true
                    text: root.variableDetailStatus
                    color: root.variableDetailError ? Theme.danger : Theme.success
                    font.pixelSize: Theme.fontCaption
                }
                FluentButton {
                    objectName: "scriptVariableApplyButton"
                    visible: root.debugPaused
                    compact: true
                    kind: "primary"
                    iconName: "check"
                    label: Language.text("应用")
                    onClicked: root.applyVariableEdit()
                }
                FluentButton {
                    objectName: "scriptVariableCopyButton"
                    compact: true
                    iconName: "copy"
                    label: Language.text("复制")
                    onClicked: root.copyVariableValue()
                }
                FluentButton {
                    compact: true
                    label: Language.text("关闭")
                    onClicked: variableValueDialog.close()
                }
            }
        }
    }

    ScriptHelpDialog {
        id: scriptHelpDialog
    }

    ScriptSnippetLibraryDialog {
        id: snippetLibraryDialog
        onInsertRequested: function(code) {
            root.insertCodeSnippet(code)
            Qt.callLater(function() { codeEdit.forceActiveFocus() })
        }
    }

    ScriptParameterDialog {
        id: parameterDialog
        objectName: "scriptParameterDialog"
        onAcceptedValues: function(values) { root.applyParameterAssist(values) }
    }

    ScriptParameterDialog {
        id: toolBenchDialog
        objectName: "visionToolBenchDialog"
        onAcceptedToolCode: function(code) { root.insertCodeSnippet(code) }
    }

    BatchImageDialog {
        id: batchImageDialog
        objectName: "batchImageDialog"
    }
}
