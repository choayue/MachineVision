#ifndef POSTGRESWORKER_H
#define POSTGRESWORKER_H

#include <QObject>
#include <QQueue>
#include <QSqlDatabase>
#include <QVariantMap>

class QTimer;
class QSqlError;
class ProductionJournal;

class PostgresWorker final : public QObject
{
    Q_OBJECT

public:
    explicit PostgresWorker(QObject *parent = nullptr);
    ~PostgresWorker() override;

public slots:
    void openJournal(const QString &baseDirectory, const QVariantMap &options);
    void configureJournal(const QVariantMap &options);
    void registerTemplate(const QString &templateId, int version,
                          const QString &name, const QVariantMap &schema);
    void registerQualitySpec(const QVariantMap &spec);
    int nextQualitySpecVersion(const QString &specId);
    void resolveNextQualitySpecVersion(quint64 requestId, const QString &specId);
    void configureOutput(const QString &outputId, const QString &name,
                         const QString &adapter, const QVariantMap &configuration,
                         bool enabled);
    void connectDatabase(const QVariantMap &settings);
    void disconnectDatabase();
    void writeRun(const QVariantMap &record);
    void writeInspection(const QVariantMap &record);
    void writeLog(const QVariantMap &record);
    void queryData(quint64 requestId, const QString &dataset, const QVariantMap &options);
    void setWorkpieceIdentity(const QString &recordId, const QString &serialNumber,
                              const QString &batchNumber);
    void createRework(const QString &recordId, const QString &originalRecordId,
                      const QVariantMap &overrides);
    void queueMesDelivery(const QString &deliveryId, const QString &recordId,
                          const QString &target, const QVariantMap &payload);
    void recordMesDeliveryAttempt(const QString &deliveryId, bool succeeded,
                                  const QVariantMap &receipt, const QString &errorText,
                                  int retryDelaySeconds);
    void requeueMesDelivery(const QString &deliveryId);
    void recordOutputDeliveryAttempt(const QString &deliveryId, bool succeeded,
                                     const QVariantMap &receipt, const QString &errorText,
                                     int retryDelaySeconds);
    void requeueOutputDelivery(const QString &deliveryId);
    void requeueFailedOutputDeliveries();
    void retryFailedJobs();
    void pruneAttachments();
    void shutdown();

signals:
    void connectionStateChanged(bool connected, bool connecting,
                                const QString &status, const QString &error);
    void pendingChanged(int count);
    void jobStored(int kind);
    void jobFailed(int kind, const QString &error);
    void journalStateChanged(int localSavedCount, int pendingCount, int failedCount,
                             int syncedCount, bool limitReached, const QString &path);
    void journalMetadataChanged(const QVariantMap &metadata);
    void journalError(const QString &error);
    void qualitySpecRegistered(bool ok, const QString &specId, int version,
                               const QString &error);
    void qualitySpecNextVersionResolved(quint64 requestId, const QString &specId,
                                        int version);
    void recordTemplateRegistered(bool ok, const QString &templateId, int version,
                                  const QString &checksum, const QString &error);
    void outputTargetConfigured(bool ok, const QString &outputId,
                                const QString &error);
    void queryFinished(quint64 requestId, bool ok, const QVariantMap &result,
                       const QString &error);

private:
    enum JobKind : int {
        RunJob = 0,
        InspectionJob = 1,
        LogJob = 2
    };

    struct Job {
        JobKind kind{RunJob};
        QVariantMap record;
        int attempts{0};
    };

    bool openDatabase(const QVariantMap &settings);
    bool ensureSchema();
    bool syncJournalMetadata();
    bool flushQueue();
    bool flushJournal();
    bool executeJob(const Job &job);
    bool executeDurableJob(const QVariantMap &record, int kind, QSqlError *error = nullptr);
    bool writeRunRecord(const QVariantMap &record);
    bool writeInspectionRecord(const QVariantMap &record);
    bool writeLogRecord(const QVariantMap &record);
    bool writeWorkpieceRecord(const QVariantMap &record);
    bool ensureRunExists(const QVariantMap &record);
    void enqueue(const Job &job);
    void publishJournalState();
    bool useJournalForQuery(const QString &dataset) const;
    void queryJournal(quint64 requestId, const QString &dataset,
                      const QVariantMap &options);
    void closeDatabase();
    void markConnectionFailure(const QString &error);
    void scheduleReconnect();
    void publishConnectionState(bool connected, bool connecting,
                                const QString &status, const QString &error);

    QSqlDatabase m_database;
    QString m_connectionName{QStringLiteral("machinevision_postgres_worker")};
    QVariantMap m_settings;
    QQueue<Job> m_queue;
    QTimer *m_retryTimer{nullptr};
    ProductionJournal *m_journal{nullptr};
    bool m_desired{false};
    bool m_connected{false};
    bool m_connecting{false};
};

#endif // POSTGRESWORKER_H
