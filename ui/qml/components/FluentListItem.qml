import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

// 两行列表项：状态形状 + 名称 + 标签，副标题使用等宽辅助信息。
// 视觉对齐参考稿的 .listitem：无外框、选中用左侧强调条，不堆叠图标徽章。
Rectangle {
    id: root

    property string title: ""
    property string subtitle: ""
    property string tagText: ""
    property string tagTone: "neutral"
    property string markStatus: ""
    property string tooltipText: ""
    property string trailingIconName: ""
    property int trailingIconRotation: 0
    property bool selected: false
    property bool enabledItem: true
    property bool interactive: true
    property bool compact: false

    signal activated()

    readonly property bool hovered: pointer.containsMouse && enabledItem

    implicitHeight: compact ? 38 : (subtitle !== "" ? 48 : 38)
    radius: Theme.controlRadius
    color: selected ? Theme.selection
                    : hovered ? Theme.hover
                              : Qt.rgba(Theme.hover.r, Theme.hover.g, Theme.hover.b, 0)
    border.width: activeFocus ? 2 : 0
    border.color: activeFocus ? Theme.focusRingOuter : "transparent"
    opacity: enabledItem ? 1.0 : 0.56

    activeFocusOnTab: interactive && enabledItem
    Accessible.role: Accessible.Button
    Accessible.name: title
    Accessible.description: subtitle
    Accessible.onPressAction: {
        if (interactive && enabledItem)
            root.activated()
    }

    Keys.onReturnPressed: {
        if (interactive && enabledItem)
            root.activated()
    }
    Keys.onSpacePressed: {
        if (interactive && enabledItem)
            root.activated()
    }

    Behavior on color { ColorAnimation { duration: Theme.motionFast } }

    Rectangle {
        anchors.left: parent.left
        anchors.leftMargin: 2
        anchors.verticalCenter: parent.verticalCenter
        width: 3
        height: 16
        radius: 1.5
        color: Theme.accentBright
        opacity: root.selected ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: Theme.motionFast
                                             easing.type: Theme.easingEnter } }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 10
        spacing: 8

        FluentStateMark {
            visible: root.markStatus !== ""
            Layout.alignment: Qt.AlignVCenter
            status: root.markStatus
            size: 9
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Label {
                    Layout.fillWidth: true
                    text: root.title
                    color: root.selected ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontControl
                    font.weight: root.selected ? Font.DemiBold : Font.Medium
                    elide: Text.ElideRight
                }

                FluentTag {
                    visible: root.tagText !== ""
                    text: root.tagText
                    tone: root.tagTone
                }
            }

            Label {
                Layout.fillWidth: true
                visible: root.subtitle !== ""
                text: root.subtitle
                color: Theme.textMuted
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontCaption
                elide: Text.ElideMiddle
            }
        }

        FluentIcon {
            visible: root.trailingIconName !== ""
            name: root.trailingIconName
            rotation: root.trailingIconRotation
            color: root.hovered ? Theme.textSecondary : Theme.textMuted
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredWidth: 12
            Layout.preferredHeight: 12
        }
    }

    MouseArea {
        id: pointer
        anchors.fill: parent
        enabled: root.interactive && root.enabledItem
        hoverEnabled: true
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: {
            root.forceActiveFocus()
            root.activated()
        }
    }

    ToolTip.visible: pointer.containsMouse && root.tooltipText !== ""
    ToolTip.text: root.tooltipText
    ToolTip.delay: 500
}
