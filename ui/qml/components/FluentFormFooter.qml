import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

// 表单底部操作条：左侧状态文字，右侧动作组，贴在表单底部。
Rectangle {
    id: root

    property string statusText: ""
    property string statusTone: "neutral" // neutral | success | warning | danger

    default property alias actions: actionRow.data

    readonly property color statusColor: {
        switch (statusTone) {
        case "success": return Theme.success
        case "warning": return Theme.warning
        case "danger": return Theme.danger
        default: return Theme.textMuted
        }
    }
    readonly property string markStatus: {
        switch (statusTone) {
        case "success": return "ok"
        case "warning": return "busy"
        case "danger": return "fault"
        default: return "idle"
        }
    }

    Layout.fillWidth: true
    implicitHeight: 44
    color: "transparent"

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: 1
        color: Theme.border
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 4
        anchors.rightMargin: 4
        spacing: 8

        FluentStateMark {
            Layout.alignment: Qt.AlignVCenter
            visible: root.statusText !== ""
            status: root.markStatus
            color: root.statusColor
            size: 8
        }

        Label {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            visible: root.statusText !== ""
            text: root.statusText
            color: root.statusColor
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            elide: Text.ElideRight
        }

        Item {
            Layout.fillWidth: root.statusText === ""
        }

        RowLayout {
            id: actionRow
            Layout.alignment: Qt.AlignVCenter | Qt.AlignRight
            spacing: 8
        }
    }
}
