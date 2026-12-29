#include "AcquisitionDiagnostics.h"

#include <QDateTime>
#include <QSet>

#include <algorithm>
#include <cmath>

namespace {
QVariantMap durationSummary(QList<qint64> values)
{
    if (values.isEmpty())
        return {{QStringLiteral("count"), 0},
                {QStringLiteral("averageMs"), 0},
                {QStringLiteral("p95Ms"), 0},
                {QStringLiteral("maxMs"), 0}};
    std::sort(values.begin(), values.end());
    qint64 total = 0;
    for (qint64 value : values)
        total += value;
    const int p95Index = qBound(
        0, static_cast<int>(std::ceil(values.size() * 0.95)) - 1,
        values.size() - 1);
    return {
        {QStringLiteral("count"), values.size()},
        {QStringLiteral("averageMs"), double(total) / values.size()},
        {QStringLiteral("p95Ms"), values.at(p95Index)},
        {QStringLiteral("maxMs"), values.last()}
    };
}

quint64 unsignedValue(const QVariantMap &values, const QString &key)
{
    const QVariant value = values.value(key);
    if (value.metaType().id() == QMetaType::ULongLong)
        return value.toULongLong();
    const qlonglong signedValue = value.toLongLong();
    return signedValue > 0 ? static_cast<quint64>(signedValue) : 0;
}
}

AcquisitionDiagnostics::AcquisitionDiagnostics(QObject *parent)
    : QObject(parent)
{
    m_timer.setInterval(250);
    connect(&m_timer, &QTimer::timeout, this, &AcquisitionDiagnostics::onTimer);
}

QString AcquisitionDiagnostics::attemptKey(quint64 attemptId)
{
    return QString::number(attemptId);
}

qint64 AcquisitionDiagnostics::currentMs()
{
    return QDateTime::currentMSecsSinceEpoch();
}

AcquisitionDiagnostics::CameraPolicy
AcquisitionDiagnostics::normalizedPolicy(const QVariantMap &policy) const
{
    CameraPolicy normalized;
    normalized.timeoutMs = qBound(
        100, policy.value(QStringLiteral("timeoutMs"),
                          normalized.timeoutMs).toInt(), 3600000);
    normalized.staleAfterMs = qBound(
        100, policy.value(QStringLiteral("staleAfterMs"),
                          normalized.staleAfterMs).toInt(), 86400000);
    normalized.recoveryFrames = qBound(
        1, policy.value(QStringLiteral("recoveryFrames"),
                        normalized.recoveryFrames).toInt(), 100);
    normalized.expectedPeriodMs = qBound(
        0, policy.value(QStringLiteral("expectedPeriodMs"),
                        normalized.expectedPeriodMs).toInt(), 3600000);
    return normalized;
}

QVariantMap AcquisitionDiagnostics::policyMap(const CameraPolicy &policy) const
{
    return {
        {QStringLiteral("timeoutMs"), policy.timeoutMs},
        {QStringLiteral("staleAfterMs"), policy.staleAfterMs},
        {QStringLiteral("recoveryFrames"), policy.recoveryFrames},
        {QStringLiteral("expectedPeriodMs"), policy.expectedPeriodMs}
    };
}

QVariantMap AcquisitionDiagnostics::setCameraPolicy(
    const QString &camera, const QVariantMap &policy)
{
    const QString normalizedCamera = camera.trimmed();
    if (normalizedCamera.isEmpty())
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("相机名称不能为空")}};
    CameraRuntime &runtime = m_cameras[normalizedCamera];
    if (!m_cameraOrder.contains(normalizedCamera))
        m_cameraOrder.append(normalizedCamera);
    runtime.policy = normalizedPolicy(policy);
    emit cameraUpdated(normalizedCamera);
    emit diagnosticsChanged();
    updateTimer();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("camera"), normalizedCamera},
            {QStringLiteral("policy"), policyMap(runtime.policy)}};
}

QVariantMap AcquisitionDiagnostics::cameraPolicy(const QString &camera) const
{
    const auto found = m_cameras.constFind(camera);
    if (found == m_cameras.constEnd())
        return {};
    return policyMap(found->policy);
}

void AcquisitionDiagnostics::recordAnomaly(CameraRuntime &runtime,
                                           const QString &kind,
                                           const QString &message,
                                           qint64 atMs)
{
    Attempt anomaly;
    anomaly.camera = QString();
    anomaly.key = kind;
    anomaly.requestedAtMs = atMs >= 0 ? atMs : currentMs();
    anomaly.context = {{QStringLiteral("message"), message}};
    runtime.anomalies.append(anomaly);
    while (runtime.anomalies.size() > 50)
        runtime.anomalies.removeFirst();
}

