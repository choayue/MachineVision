#include "CameraWorker.h"

#include <QImage>
#include <QDateTime>
#include <QElapsedTimer>
#include <QMetaObject>
#include <QMutexLocker>
#include <QThread>
#include <QTimer>
#include <QTimeZone>

#include <initializer_list>

namespace {
QVariant cameraProperty(QObject *camera, const char *name)
{
    return camera ? camera->property(name) : QVariant();
}

QVariant firstCameraProperty(QObject *camera,
                             std::initializer_list<const char *> names)
{
    for (const char *name : names) {
        const QVariant value = cameraProperty(camera, name);
        if (value.isValid() && !value.toString().trimmed().isEmpty())
            return value;
    }
    return {};
}
}

CameraWorker::CameraWorker(QObject *camera, QObject *parent)
    : QObject(parent)
    , m_camera(camera)
{
}

void CameraWorker::refreshState()
{
    emitState();
}

void CameraWorker::connectCamera(quint64 requestId)
{
    invokeVoid("connect");
    emitState();
    const bool connected = cameraProperty(m_camera, "connected").toBool();
    const QString error = connected
        ? QString()
        : cameraProperty(m_camera, "statusText").toString();
    emit operationFinished(requestId, QStringLiteral("connect"),
                           operationResult(connected, error));
}

void CameraWorker::disconnectCamera(quint64 requestId)
{
    if (m_previewTimer)
        m_previewTimer->stop();
    invokeVoid("disconnect");
    emitState();
    emit operationFinished(requestId, QStringLiteral("disconnect"),
                           operationResult(true, QString()));
}

void CameraWorker::capture(quint64 requestId)
{
    const QVariantMap result = captureFrame(true, requestId);
    emit captureFinished(requestId, result);
}

void CameraWorker::startPreview(int intervalMs)
{
    if (!m_previewTimer) {
        m_previewTimer = new QTimer(this);
        connect(m_previewTimer, &QTimer::timeout, this, [this]() {
            const QVariantMap result = captureFrame(false);
            const QImage image = result.value(QStringLiteral("image")).value<QImage>();
            if (!image.isNull()) {
                emit previewFrame(image);
                return;
            }
            if (m_previewTimer)
                m_previewTimer->stop();
            emit previewFinished(result.value(QStringLiteral("error")).toString());
        });
    }
    m_previewTimer->start(qMax(20, intervalMs));
}

void CameraWorker::stopPreview()
{
    if (m_previewTimer)
        m_previewTimer->stop();
}

void CameraWorker::readParameters(quint64 requestId)
{
    const QVariantMap snapshot = readSnapshot();
    const bool invoked = snapshot.value(QStringLiteral("parametersInvoked")).toBool();
    const QString error = invoked
        ? QString()
        : QStringLiteral("Camera does not expose parameter values");
    QVariantMap result{
        {QStringLiteral("ok"), invoked},
        {QStringLiteral("error"), error},
        {QStringLiteral("state"), deviceStateFromSnapshot(snapshot, error)},
        {QStringLiteral("parameters"), snapshot.value(QStringLiteral("parameters"))}
    };
    if (snapshot.contains(QStringLiteral("parameterSchema")))
        result.insert(QStringLiteral("parameterSchema"),
                      snapshot.value(QStringLiteral("parameterSchema")));
    emit operationFinished(requestId, QStringLiteral("readParameters"), result);
}

void CameraWorker::applyParameters(quint64 requestId,
                                   const QVariantMap &parameters)
{
    QVariantMap result = applyParametersToDevice(parameters);
    emit operationFinished(requestId, QStringLiteral("applyParameters"), result);
}

QVariantMap CameraWorker::applyParametersBlocking(const QVariantMap &parameters)
{
    return applyParametersToDevice(parameters);
}

QVariantMap CameraWorker::readSnapshotBlocking()
{
    return readSnapshot();
}

