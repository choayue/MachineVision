import QtQuick
import com.lcy.theme
import "../../ui/qml/pages"

Window {
    width: 1280
    height: 800
    visible: true
    color: Theme.canvas

    ScriptPage {
        anchors.fill: parent
        Component.onCompleted: {
            setScriptText("var img = capture('camera1')\n"
                          + "breakpoint('line 2')\n"
                          + "var code = decodeBarcode(img, roi(0, 0, img.width, img.height), 'QRCode')\n"
                          + "addInspectionItem('条码', code.text, '', code.ok)")
            consoleText = "13:20:01 [INFO] 开始执行\n"
                        + "13:20:01 [INFO] MACHINEVISION-QR-42\n"
                        + "13:20:02 [INFO] 判定: OK\n"
                        + "13:20:02 [INFO] 结果: {\"text\":\"MACHINEVISION-QR-42\"}\n"
            lastRunStatus = "执行完成"
            lastElapsedMs = 146
            variableSnapshot = {
                "answer": 42,
                "settings": { "mode": "A", "exposureUs": 3000 },
                "barcode": "MACHINEVISION-QR-42"
            }
            Qt.callLater(function() { openVariableInspector() })
        }
    }
}
