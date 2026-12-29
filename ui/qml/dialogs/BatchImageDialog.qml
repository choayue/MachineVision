pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.core
import com.lcy.language
import com.lcy.theme
import "../components"

Popup {
    id: root

    property var scriptManager: null
    property int engineIndex: -1
    property string sourceCode: ""
    property bool singleImageMode: false
    property string directory: FileConfig.tempDir()
    property var files: []
    property var results: []
    property bool running: false
    property bool stopRequested: false
    property int activeIndex: -1
    property int completedCount: 0
    property int okCount: 0
    property int ngCount: 0
    property int errorCount: 0
    property real currentStartedAt: 0
    property string statusText: ""
    property int revision: 0
    property bool offlineSessionMode: false
    property var offlineSessionStore: null
    property string offlineSessionId: ""
    property var inputIds: []
    property var expectedByInput: ({})
    property string sessionFeedback: ""

    readonly property int totalCount: files.length
    readonly property real progress: totalCount > 0
                                           ? Math.min(1, completedCount / totalCount) : 0

    signal runFinished(bool stopped, int completed, int okCount,
                       int ngCount, int errorCount)

    modal: true
    padding: 0
    closePolicy: running ? Popup.NoAutoClose : Popup.CloseOnEscape
    width: Math.min(1180, (Overlay.overlay ? Overlay.overlay.width : 1280) - 40)
    height: Math.min(760, (Overlay.overlay ? Overlay.overlay.height : 800) - 40)
    anchors.centerIn: Overlay.overlay
    focus: true

    // 统一浮层过渡：淡入 + 上浮 + 轻微放大
    FluentPopupTransition {
        id: popupTransition
        target: root
        riseDistance: 16
    }
    enter: popupTransition.enterTransition
    exit: popupTransition.exitTransition

    function urlToPath(url) {
        return decodeURIComponent(String(url).replace(/^file:\/\//, ""))
    }

    function isImage(path) {
        return /\.(png|jpe?g|bmp|tiff?)$/i.test(String(path))
    }

    function refreshFiles() {
        if (singleImageMode) {
            revision += 1
            return
        }
        if (offlineSessionMode) {
            revision += 1
            return
        }
        var found = []
        var names = FileConfig.listFiles(directory)
        names.sort()
        for (var i = 0; i < names.length; ++i) {
            if (isImage(names[i]))
                found.push(directory + "/" + names[i])
        }
        files = found
        statusText = Language.text("图片数") + " " + files.length
        revision += 1
    }

    function openFor(code, manager, index) {
        sourceCode = code || ""
        scriptManager = manager
        engineIndex = Number(index)
        offlineSessionMode = false
        offlineSessionStore = null
        offlineSessionId = ""
        inputIds = []
        expectedByInput = ({})
        sessionFeedback = ""
        singleImageMode = false
        results = []
        completedCount = 0
        okCount = 0
        ngCount = 0
        errorCount = 0
        activeIndex = -1
        running = false
        stopRequested = false
        refreshFiles()
        statusText = files.length > 0
                ? Language.text("准备执行") : Language.text("目录中没有图片")
        open()
    }

    function openSingle(code, manager, index, imagePath) {
        sourceCode = code || ""
        scriptManager = manager
        engineIndex = Number(index)
        offlineSessionMode = false
        offlineSessionStore = null
        offlineSessionId = ""
        inputIds = []
        expectedByInput = ({})
        sessionFeedback = ""
        singleImageMode = true
        results = []
        completedCount = 0
        okCount = 0
        ngCount = 0
        errorCount = 0
        activeIndex = -1
        running = false
        stopRequested = false

        const target = String(imagePath || "").trim().replace(/\\/g, "/")
        if (target === "" || !isImage(target)) {
            files = []
            statusText = target === ""
                    ? Language.text("请先选择图像")
                    : Language.text("仅支持 PNG / JPG / BMP / TIFF 图像")
        } else {
            const slash = target.lastIndexOf("/")
            directory = slash > 0 ? target.substring(0, slash) : FileConfig.tempDir()
            files = [target]
            statusText = Language.text("准备执行单张图像")
        }
        revision += 1
        open()
    }

    function openForSession(code, manager, index, sessionId, sessionStore,
                            inputs, expectedMap) {
        sourceCode = code || ""
        scriptManager = manager
        engineIndex = Number(index)
        offlineSessionMode = true
        offlineSessionStore = sessionStore || null
        offlineSessionId = String(sessionId || "")
        expectedByInput = expectedMap || ({})
        sessionFeedback = ""

        var paths = []
        var ids = []
        const items = inputs || []
        for (var i = 0; i < items.length; ++i) {
            const item = items[i] || {}
            const path = String(item.path || item.rerunPath || item.originalPath || "")
            if (path === "")
                continue
            paths.push(path)
            ids.push(String(item.id || ("input-" + (i + 1))))
        }
        files = paths
        inputIds = ids
        singleImageMode = files.length === 1
        results = []
        completedCount = 0
        okCount = 0
        ngCount = 0
        errorCount = 0
        activeIndex = -1
        running = false
        stopRequested = false
        if (files.length > 0) {
            const first = String(files[0]).replace(/\\/g, "/")
            const slash = first.lastIndexOf("/")
            directory = slash > 0 ? first.substring(0, slash) : directory
        }
        statusText = files.length > 0
                ? Language.text("固定输入") + " " + files.length + " · "
                  + Language.text("准备执行")
                : Language.text("离线验收会话没有可执行图像")
        revision += 1
        open()
    }

    function wrapperCode() {
        return "var inputImage = loadImage(inputImagePath)\n"
                + (offlineSessionMode ? "" : "clearInspectionItems()\n")
                + sourceCode
    }

    function appendResult(ok, result, error, scriptVerdict, scriptImagePath) {
        var verdict = String(scriptVerdict || "")
        var imagePath = String(scriptImagePath || "")
        var executionOk = ok === true
        if (verdict === "")
            verdict = executionOk ? "OK" : "ERROR"
        if (executionOk && verdict.toUpperCase() === "NG")
            ngCount += 1
        else if (executionOk)
            okCount += 1
        else
            errorCount += 1

        var outputText = ""
        if (result !== undefined && result !== null) {
            try {
                outputText = typeof result === "object"
                        ? JSON.stringify(result) : String(result)
            } catch (jsonError) {
                outputText = ""
            }
        }
        const elapsedMs = Math.max(0, Date.now() - currentStartedAt)
        var inputId = ""
        var recorded = false
        var matchesExpected = true
        if (offlineSessionMode && activeIndex >= 0
                && activeIndex < inputIds.length) {
            inputId = String(inputIds[activeIndex] || "")
            if (offlineSessionStore && offlineSessionId !== "" && inputId !== "") {
                const hasExpected = Object.prototype.hasOwnProperty.call(
                            expectedByInput || {}, inputId)
                const recordOk = executionOk
                        && (hasExpected || verdict.toUpperCase() !== "NG")
                const resolvedImagePath = imagePath !== ""
                        ? (imagePath.startsWith("file:")
                           ? urlToPath(imagePath) : imagePath)
                        : ""
                const record = offlineSessionStore.recordResult(
                            offlineSessionId, inputId, verdict, recordOk,
                            error || "", elapsedMs, resolvedImagePath, {
                                scriptResult: result,
                                output: outputText,
                                verdict: verdict,
                                executionOk: executionOk
                            }) || ({})
                recorded = record.ok === true
                matchesExpected = record.matchesExpected !== false
                if (!recorded) {
                    sessionFeedback = String(record.error
                                             || offlineSessionStore.lastError || "")
                                           || Language.text("写入离线会话结果失败")
                    statusText = sessionFeedback
                } else if (String(record.archiveError || "") !== "") {
                    sessionFeedback = String(record.archiveError)
                }
            }
        }
        var rows = results.slice()
        rows.push({
            fileName: files[activeIndex].split("/").pop(),
            filePath: files[activeIndex],
            inputId: inputId,
            ok: executionOk,
            verdict: verdict,
            error: error || (executionOk ? "" : Language.text("执行失败")),
            output: outputText,
            imagePath: imagePath,
            elapsedMs: elapsedMs,
            sessionRecorded: recorded,
            matchesExpected: matchesExpected
        })
        results = rows
        completedCount += 1
        revision += 1
    }

    function finish(stoppedOverride, failureText) {
        var stopped = stoppedOverride === undefined ? stopRequested
                                                    : stoppedOverride === true
        running = false
        stopRequested = false
        activeIndex = -1
        statusText = failureText !== undefined && String(failureText) !== ""
                ? String(failureText) + " · OK " + okCount
                  + " · NG " + ngCount + " · "
                  + Language.text("错误") + " " + errorCount
                : (stopped ? Language.text("已停止") : Language.text("执行完成"))
                  + " · OK " + okCount + " · NG " + ngCount + " · "
                  + Language.text("错误") + " " + errorCount
        revision += 1
        runFinished(stopped, completedCount, okCount, ngCount, errorCount)
    }

    function runNext() {
        if (!running)
            return
        if (stopRequested) {
            finish()
            return
        }
        if (activeIndex >= files.length) {
            finish()
            return
        }
        if (!scriptManager || engineIndex < 0) {
            running = false
            statusText = Language.text("脚本引擎不可用")
            runFinished(false, completedCount, okCount, ngCount, errorCount)
            return
        }
        statusText = (activeIndex + 1) + " / " + files.length + " · "
                + files[activeIndex].split("/").pop()
        currentStartedAt = Date.now()
        var context = {
            inputImagePath: files[activeIndex],
            inputImageName: files[activeIndex].split("/").pop(),
            batchIndex: activeIndex,
            batchCount: files.length
        }
        if (!scriptManager.runWindowScriptWithContext(engineIndex,
                                                       wrapperCode(), context)) {
            appendResult(false, ({}), Language.text("脚本启动失败"), "ERROR", "")
            finish(false, Language.text("脚本启动失败"))
        }
    }

    function startBatch() {
        if (running)
            return
        if (files.length === 0 && !singleImageMode)
            refreshFiles()
        if (files.length === 0) {
            statusText = singleImageMode
                    ? Language.text("没有可复测的图像")
                    : Language.text("目录中没有图片")
            return
        }
        results = []
        completedCount = 0
        okCount = 0
        ngCount = 0
        errorCount = 0
        activeIndex = 0
        stopRequested = false
        running = true
        revision += 1
        runNext()
    }

    function stopBatch() {
        if (!running)
            return
        stopRequested = true
        statusText = Language.text("正在停止…")
        if (scriptManager && engineIndex >= 0)
            scriptManager.stopWindowScript(engineIndex)
    }

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.width: 1
        border.color: Theme.borderStrong
    }
    // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
    FluentElevation {
        level: "overlay"
        target: root
    }

    Connections {
        target: root.scriptManager
        function onWindowScriptFinished(index, ok, result, error, verdict, imagePath) {
            if (!root.running || index !== root.engineIndex)
                return
            root.appendResult(ok, result, error, verdict, imagePath)
            if (root.stopRequested) {
                root.finish()
                return
            }
            root.activeIndex += 1
            Qt.callLater(root.runNext)
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            FluentIconBadge {
                iconName: root.singleImageMode ? "scripts" : "camera"
                size: 34
                iconSize: 17
            }
            Label {
                Layout.fillWidth: true
                text: root.offlineSessionMode
                      ? Language.text("离线验收执行")
                      : root.singleImageMode
                        ? Language.text("离线脚本复测")
                        : Language.text("离线图片批量执行")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
            }
            Label {
                text: root.offlineSessionMode
                      ? Language.text("验收会话") + " · 强制离线"
                        + (root.inputIds.length > 0
                           ? " · " + Language.text("固定输入") + " "
                             + root.inputIds.length : "")
                      : root.singleImageMode
                        ? Language.text("单张图像") + " · inputImage / inputImagePath"
                        : Language.text("输入变量") + ": inputImage / inputImagePath"
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "close"
                label: Language.text("关闭")
                available: !root.running
                onClicked: root.close()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            FluentTextField {
                Layout.fillWidth: true
                Layout.minimumWidth: 180
                Layout.preferredWidth: Theme.fieldMaxWidth
                Layout.maximumWidth: Theme.fieldMaxWidth
                compact: true
                text: root.directory
                readOnly: root.singleImageMode || root.offlineSessionMode
                onEditingFinished: {
                    if (root.singleImageMode || root.offlineSessionMode)
                        return
                    root.directory = text.trim()
                    root.refreshFiles()
                }
            }
            Item { Layout.fillWidth: true }
            FluentButton {
                compact: true
                iconName: "folder"
                label: Language.text("选择目录")
                available: !root.running && !root.singleImageMode
                           && !root.offlineSessionMode
                onClicked: folderDialog.open()
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "refresh"
                label: Language.text("扫描")
                available: !root.running && !root.singleImageMode
                           && !root.offlineSessionMode
                onClicked: root.refreshFiles()
            }
            FluentButton {
                compact: true
                kind: "primary"
                iconName: "run"
                label: Language.text("开始")
                available: !root.running && root.totalCount > 0
                onClicked: root.startBatch()
            }
            FluentButton {
                compact: true
                kind: "danger"
                iconName: "stop"
                label: Language.text("停止")
                available: root.running
                onClicked: root.stopBatch()
            }
        }

        Label {
            objectName: "batchSingleImageHint"
            Layout.fillWidth: true
            visible: root.singleImageMode || root.offlineSessionMode
            text: root.offlineSessionMode
                  ? Language.text("结果会逐项写入离线验收会话；设备、运动、连接与生产写入均由隔离策略阻止。")
                  : Language.text("单图复测只执行当前历史图像，结果不会写回配方或运行看板。")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            wrapMode: Text.WordWrap
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            Label {
                text: root.statusText
                color: root.errorCount > 0 && !root.running ? Theme.danger : Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
            }
            Item { Layout.fillWidth: true }
            Label {
                text: "OK " + root.okCount + " · NG " + root.ngCount
                      + " · " + Language.text("错误") + " " + root.errorCount
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
            }
        }

        Label {
            Layout.fillWidth: true
            visible: root.sessionFeedback !== ""
            text: root.sessionFeedback
            color: Theme.warning
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            wrapMode: Text.WordWrap
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 6
            radius: 3
            color: Theme.surfaceMuted
            Rectangle {
                width: parent.width * root.progress
                height: parent.height
                radius: parent.radius
                color: root.errorCount > 0 ? Theme.warning : Theme.accent
                Behavior on width { NumberAnimation { duration: Theme.motionFast } }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.cardRadius
            color: Theme.panel
            border.width: 1
            border.color: Theme.border
            clip: true

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 0

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36
                    spacing: 8
                    Label {
                        Layout.preferredWidth: 250
                        text: Language.text("文件")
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
                        Layout.preferredWidth: 70
                        text: Language.text("耗时")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("错误 / 输出")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                    }
                    Item { Layout.preferredWidth: 76 }
                }
                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

                Flickable {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: root.results.length > 0
                    clip: true
                    contentWidth: width
                    contentHeight: resultColumn.height
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: FluentScrollBar { }

                    Column {
                        id: resultColumn
                        width: Math.max(0, parent.width - 10)
                        Repeater {
                            model: root.results
                            Rectangle {
                                id: resultRow
                                required property var modelData
                                width: resultColumn.width
                                height: 42
                                color: resultRow.modelData.ok ? (resultRow.modelData.verdict === "NG"
                                                                 ? Theme.warningSoft : Theme.tableRow)
                                                              : Theme.dangerSoft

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
                                        Layout.preferredWidth: 250
                                        text: resultRow.modelData.fileName
                                        color: Theme.textSecondary
                                        font.pixelSize: Theme.fontCaption
                                        font.family: Theme.fontFamilyMono
                                        elide: Text.ElideRight
                                    }
                                    Label {
                                        Layout.preferredWidth: 70
                                        text: resultRow.modelData.verdict
                                        color: resultRow.modelData.ok
                                               ? (resultRow.modelData.verdict === "NG" ? Theme.warning : Theme.success)
                                               : Theme.danger
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.DemiBold
                                    }
                                    Label {
                                        Layout.preferredWidth: 70
                                        text: resultRow.modelData.elapsedMs + " ms"
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        text: resultRow.modelData.error !== ""
                                              ? resultRow.modelData.error : resultRow.modelData.output
                                        color: resultRow.modelData.error !== "" ? Theme.danger : Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        elide: Text.ElideRight
                                    }
                                    FluentButton {
                                        Layout.preferredWidth: 70
                                        compact: true
                                        kind: "subtle"
                                        iconName: "camera"
                                        label: Language.text("图像")
                                        available: resultRow.modelData.imagePath !== ""
                                        onClicked: FileConfig.revealPath(resultRow.modelData.imagePath)
                                    }
                                }
                            }
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: root.results.length === 0

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: 10

                        FluentIconBadge {
                            Layout.alignment: Qt.AlignHCenter
                            iconName: root.singleImageMode ? "scripts" : "camera"
                            tone: "neutral"
                            size: 38
                            iconSize: 19
                        }
                        Label {
                            Layout.maximumWidth: 360
                            text: root.singleImageMode
                                  ? Language.text("确认脚本后点击“开始”执行单张历史图像")
                                  : Language.text("选择图片目录后开始批量执行")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                        }
                    }
                }
            }
        }
    }

    FolderDialog {
        id: folderDialog
        title: Language.text("选择图片目录")
        onAccepted: {
            root.directory = root.urlToPath(selectedFolder)
            root.refreshFiles()
        }
    }
}
