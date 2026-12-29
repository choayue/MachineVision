pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.authManager
import com.lcy.language
import com.lcy.theme
import "../components"
import "../logic/ExportUtils.js" as ExportUtils

Popup {
    id: root
    objectName: "stationOperationsDialog"

    property var store: null
    property string selectedStationId: ""
    property var selectedProfile: ({})
    property var selectedAudits: []
    property var selectedDeployments: []
    property string feedbackText: ""
    property bool feedbackIsError: false
    property bool includeFleet: true
    property bool busy: false

    readonly property bool hasStore: store !== null && store !== undefined
    readonly property var localProfile: hasStore && store.stationProfile
                                           ? store.stationProfile : ({})
    readonly property var fleetStations: hasStore && store.fleetStations
                                             ? store.fleetStations : []
    readonly property string defaultActor: {
        const display = String(AuthManager.currentDisplayName || "").trim()
        if (display !== "")
            return display
        const username = String(AuthManager.currentUsername || "").trim()
        return username !== "" ? username : "local"
    }
    readonly property bool isLocalStation: selectedStationId !== ""
                                           && String(localProfile.stationId || "")
                                              === selectedStationId
    readonly property string selectedHealthStatus:
        String(selectedProfile.healthStatus || "unknown")
    readonly property string selectedHealthSummary:
        String(selectedProfile.healthSummary || "")
    readonly property var healthValues: ["ok", "warning", "error", "unknown"]
    readonly property var healthLabels: [
        Language.text("正常"), Language.text("警告"),
        Language.text("故障"), Language.text("未知")
    ]
    readonly property var resultValues: ["success", "failed", "rolledBack"]
    readonly property var resultLabels: [
        Language.text("成功"), Language.text("失败"), Language.text("已回滚")
    ]

    function healthLabel(status) {
        const normalized = String(status || "").toLowerCase()
        if (normalized === "ok")
            return Language.text("正常")
        if (normalized === "warning")
            return Language.text("警告")
        if (normalized === "error")
            return Language.text("故障")
        return Language.text("未知")
    }

    function healthTone(status) {
        const normalized = String(status || "").toLowerCase()
        if (normalized === "ok")
            return "success"
        if (normalized === "warning")
            return "warning"
        if (normalized === "error")
            return "danger"
        return "neutral"
    }

    function healthPillStatus(status) {
        const normalized = String(status || "").toLowerCase()
        if (normalized === "ok")
            return "ok"
        if (normalized === "warning")
            return "warning"
        if (normalized === "error")
            return "fault"
        return "idle"
    }

    function resultLabel(result) {
        switch (String(result || "")) {
        case "success":
            return Language.text("成功")
        case "failed":
            return Language.text("失败")
        case "rolledBack":
            return Language.text("已回滚")
        default:
            return Language.text("未知")
        }
    }

    function resultTone(result) {
        switch (String(result || "")) {
        case "success":
            return Theme.success
        case "failed":
            return Theme.danger
        case "rolledBack":
            return Theme.warning
        default:
            return Theme.textMuted
        }
    }

    function actionLabel(action) {
        switch (String(action || "")) {
        case "station-initialized":
            return Language.text("工位初始化")
        case "profile-updated":
            return Language.text("身份更新")
        case "health-updated":
            return Language.text("健康状态")
        case "deployment-recorded":
            return Language.text("部署登记")
        case "deployment-applied":
            return Language.text("部署生效")
        case "manifest-exported":
            return Language.text("清单导出")
        case "manifest-imported":
            return Language.text("清单导入")
        default:
            return String(action || "—")
        }
    }

    function shortTime(value) {
        const text = String(value || "").replace("T", " ").replace("Z", "")
        return text.length >= 19 ? text.substring(0, 19) : text
    }

    function stationName(profile) {
        if (!profile)
            return ""
        return String(profile.stationName || profile.stationId || "")
    }

    function stationById(stationId) {
        const target = String(stationId || "")
        for (var i = 0; i < fleetStations.length; ++i) {
            if (String(fleetStations[i].stationId || "") === target)
                return fleetStations[i]
        }
        return null
    }

    function auditChangeSummary(event) {
        const changes = event && event.changes ? event.changes : []
        var fields = []
        for (var i = 0; i < changes.length; ++i) {
            const field = String(changes[i].field || "")
            if (field !== "")
                fields.push(field)
        }
        return fields.length > 0 ? fields.join(", ") : "—"
    }

    function populateFields(profile) {
        const source = profile && typeof profile === "object" ? profile : ({})
        stationIdField.text = String(source.stationId || "")
        stationNameField.text = String(source.stationName || "")
        machineNameField.text = String(source.machineName || "")
        installedVersionField.text = String(source.installedVersion || "")
        configurationVersionField.text = String(source.configurationVersion || "")
        recipeIdField.text = String(source.recipeId || "")
        recipeVersionField.text = String(source.recipeVersion || "")
        lastPublishedAtField.text = String(source.lastPublishedAt || "")
        healthStatusBox.currentIndex = Math.max(
                    0, healthValues.indexOf(String(source.healthStatus || "unknown")))
        healthSummaryField.text = String(source.healthSummary || "")
        if (identityActorField.text.trim() === "")
            identityActorField.text = defaultActor
        if (healthActorField.text.trim() === "")
            healthActorField.text = defaultActor
        if (deploymentActorField.text.trim() === "")
            deploymentActorField.text = defaultActor
    }

    function loadSnapshots(preferredStationId) {
        if (!hasStore)
            return
        const localId = String(localProfile.stationId || "")
        var target = String(preferredStationId || selectedStationId || "")
        if (target === "" || stationById(target) === null)
            target = localId !== "" ? localId
                                    : (fleetStations.length > 0
                                       ? String(fleetStations[0].stationId || "") : "")
        if (target === "" && stationById(target) === null)
            target = String(localProfile.stationId || "")
        selectedStationId = target
        const matched = stationById(target)
        selectedProfile = matched || localProfile
        selectedAudits = typeof store.stationAudit === "function"
                ? (store.stationAudit(target) || []) : []
        selectedDeployments = typeof store.stationDeployments === "function"
                ? (store.stationDeployments(target) || []) : []
        populateFields(selectedProfile)
    }

    function reload(preferredStationId) {
        if (!hasStore) {
            selectedProfile = ({})
            selectedAudits = []
            selectedDeployments = []
            return
        }
        busy = true
        store.refresh()
        loadSnapshots(preferredStationId)
        busy = false
    }

    function openDialog(stationId) {
        selectedStationId = String(stationId || "")
        feedbackText = ""
        feedbackIsError = false
        reload(selectedStationId)
        open()
    }

    function setFeedback(message, isError) {
        feedbackText = String(message || "")
        feedbackIsError = isError === true
    }

    function saveIdentity() {
        if (!hasStore || !isLocalStation) {
            setFeedback(Language.text("只能编辑本机工位身份"), true)
            return false
        }
        const actor = identityActorField.text.trim() || defaultActor
        const result = store.updateStationProfile({
            stationId: selectedStationId,
            stationName: stationNameField.text.trim(),
            machineName: machineNameField.text.trim(),
            installedVersion: installedVersionField.text.trim(),
            configurationVersion: configurationVersionField.text.trim(),
            recipeId: recipeIdField.text.trim(),
            recipeVersion: recipeVersionField.text.trim(),
            lastPublishedAt: lastPublishedAtField.text.trim()
        }, actor, identityNoteField.text.trim())
        if (!result || result.ok !== true) {
            setFeedback(result && result.error
                        ? result.error : Language.text("工位身份保存失败"), true)
            return false
        }
        loadSnapshots(selectedStationId)
        setFeedback(result.changed === true
                    ? Language.text("工位身份已更新")
                    : Language.text("工位身份没有变化"), false)
        return true
    }

    function saveHealth() {
        if (!hasStore || !isLocalStation) {
            setFeedback(Language.text("只能记录本机工位健康状态"), true)
            return false
        }
        const status = healthValues[Math.max(0, healthStatusBox.currentIndex)]
        const actor = healthActorField.text.trim() || defaultActor
        const result = store.recordHealth(
                    status, healthSummaryField.text.trim(),
                    { source: "station-operations-dialog", reportedBy: actor },
                    actor, healthNoteField.text.trim())
        if (!result || result.ok !== true) {
            setFeedback(result && result.error
                        ? result.error : Language.text("健康状态保存失败"), true)
            return false
        }
        loadSnapshots(selectedStationId)
        setFeedback(result.changed === true
                    ? Language.text("健康状态已记录")
                    : Language.text("健康状态没有变化"), false)
        return true
    }

    function recordDeployment() {
        if (!hasStore || selectedStationId === "") {
            setFeedback(Language.text("未选择工位"), true)
            return false
        }
        const actor = deploymentActorField.text.trim() || defaultActor
        const result = store.recordDeploymentPackage({
            stationId: selectedStationId,
            packageId: packageIdField.text.trim(),
            packageName: packageNameField.text.trim(),
            packagePath: packagePathField.text.trim(),
            recipeId: deployRecipeIdField.text.trim(),
            recipeVersion: deployRecipeVersionField.text.trim(),
            checksum: packageChecksumField.text.trim(),
            configurationVersion: deployConfigVersionField.text.trim(),
            installedVersion: deployInstalledVersionField.text.trim(),
            result: resultValues[Math.max(0, deploymentResultBox.currentIndex)]
        }, actor, deploymentNoteField.text.trim())
        if (!result || result.ok !== true) {
            setFeedback(result && result.error
                        ? result.error : Language.text("部署记录保存失败"), true)
            return false
        }
        packageIdField.text = ""
        packageNameField.text = ""
        packagePathField.text = ""
        packageChecksumField.text = ""
        deploymentNoteField.text = ""
        loadSnapshots(selectedStationId)
        setFeedback(Language.text("部署记录已保存"), false)
        return true
    }

    function exportManifestTo(url) {
        if (!hasStore)
            return
        const path = ExportUtils.localPath(url)
        if (path === "")
            return
        const result = store.exportManifest(path, includeFleet)
        if (!result || result.ok !== true) {
            setFeedback(result && result.error
                        ? result.error : Language.text("运维清单导出失败"), true)
            return
        }
        loadSnapshots(selectedStationId)
        setFeedback(Language.text("已导出")
                    + " " + String(result.stationCount || 0) + " "
                    + Language.text("个工位、")
                    + String(result.deploymentCount || 0) + " "
                    + Language.text("条部署记录"), false)
    }

    function importManifestFrom(url) {
        if (!hasStore)
            return
        const path = ExportUtils.localPath(url)
        if (path === "")
            return
        const result = store.importManifest(path)
        if (!result || result.ok !== true) {
            setFeedback(result && result.error
                        ? result.error : Language.text("运维清单导入失败"), true)
            return
        }
        loadSnapshots(selectedStationId)
        setFeedback(Language.text("已导入")
                    + " " + String(result.stationsImported || 0) + " "
                    + Language.text("个新工位、")
                    + String(result.deploymentsImported || 0) + " "
                    + Language.text("条部署记录"), false)
    }

    modal: true
    padding: 0
    width: Math.min(1180, (Overlay.overlay ? Overlay.overlay.width : 1280) - 36)
    height: Math.min(780, (Overlay.overlay ? Overlay.overlay.height : 820) - 36)
    anchors.centerIn: Overlay.overlay
    closePolicy: Popup.CloseOnEscape
    focus: true
    onOpened: reload(selectedStationId)

    background: Rectangle {
        color: Theme.surfaceRaised
        radius: Theme.dialogRadius
        border.width: 1
        border.color: Theme.borderStrong
    }

    FluentElevation {
        level: "overlay"
        target: root
    }

    component FormField: ColumnLayout {
        id: fieldRoot

        property string labelText: ""
        property bool required: false

        default property alias contentData: fieldContent.data

        Layout.fillWidth: true
        Layout.preferredWidth: Theme.fieldMediumWidth
        spacing: 3

        Label {
            Layout.fillWidth: true
            text: fieldRoot.labelText + (fieldRoot.required ? " *" : "")
            color: Theme.textSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
            font.weight: Font.Medium
            elide: Text.ElideRight
        }

        ColumnLayout {
            id: fieldContent
            Layout.fillWidth: true
            spacing: 0
        }
    }

    component DialogButton: FluentButton {
        compact: true
    }

    component HeaderCell: Label {
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontMicro
        font.weight: Font.DemiBold
        elide: Text.ElideRight
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            FluentIconBadge {
                iconName: "history"
                size: 34
                iconSize: 17
                Accessible.ignored: true
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Label {
                    Layout.fillWidth: true
                    text: Language.text("工位运维与离线清单")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    text: Language.text("本地工位身份、健康快照、部署包记录与可校验离线运维清单")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
            }

            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "refresh"
                ToolTip.text: Language.text("刷新工位数据")
                ToolTip.delay: 350
                available: root.hasStore && !root.busy
                onClicked: root.reload(root.selectedStationId)
            }
            FluentButton {
                compact: true
                kind: "subtle"
                iconName: "close"
                ToolTip.text: Language.text("关闭")
                ToolTip.delay: 350
                onClicked: root.close()
            }
        }

        FluentInfoBar {
            Layout.fillWidth: true
            visible: root.feedbackText !== ""
            severity: root.feedbackIsError ? "error" : "success"
            title: root.feedbackIsError ? Language.text("操作未完成")
                                           : Language.text("操作完成")
            message: root.feedbackText
            closable: true
            onClosed: root.feedbackText = ""
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 12

            Rectangle {
                Layout.preferredWidth: 286
                Layout.minimumWidth: 258
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    FluentPanelHeader {
                        title: Language.text("工位清单")
                        meta: String(root.fleetStations.length)
                    }

                    ListView {
                        id: stationList
                        objectName: "stationOperationsStationList"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 5
                        model: root.fleetStations
                        ScrollBar.vertical: FluentScrollBar { }

                        delegate: Rectangle {
                            id: stationRow
                            required property var modelData
                            readonly property bool selected:
                                root.selectedStationId
                                === String(modelData.stationId || "")

                            width: stationList.width - 7
                            height: 58
                            radius: Theme.controlRadius
                            color: selected ? Theme.selection
                                            : stationMouse.containsMouse
                                              ? Theme.hover : Theme.surface
                            border.width: 1
                            border.color: selected ? Theme.accent : Theme.border

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 2

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Label {
                                        Layout.fillWidth: true
                                        text: root.stationName(stationRow.modelData)
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontControl
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                    }
                                    FluentStatusPill {
                                        status: root.healthPillStatus(
                                                    stationRow.modelData.healthStatus)
                                        text: root.healthLabel(
                                                  stationRow.modelData.healthStatus)
                                    }
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: String(stationRow.modelData.stationId || "") + " · "
                                          + (String(stationRow.modelData.source || "") === "imported"
                                             ? Language.text("导入") : Language.text("本机"))
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                    elide: Text.ElideRight
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: Language.text("配方") + " "
                                          + (String(stationRow.modelData.recipeId || "—"))
                                          + " v"
                                          + (String(stationRow.modelData.recipeVersion || "—"))
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontMicro
                                    elide: Text.ElideRight
                                }
                            }

                            MouseArea {
                                id: stationMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.loadSnapshots(
                                               String(stationRow.modelData.stationId || ""))
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("交换模式") + " · "
                              + (root.hasStore ? String(root.store.exchangeMode || "")
                                               : "local-offline-file")
                        color: Theme.data
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        elide: Text.ElideRight
                    }
                    Label {
                        Layout.fillWidth: true
                        text: root.hasStore ? String(root.store.modeNote || "") : ""
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
                    Label {
                        Layout.fillWidth: true
                        text: root.hasStore ? String(root.store.storageDirectory || "") : "—"
                        color: Theme.textSecondary
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        wrapMode: Text.WrapAnywhere
                    }

                    FluentCheckBox {
                        Layout.fillWidth: true
                        text: Language.text("导出时包含全部工位")
                        checked: root.includeFleet
                        onToggled: root.includeFleet = checked
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 7

                        DialogButton {
                            Layout.fillWidth: true
                            iconName: "export"
                            label: Language.text("导出清单")
                            available: root.hasStore
                            onClicked: exportDialog.open()
                        }
                        DialogButton {
                            Layout.fillWidth: true
                            iconName: "folder"
                            label: Language.text("导入清单")
                            available: root.hasStore
                            onClicked: importDialog.open()
                        }
                    }
                }
            }

            ScrollView {
                id: detailsScroll
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                ScrollBar.vertical: FluentScrollBar { }

                ColumnLayout {
                    width: Math.max(0, detailsScroll.availableWidth - 8)
                    spacing: 10

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: identityColumn.implicitHeight + 24
                        radius: Theme.cardRadius
                        color: Theme.panel
                        border.width: 1
                        border.color: Theme.border

                        ColumnLayout {
                            id: identityColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 8

                            FluentPanelHeader {
                                title: Language.text("工位身份")
                                meta: String(root.selectedProfile.stationId || "—")
                                FluentTag {
                                    text: String(root.selectedProfile.source || "") === "imported"
                                          ? Language.text("导入快照")
                                          : Language.text("本机配置")
                                    tone: root.isLocalStation ? "accent" : "neutral"
                                }
                                FluentTag {
                                    text: root.healthLabel(root.selectedHealthStatus)
                                    tone: root.healthTone(root.selectedHealthStatus)
                                }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 3
                                columnSpacing: 10
                                rowSpacing: 8

                                FormField {
                                    labelText: Language.text("工位 ID")
                                    FluentTextField {
                                        id: stationIdField
                                        compact: true
                                        Layout.fillWidth: true
                                        readOnly: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("工位名称")
                                    required: true
                                    FluentTextField {
                                        id: stationNameField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("设备名称")
                                    FluentTextField {
                                        id: machineNameField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("安装版本")
                                    FluentTextField {
                                        id: installedVersionField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("配置版本")
                                    FluentTextField {
                                        id: configurationVersionField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("最近发布时间")
                                    FluentTextField {
                                        id: lastPublishedAtField
                                        compact: true
                                        Layout.fillWidth: true
                                        placeholderText: "yyyy-MM-dd HH:mm:ss"
                                    }
                                }
                                FormField {
                                    labelText: Language.text("当前配方")
                                    FluentTextField {
                                        id: recipeIdField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("配方版本")
                                    FluentTextField {
                                        id: recipeVersionField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("操作者")
                                    FluentTextField {
                                        id: identityActorField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("变更备注")
                                    Layout.columnSpan: 2
                                    FluentTextField {
                                        id: identityNoteField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                DialogButton {
                                    Layout.alignment: Qt.AlignBottom | Qt.AlignRight
                                    kind: "primary"
                                    iconName: "save"
                                    label: Language.text("保存身份")
                                    available: root.hasStore && root.isLocalStation
                                    onClicked: root.saveIdentity()
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                visible: !root.isLocalStation
                                text: Language.text("导入工位为只读快照；如需更新，请重新导入包含该工位的新版清单。")
                                color: Theme.warning
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: healthColumn.implicitHeight + 24
                        radius: Theme.cardRadius
                        color: Theme.panel
                        border.width: 1
                        border.color: Theme.border

                        ColumnLayout {
                            id: healthColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 8

                            FluentPanelHeader {
                                title: Language.text("健康快照")
                                meta: root.selectedProfile.lastReportedAt
                                      ? root.shortTime(root.selectedProfile.lastReportedAt)
                                      : Language.text("尚无上报")
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 4
                                columnSpacing: 10
                                rowSpacing: 8

                                FormField {
                                    labelText: Language.text("健康状态")
                                    FluentComboBox {
                                        id: healthStatusBox
                                        compact: true
                                        Layout.fillWidth: true
                                        model: root.healthLabels
                                        currentIndex: 3
                                    }
                                }
                                FormField {
                                    labelText: Language.text("状态摘要")
                                    Layout.columnSpan: 2
                                    FluentTextField {
                                        id: healthSummaryField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("操作者")
                                    FluentTextField {
                                        id: healthActorField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("巡检备注")
                                    Layout.columnSpan: 3
                                    FluentTextField {
                                        id: healthNoteField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                DialogButton {
                                    Layout.alignment: Qt.AlignBottom | Qt.AlignRight
                                    iconName: "check"
                                    label: Language.text("记录健康")
                                    available: root.hasStore && root.isLocalStation
                                    onClicked: root.saveHealth()
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: deploymentColumn.implicitHeight + 24
                        radius: Theme.cardRadius
                        color: Theme.panel
                        border.width: 1
                        border.color: Theme.border

                        ColumnLayout {
                            id: deploymentColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 8

                            FluentPanelHeader {
                                title: Language.text("部署包记录")
                                meta: String(root.selectedDeployments.length)
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 4
                                columnSpacing: 10
                                rowSpacing: 8

                                FormField {
                                    labelText: Language.text("部署包 ID")
                                    required: true
                                    FluentTextField {
                                        id: packageIdField
                                        objectName: "stationDeploymentPackageIdField"
                                        compact: true
                                        Layout.fillWidth: true
                                        placeholderText: "pkg-001"
                                    }
                                }
                                FormField {
                                    labelText: Language.text("部署包名称")
                                    FluentTextField {
                                        id: packageNameField
                                        compact: true
                                        Layout.fillWidth: true
                                        placeholderText: "line-a-v12.mvpack"
                                    }
                                }
                                FormField {
                                    labelText: Language.text("部署包路径")
                                    Layout.columnSpan: 2
                                    FluentTextField {
                                        id: packagePathField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("配方 ID")
                                    required: true
                                    FluentTextField {
                                        id: deployRecipeIdField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("配方版本")
                                    required: true
                                    FluentTextField {
                                        id: deployRecipeVersionField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("校验和")
                                    FluentTextField {
                                        id: packageChecksumField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("结果")
                                    FluentComboBox {
                                        id: deploymentResultBox
                                        compact: true
                                        Layout.fillWidth: true
                                        model: root.resultLabels
                                    }
                                }
                                FormField {
                                    labelText: Language.text("配置版本")
                                    FluentTextField {
                                        id: deployConfigVersionField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("安装版本")
                                    FluentTextField {
                                        id: deployInstalledVersionField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("操作者")
                                    FluentTextField {
                                        id: deploymentActorField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                FormField {
                                    labelText: Language.text("部署备注")
                                    FluentTextField {
                                        id: deploymentNoteField
                                        compact: true
                                        Layout.fillWidth: true
                                    }
                                }
                                DialogButton {
                                    Layout.alignment: Qt.AlignBottom | Qt.AlignRight
                                    kind: "primary"
                                    iconName: "save"
                                    label: Language.text("登记部署")
                                    available: root.hasStore
                                               && root.selectedStationId !== ""
                                    onClicked: root.recordDeployment()
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 1
                                color: Theme.border
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                HeaderCell {
                                    Layout.preferredWidth: 132
                                    text: Language.text("部署时间")
                                }
                                HeaderCell {
                                    Layout.preferredWidth: 166
                                    text: Language.text("部署包")
                                }
                                HeaderCell {
                                    Layout.fillWidth: true
                                    text: Language.text("配方 / 版本")
                                }
                                HeaderCell {
                                    Layout.preferredWidth: 72
                                    text: Language.text("结果")
                                }
                                HeaderCell {
                                    Layout.preferredWidth: 86
                                    text: Language.text("操作者")
                                }
                            }

                            ListView {
                                Layout.fillWidth: true
                                Layout.preferredHeight: root.selectedDeployments.length > 0
                                                        ? Math.min(190, 30 * Math.min(
                                                               root.selectedDeployments.length, 6))
                                                        : 0
                                visible: root.selectedDeployments.length > 0
                                clip: true
                                model: root.selectedDeployments
                                spacing: 1
                                ScrollBar.vertical: FluentScrollBar { }

                                delegate: Rectangle {
                                    id: deploymentRow
                                    required property var modelData
                                    width: ListView.view.width
                                    height: 30
                                    color: Theme.tableRow

                                    RowLayout {
                                        anchors.fill: parent
                                        spacing: 6

                                        Label {
                                            Layout.preferredWidth: 132
                                            text: root.shortTime(
                                                      deploymentRow.modelData.deployedAt)
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.preferredWidth: 166
                                            text: String(deploymentRow.modelData.packageName
                                                         || deploymentRow.modelData.packageId
                                                         || "—")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideMiddle
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: String(deploymentRow.modelData.recipeId
                                                         || "—") + " · v"
                                                  + String(deploymentRow.modelData.recipeVersion
                                                           || "—")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.preferredWidth: 72
                                            text: root.resultLabel(
                                                      deploymentRow.modelData.result)
                                            color: root.resultTone(
                                                       deploymentRow.modelData.result)
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.preferredWidth: 86
                                            text: String(deploymentRow.modelData.deployedBy
                                                         || "—")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideRight
                                        }
                                    }
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                visible: root.selectedDeployments.length === 0
                                text: Language.text("尚无部署包记录")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: auditColumn.implicitHeight + 24
                        radius: Theme.cardRadius
                        color: Theme.panel
                        border.width: 1
                        border.color: Theme.border

                        ColumnLayout {
                            id: auditColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 12
                            spacing: 8

                            FluentPanelHeader {
                                title: Language.text("本地变更审计")
                                meta: String(root.selectedAudits.length)
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                HeaderCell {
                                    Layout.preferredWidth: 132
                                    text: Language.text("时间")
                                }
                                HeaderCell {
                                    Layout.preferredWidth: 96
                                    text: Language.text("动作")
                                }
                                HeaderCell {
                                    Layout.preferredWidth: 82
                                    text: Language.text("操作者")
                                }
                                HeaderCell {
                                    Layout.fillWidth: true
                                    text: Language.text("备注与变更字段")
                                }
                            }

                            ListView {
                                Layout.fillWidth: true
                                Layout.preferredHeight: root.selectedAudits.length > 0
                                                        ? Math.min(220, 34 * Math.min(
                                                               root.selectedAudits.length, 7))
                                                        : 0
                                visible: root.selectedAudits.length > 0
                                clip: true
                                model: root.selectedAudits
                                spacing: 1
                                ScrollBar.vertical: FluentScrollBar { }

                                delegate: Rectangle {
                                    id: auditRow
                                    required property var modelData
                                    width: ListView.view.width
                                    height: 34
                                    color: Theme.tableRow

                                    RowLayout {
                                        anchors.fill: parent
                                        spacing: 6

                                        Label {
                                            Layout.preferredWidth: 132
                                            text: root.shortTime(auditRow.modelData.timestamp)
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.preferredWidth: 96
                                            text: root.actionLabel(auditRow.modelData.action)
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.preferredWidth: 82
                                            text: String(auditRow.modelData.actor || "—")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: (String(auditRow.modelData.note
                                                          || "").trim() !== ""
                                                   ? String(auditRow.modelData.note) + " · "
                                                   : "")
                                                  + root.auditChangeSummary(
                                                        auditRow.modelData)
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideRight
                                        }
                                    }
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                visible: root.selectedAudits.length === 0
                                text: Language.text("尚无变更审计事件")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                            }
                        }
                    }
                }
            }
        }
    }

    FileDialog {
        id: exportDialog
        objectName: "stationManifestExportDialog"
        title: Language.text("导出离线工位运维清单")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [Language.text("JSON 文件") + " (*.json)"]
        onAccepted: root.exportManifestTo(selectedFile)
    }

    FileDialog {
        id: importDialog
        objectName: "stationManifestImportDialog"
        title: Language.text("导入离线工位运维清单")
        fileMode: FileDialog.OpenFile
        nameFilters: [Language.text("JSON 文件") + " (*.json)"]
        onAccepted: root.importManifestFrom(selectedFile)
    }
}
