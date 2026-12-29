import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
pragma ComponentBehavior: Bound

// 唯一的外观与交互设置入口。主题模式、强调色和动效开关都在这里修改并即时持久化。
Popup {
    id: root
    objectName: "settingsDialog"

    readonly property var accentLabels: ({
        "orange": Language.text("安全橙"),
        "cyan": Language.text("仪表青"),
        "blue": Language.text("信号蓝"),
        "green": Language.text("运行绿"),
        "violet": Language.text("协作紫")
    })
    // 仅记录本次会话中最近一次写入的真实结果，不在打开时预先承诺已落盘
    property bool persistenceFailed: false
    property bool persistenceSaved: false
    readonly property string persistenceText: persistenceFailed
        ? Language.text("无法写入本机设置，仅本次会话生效")
        : persistenceSaved ? Language.text("已保存到本机")
                           : Language.text("更改即时生效")
    readonly property color persistenceColor: persistenceFailed ? Theme.danger
        : persistenceSaved ? Theme.success : Theme.textMuted
    readonly property string persistenceMark: persistenceFailed ? "fault"
        : persistenceSaved ? "ok" : "idle"

    function recordPersistence(ok) {
        root.persistenceFailed = ok !== true
        root.persistenceSaved = ok === true
    }

    function applyDarkMode(enabled) {
        recordPersistence(Theme.setDarkMode(enabled))
    }

    function applyAccent(key) {
        recordPersistence(Theme.setAccent(key))
    }

    function applyMotionScale(enabled) {
        recordPersistence(Theme.setMotionScale(enabled))
    }

    modal: true
    padding: 0
    width: Math.min(720, (Overlay.overlay ? Overlay.overlay.width : 1280) - 32)
    height: Math.min(520, (Overlay.overlay ? Overlay.overlay.height : 800) - 32)
    anchors.centerIn: Overlay.overlay
    closePolicy: Popup.CloseOnEscape
    focus: true

    FluentPopupTransition {
        id: popupTransition
        target: root
        riseDistance: 12
    }
    enter: popupTransition.enterTransition
    exit: popupTransition.exitTransition

    component AccentOption: AbstractButton {
        id: option

        required property string accentId
        required property string accentLabel
        readonly property bool selectedAccent: Theme.accentKey === accentId

        implicitWidth: 120
        implicitHeight: 62
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        Accessible.role: Accessible.RadioButton
        Accessible.name: accentLabel
        Accessible.description: selectedAccent ? Language.text("当前强调色") : ""
        Accessible.onPressAction: clicked()

        onClicked: root.applyAccent(accentId)

        background: Rectangle {
            radius: Theme.controlRadius
            color: option.selectedAccent ? Theme.accentSoft
                                           : option.hovered ? Theme.hover : Theme.surface
            border.width: option.selectedAccent ? 2 : 1
            border.color: option.selectedAccent ? Theme.accentBright
                                                : option.hovered ? Theme.borderStrong
                                                                 : Theme.border

            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
            Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 3
                height: 10
                radius: 1
                color: Theme.accentPreview(option.accentId)
            }

            Rectangle {
                anchors.fill: parent
                anchors.margins: -3
                radius: parent.radius + 3
                color: "transparent"
                visible: option.visualFocus
                border.width: Theme.focusRingWidth
                border.color: Theme.focusRingOuter
            }
        }

        contentItem: Item {
            RowLayout {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: 9
                anchors.rightMargin: 7
                anchors.bottomMargin: 8
                spacing: 4

                Label {
                    Layout.fillWidth: true
                    text: option.accentLabel
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTable
                    font.weight: option.selectedAccent ? Font.DemiBold : Font.Normal
                    elide: Text.ElideRight
                }

                FluentIcon {
                    visible: option.selectedAccent
                    Layout.preferredWidth: 13
                    Layout.preferredHeight: 13
                    name: "check"
                    color: Theme.accentBright
                    Accessible.ignored: true
                }
            }
        }
    }

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.color: Theme.borderStrong
        border.width: 1
    }

    FluentElevation {
        level: "overlay"
        target: root
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 18
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            FluentIconBadge {
                iconName: "settings"
                size: 38
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Label {
                    Layout.fillWidth: true
                    text: Language.text("设置")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("外观与交互")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                }
            }

            FluentButton {
                objectName: "settingsCloseButton"
                compact: true
                kind: "subtle"
                iconName: "close"
                label: ""
                ToolTip.visible: hovered
                ToolTip.text: Language.text("关闭")
                ToolTip.delay: 350
                Accessible.name: Language.text("关闭")
                onClicked: root.close()
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            color: Theme.panel
            radius: Theme.cardRadius
            border.width: 1
            border.color: Theme.border

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 12

                Label {
                    text: Language.text("主题模式")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.7
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    FluentButton {
                        objectName: "settingsDarkThemeButton"
                        Layout.preferredWidth: 108
                        compact: true
                        kind: "secondary"
                        selected: Theme.darkMode
                        iconName: "moon"
                        label: Language.text("深色")
                        Accessible.name: Language.text("深色主题")
                        onClicked: root.applyDarkMode(true)
                    }
                    FluentButton {
                        objectName: "settingsLightThemeButton"
                        Layout.preferredWidth: 108
                        compact: true
                        kind: "secondary"
                        selected: !Theme.darkMode
                        iconName: "sun"
                        label: Language.text("浅色")
                        Accessible.name: Language.text("浅色主题")
                        onClicked: root.applyDarkMode(false)
                    }
                    Item { Layout.fillWidth: true }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Theme.border
                }

                Label {
                    text: Language.text("强调色")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.7
                }

                Flow {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 62
                    spacing: 8

                    Repeater {
                        model: Theme.accentOptions

                        AccentOption {
                            required property string modelData
                            objectName: "settingsAccent_" + modelData
                            accentId: modelData
                            accentLabel: root.accentLabels[modelData] || modelData
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Theme.border
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("界面动效")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                            font.weight: Font.Medium
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.text("关闭后过渡即时完成，不影响设备运行。")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }
                    }

                    FluentSwitch {
                        objectName: "settingsMotionSwitch"
                        checked: Theme.motionEnabled
                        onToggled: root.applyMotionScale(checked)
                        Accessible.name: Language.text("界面动效")
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            FluentStateMark {
                objectName: "settingsPersistMark"
                Layout.alignment: Qt.AlignVCenter
                status: root.persistenceMark
                color: root.persistenceColor
                size: 8
            }

            Label {
                objectName: "settingsPersistStatus"
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: root.persistenceText
                color: root.persistenceColor
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                elide: Text.ElideRight
                HoverHandler { id: persistHover }
                ToolTip.visible: persistHover.hovered
                ToolTip.delay: 450
                ToolTip.text: root.persistenceText
            }

            FluentButton {
                id: doneButton
                objectName: "settingsDoneButton"
                compact: true
                kind: "primary"
                label: Language.text("完成")
                onClicked: root.close()
            }
        }
    }

    onOpened: {
        root.persistenceFailed = false
        root.persistenceSaved = false
        Qt.callLater(function() {
            if (root.visible)
                doneButton.forceActiveFocus()
        })
    }
}