QVariantMap AcquisitionDiagnostics::recordConnectionState(
    const QString &camera, bool connected, qint64 changedAtMs,
    const QVariantMap &context)
{
    const QString normalizedCamera = camera.trimmed();
    if (normalizedCamera.isEmpty()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("相机名称不能为空")}};
    }
    CameraRuntime &runtime = m_cameras[normalizedCamera];
    if (!m_cameraOrder.contains(normalizedCamera))
        m_cameraOrder.append(normalizedCamera);

    const qint64 timestamp = changedAtMs >= 0 ? changedAtMs : currentMs();
    const QString previousState = runtime.connectionState;
    const QString desiredState = connected
            ? QStringLiteral("connected") : QStringLiteral("disconnected");
    const bool changed = previousState != desiredState;
    QString anomalyKind;
    QString message;
    if (changed) {
        runtime.connectionState = desiredState;
        runtime.lastConnectionChangeAtMs = timestamp;
        if (connected) {
            ++runtime.connectCount;
            runtime.lastConnectedAtMs = timestamp;
            if (runtime.hasConnected) {
                ++runtime.reconnectCount;
                anomalyKind = QStringLiteral("CAMERA_RECONNECTED");
                message = QStringLiteral("相机已重新连接");
            } else {
                runtime.hasConnected = true;
                anomalyKind = QStringLiteral("CAMERA_CONNECTED");
                message = QStringLiteral("相机已连接");
            }
        } else if (previousState == QStringLiteral("connected")) {
            ++runtime.disconnectCount;
            runtime.lastDisconnectedAtMs = timestamp;
            anomalyKind = QStringLiteral("CAMERA_DISCONNECTED");
            const QString reason =
                context.value(QStringLiteral("reason")).toString().trimmed();
            const QString reasonText =
                reason == QStringLiteral("removed")
                    ? QStringLiteral("设备已移除") : reason;
            message = reason.isEmpty()
                    ? QStringLiteral("相机连接已断开")
                    : QStringLiteral("相机连接已断开（%1）").arg(reasonText);
        }
        if (!anomalyKind.isEmpty()) {
            recordAnomaly(runtime, anomalyKind, message, timestamp);
            emit anomalyDetected(normalizedCamera, anomalyKind, message);
        }
        emit cameraUpdated(normalizedCamera);
        emit diagnosticsChanged();
    }

    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("camera"), normalizedCamera},
        {QStringLiteral("connected"), connected},
        {QStringLiteral("changed"), changed},
        {QStringLiteral("previousState"), previousState},
        {QStringLiteral("connectionState"), desiredState},
        {QStringLiteral("transition"),
         QStringLiteral("%1->%2").arg(previousState, desiredState)},
        {QStringLiteral("changedAtMs"), timestamp},
        {QStringLiteral("connectCount"), runtime.connectCount},
        {QStringLiteral("reconnectCount"), runtime.reconnectCount},
        {QStringLiteral("disconnectCount"), runtime.disconnectCount},
        {QStringLiteral("anomalyKind"), anomalyKind},
        {QStringLiteral("context"), context}
    };
}

QVariantMap AcquisitionDiagnostics::recordAttemptStarted(
    const QString &camera, quint64 attemptId, qint64 requestedAtMs,
    const QVariantMap &context)
{
    const QString normalizedCamera = camera.trimmed();
    if (normalizedCamera.isEmpty() || attemptId == 0)
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("采集标识无效")}};
    CameraRuntime &runtime = m_cameras[normalizedCamera];
    if (!m_cameraOrder.contains(normalizedCamera))
        m_cameraOrder.append(normalizedCamera);
    const QString key = attemptKey(attemptId);
    if (runtime.inflight.contains(key)
            || runtime.timedOut.contains(key)) {
        recordAnomaly(runtime, QStringLiteral("DUPLICATE_ATTEMPT"),
                      QStringLiteral("采集请求 %1 重复出现").arg(attemptId));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("duplicate"), true},
                {QStringLiteral("attemptId"), attemptId}};
    }

    Attempt attempt;
    attempt.camera = normalizedCamera;
    attempt.key = key;
    attempt.requestedAtMs = requestedAtMs >= 0 ? requestedAtMs : currentMs();
    attempt.jobId = context.value(QStringLiteral("jobId")).toString().trimmed();
    attempt.context = context;
    runtime.inflight.insert(key, attempt);
    ++runtime.requestCount;
    runtime.lastRequestAtMs = attempt.requestedAtMs;
    if (runtime.firstRequestAtMs <= 0)
        runtime.firstRequestAtMs = attempt.requestedAtMs;
    updateTimer();
    emit cameraUpdated(normalizedCamera);
    emit diagnosticsChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("attemptId"), attemptId},
            {QStringLiteral("camera"), normalizedCamera}};
}

bool AcquisitionDiagnostics::jobHasAllRequiredFrames(const JobRuntime &job) const
{
    for (auto it = job.required.cbegin(); it != job.required.cend(); ++it) {
        if (job.received.value(it.key()) < it.value())
            return false;
    }
    return true;
}

QString AcquisitionDiagnostics::missingFramesText(const JobRuntime &job) const
{
    QStringList missing;
    for (auto it = job.required.cbegin(); it != job.required.cend(); ++it) {
        const int absent = it.value() - job.received.value(it.key());
        if (absent > 0)
            missing.append(QStringLiteral("%1×%2").arg(it.key()).arg(absent));
    }
    return missing.join(QStringLiteral("、"));
}

