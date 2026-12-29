pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme

// 运行页结果流：默认显示全部结果，NG 行整行着色，底部空态给出下一步动作。
Item {
    id: root

    property var runner: null
    property var inspectionStore: null
    property string widgetTitle: ""
    property string widgetType: "table"
    property bool editMode: false
    property bool runAvailable: false
    property bool showHeaderCounts: true
    property bool onlyNg: false
    property int revision: 0

    signal runRequested()

    readonly property var results: runner && runner.scanResults ? runner.scanResults : []
    readonly property var allItems: inspectionStore && inspectionStore.items ? inspectionStore.items : []
    readonly property bool showingPoints: results.length > 0
    readonly property int totalCount: showingPoints ? results.length : allItems.length
    readonly property int okCount: {
        revision
        var source = showingPoints ? results : allItems
        var count = 0
        for (var i = 0; i < source.length; ++i)
            if (source[i] && source[i].ok === true)
                ++count
        return count
    }
    readonly property int ngCount: Math.max(0, totalCount - okCount)
    readonly property var filteredResults: {
        revision
        if (!onlyNg)
            return results
        var filtered = []
        for (var i = 0; i < results.length; ++i)
            if (results[i] && results[i].ok !== true)
                filtered.push(results[i])
        return filtered
    }
    readonly property var filteredItems: {
        revision
        if (!onlyNg)
            return allItems
        var filtered = []
        for (var i = 0; i < allItems.length; ++i)
            if (allItems[i] && allItems[i].ok !== true)
                filtered.push(allItems[i])
        return filtered
    }
    readonly property var displayModel: showingPoints ? filteredResults : filteredItems
    readonly property bool empty: displayModel.length === 0

    onNgCountChanged: {
        if (ngCount === 0)
            onlyNg = false
    }

    function pointItems(result) {
        if (result.items && result.items.length > 0)
            return result.items
        var matched = []
        for (var i = 0; i < allItems.length; ++i) {
            var item = allItems[i]
            if (String(item.pointId || "") === String(result.id || "")
                    && Number(item.pointIndex) === Number(result.index))
                matched.push(item)
        }
        return matched
    }

    function failingItems(result) {
        var items = pointItems(result)
        var failing = []
        for (var i = 0; i < items.length; ++i)
            if (items[i].ok !== true)
                failing.push(items[i])
        return failing
    }

    function failureText(result) {
        var fails = failingItems(result)
        if (fails.length > 0) {
            var parts = []
            for (var i = 0; i < fails.length; ++i) {
                var item = fails[i]
                parts.push(String(item.name || "") + "=" + String(item.value)
                           + (item.unit ? " " + item.unit : ""))
            }
            return parts.join(" · ")
        }
        if (result.error)
            return String(result.error)
        if (result.verdict)
            return Language.text("判定") + ": " + String(result.verdict)
        return Language.text("未记录具体失败项")
    }

    Connections {
        target: root.runner
        function onScanResultsChanged() { root.revision += 1 }
    }
    Connections {
        target: root.inspectionStore
        function onItemsChanged() { root.revision += 1 }
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.cardRadius
        color: Theme.panel
        border.width: 1
        border.color: Theme.border
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 9
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    Layout.preferredWidth: 2
                    Layout.preferredHeight: 13
                    Layout.alignment: Qt.AlignVCenter
                    color: Theme.data
                }

                Label {
                    Layout.fillWidth: true
                    text: root.showingPoints
                          ? Language.text("阵列穴位结果") : Language.text("运行数据")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontBody
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                Label {
                    visible: root.showHeaderCounts
                    text: Language.text("OK") + " " + root.okCount
                    color: Theme.success
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontCaption
                    font.weight: Font.DemiBold
                }

                Rectangle {
                    visible: root.showHeaderCounts
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 12
                    color: Theme.lineSoft
                }

                Label {
                    visible: root.showHeaderCounts
                    text: Language.text("NG") + " " + root.ngCount
                    color: root.ngCount > 0 ? Theme.danger : Theme.textMuted
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontCaption
                    font.weight: Font.DemiBold
                }

                FluentButton {
                    visible: root.ngCount > 0
                    compact: true
                    kind: "subtle"
                    label: Language.text("仅 NG")
                    selected: root.onlyNg
                    Layout.preferredHeight: 24
                    onClicked: root.onlyNg = !root.onlyNg
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Theme.lineSoft
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 22
                radius: Theme.radiusSmall
                color: Theme.tableHeader
                border.width: 1
                border.color: Theme.lineSoft

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 7
                    spacing: 6

                    Item { Layout.preferredWidth: 30 }

                    Label {
                        Layout.fillWidth: true
                        text: root.showingPoints
                              ? Language.text("点位") : Language.text("检测项")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.4
                        elide: Text.ElideRight
                    }

                    Label {
                        text: root.showingPoints
                              ? Language.text("判定") : Language.text("值")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.4
                        horizontalAlignment: Text.AlignRight
                    }
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                ListView {
                    id: resultList
                    anchors.fill: parent
                    clip: true
                    spacing: 3
                    visible: !root.empty
                    model: root.displayModel

                    delegate: Rectangle {
                        id: rowItem
                        required property var modelData
                        required property int index
                        readonly property bool isOk: modelData && modelData.ok === true

                        width: ListView.view.width
                        height: root.showingPoints ? (rowItem.isOk ? 40 : 54) : 38
                        radius: Theme.radiusSmall
                        color: rowItem.isOk
                               ? (index % 2 === 0 ? Theme.tableRow : Theme.tableRowAlt)
                               : Theme.dangerSoft
                        border.width: rowItem.isOk ? 0 : 1
                        border.color: Qt.rgba(Theme.danger.r, Theme.danger.g,
                                              Theme.danger.b, 0.42)

                        Rectangle {
                            visible: !rowItem.isOk
                            anchors.left: parent.left
                            anchors.leftMargin: 2
                            anchors.verticalCenter: parent.verticalCenter
                            width: 2
                            height: parent.height - 12
                            radius: 1
                            color: Theme.danger
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            anchors.topMargin: 4
                            anchors.bottomMargin: 4
                            spacing: 1

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Rectangle {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    radius: Theme.controlRadius
                                    color: rowItem.isOk ? Theme.successSoft : Theme.panel
                                    border.width: 1
                                    border.color: rowItem.isOk
                                                  ? Qt.rgba(Theme.success.r, Theme.success.g,
                                                            Theme.success.b, 0.36)
                                                  : Theme.danger

                                    Label {
                                        anchors.centerIn: parent
                                        text: rowItem.isOk
                                              ? Language.text("OK") : Language.text("NG")
                                        color: rowItem.isOk ? Theme.success : Theme.danger
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontMicro
                                        font.weight: Font.DemiBold
                                    }
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: root.showingPoints
                                          ? String(rowItem.modelData.id
                                                   || ("P" + (rowItem.index + 1)))
                                            + "  (" + Number(rowItem.modelData.x || 0).toFixed(1)
                                            + ", " + Number(rowItem.modelData.y || 0).toFixed(1) + ")"
                                          : String(rowItem.modelData.name || "")
                                    color: Theme.textPrimary
                                    font.family: root.showingPoints
                                                 ? Theme.fontFamilyMono : Theme.fontFamily
                                    font.pixelSize: Theme.fontTable
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }

                                Label {
                                    visible: root.showingPoints
                                    text: String(rowItem.modelData.verdict || "")
                                    color: rowItem.isOk ? Theme.success : Theme.danger
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontTable
                                    font.weight: Font.DemiBold
                                }

                                Label {
                                    visible: !root.showingPoints
                                    text: String(rowItem.modelData.value !== undefined
                                                 ? rowItem.modelData.value : "-")
                                          + (rowItem.modelData.unit
                                             ? " " + rowItem.modelData.unit : "")
                                    color: rowItem.isOk ? Theme.success : Theme.danger
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontTable
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideLeft
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                visible: root.showingPoints && !rowItem.isOk
                                text: root.failureText(rowItem.modelData)
                                color: Theme.danger
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMicro
                                elide: Text.ElideRight
                            }
                        }
                    }
                }

                Rectangle {
                    id: emptyPanel
                    anchors.fill: parent
                    visible: root.empty
                    radius: Theme.controlRadius
                    color: Theme.surface
                    border.width: 1
                    border.color: Theme.lineSoft

                    Rectangle {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.margins: 6
                        width: 10
                        height: 1
                        color: Theme.data
                        opacity: 0.65
                    }
                    Rectangle {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.margins: 6
                        width: 1
                        height: 10
                        color: Theme.data
                        opacity: 0.65
                    }
                    Rectangle {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.margins: 6
                        width: 10
                        height: 1
                        color: Theme.data
                        opacity: 0.65
                    }
                    Rectangle {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.margins: 6
                        width: 1
                        height: 10
                        color: Theme.data
                        opacity: 0.65
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 5

                        RowLayout {
                            visible: emptyPanel.height >= 190
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                Layout.alignment: Qt.AlignVCenter
                                Layout.preferredWidth: 6
                                Layout.preferredHeight: 6
                                color: "transparent"
                                border.width: 1
                                border.color: root.onlyNg
                                              ? Theme.success : Theme.textMuted
                            }

                            Label {
                                Layout.fillWidth: true
                                text: root.onlyNg
                                      ? Language.text("没有 NG 结果")
                                      : Language.text("等待数据")
                                color: root.onlyNg ? Theme.success : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMicro
                                font.weight: Font.DemiBold
                                font.letterSpacing: 0.6
                                elide: Text.ElideRight
                            }

                            Label {
                                text: "—"
                                color: Theme.textMuted
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontMicro
                            }
                        }

                        Rectangle {
                            visible: emptyPanel.height >= 190
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.lineSoft
                        }

                        Item { Layout.fillHeight: true }

                        ColumnLayout {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.maximumWidth: 220
                            spacing: 4

                            Rectangle {
                                visible: emptyPanel.height >= 150
                                Layout.alignment: Qt.AlignHCenter
                                Layout.preferredWidth: 30
                                Layout.preferredHeight: 30
                                radius: Theme.controlRadius
                                color: Theme.surfaceAlt
                                border.width: 1
                                border.color: Theme.border

                                FluentIcon {
                                    anchors.centerIn: parent
                                    width: 15
                                    height: 15
                                    name: root.onlyNg ? "check" : "table"
                                    color: root.onlyNg ? Theme.success : Theme.textMuted
                                }
                            }

                            Label {
                                Layout.alignment: Qt.AlignHCenter
                                text: root.onlyNg
                                      ? Language.text("没有 NG 结果")
                                      : Language.text("暂无运行数据")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontControl
                                font.weight: Font.DemiBold
                            }

                            Label {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignHCenter
                                visible: emptyPanel.height >= 64 || (root.runAvailable && !root.onlyNg)
                                text: root.onlyNg
                                      ? Language.text("本轮检测全部通过")
                                      : Language.text("点击运行流程开始生产")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.WordWrap
                            }

                            FluentButton {
                                Layout.alignment: Qt.AlignHCenter
                                Layout.topMargin: 1
                                visible: root.runAvailable && !root.onlyNg
                                label: Language.text("运行流程")
                                iconName: "run"
                                kind: "secondary"
                                compact: true
                                onClicked: root.runRequested()
                            }
                        }

                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }
}
