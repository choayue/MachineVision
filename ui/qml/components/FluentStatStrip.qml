import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

// 遥测指标条：24px 等宽青色读数，11px 标签，1px 分隔线。
Rectangle {
    id: root

    property var model: []
    property int cellHeight: 56

    function toneColor(tone) {
        switch (String(tone || "")) {
        case "accent": return Theme.accentBright
        case "success": return Theme.success
        case "warning": return Theme.warning
        case "danger": return Theme.danger
        default: return Theme.data
        }
    }

    Layout.fillWidth: true
    implicitHeight: model.length > 0 ? cellHeight : 0
    visible: model.length > 0
    radius: Theme.cardRadius
    color: Theme.surface
    border.width: 1
    border.color: Theme.border
    clip: true

    RowLayout {
        anchors.fill: parent
        spacing: 0

        Repeater {
            model: root.model

            RowLayout {
                id: cell
                required property var modelData
                required property int index

                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                Rectangle {
                    Layout.preferredWidth: 1
                    Layout.fillHeight: true
                    Layout.topMargin: 10
                    Layout.bottomMargin: 10
                    visible: cell.index > 0
                    color: Theme.border
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.leftMargin: 14
                    Layout.rightMargin: 14
                    Layout.topMargin: 7
                    Layout.bottomMargin: 7
                    spacing: 0

                    Label {
                        Layout.fillWidth: true
                        text: cell.modelData && cell.modelData.value !== undefined
                              ? String(cell.modelData.value) : "—"
                        color: cell.modelData
                               ? root.toneColor(cell.modelData.tone)
                               : Theme.textPrimary
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontStat
                        font.weight: Font.DemiBold
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Theme.fontControl
                        elide: Text.ElideRight
                    }

                    Label {
                        Layout.fillWidth: true
                        text: cell.modelData && cell.modelData.label !== undefined
                              ? String(cell.modelData.label) : ""
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        font.letterSpacing: 0.4
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }
}
