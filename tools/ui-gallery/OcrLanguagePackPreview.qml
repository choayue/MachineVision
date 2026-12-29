import QtQuick
import com.lcy.theme
import "."

// uiShot 夹具：已安装语言 + 来源 + 就绪预览。
Item {
    width: 1280
    height: 820

    OcrLanguagePackFixture {
        anchors.fill: parent
        mode: "preview"
    }
}
