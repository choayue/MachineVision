import QtQuick
import com.lcy.theme
import com.lcy.authManager
import "../../ui/qml/components"

Rectangle {
    id: window

    width: 300
    height: 800
    color: Theme.canvas

    property QtObject demoStore: QtObject {
        property bool enabled: true
        property bool connected: true
        property bool connecting: false
        property int pendingCount: 0
        property string statusText: ""
        property string lastError: ""
    }

    Component {
        id: expandedSidebar

        NavigationSidebar {
            collapsed: false
            currentPage: 5
            activeRecipeName: "默认配方"
            productionStore: window.demoStore
        }
    }

    Component {
        id: collapsedSidebar

        NavigationSidebar {
            collapsed: true
            currentPage: 5
            activeRecipeName: "默认配方"
            productionStore: window.demoStore
        }
    }

    Component.onCompleted: {
        AuthManager.login("admin", "admin")
        expandedLoader.active = true
        collapsedLoader.active = true
    }

    Row {
        x: 0
        y: 0
        spacing: 10

        Rectangle {
            width: 216
            height: 800
            color: Theme.header
            clip: true

            Loader {
                id: expandedLoader
                anchors.fill: parent
                active: false
                sourceComponent: expandedSidebar
            }
        }

        Rectangle {
            width: 64
            height: 800
            color: Theme.header
            clip: true

            Loader {
                id: collapsedLoader
                anchors.fill: parent
                active: false
                sourceComponent: collapsedSidebar
            }
        }
    }
}
