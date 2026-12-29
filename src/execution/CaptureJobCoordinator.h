#ifndef CAPTUREJOBCOORDINATOR_H
#define CAPTUREJOBCOORDINATOR_H

#include <QHash>
#include <QObject>
#include <QPointer>
#include <QSet>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

#include "cameras/AcquisitionDiagnostics.h"

class CaptureJobCoordinator : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QObject *acquisitionDiagnostics READ acquisitionDiagnosticsObject
               WRITE setAcquisitionDiagnostics NOTIFY acquisitionDiagnosticsChanged)
    Q_PROPERTY(QVariantList jobs READ jobs NOTIFY jobsChanged)
    Q_PROPERTY(QVariantList activeJobs READ activeJobs NOTIFY jobsChanged)
    Q_PROPERTY(int activeJobCount READ activeJobCount NOTIFY jobsChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY jobsChanged)
    Q_PROPERTY(QVariantMap lastResult READ lastResult NOTIFY lastResultChanged)
    Q_PROPERTY(QVariantMap statistics READ statistics NOTIFY statisticsChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    Q_PROPERTY(int historyLimit READ historyLimit WRITE setHistoryLimit
               NOTIFY configurationChanged)
    Q_PROPERTY(int defaultTimeoutMs READ defaultTimeoutMs WRITE setDefaultTimeoutMs
               NOTIFY configurationChanged)

public:
    explicit CaptureJobCoordinator(QObject *parent = nullptr);

    QObject *acquisitionDiagnosticsObject() const;
    AcquisitionDiagnostics *acquisitionDiagnostics() const;
    void setAcquisitionDiagnostics(QObject *diagnostics);

    QVariantList jobs() const;
    QVariantList activeJobs() const;
    int activeJobCount() const;
    bool busy() const;
    QVariantMap lastResult() const { return m_lastResult; }
    QVariantMap statistics() const;
    QString lastError() const { return m_lastError; }
    int historyLimit() const { return m_historyLimit; }
    void setHistoryLimit(int limit);
    int defaultTimeoutMs() const { return m_defaultTimeoutMs; }
    void setDefaultTimeoutMs(int timeoutMs);

    Q_INVOKABLE QVariantMap configureJob(const QVariantMap &definition);
    Q_INVOKABLE QVariantMap startJob(const QString &jobId, qint64 nowMs = -1);
    Q_INVOKABLE QVariantMap startCaptureJob(const QVariantMap &definition,
                                            qint64 nowMs = -1);
    Q_INVOKABLE QVariantMap recordCaptureResult(const QString &jobId,
                                                const QString &viewId,
                                                const QVariantMap &observation);
    Q_INVOKABLE QVariantMap recordScriptResult(const QString &jobId,
                                               const QString &viewId,
                                               bool ok,
                                               const QVariantMap &result = {});
    Q_INVOKABLE QVariantMap checkTimeouts(qint64 nowMs = -1);
    Q_INVOKABLE QVariantMap cancelJob(const QString &jobId,
                                      const QString &reason = {});
    Q_INVOKABLE QVariantMap retryJob(const QString &jobId,
                                     bool autoStart = true,
                                     qint64 nowMs = -1);
    Q_INVOKABLE QVariantMap submitVerdict(const QString &jobId, bool ok,
                                          const QVariantMap &detail = {});
    Q_INVOKABLE QVariantMap finalizeJob(const QString &jobId,
                                        const QVariantMap &detail = {});

    Q_INVOKABLE QVariantMap job(const QString &jobId) const;
    Q_INVOKABLE QVariantMap summary(const QString &jobId) const;
    Q_INVOKABLE QVariantList missingRequiredViews(const QString &jobId) const;
    Q_INVOKABLE bool canJudge(const QString &jobId) const;
    Q_INVOKABLE QVariantMap stationHandshakePayload(const QString &jobId) const;
    Q_INVOKABLE QVariantList productionRecords(const QString &jobId) const;
    Q_INVOKABLE bool removeJob(const QString &jobId);
    Q_INVOKABLE int clearFinished();

signals:
    void acquisitionDiagnosticsChanged();
    void jobsChanged();
    void configurationChanged();
    void lastResultChanged();
    void statisticsChanged();
    void lastErrorChanged();
    void jobUpdated(const QString &jobId, const QVariantMap &job);
    void viewDispatchRequested(const QString &jobId, const QString &viewId,
                               const QVariantMap &request);
    void viewResultRecorded(const QString &jobId, const QString &viewId,
                            const QVariantMap &viewResult);
    void verdictReady(const QString &jobId, const QVariantMap &summary);
    void verdictRejected(const QString &jobId, const QString &code,
                         const QString &reason, const QVariantList &missing);
    void jobCompleted(const QString &jobId, bool ok, const QVariantMap &result);
    void jobCancelled(const QString &jobId, const QVariantMap &result);
    void jobTimedOut(const QString &jobId, const QVariantMap &result);
    void jobFinished(const QString &jobId, const QVariantMap &result);
    void stationResultReady(const QString &jobId, const QVariantMap &payload);
    void productionRecordReady(const QString &jobId, const QString &viewId,
                               const QVariantMap &record);
    void anomalyDetected(const QString &jobId, const QString &viewId,
                         const QString &code, const QString &message);

private:
    struct ViewDefinition {
        QString viewId;
        QString camera;
        QString triggerId;
        bool required{true};
        bool scriptRequired{false};
        int scriptIndex{-1};
        QString scriptName;
        int timeoutMs{30000};
        QVariantMap metadata;
    };

    struct ViewRuntime {
        ViewDefinition definition;
        QString status{QStringLiteral("pending")};
        QString requestId;
        qint64 dispatchedAtMs{0};
        qint64 deadlineAtMs{0};
        qint64 captureCompletedAtMs{0};
        qint64 scriptCompletedAtMs{0};
        qint64 completedAtMs{0};
        QVariantMap capture;
        QVariantMap script;
        QVariantList reasons;
        QVariantList lateEvidence;
        QSet<QString> lateEvidenceKeys;
        int ignoredDuplicateCount{0};
        bool timedOut{false};
    };

    struct JobRuntime {
        QString jobId;
        QString workpieceId;
        QString runId;
        QString mode;
        QString failurePolicy;
        bool autoFinalize{true};
        int timeoutMs{30000};
        int attempt{1};
        QString status{QStringLiteral("configured")};
        QString requestPrefix;
        QStringList viewOrder;
        QHash<QString, ViewDefinition> definitions;
        QHash<QString, ViewRuntime> views;
        QHash<QString, QString> acceptedFrameOwners;
        QHash<QString, QString> acceptedAttemptOwners;
        QVariantMap productionContext;
        QVariantMap metadata;
        QVariantList attemptHistory;
        QVariantList dispatchLog;
        QVariantMap verdictDetail;
        QString detail;
        qint64 createdAtMs{0};
        qint64 startedAtMs{0};
        qint64 deadlineAtMs{0};
        qint64 completedAtMs{0};
        bool verdictReadyEmitted{false};
        bool productionEmitted{false};
        bool stationEmitted{false};
        bool finished{false};
    };

    static bool isTerminalStatus(const QString &status);
    static bool isTerminalView(const QString &status);
    static QString normalizedStatusVerdict(bool executionOk,
                                           const QString &rawVerdict);
    static QVariantMap reasonEntry(const QString &code, const QString &kind,
                                   const QString &message, bool blocking = true,
                                   const QVariantMap &detail = {});
    static QString eventIso(qint64 timestampMs);
    static QString timedOutMessage(int timeoutMs, qint64 duration);

    void setLastError(const QString &error);
    void setLastResult(const QVariantMap &result);
    void bumpStat(const QString &key, quint64 amount = 1);

    QVariantMap initializeJob(const QVariantMap &definition);
    void resetAttempt(JobRuntime &job, int attempt, qint64 nowMs);
    QVariantMap startCurrentAttempt(JobRuntime &job, qint64 nowMs);
    QVariantMap dispatchView(JobRuntime &job, const QString &viewId, qint64 nowMs);
    void dispatchInitialViews(JobRuntime &job, qint64 nowMs);
    void dispatchNextSerialView(JobRuntime &job, qint64 nowMs);
    void skipRemainingViews(JobRuntime &job, const QString &code,
                            const QString &message, const QString &status,
                            qint64 nowMs);
    void completeView(JobRuntime &job, ViewRuntime &view, const QString &status,
                      const QString &verdict, qint64 completedAtMs);
    void updateReadiness(JobRuntime &job, qint64 nowMs);
    void finishTimedOutJob(JobRuntime &job, qint64 nowMs,
                           const QString &reason);
    QVariantMap submitVerdictInternal(JobRuntime &job, bool ok,
                                      const QVariantMap &detail, qint64 nowMs);
    void emitProductionRecords(JobRuntime &job);
    void emitStationResult(JobRuntime &job);
    void archiveAttempt(JobRuntime &job);
    void pruneHistory();

    QVariantList aggregateReasons(const JobRuntime &job) const;
    QVariantMap countsMap(const JobRuntime &job) const;
    QVariantMap viewMap(const JobRuntime &job, const ViewRuntime &view) const;
    QVariantMap jobMap(const JobRuntime &job, bool includeHistory = true) const;
    QVariantMap attemptSnapshot(const JobRuntime &job) const;
    QVariantMap stationPayloadFor(const JobRuntime &job) const;
    QVariantMap productionRecordFor(const JobRuntime &job,
                                    const ViewRuntime &view, int index) const;
    QVariantList productionRecordsFor(const JobRuntime &job) const;

    QVariantMap captureObservation(const JobRuntime &job, const ViewRuntime &view,
                                   const QVariantMap &observation,
                                   QVariantMap *rawDiagnostics) const;
    bool findJobView(const QString &jobId, const QString &viewId,
                     JobRuntime **job, ViewRuntime **view);

    QPointer<AcquisitionDiagnostics> m_acquisitionDiagnostics;
    QHash<QString, JobRuntime> m_jobs;
    QStringList m_jobOrder;
    QVariantMap m_lastResult;
    QString m_lastError;
    QHash<QString, quint64> m_statistics;
    QSet<QString> m_accountedProductionKeys;
    int m_historyLimit{200};
    int m_defaultTimeoutMs{30000};
};

#endif // CAPTUREJOBCOORDINATOR_H
