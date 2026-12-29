#ifndef ACQUISITIONDIAGNOSTICS_H
#define ACQUISITIONDIAGNOSTICS_H

#include <QHash>
#include <QList>
#include <QObject>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class AcquisitionDiagnostics : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QVariantMap snapshot READ snapshot NOTIFY diagnosticsChanged)
    Q_PROPERTY(QVariantList cameras READ cameras NOTIFY diagnosticsChanged)
    Q_PROPERTY(QVariantList jobs READ jobs NOTIFY diagnosticsChanged)
    Q_PROPERTY(QVariantMap lastObservation READ lastObservation
               NOTIFY lastObservationChanged)

public:
    explicit AcquisitionDiagnostics(QObject *parent = nullptr);

    Q_INVOKABLE QVariantMap snapshot() const;
    QVariantList cameras() const;
    QVariantList jobs() const;
    QVariantMap lastObservation() const { return m_lastObservation; }

    Q_INVOKABLE QVariantMap setCameraPolicy(const QString &camera,
                                            const QVariantMap &policy);
    Q_INVOKABLE QVariantMap cameraPolicy(const QString &camera) const;
    Q_INVOKABLE QVariantMap cameraDiagnostics(const QString &camera) const;
    Q_INVOKABLE QVariantMap attemptDiagnostics(const QString &camera,
                                               quint64 attemptId) const;
    Q_INVOKABLE QVariantMap recordAttemptStarted(
        const QString &camera, quint64 attemptId,
        qint64 requestedAtMs = -1, const QVariantMap &context = {});
    Q_INVOKABLE QVariantMap recordAttemptFinished(
        const QString &camera, quint64 attemptId,
        const QVariantMap &observation, qint64 finishedAtMs = -1);
    Q_INVOKABLE QVariantMap recordConnectionState(
        const QString &camera, bool connected, qint64 changedAtMs = -1,
        const QVariantMap &context = {});
    Q_INVOKABLE QVariantMap checkTimeouts(qint64 nowMs = -1);
    Q_INVOKABLE QVariantMap beginJob(
        const QString &jobId, const QVariantMap &requiredFrames,
        int timeoutMs = 0);
    Q_INVOKABLE bool linkAttempt(const QString &jobId, const QString &camera,
                                 quint64 attemptId);
    Q_INVOKABLE QVariantMap cancelJob(const QString &jobId,
                                      const QString &reason = QString());
    Q_INVOKABLE QVariantMap completeJob(const QString &jobId, bool ok,
                                        const QVariantMap &detail = {});
    Q_INVOKABLE QVariantMap jobDiagnostics(const QString &jobId) const;
    Q_INVOKABLE void clear();
    Q_INVOKABLE void resetCamera(const QString &camera);

signals:
    void diagnosticsChanged();
    void cameraUpdated(const QString &camera);
    void jobUpdated(const QString &jobId);
    void jobFramesComplete(const QString &jobId, const QVariantMap &job);
    void jobCompleted(const QString &jobId, bool ok, const QVariantMap &job);
    void jobTimedOut(const QString &jobId, const QVariantMap &job);
    void anomalyDetected(const QString &camera, const QString &kind,
                         const QString &message);
    void lastObservationChanged();

private slots:
    void onTimer();

private:
    struct CameraPolicy {
        int timeoutMs{5000};
        int staleAfterMs{5000};
        int recoveryFrames{2};
        int expectedPeriodMs{0};
    };
    struct Attempt {
        QString camera;
        QString key;
        QString jobId;
        qint64 requestedAtMs{0};
        bool timedOut{false};
        QVariantMap context;
    };
    struct CameraRuntime {
        CameraPolicy policy;
        qint64 firstRequestAtMs{0};
        qint64 lastRequestAtMs{0};
        qint64 lastFinishedAtMs{0};
        qint64 lastSuccessAtMs{0};
        qint64 lastFailureAtMs{0};
        qint64 lastDurationMs{0};
        quint64 requestCount{0};
        quint64 successCount{0};
        quint64 failureCount{0};
        quint64 timeoutCount{0};
        quint64 lateCount{0};
        quint64 duplicateCount{0};
        quint64 staleCount{0};
        quint64 droppedCount{0};
        quint64 totalDurationMs{0};
        quint64 maxDurationMs{0};
        int consecutiveSuccess{0};
        int consecutiveFailure{0};
        int recoveryFramesRemaining{0};
        QString recoveryState{QStringLiteral("idle")};
        quint64 lastCaptureSequence{0};
        quint64 lastFrameSequence{0};
        quint64 lastTriggerSequence{0};
        quint64 connectCount{0};
        quint64 reconnectCount{0};
        quint64 disconnectCount{0};
        bool hasConnected{false};
        qint64 lastConnectedAtMs{0};
        qint64 lastDisconnectedAtMs{0};
        qint64 lastConnectionChangeAtMs{0};
        QString connectionState{QStringLiteral("unknown")};
        QString lastFrameIdentity;
        QList<qint64> recentDurations;
        QHash<QString, QVariantMap> recentAttempts;
        QStringList recentAttemptOrder;
        QList<Attempt> anomalies;
        QHash<QString, Attempt> inflight;
        QHash<QString, Attempt> timedOut;
    };
    struct JobRuntime {
        QString jobId;
        QHash<QString, int> required;
        QHash<QString, int> received;
        QVariantList frames;
        QString status{QStringLiteral("waiting")};
        QString detail;
        qint64 createdAtMs{0};
        qint64 framesCompletedAtMs{0};
        qint64 completedAtMs{0};
        int timeoutMs{0};
    };

    static QString attemptKey(quint64 attemptId);
    static qint64 currentMs();
    CameraPolicy normalizedPolicy(const QVariantMap &policy) const;
    QVariantMap policyMap(const CameraPolicy &policy) const;
    QVariantMap cameraMap(const CameraRuntime &runtime) const;
    QVariantMap jobMap(const JobRuntime &job) const;
    void recordAnomaly(CameraRuntime &runtime, const QString &kind,
                       const QString &message, qint64 atMs = -1);
    void updateTimer();
    bool jobHasAllRequiredFrames(const JobRuntime &job) const;
    QString missingFramesText(const JobRuntime &job) const;
    QVariantMap markJobTimedOut(JobRuntime &job, qint64 timestamp);
    void assignFrameToJob(const Attempt &attempt, CameraRuntime &runtime,
                          const QVariantMap &observation);

    QHash<QString, CameraRuntime> m_cameras;
    QHash<QString, JobRuntime> m_jobs;
    QStringList m_cameraOrder;
    QStringList m_jobOrder;
    QVariantMap m_lastObservation;
    QTimer m_timer;
};

#endif
