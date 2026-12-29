import QtQuick
import com.lcy.theme
import "."

// uiShot 夹具：窄屏浅色英文的阻塞项与确认按钮可达性。
Item {
    width: 600
    height: 720

    OcrLanguagePackFixture {
        anchors.fill: parent
        mode: "blocked"
    }
}
