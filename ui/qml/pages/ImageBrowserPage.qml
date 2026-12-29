import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.language
import com.lcy.theme
import com.lcy.core
import "../components"
import "../dialogs"
pragma ComponentBehavior: Bound

Item {
    id: root

    property string directory: ""
    property var images: []
    property string imagePath: ""
    property real zoom: 1.0
    property var scriptFiles: []
    property string selectedScriptFile: ""
    property string retestMessage: ""
    property var scriptManager: null
    property var cameraManager: null
    property var offlineSessionStore: null
    property var captureConfiguration: null
    property var applyArchivedConfiguration: null
    property string recipeId: ""
    property string recipeName: ""
    property string configurationVersion: ""
    property var offlineGuardReport: ({
        enabled: true,
        blockedCount: 0,
        permittedCount: 0,
        latestReason: ""
    })
    property string returnToSessionId: ""
    // 离线复测使用独立脚本引擎，不占用运行看板的图像窗口槽位。
    property int replayEngineIndex: -1
    property int scriptReplayEngineIndex: -1
    readonly property int currentImageIndex: images.indexOf(fileName(imagePath))
    readonly property bool offlineGuardEnabled: offlineGuardReport.enabled !== false
    readonly property string offlineGuardSummary:
        offlineGuardEnabled
        ? Language.text("强制离线") + " · "
          + Language.text("阻止") + " " + String(offlineGuardReport.blockedCount || 0)
          + " · " + Language.text("允许") + " "
          + String(offlineGuardReport.permittedCount || 0)
        : Language.text("离线隔离未启用")
    readonly property string offlineGuardDetail:
        String(offlineGuardReport.latestReason || "")

    onVisibleChanged: {
        if (visible) {
            if (directory === "")
                openDefault()
            else
                refresh()
        } else {
            toolBenchDialog.close()
            offlineSessionDialog.close()
            scriptReplayDialog.close()
            releaseAllReplayEngines()
        }
    }

    function urlToPath(url) {
        return decodeURIComponent(String(url).replace(/^file:\/\//, ""))
    }

    function imageSource(path) {
        if (path === "")
            return ""
        return "file://" + encodeURI(path.startsWith("/") ? path : "/" + path)
    }

    function refresh() {
        var result = []
        if (directory !== "") {
            var files = FileConfig.listFiles(directory)
            for (var i = 0; i < files.length; ++i) {
                if (/\.(png|jpe?g|bmp|tiff?)$/i.test(files[i]))
                    result.push(files[i])
            }
        }
        images = result
        if (imagePath === "" && result.length > 0)
            imagePath = directory + "/" + result[0]
        refreshScriptFiles()
    }

    function refreshScriptFiles() {
        const directoryPath = FileConfig.scriptDir()
        var names = FileConfig.listFiles(directoryPath).filter(function(name) {
            return /\.js$/i.test(name) && name.toLowerCase() !== "global.js"
        })
        names.sort(function(a, b) {
            const aAlgo = /^algo\d+/i.test(a)
            const bAlgo = /^algo\d+/i.test(b)
            if (aAlgo !== bAlgo)
                return aAlgo ? -1 : 1
            return a.localeCompare(b)
        })
        scriptFiles = names
        if (selectedScriptFile === "" || names.indexOf(selectedScriptFile) < 0)
            selectedScriptFile = names.length > 0 ? names[0] : ""
        retestMessage = ""
    }

    function scriptPath(fileName) {
        return FileConfig.scriptDir() + "/" + String(fileName || "")
    }

    function scriptDisplayName(value) {
        return String(value || "").replace(/(?:\.js)+$/i, "")
    }

    function selectScriptFile(index) {
        if (index < 0 || index >= scriptFiles.length)
            return
        selectedScriptFile = String(scriptFiles[index])
        retestMessage = ""
    }

    function openDefault() {
        var folder = FileConfig.tempDir()
        if (cameraManager) {
            var names = cameraManager.cameraNames() || []
            for (var i = 0; i < names.length; ++i) {
                var info = cameraManager.cameraInfo(names[i]) || {}
                var path = String(info.imagePath || "")
                if (path !== "") {
                    var slash = path.lastIndexOf("/")
                    if (slash > 0)
                        folder = path.substring(0, slash)
                    break
                }
            }
        }
        openWith(folder)
    }

    function openWith(folder) {
        directory = folder || FileConfig.tempDir()
        imagePath = ""
        zoom = 1.0
        refresh()
    }

    function openFile(path) {
        var target = String(path || "")
        if (target === "") {
            openWith(FileConfig.tempDir())
            return
        }
        var normalized = target.replace(/\\/g, "/")
        var slash = normalized.lastIndexOf("/")
        directory = slash > 0 ? normalized.substring(0, slash) : FileConfig.tempDir()
        imagePath = target
        zoom = 1.0
        refresh()
    }

    function fileName(path) {
        var parts = String(path).split("/")
        return parts.length > 0 ? parts[parts.length - 1] : path
    }

    function stepImage(delta) {
        if (images.length === 0)
            return
        const current = images.indexOf(fileName(imagePath))
        const next = Math.max(0, Math.min(images.length - 1,
                                           (current < 0 ? 0 : current) + delta))
        if (next === current)
            return
        imagePath = directory + "/" + images[next]
        zoom = 1.0
    }

    function fitImage() {
        if (imagePreview.status !== Image.Ready
                || imageFlick.width <= 0 || imageFlick.height <= 0)
            return false
        const sourceWidth = Number(imagePreview.sourceSize.width)
        const sourceHeight = Number(imagePreview.sourceSize.height)
        if (sourceWidth <= 0 || sourceHeight <= 0)
            return false
        const fitZoom = Math.min(imageFlick.width / sourceWidth,
                                 imageFlick.height / sourceHeight)
        root.zoom = Math.max(0.1, Math.min(8.0, fitZoom))
        imageFlick.contentX = 0
        imageFlick.contentY = 0
        return true
    }

    function ensureReplayEngine() {
        if (!scriptManager)
            return false
        if (replayEngineIndex >= 0 && replayEngineIndex < scriptManager.count)
            return true
        if (typeof scriptManager.createOfflineEngine === "function")
            scriptManager.createOfflineEngine()
        else
            scriptManager.createEngine()
        replayEngineIndex = scriptManager.count - 1
        return replayEngineIndex >= 0
    }

    function ensureScriptReplayEngine() {
        if (!scriptManager)
            return false
        if (scriptReplayEngineIndex >= 0 && scriptReplayEngineIndex < scriptManager.count)
            return true
        if (typeof scriptManager.createOfflineEngine === "function")
            scriptManager.createOfflineEngine()
        else
            scriptManager.createEngine()
        scriptReplayEngineIndex = scriptManager.count - 1
        return scriptReplayEngineIndex >= 0
    }

    function clearOfflineGuardReport(index) {
        if (!scriptManager || index < 0 || typeof scriptManager.engineAt !== "function")
            return
        const engine = scriptManager.engineAt(index)
        if (engine && typeof engine.clearOfflineGuardReport === "function")
            engine.clearOfflineGuardReport()
        refreshOfflineGuardReport()
    }

    function refreshOfflineGuardReport() {
        var best = ({
            enabled: true,
            blockedCount: 0,
            permittedCount: 0,
            latestReason: ""
        })
        if (scriptManager && typeof scriptManager.engineAt === "function") {
            const candidates = [replayEngineIndex, scriptReplayEngineIndex]
            for (var i = 0; i < candidates.length; ++i) {
                const index = candidates[i]
                if (index < 0 || index >= scriptManager.count)
                    continue
                const engine = scriptManager.engineAt(index)
                if (!engine || typeof engine.offlineGuardReport !== "function")
                    continue
                const report = engine.offlineGuardReport() || ({})
                const score = Number(report.blockedCount || 0)
                        + Number(report.permittedCount || 0)
                const bestScore = Number(best.blockedCount || 0)
                        + Number(best.permittedCount || 0)
                if (score >= bestScore)
                    best = report
            }
        }
        offlineGuardReport = best
    }

    function releaseAllReplayEngines() {
        if (!scriptManager || (replayEngineIndex < 0 && scriptReplayEngineIndex < 0)) {
            replayReleaseTimer.stop()
            return
        }
        if (toolBenchDialog.toolRunning || scriptReplayDialog.running) {
            replayReleaseTimer.restart()
            return
        }
        replayReleaseTimer.stop()
        // 临时引擎按创建逆序回收，避免删除前一个索引后令后一个索引失效。
        if (scriptReplayEngineIndex >= 0 && scriptReplayEngineIndex < scriptManager.count)
            scriptManager.removeEngineAt(scriptReplayEngineIndex)
        scriptReplayEngineIndex = -1
        if (replayEngineIndex >= 0 && replayEngineIndex < scriptManager.count)
            scriptManager.removeEngineAt(replayEngineIndex)
        replayEngineIndex = -1
        refreshOfflineGuardReport()
    }

    function openToolRetest() {
        if (imagePath === "" || !ensureReplayEngine())
            return
        clearOfflineGuardReport(replayEngineIndex)
        toolBenchDialog.openTool("grayStats", imagePath, scriptManager,
                                 replayEngineIndex, cameraManager, "")
    }

    function openScriptRetest() {
        retestMessage = ""
        if (imagePath === "") {
            retestMessage = Language.text("请先选择图像")
            return false
        }
        if (selectedScriptFile === "") {
            retestMessage = Language.text("暂无已保存窗口脚本")
            return false
        }
        if (!scriptManager) {
            retestMessage = Language.text("脚本管理器不可用")
            return false
        }
        const code = FileConfig.readFile(scriptPath(selectedScriptFile))
        if (String(code || "").trim() === "") {
            retestMessage = Language.text("脚本文件为空或无法读取")
            return false
        }
        if (!ensureScriptReplayEngine()) {
            retestMessage = Language.text("无法创建复测引擎")
            return false
        }
        clearOfflineGuardReport(scriptReplayEngineIndex)
        scriptReplayDialog.openSingle(code, scriptManager,
                                      scriptReplayEngineIndex, imagePath)
        return true
    }

    function openOfflineSessions(selectedId) {
        retestMessage = ""
        if (!offlineSessionStore) {
            retestMessage = Language.text("离线验收会话存储不可用")
            return false
        }
        returnToSessionId = ""
        offlineSessionDialog.openDialog(String(selectedId || ""))
        return true
    }

    function runOfflineSession(sessionId, inputs, expectedByInput, scriptFile,
                               scriptCode, sessionVersion) {
        retestMessage = ""
        if (!offlineSessionStore) {
            retestMessage = Language.text("离线验收会话存储不可用")
            return false
        }
        if (String(sessionId || "") === "" || String(scriptCode || "").trim() === "") {
            retestMessage = Language.text("验收会话或归档脚本不可用")
            return false
        }
        if (!ensureScriptReplayEngine()) {
            retestMessage = Language.text("无法创建离线复测引擎")
            return false
        }
        clearOfflineGuardReport(scriptReplayEngineIndex)
        returnToSessionId = String(sessionId || "")
        scriptReplayDialog.openForSession(
                    scriptCode, scriptManager, scriptReplayEngineIndex,
                    String(sessionId || ""), offlineSessionStore,
                    inputs || [], expectedByInput || ({}))
        return true
    }

    Timer {
        id: replayReleaseTimer
        interval: 250
        repeat: true
        running: false
        onTriggered: root.releaseAllReplayEngines()
    }

    NumberAnimation {
        id: imageFade
        target: imagePreview
        property: "opacity"
        from: 0
        to: 1
        duration: Theme.motionNormal
        easing.type: Theme.easingEnter
    }

    Connections {
        target: Theme
        function onMotionEnabledChanged() {
            if (!Theme.motionEnabled) {
                imageFade.stop()
                imagePreview.opacity = 1
            }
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
            title: Language.text("图像浏览")
            section: Language.text("设备")
            subtitle: Language.text("浏览检测图像，在强制离线隔离下复测并归档验收会话")
            iconName: "image"

            FluentButton {
                compact: true
                label: Language.text("临时图像")
                iconName: "folder"
                onClicked: {
                    root.directory = FileConfig.tempDir()
                    root.imagePath = ""
                    root.refresh()
                }
            }
            FluentButton {
                compact: true
                label: Language.text("选择目录")
                iconName: "folder"
                onClicked: folderDialog.open()
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "refresh"
                label: Language.text("刷新")
                onClicked: root.refresh()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 224
                Layout.minimumWidth: 196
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
                        title: Language.text("缩略图")
                        meta: String(root.images.length)
                    }

                    Label {
                        Layout.fillWidth: true
                        text: root.directory !== "" ? root.directory : Language.text("未选择目录")
                        color: Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        elide: Text.ElideMiddle

                        ToolTip.visible: directoryPanelHover.hovered && root.directory !== ""
                        ToolTip.delay: 450
                        ToolTip.text: root.directory
                        HoverHandler { id: directoryPanelHover }
                    }

                    GridView {
                        id: thumbnailGrid
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        visible: root.images.length > 0
                        model: root.images
                        cellWidth: Math.max(86, Math.floor(width / 2))
                        cellHeight: 94
                        ScrollBar.vertical: FluentScrollBar { }

                        add: Transition {
                            NumberAnimation {
                                property: "opacity"
                                from: 0
                                to: 1
                                duration: Theme.motionFast
                                easing.type: Theme.easingEnter
                            }
                        }

                        delegate: Item {
                            id: thumbDelegate
                            required property string modelData
                            readonly property string fullPath: root.directory + "/" + modelData
                            readonly property bool selected: root.imagePath === fullPath

                            width: thumbnailGrid.cellWidth - 6
                            height: thumbnailGrid.cellHeight - 6

                            Rectangle {
                                anchors.fill: parent
                                radius: Theme.controlRadius
                                color: thumbDelegate.selected
                                       ? Theme.selection
                                       : thumbHover.containsMouse ? Theme.hover
                                                                  : Theme.surface
                                border.width: 1
                                border.color: thumbDelegate.selected
                                              ? Theme.accent : Theme.border
                                Behavior on color {
                                    ColorAnimation { duration: Theme.motionFast }
                                }
                                Behavior on border.color {
                                    ColorAnimation { duration: Theme.motionFast }
                                }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 4
                                    spacing: 3

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        radius: Theme.radiusSmall
                                        color: Theme.imageCanvas
                                        clip: true

                                        Image {
                                            anchors.fill: parent
                                            source: root.imageSource(thumbDelegate.fullPath)
                                            sourceSize.width: 160
                                            sourceSize.height: 120
                                            asynchronous: true
                                            cache: false
                                            fillMode: Image.PreserveAspectFit
                                        }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: thumbDelegate.modelData
                                        color: thumbDelegate.selected
                                               ? Theme.textPrimary : Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                        elide: Text.ElideMiddle
                                    }
                                }
                            }

                            MouseArea {
                                id: thumbHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.imagePath = thumbDelegate.fullPath
                                    root.zoom = 1.0
                                }
                            }

                            ToolTip.visible: thumbHover.containsMouse
                            ToolTip.delay: 550
                            ToolTip.text: thumbDelegate.fullPath
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: root.images.length === 0

                        FluentEmptyState {
                            anchors.centerIn: parent
                            width: Math.min(parent.width - 12, 220)
                            iconName: "image"
                            title: Language.text("目录内没有图片")
                            description: Language.text("选择包含 PNG / JPG / BMP / TIFF 的目录")
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: Theme.cardRadius
                    color: Theme.imageCanvas
                    border.width: 1
                    border.color: Theme.border
                    clip: true

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 0

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 38
                            color: Theme.panel

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 6
                                spacing: 6

                                Label {
                                    Layout.fillWidth: true
                                    text: root.imagePath !== ""
                                          ? root.fileName(root.imagePath)
                                          : Language.text("未选择图像")
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontTable
                                    font.weight: Font.Medium
                                    elide: Text.ElideMiddle
                                }

                                Label {
                                    visible: root.images.length > 0
                                    text: (root.currentImageIndex >= 0
                                           ? root.currentImageIndex + 1 : 0)
                                          + " / " + root.images.length
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                }

                                FluentButton {
                                    compact: true
                                    kind: "subtle"
                                    glyph: "‹"
                                    available: root.currentImageIndex > 0
                                    onClicked: root.stepImage(-1)
                                    ToolTip.visible: hovered
                                    ToolTip.delay: 450
                                    ToolTip.text: Language.text("上一张")
                                }
                                FluentButton {
                                    compact: true
                                    kind: "subtle"
                                    glyph: "›"
                                    available: root.currentImageIndex >= 0
                                               && root.currentImageIndex < root.images.length - 1
                                    onClicked: root.stepImage(1)
                                    ToolTip.visible: hovered
                                    ToolTip.delay: 450
                                    ToolTip.text: Language.text("下一张")
                                }
                                FluentButton {
                                    compact: true
                                    kind: "subtle"
                                    iconName: "folder"
                                    label: ""
                                    available: root.imagePath !== ""
                                    onClicked: FileConfig.revealPath(root.imagePath)
                                    ToolTip.visible: hovered
                                    ToolTip.delay: 450
                                    ToolTip.text: Language.text("打开所在目录")
                                }
                            }

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                height: 1
                                color: Theme.border
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true

                            Flickable {
                                id: imageFlick
                                objectName: "imageBrowserFlickable"
                                anchors.fill: parent
                                contentWidth: Math.max(width, imagePreview.width * root.zoom)
                                contentHeight: Math.max(height, imagePreview.height * root.zoom)
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds

                                Image {
                                    id: imagePreview
                                    objectName: "imageBrowserPreview"
                                    x: Math.max(0, (imageFlick.width - width * root.zoom) / 2)
                                    y: Math.max(0, (imageFlick.height - height * root.zoom) / 2)
                                    width: sourceSize.width
                                    height: sourceSize.height
                                    scale: root.zoom
                                    transformOrigin: Item.TopLeft
                                    fillMode: Image.PreserveAspectFit
                                    source: root.imageSource(root.imagePath)
                                    asynchronous: true
                                    cache: false
                                    opacity: 1

                                    onSourceChanged: {
                                        imageFade.stop()
                                        imagePreview.opacity = 1
                                    }

                                    onStatusChanged: {
                                        if (imagePreview.status !== Image.Ready
                                                || root.imagePath === "")
                                            return
                                        imageFade.stop()
                                        if (!Theme.motionEnabled) {
                                            imagePreview.opacity = 1
                                            return
                                        }
                                        imagePreview.opacity = 0
                                        imageFade.start()
                                    }
                                }
                            }

                            FluentEmptyState {
                                anchors.centerIn: parent
                                width: Math.min(parent.width - 60, 340)
                                visible: root.imagePath === ""
                                iconName: "image"
                                title: Language.text("未选择图像")
                                description: Language.text("从左侧缩略图选择一张图像查看或离线复测")
                            }

                            RowLayout {
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.margins: 10
                                spacing: 6
                                visible: root.imagePath !== ""

                                Rectangle {
                                    Layout.preferredWidth: dimensionLabel.implicitWidth + 14
                                    Layout.preferredHeight: 22
                                    radius: Theme.radiusSmall
                                    color: Theme.surfaceRaised
                                    border.width: 1
                                    border.color: Theme.border

                                    Label {
                                        id: dimensionLabel
                                        anchors.centerIn: parent
                                        text: imagePreview.sourceSize.width + " × "
                                              + imagePreview.sourceSize.height
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontMicro
                                    }
                                }

                            }

                            RowLayout {
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.margins: 10
                                spacing: 6

                                Rectangle {
                                    Layout.preferredWidth: zoomRow.implicitWidth + 10
                                    Layout.preferredHeight: 32
                                    radius: Theme.cardRadius
                                    color: Theme.surfaceRaised
                                    border.color: Theme.borderStrong
                                    border.width: 1

                                    RowLayout {
                                        id: zoomRow
                                        anchors.centerIn: parent
                                        spacing: 2

                                        FluentButton {
                                            objectName: "imageBrowserZoomOutButton"
                                            compact: true
                                            kind: "subtle"
                                            iconName: "minus"
                                            Accessible.name: Language.text("缩小")
                                            onClicked: root.zoom = Math.max(0.1, root.zoom / 1.2)
                                            ToolTip.visible: hovered
                                            ToolTip.delay: 450
                                            ToolTip.text: Language.text("缩小")
                                        }
                                        Label {
                                            text: Math.round(root.zoom * 100) + "%"
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                            Layout.preferredWidth: 42
                                            horizontalAlignment: Text.AlignHCenter
                                        }
                                        FluentButton {
                                            objectName: "imageBrowserZoomInButton"
                                            compact: true
                                            kind: "subtle"
                                            iconName: "plus"
                                            Accessible.name: Language.text("放大")
                                            onClicked: root.zoom = Math.min(8.0, root.zoom * 1.2)
                                            ToolTip.visible: hovered
                                            ToolTip.delay: 450
                                            ToolTip.text: Language.text("放大")
                                        }
                                        FluentButton {
                                            objectName: "imageBrowserZoomFitButton"
                                            compact: true
                                            kind: "subtle"
                                            label: Language.text("适应")
                                            available: root.imagePath !== ""
                                                       && imagePreview.status === Image.Ready
                                            onClicked: root.fitImage()
                                            ToolTip.visible: hovered
                                            ToolTip.delay: 450
                                            ToolTip.text: Language.text("适应窗口并重置视图")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: detailColumn.implicitHeight + 20
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        id: detailColumn
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        anchors.topMargin: 10
                        spacing: 7

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                text: Language.text("离线复测")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontTable
                                font.weight: Font.DemiBold
                            }

                            FluentTag {
                                text: Language.text("不写回配方")
                                tone: "neutral"
                            }
                            FluentTag {
                                text: root.offlineGuardEnabled
                                      ? Language.text("强制离线")
                                      : Language.text("隔离未启用")
                                tone: root.offlineGuardEnabled ? "accent" : "warning"
                            }

                            FluentComboBox {
                                objectName: "imageBrowserScriptCombo"
                                Layout.fillWidth: true
                                Layout.minimumWidth: 96
                                Layout.maximumWidth: 200
                                compact: true
                                visible: root.scriptFiles.length > 0
                                model: root.scriptFiles
                                currentIndex: Math.max(0, root.scriptFiles.indexOf(root.selectedScriptFile))
                                displayText: root.scriptDisplayName(root.selectedScriptFile)
                                textFormatter: function(value) {
                                    return root.scriptDisplayName(value)
                                }
                                onActivated: function(index) {
                                    root.selectScriptFile(index)
                                }
                                ToolTip.visible: hovered
                                ToolTip.delay: 450
                                ToolTip.text: root.selectedScriptFile === ""
                                                  ? ""
                                                  : root.scriptPath(root.selectedScriptFile)
                            }

                            Label {
                                Layout.fillWidth: true
                                visible: root.scriptFiles.length === 0
                                text: Language.text("暂无已保存窗口脚本")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                elide: Text.ElideRight
                            }

                            FluentButton {
                                objectName: "imageBrowserScriptRetestButton"
                                compact: true
                                kind: "primary"
                                label: Language.text("脚本复测")
                                iconName: "scripts"
                                available: root.imagePath !== ""
                                           && root.selectedScriptFile !== ""
                                           && root.scriptManager !== null
                                onClicked: root.openScriptRetest()
                                ToolTip.visible: hovered
                                ToolTip.delay: 450
                                ToolTip.text: Language.text("用所选窗口脚本复测当前图像，不修改运行看板或配方")
                            }

                            FluentButton {
                                objectName: "imageBrowserRetestButton"
                                compact: true
                                label: Language.text("工具复测")
                                iconName: "calibration"
                                available: root.imagePath !== "" && root.scriptManager !== null
                                onClicked: root.openToolRetest()
                                ToolTip.visible: hovered
                                ToolTip.delay: 450
                                ToolTip.text: Language.text("在单工具视觉工具台中复测当前图像，不修改运行看板脚本")
                            }

                            FluentButton {
                                objectName: "imageBrowserOfflineSessionsButton"
                                compact: true
                                iconName: "history"
                                label: Language.text("验收会话")
                                available: root.offlineSessionStore !== null
                                onClicked: root.openOfflineSessions("")
                                ToolTip.visible: hovered
                                ToolTip.delay: 450
                                ToolTip.text: Language.text("管理固定输入、结果归档、复跑和会话比较")
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            visible: root.offlineGuardEnabled

                            FluentIcon {
                                Layout.preferredWidth: 14
                                Layout.preferredHeight: 14
                                name: "permissions"
                                color: Theme.accentBright
                            }
                            Label {
                                objectName: "imageBrowserOfflineGuardSummary"
                                text: root.offlineGuardSummary
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                            Label {
                                Layout.fillWidth: true
                                text: root.offlineGuardDetail !== ""
                                      ? root.offlineGuardDetail
                                      : Language.text("离线引擎已隔离相机、连接、运动、状态机与生产写入")
                                color: root.offlineGuardDetail !== ""
                                       ? Theme.warning : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                elide: Text.ElideRight
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            visible: root.retestMessage !== ""
                            text: root.retestMessage
                            color: Theme.warning
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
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
            root.imagePath = ""
            root.refresh()
        }
    }

    ScriptParameterDialog {
        id: toolBenchDialog
        objectName: "imageBrowserRetestDialog"
    }

    BatchImageDialog {
        id: scriptReplayDialog
        objectName: "imageBrowserScriptReplayDialog"

        onRunFinished: function(stopped, completed, okCount, ngCount, errorCount) {
            root.refreshOfflineGuardReport()
            if (root.offlineSessionStore)
                root.offlineSessionStore.refresh()
        }

        onVisibleChanged: {
            if (visible)
                return
            root.refreshOfflineGuardReport()
            if (root.returnToSessionId !== "") {
                const sessionId = root.returnToSessionId
                root.returnToSessionId = ""
                if (root.visible && root.offlineSessionStore)
                    Qt.callLater(function() {
                        offlineSessionDialog.openDialog(sessionId)
                    })
            }
        }
    }

    Connections {
        target: root.scriptManager
        function onWindowScriptFinished(index, ok, result, error, verdict, imagePath) {
            if (index === root.replayEngineIndex
                    || index === root.scriptReplayEngineIndex)
                root.refreshOfflineGuardReport()
        }
    }

    OfflineSessionDialog {
        id: offlineSessionDialog
        objectName: "imageBrowserOfflineSessionDialog"
        store: root.offlineSessionStore
        images: root.images
        imagePath: root.imagePath
        selectedScriptFile: root.selectedScriptFile
        scriptCode: root.selectedScriptFile !== ""
                     ? FileConfig.readFile(root.scriptPath(root.selectedScriptFile))
                     : ""
        recipeId: root.recipeId
        recipeName: root.recipeName
        configurationVersion: root.configurationVersion
        captureConfiguration: root.captureConfiguration
        applyArchivedConfiguration: root.applyArchivedConfiguration
        onRunRequested: function(sessionId, inputs, expectedByInput, scriptFile,
                                 scriptCode, sessionVersion) {
            root.runOfflineSession(sessionId, inputs, expectedByInput,
                                   scriptFile, scriptCode, sessionVersion)
        }
    }
}