void AcquisitionDiagnostics::assignFrameToJob(
    const Attempt &attempt, CameraRuntime &runtime,
    const QVariantMap &observation)
{
    QString targetJob = attempt.jobId;
    if (targetJob.isEmpty()) {
        for (const QString &jobId : m_jobOrder) {
            JobRuntime &candidate = m_jobs[jobId];
            if (candidate.status != QStringLiteral("waiting")
                    || !candidate.required.contains(attempt.camera)
                    || candidate.received.value(attempt.camera)
                        >= candidate.required.value(attempt.camera)) {
                continue;
            }
            targetJob = jobId;
            break;
        }
    }
    if (targetJob.isEmpty() || !m_jobs.contains(targetJob))
        return;
    JobRuntime &job = m_jobs[targetJob];
    if (job.status != QStringLiteral("waiting")
            || !job.required.contains(attempt.camera)
            || job.received.value(attempt.camera)
                >= job.required.value(attempt.camera)) {
        return;
    }

    ++job.received[attempt.camera];
    job.frames.append(QVariantMap{
        {QStringLiteral("camera"), attempt.camera},
        {QStringLiteral("attemptId"), attempt.key.toULongLong()},
        {QStringLiteral("frameSequence"),
         unsignedValue(observation, QStringLiteral("frameSequence"))},
        {QStringLiteral("captureSequence"),
         unsignedValue(observation, QStringLiteral("captureSequence"))},
        {QStringLiteral("capturedAtMs"),
         observation.value(QStringLiteral("capturedAtMs")).toLongLong()},
        {QStringLiteral("durationMs"),
         observation.value(QStringLiteral("captureDurationMs")).toLongLong()}
    });
    if (jobHasAllRequiredFrames(job)) {
        job.status = QStringLiteral("ready");
        job.framesCompletedAtMs = currentMs();
        emit jobFramesComplete(targetJob, jobMap(job));
    }
    recordAnomaly(runtime, QStringLiteral("FRAME_ASSIGNED"),
                  QStringLiteral("帧已关联工件 %1").arg(targetJob));
    emit jobUpdated(targetJob);
}

