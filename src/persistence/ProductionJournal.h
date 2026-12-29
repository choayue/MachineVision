#ifndef PRODUCTIONJOURNAL_H
#define PRODUCTIONJOURNAL_H

#include <QDateTime>
#include <QSqlDatabase>
#include <QVariantList>
#include <QVariantMap>

class ProductionJournal final
{
public:
    enum JobKind : int {
        RunJob = 0,
        InspectionJob = 1,
        LogJob = 2,
        WorkpieceJob = 3
    };

    ProductionJournal();
    ~ProductionJournal();

    bool open(const QString &baseDirectory, const QVariantMap &options,
              QString *error = nullptr);
    void close();
    bool isOpen() const;
    QString databasePath() const;
    int schemaVersion() const;
    QString migrationBackupPath() const;

    bool configure(const QVariantMap &options, QString *error = nullptr);
    bool saveEvent(int kind, const QVariantMap &record, QString *jobId = nullptr,
                   QString *error = nullptr);
    QVariantMap nextPendingJob(int kind = -1);
    bool markSynced(const QString &jobId, int kind);
    bool markFailed(const QString &jobId, int kind, const QString &error,
                    bool retryable, int delayMs);
    bool retryFailedJobs(QString *error = nullptr);

    QVariantMap query(const QString &dataset, const QVariantMap &options,
                      bool *ok, QString *error) const;
    QVariantMap stateCounts() const;
    bool pruneAttachments(QString *error = nullptr);

    bool setWorkpieceIdentity(const QString &recordId, const QString &serialNumber,
                              const QString &batchNumber, QString *error = nullptr);
    QString createRework(const QString &originalRecordId, const QVariantMap &overrides,
                         QString *error = nullptr);

    bool registerTemplate(const QString &templateId, int version, const QString &name,
                          const QVariantMap &schema, QString *error = nullptr);
    QVariantMap templates(bool *ok, QString *error) const;
    QVariantMap templateVersion(const QString &templateId, int version,
                                bool *ok, QString *error) const;
    bool registerQualitySpec(const QVariantMap &spec, QString *error = nullptr);
    int nextQualitySpecVersion(const QString &specId) const;

    bool configureOutput(const QString &outputId, const QString &name,
                         const QString &adapter, const QVariantMap &configuration,
                         bool enabled, QString *error = nullptr);
    bool recordOutputDeliveryAttempt(const QString &deliveryId, bool succeeded,
                                     const QVariantMap &receipt,
                                     const QString &errorText,
                                     int retryDelaySeconds,
                                     QString *error = nullptr);
    bool requeueOutputDelivery(const QString &deliveryId, QString *error = nullptr);
    int requeueFailedOutputDeliveries(QString *error = nullptr);

    bool queueMesDelivery(const QString &recordId, const QString &target,
                          const QVariantMap &payload, QString *deliveryId = nullptr,
                          QString *error = nullptr);
    bool recordMesDeliveryAttempt(const QString &deliveryId, bool succeeded,
                                  const QVariantMap &receipt, const QString &errorText,
                                  int retryDelaySeconds, QString *error = nullptr);
    bool requeueMesDelivery(const QString &deliveryId, QString *error = nullptr);

private:
    bool ensureSchema(QString *error);
    bool migrateLegacySchema(QString *error);
    bool migrateBindingAndCalibrationSchema(QString *error);
    bool beginTransaction(QString *error = nullptr);
    bool commitTransaction(QString *error = nullptr);
    void rollbackTransaction();
    bool enqueueJob(int kind, const QVariantMap &record, const QString &dedupeKey,
                    const QString &recordId, QString *jobId, QString *error);
    QVariantMap snapshotWorkpiece(const QString &recordId) const;
    QVariantMap snapshotInspection(const QVariantMap &record) const;
    bool upsertWorkpieceFromRun(const QVariantMap &record, QString *recordId,
                                QString *error);
    bool upsertInspection(const QVariantMap &record, QString *recordId,
                          QString *inspectionId, QString *error);
    bool finalizeWorkpiece(const QVariantMap &record, QString *error);
    bool storeLog(const QVariantMap &record, QString *error);
    QVariantList snapshotFieldValues(const QString &recordId) const;
    QVariantList snapshotAttachments(const QString &recordId) const;
    QVariantList snapshotRecordEvents(const QString &recordId) const;
    bool storeAttachments(const QVariantMap &record, const QString &recordId,
                          QString *archivedPrimaryPath, QString *error);
    bool createAutomaticMesDelivery(const QString &recordId, const QVariantMap &record,
                                    QString *error);
    bool createAutomaticOutputDeliveries(const QString &recordId,
                                         const QVariantMap &record,
                                         QString *error);
    bool applyTemplate(const QVariantMap &record, const QString &recordId,
                       QString *templateId, int *templateVersion,
                       QVariantMap *dynamicFields, QVariantMap *standardFields,
                       QString *templateChecksum, QString *error);
    bool storeDynamicFields(const QString &recordId, const QString &templateId,
                            int templateVersion, const QVariantMap &fields,
                            QString *error);
    bool dispatchCsvOutputs(QString *error);
    bool appendRecordEvent(const QString &recordId, const QString &eventType,
                           const QString &originalRecordId, const QString &actor,
                           const QVariantMap &payload,
                           const QString &eventId = {}, QString *error = nullptr);
    QVariantMap queryTemplateDataset(const QString &templateId, int version,
                                     bool *ok, QString *error) const;
    QVariantMap queryQualitySpecDataset(const QVariantMap &options,
                                        bool *ok, QString *error) const;
    QVariantMap queryQualityTrend(const QVariantMap &options,
                                  bool *ok, QString *error) const;
    QVariantMap queryQualityAlertDataset(const QVariantMap &options,
                                         bool *ok, QString *error) const;
    QVariantMap queryOutputDataset(const QVariantMap &options,
                                   bool *ok, QString *error) const;
    QVariantMap queryOutputTargets(bool *ok, QString *error) const;
    QVariantMap queryDeliveryEventDataset(const QVariantMap &options,
                                          bool *ok, QString *error) const;

    QVariantMap queryWorkpieceDataset(const QString &dataset,
                                      const QVariantMap &options,
                                      bool *ok, QString *error) const;
    QVariantMap queryInspectionDataset(const QVariantMap &options,
                                       bool *ok, QString *error) const;
    QVariantMap queryLogDataset(bool errorsOnly, const QVariantMap &options,
                                bool *ok, QString *error) const;
    QVariantMap queryMesDataset(const QVariantMap &options,
                                bool *ok, QString *error) const;
    QVariantMap queryAttachmentDataset(const QVariantMap &options,
                                       bool *ok, QString *error) const;
    QVariantMap queryStatistics(const QVariantMap &options,
                                bool *ok, QString *error) const;
    QVariantMap queryHistory(const QVariantMap &options,
                             bool *ok, QString *error) const;

    mutable QSqlDatabase m_database;
    QString m_connectionName;
    QString m_baseDirectory;
    QString m_databasePath;
    QString m_attachmentDirectory;
    QVariantMap m_options;
    QDateTime m_lastPrune;
    int m_schemaVersion{0};
    QString m_migrationBackupPath;
    bool m_databaseExisted{false};
};

#endif // PRODUCTIONJOURNAL_H
