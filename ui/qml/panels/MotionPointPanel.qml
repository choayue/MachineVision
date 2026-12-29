pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../components"

// 运动页右侧的「点位库 / 当前位置」面板。
// 通过 page 属性读写点位与位置数据。
Rectangle {
    id: panel
    objectName: "motionPointPanel"

    property var page: null

    implicitWidth: 0
    implicitHeight: 0

    component FieldLabel: FluentFieldLabel {
    }

    component EditorButton: FluentActionButton {
        enabledButton: panel.page.motionManager !== null
    }

    color: Theme.panel
    radius: Theme.cardRadius
    border.width: 1
    border.color: Theme.border

    ListModel { id: batchOffsetModel }

    function openBatchOffsets() {
        batchOffsetModel.clear()
        for (var i = 0; i < panel.page.workingAxes.length; ++i) {
            batchOffsetModel.append({
                axisId: String(panel.page.workingAxes[i].id || "").toUpperCase(),
                delta: 0
            })
        }
        batchOffsetPopup.open()
    }

    function applyBatchOffsets() {
        var offsets = {}
        for (var i = 0; i < batchOffsetModel.count; ++i) {
            var item = batchOffsetModel.get(i)
            offsets[item.axisId] = Number(item.delta || 0)
        }
        if (panel.page.batchOffsetPoints(offsets))
            batchOffsetPopup.close()
    }

    function selectPoint(index) {
        if (index < 0 || index >= panel.page.workingPoints.length)
            return
        panel.page.selectedPointIndex = index
        panel.page.revision += 1
    }

    function preferredListHeight() {
        var count = panel.page && panel.page.workingPoints
                ? panel.page.workingPoints.length : 0
        if (count <= 0)
            return 0
        return Math.min(224, count * 48 + Math.max(0, count - 1) * 2)
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 8

        FluentPanelHeader {
            Layout.fillWidth: true
            Layout.fillHeight: false
            title: Language.text("点位库")
            meta: String(panel.page.workingPoints.length)
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            spacing: 8
            EditorButton {
                Layout.fillHeight: false
                label: Language.text("+ 点位")
                onClicked: panel.page.addPoint()
            }
            EditorButton {
                Layout.fillHeight: false
                label: Language.text("删除")
                danger: true
                available: panel.page.selectedPointIndex >= 0
                onClicked: panel.page.removeSelectedPoint()
            }
            Item { Layout.fillWidth: true }
            EditorButton {
                Layout.fillHeight: false
                label: Language.text("批量偏移")
                available: panel.page.workingPoints.length > 0
                onClicked: panel.openBatchOffsets()
            }
        }

        ListView {
            id: pointList
            objectName: "motionPointList"
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.minimumHeight: panel.preferredListHeight()
            Layout.preferredHeight: panel.preferredListHeight()
            Layout.maximumHeight: panel.preferredListHeight()
            clip: true
            visible: panel.page.workingPoints.length > 0
            spacing: 2
            model: panel.page.workingPoints
            ScrollBar.vertical: FluentScrollBar { }

            onCountChanged: {
                contentY = 0
                if (count > 0 && panel.page.selectedPointIndex >= 0)
                    positionViewAtIndex(panel.page.selectedPointIndex, ListView.Contain)
            }

            delegate: FluentListItem {
                id: pointRow
                required property var modelData
                required property int index

                width: Math.max(0, ListView.view.width - 8)
                height: 48
                selected: pointRow.index === panel.page.selectedPointIndex
                title: String(pointRow.modelData.id || "") + "  "
                       + String(pointRow.modelData.name || "")
                subtitle: panel.page.axisSummary(pointRow.modelData)
                tooltipText: subtitle
                onActivated: panel.selectPoint(pointRow.index)
            }
        }

        Connections {
            target: panel.page

            function onSelectedPointIndexChanged() {
                if (pointList.visible && pointList.count > 0
                        && panel.page.selectedPointIndex >= 0)
                    pointList.positionViewAtIndex(panel.page.selectedPointIndex, ListView.Contain)
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.preferredHeight: 112
            Layout.maximumHeight: 112
            visible: panel.page.workingPoints.length === 0

            FluentEmptyState {
                anchors.centerIn: parent
                width: Math.min(parent.width - 20, 280)
                iconName: "calibration"
                title: Language.text("暂无点位")
                description: Language.text("点击“+ 点位”添加第一个运动点位")
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.preferredHeight: 1
            visible: panel.page.selectedPointIndex >= 0
            color: Theme.border
        }

        ScrollView {
            id: pointDetailScroll
            objectName: "motionPointDetailScroll"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.maximumHeight: pointDetail.implicitHeight
            visible: panel.page.selectedPointIndex >= 0
            clip: true
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical: FluentScrollBar { }

            function revealField(field: Item) {
                const viewport = contentItem as Flickable
                if (!viewport || viewport.height <= 0)
                    return
                const top = field.mapToItem(viewport.contentItem, 0, 0).y
                const bottom = top + field.height
                if (top < viewport.contentY)
                    viewport.contentY = top
                else if (bottom > viewport.contentY + viewport.height)
                    viewport.contentY = bottom - viewport.height
            }

            ColumnLayout {
                id: pointDetail
                objectName: "motionPointDetail"
                width: pointDetailScroll.availableWidth
                spacing: 8

                readonly property int labelWidth: 52
                readonly property int fieldGap: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: pointDetail.fieldGap
                    FieldLabel {
                        Layout.preferredWidth: pointDetail.labelWidth
                        Layout.minimumWidth: pointDetail.labelWidth
                        Layout.maximumWidth: pointDetail.labelWidth
                        text: Language.text("点位 ID")
                    }
                    FluentTextField {
                        id: pointIdField
                        objectName: "motionPointIdField"
                        property bool editing: false
                        property string editingPointId: ""
                        Layout.preferredWidth: Theme.fieldShortWidth
                        Layout.minimumWidth: Theme.fieldShortWidth
                        Layout.maximumWidth: Theme.fieldShortWidth
                        Layout.fillWidth: false
                        compact: true
                        onActiveFocusChanged: {
                            if (activeFocus) {
                                editing = true
                                editingPointId = panel.page.pointValue("id", "")
                                pointDetailScroll.revealField(pointIdField)
                            } else if (editing) {
                                var value = text
                                var samePoint = editingPointId === panel.page.pointValue("id", "")
                                editing = false
                                if (samePoint)
                                    panel.page.setPointField("id", value.trim().toUpperCase())
                            }
                        }
                        Binding on text {
                            value: panel.page.pointValue("id", "")
                            when: !pointIdField.editing
                            restoreMode: Binding.RestoreNone
                        }
                    }
                    Item { Layout.fillWidth: true }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: pointDetail.fieldGap
                    FieldLabel {
                        Layout.preferredWidth: pointDetail.labelWidth
                        Layout.minimumWidth: pointDetail.labelWidth
                        Layout.maximumWidth: pointDetail.labelWidth
                        text: Language.text("名称")
                    }
                    FluentTextField {
                        id: pointNameField
                        objectName: "motionPointNameField"
                        property bool editing: false
                        property string editingPointId: ""
                        Layout.preferredWidth: Theme.fieldMediumWidth
                        Layout.minimumWidth: Theme.fieldMediumWidth
                        Layout.maximumWidth: Theme.fieldMediumWidth
                        Layout.fillWidth: false
                        compact: true
                        onActiveFocusChanged: {
                            if (activeFocus) {
                                editing = true
                                editingPointId = panel.page.pointValue("id", "")
                                pointDetailScroll.revealField(pointNameField)
                            } else if (editing) {
                                var value = text
                                var samePoint = editingPointId === panel.page.pointValue("id", "")
                                editing = false
                                if (samePoint)
                                    panel.page.setPointField("name", value)
                            }
                        }
                        Binding on text {
                            value: panel.page.pointValue("name", "")
                            when: !pointNameField.editing
                            restoreMode: Binding.RestoreNone
                        }
                    }
                    Item { Layout.fillWidth: true }
                }

                Repeater {
                    model: panel.page.workingAxes
                    RowLayout {
                        id: axisRow
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: pointDetail.fieldGap

                        FieldLabel {
                            Layout.preferredWidth: pointDetail.labelWidth
                            Layout.minimumWidth: pointDetail.labelWidth
                            Layout.maximumWidth: pointDetail.labelWidth
                            text: String(axisRow.modelData.id || "").toUpperCase()
                            font.family: Theme.fontFamilyMono
                        }
                        FluentTextField {
                            id: axisCoordField
                            objectName: "motionPointCoordinateField"
                            property bool editing: false
                            property string editingPointId: ""
                            property string textAtFocus: ""
                            Layout.preferredWidth: Theme.fieldNumericWidth
                            Layout.minimumWidth: Theme.fieldNumericWidth
                            Layout.maximumWidth: Theme.fieldNumericWidth
                            Layout.fillWidth: false
                            compact: true
                            horizontalAlignment: TextInput.AlignLeft
                            onActiveFocusChanged: {
                                if (activeFocus) {
                                    textAtFocus = text
                                    editing = true
                                    editingPointId = panel.page.pointValue("id", "")
                                    pointDetailScroll.revealField(axisCoordField)
                                } else if (editing) {
                                    const value = text
                                    const samePoint = editingPointId
                                            === panel.page.pointValue("id", "")
                                    editing = false
                                    if (samePoint && value !== textAtFocus)
                                        panel.page.setPointCoordinate(axisRow.modelData.id, value)
                                }
                            }
                            Binding on text {
                                value: {
                                    panel.page.revision
                                    return Number(panel.page.pointCoordinate(axisRow.modelData.id, 0)).toFixed(3)
                                }
                                when: !axisCoordField.editing
                                restoreMode: Binding.RestoreNone
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }
                }
            }
        }

        RowLayout {
            objectName: "motionPointActions"
            Layout.fillWidth: true
            visible: panel.page.selectedPointIndex >= 0

            EditorButton {
                Layout.fillWidth: true
                label: Language.text("采当前位置")
                available: !panel.page.busy
                onClicked: panel.page.captureCurrentPosition()
            }
            EditorButton {
                Layout.fillWidth: true
                label: Language.text("移动到此点位")
                primary: true
                available: !panel.page.busy
                onClicked: panel.page.moveSelectedPoint()
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
        }
    }

    Popup {
        id: batchOffsetPopup
        anchors.centerIn: Overlay.overlay
        width: 380
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 18

        // 统一浮层过渡：淡入 + 上浮 + 轻微放大
        FluentPopupTransition {
            id: popupTransition
            target: batchOffsetPopup
            riseDistance: 12
        }
        enter: popupTransition.enterTransition
        exit: popupTransition.exitTransition

        contentItem: ColumnLayout {
            spacing: 12
            Label {
                Layout.fillWidth: true
                text: Language.text("批量偏移所有点位")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("输入各轴偏移量，正负均可；应用后所有点位坐标相加。")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WordWrap
            }
            Repeater {
                model: batchOffsetModel
                RowLayout {
                    id: offsetRow
                    required property int index
                    required property string axisId
                    required property real delta
                    Layout.fillWidth: true
                    Label {
                        Layout.preferredWidth: 46
                        text: offsetRow.axisId
                        color: Theme.textSecondary
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontBody
                        font.weight: Font.DemiBold
                    }
                    FluentTextField {
                        Layout.preferredWidth: Theme.fieldNumericWidth
                        compact: true
                        text: Number(offsetRow.delta).toFixed(3)
                        horizontalAlignment: TextInput.AlignLeft
                        onTextEdited: {
                            var value = Number(text)
                            if (isFinite(value))
                                batchOffsetModel.setProperty(offsetRow.index, "delta", value)
                        }
                    }
                    Item { Layout.fillWidth: true }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                EditorButton { label: Language.text("取消"); onClicked: batchOffsetPopup.close() }
                EditorButton {
                    label: Language.text("应用")
                    primary: true
                    onClicked: panel.applyBatchOffsets()
                }
            }
        }
        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.color: Theme.borderStrong
            border.width: 1
            // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
            FluentElevation {
                level: "overlay"
                target: batchOffsetPopup
            }
        }
    }
}
