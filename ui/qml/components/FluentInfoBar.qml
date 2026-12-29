import QtQuick
import QtQuick.Controls
import com.lcy.theme
pragma ComponentBehavior: Bound

// Fluent InfoBar: an inline message band with severities info / success /
// warning / error. Anchors rather than layouts: the message must be able to
// wrap, and layout implicit widths would otherwise push past the band and clip.
// The owner controls visibility; the close button emits `closed`.
Rectangle {
    id: root

    property string severity: "info"        // info | success | warning | error
    property string title: ""
    property string message: ""
    property bool closable: true
    property bool showIcon: true

    readonly property bool isError: severity === "error"
    readonly property bool isWarning: severity === "warning"
    readonly property bool isSuccess: severity === "success"
    readonly property string iconName: isError ? "error"
                                             : isWarning ? "warning"
                                             : isSuccess ? "check" : "info"
    readonly property color accentColor: isError ? Theme.danger
                                       : isWarning ? Theme.warning
                                       : isSuccess ? Theme.success : Theme.data
    readonly property color edgeColor: Qt.rgba(accentColor.r, accentColor.g,
                                               accentColor.b, 0.55)

    signal closed()

    // 入场：下滑 + 淡入，让提示条出现更柔和
    opacity: 0
    transform: Translate { id: infoSlide; y: -6 }
    onVisibleChanged: {
        if (visible)
            infoAppear.restart()
    }
    Component.onCompleted: {
        if (visible)
            infoAppear.restart()
    }
    ParallelAnimation {
        id: infoAppear
        NumberAnimation { target: root; property: "opacity"; from: 0; to: 1
                          duration: Theme.motionNormal; easing.type: Theme.easingEnter }
        NumberAnimation { target: infoSlide; property: "y"; from: -6; to: 0
                          duration: Theme.motionNormal; easing.type: Theme.easingEnter }
    }

    implicitHeight: textColumn.implicitHeight + 20
    radius: Theme.controlRadius
    color: isError ? Theme.dangerSoft
                   : isWarning ? Theme.warningSoft
                   : isSuccess ? Theme.successSoft : Theme.dataSoft
    border.width: 1
    border.color: edgeColor
    Accessible.role: Accessible.AlertMessage
    Accessible.name: title !== "" ? title : message
    Accessible.description: title !== "" ? message : ""

    // 左侧 3px 严重度色条：工业仪表面板的硬边信号条，颜色之外仍有形状提示。
    Rectangle {
        x: 1
        y: 1
        width: 3
        height: parent.height - 2
        radius: Theme.radiusSmall
        color: root.accentColor
        Accessible.ignored: true
    }

    FluentIcon {
        id: icon
        x: 13
        y: 10
        width: 16
        height: 16
        visible: root.showIcon
        name: root.iconName
        strokeWidth: 1.6
        color: root.accentColor
    }

    FluentButton {
        id: closeButton
        width: 30
        height: 30
        anchors.right: parent.right
        anchors.rightMargin: 6
        anchors.top: parent.top
        anchors.topMargin: 2
        visible: root.closable
        kind: "subtle"
        iconName: "close"
        compact: true
        Accessible.name: qsTr("Dismiss message")
        onClicked: root.closed()
    }

    Column {
        id: textColumn
        anchors.left: root.showIcon ? icon.right : parent.left
        anchors.leftMargin: Theme.spacingMd
        anchors.right: root.closable ? closeButton.left : parent.right
        anchors.rightMargin: Theme.spacingMd
        anchors.top: parent.top
        anchors.topMargin: 10
        spacing: Theme.spacingXs

        Label {
            width: parent.width
            visible: root.title !== ""
            text: root.title
            color: Theme.textPrimary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontBodyLarge
            font.weight: Font.DemiBold
            lineHeight: Theme.lineHeightBodyLarge
            lineHeightMode: Text.FixedHeight
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        }

        Label {
            width: parent.width
            visible: root.message !== ""
            text: root.message
            color: Theme.textSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontBody
            lineHeight: Theme.lineHeightBody
            lineHeightMode: Text.FixedHeight
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        }
    }
}