QVariantMap CameraWorker::applyParametersToDevice(const QVariantMap &parameters)
{
    QVariantMap result;
    const bool invoked = m_camera && QMetaObject::invokeMethod(
        m_camera, "applyParameters", Qt::DirectConnection,
        Q_RETURN_ARG(QVariantMap, result), Q_ARG(QVariantMap, parameters));
    if (!invoked) {
        result = operationResult(false,
                                 QStringLiteral("Camera does not expose parameter updates"));
    } else {
        result.insert(QStringLiteral("state"), deviceState());
    }
    return result;
}

QVariantMap CameraWorker::captureBlocking()
{
    return captureFrame(true);
}

QVariantMap CameraWorker::captureFrame(bool persist, quint64 captureRequestId)
{
    quint64 attemptId = 0;
    quint64 captureSequence = 0;
    const qint64 requestedAtMs = QDateTime::currentMSecsSinceEpoch();
    QElapsedTimer durationTimer;
    if (persist) {
        {
            QMutexLocker locker(&m_diagnosticsMutex);
            attemptId = ++m_attemptSequence;
            captureSequence = attemptId;
        }
        durationTimer.start();
        emit captureAttemptStarted(attemptId, requestedAtMs);
    }

    QVariant imageValue;
    const char *method = "capture";
    if (!persist && m_camera
            && m_camera->metaObject()->indexOfMethod("grabFrame()") >= 0) {
        method = "grabFrame";
    }
    const bool invoked = m_camera && QMetaObject::invokeMethod(
        m_camera, method, Qt::DirectConnection,
        Q_RETURN_ARG(QVariant, imageValue));

    const QImage image = imageValue.value<QImage>();
    const qint64 capturedAtMs = QDateTime::currentMSecsSinceEpoch();
    const qint64 captureDurationMs =
        persist && durationTimer.isValid() ? durationTimer.elapsed() : 0;
    QString error;
    if (!invoked) {
        error = QStringLiteral("Camera does not expose capture()");
    } else if (image.isNull()) {
        error = cameraProperty(m_camera, "statusText").toString();
        if (error.isEmpty())
            error = QStringLiteral("Camera capture failed");
    }

    QVariantMap result = deviceState(error);
    result.insert(QStringLiteral("ok"), image.isNull() ? false : true);
    result.insert(QStringLiteral("image"), imageValue);
    result.insert(QStringLiteral("error"), error);
    if (persist) {
        quint64 frameSequence = 0;
        if (!image.isNull()) {
            QMutexLocker locker(&m_diagnosticsMutex);
            frameSequence = ++m_frameSequence;
        }
        const QVariant deviceFrameNumber = firstCameraProperty(
            m_camera, {"frameNumber", "lastFrameNumber", "frameId"});
        const QVariant triggerSequenceValue = cameraProperty(m_camera, "triggerSequence");
        const quint64 triggerSequence = triggerSequenceValue.toULongLong() > 0
                ? triggerSequenceValue.toULongLong() : captureSequence;
        const QString sourceKind =
            m_camera && QString::fromLatin1(m_camera->metaObject()->className())
                                .contains(QStringLiteral("Simulated"), Qt::CaseInsensitive)
                ? QStringLiteral("simulated") : QStringLiteral("live");
        result.insert(QStringLiteral("captureRequestId"), captureRequestId);
        result.insert(QStringLiteral("attemptId"), attemptId);
        result.insert(QStringLiteral("captureSequence"), captureSequence);
        result.insert(QStringLiteral("triggerSequence"), triggerSequence);
        result.insert(QStringLiteral("frameSequence"), frameSequence);
        result.insert(QStringLiteral("requestedAtMs"), requestedAtMs);
        result.insert(QStringLiteral("capturedAtMs"), capturedAtMs);
        result.insert(QStringLiteral("capturedAt"),
                      QDateTime::fromMSecsSinceEpoch(
                          capturedAtMs, QTimeZone::UTC).toString(Qt::ISODate));
        result.insert(QStringLiteral("captureDurationMs"), captureDurationMs);
        result.insert(QStringLiteral("deviceFrameNumber"),
                      deviceFrameNumber.isValid()
                          ? deviceFrameNumber.toString() : QString());
        result.insert(QStringLiteral("triggerSource"),
                      cameraProperty(m_camera, "triggerSource").toString());
        result.insert(QStringLiteral("sourceKind"), sourceKind);
    }
    // 连续预览只取帧，不每帧刷新相机状态，避免 QML 侧无谓重建
    if (persist)
        emitState();
    if (persist)
        emit captureAttemptFinished(attemptId, result);
    return result;
}

