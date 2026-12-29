import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.language
import com.lcy.theme
import "../components"
pragma ComponentBehavior: Bound

Popup {
    id: root

    property string kind: "roi"
    property var values: []
    property string imagePath: ""
    property var cameraManager: null
    property string cameraName: ""
    property int imageWidth: 640
    property int imageHeight: 480
    property bool defaultsPending: false
    property var scriptManager: null
    property int scriptEngineIndex: -1
    property string toolName: ""
    property bool toolRunning: false
    property string toolError: ""
    property string captureError: ""
    property var toolResultValue: null
    property real blobThreshold: 128
    property bool blobInvert: false
    property int blobMinArea: 80
    property int blobMaxArea: 20000
    property int gradientThreshold: 20
    property string templateName: "mark-a"
    property real matchThreshold: 0.8
    property string barcodeFormats: "QRCode,DataMatrix,Code128"
    property string ocrLanguage: "eng"
    property int ocrPageMode: 6
    property NumericParamField activeNumericField: null

    signal acceptedValues(var values)
    signal acceptedToolCode(string code)

    modal: true
    padding: 0
    width: Math.min(1040, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
    height: Math.min(720, (Overlay.overlay ? Overlay.overlay.height : 800) - 32)
    anchors.centerIn: Overlay.overlay
    closePolicy: Popup.CloseOnEscape
    focus: true

    readonly property var labels: kind === "roi"
                                 ? ["X", "Y", Language.text("宽"), Language.text("高")]
                                 : kind === "line"
                                   ? ["X1", "Y1", "X2", "Y2", Language.text("宽度")]
                                   : [Language.text("中心 X"), Language.text("中心 Y"),
                                      Language.text("内半径"), Language.text("外半径"),
                                      Language.text("宽度")]
    readonly property bool toolMode: toolName !== ""
    readonly property var toolKeys: ["grayStats", "colorStats", "findBlobs", "findLine", "findCircle",
                                     "matchTemplate", "decodeBarcode", "recognizeText"]
    readonly property var toolLabels: [Language.text("灰度统计"), Language.text("颜色统计"),
                                       Language.text("Blob 分析"),
                                       Language.text("直线卡尺"), Language.text("圆卡尺"),
                                       Language.text("模板匹配"), Language.text("条码 / 二维码"),
                                       Language.text("OCR 文字识别")]
    readonly property string titleText: toolMode
                                        ? Language.text("视觉工具调试")
                                        : kind === "roi" ? Language.text("ROI 辅助设置")
                                        : kind === "line" ? Language.text("直线卡尺辅助设置")
                                                          : Language.text("圆卡尺辅助设置")
    readonly property real imageScale: imageWidth > 0 && imageHeight > 0
                                  ? Math.min(viewport.width / imageWidth,
                                             viewport.height / imageHeight)
                                  : 1
    readonly property real originX: (viewport.width - imageWidth * imageScale) / 2
    readonly property real originY: (viewport.height - imageHeight * imageScale) / 2

    function urlToPath(url) {
        return decodeURIComponent(String(url).replace(/^file:\/\//, ""))
    }

    function imageSource() {
        if (imagePath === "")
            return ""
        if (imagePath.startsWith("file:"))
            return imagePath
        return "file://" + encodeURI(imagePath.startsWith("/") ? imagePath : "/" + imagePath)
    }

    function defaultValues() {
        const w = Math.max(1, imageWidth)
        const h = Math.max(1, imageHeight)
        if (kind === "roi")
            return [Math.round(w * 0.25), Math.round(h * 0.25),
                    Math.round(w * 0.5), Math.round(h * 0.5)]
        if (kind === "line")
            return [Math.round(w * 0.2), Math.round(h * 0.5),
                    Math.round(w * 0.8), Math.round(h * 0.5),
                    Math.max(5, Math.round(Math.min(w, h) * 0.04))]
        const radius = Math.min(w, h)
        return [Math.round(w * 0.5), Math.round(h * 0.5),
                Math.round(radius * 0.15), Math.round(radius * 0.35),
                Math.max(4, Math.round(radius * 0.03))]
    }

    function ensureDefaults() {
        const next = []
        const count = labels.length
        let invalid = !values || values.length < count
        for (let i = 0; i < count; ++i) {
            const value = values && values.length > i ? Number(values[i]) : NaN
            if (!isFinite(value))
                invalid = true
            next.push(isFinite(value) ? value : 0)
        }
        if (invalid)
            values = defaultValues()
    }

    function valueAt(index) {
        return values && values.length > index ? Number(values[index]) : 0
    }

    function setValue(index, value) {
        if (!isFinite(value))
            return
        const next = []
        for (let i = 0; i < labels.length; ++i)
            next.push(i === index ? Number(value) : valueAt(i))
        values = next
    }

    function replaceValues(next) {
        values = next
    }

    function finishNumericEdit() {
        const field = activeNumericField
        if (field) {
            field.commitEdit()
            field.focus = false
        }
    }

    function openFor(kindValue, initialValues, pathValue, manager, camera) {
        finishNumericEdit()
        toolName = ""
        scriptManager = null
        scriptEngineIndex = -1
        toolError = ""
        captureError = ""
        toolResultValue = null
        kind = kindValue
        values = initialValues || []
        const pathText = String(pathValue || "")
        imagePath = pathText.startsWith("file:") ? urlToPath(pathText) : pathText
        cameraManager = manager || null
        cameraName = camera || ""
        defaultsPending = !initialValues || initialValues.length === 0
        for (let i = 0; i < (initialValues ? initialValues.length : 0); ++i) {
            if (!isFinite(Number(initialValues[i]))) {
                defaultsPending = true
                break
            }
        }
        if (cameraManager && cameraName === "" && cameraManager.cameraNames().length > 0)
            cameraName = cameraManager.cameraNames()[0]
        open()
        ensureDefaults()
    }

    function openTool(name, pathValue, manager, engineIndex, cameraMgr, camera) {
        scriptManager = manager || null
        scriptEngineIndex = Number(engineIndex)
        cameraManager = cameraMgr || null
        cameraName = camera || ""
        imagePath = pathValue || ""
        toolError = ""
        captureError = ""
        toolResultValue = null
        toolRunning = false
        setToolName(name)
        values = []
        defaultsPending = true
        if (cameraManager && cameraName === "" && cameraManager.cameraNames().length > 0)
            cameraName = cameraManager.cameraNames()[0]
        open()
        ensureDefaults()
    }

    function setToolName(name) {
        finishNumericEdit()
        toolName = name
        kind = name === "findLine" ? "line"
             : name === "findCircle" ? "circle" : "roi"
        toolError = ""
        toolResultValue = null
        values = []
        defaultsPending = true
        if (visible) {
            ensureDefaults()
            shapeCanvas.requestPaint()
        }
    }

    function toolSnippet() {
        const box = "roi(" + [valueAt(0), valueAt(1), valueAt(2), valueAt(3)]
                .map(function(v) { return Number(v).toFixed(2) }).join(", ") + ")"
        if (toolName === "grayStats")
            return "var stats = grayStats(image, " + box + ")\n"
                    + "addInspectionItem('灰度均值', stats.mean, '', stats.ok)\n"
        if (toolName === "colorStats")
            return "var stats = colorStats(image, " + box + ")\n"
                    + "addInspectionItem('R均值', stats.meanR, '', stats.ok)\n"
        if (toolName === "findBlobs")
            return "var result = findBlobs(image, " + box + ", "
                    + Math.round(blobThreshold) + ", " + (blobInvert ? "true" : "false")
                    + ", " + blobMinArea + ", " + blobMaxArea + ")\n"
                    + "addInspectionItem('Blob 数量', result.count, '', result.ok)\n"
        if (toolName === "findLine") {
            const caliper = "lineCaliper(" + [valueAt(0), valueAt(1), valueAt(2),
                                               valueAt(3), valueAt(4)]
                    .map(function(v) { return Number(v).toFixed(2) }).join(", ") + ")"
            return "var result = findLine(image, " + caliper + ", "
                    + gradientThreshold + ")\n"
                    + "addInspectionItem('直线角度', result.angle, 'deg', result.ok)\n"
        }
        if (toolName === "findCircle") {
            const caliper = "circleCaliper(" + [valueAt(0), valueAt(1), valueAt(2),
                                                 valueAt(3), valueAt(4)]
                    .map(function(v) { return Number(v).toFixed(2) }).join(", ") + ")"
            return "var result = findCircle(image, " + caliper + ", "
                    + gradientThreshold + ")\n"
                    + "addInspectionItem('圆半径', result.radius, 'px', result.ok)\n"
        }
        if (toolName === "matchTemplate")
            return "var template = loadTemplate(" + JSON.stringify(templateName) + ")\n"
                    + "var result = matchTemplate(image, template, " + box + ", "
                    + Number(matchThreshold).toFixed(3) + ")\n"
                    + "addInspectionItem('模板分数', result.score, '', result.ok)\n"
        if (toolName === "decodeBarcode")
            return "var result = decodeBarcode(image, " + box + ", "
                    + JSON.stringify(barcodeFormats) + ")\n"
                    + "addInspectionItem('条码', result.text || '', '', result.ok)\n"
        if (toolName === "recognizeText")
            return "var result = recognizeText(image, " + box
                    + ", {lang: " + JSON.stringify(ocrLanguage)
                    + ", psm: " + ocrPageMode + "})\n"
                    + "addInspectionItem('OCR', result.text || '', '', result.ok)\n"
        return ""
    }

    function toolRunCode() {
        const path = JSON.stringify(imagePath)
        let code = "var image = loadImage(" + path + ")\n" + toolSnippet()
        if (toolName === "grayStats" || toolName === "colorStats") {
            code += "showOverlay(image, [{type:'rect', x:" + valueAt(0)
                    + ", y:" + valueAt(1) + ", width:" + valueAt(2)
                    + ", height:" + valueAt(3) + "}, {type:'text', x:" + valueAt(0)
                    + ", y:" + (valueAt(1) - 8) + ", text:'" + toolName + "', size:14}])\n"
        } else if (toolName === "findLine") {
            code += "if (result.ok) showOverlay(image, [{type:'line', x1:" + valueAt(0)
                    + ", y1:" + valueAt(1) + ", x2:" + valueAt(2) + ", y2:" + valueAt(3)
                    + "}, {type:'cross', x:result.cx, y:result.cy}])\n"
        } else if (toolName === "findCircle") {
            code += "if (result.ok) showOverlay(image, [{type:'circle', cx:result.cx, cy:result.cy, radius:result.radius}, {type:'cross', x:result.cx, y:result.cy}])\n"
        } else if (toolName === "matchTemplate") {
            code += "if (result.ok) showOverlay(image, [{type:'rect', x:result.x, y:result.y, width:result.width, height:result.height}])\n"
        } else if (toolName === "decodeBarcode") {
            code += "if (result.ok) showOverlay(image, [{type:'rect', x:result.box.x, y:result.box.y, width:result.box.width, height:result.box.height}, {type:'text', x:result.box.x, y:Math.max(12, result.box.y - 8), text:result.text, size:14}])\n"
        } else if (toolName === "recognizeText") {
            code += "if (result.ok) { var marks = [{type:'rect', x:" + valueAt(0)
                    + ", y:" + valueAt(1) + ", width:" + valueAt(2) + ", height:" + valueAt(3)
                    + "}]; for (var i = 0; i < result.words.length; ++i) { var b = result.words[i].box; marks.push({type:'rect', x:b.x, y:b.y, width:b.width, height:b.height}); } showOverlay(image, marks); }\n"
        }
        const outputName = toolName === "grayStats" || toolName === "colorStats"
                         ? "stats" : "result"
        return code + ";\n({ toolResult: " + outputName + " })\n"
    }

    function runTool() {
        if (!toolMode || toolRunning)
            return
        finishNumericEdit()
        if (!scriptManager || scriptEngineIndex < 0) {
            toolError = Language.text("脚本引擎不可用")
            return
        }
        if (imagePath === "") {
            toolError = Language.text("请先选择图片或采集图像")
            return
        }
        toolError = ""
        toolResultValue = null
        toolRunning = true
        if (!scriptManager.runWindowScriptWithContext(scriptEngineIndex, toolRunCode(), ({}))) {
            toolRunning = false
            toolError = Language.text("脚本启动失败")
        }
    }

    function resultText() {
        if (toolError !== "")
            return toolError
        if (toolResultValue === null || toolResultValue === undefined)
            return Language.text("尚未运行")
        try { return JSON.stringify(toolResultValue, null, 2) }
        catch (error) { return String(toolResultValue) }
    }

    function captureImage() {
        if (!cameraManager || cameraName === "") {
            captureError = Language.text("请先选择相机")
            return
        }
        captureError = ""
        cameraManager.captureCamera(cameraName)
    }

    function toScreenX(x) { return originX + Number(x) * imageScale }
    function toScreenY(y) { return originY + Number(y) * imageScale }

    // 统一浮层过渡：淡入 + 上浮 + 轻微放大
    FluentPopupTransition {
        id: popupTransition
        target: root
        riseDistance: 14
    }
    enter: popupTransition.enterTransition
    exit: popupTransition.exitTransition

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.color: Theme.borderStrong
        border.width: 1
    }
    // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
    FluentElevation {
        level: "overlay"
        target: root
    }

    component ParamField: FluentTextField {
        horizontalAlignment: TextInput.AlignLeft
        Layout.fillWidth: true
        Layout.preferredHeight: 32
        compact: true
        font.pixelSize: Theme.fontBody
    }

    component NumericParamField: ParamField {
        id: numericField

        property string modelText: ""
        property string originalText: ""
        property bool editPending: false

        signal numberEdited(real value)

        Layout.fillWidth: false
        Layout.preferredWidth: Theme.fieldNumericWidth
        Layout.minimumWidth: Theme.fieldNumericWidth
        Layout.maximumWidth: Theme.fieldNumericWidth

        Binding on text {
            value: numericField.modelText
            when: !numericField.activeFocus && !numericField.editPending
            restoreMode: Binding.RestoreNone
        }

        function commitEdit() {
            if (!editPending)
                return
            const enteredText = text.trim()
            const enteredValue = Number(enteredText)
            if (enteredText === "" || !isFinite(enteredValue)) {
                text = modelText
                originalText = modelText
            } else if (enteredText !== originalText) {
                originalText = enteredText
                numberEdited(enteredValue)
            }
            editPending = false
        }

        onTextEdited: editPending = true
        onEditingFinished: commitEdit()
        onActiveFocusChanged: {
            if (activeFocus) {
                root.activeNumericField = numericField
                originalText = text.trim()
            } else if (root.activeNumericField === numericField) {
                root.activeNumericField = null
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            FluentIconBadge {
                iconName: root.toolMode ? "calibration" : "camera"
                size: 38
            }

            Label {
                Layout.fillWidth: true
                text: root.titleText
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            FluentComboBox {
                visible: root.toolMode
                Layout.preferredWidth: 160
                Layout.preferredHeight: 32
                compact: true
                model: root.toolLabels
                currentIndex: Math.max(0, root.toolKeys.indexOf(root.toolName))
                onActivated: root.setToolName(root.toolKeys[currentIndex])
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "close"
                onClicked: root.close()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            FluentButton {
                compact: true
                label: Language.text("选择图片")
                iconName: "folder"
                onClicked: imageDialog.open()
            }
            FluentComboBox {
                visible: root.cameraManager !== null
                Layout.preferredWidth: 180
                Layout.preferredHeight: 32
                compact: true
                model: root.cameraManager ? root.cameraManager.cameraNames() : []
                currentIndex: Math.max(0, model.indexOf(root.cameraName))
                onActivated: root.cameraName = currentText
            }
            FluentButton {
                visible: root.cameraManager !== null
                compact: true
                label: Language.text("拍照")
                iconName: "camera"
                onClicked: root.captureImage()
            }
            Label {
                Layout.fillWidth: true
                text: root.captureError !== "" ? root.captureError
                      : root.imagePath === "" ? Language.text("未选择图像，按 640×480 坐标拖动")
                      : root.imagePath
                color: root.captureError !== "" ? Theme.danger : Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                elide: Text.ElideMiddle
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 12

            Rectangle {
                id: viewport
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.imageCanvas
                border.width: 1
                border.color: Theme.border
                clip: true

                Image {
                    id: photo
                    anchors.fill: parent
                    fillMode: Image.PreserveAspectFit
                    source: root.imageSource()
                    cache: false
                    onStatusChanged: {
                        if (status === Image.Ready && sourceSize.width > 0) {
                            root.imageWidth = sourceSize.width
                            root.imageHeight = sourceSize.height
                            if (root.defaultsPending) {
                                root.defaultsPending = false
                                root.values = root.defaultValues()
                            }
                        }
                    }
                }

                Canvas {
                    id: shapeCanvas
                    anchors.fill: parent
                    property bool themeDarkMode: Theme.darkMode
                    onThemeDarkModeChanged: requestPaint()
                    Component.onCompleted: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.clearRect(0, 0, width, height)
                        ctx.strokeStyle = Theme.accent
                        ctx.fillStyle = Theme.accent
                        ctx.lineWidth = 2
                        ctx.setLineDash([])
                        if (root.kind === "line") {
                            const x1 = root.toScreenX(root.valueAt(0))
                            const y1 = root.toScreenY(root.valueAt(1))
                            const x2 = root.toScreenX(root.valueAt(2))
                            const y2 = root.toScreenY(root.valueAt(3))
                            ctx.save()
                            ctx.globalAlpha = 0.22
                            ctx.lineWidth = Math.max(2, root.valueAt(4) * root.imageScale)
                            ctx.beginPath()
                            ctx.moveTo(x1, y1)
                            ctx.lineTo(x2, y2)
                            ctx.stroke()
                            ctx.restore()
                            ctx.lineWidth = 2
                            ctx.beginPath()
                            ctx.moveTo(x1, y1)
                            ctx.lineTo(x2, y2)
                            ctx.stroke()
                        } else if (root.kind === "circle") {
                            const cx = root.toScreenX(root.valueAt(0))
                            const cy = root.toScreenY(root.valueAt(1))
                            ctx.save()
                            ctx.globalAlpha = 0.22
                            ctx.lineWidth = Math.max(2, root.valueAt(4) * root.imageScale)
                            ctx.beginPath()
                            ctx.arc(cx, cy, root.valueAt(3) * root.imageScale, 0, Math.PI * 2)
                            ctx.stroke()
                            ctx.restore()
                            ctx.lineWidth = 2
                            ctx.beginPath()
                            ctx.arc(cx, cy, root.valueAt(2) * root.imageScale, 0, Math.PI * 2)
                            ctx.stroke()
                            ctx.beginPath()
                            ctx.arc(cx, cy, root.valueAt(3) * root.imageScale, 0, Math.PI * 2)
                            ctx.stroke()
                        }
                    }
                }

                Item {
                    id: overlay
                    anchors.fill: parent

                    // ROI
                    Rectangle {
                        visible: root.kind === "roi"
                        x: root.toScreenX(root.valueAt(0))
                        y: root.toScreenY(root.valueAt(1))
                        width: Math.max(2, root.valueAt(2) * root.imageScale)
                        height: Math.max(2, root.valueAt(3) * root.imageScale)
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        border.width: 2
                        border.color: Theme.accent
                        radius: 2

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.SizeAllCursor
                            property real lastX: 0
                            property real lastY: 0
                            onPressed: function(mouse) { lastX = mouse.x; lastY = mouse.y }
                            onPositionChanged: function(mouse) {
                                if (!pressed)
                                    return
                                const dx = (mouse.x - lastX) / root.imageScale
                                const dy = (mouse.y - lastY) / root.imageScale
                                lastX = mouse.x; lastY = mouse.y
                                root.replaceValues([root.valueAt(0) + dx,
                                                    root.valueAt(1) + dy,
                                                    root.valueAt(2), root.valueAt(3)])
                            }
                        }
                    }

                    Item {
                        visible: root.kind === "roi"
                        width: 16; height: 16
                        x: root.toScreenX(root.valueAt(0)) - 8
                        y: root.toScreenY(root.valueAt(1)) - 8
                        Rectangle { anchors.centerIn: parent; width: 10; height: 10; radius: 5
                                    color: Theme.accent; border.color: Theme.textOnAccent; border.width: 2 }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.SizeFDiagCursor
                            property real lastX: 0
                            property real lastY: 0
                            onPressed: function(mouse) { lastX = mouse.x; lastY = mouse.y }
                            onPositionChanged: function(mouse) {
                                if (!pressed)
                                    return
                                const dx = (mouse.x - lastX) / root.imageScale
                                const dy = (mouse.y - lastY) / root.imageScale
                                lastX = mouse.x; lastY = mouse.y
                                root.replaceValues([root.valueAt(0) + dx, root.valueAt(1) + dy,
                                                    Math.max(2, root.valueAt(2) - dx),
                                                    Math.max(2, root.valueAt(3) - dy)])
                            }
                        }
                    }

                    Item {
                        visible: root.kind === "roi"
                        width: 16; height: 16
                        x: root.toScreenX(root.valueAt(0) + root.valueAt(2)) - 8
                        y: root.toScreenY(root.valueAt(1) + root.valueAt(3)) - 8
                        Rectangle { anchors.centerIn: parent; width: 10; height: 10; radius: 5
                                    color: Theme.accent; border.color: Theme.textOnAccent; border.width: 2 }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.SizeFDiagCursor
                            property real lastX: 0
                            property real lastY: 0
                            onPressed: function(mouse) { lastX = mouse.x; lastY = mouse.y }
                            onPositionChanged: function(mouse) {
                                if (!pressed)
                                    return
                                const dx = (mouse.x - lastX) / root.imageScale
                                const dy = (mouse.y - lastY) / root.imageScale
                                lastX = mouse.x; lastY = mouse.y
                                root.replaceValues([root.valueAt(0), root.valueAt(1),
                                                    Math.max(2, root.valueAt(2) + dx),
                                                    Math.max(2, root.valueAt(3) + dy)])
                            }
                        }
                    }

                    // 直线端点
                    Repeater {
                        model: root.kind === "line" ? [0, 2] : []
                        Item {
                            required property int modelData
                            width: 18; height: 18
                            x: root.toScreenX(root.valueAt(modelData)) - 9
                            y: root.toScreenY(root.valueAt(modelData + 1)) - 9
                            Rectangle { anchors.centerIn: parent; width: 12; height: 12; radius: 6
                                        color: Theme.accent; border.color: Theme.textOnAccent; border.width: 2 }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.CrossCursor
                                property real lastX: 0
                                property real lastY: 0
                                onPressed: function(mouse) { lastX = mouse.x; lastY = mouse.y }
                                onPositionChanged: function(mouse) {
                                    if (!pressed)
                                        return
                                    const dx = (mouse.x - lastX) / root.imageScale
                                    const dy = (mouse.y - lastY) / root.imageScale
                                    lastX = mouse.x; lastY = mouse.y
                                    root.setValue(parent.modelData, root.valueAt(parent.modelData) + dx)
                                    root.setValue(parent.modelData + 1, root.valueAt(parent.modelData + 1) + dy)
                                }
                            }
                        }
                    }

                    // 直线卡尺宽度手柄：沿法线方向拖动
                    Item {
                        id: lineWidthHandle
                        visible: root.kind === "line"
                        width: 18; height: 18
                        readonly property real mx: (root.toScreenX(root.valueAt(0))
                                                   + root.toScreenX(root.valueAt(2))) / 2
                        readonly property real my: (root.toScreenY(root.valueAt(1))
                                                   + root.toScreenY(root.valueAt(3))) / 2
                        readonly property real dx: root.toScreenX(root.valueAt(2))
                                                  - root.toScreenX(root.valueAt(0))
                        readonly property real dy: root.toScreenY(root.valueAt(3))
                                                  - root.toScreenY(root.valueAt(1))
                        readonly property real len: Math.max(1, Math.hypot(dx, dy))
                        x: mx + (-dy / len) * (root.valueAt(4) * root.imageScale / 2) - 9
                        y: my + (dx / len) * (root.valueAt(4) * root.imageScale / 2) - 9
                        Rectangle {
                            anchors.centerIn: parent
                            width: 12; height: 12; radius: 3
                            color: Theme.warning
                            border.color: Theme.textOnAccent
                            border.width: 2
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.SizeVerCursor
                            onPositionChanged: function(mouse) {
                                if (!pressed)
                                    return
                                const p = mapToItem(overlay, mouse.x, mouse.y)
                                const distance = Math.abs((p.x - lineWidthHandle.mx) * (-lineWidthHandle.dy / lineWidthHandle.len)
                                                          + (p.y - lineWidthHandle.my) * (lineWidthHandle.dx / lineWidthHandle.len))
                                root.setValue(4, Math.max(1, distance * 2 / root.imageScale))
                            }
                        }
                    }

                    // 圆心与半径手柄
                    Item {
                        visible: root.kind === "circle"
                        width: 18; height: 18
                        x: root.toScreenX(root.valueAt(0)) - 9
                        y: root.toScreenY(root.valueAt(1)) - 9
                        Rectangle { anchors.centerIn: parent; width: 12; height: 12; radius: 6
                                    color: Theme.accent; border.color: Theme.textOnAccent; border.width: 2 }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.SizeAllCursor
                            property real lastX: 0
                            property real lastY: 0
                            onPressed: function(mouse) { lastX = mouse.x; lastY = mouse.y }
                            onPositionChanged: function(mouse) {
                                if (!pressed)
                                    return
                                const dx = (mouse.x - lastX) / root.imageScale
                                const dy = (mouse.y - lastY) / root.imageScale
                                lastX = mouse.x; lastY = mouse.y
                                root.replaceValues([root.valueAt(0) + dx, root.valueAt(1) + dy,
                                                    root.valueAt(2), root.valueAt(3), root.valueAt(4)])
                            }
                        }
                    }
                    Item {
                        visible: root.kind === "circle"
                        width: 18; height: 18
                        x: root.toScreenX(root.valueAt(0) + root.valueAt(3)) - 9
                        y: root.toScreenY(root.valueAt(1)) - 9
                        Rectangle { anchors.centerIn: parent; width: 12; height: 12; radius: 6
                                    color: Theme.warning; border.color: Theme.textOnAccent; border.width: 2 }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.SizeHorCursor
                            onPositionChanged: function(mouse) {
                                if (!pressed)
                                    return
                                const x = root.valueAt(0)
                                const dx = (root.toScreenX(x + root.valueAt(3)) - root.toScreenX(x))
                                const pointerX = root.toScreenX(x) + (mouse.x - 9)
                                const radius = Math.abs(pointerX - root.toScreenX(x)) / root.imageScale
                                if (radius > root.valueAt(2))
                                    root.setValue(3, radius)
                            }
                        }
                    }
                }

                Connections {
                    target: root.cameraManager
                    function onCameraCaptureFinished(name, path, error) {
                        if (!root.visible || name !== root.cameraName)
                            return
                        if (error !== "") {
                            root.captureError = error
                            return
                        }
                        root.captureError = ""
                        if (path !== "")
                            root.imagePath = path
                    }
                }
            }

            Rectangle {
                Layout.preferredWidth: 280
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ScrollView {
                    id: parameterScroll
                    anchors.fill: parent
                    anchors.margins: 12
                    clip: true
                    contentWidth: availableWidth
                    ScrollBar.vertical: FluentScrollBar { }

                    ColumnLayout {
                        width: Math.max(0, parameterScroll.availableWidth - 10)
                        spacing: 6
                        Repeater {
                            model: root.labels
                            RowLayout {
                                id: fieldRow
                                required property string modelData
                                required property int index
                                Layout.fillWidth: true
                                Label {
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: 72
                                    text: fieldRow.modelData
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                }
                                NumericParamField {
                                    objectName: "parameterGeometryField_" + fieldRow.index
                                    modelText: root.valueAt(fieldRow.index).toFixed(2)
                                    onNumberEdited: value => root.setValue(fieldRow.index, value)
                                }
                            }
                        }

                        RowLayout {
                            visible: root.toolName === "findBlobs"
                            Layout.fillWidth: true
                            Label { Layout.fillWidth: true; Layout.preferredWidth: 72; text: Language.text("阈值"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                            NumericParamField {
                                objectName: "blobThresholdField"
                                modelText: String(root.blobThreshold)
                                onNumberEdited: value => root.blobThreshold = value
                            }
                        }
                        RowLayout {
                            visible: root.toolName === "findBlobs"
                            Layout.fillWidth: true
                            Label { Layout.fillWidth: true; Layout.preferredWidth: 72; text: Language.text("反相"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                            FluentSwitch {
                                Layout.preferredWidth: 46
                                Layout.preferredHeight: 32
                                checked: root.blobInvert
                                onToggled: root.blobInvert = checked
                            }
                        }
                        RowLayout {
                            visible: root.toolName === "findBlobs"
                            Layout.fillWidth: true
                            Label { Layout.fillWidth: true; Layout.preferredWidth: 72; text: Language.text("最小面积"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                            NumericParamField {
                                objectName: "blobMinAreaField"
                                modelText: String(root.blobMinArea)
                                onNumberEdited: value => root.blobMinArea = Math.max(1, Math.round(value))
                            }
                        }
                        RowLayout {
                            visible: root.toolName === "findBlobs"
                            Layout.fillWidth: true
                            Label { Layout.fillWidth: true; Layout.preferredWidth: 72; text: Language.text("最大面积"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                            NumericParamField {
                                objectName: "blobMaxAreaField"
                                modelText: String(root.blobMaxArea)
                                onNumberEdited: value => root.blobMaxArea = Math.max(1, Math.round(value))
                            }
                        }
                        RowLayout {
                            visible: root.toolName === "findLine" || root.toolName === "findCircle"
                            Layout.fillWidth: true
                            Label { Layout.fillWidth: true; Layout.preferredWidth: 72; text: Language.text("梯度阈值"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                            NumericParamField {
                                objectName: "gradientThresholdField"
                                modelText: String(root.gradientThreshold)
                                onNumberEdited: value => root.gradientThreshold = Math.max(1, Math.round(value))
                            }
                        }
                        RowLayout {
                            visible: root.toolName === "matchTemplate"
                            Layout.fillWidth: true
                            Label { Layout.preferredWidth: 72; text: Language.text("模板名称"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                            ParamField {
                                objectName: "templateNameField"
                                Layout.fillWidth: false
                                Layout.preferredWidth: Theme.fieldShortWidth
                                Layout.minimumWidth: Theme.fieldShortWidth
                                Layout.maximumWidth: Theme.fieldShortWidth
                                text: root.templateName
                                horizontalAlignment: TextInput.AlignLeft
                                onTextEdited: root.templateName = text
                            }
                        }
                        RowLayout {
                            visible: root.toolName === "matchTemplate"
                            Layout.fillWidth: true
                            Label { Layout.fillWidth: true; Layout.preferredWidth: 72; text: Language.text("匹配阈值"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                            NumericParamField {
                                objectName: "matchThresholdField"
                                modelText: root.matchThreshold.toFixed(3)
                                onNumberEdited: value => root.matchThreshold = value
                            }
                        }
                        RowLayout {
                            visible: root.toolName === "decodeBarcode"
                            Layout.fillWidth: true
                            Label { Layout.preferredWidth: 72; text: Language.text("条码格式"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                            ParamField {
                                objectName: "barcodeFormatsField"
                                text: root.barcodeFormats
                                horizontalAlignment: TextInput.AlignLeft
                                onTextEdited: root.barcodeFormats = text
                            }
                        }
                        RowLayout {
                            visible: root.toolName === "recognizeText"
                            Layout.fillWidth: true
                            Label { Layout.preferredWidth: 72; text: Language.text("OCR 语言"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                            ParamField {
                                objectName: "ocrLanguageField"
                                Layout.fillWidth: false
                                Layout.preferredWidth: Theme.fieldShortWidth
                                Layout.minimumWidth: Theme.fieldShortWidth
                                Layout.maximumWidth: Theme.fieldShortWidth
                                text: root.ocrLanguage
                                horizontalAlignment: TextInput.AlignLeft
                                onTextEdited: root.ocrLanguage = text
                            }
                        }
                        RowLayout {
                            visible: root.toolName === "recognizeText"
                            Layout.fillWidth: true
                            Label { Layout.fillWidth: true; Layout.preferredWidth: 72; text: Language.text("页面模式"); color: Theme.textSecondary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontCaption }
                            NumericParamField {
                                objectName: "ocrPageModeField"
                                modelText: String(root.ocrPageMode)
                                onNumberEdited: value => root.ocrPageMode = Math.max(0, Math.min(13, Math.round(value)))
                            }
                        }
                        Rectangle {
                            visible: root.toolMode
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.border
                        }
                        Label {
                            visible: root.toolMode
                            text: Language.text("运行结果")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        FluentTextArea {
                            visible: root.toolMode
                            Layout.fillWidth: true
                            Layout.preferredHeight: 150
                            readOnly: true
                            text: root.resultText()
                            color: root.toolError !== "" ? Theme.danger : Theme.textSecondary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontBody
                        }
                        Label {
                            Layout.fillWidth: true
                            text: root.toolMode
                                  ? Language.text("拖动参数后运行工具；确认结果后可插入脚本。")
                                  : Language.text("拖动图像上的矩形/端点调整；数值可直接修改。")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            wrapMode: Text.WordWrap
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            FluentButton { label: Language.text("取消"); onClicked: root.close() }
            FluentButton {
                visible: root.toolMode
                label: Language.text("运行")
                kind: "secondary"
                iconName: "run"
                available: !root.toolRunning
                onClicked: root.runTool()
            }
            FluentButton {
                visible: root.toolMode
                label: Language.text("插入脚本")
                kind: "primary"
                iconName: "save"
                onClicked: {
                    root.finishNumericEdit()
                    root.acceptedToolCode(root.toolSnippet())
                    root.close()
                }
            }
            FluentButton {
                visible: !root.toolMode
                label: Language.text("应用")
                kind: "primary"
                onClicked: {
                    root.finishNumericEdit()
                    root.acceptedValues(root.values)
                    root.close()
                }
            }
        }
    }

    Connections {
        target: root.scriptManager
        function onWindowScriptFinished(index, ok, result, error, verdict, imageUrl) {
            if (!root.toolMode || !root.toolRunning || index !== root.scriptEngineIndex)
                return
            root.toolRunning = false
            if (!ok) {
                root.toolError = error !== "" ? error : Language.text("执行失败")
                root.toolResultValue = null
                return
            }
            root.toolError = ""
            const output = result && typeof result === "object" && result.toolResult !== undefined
                    ? result.toolResult : result
            root.toolResultValue = output
        }
    }

    onValuesChanged: shapeCanvas.requestPaint()
    onImageWidthChanged: shapeCanvas.requestPaint()
    onImageHeightChanged: shapeCanvas.requestPaint()
    onKindChanged: {
        ensureDefaults()
        shapeCanvas.requestPaint()
    }

    FileDialog {
        id: imageDialog
        title: Language.text("选择辅助图像")
        fileMode: FileDialog.OpenFile
        nameFilters: ["Images (*.png *.jpg *.jpeg *.bmp *.tif *.tiff)"]
        onAccepted: {
            root.captureError = ""
            root.imagePath = root.urlToPath(selectedFile)
        }
    }
}
