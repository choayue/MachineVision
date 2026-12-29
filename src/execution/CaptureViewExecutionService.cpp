#include "CaptureViewExecutionService.h"

#include "CaptureJobCoordinator.h"

#include <QDateTime>
#include <QFileInfo>
#include <QMetaObject>

namespace {
QVariantMap mergeCorrelation(QVariantMap target, const QVariantMap &correlation)
{
    for (auto it = correlation.cbegin(); it != correlation.cend(); ++it) {
        if (!target.contains(it.key()) || it.key() == QStringLiteral("requestId")
                || it.key() == QStringLiteral("jobId")
                || it.key() == QStringLiteral("workpieceId")
                || it.key() == QStringLiteral("view")
                || it.key() == QStringLiteral("viewId")
                || it.key() == QStringLiteral("camera")
                || it.key() == QStringLiteral("triggerId")) {
            target.insert(it.key(), it.value());
        }
    }
    target.insert(QStringLiteral("context"), correlation);
    return target;
}

bool correlationFieldsMatch(const QVariantMap &expected,
                            const QVariantMap &actual)
{
    for (const QString &key :
         {QStringLiteral("requestId"), QStringLiteral("jobId"),
          QStringLiteral("workpieceId"), QStringLiteral("view"),
          QStringLiteral("viewId"), QStringLiteral("camera"),
          QStringLiteral("triggerId")}) {
        if (expected.contains(key) && actual.contains(key)
                && expected.value(key).toString()
                        != actual.value(key).toString()) {
            return false;
        }
    }
    return true;
}

QVariantMap stripCaptureImage(const QVariantMap &capture)
{
    QVariantMap clean = capture;
    clean.remove(QStringLiteral("image"));
    return clean;
}
}

CaptureViewExecutionService::CaptureViewExecutionService(QObject *parent)
    : QObject(parent)
{
}

void CaptureViewExecutionService::setCoordinator(
    CaptureJobCoordinator *coordinator)
{
    if (m_coordinator == coordinator)
        return;
    if (m_coordinator)
        disconnect(m_coordinator, nullptr, this, nullptr);
    m_coordinator = coordinator;
    if (m_coordinator) {
        connect(m_coordinator, &CaptureJobCoordinator::viewDispatchRequested,
                this, &CaptureViewExecutionService::onViewDispatchRequested);
        connect(m_coordinator, &CaptureJobCoordinator::jobFinished, this,
                [this](const QString &jobId, const QVariantMap &) {
                    discardPendingForJob(jobId);
                });
        connect(m_coordinator, &CaptureJobCoordinator::jobCancelled, this,
                [this](const QString &jobId, const QVariantMap &) {
                    discardPendingForJob(jobId);
                });
    }
    emit coordinatorChanged();
}

void CaptureViewExecutionService::setCameraManager(QObject *manager)
{
    if (m_cameraManager == manager)
        return;
    if (m_cameraManager)
        disconnect(m_cameraManager, nullptr, this, nullptr);
    m_cameraManager = manager;
    if (m_cameraManager) {
        connect(m_cameraManager,
                SIGNAL(cameraCaptureFinishedWithContext(QString,QString,QString,QVariantMap)),
                this,
                SLOT(onCameraCaptureFinishedWithContext(QString,QString,QString,QVariantMap)));
    }
    emit cameraManagerChanged();
}

void CaptureViewExecutionService::setScriptManager(QObject *manager)
{
    if (m_scriptManager == manager)
        return;
    if (m_scriptManager)
        disconnect(m_scriptManager, nullptr, this, nullptr);
    m_scriptManager = manager;
    if (m_scriptManager) {
        connect(m_scriptManager,
                SIGNAL(windowScriptFinishedWithContext(int,bool,QVariant,QString,QString,QString,QVariantMap)),
                this,
                SLOT(onWindowScriptFinishedWithContext(int,bool,QVariant,QString,QString,QString,QVariantMap)));
    }
    emit scriptManagerChanged();
}

void CaptureViewExecutionService::setScriptResolver(const QJSValue &resolver)
{
    if (m_scriptResolver.equals(resolver))
        return;
    m_scriptResolver = resolver;
    emit scriptResolverChanged();
}

void CaptureViewExecutionService::setScriptSources(
    const QVariantMap &sources)
{
    if (m_scriptSources == sources)
        return;
    m_scriptSources = sources;
    emit scriptSourcesChanged();
}

