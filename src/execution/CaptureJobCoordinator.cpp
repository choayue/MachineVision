#include "CaptureJobCoordinator.h"

#include "cameras/AcquisitionDiagnostics.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QTimeZone>

#include <algorithm>

namespace {
constexpr int kMaxAttemptHistory = 20;
constexpr int kMaxMapEntries = 128;
constexpr int kMaxListEntries = 128;

QString trimmedString(const QVariantMap &values, const QString &key,
                      const QString &fallback = QString())
{
    const QVariant value = values.value(key);
    if (!value.isValid())
        return fallback;
    const QString text = value.toString().trimmed();
    return text.isEmpty() ? fallback : text;
}

QString firstText(std::initializer_list<QString> values)
{
    for (const QString &value : values) {
        if (!value.trimmed().isEmpty())
            return value.trimmed();
    }
    return {};
}

quint64 unsignedValue(const QVariantMap &values, const QString &key)
{
    const QVariant value = values.value(key);
    if (value.metaType().id() == QMetaType::ULongLong
            || value.metaType().id() == QMetaType::UInt) {
        return value.toULongLong();
    }
    const qlonglong signedValue = value.toLongLong();
    return signedValue > 0 ? static_cast<quint64>(signedValue) : 0;
}

qint64 signedValue(const QVariantMap &values, const QString &key,
                   qint64 fallback = -1)
{
    if (!values.contains(key) || !values.value(key).isValid())
        return fallback;
    bool ok = false;
    const qlonglong value = values.value(key).toLongLong(&ok);
    return ok ? value : fallback;
}

bool boolValue(const QVariantMap &values, const QString &key, bool fallback = false)
{
    if (!values.contains(key) || !values.value(key).isValid())
        return fallback;
    return values.value(key).toBool();
}

QVariant sanitizedValue(const QVariant &value, int depth = 0)
{
    if (!value.isValid() || depth > 4)
        return {};
    switch (value.metaType().id()) {
    case QMetaType::Bool:
        return value.toBool();
    case QMetaType::Int:
    case QMetaType::LongLong:
        return value.toLongLong();
    case QMetaType::UInt:
    case QMetaType::ULongLong:
        return value.toULongLong();
    case QMetaType::Double:
    case QMetaType::Float:
        return value.toDouble();
    case QMetaType::QString:
        return value.toString();
    case QMetaType::QStringList:
        return value.toStringList();
    case QMetaType::QDateTime:
        return value.toDateTime().toString(Qt::ISODateWithMs);
    case QMetaType::QVariantList: {
        const QVariantList source = value.toList();
        QVariantList result;
        const int count = qMin(source.size(), kMaxListEntries);
        result.reserve(count);
        for (int index = 0; index < count; ++index)
            result.append(sanitizedValue(source.at(index), depth + 1));
        return result;
    }
    case QMetaType::QVariantMap: {
        const QVariantMap source = value.toMap();
        QVariantMap result;
        int count = 0;
        for (auto it = source.cbegin(); it != source.cend() && count < kMaxMapEntries;
             ++it, ++count) {
            const QVariant converted = sanitizedValue(it.value(), depth + 1);
            if (converted.isValid())
                result.insert(it.key(), converted);
        }
        return result;
    }
    default:
        return {};
    }
}

QVariantMap sanitizedMap(const QVariantMap &source)
{
    return sanitizedValue(source).toMap();
}

void appendReason(QVariantList &reasons, const QVariantMap &reason)
{
    const QString code = reason.value(QStringLiteral("code")).toString();
    for (const QVariant &existing : std::as_const(reasons)) {
        if (existing.toMap().value(QStringLiteral("code")).toString() == code)
            return;
    }
    reasons.append(reason);
}

bool hasReasonCode(const QVariantList &reasons, const QString &code)
{
    for (const QVariant &entry : reasons) {
        if (entry.toMap().value(QStringLiteral("code")).toString() == code)
            return true;
    }
    return false;
}

QStringList blockingReasonTexts(const QVariantList &reasons)
{
    QStringList result;
    for (const QVariant &entry : reasons) {
        const QVariantMap reason = entry.toMap();
        if (!reason.value(QStringLiteral("blocking"), true).toBool())
            continue;
        const QString message = reason.value(QStringLiteral("message")).toString().trimmed();
        if (!message.isEmpty() && !result.contains(message))
            result.append(message);
    }
    return result;
}

QVariantMap correlationMismatch(const QVariantMap &source, const QString &label,
                                const QString &jobId, const QString &workpieceId,
                                const QString &requestId, const QString &viewId,
                                const QString &camera, const QString &triggerId)
{
    if (source.isEmpty())
        return {};
    const auto check = [&](const QString &key, const QString &expected,
                           const QString &code, const QString &title) -> QVariantMap {
        if (expected.isEmpty() || !source.contains(key))
            return {};
        const QString actual = source.value(key).toString().trimmed();
        if (actual.isEmpty() || actual == expected)
            return {};
        return QVariantMap{
            {QStringLiteral("code"), code},
            {QStringLiteral("kind"), QStringLiteral("correlation")},
            {QStringLiteral("message"),
             QStringLiteral("%1的%2不匹配：期望 %3，实际 %4")
                 .arg(label, title, expected, actual)},
            {QStringLiteral("blocking"), true},
            {QStringLiteral("detail"),
             QVariantMap{{QStringLiteral("field"), key},
                         {QStringLiteral("expected"), expected},
                         {QStringLiteral("actual"), actual},
                         {QStringLiteral("source"), label}}}
        };
    };
    for (const auto &entry :
         {check(QStringLiteral("jobId"), jobId, QStringLiteral("JOB_MISMATCH"),
                QStringLiteral("作业编号")),
          check(QStringLiteral("workpieceId"), workpieceId,
                QStringLiteral("WORKPIECE_MISMATCH"), QStringLiteral("工件编号")),
          check(QStringLiteral("requestId"), requestId,
                QStringLiteral("REQUEST_MISMATCH"), QStringLiteral("请求编号")),
          check(QStringLiteral("view"), viewId, QStringLiteral("VIEW_MISMATCH"),
                QStringLiteral("视角")),
          check(QStringLiteral("viewId"), viewId, QStringLiteral("VIEW_MISMATCH"),
                QStringLiteral("视角")),
          check(QStringLiteral("camera"), camera,
                QStringLiteral("CAMERA_MISMATCH"), QStringLiteral("相机")),
          check(QStringLiteral("triggerId"), triggerId,
                QStringLiteral("TRIGGER_MISMATCH"), QStringLiteral("触发编号"))}) {
        if (!entry.isEmpty())
            return entry;
    }
    return {};
}
}

CaptureJobCoordinator::CaptureJobCoordinator(QObject *parent)
    : QObject(parent)
{
}

bool CaptureJobCoordinator::isTerminalStatus(const QString &status)
{
    return status == QStringLiteral("passed")
            || status == QStringLiteral("failed")
            || status == QStringLiteral("timedOut")
            || status == QStringLiteral("cancelled");
}

bool CaptureJobCoordinator::isTerminalView(const QString &status)
{
    return status == QStringLiteral("passed")
            || status == QStringLiteral("failed")
            || status == QStringLiteral("timedOut")
            || status == QStringLiteral("cancelled")
            || status == QStringLiteral("skipped");
}

QString CaptureJobCoordinator::normalizedStatusVerdict(bool executionOk,
                                                       const QString &rawVerdict)
{
    if (!executionOk)
        return QStringLiteral("NG");
    const QString normalized = rawVerdict.trimmed().toUpper();
    if (normalized.isEmpty() || normalized == QStringLiteral("OK")
            || normalized == QStringLiteral("PASS")) {
        return QStringLiteral("OK");
    }
    if (normalized == QStringLiteral("FAIL"))
        return QStringLiteral("NG");
    return normalized;
}

QVariantMap CaptureJobCoordinator::reasonEntry(const QString &code,
                                               const QString &kind,
                                               const QString &message,
                                               bool blocking,
                                               const QVariantMap &detail)
{
    return {
        {QStringLiteral("code"), code},
        {QStringLiteral("kind"), kind},
        {QStringLiteral("message"), message},
        {QStringLiteral("blocking"), blocking},
        {QStringLiteral("detail"), sanitizedMap(detail)}
    };
}

QString CaptureJobCoordinator::eventIso(qint64 timestampMs)
{
    if (timestampMs <= 0)
        return {};
    return QDateTime::fromMSecsSinceEpoch(timestampMs, QTimeZone::UTC)
            .toString(Qt::ISODateWithMs);
}

QObject *CaptureJobCoordinator::acquisitionDiagnosticsObject() const
{
    return m_acquisitionDiagnostics.data();
}

AcquisitionDiagnostics *CaptureJobCoordinator::acquisitionDiagnostics() const
{
    return m_acquisitionDiagnostics.data();
}

void CaptureJobCoordinator::setAcquisitionDiagnostics(QObject *diagnostics)
{
    auto *typed = qobject_cast<AcquisitionDiagnostics *>(diagnostics);
    if (m_acquisitionDiagnostics == typed)
        return;
    m_acquisitionDiagnostics = typed;
    emit acquisitionDiagnosticsChanged();
}

void CaptureJobCoordinator::setLastError(const QString &error)
{
    if (m_lastError == error)
        return;
    m_lastError = error;
    emit lastErrorChanged();
}

void CaptureJobCoordinator::setLastResult(const QVariantMap &result)
{
    if (m_lastResult == result)
        return;
    m_lastResult = result;
    emit lastResultChanged();
}

void CaptureJobCoordinator::bumpStat(const QString &key, quint64 amount)
{
    if (amount == 0)
        return;
    m_statistics[key] = m_statistics.value(key) + amount;
    emit statisticsChanged();
}

void CaptureJobCoordinator::setHistoryLimit(int limit)
{
    const int bounded = qBound(1, limit, 10000);
    if (m_historyLimit == bounded)
        return;
    m_historyLimit = bounded;
    pruneHistory();
    emit configurationChanged();
}

void CaptureJobCoordinator::setDefaultTimeoutMs(int timeoutMs)
{
    const int bounded = qBound(0, timeoutMs, 86400000);
    if (m_defaultTimeoutMs == bounded)
        return;
    m_defaultTimeoutMs = bounded;
    emit configurationChanged();
}

QVariantMap CaptureJobCoordinator::statistics() const
{
    const QStringList keys{
        QStringLiteral("configuredJobs"), QStringLiteral("attemptsStarted"),
        QStringLiteral("viewDispatches"), QStringLiteral("captureResults"),
        QStringLiteral("scriptResults"), QStringLiteral("ignoredDuplicates"),
        QStringLiteral("lateResponses"), QStringLiteral("timeouts"),
        QStringLiteral("cancellations"), QStringLiteral("retries"),
        QStringLiteral("verdicts"), QStringLiteral("productionRecords"),
        QStringLiteral("stationPayloads")
    };
    QVariantMap result;
    for (const QString &key : keys)
        result.insert(key, m_statistics.value(key, 0));
    return result;
}

