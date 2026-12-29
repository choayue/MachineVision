import QtQuick
import QtQuick.Controls
import com.lcy.theme
pragma ComponentBehavior: Bound

// 表单字段标签：多数页面使用的统一样式（11px、次要色、中等字重、垂直居中）。
Label {
    color: Theme.textSecondary
    font.family: Theme.fontFamily
    font.pixelSize: Theme.fontCaption
    font.weight: Font.Medium
    font.letterSpacing: 0.2
    verticalAlignment: Text.AlignVCenter
}
