#ifndef CAMERAWORKER_H
#define CAMERAWORKER_H

#include <QObject>
#include <QImage>
#include <QMutex>
#include <QVariantMap>

class QThread;

// Owns one camera object after it has been moved to a dedicated I/O thread.
// All device access must happen through this object, never from the UI thread.
class CameraWorker : public QObject
{
    Q_OBJECT

public:
    explicit CameraWorker(QObject *camera, QObject *parent = nullptr);
    ~CameraWorker() override = default;

    // Synchronous entry point used only by background script workers.
    Q_INVOKABLE QVariantMap captureBlocking();
    Q_INVOKABLE QVariantMap applyParametersBlocking(const QVariantMap &parameters);
    Q_INVOKABLE QVariantMap readSnapshotBlocking();

    // Called in the worker thread. The device is moved back before deletion so
    // the plugin remains responsible for its normal lifecycle.
    void releaseDevice(QThread *homeThread);

public slots:
    void refreshState();
    void connectCamera(quint64 requestId);
    void disconnectCamera(quint64 requestId);
    void capture(quint64 requestId);
    void readParameters(quint64 requestId);
    void applyParameters(quint64 requestId, const QVariantMap &parameters);
    void startPreview(int intervalMs);
    void stopPreview();

signals:
    void stateChanged(const QVariantMap &state);
    void captureFinished(quint64 requestId, const QVariantMap &result);
    void operationFinished(quint64 requestId, const QString &operation,
                           const QVariantMap &result);
    void previewFrame(const QImage &image);
    void previewFinished(const QString &error);
    void captureAttemptStarted(quint64 attemptId, qint64 requestedAtMs);
    void captureAttemptFinished(quint64 attemptId, const QVariantMap &result);

private:
    QVariantMap captureFrame(bool persist, quint64 captureRequestId = 0);
    QVariantMap applyParametersToDevice(const QVariantMap &parameters);
    QVariantMap readSnapshot() const;
    QVariantMap deviceStateFromSnapshot(const QVariantMap &snapshot,
                                        const QString &error = QString()) const;
    QVariantMap deviceState(const QString &error = QString()) const;
    QVariantMap operationResult(bool ok, const QString &error) const;
    void emitState();
    void invokeVoid(const char *method);

    QObject *m_camera{nullptr};
    class QTimer *m_previewTimer{nullptr};
    QMutex m_diagnosticsMutex;
    quint64 m_attemptSequence{0};
    quint64 m_frameSequence{0};
};

#endif // CAMERAWORKER_H