QVariantMap AcquisitionDiagnostics::recordAttemptFinished(
    const QString &camera, quint64 attemptId, const QVariantMap &observation,
    qint64 finishedAtMs)
{
    const QString normalizedCamera = camera.trimmed();
    if (normalizedCamera.isEmpty() || attemptId == 0)
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("采集结果标识无效")}};
    if (!m_cameras.contains(normalizedCamera)) {
        m_cameras.insert(normalizedCamera, CameraRuntime());
        m_cameraOrder.append(normalizedCamera);
    }
    CameraRuntime &runtime = m_cameras[normalizedCamera];
    const QString key = attemptKey(attemptId);
    const qint64 timestamp = finishedAtMs >= 0 ? finishedAtMs : currentMs();
    Attempt attempt;
    bool hadAttempt = false;
    bool timedOutBefore = false;
    if (runtime.timedOut.contains(key)) {
        attempt = runtime.timedOut.take(key);
        hadAttempt = true;
        timedOutBefore = true;
    } else if (runtime.inflight.contains(key)) {
        attempt = runtime.inflight.take(key);
        hadAttempt = true;
    } else {
        attempt.camera = normalizedCamera;
        attempt.key = key;
        attempt.requestedAtMs = timestamp;
    }
    if (!hadAttempt) {
        ++runtime.requestCount;
        if (runtime.firstRequestAtMs <= 0)
            runtime.firstRequestAtMs = attempt.requestedAtMs;
    }

    const QVariantMap mergedContext = observation.value(QStringLiteral("context")).toMap();
    if (attempt.jobId.isEmpty()) {
        attempt.jobId = observation.value(QStringLiteral("jobId")).toString().trimmed();
        if (attempt.jobId.isEmpty())
            attempt.jobId = mergedContext.value(QStringLiteral("jobId")).toString();
    }
    qint64 duration = observation.value(QStringLiteral("captureDurationMs")).toLongLong();
    if (duration < 0)
        duration = qMax<qint64>(0, timestamp - attempt.requestedAtMs);
    const qint64 capturedAt = observation.value(QStringLiteral("capturedAtMs"),
                                                 timestamp).toLongLong();
    const bool captureOk = observation.value(QStringLiteral("ok"), false).toBool();
    const quint64 captureSequence =
        unsignedValue(observation, QStringLiteral("captureSequence"));
    const quint64 frameSequence =
        unsignedValue(observation, QStringLiteral("frameSequence"));
    const quint64 triggerSequence =
        unsignedValue(observation, QStringLiteral("triggerSequence"));
    const QString deviceFrameNumber =
        observation.value(QStringLiteral("deviceFrameNumber")).toString().trimmed();

    if (captureSequence > 0) {
        if (runtime.lastCaptureSequence > 0
                && captureSequence > runtime.lastCaptureSequence + 1) {
            const quint64 missing =
                captureSequence - runtime.lastCaptureSequence - 1;
            runtime.droppedCount += missing;
            recordAnomaly(runtime, QStringLiteral("DROPPED_FRAMES"),
                          QStringLiteral("检测到 %1 个采集序号缺口").arg(missing));
            emit anomalyDetected(
                normalizedCamera, QStringLiteral("DROPPED_FRAMES"),
                QStringLiteral("检测到 %1 个采集序号缺口").arg(missing));
        }
        runtime.lastCaptureSequence =
            qMax(runtime.lastCaptureSequence, captureSequence);
    }
    if (triggerSequence > 0) {
        if (runtime.lastTriggerSequence > 0
                && triggerSequence > runtime.lastTriggerSequence + 1) {
            const quint64 missing =
                triggerSequence - runtime.lastTriggerSequence - 1;
            runtime.droppedCount += missing;
            const QString message =
                QStringLiteral("检测到 %1 个触发序号缺口").arg(missing);
            recordAnomaly(runtime, QStringLiteral("DROPPED_TRIGGERS"), message);
            emit anomalyDetected(normalizedCamera,
                                 QStringLiteral("DROPPED_TRIGGERS"), message);
        }
        runtime.lastTriggerSequence =
            qMax(runtime.lastTriggerSequence, triggerSequence);
    }

    bool duplicate = false;
    if (!deviceFrameNumber.isEmpty()
            && deviceFrameNumber == runtime.lastFrameIdentity) {
        duplicate = true;
        ++runtime.duplicateCount;
        recordAnomaly(runtime, QStringLiteral("DUPLICATE_FRAME"),
                      QStringLiteral("收到重复帧 %1").arg(deviceFrameNumber));
        emit anomalyDetected(normalizedCamera,
                             QStringLiteral("DUPLICATE_FRAME"),
                             QStringLiteral("收到重复帧 %1").arg(deviceFrameNumber));
    } else if (frameSequence > 0 && runtime.lastFrameSequence > 0
               && frameSequence <= runtime.lastFrameSequence) {
        duplicate = true;
        ++runtime.duplicateCount;
        recordAnomaly(runtime, QStringLiteral("DUPLICATE_FRAME"),
                      QStringLiteral("帧序号 %1 未递增").arg(frameSequence));
        emit anomalyDetected(normalizedCamera,
                             QStringLiteral("DUPLICATE_FRAME"),
                             QStringLiteral("帧序号 %1 未递增").arg(frameSequence));
    }

    const bool stale = capturedAt > 0
            && timestamp - capturedAt > runtime.policy.staleAfterMs;
    if (stale) {
        ++runtime.staleCount;
        const QString message = QStringLiteral("收到过期 %1 ms 的帧")
            .arg(timestamp - capturedAt);
        recordAnomaly(runtime, QStringLiteral("STALE_FRAME"), message);
        emit anomalyDetected(normalizedCamera, QStringLiteral("STALE_FRAME"), message);
    }

    bool late = timedOutBefore;
    if (!late && duration > runtime.policy.timeoutMs) {
        late = true;
        timedOutBefore = true;
        ++runtime.timeoutCount;
        ++runtime.failureCount;
        ++runtime.consecutiveFailure;
        runtime.consecutiveSuccess = 0;
        runtime.recoveryFramesRemaining = runtime.policy.recoveryFrames;
        runtime.recoveryState = QStringLiteral("recovering");
        const QString message = QStringLiteral("采集耗时 %1 ms，超过 %2 ms")
            .arg(duration).arg(runtime.policy.timeoutMs);
        recordAnomaly(runtime, QStringLiteral("ATTEMPT_TIMEOUT"), message);
        emit anomalyDetected(normalizedCamera,
                             QStringLiteral("ATTEMPT_TIMEOUT"), message);
    }
    if (timedOutBefore) {
        ++runtime.lateCount;
        const QString message = QStringLiteral("超时采集在第 %1 ms 才返回")
            .arg(duration);
        recordAnomaly(runtime, QStringLiteral("LATE_FRAME"), message);
        emit anomalyDetected(normalizedCamera, QStringLiteral("LATE_FRAME"), message);
    }

    runtime.lastFinishedAtMs = timestamp;
    runtime.lastDurationMs = duration;
    runtime.totalDurationMs += static_cast<quint64>(qMax<qint64>(0, duration));
    runtime.maxDurationMs = qMax<quint64>(
        runtime.maxDurationMs, static_cast<quint64>(qMax<qint64>(0, duration)));
    runtime.recentDurations.append(duration);
    while (runtime.recentDurations.size() > 500)
        runtime.recentDurations.removeFirst();

    const bool valid = captureOk && !duplicate && !stale && !late;
    if (valid) {
        ++runtime.successCount;
        runtime.lastSuccessAtMs = timestamp;
        ++runtime.consecutiveSuccess;
        runtime.consecutiveFailure = 0;
        if (frameSequence > 0)
            runtime.lastFrameSequence =
                qMax(runtime.lastFrameSequence, frameSequence);
        if (!deviceFrameNumber.isEmpty())
            runtime.lastFrameIdentity = deviceFrameNumber;
        else if (frameSequence > 0)
            runtime.lastFrameIdentity =
                QStringLiteral("frame:%1").arg(frameSequence);

        if (runtime.recoveryState == QStringLiteral("recovering")) {
            runtime.recoveryFramesRemaining =
                qMax(0, runtime.recoveryFramesRemaining - 1);
            if (runtime.recoveryFramesRemaining == 0)
                runtime.recoveryState = QStringLiteral("healthy");
        } else {
            runtime.recoveryState = QStringLiteral("healthy");
        }
        assignFrameToJob(attempt, runtime, observation);
    } else if (!timedOutBefore) {
        ++runtime.failureCount;
        ++runtime.consecutiveFailure;
        runtime.consecutiveSuccess = 0;
        runtime.recoveryFramesRemaining = runtime.policy.recoveryFrames;
        runtime.recoveryState = QStringLiteral("recovering");
        runtime.lastFailureAtMs = timestamp;
        if (!captureOk && !duplicate && !stale) {
            const QString error = observation.value(QStringLiteral("error")).toString();
            const QString message = error.isEmpty()
                    ? QStringLiteral("相机采集失败") : error;
            recordAnomaly(runtime, QStringLiteral("CAPTURE_FAILED"), message);
            emit anomalyDetected(normalizedCamera,
                                 QStringLiteral("CAPTURE_FAILED"), message);
        }
    }

    m_lastObservation.clear();
    for (auto it = observation.cbegin(); it != observation.cend(); ++it) {
        const int type = it.value().metaType().id();
        if (type == QMetaType::Bool || type == QMetaType::Int
                || type == QMetaType::UInt || type == QMetaType::LongLong
                || type == QMetaType::ULongLong || type == QMetaType::Double
                || type == QMetaType::QString) {
            m_lastObservation.insert(it.key(), it.value());
        }
    }
    m_lastObservation.insert(QStringLiteral("camera"), normalizedCamera);
    m_lastObservation.insert(QStringLiteral("attemptId"), attemptId);
    m_lastObservation.insert(QStringLiteral("requestedAtMs"), attempt.requestedAtMs);
    m_lastObservation.insert(QStringLiteral("finishedAtMs"), timestamp);
    m_lastObservation.insert(QStringLiteral("measuredDurationMs"), duration);
    m_lastObservation.insert(QStringLiteral("valid"), valid);
    m_lastObservation.insert(QStringLiteral("duplicate"), duplicate);
    m_lastObservation.insert(QStringLiteral("stale"), stale);
    m_lastObservation.insert(QStringLiteral("late"), late);
    for (const QString &key : {QStringLiteral("jobId"), QStringLiteral("workpieceId"),
                               QStringLiteral("view"), QStringLiteral("triggerId"),
                               QStringLiteral("requestId")}) {
        if (!m_lastObservation.contains(key) && attempt.context.contains(key))
            m_lastObservation.insert(key, attempt.context.value(key));
    }
    runtime.recentAttempts.insert(attempt.key, m_lastObservation);
    if (!runtime.recentAttemptOrder.contains(attempt.key))
        runtime.recentAttemptOrder.append(attempt.key);
    while (runtime.recentAttemptOrder.size() > 500)
        runtime.recentAttempts.remove(runtime.recentAttemptOrder.takeFirst());
    emit lastObservationChanged();
    emit cameraUpdated(normalizedCamera);
    emit diagnosticsChanged();
    updateTimer();
    return m_lastObservation;
}

