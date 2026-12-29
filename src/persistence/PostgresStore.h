#ifndef POSTGRESSTORE_H
#define POSTGRESSTORE_H

#include <QObject>
#include <QThread>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class PostgresWorker;

class PostgresStore : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool enabled READ enabled NOTIFY configurationChanged)
    Q_PROPERTY(bool connected READ connected NOTIFY connectionStateChanged)
    Q_PROPERTY(bool connecting READ connecting NOTIFY connectionStateChanged)
    Q_PROPERTY(bool usingEnvironment READ usingEnvironment NOTIFY configurationChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY statusChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    Q_PROPERTY(QString configurationPath READ configurationPath CONSTANT)
    Q_PROPERTY(QString machineName READ machineName NOTIFY configurationChanged)
    Q_PROPERTY(QString stationName READ stationName NOTIFY configurationChanged)
    Q_PROPERTY(int pendingCount READ pendingCount NOTIFY pendingCountChanged)
    Q_PROPERTY(int storedCount READ storedCount NOTIFY storedCountChanged)
    Q_PROPERTY(int localSavedCount READ localSavedCount NOTIFY journalCountsChanged)
    Q_PROPERTY(int failedCount READ failedCount NOTIFY journalCountsChanged)
    Q_PROPERTY(int syncedCount READ syncedCount NOTIFY journalCountsChanged)
    Q_PROPERTY(bool journalHealthy READ journalHealthy NOTIFY journalStateChanged)
    Q_PROPERTY(bool queueLimitReached READ queueLimitReached NOTIFY journalCountsChanged)
    Q_PROPERTY(QString journalPath READ journalPath CONSTANT)
    Q_PROPERTY(QVariantMap storagePolicy READ storagePolicy NOTIFY configurationChanged)
    Q_PROPERTY(QVariantMap journalMetadata READ journalMetadata NOTIFY journalMetadataChanged)
    Q_PROPERTY(int journalSchemaVersion READ journalSchemaVersion NOTIFY journalMetadataChanged)
    Q_PROPERTY(QString migrationBackupPath READ migrationBackupPath NOTIFY journalMetadataChanged)
    Q_PROPERTY(int attachmentCount READ attachmentCount NOTIFY journalMetadataChanged)
    Q_PROPERTY(qint64 attachmentBytes READ attachmentBytes NOTIFY journalMetadataChanged)
    Q_PROPERTY(int attachmentMissingCount READ attachmentMissingCount NOTIFY journalMetadataChanged)
    Q_PROPERTY(qint64 diskAvailableBytes READ diskAvailableBytes NOTIFY journalMetadataChanged)
    Q_PROPERTY(bool storageWarning READ storageWarning NOTIFY journalMetadataChanged)

public:
    explicit PostgresStore(QObject *parent = nullptr);
    ~PostgresStore() override;

    bool enabled() const;
    bool connected() const { return m_connected; }
    bool connecting() const { return m_connecting; }
    bool usingEnvironment() const { return m_usingEnvironment; }
    QString statusText() const { return m_statusText; }
    QString lastError() const { return m_lastError; }
    QString configurationPath() const;
    QString machineName() const;
    QString stationName() const;
    int pendingCount() const { return m_pendingCount; }
    int storedCount() const { return m_storedCount; }
    int localSavedCount() const { return m_localSavedCount; }
    int failedCount() const { return m_failedCount; }
    int syncedCount() const { return m_syncedCount; }
    bool journalHealthy() const { return m_journalHealthy; }
    bool queueLimitReached() const { return m_queueLimitReached; }
    QString journalPath() const;
    QVariantMap storagePolicy() const;
    QVariantMap journalMetadata() const { return m_journalMetadata; }
    int journalSchemaVersion() const;
    QString migrationBackupPath() const;
    int attachmentCount() const;
    qint64 attachmentBytes() const;
    int attachmentMissingCount() const;
    qint64 diskAvailableBytes() const;
    bool storageWarning() const;

    Q_INVOKABLE QVariantMap configuration() const;
    Q_INVOKABLE bool applyConfiguration(const QVariantMap &configuration);
    Q_INVOKABLE void connectDatabase();
    Q_INVOKABLE void disconnectDatabase();
    Q_INVOKABLE QString newRunId() const;
    Q_INVOKABLE QString currentTimestamp() const;

    Q_INVOKABLE bool beginProductionRun(const QVariantMap &record);
    Q_INVOKABLE bool recordInspection(const QVariantMap &record);
    Q_INVOKABLE bool finishProductionRun(const QVariantMap &record);
    Q_INVOKABLE bool recordLog(const QString &timestamp, const QString &level,
                               const QString &source, const QString &message);
    Q_INVOKABLE bool recordError(const QString &source, const QString &message,
                                 const QVariantMap &context = {});
    // 异步查询生产数据；返回请求 id，结果通过 dataQueryFinished 通知。
    Q_INVOKABLE quint64 queryData(const QString &dataset, const QVariantMap &options);
    Q_INVOKABLE bool registerRecordTemplate(const QString &templateId, int version,
                                            const QString &name,
                                            const QVariantMap &schema);
    Q_INVOKABLE bool registerQualitySpec(const QVariantMap &spec);
    Q_INVOKABLE int nextQualitySpecVersion(const QString &specId) const;
    // 异步读取质量规格下一版本；返回请求 id，结果通过
    // qualitySpecNextVersionResolved 通知，避免阻塞界面线程。
    Q_INVOKABLE quint64 requestNextQualitySpecVersion(const QString &specId);
    Q_INVOKABLE bool configureOutputTarget(const QString &outputId, const QString &name,
                                           const QString &adapter,
                                           const QVariantMap &configuration,
                                           bool enabled = true);
    Q_INVOKABLE void setWorkpieceIdentity(const QString &recordId,
                                          const QString &serialNumber,
                                          const QString &batchNumber);
    Q_INVOKABLE QString createRework(const QString &originalRecordId,
                                     const QVariantMap &overrides = {});
    Q_INVOKABLE bool queueMesDelivery(const QString &recordId, const QString &target,
                                      const QVariantMap &payload = {});
    Q_INVOKABLE bool recordMesDeliveryAttempt(const QString &deliveryId, bool succeeded,
                                              const QVariantMap &receipt = {},
                                              const QString &errorText = {},
                                              int retryDelaySeconds = 30);
    Q_INVOKABLE bool requeueMesDelivery(const QString &deliveryId);
    Q_INVOKABLE bool recordOutputDeliveryAttempt(const QString &deliveryId, bool succeeded,
                                                 const QVariantMap &receipt = {},
                                                 const QString &errorText = {},
                                                 int retryDelaySeconds = 30);
    Q_INVOKABLE bool requeueOutputDelivery(const QString &deliveryId);
    Q_INVOKABLE bool requeueFailedOutputDeliveries();
    Q_INVOKABLE void retryFailedRecords();
    Q_INVOKABLE void pruneAttachmentArchive();

signals:
    void configurationChanged();
    void connectionStateChanged();
    void statusChanged();
    void lastErrorChanged();
    void pendingCountChanged();
    void storedCountChanged();
    void journalCountsChanged();
    void journalStateChanged();
    void journalMetadataChanged();
    void connectRequested(const QVariantMap &settings);
    void disconnectRequested();
    void runWriteRequested(const QVariantMap &record);
    void inspectionWriteRequested(const QVariantMap &record);
    void logWriteRequested(const QVariantMap &record);
    void dataQueryRequested(quint64 requestId, const QString &dataset,
                            const QVariantMap &options);
    void journalOpenRequested(const QString &baseDirectory,
                              const QVariantMap &options);
    void journalConfigureRequested(const QVariantMap &options);
    void templateRegisterRequested(const QString &templateId, int version,
                                   const QString &name, const QVariantMap &schema);
    void qualitySpecRegisterRequested(const QVariantMap &spec);
    void qualitySpecNextVersionRequested(quint64 requestId,
                                         const QString &specId);
    void outputTargetConfigureRequested(const QString &outputId, const QString &name,
                                        const QString &adapter,
                                        const QVariantMap &configuration,
                                        bool enabled);
    void workpieceIdentityRequested(const QString &recordId,
                                    const QString &serialNumber,
                                    const QString &batchNumber);
    void reworkRequested(const QString &recordId,
                         const QString &originalRecordId,
                         const QVariantMap &overrides);
    void mesDeliveryQueueRequested(const QString &deliveryId,
                                   const QString &recordId,
                                   const QString &target,
                                   const QVariantMap &payload);
    void mesDeliveryAttemptRequested(const QString &deliveryId, bool succeeded,
                                     const QVariantMap &receipt,
                                     const QString &errorText,
                                     int retryDelaySeconds);
    void mesDeliveryRequeueRequested(const QString &deliveryId);
    void outputDeliveryAttemptRequested(const QString &deliveryId, bool succeeded,
                                        const QVariantMap &receipt,
                                        const QString &errorText,
                                        int retryDelaySeconds);
    void outputDeliveryRequeueRequested(const QString &deliveryId);
    void failedOutputDeliveriesRequeueRequested();
    void retryFailedRecordsRequested();
    void pruneAttachmentsRequested();
    void qualitySpecRegistered(bool ok, const QString &specId, int version,
                               const QString &error);
    void qualitySpecNextVersionResolved(quint64 requestId, const QString &specId,
                                        int version);
    void recordTemplateRegistered(bool ok, const QString &templateId, int version,
                                  const QString &checksum, const QString &error);
    void outputTargetConfigured(bool ok, const QString &outputId,
                                const QString &error);
    void dataQueryFinished(quint64 requestId, bool ok, const QVariantMap &result,
                           const QString &error);

private:
    void handleQueryFinished(quint64 requestId, bool ok, const QVariantMap &result,
                             const QString &error);
    void loadConfiguration();
    QVariantMap normalizedConfiguration(const QVariantMap &configuration) const;
    bool saveConfiguration(const QVariantMap &configuration);
    QVariantMap enrichedRecord(QVariantMap record) const;
    QVariantMap journalOptions() const;
    bool enqueueLog(QVariantMap record);
    void setStatus(const QString &status);
    void setLastError(const QString &error);
    void setPendingCount(int count);

    QThread m_workerThread;
    PostgresWorker *m_worker{nullptr};
    QVariantMap m_configuration;
    QString m_statusText{QStringLiteral("PostgreSQL 未配置")};
    QString m_lastError;
    bool m_connected{false};
    bool m_connecting{false};
    bool m_usingEnvironment{false};
    int m_pendingCount{0};
    int m_storedCount{0};
    int m_localSavedCount{0};
    int m_failedCount{0};
    int m_syncedCount{0};
    bool m_journalHealthy{false};
    bool m_queueLimitReached{false};
    QVariantMap m_journalMetadata;
    quint64 m_querySequence{0};
    quint64 m_qualitySpecVersionSequence{0};
};

#endif // POSTGRESSTORE_H