QVariantMap CaptureJobCoordinator::initializeJob(const QVariantMap &definition)
{
    const auto fail = [&](const QString &code, const QString &message,
                          const QVariantMap &extra = {}) {
        setLastError(message);
        QVariantMap result{{QStringLiteral("ok"), false},
                           {QStringLiteral("code"), code},
                           {QStringLiteral("error"), message}};
        for (auto it = extra.cbegin(); it != extra.cend(); ++it)
            result.insert(it.key(), it.value());
        return result;
    };

    const QString jobId = trimmedString(definition, QStringLiteral("jobId"));
    if (jobId.isEmpty())
        return fail(QStringLiteral("JOB_ID_REQUIRED"), QStringLiteral("作业标识不能为空"));
    if (m_jobs.contains(jobId)) {
        return fail(QStringLiteral("JOB_EXISTS"), QStringLiteral("作业标识已存在"),
                    {{QStringLiteral("duplicate"), true},
                     {QStringLiteral("job"),
                      jobMap(m_jobs.value(jobId), false)}});
    }
    const QString workpieceId =
        trimmedString(definition, QStringLiteral("workpieceId"));
    if (workpieceId.isEmpty()) {
        return fail(QStringLiteral("WORKPIECE_ID_REQUIRED"),
                    QStringLiteral("多视角作业必须指定工件标识"));
    }
    const QString mode = trimmedString(
        definition, QStringLiteral("mode"), QStringLiteral("parallel")).toLower();
    if (mode != QStringLiteral("serial") && mode != QStringLiteral("parallel")) {
        return fail(QStringLiteral("INVALID_MODE"),
                    QStringLiteral("采集模式只支持 serial 或 parallel"));
    }
    const QString failurePolicy = trimmedString(
        definition, QStringLiteral("failurePolicy"),
        QStringLiteral("continue")).toLower();
    if (failurePolicy != QStringLiteral("continue")
            && failurePolicy != QStringLiteral("stop")) {
        return fail(QStringLiteral("INVALID_FAILURE_POLICY"),
                    QStringLiteral("失败策略只支持 continue 或 stop"));
    }
    const int timeoutMs = qBound(
        0, definition.value(QStringLiteral("timeoutMs"), m_defaultTimeoutMs).toInt(),
        86400000);
    const QVariantList rawViews = definition.value(QStringLiteral("views")).toList();
    if (rawViews.isEmpty())
        return fail(QStringLiteral("VIEWS_REQUIRED"),
                    QStringLiteral("至少需要配置一个采集视角"));

    JobRuntime job;
    job.jobId = jobId;
    job.workpieceId = workpieceId;
    job.runId = trimmedString(definition, QStringLiteral("runId"), jobId);
    job.mode = mode;
    job.failurePolicy = failurePolicy;
    job.autoFinalize =
        definition.value(QStringLiteral("autoFinalize"), true).toBool();
    job.timeoutMs = timeoutMs;
    job.metadata = sanitizedMap(definition.value(QStringLiteral("metadata")).toMap());
    job.productionContext =
        sanitizedMap(definition.value(QStringLiteral("production")).toMap());
    for (const QString &key : {QStringLiteral("serialNumber"),
                               QStringLiteral("batchNumber"),
                               QStringLiteral("machineName"),
                               QStringLiteral("stationName"),
                               QStringLiteral("recipeName"),
                               QStringLiteral("recipeVersion"),
                               QStringLiteral("productCode"),
                               QStringLiteral("operatorId"),
                               QStringLiteral("operatorName")}) {
        if (definition.contains(key)) {
            job.productionContext.insert(key,
                                         definition.value(key).toString().trimmed());
        }
    }
    if (!job.productionContext.contains(QStringLiteral("serialNumber"))) {
        job.productionContext.insert(QStringLiteral("serialNumber"), workpieceId);
    }

    bool hasRequiredView = false;
    for (const QVariant &entry : rawViews) {
        const QVariantMap raw = entry.toMap();
        if (raw.isEmpty())
            return fail(QStringLiteral("INVALID_VIEW"), QStringLiteral("视角配置格式无效"));
        if (raw.contains(QStringLiteral("jobId"))
                && raw.value(QStringLiteral("jobId")).toString().trimmed() != jobId) {
            return fail(QStringLiteral("VIEW_CORRELATION_MISMATCH"),
                        QStringLiteral("视角配置的作业标识与作业不一致"));
        }
        if (raw.contains(QStringLiteral("workpieceId"))
                && raw.value(QStringLiteral("workpieceId")).toString().trimmed()
                    != workpieceId) {
            return fail(QStringLiteral("VIEW_CORRELATION_MISMATCH"),
                        QStringLiteral("视角配置的工件标识与作业不一致"));
        }
        const QString viewId = firstText({
            raw.value(QStringLiteral("view")).toString(),
            raw.value(QStringLiteral("viewId")).toString(),
            raw.value(QStringLiteral("id")).toString()
        });
        if (viewId.isEmpty())
            return fail(QStringLiteral("VIEW_ID_REQUIRED"), QStringLiteral("视角标识不能为空"));
        if (job.definitions.contains(viewId)) {
            return fail(QStringLiteral("VIEW_EXISTS"),
                        QStringLiteral("视角标识重复：%1").arg(viewId));
        }
        const QString camera = trimmedString(raw, QStringLiteral("camera"));
        if (camera.isEmpty()) {
            return fail(QStringLiteral("CAMERA_REQUIRED"),
                        QStringLiteral("视角 %1 未指定相机").arg(viewId));
        }
        const QString triggerId = trimmedString(raw, QStringLiteral("triggerId"));
        if (triggerId.isEmpty()) {
            return fail(QStringLiteral("TRIGGER_ID_REQUIRED"),
                        QStringLiteral("视角 %1 未指定触发标识").arg(viewId));
        }

        ViewDefinition view;
        view.viewId = viewId;
        view.camera = camera;
        view.triggerId = triggerId;
        view.required = raw.value(QStringLiteral("required"), true).toBool();
        view.scriptIndex = raw.value(QStringLiteral("scriptIndex"), -1).toInt();
        view.scriptName = trimmedString(raw, QStringLiteral("scriptName"));
        view.scriptRequired = raw.value(
            QStringLiteral("scriptRequired"),
            view.scriptIndex >= 0 || !view.scriptName.isEmpty()).toBool();
        view.timeoutMs = raw.contains(QStringLiteral("timeoutMs"))
                ? qBound(0, raw.value(QStringLiteral("timeoutMs")).toInt(), 86400000)
                : timeoutMs;
        view.metadata = sanitizedMap(raw.value(QStringLiteral("metadata")).toMap());
        hasRequiredView = hasRequiredView || view.required;
        job.viewOrder.append(viewId);
        job.definitions.insert(viewId, view);
    }
    if (!hasRequiredView) {
        return fail(QStringLiteral("REQUIRED_VIEW_REQUIRED"),
                    QStringLiteral("至少需要一个必需视角作为判定门禁"));
    }

    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    job.createdAtMs = now;
    resetAttempt(job, 1, now);
    m_jobs.insert(jobId, job);
    m_jobOrder.append(jobId);
    pruneHistory();
    bumpStat(QStringLiteral("configuredJobs"));
    emit jobUpdated(jobId, jobMap(m_jobs.value(jobId)));
    emit jobsChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("job"), jobMap(m_jobs.value(jobId))}};
}

QVariantMap CaptureJobCoordinator::configureJob(const QVariantMap &definition)
{
    setLastError(QString());
    return initializeJob(definition);
}

void CaptureJobCoordinator::resetAttempt(JobRuntime &job, int attempt, qint64 nowMs)
{
    job.attempt = attempt;
    job.status = QStringLiteral("configured");
    job.requestPrefix = QStringLiteral("%1:%2").arg(job.jobId).arg(attempt);
    job.views.clear();
    job.acceptedFrameOwners.clear();
    job.acceptedAttemptOwners.clear();
    job.dispatchLog.clear();
    job.verdictDetail.clear();
    job.detail.clear();
    job.startedAtMs = 0;
    job.deadlineAtMs = 0;
    job.completedAtMs = 0;
    job.verdictReadyEmitted = false;
    job.productionEmitted = false;
    job.stationEmitted = false;
    job.finished = false;
    if (job.createdAtMs <= 0)
        job.createdAtMs = nowMs;
    for (const QString &viewId : std::as_const(job.viewOrder)) {
        ViewRuntime runtime;
        runtime.definition = job.definitions.value(viewId);
        runtime.status = QStringLiteral("pending");
        job.views.insert(viewId, runtime);
    }
}

QVariantMap CaptureJobCoordinator::startJob(const QString &jobId, qint64 nowMs)
{
    setLastError(QString());
    const QString normalizedJob = jobId.trimmed();
    auto found = m_jobs.find(normalizedJob);
    if (found == m_jobs.end()) {
        setLastError(QStringLiteral("作业不存在"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_NOT_FOUND")},
                {QStringLiteral("error"), QStringLiteral("作业不存在")}};
    }
    if (found->status != QStringLiteral("configured")) {
        const QString message = QStringLiteral("作业已经开始或结束，不能重复启动");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_ALREADY_STARTED")},
                {QStringLiteral("alreadyStarted"), true},
                {QStringLiteral("error"), message},
                {QStringLiteral("job"), jobMap(*found)}};
    }
    return startCurrentAttempt(*found, nowMs >= 0
                                          ? nowMs
                                          : QDateTime::currentMSecsSinceEpoch());
}

QVariantMap CaptureJobCoordinator::startCaptureJob(const QVariantMap &definition,
                                                   qint64 nowMs)
{
    const QVariantMap configured = configureJob(definition);
    if (!configured.value(QStringLiteral("ok")).toBool())
        return configured;
    const QString jobId = definition.value(QStringLiteral("jobId")).toString().trimmed();
    return startJob(jobId, nowMs);
}

QVariantMap CaptureJobCoordinator::startCurrentAttempt(JobRuntime &job, qint64 nowMs)
{
    job.status = QStringLiteral("running");
    job.startedAtMs = nowMs;
    job.completedAtMs = 0;
    job.deadlineAtMs = job.timeoutMs > 0 ? nowMs + job.timeoutMs : 0;
    job.dispatchLog.clear();
    job.acceptedFrameOwners.clear();
    job.acceptedAttemptOwners.clear();
    job.verdictReadyEmitted = false;
    job.productionEmitted = false;
    job.stationEmitted = false;
    bumpStat(QStringLiteral("attemptsStarted"));
    dispatchInitialViews(job, nowMs);
    const QVariantMap snapshot = jobMap(job);
    emit jobUpdated(job.jobId, snapshot);
    emit jobsChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("job"), snapshot},
            {QStringLiteral("dispatches"), job.dispatchLog}};
}

QVariantMap CaptureJobCoordinator::dispatchView(JobRuntime &job,
                                                const QString &viewId,
                                                qint64 nowMs)
{
    auto found = job.views.find(viewId);
    if (found == job.views.end()
            || found->status != QStringLiteral("pending")) {
        return {};
    }
    ViewRuntime &view = *found;
    view.status = QStringLiteral("dispatched");
    view.requestId = QStringLiteral("%1:%2").arg(job.requestPrefix, viewId);
    view.dispatchedAtMs = nowMs;
    view.deadlineAtMs = view.definition.timeoutMs > 0
            ? nowMs + view.definition.timeoutMs : 0;
    if (job.deadlineAtMs > 0
            && (view.deadlineAtMs <= 0 || job.deadlineAtMs < view.deadlineAtMs)) {
        view.deadlineAtMs = job.deadlineAtMs;
    }

    QVariantMap context{
        {QStringLiteral("jobId"), job.jobId},
        {QStringLiteral("workpieceId"), job.workpieceId},
        {QStringLiteral("attempt"), job.attempt},
        {QStringLiteral("view"), viewId},
        {QStringLiteral("viewId"), viewId},
        {QStringLiteral("camera"), view.definition.camera},
        {QStringLiteral("triggerId"), view.definition.triggerId},
        {QStringLiteral("requestId"), view.requestId},
        {QStringLiteral("mode"), job.mode}
    };
    const QVariantMap request{
        {QStringLiteral("requestId"), view.requestId},
        {QStringLiteral("jobId"), job.jobId},
        {QStringLiteral("workpieceId"), job.workpieceId},
        {QStringLiteral("attempt"), job.attempt},
        {QStringLiteral("mode"), job.mode},
        {QStringLiteral("view"), viewId},
        {QStringLiteral("viewId"), viewId},
        {QStringLiteral("camera"), view.definition.camera},
        {QStringLiteral("triggerId"), view.definition.triggerId},
        {QStringLiteral("required"), view.definition.required},
        {QStringLiteral("scriptRequired"), view.definition.scriptRequired},
        {QStringLiteral("scriptIndex"), view.definition.scriptIndex},
        {QStringLiteral("scriptName"), view.definition.scriptName},
        {QStringLiteral("timeoutMs"), view.definition.timeoutMs},
        {QStringLiteral("dispatchedAtMs"), nowMs},
        {QStringLiteral("deadlineAtMs"), view.deadlineAtMs},
        {QStringLiteral("metadata"), view.definition.metadata},
        {QStringLiteral("context"), context}
    };
    job.dispatchLog.append(request);
    bumpStat(QStringLiteral("viewDispatches"));
    emit viewDispatchRequested(job.jobId, viewId, request);
    return request;
}

void CaptureJobCoordinator::dispatchInitialViews(JobRuntime &job, qint64 nowMs)
{
    if (job.mode == QStringLiteral("parallel")) {
        const QStringList order = job.viewOrder;
        for (const QString &viewId : order) {
            auto found = job.views.find(viewId);
            if (found != job.views.end()
                    && found->status == QStringLiteral("pending")) {
                dispatchView(job, viewId, nowMs);
            }
        }
        return;
    }
    dispatchNextSerialView(job, nowMs);
}