QVariantMap AcquisitionDiagnostics::cameraMap(const CameraRuntime &runtime) const
{
    QVariantList anomalies;
    for (const Attempt &anomaly : runtime.anomalies) {
        anomalies.append(QVariantMap{
            {QStringLiteral("kind"), anomaly.key},
            {QStringLiteral("timeMs"), anomaly.requestedAtMs},
            {QStringLiteral("message"),
             anomaly.context.value(QStringLiteral("message")).toString()}
        });
    }
    return {
        {QStringLiteral("policy"), policyMap(runtime.policy)},
        {QStringLiteral("requested"), runtime.requestCount},
        {QStringLiteral("valid"), runtime.successCount},
        {QStringLiteral("succeeded"), runtime.successCount},
        {QStringLiteral("failed"), runtime.failureCount},
        {QStringLiteral("timeout"), runtime.timeoutCount},
        {QStringLiteral("timedOut"), runtime.timeoutCount},
        {QStringLiteral("late"), runtime.lateCount},
        {QStringLiteral("duplicate"), runtime.duplicateCount},
        {QStringLiteral("duplicates"), runtime.duplicateCount},
        {QStringLiteral("stale"), runtime.staleCount},
        {QStringLiteral("dropped"), runtime.droppedCount},
        {QStringLiteral("droppedFrames"), runtime.droppedCount},
        {QStringLiteral("inflight"), runtime.inflight.size()},
        {QStringLiteral("consecutiveSuccess"), runtime.consecutiveSuccess},
        {QStringLiteral("consecutiveFailure"), runtime.consecutiveFailure},
        {QStringLiteral("recoveryState"), runtime.recoveryState},
        {QStringLiteral("recoveryFramesRemaining"),
         runtime.recoveryFramesRemaining},
        {QStringLiteral("connected"),
         runtime.connectionState == QStringLiteral("connected")},
        {QStringLiteral("connectionState"), runtime.connectionState},
        {QStringLiteral("connectCount"), runtime.connectCount},
        {QStringLiteral("reconnectCount"), runtime.reconnectCount},
        {QStringLiteral("disconnectCount"), runtime.disconnectCount},
        {QStringLiteral("lastConnectedAtMs"), runtime.lastConnectedAtMs},
        {QStringLiteral("lastDisconnectedAtMs"),
         runtime.lastDisconnectedAtMs},
        {QStringLiteral("lastConnectionChangeAtMs"),
         runtime.lastConnectionChangeAtMs},
        {QStringLiteral("lastCaptureSequence"), runtime.lastCaptureSequence},
        {QStringLiteral("lastFrameSequence"), runtime.lastFrameSequence},
        {QStringLiteral("lastTriggerSequence"), runtime.lastTriggerSequence},
        {QStringLiteral("lastFrameIdentity"), runtime.lastFrameIdentity},
        {QStringLiteral("lastRequestAtMs"), runtime.lastRequestAtMs},
        {QStringLiteral("lastFinishedAtMs"), runtime.lastFinishedAtMs},
        {QStringLiteral("lastSuccessAtMs"), runtime.lastSuccessAtMs},
        {QStringLiteral("lastDurationMs"), runtime.lastDurationMs},
        {QStringLiteral("averageDurationMs"),
         runtime.requestCount > 0
             ? double(runtime.totalDurationMs) / runtime.requestCount : 0.0},
        {QStringLiteral("maxDurationMs"),
         static_cast<qlonglong>(runtime.maxDurationMs)},
        {QStringLiteral("duration"), durationSummary(runtime.recentDurations)},
        {QStringLiteral("anomalies"), anomalies}
    };
}

