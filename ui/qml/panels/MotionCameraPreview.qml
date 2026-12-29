pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"

// 运动页的只读相机监看：直接使用已连接相机，不承载任何相机参数配置。
// 预览帧走 CameraManager 的共享 ImageProvider，离页或销毁时停止本组件持有的定时器。
Rectangle {
    id: root
    objectName: "motionCameraPreview"

    property var cameraManager: null
    property bool active: true
    property bool live: true
    property string selectedCamera: ""
    property string activeCamera: ""
    property var activePreviewManager: null
    property bool previewActive: false
    property int previewSequence: 0
    property int cameraRevision: 0
    property string previewError: ""
    property string frameTimeText: "--:--:--"

    signal cameraPageRequested()

    implicitWidth: 0
    implicitHeight: 0

    readonly property var cameraNames: {
        cameraRevision
        var names = []
        if (!cameraManager || typeof cameraManager.cameraNames !== "function")
            return names
        var source = cameraManager.cameraNames()
        for (var i = 0; source && i < source.length; ++i)
            names.push(String(source[i]))
        return names
    }
    readonly property var selectedCameraInfo: {
        cameraRevision
        if (!cameraManager || selectedCamera === ""
                || typeof cameraManager.cameraInfo !== "function")
            return ({})
        return cameraManager.cameraInfo(selectedCamera) || ({})
    }
    readonly property bool cameraConnected: selectedCameraInfo.connected === true
    readonly property bool imageFailed: previewImage.status === Image.Error
    readonly property string previewState: {
        if (selectedCamera === "" || cameraNames.length === 0)
            return "empty"
        if (!cameraConnected)
            return "offline"
        if (previewError !== "" || imageFailed)
            return "error"
        if (previewSequence === 0)
            return live ? "loading" : "frozen"
        return live ? "live" : "frozen"
    }
    readonly property string stateText: {
        switch (previewState) {
        case "live": return Language.text("实时")
        case "frozen": return Language.text("已冻结")
        case "loading": return Language.text("加载中")
        case "error": return Language.text("预览失败")
        case "offline": return Language.text("相机未连接")
        default: return Language.text("暂无可用相机")
        }
    }
    readonly property string stateShape: {
        switch (previewState) {
        case "live": return "run"
        case "frozen": return "warning"
        case "loading": return "busy"
        case "error": return "fault"
        case "offline": return "offline"
        default: return "idle"
        }
    }
    readonly property string buttonLabel: {
        if (previewState === "error")
            return Language.text("重试")
        return live ? Language.text("冻结") : Language.text("实时")
    }
    readonly property string buttonIcon: {
        if (previewState === "error")
            return "refresh"
        return live ? "pause" : "run"
    }

    color: Theme.panel
    radius: Theme.cardRadius
    border.width: 1
    border.color: Theme.border
    clip: true

    function reloadCameras() {
        var names = []
        if (cameraManager && typeof cameraManager.cameraNames === "function") {
            var raw = cameraManager.cameraNames()
            for (var i = 0; raw && i < raw.length; ++i)
                names.push(String(raw[i]))
        }

        var connectedName = ""
        for (var j = 0; j < names.length; ++j) {
            var info = cameraManager && typeof cameraManager.cameraInfo === "function"
                    ? cameraManager.cameraInfo(names[j]) || ({}) : ({})
            if (info.connected === true) {
                connectedName = names[j]
                break
            }
        }

        var previous = selectedCamera
        var next = previous
        if (next === "" || names.indexOf(next) < 0) {
            next = connectedName !== "" ? connectedName
                   : (names.length > 0 ? names[0] : "")
        } else if (connectedName !== "" && previous !== connectedName) {
            var previousInfo = cameraManager
                    && typeof cameraManager.cameraInfo === "function"
                    ? cameraManager.cameraInfo(previous) || ({}) : ({})
            if (previousInfo.connected !== true)
                next = connectedName
        }
        if (next !== selectedCamera)
            selectedCamera = next
        cameraRevision += 1
        syncPreview()
    }

    function stopPreview() {
        if (previewActive && activeCamera !== "" && activePreviewManager
                && typeof activePreviewManager.stopPreview === "function")
            activePreviewManager.stopPreview(activeCamera)
        previewActive = false
        activeCamera = ""
        activePreviewManager = null
    }

    function syncPreview() {
        var shouldRun = active && live && cameraConnected && selectedCamera !== ""
        if (shouldRun) {
            if (previewActive && activeCamera === selectedCamera)
                return
            stopPreview()
            if (cameraManager && typeof cameraManager.startPreview === "function") {
                cameraManager.startPreview(selectedCamera, 100)
                activePreviewManager = cameraManager
                activeCamera = selectedCamera
                previewActive = true
                previewError = ""
            }
            return
        }
        stopPreview()
    }

    function toggleLive() {
        if (previewState === "error") {
            previewError = ""
            previewSequence = 0
            live = true
            syncPreview()
            return
        }
        live = !live
    }

    function resetFrame() {
        previewSequence = 0
        frameTimeText = "--:--:--"
    }

    onActiveChanged: syncPreview()
    onLiveChanged: syncPreview()
    onCameraManagerChanged: {
        stopPreview()
        selectedCamera = ""
        resetFrame()
        previewError = ""
        reloadCameras()
    }
    onCameraConnectedChanged: {
        if (!cameraConnected) {
            stopPreview()
            resetFrame()
            previewError = ""
        }
        syncPreview()
    }
    onSelectedCameraChanged: {
        stopPreview()
        resetFrame()
        previewError = ""
        cameraRevision += 1
        syncPreview()
    }

    Component.onCompleted: reloadCameras()
    Component.onDestruction: stopPreview()

    Connections {
        target: root.cameraManager

        function onCamerasChanged() {
            root.reloadCameras()
        }

        function onCameraStateChanged(name) {
            if (name !== root.selectedCamera)
                return
            root.cameraRevision += 1
            if (!root.cameraConnected) {
                root.stopPreview()
                root.resetFrame()
                root.previewError = ""
            }
            root.syncPreview()
        }

        function onPreviewFrameReady(name, sequence) {
            if (!root.previewActive || name !== root.selectedCamera)
                return
            root.previewSequence = Number(sequence)
            root.frameTimeText = Qt.formatTime(new Date(), "HH:mm:ss")
            root.previewError = ""
        }

        function onPreviewFailed(name, error) {
            if (!root.previewActive || name !== root.selectedCamera)
                return
            root.stopPreview()
            root.previewError = error !== "" ? error : Language.text("预览失败")
            root.live = false
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 8
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            Layout.fillHeight: false
            spacing: 6

            Label {
                Layout.fillWidth: true
                text: Language.text("相机预览")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTable
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }

            FluentComboBox {
                visible: root.cameraNames.length > 1
                Layout.preferredWidth: 116
                Layout.minimumWidth: 88
                Layout.maximumWidth: 116
                Layout.preferredHeight: 28
                compact: true
                model: root.cameraNames
                currentIndex: Math.max(0, root.cameraNames.indexOf(root.selectedCamera))
                onActivated: root.selectedCamera = currentText
                Accessible.name: Language.text("选择预览相机")
            }

            FluentButton {
                objectName: "motionCameraLiveButton"
                visible: root.cameraConnected
                compact: true
                kind: root.live ? "secondary" : "subtle"
                iconName: root.buttonIcon
                label: root.buttonLabel
                available: root.cameraConnected
                onClicked: root.toggleLive()
            }
        }

        Rectangle {
            id: viewport
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 72
            color: Theme.editor
            radius: Theme.controlRadius
            border.width: 1
            border.color: Theme.border
            clip: true

            Image {
                id: previewImage
                objectName: "motionCameraPreviewImage"
                anchors.fill: parent
                anchors.margins: 2
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                cache: false
                source: root.previewSequence > 0 && root.selectedCamera !== ""
                        ? "image://camera-preview/"
                          + encodeURIComponent(root.selectedCamera)
                          + "?v=" + root.previewSequence
                        : ""
                sourceSize.width: Math.max(1, Math.round(viewport.width * 1.25))
                sourceSize.height: Math.max(1, Math.round(viewport.height * 1.25))
            }

            FluentStatusPill {
                z: 2
                visible: root.previewState !== "empty"
                         && root.previewState !== "offline"
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.margins: 6
                status: root.stateShape
                text: root.stateText
            }

            Rectangle {
                z: 2
                visible: root.previewSequence > 0
                         && root.previewState !== "empty"
                         && root.previewState !== "offline"
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                anchors.margins: 6
                width: frameMeta.implicitWidth + 12
                height: 22
                radius: Theme.controlRadius
                color: Theme.surfaceRaised
                border.width: 1
                border.color: Theme.border

                Label {
                    id: frameMeta
                    anchors.centerIn: parent
                    text: root.selectedCamera + " · #"
                          + String(root.previewSequence) + " · "
                          + root.frameTimeText
                    color: Theme.textSecondary
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontMicro
                }
            }

            RowLayout {
                anchors.centerIn: parent
                visible: root.previewState === "loading"
                spacing: 8

                FluentProgressRing {
                    Layout.preferredWidth: 18
                    Layout.preferredHeight: 18
                    indeterminate: true
                }
                Label {
                    text: Language.text("加载中")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                }
            }

            Rectangle {
                anchors.fill: parent
                visible: root.previewState === "empty"
                         || root.previewState === "offline"
                         || root.previewState === "error"
                         || root.previewState === "frozen" && root.previewSequence === 0
                color: Theme.editor

                ColumnLayout {
                    anchors.centerIn: parent
                    width: Math.max(0, parent.width - 20)
                    spacing: 4

                    Label {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.stateText
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTable
                        font.weight: Font.DemiBold
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: root.previewState === "empty"
                                 || root.previewState === "offline"
                                 || root.previewState === "error"
                        text: {
                            if (root.previewState === "error")
                                return root.previewError !== "" ? root.previewError
                                       : Language.text("图像加载失败")
                            if (root.previewState === "frozen")
                                return ""
                            return Language.text("请先在相机页连接相机")
                        }
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }

                    FluentButton {
                        visible: root.previewState === "empty"
                                 || root.previewState === "offline"
                        Layout.alignment: Qt.AlignHCenter
                        compact: true
                        kind: "subtle"
                        iconName: "camera"
                        label: Language.text("打开相机页")
                        onClicked: root.cameraPageRequested()
                    }
                }
            }
        }
    }
}
