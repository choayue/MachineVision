import QtQuick
import com.lcy.theme
import "../../ui/qml/pages"

Window {
    width: 1280
    height: 800
    visible: true
    color: Theme.canvas

    ScriptPage {
        id: page
        anchors.fill: parent
        scriptMode: "global"
        Component.onCompleted: {
            setScriptText("function run() {\n"
                          + "    var image = capture('camera1')\n"
                          + "    var stats = grayStats(image, roi(80, 60, 320, 240))\n"
                          + "    setResult('mean', stats.mean)\n"
                          + "}")
            syncBaseline()
            beginRunRecord()
            lastApiProfile = [
                { name: "grayStats", calls: 4, totalMs: 3, minMs: 0, maxMs: 2, averageMs: 0.75 },
                { name: "capture", calls: 1, totalMs: 14, minMs: 14, maxMs: 14, averageMs: 14.0 },
                { name: "setResult", calls: 1, totalMs: 0, minMs: 0, maxMs: 0, averageMs: 0.0 }
            ]
            recordRunCompleted(true, "执行完成", "OK",
                               "", { mean: 128.4 }, "")
            beginRunRecord()
            applyErrorFromMessage("Line 2, column 5: ReferenceError: capture is not defined")
            lastApiProfile = [
                { name: "capture", calls: 1, totalMs: 12, minMs: 12, maxMs: 12, averageMs: 12.0 }
            ]
            recordRunCompleted(false, "执行失败", "",
                               "Line 2, column 5: ReferenceError: capture is not defined",
                               null, "")
            Qt.callLater(openRunHistoryPopup)
        }
    }
}