QVariantMap AcquisitionDiagnostics::cameraDiagnostics(const QString &camera) const
{
    const auto found = m_cameras.constFind(camera);
    return found == m_cameras.constEnd() ? QVariantMap() : cameraMap(*found);
}

QVariantMap AcquisitionDiagnostics::attemptDiagnostics(const QString &camera,
                                                       quint64 attemptId) const
{
    const auto found = m_cameras.constFind(camera.trimmed());
    if (found == m_cameras.constEnd() || attemptId == 0)
        return {};
    return found->recentAttempts.value(attemptKey(attemptId));
}

QVariantList AcquisitionDiagnostics::cameras() const
{
    QVariantList result;
    for (const QString &camera : m_cameraOrder) {
        if (!m_cameras.contains(camera))
            continue;
        QVariantMap entry = cameraMap(m_cameras.value(camera));
        entry.insert(QStringLiteral("name"), camera);
        result.append(entry);
    }
    return result;
}

QVariantMap AcquisitionDiagnostics::beginJob(
    const QString &jobId, const QVariantMap &requiredFrames, int timeoutMs)
{
    const QString normalizedJob = jobId.trimmed();
    if (normalizedJob.isEmpty())
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("工件标识不能为空")}};
    if (m_jobs.contains(normalizedJob)) {
        const JobRuntime &existing = m_jobs.value(normalizedJob);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("duplicate"), true},
                {QStringLiteral("error"), QStringLiteral("工件采集任务已存在")},
                {QStringLiteral("job"), jobMap(existing)}};
    }
    JobRuntime job;
    job.jobId = normalizedJob;
    for (auto it = requiredFrames.cbegin(); it != requiredFrames.cend(); ++it) {
        const QString camera = it.key().trimmed();
        const int count = it.value().toInt();
        if (!camera.isEmpty() && count > 0)
            job.required.insert(camera, count);
    }
    if (job.required.isEmpty()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("至少需要一个相机的有效帧数")}};
    }
    job.timeoutMs = qBound(0, timeoutMs, 86400000);
    job.createdAtMs = currentMs();
    m_jobs.insert(normalizedJob, job);
    if (!m_jobOrder.contains(normalizedJob))
        m_jobOrder.append(normalizedJob);
    updateTimer();
    emit jobUpdated(normalizedJob);
    emit diagnosticsChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("job"), jobMap(job)}};
}

bool AcquisitionDiagnostics::linkAttempt(const QString &jobId,
                                         const QString &camera,
                                         quint64 attemptId)
{
    if (!m_jobs.contains(jobId) || !m_cameras.contains(camera))
        return false;
    if (m_jobs.value(jobId).status != QStringLiteral("waiting"))
        return false;
    CameraRuntime &runtime = m_cameras[camera];
    const QString key = attemptKey(attemptId);
    if (runtime.inflight.contains(key)) {
        runtime.inflight[key].jobId = jobId;
        return true;
    }
    if (runtime.timedOut.contains(key)) {
        runtime.timedOut[key].jobId = jobId;
        return true;
    }
    return false;
}

QVariantMap AcquisitionDiagnostics::cancelJob(const QString &jobId,
                                              const QString &reason)
{
    if (!m_jobs.contains(jobId))
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("工件采集任务不存在")}};
    JobRuntime &job = m_jobs[jobId];
    if (job.status == QStringLiteral("passed")
            || job.status == QStringLiteral("failed")
            || job.status == QStringLiteral("cancelled")
            || job.status == QStringLiteral("timedOut")) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("工件采集任务已经结束")},
                {QStringLiteral("job"), jobMap(job)}};
    }
    job.status = QStringLiteral("cancelled");
    job.detail = reason;
    job.completedAtMs = currentMs();
    emit jobUpdated(jobId);
    emit jobCompleted(jobId, false, jobMap(job));
    emit diagnosticsChanged();
    updateTimer();
    return {{QStringLiteral("ok"), true}, {QStringLiteral("job"), jobMap(job)}};
}

