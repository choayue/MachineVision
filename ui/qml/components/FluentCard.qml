import QtQuick
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

// Industrial panel: flat graphite surface, crisp 1px hairline and 2px corners.
// Children are placed in a vertical layout with compact 12px padding.
Rectangle {
    id: root

    property int padding: 12
    property int contentSpacing: 10
    property bool interactive: false
    property bool elevated: false
    property bool accented: false
    property string tone: "default" // default | subtle | accent
    property string variant: "flat" // flat | outlined
    property alias contentItem: contentColumn

    readonly property bool hovered: hoverHandler.hovered
    readonly property color baseColor: {
        if (tone === "subtle")
            return Theme.surface
        if (tone === "accent")
            return Theme.accentSoft
        return Theme.panel
    }

    default property alias contentData: contentColumn.data

    implicitWidth: contentColumn.implicitWidth + padding * 2
    implicitHeight: contentColumn.implicitHeight + padding * 2
    radius: Theme.cardRadius
    color: interactive && hovered ? Theme.cardHover : baseColor
    border.width: 1
    border.color: accented ? Theme.accent
                : interactive && hovered ? Theme.accentLine
                : variant === "outlined" ? Theme.borderStrong
                : Theme.border

    Behavior on color { ColorAnimation { duration: Theme.motionFast } }
    Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

    // 交互卡片只做底色与描边反馈，不在控制台界面里漂浮放大。

    HoverHandler {
        id: hoverHandler
        enabled: root.interactive
        cursorShape: root.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
    }

    ColumnLayout {
        id: contentColumn
        x: root.padding
        y: root.padding
        width: Math.max(0, root.width - root.padding * 2)
        spacing: root.contentSpacing
    }
}
