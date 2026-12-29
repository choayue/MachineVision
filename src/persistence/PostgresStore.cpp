#include "PostgresStore.h"

#include "PostgresWorker.h"
#include "auth/AuthManager.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHostInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QUuid>

namespace {
QString baseDirectory()
{
    const QString overridePath = qEnvironmentVariable("MACHINEVISION_BASE_DIR");
    if (!overridePath.trimmed().isEmpty())
        return QDir(overridePath).absolutePath();
    return QDir::cleanPath(QCoreApplication::applicationDirPath()
                           + QStringLiteral("/../../.."));
}

QString environmentString(const char *name)
{
    return qEnvironmentVariable(name).trimmed();
}

bool environmentSwitch(const char *name, bool fallback)
{
    const QString value = environmentString(name).toLower();
    if (value.isEmpty())
        return fallback;
    return value == QStringLiteral("1") || value == QStringLiteral("true")
            || value == QStringLiteral("yes") || value == QStringLiteral("on");
}

QVariantMap defaultConfiguration()
{
    return {
        {QStringLiteral("enabled"), false},
        {QStringLiteral("host"), QStringLiteral("127.0.0.1")},
        {QStringLiteral("port"), 5432},
        {QStringLiteral("database"), QStringLiteral("machinevision")},
        {QStringLiteral("user"), QStringLiteral("machinevision")},
        {QStringLiteral("password"), QString()},
        {QStringLiteral("sslMode"), QStringLiteral("prefer")},
        {QStringLiteral("connectTimeout"), 5},
        {QStringLiteral("machineName"), QHostInfo::localHostName()},
        {QStringLiteral("stationName"), QStringLiteral("默认工位")},
        {QStringLiteral("attachmentPolicy"), QStringLiteral("ngOnly")},
        {QStringLiteral("retentionDays"), 90},
        {QStringLiteral("maxPending"), 20000},
        {QStringLiteral("offlinePolicy"), QStringLiteral("warn")},
        {QStringLiteral("shiftStartHour"), 8},
        {QStringLiteral("shiftHours"), 12},
        {QStringLiteral("attachmentWarnFreeMb"), 1024}
    };
}
}

