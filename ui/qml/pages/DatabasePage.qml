import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
import "../components"
import "../dialogs"
pragma ComponentBehavior: Bound

Item {
    id: root

    property var store: null
    property var stationStore: null
    property string message: ""
    // 连接超时秒数不属于界面字段，但保存时必须原样回传，不能被重置为默认值
    property int connectTimeoutSeconds: 5
    readonly property bool environmentLocked: !!(root.store && root.store.usingEnvironment)
    readonly property bool journalHealthy: !!(root.store && root.store.journalHealthy === true)
    readonly property bool queueLimitReached: !!(root.store && root.store.queueLimitReached === true)
    readonly property int localSavedCount: root.store
                                           ? Number(root.store.localSavedCount || 0) : 0
    readonly property int failedCount: root.store ? Number(root.store.failedCount || 0) : 0
    readonly property int syncedCount: root.store ? Number(root.store.syncedCount || 0) : 0
    readonly property int pendingCount: root.store ? Number(root.store.pendingCount || 0) : 0
    readonly property string journalPath: root.store && root.store.journalPath
                                          ? String(root.store.journalPath) : ""
    readonly property int journalSchemaVersion: root.store
                                               ? Number(root.store.journalSchemaVersion || 0) : 0
    readonly property string migrationBackupPath: root.store
            && root.store.migrationBackupPath
            ? String(root.store.migrationBackupPath) : ""
    readonly property int attachmentCount: root.store
                                           ? Number(root.store.attachmentCount || 0) : 0
    readonly property real attachmentBytes: root.store
                                            ? Number(root.store.attachmentBytes || 0) : 0
    readonly property int attachmentMissingCount: root.store
                                                  ? Number(root.store.attachmentMissingCount || 0) : 0
    readonly property real diskAvailableBytes: root.store
                                              && root.store.diskAvailableBytes !== undefined
                                              ? Number(root.store.diskAvailableBytes) : -1
    readonly property bool storageWarning: !!(root.store && root.store.storageWarning === true)
    readonly property bool journalWarning: root.queueLimitReached || root.storageWarning
                                           || root.attachmentMissingCount > 0
    readonly property var attachmentPolicyValues: ["all", "ngOnly", "off"]
    readonly property var attachmentPolicyLabels: [
        Language.text("归档全部图像"),
        Language.text("仅归档 NG"),
        Language.text("不归档图像")
    ]
    readonly property var offlinePolicyValues: ["warn", "block"]
    readonly property var offlinePolicyLabels: [
        Language.text("仅告警并继续写入"),
        Language.text("达到上限时阻断")
    ]

    function loadConfiguration() {
        if (!root.store)
            return
        var config = root.store.configuration()
        enabledToggle.checked = config.enabled === true
        hostField.text = config.host || "127.0.0.1"
        portField.text = String(config.port || 5432)
        databaseField.text = config.database || "machinevision"
        userField.text = config.user || "machinevision"
        passwordField.text = config.password || ""
        var sslIdx = sslBox.find(config.sslMode || "prefer")
        // find 失败回退到 prefer，而非 clamp 到 0（disable，最弱模式）
        sslBox.currentIndex = sslIdx >= 0 ? sslIdx : Math.max(0, sslBox.find("prefer"))
        machineField.text = config.machineName || ""
        stationField.text = config.stationName || ""
        root.connectTimeoutSeconds = Number(config.connectTimeout || 5)
        root.loadStoragePolicy(config)
    }

    function loadStoragePolicy(config) {
        var source = config && typeof config === "object" ? config : ({})
        attachmentPolicyBox.currentIndex = Math.max(
                    0, root.attachmentPolicyValues.indexOf(
                           String(source.attachmentPolicy || "ngOnly")))
        offlinePolicyBox.currentIndex = Math.max(
                    0, root.offlinePolicyValues.indexOf(
                           String(source.offlinePolicy || "warn")))
        retentionField.value = Number(source.retentionDays !== undefined
                                      ? source.retentionDays : 90)
        maxPendingField.value = Number(source.maxPending !== undefined
                                       ? source.maxPending : 20000)
        shiftStartField.value = Number(source.shiftStartHour !== undefined
                                       ? source.shiftStartHour : 8)
        shiftHoursField.value = Number(source.shiftHours !== undefined
                                       ? source.shiftHours : 12)
        attachmentWarnField.value = Number(source.attachmentWarnFreeMb !== undefined
                                           ? source.attachmentWarnFreeMb : 1024)
    }

    function configuration() {
        return {
            enabled: enabledToggle.checked,
            host: hostField.text.trim(),
            port: Number(portField.text || 5432),
            database: databaseField.text.trim(),
            user: userField.text.trim(),
            password: passwordField.text,
            sslMode: sslBox.currentText,
            connectTimeout: root.connectTimeoutSeconds,
            machineName: machineField.text.trim(),
            stationName: stationField.text.trim(),
            attachmentPolicy: root.attachmentPolicyValues[Math.max(
                                  0, attachmentPolicyBox.currentIndex)] || "ngOnly",
            retentionDays: retentionField.value,
            maxPending: maxPendingField.value,
            offlinePolicy: root.offlinePolicyValues[Math.max(
                               0, offlinePolicyBox.currentIndex)] || "warn",
            shiftStartHour: shiftStartField.value,
            shiftHours: shiftHoursField.value,
            attachmentWarnFreeMb: attachmentWarnField.value
        }
    }

    function formatBytes(value) {
        var bytes = Number(value)
        if (!isFinite(bytes) || bytes < 0)
            return "—"
        if (bytes >= 1024 * 1024 * 1024)
            return (bytes / (1024 * 1024 * 1024)).toFixed(2) + " GiB"
        if (bytes >= 1024 * 1024)
            return (bytes / (1024 * 1024)).toFixed(1) + " MiB"
        if (bytes >= 1024)
            return (bytes / 1024).toFixed(1) + " KiB"
        return String(Math.round(bytes)) + " B"
    }

    function saveAndConnect() {
        if (!root.store)
            return false
        if (root.environmentLocked) {
            root.message = Language.text("当前配置来自环境变量，界面暂不能覆盖。")
            return false
        }
        if (!root.store.applyConfiguration(root.configuration())) {
            root.message = root.store.lastError
            return false
        }
        root.message = enabledToggle.checked ? "配置已保存，正在连接 PostgreSQL"
                                            : "配置已保存，生产数据写入已关闭"
        return true
    }

    function retryFailedRecords() {
        if (!root.store || typeof root.store.retryFailedRecords !== "function") {
            root.message = Language.text("当前存储不支持失败记录补传")
            return false
        }
        root.store.retryFailedRecords()
        root.message = Language.text("已触发失败记录补传")
        return true
    }

    function pruneAttachmentArchive() {
        if (!root.store || typeof root.store.pruneAttachmentArchive !== "function") {
            root.message = Language.text("当前存储不支持附件清理")
            return false
        }
        root.store.pruneAttachmentArchive()
        root.message = Language.text("已触发过期附件清理")
        return true
    }

    // 表单项：标签在上、控件在下，便于两列网格在最小窗口下保持可读宽度。
    component FormField: ColumnLayout {
        id: fieldRoot

        property string labelText: ""
        property int fieldWidth: Theme.fieldMediumWidth
        default property alias contentData: fieldContent.data

        Layout.fillWidth: false
        Layout.preferredWidth: fieldWidth
        spacing: 4

        Label {
            Layout.fillWidth: true
            text: fieldRoot.labelText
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

    component DatabaseField: FluentTextField {
        Layout.fillWidth: true
        Layout.preferredHeight: 36
        font.pixelSize: Theme.fontBodyLarge
    }

    component ActionButton: FluentActionButton {
        compactButton: false
    }

    component SummaryRow: RowLayout {
        id: summaryRow

        property string labelText: ""
        property string valueText: ""
        property color valueColor: Theme.textSecondary

        Layout.fillWidth: true
        spacing: 8

        Label {
            Layout.fillWidth: true
            text: summaryRow.labelText
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
        }
        Label {
            text: summaryRow.valueText
            color: summaryRow.valueColor
            font.family: Theme.fontFamilyMono
            font.pixelSize: Theme.fontCaption
            font.weight: Font.Medium
            Behavior on color {
                ColorAnimation { duration: Theme.motionNormal }
            }
        }
    }

    component TableNameRow: RowLayout {
        id: tableRow

        property string tableName: ""
        property string tableDescription: ""

        Layout.fillWidth: true
        spacing: 8

        Label {
            Layout.fillWidth: true
            text: tableRow.tableName
            color: Theme.textSecondary
            font.family: Theme.fontFamilyMono
            font.pixelSize: Theme.fontCaption
            elide: Text.ElideRight
        }
        Label {
            text: tableRow.tableDescription
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontCaption
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 14

        FluentPageHeader {
            title: Language.text("生产数据库")
            section: Language.text("系统")
            subtitle: Language.text("本地生产账本、PostgreSQL 镜像同步与存储策略")
            iconName: "database"

            ActionButton {
                compactButton: true
                iconName: "history"
                label: Language.text("工位运维")
                available: root.stationStore !== null
                onClicked: stationOperationsDialog.openDialog("")
            }
            ActionButton {
                compactButton: true
                iconName: "outline"
                label: Language.text("质量规格")
                available: root.store !== null
                onClicked: qualitySpecDialog.openDialog()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 14

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: Theme.panel
                radius: Theme.cardRadius
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Label {
                            text: Language.text("连接参数")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSubtitle
                            font.weight: Font.DemiBold
                        }
                        Item { Layout.fillWidth: true }
                        Label {
                            visible: root.store && root.store.usingEnvironment
                            text: Language.text("当前配置来自环境变量，界面暂不能覆盖。")
                            color: Theme.warning
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                    }

                    ScrollView {
                        id: configurationScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: availableWidth
                        rightPadding: 8
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        ScrollBar.vertical: FluentScrollBar { }

                        ColumnLayout {
                            id: configurationColumn
                            width: Math.max(0, configurationScroll.availableWidth - 6)
                            spacing: 12

                            FluentDetailSection {
                                title: Language.text("写入设置")
                                enabled: !root.environmentLocked

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("启用 PostgreSQL 生产数据写入")
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontBodyLarge
                                        font.weight: Font.DemiBold
                                    }

                                    FluentSwitch {
                                        id: enabledToggle
                                        objectName: "databaseEnabledToggle"
                                        Layout.preferredWidth: 42
                                        Layout.preferredHeight: 24
                                        checked: false
                                    }
                                }
                            }

                            // 服务器与数据库：连接相关参数
                            FluentDetailSection {
                                id: serverCard
                                title: Language.text("服务器")
                                contentSpacing: 10
                                enabled: !root.environmentLocked

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 12

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 14

                                        FormField {
                                            fieldWidth: Theme.fieldWideWidth
                                            labelText: Language.text("主机")
                                            DatabaseField {
                                                id: hostField
                                                objectName: "databaseHostField"
                                                placeholderText: "127.0.0.1"
                                            }
                                        }
                                        FormField {
                                            fieldWidth: Theme.fieldNumericWidth + 8
                                            labelText: Language.text("端口")
                                            DatabaseField {
                                                id: portField
                                                objectName: "databasePortField"
                                                inputMethodHints: Qt.ImhDigitsOnly
                                                placeholderText: "5432"
                                                validator: IntValidator { bottom: 1; top: 65535 }
                                            }
                                        }
                                        Item { Layout.fillWidth: true }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 14

                                        FormField {
                                            fieldWidth: 180
                                            labelText: Language.text("数据库")
                                            DatabaseField { id: databaseField; placeholderText: "machinevision" }
                                        }
                                        FormField {
                                            fieldWidth: Theme.fieldShortWidth + 16
                                            labelText: Language.text("SSL 模式")
                                            FluentComboBox {
                                                id: sslBox
                                                objectName: "databaseSslBox"
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 36
                                                font.pixelSize: Theme.fontBodyLarge
                                                model: ["disable", "allow", "prefer", "require", "verify-ca", "verify-full"]
                                            }
                                        }
                                        Item { Layout.fillWidth: true }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 14

                                        FormField {
                                            fieldWidth: 180
                                            labelText: Language.text("用户名")
                                            DatabaseField { id: userField; placeholderText: "machinevision" }
                                        }
                                        FormField {
                                            fieldWidth: 180
                                            labelText: Language.text("密码")
                                            DatabaseField {
                                                id: passwordField
                                                echoMode: TextInput.Password
                                                placeholderText: Language.text("数据库密码")
                                            }
                                        }
                                        Item { Layout.fillWidth: true }
                                    }
                                }
                            }

                            // 站点标识：写入生产数据时用于区分设备和工位
                            FluentDetailSection {
                                id: siteCard
                                title: Language.text("设备标识")
                                contentSpacing: 10
                                enabled: !root.environmentLocked

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 14

                                    FormField {
                                        fieldWidth: 270
                                        labelText: Language.text("设备名称")
                                        DatabaseField { id: machineField; placeholderText: Language.text("产线设备名称") }
                                    }
                                    FormField {
                                        fieldWidth: 190
                                        labelText: Language.text("工位名称")
                                        DatabaseField { id: stationField; placeholderText: Language.text("例如：检测工位 1") }
                                    }
                                    Item { Layout.fillWidth: true }
                                }
                            }

                            FluentDetailSection {
                                id: storageCard
                                title: Language.text("存储策略")
                                contentSpacing: 10
                                enabled: !root.environmentLocked

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 12

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 14

                                        FormField {
                                            fieldWidth: Theme.fieldMediumWidth
                                            labelText: Language.text("图像归档")
                                            FluentComboBox {
                                                id: attachmentPolicyBox
                                                objectName: "databaseAttachmentPolicyBox"
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 36
                                                font.pixelSize: Theme.fontBodyLarge
                                                model: root.attachmentPolicyLabels
                                            }
                                        }
                                        FormField {
                                            fieldWidth: 136
                                            labelText: Language.text("保留天数")
                                            FluentSpinBox {
                                                id: retentionField
                                                objectName: "databaseRetentionDaysField"
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 36
                                                from: 0
                                                to: 3650
                                                stepSize: 30
                                                value: 90
                                            }
                                        }
                                        FormField {
                                            fieldWidth: Theme.fieldMediumWidth
                                            labelText: Language.text("断网策略")
                                            FluentComboBox {
                                                id: offlinePolicyBox
                                                objectName: "databaseOfflinePolicyBox"
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 36
                                                font.pixelSize: Theme.fontBodyLarge
                                                model: root.offlinePolicyLabels
                                            }
                                        }
                                        Item { Layout.fillWidth: true }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 14

                                        FormField {
                                            fieldWidth: 170
                                            labelText: Language.text("待同步上限")
                                            FluentSpinBox {
                                                id: maxPendingField
                                                objectName: "databaseMaxPendingField"
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 36
                                                from: 100
                                                to: 1000000
                                                stepSize: 1000
                                                value: 20000
                                            }
                                        }
                                        FormField {
                                            fieldWidth: 136
                                            labelText: Language.text("班次开始")
                                            FluentSpinBox {
                                                id: shiftStartField
                                                objectName: "databaseShiftStartField"
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 36
                                                from: 0
                                                to: 23
                                                stepSize: 1
                                                value: 8
                                            }
                                        }
                                        FormField {
                                            fieldWidth: 136
                                            labelText: Language.text("班次时长（小时）")
                                            FluentSpinBox {
                                                id: shiftHoursField
                                                objectName: "databaseShiftHoursField"
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 36
                                                from: 1
                                                to: 24
                                                stepSize: 1
                                                value: 12
                                            }
                                        }
                                        FormField {
                                            fieldWidth: 170
                                            labelText: Language.text("低磁盘告警（MB）")
                                            FluentSpinBox {
                                                id: attachmentWarnField
                                                objectName: "databaseAttachmentWarnFreeField"
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 36
                                                from: 0
                                                to: 1048576
                                                stepSize: 256
                                                value: 1024
                                            }
                                        }
                                        Item { Layout.fillWidth: true }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("保留天数为 0 时不自动清理附件；低磁盘告警阈值设为 0 时关闭提醒。")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.WordWrap
                                    }
                                }
                            }

                            Item {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 4
                            }
                        }
                    }

                    FluentFormFooter {
                        statusText: root.store && root.store.lastError !== ""
                                    ? Language.status(root.store.lastError)
                                    : Language.status(root.message)
                        statusTone: root.store && root.store.lastError !== "" ? "danger"
                                    : root.store && root.store.connected ? "success" : "neutral"

                        ActionButton {
                            label: Language.text("断开")
                            danger: true
                            compactButton: true
                            available: root.store && root.store.connected
                            onClicked: root.store.disconnectDatabase()
                        }
                        ActionButton {
                            label: Language.text("保存并连接")
                            primary: true
                            compactButton: true
                            available: !(root.store && root.store.usingEnvironment)
                            onClicked: root.saveAndConnect()
                        }
                    }
                }
            }

            ScrollView {
                id: summaryScroll
                Layout.preferredWidth: 308
                Layout.minimumWidth: 260
                Layout.maximumWidth: 340
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                ScrollBar.vertical: FluentScrollBar { }

                ColumnLayout {
                    width: Math.max(0, summaryScroll.availableWidth - 8)
                    spacing: 12

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: journalColumn.implicitHeight + 28
                        color: Theme.panel
                        radius: Theme.cardRadius
                        border.width: 1
                        border.color: root.journalWarning ? Theme.warning : Theme.border

                        ColumnLayout {
                            id: journalColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 14
                            spacing: 8

                            FluentPanelHeader {
                                title: Language.text("本地生产账本")
                                meta: root.journalHealthy ? Language.text("健康")
                                                          : Language.text("不可用")
                            }

                            SummaryRow {
                                labelText: Language.text("本地记录")
                                valueText: root.store ? String(root.localSavedCount) : "—"
                            }
                            SummaryRow {
                                labelText: Language.text("结构版本")
                                valueText: root.journalSchemaVersion > 0
                                           ? "v" + String(root.journalSchemaVersion) : "—"
                                valueColor: root.journalSchemaVersion > 0
                                            ? Theme.success : Theme.textSecondary
                            }
                            SummaryRow {
                                labelText: Language.text("待同步")
                                valueText: root.store ? String(root.pendingCount) : "—"
                                valueColor: root.pendingCount > 0 ? Theme.warning
                                                                  : Theme.textSecondary
                            }
                            SummaryRow {
                                labelText: Language.text("失败待传")
                                valueText: root.store ? String(root.failedCount) : "—"
                                valueColor: root.failedCount > 0 ? Theme.danger
                                                                 : Theme.success
                            }
                            SummaryRow {
                                labelText: Language.text("已同步")
                                valueText: root.store ? String(root.syncedCount) : "—"
                                valueColor: Theme.success
                            }
                            SummaryRow {
                                labelText: Language.text("同步队列")
                                valueText: root.queueLimitReached
                                           ? Language.text("已达到上限")
                                           : (root.journalHealthy ? Language.text("正常")
                                                                   : Language.text("不可用"))
                                valueColor: root.queueLimitReached ? Theme.warning
                                            : root.journalHealthy ? Theme.success
                                                                  : Theme.textSecondary
                            }
                            SummaryRow {
                                labelText: Language.text("图像附件")
                                valueText: String(root.attachmentCount) + " · "
                                           + root.formatBytes(root.attachmentBytes)
                            }
                            SummaryRow {
                                labelText: Language.text("附件缺失")
                                valueText: String(root.attachmentMissingCount)
                                valueColor: root.attachmentMissingCount > 0
                                            ? Theme.danger : Theme.success
                            }
                            SummaryRow {
                                labelText: Language.text("磁盘剩余")
                                valueText: root.formatBytes(root.diskAvailableBytes)
                                valueColor: root.storageWarning ? Theme.warning
                                                                : Theme.textSecondary
                            }

                            Label {
                                Layout.fillWidth: true
                                visible: root.journalWarning
                                text: root.attachmentMissingCount > 0
                                      ? Language.text("存在缺失的附件文件，请检查归档目录。")
                                      : Language.text("存储空间或同步队列已达到告警条件。")
                                color: Theme.warning
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.WordWrap
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 1
                                color: Theme.border
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                ActionButton {
                                    Layout.fillWidth: true
                                    compactButton: true
                                    label: Language.text("重试失败")
                                    available: root.store && root.failedCount > 0
                                    onClicked: root.retryFailedRecords()
                                }
                                ActionButton {
                                    Layout.fillWidth: true
                                    compactButton: true
                                    label: Language.text("清理附件")
                                    available: root.store && root.journalHealthy
                                    onClicked: root.pruneAttachmentArchive()
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                text: root.journalPath !== "" ? root.journalPath : "—"
                                color: Theme.textMuted
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontMicro
                                wrapMode: Text.WrapAnywhere
                            }
                            Label {
                                Layout.fillWidth: true
                                visible: root.migrationBackupPath !== ""
                                text: Language.text("迁移备份") + "\n" + root.migrationBackupPath
                                color: Theme.textMuted
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontMicro
                                wrapMode: Text.WrapAnywhere
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: statusColumn.implicitHeight + 28
                        color: Theme.panel
                        radius: Theme.cardRadius
                        border.width: 1
                        border.color: Theme.border

                        ColumnLayout {
                            id: statusColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 14
                            spacing: 8

                            FluentPanelHeader { title: Language.text("连接状态") }

                            SummaryRow {
                                labelText: Language.text("状态")
                                valueText: root.store && root.store.connected ? Language.text("已连接")
                                           : root.store && root.store.connecting ? Language.text("正在连接")
                                           : Language.text("未连接")
                                valueColor: root.store && root.store.connected ? Theme.success
                                            : root.store && root.store.connecting ? Theme.warning
                                            : Theme.textSecondary
                            }
                            SummaryRow {
                                labelText: Language.text("本次已写入")
                                valueText: root.store ? String(root.store.storedCount) : "—"
                            }
                            SummaryRow {
                                labelText: Language.text("缓存待传")
                                valueText: root.store ? String(root.store.pendingCount) : "—"
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: tablesColumn.implicitHeight + 28
                        color: Theme.panel
                        radius: Theme.cardRadius
                        border.width: 1
                        border.color: Theme.border

                        ColumnLayout {
                            id: tablesColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 14
                            spacing: 8

                            FluentPanelHeader {
                                title: Language.text("数据结构")
                                meta: "PG v2 · SQLite v"
                                      + (root.journalSchemaVersion > 0
                                         ? String(root.journalSchemaVersion) : "—")
                            }
                            Label {
                                text: Language.text("PostgreSQL 镜像")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                            TableNameRow { tableName: "mv_production_runs"; tableDescription: Language.text("生产批次") }
                            TableNameRow { tableName: "mv_inspections"; tableDescription: Language.text("单点检测结果") }
                            TableNameRow { tableName: "mv_logs"; tableDescription: Language.text("运行日志") }
                            TableNameRow { tableName: "mv_errors"; tableDescription: Language.text("错误记录") }
                            TableNameRow { tableName: "mv_workpieces"; tableDescription: Language.text("工件与生产记录") }
                            TableNameRow { tableName: "mv_record_events"; tableDescription: Language.text("流转历史事件") }
                            TableNameRow { tableName: "mv_record_templates"; tableDescription: Language.text("不可变记录模板") }
                            TableNameRow { tableName: "mv_record_field_values"; tableDescription: Language.text("动态字段投影") }
                            TableNameRow { tableName: "mv_attachments"; tableDescription: Language.text("图像附件") }
                            TableNameRow { tableName: "mv_quality_specs"; tableDescription: Language.text("质量规格版本") }
                            TableNameRow { tableName: "mv_output_targets"; tableDescription: Language.text("外部输出目标") }
                            TableNameRow { tableName: "mv_output_deliveries"; tableDescription: Language.text("输出投递状态") }
                            TableNameRow { tableName: "mv_delivery_events"; tableDescription: Language.text("投递事件回执") }
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 1
                                color: Theme.border
                            }
                            Label {
                                text: Language.text("本地生产账本")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                            TableNameRow { tableName: "workpieces"; tableDescription: Language.text("工件与生产记录") }
                            TableNameRow { tableName: "record_events"; tableDescription: Language.text("返修与流转事件") }
                            TableNameRow { tableName: "inspections"; tableDescription: Language.text("单点检测结果") }
                            TableNameRow { tableName: "production_logs"; tableDescription: Language.text("运行日志") }
                            TableNameRow { tableName: "production_errors"; tableDescription: Language.text("错误记录") }
                            TableNameRow { tableName: "attachments"; tableDescription: Language.text("永久图像归档") }
                            TableNameRow { tableName: "record_templates"; tableDescription: Language.text("不可变记录模板") }
                            TableNameRow { tableName: "record_field_values"; tableDescription: Language.text("动态字段投影") }
                            TableNameRow { tableName: "quality_specs"; tableDescription: Language.text("质量规格版本") }
                            TableNameRow { tableName: "output_targets"; tableDescription: Language.text("外部输出目标") }
                            TableNameRow { tableName: "outbox"; tableDescription: Language.text("持久同步队列") }
                            TableNameRow { tableName: "sync_receipts"; tableDescription: Language.text("同步回执") }
                            TableNameRow { tableName: "output_deliveries"; tableDescription: Language.text("外部投递账本") }
                            TableNameRow { tableName: "delivery_events"; tableDescription: Language.text("投递事件回执") }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: pathColumn.implicitHeight + 28
                        color: Theme.panel
                        radius: Theme.cardRadius
                        border.width: 1
                        border.color: Theme.border

                        ColumnLayout {
                            id: pathColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 14
                            spacing: 8

                            FluentPanelHeader { title: Language.text("配置文件") }

                            Label {
                                Layout.fillWidth: true
                                text: root.store && root.store.configurationPath
                                      ? String(root.store.configurationPath) : "—"
                                color: Theme.textSecondary
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.WrapAnywhere
                            }
                            Label {
                                Layout.fillWidth: true
                                text: Language.text("修改后点击「保存并连接」生效")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                }
            }
        }
    }

    Component.onCompleted: loadConfiguration()

    Connections {
        target: root.store
        function onConfigurationChanged() { root.loadConfiguration() }
    }

    QualitySpecDialog {
        id: qualitySpecDialog
        store: root.store
        onSpecRegistered: function(specId, version) {
            root.message = Language.text("已发布质量规格")
                    + " " + String(specId) + " v" + String(version)
        }
    }

    StationOperationsDialog {
        id: stationOperationsDialog
        store: root.stationStore
    }
}
