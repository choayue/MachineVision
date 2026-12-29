import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

// Compact status pill: shape marker + short text + 1px status hairline.
// Pills are reserved for status labels; everything else stays hard-edged.
Rectangle {
    id: root

    property string status: "idle"
    property string text: ""

    readonly property bool active: status === "run" || status === "ok"
    readonly property bool failed: status === "fault"
    readonly property bool warning: status === "busy" || status === "warning"
    readonly property color markColor: failed ? Theme.danger
                                      : warning ? Theme.warning
                                      : active ? Theme.success : Theme.textSecondary
    readonly property color textColor: failed ? Theme.danger
                                     : warning ? Theme.warning
                                     : active ? Theme.success : Theme.textSecondary
    readonly property color fillColor: failed ? Theme.dangerSoft
                                     : warning ? Theme.warningSoft
                                     : active ? Theme.successSoft : Theme.surface
    readonly property color outlineColor: failed ? Qt.rgba(Theme.danger.r, Theme.danger.g, Theme.danger.b, 0.6)
                                        : warning ? Qt.rgba(Theme.warning.r, Theme.warning.g, Theme.warning.b, 0.6)
                                        : active ? Qt.rgba(Theme.success.r, Theme.success.g, Theme.success.b, 0.6)
                                        : Theme.border

    implicitHeight: 22
    implicitWidth: pillRow.implicitWidth + 14
    radius: height / 2
    color: fillColor
    border.width: 1
    border.color: outlineColor

    Behavior on color { ColorAnimation { duration: Theme.motionNormal } }
    Behavior on border.color { ColorAnimation { duration: Theme.motionNormal } }

    Accessible.role: Accessible.StaticText
    Accessible.name: text

    RowLayout {
        id: pillRow
        anchors.centerIn: parent
        spacing: 5

        FluentStateMark {
            status: root.status
            color: root.markColor
            size: 9
            pulse: root.warning

            Behavior on color { ColorAnimation { duration: Theme.motionNormal } }
        }

        Label {
            text: root.text
            color: root.textColor
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            font.weight: Font.DemiBold
            font.letterSpacing: 0.2

            Behavior on color { ColorAnimation { duration: Theme.motionNormal } }
        }
    }
}