PostgresStore::PostgresStore(QObject *parent)
    : QObject(parent)
{
    qRegisterMetaType<QVariantMap>("QVariantMap");
    m_worker = new PostgresWorker;
    m_worker->moveToThread(&m_workerThread);

    connect(&m_workerThread, &QThread::finished,
            m_worker, &QObject::deleteLater);
    connect(this, &PostgresStore::connectRequested,
            m_worker, &PostgresWorker::connectDatabase, Qt::QueuedConnection);
    connect(this, &PostgresStore::disconnectRequested,
            m_worker, &PostgresWorker::disconnectDatabase, Qt::QueuedConnection);
    connect(this, &PostgresStore::runWriteRequested,
            m_worker, &PostgresWorker::writeRun, Qt::QueuedConnection);
    connect(this, &PostgresStore::inspectionWriteRequested,
            m_worker, &PostgresWorker::writeInspection, Qt::QueuedConnection);
    connect(this, &PostgresStore::logWriteRequested,
            m_worker, &PostgresWorker::writeLog, Qt::QueuedConnection);
    connect(this, &PostgresStore::dataQueryRequested,
            m_worker, &PostgresWorker::queryData, Qt::QueuedConnection);
    connect(this, &PostgresStore::journalOpenRequested,
            m_worker, &PostgresWorker::openJournal, Qt::QueuedConnection);
    connect(this, &PostgresStore::journalConfigureRequested,
            m_worker, &PostgresWorker::configureJournal, Qt::QueuedConnection);
    connect(this, &PostgresStore::templateRegisterRequested,
            m_worker, &PostgresWorker::registerTemplate, Qt::QueuedConnection);
    connect(this, &PostgresStore::qualitySpecRegisterRequested,
            m_worker, &PostgresWorker::registerQualitySpec, Qt::QueuedConnection);
    connect(this, &PostgresStore::qualitySpecNextVersionRequested,
            m_worker, &PostgresWorker::resolveNextQualitySpecVersion,
            Qt::QueuedConnection);
    connect(this, &PostgresStore::outputTargetConfigureRequested,
            m_worker, &PostgresWorker::configureOutput, Qt::QueuedConnection);
    connect(this, &PostgresStore::workpieceIdentityRequested,
            m_worker, &PostgresWorker::setWorkpieceIdentity, Qt::QueuedConnection);
    connect(this, &PostgresStore::reworkRequested,
            m_worker, &PostgresWorker::createRework, Qt::QueuedConnection);
    connect(this, &PostgresStore::mesDeliveryQueueRequested,
            m_worker, &PostgresWorker::queueMesDelivery, Qt::QueuedConnection);
    connect(this, &PostgresStore::mesDeliveryAttemptRequested,
            m_worker, &PostgresWorker::recordMesDeliveryAttempt, Qt::QueuedConnection);
    connect(this, &PostgresStore::mesDeliveryRequeueRequested,
            m_worker, &PostgresWorker::requeueMesDelivery, Qt::QueuedConnection);
    connect(this, &PostgresStore::outputDeliveryAttemptRequested,
            m_worker, &PostgresWorker::recordOutputDeliveryAttempt, Qt::QueuedConnection);
    connect(this, &PostgresStore::outputDeliveryRequeueRequested,
            m_worker, &PostgresWorker::requeueOutputDelivery, Qt::QueuedConnection);
    connect(this, &PostgresStore::failedOutputDeliveriesRequeueRequested,
            m_worker, &PostgresWorker::requeueFailedOutputDeliveries,
            Qt::QueuedConnection);
    connect(this, &PostgresStore::retryFailedRecordsRequested,
            m_worker, &PostgresWorker::retryFailedJobs, Qt::QueuedConnection);
    connect(this, &PostgresStore::pruneAttachmentsRequested,
            m_worker, &PostgresWorker::pruneAttachments, Qt::QueuedConnection);
    connect(m_worker, &PostgresWorker::queryFinished,
            this, &PostgresStore::handleQueryFinished);
    connect(m_worker, &PostgresWorker::qualitySpecRegistered,
            this, &PostgresStore::qualitySpecRegistered);
    connect(m_worker, &PostgresWorker::qualitySpecNextVersionResolved,
            this, &PostgresStore::qualitySpecNextVersionResolved);
    connect(m_worker, &PostgresWorker::recordTemplateRegistered,
            this, &PostgresStore::recordTemplateRegistered);
    connect(m_worker, &PostgresWorker::outputTargetConfigured,
            this, &PostgresStore::outputTargetConfigured);

    connect(m_worker, &PostgresWorker::connectionStateChanged,
            this, [this](bool connected, bool connecting,
                         const QString &status, const QString &error) {
        m_connected = connected;
        m_connecting = connecting;
        setStatus(status);
        if (!error.isEmpty() || (!connected && !connecting))
            setLastError(error);
        else if (connected)
            setLastError(QString());
        emit connectionStateChanged();
    });
    connect(m_worker, &PostgresWorker::pendingChanged,
            this, &PostgresStore::setPendingCount);
    connect(m_worker, &PostgresWorker::jobStored,
            this, [this](int) {
        ++m_storedCount;
        emit storedCountChanged();
    });
    connect(m_worker, &PostgresWorker::jobFailed,
            this, [this](int, const QString &error) {
        setLastError(error);
    });
    connect(m_worker, &PostgresWorker::journalStateChanged,
            this, [this](int localSaved, int pending, int failed, int synced,
                         bool limitReached, const QString &path) {
        m_localSavedCount = localSaved;
        m_failedCount = failed;
        m_syncedCount = synced;
        m_queueLimitReached = limitReached;
        m_journalHealthy = !path.trimmed().isEmpty();
        setPendingCount(pending + failed);
        if (m_storedCount != synced) {
            m_storedCount = synced;
            emit storedCountChanged();
        }
        if (limitReached) {
            setLastError(QStringLiteral("本地待同步记录已达到警戒上限"));
        }
        emit journalCountsChanged();
        emit journalStateChanged();
    });
    connect(m_worker, &PostgresWorker::journalMetadataChanged,
            this, [this](const QVariantMap &metadata) {
        m_journalMetadata = metadata;
        emit journalMetadataChanged();
    });
    connect(m_worker, &PostgresWorker::journalError,
            this, [this](const QString &error) {
        setLastError(error);
    });

    m_workerThread.start();
    loadConfiguration();
    QMetaObject::invokeMethod(
        m_worker, "openJournal", Qt::BlockingQueuedConnection,
        Q_ARG(QString, baseDirectory()), Q_ARG(QVariantMap, journalOptions()));
}

