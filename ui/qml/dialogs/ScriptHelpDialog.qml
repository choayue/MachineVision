import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.algorithmManager
import com.lcy.language
import com.lcy.theme
import "../components"
pragma ComponentBehavior: Bound

// 脚本函数提示：只列出 MachineVision 自己提供的全局函数，不列 JS 内置函数。
Popup {
    id: root

    property string query: ""

    modal: true
    padding: 0
    width: 720
    height: 560
    anchors.centerIn: Overlay.overlay
    closePolicy: Popup.CloseOnEscape

    // 统一浮层过渡：淡入 + 上浮 + 轻微放大
    FluentPopupTransition {
        id: popupTransition
        target: root
        riseDistance: 14
    }
    enter: popupTransition.enterTransition
    exit: popupTransition.exitTransition

    ScriptReference { id: reference }

    // 缓存过滤结果，避免每个 delegate 都重算整个列表（O(n²)）
    readonly property var filtered: filteredEntries()

    function filteredEntries() {
        var all = reference.functions()
        var text = root.query.trim().toLowerCase()
        if (text === "")
            return all
        var result = []
        for (var i = 0; i < all.length; ++i) {
            var item = all[i]
            if ((item.name + " " + item.signature + " " + item.description + " " + item.category)
                    .toLowerCase().indexOf(text) >= 0)
                result.push(item)
        }
        return result
    }

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.color: Theme.borderStrong
        border.width: 1
    }
    // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
    FluentElevation {
        level: "overlay"
        target: root
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 18
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            FluentIconBadge {
                iconName: "functions"
                size: 38
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Label {
                    text: Language.text("脚本函数提示")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                Label {
                    text: Language.text("以下是可以直接在脚本中调用的 MachineVision 函数；JS 内置函数不在此列出。")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "close"
                onClicked: root.close()
            }
        }

        FluentTextField {
            Layout.fillWidth: true
            placeholderText: Language.text("搜索函数名、参数或用途…")
            text: root.query
            onTextEdited: root.query = text
        }

        FluentInfoBar {
            Layout.fillWidth: true
            severity: "info"
            title: Language.text("窗口脚本生产字段")
            message: Language.text("状态机驱动的窗口脚本返回 { fields: { 字段名: 值 } } 可写入当前工件模板；字段仍由模板校验。")
            closable: false
        }

        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

        ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            ScrollBar.vertical: FluentScrollBar { }

            ListView {
                id: functionList
                width: parent.width
                model: root.filtered
                spacing: 3
                clip: true

                delegate: ColumnLayout {
                    id: functionRow
                    required property var modelData
                    required property int index

                    width: ListView.view.width
                    spacing: 3

                    Label {
                        Layout.fillWidth: true
                        visible: functionRow.index === 0
                                 || root.filtered[functionRow.index - 1].category
                                    !== functionRow.modelData.category
                        text: functionRow.modelData.category
                        color: Theme.accentBright
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                        topPadding: 6
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: functionContent.implicitHeight + 16
                        radius: Theme.controlRadius
                        color: functionHover.containsMouse ? Theme.hover : Theme.surface
                        border.width: 1
                        border.color: functionHover.containsMouse ? Theme.borderStrong : Theme.border

                        ColumnLayout {
                            id: functionContent
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 3

                            Label {
                                text: functionRow.modelData.signature
                                color: Theme.textPrimary
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontBody
                                font.weight: Font.DemiBold
                            }
                            Label {
                                Layout.fillWidth: true
                                text: functionRow.modelData.description
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.WordWrap
                            }
                        }

                        MouseArea {
                            id: functionHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.ArrowCursor
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: Language.text("共 ") + root.filtered.length + Language.text(" 个函数")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
            }
            FluentButton {
                label: Language.text("关闭")
                onClicked: root.close()
            }
        }
    }
}