void CaptureViewExecutionService::setScriptSource(int index,
                                                  const QString &source)
{
    QVariantMap sources = m_scriptSources;
    sources.insert(QString::number(index), source);
    setScriptSources(sources);
}

void CaptureViewExecutionService::clearScriptSources()
{
    setScriptSources({});
}

QVariantList CaptureViewExecutionService::pendingRequests() const
{
    QVariantList result;
    for (auto it = m_pendingViews.cbegin(); it != m_pendingViews.cend(); ++it) {
        QVariantMap entry = it.value().request;
        entry.insert(QStringLiteral("phase"), it.value().phase);
        entry.insert(QStringLiteral("correlation"), it.value().correlation);
        entry.insert(QStringLiteral("capture"), it.value().capture);
        result.append(entry);
    }
    return result;
}

void CaptureViewExecutionService::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}

QVariantMap CaptureViewExecutionService::correlationForRequest(
    const QVariantMap &request, const QString &jobId,
    const QString &viewId) const
{
    QVariantMap correlation = request.value(QStringLiteral("context")).toMap();
    const QString requestId =
        request.value(QStringLiteral("requestId")).toString().trimmed();
    correlation.insert(QStringLiteral("requestId"), requestId);
    correlation.insert(QStringLiteral("jobId"),
                       request.value(QStringLiteral("jobId"), jobId).toString());
    correlation.insert(QStringLiteral("workpieceId"),
                       request.value(QStringLiteral("workpieceId")).toString());
    correlation.insert(QStringLiteral("view"),
                       request.value(QStringLiteral("view"), viewId).toString());
    correlation.insert(QStringLiteral("viewId"),
                       request.value(QStringLiteral("viewId"), viewId).toString());
    correlation.insert(QStringLiteral("camera"),
                       request.value(QStringLiteral("camera")).toString());
    correlation.insert(QStringLiteral("triggerId"),
                       request.value(QStringLiteral("triggerId")).toString());
    for (const QString &key :
         {QStringLiteral("attempt"), QStringLiteral("mode"),
          QStringLiteral("required"), QStringLiteral("scriptRequired"),
          QStringLiteral("scriptIndex"), QStringLiteral("scriptName"),
          QStringLiteral("metadata")}) {
        if (request.contains(key))
            correlation.insert(key, request.value(key));
    }
    return correlation;
}

void CaptureViewExecutionService::onViewDispatchRequested(
    const QString &jobId, const QString &viewId, const QVariantMap &request)
{
    const QString requestId =
        request.value(QStringLiteral("requestId")).toString().trimmed();
    const QString normalizedJobId =
        request.value(QStringLiteral("jobId"), jobId).toString();
    const QString normalizedViewId =
        request.value(QStringLiteral("viewId"),
                      request.value(QStringLiteral("view"), viewId)).toString();
    if (requestId.isEmpty()) {
        reportExecutionError(normalizedJobId, normalizedViewId,
                             QStringLiteral("REQUEST_ID_REQUIRED"),
                             QStringLiteral("视角派发缺少 requestId"));
        return;
    }
    if (m_pendingViews.contains(requestId)) {
        reportExecutionError(normalizedJobId, normalizedViewId,
                             QStringLiteral("DUPLICATE_REQUEST_ID"),
                             QStringLiteral("视角请求 %1 正在执行").arg(requestId));
        return;
    }

    PendingView pending;
    pending.request = request;
    pending.correlation =
        correlationForRequest(request, normalizedJobId, normalizedViewId);
    pending.phase = QStringLiteral("dispatching");
    m_pendingViews.insert(requestId, pending);
    emit pendingRequestsChanged();

    const QString camera =
        request.value(QStringLiteral("camera")).toString().trimmed();
    if (camera.isEmpty()) {
        m_pendingViews.remove(requestId);
        emit pendingRequestsChanged();
        failCapture(normalizedJobId, normalizedViewId, pending.correlation, {},
                    QStringLiteral("CAMERA_REQUIRED"),
                    QStringLiteral("视角 %1 未指定相机").arg(normalizedViewId));
        return;
    }
    if (!m_cameraManager) {
        m_pendingViews.remove(requestId);
        emit pendingRequestsChanged();
        failCapture(normalizedJobId, normalizedViewId, pending.correlation, {},
                    QStringLiteral("CAMERA_MANAGER_UNAVAILABLE"),
                    QStringLiteral("相机管理器未配置"));
        return;
    }

    const bool invoked = QMetaObject::invokeMethod(
        m_cameraManager.data(), "captureCameraWithContext", Qt::DirectConnection,
        Q_ARG(QString, camera), Q_ARG(QVariantMap, pending.correlation));
    if (!invoked && m_pendingViews.remove(requestId) > 0) {
        emit pendingRequestsChanged();
        failCapture(normalizedJobId, normalizedViewId, pending.correlation, {},
                    QStringLiteral("CAMERA_CAPTURE_UNAVAILABLE"),
                    QStringLiteral("相机管理器不支持带关联上下文的采集"));
    }
}