quint64 PostgresStore::queryData(const QString &dataset, const QVariantMap &options)
{
    if (!m_worker)
        return 0;
    QVariantMap safeOptions = options;
    // 角色与基础能力由主线程可信地注入，覆盖 QML 传入的同名参数，
    // 逐字段的 sensitiveRoles 策略在查询线程按模板与行所属版本裁定。
    AuthManager *auth = AuthManager::instance();
    const bool authenticated = auth && auth->authenticated();
    safeOptions.insert(QStringLiteral("viewerRole"),
                       authenticated ? auth->currentRoleId()
                                     : QStringLiteral("guest"));
    safeOptions.insert(
        QStringLiteral("baseSensitiveAllowed"),
        authenticated && auth->can(QStringLiteral("production.sensitive.read")));
    const quint64 requestId = ++m_querySequence;
    emit dataQueryRequested(requestId, dataset, safeOptions);
    return requestId;
}

void PostgresStore::handleQueryFinished(quint64 requestId, bool ok,
                                        const QVariantMap &result,
                                        const QString &error)
{
    QVariantMap publicResult = result;
    const QVariantMap access =
            publicResult.value(QStringLiteral("sensitiveAccess")).toMap();
    publicResult.remove(QStringLiteral("sensitiveAccess"));
    if (ok && access.value(QStringLiteral("requested")).toBool()) {
        AuthManager *auth = AuthManager::instance();
        if (auth) {
            const QStringList fields =
                    access.value(QStringLiteral("fields")).toStringList();
            const QString dataset =
                    publicResult.value(QStringLiteral("dataset")).toString();
            const QString role = access.value(QStringLiteral("role")).toString();
            if (!fields.isEmpty()) {
                auth->auditAccess(
                    QStringLiteral("production.sensitive.read"),
                    QStringLiteral("production.sensitive.read"),
                    QStringLiteral("dataset=%1 fields=%2 role=%3")
                        .arg(dataset, fields.join(QLatin1Char(',')), role));
            } else if (access.value(QStringLiteral("baseAllowed")).toBool()) {
                auth->auditAccess(
                    QStringLiteral("production.sensitive.read"),
                    QStringLiteral("production.sensitive.read"),
                    QStringLiteral("dataset=%1 fields=none role=%2")
                        .arg(dataset, role));
            } else {
                // 既无基础能力也未命中任何字段授权：保持既有拒绝审计与错误提示。
                auth->checkPermission(QStringLiteral("production.sensitive.read"),
                                      QStringLiteral("查看生产记录敏感字段"));
            }
        }
    }
    emit dataQueryFinished(requestId, ok, publicResult, error);
}

PostgresStore::~PostgresStore()
{
    if (m_workerThread.isRunning()) {
        QMetaObject::invokeMethod(m_worker, "shutdown", Qt::BlockingQueuedConnection);
        m_workerThread.quit();
        if (!m_workerThread.wait(5000))
            m_workerThread.wait();   // 兜底 join，避免线程仍在运行时析构致命中断
    }
}

bool PostgresStore::enabled() const
{
    return m_configuration.value(QStringLiteral("enabled")).toBool();
}

QString PostgresStore::configurationPath() const
{
    return baseDirectory() + QStringLiteral("/Database/database.json");
}

QString PostgresStore::journalPath() const
{
    return baseDirectory() + QStringLiteral("/Production/production.sqlite3");
}