void CaptureJobCoordinator::dispatchNextSerialView(JobRuntime &job, qint64 nowMs)
{
    if (job.mode != QStringLiteral("serial")
            || job.status != QStringLiteral("running")) {
        return;
    }
    for (const QString &viewId : std::as_const(job.viewOrder)) {
        auto found = job.views.find(viewId);
        if (found != job.views.end()
                && found->status == QStringLiteral("pending")) {
            dispatchView(job, viewId, nowMs);
            return;
        }
    }
}

void CaptureJobCoordinator::skipRemainingViews(JobRuntime &job, const QString &code,
                                               const QString &message,
                                               const QString &status, qint64 nowMs)
{
    for (const QString &viewId : std::as_const(job.viewOrder)) {
        auto found = job.views.find(viewId);
        if (found == job.views.end() || isTerminalView(found->status))
            continue;
        ViewRuntime &view = *found;
        view.status = status;
        view.completedAtMs = nowMs;
        if (status == QStringLiteral("timedOut"))
            view.timedOut = true;
        appendReason(view.reasons, reasonEntry(code, QStringLiteral("policy"),
                                               message));
    }
}

bool CaptureJobCoordinator::findJobView(const QString &jobId, const QString &viewId,
                                        JobRuntime **job, ViewRuntime **view)
{
    auto jobFound = m_jobs.find(jobId.trimmed());
    if (jobFound == m_jobs.end())
        return false;
    const QString normalizedView = viewId.trimmed();
    auto viewFound = jobFound->views.find(normalizedView);
    if (viewFound == jobFound->views.end())
        return false;
    if (job)
        *job = &(*jobFound);
    if (view)
        *view = &(*viewFound);
    return true;
}

QVariantMap CaptureJobCoordinator::captureObservation(
    const JobRuntime &job, const ViewRuntime &view, const QVariantMap &observation,
    QVariantMap *rawDiagnostics) const
{
    QVariantMap raw;
    quint64 attemptId = unsignedValue(observation, QStringLiteral("attemptId"));
    if (attemptId == 0) {
        attemptId = unsignedValue(observation, QStringLiteral("acquisitionAttemptId"));
    }
    const QVariantMap context = observation.value(QStringLiteral("context")).toMap();
    if (attemptId == 0)
        attemptId = unsignedValue(context, QStringLiteral("attemptId"));
    if (m_acquisitionDiagnostics && attemptId > 0) {
        raw = m_acquisitionDiagnostics->attemptDiagnostics(
            view.definition.camera, attemptId);
    }
    QVariantMap merged = sanitizedMap(raw);
    const QVariantMap cleanObservation = sanitizedMap(observation);
    for (auto it = cleanObservation.cbegin(); it != cleanObservation.cend(); ++it) {
        if (it.key() == QStringLiteral("context"))
            continue;
        merged.insert(it.key(), it.value());
    }
    for (const QString &key : {QStringLiteral("jobId"), QStringLiteral("workpieceId"),
                               QStringLiteral("view"), QStringLiteral("viewId"),
                               QStringLiteral("camera"), QStringLiteral("triggerId"),
                               QStringLiteral("requestId"), QStringLiteral("attemptId")}) {
        if (!merged.contains(key) && context.contains(key))
            merged.insert(key, context.value(key));
    }
    if (attemptId > 0)
        merged.insert(QStringLiteral("attemptId"), attemptId);
    merged.insert(QStringLiteral("diagnosticsSource"),
                  raw.isEmpty() ? QStringLiteral("observation")
                                : QStringLiteral("acquisitionDiagnostics"));
    if (rawDiagnostics)
        *rawDiagnostics = raw;
    return merged;
}