QVariantMap CameraWorker::deviceState(const QString &error) const
{
    return deviceStateFromSnapshot(readSnapshot(), error);
}

QVariantMap CameraWorker::readSnapshot() const
{
    QVariantMap parameters;
    bool parametersInvoked = false;
    if (m_camera
        && m_camera->metaObject()->indexOfMethod("parameterValues()") >= 0) {
        parametersInvoked = QMetaObject::invokeMethod(
            m_camera, "parameterValues", Qt::DirectConnection,
            Q_RETURN_ARG(QVariantMap, parameters));
    }
    QVariantMap schema;
    bool schemaInvoked = false;
    if (m_camera
        && m_camera->metaObject()->indexOfMethod("parameterSchema()") >= 0) {
        schemaInvoked = QMetaObject::invokeMethod(
            m_camera, "parameterSchema", Qt::DirectConnection,
            Q_RETURN_ARG(QVariantMap, schema));
    }
    QVariantMap snapshot{
        {QStringLiteral("parameters"), parameters},
        {QStringLiteral("parametersInvoked"), parametersInvoked}
    };
    if (schemaInvoked)
        snapshot.insert(QStringLiteral("parameterSchema"), schema);
    return snapshot;
}

QVariantMap CameraWorker::deviceStateFromSnapshot(
    const QVariantMap &snapshot, const QString &error) const
{
    QVariantMap state{
        {QStringLiteral("available"), m_camera != nullptr},
        {QStringLiteral("connected"), cameraProperty(m_camera, "connected").toBool()},
        {QStringLiteral("statusText"), cameraProperty(m_camera, "statusText").toString()},
        {QStringLiteral("imagePath"), cameraProperty(m_camera, "imagePath").toString()},
        {QStringLiteral("width"), cameraProperty(m_camera, "width").toInt()},
        {QStringLiteral("height"), cameraProperty(m_camera, "height").toInt()},
        {QStringLiteral("connectionType"),
         cameraProperty(m_camera, "connectionType").toString()},
        {QStringLiteral("parameters"), snapshot.value(QStringLiteral("parameters"))},
        {QStringLiteral("error"), error}
    };
    if (snapshot.contains(QStringLiteral("parameterSchema")))
        state.insert(QStringLiteral("parameterSchema"),
                     snapshot.value(QStringLiteral("parameterSchema")));
    return state;
}

QVariantMap CameraWorker::operationResult(bool ok, const QString &error) const
{
    return {
        {QStringLiteral("ok"), ok},
        {QStringLiteral("error"), error},
        {QStringLiteral("state"), deviceState(error)}
    };
}

void CameraWorker::emitState()
{
    emit stateChanged(deviceState());
}

void CameraWorker::invokeVoid(const char *method)
{
    if (m_camera)
        QMetaObject::invokeMethod(m_camera, method, Qt::DirectConnection);
}

void CameraWorker::releaseDevice(QThread *homeThread)
{
    if (!m_camera)
        return;

    invokeVoid("disconnect");
    if (homeThread && m_camera->thread() != homeThread)
        m_camera->moveToThread(homeThread);
    m_camera = nullptr;
}