QVariantMap AcquisitionDiagnostics::completeJob(const QString &jobId, bool ok,
                                                const QVariantMap &detail)
{
    if (!m_jobs.contains(jobId))
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("工件采集任务不存在")}};
    JobRuntime &job = m_jobs[jobId];
    if (job.status == QStringLiteral("passed")
            || job.status == QStringLiteral("failed")
            || job.status == QStringLiteral("cancelled")
            || job.status == QStringLiteral("timedOut")) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("alreadyCompleted"), true},
                {QStringLiteral("job"), jobMap(job)}};
    }
    if (ok && !jobHasAllRequiredFrames(job)) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("MISSING_FRAMES")},
                {QStringLiteral("missing"), missingFramesText(job)},
                {QStringLiteral("error"), QStringLiteral("必需视角尚未采集完成")}};
    }
    job.status = ok ? QStringLiteral("passed") : QStringLiteral("failed");
    job.detail = detail.value(QStringLiteral("message")).toString();
    job.completedAtMs = currentMs();
    emit jobUpdated(jobId);
    emit jobCompleted(jobId, ok, jobMap(job));
    emit diagnosticsChanged();
    updateTimer();
    return {{QStringLiteral("ok"), true}, {QStringLiteral("job"), jobMap(job)}};
}

QVariantMap AcquisitionDiagnostics::jobMap(const JobRuntime &job) const
{
    QVariantMap required;
    QVariantMap received;
    for (auto it = job.required.cbegin(); it != job.required.cend(); ++it)
        required.insert(it.key(), it.value());
    for (auto it = job.received.cbegin(); it != job.received.cend(); ++it)
        received.insert(it.key(), it.value());
    return {
        {QStringLiteral("jobId"), job.jobId},
        {QStringLiteral("status"), job.status},
        {QStringLiteral("required"), required},
        {QStringLiteral("received"), received},
        {QStringLiteral("frameCount"), job.frames.size()},
        {QStringLiteral("frames"), job.frames},
        {QStringLiteral("missing"), missingFramesText(job)},
        {QStringLiteral("detail"), job.detail},
        {QStringLiteral("createdAtMs"), job.createdAtMs},
        {QStringLiteral("framesCompletedAtMs"), job.framesCompletedAtMs},
        {QStringLiteral("completedAtMs"), job.completedAtMs},
        {QStringLiteral("timeoutMs"), job.timeoutMs}
    };
}

QVariantMap AcquisitionDiagnostics::jobDiagnostics(const QString &jobId) const
{
    return m_jobs.contains(jobId) ? jobMap(m_jobs.value(jobId)) : QVariantMap();
}

QVariantList AcquisitionDiagnostics::jobs() const
{
    QVariantList result;
    for (const QString &jobId : m_jobOrder) {
        if (m_jobs.contains(jobId))
            result.append(jobMap(m_jobs.value(jobId)));
    }
    return result;
}

QVariantMap AcquisitionDiagnostics::markJobTimedOut(JobRuntime &job,
                                                    qint64 timestamp)
{
    job.status = QStringLiteral("timedOut");
    job.completedAtMs = timestamp;
    job.detail = QStringLiteral("缺少采集：%1").arg(missingFramesText(job));
    emit jobUpdated(job.jobId);
    emit jobTimedOut(job.jobId, jobMap(job));
    return jobMap(job);
}

QVariantMap AcquisitionDiagnostics::checkTimeouts(qint64 timestamp)
{
    const qint64 now = timestamp >= 0 ? timestamp : currentMs();
    QVariantList timedOutAttempts;
    QStringList updatedCameras;
    for (const QString &camera : std::as_const(m_cameraOrder)) {
        if (!m_cameras.contains(camera))
            continue;
        CameraRuntime &runtime = m_cameras[camera];
        QList<Attempt> newlyTimedOut;
        for (auto it = runtime.inflight.begin(); it != runtime.inflight.end();) {
            if (it.value().requestedAtMs + runtime.policy.timeoutMs <= now) {
                Attempt attempt = it.value();
                attempt.timedOut = true;
                newlyTimedOut.append(attempt);
                it = runtime.inflight.erase(it);
            } else {
                ++it;
            }
        }
        for (const Attempt &attempt : std::as_const(newlyTimedOut)) {
            runtime.timedOut.insert(attempt.key, attempt);
            ++runtime.timeoutCount;
            ++runtime.failureCount;
            ++runtime.consecutiveFailure;
            runtime.consecutiveSuccess = 0;
            runtime.recoveryFramesRemaining = runtime.policy.recoveryFrames;
            runtime.recoveryState = QStringLiteral("recovering");
            runtime.lastFailureAtMs = now;
            const QString message =
                QStringLiteral("采集请求 %1 超时").arg(attempt.key);
            recordAnomaly(runtime, QStringLiteral("ATTEMPT_TIMEOUT"), message);
            emit anomalyDetected(camera, QStringLiteral("ATTEMPT_TIMEOUT"), message);
            timedOutAttempts.append(QVariantMap{
                {QStringLiteral("camera"), camera},
                {QStringLiteral("attemptId"), attempt.key.toULongLong()},
                {QStringLiteral("requestedAtMs"), attempt.requestedAtMs},
                {QStringLiteral("timeoutMs"), runtime.policy.timeoutMs}
            });
            updatedCameras.append(camera);
        }
        for (auto it = runtime.timedOut.begin(); it != runtime.timedOut.end();) {
            if (now - it.value().requestedAtMs > 10 * 60 * 1000)
                it = runtime.timedOut.erase(it);
            else
                ++it;
        }
    }
    QVariantList timedOutJobs;
    for (const QString &jobId : std::as_const(m_jobOrder)) {
        if (!m_jobs.contains(jobId))
            continue;
        JobRuntime &job = m_jobs[jobId];
        if ((job.status == QStringLiteral("waiting")
             || job.status == QStringLiteral("ready"))
                && job.timeoutMs > 0
                && job.createdAtMs + job.timeoutMs <= now) {
            timedOutJobs.append(markJobTimedOut(job, now));
        }
    }
    for (const QString &camera : std::as_const(updatedCameras))
        emit cameraUpdated(camera);
    if (!timedOutAttempts.isEmpty() || !timedOutJobs.isEmpty())
        emit diagnosticsChanged();
    updateTimer();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("attempts"), timedOutAttempts},
            {QStringLiteral("jobs"), timedOutJobs}};
}

