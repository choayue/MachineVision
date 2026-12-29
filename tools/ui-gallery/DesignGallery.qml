import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
import "../../ui/qml/components"

// Development-only Industrial Control Room visual language gallery. Not part of the app module.
// QT_QPA_PLATFORM=offscreen ./build/uiShot tools/ui-gallery/DesignGallery.qml out.png 1280x820 [--light]
Rectangle {
    id: root

    color: Theme.header

    Rectangle {
        anchors.fill: parent
        anchors.margins: 10
        radius: Theme.heroRadius
        color: Theme.canvas
        border.width: 1
        border.color: Theme.border
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 26
            spacing: 18

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                FluentIconBadge {
                    iconName: "settings"
                    size: 40
                    Layout.alignment: Qt.AlignVCenter
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Label {
                        text: "工业控制台组件画廊"
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontPageTitle
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.2
                    }
                    Label {
                        text: "石墨表层 · 安全橙交互 · 青色遥测 · 1px 硬边"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTable
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 104
                    Layout.preferredHeight: 28
                    radius: Theme.radiusSmall
                    color: Theme.accentTint
                    border.width: 1
                    border.color: Theme.accentLine

                    Label {
                        anchors.centerIn: parent
                        text: Theme.darkMode ? "深色主题" : "浅色主题"
                        color: Theme.accentBright
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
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
                Layout.fillHeight: true
                spacing: 14

                ColumnLayout {
                    Layout.preferredWidth: 430
                    Layout.fillHeight: true
                    spacing: 12

                    FluentCard {
                        Layout.fillWidth: true
                        padding: 18
                        contentSpacing: 12

                        Label {
                            text: "按钮"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSubtitle
                            font.weight: Font.DemiBold
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingSm
                            FluentButton { label: "主要"; kind: "primary"; iconName: "run" }
                            FluentButton { label: "次要"; iconName: "settings" }
                            FluentButton { label: "危险"; kind: "danger"; iconName: "stop" }
                            FluentButton { label: "轻量"; kind: "subtle"; iconName: "refresh" }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingSm
                            FluentButton { label: "选中"; selected: true }
                            FluentButton { label: "禁用"; available: false }
                            FluentButton { label: "紧凑"; compact: true; iconName: "plus" }
                        }
                    }

                    FluentCard {
                        Layout.fillWidth: true
                        padding: 18
                        contentSpacing: 10

                        Label {
                            text: "输入与选择"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSubtitle
                            font.weight: Font.DemiBold
                        }
                        FluentTextField {
                            Layout.fillWidth: false
                            Layout.preferredWidth: Theme.fieldMediumWidth
                            Layout.maximumWidth: Theme.fieldMediumWidth
                            placeholderText: "相机名称"
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingSm
                            FluentComboBox {
                                Layout.preferredWidth: Theme.fieldShortWidth
                                model: ["Mono8", "RGB8", "BayerRG8"]
                            }
                            FluentSpinBox {
                                Layout.preferredWidth: Theme.fieldNumericWidth
                                from: 0
                                to: 1000
                                value: 120
                            }
                            Item { Layout.fillWidth: true }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingLg
                            FluentCheckBox { text: "记忆布局"; checked: true }
                            FluentCheckBox { text: "离线模式" }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingLg
                            FluentSwitch { text: "自动曝光"; checked: true }
                            FluentSwitch { text: "保存原图" }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingLg
                            FluentRadioButton { text: "连续采集"; checked: true }
                            FluentRadioButton { text: "软触发" }
                        }
                    }

                    FluentCard {
                        Layout.fillWidth: true
                        padding: 18
                        contentSpacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            Label {
                                Layout.fillWidth: true
                                text: "滑块与进度"
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSubtitle
                                font.weight: Font.DemiBold
                            }
                            FluentProgressRing { value: 0.72; diameter: 34 }
                            FluentProgressRing { indeterminate: true; diameter: 24 }
                        }
                        FluentSlider {
                            Layout.fillWidth: true
                            from: 0
                            to: 100
                            value: 35
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 12

                    FluentStatStrip {
                        cellHeight: 52
                        model: [
                            { label: "已检", value: "128" },
                            { label: "OK", value: "124", tone: "success" },
                            { label: "NG", value: "4", tone: "danger" },
                            { label: "周期", value: "42.6 ms" }
                        ]
                    }

                    FluentCard {
                        Layout.fillWidth: true
                        padding: 18
                        contentSpacing: 12

                        FluentPageHeader {
                            title: "相机工作台"
                            subtitle: "把采集预览、参数修改与诊断状态集中在同一工作区"
                            iconName: "camera"
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            FluentIconBadge { iconName: "camera"; size: 38 }
                            FluentIconBadge { iconName: "scripts"; tone: "accent"; size: 38 }
                            FluentIconBadge { iconName: "run"; tone: "success"; size: 38 }
                            FluentIconBadge { iconName: "warning"; tone: "warning"; size: 38 }
                            FluentIconBadge { iconName: "error"; tone: "danger"; size: 38 }
                            FluentIconBadge { iconName: "settings"; tone: "neutral"; size: 38 }
                            Item { Layout.fillWidth: true }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingSm
                            FluentStatusPill { status: "run"; text: "运行中" }
                            FluentStatusPill { status: "busy"; text: "等待" }
                            FluentStatusPill { status: "fault"; text: "故障" }
                            Item { Layout.fillWidth: true }
                            FluentTag { text: "PLC-01"; mono: true }
                            FluentTag { text: "生产"; tone: "accent" }
                        }
                    }

                    FluentCard {
                        Layout.fillWidth: true
                        padding: 18
                        contentSpacing: 10

                        Label {
                            text: "提示条"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSubtitle
                            font.weight: Font.DemiBold
                        }
                        FluentInfoBar {
                            Layout.fillWidth: true
                            severity: "info"
                            title: "提示"
                            message: "相机参数将在下次连接时生效。"
                        }
                        FluentInfoBar {
                            Layout.fillWidth: true
                            severity: "success"
                            message: "配方已发布。"
                        }
                        FluentInfoBar {
                            Layout.fillWidth: true
                            severity: "warning"
                            message: "曝光接近上限，图像可能过曝。"
                        }
                        FluentInfoBar {
                            Layout.fillWidth: true
                            severity: "error"
                            message: "采集超时：/dev/camera/0 未响应"
                        }
                    }

                    FluentCard {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        padding: 18
                        tone: "subtle"
                        contentSpacing: 10

                        Label {
                            text: "图标"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSubtitle
                            font.weight: Font.DemiBold
                        }
                        Flow {
                            Layout.fillWidth: true
                            spacing: 12

                            Repeater {
                                model: ["run", "stop", "pause", "refresh", "settings", "check", "plus", "minus",
                                        "close", "info", "warning", "error", "spinner", "users",
                                        "camera", "scripts", "state", "database", "motion", "plc"]
                                FluentIcon {
                                    required property string modelData
                                    name: modelData
                                    color: Theme.textSecondary
                                    width: 20
                                    height: 20
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
