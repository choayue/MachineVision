import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
pragma ComponentBehavior: Bound

// 启动/退出遮罩：显示进度环、状态文字和进度条。
// 启动时盖在登录页/工作区上方，关闭时作为资源回收提示。
Item {
    id: root

    property string title: "MachineVision"
    property string status: ""
    property real progress: 0
    property bool closing: false

    anchors.fill: parent
    visible: progress < 1 || closing
    z: 2000

    Rectangle {
        anchors.fill: parent
        color: Theme.canvasDeep
    }

    // 拦截输入：遮罩期间禁止操作下层界面（启动/关闭流程不应可交互）
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        hoverEnabled: true
        preventStealing: true
        onWheel: wheel.accepted = true
    }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(360, parent.width - 48)
        height: loadingColumn.implicitHeight + 48
        radius: Theme.dialogRadius
        color: Theme.panel
        border.width: 1
        border.color: Theme.border

        ColumnLayout {
            id: loadingColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: 24
            spacing: 10

            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 36
                Layout.preferredHeight: 36
                radius: Theme.controlRadius
                color: Theme.accent

                Label {
                    anchors.centerIn: parent
                    text: "MV"
                    color: Theme.textOnAccent
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontControl
                    font.weight: Font.Bold
                }
            }

            Label {
                Layout.alignment: Qt.AlignHCenter
                text: root.title
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
            }

            Label {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignHCenter
                horizontalAlignment: Text.AlignHCenter
                text: root.status
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTable
                lineHeight: 17
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WordWrap
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.topMargin: 2
                Layout.preferredHeight: 3
                radius: 1.5
                color: Theme.surfaceMuted

                Rectangle {
                    width: parent.width * Math.max(0, Math.min(1, root.progress))
                    height: parent.height
                    radius: parent.radius
                    color: root.closing ? Theme.danger : Theme.accent
                    Behavior on width {
                        NumberAnimation {
                            duration: Theme.motionFast
                            easing.type: Theme.easingEnter
                        }
                    }
                }
            }

            Label {
                Layout.alignment: Qt.AlignHCenter
                text: Math.round(root.progress * 100) + "%"
                color: Theme.data
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontCaption
            }
        }
    }

}