void CaptureViewExecutionService::onCameraCaptureFinishedWithContext(
    const QString &name, const QString &imagePath, const QString &error,
    const QVariantMap &result)
{
    QVariantMap correlation =
        result.value(QStringLiteral("correlation")).toMap();
    if (correlation.isEmpty()) {
        correlation = result.value(QStringLiteral("context")).toMap();
    }
    const QString requestId =
        correlation.value(QStringLiteral("requestId")).toString().trimmed();
    if (requestId.isEmpty() || !m_pendingViews.contains(requestId))
        return;

    PendingView pending = m_pendingViews.value(requestId);
    const QString jobId =
        pending.correlation.value(QStringLiteral("jobId")).toString();
    const QString viewId =
        pending.correlation.value(QStringLiteral("viewId")).toString();
    QString mismatchCode;
    QString mismatchMessage;
    if (!correlationFieldsMatch(pending.correlation, correlation)) {
        mismatchCode = QStringLiteral("CAPTURE_CORRELATION_MISMATCH");
        mismatchMessage = QStringLiteral("采集结果的关联字段与派发请求不一致");
    }
    const QString expectedCamera =
        pending.correlation.value(QStringLiteral("camera")).toString();
    if (mismatchCode.isEmpty() && !expectedCamera.isEmpty()
            && expectedCamera != name) {
        mismatchCode = QStringLiteral("CAPTURE_CAMERA_MISMATCH");
        mismatchMessage = QStringLiteral("采集完成于相机 %1，期望 %2")
                              .arg(name, expectedCamera);
    }

    QVariantMap observation = stripCaptureImage(result);
    observation = mergeCorrelation(observation, correlation);
    if (!imagePath.isEmpty())
        observation.insert(QStringLiteral("imagePath"), imagePath);
    if (!error.isEmpty())
        observation.insert(QStringLiteral("error"), error);
    if (!mismatchCode.isEmpty()) {
        if (mismatchCode == QStringLiteral("CAPTURE_CAMERA_MISMATCH")
                && !name.isEmpty()) {
            observation.insert(QStringLiteral("camera"), name);
        }
        if (!observation.contains(QStringLiteral("finishedAtMs"))) {
            observation.insert(QStringLiteral("finishedAtMs"),
                               QDateTime::currentMSecsSinceEpoch());
        }
        m_pendingViews.remove(requestId);
        emit pendingRequestsChanged();
        reportExecutionError(jobId, viewId, mismatchCode, mismatchMessage);
        if (!m_coordinator)
            return;
        const QVariantMap recorded =
            m_coordinator->recordCaptureResult(jobId, viewId, observation);
        if (!recorded.value(QStringLiteral("ok")).toBool()
                && m_lastError.isEmpty()) {
            setLastError(recorded.value(QStringLiteral("error")).toString());
        }
        return;
    }
    pending.capture = observation;
    pending.phase = QStringLiteral("capturing");
    m_pendingViews.insert(requestId, pending);

    if (!m_coordinator) {
        m_pendingViews.remove(requestId);
        emit pendingRequestsChanged();
        reportExecutionError(
            correlation.value(QStringLiteral("jobId")).toString(),
            correlation.value(QStringLiteral("viewId")).toString(),
            QStringLiteral("COORDINATOR_UNAVAILABLE"),
            QStringLiteral("采集作业协调器未配置"));
        return;
    }

    const QVariantMap recorded =
        m_coordinator->recordCaptureResult(jobId, viewId, observation);
    if (!recorded.value(QStringLiteral("accepted")).toBool()
            || recorded.value(QStringLiteral("terminal")).toBool()) {
        m_pendingViews.remove(requestId);
        emit pendingRequestsChanged();
        if (!recorded.value(QStringLiteral("accepted")).toBool()) {
            setLastError(recorded.value(QStringLiteral("error")).toString());
        }
        return;
    }
    if (recorded.value(QStringLiteral("status")).toString()
            == QStringLiteral("awaitingScript")) {
        pending.phase = QStringLiteral("script");
        m_pendingViews.insert(requestId, pending);
        launchScript(pending);
        return;
    }
    m_pendingViews.remove(requestId);
    emit pendingRequestsChanged();
}

