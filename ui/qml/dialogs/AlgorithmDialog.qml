import QtQuick
import com.lcy.language
import com.lcy.theme
import com.lcy.core
import QtQuick.Controls
import "../pages"
import "../components"
pragma ComponentBehavior: Bound

// 运行界面图像窗口的脚本编辑器。
// 与全局脚本共用控制台、变量和断点能力，但额外提供单工具视觉工具台和批量图片。
Popup {
    id: root

    signal editorVisibilityChanged(bool open)

    // 统一浮层过渡：淡入 + 上浮 + 轻微放大
    FluentPopupTransition {
        id: popupTransition
        target: root
        riseDistance: 14
    }
    enter: popupTransition.enterTransition
    exit: popupTransition.exitTransition

    anchors.centerIn: Overlay.overlay
    width: Math.min(1180, Math.max(560,
               (Overlay.overlay ? Overlay.overlay.width : 1280) * 0.76))
    height: Math.min(820, Math.max(440,
                (Overlay.overlay ? Overlay.overlay.height : 800) * 0.86))
    focus: true
    // Escape 由内部脚本编辑器统一处理，保证未保存修改先确认再关闭。
    closePolicy: Popup.NoAutoClose
    modal: true
    padding: 0

    property int currentIndex: 0
    property var scriptEngine: null
    property var scriptManager: null
    property var cameraManager: null

    onOpened: {
        editor.loadCurrentScript(false)
        Logger.setStatus(Language.text("窗口脚本") + " " + (currentIndex + 1))
    }
    onVisibleChanged: root.editorVisibilityChanged(visible)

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

    contentItem: Rectangle {
        color: Theme.canvas
        radius: Theme.dialogRadius
        border.width: 1
        border.color: Theme.borderStrong

        ScriptPage {
            id: editor
            anchors.fill: parent
            anchors.margins: 1
            scriptMode: "window"
            showCloseButton: true
            scriptManager: root.scriptManager
            scriptEngine: root.scriptEngine
            scriptEngineIndex: root.currentIndex
            cameraManager: root.cameraManager
            onCloseRequested: root.close()
        }
    }
}
