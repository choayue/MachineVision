pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.authManager
import com.lcy.core
import com.lcy.language
import com.lcy.theme
import "../components"
import "../dialogs"
import "../logic/ExportUtils.js" as ExportUtils
import "../logic/ExportPresetStore.js" as ExportPresets
import "../logic/QueryPresetStore.js" as QueryPresets

// 生产数据查询：分页、日期时间过滤、排序字段/升降序可选。
Item {
    id: root

    signal imageRequested(string path)

    property var store: null
    property int revision: 0
    property int requestId: 0
    property bool loading: false
    property string message: ""
    property var rows: []
    property var columns: []
    property int totalRows: 0
    property int currentPage: 1
    property int pageSize: 50
    property string dataset: "inspections"
    property string sortField: "measured_at"
    property string sortOrder: "desc"
    property string viewMode: "table"
    property int selectedRowIndex: -1
    property bool showSensitive: false
    property int trendRequestId: 0
    property bool trendLoading: false
    property string trendMessage: ""
    property int trendRevision: 0
    property var trendRows: []
    property var querySummary: ({})
    property var extraFilters: ({})
    property var queryableRecordFields: []
    property var dynamicFilterRows: []
    property bool queryableFieldsLoaded: false
    property bool queryableFieldsLoading: false
    property int queryableFieldsRequestId: 0
    property int dynamicFilterRowSequence: 0
    property string queryableFieldsMessage: ""
    property string contextFilterLabel: ""
    property string operationMessage: ""
    property string pendingSelectionKey: ""
    property var metricKeys: []
    property var metricLabels: []
    property string metricKey: ""
    property var tableResultsLift: Translate { y: 0 }
    property var spcResultsLift: Translate { y: 0 }
    property string pendingDataset: ""
    property int qualityRevision: 0
    property var pendingQualityDerivation: null
    property var qualityGroups: []
    property int qualityGroupIndex: 0
    property var qualitySummary: ({})
    property string qualitySpecId: ""
    property string qualityStation: ""
    property string qualityProductCode: ""
    property string qualityMetricId: ""
    property int qualitySideIndex: 0
    property bool qualityOutOfSpecOnly: false
    property string dataExportPath: ""
    property int dataExportRequestId: 0
    property bool dataExporting: false
    property int dataExportPage: 1
    property string dataExportDataset: ""
    property var dataExportColumns: []
    property var dataExportSelectedColumns: []
    property var dataExportRows: []
    property var dataExportOptions: ({})
    property bool dataExportTruncated: false
    property string dataExportFeedbackText: ""
    property var dataExportPresetStore: ({})
    property int dataExportPresetIndex: 0
    property string dataExportPresetName: ""
    property string dataExportPresetFeedbackText: ""
    property bool dataExportPresetFeedbackIsError: false
    property string dataExportPresetPendingDelete: ""
    property var queryPresetStore: ({})
    property int queryPresetIndex: 0
    property string queryPresetName: ""
    property string queryPresetFeedbackText: ""
    property bool queryPresetFeedbackIsError: false
    property string queryPresetPendingDelete: ""
    property var queryPresetExtraCriteria: ({})
    property string filterRecordId: ""
    property string filterSerialNumber: ""
    property string filterBatchNumber: ""
    property string filterStationName: ""
    property string filterProductCode: ""
    property string filterTemplateId: ""
    property string filterOutputId: ""
    property string filterDeliveryId: ""
    property int filterOutcomeIndex: 0

    readonly property var dataExportPresetChoices:
        ExportPresets.choicesFor(dataExportPresetStore, dataset, columns,
                                 Language.text("全部列"))
    readonly property var dataExportPresetLabels:
        dataExportPresetChoices.map(function(choice) {
            return String(choice.name || "")
        })
    readonly property string selectedDataExportPresetName: {
        const choices = dataExportPresetChoices
        if (dataExportPresetIndex < 0 || dataExportPresetIndex >= choices.length)
            return ""
        return String(choices[dataExportPresetIndex].name || "")
    }
    readonly property bool canDeleteDataExportPreset:
        dataExportPresetIndex > 0
        && dataExportPresetIndex < dataExportPresetChoices.length
    readonly property var queryPresetChoices:
        QueryPresets.choicesFor(queryPresetStore, dataset,
                                Language.text("选择查询预设"))
    readonly property var queryPresetLabels:
        queryPresetChoices.map(function(choice) {
            return String(choice.name || "")
        })
    readonly property var queryableFieldNames:
        queryableRecordFields.map(function(field) {
            return String(field.name || "")
        })
    readonly property string selectedQueryPresetName: {
        const choices = queryPresetChoices
        if (queryPresetIndex < 0 || queryPresetIndex >= choices.length)
            return ""
        return String(choices[queryPresetIndex].name || "")
    }
    readonly property bool canApplyQueryPreset:
        queryPresetIndex > 0
        && queryPresetIndex < queryPresetChoices.length
    readonly property bool canDeleteQueryPreset: canApplyQueryPreset

    readonly property var datasetKeys: [
        "workpieces", "inspections", "runs", "logs", "errors", "attachments",
        "workpieceHistory", "productionStats", "recordTemplates", "outputTargets",
        "outputDeliveries", "mesDeliveries", "deliveryEvents", "qualitySpecs",
        "qualityTrend", "qualityAlerts"
    ]
    readonly property var datasetLabels: [
        Language.text("工件记录"), Language.text("检测结果"), Language.text("生产批次"),
        Language.text("日志"), Language.text("错误"), Language.text("图像附件"),
        Language.text("流转历史"), Language.text("班次统计"), Language.text("记录模板"),
        Language.text("输出目标"), Language.text("输出投递"), Language.text("MES 投递"),
        Language.text("投递事件"), Language.text("质量规格"), Language.text("质量趋势 / Cpk"),
        Language.text("越界告警")
    ]
    readonly property var datasetGroups: [
        { key: "records", label: Language.text("生产记录"),
          datasets: ["workpieces", "inspections", "runs", "logs", "errors"] },
        { key: "quality", label: Language.text("质量与统计"),
          datasets: ["qualitySpecs", "qualityTrend", "qualityAlerts",
                     "attachments", "workpieceHistory", "productionStats"] },
        { key: "configuration", label: Language.text("模板与目标"),
          datasets: ["recordTemplates", "outputTargets"] },
        { key: "delivery", label: Language.text("外部投递"),
          datasets: ["outputDeliveries", "mesDeliveries", "deliveryEvents"] }
    ]
    readonly property var datasetGroupLabels: {
        var labels = []
        for (var i = 0; i < datasetGroups.length; ++i)
            labels.push(datasetGroups[i].label)
        return labels
    }
    readonly property int datasetGroupIndex: {
        for (var i = 0; i < datasetGroups.length; ++i) {
            if (datasetGroups[i].datasets.indexOf(dataset) >= 0)
                return i
        }
        return 0
    }
    readonly property var activeDatasetKeys: datasetGroups[datasetGroupIndex].datasets
    readonly property var activeDatasetLabels: {
        var labels = []
        for (var i = 0; i < activeDatasetKeys.length; ++i) {
            var index = datasetKeys.indexOf(activeDatasetKeys[i])
            labels.push(index >= 0 ? datasetLabels[index] : activeDatasetKeys[i])
        }
        return labels
    }
    readonly property var contextDatasetKeys: [
        "workpieces", "attachments", "recordTemplates", "outputTargets",
        "outputDeliveries", "mesDeliveries"
    ]
    readonly property var serverPagedDatasetKeys: ["productionStats", "recordTemplates",
                                                    "outputTargets", "qualitySpecs",
                                                    "qualityTrend"]
    readonly property bool traceFilterAvailable: [
        "workpieces", "inspections", "runs", "attachments", "productionStats"
    ].indexOf(dataset) >= 0
    readonly property bool historyFilterAvailable: dataset === "workpieceHistory"
    readonly property bool deliveryFilterAvailable: [
        "outputDeliveries", "mesDeliveries", "deliveryEvents"
    ].indexOf(dataset) >= 0
    readonly property bool advancedFilterVisible: traceFilterAvailable
                                                  || historyFilterAvailable
                                                  || deliveryFilterAvailable
    readonly property bool recordFilterVisible: (traceFilterAvailable
                                                 && dataset !== "productionStats")
                                                || historyFilterAvailable
                                                || deliveryFilterAvailable
    readonly property bool identityFilterVisible: traceFilterAvailable
                                                   && dataset !== "productionStats"
    readonly property bool productFilterVisible: ["workpieces", "inspections", "runs",
                                                  "productionStats"].indexOf(dataset) >= 0
    readonly property bool templateFilterVisible: ["workpieces", "runs",
                                                   "productionStats"].indexOf(dataset) >= 0
    readonly property bool outputFilterVisible: deliveryFilterAvailable
    readonly property bool deliveryIdFilterVisible: dataset === "deliveryEvents"
    readonly property var filterOutcomeValues: dataset === "deliveryEvents"
            ? ["", "acknowledged", "retry", "failed"]
            : ["", "pending", "acknowledged", "failed", "retry_due"]
    readonly property var filterOutcomeLabels: dataset === "deliveryEvents"
            ? [Language.text("全部结果"), Language.text("已确认"), Language.text("待重试"),
               Language.text("失败")]
            : [Language.text("全部状态"), Language.text("待投递"), Language.text("已确认"),
               Language.text("失败"), Language.text("到期待重试")]
    function sortOptionsFor(key) {
        if (key === "workpieces")
            return ["started_at", "finished_at", "record_id", "run_id", "serial_number",
                    "batch_number", "machine_name", "station_name", "recipe_name",
                    "product_code", "template_id", "status", "verdict", "cycle_ms",
                    "total_points", "ok_points", "ng_points", "template_version",
                    "template_checksum", "calibration_version", "revision"]
        if (key === "runs")
            return ["started_at", "finished_at", "run_id", "machine_name", "station_name",
                    "recipe_name", "product_code", "total_points", "ok_points", "ng_points",
                    "success", "aborted"]
        if (key === "logs")
            return ["occurred_at", "log_level", "source", "message", "id"]
        if (key === "errors")
            return ["occurred_at", "source", "error_code", "message", "run_id", "id"]
        if (key === "attachments")
            return ["captured_at", "created_at", "attachment_id", "record_id", "kind",
                    "byte_size", "missing"]
        if (key === "workpieceHistory")
            return ["occurred_at", "event_type", "record_id", "original_record_id",
                    "actor", "event_id"]
        if (key === "productionStats")
            return ["shift_start", "started", "completed", "ok", "ng", "yield_percent",
                    "avg_cycle_ms", "p50_cycle_ms", "p95_cycle_ms", "downtime_ms",
                    "downtime_count", "top_downtime_reason", "product_change_count"]
        if (key === "recordTemplates")
            return ["template_id", "version", "name", "created_at", "built_in"]
        if (key === "outputTargets")
            return ["output_id", "name", "adapter", "enabled", "updated_at"]
        if (key === "outputDeliveries" || key === "mesDeliveries")
            return ["updated_at", "created_at", "delivery_id", "output_id", "record_id",
                    "status", "attempts", "last_attempt_at"]
        if (key === "deliveryEvents")
            return ["occurred_at", "delivery_id", "output_id", "record_id",
                    "outcome", "event_id"]
        if (key === "qualitySpecs")
            return ["spec_id", "version", "name", "recipe_id", "recipe_version",
                    "product_code", "station_name", "metrics_count", "created_at"]
        if (key === "qualityTrend")
            return ["product_code", "spec_id", "spec_version", "station_name",
                    "recipe_name", "metric_name", "sample_count", "mean",
                    "sigma", "cp", "cpk", "capability_status"]
        if (key === "qualityAlerts")
            return ["occurred_at", "product_code", "spec_id", "spec_version",
                    "station_name", "recipe_name", "metric_name", "value",
                    "side", "limit_value"]
        return ["measured_at", "id", "record_id", "run_id", "serial_number",
                "batch_number", "machine_name", "station_name", "recipe_name",
                "product_code", "point_id", "point_index", "x_mm", "y_mm", "z_mm",
                "verdict", "ok", "error_message", "calibration_version"]
    }
    readonly property var sortOptions: sortOptionsFor(dataset)
    readonly property bool serverPaged: serverPagedDatasetKeys.indexOf(dataset) < 0
    readonly property int totalPages: serverPaged
                                      ? Math.max(1, Math.ceil(totalRows / pageSize)) : 1
    readonly property bool spcAvailable: dataset === "inspections"
                                         || dataset === "qualityTrend"
    readonly property bool qualityTrendMode: dataset === "qualityTrend"
    readonly property bool isQualityDataset: dataset === "qualitySpecs"
                                             || dataset === "qualityTrend"
                                             || dataset === "qualityAlerts"
    readonly property var qualityTrendColumns: [
        "product_code", "spec_id", "spec_version", "station_name", "recipe_name",
        "metric_name", "sample_count", "mean", "sigma", "lower_spec_limit",
        "upper_spec_limit", "cp", "cpk", "capability_status",
        "specification_out_count"
    ]
    readonly property var qualitySideValues: ["", "above", "below"]
    readonly property var qualitySideLabels: [
        Language.text("全部方向"), Language.text("超上限"), Language.text("低于下限")
    ]
    readonly property var selectedRow: selectedRowIndex >= 0 && selectedRowIndex < rows.length
                                        ? rows[selectedRowIndex] : null
    onSelectedRowIndexChanged: root.cancelPendingQualityDerivation()
    onStoreChanged: {
        root.cancelPendingQualityDerivation()
        root.invalidateQueryableRecordFields()
    }
    readonly property var outputAdapterSuggestions: {
        const values = []
        if (dataset !== "outputTargets")
            return values
        for (let index = 0; index < rows.length; ++index) {
            const adapter = String(rows[index]
                                   && rows[index].adapter !== undefined
                                   && rows[index].adapter !== null
                                   ? rows[index].adapter : "").trim().toLowerCase()
            if (adapter !== "" && values.indexOf(adapter) < 0)
                values.push(adapter)
        }
        return values
    }
    readonly property bool showInspectionDetail: dataset === "inspections" && selectedRow !== null
    readonly property bool showQualitySpecDetail: dataset === "qualitySpecs"
                                                  && selectedRow !== null
    readonly property bool showProductionDetail: selectedRow !== null
                                                && contextDatasetKeys.indexOf(dataset) >= 0
    readonly property var selectedQualityGroup: {
        qualityRevision
        if (qualityGroups.length === 0 || qualityGroupIndex < 0
                || qualityGroupIndex >= qualityGroups.length)
            return ({})
        return qualityGroups[qualityGroupIndex] || ({})
    }
    readonly property var qualityGroupLabels: {
        qualityRevision
        var labels = []
        for (var i = 0; i < qualityGroups.length; ++i) {
            const group = qualityGroups[i] || ({})
            var label = String(group.product_code || "—")
                    + " · " + String(group.spec_id || "unconfigured")
                    + " v" + String(group.spec_version || 0)
                    + " · " + String(group.station_name || "—")
                    + " · " + String(group.metric_name || group.metric_id || "—")
                    + " (n=" + String(group.sample_count || 0) + ")"
            labels.push(label)
        }
        return labels
    }
    readonly property var selectedItems: rowItems(selectedRow)
    readonly property var trendStats: qualityTrendMode
                                      ? calculateQualityTrend(selectedQualityGroup)
                                      : calculateTrend()
    readonly property var trendStatModel: {
        const stats = root.trendStats
        if (!qualityTrendMode) {
            return [
                { label: Language.text("样本数"), value: String(stats.count) },
                { label: Language.text("平均值"),
                  value: root.valueText(stats.mean, 4), tone: "accent" },
                { label: Language.text("标准差 σ"),
                  value: root.valueText(stats.sigma, 4) },
                { label: Language.text("最小值"),
                  value: root.valueText(stats.minimum, 4) },
                { label: Language.text("最大值"),
                  value: root.valueText(stats.maximum, 4) },
                { label: Language.text("极差"),
                  value: root.valueText(stats.maximum - stats.minimum, 4) }
            ]
        }
        function capabilityTone(value) {
            if (!isFinite(Number(value)))
                return "warning"
            return Number(value) >= 1.33 ? "success"
                   : Number(value) >= 1 ? "warning" : "danger"
        }
        return [
            { label: Language.text("样本数"), value: String(stats.count) },
            { label: Language.text("平均值"),
              value: root.valueText(stats.mean, 4), tone: "accent" },
            { label: Language.text("标准差 σ"),
              value: root.valueText(stats.sigma, 4) },
            { label: Language.text("Cp"),
              value: isFinite(Number(stats.cp))
                     ? root.valueText(stats.cp, 3) : Language.text("不可算"),
              tone: capabilityTone(stats.cp) },
            { label: Language.text("Cpk"),
              value: isFinite(Number(stats.cpk))
                     ? root.valueText(stats.cpk, 3) : Language.text("不可算"),
              tone: capabilityTone(stats.cpk) },
            { label: Language.text("规格越界"),
              value: String(stats.specificationOutCount || 0),
              tone: Number(stats.specificationOutCount || 0) > 0
                    ? "danger" : "success" }
        ]
    }
    readonly property int pageOkCount: rowCountByVerdict(true)
    readonly property int pageNgCount: rowCountByVerdict(false)
    readonly property string positiveCountLabel: {
        if (dataset === "inspections" || dataset === "workpieces")
            return Language.text("本页 OK")
        if (dataset === "attachments")
            return Language.text("本页完整")
        if (dataset === "outputDeliveries" || dataset === "mesDeliveries")
            return Language.text("本页已回执")
        if (dataset === "deliveryEvents")
            return Language.text("本页成功")
        return Language.text("本页正常")
    }
    readonly property string negativeCountLabel: {
        if (dataset === "inspections" || dataset === "workpieces")
            return Language.text("本页 NG")
        if (dataset === "attachments")
            return Language.text("本页缺失")
        if (dataset === "deliveryEvents")
            return Language.text("本页失败")
        return Language.text("本页异常")
    }
    readonly property var statStripModel: {
        if (dataset === "productionStats") {
            var summary = querySummary || ({})
            var yieldValue = Number(summary.yield_percent || 0)
            return [
                { label: Language.text("开工"), value: String(Number(summary.started || 0)) },
                { label: Language.text("完工"), value: String(Number(summary.completed || 0)) },
                { label: Language.text("良率"),
                  value: summary.yield_percent === undefined
                         ? "—" : yieldValue.toFixed(1) + "%",
                  tone: yieldValue >= 95 ? "success" : yieldValue >= 80 ? "warning" : "danger" },
                { label: Language.text("平均节拍"),
                  value: root.formatMilliseconds(summary.avg_cycle_ms) },
                { label: Language.text("停机时长"),
                  value: root.formatDuration(summary.downtime_ms) },
                { label: Language.text("停机次数"),
                  value: String(Number(summary.downtime_count || 0)),
                  tone: Number(summary.downtime_count || 0) > 0 ? "warning" : "neutral" },
                { label: Language.text("换料次数"),
                  value: String(Number(summary.product_change_count || 0)) }
            ]
        }
        if (dataset === "recordTemplates") {
            var builtIn = root.rowsCountBuiltIn()
            return [
                { label: Language.text("模板总数"), value: String(root.totalRows) },
                { label: Language.text("本页内置"), value: String(builtIn),
                  tone: "accent" },
                { label: Language.text("本页自定义"),
                  value: String(root.rows.length - builtIn) },
                { label: Language.text("页码"),
                  value: String(root.currentPage) + " / " + String(root.totalPages) }
            ]
        }
        if (dataset === "outputTargets") {
            var enabledCount = root.rowsCountEnabled()
            return [
                { label: Language.text("目标总数"), value: String(root.totalRows) },
                { label: Language.text("本页启用"), value: String(enabledCount),
                  tone: "success" },
                { label: Language.text("本页停用"),
                  value: String(root.rows.length - enabledCount) },
                { label: Language.text("页码"),
                  value: String(root.currentPage) + " / " + String(root.totalPages) }
            ]
        }
        if (dataset === "qualitySpecs")
            return [
                { label: Language.text("规格版本总数"), value: String(root.totalRows) },
                { label: Language.text("本页记录"), value: String(root.rows.length) },
                { label: Language.text("涉及产品"),
                  value: String(root.qualityDistinctCount("product_code")) },
                { label: Language.text("测量项实例"),
                  value: String(root.qualityMetricInstanceCount()), tone: "accent" }
            ]
        if (dataset === "qualityTrend") {
            var summary = querySummary || ({})
            return [
                { label: Language.text("分组数"),
                  value: String(summary.group_count !== undefined
                                ? summary.group_count : root.qualityGroups.length) },
                { label: Language.text("测量样本"),
                  value: String(summary.measurement_count || 0), tone: "accent" },
                { label: Language.text("越界告警"),
                  value: String(summary.alert_count || 0),
                  tone: Number(summary.alert_count || 0) > 0 ? "danger" : "success" },
                { label: Language.text("样本不足组"),
                  value: String(root.qualityCapabilityCount("insufficientSamples")),
                  tone: root.qualityCapabilityCount("insufficientSamples") > 0
                        ? "warning" : "neutral" }
            ]
        }
        if (dataset === "qualityAlerts")
            return [
                { label: Language.text("告警总数"), value: String(root.totalRows),
                  tone: root.totalRows > 0 ? "danger" : "success" },
                { label: Language.text("本页记录"), value: String(root.rows.length) },
                { label: Language.text("本页超上限"),
                  value: String(root.qualityAlertSideCount("above")), tone: "warning" },
                { label: Language.text("本页低于下限"),
                  value: String(root.qualityAlertSideCount("below")), tone: "warning" }
            ]
        return [
            { label: Language.text("命中总数"), value: String(root.totalRows) },
            { label: Language.text("本页记录"), value: String(root.rows.length) },
            { label: root.positiveCountLabel, value: String(root.pageOkCount),
              tone: root.pageOkCount > 0 ? "success" : "neutral" },
            { label: root.negativeCountLabel, value: String(root.pageNgCount),
              tone: root.pageNgCount > 0 ? "danger" : "neutral" },
            { label: Language.text("页码"),
              value: String(root.currentPage) + " / " + String(root.totalPages) }
        ]
    }
    // 生产数据存储可用性：所有状态、禁用态和空状态文案都由它推导，
    // 存储关闭/断开时不再伪装成“数据就绪”或引导用户重复查询。
    readonly property bool hasStore: store !== null && store !== undefined
    readonly property bool storeEnabled: hasStore && store.enabled === true
    readonly property bool storeConnecting: hasStore && store.connecting === true
    readonly property bool storeConnected: hasStore && store.connected === true
    readonly property bool hasJournalState: hasStore && store.journalHealthy !== undefined
    readonly property bool journalHealthy: hasStore && store.journalHealthy === true
    readonly property bool queueLimitReached: hasStore && store.queueLimitReached === true
    readonly property int failedCount: hasStore ? Number(store.failedCount || 0) : 0
    readonly property int localSavedCount: hasStore ? Number(store.localSavedCount || 0) : 0
    readonly property int storePending: hasStore ? Number(store.pendingCount || 0) : 0
    readonly property bool legacyQueryAvailable: storeConnected && !hasJournalState
    readonly property bool queryAvailable: journalHealthy || legacyQueryAvailable
    readonly property bool showQueryStats: queryAvailable || rows.length > 0
    readonly property string storageShortText: {
        if (journalHealthy) {
            if (queueLimitReached)
                return Language.text("同步队列已满")
            if (failedCount > 0)
                return Language.text("失败待传") + " " + failedCount
            if (storePending > 0)
                return Language.text("待同步") + " " + storePending
            return storeConnected ? Language.text("数据就绪")
                                  : Language.text("本地账本正常")
        }
        if (hasJournalState)
            return Language.text("本地账本不可用")
        if (!storeEnabled)
            return Language.text("未启用")
        if (storeConnecting)
            return Language.text("正在连接")
        if (!storeConnected)
            return Language.text("未连接")
        if (storePending > 0)
            return Language.text("待写入") + " " + storePending
        return Language.text("数据就绪")
    }
    readonly property string storageStatusState: {
        if (journalHealthy) {
            if (queueLimitReached || failedCount > 0 || storePending > 0)
                return "warning"
            return "ok"
        }
        if (hasJournalState && !journalHealthy)
            return "fault"
        if (!storeEnabled)
            return "idle"
        if (storeConnecting)
            return "busy"
        if (!storeConnected || storePending > 0)
            return "warning"
        return "ok"
    }
    readonly property string statusText: loading ? Language.text("查询中")
                                                  : !queryAvailable ? storageShortText
                                                  : message !== "" ? Language.text("查询异常")
                                                                    : storageShortText
    readonly property string statusState: loading ? "busy"
                                                  : !queryAvailable ? storageStatusState
                                                  : message !== "" ? "fault"
                                                                    : storageStatusState
    readonly property string emptyStateIcon: !queryAvailable
                                             ? (storeConnecting && !journalHealthy
                                                ? "spinner" : "database")
                                             : (message !== "" ? "warning" : "search")
    readonly property string emptyStateTitle: {
        if (!queryAvailable) {
            if (hasJournalState && !journalHealthy)
                return Language.text("本地账本不可用")
            if (!storeEnabled)
                return Language.text("生产数据未启用")
            if (storeConnecting)
                return Language.text("数据库连接中")
            return Language.text("数据库未连接")
        }
        return message !== "" ? Language.text("查询异常") : Language.text("没有查询结果")
    }
    readonly property string emptyStateDescription: {
        if (!queryAvailable) {
            if (hasJournalState && !journalHealthy)
                return Language.text("本地生产账本尚未打开，请检查数据库页面中的存储状态。")
            if (!storeEnabled)
                return Language.text("本机未启用 PostgreSQL 生产数据存储。请先在「数据库」页面启用并连接后再查询。")
            if (storeConnecting)
                return Language.text("正在连接生产数据库，连接完成后即可查询。")
            return Language.text("生产数据库尚未连接。请先在「数据库」页面检查连接配置与状态后再查询。")
        }
        return message !== "" ? message
                              : Language.text("调整时间范围或排序条件后重新查询")
    }
    function columnTitle(key) {
        var titles = {
            "id": "ID", "record_id": Language.text("记录 ID"),
            "run_id": Language.text("批次 ID"),
            "delivery_id": Language.text("投递 ID"),
            "output_id": Language.text("输出目标 ID"),
            "attachment_id": Language.text("附件 ID"),
            "event_id": Language.text("事件 ID"),
            "template_id": Language.text("模板 ID"),
            "template_version": Language.text("模板版本"),
            "template_checksum": Language.text("模板校验和"),
            "calibration_version": Language.text("标定版本"),
            "calibration_fingerprint": Language.text("标定指纹"),
            "calibration_stamps": Language.text("标定快照"),
            "lineage_root_id": Language.text("谱系根"),
            "rework_of": Language.text("返修来源"),
            "retest_of": Language.text("复测来源"),
            "abort_reason": Language.text("中止原因"),
            "image_origin": Language.text("图像来源"),
            "machine_name": Language.text("设备"),
            "station_name": Language.text("工位"), "recipe_name": Language.text("配方"),
            "product_code": Language.text("产品料号"), "point_id": Language.text("点位"),
            "point_index": Language.text("点位序号"), "x_mm": "X(mm)", "y_mm": "Y(mm)",
            "z_mm": "Z(mm)", "verdict": Language.text("判定"), "ok": "OK",
            "error_message": Language.text("错误信息"), "image_path": Language.text("图像路径"),
            "measured_at": Language.text("检测时间"), "started_at": Language.text("开始时间"),
            "finished_at": Language.text("结束时间"), "total_points": Language.text("总点数"),
            "ok_points": Language.text("OK 数"), "ng_points": Language.text("NG 数"),
            "success": Language.text("成功"), "aborted": Language.text("中止"),
            "occurred_at": Language.text("时间"), "log_level": Language.text("级别"),
            "source": Language.text("来源"), "message": Language.text("内容"),
            "error_code": Language.text("错误码"), "serial_number": Language.text("序列号"),
            "batch_number": Language.text("批次号"), "status": Language.text("状态"),
            "mode": Language.text("模式"), "cycle_ms": Language.text("节拍 (ms)"),
            "kind": Language.text("类型"), "byte_size": Language.text("大小 (B)"),
            "missing": Language.text("缺失"), "exists_now": Language.text("文件存在"),
            "shift_start": Language.text("班次开始"),
            "started": Language.text("开工"), "completed": Language.text("完工"),
            "ng": Language.text("NG 数"), "yield_percent": Language.text("良率 (%)"),
            "avg_cycle_ms": Language.text("平均节拍"),
            "p50_cycle_ms": Language.text("P50 节拍"),
            "p95_cycle_ms": Language.text("P95 节拍"),
            "min_cycle_ms": Language.text("最小节拍"),
            "max_cycle_ms": Language.text("最大节拍"),
            "downtime_ms": Language.text("停机时长"),
            "downtime_count": Language.text("停机次数"),
            "downtime_reasons": Language.text("停机原因分布"),
            "top_downtime_reason": Language.text("主要停机原因"),
            "product_change_count": Language.text("换料次数"),
            "finished": Language.text("已结束"), "version": Language.text("版本"),
            "name": Language.text("名称"), "built_in": Language.text("内置"),
            "enabled": Language.text("启用"), "attempts": Language.text("尝试次数"),
            "adapter": Language.text("适配器"),
            "target_name": Language.text("目标名称"),
            "outcome": Language.text("投递结果"),
            "receipt": Language.text("投递回执"),
            "error_text": Language.text("错误详情"),
            "next_attempt_at": Language.text("下次重试"),
            "last_attempt_at": Language.text("最近尝试"),
            "last_error": Language.text("最近错误"), "updated_at": Language.text("更新时间"),
            "created_at": Language.text("创建时间"),
            "spec_id": Language.text("规格 ID"), "spec_version": Language.text("规格版本"),
            "spec_name": Language.text("规格名称"),
            "metrics_count": Language.text("测量项数"),
            "checksum": Language.text("校验和"),
            "metric_id": Language.text("测量项 ID"),
            "metric_name": Language.text("测量项"),
            "unit": Language.text("单位"),
            "sample_count": Language.text("样本数"),
            "mean": Language.text("平均值"), "sigma": Language.text("标准差 σ"),
            "minimum": Language.text("最小值"), "maximum": Language.text("最大值"),
            "lower_spec_limit": Language.text("规格下限"),
            "upper_spec_limit": Language.text("规格上限"),
            "capability_status": Language.text("过程能力"),
            "cp": "Cp", "cpk": "Cpk",
            "specification_out_count": Language.text("越界数"),
            "value": Language.text("测量值"),
            "limit_value": Language.text("越界限值"),
            "side": Language.text("越界方向"),
            "recipe_version": Language.text("配方版本"),
            "target": Language.text("目标值")
        }
        return titles[key] || key
    }

    function cellText(row, key) {
        var value = row ? row[key] : undefined
        if (key === "capability_status")
            return root.qualityCapabilityLabel(value)
        if (key === "side")
            return root.qualitySideLabel(value)
        if (key === "cp" || key === "cpk")
            return root.isNumeric(value) ? Number(value).toFixed(3)
                                         : Language.text("不可算")
        if (value === undefined || value === null)
            return ""
        if (typeof value === "boolean")
            return value ? Language.text("是") : Language.text("否")
        if (key === "downtime_ms")
            return root.formatDuration(value)
        if (key === "downtime_reasons")
            return root.formatDowntimeReasons(value)
        if (typeof value === "object")
            return JSON.stringify(value)
        if (["mean", "sigma", "minimum", "maximum", "lower_spec_limit",
             "upper_spec_limit", "target", "value", "limit_value"].indexOf(key) >= 0
                && root.isNumeric(value))
            return Number(value).toFixed(4)
        if (key === "yield_percent" && isNumeric(value))
            return Number(value).toFixed(1) + "%"
        if (key.endsWith("cycle_ms") && isNumeric(value))
            return root.formatMilliseconds(value)
        return String(value)
    }

    function isNumeric(value) {
        if (value === undefined || value === null || value === "")
            return false
        return isFinite(Number(value))
    }

    function payloadMap(row) {
        if (!row)
            return ({})
        var payload = row.payload
        if (typeof payload === "string") {
            try { payload = JSON.parse(payload) } catch (error) { payload = ({}) }
        }
        return payload && typeof payload === "object" ? payload : ({})
    }

    function rowItems(row) {
        var payload = payloadMap(row)
        var items = payload ? payload.items : null
        return items && items.length !== undefined ? items : []
    }

    function hasOwn(object, key) {
        return object !== null && object !== undefined
                && Object.prototype.hasOwnProperty.call(object, key)
    }

    function arrayLike(value) {
        const result = []
        if (!value || typeof value !== "object"
                || typeof value.length !== "number")
            return result
        for (var index = 0; index < value.length; ++index)
            result.push(value[index])
        return result
    }

    function safeDynamicFieldKey(value) {
        const key = String(value === undefined || value === null ? "" : value).trim()
        if (key === "" || key.length > 128)
            return ""
        const lower = key.toLowerCase()
        if (["__proto__", "constructor", "prototype"].indexOf(lower) >= 0)
            return ""
        return key
    }

    function decodeTemplateSchema(row) {
        var schema = row ? row.schema : null
        if (schema && typeof schema === "object")
            return schema
        const source = row ? (row.schema_json || row.schema) : null
        if (typeof source !== "string" || source.trim() === "")
            return ({ fields: [] })
        try {
            const parsed = JSON.parse(source)
            return parsed && typeof parsed === "object"
                    ? parsed : ({ fields: [] })
        } catch (error) {
            return ({ fields: [] })
        }
    }

    function queryableRecordFieldDefinitions(rows) {
        const source = arrayLike(rows)
        const templates = []
        for (var rowIndex = 0; rowIndex < source.length; ++rowIndex) {
            const row = source[rowIndex] || ({})
            const templateId = String(row.template_id !== undefined
                                      ? row.template_id
                                      : (row.templateId || "")).trim()
            const version = Number(row.version !== undefined
                                   ? row.version : row.templateVersion)
            if (templateId === "" || !isFinite(version) || version < 1)
                continue
            templates.push({
                templateId: templateId,
                version: Math.floor(version),
                row: row
            })
        }

        const fields = []
        for (var templateIndex = 0; templateIndex < templates.length;
             ++templateIndex) {
            const template = templates[templateIndex]
            const schema = decodeTemplateSchema(template.row)
            const definitions = arrayLike(schema.fields)
            for (var fieldIndex = 0; fieldIndex < definitions.length; ++fieldIndex) {
                const field = definitions[fieldIndex] || ({})
                if (field.queryable === false)
                    continue
                const name = safeDynamicFieldKey(field.name)
                if (name === "")
                    continue
                var enums = []
                const enumItems = arrayLike(field.enum)
                if (enumItems.length > 0) {
                    for (var enumIndex = 0; enumIndex < enumItems.length;
                         ++enumIndex)
                        enums.push(String(enumItems[enumIndex]))
                }
                const definition = {
                    name: name,
                    type: String(field.type || "string").toLowerCase(),
                    unit: String(field.unit || "").trim(),
                    unitConflict: false,
                    enums: enums,
                    sources: [String(template.templateId) + " v"
                              + String(template.version)]
                }
                var existing = -1
                for (var existingIndex = 0; existingIndex < fields.length;
                     ++existingIndex) {
                    if (fields[existingIndex].name === name) {
                        existing = existingIndex
                        break
                    }
                }
                if (existing < 0) {
                    fields.push(definition)
                    continue
                }
                const target = fields[existing]
                if (target.type !== definition.type)
                    target.type = "mixed"
                if (!target.unitConflict) {
                    if (target.unit === "") {
                        target.unit = definition.unit
                    } else if (definition.unit !== ""
                               && target.unit !== definition.unit) {
                        target.unit = ""
                        target.unitConflict = true
                    }
                }
                for (var enumValueIndex = 0;
                     enumValueIndex < definition.enums.length;
                     ++enumValueIndex) {
                    if (target.enums.indexOf(definition.enums[enumValueIndex]) < 0)
                        target.enums.push(definition.enums[enumValueIndex])
                }
                if (target.sources.indexOf(definition.sources[0]) < 0)
                    target.sources.push(definition.sources[0])
            }
        }
        fields.sort(function(left, right) {
            return left.name.localeCompare(right.name)
        })
        return fields
    }

    function queryableRecordField(name) {
        const key = String(name || "").trim()
        if (key === "")
            return null
        const fields = queryableRecordFields || []
        for (var index = 0; index < fields.length; ++index) {
            if (String(fields[index].name || "") === key)
                return fields[index]
        }
        return null
    }

    function queryableFieldTypeLabel(type) {
        switch (String(type || "").toLowerCase()) {
        case "number":
            return Language.text("数值")
        case "boolean":
            return Language.text("布尔")
        case "enum":
            return Language.text("枚举")
        case "datetime":
            return Language.text("日期时间")
        case "json":
            return Language.text("JSON")
        case "mixed":
            return Language.text("混合类型")
        default:
            return Language.text("文本")
        }
    }

    function dynamicFieldHint(row) {
        if (!row || String(row.field || "").trim() === "")
            return Language.text("从已发布模板选择，或直接输入字段名")
        const definition = queryableRecordField(row.field)
        if (!definition)
            return Language.text("当前模板未声明该字段；预设仍会原样保留")
        const parts = [queryableFieldTypeLabel(definition.type)]
        if (String(definition.unit || "") !== "")
            parts.push(String(definition.unit))
        if (definition.enums && definition.enums.length > 0)
            parts.push(Language.text("可选值") + " " + definition.enums.join(", "))
        if (definition.sources && definition.sources.length > 0)
            parts.push(definition.sources.join(", "))
        return parts.join(" · ")
    }

    function queryableFieldsSummary() {
        if (queryableFieldsLoading)
            return Language.text("正在读取模板字段…")
        if (queryableFieldsMessage !== "")
            return queryableFieldsMessage
        if (!queryableFieldsLoaded)
            return Language.text("字段来自已发布模板，也可手动输入")
        return String(queryableRecordFields.length) + " "
                + Language.text("个可查询字段")
    }

    function loadQueryableRecordFields(force) {
        if (!force && queryableFieldsLoaded)
            return true
        if (queryableFieldsLoading)
            return true
        if (!store || typeof store.queryData !== "function" || !queryAvailable) {
            queryableFieldsMessage = Language.text("当前存储不支持读取模板字段")
            return false
        }
        queryableFieldsLoading = true
        queryableFieldsMessage = ""
        let requestId = 0
        try {
            requestId = Number(store.queryData("recordTemplates", {}))
        } catch (error) {
            requestId = 0
        }
        queryableFieldsRequestId = isFinite(requestId) && requestId > 0
                ? requestId : 0
        if (queryableFieldsRequestId <= 0) {
            queryableFieldsLoading = false
            queryableFieldsMessage = Language.text("模板字段查询未启动")
            return false
        }
        return true
    }

    function finishQueryableRecordFields(requestId, ok, result, error) {
        if (!queryableFieldsLoading
                || Number(requestId) !== Number(queryableFieldsRequestId))
            return false
        queryableFieldsLoading = false
        queryableFieldsRequestId = 0
        if (!ok) {
            queryableFieldsMessage = Language.text("模板字段读取失败：")
                    + String(error || "")
            return false
        }
        const rows = result ? result.rows : []
        queryableRecordFields = queryableRecordFieldDefinitions(rows)
        queryableFieldsLoaded = true
        queryableFieldsMessage = queryableRecordFields.length > 0
                ? "" : Language.text("已发布模板暂无可用查询字段")
        return true
    }

    function invalidateQueryableRecordFields() {
        queryableFieldsLoaded = false
        queryableFieldsLoading = false
        queryableFieldsRequestId = 0
        queryableRecordFields = []
        queryableFieldsMessage = ""
    }

    function addDynamicFilterCondition(field, operator, value, minimum, maximum) {
        if (dataset !== "workpieces")
            return false
        if (dynamicFilterRows.length >= 64) {
            queryableFieldsMessage = Language.text("最多添加 64 个字段条件")
            return false
        }
        dynamicFilterRowSequence += 1
        const row = {
            id: dynamicFilterRowSequence,
            field: String(field || ""),
            operator: String(operator || "eq"),
            value: value === undefined || value === null
                   ? "" : String(value),
            minimum: minimum === undefined || minimum === null
                     ? "" : String(minimum),
            maximum: maximum === undefined || maximum === null
                     ? "" : String(maximum),
            hasOriginalValue: false,
            originalValue: undefined
        }
        dynamicFilterRows = dynamicFilterRows.concat([row])
        loadQueryableRecordFields(false)
        return true
    }

    function replaceDynamicFilterRow(index, row) {
        if (index < 0 || index >= dynamicFilterRows.length)
            return false
        const next = dynamicFilterRows.slice()
        next[index] = row
        dynamicFilterRows = next
        return true
    }

    function setDynamicFilterField(index, value) {
        const row = dynamicFilterRows[index]
        if (!row)
            return false
        const field = safeDynamicFieldKey(value)
        const next = {
            id: row.id, field: field, operator: "eq", value: "", minimum: "",
            maximum: "", hasOriginalValue: false, originalValue: undefined
        }
        return replaceDynamicFilterRow(index, next)
    }

    function updateDynamicFilterFieldName(index, value) {
        const row = dynamicFilterRows[index]
        if (!row)
            return false
        const field = safeDynamicFieldKey(value)
        const sameField = field === row.field
        const next = {
            id: row.id,
            field: field,
            operator: row.operator,
            value: row.value || "",
            minimum: row.minimum || "",
            maximum: row.maximum || "",
            hasOriginalValue: sameField && row.hasOriginalValue === true,
            originalValue: sameField ? row.originalValue : undefined
        }
        return replaceDynamicFilterRow(index, next)
    }

    function dynamicFilterAllowedOperators(row) {
        const field = row ? String(row.field || "").trim() : ""
        if (field === "")
            return ["eq"]
        const definition = queryableRecordField(field)
        if (!definition)
            return ["eq", "gte", "lte", "between"]
        return definition.type === "number"
                && definition.unitConflict !== true
                ? ["eq", "gte", "lte", "between"] : ["eq"]
    }

    function dynamicFilterOperatorValues(row) {
        const allowed = dynamicFilterAllowedOperators(row)
        const current = row ? String(row.operator || "eq") : "eq"
        if (allowed.indexOf(current) >= 0)
            return allowed
        return [current].concat(allowed)
    }

    function dynamicFilterOperatorLabel(operator) {
        switch (String(operator || "eq")) {
        case "gte":
            return "≥"
        case "lte":
            return "≤"
        case "between":
            return Language.text("范围")
        default:
            return Language.text("=")
        }
    }

    function setDynamicFilterOperator(index, operator) {
        const row = dynamicFilterRows[index]
        if (!row)
            return false
        const allowed = dynamicFilterAllowedOperators(row)
        const selected = allowed.indexOf(operator) >= 0 ? operator : "eq"
        if (row.operator === selected)
            return true
        const next = {
            id: row.id, field: row.field, operator: selected, value: "",
            minimum: "", maximum: "", hasOriginalValue: false,
            originalValue: undefined
        }
        return replaceDynamicFilterRow(index, next)
    }

    function updateDynamicFilterInput(index, slot, value) {
        const row = dynamicFilterRows[index]
        if (!row)
            return false
        const next = {
            id: row.id,
            field: row.field,
            operator: row.operator,
            value: row.value || "",
            minimum: row.minimum || "",
            maximum: row.maximum || "",
            hasOriginalValue: row.hasOriginalValue === true,
            originalValue: row.originalValue
        }
        next[slot] = String(value === undefined || value === null
                            ? "" : value)
        if (slot === "value") {
            next.hasOriginalValue = false
            next.originalValue = undefined
        }
        return replaceDynamicFilterRow(index, next)
    }

    function removeDynamicFilterCondition(index) {
        if (index < 0 || index >= dynamicFilterRows.length)
            return false
        const next = dynamicFilterRows.slice()
        next.splice(index, 1)
        dynamicFilterRows = next
        return true
    }

    function clearDynamicFilterRows() {
        dynamicFilterRows = []
        queryableFieldsMessage = ""
    }

    function dynamicFilterValueSuggestions(row) {
        if (!row || String(row.operator || "eq") !== "eq")
            return []
        const definition = queryableRecordField(row.field)
        if (!definition)
            return []
        if (definition.type === "boolean")
            return ["true", "false"]
        return definition.enums ? definition.enums.slice() : []
    }

    function dynamicFilterInputHint(row) {
        const definition = queryableRecordField(row ? row.field : "")
        const type = definition ? definition.type : ""
        if (type === "number")
            return Language.text("数值")
        if (type === "boolean")
            return "true / false"
        if (type === "enum")
            return Language.text("输入或选择枚举值")
        if (type === "datetime")
            return "yyyy-MM-dd HH:mm:ss"
        return Language.text("精确值")
    }

    function importDynamicFilterCriteria(options) {
        if (!options || typeof options !== "object"
                || Array.isArray(options))
            return 0
        const nextRows = dynamicFilterRows.slice()
        let sequence = dynamicFilterRowSequence
        let imported = 0
        const importMap = function(mapName, operator) {
            if (!hasOwn(options, mapName)
                    || !options[mapName] || typeof options[mapName] !== "object"
                    || Array.isArray(options[mapName]))
                return
            const source = options[mapName]
            const residual = {}
            const keys = Object.keys(source)
            for (var index = 0; index < keys.length; ++index) {
                const originalKey = keys[index]
                const key = safeDynamicFieldKey(originalKey)
                const original = source[originalKey]
                if (key === "")
                    continue
                const validScalar = original !== null && original !== undefined
                        && typeof original !== "object"
                const numericRange = operator !== "eq"
                        && original !== null && original !== undefined
                        && typeof original !== "object"
                        && typeof original !== "boolean"
                        && String(original).trim() !== ""
                        && isFinite(Number(original))
                if (operator === "eq" ? !validScalar : !numericRange) {
                    residual[originalKey] = original
                    continue
                }
                const text = typeof original === "boolean"
                        ? (original ? "true" : "false") : String(original).trim()
                if (text === "") {
                    residual[originalKey] = original
                    continue
                }
                sequence += 1
                nextRows.push({
                    id: sequence,
                    field: key,
                    operator: operator,
                    value: text,
                    minimum: "",
                    maximum: "",
                    hasOriginalValue: operator === "eq",
                    originalValue: operator === "eq" ? original : undefined
                })
                imported += 1
            }
            if (Object.keys(residual).length > 0)
                options[mapName] = residual
            else
                delete options[mapName]
        }
        importMap("fieldFilters", "eq")
        importMap("fieldMin", "gte")
        importMap("fieldMax", "lte")
        if (imported > 0) {
            dynamicFilterRows = nextRows
            dynamicFilterRowSequence = sequence
        }
        return imported
    }

    function removeDynamicFilterKeys(options) {
        const result = {}
        if (!options || typeof options !== "object")
            return result
        const keys = Object.keys(options)
        for (var index = 0; index < keys.length; ++index) {
            const key = keys[index]
            if (["fieldFilters", "fieldMin", "fieldMax"].indexOf(key) < 0)
                result[key] = options[key]
        }
        return result
    }

    function slotAlreadyUsed(slots, mapName, field) {
        const key = String(field || "")
        for (var index = 0; index < slots.length; ++index) {
            if (slots[index].mapName === mapName
                    && slots[index].field === key)
                return true
        }
        return false
    }

    function dynamicFilterCriteria() {
        const fieldFilters = {}
        const fieldMin = {}
        const fieldMax = {}
        const slots = []
        let conditionCount = 0
        const rows = dynamicFilterRows || []
        for (var index = 0; index < rows.length; ++index) {
            const row = rows[index] || ({})
            const field = safeDynamicFieldKey(row.field)
            const hasInput = String(row.value || "").trim() !== ""
                    || String(row.minimum || "").trim() !== ""
                    || String(row.maximum || "").trim() !== ""
            if (field === "" && !hasInput)
                continue
            if (field === "") {
                return {
                    ok: false,
                    error: Language.text("请选择字段，或清空该条件"),
                    fieldFilters: {}, fieldMin: {}, fieldMax: {},
                    conditionCount: 0
                }
            }
            const definition = queryableRecordField(field)
            const operator = String(row.operator || "eq")
            if (["eq", "gte", "lte", "between"].indexOf(operator) < 0) {
                return {
                    ok: false,
                    error: Language.text("不支持的比较方式"),
                    fieldFilters: {}, fieldMin: {}, fieldMax: {},
                    conditionCount: 0
                }
            }
            const numericDefinition = definition
                    && definition.type === "number"
                    && definition.unitConflict !== true
            if (definition && !numericDefinition && operator !== "eq") {
                return {
                    ok: false,
                    error: Language.text("字段") + " " + field + " "
                           + Language.text("类型或单位不一致，只能精确匹配"),
                    fieldFilters: {}, fieldMin: {}, fieldMax: {},
                    conditionCount: 0
                }
            }
            if (operator === "eq") {
                if (!hasInput)
                    continue
                let value
                if (row.hasOriginalValue === true) {
                    value = row.originalValue
                } else {
                    const text = String(row.value || "").trim()
                    if (definition && definition.type === "number") {
                        value = Number(text)
                        if (!isFinite(value)) {
                            return {
                                ok: false,
                                error: Language.text("字段") + " " + field + " "
                                       + Language.text("需要数值"),
                                fieldFilters: {}, fieldMin: {}, fieldMax: {},
                                conditionCount: 0
                            }
                        }
                    } else if (definition && definition.type === "boolean") {
                        const lower = text.toLowerCase()
                        if (["true", "1", Language.text("是"), "yes"].indexOf(lower) >= 0)
                            value = true
                        else if (["false", "0", Language.text("否"), "no"].indexOf(lower) >= 0)
                            value = false
                        else {
                            return {
                                ok: false,
                                error: Language.text("字段") + " " + field + " "
                                       + Language.text("需要 true 或 false"),
                                fieldFilters: {}, fieldMin: {}, fieldMax: {},
                                conditionCount: 0
                            }
                        }
                    } else {
                        value = text
                    }
                }
                if (slotAlreadyUsed(slots, "fieldFilters", field)) {
                    return {
                        ok: false,
                        error: Language.text("同一字段只能有一个精确匹配条件"),
                        fieldFilters: {}, fieldMin: {}, fieldMax: {},
                        conditionCount: 0
                    }
                }
                fieldFilters[field] = value
                slots.push({ mapName: "fieldFilters", field: field })
                conditionCount += 1
                continue
            }
            if (operator === "between") {
                const minimumText = String(row.minimum || "").trim()
                const maximumText = String(row.maximum || "").trim()
                if (minimumText === "" && maximumText === "")
                    continue
                const minimum = Number(minimumText)
                const maximum = Number(maximumText)
                if (minimumText === "" || maximumText === ""
                        || !isFinite(minimum) || !isFinite(maximum)
                        || minimum > maximum) {
                    return {
                        ok: false,
                        error: Language.text("范围条件需要完整的最小值和最大值，且最小值不能大于最大值"),
                        fieldFilters: {}, fieldMin: {}, fieldMax: {},
                        conditionCount: 0
                    }
                }
                if (slotAlreadyUsed(slots, "fieldMin", field)
                        || slotAlreadyUsed(slots, "fieldMax", field)) {
                    return {
                        ok: false,
                        error: Language.text("同一字段的下限或上限条件重复"),
                        fieldFilters: {}, fieldMin: {}, fieldMax: {},
                        conditionCount: 0
                    }
                }
                fieldMin[field] = minimum
                fieldMax[field] = maximum
                slots.push({ mapName: "fieldMin", field: field })
                slots.push({ mapName: "fieldMax", field: field })
                conditionCount += 1
                continue
            }
            const valueText = String(row.value || "").trim()
            if (valueText === "")
                continue
            const number = Number(valueText)
            if (!isFinite(number)) {
                return {
                    ok: false,
                    error: Language.text("字段") + " " + field + " "
                           + Language.text("需要数值"),
                    fieldFilters: {}, fieldMin: {}, fieldMax: {},
                    conditionCount: 0
                }
            }
            const mapName = operator === "gte" ? "fieldMin" : "fieldMax"
            if (slotAlreadyUsed(slots, mapName, field)) {
                return {
                    ok: false,
                    error: Language.text("同一字段的下限或上限条件重复"),
                    fieldFilters: {}, fieldMin: {}, fieldMax: {},
                    conditionCount: 0
                }
            }
            if (mapName === "fieldMin")
                fieldMin[field] = number
            else
                fieldMax[field] = number
            slots.push({ mapName: mapName, field: field })
            conditionCount += 1
        }
        return {
            ok: true, error: "", fieldFilters: fieldFilters,
            fieldMin: fieldMin, fieldMax: fieldMax,
            conditionCount: conditionCount
        }
    }

    function appendDynamicFilterCriteria(criteria) {
        delete criteria.fieldFilters
        delete criteria.fieldMin
        delete criteria.fieldMax
        const built = dynamicFilterCriteria()
        if (!built.ok)
            return built
        if (Object.keys(built.fieldFilters).length > 0)
            criteria.fieldFilters = built.fieldFilters
        if (Object.keys(built.fieldMin).length > 0)
            criteria.fieldMin = built.fieldMin
        if (Object.keys(built.fieldMax).length > 0)
            criteria.fieldMax = built.fieldMax
        return built
    }

    function mergeDynamicFilterOptions(options) {
        const built = dynamicFilterCriteria()
        if (!built.ok)
            return built
        const mapNames = ["fieldFilters", "fieldMin", "fieldMax"]
        for (var mapIndex = 0; mapIndex < mapNames.length; ++mapIndex) {
            const mapName = mapNames[mapIndex]
            const generated = built[mapName]
            if (Object.keys(generated).length === 0)
                continue
            const merged = {}
            const existing = options[mapName]
            if (existing && typeof existing === "object"
                    && !Array.isArray(existing)) {
                const keys = Object.keys(existing)
                for (var keyIndex = 0; keyIndex < keys.length; ++keyIndex)
                    merged[keys[keyIndex]] = existing[keys[keyIndex]]
            }
            const generatedKeys = Object.keys(generated)
            for (var generatedIndex = 0;
                 generatedIndex < generatedKeys.length; ++generatedIndex) {
                const key = generatedKeys[generatedIndex]
                merged[key] = generated[key]
            }
            options[mapName] = merged
        }
        return built
    }

    function selectDataset(key) {
        dataset = key
        sortField = sortOptionsFor(key)[0]
        currentPage = 1
        rows = []
        columns = []
        totalRows = 0
        querySummary = ({})
        trendRows = []
        selectedRowIndex = -1
        showSensitive = false
        pendingSelectionKey = ""
        metricKey = ""
        message = ""
        operationMessage = ""
        extraFilters = ({})
        clearDynamicFilterRows()
        contextFilterLabel = ""
        qualityGroups = []
        qualityGroupIndex = 0
        qualitySummary = ({})
        qualitySpecId = ""
        qualityStation = ""
        qualityProductCode = ""
        qualityMetricId = ""
        qualitySideIndex = 0
        qualityOutOfSpecOnly = false
        filterRecordId = ""
        filterSerialNumber = ""
        filterBatchNumber = ""
        filterStationName = ""
        filterProductCode = ""
        filterTemplateId = ""
        filterOutputId = ""
        filterDeliveryId = ""
        filterOutcomeIndex = 0
        queryPresetIndex = 0
        queryPresetName = ""
        queryPresetFeedbackText = ""
        queryPresetFeedbackIsError = false
        queryPresetPendingDelete = ""
        queryPresetExtraCriteria = ({})
        qualityRevision += 1
        if (dataset === "qualityTrend")
            viewMode = "spc"
        else if (dataset !== "inspections")
            viewMode = "table"
    }

    function localNextQualitySpecVersion(record) {
        const source = record && typeof record === "object" ? record : ({})
        const specId = String(source.spec_id || source.specId || "")
        let nextVersion = Math.max(1, Number(source.version || 0) + 1)
        if (specId === "")
            return nextVersion
        for (let index = 0; index < rows.length; ++index) {
            const row = rows[index] || ({})
            if (String(row.spec_id || row.specId || "") !== specId)
                continue
            nextVersion = Math.max(nextVersion, Number(row.version || 0) + 1)
        }
        return nextVersion
    }

    function nextQualitySpecVersion(record) {
        const source = record && typeof record === "object" ? record : ({})
        const specId = String(source.spec_id || source.specId || "")
        const fallbackVersion = localNextQualitySpecVersion(source)
        if (specId === "" || !store
                || typeof store.nextQualitySpecVersion !== "function")
            return fallbackVersion
        let authoritative = 0
        try {
            authoritative = Number(store.nextQualitySpecVersion(specId))
        } catch (error) {
            authoritative = 0
        }
        if (isFinite(authoritative) && authoritative >= 1)
            return Math.floor(authoritative)
        return fallbackVersion
    }

    function cancelPendingQualityDerivation() {
        if (pendingQualityDerivation !== null)
            pendingQualityDerivation = null
    }

    function finishQualitySpecDerivation(pending, version) {
        if (!pending)
            return false
        pendingQualityDerivation = null
        const current = selectedRow
        if (!current || dataset !== pending.dataset
                || selectionKeyForRow(current) !== pending.selectionKey
                || String(current.spec_id || current.specId || "") !== pending.specId)
            return false
        const authoritative = Number(version)
        const nextVersion = isFinite(authoritative) && authoritative >= 1
                ? Math.floor(authoritative) : pending.fallbackVersion
        qualitySpecDialog.openDerivedFrom(current, nextVersion)
        return true
    }

    function handleQualitySpecNextVersionResolved(requestId, specId, version) {
        const pending = pendingQualityDerivation
        if (!pending || Number(pending.requestId) !== Number(requestId))
            return false
        if (String(pending.specId) !== String(specId || "")) {
            pendingQualityDerivation = null
            return false
        }
        return finishQualitySpecDerivation(pending, version)
    }

    function deriveSelectedQualitySpec() {
        if (!selectedRow || pendingQualityDerivation !== null)
            return false
        const record = selectedRow
        const specId = String(record.spec_id || record.specId || "")
        const fallbackVersion = localNextQualitySpecVersion(record)
        if (specId !== "" && store
                && typeof store.requestNextQualitySpecVersion === "function") {
            let requestId = 0
            try {
                requestId = Number(store.requestNextQualitySpecVersion(specId))
            } catch (error) {
                requestId = 0
            }
            if (isFinite(requestId) && requestId > 0) {
                pendingQualityDerivation = {
                    requestId: requestId,
                    specId: specId,
                    dataset: dataset,
                    selectionKey: selectionKeyForRow(record),
                    fallbackVersion: fallbackVersion
                }
                return true
            }
        }
        qualitySpecDialog.openDerivedFrom(record, nextQualitySpecVersion(record))
        return true
    }

    function openNewQualitySpec() {
        cancelPendingQualityDerivation()
        qualitySpecDialog.openDialog()
    }

    function openDatasetFiltered(targetDataset, options, label) {
        selectDataset(targetDataset)
        const filters = {}
        if (options && typeof options === "object") {
            const keys = Object.keys(options)
            for (var index = 0; index < keys.length; ++index)
                filters[keys[index]] = options[keys[index]]
        }
        extraFilters = filters
        if (dataset === "workpieces"
                && importDynamicFilterCriteria(extraFilters) > 0)
            loadQueryableRecordFields(false)
        contextFilterLabel = String(label || "")
        runQuery(true)
    }

    function clearContextFilter() {
        if (contextFilterLabel === "" && Object.keys(extraFilters).length === 0)
            return
        clearDynamicFilterRows()
        queryPresetExtraCriteria = removeDynamicFilterKeys(
                    queryPresetExtraCriteria)
        extraFilters = ({})
        contextFilterLabel = ""
        runQuery(true)
    }

    function clearDynamicFieldFilters() {
        if (dynamicFilterRows.length === 0
                && !hasOwn(extraFilters, "fieldFilters")
                && !hasOwn(extraFilters, "fieldMin")
                && !hasOwn(extraFilters, "fieldMax")
                && !hasOwn(queryPresetExtraCriteria, "fieldFilters")
                && !hasOwn(queryPresetExtraCriteria, "fieldMin")
                && !hasOwn(queryPresetExtraCriteria, "fieldMax"))
            return false
        clearDynamicFilterRows()
        extraFilters = removeDynamicFilterKeys(extraFilters)
        queryPresetExtraCriteria = removeDynamicFilterKeys(
                    queryPresetExtraCriteria)
        finishQueryPresetFilterClear()
        runQuery(true)
        return true
    }

    function finishQueryPresetFilterClear() {
        const preservedCount = Object.keys(
                    queryPresetExtraCriteria || ({})).length
        if (preservedCount > 0) {
            queryPresetPendingDelete = ""
            setQueryPresetFeedback(
                        Language.text("已清除当前筛选，保留") + " "
                        + String(preservedCount) + " "
                        + Language.text("项扩展条件"), false)
            return
        }
        resetQueryPresetSelection(true)
    }

    function clearQualityFilters() {
        qualitySpecId = ""
        qualityStation = ""
        qualityProductCode = ""
        qualityMetricId = ""
        qualitySideIndex = 0
        qualityOutOfSpecOnly = false
        finishQueryPresetFilterClear()
        runQuery(true)
    }

    function clearTraceDeliveryFilters() {
        filterRecordId = ""
        filterSerialNumber = ""
        filterBatchNumber = ""
        filterStationName = ""
        filterProductCode = ""
        filterTemplateId = ""
        filterOutputId = ""
        filterDeliveryId = ""
        filterOutcomeIndex = 0
        clearDynamicFilterRows()
        extraFilters = removeDynamicFilterKeys(extraFilters)
        queryPresetExtraCriteria = removeDynamicFilterKeys(
                    queryPresetExtraCriteria)
        finishQueryPresetFilterClear()
        runQuery(true)
    }

    function appendTraceDeliveryFilters(options) {
        var trace = {
            recordId: filterRecordId,
            serialNumber: filterSerialNumber,
            batchNumber: filterBatchNumber,
            stationName: filterStationName,
            productCode: filterProductCode,
            templateId: filterTemplateId
        }
        for (var key in trace) {
            var value = String(trace[key] || "").trim()
            if (value !== "" && options[key] === undefined)
                options[key] = value
        }
        if (deliveryFilterAvailable) {
            var outputId = filterOutputId.trim()
            if (outputId !== "")
                options.outputId = outputId
            var deliveryId = filterDeliveryId.trim()
            if (deliveryId !== "")
                options.deliveryId = deliveryId
            var outcome = filterOutcomeValues[Math.max(0, filterOutcomeIndex)] || ""
            if (outcome !== "") {
                if (dataset === "deliveryEvents")
                    options.outcome = outcome
                else
                    options.status = outcome
            }
        }
        return options
    }

    function appendQualityFilters(options) {
        if (!isQualityDataset)
            return options
        if (qualitySpecId.trim() !== "")
            options.specId = qualitySpecId.trim()
        if (qualityStation.trim() !== "")
            options.stationName = qualityStation.trim()
        if (qualityProductCode.trim() !== "")
            options.productCode = qualityProductCode.trim()
        if (qualityMetricId.trim() !== "")
            options.metricId = qualityMetricId.trim()
        if (dataset === "qualityTrend" && qualityOutOfSpecOnly)
            options.outOfSpecOnly = true
        if (dataset === "qualityAlerts") {
            const side = qualitySideValues[Math.max(0, qualitySideIndex)]
            if (side !== "")
                options.side = side
        }
        return options
    }

    function selectionKeyForRow(row) {
        if (!row)
            return ""
        if (dataset === "deliveryEvents")
            return String(row.event_id || "")
        if (dataset === "outputDeliveries" || dataset === "mesDeliveries")
            return String(row.delivery_id || "")
        if (dataset === "attachments")
            return String(row.attachment_id || "")
        if (dataset === "recordTemplates")
            return String(row.template_id || "") + "@" + String(row.version || "")
        if (dataset === "outputTargets")
            return String(row.output_id || "")
        if (dataset === "qualitySpecs")
            return String(row.spec_id || "") + "@" + String(row.version || "")
        if (dataset === "qualityTrend")
            return String(row.key || "")
        if (dataset === "qualityAlerts")
            return String(row.alert_id || "")
        if (dataset === "workpieces" || dataset === "workpieceHistory")
            return String(row.record_id || "")
        return row.id !== undefined && row.id !== null ? String(row.id) : ""
    }

    function rowIndexForSelectionKey(key) {
        if (key === "")
            return -1
        for (var i = 0; i < rows.length; ++i) {
            if (selectionKeyForRow(rows[i]) === key)
                return i
        }
        return -1
    }

    function retryFailedRecords() {
        if (!store || typeof store.retryFailedRecords !== "function") {
            operationMessage = Language.text("当前存储不支持失败记录补传")
            return
        }
        store.retryFailedRecords()
        operationMessage = Language.text("已触发失败记录补传")
    }

    function pruneAttachmentArchive() {
        if (!store || typeof store.pruneAttachmentArchive !== "function") {
            operationMessage = Language.text("当前存储不支持附件清理")
            return
        }
        store.pruneAttachmentArchive()
        operationMessage = Language.text("已触发过期附件清理")
    }

    function validDateFilter(value) {
        var text = String(value || "").trim()
        if (text === "")
            return true
        var match = /^(\d{4})-(\d{2})-(\d{2})(?: (\d{2}):(\d{2}):(\d{2}))?$/.exec(text)
        if (!match)
            return false
        var year = Number(match[1])
        var month = Number(match[2])
        var day = Number(match[3])
        var hour = match[4] !== undefined ? Number(match[4]) : 0
        var minute = match[5] !== undefined ? Number(match[5]) : 0
        var second = match[6] !== undefined ? Number(match[6]) : 0
        if (month < 1 || month > 12 || day < 1 || hour > 23 || minute > 59 || second > 59)
            return false
        // JS Date 会把 2026-02-31 自动归一成 3 月 3 日，必须回读年月日确认没有溢出
        var parsed = new Date(year, month - 1, day, hour, minute, second)
        return parsed.getFullYear() === year
                && parsed.getMonth() === month - 1
                && parsed.getDate() === day
                && parsed.getHours() === hour
                && parsed.getMinutes() === minute
                && parsed.getSeconds() === second
    }

    function setPageSize(size) {
        var value = Number(size)
        if (!isFinite(value) || value <= 0)
            return false
        root.pageSize = value
        root.currentPage = 1
        return true
    }

    function rowIsNegative(row) {
        if (!row)
            return false
        if (dataset === "inspections")
            return row.ok === false || String(row.verdict || "").toUpperCase() === "NG"
        if (dataset === "runs")
            return row.success === false || row.aborted === true
        if (dataset === "workpieces")
            return String(row.verdict || "").toUpperCase() === "NG"
                    || row.success === false || row.aborted === true
        if (dataset === "attachments")
            return row.missing === true || row.exists_now === false
        if (dataset === "outputDeliveries" || dataset === "mesDeliveries")
            return String(row.status || "").toLowerCase() === "failed"
        if (dataset === "deliveryEvents")
            return String(row.outcome || "").toLowerCase() === "failed"
        if (dataset === "productionStats")
            return false
        if (dataset === "logs") {
            var level = String(row.log_level || "").toLowerCase()
            return level === "error" || level === "critical" || level === "fatal"
        }
        if (dataset === "errors")
            return true
        if (dataset === "qualityTrend")
            return Number(row.specification_out_count || 0) > 0
        if (dataset === "qualityAlerts")
            return true
        return false
    }

    function rowIsPositive(row) {
        if (!row)
            return false
        if (dataset === "inspections")
            return row.ok === true || String(row.verdict || "").toUpperCase() === "OK"
        if (dataset === "runs")
            return row.success === true && row.aborted !== true
        if (dataset === "workpieces")
            return String(row.verdict || "").toUpperCase() === "OK"
                    || (row.success === true && row.aborted !== true)
        if (dataset === "attachments")
            return row.missing !== true && row.exists_now !== false
        if (dataset === "outputDeliveries" || dataset === "mesDeliveries")
            return String(row.status || "").toLowerCase() === "acknowledged"
        if (dataset === "deliveryEvents")
            return String(row.outcome || "").toLowerCase() === "acknowledged"
        if (dataset === "productionStats")
            return Number(row.completed || 0) > 0 && Number(row.ng || 0) === 0
        if (dataset === "logs")
            return !rowIsNegative(row)
        if (dataset === "qualitySpecs")
            return true
        if (dataset === "qualityTrend")
            return Number(row.specification_out_count || 0) === 0
        return false
    }

    function rowCountByVerdict(positive) {
        var count = 0
        for (var i = 0; i < rows.length; ++i) {
            if (positive ? rowIsPositive(rows[i]) : rowIsNegative(rows[i]))
                ++count
        }
        return count
    }

    function rowsCountBuiltIn() {
        var count = 0
        for (var i = 0; i < rows.length; ++i) {
            if (rows[i] && rows[i].built_in === true)
                ++count
        }
        return count
    }

    function rowsCountEnabled() {
        var count = 0
        for (var i = 0; i < rows.length; ++i) {
            if (rows[i] && rows[i].enabled === true)
                ++count
        }
        return count
    }

    function qualityDistinctCount(key) {
        var seen = ({})
        var count = 0
        for (var i = 0; i < rows.length; ++i) {
            const value = String(rows[i] ? rows[i][key] || "" : "")
            if (value !== "" && seen[value] !== true) {
                seen[value] = true
                count += 1
            }
        }
        return count
    }

    function qualityMetricInstanceCount() {
        var count = 0
        for (var i = 0; i < rows.length; ++i)
            count += Number(rows[i] ? rows[i].metrics_count || 0 : 0)
        return count
    }

    function qualityCapabilityCount(status) {
        var count = 0
        for (var i = 0; i < rows.length; ++i) {
            if (String(rows[i] ? rows[i].capability_status || "" : "") === status)
                count += 1
        }
        return count
    }

    function qualityAlertSideCount(side) {
        var count = 0
        for (var i = 0; i < rows.length; ++i) {
            if (String(rows[i] ? rows[i].side || "" : "") === side)
                count += 1
        }
        return count
    }

    function qualityCapabilityLabel(status) {
        switch (String(status || "")) {
        case "ok":
            return Language.text("可计算")
        case "insufficientSamples":
            return Language.text("样本不足")
        case "noVariation":
            return Language.text("无波动")
        case "missingSpecLimits":
            return Language.text("缺少规格限")
        case "oneSided":
            return Language.text("单侧规格")
        default:
            return String(status || "—")
        }
    }

    function qualitySideLabel(side) {
        switch (String(side || "")) {
        case "above":
            return Language.text("超上限")
        case "below":
            return Language.text("低于下限")
        default:
            return String(side || "—")
        }
    }

    function formatMilliseconds(value) {
        var milliseconds = Number(value)
        if (!isFinite(milliseconds))
            return "—"
        if (milliseconds >= 1000)
            return (milliseconds / 1000).toFixed(2) + " s"
        return Math.round(milliseconds) + " ms"
    }

    function formatDuration(value) {
        var milliseconds = Number(value)
        if (!isFinite(milliseconds))
            return "—"
        if (milliseconds >= 3600000)
            return (milliseconds / 3600000).toFixed(2) + " h"
        if (milliseconds >= 60000)
            return (milliseconds / 60000).toFixed(1) + " min"
        if (milliseconds >= 1000)
            return (milliseconds / 1000).toFixed(1) + " s"
        return Math.round(milliseconds) + " ms"
    }

    function formatDowntimeReasons(value) {
        var source = value
        if (typeof source === "string") {
            try { source = JSON.parse(source) } catch (error) { source = null }
        }
        if (!source || typeof source !== "object")
            return value === undefined || value === null ? "—" : String(value)
        var entries = []
        for (var key in source)
            entries.push({ reason: key, count: Number(source[key] || 0) })
        entries.sort(function(a, b) { return b.count - a.count })
        if (entries.length === 0)
            return "—"
        var parts = []
        for (var index = 0; index < entries.length; ++index)
            parts.push(entries[index].reason + " ×" + String(entries[index].count))
        return parts.join(" · ")
    }

    function columnIsNumeric(key) {
        return ["id", "point_index", "x_mm", "y_mm", "z_mm", "total_points",
                "ok_points", "ng_points", "ok", "success", "aborted", "cycle_ms",
                "template_version", "version", "byte_size", "attempts", "enabled",
                "built_in", "missing", "started", "completed", "ng", "yield_percent",
                "avg_cycle_ms", "p50_cycle_ms", "p95_cycle_ms", "min_cycle_ms",
                "max_cycle_ms", "downtime_ms", "downtime_count", "product_change_count",
                "finished", "metrics_count", "spec_version",
                "sample_count", "mean", "sigma", "minimum", "maximum",
                "lower_spec_limit", "upper_spec_limit", "target", "cp", "cpk",
                "specification_out_count", "value", "limit_value"].indexOf(key) >= 0
    }

    function cellIsNumeric(row, key) {
        return columnIsNumeric(key) && isNumeric(row ? row[key] : undefined)
    }

    function cellColor(row, key) {
        var value = row ? row[key] : undefined
        if (key === "ok" || key === "success") {
            if (typeof value === "boolean")
                return value ? Theme.success : Theme.danger
            return Number(value || 0) > 0 ? Theme.success : Theme.textMuted
        }
        if (key === "aborted")
            return (typeof value === "boolean" ? value : Number(value || 0) > 0)
                   ? Theme.danger : Theme.textMuted
        if (key === "ng")
            return Number(value || 0) > 0 ? Theme.danger : Theme.textMuted
        if (key === "status") {
            var status = String(value || "").toLowerCase()
            if (status === "acknowledged" || status === "completed")
                return Theme.success
            if (status === "failed" || status === "aborted")
                return Theme.danger
            if (status === "pending" || status === "started" || status === "retry_due")
                return Theme.warning
        }
        if (key === "outcome") {
            var outcome = String(value || "").toLowerCase()
            if (outcome === "acknowledged")
                return Theme.success
            if (outcome === "failed")
                return Theme.danger
            if (outcome === "retry")
                return Theme.warning
        }
        if (key === "downtime_count" || key === "product_change_count")
            return Number(value || 0) > 0 ? Theme.warning : Theme.textMuted
        if (key === "missing")
            return value === true ? Theme.danger : Theme.success
        if (key === "exists_now")
            return value === true ? Theme.success : Theme.danger
        if (key === "enabled")
            return value === true ? Theme.success : Theme.textMuted
        if (key === "built_in")
            return value === true ? Theme.accentBright : Theme.textSecondary
        if (key === "capability_status") {
            const capability = String(value || "")
            if (capability === "ok")
                return Theme.success
            if (capability === "oneSided")
                return Theme.warning
            return Theme.danger
        }
        if (key === "cp" || key === "cpk") {
            if (!root.isNumeric(value))
                return Theme.warning
            const capabilityValue = Number(value)
            if (capabilityValue >= 1.33)
                return Theme.success
            if (capabilityValue >= 1)
                return Theme.warning
            return Theme.danger
        }
        if (key === "specification_out_count")
            return Number(value || 0) > 0 ? Theme.danger : Theme.success
        if (key === "side")
            return value ? Theme.danger : Theme.textMuted
        if (key === "yield_percent")
            return Number(value || 0) >= 95 ? Theme.success
                   : Number(value || 0) >= 80 ? Theme.warning : Theme.danger
        if (key === "verdict") {
            var verdict = String(value || "").toUpperCase()
            if (verdict === "NG")
                return Theme.danger
            if (verdict === "OK")
                return Theme.success
        }
        if (key === "log_level") {
            var level = String(value || "").toUpperCase()
            if (level === "ERROR" || level === "CRITICAL" || level === "FATAL")
                return Theme.danger
            if (level === "WARN" || level === "WARNING")
                return Theme.warning
            if (level === "INFO")
                return Theme.success
        }
        return Theme.textSecondary
    }

    function columnWidth(key) {
        switch (String(key || "")) {
        case "spec_id":
        case "metric_id":
            return 136
        case "spec_name":
        case "metric_name":
        case "recipe_name":
            return 150
        case "product_code":
        case "station_name":
            return 112
        case "checksum":
            return 136
        case "capability_status":
            return 106
        case "cp":
        case "cpk":
            return 76
        case "sample_count":
        case "metrics_count":
        case "specification_out_count":
            return 88
        case "mean":
        case "sigma":
        case "minimum":
        case "maximum":
        case "lower_spec_limit":
        case "upper_spec_limit":
        case "value":
        case "limit_value":
            return 100
        case "measured_at":
        case "started_at":
        case "finished_at":
        case "occurred_at":
        case "shift_start":
        case "captured_at":
        case "created_at":
        case "updated_at":
        case "next_attempt_at":
        case "last_attempt_at":
        case "inspected_at":
            return 148
        case "id":
        case "run_id":
        case "record_id":
        case "delivery_id":
        case "attachment_id":
        case "template_id":
        case "output_id":
            return 140
        case "machine_name":
            return 96
        case "name":
        case "target_name":
        case "adapter":
            return 110
        case "point_id":
            return 78
        case "point_index":
            return 74
        case "x_mm":
        case "y_mm":
        case "z_mm":
            return 82
        case "verdict":
        case "ok":
            return 72
        case "error_message":
        case "message":
        case "image_path":
        case "dynamic_fields":
        case "payload":
        case "schema_json":
        case "configuration":
        case "receipt":
        case "path":
        case "original_path":
            return 236
        case "total_points":
        case "ok_points":
        case "ng_points":
            return 80
        case "cycle_ms":
        case "attempts":
        case "byte_size":
        case "status":
        case "mode":
        case "kind":
        case "version":
        case "missing":
        case "exists_now":
        case "enabled":
        case "built_in":
        case "started":
        case "completed":
        case "ng":
        case "finished":
            return 82
        case "success":
        case "aborted":
        case "log_level":
            return 78
        case "source":
            return 100
        case "error_code":
            return 96
        case "serial_number":
            return 148
        case "batch_number":
            return 118
        case "yield_percent":
            return 96
        case "avg_cycle_ms":
        case "p50_cycle_ms":
        case "p95_cycle_ms":
        case "min_cycle_ms":
        case "max_cycle_ms":
            return 112
        case "sha256":
        case "checksum":
        case "dedupe_key":
            return 190
        case "template_checksum":
        case "calibration_fingerprint":
            return 156
        case "calibration_stamps":
            return 210
        case "calibration_version":
        case "template_version":
            return 98
        case "lineage_root_id":
        case "rework_of":
        case "retest_of":
            return 140
        case "abort_reason":
            return 160
        case "image_origin":
            return 108
        case "event_id":
        case "original_record_id":
            return 140
        case "event_type":
        case "actor":
            return 108
        case "outcome":
            return 96
        case "error_text":
            return 220
        case "downtime_ms":
            return 112
        case "downtime_count":
            return 92
        case "downtime_reasons":
            return 220
        case "top_downtime_reason":
            return 160
        case "product_change_count":
            return 100
        case "last_error":
            return 220
        default:
            return 130
        }
    }

    function tableContentWidth() {
        var width = 0
        for (var i = 0; i < columns.length; ++i)
            width += columnWidth(columns[i])
        return width
    }

    function metricValue(row, key) {
        if (!row || !key)
            return Number.NaN
        if (key.indexOf("field:") === 0)
            return isNumeric(row[key.substring(6)]) ? Number(row[key.substring(6)]) : Number.NaN
        if (key.indexOf("item:") !== 0)
            return Number.NaN
        var name = key.substring(5)
        var items = rowItems(row)
        for (var i = 0; i < items.length; ++i) {
            if (String(items[i].name || "") === name && isNumeric(items[i].value))
                return Number(items[i].value)
        }
        return Number.NaN
    }

    function refreshMetricOptions() {
        var keys = []
        var labels = []
        var seen = ({})
        function addOption(key, label) {
            if (seen[key] === true)
                return
            seen[key] = true
            keys.push(key)
            labels.push(label)
        }
        addOption("field:x_mm", Language.text("X 坐标"))
        addOption("field:y_mm", Language.text("Y 坐标"))
        addOption("field:z_mm", Language.text("Z 坐标"))
        var rowsToScan = trendRows.length > 0 ? trendRows : rows
        for (var r = 0; r < rowsToScan.length; ++r) {
            var items = rowItems(rowsToScan[r])
            for (var i = 0; i < items.length; ++i) {
                var item = items[i]
                var name = String(item.name || "").trim()
                if (name === "" || !isNumeric(item.value))
                    continue
                var unit = String(item.unit || "").trim()
                addOption("item:" + name, unit === "" ? name : name + " (" + unit + ")")
            }
        }
        metricKeys = keys
        metricLabels = labels
        if (metricKeys.indexOf(metricKey) < 0)
            metricKey = metricKeys.length > 0 ? metricKeys[0] : ""
    }

    function metricIndex() {
        return Math.max(0, metricKeys.indexOf(metricKey))
    }

    function shortTime(value) {
        var text = String(value || "")
        var space = text.indexOf(" ")
        if (space >= 0)
            return text.substring(space + 1, space + 9)
        return text.length > 8 ? text.substring(text.length - 8) : text
    }

    function calculateTrend() {
        trendRevision
        var values = []
        var points = []
        for (var i = 0; i < trendRows.length; ++i) {
            var row = trendRows[i]
            var value = metricValue(row, metricKey)
            if (!isFinite(value))
                continue
            values.push(value)
            points.push({ value: value, ok: row.ok !== false, label: shortTime(row.measured_at),
                          rowIndex: i })
        }
        if (values.length === 0) {
            return { points: [], values: [], count: 0, mean: Number.NaN,
                     minimum: Number.NaN, maximum: Number.NaN,
                     sigma: Number.NaN, lower: Number.NaN, upper: Number.NaN }
        }
        var minimum = values[0]
        var maximum = values[0]
        var sum = 0
        for (var j = 0; j < values.length; ++j) {
            minimum = Math.min(minimum, values[j])
            maximum = Math.max(maximum, values[j])
            sum += values[j]
        }
        var mean = sum / values.length
        var squared = 0
        for (var k = 0; k < values.length; ++k) {
            var delta = values[k] - mean
            squared += delta * delta
        }
        var sigma = values.length > 1 ? Math.sqrt(squared / (values.length - 1)) : 0
        return { points: points, values: values, count: values.length, mean: mean,
                 minimum: minimum, maximum: maximum, sigma: sigma,
                 lower: mean - sigma * 3, upper: mean + sigma * 3 }
    }

    function numberOrNaN(value) {
        if (value === undefined || value === null || value === "")
            return Number.NaN
        const number = Number(value)
        return isFinite(number) ? number : Number.NaN
    }

    function calculateQualityTrend(group) {
        qualityRevision
        const empty = {
            points: [], values: [], count: 0,
            mean: Number.NaN, sigma: Number.NaN, minimum: Number.NaN,
            maximum: Number.NaN, lower: Number.NaN, upper: Number.NaN,
            specLower: Number.NaN, specUpper: Number.NaN,
            target: Number.NaN, cp: Number.NaN, cpk: Number.NaN,
            capabilityStatus: "", capabilityMessage: "",
            specificationOutCount: 0
        }
        if (!group || typeof group !== "object")
            return empty
        const control = group.control_limits || ({})
        const capability = group.capability || ({})
        const rawPoints = group.points || []
        var points = []
        for (var i = 0; i < rawPoints.length; ++i) {
            const point = rawPoints[i] || ({})
            points.push({
                value: Number(point.value),
                ok: point.ok !== false && point.out_of_spec !== true,
                out_of_spec: point.out_of_spec === true,
                label: shortTime(point.measured_at || point.timestamp || point.label)
            })
        }
        return {
            points: points,
            values: [],
            count: Number(group.sample_count || rawPoints.length || 0),
            mean: numberOrNaN(group.mean),
            sigma: numberOrNaN(group.sigma),
            minimum: numberOrNaN(group.minimum),
            maximum: numberOrNaN(group.maximum),
            lower: numberOrNaN(control.lower),
            upper: numberOrNaN(control.upper),
            specLower: numberOrNaN(group.lower_spec_limit),
            specUpper: numberOrNaN(group.upper_spec_limit),
            target: numberOrNaN(group.target),
            cp: numberOrNaN(capability.cp !== undefined ? capability.cp : group.cp),
            cpk: numberOrNaN(capability.cpk !== undefined ? capability.cpk : group.cpk),
            capabilityStatus: String(group.capability_status
                                     || capability.status || ""),
            capabilityMessage: String(group.capability_message
                                      || capability.message || ""),
            specificationOutCount: Number(group.specification_out_count || 0)
        }
    }

    function qualityTrendTableRow(group) {
        const source = group && typeof group === "object" ? group : ({})
        const capability = source.capability || ({})
        return {
            key: String(source.key || ""),
            product_code: source.product_code || "",
            spec_id: source.spec_id || "",
            spec_version: Number(source.spec_version || 0),
            station_name: source.station_name || "",
            recipe_name: source.recipe_name || "",
            recipe_version: source.recipe_version || "",
            metric_id: source.metric_id || "",
            metric_name: source.metric_name || "",
            sample_count: Number(source.sample_count || 0),
            mean: source.mean,
            sigma: source.sigma,
            minimum: source.minimum,
            maximum: source.maximum,
            lower_spec_limit: source.lower_spec_limit,
            upper_spec_limit: source.upper_spec_limit,
            target: source.target,
            cp: capability.cp !== undefined ? capability.cp : source.cp,
            cpk: capability.cpk !== undefined ? capability.cpk : source.cpk,
            capability_status: source.capability_status || capability.status || "",
            capability_message: source.capability_message || capability.message || "",
            specification_out_count: Number(source.specification_out_count || 0)
        }
    }

    function qualityTrendTableRows(groups) {
        var mapped = []
        const source = groups || []
        for (var i = 0; i < source.length; ++i)
            mapped.push(qualityTrendTableRow(source[i]))
        return mapped
    }

    function setQueryPresetFeedback(text, error) {
        queryPresetFeedbackText = String(text || "")
        queryPresetFeedbackIsError = error === true
    }

    function resetQueryPresetSelection(clearName, preserveExtraCriteria) {
        queryPresetIndex = 0
        queryPresetPendingDelete = ""
        if (clearName === true)
            queryPresetName = ""
        if (preserveExtraCriteria !== true)
            queryPresetExtraCriteria = ({})
        setQueryPresetFeedback("", false)
    }

    function loadQueryPresetStore() {
        queryPresetStore = QueryPresets.parseStore(
                    FileConfig.loadSetting(QueryPresets.SETTING_KEY))
        queryPresetIndex = 0
        queryPresetName = ""
        queryPresetPendingDelete = ""
        setQueryPresetFeedback("", false)
    }

    function persistQueryPresetStore(store) {
        if (FileConfig.saveSetting(QueryPresets.SETTING_KEY,
                                   QueryPresets.serializeStore(store)))
            return true
        setQueryPresetFeedback(Language.text("查询预设保存失败，请检查设置目录是否可写"),
                               true)
        return false
    }

    function queryPresetErrorText(code) {
        if (code === "dataset")
            return Language.text("请先选择数据集")
        if (code === "name")
            return Language.text("请输入预设名称")
        if (code === "nameLength")
            return Language.text("预设名称不能超过 80 个字符")
        if (code === "criteria")
            return Language.text("当前没有可保存的查询条件")
        if (code === "criteriaTooLarge")
            return Language.text("查询条件过大或层级过深，无法保存")
        if (code === "duplicate")
            return Language.text("已存在同名查询预设")
        if (code === "tooMany")
            return Language.text("查询预设数量已达上限")
        if (code === "missing")
            return Language.text("查询预设不存在")
        return Language.text("查询预设操作失败")
    }

    function captureQueryPresetCriteria() {
        const criteria = {}
        const preserved = queryPresetExtraCriteria || ({})
        for (var preservedKey in preserved)
            criteria[preservedKey] = preserved[preservedKey]

        const current = {
            sortField: sortField,
            sortOrder: sortOrder,
            pageSize: pageSize
        }
        const fromText = fromField.text.trim()
        const toText = toField.text.trim()
        if (fromText !== "")
            current.from = fromText
        if (toText !== "")
            current.to = toText
        appendQualityFilters(current)
        appendTraceDeliveryFilters(current)
        for (var key in current)
            criteria[key] = current[key]
        if (!appendDynamicFilterCriteria(criteria).ok)
            return null
        return QueryPresets.normalizeCriteria(criteria)
    }

    function resetQueryPresetControlledFilters() {
        fromField.text = ""
        toField.text = ""
        sortField = sortOptionsFor(dataset)[0]
        sortOrder = "desc"
        pageSize = 50
        qualitySpecId = ""
        qualityStation = ""
        qualityProductCode = ""
        qualityMetricId = ""
        qualitySideIndex = 0
        qualityOutOfSpecOnly = false
        filterRecordId = ""
        filterSerialNumber = ""
        filterBatchNumber = ""
        filterStationName = ""
        filterProductCode = ""
        filterTemplateId = ""
        filterOutputId = ""
        filterDeliveryId = ""
        filterOutcomeIndex = 0
        clearDynamicFilterRows()
    }

    function applyQueryPreset() {
        const choices = queryPresetChoices
        if (queryPresetIndex <= 0 || queryPresetIndex >= choices.length) {
            setQueryPresetFeedback(
                        Language.text("请先选择要应用的查询预设"), true)
            return
        }
        const choice = choices[queryPresetIndex]
        const sanitized = QueryPresets.sanitizeCriteria(choice.criteria)
        if (!sanitized.ok) {
            setQueryPresetFeedback(
                        queryPresetErrorText(sanitized.errorCode), true)
            return
        }

        const criteria = sanitized.criteria
        const proposedFrom = Object.prototype.hasOwnProperty.call(criteria, "from")
                && criteria.from !== null && typeof criteria.from !== "object"
                ? String(criteria.from).trim() : ""
        const proposedTo = Object.prototype.hasOwnProperty.call(criteria, "to")
                && criteria.to !== null && typeof criteria.to !== "object"
                ? String(criteria.to).trim() : ""
        if (!validDateFilter(proposedFrom) || !validDateFilter(proposedTo)) {
            setQueryPresetFeedback(
                        Language.text("时间格式或日期无效，应为 yyyy-MM-dd HH:mm:ss"),
                        true)
            return
        }

        extraFilters = ({})
        contextFilterLabel = ""
        resetQueryPresetControlledFilters()
        var ignoredCount = 0
        var hasOwn = function(object, key) {
            return Object.prototype.hasOwnProperty.call(object, key)
        }
        var textValue = function(key) {
            if (!hasOwn(criteria, key) || criteria[key] === null
                    || typeof criteria[key] === "object") {
                if (hasOwn(criteria, key))
                    ignoredCount += 1
                return ""
            }
            return String(criteria[key]).trim()
        }

        fromField.text = textValue("from")
        toField.text = textValue("to")
        const requestedSort = textValue("sortField")
        if (requestedSort !== "") {
            const sortIndex = sortOptions.indexOf(requestedSort)
            if (sortIndex >= 0)
                sortField = requestedSort
            else
                ignoredCount += 1
        }
        const requestedOrder = textValue("sortOrder")
        if (requestedOrder === "asc" || requestedOrder === "desc")
            sortOrder = requestedOrder
        else if (requestedOrder !== "")
            ignoredCount += 1
        if (hasOwn(criteria, "pageSize")) {
            const requestedSize = Number(criteria.pageSize)
            if ([20, 50, 100, 200].indexOf(requestedSize) >= 0)
                pageSize = requestedSize
            else
                ignoredCount += 1
        }

        const applicableKeys = {
            from: true, to: true, sortField: true, sortOrder: true, pageSize: true,
        }
        if (recordFilterVisible)
            applicableKeys.recordId = true
        if (identityFilterVisible) {
            applicableKeys.serialNumber = true
            applicableKeys.batchNumber = true
        }
        if (traceFilterAvailable || isQualityDataset) {
            applicableKeys.stationName = true
            applicableKeys.productCode = true
        }
        if (templateFilterVisible)
            applicableKeys.templateId = true
        if (outputFilterVisible)
            applicableKeys.outputId = true
        if (deliveryIdFilterVisible)
            applicableKeys.deliveryId = true
        if (deliveryFilterAvailable)
            applicableKeys[dataset === "deliveryEvents" ? "outcome" : "status"] = true
        if (isQualityDataset) {
            applicableKeys.specId = true
            applicableKeys.metricId = true
        }
        if (dataset === "qualityAlerts")
            applicableKeys.side = true
        if (dataset === "qualityTrend")
            applicableKeys.outOfSpecOnly = true

        if (applicableKeys.recordId === true)
            filterRecordId = textValue("recordId")
        if (applicableKeys.serialNumber === true)
            filterSerialNumber = textValue("serialNumber")
        if (applicableKeys.batchNumber === true)
            filterBatchNumber = textValue("batchNumber")
        if (applicableKeys.templateId === true)
            filterTemplateId = textValue("templateId")
        if (applicableKeys.outputId === true)
            filterOutputId = textValue("outputId")
        if (applicableKeys.deliveryId === true)
            filterDeliveryId = textValue("deliveryId")
        if (applicableKeys.stationName === true) {
            const stationName = textValue("stationName")
            if (isQualityDataset)
                qualityStation = stationName
            else
                filterStationName = stationName
        }
        if (applicableKeys.productCode === true) {
            const productCode = textValue("productCode")
            if (isQualityDataset)
                qualityProductCode = productCode
            else
                filterProductCode = productCode
        }
        if (applicableKeys.specId === true)
            qualitySpecId = textValue("specId")
        if (applicableKeys.metricId === true)
            qualityMetricId = textValue("metricId")

        if (applicableKeys.side === true) {
            const requestedSide = textValue("side")
            if (requestedSide !== "") {
                const sideIndex = qualitySideValues.indexOf(requestedSide)
                if (sideIndex >= 0)
                    qualitySideIndex = sideIndex
                else
                    ignoredCount += 1
            }
        }
        if (applicableKeys.outOfSpecOnly === true
                && hasOwn(criteria, "outOfSpecOnly")) {
            if (typeof criteria.outOfSpecOnly === "boolean")
                qualityOutOfSpecOnly = criteria.outOfSpecOnly
            else
                ignoredCount += 1
        }

        if (applicableKeys.status === true || applicableKeys.outcome === true) {
            const outcomeKey = applicableKeys.outcome === true
                    ? "outcome" : "status"
            const requestedOutcome = textValue(outcomeKey)
            if (requestedOutcome !== "") {
                const outcomeIndex = filterOutcomeValues.indexOf(requestedOutcome)
                if (outcomeIndex >= 0)
                    filterOutcomeIndex = outcomeIndex
                else
                    ignoredCount += 1
            }
        }

        const extras = {}
        const criteriaKeys = Object.keys(criteria)
        for (var i = 0; i < criteriaKeys.length; ++i) {
            const key = criteriaKeys[i]
            if (applicableKeys[key] !== true)
                extras[key] = criteria[key]
        }
        const importedFieldConditions = importDynamicFilterCriteria(extras)
        queryPresetExtraCriteria = extras
        if (importedFieldConditions > 0)
            loadQueryableRecordFields(false)

        var feedback = Language.text("已应用查询预设：") + choice.name
        if (importedFieldConditions > 0)
            feedback += " · " + String(importedFieldConditions) + " "
                    + Language.text("项字段条件")
        const extensionCount = Object.keys(extras).length
        if (extensionCount > 0) {
            feedback += " · " + Language.text("保留")
                    + " " + String(extensionCount) + " "
                    + Language.text("项扩展条件")
        }
        if (ignoredCount > 0) {
            feedback += " · " + Language.text("忽略")
                    + " " + String(ignoredCount) + " "
                    + Language.text("项不兼容条件")
        }
        setQueryPresetFeedback(feedback, false)
        runQuery(true)
    }

    function selectQueryPreset(index) {
        if (index < 0 || index >= queryPresetChoices.length)
            return
        queryPresetIndex = index
        queryPresetPendingDelete = ""
        queryPresetName = index > 0 ? selectedQueryPresetName : ""
        setQueryPresetFeedback("", false)
    }

    function saveQueryPreset() {
        const presetName = String(queryPresetName || "").trim()
        if (!validDateFilter(fromField.text) || !validDateFilter(toField.text)) {
            setQueryPresetFeedback(
                        Language.text("时间格式或日期无效，应为 yyyy-MM-dd HH:mm:ss"),
                        true)
            return
        }
        const fieldCriteria = dynamicFilterCriteria()
        if (!fieldCriteria.ok) {
            setQueryPresetFeedback(fieldCriteria.error, true)
            return
        }
        const updating = canDeleteQueryPreset
                && selectedQueryPresetName.toLowerCase()
                   === presetName.toLowerCase()
        const criteria = captureQueryPresetCriteria()
        if (criteria === null) {
            setQueryPresetFeedback(
                        Language.text("当前字段条件无效，无法保存查询预设"),
                        true)
            return
        }
        const result = QueryPresets.savePreset(
                    queryPresetStore, dataset, presetName,
                    criteria,
                    canDeleteQueryPreset ? selectedQueryPresetName : "")
        if (!result.ok) {
            setQueryPresetFeedback(
                        queryPresetErrorText(result.errorCode), true)
            return
        }
        if (!persistQueryPresetStore(result.store))
            return
        queryPresetStore = result.store
        queryPresetIndex = result.index
        queryPresetName = ""
        setQueryPresetFeedback(
                    (updating ? Language.text("已更新查询预设：")
                              : Language.text("已保存查询预设："))
                    + selectedQueryPresetName, false)
    }

    function requestDeleteQueryPreset() {
        if (!canDeleteQueryPreset)
            return
        queryPresetPendingDelete = selectedQueryPresetName
        queryPresetDeletePopup.open()
    }

    function confirmDeleteQueryPreset() {
        const presetName = String(queryPresetPendingDelete || "")
        const result = QueryPresets.deletePreset(
                    queryPresetStore, dataset, presetName)
        if (!result.ok) {
            setQueryPresetFeedback(
                        queryPresetErrorText(result.errorCode), true)
            queryPresetDeletePopup.close()
            return
        }
        if (!persistQueryPresetStore(result.store)) {
            queryPresetDeletePopup.close()
            return
        }
        queryPresetStore = result.store
        resetQueryPresetSelection(true, true)
        queryPresetDeletePopup.close()
        setQueryPresetFeedback(
                    Language.text("已删除查询预设：") + presetName, false)
    }

    function setDataExportPresetFeedback(text, error) {
        dataExportPresetFeedbackText = String(text || "")
        dataExportPresetFeedbackIsError = error === true
    }

    function loadDataExportPresetStore() {
        dataExportPresetStore = ExportPresets.parseStore(
                    FileConfig.loadSetting(ExportPresets.SETTING_KEY))
    }

    function persistDataExportPresetStore(store) {
        if (FileConfig.saveSetting(ExportPresets.SETTING_KEY,
                                   ExportPresets.serializeStore(store)))
            return true
        setDataExportPresetFeedback(
                    Language.text("保存导出列预设失败"), true)
        return false
    }

    function dataExportPresetErrorText(code) {
        switch (String(code || "")) {
        case "duplicate":
            return Language.text("已存在同名导出列预设，请更换名称")
        case "name":
            return Language.text("请输入导出列预设名称")
        case "nameLength":
            return Language.text("导出列预设名称不能超过 80 个字符")
        case "columns":
            return Language.text("至少选择一列后再保存预设")
        case "missing":
            return Language.text("导出列预设不存在或已被删除")
        default:
            return Language.text("导出列预设操作失败")
        }
    }

    function applyDataExportPreset() {
        const choices = dataExportPresetChoices
        if (dataExportPresetIndex < 0
                || dataExportPresetIndex >= choices.length) {
            setDataExportPresetFeedback(
                        Language.text("请选择要载入的导出列预设"), true)
            return
        }
        const choice = choices[dataExportPresetIndex]
        if (choice.builtin === true) {
            selectAllDataExportColumns()
            setDataExportPresetFeedback(
                        Language.text("已载入导出列预设：") + choice.name, false)
            return
        }
        const resolved = ExportPresets.applyPresetColumns(choice.columns, columns)
        if (resolved.columns.length === 0) {
            setDataExportPresetFeedback(
                        Language.text("该预设中的列在当前数据集中均不可用"), true)
            return
        }
        dataExportSelectedColumns = resolved.columns
        setDataExportPresetFeedback(
                    Language.text("已载入导出列预设：") + choice.name
                    + (resolved.ignoredCount > 0
                       ? " · " + Language.text("忽略")
                         + " " + String(resolved.ignoredCount) + " "
                         + Language.text("个当前不可用列")
                       : ""), false)
    }

    function saveDataExportPreset() {
        const presetName = String(dataExportPresetName || "").trim()
        if (presetName.toLowerCase()
                === Language.text("全部列").toLowerCase()) {
            setDataExportPresetFeedback(
                        Language.text("“全部列”是内置基础预设，请使用其他名称"), true)
            return
        }
        const result = ExportPresets.savePreset(
                    dataExportPresetStore, dataset, presetName,
                    dataExportSelectedColumns,
                    canDeleteDataExportPreset
                    ? selectedDataExportPresetName : "")
        if (result.ok !== true) {
            setDataExportPresetFeedback(
                        dataExportPresetErrorText(result.errorCode), true)
            return
        }
        if (!persistDataExportPresetStore(result.store))
            return
        dataExportPresetStore = result.store
        dataExportPresetIndex = result.index
        dataExportPresetName = ""
        setDataExportPresetFeedback(
                    Language.text("已保存导出列预设：") + presetName, false)
    }

    function requestDeleteDataExportPreset() {
        if (!canDeleteDataExportPreset)
            return
        dataExportPresetPendingDelete = selectedDataExportPresetName
        dataExportPresetDeletePopup.open()
    }

    function confirmDeleteDataExportPreset() {
        const presetName = String(dataExportPresetPendingDelete || "")
        const result = ExportPresets.deletePreset(
                    dataExportPresetStore, dataset, presetName)
        if (result.ok !== true) {
            setDataExportPresetFeedback(
                        dataExportPresetErrorText(result.errorCode), true)
            dataExportPresetDeletePopup.close()
            return
        }
        if (!persistDataExportPresetStore(result.store)) {
            dataExportPresetDeletePopup.close()
            return
        }
        dataExportPresetStore = result.store
        dataExportPresetIndex = 0
        dataExportPresetPendingDelete = ""
        dataExportPresetDeletePopup.close()
        setDataExportPresetFeedback(
                    Language.text("已删除导出列预设：") + presetName, false)
    }

    function dataExportPresetImportErrorText(code) {
        switch (String(code || "")) {
        case "emptyFile":
            return Language.text("预设文件为空")
        case "tooLarge":
            return Language.text("预设文件超过 2 MB 上限")
        case "invalidJson":
            return Language.text("预设文件不是合法 JSON")
        case "unsupportedVersion":
            return Language.text("预设文件版本高于当前程序支持范围")
        case "noPresets":
            return Language.text("预设文件中没有可用的导出列预设")
        case "tooMany":
            return Language.text("预设文件中的预设数量超过上限")
        default:
            return Language.text("预设文件格式无效")
        }
    }

    function requestExportDataExportPresets() {
        const stats = ExportPresets.storeStats(dataExportPresetStore)
        if (stats.presets === 0) {
            setDataExportPresetFeedback(
                        Language.text("当前没有可导出的自定义导出列预设"), true)
            return
        }
        dataExportPresetExportDialog.open()
    }

    function exportDataExportPresets(url) {
        const path = ExportUtils.localPath(url)
        if (path === "")
            return
        const stats = ExportPresets.storeStats(dataExportPresetStore)
        if (stats.presets === 0) {
            setDataExportPresetFeedback(
                        Language.text("当前没有可导出的自定义导出列预设"), true)
            return
        }
        const content = ExportPresets.serializeExport(
                    dataExportPresetStore, new Date().toISOString())
        if (!FileConfig.writeFile(path, content)) {
            setDataExportPresetFeedback(
                        Language.text("导出列预设写入失败"), true)
            return
        }
        setDataExportPresetFeedback(
                    Language.text("已导出") + " " + String(stats.presets) + " "
                    + Language.text("个预设") + "（" + String(stats.datasets) + " "
                    + Language.text("个数据集") + "）：" + path, false)
    }

    function requestImportDataExportPresets() {
        dataExportPresetImportDialog.open()
    }

    function importDataExportPresets(url) {
        const path = ExportUtils.localPath(url)
        if (path === "")
            return
        const parsed = ExportPresets.parseImport(FileConfig.readFile(path))
        if (parsed.ok !== true) {
            setDataExportPresetFeedback(
                        dataExportPresetImportErrorText(parsed.errorCode), true)
            return
        }
        const merged = ExportPresets.mergeStore(dataExportPresetStore,
                                                parsed.store)
        if (merged.added === 0) {
            setDataExportPresetFeedback(
                        Language.text("导入完成：没有新增预设")
                        + (merged.skipped > 0
                           ? "，" + String(merged.skipped) + " "
                             + Language.text("个已存在")
                           : ""), false)
            return
        }
        if (!persistDataExportPresetStore(merged.store))
            return
        dataExportPresetStore = merged.store
        if (dataExportPresetIndex >= dataExportPresetChoices.length)
            dataExportPresetIndex = 0
        setDataExportPresetFeedback(
                    Language.text("已导入") + " " + String(merged.added) + " "
                    + Language.text("个预设")
                    + (merged.renamed > 0
                       ? "，" + String(merged.renamed) + " "
                         + Language.text("个同名冲突已重命名")
                       : "")
                    + (merged.skipped > 0
                       ? "，" + String(merged.skipped) + " "
                         + Language.text("个已存在已跳过")
                       : ""), false)
    }

    function openDataExportDialog() {
        if (!store || !queryAvailable || columns.length === 0)
            return
        loadDataExportPresetStore()
        dataExportPresetIndex = 0
        dataExportPresetName = ""
        setDataExportPresetFeedback("", false)
        dataExportSelectedColumns = columns.slice()
        dataExportFeedbackText = ""
        dataExportDialog.open()
    }

    function setDataExportColumn(column, selected) {
        setDataExportPresetFeedback("", false)
        const chosen = ({})
        for (var i = 0; i < dataExportSelectedColumns.length; ++i)
            chosen[String(dataExportSelectedColumns[i])] = true
        chosen[String(column || "")] = selected === true
        const next = []
        for (var c = 0; c < columns.length; ++c) {
            const key = String(columns[c] || "")
            if (chosen[key] === true)
                next.push(key)
        }
        dataExportSelectedColumns = next
    }

    function selectAllDataExportColumns() {
        setDataExportPresetFeedback("", false)
        dataExportSelectedColumns = columns.slice()
    }

    function clearDataExportColumns() {
        setDataExportPresetFeedback("", false)
        dataExportSelectedColumns = []
    }

    function rawExportValue(value) {
        if (value === undefined || value === null)
            return ""
        if (typeof value === "boolean")
            return value ? "true" : "false"
        if (typeof value === "object") {
            try {
                return JSON.stringify(value)
            } catch (error) {
                return String(value)
            }
        }
        return String(value)
    }

    function dataExportCsv(exportRows, exportColumns) {
        const header = []
        for (var h = 0; h < exportColumns.length; ++h)
            header.push(ExportUtils.csvEscape(columnTitle(String(exportColumns[h]))))
        const lines = [header.join(",")]
        const rowsToWrite = exportRows || []
        for (var i = 0; i < rowsToWrite.length; ++i) {
            const row = rowsToWrite[i] || ({})
            const cells = []
            for (var c = 0; c < exportColumns.length; ++c) {
                const key = String(exportColumns[c])
                cells.push(ExportUtils.csvEscape(rawExportValue(row[key])))
            }
            lines.push(cells.join(","))
        }
        return "\ufeff" + lines.join("\n") + "\n"
    }

    function requestDataExport() {
        if (dataExportSelectedColumns.length === 0) {
            dataExportFeedbackText = Language.text("至少选择一列后再导出")
            return
        }
        const fieldCriteria = dynamicFilterCriteria()
        if (!fieldCriteria.ok) {
            dataExportFeedbackText = fieldCriteria.error
            return
        }
        dataExportColumns = dataExportSelectedColumns.slice()
        dataExportFileDialog.open()
    }

    function resetDataExport() {
        dataExporting = false
        dataExportPath = ""
        dataExportRequestId = 0
        dataExportPage = 1
        dataExportDataset = ""
        dataExportColumns = []
        dataExportRows = []
        dataExportOptions = ({})
        dataExportTruncated = false
    }

    function failDataExport(message) {
        const detail = String(message || "")
        resetDataExport()
        operationMessage = detail !== ""
                ? detail : Language.text("数据 CSV 导出失败")
    }

    function confirmDataExport(url) {
        const path = ExportUtils.localPath(url)
        if (path === "" || dataExportColumns.length === 0)
            return
        const fieldCriteria = dynamicFilterCriteria()
        if (!fieldCriteria.ok) {
            dataExportDialog.close()
            failDataExport(fieldCriteria.error)
            return
        }
        dataExportDialog.close()
        dataExportPath = path
        dataExportDataset = dataset
        dataExportRows = []
        dataExportPage = 1
        dataExportTruncated = false
        const base = queryOptions(1, 500)
        delete base.page
        delete base.pageSize
        dataExportOptions = base
        dataExporting = true
        operationMessage = Language.text("正在导出当前筛选结果...")
        requestDataExportPage()
    }

    function requestDataExportPage() {
        if (!store || !queryAvailable || dataExportDataset === "") {
            failDataExport(Language.text("生产数据查询不可用"))
            return
        }
        const options = {}
        for (var key in dataExportOptions)
            options[key] = dataExportOptions[key]
        options.page = dataExportPage
        options.pageSize = 500
        const request = store.queryData(dataExportDataset, options)
        if (!(Number(request) > 0)) {
            failDataExport(Language.text("数据导出查询未启动"))
            return
        }
        dataExportRequestId = Number(request)
    }

    function finishDataExportPage(ok, result, error) {
        if (!ok) {
            failDataExport(error !== ""
                           ? error : Language.text("数据导出查询失败"))
            return
        }
        const response = result || ({})
        const pageRows = dataExportDataset === "qualityTrend"
                ? qualityTrendTableRows(response.groups || [])
                : (response.rows || [])
        for (var i = 0; i < pageRows.length; ++i)
            dataExportRows.push(pageRows[i] || ({}))
        const total = Number(response.total || 0)
        const hasMore = dataExportDataset !== "qualityTrend"
                && pageRows.length > 0
                && (total > 0 ? dataExportRows.length < total
                              : pageRows.length === 500)
        if (hasMore && dataExportPage < 1000) {
            dataExportPage += 1
            requestDataExportPage()
            return
        }
        dataExportTruncated = hasMore
        completeDataExport()
    }

    function completeDataExport() {
        const path = dataExportPath
        const count = dataExportRows.length
        const truncated = dataExportTruncated
        if (path === ""
                || !FileConfig.writeFile(path,
                                         dataExportCsv(dataExportRows,
                                                       dataExportColumns))) {
            failDataExport(Language.text("数据 CSV 写入失败"))
            return
        }
        resetDataExport()
        operationMessage = Language.text("已导出") + " " + String(count) + " "
                + Language.text("条记录") + " · " + path
        if (truncated)
            operationMessage += " · " + Language.text("已达导出安全上限")
    }

    function valueText(value, digits) {
        return isFinite(Number(value)) ? Number(value).toFixed(digits === undefined ? 3 : digits) : "—"
    }

    function applyDatePreset(days) {
        var end = new Date()
        var start = new Date()
        if (days > 0)
            start.setDate(start.getDate() - days + 1)
        function fmt(d, endOfDay) {
            if (endOfDay)
                d.setHours(23, 59, 59, 0)
            else
                d.setHours(0, 0, 0, 0)
            var pad = function(n) { return n < 10 ? "0" + n : String(n) }
            return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate())
                    + " " + pad(d.getHours()) + ":" + pad(d.getMinutes()) + ":" + pad(d.getSeconds())
        }
        fromField.text = fmt(start, false)
        toField.text = fmt(end, true)
    }

    function queryOptions(pageValue, sizeValue) {
        const options = {
            from: fromField.text.trim(),
            to: toField.text.trim(),
            sortField: sortField,
            sortOrder: sortOrder,
            page: pageValue,
            pageSize: sizeValue
        }
        appendQualityFilters(options)
        appendTraceDeliveryFilters(options)
        const presetCriteria = root.queryPresetExtraCriteria || ({})
        for (var presetKey in presetCriteria) {
            if (options[presetKey] === undefined)
                options[presetKey] = presetCriteria[presetKey]
        }
        for (var filterKey in root.extraFilters)
            options[filterKey] = root.extraFilters[filterKey]
        mergeDynamicFilterOptions(options)
        if ((dataset === "workpieces" || dataset === "workpieceHistory")
                && showSensitive === true
                && AuthManager.authenticated === true)
            options.includeSensitive = true
        return options
    }

    function runQuery(resetPage) {
        if (!store)
            return
        if (!queryAvailable) {
            message = Language.text("本地生产账本不可用")
            return
        }
        if (!validDateFilter(fromField.text) || !validDateFilter(toField.text)) {
            message = Language.text("时间格式或日期无效，应为 yyyy-MM-dd HH:mm:ss")
            return
        }
        const fieldCriteria = dynamicFilterCriteria()
        if (!fieldCriteria.ok) {
            message = fieldCriteria.error
            return
        }
        pendingSelectionKey = resetPage ? "" : selectionKeyForRow(selectedRow)
        if (resetPage) {
            currentPage = 1
        }
        loading = true
        pendingDataset = dataset
        message = ""
        operationMessage = ""
        selectedRowIndex = -1
        if (dataset === "qualityTrend") {
            trendLoading = true
            trendMessage = ""
        }
        var options = queryOptions(currentPage, pageSize)
        requestId = store.queryData(dataset, options)
        if (dataset === "inspections")
            runTrendQuery()
    }

    function runTrendQuery() {
        if (dataset === "qualityTrend") {
            runQuery(true)
            return
        }
        if (!store || !queryAvailable || dataset !== "inspections")
            return
        trendLoading = true
        trendMessage = ""
        var trendOptions = {
            from: fromField.text.trim(),
            to: toField.text.trim(),
            sortField: "measured_at",
            sortOrder: "asc",
            page: 1,
            pageSize: 300
        }
        const presetCriteria = root.queryPresetExtraCriteria || ({})
        for (var presetKey in presetCriteria) {
            if (trendOptions[presetKey] === undefined)
                trendOptions[presetKey] = presetCriteria[presetKey]
        }
        for (var filterKey in root.extraFilters)
            trendOptions[filterKey] = root.extraFilters[filterKey]
        appendTraceDeliveryFilters(trendOptions)
        trendRequestId = store.queryData("inspections", trendOptions)
    }

    Connections {
        target: root.store
        ignoreUnknownSignals: true
        function onQualitySpecNextVersionResolved(requestId, specId, version) {
            root.handleQualitySpecNextVersionResolved(requestId, specId, version)
        }
        function onConnectionStateChanged() {
            // 连接中断时结束进行中的查询指示，避免加载环一直旋转。
            if (root.store && !root.queryAvailable) {
                root.loading = false
                root.trendLoading = false
                if (root.dataExporting)
                    root.failDataExport(Language.text("数据导出查询失败"))
            }
        }
        function onDataQueryFinished(id, ok, result, error) {
            if (root.queryableFieldsRequestId > 0
                    && id === root.queryableFieldsRequestId) {
                root.finishQueryableRecordFields(id, ok, result, error)
                return
            }
            if (id === root.dataExportRequestId) {
                root.finishDataExportPage(ok, result, error)
                return
            }
            if (id === root.trendRequestId) {
                root.trendLoading = false
                if (!ok) {
                    root.trendMessage = error
                    return
                }
                root.trendRows = result.rows || []
                root.trendRevision += 1
                root.refreshMetricOptions()
                return
            }
            if (id !== root.requestId)
                return
            root.loading = false
            const requestedDataset = String(root.pendingDataset || root.dataset)
            if (!ok) {
                root.message = error
                root.trendLoading = false
                if (requestedDataset === "qualityTrend")
                    root.trendMessage = error
                return
            }
            const responseDataset = String(result.dataset || root.pendingDataset
                                           || root.dataset)
            if (responseDataset !== root.dataset)
                return
            if (responseDataset === "qualityTrend") {
                const groups = result.groups || []
                root.qualityGroups = groups
                root.qualitySummary = result.summary || ({})
                root.qualityRevision += 1
                root.columns = root.qualityTrendColumns
                root.rows = root.qualityTrendTableRows(groups)
                root.totalRows = root.rows.length
                root.currentPage = 1
                var selectedIndex = 0
                if (root.pendingSelectionKey !== "") {
                    for (var groupIndex = 0; groupIndex < root.rows.length;
                         ++groupIndex) {
                        if (root.selectionKeyForRow(root.rows[groupIndex])
                                === root.pendingSelectionKey) {
                            selectedIndex = groupIndex
                            break
                        }
                    }
                }
                root.qualityGroupIndex = selectedIndex
                root.selectedRowIndex = root.rows.length > 0 ? selectedIndex : -1
                root.querySummary = result.summary || ({})
                root.trendLoading = false
                root.trendMessage = ""
                root.trendRevision += 1
                root.revision += 1
                root.pendingSelectionKey = ""
                return
            }
            root.columns = result.columns || []
            root.rows = result.rows || []
            root.totalRows = Number(result.total || 0)
            root.currentPage = Number(result.page || 1)
            root.querySummary = result.summary || ({})
            if (responseDataset !== "qualityTrend") {
                root.qualityGroups = []
                root.qualitySummary = ({})
                root.qualityRevision += 1
            }
            root.revision += 1
            root.selectedRowIndex = root.rowIndexForSelectionKey(root.pendingSelectionKey)
            root.pendingSelectionKey = ""
            root.refreshMetricOptions()
        }
    }

    onLoadingChanged: {
        if (!loading && viewMode === "table")
            revealTableResults()
    }
    onTrendRevisionChanged: {
        if (viewMode === "spc")
            revealSpcResults()
    }

    function revealTableResults() {
        if (!Theme.motionEnabled) {
            tableReveal.stop()
            tableResults.opacity = 1
            root.tableResultsLift.y = 0
            return
        }
        tableResults.opacity = 0
        root.tableResultsLift.y = 4
        tableReveal.restart()
    }

    function revealSpcResults() {
        if (!Theme.motionEnabled) {
            spcReveal.stop()
            spcResults.opacity = 1
            root.spcResultsLift.y = 0
            return
        }
        spcResults.opacity = 0
        root.spcResultsLift.y = 4
        spcReveal.restart()
    }

    ParallelAnimation {
        id: tableReveal

        NumberAnimation {
            target: tableResults
            property: "opacity"
            from: 0
            to: 1
            duration: Theme.motionNormal
            easing.type: Theme.easingEnter
        }
        NumberAnimation {
            target: root.tableResultsLift
            property: "y"
            from: 4
            to: 0
            duration: Theme.motionNormal
            easing.type: Theme.easingEnter
        }
    }

    ParallelAnimation {
        id: spcReveal

        NumberAnimation {
            target: spcResults
            property: "opacity"
            from: 0
            to: 1
            duration: Theme.motionNormal
            easing.type: Theme.easingEnter
        }
        NumberAnimation {
            target: root.spcResultsLift
            property: "y"
            from: 4
            to: 0
            duration: Theme.motionNormal
            easing.type: Theme.easingEnter
        }
    }

    Connections {
        target: Theme
        function onMotionEnabledChanged() {
            if (!Theme.motionEnabled) {
                tableReveal.stop()
                spcReveal.stop()
                tableResults.opacity = 1
                root.tableResultsLift.y = 0
                spcResults.opacity = 1
                root.spcResultsLift.y = 0
            }
        }
    }

    component FilterLabel: Label {
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontCaption
        font.weight: Font.Medium
    }

    component ToolbarButton: FluentActionButton {
        compactButton: false
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 20
        anchors.rightMargin: 20
        anchors.topMargin: 16
        anchors.bottomMargin: 12
        spacing: 12

        FluentPageHeader {
            title: Language.text("生产数据查询")
            section: Language.text("生产")
            subtitle: Language.text("查询本地生产账本、班次统计与外部投递记录")
            iconName: "search"

            FluentStatusPill {
                visible: root.showQueryStats
                         && !(root.message !== "" && root.rows.length === 0)
                status: root.statusState
                text: root.statusText
            }

            Rectangle {
                Layout.preferredHeight: 36
                Layout.preferredWidth: viewToggle.implicitWidth + 8
                radius: Theme.radiusLarge
                color: Theme.surface
                border.width: 1
                border.color: Theme.border

                RowLayout {
                    id: viewToggle
                    anchors.centerIn: parent
                    spacing: 2

                    FluentButton {
                        compact: true
                        kind: root.viewMode === "table" ? "secondary" : "subtle"
                        selected: root.viewMode === "table"
                        iconName: "table"
                        label: Language.text("数据表格")
                        onClicked: root.viewMode = "table"
                    }
                    FluentButton {
                        compact: true
                        kind: root.viewMode === "spc" ? "secondary" : "subtle"
                        selected: root.viewMode === "spc"
                        iconName: "chart"
                        label: root.qualityTrendMode
                               ? Language.text("质量趋势 / Cp·Cpk")
                               : Language.text("趋势 / SPC")
                        available: root.spcAvailable
                        onClicked: root.viewMode = "spc"
                    }
                }
            }

            ToolbarButton {
                visible: root.dataset === "attachments"
                iconName: "clear"
                label: Language.text("清理过期")
                available: root.queryAvailable
                onClicked: root.pruneAttachmentArchive()
            }

            ToolbarButton {
                visible: root.dataset === "qualitySpecs"
                iconName: "plus"
                label: Language.text("新增质量规格")
                available: root.queryAvailable
                onClicked: root.openNewQualitySpec()
            }

            ToolbarButton {
                objectName: "dataQueryDeriveQualitySpecButton"
                visible: root.dataset === "qualitySpecs"
                iconName: "edit"
                label: root.pendingQualityDerivation !== null
                       ? Language.text("正在读取…")
                       : Language.text("派生新版本")
                available: root.queryAvailable && root.selectedRow !== null
                           && root.pendingQualityDerivation === null
                onClicked: root.deriveSelectedQualitySpec()
            }

            ToolbarButton {
                objectName: "dataQueryManageTemplatesButton"
                visible: root.dataset === "recordTemplates"
                iconName: "edit"
                label: Language.text("管理模板")
                available: root.queryAvailable
                onClicked: templateDialog.openDialog()
            }

            ToolbarButton {
                objectName: "dataQueryCreateOutputTargetButton"
                visible: root.dataset === "outputTargets"
                iconName: "plus"
                label: Language.text("新增输出目标")
                available: root.queryAvailable
                onClicked: outputTargetDialog.openForCreate()
            }

            ToolbarButton {
                objectName: "dataQueryExportButton"
                visible: root.columns.length > 0
                iconName: "export"
                label: root.dataExporting ? Language.text("正在导出")
                                          : Language.text("导出 CSV")
                available: root.queryAvailable && !root.dataExporting
                           && root.columns.length > 0
                onClicked: root.openDataExportDialog()
            }

            ToolbarButton {
                visible: root.journalHealthy && root.failedCount > 0
                iconName: "refresh"
                label: Language.text("重试同步")
                available: root.queryAvailable
                onClicked: root.retryFailedRecords()
            }

            ToolbarButton {
                iconName: "refresh"
                label: Language.text("刷新")
                available: root.queryAvailable && !root.loading
                onClicked: root.runQuery(false)
            }
        }

        // 查询条件：保持固定高度，结果区独立滚动。
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: filterColumn.implicitHeight + 20
            radius: Theme.cardRadius
            color: Theme.panel
            border.width: 1
            border.color: Theme.border

            ColumnLayout {
                id: filterColumn
                anchors.fill: parent
                anchors.margins: 10
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 5

                    FilterLabel { text: Language.text("时间范围") }
                    FilterLabel { text: Language.text("从") }
                    FluentTextField {
                        id: fromField
                        objectName: "dataQueryFromField"
                        compact: true
                        Layout.fillWidth: true
                        Layout.minimumWidth: 104
                        Layout.maximumWidth: 168
                        Layout.preferredWidth: 150
                        placeholderText: "yyyy-MM-dd HH:mm:ss"
                    }
                    FilterLabel { text: Language.text("到") }
                    FluentTextField {
                        id: toField
                        objectName: "dataQueryToField"
                        compact: true
                        Layout.fillWidth: true
                        Layout.minimumWidth: 104
                        Layout.maximumWidth: 168
                        Layout.preferredWidth: 150
                        placeholderText: "yyyy-MM-dd HH:mm:ss"
                    }
                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 20
                        Layout.alignment: Qt.AlignVCenter
                        color: Theme.border
                    }
                    FluentButton {
                        compact: true
                        label: Language.text("今天")
                        onClicked: root.applyDatePreset(1)
                    }
                    FluentButton {
                        compact: true
                        label: Language.text("近7天")
                        onClicked: root.applyDatePreset(7)
                    }
                    FluentButton {
                        compact: true
                        kind: "subtle"
                        label: Language.text("清空时间")
                        onClicked: { fromField.text = ""; toField.text = "" }
                    }
                    Item { Layout.fillWidth: true }
                    FluentButton {
                        compact: true
                        kind: "primary"
                        iconName: "search"
                        label: Language.text("查询")
                        available: root.queryAvailable && !root.loading
                        onClicked: root.runQuery(true)
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    FilterLabel { text: Language.text("排序") }
                    FluentComboBox {
                        Layout.preferredWidth: Language.english ? 176 : 150
                        model: root.sortOptions
                        Binding on currentIndex {
                            value: Math.max(0, root.sortOptions.indexOf(root.sortField))
                            restoreMode: Binding.RestoreBindingOrValue
                        }
                        onActivated: root.sortField = currentText
                    }
                    FluentComboBox {
                        Layout.preferredWidth: Language.english ? 128 : 92
                        model: [Language.text("降序"), Language.text("升序")]
                        Binding on currentIndex {
                            value: root.sortOrder === "asc" ? 1 : 0
                            restoreMode: Binding.RestoreBindingOrValue
                        }
                        onActivated: root.sortOrder = currentIndex === 1 ? "asc" : "desc"
                    }
                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 20
                        Layout.alignment: Qt.AlignVCenter
                        color: Theme.border
                    }
                    FilterLabel { text: Language.text("每页") }
                    FluentComboBox {
                        Layout.preferredWidth: 84
                        model: [20, 50, 100, 200]
                        Binding on currentIndex {
                            value: Math.max(0, [20, 50, 100, 200].indexOf(root.pageSize))
                            restoreMode: Binding.RestoreBindingOrValue
                        }
                        onActivated: root.setPageSize(Number(currentText))
                    }
                    Item { Layout.fillWidth: true }
                    FluentCheckBox {
                        objectName: "dataQueryShowSensitive"
                        visible: (root.dataset === "workpieces"
                                  || root.dataset === "workpieceHistory")
                                 && AuthManager.authenticated
                        text: Language.text("显示敏感字段")
                        ToolTip.text: Language.text("敏感字段默认显示为 ***；勾选后仅显示当前角色有权读取的字段原值")
                        ToolTip.delay: 450
                        checked: root.showSensitive
                        onToggled: {
                            root.showSensitive = checked
                            root.runQuery(true)
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 7

                    FilterLabel { text: Language.text("查询预设") }
                    FluentComboBox {
                        objectName: "dataQueryQueryPresetCombo"
                        compact: true
                        Layout.preferredWidth: Language.english ? 186 : 156
                        model: root.queryPresetLabels
                        currentIndex: root.queryPresetIndex
                        onActivated: {
                            root.selectQueryPreset(currentIndex)
                            if (currentIndex > 0)
                                root.applyQueryPreset()
                        }
                        ToolTip.text: Language.text("选择后立即应用；预设按数据集保存时间、排序、分页大小和当前筛选条件")
                        ToolTip.delay: 450
                    }
                    FluentButton {
                        objectName: "dataQueryApplyQueryPresetButton"
                        compact: true
                        iconName: "check"
                        label: Language.text("应用")
                        available: root.canApplyQueryPreset
                                   && root.queryAvailable && !root.loading
                        onClicked: root.applyQueryPreset()
                    }
                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 20
                        Layout.alignment: Qt.AlignVCenter
                        color: Theme.border
                    }
                    FluentTextField {
                        objectName: "dataQueryQueryPresetName"
                        compact: true
                        Layout.preferredWidth: 156
                        accessibleLabel: Language.text("预设名称")
                        placeholderText: Language.text("预设名称")
                        text: root.queryPresetName
                        onTextEdited: root.queryPresetName = text
                        onAccepted: root.saveQueryPreset()
                    }
                    FluentButton {
                        objectName: "dataQuerySaveQueryPresetButton"
                        compact: true
                        iconName: "save"
                        label: Language.text("保存")
                        available: String(root.queryPresetName || "").trim() !== ""
                        ToolTip.text: Language.text("同名预设会被更新")
                        ToolTip.delay: 450
                        onClicked: root.saveQueryPreset()
                    }
                    FluentButton {
                        objectName: "dataQueryDeleteQueryPresetButton"
                        compact: true
                        kind: "subtle"
                        iconName: "clear"
                        label: Language.text("删除")
                        available: root.canDeleteQueryPreset
                        onClicked: root.requestDeleteQueryPreset()
                    }
                    Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 40
                        visible: root.queryPresetFeedbackText !== ""
                        text: root.queryPresetFeedbackText
                        color: root.queryPresetFeedbackIsError
                               ? Theme.danger : Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        ToolTip.text: text
                        ToolTip.delay: 450
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: root.isQualityDataset
                    spacing: 7

                    FilterLabel { text: Language.text("质量筛选") }
                    FluentTextField {
                        objectName: "qualityFilterSpecId"
                        compact: true
                        Layout.preferredWidth: 132
                        Layout.maximumWidth: 154
                        placeholderText: Language.text("规格 ID")
                        text: root.qualitySpecId
                        onTextEdited: root.qualitySpecId = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentTextField {
                        objectName: "qualityFilterStation"
                        compact: true
                        Layout.preferredWidth: 108
                        Layout.maximumWidth: 132
                        placeholderText: Language.text("工位")
                        text: root.qualityStation
                        onTextEdited: root.qualityStation = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentTextField {
                        objectName: "qualityFilterProduct"
                        compact: true
                        Layout.preferredWidth: 108
                        Layout.maximumWidth: 132
                        placeholderText: Language.text("产品料号")
                        text: root.qualityProductCode
                        onTextEdited: root.qualityProductCode = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentTextField {
                        visible: root.dataset === "qualityTrend"
                                 || root.dataset === "qualityAlerts"
                        objectName: "qualityFilterMetric"
                        compact: true
                        Layout.preferredWidth: 108
                        Layout.maximumWidth: 132
                        placeholderText: Language.text("测量项 ID")
                        text: root.qualityMetricId
                        onTextEdited: root.qualityMetricId = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentComboBox {
                        visible: root.dataset === "qualityAlerts"
                        objectName: "qualityFilterSide"
                        compact: true
                        Layout.preferredWidth: 112
                        model: root.qualitySideLabels
                        Binding on currentIndex {
                            value: Math.max(0, root.qualitySideIndex)
                            restoreMode: Binding.RestoreBindingOrValue
                        }
                        onActivated: root.qualitySideIndex = currentIndex
                    }
                    FluentCheckBox {
                        visible: root.dataset === "qualityTrend"
                        text: Language.text("仅越界")
                        checked: root.qualityOutOfSpecOnly
                        onToggled: root.qualityOutOfSpecOnly = checked
                    }
                    Item { Layout.fillWidth: true }
                    FluentButton {
                        compact: true
                        kind: "subtle"
                        label: Language.text("清空筛选")
                        onClicked: root.clearQualityFilters()
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: root.advancedFilterVisible
                    spacing: 7

                    FilterLabel {
                        text: root.deliveryFilterAvailable
                              ? Language.text("投递筛选")
                              : Language.text("追溯筛选")
                    }
                    FluentTextField {
                        visible: root.recordFilterVisible
                        objectName: "dataQueryFilterRecordId"
                        compact: true
                        Layout.preferredWidth: 124
                        placeholderText: Language.text("记录 ID")
                        text: root.filterRecordId
                        onTextEdited: root.filterRecordId = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentTextField {
                        visible: root.identityFilterVisible
                        objectName: "dataQueryFilterSerial"
                        compact: true
                        Layout.preferredWidth: 122
                        placeholderText: Language.text("序列号")
                        text: root.filterSerialNumber
                        onTextEdited: root.filterSerialNumber = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentTextField {
                        visible: root.identityFilterVisible
                        objectName: "dataQueryFilterBatch"
                        compact: true
                        Layout.preferredWidth: 116
                        placeholderText: Language.text("批次号")
                        text: root.filterBatchNumber
                        onTextEdited: root.filterBatchNumber = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentTextField {
                        visible: root.traceFilterAvailable
                        objectName: "dataQueryFilterStation"
                        compact: true
                        Layout.preferredWidth: 102
                        placeholderText: Language.text("工位")
                        text: root.filterStationName
                        onTextEdited: root.filterStationName = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentTextField {
                        visible: root.productFilterVisible
                        objectName: "dataQueryFilterProduct"
                        compact: true
                        Layout.preferredWidth: 112
                        placeholderText: Language.text("产品料号")
                        text: root.filterProductCode
                        onTextEdited: root.filterProductCode = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentTextField {
                        visible: root.templateFilterVisible
                        objectName: "dataQueryFilterTemplate"
                        compact: true
                        Layout.preferredWidth: 124
                        placeholderText: Language.text("模板 ID")
                        text: root.filterTemplateId
                        onTextEdited: root.filterTemplateId = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentTextField {
                        visible: root.outputFilterVisible
                        objectName: "dataQueryFilterOutput"
                        compact: true
                        Layout.preferredWidth: 126
                        placeholderText: Language.text("输出目标 ID")
                        text: root.filterOutputId
                        onTextEdited: root.filterOutputId = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentTextField {
                        visible: root.deliveryIdFilterVisible
                        objectName: "dataQueryFilterDeliveryId"
                        compact: true
                        Layout.preferredWidth: 140
                        placeholderText: Language.text("投递 ID")
                        text: root.filterDeliveryId
                        onTextEdited: root.filterDeliveryId = text
                        onAccepted: root.runQuery(true)
                    }
                    FluentComboBox {
                        visible: root.deliveryFilterAvailable
                        objectName: "dataQueryFilterOutcome"
                        compact: true
                        Layout.preferredWidth: 128
                        model: root.filterOutcomeLabels
                        Binding on currentIndex {
                            value: Math.max(0, root.filterOutcomeIndex)
                            restoreMode: Binding.RestoreBindingOrValue
                        }
                        onActivated: root.filterOutcomeIndex = currentIndex
                    }
                    Item { Layout.fillWidth: true }
                    FluentButton {
                        compact: true
                        kind: "subtle"
                        label: Language.text("清空筛选")
                        onClicked: root.clearTraceDeliveryFilters()
                    }
                }

                RowLayout {
                    objectName: "dynamicFilterSection"
                    Layout.fillWidth: true
                    visible: root.dataset === "workpieces"
                    spacing: 7

                    FilterLabel { text: Language.text("字段筛选") }
                    Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 70
                        text: root.queryableFieldsSummary()
                        color: root.queryableFieldsMessage !== ""
                               ? Theme.warning : Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        ToolTip.text: root.queryableFieldsSummary()
                        ToolTip.delay: 450
                    }
                    FluentButton {
                        objectName: "dynamicFilterRefreshButton"
                        compact: true
                        kind: "subtle"
                        iconName: "refresh"
                        ToolTip.text: Language.text("重新读取已发布模板字段")
                        available: root.queryAvailable
                                   && !root.queryableFieldsLoading
                        onClicked: root.loadQueryableRecordFields(true)
                    }
                    FluentButton {
                        objectName: "dynamicFilterAddButton"
                        compact: true
                        iconName: "plus"
                        label: Language.text("添加字段条件")
                        available: root.queryAvailable
                        ToolTip.text: Language.text("字段清单来自已发布模板；基础筛选保持不变")
                        onClicked: root.addDynamicFilterCondition()
                    }
                    FluentButton {
                        visible: root.dynamicFilterRows.length > 0
                        compact: true
                        kind: "subtle"
                        label: Language.text("清空字段")
                        onClicked: root.clearDynamicFieldFilters()
                    }
                }

                Rectangle {
                    objectName: "dynamicFilterPanel"
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(
                        112, Math.max(38, dynamicFilterList.contentHeight + 10))
                    visible: root.dynamicFilterRows.length > 0
                    radius: Theme.controlRadius
                    color: Theme.surfaceMuted
                    border.width: 1
                    border.color: Theme.border
                    clip: true

                    ListView {
                        id: dynamicFilterList
                        anchors.fill: parent
                        anchors.margins: 4
                        clip: true
                        spacing: 5
                        model: root.dynamicFilterRows
                        ScrollBar.vertical: FluentScrollBar { }

                        delegate: Item {
                            id: dynamicFilterRow
                            required property int index
                            required property var modelData

                            readonly property var operatorValues:
                                root.dynamicFilterOperatorValues(modelData)
                            readonly property var valueSuggestions:
                                root.dynamicFilterValueSuggestions(modelData)
                            readonly property bool rangeOperator:
                                String(modelData.operator || "eq") === "between"

                            width: dynamicFilterList.width
                                   - (dynamicFilterList.contentHeight
                                      > dynamicFilterList.height ? 8 : 0)
                            height: 30

                            RowLayout {
                                anchors.fill: parent
                                spacing: 5

                                FluentComboBox {
                                    objectName: "dynamicFilterField"
                                           + String(dynamicFilterRow.modelData.id)
                                    compact: true
                                    editable: true
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 112
                                    Layout.preferredWidth: Language.english ? 190 : 158
                                    Layout.maximumWidth: 260
                                    model: root.queryableFieldNames
                                    Binding on currentIndex {
                                        value: root.queryableFieldNames.indexOf(
                                            String(dynamicFilterRow.modelData.field
                                                   || ""))
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    accessibleLabel: Language.text("字段")
                                    Binding on editText {
                                        value: String(
                                            dynamicFilterRow.modelData.field || "")
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onActivated: {
                                        root.setDynamicFilterField(
                                            dynamicFilterRow.index, currentText)
                                    }
                                    onTextEdited: function(text) {
                                        root.updateDynamicFilterFieldName(
                                            dynamicFilterRow.index, text)
                                    }
                                    ToolTip.text:
                                        root.dynamicFieldHint(
                                            dynamicFilterRow.modelData)
                                    ToolTip.delay: 450
                                }

                                FluentComboBox {
                                    compact: true
                                    Layout.preferredWidth:
                                        Language.english ? 112 : 82
                                    model: dynamicFilterRow.operatorValues.map(
                                        function(operator) {
                                            return root.dynamicFilterOperatorLabel(
                                                        operator)
                                        })
                                    Binding on currentIndex {
                                        value: Math.max(
                                            0, dynamicFilterRow.operatorValues.indexOf(
                                                String(dynamicFilterRow.modelData.operator
                                                       || "eq")))
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    accessibleLabel: Language.text("比较方式")
                                    onActivated: function(index) {
                                        root.setDynamicFilterOperator(
                                            dynamicFilterRow.index,
                                            dynamicFilterRow.operatorValues[index])
                                    }
                                }

                                RowLayout {
                                    visible: dynamicFilterRow.rangeOperator
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 128
                                    spacing: 4

                                    FluentTextField {
                                        compact: true
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 58
                                        text: dynamicFilterRow.modelData.minimum || ""
                                        accessibleLabel: Language.text("最小值")
                                        placeholderText: Language.text("最小")
                                        onTextEdited: {
                                            root.updateDynamicFilterInput(
                                                dynamicFilterRow.index,
                                                "minimum", text)
                                        }
                                        onAccepted: root.runQuery(true)
                                    }
                                    Label {
                                        text: "—"
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    FluentTextField {
                                        compact: true
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 58
                                        text: dynamicFilterRow.modelData.maximum || ""
                                        accessibleLabel: Language.text("最大值")
                                        placeholderText: Language.text("最大")
                                        onTextEdited: {
                                            root.updateDynamicFilterInput(
                                                dynamicFilterRow.index,
                                                "maximum", text)
                                        }
                                        onAccepted: root.runQuery(true)
                                    }
                                }

                                FluentComboBox {
                                    visible: !dynamicFilterRow.rangeOperator
                                             && dynamicFilterRow.valueSuggestions.length
                                                > 0
                                    compact: true
                                    editable: true
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 86
                                    Layout.preferredWidth: Language.english ? 160 : 126
                                    model: dynamicFilterRow.valueSuggestions
                                    Binding on currentIndex {
                                        value: dynamicFilterRow.valueSuggestions.indexOf(
                                            String(dynamicFilterRow.modelData.value
                                                   || ""))
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    accessibleLabel: Language.text("匹配值")
                                    Binding on editText {
                                        value: String(
                                            dynamicFilterRow.modelData.value || "")
                                        restoreMode: Binding.RestoreBindingOrValue
                                    }
                                    onActivated: {
                                        root.updateDynamicFilterInput(
                                            dynamicFilterRow.index, "value",
                                            currentText)
                                    }
                                    onTextEdited: {
                                        root.updateDynamicFilterInput(
                                            dynamicFilterRow.index, "value", text)
                                    }
                                    onAccepted: root.runQuery(true)
                                    ToolTip.text:
                                        root.dynamicFieldHint(
                                            dynamicFilterRow.modelData)
                                    ToolTip.delay: 450
                                }

                                FluentTextField {
                                    visible: !dynamicFilterRow.rangeOperator
                                             && dynamicFilterRow.valueSuggestions.length
                                                === 0
                                    compact: true
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 86
                                    Layout.preferredWidth: Language.english ? 160 : 126
                                    text: dynamicFilterRow.modelData.value || ""
                                    accessibleLabel: Language.text("匹配值")
                                    placeholderText:
                                        root.dynamicFilterInputHint(
                                            dynamicFilterRow.modelData)
                                    onTextEdited: {
                                        root.updateDynamicFilterInput(
                                            dynamicFilterRow.index, "value", text)
                                    }
                                    onAccepted: root.runQuery(true)
                                }

                                FluentButton {
                                    compact: true
                                    kind: "subtle"
                                    iconName: "clear"
                                    ToolTip.text: Language.text("移除字段条件")
                                    onClicked:
                                        root.removeDynamicFilterCondition(
                                            dynamicFilterRow.index)
                                }
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: root.contextFilterLabel !== "" || root.operationMessage !== ""
                    spacing: 8

                    Rectangle {
                        visible: root.contextFilterLabel !== ""
                        Layout.preferredHeight: 24
                        Layout.preferredWidth: contextFilterRow.implicitWidth + 18
                        radius: Theme.controlRadius
                        color: Theme.accentSoft
                        border.width: 1
                        border.color: Theme.accentLine

                        RowLayout {
                            id: contextFilterRow
                            anchors.centerIn: parent
                            spacing: 6

                            Label {
                                text: Language.text("筛选条件")
                                color: Theme.accentBright
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                            Label {
                                text: root.contextFilterLabel
                                color: Theme.textPrimary
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontMicro
                                elide: Text.ElideRight
                            }
                            FluentButton {
                                compact: true
                                kind: "subtle"
                                label: Language.text("清除")
                                onClicked: root.clearContextFilter()
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Label {
                        visible: root.operationMessage !== ""
                        text: root.operationMessage
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideRight
                    }
                }
            }
        }

        FluentStatStrip {
            visible: root.showQueryStats
            cellHeight: 64
            model: root.statStripModel
        }

        RowLayout {
            id: tableResults
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10
            visible: root.viewMode === "table"
            opacity: 1
            transform: [root.tableResultsLift]
            onVisibleChanged: {
                if (visible)
                    root.revealTableResults()
            }

            Rectangle {
                objectName: "dataQueryTablePanel"
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border
                clip: true

                RowLayout {
                    id: tablePanelHeader
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    height: 42
                    anchors.leftMargin: 10
                    anchors.rightMargin: 12
                    spacing: 8

                    FilterLabel {
                        text: Language.text("数据集")
                    }

                    FluentComboBox {
                        id: datasetGroupBox
                        objectName: "dataQueryDatasetGroupBox"
                        compact: true
                        Layout.preferredWidth: Language.english ? 136 : 116
                        model: root.datasetGroupLabels
                        Binding on currentIndex {
                            value: root.datasetGroupIndex
                            restoreMode: Binding.RestoreBindingOrValue
                        }
                        onActivated: {
                            var group = root.datasetGroups[currentIndex]
                            if (group && group.datasets.length > 0)
                                root.selectDataset(group.datasets[0])
                        }
                    }

                    FluentComboBox {
                        id: datasetBox
                        objectName: "dataQueryDatasetBox"
                        compact: true
                        Layout.preferredWidth: Language.english ? 176 : 136
                        model: root.activeDatasetLabels
                        Binding on currentIndex {
                            value: Math.max(0, root.activeDatasetKeys.indexOf(root.dataset))
                            restoreMode: Binding.RestoreBindingOrValue
                        }
                        onActivated: {
                            var key = root.activeDatasetKeys[currentIndex]
                            if (key !== undefined)
                                root.selectDataset(key)
                        }
                    }

                    Item { Layout.fillWidth: true }
                }

                // 表头保持固定，并随数据区横向滚动同步。
                Rectangle {
                    id: tableHeaderBand
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.topMargin: tablePanelHeader.height
                    height: 30
                    color: Theme.tableHeader
                    clip: true

                    Row {
                        x: -tableFlick.contentX
                        height: parent.height
                        Repeater {
                            model: root.columns
                            Rectangle {
                                id: headerCell
                                required property var modelData
                                width: root.columnWidth(headerCell.modelData)
                                height: tableHeaderBand.height
                                color: "transparent"
                                Label {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 8
                                    verticalAlignment: Text.AlignVCenter
                                    horizontalAlignment: root.columnIsNumeric(headerCell.modelData)
                                                         ? Text.AlignRight : Text.AlignLeft
                                    text: root.columnTitle(headerCell.modelData)
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontTable
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: Theme.border
                    }
                }

                Flickable {
                    id: tableFlick
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: tableHeaderBand.bottom
                    anchors.bottom: tableFooter.top
                    contentWidth: Math.max(width, root.tableContentWidth())
                    contentHeight: height
                    flickableDirection: Flickable.HorizontalFlick
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.horizontal: FluentScrollBar { }

                    ListView {
                        width: Math.max(tableFlick.width, root.tableContentWidth())
                        height: tableFlick.height
                        model: root.rows
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: FluentScrollBar { }

                        delegate: Item {
                            id: dataRow
                            required property var modelData
                            required property int index
                            width: ListView.view.width
                            height: 28
                            readonly property bool hovered: rowMouse.containsMouse
                            readonly property bool negative: root.rowIsNegative(modelData)

                            Rectangle {
                                anchors.fill: parent
                                color: dataRow.index === root.selectedRowIndex
                                       ? Theme.selection
                                       : dataRow.hovered ? Theme.hover
                                       : dataRow.negative ? Theme.dangerSoft
                                       : dataRow.index % 2 === 0
                                         ? Theme.tableRow : Theme.tableRowAlt
                            }

                            Row {
                                width: root.tableContentWidth()
                                height: parent.height

                                Repeater {
                                    model: root.columns
                                    Rectangle {
                                        id: dataCell
                                        required property var modelData
                                        width: root.columnWidth(dataCell.modelData)
                                        height: 28
                                        color: "transparent"
                                        Label {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 8
                                            verticalAlignment: Text.AlignVCenter
                                            horizontalAlignment: root.cellIsNumeric(
                                                                     dataRow.modelData,
                                                                     dataCell.modelData)
                                                                 ? Text.AlignRight
                                                                 : Text.AlignLeft
                                            text: root.cellText(dataRow.modelData,
                                                                dataCell.modelData)
                                            color: root.cellColor(dataRow.modelData,
                                                                  dataCell.modelData)
                                            font.family: root.cellIsNumeric(
                                                             dataRow.modelData,
                                                             dataCell.modelData)
                                                         ? Theme.fontFamilyMono
                                                         : Theme.fontFamily
                                            font.pixelSize: Theme.fontTable
                                            elide: Text.ElideRight
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                anchors.left: parent.left
                                width: 3
                                height: parent.height
                                color: Theme.accent
                                visible: dataRow.index === root.selectedRowIndex
                                z: 1
                            }

                            MouseArea {
                                id: rowMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.selectedRowIndex = dataRow.index
                                    if (root.dataset === "qualityTrend")
                                        root.qualityGroupIndex = dataRow.index
                                }
                                onDoubleClicked: {
                                    var path = String(dataRow.modelData.image_path
                                                      || dataRow.modelData.path || "")
                                    if (path !== "")
                                        root.imageRequested(path)
                                }
                            }
                        }
                    }
                }

                FluentEmptyState {
                    anchors.centerIn: parent
                    width: Math.min(Math.max(0, parent.width - 48), 380)
                    visible: root.rows.length === 0 && !root.loading
                    iconName: root.emptyStateIcon
                    title: root.emptyStateTitle
                    description: root.emptyStateDescription
                }

                FluentProgressRing {
                    anchors.centerIn: parent
                    visible: root.loading
                    width: 28
                    height: 28
                    indeterminate: true
                }

                Rectangle {
                    id: tableFooter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 40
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
                        anchors.leftMargin: 12
                        anchors.rightMargin: 10
                        spacing: 8

                        Item { Layout.fillWidth: true }
                        FluentButton {
                            compact: true
                            label: Language.text("上一页")
                            available: root.queryAvailable && root.currentPage > 1
                                       && root.serverPaged && !root.loading
                            onClicked: { root.currentPage -= 1; root.runQuery(false) }
                        }
                        FluentButton {
                            compact: true
                            label: Language.text("下一页")
                            available: root.queryAvailable && root.currentPage < root.totalPages
                                       && root.serverPaged && !root.loading
                            onClicked: { root.currentPage += 1; root.runQuery(false) }
                        }
                    }
                }
            }

            Rectangle {
                objectName: "dataQueryDetailPanel"
                Layout.preferredWidth: 296
                Layout.fillHeight: true
                visible: root.showInspectionDetail
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8

                    FluentPanelHeader {
                        title: Language.text("点位详情")
                        meta: root.selectedRow
                              ? Language.text("点位") + " "
                                + String(root.selectedRow.point_id || "—")
                                + " · #" + (root.selectedRow.point_index !== null
                                           && root.selectedRow.point_index !== undefined
                                           ? String(root.selectedRow.point_index) : "—")
                              : ""

                        FluentTag {
                            visible: root.selectedRow
                                     && String(root.selectedRow.verdict || "") !== ""
                            text: root.selectedRow ? String(root.selectedRow.verdict || "") : ""
                            tone: root.selectedRow && root.selectedRow.ok === true
                                  ? "success" : "danger"
                        }
                    }

                    FluentDetailSection {
                        Layout.fillWidth: true
                        title: Language.text("位置")
                        contentSpacing: 4

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12

                            Repeater {
                                model: ["X", "Y", "Z"]

                                ColumnLayout {
                                    id: coordinateCell
                                    required property string modelData

                                    Layout.fillWidth: true
                                    spacing: 1

                                    Label {
                                        text: coordinateCell.modelData
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontMicro
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        text: root.selectedRow
                                              ? root.valueText(root.selectedRow[String(
                                                                    coordinateCell.modelData).toLowerCase()
                                                                + "_mm"], 3)
                                              : "—"
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontBody
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: detailError.implicitHeight + 16
                        visible: root.selectedRow
                                 && String(root.selectedRow.error_message || "") !== ""
                        radius: Theme.controlRadius
                        color: Theme.dangerSoft
                        border.width: 1
                        border.color: Theme.danger

                        Label {
                            id: detailError
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 8
                            text: root.selectedRow
                                  ? String(root.selectedRow.error_message || "") : ""
                            color: Theme.danger
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            wrapMode: Text.WordWrap
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        FluentButton {
                            Layout.fillWidth: true
                            compact: true
                            iconName: "camera"
                            label: Language.text("查看图像")
                            available: root.selectedRow
                                       && String(root.selectedRow.image_path || "") !== ""
                            onClicked: root.imageRequested(
                                           String(root.selectedRow.image_path || ""))
                        }
                        FluentButton {
                            compact: true
                            kind: "subtle"
                            iconName: "folder"
                            label: Language.text("目录")
                            available: root.selectedRow
                                       && String(root.selectedRow.image_path || "") !== ""
                            onClicked: FileConfig.revealPath(
                                           String(root.selectedRow.image_path || ""))
                        }
                    }

                    FluentDetailSection {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        title: Language.text("检测项")
                        tagText: String(root.selectedItems.length)
                        showDivider: false
                        contentSpacing: 4

                        Flickable {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            contentHeight: itemList.height
                            boundsBehavior: Flickable.StopAtBounds
                            ScrollBar.vertical: FluentScrollBar { }

                            Column {
                                id: itemList
                                width: parent.width
                                spacing: 3

                                Repeater {
                                    model: root.selectedItems

                                    Rectangle {
                                        id: inspectionItem
                                        required property var modelData

                                        width: itemList.width
                                        height: 34
                                        radius: Theme.controlRadius
                                        color: inspectionItem.modelData.ok === true
                                               ? Theme.surface : Theme.dangerSoft

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 8
                                            anchors.rightMargin: 6
                                            spacing: 6

                                            Label {
                                                Layout.fillWidth: true
                                                text: String(inspectionItem.modelData.name || "")
                                                color: Theme.textSecondary
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontCaption
                                                elide: Text.ElideRight
                                            }
                                            Label {
                                                Layout.maximumWidth: 108
                                                horizontalAlignment: Text.AlignRight
                                                text: (inspectionItem.modelData.value !== null
                                                       && inspectionItem.modelData.value !== undefined
                                                       ? String(inspectionItem.modelData.value) : "")
                                                      + " " + String(inspectionItem.modelData.unit || "")
                                                color: inspectionItem.modelData.ok === true
                                                       ? Theme.textPrimary : Theme.danger
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontCaption
                                                elide: Text.ElideRight
                                            }
                                            FluentTag {
                                                text: inspectionItem.modelData.ok === true ? "OK" : "NG"
                                                tone: inspectionItem.modelData.ok === true
                                                      ? "success" : "danger"
                                            }
                                        }
                                    }
                                }

                                FluentEmptyState {
                                    width: itemList.width
                                    visible: root.selectedItems.length === 0
                                    iconName: "info"
                                    title: Language.text("该点位没有检测项明细")
                                    description: ""
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                objectName: "qualitySpecDetailPanel"
                Layout.preferredWidth: 306
                Layout.minimumWidth: 280
                Layout.fillHeight: true
                visible: root.showQualitySpecDetail
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8

                    FluentPanelHeader {
                        title: Language.text("规格测量项")
                        meta: String(root.selectedRow
                                     && root.selectedRow.metrics
                                     ? root.selectedRow.metrics.length : 0)
                    }

                    Label {
                        Layout.fillWidth: true
                        text: root.selectedRow
                              ? String(root.selectedRow.spec_id || "") + " v"
                                + String(root.selectedRow.version || "")
                                + " · " + String(root.selectedRow.name || "")
                              : ""
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontControl
                        font.weight: Font.DemiBold
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }

                    Label {
                        Layout.fillWidth: true
                        text: root.selectedRow
                              ? Language.text("产品") + " "
                                + String(root.selectedRow.product_code || "—")
                                + " · " + Language.text("配方") + " "
                                + String(root.selectedRow.recipe_id || "—")
                                + " v" + String(root.selectedRow.recipe_version || "—")
                              : ""
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WordWrap
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.border
                    }

                    ScrollView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: availableWidth
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        ScrollBar.vertical: FluentScrollBar { }

                        ColumnLayout {
                            width: Math.max(0, parent.availableWidth - 5)
                            spacing: 7

                            Repeater {
                                model: root.selectedRow
                                       && root.selectedRow.metrics
                                       ? root.selectedRow.metrics : []

                                Rectangle {
                                    id: metricCard
                                    required property var modelData

                                    Layout.fillWidth: true
                                    implicitHeight: metricColumn.implicitHeight + 16
                                    radius: Theme.controlRadius
                                    color: Theme.surface
                                    border.width: 1
                                    border.color: Theme.border

                                    ColumnLayout {
                                        id: metricColumn
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 8
                                        spacing: 4

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6
                                            Label {
                                                Layout.fillWidth: true
                                                text: String(metricCard.modelData.name
                                                             || metricCard.modelData.id
                                                             || "—")
                                                color: Theme.textPrimary
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontCaption
                                                font.weight: Font.DemiBold
                                                elide: Text.ElideRight
                                            }
                                            Label {
                                                text: String(metricCard.modelData.id || "")
                                                color: Theme.textMuted
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontMicro
                                                elide: Text.ElideRight
                                            }
                                        }
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6
                                            Label {
                                                Layout.fillWidth: true
                                                text: "LSL " + root.valueText(
                                                          metricCard.modelData.lowerSpecLimit, 4)
                                                color: Theme.danger
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontMicro
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                text: Language.text("目标") + " "
                                                      + root.valueText(
                                                          metricCard.modelData.target, 4)
                                                color: Theme.data
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontMicro
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                text: "USL " + root.valueText(
                                                          metricCard.modelData.upperSpecLimit, 4)
                                                color: Theme.danger
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontMicro
                                            }
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            visible: String(metricCard.modelData.unit || "") !== ""
                                            text: Language.text("单位") + " "
                                                  + String(metricCard.modelData.unit || "")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            ProductionActionPanel {
                objectName: "productionActionPanel"
                visible: root.showProductionDetail
                store: root.store
                dataset: root.dataset
                record: root.selectedRow

                onOpenDatasetRequested: function(targetDataset, options, label) {
                    root.openDatasetFiltered(targetDataset, options, label)
                }
                onImageRequested: function(path) {
                    root.imageRequested(path)
                }
                onRevealRequested: function(path) {
                    FileConfig.revealPath(path)
                }
                onEditOutputTargetRequested: function(record) {
                    outputTargetDialog.openForEdit(record)
                }
                onChanged: root.runQuery(false)
            }
        }

        Rectangle {
            id: spcResults
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.viewMode === "spc"
            radius: Theme.cardRadius
            color: Theme.panel
            border.width: 1
            border.color: Theme.border
            opacity: 1
            transform: [root.spcResultsLift]
            onVisibleChanged: {
                if (visible)
                    root.revealSpcResults()
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 10
                visible: root.queryAvailable

                FluentPanelHeader {
                    title: root.qualityTrendMode
                           ? Language.text("质量趋势 / Cp·Cpk")
                           : Language.text("趋势 / SPC")

                    FluentComboBox {
                        visible: root.qualityTrendMode
                        Layout.preferredWidth: 420
                        compact: true
                        model: root.qualityGroupLabels
                        Binding on currentIndex {
                            value: root.qualityGroupIndex
                            restoreMode: Binding.RestoreBindingOrValue
                        }
                        onActivated: root.qualityGroupIndex = currentIndex
                    }
                    FluentComboBox {
                        visible: !root.qualityTrendMode
                        Layout.preferredWidth: 220
                        compact: true
                        model: root.metricLabels
                        currentIndex: root.metricIndex()
                        onActivated: root.metricKey = root.metricKeys[currentIndex]
                    }
                    FluentButton {
                        compact: true
                        iconName: "refresh"
                        label: root.qualityTrendMode
                               ? Language.text("刷新质量趋势")
                               : Language.text("刷新趋势")
                        available: root.queryAvailable && !root.trendLoading
                                   && !root.loading
                        onClicked: root.runTrendQuery()
                    }
                    FluentProgressRing {
                        visible: root.trendLoading || (root.qualityTrendMode && root.loading)
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 22
                        indeterminate: true
                    }
                }

                FluentStatStrip {
                    cellHeight: 62
                    model: root.trendStatModel
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 14

                    RowLayout {
                        spacing: 6
                        Rectangle {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 3
                            radius: 1.5
                            color: Theme.warning
                        }
                        Label {
                            text: Language.text("中心线") + " "
                                  + root.valueText(root.trendStats.mean, 4)
                            color: Theme.warning
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                    }
                    RowLayout {
                        spacing: 6
                        Rectangle {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 3
                            radius: 1.5
                            color: Theme.data
                        }
                        Label {
                            text: Language.text("控制下限") + " "
                                  + root.valueText(root.trendStats.lower, 4)
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                    }
                    RowLayout {
                        spacing: 6
                        Rectangle {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 3
                            radius: 1.5
                            color: Theme.data
                        }
                        Label {
                            text: Language.text("控制上限") + " "
                                  + root.valueText(root.trendStats.upper, 4)
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                    }
                    RowLayout {
                        visible: root.qualityTrendMode
                        spacing: 6
                        Rectangle {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 3
                            radius: 1.5
                            color: Theme.danger
                        }
                        Label {
                            text: Language.text("规格下限") + " "
                                  + (isFinite(Number(root.trendStats.specLower))
                                     ? root.valueText(root.trendStats.specLower, 4)
                                     : Language.text("未配置"))
                            color: Theme.danger
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                    }
                    RowLayout {
                        visible: root.qualityTrendMode
                        spacing: 6
                        Rectangle {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 3
                            radius: 1.5
                            color: Theme.danger
                        }
                        Label {
                            text: Language.text("规格上限") + " "
                                  + (isFinite(Number(root.trendStats.specUpper))
                                     ? root.valueText(root.trendStats.specUpper, 4)
                                     : Language.text("未配置"))
                            color: Theme.danger
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                        }
                    }
                    Item { Layout.fillWidth: true }
                }

                Label {
                    Layout.fillWidth: true
                    text: root.qualityTrendMode
                          ? Language.text("规格限来自不可变质量规格版本；控制限按 ±3σ 独立计算。")
                          : Language.text("控制限按 ±3σ 计算，仅用于过程稳定性分析；规格上下限需由配方提供。")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }

                Label {
                    Layout.fillWidth: true
                    visible: root.qualityTrendMode
                             && Object.keys(root.selectedQualityGroup).length > 0
                    text: String(root.trendStats.capabilityMessage || "")
                          || root.qualityCapabilityLabel(
                              root.trendStats.capabilityStatus)
                    color: root.trendStats.capabilityStatus === "ok"
                           ? Theme.textSecondary : Theme.warning
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }

                Label {
                    Layout.fillWidth: true
                    visible: root.qualityTrendMode && !root.trendLoading
                             && root.qualityGroups.length === 0
                    text: Language.text("当前筛选没有可计算的测量分组；请先发布质量规格并采集检测数据。")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }

                ResultTrendChart {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    points: root.trendStats.points
                    lowerLimit: root.trendStats.lower
                    upperLimit: root.trendStats.upper
                    centerLine: root.trendStats.mean
                    specificationLower: root.qualityTrendMode
                                        ? root.trendStats.specLower : Number.NaN
                    specificationUpper: root.qualityTrendMode
                                        ? root.trendStats.specUpper : Number.NaN
                    specificationTarget: root.qualityTrendMode
                                         ? root.trendStats.target : Number.NaN
                }

                Label {
                    Layout.fillWidth: true
                    visible: root.trendMessage !== ""
                    text: root.trendMessage
                    color: Theme.danger
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.WordWrap
                }
            }

            FluentEmptyState {
                anchors.centerIn: parent
                width: Math.min(Math.max(0, parent.width - 48), 380)
                visible: !root.queryAvailable
                iconName: root.emptyStateIcon
                title: root.emptyStateTitle
                description: root.emptyStateDescription
            }
        }
    }

    QualitySpecDialog {
        id: qualitySpecDialog
        store: root.store
        onAboutToShow: root.cancelPendingQualityDerivation()
        onSpecRegistered: function(specId, version) {
            if (root.dataset === "qualitySpecs")
                root.runQuery(true)
            root.operationMessage = Language.text("已发布质量规格")
                    + " " + String(specId) + " v" + String(version)
        }
    }

    OutputTargetDialog {
        id: outputTargetDialog
        objectName: "outputTargetDialog"
        store: root.store
        adapterSuggestions: root.outputAdapterSuggestions
        onSaved: function() {
            root.runQuery(false)
            root.operationMessage = Language.text("输出目标已保存")
        }
    }

    ProductionTemplateDialog {
        id: templateDialog
        store: root.store
        onTemplatePublished: function(templateId, version, checksum) {
            root.invalidateQueryableRecordFields()
            if (root.dataset === "recordTemplates")
                root.runQuery(true)
            root.operationMessage = Language.text("已发布记录模板")
                    + " " + String(templateId) + " v" + String(version)
        }
    }

    Popup {
        id: dataExportDialog
        objectName: "dataQueryExportDialog"

        modal: true
        padding: 0
        width: Math.min(640, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
        height: Math.min(680, (Overlay.overlay ? Overlay.overlay.height : 800) - 48)
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

        FluentPopupTransition {
            id: dataExportTransition
            target: dataExportDialog
            riseDistance: 10
        }
        enter: dataExportTransition.enterTransition
        exit: dataExportTransition.exitTransition

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }
        FluentElevation {
            level: "overlay"
            target: dataExportDialog
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "export"
                    size: 34
                    iconSize: 17
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("导出数据 CSV")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("仅导出当前数据集与筛选条件")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideRight
                    }
                }
                FluentButton {
                    compact: true
                    kind: "subtle"
                    iconName: "close"
                    ToolTip.text: Language.text("关闭")
                    ToolTip.delay: 350
                    onClicked: dataExportDialog.close()
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Theme.lineSoft
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: root.datasetLabels[root.datasetKeys.indexOf(root.dataset)]
                          + " · " + String(root.totalRows) + " "
                          + Language.text("条记录")
                    color: Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    elide: Text.ElideRight
                }
                FluentButton {
                    compact: true
                    kind: "subtle"
                    label: Language.text("全选")
                    available: root.dataExportSelectedColumns.length
                               < root.columns.length
                    onClicked: root.selectAllDataExportColumns()
                }
                FluentButton {
                    compact: true
                    kind: "subtle"
                    label: Language.text("清空")
                    available: root.dataExportSelectedColumns.length > 0
                    onClicked: root.clearDataExportColumns()
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Label {
                    text: Language.text("列预设")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                }
                FluentComboBox {
                    objectName: "dataQueryExportPresetCombo"
                    compact: true
                    Layout.fillWidth: true
                    model: root.dataExportPresetLabels
                    currentIndex: root.dataExportPresetIndex
                    accessibleLabel: Language.text("导出列预设")
                    onActivated: function(index) {
                        root.dataExportPresetIndex = index
                        root.setDataExportPresetFeedback("", false)
                    }
                }
                FluentButton {
                    objectName: "dataQueryExportPresetApplyButton"
                    compact: true
                    kind: "subtle"
                    label: Language.text("载入")
                    available: root.dataExportPresetIndex >= 0
                               && root.dataExportPresetIndex
                                  < root.dataExportPresetChoices.length
                    onClicked: root.applyDataExportPreset()
                }
                FluentButton {
                    objectName: "dataQueryExportPresetDeleteButton"
                    compact: true
                    kind: "subtle"
                    iconName: "clear"
                    ToolTip.text: Language.text("删除当前导出列预设")
                    ToolTip.delay: 350
                    available: root.canDeleteDataExportPreset
                    onClicked: root.requestDeleteDataExportPreset()
                }
                FluentButton {
                    objectName: "dataQueryExportPresetExportButton"
                    compact: true
                    kind: "subtle"
                    iconName: "export"
                    ToolTip.text: Language.text("导出全部自定义导出列预设")
                    ToolTip.delay: 350
                    onClicked: root.requestExportDataExportPresets()
                }
                FluentButton {
                    objectName: "dataQueryExportPresetImportButton"
                    compact: true
                    kind: "subtle"
                    iconName: "folder"
                    ToolTip.text: Language.text("从 JSON 文件导入导出列预设")
                    ToolTip.delay: 350
                    onClicked: root.requestImportDataExportPresets()
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                FluentTextField {
                    objectName: "dataQueryExportPresetNameField"
                    compact: true
                    Layout.fillWidth: true
                    placeholderText: Language.text("预设名称，例如：壳体质量报表")
                    accessibleLabel: placeholderText
                    text: root.dataExportPresetName
                    onTextEdited: {
                        root.dataExportPresetName = text
                        root.setDataExportPresetFeedback("", false)
                    }
                }
                FluentButton {
                    objectName: "dataQueryExportPresetSaveButton"
                    compact: true
                    iconName: "save"
                    label: Language.text("保存当前列")
                    available: String(root.dataExportPresetName || "").trim() !== ""
                               && root.dataExportSelectedColumns.length > 0
                    onClicked: root.saveDataExportPreset()
                }
            }

            Label {
                Layout.fillWidth: true
                visible: root.dataExportPresetFeedbackText !== ""
                text: root.dataExportPresetFeedbackText
                color: root.dataExportPresetFeedbackIsError
                       ? Theme.danger : Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.controlRadius
                color: Theme.surface
                border.width: 1
                border.color: Theme.border

                ListView {
                    id: dataExportColumnList
                    objectName: "dataQueryExportColumnList"
                    anchors.fill: parent
                    anchors.margins: 6
                    clip: true
                    spacing: 2
                    model: root.columns
                    ScrollBar.vertical: FluentScrollBar { }

                    delegate: FluentCheckBox {
                        required property string modelData

                        width: dataExportColumnList.width - 7
                        height: 30
                        text: root.columnTitle(modelData)
                        checked: root.dataExportSelectedColumns.indexOf(modelData) >= 0
                        Accessible.name: root.columnTitle(modelData)
                        ToolTip.text: modelData
                        ToolTip.delay: 500
                        onClicked: root.setDataExportColumn(modelData, checked)
                    }
                }
            }

            Label {
                Layout.fillWidth: true
                visible: root.dataExportFeedbackText !== ""
                text: root.dataExportFeedbackText
                color: Theme.danger
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.WordWrap
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: Language.text("已选") + " "
                          + String(root.dataExportSelectedColumns.length)
                          + " / " + String(root.columns.length)
                    color: Theme.textMuted
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontCaption
                }
                FluentButton {
                    compact: true
                    label: Language.text("取消")
                    onClicked: dataExportDialog.close()
                }
                FluentButton {
                    objectName: "dataQueryExportConfirmButton"
                    compact: true
                    kind: "primary"
                    iconName: "save"
                    label: Language.text("选择保存位置")
                    available: root.dataExportSelectedColumns.length > 0
                    onClicked: root.requestDataExport()
                }
            }
        }
    }

    Popup {
        id: queryPresetDeletePopup
        objectName: "dataQueryQueryPresetDeletePopup"

        modal: true
        padding: 0
        width: Math.min(440, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
        height: Math.min(206, (Overlay.overlay ? Overlay.overlay.height : 800) - 48)
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

        FluentPopupTransition {
            id: queryPresetDeleteTransition
            target: queryPresetDeletePopup
            riseDistance: 10
        }
        enter: queryPresetDeleteTransition.enterTransition
        exit: queryPresetDeleteTransition.exitTransition

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }
        FluentElevation {
            level: "overlay"
            target: queryPresetDeletePopup
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "warning"
                    tone: "danger"
                    size: 34
                    iconSize: 17
                    Accessible.ignored: true
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("删除查询预设？")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("将删除查询预设：")
                              + root.queryPresetPendingDelete
                              + Language.text("。当前筛选条件不会改变。")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
                }
            }

            Item { Layout.fillHeight: true }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }
                FluentButton {
                    compact: true
                    label: Language.text("取消")
                    onClicked: queryPresetDeletePopup.close()
                }
                FluentButton {
                    objectName: "dataQueryConfirmDeleteQueryPresetButton"
                    compact: true
                    kind: "danger"
                    iconName: "clear"
                    label: Language.text("删除")
                    onClicked: root.confirmDeleteQueryPreset()
                }
            }
        }
    }

    Popup {
        id: dataExportPresetDeletePopup
        objectName: "dataQueryExportPresetDeletePopup"

        modal: true
        padding: 0
        width: Math.min(440, (Overlay.overlay ? Overlay.overlay.width : 1280) - 48)
        height: Math.min(210, (Overlay.overlay ? Overlay.overlay.height : 800) - 48)
        anchors.centerIn: Overlay.overlay
        closePolicy: Popup.CloseOnEscape
        focus: true

        FluentPopupTransition {
            id: dataExportPresetDeleteTransition
            target: dataExportPresetDeletePopup
            riseDistance: 10
        }
        enter: dataExportPresetDeleteTransition.enterTransition
        exit: dataExportPresetDeleteTransition.exitTransition

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }
        FluentElevation {
            level: "overlay"
            target: dataExportPresetDeletePopup
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                FluentIconBadge {
                    iconName: "warning"
                    tone: "danger"
                    size: 34
                    iconSize: 17
                    Accessible.ignored: true
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("删除导出列预设？")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: Language.text("将删除预设：")
                              + root.dataExportPresetPendingDelete
                              + "。当前已选列不会改变。"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
                }
            }

            Item { Layout.fillHeight: true }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }
                FluentButton {
                    compact: true
                    label: Language.text("取消")
                    onClicked: dataExportPresetDeletePopup.close()
                }
                FluentButton {
                    objectName: "dataQueryExportPresetConfirmDeleteButton"
                    compact: true
                    kind: "danger"
                    iconName: "clear"
                    label: Language.text("删除")
                    onClicked: root.confirmDeleteDataExportPreset()
                }
            }
        }
    }

    FileDialog {
        id: dataExportFileDialog
        objectName: "dataQueryExportFileDialog"
        title: Language.text("保存数据 CSV")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "csv"
        nameFilters: [Language.text("CSV 文件") + " (*.csv)"]
        onAccepted: root.confirmDataExport(selectedFile)
    }

    FileDialog {
        id: dataExportPresetExportDialog
        objectName: "dataQueryExportPresetExportFileDialog"
        title: Language.text("导出列预设")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [Language.text("导出列预设文件") + " (*.json)"]
        onAccepted: root.exportDataExportPresets(selectedFile)
    }

    FileDialog {
        id: dataExportPresetImportDialog
        objectName: "dataQueryExportPresetImportFileDialog"
        title: Language.text("导入列预设")
        fileMode: FileDialog.OpenFile
        nameFilters: [Language.text("导出列预设文件") + " (*.json)"]
        onAccepted: root.importDataExportPresets(selectedFile)
    }

    Component.onCompleted: root.loadQueryPresetStore()
}
