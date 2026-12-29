// 运行看板图像窗口：34px 仪表头 + 全幅画面区 + 32px 判定栏。
// 保留拖拽平移、滚轮/按钮缩放、双击复位、专注检查与脚本参数入口。

import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.core
import "../dialogs"
pragma ComponentBehavior: Bound

Item {
    id: root
    width: 200
    height: 200
    property var windowScriptEngine: null
    property var windowIndex: null
    property string windowTitle: ""
    // 嵌入运行看板时由外层卡片提供边框，避免双层描边。
    property bool frameless: false
    property bool showConfigButton: true
    property bool showViewerControls: true
    property bool showFocusButton: false
    property var cameraManager: null
    property var scriptManager: null
    // 缩放以适应窗口为 100%。使用 View Transform，避免改变图像源尺寸。
    property real zoomScale: 1.0

    readonly property real minimumZoom: 0.3
    readonly property real maximumZoom: 5.0
    readonly property int zoomPercent: Math.round(root.zoomScale * 100)
    readonly property string verdictText: {
        var value = root.windowScriptEngine && root.windowScriptEngine.verdict
                ? String(root.windowScriptEngine.verdict) : ""
        return value !== "" ? value.toUpperCase() : Language.text("待检测")
    }
    readonly property string normalizedVerdict: {
        var value = root.windowScriptEngine && root.windowScriptEngine.verdict
                ? String(root.windowScriptEngine.verdict) : ""
        return value.toLowerCase()
    }
    readonly property string verdictTone: normalizedVerdict === "ok" ? "success"
                                            : normalizedVerdict === "ng" ? "danger"
                                            : "neutral"
    readonly property color verdictAccent: normalizedVerdict === "ok" ? Theme.success
                                           : normalizedVerdict === "ng" ? Theme.danger
                                           : Theme.textSecondary
    readonly property color verdictFill: normalizedVerdict === "ok" ? Theme.successSoft
                                         : normalizedVerdict === "ng" ? Theme.dangerSoft
                                         : Theme.surfaceAlt
    readonly property color secondaryColor: {
        if (root.errorDetailText !== "")
            return Theme.danger
        if (root.normalizedVerdict === "ok")
            return Theme.success
        if (root.normalizedVerdict === "ng")
            return Theme.danger
        return Theme.textMuted
    }
    readonly property bool imageReady: image.source !== "" && image.status === Image.Ready
    readonly property bool imageFailed: image.source !== "" && image.status === Image.Error
    readonly property string frameNumber: {
        if (root.windowIndex === null || root.windowIndex === undefined)
            return "·"
        var number = Number(root.windowIndex) + 1
        return number < 10 ? "0" + number : String(number)
    }
    readonly property string emptySignalText: imageFailed
                                              ? Language.text("信号错误")
                                              : Language.text("无信号")
    readonly property string resultImageUrlText: {
        if (!root.windowScriptEngine || !root.windowScriptEngine.resultImageUrl)
            return ""
        return String(root.windowScriptEngine.resultImageUrl)
    }
    readonly property string resultImageSource: {
        var text = root.resultImageUrlText
        if (text === "")
            return ""
        if (text.indexOf("file://") === 0 || text.indexOf("image://") === 0
                || text.indexOf("qrc:/") === 0)
            return text
        return text.charAt(0) === "/" ? "file://" + text : "file:///" + text
    }
    readonly property string resultImagePath: {
        var text = root.resultImageUrlText
        if (text === "")
            return ""
        if (text.indexOf("://") >= 0 && text.indexOf("file://") !== 0)
            return ""
        return text
    }
    // 真实分辨率从结果图文件头读取（QImageReader::size，不解码像素），
    // 不把 Image.sourceSize 适配后的解码尺寸当成原图分辨率。
    readonly property var originalImageSize: {
        var path = root.resultImagePath
        if (path === "" || image.status === Image.Error)
            return Qt.size(0, 0)
        var size = FileConfig.imageSize(path)
        return size.width > 0 && size.height > 0 ? size : Qt.size(0, 0)
    }
    readonly property int originalPixelWidth: Math.max(0, Math.round(originalImageSize.width || 0))
    readonly property int originalPixelHeight: Math.max(0, Math.round(originalImageSize.height || 0))
    readonly property bool hasOriginalPixelSize: originalPixelWidth > 0 && originalPixelHeight > 0
    readonly property int displayPixelWidth: Math.round(
        (image.paintedWidth > 0 ? image.paintedWidth : image.implicitWidth) * root.zoomScale)
    readonly property int displayPixelHeight: Math.round(
        (image.paintedHeight > 0 ? image.paintedHeight : image.implicitHeight) * root.zoomScale)
    readonly property string resolutionText: {
        if (!root.imageReady)
            return Language.text("无图像")
        if (root.hasOriginalPixelSize)
            return root.originalPixelWidth + " × " + root.originalPixelHeight
        if (root.displayPixelWidth <= 0 || root.displayPixelHeight <= 0)
            return Language.text("无图像")
        return Language.text("显示尺寸") + " " + root.displayPixelWidth
                + " × " + root.displayPixelHeight
    }
    readonly property string resolutionTooltip: {
        if (!root.imageReady)
            return ""
        return root.hasOriginalPixelSize
                ? Language.text("原图分辨率")
                : Language.text("无法读取原图尺寸，此处为显示尺寸")
    }
    readonly property string scriptErrorText: root.windowScriptEngine
        ? String(root.windowScriptEngine.lastError || "") : ""
    readonly property string imageErrorText: root.imageFailed
        ? Language.text("图像加载失败") : ""
    readonly property string errorDetailText: {
        if (!root.imageFailed)
            return root.scriptErrorText
        const sourceError = root.imageErrorText + "\n" + root.resultImageUrlText
        return root.scriptErrorText === "" ? sourceError
            : root.scriptErrorText + "\n\n" + sourceError
    }
    readonly property string secondaryText: {
        if (root.scriptErrorText !== "")
            return root.scriptErrorText.trim().split(/\r\n|[\n\r\u2028\u2029]/, 1)[0]
        if (root.imageFailed)
            return root.imageErrorText
        return root.normalizedVerdict === "ok" ? Language.text("检测通过")
             : root.normalizedVerdict === "ng" ? Language.text("检测不合格")
             : Language.text("等待运行")
    }

    onErrorDetailTextChanged: {
        if (root.errorDetailText === "")
            (errorDetailLoader.item as Popup)?.close()
    }
    onVisibleChanged: {
        if (!root.visible)
            (errorDetailLoader.item as Popup)?.close()
    }

    signal focusRequested()
    signal editorVisibilityChanged(bool open)

    function clampZoom(value) {
        return Math.max(root.minimumZoom, Math.min(root.maximumZoom, Number(value)))
    }

    function zoomTo(nextScale, anchorX, anchorY) {
        const target = root.clampZoom(nextScale)
        const oldScale = root.zoomScale
        if (Math.abs(target - oldScale) < 0.001)
            return
        const ax = anchorX === undefined ? imageArea.width / 2 : Number(anchorX)
        const ay = anchorY === undefined ? imageArea.height / 2 : Number(anchorY)
        imgContainer.x = ax - (ax - imgContainer.x) * (target / oldScale)
        imgContainer.y = ay - (ay - imgContainer.y) * (target / oldScale)
        root.zoomScale = target
    }

    function zoomBy(factor) {
        root.zoomTo(root.zoomScale * Number(factor))
    }

    function resetView() {
        root.zoomScale = 1.0
        imgContainer.x = 0
        imgContainer.y = 0
    }

    Component.onCompleted: Logger.setStatus("图像窗口 "
                                            + (root.windowIndex !== null ? root.windowIndex + 1 : "")
                                            + " 初始化完成")

    Rectangle {
        id: frame
        anchors.fill: parent
        color: Theme.panel
        radius: Theme.cardRadius
        border.width: 1
        border.color: (frameHover.hovered || root.activeFocus)
                      ? Theme.borderStrong : Theme.border
        clip: true

        Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

        HoverHandler {
            id: frameHover
            cursorShape: Qt.ArrowCursor
        }

        Rectangle {
            id: frameHeader
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 34
            color: Theme.header

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 1
                color: Theme.border
            }

            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 2
                visible: root.windowIndex !== null
                color: Theme.accent
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 9
                anchors.rightMargin: 6
                spacing: 7

                Rectangle {
                    Layout.preferredWidth: 26
                    Layout.preferredHeight: 20
                    radius: Theme.radiusSmall
                    color: root.windowIndex !== null ? Theme.accentSoft : Theme.surfaceMuted
                    border.width: 1
                    border.color: root.windowIndex !== null
                                  ? Theme.accentLine : Theme.border

                    Label {
                        anchors.centerIn: parent
                        text: root.frameNumber
                        color: root.windowIndex !== null
                               ? Theme.accentBright : Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.4
                    }
                }

                Label {
                    Layout.fillWidth: true
                    text: Language.text(root.windowTitle)
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTable
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.1
                    elide: Text.ElideRight
                }

                Rectangle {
                    Layout.preferredWidth: 24
                    Layout.preferredHeight: 24
                    radius: Theme.controlRadius
                    visible: root.showFocusButton
                    color: focusHover.containsMouse
                           ? Theme.accentSoft
                           : Qt.rgba(Theme.accentSoft.r, Theme.accentSoft.g, Theme.accentSoft.b, 0)

                    Behavior on color { ColorAnimation { duration: Theme.motionFast } }

                    FluentIcon {
                        anchors.centerIn: parent
                        width: 13
                        height: 13
                        name: "expand"
                        color: focusHover.containsMouse ? Theme.accentBright : Theme.textMuted

                        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
                    }

                    MouseArea {
                        id: focusHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.focusRequested()
                    }
                }

                Rectangle {
                    objectName: "imageConfigButton"
                    Layout.preferredWidth: 24
                    Layout.preferredHeight: 24
                    radius: Theme.controlRadius
                    visible: root.showConfigButton
                    color: configHover.containsMouse
                           ? Theme.accentSoft
                           : Qt.rgba(Theme.accentSoft.r, Theme.accentSoft.g, Theme.accentSoft.b, 0)

                    Behavior on color { ColorAnimation { duration: Theme.motionFast } }

                    FluentIcon {
                        anchors.centerIn: parent
                        width: 13
                        height: 13
                        name: "settings"
                        color: configHover.containsMouse ? Theme.accentBright : Theme.textMuted

                        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
                    }

                    MouseArea {
                        id: configHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: algorithmDialog.open()
                    }
                }
            }
        }

        Item {
            id: imageArea
            objectName: "imageArea"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: frameHeader.bottom
            anchors.bottom: frameFooter.top
            clip: true

            Rectangle {
                anchors.fill: parent
                color: Theme.mediaBg
            }

            Item {
                id: emptyLayer
                anchors.fill: parent
                visible: !root.imageReady
                readonly property real reticleSize: Math.max(48, Math.min(width, height) * 0.34)

                TechnicalGrid {
                    anchors.fill: parent
                    background: Theme.imageCanvas
                    gridSize: 24
                    majorEvery: 4
                    showGrid: true
                    showAxes: true
                    showReticle: true
                    showCornerMarks: true
                    showRulers: true
                    gridOpacity: Theme.darkMode ? 0.62 : 0.55
                    axisColor: Theme.border
                    accentColor: root.imageFailed ? Theme.danger : Theme.accent
                    reticleSize: emptyLayer.reticleSize
                    reticleOpacity: 0.94
                }

                Rectangle {
                    visible: emptyLayer.width >= 180 && emptyLayer.height >= 84
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.margins: 10
                    width: frameTagRow.implicitWidth + 16
                    height: 22
                    radius: Theme.controlRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.lineSoft
                    opacity: 0.94

                    Row {
                        id: frameTagRow
                        anchors.centerIn: parent
                        spacing: 6

                        Rectangle {
                            width: 5
                            height: 5
                            anchors.verticalCenter: parent.verticalCenter
                            color: root.imageFailed ? Theme.danger : Theme.accent
                        }

                        Label {
                            text: Language.text("帧") + " " + root.frameNumber
                            color: Theme.textSecondary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.8
                        }
                    }
                }

                Rectangle {
                    visible: emptyLayer.width >= 210 && emptyLayer.height >= 84
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    width: signalTagRow.implicitWidth + 16
                    height: 22
                    radius: Theme.controlRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.lineSoft
                    opacity: 0.94

                    Row {
                        id: signalTagRow
                        anchors.centerIn: parent
                        spacing: 6

                        Rectangle {
                            width: 5
                            height: 5
                            anchors.verticalCenter: parent.verticalCenter
                            color: "transparent"
                            border.width: 1
                            border.color: root.imageFailed ? Theme.danger : Theme.textMuted
                        }

                        Label {
                            text: root.emptySignalText
                            color: root.imageFailed ? Theme.danger : Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.8
                        }
                    }
                }

                ColumnLayout {
                    visible: emptyLayer.height >= 120
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: Math.min(
                        Math.round(emptyLayer.reticleSize * 0.5) + 20,
                        Math.round(emptyLayer.height * 0.30))
                    width: Math.min(Math.max(0, emptyLayer.width - 32), 240)
                    spacing: 3

                    Label {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: root.imageFailed
                              ? root.imageErrorText
                              : Language.text("等待图像输入")
                        color: root.imageFailed ? Theme.danger : Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTable
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Label {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        visible: !root.imageFailed
                        text: Language.text("等待运行")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    visible: !root.imageFailed && emptyLayer.width >= 240
                             && emptyLayer.height >= 120
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    anchors.margins: 10
                    width: coordinateRow.implicitWidth + 14
                    height: 22
                    radius: Theme.controlRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.lineSoft
                    opacity: 0.9

                    Row {
                        id: coordinateRow
                        anchors.centerIn: parent
                        spacing: 6

                        Label {
                            text: "X —"
                            color: Theme.textSecondary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            font.letterSpacing: 0.5
                        }

                        Rectangle {
                            width: 1
                            height: 10
                            anchors.verticalCenter: parent.verticalCenter
                            color: Theme.border
                        }

                        Label {
                            text: "Y —"
                            color: Theme.textSecondary
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            font.letterSpacing: 0.5
                        }
                    }
                }
            }

            Item {
                id: imgContainer
                width: parent.width
                height: parent.height

                transform: Scale {
                    origin.x: 0
                    origin.y: 0
                    xScale: root.zoomScale
                    yScale: root.zoomScale
                }

                Image {
                    id: image
                    objectName: "resultImage"
                    anchors.fill: parent
                    source: root.resultImageSource
                    fillMode: Image.PreserveAspectFit
                    cache: false
                    asynchronous: true
                    sourceSize.width: Math.max(1, Math.round(width))
                    sourceSize.height: Math.max(1, Math.round(height))
                    visible: root.imageReady
                }
            }

            MouseArea {
                id: mouseArea
                anchors.fill: parent
                hoverEnabled: true

                property real lastX: 0
                property real lastY: 0
                property bool dragging: false

                onPressed: function(mouse) {
                    lastX = mouse.x
                    lastY = mouse.y
                    dragging = true
                }
                onPositionChanged: function(mouse) {
                    if (!dragging)
                        return
                    imgContainer.x += mouse.x - lastX
                    imgContainer.y += mouse.y - lastY
                    lastX = mouse.x
                    lastY = mouse.y
                }
                onReleased: dragging = false
                onWheel: function(wheel) {
                    wheel.accepted = true
                    var factor = wheel.angleDelta.y > 0 ? 1.1 : 0.9
                    root.zoomTo(root.zoomScale * factor, wheel.x, wheel.y)
                }
                onDoubleClicked: root.resetView()
            }

            Rectangle {
                id: viewerToolbar
                objectName: "imageViewerToolbar"
                visible: root.showViewerControls
                z: 3
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 7
                width: viewerControls.implicitWidth + 6
                height: 30
                radius: Theme.controlRadius
                color: Theme.overlay
                border.width: 1
                border.color: Theme.border

                RowLayout {
                    id: viewerControls
                    anchors.centerIn: parent
                    spacing: 0

                    FluentButton {
                        objectName: "imageZoomOutButton"
                        compact: true
                        kind: "subtle"
                        iconName: "minus"
                        label: ""
                        Layout.preferredWidth: 26
                        Layout.preferredHeight: 26
                        available: root.zoomScale > root.minimumZoom + 0.001
                        onClicked: root.zoomBy(0.8)
                        ToolTip.visible: hovered
                        ToolTip.delay: 450
                        ToolTip.text: Language.text("缩小")
                    }

                    FluentButton {
                        objectName: "imageZoomResetButton"
                        visible: imageArea.width >= 220
                        compact: true
                        kind: "subtle"
                        label: root.zoomPercent + "%"
                        Layout.preferredHeight: 26
                        Accessible.name: Language.text("恢复视图到 100%")
                        onClicked: root.resetView()
                        ToolTip.visible: hovered
                        ToolTip.delay: 450
                        ToolTip.text: Language.text("恢复到 100%")
                    }

                    FluentButton {
                        objectName: "imageZoomInButton"
                        compact: true
                        kind: "subtle"
                        iconName: "plus"
                        label: ""
                        Layout.preferredWidth: 26
                        Layout.preferredHeight: 26
                        available: root.zoomScale < root.maximumZoom - 0.001
                        onClicked: root.zoomBy(1.25)
                        ToolTip.visible: hovered
                        ToolTip.delay: 450
                        ToolTip.text: Language.text("放大")
                    }

                    FluentButton {
                        objectName: "imageFitButton"
                        visible: imageArea.width < 220
                        compact: true
                        kind: "subtle"
                        iconName: "refresh"
                        label: ""
                        Layout.preferredWidth: 26
                        Layout.preferredHeight: 26
                        onClicked: root.resetView()
                        ToolTip.visible: hovered
                        ToolTip.delay: 450
                        ToolTip.text: Language.text("适应窗口并重置视图")
                    }
                }
            }
        }

        Rectangle {
            id: frameFooter
            objectName: "imageFooter"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 32
            color: Theme.header

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: 1
                color: Theme.border
            }

            RowLayout {
                anchors.fill: parent
                spacing: 0

                Rectangle {
                    Layout.fillHeight: true
                    Layout.preferredWidth: Math.max(58, verdictLabel.implicitWidth + 22)
                    color: root.verdictFill
                    clip: true

                    Behavior on color { ColorAnimation { duration: Theme.motionNormal } }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        width: 3
                        color: root.verdictAccent

                        Behavior on color { ColorAnimation { duration: Theme.motionNormal } }
                    }

                    Rectangle {
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        width: 1
                        color: Theme.border
                    }

                    Label {
                        id: verdictLabel
                        anchors.centerIn: parent
                        text: root.verdictText
                        color: root.verdictAccent
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.6

                        Behavior on color { ColorAnimation { duration: Theme.motionNormal } }
                    }
                }

                AbstractButton {
                    id: imageStatusArea
                    objectName: "imageStatusArea"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredHeight: 26
                    Layout.alignment: Qt.AlignVCenter
                    padding: 0
                    horizontalPadding: Theme.spacingSm
                    enabled: imageStatusArea.hasDetail
                    hoverEnabled: imageStatusArea.hasDetail
                    focusPolicy: Qt.StrongFocus

                    readonly property bool hasDetail: root.errorDetailText !== ""

                    Accessible.role: imageStatusArea.hasDetail ? Accessible.Button : Accessible.NoRole
                    Accessible.name: root.secondaryText
                    Accessible.description: imageStatusArea.hasDetail
                        ? Language.text("点击查看完整信息") : ""
                    Accessible.onPressAction: imageStatusArea.openDetail()

                    function openDetail() {
                        if (imageStatusArea.hasDetail)
                            errorDetailLoader.active = true
                    }

                    onClicked: imageStatusArea.openDetail()
                    Keys.onReturnPressed: imageStatusArea.openDetail()
                    Keys.onEnterPressed: imageStatusArea.openDetail()

                    HoverHandler {
                        enabled: imageStatusArea.hasDetail
                        cursorShape: Qt.PointingHandCursor
                    }

                    ToolTip {
                        visible: imageStatusArea.hovered && imageStatusArea.hasDetail
                        delay: 450
                        text: Language.text("点击查看完整信息")
                    }

                    background: Rectangle {
                        radius: Theme.controlRadius
                        color: imageStatusArea.hovered ? Theme.hover : "transparent"
                        border.width: imageStatusArea.visualFocus ? Theme.focusRingWidth : 0
                        border.color: Theme.focusRingOuter
                    }

                    contentItem: RowLayout {
                        spacing: Theme.spacingXs

                        Label {
                            objectName: "imageStatusSummary"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: root.secondaryText
                            textFormat: Text.PlainText
                            maximumLineCount: 1
                            wrapMode: Text.NoWrap
                            elide: Text.ElideRight
                            color: root.secondaryColor
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption

                            Behavior on color { ColorAnimation { duration: Theme.motionNormal } }
                        }

                        FluentIcon {
                            visible: imageStatusArea.hasDetail
                            Layout.preferredWidth: 12
                            Layout.preferredHeight: 12
                            name: "chevronUp"
                            color: Theme.textMuted
                            Accessible.ignored: true
                        }
                    }
                }

                Rectangle {
                    visible: root.width >= 230
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 14
                    color: Theme.lineSoft
                }

                Label {
                    objectName: "imageResolutionLabel"
                    Layout.leftMargin: 8
                    Layout.rightMargin: 9
                    text: root.resolutionText
                    color: root.imageReady ? Theme.data : Theme.textMuted
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontCaption
                    horizontalAlignment: Text.AlignRight
                    HoverHandler { id: resolutionHover }
                    ToolTip.visible: resolutionHover.hovered
                    ToolTip.delay: 450
                    ToolTip.text: root.resolutionTooltip
                }
            }
        }
    }

    Loader {
        id: errorDetailLoader
        active: false
        onLoaded: (item as Popup).open()

        sourceComponent: Popup {
            id: errorDetailPopup
            objectName: "imageErrorDetailPopup"
            anchors.centerIn: Overlay.overlay
            width: Math.min(500, (Overlay.overlay?.width ?? 500) - 24)
            focus: true
            padding: Theme.spacingMd
            closePolicy: Popup.CloseOnPressOutside
            onOpened: errorText.forceActiveFocus()
            onClosed: errorDetailLoader.active = false

            background: Rectangle {
                color: Theme.surfaceRaised
                radius: Theme.dialogRadius
                border.width: 1
                border.color: Theme.borderStrong
            }

            contentItem: ColumnLayout {
                spacing: Theme.spacingSm

                Keys.onShortcutOverride: function(event) {
                    if (event.key === Qt.Key_Escape)
                        event.accepted = true
                }
                Keys.onEscapePressed: errorDetailPopup.close()

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingSm

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("错误详情")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTable
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    FluentButton {
                        compact: true
                        kind: "subtle"
                        iconName: "close"
                        Accessible.name: Language.text("关闭")
                        onClicked: errorDetailPopup.close()
                    }
                }

                ScrollView {
                    id: errorScroll
                    objectName: "imageErrorDetailScroll"
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(184,
                        Math.max(36, errorText.contentHeight + errorText.topPadding
                                 + errorText.bottomPadding),
                        Math.max(36, (Overlay.overlay?.height ?? 300) - 86))
                    clip: true
                    contentWidth: availableWidth
                    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                    ScrollBar.vertical: FluentScrollBar { }

                    function scrollPage(direction) {
                        const view = errorScroll.contentItem as Flickable
                        if (!view)
                            return
                        view.contentY = Math.max(0, Math.min(
                            view.contentHeight - view.height,
                            view.contentY + direction * view.height))
                    }

                    TextArea {
                        id: errorText
                        objectName: "imageErrorDetailText"
                        text: root.errorDetailText
                        textFormat: TextEdit.PlainText
                        readOnly: true
                        selectByMouse: true
                        wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                        color: Theme.textPrimary
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontCaption
                        padding: Theme.spacingSm
                        rightPadding: Theme.spacingLg
                        Keys.onPressed: function(event) {
                            if (event.key !== Qt.Key_PageUp && event.key !== Qt.Key_PageDown)
                                return
                            errorScroll.scrollPage(event.key === Qt.Key_PageUp ? -1 : 1)
                            event.accepted = true
                        }
                        background: Rectangle {
                            color: Theme.canvas
                            radius: Theme.controlRadius
                            border.width: 1
                            border.color: Theme.border
                        }
                    }
                }
            }
        }
    }

    AlgorithmDialog {
        id: algorithmDialog
        scriptEngine: root.windowScriptEngine
        scriptManager: root.scriptManager
        currentIndex: root.windowIndex ?? 0
        cameraManager: root.cameraManager
        onEditorVisibilityChanged: function(open) {
            root.editorVisibilityChanged(open)
        }
    }
}
