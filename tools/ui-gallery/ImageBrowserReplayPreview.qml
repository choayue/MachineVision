import QtQuick
import "../../ui/qml/pages"

Window {
    width: 1280
    height: 800
    visible: true

    QtObject {
        id: mockScriptManager
        property int count: 3
        signal windowScriptFinished(int index, bool ok, var result, string error,
                                    string verdict, string imagePath)
        function createEngine() { count += 1 }
        function removeEngineAt(index) { if (index >= 0) count -= 1 }
    }

    ImageBrowserPage {
        anchors.fill: parent
        scriptManager: mockScriptManager
        Component.onCompleted: {
            const path = decodeURIComponent(String(
                Qt.resolvedUrl("../../tests/data/qr-machinevision.png")).replace(/^file:\/\//, ""))
            openFile(path)
            Qt.callLater(function() {
                scriptFiles = ["algo0.js", "algo1.js"]
                selectedScriptFile = "algo0.js"
            })
        }
    }
}