QVariantMap CaptureJobCoordinator::recordCaptureResult(
    const QString &jobId, const QString &viewId, const QVariantMap &observation)
{
    setLastError(QString());
    JobRuntime *job = nullptr;
    ViewRuntime *view = nullptr;
    if (!findJobView(jobId, viewId, &job, &view)) {
        const QString message = QStringLiteral("作业或视角不存在");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_OR_VIEW_NOT_FOUND")},
                {QStringLiteral("error"), message}};
    }
    const qint64 now = QDateTime::currentMSecsSinceEpoch();

    QVariantMap rawDiagnostics;
    QVariantMap merged =
        captureObservation(*job, *view, observation, &rawDiagnostics);
    const QVariantMap observationContext =
        observation.value(QStringLiteral("context")).toMap();
    QVariantMap mismatch = correlationMismatch(
        observation, QStringLiteral("observation"), job->jobId, job->workpieceId,
        view->requestId, view->definition.viewId, view->definition.camera,
        view->definition.triggerId);
    if (mismatch.isEmpty()) {
        mismatch = correlationMismatch(
            observationContext, QStringLiteral("observation.context"), job->jobId,
            job->workpieceId, view->requestId, view->definition.viewId,
            view->definition.camera, view->definition.triggerId);
    }
    if (mismatch.isEmpty()) {
        mismatch = correlationMismatch(
            rawDiagnostics, QStringLiteral("acquisitionDiagnostics"), job->jobId,
            job->workpieceId, view->requestId, view->definition.viewId,
            view->definition.camera, view->definition.triggerId);
    }
    if (mismatch.isEmpty()) {
        mismatch = correlationMismatch(
            rawDiagnostics.value(QStringLiteral("context")).toMap(),
            QStringLiteral("acquisitionDiagnostics.context"), job->jobId,
            job->workpieceId, view->requestId, view->definition.viewId,
            view->definition.camera, view->definition.triggerId);
    }

    if (isTerminalView(view->status)) {
        if (view->status == QStringLiteral("timedOut") && view->capture.isEmpty()) {
            if (!mismatch.isEmpty()) {
                const QString message =
                    mismatch.value(QStringLiteral("message")).toString();
                setLastError(message);
                emit anomalyDetected(
                    job->jobId, view->definition.viewId,
                    mismatch.value(QStringLiteral("code")).toString(), message);
                return {{QStringLiteral("ok"), false},
                        {QStringLiteral("accepted"), false},
                        {QStringLiteral("code"),
                         mismatch.value(QStringLiteral("code"))},
                        {QStringLiteral("error"), message},
                        {QStringLiteral("reason"), mismatch},
                        {QStringLiteral("view"), viewMap(*job, *view)},
                        {QStringLiteral("job"), jobMap(*job)}};
            }
            const QString deviceFrame =
                trimmedString(merged, QStringLiteral("deviceFrameNumber"));
            const qint64 finishedAtMs =
                signedValue(merged, QStringLiteral("finishedAtMs"), -1);
            const qint64 capturedAtMs =
                signedValue(merged, QStringLiteral("capturedAtMs"), -1);
            const quint64 frameSequence =
                unsignedValue(merged, QStringLiteral("frameSequence"));
            const QString lateKey = firstText({
                unsignedValue(merged, QStringLiteral("attemptId")) > 0
                    ? QStringLiteral("attempt:%1")
                          .arg(unsignedValue(merged, QStringLiteral("attemptId")))
                    : QString(),
                trimmedString(merged, QStringLiteral("requestId")),
                deviceFrame.isEmpty() ? QString()
                                      : QStringLiteral("device:%1").arg(deviceFrame),
                frameSequence > 0
                    ? QStringLiteral("frame:%1")
                          .arg(frameSequence)
                    : QString(),
                finishedAtMs >= 0
                    ? QStringLiteral("finished:%1").arg(finishedAtMs)
                    : QString(),
                capturedAtMs >= 0
                    ? QStringLiteral("captured:%1").arg(capturedAtMs)
                    : QString(),
                QStringLiteral("time:%1").arg(now)
            });
            if (view->lateEvidenceKeys.contains(lateKey)) {
                ++view->ignoredDuplicateCount;
                bumpStat(QStringLiteral("ignoredDuplicates"));
                return {{QStringLiteral("ok"), false},
                        {QStringLiteral("accepted"), false},
                        {QStringLiteral("duplicate"), true},
                        {QStringLiteral("late"), true},
                        {QStringLiteral("code"), QStringLiteral("DUPLICATE_LATE_RESULT")},
                        {QStringLiteral("view"), viewMap(*job, *view)},
                        {QStringLiteral("job"), jobMap(*job)}};
            }
            view->lateEvidenceKeys.insert(lateKey);
            view->lateEvidence.append(merged);
            const QString message = QStringLiteral("视角 %1 在超时后返回迟到图像")
                    .arg(view->definition.viewId);
            appendReason(view->reasons,
                         reasonEntry(QStringLiteral("LATE_FRAME"),
                                     QStringLiteral("late"), message));
            const qint64 duration = signedValue(
                merged, QStringLiteral("captureDurationMs"),
                signedValue(merged, QStringLiteral("durationMs"), -1));
            if (boolValue(merged, QStringLiteral("timedOut"))
                    || boolValue(merged, QStringLiteral("late"))
                    || (view->definition.timeoutMs > 0
                        && duration > view->definition.timeoutMs)) {
                appendReason(
                    view->reasons,
                    reasonEntry(QStringLiteral("CAPTURE_TIMEOUT"),
                                QStringLiteral("timeout"),
                                QStringLiteral("迟到图像超过了 %1 ms 超时窗口")
                                    .arg(view->definition.timeoutMs)));
            }
            bumpStat(QStringLiteral("lateResponses"));
            emit anomalyDetected(job->jobId, view->definition.viewId,
                                 QStringLiteral("LATE_FRAME"), message);
            if (!job->finished)
                emit jobUpdated(job->jobId, jobMap(*job));
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("accepted"), false},
                    {QStringLiteral("late"), true},
                    {QStringLiteral("code"), QStringLiteral("LATE_FRAME")},
                    {QStringLiteral("error"), message},
                    {QStringLiteral("view"), viewMap(*job, *view)},
                    {QStringLiteral("job"), jobMap(*job)}};
        }
        ++view->ignoredDuplicateCount;
        bumpStat(QStringLiteral("ignoredDuplicates"));
        const QString message =
            QStringLiteral("视角 %1 已有终态结果，重复回调已忽略")
                .arg(view->definition.viewId);
        emit anomalyDetected(job->jobId, view->definition.viewId,
                             QStringLiteral("DUPLICATE_RESULT"), message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("accepted"), false},
                {QStringLiteral("duplicate"), true},
                {QStringLiteral("code"), QStringLiteral("VIEW_ALREADY_FINISHED")},
                {QStringLiteral("error"), message},
                {QStringLiteral("view"), viewMap(*job, *view)},
                {QStringLiteral("job"), jobMap(*job)}};
    }
    if (job->status == QStringLiteral("configured")) {
        const QString message = QStringLiteral("作业尚未开始");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_NOT_STARTED")},
                {QStringLiteral("error"), message}};
    }
    if (job->finished || job->status == QStringLiteral("cancelled")) {
        const QString message = QStringLiteral("作业已经结束，结果被忽略");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_FINISHED")},
                {QStringLiteral("error"), message},
                {QStringLiteral("job"), jobMap(*job)}};
    }
    if (view->status == QStringLiteral("awaitingScript")) {
        ++view->ignoredDuplicateCount;
        bumpStat(QStringLiteral("ignoredDuplicates"));
        const QString message = QStringLiteral("视角图像已记录，重复采集回调已忽略");
        emit anomalyDetected(job->jobId, view->definition.viewId,
                             QStringLiteral("DUPLICATE_CAPTURE"), message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("accepted"), false},
                {QStringLiteral("duplicate"), true},
                {QStringLiteral("code"), QStringLiteral("CAPTURE_ALREADY_RECORDED")},
                {QStringLiteral("error"), message},
                {QStringLiteral("view"), viewMap(*job, *view)},
                {QStringLiteral("job"), jobMap(*job)}};
    }
    if (view->status != QStringLiteral("dispatched")) {
        const QString message = QStringLiteral("视角尚未派发，不能记录采集结果");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("VIEW_NOT_DISPATCHED")},
                {QStringLiteral("error"), message},
                {QStringLiteral("view"), viewMap(*job, *view)}};
    }

    if (!mismatch.isEmpty()) {
        merged.insert(QStringLiteral("valid"), false);
        merged.insert(QStringLiteral("ok"), false);
        view->capture = merged;
        view->captureCompletedAtMs = now;
        appendReason(view->reasons, mismatch);
        bumpStat(QStringLiteral("captureResults"));
        completeView(*job, *view, QStringLiteral("failed"), QStringLiteral("NG"),
                     now);
        return {{QStringLiteral("ok"), true},
                {QStringLiteral("accepted"), true},
                {QStringLiteral("valid"), false},
                {QStringLiteral("terminal"), true},
                {QStringLiteral("code"), mismatch.value(QStringLiteral("code"))},
                {QStringLiteral("view"), viewMap(*job, *view)},
                {QStringLiteral("job"), jobMap(*job)}};
    }

    const quint64 attemptId = unsignedValue(merged, QStringLiteral("attemptId"));
    const qint64 capturedAtMs =
        signedValue(merged, QStringLiteral("capturedAtMs"), -1);
    const qint64 finishedAtMs =
        signedValue(merged, QStringLiteral("finishedAtMs"), -1);
    qint64 resultAtMs = finishedAtMs >= 0 ? finishedAtMs
                       : (capturedAtMs >= 0 ? capturedAtMs : now);
    qint64 duration = signedValue(
        merged, QStringLiteral("captureDurationMs"),
        signedValue(merged, QStringLiteral("durationMs"), -1));
    if (duration < 0)
        duration = qMax<qint64>(0, resultAtMs - view->dispatchedAtMs);
    resultAtMs = qMax(resultAtMs, view->dispatchedAtMs);

    const bool duplicateFlag = boolValue(merged, QStringLiteral("duplicate"));
    QString duplicateOwner;
    QStringList frameKeys;
    if (attemptId > 0) {
        frameKeys.append(QStringLiteral("attempt:%1:%2")
                             .arg(view->definition.camera)
                             .arg(attemptId));
    }
    const QString deviceFrame =
        trimmedString(merged, QStringLiteral("deviceFrameNumber"));
    if (!deviceFrame.isEmpty()) {
        frameKeys.append(QStringLiteral("device:%1:%2")
                             .arg(view->definition.camera, deviceFrame));
    }
    const quint64 frameSequence = unsignedValue(merged, QStringLiteral("frameSequence"));
    if (frameSequence > 0) {
        frameKeys.append(QStringLiteral("frame:%1:%2")
                             .arg(view->definition.camera)
                             .arg(frameSequence));
    }
    for (const QString &key : std::as_const(frameKeys)) {
        if (job->acceptedFrameOwners.contains(key)) {
            duplicateOwner = job->acceptedFrameOwners.value(key);
            break;
        }
    }
    if (attemptId > 0) {
        const QString attemptKey = QStringLiteral("attempt:%1:%2")
                .arg(view->definition.camera).arg(attemptId);
        if (job->acceptedAttemptOwners.contains(attemptKey)) {
            duplicateOwner = job->acceptedAttemptOwners.value(attemptKey);
        }
    }
    const bool duplicate = duplicateFlag || !duplicateOwner.isEmpty();

    const qint64 timeoutMs = view->definition.timeoutMs;
    const qint64 rawDuration = signedValue(
        merged, QStringLiteral("captureDurationMs"),
        signedValue(merged, QStringLiteral("durationMs"), duration));
    const bool explicitTimeout =
        boolValue(merged, QStringLiteral("timedOut"))
        || boolValue(merged, QStringLiteral("timeout"));
    const bool durationExceeded = timeoutMs > 0 && rawDuration > timeoutMs;
    const bool deadlineExceeded =
        view->deadlineAtMs > 0 && resultAtMs > view->deadlineAtMs;
    const bool lateFlag = boolValue(merged, QStringLiteral("late"));
    const bool rawLate = boolValue(rawDiagnostics, QStringLiteral("late"));
    const bool late = lateFlag || rawLate || durationExceeded || deadlineExceeded;
    const bool timedOut = late || explicitTimeout;
    const bool stale = boolValue(merged, QStringLiteral("stale"));
    const bool imageMissing =
        boolValue(merged, QStringLiteral("imageMissing"))
        || boolValue(merged, QStringLiteral("missing"));
    const QString errorText = trimmedString(merged, QStringLiteral("error"));

    const bool hasRaw = !rawDiagnostics.isEmpty();
    const bool observationHasOk = observation.contains(QStringLiteral("ok"));
    const bool observationOk = observationHasOk
            ? observation.value(QStringLiteral("ok")).toBool()
            : (hasRaw ? rawDiagnostics.value(
                            QStringLiteral("ok"),
                            rawDiagnostics.value(QStringLiteral("valid"), false)).toBool()
                      : false);
    const bool rawValid = hasRaw
            ? rawDiagnostics.value(
                  QStringLiteral("valid"),
                  rawDiagnostics.value(QStringLiteral("ok"), false)).toBool()
            : true;
    const bool observationValid =
        !observation.contains(QStringLiteral("valid"))
        || observation.value(QStringLiteral("valid")).toBool();
    const bool captureOk =
        observationOk && rawValid && observationValid && errorText.isEmpty();
    const bool captureValid = captureOk && !duplicate && !stale && !late
            && !explicitTimeout && !imageMissing;

    if (duplicate) {
        appendReason(
            view->reasons,
            reasonEntry(
                QStringLiteral("DUPLICATE_FRAME"), QStringLiteral("duplicate"),
                duplicateOwner.isEmpty()
                    ? QStringLiteral("采集结果被标记为重复帧")
                    : QStringLiteral("采集帧与视角 %1 重复").arg(duplicateOwner),
                true,
                duplicateOwner.isEmpty()
                    ? QVariantMap{}
                    : QVariantMap{{QStringLiteral("duplicateOf"), duplicateOwner}}));
    }
    if (stale) {
        appendReason(view->reasons,
                     reasonEntry(QStringLiteral("STALE_FRAME"),
                                 QStringLiteral("capture"),
                                 QStringLiteral("采集帧已过期")));
    }
    if (late) {
        appendReason(view->reasons,
                     reasonEntry(QStringLiteral("LATE_FRAME"),
                                 QStringLiteral("late"),
                                 QStringLiteral("采集结果晚于截止时间 %1 ms")
                                     .arg(view->deadlineAtMs > 0
                                              ? qMax<qint64>(0, resultAtMs
                                                                    - view->deadlineAtMs)
                                              : durationExceeded
                                                ? rawDuration - timeoutMs : 0)));
    }
    if (explicitTimeout || durationExceeded || rawLate) {
        appendReason(view->reasons,
                     reasonEntry(QStringLiteral("CAPTURE_TIMEOUT"),
                                 QStringLiteral("timeout"),
                                 timedOutMessage(timeoutMs, rawDuration)));
    }
    if (imageMissing) {
        appendReason(view->reasons,
                     reasonEntry(QStringLiteral("MISSING_FRAME"),
                                 QStringLiteral("missing"),
                                 QStringLiteral("采集结果缺少图像")));
    }
    if (!captureOk) {
        appendReason(view->reasons,
                     reasonEntry(QStringLiteral("CAPTURE_FAILED"),
                                 QStringLiteral("capture"),
                                 errorText.isEmpty()
                                     ? QStringLiteral("相机采集失败")
                                     : errorText));
    }
    if (!captureValid && view->reasons.isEmpty()) {
        appendReason(view->reasons,
                     reasonEntry(QStringLiteral("CAPTURE_FAILED"),
                                 QStringLiteral("capture"),
                                 QStringLiteral("采集结果无效")));
    }

    merged.insert(QStringLiteral("ok"), captureValid);
    merged.insert(QStringLiteral("valid"), captureValid);
    merged.insert(QStringLiteral("duplicate"), duplicate);
    merged.insert(QStringLiteral("stale"), stale);
    merged.insert(QStringLiteral("late"), late);
    merged.insert(QStringLiteral("timedOut"), timedOut);
    merged.insert(QStringLiteral("durationMs"), duration);
    merged.insert(QStringLiteral("captureDurationMs"), rawDuration);
    merged.insert(QStringLiteral("resultAtMs"), resultAtMs);
    merged.insert(QStringLiteral("finishedAtMs"), finishedAtMs >= 0
                                                     ? finishedAtMs : resultAtMs);
    merged.insert(QStringLiteral("jobId"), job->jobId);
    merged.insert(QStringLiteral("workpieceId"), job->workpieceId);
    merged.insert(QStringLiteral("attempt"), job->attempt);
    merged.insert(QStringLiteral("view"), view->definition.viewId);
    merged.insert(QStringLiteral("viewId"), view->definition.viewId);
    merged.insert(QStringLiteral("camera"), view->definition.camera);
    merged.insert(QStringLiteral("triggerId"), view->definition.triggerId);
    merged.insert(QStringLiteral("requestId"), view->requestId);

    view->capture = merged;
    view->captureCompletedAtMs = resultAtMs;
    view->completedAtMs = resultAtMs;
    if (timedOut)
        view->timedOut = true;

    if (!captureValid) {
        bumpStat(QStringLiteral("captureResults"));
        if (timedOut)
            bumpStat(QStringLiteral("timeouts"));
        if (late)
            bumpStat(QStringLiteral("lateResponses"));
        bool onlyTiming = true;
        for (const QVariant &entry : std::as_const(view->reasons)) {
            const QString kind = entry.toMap().value(QStringLiteral("kind")).toString();
            if (kind != QStringLiteral("timeout") && kind != QStringLiteral("late")
                    && kind != QStringLiteral("missing")) {
                onlyTiming = false;
                break;
            }
        }
        const QString status =
            onlyTiming && timedOut ? QStringLiteral("timedOut")
                                   : QStringLiteral("failed");
        completeView(*job, *view, status, QStringLiteral("NG"), resultAtMs);
        return {{QStringLiteral("ok"), true},
                {QStringLiteral("accepted"), true},
                {QStringLiteral("valid"), false},
                {QStringLiteral("terminal"), true},
                {QStringLiteral("duplicate"), duplicate},
                {QStringLiteral("late"), late},
                {QStringLiteral("timedOut"), timedOut},
                {QStringLiteral("status"), view->status},
                {QStringLiteral("code"),
                 view->reasons.value(0).toMap()
                     .value(QStringLiteral("code"))},
                {QStringLiteral("view"), viewMap(*job, *view)},
                {QStringLiteral("job"), jobMap(*job)}};
    }

    for (const QString &key : std::as_const(frameKeys))
        job->acceptedFrameOwners.insert(key, view->definition.viewId);
    if (attemptId > 0) {
        const QString attemptKey = QStringLiteral("attempt:%1:%2")
                .arg(view->definition.camera).arg(attemptId);
        job->acceptedAttemptOwners.insert(attemptKey, view->definition.viewId);
    }
    bumpStat(QStringLiteral("captureResults"));

    if (view->definition.scriptRequired) {
        view->status = QStringLiteral("awaitingScript");
        const QVariantMap snapshot = viewMap(*job, *view);
        emit jobUpdated(job->jobId, jobMap(*job));
        return {{QStringLiteral("ok"), true},
                {QStringLiteral("accepted"), true},
                {QStringLiteral("valid"), true},
                {QStringLiteral("terminal"), false},
                {QStringLiteral("status"), view->status},
                {QStringLiteral("view"), snapshot},
                {QStringLiteral("job"), jobMap(*job)}};
    }

    completeView(*job, *view, QStringLiteral("passed"), QStringLiteral("OK"),
                 resultAtMs);
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("accepted"), true},
            {QStringLiteral("valid"), true},
            {QStringLiteral("terminal"), true},
            {QStringLiteral("status"), view->status},
            {QStringLiteral("code"),
             view->reasons.isEmpty()
                 ? QString()
                 : view->reasons.value(0).toMap()
                       .value(QStringLiteral("code"))},
            {QStringLiteral("view"), viewMap(*job, *view)},
            {QStringLiteral("job"), jobMap(*job)}};
}

QString CaptureJobCoordinator::timedOutMessage(int timeoutMs, qint64 duration)
{
    return timeoutMs > 0
            ? QStringLiteral("采集耗时 %1 ms，超过 %2 ms 超时窗口")
                  .arg(duration).arg(timeoutMs)
            : QStringLiteral("采集请求超时");
}

