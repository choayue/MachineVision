import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
pragma ComponentBehavior: Bound

Item {
    id: root

    property bool arrayEnabled: false
    property int pointCount: 0

    signal fieldEdited(string field, var value)
    signal editRequested()

    implicitHeight: frame.height

    Rectangle {
        id: frame
        width: root.width
        height: contentLayout.implicitHeight + 22
        color: Theme.surface
        radius: Theme.cardRadius
        border.width: 1
        border.color: root.arrayEnabled ? Theme.accentLine : Theme.border

        ColumnLayout {
            id: contentLayout
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                // 标题与状态上下排列：窄属性栏 + 英文标签时并排会把状态文字挤到
                // 标题上，垂直排列后两种语言都能完整显示（必要时省略）。
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("阵列拍照")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontBody
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Label {
                        Layout.fillWidth: true
                        text: root.arrayEnabled
                              ? (root.pointCount > 0
                                 ? root.pointCount + Language.text(" 个点位")
                                 : Language.text("尚未生成点位"))
                              : Language.text("未启用")
                        color: root.arrayEnabled ? Theme.accentBright : Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideRight
                    }
                }

                FluentSwitch {
                    Layout.preferredWidth: 42
                    Layout.preferredHeight: 22
                    Layout.alignment: Qt.AlignVCenter
                    checked: root.arrayEnabled
                    onToggled: root.fieldEdited("enabled", checked)
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 34
                visible: root.arrayEnabled
                radius: Theme.controlRadius
                color: Theme.accentSoft
                border.color: Theme.accentLine
                border.width: 1

                Label {
                    anchors.centerIn: parent
                    text: root.pointCount > 0 ? Language.text("编辑 XYZ 点位和拍照顺序") : Language.text("生成 XYZ 阵列点位")
                    color: Theme.accentBright
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: editHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.editRequested()
                }
            }
        }
    }
}