QString CaptureViewExecutionService::resolveScriptSource(
    int scriptIndex, const QString &scriptName, QString *error) const
{
    if (error)
        error->clear();
    QStringList keys{QString::number(scriptIndex),
                     QStringLiteral("Algo%1").arg(scriptIndex)};
    if (!scriptName.trimmed().isEmpty())
        keys.append(scriptName.trimmed());
    for (const QString &key : std::as_const(keys)) {
        if (!m_scriptSources.contains(key))
            continue;
        const QString source = m_scriptSources.value(key).toString();
        if (source.trimmed().isEmpty()) {
            if (error)
                *error = QStringLiteral("窗口脚本 %1 内容为空").arg(key);
            return {};
        }
        return source;
    }

    if (m_scriptResolver.isCallable()) {
        const QJSValue resolved = m_scriptResolver.call(
            QJSValueList{QJSValue(scriptIndex),
                         QJSValue(scriptName.trimmed())});
        if (resolved.isError()) {
            if (error)
                *error = resolved.toString();
            return {};
        }
        QString source;
        if (resolved.isObject()) {
            source = resolved.property(QStringLiteral("code")).toString();
            if (source.isEmpty())
                source = resolved.property(QStringLiteral("source")).toString();
            const QString resolverError =
                resolved.property(QStringLiteral("error")).toString();
            if (source.trimmed().isEmpty() && !resolverError.isEmpty()) {
                if (error)
                    *error = resolverError;
                return {};
            }
        } else if (resolved.isString()) {
            source = resolved.toString();
        }
        if (source.trimmed().isEmpty()) {
            if (error && error->isEmpty()) {
                *error = QStringLiteral("脚本解析器未返回窗口 %1 的脚本内容")
                             .arg(scriptIndex + 1);
            }
            return {};
        }
        return source;
    }

    if (error) {
        *error = QStringLiteral("未配置窗口 %1 的脚本来源")
                     .arg(scriptIndex + 1);
    }
    return {};
}

void CaptureViewExecutionService::launchScript(const PendingView &pending)
{
    const QString jobId =
        pending.correlation.value(QStringLiteral("jobId")).toString();
    const QString viewId =
        pending.correlation.value(QStringLiteral("viewId")).toString();
    const int scriptIndex =
        pending.request.value(QStringLiteral("scriptIndex"), -1).toInt();
    const QString scriptName =
        pending.request.value(QStringLiteral("scriptName")).toString();
    if (!m_scriptManager) {
        failScript(pending, QStringLiteral("SCRIPT_MANAGER_UNAVAILABLE"),
                   QStringLiteral("脚本管理器未配置"));
        return;
    }
    if (scriptIndex < 0) {
        failScript(pending, QStringLiteral("SCRIPT_INDEX_REQUIRED"),
                   QStringLiteral("视角 %1 未指定窗口脚本索引").arg(viewId));
        return;
    }

    QString resolverError;
    const QString source =
        resolveScriptSource(scriptIndex, scriptName, &resolverError);
    if (source.isEmpty()) {
        failScript(pending, QStringLiteral("SCRIPT_SOURCE_UNAVAILABLE"),
                   resolverError);
        return;
    }

    QVariantMap context = pending.correlation;
    const QVariantMap capture = stripCaptureImage(pending.capture);
    context.insert(QStringLiteral("capture"), capture);
    const QString imagePath =
        capture.value(QStringLiteral("imagePath")).toString();
    if (!imagePath.isEmpty()) {
        if (!context.contains(QStringLiteral("imagePath")))
            context.insert(QStringLiteral("imagePath"), imagePath);
        if (!context.contains(QStringLiteral("inputImagePath")))
            context.insert(QStringLiteral("inputImagePath"), imagePath);
        if (!context.contains(QStringLiteral("inputImageName")))
            context.insert(QStringLiteral("inputImageName"),
                           QFileInfo(imagePath).fileName());
    }

    bool launched = false;
    const bool invoked = QMetaObject::invokeMethod(
        m_scriptManager.data(), "runWindowScriptWithCorrelation",
        Qt::DirectConnection, Q_RETURN_ARG(bool, launched),
        Q_ARG(int, scriptIndex), Q_ARG(QString, source),
        Q_ARG(QVariantMap, context), Q_ARG(QVariantMap, pending.correlation));
    if ((!invoked || !launched) && m_pendingViews.contains(
                pending.correlation.value(QStringLiteral("requestId")).toString())) {
        failScript(pending, QStringLiteral("SCRIPT_START_FAILED"),
                   QStringLiteral("窗口 %1 脚本启动失败").arg(scriptIndex + 1));
    }
}