QVariantMap CaptureJobCoordinator::recordScriptResult(
    const QString &jobId, const QString &viewId, bool ok,
    const QVariantMap &result)
{
    setLastError(QString());
    JobRuntime *job = nullptr;
    ViewRuntime *view = nullptr;
    if (!findJobView(jobId, viewId, &job, &view)) {
        const QString message = QStringLiteral("作业或视角不存在");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_OR_VIEW_NOT_FOUND")},
                {QStringLiteral("error"), message}};
    }
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    if (!view->definition.scriptRequired) {
        const QString message = QStringLiteral("该视角未配置必需窗口脚本");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("SCRIPT_NOT_REQUIRED")},
                {QStringLiteral("error"), message},
                {QStringLiteral("view"), viewMap(*job, *view)}};
    }
    if (isTerminalView(view->status)) {
        ++view->ignoredDuplicateCount;
        bumpStat(QStringLiteral("ignoredDuplicates"));
        const QString message = QStringLiteral("脚本结果重复回调已忽略");
        emit anomalyDetected(job->jobId, view->definition.viewId,
                             QStringLiteral("DUPLICATE_SCRIPT_RESULT"), message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("accepted"), false},
                {QStringLiteral("duplicate"), true},
                {QStringLiteral("code"), QStringLiteral("VIEW_ALREADY_FINISHED")},
                {QStringLiteral("error"), message},
                {QStringLiteral("view"), viewMap(*job, *view)}};
    }
    if (job->status == QStringLiteral("configured")) {
        const QString message = QStringLiteral("作业尚未开始");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_NOT_STARTED")},
                {QStringLiteral("error"), message}};
    }
    if (job->finished || job->status == QStringLiteral("cancelled")) {
        const QString message = QStringLiteral("作业已经结束，脚本结果被忽略");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_FINISHED")},
                {QStringLiteral("error"), message}};
    }
    if (view->status != QStringLiteral("awaitingScript")) {
        const QString code = view->status == QStringLiteral("dispatched")
                ? QStringLiteral("CAPTURE_NOT_READY")
                : QStringLiteral("VIEW_NOT_DISPATCHED");
        const QString message = view->status == QStringLiteral("dispatched")
                ? QStringLiteral("采集结果尚未到齐，不能提交脚本结果")
                : QStringLiteral("视角尚未派发，不能提交脚本结果");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), code},
                {QStringLiteral("error"), message},
                {QStringLiteral("view"), viewMap(*job, *view)}};
    }

    const QVariantMap cleanResult = sanitizedMap(result);
    const QVariantMap resultContext =
        result.value(QStringLiteral("context")).toMap();
    QVariantMap mismatch = correlationMismatch(
        result, QStringLiteral("scriptResult"), job->jobId, job->workpieceId,
        view->requestId, view->definition.viewId, view->definition.camera,
        view->definition.triggerId);
    if (mismatch.isEmpty()) {
        mismatch = correlationMismatch(
            resultContext, QStringLiteral("scriptResult.context"), job->jobId,
            job->workpieceId, view->requestId, view->definition.viewId,
            view->definition.camera, view->definition.triggerId);
    }
    const qint64 completedAtMs =
        qMax(view->dispatchedAtMs,
             signedValue(cleanResult, QStringLiteral("completedAtMs"),
                         signedValue(cleanResult, QStringLiteral("finishedAtMs"),
                                     signedValue(cleanResult,
                                                 QStringLiteral("scriptCompletedAtMs"),
                                                 now))));
    const bool executionOk =
        ok && cleanResult.value(QStringLiteral("ok"), true).toBool();
    const QString rawVerdict =
        trimmedString(cleanResult, QStringLiteral("verdict"));
    const QString verdict = normalizedStatusVerdict(executionOk, rawVerdict);
    const QString errorText =
        trimmedString(cleanResult, QStringLiteral("error"));
    const bool scriptTimedOut =
        view->deadlineAtMs > 0 && completedAtMs > view->deadlineAtMs;
    const bool scriptPassed =
        executionOk && verdict == QStringLiteral("OK")
        && mismatch.isEmpty() && !scriptTimedOut;

    if (!mismatch.isEmpty())
        appendReason(view->reasons, mismatch);
    if (!executionOk) {
        appendReason(view->reasons,
                     reasonEntry(QStringLiteral("SCRIPT_FAILED"),
                                 QStringLiteral("script"),
                                 errorText.isEmpty()
                                     ? QStringLiteral("窗口脚本执行失败")
                                     : errorText));
    } else if (verdict != QStringLiteral("OK")) {
        appendReason(view->reasons,
                     reasonEntry(QStringLiteral("SCRIPT_NG"),
                                 QStringLiteral("script"),
                                 QStringLiteral("窗口脚本判定为 %1").arg(verdict)));
    }
    if (scriptTimedOut) {
        appendReason(view->reasons,
                     reasonEntry(QStringLiteral("SCRIPT_TIMEOUT"),
                                 QStringLiteral("timeout"),
                                 QStringLiteral("窗口脚本完成时间晚于截止时间")));
    }

    QVariantMap script{
        {QStringLiteral("ok"), scriptPassed},
        {QStringLiteral("executionOk"), executionOk},
        {QStringLiteral("verdict"), verdict},
        {QStringLiteral("error"), errorText},
        {QStringLiteral("completedAtMs"), completedAtMs},
        {QStringLiteral("scriptIndex"), view->definition.scriptIndex},
        {QStringLiteral("scriptName"), view->definition.scriptName},
        {QStringLiteral("result"),
         sanitizedMap(cleanResult.value(QStringLiteral("result")).toMap())}
    };
    for (const QString &key : {QStringLiteral("imagePath"),
                               QStringLiteral("resultImageUrl"),
                               QStringLiteral("durationMs")}) {
        if (cleanResult.contains(key))
            script.insert(key, cleanResult.value(key));
    }
    view->script = script;
    view->scriptCompletedAtMs = completedAtMs;
    view->completedAtMs = completedAtMs;
    if (scriptTimedOut)
        view->timedOut = true;
    bumpStat(QStringLiteral("scriptResults"));
    if (scriptTimedOut)
        bumpStat(QStringLiteral("timeouts"));

    const QString status = scriptPassed
            ? QStringLiteral("passed")
            : (mismatch.isEmpty() && !executionOk
               ? QStringLiteral("failed")
               : (scriptTimedOut ? QStringLiteral("timedOut")
                                 : QStringLiteral("failed")));
    completeView(*job, *view, status, verdict, completedAtMs);
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("accepted"), true},
            {QStringLiteral("valid"), scriptPassed},
            {QStringLiteral("terminal"), true},
            {QStringLiteral("status"), view->status},
            {QStringLiteral("verdict"), verdict},
            {QStringLiteral("code"),
             view->reasons.isEmpty()
                 ? QString()
                 : view->reasons.value(0).toMap()
                       .value(QStringLiteral("code"))},
            {QStringLiteral("view"), viewMap(*job, *view)},
            {QStringLiteral("job"), jobMap(*job)}};
}

void CaptureJobCoordinator::completeView(JobRuntime &job, ViewRuntime &view,
                                         const QString &status,
                                         const QString &verdict,
                                         qint64 completedAtMs)
{
    view.status = status;
    view.completedAtMs = completedAtMs;
    if (status == QStringLiteral("timedOut"))
        view.timedOut = true;
    view.script.insert(QStringLiteral("verdict"), verdict);
    emit viewResultRecorded(job.jobId, view.definition.viewId,
                            viewMap(job, view));

    if (view.definition.required && status != QStringLiteral("passed")
            && job.failurePolicy == QStringLiteral("stop")) {
        skipRemainingViews(job, QStringLiteral("SKIPPED_AFTER_FAILURE"),
                           QStringLiteral("必需视角失败后停止后续采集"),
                           QStringLiteral("skipped"), completedAtMs);
    } else if (job.mode == QStringLiteral("serial")) {
        dispatchNextSerialView(job, completedAtMs);
    }

    emit jobUpdated(job.jobId, jobMap(job));
    updateReadiness(job, completedAtMs);
}

void CaptureJobCoordinator::updateReadiness(JobRuntime &job, qint64 nowMs)
{
    if (job.finished || job.status == QStringLiteral("ready")
            || job.status == QStringLiteral("configured")
            || job.status == QStringLiteral("cancelled")) {
        return;
    }
    bool requiredResolved = true;
    bool requiredPassed = true;
    for (const QString &viewId : std::as_const(job.viewOrder)) {
        const ViewRuntime &view = job.views.value(viewId);
        if (!view.definition.required)
            continue;
        if (!isTerminalView(view.status)) {
            requiredResolved = false;
            requiredPassed = false;
            break;
        }
        if (view.status != QStringLiteral("passed"))
            requiredPassed = false;
    }
    if (!requiredResolved)
        return;

    job.status = QStringLiteral("ready");
    job.verdictReadyEmitted = true;
    emit verdictReady(job.jobId, jobMap(job));
    if (!job.autoFinalize)
        return;
    submitVerdictInternal(
        job, requiredPassed,
        {{QStringLiteral("source"), QStringLiteral("autoFinalize")},
         {QStringLiteral("message"),
          requiredPassed ? QStringLiteral("全部必需视角已通过")
                         : QStringLiteral("必需视角存在失败、缺失或超时")}},
        nowMs);
}

QVariantList CaptureJobCoordinator::missingRequiredViews(const QString &jobId) const
{
    const auto found = m_jobs.constFind(jobId.trimmed());
    if (found == m_jobs.constEnd())
        return {};
    QVariantList missing;
    for (const QString &viewId : found->viewOrder) {
        const ViewRuntime &view = found->views.value(viewId);
        if (!view.definition.required || isTerminalView(view.status))
            continue;
        missing.append(QVariantMap{
            {QStringLiteral("view"), viewId},
            {QStringLiteral("viewId"), viewId},
            {QStringLiteral("camera"), view.definition.camera},
            {QStringLiteral("triggerId"), view.definition.triggerId},
            {QStringLiteral("status"), view.status}
        });
    }
    return missing;
}

QVariantMap CaptureJobCoordinator::submitVerdictInternal(
    JobRuntime &job, bool ok, const QVariantMap &detail, qint64 nowMs)
{
    bool requiredPassed = true;
    for (const QString &viewId : std::as_const(job.viewOrder)) {
        const ViewRuntime &view = job.views.value(viewId);
        if (view.definition.required && view.status != QStringLiteral("passed")) {
            requiredPassed = false;
            break;
        }
    }
    if (ok && !requiredPassed) {
        const QString message = QStringLiteral("必需视角未全部通过，不能判定 OK");
        emit verdictRejected(job.jobId, QStringLiteral("REQUIRED_VIEW_FAILED"),
                             message, missingRequiredViews(job.jobId));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("REQUIRED_VIEW_FAILED")},
                {QStringLiteral("error"), message}};
    }

    job.status = ok ? QStringLiteral("passed") : QStringLiteral("failed");
    job.finished = true;
    job.completedAtMs = nowMs;
    job.verdictDetail = sanitizedMap(detail);
    job.detail = trimmedString(job.verdictDetail, QStringLiteral("message"));
    job.productionEmitted = false;
    job.stationEmitted = false;

    QVariantMap result = jobMap(job);
    result.insert(QStringLiteral("ok"), ok);
    result.insert(QStringLiteral("verdict"), ok ? QStringLiteral("OK")
                                                : QStringLiteral("NG"));
    result.insert(QStringLiteral("detail"), job.detail);
    result.insert(QStringLiteral("verdictDetail"), job.verdictDetail);
    setLastResult(result);
    bumpStat(QStringLiteral("verdicts"));
    emit jobUpdated(job.jobId, result);
    emit jobCompleted(job.jobId, ok, result);
    emitProductionRecords(job);
    emitStationResult(job);
    emit jobFinished(job.jobId, result);
    emit jobsChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("accepted"), true},
            {QStringLiteral("passed"), ok},
            {QStringLiteral("verdict"), ok ? QStringLiteral("OK")
                                            : QStringLiteral("NG")},
            {QStringLiteral("job"), result},
            {QStringLiteral("stationPayload"), stationPayloadFor(job)},
            {QStringLiteral("productionRecords"), productionRecordsFor(job)}};
}

