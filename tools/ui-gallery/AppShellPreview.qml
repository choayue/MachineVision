import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
import com.lcy.authManager
import "../../ui/qml/components"
import "../../ui/qml/pages"

// 完整应用外壳预览，用于刷新 docs/images/navigation-sidebar-*.png。
// Main.qml 需要 main.cpp 注入 initialPageIndex 才能跳过登录，
// uiShot 不提供该 context property，因此这里直接复用同一套外壳组件。
// Root is an Item so uiShot wraps it and `--light` / `--english` still apply.
Rectangle {
    id: root

    color: Theme.canvas

    property bool collapsed: false

    RowLayout {
        anchors.fill: parent
        spacing: 0

        NavigationSidebar {
            id: navigationSidebar
            collapsed: root.collapsed
            currentPage: 0
            activeRecipeName: "默认配方"
            Layout.preferredWidth: navigationSidebar.preferredWidth
            Layout.fillHeight: true
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            color: Theme.canvas
            border.width: 1
            border.color: Theme.border
            clip: true

            RunPage {
                anchors.fill: parent
            }
        }
    }

    Component.onCompleted: AuthManager.login("admin", "admin")
}
