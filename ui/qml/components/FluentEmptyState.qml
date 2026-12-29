import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

// Fluent 空状态：图标 + 主文案 + 补充说明 + 可选引导动作。
// 用于列表为空、搜索无结果等场景，替代裸灰文字，让空白区也可读。
ColumnLayout {
    id: root

    property string iconName: "info"
    property string title: ""
    property string description: ""
    property string actionText: ""
    property bool actionVisible: actionText !== ""
    signal actionTriggered()

    opacity: 0

    spacing: Theme.spacingSm
    Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
    Layout.fillHeight: false

    function playEntry() {
        if (!Theme.motionEnabled) {
            entryAnimation.stop()
            root.opacity = 1
            badgeLift.y = 0
            return
        }
        entryAnimation.restart()
    }

    onVisibleChanged: {
        if (visible) {
            playEntry()
        } else {
            entryAnimation.stop()
            root.opacity = 0
        }
    }
    Component.onCompleted: {
        if (visible)
            playEntry()
    }

    ParallelAnimation {
        id: entryAnimation
        NumberAnimation {
            target: root
            property: "opacity"
            from: 0
            to: 1
            duration: Theme.motionNormal
            easing.type: Theme.easingEnter
        }
        NumberAnimation {
            target: badgeLift
            property: "y"
            from: 3
            to: 0
            duration: Theme.motionNormal
            easing.type: Theme.easingEnter
        }
    }

    FluentIconBadge {
        iconName: root.iconName
        tone: "neutral"
        size: 36
        Layout.alignment: Qt.AlignHCenter
        transform: Translate { id: badgeLift; y: 3 }
    }

    Label {
        Layout.alignment: Qt.AlignHCenter
        Layout.topMargin: Theme.spacingXs
        visible: root.title !== ""
        text: root.title
        color: Theme.textPrimary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontBody
        font.weight: Font.DemiBold
        horizontalAlignment: Text.AlignHCenter
    }

    Label {
        Layout.alignment: Qt.AlignHCenter
        Layout.fillWidth: true
        Layout.maximumWidth: 320
        visible: root.description !== ""
        text: root.description
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontCaption
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
    }

    // 空状态里的动作是「命令入口」而非可忽略的粗体字：安全橙文字 +
    // 指向箭头 + 常驻 1px 下划线，hover 时抬起底色并加亮，键盘焦点可达。
    Button {
        id: actionButton
        visible: root.actionVisible
        enabled: visible
        Layout.alignment: Qt.AlignHCenter
        Layout.topMargin: Theme.spacingSm
        implicitWidth: actionRow.implicitWidth + 20
        implicitHeight: 30
        padding: 0
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        text: root.actionText
        Accessible.role: Accessible.Button
        Accessible.name: root.actionText

        readonly property bool actionHighlighted: hovered || visualFocus

        contentItem: RowLayout {
            id: actionRow
            spacing: 6

            Label {
                text: root.actionText
                color: actionButton.actionHighlighted ? Theme.accentHover : Theme.accent
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                font.weight: Font.DemiBold
                font.letterSpacing: 0.2

                Behavior on color { ColorAnimation { duration: Theme.motionFast } }
            }
            FluentIcon {
                name: "chevronUp"
                rotation: 90
                color: actionButton.actionHighlighted ? Theme.accentHover : Theme.accent
                Layout.preferredWidth: 12
                Layout.preferredHeight: 12
                Layout.alignment: Qt.AlignVCenter

                Behavior on color { ColorAnimation { duration: Theme.motionFast } }
            }
        }

        background: Rectangle {
            radius: Theme.controlRadius
            color: actionButton.down ? Theme.accentSoft
                   : actionButton.hovered ? Theme.accentSoft
                   : Qt.rgba(Theme.accentSoft.r, Theme.accentSoft.g, Theme.accentSoft.b, 0)
            border.width: 0

            Behavior on color { ColorAnimation { duration: Theme.motionFast } }

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: 2
                anchors.rightMargin: 2
                height: 1
                color: actionButton.actionHighlighted ? Theme.accent : Theme.accentLine

                Behavior on color { ColorAnimation { duration: Theme.motionFast } }
            }

            Rectangle {
                anchors.fill: parent
                anchors.margins: -3
                radius: Theme.controlRadius + 2
                color: "transparent"
                visible: actionButton.visualFocus
                border.width: Theme.focusRingWidth
                border.color: Theme.focusRingOuter
            }
        }

        onClicked: root.actionTriggered()
    }
}