void CaptureViewExecutionService::onWindowScriptFinishedWithContext(
    int index, bool ok, const QVariant &result, const QString &error,
    const QString &verdict, const QString &resultImageUrl,
    const QVariantMap &correlation)
{
    const QString requestId =
        correlation.value(QStringLiteral("requestId")).toString().trimmed();
    if (requestId.isEmpty() || !m_pendingViews.contains(requestId))
        return;

    PendingView pending = m_pendingViews.take(requestId);
    emit pendingRequestsChanged();
    const QString jobId =
        pending.correlation.value(QStringLiteral("jobId")).toString();
    const QString viewId =
        pending.correlation.value(QStringLiteral("viewId")).toString();
    QString mismatchCode;
    QString mismatchMessage;
    const int expectedIndex =
        pending.request.value(QStringLiteral("scriptIndex"), -1).toInt();
    if (!correlationFieldsMatch(pending.correlation, correlation)) {
        mismatchCode = QStringLiteral("SCRIPT_CORRELATION_MISMATCH");
        mismatchMessage = QStringLiteral("脚本结果的关联字段与派发请求不一致");
    } else if (index != expectedIndex) {
        mismatchCode = QStringLiteral("SCRIPT_INDEX_MISMATCH");
        mismatchMessage = QStringLiteral("脚本完成索引 %1，期望 %2")
                              .arg(index).arg(expectedIndex);
    }
    if (!mismatchCode.isEmpty()) {
        reportExecutionError(jobId, viewId, mismatchCode, mismatchMessage);
        if (!m_coordinator)
            return;
        QVariantMap failure = correlation;
        failure.insert(QStringLiteral("ok"), false);
        failure.insert(QStringLiteral("error"), mismatchMessage);
        failure.insert(QStringLiteral("result"), QVariantMap{});
        const QString captureImagePath =
            pending.capture.value(QStringLiteral("imagePath")).toString();
        if (!failure.contains(QStringLiteral("imagePath"))
                && !captureImagePath.isEmpty()) {
            failure.insert(QStringLiteral("imagePath"), captureImagePath);
        }
        failure.insert(QStringLiteral("completedAtMs"),
                       QDateTime::currentMSecsSinceEpoch());
        failure = mergeCorrelation(failure, correlation);
        m_coordinator->recordScriptResult(jobId, viewId, false, failure);
        return;
    }
    if (!m_coordinator) {
        reportExecutionError(jobId, viewId,
                             QStringLiteral("COORDINATOR_UNAVAILABLE"),
                             QStringLiteral("采集作业协调器未配置"));
        return;
    }

    QVariantMap output;
    if (result.metaType().id() == QMetaType::QVariantMap) {
        output = result.toMap();
    } else if (result.isValid() && !result.isNull()) {
        output.insert(QStringLiteral("value"), result);
    }
    const bool outputOk =
        output.contains(QStringLiteral("ok"))
        ? output.value(QStringLiteral("ok")).toBool()
        : ok;
    const bool executionOk = ok && outputOk;
    QString finalError =
        !error.isEmpty()
        ? error
        : output.value(QStringLiteral("error")).toString();
    if (!executionOk && finalError.isEmpty())
        finalError = QStringLiteral("窗口脚本执行失败");
    const QString finalVerdict =
        output.contains(QStringLiteral("verdict"))
        ? output.value(QStringLiteral("verdict")).toString()
        : verdict;
    const QString captureImagePath =
        pending.capture.value(QStringLiteral("imagePath")).toString();
    const QString imagePath =
        output.value(QStringLiteral("imagePath"), captureImagePath).toString();
    const QString finalResultImageUrl =
        output.value(QStringLiteral("resultImageUrl"), resultImageUrl).toString();
    const qint64 completedAtMs = QDateTime::currentMSecsSinceEpoch();

    QVariantMap record = pending.correlation;
    record.insert(QStringLiteral("ok"), executionOk);
    record.insert(QStringLiteral("executionOk"), ok);
    record.insert(QStringLiteral("error"), finalError);
    if (!finalVerdict.isEmpty())
        record.insert(QStringLiteral("verdict"), finalVerdict);
    if (!imagePath.isEmpty())
        record.insert(QStringLiteral("imagePath"), imagePath);
    if (!finalResultImageUrl.isEmpty())
        record.insert(QStringLiteral("resultImageUrl"), finalResultImageUrl);
    record.insert(QStringLiteral("result"), output);
    record.insert(QStringLiteral("completedAtMs"), completedAtMs);
    record = mergeCorrelation(record, pending.correlation);

    const QVariantMap recorded = m_coordinator->recordScriptResult(
        jobId, viewId, executionOk, record);
    if (!recorded.value(QStringLiteral("ok")).toBool()) {
        setLastError(recorded.value(QStringLiteral("error")).toString());
    }
}

