import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
import com.lcy.language
pragma ComponentBehavior: Bound

// 多视角采集作业面板：高信息密度的诊断侧栏，固定尺寸并让长内容在内部滚动。
Rectangle {
    id: root

    objectName: "captureJobPanel"

    property var coordinator: null
    property string selectedJobId: ""
    property bool reasonsExpanded: false
    property bool showCloseButton: false

    signal closeRequested()

    readonly property var jobsList: coordinator && coordinator.jobs
                                    ? coordinator.jobs : []
    readonly property int jobCount: jobsList.length
    readonly property int activeCount: {
        if (!coordinator)
            return 0
        if (coordinator.activeJobCount !== undefined
                && coordinator.activeJobCount !== null)
            return Number(coordinator.activeJobCount) || 0
        if (coordinator.activeJobs)
            return coordinator.activeJobs.length
        var count = 0
        for (var i = 0; i < jobsList.length; ++i) {
            if (!isTerminalJob(jobsList[i]))
                ++count
        }
        return count
    }
    readonly property int finishedCount: {
        var count = 0
        for (var i = 0; i < jobsList.length; ++i) {
            if (isTerminalJob(jobsList[i]))
                ++count
        }
        return count
    }
    readonly property bool hasJobs: jobCount > 0
    readonly property var latestJob: hasJobs ? jobsList[jobCount - 1] : null
    readonly property var orderedJobs: {
        var result = []
        for (var i = jobsList.length - 1; i >= 0; --i)
            result.push(jobsList[i])
        return result
    }
    readonly property var selectedJob: {
        if (!hasJobs)
            return null
        for (var i = 0; i < jobsList.length; ++i) {
            if (String(jobsList[i].jobId || "") === selectedJobId)
                return jobsList[i]
        }
        return latestJob
    }
    readonly property var selectedViews: selectedJob && selectedJob.views
                                           ? selectedJob.views : []
    readonly property var selectedCounts: selectedJob && selectedJob.counts
                                            ? selectedJob.counts : ({})
    readonly property int requiredResolved: selectedJob
                                              ? Number(selectedJob.requiredResolved || 0) : 0
    readonly property int requiredTotal: selectedJob
                                           ? Number(selectedJob.requiredTotal || 0) : 0
    readonly property int requiredPassed: selectedJob
                                            ? Number(selectedJob.requiredPassed || 0) : 0
    readonly property real requiredProgress: requiredTotal > 0
                                              ? Math.min(1, requiredResolved / requiredTotal) : 0
    readonly property int pendingViewCount: Number(selectedCounts.pending || 0)
                                              + Number(selectedCounts.dispatched || 0)
                                              + Number(selectedCounts.awaitingScript || 0)
    readonly property int failedViewCount: Number(selectedCounts.failed || 0)
                                              + Number(selectedCounts.timedOut || 0)
                                              + Number(selectedCounts.cancelled || 0)
                                              + Number(selectedCounts.skipped || 0)
    readonly property int totalViewCount: selectedViews.length > 0
                                         ? selectedViews.length
                                         : Number(selectedCounts.total || 0)
    readonly property var latestStatusKey: latestJob
                                            ? normalizedStatus(latestJob.status) : ""
    readonly property string latestStatusText: latestJob
                                                ? jobStatusText(latestJob.status) : ""
    readonly property string latestIdentity: latestJob
                                             ? displayWorkpiece(latestJob) + " / "
                                               + displayJobId(latestJob) : ""
    readonly property string selectedWorkpiece: selectedJob
                                                 ? displayWorkpiece(selectedJob) : ""
    readonly property string selectedJobKey: selectedJob
                                              ? displayJobId(selectedJob) : ""
    readonly property int selectedAttempt: selectedJob
                                            ? Number(selectedJob.attempt || 1) : 1
    readonly property string selectedMode: selectedJob
                                            ? modeText(selectedJob.mode) : ""
    readonly property string selectedFailurePolicy: selectedJob
                                                     ? failurePolicyText(selectedJob.failurePolicy) : ""
    readonly property bool selectedJobActive: selectedJob !== null
                                               && !isTerminalJob(selectedJob)
    readonly property bool canCancelSelected: selectedJobActive && coordinator
                                               && typeof coordinator.cancelJob === "function"
    readonly property bool canClearFinished: finishedCount > 0 && coordinator
                                             && typeof coordinator.clearFinished === "function"
    readonly property int selectorHeight: {
        if (!hasJobs)
            return 0
        return Math.min(88, Math.max(38, orderedJobs.length * 41 - 3))
    }
    readonly property int missingReasonCount: countReasonCategory(selectedJob, "missing")
    readonly property int lateReasonCount: countReasonCategory(selectedJob, "late")
    readonly property int duplicateReasonCount: countReasonCategory(selectedJob, "duplicate")
    readonly property int timeoutReasonCount: countReasonCategory(selectedJob, "timeout")
    readonly property int scriptReasonCount: countReasonCategory(selectedJob, "script")
    readonly property var issueMetrics: [
        { key: "missing", label: ui("缺图", "Missing"), value: missingReasonCount,
          tone: missingReasonCount > 0 ? Theme.danger : Theme.textMuted },
        { key: "late", label: ui("迟到", "Late"), value: lateReasonCount,
          tone: lateReasonCount > 0 ? Theme.warning : Theme.textMuted },
        { key: "duplicate", label: ui("重复", "Duplicate"), value: duplicateReasonCount,
          tone: duplicateReasonCount > 0 ? Theme.warning : Theme.textMuted },
        { key: "timeout", label: ui("超时", "Timeout"), value: timeoutReasonCount,
          tone: timeoutReasonCount > 0 ? Theme.warning : Theme.textMuted },
        { key: "script", label: ui("脚本失败", "Script fail"), value: scriptReasonCount,
          tone: scriptReasonCount > 0 ? Theme.danger : Theme.textMuted }
    ]
    readonly property var reasonEntries: buildReasonEntries(selectedJob)

    implicitWidth: 336
    implicitHeight: 456
    radius: Theme.cardRadius
    color: Theme.panel
    border.width: 1
    border.color: Theme.border
    clip: true

    Accessible.role: Accessible.Pane
    Accessible.name: ui("多视角采集作业", "Multi-view capture jobs")

    Component.onCompleted: root.syncSelection()

    onCoordinatorChanged: Qt.callLater(root.syncSelection)
    onJobsListChanged: root.syncSelection()
    onSelectedJobIdChanged: {
        root.reasonsExpanded = false
        Qt.callLater(root.resetDetailViewport)
    }
    onReasonsExpandedChanged: {
        if (root.reasonsExpanded) {
            Qt.callLater(function() {
                Qt.callLater(root.revealReasonDrawer)
            })
        }
    }

    function ui(zh, en) {
        return Language.english ? en : zh
    }

    function normalizedStatus(status) {
        return String(status || "").toLowerCase()
    }

    function isTerminalStatus(status) {
        switch (normalizedStatus(status)) {
        case "passed":
        case "failed":
        case "timedout":
        case "cancelled":
            return true
        default:
            return false
        }
    }

    function isTerminalJob(job) {
        return !job || job.terminal === true || job.finished === true
                || isTerminalStatus(job.status)
    }

    function jobStatusText(status) {
        switch (normalizedStatus(status)) {
        case "configured": return ui("已配置", "Configured")
        case "running": return ui("运行中", "Running")
        case "ready": return ui("待判定", "Ready")
        case "passed": return ui("通过", "Passed")
        case "failed": return ui("失败", "Failed")
        case "timedout": return ui("超时", "Timed out")
        case "cancelled": return ui("已取消", "Cancelled")
        default: return ui("未知", "Unknown")
        }
    }

    function jobStatusPill(status) {
        switch (normalizedStatus(status)) {
        case "running": return "run"
        case "ready": return "warning"
        case "passed": return "ok"
        case "failed":
        case "timedout": return "fault"
        default: return "idle"
        }
    }

    function jobStatusMark(status) {
        switch (normalizedStatus(status)) {
        case "running": return "run"
        case "ready": return "busy"
        case "passed": return "ok"
        case "failed":
        case "timedout": return "fault"
        case "cancelled": return "stop"
        default: return "idle"
        }
    }

    function jobStatusTone(status) {
        switch (normalizedStatus(status)) {
        case "running": return "accent"
        case "ready": return "warning"
        case "passed": return "success"
        case "failed":
        case "timedout": return "danger"
        default: return "neutral"
        }
    }

    function viewStatusText(status) {
        switch (normalizedStatus(status)) {
        case "pending": return ui("等待", "Pending")
        case "dispatched": return ui("采集中", "Capturing")
        case "awaitingscript": return ui("等待脚本", "Awaiting script")
        case "passed": return ui("通过", "Passed")
        case "failed": return ui("失败", "Failed")
        case "timedout": return ui("超时", "Timed out")
        case "cancelled": return ui("已取消", "Cancelled")
        case "skipped": return ui("已跳过", "Skipped")
        default: return ui("等待", "Pending")
        }
    }

    function viewStatusMark(status) {
        switch (normalizedStatus(status)) {
        case "dispatched":
        case "awaitingscript": return "busy"
        case "passed": return "ok"
        case "failed":
        case "timedout": return "fault"
        case "cancelled":
        case "skipped": return "stop"
        default: return "idle"
        }
    }

    function viewStatusColor(status) {
        switch (normalizedStatus(status)) {
        case "dispatched":
        case "awaitingscript": return Theme.warning
        case "passed": return Theme.success
        case "failed":
        case "timedout": return Theme.danger
        case "pending":
        case "cancelled":
        case "skipped": return Theme.textMuted
        default: return Theme.textSecondary
        }
    }

    function modeText(mode) {
        return normalizedStatus(mode) === "serial"
                ? ui("串行", "Serial") : ui("并行", "Parallel")
    }

    function failurePolicyText(policy) {
        return normalizedStatus(policy) === "stop"
                ? ui("失败即停", "Stop on failure")
                : ui("失败继续", "Continue on failure")
    }

    function displayWorkpiece(job) {
        if (!job)
            return ui("未关联工件", "No workpiece")
        var value = String(job.workpieceId || "").trim()
        return value !== "" ? value : ui("未命名工件", "Unnamed workpiece")
    }

    function displayJobId(job) {
        if (!job)
            return "—"
        var value = String(job.jobId || "").trim()
        return value !== "" ? value : "—"
    }

    function jobRowTitle(job) {
        if (!job)
            return ""
        return displayWorkpiece(job)
    }

    function jobRowSubtitle(job) {
        if (!job)
            return ""
        return displayJobId(job) + " · " + modeText(job.mode)
                + " · " + ui("尝试 ", "attempt ") + String(Number(job.attempt || 1))
    }

    function mapHasValue(value) {
        if (!value || typeof value !== "object")
            return false
        for (var key in value)
            return true
        return false
    }

    function captureEvidenceCount(view) {
        if (!view)
            return 0
        if (mapHasValue(view.capture))
            return 1
        if (Number(view.captureCompletedAtMs || 0) > 0
                || String(view.imagePath || "") !== "")
            return 1
        return 0
    }

    function scriptEvidenceCount(view) {
        if (!view)
            return 0
        if (mapHasValue(view.script))
            return 1
        return Number(view.scriptCompletedAtMs || 0) > 0 ? 1 : 0
    }

    function viewLateEvidenceCount(view) {
        if (!view)
            return 0
        var count = view.lateEvidence && view.lateEvidence.length !== undefined
                ? Number(view.lateEvidence.length) : 0
        if (count === 0) {
            var reasons = view.reasons || []
            for (var i = 0; i < reasons.length; ++i) {
                if (String(reasons[i].code || "").toUpperCase().indexOf("LATE") >= 0)
                    ++count
            }
        }
        if (count === 0 && view.late === true)
            count = 1
        return count
    }

    function viewDuplicateEvidenceCount(view) {
        if (!view)
            return 0
        var count = Number(view.ignoredDuplicateCount || 0)
        var reasons = view.reasons || []
        for (var i = 0; i < reasons.length; ++i) {
            if (String(reasons[i].code || "").toUpperCase().indexOf("DUPLICATE") >= 0)
                ++count
        }
        return count
    }

    function viewPrimaryReason(view) {
        if (!view)
            return ""
        var value = String(view.primaryReasonText || "").trim()
        if (value !== "")
            return value
        if (view.primaryReason)
            value = String(view.primaryReason.message || view.primaryReason.code || "").trim()
        if (value === "")
            value = String(view.error || "").trim()
        return value
    }

    function viewIdentity(view) {
        if (!view)
            return ""
        var parts = [String(view.camera || "").trim(),
                     String(view.triggerId || "").trim()]
        return parts.filter(function(part) { return part !== "" }).join(" · ")
    }

    function viewScriptLabel(view) {
        if (!view || view.scriptRequired !== true)
            return ui("无脚本", "No script")
        var name = String(view.scriptName || "").trim()
        if (name !== "")
            return name
        var index = Number(view.scriptIndex)
        return index >= 0 ? "#" + String(index + 1) : ui("窗口脚本", "Window script")
    }

    function viewAccessibleText(view) {
        if (!view)
            return ""
        return String(view.viewId || view.view || "") + " "
                + viewStatusText(view.status) + " "
                + ui("图 ", "capture ") + String(captureEvidenceCount(view)) + " "
                + ui("脚本 ", "script ") + String(scriptEvidenceCount(view)) + " "
                + ui("迟到 ", "late ") + String(viewLateEvidenceCount(view)) + " "
                + ui("重复 ", "duplicate ") + String(viewDuplicateEvidenceCount(view))
    }

    function normalizedReasonView(reason) {
        return String(reason && (reason.viewId || reason.view) || "")
    }

    function normalizedReasonCode(reason) {
        return String(reason && reason.code || "").toUpperCase()
    }

    function normalizedReasonKind(reason) {
        return String(reason && reason.kind || "").toLowerCase()
    }

    function reasonMatchesCategory(reason, category) {
        var code = normalizedReasonCode(reason)
        var kind = normalizedReasonKind(reason)
        switch (category) {
        case "missing":
            return kind === "missing" || code.indexOf("MISSING") >= 0
        case "late":
            return kind === "late" || code.indexOf("LATE") >= 0
        case "duplicate":
            return kind === "duplicate" || code.indexOf("DUPLICATE") >= 0
        case "timeout":
            return kind === "timeout" || code.indexOf("TIMEOUT") >= 0
        case "script":
            return kind === "script" || code.indexOf("SCRIPT_") === 0
        default:
            return false
        }
    }

    function countReasonCategory(job, category) {
        if (!job)
            return 0
        var reasons = job.reasons || []
        var count = 0
        for (var i = 0; i < reasons.length; ++i) {
            if (reasonMatchesCategory(reasons[i], category))
                ++count
        }
        if (category === "late") {
            var views = job.views || []
            var evidenceCount = 0
            for (var j = 0; j < views.length; ++j)
                evidenceCount += viewLateEvidenceCount(views[j])
            count = Math.max(count, evidenceCount)
        } else if (category === "duplicate") {
            var duplicateViews = job.views || []
            for (var k = 0; k < duplicateViews.length; ++k)
                count += Number(duplicateViews[k].ignoredDuplicateCount || 0)
        }
        return count
    }

    function reasonCategory(reason) {
        var code = normalizedReasonCode(reason)
        var kind = normalizedReasonKind(reason)
        if (kind === "script" || code.indexOf("SCRIPT_") === 0)
            return "script"
        if (kind === "late" || code.indexOf("LATE") >= 0)
            return "late"
        if (kind === "duplicate" || code.indexOf("DUPLICATE") >= 0)
            return "duplicate"
        if (kind === "missing" || code.indexOf("MISSING") >= 0)
            return "missing"
        if (kind === "timeout" || code.indexOf("TIMEOUT") >= 0)
            return "timeout"
        if (kind === "cancelled" || code.indexOf("CANCEL") >= 0)
            return "cancelled"
        if (kind === "policy")
            return "policy"
        if (kind === "capture")
            return "capture"
        if (code.indexOf("MISMATCH") >= 0)
            return "mismatch"
        if (kind === "job")
            return "job"
        return "other"
    }

    function reasonCategoryText(reason) {
        switch (reasonCategory(reason)) {
        case "missing": return ui("缺图", "Missing")
        case "late": return ui("迟到", "Late")
        case "duplicate": return ui("重复", "Duplicate")
        case "timeout": return ui("超时", "Timeout")
        case "script": return ui("脚本", "Script")
        case "cancelled": return ui("取消", "Cancelled")
        case "policy": return ui("策略", "Policy")
        case "capture": return ui("采集", "Capture")
        case "mismatch": return ui("关联", "Mismatch")
        case "job": return ui("作业", "Job")
        default: return ui("异常", "Issue")
        }
    }

    function reasonTone(reason) {
        switch (reasonCategory(reason)) {
        case "missing":
        case "script":
        case "mismatch":
        case "capture": return "danger"
        case "late":
        case "duplicate":
        case "timeout":
        case "policy": return "warning"
        default: return "neutral"
        }
    }

    function buildReasonEntries(job) {
        var result = []
        if (!job)
            return result
        var reasons = job.reasons || []
        for (var i = 0; i < reasons.length; ++i) {
            var raw = reasons[i] || ({})
            result.push({
                code: String(raw.code || raw.kind || "REASON"),
                kind: String(raw.kind || ""),
                message: String(raw.message || raw.detail || raw.code || ""),
                blocking: raw.blocking === true,
                viewId: normalizedReasonView(raw),
                camera: String(raw.camera || "")
            })
        }
        var detail = String(job.detail || "").trim()
        if (detail !== "" && result.length === 0) {
            result.push({
                code: "JOB_DETAIL",
                kind: "job",
                message: detail,
                blocking: true,
                viewId: "",
                camera: ""
            })
        }
        return result
    }

    function syncSelection() {
        if (jobsList.length === 0) {
            if (selectedJobId !== "")
                selectedJobId = ""
            reasonsExpanded = false
            return
        }
        for (var i = 0; i < jobsList.length; ++i) {
            if (String(jobsList[i].jobId || "") === selectedJobId)
                return
        }
        selectedJobId = String(jobsList[jobsList.length - 1].jobId || "")
    }

    function selectJob(jobId) {
        var normalized = String(jobId || "")
        if (normalized === "" || normalized === selectedJobId)
            return
        selectedJobId = normalized
    }

    function toggleReasons() {
        if (reasonEntries.length > 0)
            root.reasonsExpanded = !root.reasonsExpanded
    }

    function cancelSelectedJob() {
        if (!canCancelSelected)
            return null
        return coordinator.cancelJob(String(selectedJob.jobId || ""), "")
    }

    function clearFinishedJobs() {
        if (!canClearFinished)
            return 0
        return coordinator.clearFinished()
    }

    function resetDetailViewport() {
        if (!detailScroll)
            return
        var viewport = detailScroll.contentItem
        if (viewport)
            viewport.contentY = 0
    }

    function revealReasonDrawer() {
        if (!detailScroll || !root.reasonsExpanded
                || root.reasonEntries.length === 0)
            return
        var viewport = detailScroll.contentItem as Flickable
        if (!viewport || !reasonDrawer)
            return
        var drawerY = reasonDrawer.mapToItem(viewport, 0, 0).y
        var maxY = Math.max(0, viewport.contentHeight - viewport.height)
        viewport.contentY = Math.max(0, Math.min(maxY, drawerY - 4))
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        anchors.topMargin: 10
        anchors.bottomMargin: 10
        spacing: 8

        FluentPanelHeader {
            id: panelHeader

            objectName: "captureJobHeader"
            Layout.fillWidth: true
            title: root.ui("多视角采集", "Multi-view capture")
            meta: root.ui("活动 ", "Active ") + String(root.activeCount)
                  + root.ui(" · 作业 ", " · Jobs ") + String(root.jobCount)

            FluentButton {
                objectName: "captureCloseButton"
                visible: root.showCloseButton
                compact: true
                kind: "subtle"
                iconName: "close"
                label: root.ui("关闭", "Close")
                onClicked: root.closeRequested()
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: !root.hasJobs

            ColumnLayout {
                anchors.centerIn: parent
                width: Math.min(parent.width - 16, 230)
                spacing: 8

                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: 36
                    Layout.preferredHeight: 36
                    radius: Theme.controlRadius
                    color: Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.lineSoft

                    FluentIcon {
                        anchors.centerIn: parent
                        width: 17
                        height: 17
                        name: "camera"
                        color: Theme.textMuted
                    }
                }

                Label {
                    objectName: "captureJobEmptyTitle"
                    Layout.fillWidth: true
                    text: root.ui("暂无采集作业", "No capture jobs")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontControl
                    font.weight: Font.DemiBold
                    horizontalAlignment: Text.AlignHCenter
                }

                Label {
                    Layout.fillWidth: true
                    text: root.ui("等待工件触发多视角采集，或由状态机提交任务。",
                                  "Waiting for a workpiece to trigger acquisition or for a flow to submit a job.")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    lineHeight: 15
                    lineHeightMode: Text.FixedHeight
                }
            }
        }

        Rectangle {
            objectName: "captureLatestSummary"
            Layout.fillWidth: true
            Layout.preferredHeight: 46
            visible: root.hasJobs
            radius: Theme.controlRadius
            color: Theme.surfaceAlt
            border.width: 1
            border.color: Theme.lineSoft

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 8

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 1

                    Label {
                        text: root.ui("最近作业", "Latest job")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.8
                    }

                    Label {
                        objectName: "captureLatestIdentity"
                        Layout.fillWidth: true
                        text: root.latestIdentity
                        color: Theme.textPrimary
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                        elide: Text.ElideMiddle
                    }
                }

                FluentStatusPill {
                    objectName: "captureLatestStatus"
                    Layout.alignment: Qt.AlignVCenter
                    status: root.jobStatusPill(root.latestJob ? root.latestJob.status : "")
                    text: root.latestStatusText
                }
            }
        }

        ScrollView {
            id: jobSelector

            objectName: "captureJobSelector"
            Layout.fillWidth: true
            Layout.preferredHeight: root.selectorHeight
            visible: root.hasJobs
            clip: true
            contentWidth: availableWidth
            rightPadding: 8
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical: FluentScrollBar {
                objectName: "captureJobSelectorScrollBar"
            }

            ColumnLayout {
                width: Math.max(0, jobSelector.availableWidth)
                spacing: 3

                Repeater {
                    model: root.orderedJobs

                    FluentListItem {
                        id: jobRow

                        required property var modelData

                        readonly property string jobId: String(modelData.jobId || "")

                        objectName: "captureJobRow_" + jobRow.jobId
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        compact: true
                        title: root.jobRowTitle(modelData)
                        subtitle: root.jobRowSubtitle(modelData)
                        tagText: root.jobStatusText(modelData.status)
                        tagTone: root.jobStatusTone(modelData.status)
                        markStatus: root.jobStatusMark(modelData.status)
                        selected: jobRow.jobId === root.selectedJobId
                        layer.enabled: root.normalizedStatus(modelData.status) === "failed"
                                       || root.normalizedStatus(modelData.status) === "timedout"
                        tooltipText: root.jobRowTitle(modelData) + " · "
                                     + root.jobStatusText(modelData.status)
                        onActivated: root.selectJob(jobRow.jobId)
                    }
                }
            }
        }

        ScrollView {
            id: detailScroll

            objectName: "captureJobDetailScroll"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            visible: root.hasJobs && root.selectedJob !== null
            clip: true
            contentWidth: availableWidth
            rightPadding: 8
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical: FluentScrollBar {
                objectName: "captureJobDetailScrollBar"
            }

            ColumnLayout {
                width: Math.max(0, detailScroll.availableWidth)
                spacing: 7

                Rectangle {
                    objectName: "captureJobIdentity"
                    Layout.fillWidth: true
                    implicitHeight: identityColumn.implicitHeight + 14
                    radius: Theme.controlRadius
                    color: Theme.surface
                    border.width: 1
                    border.color: Theme.lineSoft

                    ColumnLayout {
                        id: identityColumn

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        anchors.topMargin: 7
                        spacing: 5

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 1

                                Label {
                                    objectName: "captureSelectedWorkpiece"
                                    Layout.fillWidth: true
                                    text: root.selectedWorkpiece
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontControl
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideMiddle
                                }

                                Label {
                                    objectName: "captureSelectedJob"
                                    Layout.fillWidth: true
                                    text: root.ui("作业 ", "Job ") + root.selectedJobKey
                                          + root.ui(" · 尝试 ", " · attempt ")
                                          + String(root.selectedAttempt)
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontCaption
                                    elide: Text.ElideMiddle
                                }
                            }

                            FluentStatusPill {
                                objectName: "captureSelectedStatus"
                                Layout.alignment: Qt.AlignVCenter
                                layer.enabled: true
                                status: root.jobStatusPill(
                                            root.selectedJob ? root.selectedJob.status : "")
                                text: root.selectedJob
                                      ? root.jobStatusText(root.selectedJob.status) : ""
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            FluentTag {
                                objectName: "captureSelectedMode"
                                mono: true
                                text: root.selectedMode
                                tone: root.normalizedStatus(
                                          root.selectedJob ? root.selectedJob.mode : "")
                                      === "serial" ? "neutral" : "accent"
                            }
                            FluentTag {
                                mono: true
                                text: root.selectedFailurePolicy
                                tone: "neutral"
                            }
                            Item { Layout.fillWidth: true }
                            Label {
                                objectName: "captureRequiredProgressLabel"
                                text: root.ui("必需视角 ", "Required ") + String(
                                          root.requiredResolved) + "/" + String(
                                          root.requiredTotal)
                                color: root.requiredTotal > 0
                                       && root.requiredResolved >= root.requiredTotal
                                       ? Theme.success : Theme.textSecondary
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 4
                            radius: 1
                            color: Theme.surfaceMuted

                            Rectangle {
                                width: Math.max(0, Math.round(parent.width
                                                             * root.requiredProgress))
                                height: parent.height
                                radius: parent.radius
                                color: root.requiredResolved >= root.requiredTotal
                                       && root.requiredTotal > 0
                                       ? (root.requiredPassed >= root.requiredTotal
                                          ? Theme.success : Theme.danger)
                                       : Theme.accent

                                Behavior on width {
                                    NumberAnimation {
                                        duration: Theme.motionNormal
                                        easing.type: Theme.easingEnter
                                    }
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                objectName: "captureViewCountSummary"
                                Layout.fillWidth: true
                                text: root.ui("视图 ", "Views ") + String(root.totalViewCount)
                                      + root.ui(" · 通过 ", " · Passed ")
                                      + String(Number(root.selectedCounts.passed || 0))
                                      + root.ui(" · 等待 ", " · Waiting ")
                                      + String(root.pendingViewCount)
                                      + root.ui(" · 异常 ", " · Failed ")
                                      + String(root.failedViewCount)
                                color: Theme.textMuted
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }
                    }
                }

                Rectangle {
                    objectName: "captureIssueMetrics"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 42
                    radius: Theme.controlRadius
                    color: Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.lineSoft

                    RowLayout {
                        anchors.fill: parent
                        spacing: 0

                        Repeater {
                            model: root.issueMetrics

                            IssueMetric {
                                required property var modelData
                                required property int index

                                metricKey: modelData.key
                                label: modelData.label
                                value: modelData.value
                                tone: modelData.tone
                                showDivider: index < root.issueMetrics.length - 1
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Label {
                        text: root.ui("原因明细", "Reason details")
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.4
                    }

                    Label {
                        objectName: "captureReasonCount"
                        text: String(root.reasonEntries.length)
                        color: root.reasonEntries.length > 0
                               ? Theme.warning : Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                    }

                    Item { Layout.fillWidth: true }

                    FluentButton {
                        objectName: "captureReasonsToggle"
                        compact: true
                        kind: "subtle"
                        visible: root.reasonEntries.length > 0
                        label: root.reasonsExpanded
                               ? root.ui("收起", "Collapse")
                               : root.ui("展开", "Expand")
                        iconName: root.reasonsExpanded ? "chevronUp" : "chevronDown"
                        onClicked: root.toggleReasons()
                    }

                    Label {
                        visible: root.reasonEntries.length === 0
                        text: root.ui("无", "None")
                        color: Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontCaption
                    }
                }

                Rectangle {
                    id: reasonDrawer

                    objectName: "captureReasonDrawer"
                    Layout.fillWidth: true
                    Layout.preferredHeight: visible ? 112 : 0
                    visible: root.reasonsExpanded && root.reasonEntries.length > 0
                    radius: Theme.controlRadius
                    color: Theme.surfaceSunken
                    border.width: 1
                    border.color: Theme.border
                    clip: true

                    ScrollView {
                        id: reasonScroll

                        objectName: "captureReasonScroll"
                        anchors.fill: parent
                        anchors.margins: 1
                        clip: true
                        contentWidth: availableWidth
                        rightPadding: 8
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        ScrollBar.vertical: FluentScrollBar {
                            objectName: "captureReasonScrollBar"
                        }

                        ColumnLayout {
                            width: Math.max(0, reasonScroll.availableWidth)
                            spacing: 5

                            Repeater {
                                model: root.reasonEntries

                                Rectangle {
                                    id: reasonRow

                                    required property var modelData
                                    required property int index

                                    objectName: "captureReasonRow_" + String(index)
                                    Layout.fillWidth: true
                                    implicitHeight: reasonLayout.implicitHeight + 12
                                    radius: Theme.radiusSmall
                                    color: reasonRow.modelData.blocking
                                           ? Theme.dangerSoft : Theme.surfaceAlt
                                    border.width: 1
                                    border.color: reasonRow.modelData.blocking
                                                  ? Qt.rgba(Theme.danger.r, Theme.danger.g,
                                                            Theme.danger.b, 0.42)
                                                  : Theme.lineSoft

                                    ColumnLayout {
                                        id: reasonLayout

                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.leftMargin: 6
                                        anchors.rightMargin: 6
                                        anchors.topMargin: 6
                                        spacing: 3

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 5

                                            FluentTag {
                                                mono: true
                                                text: root.reasonCategoryText(reasonRow.modelData)
                                                tone: root.reasonTone(reasonRow.modelData)
                                            }

                                            Label {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                text: {
                                                    var reason = reasonRow.modelData
                                                    var parts = []
                                                    if (reason.viewId !== "")
                                                        parts.push(reason.viewId)
                                                    if (reason.camera !== "")
                                                        parts.push(reason.camera)
                                                    return parts.join(" / ")
                                                }
                                                color: Theme.textSecondary
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: 10
                                                elide: Text.ElideMiddle
                                            }

                                            Label {
                                                Layout.maximumWidth: 100
                                                text: reasonRow.modelData.code
                                                color: Theme.textMuted
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: 9
                                                elide: Text.ElideMiddle
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: reasonRow.modelData.message
                                            textFormat: Text.PlainText
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                            lineHeight: 15
                                            lineHeightMode: Text.FixedHeight
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Label {
                        text: root.ui("视角与证据", "Views and evidence")
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.4
                    }
                    Label {
                        objectName: "captureViewCount"
                        text: String(root.selectedViews.length)
                        color: Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontCaption
                    }
                    Item { Layout.fillWidth: true }
                }

                Repeater {
                    model: root.selectedViews

                    JobViewRow {
                        required property var modelData

                        viewData: modelData
                    }
                }

                Label {
                    Layout.fillWidth: true
                    visible: root.selectedViews.length === 0
                    text: root.ui("没有视角记录", "No view records")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    horizontalAlignment: Text.AlignHCenter
                }

                Item { Layout.preferredHeight: 1 }
            }
        }

        RowLayout {
            objectName: "captureJobActions"
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            visible: root.hasJobs
            spacing: 6

            FluentButton {
                objectName: "captureCancelJobButton"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredWidth: 1
                Layout.preferredHeight: 30
                compact: true
                kind: "danger"
                label: root.ui("取消作业", "Cancel job")
                iconName: "stop"
                available: root.canCancelSelected
                onClicked: root.cancelSelectedJob()
                ToolTip.visible: hovered
                ToolTip.delay: 450
                ToolTip.text: root.ui("取消选中的活动作业",
                                      "Cancel the selected active job")
            }

            FluentButton {
                objectName: "captureClearFinishedButton"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredWidth: 1
                Layout.preferredHeight: 30
                compact: true
                kind: "secondary"
                label: root.ui("清理已结束", "Clear finished")
                       + (root.finishedCount > 0 ? " (" + String(root.finishedCount) + ")" : "")
                iconName: "clear"
                available: root.canClearFinished
                onClicked: root.clearFinishedJobs()
                ToolTip.visible: hovered
                ToolTip.delay: 450
                ToolTip.text: root.ui("移除已结束的作业记录，保留活动作业",
                                      "Remove finished job records while keeping active jobs")
            }
        }
    }

    component IssueMetric: Item {
        id: metric

        property string metricKey: ""
        property string label: ""
        property int value: 0
        property color tone: Theme.textMuted
        property bool showDivider: true

        objectName: "captureIssueMetric_" + metricKey
        Layout.fillWidth: true
        Layout.fillHeight: true
        Accessible.role: Accessible.StaticText
        Accessible.name: label + " " + String(value)

        ColumnLayout {
            anchors.centerIn: parent
            spacing: 0

            Label {
                objectName: "captureIssueValue_" + metric.metricKey
                Layout.alignment: Qt.AlignHCenter
                text: String(metric.value)
                color: metric.tone
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontBody
                font.weight: Font.DemiBold
            }

            Label {
                Layout.alignment: Qt.AlignHCenter
                text: metric.label
                color: metric.value > 0 ? metric.tone : Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: 9
                font.weight: Font.Medium
            }
        }

        Rectangle {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: 1
            height: Math.max(0, parent.height - 14)
            visible: metric.showDivider
            color: Theme.lineSoft
            Accessible.ignored: true
        }
    }

    component JobViewRow: Rectangle {
        id: viewRow

        property var viewData: ({})

        readonly property string viewId: String(viewData.viewId || viewData.view || "—")
        readonly property string status: String(viewData.status || "pending")
        readonly property bool requiredView: viewData.required !== false
        readonly property int captureCount: root.captureEvidenceCount(viewData)
        readonly property int scriptCount: root.scriptEvidenceCount(viewData)
        readonly property int lateCount: root.viewLateEvidenceCount(viewData)
        readonly property int duplicateCount: root.viewDuplicateEvidenceCount(viewData)
        readonly property string primaryReason: root.viewPrimaryReason(viewData)
        readonly property string cameraIdentity: root.viewIdentity(viewData)
        readonly property string scriptLabel: root.viewScriptLabel(viewData)

        objectName: "captureViewRow_" + viewId
        Layout.fillWidth: true
        implicitHeight: viewLayout.implicitHeight + 14
        radius: Theme.controlRadius
        color: Theme.surfaceAlt
        border.width: 1
        border.color: root.normalizedStatus(status) === "failed"
                      || root.normalizedStatus(status) === "timedout"
                      ? Qt.rgba(Theme.danger.r, Theme.danger.g, Theme.danger.b, 0.45)
                      : Theme.lineSoft

        Accessible.role: Accessible.StaticText
        Accessible.name: root.viewAccessibleText(viewData)

        ColumnLayout {
            id: viewLayout

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            anchors.topMargin: 7
            spacing: 3

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                FluentStateMark {
                    Layout.alignment: Qt.AlignVCenter
                    status: root.viewStatusMark(viewRow.status)
                    color: root.viewStatusColor(viewRow.status)
                    size: 8
                    pulse: root.normalizedStatus(viewRow.status) === "dispatched"
                    layer.enabled: true
                }

                Label {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: viewRow.viewId
                    color: Theme.textPrimary
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontTable
                    font.weight: Font.DemiBold
                    elide: Text.ElideMiddle
                }

                FluentTag {
                    mono: true
                    text: viewRow.requiredView
                          ? root.ui("必需", "Required") : root.ui("可选", "Optional")
                    tone: viewRow.requiredView ? "accent" : "neutral"
                }

                Label {
                    text: root.viewStatusText(viewRow.status)
                    color: root.viewStatusColor(viewRow.status)
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    font.weight: Font.DemiBold
                }
            }

            Label {
                Layout.fillWidth: true
                visible: viewRow.cameraIdentity !== "" || viewRow.scriptLabel !== ""
                text: {
                    var parts = []
                    if (viewRow.cameraIdentity !== "")
                        parts.push(viewRow.cameraIdentity)
                    parts.push(root.ui("脚本 ", "script ") + viewRow.scriptLabel)
                    return parts.join(" · ")
                }
                color: Theme.textMuted
                font.family: Theme.fontFamilyMono
                font.pixelSize: 10
                elide: Text.ElideMiddle
            }

            Label {
                objectName: "captureViewEvidence_" + viewRow.viewId
                Layout.fillWidth: true
                text: root.ui("图 ", "img ") + String(viewRow.captureCount)
                      + root.ui(" · 脚本 ", " · script ") + String(viewRow.scriptCount)
                      + root.ui(" · 迟到 ", " · late ") + String(viewRow.lateCount)
                      + root.ui(" · 重复 ", " · dup ") + String(viewRow.duplicateCount)
                color: viewRow.lateCount > 0 || viewRow.duplicateCount > 0
                       ? Theme.warning : Theme.textSecondary
                font.family: Theme.fontFamilyMono
                font.pixelSize: 10
                font.weight: Font.Medium
            }

            Label {
                Layout.fillWidth: true
                visible: viewRow.primaryReason !== ""
                text: viewRow.primaryReason
                color: root.normalizedStatus(viewRow.status) === "failed"
                       || root.normalizedStatus(viewRow.status) === "timedout"
                       ? Theme.danger : Theme.warning
                font.family: Theme.fontFamily
                font.pixelSize: 10
                elide: Text.ElideRight
            }
        }
    }
}