QVariantMap CaptureJobCoordinator::submitVerdict(const QString &jobId, bool ok,
                                                 const QVariantMap &detail)
{
    setLastError(QString());
    auto found = m_jobs.find(jobId.trimmed());
    if (found == m_jobs.end()) {
        const QString message = QStringLiteral("作业不存在");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_NOT_FOUND")},
                {QStringLiteral("error"), message}};
    }
    JobRuntime &job = *found;
    if (isTerminalStatus(job.status)) {
        const bool same = (job.status == QStringLiteral("passed") && ok)
                || (job.status == QStringLiteral("failed") && !ok);
        if (same) {
            return {{QStringLiteral("ok"), true},
                    {QStringLiteral("accepted"), false},
                    {QStringLiteral("duplicate"), true},
                    {QStringLiteral("job"), jobMap(job)}};
        }
        const QString message = QStringLiteral("作业已经结束");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("accepted"), false},
                {QStringLiteral("alreadyCompleted"), true},
                {QStringLiteral("code"), QStringLiteral("JOB_ALREADY_FINISHED")},
                {QStringLiteral("error"), message},
                {QStringLiteral("job"), jobMap(job)}};
    }
    const QVariantList missing = missingRequiredViews(job.jobId);
    if (job.status != QStringLiteral("ready") || !missing.isEmpty()) {
        const QString message = missing.isEmpty()
                ? QStringLiteral("必需视角尚未全部到齐，暂不能判定")
                : QStringLiteral("仍有 %1 个必需视角未完成").arg(missing.size());
        setLastError(message);
        emit verdictRejected(job.jobId, QStringLiteral("VERDICT_NOT_READY"),
                             message, missing);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("VERDICT_NOT_READY")},
                {QStringLiteral("error"), message},
                {QStringLiteral("missingRequiredViews"), missing},
                {QStringLiteral("job"), jobMap(job)}};
    }
    bool requiredPassed = true;
    for (const QString &viewId : std::as_const(job.viewOrder)) {
        const ViewRuntime &view = job.views.value(viewId);
        if (view.definition.required
                && view.status != QStringLiteral("passed")) {
            requiredPassed = false;
            break;
        }
    }
    if (ok && !requiredPassed) {
        const QVariantList reasons = aggregateReasons(job);
        const QString message = QStringLiteral("必需视角存在失败、缺失或超时，不能判定 OK");
        setLastError(message);
        emit verdictRejected(job.jobId, QStringLiteral("REQUIRED_VIEW_FAILED"),
                             message, {});
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("REQUIRED_VIEW_FAILED")},
                {QStringLiteral("error"), message},
                {QStringLiteral("reasons"), reasons},
                {QStringLiteral("job"), jobMap(job)}};
    }
    return submitVerdictInternal(job, ok, detail,
                                 QDateTime::currentMSecsSinceEpoch());
}

QVariantMap CaptureJobCoordinator::finalizeJob(const QString &jobId,
                                               const QVariantMap &detail)
{
    const QVariantMap snapshot = job(jobId);
    if (snapshot.isEmpty())
        return submitVerdict(jobId, false, detail);
    if (snapshot.value(QStringLiteral("status")).toString()
            != QStringLiteral("ready")) {
        return submitVerdict(jobId,
                             snapshot.value(QStringLiteral("suggestedOk")).toBool(),
                             detail);
    }
    return submitVerdict(jobId,
                         snapshot.value(QStringLiteral("suggestedOk")).toBool(),
                         detail);
}

QVariantMap CaptureJobCoordinator::checkTimeouts(qint64 nowMs)
{
    setLastError(QString());
    const qint64 now = nowMs >= 0 ? nowMs : QDateTime::currentMSecsSinceEpoch();
    QVariantList timedOutViews;
    QVariantList timedOutJobs;
    const QStringList jobIds = m_jobOrder;
    for (const QString &jobId : jobIds) {
        auto found = m_jobs.find(jobId);
        if (found == m_jobs.end() || found->finished
                || found->status == QStringLiteral("configured")
                || found->status == QStringLiteral("cancelled")) {
            continue;
        }
        JobRuntime &job = *found;
        if (job.deadlineAtMs > 0 && now >= job.deadlineAtMs) {
            finishTimedOutJob(
                job, now,
                QStringLiteral("作业在 %1 ms 内未完成全部必需视角")
                    .arg(job.timeoutMs));
            timedOutJobs.append(jobMap(job));
            continue;
        }
        QStringList dueViews;
        for (const QString &viewId : std::as_const(job.viewOrder)) {
            const ViewRuntime &view = job.views.value(viewId);
            if ((view.status == QStringLiteral("dispatched")
                 || view.status == QStringLiteral("awaitingScript"))
                    && view.deadlineAtMs > 0 && now >= view.deadlineAtMs) {
                dueViews.append(viewId);
            }
        }
        for (const QString &viewId : std::as_const(dueViews)) {
            if (job.finished)
                break;
            auto viewFound = job.views.find(viewId);
            if (viewFound == job.views.end()
                    || isTerminalView(viewFound->status)) {
                continue;
            }
            ViewRuntime &view = *viewFound;
            const bool awaitingScript =
                view.status == QStringLiteral("awaitingScript");
            view.timedOut = true;
            if (awaitingScript) {
                appendReason(view.reasons,
                             reasonEntry(QStringLiteral("SCRIPT_TIMEOUT"),
                                         QStringLiteral("timeout"),
                                         QStringLiteral("窗口脚本在截止时间前未返回结果")));
            } else {
                appendReason(view.reasons,
                             reasonEntry(QStringLiteral("MISSING_FRAME"),
                                         QStringLiteral("missing"),
                                         QStringLiteral("视角 %1 在截止时间前未返回图像")
                                             .arg(viewId)));
                appendReason(view.reasons,
                             reasonEntry(QStringLiteral("CAPTURE_TIMEOUT"),
                                         QStringLiteral("timeout"),
                                         QStringLiteral("采集请求超时")));
            }
            bumpStat(QStringLiteral("timeouts"));
            const QString status = QStringLiteral("timedOut");
            completeView(job, view, status, QStringLiteral("NG"),
                         view.deadlineAtMs);
            timedOutViews.append(QVariantMap{
                {QStringLiteral("jobId"), job.jobId},
                {QStringLiteral("workpieceId"), job.workpieceId},
                {QStringLiteral("attempt"), job.attempt},
                {QStringLiteral("view"), viewId},
                {QStringLiteral("viewId"), viewId},
                {QStringLiteral("camera"), view.definition.camera},
                {QStringLiteral("triggerId"), view.definition.triggerId},
                {QStringLiteral("status"), status},
                {QStringLiteral("reason"),
                 awaitingScript ? QStringLiteral("SCRIPT_TIMEOUT")
                                : QStringLiteral("MISSING_FRAME")}
            });
        }
    }
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("nowMs"), now},
            {QStringLiteral("views"), timedOutViews},
            {QStringLiteral("jobs"), timedOutJobs}};
}

void CaptureJobCoordinator::finishTimedOutJob(JobRuntime &job, qint64 nowMs,
                                              const QString &reason)
{
    for (const QString &viewId : std::as_const(job.viewOrder)) {
        auto found = job.views.find(viewId);
        if (found == job.views.end() || isTerminalView(found->status))
            continue;
        ViewRuntime &view = *found;
        view.status = QStringLiteral("timedOut");
        view.completedAtMs = nowMs;
        view.timedOut = true;
        appendReason(view.reasons,
                     reasonEntry(QStringLiteral("JOB_TIMEOUT"),
                                 QStringLiteral("timeout"), reason));
        if (!view.capture.value(QStringLiteral("valid"), false).toBool()) {
            appendReason(view.reasons,
                         reasonEntry(QStringLiteral("MISSING_FRAME"),
                                     QStringLiteral("missing"),
                                     QStringLiteral("作业超时时仍缺少该视角图像")));
        }
        emit viewResultRecorded(job.jobId, viewId, viewMap(job, view));
    }
    job.status = QStringLiteral("timedOut");
    job.finished = true;
    job.completedAtMs = nowMs;
    job.detail = reason;
    job.verdictDetail = QVariantMap{{QStringLiteral("source"),
                                     QStringLiteral("jobTimeout")},
                                    {QStringLiteral("message"), reason}};
    job.productionEmitted = false;
    job.stationEmitted = false;
    QVariantMap result = jobMap(job);
    result.insert(QStringLiteral("ok"), false);
    result.insert(QStringLiteral("verdict"), QStringLiteral("NG"));
    result.insert(QStringLiteral("timedOut"), true);
    result.insert(QStringLiteral("detail"), reason);
    setLastResult(result);
    bumpStat(QStringLiteral("timeouts"));
    emit jobUpdated(job.jobId, result);
    emit jobTimedOut(job.jobId, result);
    emitProductionRecords(job);
    emitStationResult(job);
    emit jobFinished(job.jobId, result);
    emit jobsChanged();
}

QVariantMap CaptureJobCoordinator::cancelJob(const QString &jobId,
                                             const QString &reason)
{
    setLastError(QString());
    auto found = m_jobs.find(jobId.trimmed());
    if (found == m_jobs.end()) {
        const QString message = QStringLiteral("作业不存在");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_NOT_FOUND")},
                {QStringLiteral("error"), message}};
    }
    JobRuntime &job = *found;
    if (job.status == QStringLiteral("cancelled")) {
        return {{QStringLiteral("ok"), true},
                {QStringLiteral("accepted"), false},
                {QStringLiteral("duplicate"), true},
                {QStringLiteral("job"), jobMap(job)}};
    }
    if (isTerminalStatus(job.status)) {
        const QString message = QStringLiteral("作业已经结束");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("accepted"), false},
                {QStringLiteral("alreadyCompleted"), true},
                {QStringLiteral("code"), QStringLiteral("JOB_ALREADY_FINISHED")},
                {QStringLiteral("error"), message},
                {QStringLiteral("job"), jobMap(job)}};
    }
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    const QString normalizedReason =
        reason.trimmed().isEmpty() ? QStringLiteral("操作员取消采集作业")
                                   : reason.trimmed();
    skipRemainingViews(job, QStringLiteral("JOB_CANCELLED"), normalizedReason,
                       QStringLiteral("cancelled"), now);
    job.status = QStringLiteral("cancelled");
    job.finished = true;
    job.completedAtMs = now;
    job.detail = normalizedReason;
    job.verdictDetail = QVariantMap{{QStringLiteral("source"),
                                     QStringLiteral("cancel")},
                                    {QStringLiteral("message"), normalizedReason}};
    job.productionEmitted = false;
    job.stationEmitted = false;
    QVariantMap result = jobMap(job);
    result.insert(QStringLiteral("ok"), false);
    result.insert(QStringLiteral("verdict"), QStringLiteral("CANCELLED"));
    result.insert(QStringLiteral("aborted"), true);
    result.insert(QStringLiteral("detail"), normalizedReason);
    setLastResult(result);
    bumpStat(QStringLiteral("cancellations"));
    emit jobUpdated(job.jobId, result);
    emit jobCancelled(job.jobId, result);
    emitStationResult(job);
    emit jobFinished(job.jobId, result);
    emit jobsChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("accepted"), true},
            {QStringLiteral("job"), result},
            {QStringLiteral("stationPayload"), stationPayloadFor(job)}};
}

void CaptureJobCoordinator::archiveAttempt(JobRuntime &job)
{
    job.attemptHistory.append(attemptSnapshot(job));
    while (job.attemptHistory.size() > kMaxAttemptHistory)
        job.attemptHistory.removeFirst();
}

QVariantMap CaptureJobCoordinator::retryJob(const QString &jobId, bool autoStart,
                                            qint64 nowMs)
{
    setLastError(QString());
    auto found = m_jobs.find(jobId.trimmed());
    if (found == m_jobs.end()) {
        const QString message = QStringLiteral("作业不存在");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_NOT_FOUND")},
                {QStringLiteral("error"), message}};
    }
    JobRuntime &job = *found;
    if (!isTerminalStatus(job.status)) {
        const QString message = QStringLiteral("活动作业不能重试，请先取消或等待结束");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_ACTIVE")},
                {QStringLiteral("error"), message},
                {QStringLiteral("job"), jobMap(job)}};
    }
    if (job.status == QStringLiteral("passed")) {
        const QString message = QStringLiteral("已通过作业不能直接重试，新工件请创建新作业");
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("JOB_PASSED")},
                {QStringLiteral("error"), message},
                {QStringLiteral("job"), jobMap(job)}};
    }

    const qint64 now = nowMs >= 0 ? nowMs : QDateTime::currentMSecsSinceEpoch();
    archiveAttempt(job);
    resetAttempt(job, job.attempt + 1, now);
    bumpStat(QStringLiteral("retries"));
    QVariantMap result{{QStringLiteral("ok"), true},
                       {QStringLiteral("attempt"), job.attempt},
                       {QStringLiteral("job"), jobMap(job)}};
    if (autoStart) {
        const QVariantMap started = startCurrentAttempt(job, now);
        result.insert(QStringLiteral("job"), started.value(QStringLiteral("job")));
        result.insert(QStringLiteral("dispatches"),
                      started.value(QStringLiteral("dispatches")));
    } else {
        emit jobUpdated(job.jobId, jobMap(job));
        emit jobsChanged();
    }
    return result;
}