QVariantMap PostgresStore::storagePolicy() const
{
    return {
        {QStringLiteral("attachmentPolicy"),
         m_configuration.value(QStringLiteral("attachmentPolicy"),
                               QStringLiteral("ngOnly"))},
        {QStringLiteral("retentionDays"),
         m_configuration.value(QStringLiteral("retentionDays"), 90)},
        {QStringLiteral("maxPending"),
         m_configuration.value(QStringLiteral("maxPending"), 20000)},
        {QStringLiteral("offlinePolicy"),
         m_configuration.value(QStringLiteral("offlinePolicy"), QStringLiteral("warn"))},
        {QStringLiteral("shiftStartHour"),
         m_configuration.value(QStringLiteral("shiftStartHour"), 8)},
        {QStringLiteral("shiftHours"),
         m_configuration.value(QStringLiteral("shiftHours"), 12)},
        {QStringLiteral("attachmentWarnFreeMb"),
         m_configuration.value(QStringLiteral("attachmentWarnFreeMb"), 1024)}
    };
}

int PostgresStore::journalSchemaVersion() const
{
    return m_journalMetadata.value(QStringLiteral("schemaVersion")).toInt();
}

QString PostgresStore::migrationBackupPath() const
{
    return m_journalMetadata.value(QStringLiteral("migrationBackupPath")).toString();
}

int PostgresStore::attachmentCount() const
{
    return m_journalMetadata.value(QStringLiteral("attachmentCount")).toInt();
}

qint64 PostgresStore::attachmentBytes() const
{
    return m_journalMetadata.value(QStringLiteral("attachmentBytes")).toLongLong();
}

int PostgresStore::attachmentMissingCount() const
{
    return m_journalMetadata.value(QStringLiteral("attachmentMissingCount")).toInt();
}

qint64 PostgresStore::diskAvailableBytes() const
{
    return m_journalMetadata.value(QStringLiteral("diskAvailableBytes"), -1).toLongLong();
}

bool PostgresStore::storageWarning() const
{
    return m_journalMetadata.value(QStringLiteral("storageWarning")).toBool();
}

QVariantMap PostgresStore::journalOptions() const
{
    return storagePolicy();
}

QString PostgresStore::machineName() const
{
    return m_configuration.value(QStringLiteral("machineName")).toString();
}

QString PostgresStore::stationName() const
{
    return m_configuration.value(QStringLiteral("stationName")).toString();
}

QVariantMap PostgresStore::configuration() const
{
    return m_configuration;
}

bool PostgresStore::applyConfiguration(const QVariantMap &configuration)
{
    if (!AuthManager::permit(QStringLiteral("database.configure"),
                             QStringLiteral("修改生产数据库配置"))) {
        setLastError(QStringLiteral("当前用户无权修改数据库配置"));
        return false;
    }
    if (m_usingEnvironment) {
        setLastError(QStringLiteral("当前由环境变量配置 PostgreSQL，不能从界面覆盖"));
        return false;
    }
    const QVariantMap normalized = normalizedConfiguration(configuration);
    if (!saveConfiguration(normalized))
        return false;

    m_configuration = normalized;
    emit configurationChanged();
    emit journalConfigureRequested(journalOptions());
    setLastError(QString());
    if (enabled())
        connectDatabase();
    else
        disconnectDatabase();
    return true;
}

void PostgresStore::connectDatabase()
{
    if (!enabled()) {
        setStatus(QStringLiteral("生产数据写入未启用"));
        return;
    }
    m_connecting = true;
    setStatus(QStringLiteral("正在连接 PostgreSQL"));
    emit connectionStateChanged();
    emit connectRequested(m_configuration);
}

void PostgresStore::disconnectDatabase()
{
    m_connecting = false;
    emit disconnectRequested();
}

QString PostgresStore::newRunId() const
{
    return QUuid::createUuid().toString(QUuid::WithoutBraces);
}

QString PostgresStore::currentTimestamp() const
{
    return QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
}

bool PostgresStore::beginProductionRun(const QVariantMap &record)
{
    QVariantMap enriched = enrichedRecord(record);
    enriched.insert(QStringLiteral("mode"), QStringLiteral("begin"));
    emit runWriteRequested(enriched);
    return enabled();
}

bool PostgresStore::recordInspection(const QVariantMap &record)
{
    emit inspectionWriteRequested(enrichedRecord(record));
    return enabled();
}

bool PostgresStore::finishProductionRun(const QVariantMap &record)
{
    QVariantMap enriched = enrichedRecord(record);
    enriched.insert(QStringLiteral("mode"), QStringLiteral("finish"));
    emit runWriteRequested(enriched);
    return enabled();
}

