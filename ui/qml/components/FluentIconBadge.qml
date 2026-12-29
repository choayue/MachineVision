import QtQuick
import com.lcy.theme
pragma ComponentBehavior: Bound

// Industrial instrument tile: hard 1px corner, tone-tinted fill and crisp
// 1px tone hairline. Use once in each page header; rows and panels rely on
// type weight, not nested icon badges.
Rectangle {
    id: root

    property string iconName: ""
    property string tone: "accent" // accent | success | warning | danger | neutral
    property int size: 40
    property int iconSize: Math.round(size * 0.46)
    property bool filled: false

    readonly property color toneColor: {
        switch (tone) {
        case "success": return Theme.success
        case "warning": return Theme.warning
        case "danger": return Theme.danger
        case "neutral": return Theme.textSecondary
        default: return Theme.accentBright
        }
    }
    readonly property color softColor: {
        switch (tone) {
        case "success": return Theme.successSoft
        case "warning": return Theme.warningSoft
        case "danger": return Theme.dangerSoft
        case "neutral": return Theme.surfaceMuted
        default: return Theme.accentTint
        }
    }
    readonly property color outlineColor: {
        if (filled)
            return toneColor
        if (tone === "neutral")
            return Theme.borderStrong
        return Qt.rgba(toneColor.r, toneColor.g, toneColor.b, Theme.darkMode ? 0.5 : 0.42)
    }

    implicitWidth: size
    implicitHeight: size
    radius: Math.min(Theme.cardRadius, Math.round(size * 0.2))
    color: filled ? toneColor : softColor
    border.width: 1
    border.color: outlineColor

    Behavior on color { ColorAnimation { duration: Theme.motionFast } }
    Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

    FluentIcon {
        anchors.centerIn: parent
        width: root.iconSize
        height: root.iconSize
        name: root.iconName
        color: root.filled ? Theme.textOnAccent : root.toneColor
        strokeWidth: 1.9
        Accessible.ignored: true
    }
}