void CaptureViewExecutionService::failCapture(
    const QString &jobId, const QString &viewId,
    const QVariantMap &correlation, const QVariantMap &capture,
    const QString &code, const QString &message)
{
    reportExecutionError(jobId, viewId, code, message);
    if (!m_coordinator)
        return;
    QVariantMap observation = mergeCorrelation(capture, correlation);
    if (!observation.contains(QStringLiteral("requestId")))
        observation.insert(QStringLiteral("requestId"),
                           correlation.value(QStringLiteral("requestId")));
    observation.insert(QStringLiteral("ok"), false);
    observation.insert(QStringLiteral("error"), message);
    if (!observation.contains(QStringLiteral("finishedAtMs"))) {
        observation.insert(QStringLiteral("finishedAtMs"),
                           QDateTime::currentMSecsSinceEpoch());
    }
    const QVariantMap recorded =
        m_coordinator->recordCaptureResult(jobId, viewId, observation);
    if (!recorded.value(QStringLiteral("accepted")).toBool()
            && m_lastError.isEmpty()) {
        setLastError(recorded.value(QStringLiteral("error")).toString());
    }
}

void CaptureViewExecutionService::failScript(
    const PendingView &pending, const QString &code, const QString &message)
{
    const QString requestId =
        pending.correlation.value(QStringLiteral("requestId")).toString();
    if (m_pendingViews.remove(requestId) > 0)
        emit pendingRequestsChanged();
    const QString jobId =
        pending.correlation.value(QStringLiteral("jobId")).toString();
    const QString viewId =
        pending.correlation.value(QStringLiteral("viewId")).toString();
    reportExecutionError(jobId, viewId, code, message);
    if (!m_coordinator)
        return;
    QVariantMap result = pending.correlation;
    result.insert(QStringLiteral("ok"), false);
    result.insert(QStringLiteral("error"), message);
    result.insert(QStringLiteral("result"), QVariantMap{});
    const QString imagePath =
        pending.capture.value(QStringLiteral("imagePath")).toString();
    if (!imagePath.isEmpty())
        result.insert(QStringLiteral("imagePath"), imagePath);
    result.insert(QStringLiteral("completedAtMs"),
                  QDateTime::currentMSecsSinceEpoch());
    result = mergeCorrelation(result, pending.correlation);
    m_coordinator->recordScriptResult(jobId, viewId, false, result);
}

void CaptureViewExecutionService::discardPendingForJob(const QString &jobId)
{
    bool changed = false;
    for (auto it = m_pendingViews.begin(); it != m_pendingViews.end();) {
        if (it.value().correlation.value(QStringLiteral("jobId")).toString()
                != jobId) {
            ++it;
            continue;
        }
        it = m_pendingViews.erase(it);
        changed = true;
    }
    if (changed)
        emit pendingRequestsChanged();
}

void CaptureViewExecutionService::reportExecutionError(
    const QString &jobId, const QString &viewId, const QString &code,
    const QString &message)
{
    setLastError(message);
    emit viewExecutionError(jobId, viewId, code, message);
}