bool PostgresStore::recordLog(const QString &timestamp, const QString &level,
                              const QString &source, const QString &message)
{
    return enqueueLog({
        {QStringLiteral("timestamp"), timestamp.isEmpty() ? currentTimestamp() : timestamp},
        {QStringLiteral("level"), level.isEmpty() ? QStringLiteral("info") : level},
        {QStringLiteral("source"), source},
        {QStringLiteral("message"), message},
        {QStringLiteral("context"), QVariantMap{}}
    });
}

bool PostgresStore::recordError(const QString &source, const QString &message,
                                const QVariantMap &context)
{
    return enqueueLog({
        {QStringLiteral("timestamp"), currentTimestamp()},
        {QStringLiteral("level"), QStringLiteral("error")},
        {QStringLiteral("source"), source},
        {QStringLiteral("message"), message},
        {QStringLiteral("context"), context}
    });
}

bool PostgresStore::registerRecordTemplate(const QString &templateId, int version,
                                            const QString &name,
                                            const QVariantMap &schema)
{
    emit templateRegisterRequested(templateId, version, name, schema);
    return m_journalHealthy;
}

bool PostgresStore::registerQualitySpec(const QVariantMap &spec)
{
    emit qualitySpecRegisterRequested(spec);
    return m_journalHealthy;
}

int PostgresStore::nextQualitySpecVersion(const QString &specId) const
{
    if (!m_worker || !m_workerThread.isRunning())
        return 0;
    int version = 0;
    const bool invoked = QMetaObject::invokeMethod(
        m_worker, "nextQualitySpecVersion", Qt::BlockingQueuedConnection,
        Q_RETURN_ARG(int, version), Q_ARG(QString, specId.trimmed()));
    return invoked ? version : 0;
}

quint64 PostgresStore::requestNextQualitySpecVersion(const QString &specId)
{
    if (!m_worker || !m_workerThread.isRunning())
        return 0;
    const quint64 requestId = ++m_qualitySpecVersionSequence;
    emit qualitySpecNextVersionRequested(requestId, specId.trimmed());
    return requestId;
}

bool PostgresStore::configureOutputTarget(const QString &outputId, const QString &name,
                                          const QString &adapter,
                                          const QVariantMap &configuration,
                                          bool enabled)
{
    emit outputTargetConfigureRequested(outputId, name, adapter, configuration, enabled);
    return m_journalHealthy;
}

void PostgresStore::setWorkpieceIdentity(const QString &recordId,
                                         const QString &serialNumber,
                                         const QString &batchNumber)
{
    emit workpieceIdentityRequested(recordId, serialNumber, batchNumber);
}

QString PostgresStore::createRework(const QString &originalRecordId,
                                    const QVariantMap &overrides)
{
    const QString recordId = newRunId();
    emit reworkRequested(recordId, originalRecordId, overrides);
    return recordId;
}

bool PostgresStore::queueMesDelivery(const QString &recordId, const QString &target,
                                     const QVariantMap &payload)
{
    const QString deliveryId = newRunId();
    emit mesDeliveryQueueRequested(deliveryId, recordId, target, payload);
    return m_journalHealthy;
}

bool PostgresStore::recordMesDeliveryAttempt(const QString &deliveryId, bool succeeded,
                                             const QVariantMap &receipt,
                                             const QString &errorText,
                                             int retryDelaySeconds)
{
    emit mesDeliveryAttemptRequested(deliveryId, succeeded, receipt,
                                     errorText, retryDelaySeconds);
    return m_journalHealthy;
}

bool PostgresStore::requeueMesDelivery(const QString &deliveryId)
{
    emit mesDeliveryRequeueRequested(deliveryId);
    return m_journalHealthy;
}

bool PostgresStore::recordOutputDeliveryAttempt(const QString &deliveryId,
                                                bool succeeded,
                                                const QVariantMap &receipt,
                                                const QString &errorText,
                                                int retryDelaySeconds)
{
    emit outputDeliveryAttemptRequested(deliveryId, succeeded, receipt,
                                        errorText, retryDelaySeconds);
    return m_journalHealthy;
}

