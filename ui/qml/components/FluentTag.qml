import QtQuick
import QtQuick.Controls
import com.lcy.theme
pragma ComponentBehavior: Bound

// 紧凑分类标签：硬边 1px 描边，仅表达静态分类或结果，不替代带形状编码的 FluentStatusPill。
Rectangle {
    id: root

    property string text: ""
    property string tone: "neutral" // neutral | accent | success | warning | danger
    property bool mono: false

    readonly property color toneColor: {
        switch (tone) {
        case "accent": return Theme.accentBright
        case "success": return Theme.success
        case "warning": return Theme.warning
        case "danger": return Theme.danger
        default: return Theme.textSecondary
        }
    }
    readonly property color toneFill: {
        switch (tone) {
        case "accent": return Theme.accentSoft
        case "success": return Theme.successSoft
        case "warning": return Theme.warningSoft
        case "danger": return Theme.dangerSoft
        default: return Theme.surfaceMuted
        }
    }

    implicitWidth: label.implicitWidth + 10
    implicitHeight: 18
    visible: text !== ""
    radius: Theme.radiusSmall
    color: toneFill
    border.width: 1
    border.color: tone === "accent" ? Theme.accentLine
                : tone === "success" ? Qt.rgba(Theme.success.r, Theme.success.g, Theme.success.b, 0.42)
                : tone === "warning" ? Qt.rgba(Theme.warning.r, Theme.warning.g, Theme.warning.b, 0.42)
                : tone === "danger" ? Qt.rgba(Theme.danger.r, Theme.danger.g, Theme.danger.b, 0.42)
                : Theme.border

    Behavior on color { ColorAnimation { duration: Theme.motionNormal } }
    Behavior on border.color { ColorAnimation { duration: Theme.motionNormal } }

    Label {
        id: label
        anchors.centerIn: parent
        text: root.text
        color: root.toneColor
        font.family: root.mono ? Theme.fontFamilyMono : Theme.fontFamily
        font.pixelSize: Theme.fontCaption
        font.weight: Font.DemiBold
        font.letterSpacing: 0.2

        Behavior on color { ColorAnimation { duration: Theme.motionNormal } }
    }
}