QVariantList CaptureJobCoordinator::aggregateReasons(const JobRuntime &job) const
{
    QVariantList result;
    for (const QString &viewId : job.viewOrder) {
        const ViewRuntime &view = job.views.value(viewId);
        for (const QVariant &entry : view.reasons) {
            QVariantMap reason = entry.toMap();
            reason.insert(QStringLiteral("jobId"), job.jobId);
            reason.insert(QStringLiteral("workpieceId"), job.workpieceId);
            reason.insert(QStringLiteral("attempt"), job.attempt);
            reason.insert(QStringLiteral("view"), viewId);
            reason.insert(QStringLiteral("viewId"), viewId);
            reason.insert(QStringLiteral("camera"), view.definition.camera);
            reason.insert(QStringLiteral("triggerId"), view.definition.triggerId);
            reason.insert(QStringLiteral("required"), view.definition.required);
            reason.insert(QStringLiteral("blocking"),
                          view.definition.required
                              && reason.value(QStringLiteral("blocking"), true).toBool());
            result.append(reason);
        }
    }
    return result;
}

QVariantMap CaptureJobCoordinator::countsMap(const JobRuntime &job) const
{
    QVariantMap counts{
        {QStringLiteral("total"), job.views.size()},
        {QStringLiteral("required"), 0},
        {QStringLiteral("pending"), 0},
        {QStringLiteral("dispatched"), 0},
        {QStringLiteral("awaitingScript"), 0},
        {QStringLiteral("passed"), 0},
        {QStringLiteral("failed"), 0},
        {QStringLiteral("timedOut"), 0},
        {QStringLiteral("cancelled"), 0},
        {QStringLiteral("skipped"), 0}
    };
    for (const QString &viewId : job.viewOrder) {
        const ViewRuntime &view = job.views.value(viewId);
        if (view.definition.required)
            counts[QStringLiteral("required")] =
                counts.value(QStringLiteral("required")).toInt() + 1;
        counts[view.status] = counts.value(view.status, 0).toInt() + 1;
    }
    return counts;
}

QVariantMap CaptureJobCoordinator::viewMap(const JobRuntime &job,
                                           const ViewRuntime &view) const
{
    QVariantMap primaryReason;
    if (!view.reasons.isEmpty()) {
        primaryReason = view.reasons.first().toMap();
        for (const QVariant &entry : view.reasons) {
            if (entry.toMap().value(QStringLiteral("blocking"), true).toBool()) {
                primaryReason = entry.toMap();
                break;
            }
        }
    }
    QStringList errors = blockingReasonTexts(view.reasons);
    const bool passed = view.status == QStringLiteral("passed");
    const bool terminal = isTerminalView(view.status);
    QString verdict;
    if (passed)
        verdict = QStringLiteral("OK");
    else if (view.status == QStringLiteral("failed")
             || view.status == QStringLiteral("timedOut"))
        verdict = QStringLiteral("NG");

    return {
        {QStringLiteral("jobId"), job.jobId},
        {QStringLiteral("workpieceId"), job.workpieceId},
        {QStringLiteral("attempt"), job.attempt},
        {QStringLiteral("view"), view.definition.viewId},
        {QStringLiteral("viewId"), view.definition.viewId},
        {QStringLiteral("camera"), view.definition.camera},
        {QStringLiteral("triggerId"), view.definition.triggerId},
        {QStringLiteral("requestId"), view.requestId},
        {QStringLiteral("required"), view.definition.required},
        {QStringLiteral("scriptRequired"), view.definition.scriptRequired},
        {QStringLiteral("scriptIndex"), view.definition.scriptIndex},
        {QStringLiteral("scriptName"), view.definition.scriptName},
        {QStringLiteral("metadata"), view.definition.metadata},
        {QStringLiteral("status"), view.status},
        {QStringLiteral("terminal"), terminal},
        {QStringLiteral("ok"), passed},
        {QStringLiteral("verdict"), verdict},
        {QStringLiteral("dispatched"), view.dispatchedAtMs > 0},
        {QStringLiteral("dispatchedAtMs"), view.dispatchedAtMs},
        {QStringLiteral("deadlineAtMs"), view.deadlineAtMs},
        {QStringLiteral("captureCompletedAtMs"), view.captureCompletedAtMs},
        {QStringLiteral("scriptCompletedAtMs"), view.scriptCompletedAtMs},
        {QStringLiteral("completedAtMs"), view.completedAtMs},
        {QStringLiteral("timeoutMs"), view.definition.timeoutMs},
        {QStringLiteral("capture"), view.capture},
        {QStringLiteral("script"), view.script},
        {QStringLiteral("reasons"), view.reasons},
        {QStringLiteral("primaryReason"), primaryReason},
        {QStringLiteral("primaryReasonCode"),
         primaryReason.value(QStringLiteral("code"))},
        {QStringLiteral("primaryReasonText"),
         primaryReason.value(QStringLiteral("message"))},
        {QStringLiteral("error"), errors.join(QStringLiteral("；"))},
        {QStringLiteral("imagePath"),
         firstText({view.capture.value(QStringLiteral("imagePath")).toString(),
                    view.script.value(QStringLiteral("imagePath")).toString()})},
        {QStringLiteral("resultImageUrl"),
         view.script.value(QStringLiteral("resultImageUrl")).toString()},
        {QStringLiteral("late"),
         view.capture.value(QStringLiteral("late"), false).toBool()
             || !view.lateEvidence.isEmpty()},
        {QStringLiteral("timedOut"), view.timedOut},
        {QStringLiteral("lateEvidence"), view.lateEvidence},
        {QStringLiteral("ignoredDuplicateCount"), view.ignoredDuplicateCount}
    };
}

QVariantMap CaptureJobCoordinator::attemptSnapshot(const JobRuntime &job) const
{
    return jobMap(job, false);
}

QVariantMap CaptureJobCoordinator::jobMap(const JobRuntime &job,
                                          bool includeHistory) const
{
    QVariantList views;
    int requiredTotal = 0;
    int requiredResolved = 0;
    int requiredPassed = 0;
    for (const QString &viewId : job.viewOrder) {
        const ViewRuntime &view = job.views.value(viewId);
        views.append(viewMap(job, view));
        if (!view.definition.required)
            continue;
        ++requiredTotal;
        if (isTerminalView(view.status)) {
            ++requiredResolved;
            if (view.status == QStringLiteral("passed"))
                ++requiredPassed;
        }
    }
    const QVariantList reasons = aggregateReasons(job);
    const QStringList blockingReasons = blockingReasonTexts(reasons);
    const bool requiredReady =
        requiredTotal > 0 && requiredResolved == requiredTotal;
    const bool suggestedOk = requiredReady && requiredPassed == requiredTotal;
    const bool terminal = isTerminalStatus(job.status);
    QString verdict;
    if (job.status == QStringLiteral("passed"))
        verdict = QStringLiteral("OK");
    else if (job.status == QStringLiteral("failed")
             || job.status == QStringLiteral("timedOut"))
        verdict = QStringLiteral("NG");
    else if (job.status == QStringLiteral("cancelled"))
        verdict = QStringLiteral("CANCELLED");

    bool timedOut = job.status == QStringLiteral("timedOut");
    for (const QString &viewId : job.viewOrder)
        timedOut = timedOut || job.views.value(viewId).timedOut;

    QVariantMap result{
        {QStringLiteral("jobId"), job.jobId},
        {QStringLiteral("workpieceId"), job.workpieceId},
        {QStringLiteral("runId"), job.runId},
        {QStringLiteral("mode"), job.mode},
        {QStringLiteral("failurePolicy"), job.failurePolicy},
        {QStringLiteral("autoFinalize"), job.autoFinalize},
        {QStringLiteral("status"), job.status},
        {QStringLiteral("terminal"), terminal},
        {QStringLiteral("finished"), job.finished},
        {QStringLiteral("attempt"), job.attempt},
        {QStringLiteral("requestPrefix"), job.requestPrefix},
        {QStringLiteral("timeoutMs"), job.timeoutMs},
        {QStringLiteral("createdAtMs"), job.createdAtMs},
        {QStringLiteral("startedAtMs"), job.startedAtMs},
        {QStringLiteral("deadlineAtMs"), job.deadlineAtMs},
        {QStringLiteral("completedAtMs"), job.completedAtMs},
        {QStringLiteral("ok"), job.status == QStringLiteral("passed")},
        {QStringLiteral("verdict"), verdict},
        {QStringLiteral("verdictReady"), requiredReady},
        {QStringLiteral("canJudge"), job.status == QStringLiteral("ready")},
        {QStringLiteral("suggestedOk"), suggestedOk},
        {QStringLiteral("suggestedVerdict"),
         requiredReady ? (suggestedOk ? QStringLiteral("OK") : QStringLiteral("NG"))
                       : QString()},
        {QStringLiteral("requiredTotal"), requiredTotal},
        {QStringLiteral("requiredResolved"), requiredResolved},
        {QStringLiteral("requiredPassed"), requiredPassed},
        {QStringLiteral("timedOut"), timedOut},
        {QStringLiteral("detail"), job.detail},
        {QStringLiteral("verdictDetail"), job.verdictDetail},
        {QStringLiteral("counts"), countsMap(job)},
        {QStringLiteral("views"), views},
        {QStringLiteral("viewOrder"), job.viewOrder},
        {QStringLiteral("dispatches"), job.dispatchLog},
        {QStringLiteral("reasons"), reasons},
        {QStringLiteral("blockingReasons"), blockingReasons},
        {QStringLiteral("missingRequiredViews"), missingRequiredViews(job.jobId)},
        {QStringLiteral("attemptHistory"),
         includeHistory ? QVariant(job.attemptHistory) : QVariant(QVariantList())},
        {QStringLiteral("metadata"), job.metadata}
    };
    return result;
}