bool PostgresStore::requeueOutputDelivery(const QString &deliveryId)
{
    emit outputDeliveryRequeueRequested(deliveryId);
    return m_journalHealthy;
}

bool PostgresStore::requeueFailedOutputDeliveries()
{
    emit failedOutputDeliveriesRequeueRequested();
    return m_journalHealthy;
}

void PostgresStore::retryFailedRecords()
{
    emit retryFailedRecordsRequested();
}

void PostgresStore::pruneAttachmentArchive()
{
    emit pruneAttachmentsRequested();
}

void PostgresStore::loadConfiguration()
{
    QVariantMap configuration = defaultConfiguration();
    QFile file(configurationPath());
    if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
        if (document.isObject())
            configuration = normalizedConfiguration(document.object().toVariantMap());
    }

    const QStringList environmentNames{
        QStringLiteral("MACHINEVISION_DB_HOST"),
        QStringLiteral("MACHINEVISION_DB_PORT"),
        QStringLiteral("MACHINEVISION_DB_NAME"),
        QStringLiteral("MACHINEVISION_DB_USER"),
        QStringLiteral("MACHINEVISION_DB_PASSWORD"),
        QStringLiteral("MACHINEVISION_DB_SSLMODE"),
        QStringLiteral("MACHINEVISION_DB_ENABLED"),
        QStringLiteral("MACHINEVISION_MACHINE_NAME"),
        QStringLiteral("MACHINEVISION_STATION_NAME")
    };
    for (const QString &name : environmentNames) {
        if (!qEnvironmentVariableIsSet(name.toUtf8().constData()))
            continue;
        m_usingEnvironment = true;
        configuration.insert(QStringLiteral("enabled"), true);
    }

    auto overrideValue = [&configuration](const char *envName, const QString &key) {
        const QString value = environmentString(envName);
        if (!value.isEmpty())
            configuration.insert(key, value);
    };
    overrideValue("MACHINEVISION_DB_HOST", QStringLiteral("host"));
    overrideValue("MACHINEVISION_DB_NAME", QStringLiteral("database"));
    overrideValue("MACHINEVISION_DB_USER", QStringLiteral("user"));
    overrideValue("MACHINEVISION_DB_PASSWORD", QStringLiteral("password"));
    overrideValue("MACHINEVISION_DB_SSLMODE", QStringLiteral("sslMode"));
    overrideValue("MACHINEVISION_MACHINE_NAME", QStringLiteral("machineName"));
    overrideValue("MACHINEVISION_STATION_NAME", QStringLiteral("stationName"));

    const QString port = environmentString("MACHINEVISION_DB_PORT");
    if (!port.isEmpty())
        configuration.insert(QStringLiteral("port"), port.toInt());
    if (m_usingEnvironment) {
        configuration.insert(QStringLiteral("enabled"),
                             environmentSwitch("MACHINEVISION_DB_ENABLED", true));
    }
    m_configuration = normalizedConfiguration(configuration);
    setStatus(enabled() ? QStringLiteral("等待连接 PostgreSQL")
                        : QStringLiteral("生产数据写入未启用"));
    emit configurationChanged();
}

