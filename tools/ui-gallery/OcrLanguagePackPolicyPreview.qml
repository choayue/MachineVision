import QtQuick
import com.lcy.theme
import "."

// uiShot 夹具：来源/信任/限制与扩展 JSON 配置区（滚动到底）。
Item {
    width: 600
    height: 720

    OcrLanguagePackFixture {
        anchors.fill: parent
        mode: "policy"
    }
}