QVariantMap CaptureJobCoordinator::stationPayloadFor(const JobRuntime &job) const
{
    const QVariantMap snapshot = jobMap(job);
    const QString status = snapshot.value(QStringLiteral("status")).toString();
    const bool passed = status == QStringLiteral("passed");
    const bool cancelled = status == QStringLiteral("cancelled");
    const QVariantList reasons = snapshot.value(QStringLiteral("blockingReasons")).toList();
    QVariantList previousAttempts;
    for (const QVariant &entry : job.attemptHistory) {
        const QVariantMap attempt = entry.toMap();
        previousAttempts.append(QVariantMap{
            {QStringLiteral("attempt"), attempt.value(QStringLiteral("attempt"))},
            {QStringLiteral("status"), attempt.value(QStringLiteral("status"))},
            {QStringLiteral("verdict"), attempt.value(QStringLiteral("verdict"))},
            {QStringLiteral("completedAtMs"),
             attempt.value(QStringLiteral("completedAtMs"))},
            {QStringLiteral("blockingReasons"),
             attempt.value(QStringLiteral("blockingReasons"))}
        });
    }
    QVariantList compactReasons;
    for (const QVariant &entry : snapshot.value(QStringLiteral("reasons")).toList()) {
        const QVariantMap reason = entry.toMap();
        compactReasons.append(QVariantMap{
            {QStringLiteral("view"), reason.value(QStringLiteral("view"))},
            {QStringLiteral("camera"), reason.value(QStringLiteral("camera"))},
            {QStringLiteral("triggerId"), reason.value(QStringLiteral("triggerId"))},
            {QStringLiteral("code"), reason.value(QStringLiteral("code"))},
            {QStringLiteral("kind"), reason.value(QStringLiteral("kind"))},
            {QStringLiteral("message"), reason.value(QStringLiteral("message"))},
            {QStringLiteral("blocking"), reason.value(QStringLiteral("blocking"))}
        });
    }
    QVariantList viewSummaries;
    for (const QString &viewId : job.viewOrder) {
        const ViewRuntime &view = job.views.value(viewId);
        viewSummaries.append(QVariantMap{
            {QStringLiteral("view"), viewId},
            {QStringLiteral("camera"), view.definition.camera},
            {QStringLiteral("triggerId"), view.definition.triggerId},
            {QStringLiteral("required"), view.definition.required},
            {QStringLiteral("status"), view.status},
            {QStringLiteral("ok"), view.status == QStringLiteral("passed")},
            {QStringLiteral("primaryReason"),
             view.reasons.isEmpty()
                 ? QVariantMap{}
                 : view.reasons.first().toMap()}
        });
    }
    const QString primaryCode = reasons.isEmpty()
            ? (cancelled ? QStringLiteral("CANCELLED")
                         : status == QStringLiteral("passed")
                           ? QString()
                           : status.toUpper())
            : blockingReasonTexts(aggregateReasons(job)).size() > 0
              ? [&]() {
                    const QVariantList all = aggregateReasons(job);
                    for (const QVariant &entry : all) {
                        if (entry.toMap().value(QStringLiteral("blocking"), true).toBool())
                            return entry.toMap().value(QStringLiteral("code")).toString();
                    }
                    return QString();
                }()
              : QString();

    return {
        {QStringLiteral("jobId"), job.jobId},
        {QStringLiteral("workpieceId"), job.workpieceId},
        {QStringLiteral("attempt"), job.attempt},
        {QStringLiteral("status"), status},
        {QStringLiteral("terminal"), isTerminalStatus(status)},
        {QStringLiteral("ok"), passed},
        {QStringLiteral("verdict"), passed ? QStringLiteral("OK")
                                           : (cancelled
                                              ? QStringLiteral("CANCELLED")
                                              : (isTerminalStatus(status)
                                                 ? QStringLiteral("NG") : QString()))},
        {QStringLiteral("aborted"), cancelled},
        {QStringLiteral("timedOut"),
         snapshot.value(QStringLiteral("timedOut")).toBool()},
        {QStringLiteral("failureCode"), primaryCode},
        {QStringLiteral("message"),
         snapshot.value(QStringLiteral("detail")).toString()},
        {QStringLiteral("idempotencyKey"),
         QStringLiteral("capture-job:%1:%2").arg(job.jobId).arg(job.attempt)},
        {QStringLiteral("details"),
         QVariantMap{
             {QStringLiteral("source"), QStringLiteral("capture-job-coordinator")},
             {QStringLiteral("mode"), job.mode},
             {QStringLiteral("attempt"), job.attempt},
             {QStringLiteral("counts"), snapshot.value(QStringLiteral("counts"))},
             {QStringLiteral("views"), viewSummaries},
             {QStringLiteral("reasons"), compactReasons},
             {QStringLiteral("blockingReasons"), reasons},
             {QStringLiteral("missingRequiredViews"),
              snapshot.value(QStringLiteral("missingRequiredViews"))},
             {QStringLiteral("verdictDetail"), job.verdictDetail},
             {QStringLiteral("startedAtMs"), job.startedAtMs},
             {QStringLiteral("completedAtMs"), job.completedAtMs},
             {QStringLiteral("previousAttempts"), previousAttempts},
             {QStringLiteral("requestPrefix"), job.requestPrefix}
         }}
    };
}

QVariantMap CaptureJobCoordinator::productionRecordFor(const JobRuntime &job,
                                                       const ViewRuntime &view,
                                                       int index) const
{
    const QVariantMap viewData = viewMap(job, view);
    const bool passed = view.status == QStringLiteral("passed");
    const QString errorText = viewData.value(QStringLiteral("error")).toString();
    const QVariantList reasons =
        viewData.value(QStringLiteral("reasons")).toList();
    const qint64 measuredAtMs = view.completedAtMs > 0
            ? view.completedAtMs
            : (view.dispatchedAtMs > 0 ? view.dispatchedAtMs : job.createdAtMs);
    const QByteArray identity = QStringLiteral("%1|%2")
            .arg(job.jobId, view.definition.viewId).toUtf8();
    const QString inspectionId = QStringLiteral("capture-job-")
            + QString::fromLatin1(
                QCryptographicHash::hash(identity, QCryptographicHash::Sha1)
                    .toHex().left(24));
    const QString idempotencyKey =
        QStringLiteral("capture-job:%1:%2").arg(job.jobId,
                                                view.definition.viewId);
    const QVariantMap scriptResult =
        view.script.value(QStringLiteral("result")).toMap();
    QVariantMap payload{
        {QStringLiteral("source"), QStringLiteral("capture-job-coordinator")},
        {QStringLiteral("jobId"), job.jobId},
        {QStringLiteral("workpieceId"), job.workpieceId},
        {QStringLiteral("attempt"), job.attempt},
        {QStringLiteral("mode"), job.mode},
        {QStringLiteral("view"), view.definition.viewId},
        {QStringLiteral("viewId"), view.definition.viewId},
        {QStringLiteral("camera"), view.definition.camera},
        {QStringLiteral("triggerId"), view.definition.triggerId},
        {QStringLiteral("requestId"), view.requestId},
        {QStringLiteral("required"), view.definition.required},
        {QStringLiteral("status"), view.status},
        {QStringLiteral("capture"), view.capture},
        {QStringLiteral("script"), view.script},
        {QStringLiteral("reasons"), reasons},
        {QStringLiteral("lateEvidence"), view.lateEvidence},
        {QStringLiteral("jobStatus"), job.status},
        {QStringLiteral("jobSuggestedVerdict"),
         jobMap(job, false).value(QStringLiteral("suggestedVerdict"))},
        {QStringLiteral("previousAttempts"),
         static_cast<int>(job.attemptHistory.size())}
    };
    QVariantMap record{
        {QStringLiteral("idempotencyKey"), idempotencyKey},
        {QStringLiteral("inspectionId"), inspectionId},
        {QStringLiteral("runId"), job.runId},
        {QStringLiteral("jobId"), job.jobId},
        {QStringLiteral("workpieceId"), job.workpieceId},
        {QStringLiteral("pointId"), view.definition.viewId},
        {QStringLiteral("pointIndex"), index},
        {QStringLiteral("cameraId"), view.definition.camera},
        {QStringLiteral("triggerId"), view.definition.triggerId},
        {QStringLiteral("verdict"), passed ? QStringLiteral("OK")
                                           : QStringLiteral("NG")},
        {QStringLiteral("ok"), passed},
        {QStringLiteral("error"), errorText},
        {QStringLiteral("imagePath"),
         viewData.value(QStringLiteral("imagePath")).toString()},
        {QStringLiteral("overlayImagePath"),
         viewData.value(QStringLiteral("resultImageUrl")).toString()},
        {QStringLiteral("measuredAt"), eventIso(measuredAtMs)},
        {QStringLiteral("startedAt"), eventIso(view.dispatchedAtMs)},
        {QStringLiteral("payload"), payload}
    };
    for (const QString &key : {QStringLiteral("serialNumber"),
                               QStringLiteral("batchNumber"),
                               QStringLiteral("machineName"),
                               QStringLiteral("stationName"),
                               QStringLiteral("recipeName"),
                               QStringLiteral("recipeVersion"),
                               QStringLiteral("productCode"),
                               QStringLiteral("operatorId"),
                               QStringLiteral("operatorName")}) {
        record.insert(key, job.productionContext.value(key).toString());
    }
    for (const QString &key : {QStringLiteral("x"), QStringLiteral("y"),
                               QStringLiteral("z")}) {
        if (scriptResult.contains(key))
            record.insert(key, scriptResult.value(key));
    }
    return record;
}

QVariantList CaptureJobCoordinator::productionRecordsFor(const JobRuntime &job) const
{
    QVariantList records;
    int index = 0;
    for (const QString &viewId : job.viewOrder) {
        const ViewRuntime &view = job.views.value(viewId);
        records.append(productionRecordFor(job, view, index++));
    }
    return records;
}

void CaptureJobCoordinator::emitProductionRecords(JobRuntime &job)
{
    if (job.productionEmitted || !job.finished
            || job.status == QStringLiteral("cancelled")) {
        return;
    }
    job.productionEmitted = true;
    int index = 0;
    for (const QString &viewId : job.viewOrder) {
        const ViewRuntime &view = job.views.value(viewId);
        const QVariantMap record = productionRecordFor(job, view, index++);
        const QString key = record.value(QStringLiteral("idempotencyKey")).toString();
        if (!m_accountedProductionKeys.contains(key)) {
            m_accountedProductionKeys.insert(key);
            bumpStat(QStringLiteral("productionRecords"));
        }
        emit productionRecordReady(job.jobId, viewId, record);
    }
}

void CaptureJobCoordinator::emitStationResult(JobRuntime &job)
{
    if (job.stationEmitted || !job.finished)
        return;
    job.stationEmitted = true;
    bumpStat(QStringLiteral("stationPayloads"));
    emit stationResultReady(job.jobId, stationPayloadFor(job));
}

QVariantMap CaptureJobCoordinator::job(const QString &jobId) const
{
    const auto found = m_jobs.constFind(jobId.trimmed());
    return found == m_jobs.constEnd() ? QVariantMap() : jobMap(*found);
}

QVariantMap CaptureJobCoordinator::summary(const QString &jobId) const
{
    const auto found = m_jobs.constFind(jobId.trimmed());
    return found == m_jobs.constEnd() ? QVariantMap() : jobMap(*found, false);
}

bool CaptureJobCoordinator::canJudge(const QString &jobId) const
{
    const auto found = m_jobs.constFind(jobId.trimmed());
    return found != m_jobs.constEnd() && found->status == QStringLiteral("ready");
}

QVariantMap CaptureJobCoordinator::stationHandshakePayload(
    const QString &jobId) const
{
    const auto found = m_jobs.constFind(jobId.trimmed());
    return found == m_jobs.constEnd() ? QVariantMap() : stationPayloadFor(*found);
}

QVariantList CaptureJobCoordinator::productionRecords(const QString &jobId) const
{
    const auto found = m_jobs.constFind(jobId.trimmed());
    return found == m_jobs.constEnd() ? QVariantList()
                                      : productionRecordsFor(*found);
}

QVariantList CaptureJobCoordinator::jobs() const
{
    QVariantList result;
    result.reserve(m_jobOrder.size());
    for (const QString &jobId : m_jobOrder) {
        if (m_jobs.contains(jobId))
            result.append(jobMap(m_jobs.value(jobId)));
    }
    return result;
}

QVariantList CaptureJobCoordinator::activeJobs() const
{
    QVariantList result;
    for (const QString &jobId : m_jobOrder) {
        if (!m_jobs.contains(jobId))
            continue;
        const JobRuntime &job = m_jobs.value(jobId);
        if (!isTerminalStatus(job.status))
            result.append(jobMap(job));
    }
    return result;
}

int CaptureJobCoordinator::activeJobCount() const
{
    int count = 0;
    for (const JobRuntime &job : m_jobs) {
        if (!isTerminalStatus(job.status))
            ++count;
    }
    return count;
}

bool CaptureJobCoordinator::busy() const
{
    for (const JobRuntime &job : m_jobs) {
        if (job.status == QStringLiteral("running"))
            return true;
    }
    return false;
}

bool CaptureJobCoordinator::removeJob(const QString &jobId)
{
    const QString normalized = jobId.trimmed();
    const auto found = m_jobs.constFind(normalized);
    if (found == m_jobs.constEnd() || !isTerminalStatus(found->status))
        return false;
    m_jobs.remove(normalized);
    m_jobOrder.removeAll(normalized);
    emit jobsChanged();
    return true;
}

int CaptureJobCoordinator::clearFinished()
{
    QStringList removed;
    for (const QString &jobId : std::as_const(m_jobOrder)) {
        if (m_jobs.contains(jobId)
                && isTerminalStatus(m_jobs.value(jobId).status)) {
            removed.append(jobId);
        }
    }
    for (const QString &jobId : std::as_const(removed)) {
        m_jobs.remove(jobId);
        m_jobOrder.removeAll(jobId);
    }
    if (!removed.isEmpty())
        emit jobsChanged();
    return removed.size();
}

void CaptureJobCoordinator::pruneHistory()
{
    int terminalCount = 0;
    for (const JobRuntime &job : m_jobs) {
        if (isTerminalStatus(job.status))
            ++terminalCount;
    }
    while (terminalCount > m_historyLimit) {
        QString victim;
        for (const QString &jobId : std::as_const(m_jobOrder)) {
            if (m_jobs.contains(jobId)
                    && isTerminalStatus(m_jobs.value(jobId).status)) {
                victim = jobId;
                break;
            }
        }
        if (victim.isEmpty())
            break;
        m_jobs.remove(victim);
        m_jobOrder.removeAll(victim);
        --terminalCount;
    }
}