QVariantMap PostgresStore::normalizedConfiguration(const QVariantMap &configuration) const
{
    QVariantMap result = defaultConfiguration();
    for (auto it = configuration.constBegin(); it != configuration.constEnd(); ++it)
        result.insert(it.key(), it.value());
    result.insert(QStringLiteral("enabled"), result.value(QStringLiteral("enabled")).toBool());
    result.insert(QStringLiteral("port"),
                  qBound(1, result.value(QStringLiteral("port"), 5432).toInt(), 65535));
    result.insert(QStringLiteral("connectTimeout"),
                  qBound(1, result.value(QStringLiteral("connectTimeout"), 5).toInt(), 60));
    if (result.value(QStringLiteral("host")).toString().trimmed().isEmpty())
        result.insert(QStringLiteral("host"), QStringLiteral("127.0.0.1"));
    if (result.value(QStringLiteral("database")).toString().trimmed().isEmpty())
        result.insert(QStringLiteral("database"), QStringLiteral("machinevision"));
    if (result.value(QStringLiteral("user")).toString().trimmed().isEmpty())
        result.insert(QStringLiteral("user"), QStringLiteral("machinevision"));
    if (result.value(QStringLiteral("sslMode")).toString().trimmed().isEmpty())
        result.insert(QStringLiteral("sslMode"), QStringLiteral("prefer"));
    const QString attachmentPolicy =
            result.value(QStringLiteral("attachmentPolicy")).toString().trimmed();
    result.insert(QStringLiteral("attachmentPolicy"),
                  QStringList{QStringLiteral("all"), QStringLiteral("ngOnly"),
                              QStringLiteral("off")}.contains(attachmentPolicy)
                  ? attachmentPolicy : QStringLiteral("ngOnly"));
    const QString offlinePolicy =
            result.value(QStringLiteral("offlinePolicy")).toString().trimmed();
    result.insert(QStringLiteral("offlinePolicy"),
                  offlinePolicy == QLatin1String("block")
                  ? offlinePolicy : QStringLiteral("warn"));
    result.insert(QStringLiteral("retentionDays"),
                  qBound(0, result.value(QStringLiteral("retentionDays"), 90).toInt(), 3650));
    result.insert(QStringLiteral("maxPending"),
                  qBound(100, result.value(QStringLiteral("maxPending"), 20000).toInt(),
                         1000000));
    result.insert(QStringLiteral("shiftStartHour"),
                  qBound(0, result.value(QStringLiteral("shiftStartHour"), 8).toInt(), 23));
    result.insert(QStringLiteral("shiftHours"),
                  qBound(1, result.value(QStringLiteral("shiftHours"), 12).toInt(), 24));
    result.insert(QStringLiteral("attachmentWarnFreeMb"),
                  qBound(0, result.value(
                      QStringLiteral("attachmentWarnFreeMb"), 1024).toInt(),
                      1048576));
    return result;
}

bool PostgresStore::saveConfiguration(const QVariantMap &configuration)
{
    const QFileInfo info(configurationPath());
    if (!QDir().mkpath(info.absolutePath())) {
        setLastError(QStringLiteral("无法创建数据库配置目录：%1").arg(info.absolutePath()));
        return false;
    }

    QSaveFile file(info.absoluteFilePath());
    if (!file.open(QIODevice::WriteOnly | QIODevice::Text)) {
        setLastError(QStringLiteral("无法写入数据库配置：%1").arg(file.errorString()));
        return false;
    }
    file.write(QJsonDocument(QJsonObject::fromVariantMap(configuration))
                   .toJson(QJsonDocument::Indented));
    if (!file.commit()) {
        setLastError(QStringLiteral("保存数据库配置失败：%1").arg(file.errorString()));
        return false;
    }
    QFile::setPermissions(info.absoluteFilePath(), QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    return true;
}

QVariantMap PostgresStore::enrichedRecord(QVariantMap record) const
{
    if (record.value(QStringLiteral("runId")).toString().isEmpty())
        record.insert(QStringLiteral("runId"), newRunId());
    if (record.value(QStringLiteral("machineName")).toString().isEmpty())
        record.insert(QStringLiteral("machineName"), machineName());
    if (record.value(QStringLiteral("stationName")).toString().isEmpty())
        record.insert(QStringLiteral("stationName"), stationName());
    if (record.value(QStringLiteral("startedAt")).toString().isEmpty())
        record.insert(QStringLiteral("startedAt"), currentTimestamp());
    if (record.value(QStringLiteral("measuredAt")).toString().isEmpty())
        record.insert(QStringLiteral("measuredAt"), currentTimestamp());
    return record;
}

bool PostgresStore::enqueueLog(QVariantMap record)
{
    record.insert(QStringLiteral("runId"), record.value(QStringLiteral("runId")));
    emit logWriteRequested(record);
    return enabled();
}

void PostgresStore::setStatus(const QString &status)
{
    if (m_statusText == status)
        return;
    m_statusText = status;
    emit statusChanged();
}

void PostgresStore::setLastError(const QString &error)
{
    if (m_lastError == error)
        return;
    m_lastError = error;
    emit lastErrorChanged();
}

void PostgresStore::setPendingCount(int count)
{
    if (m_pendingCount == count)
        return;
    m_pendingCount = count;
    emit pendingCountChanged();
}
