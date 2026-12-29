import QtQuick
import QtQuick.Controls
import com.lcy.theme
pragma ComponentBehavior: Bound

// 分节标题：卡片内 13px DemiBold 层级，与面板标题共用一套字阶。
Label {
    color: Theme.textPrimary
    font.family: Theme.fontFamily
    font.pixelSize: Theme.fontControl
    font.weight: Font.DemiBold
    font.letterSpacing: 0.4
}