QVariantMap AcquisitionDiagnostics::snapshot() const
{
    quint64 requested = 0;
    quint64 succeeded = 0;
    quint64 failed = 0;
    quint64 timedOut = 0;
    quint64 late = 0;
    quint64 dropped = 0;
    quint64 duplicates = 0;
    quint64 stale = 0;
    quint64 connections = 0;
    quint64 reconnects = 0;
    quint64 disconnects = 0;
    quint64 connectedCameras = 0;
    quint64 disconnectedCameras = 0;
    quint64 unknownCameras = 0;
    for (const CameraRuntime &runtime : m_cameras) {
        requested += runtime.requestCount;
        succeeded += runtime.successCount;
        failed += runtime.failureCount;
        timedOut += runtime.timeoutCount;
        late += runtime.lateCount;
        dropped += runtime.droppedCount;
        duplicates += runtime.duplicateCount;
        stale += runtime.staleCount;
        connections += runtime.connectCount;
        reconnects += runtime.reconnectCount;
        disconnects += runtime.disconnectCount;
        if (runtime.connectionState == QStringLiteral("connected"))
            ++connectedCameras;
        else if (runtime.connectionState == QStringLiteral("disconnected"))
            ++disconnectedCameras;
        else
            ++unknownCameras;
    }
    return {
        {QStringLiteral("generatedAt"),
         QDateTime::currentDateTimeUtc().toString(Qt::ISODate)},
        {QStringLiteral("totals"),
         QVariantMap{{QStringLiteral("requested"), requested},
                     {QStringLiteral("valid"), succeeded},
                     {QStringLiteral("succeeded"), succeeded},
                     {QStringLiteral("failed"), failed},
                     {QStringLiteral("timeout"), timedOut},
                     {QStringLiteral("timedOut"), timedOut},
                     {QStringLiteral("late"), late},
                     {QStringLiteral("duplicate"), duplicates},
                     {QStringLiteral("dropped"), dropped},
                     {QStringLiteral("duplicates"), duplicates},
                     {QStringLiteral("stale"), stale},
                     {QStringLiteral("connections"), connections},
                     {QStringLiteral("reconnects"), reconnects},
                     {QStringLiteral("disconnects"), disconnects},
                     {QStringLiteral("connectedCameras"), connectedCameras},
                     {QStringLiteral("disconnectedCameras"),
                      disconnectedCameras},
                     {QStringLiteral("unknownCameras"), unknownCameras}}},
        {QStringLiteral("cameras"), cameras()},
        {QStringLiteral("jobs"), jobs()},
        {QStringLiteral("lastObservation"), m_lastObservation}
    };
}

void AcquisitionDiagnostics::clear()
{
    m_cameras.clear();
    m_jobs.clear();
    m_cameraOrder.clear();
    m_jobOrder.clear();
    m_lastObservation.clear();
    m_timer.stop();
    emit lastObservationChanged();
    emit diagnosticsChanged();
}

void AcquisitionDiagnostics::resetCamera(const QString &camera)
{
    if (!m_cameras.remove(camera))
        return;
    m_cameraOrder.removeAll(camera);
    emit cameraUpdated(camera);
    emit diagnosticsChanged();
    updateTimer();
}

void AcquisitionDiagnostics::updateTimer()
{
    bool shouldRun = false;
    for (const CameraRuntime &runtime : m_cameras) {
        if (!runtime.inflight.isEmpty()) {
            shouldRun = true;
            break;
        }
    }
    if (!shouldRun) {
        for (const JobRuntime &job : m_jobs) {
            if (job.status == QStringLiteral("waiting") && job.timeoutMs > 0) {
                shouldRun = true;
                break;
            }
        }
    }
    if (shouldRun && !m_timer.isActive())
        m_timer.start();
    else if (!shouldRun && m_timer.isActive())
        m_timer.stop();
}

void AcquisitionDiagnostics::onTimer()
{
    checkTimeouts();
}
