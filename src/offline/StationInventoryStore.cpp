#include "StationInventoryStore.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMap>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QStringList>
#include <QSysInfo>
#include <QUuid>

#include <algorithm>

namespace {
QString defaultStorageDirectory()
{
    const QString overridePath =
            qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
    const QString base = overridePath.isEmpty()
            ? QDir::cleanPath(QCoreApplication::applicationDirPath()
                              + QStringLiteral("/../../.."))
            : QDir(overridePath).absolutePath();
    return base + QStringLiteral("/OperationsInventory");
}

QString nowIso()
{
    return QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
}

QString safeComponent(const QString &value, const QString &fallback)
{
    QString result = value.trimmed();
    result.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9._-]")),
                   QStringLiteral("_"));
    result.remove(QRegularExpression(QStringLiteral("^\\.+")));
    return result.isEmpty() ? fallback : result;
}

QString sha256(const QByteArray &bytes)
{
    return QString::fromLatin1(
        QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex());
}

QString textValue(const QVariantMap &record, const QStringList &keys,
                  const QString &fallback = {})
{
    for (const QString &key : keys) {
        const QString value = record.value(key).toString().trimmed();
        if (!value.isEmpty())
            return value;
    }
    return fallback;
}

bool jsonEqual(const QVariant &left, const QVariant &right)
{
    const QJsonArray leftArray{QJsonValue::fromVariant(left)};
    const QJsonArray rightArray{QJsonValue::fromVariant(right)};
    return QJsonDocument(leftArray).toJson(QJsonDocument::Compact)
            == QJsonDocument(rightArray).toJson(QJsonDocument::Compact);
}

QString normalizedHealthStatus(const QString &value)
{
    const QString status = value.trimmed().toLower();
    if (status == QLatin1String("ok") || status == QLatin1String("healthy")
            || status == QLatin1String("normal"))
        return QStringLiteral("ok");
    if (status == QLatin1String("warning") || status == QLatin1String("warn")
            || status == QLatin1String("degraded"))
        return QStringLiteral("warning");
    if (status == QLatin1String("error") || status == QLatin1String("fault")
            || status == QLatin1String("failed"))
        return QStringLiteral("error");
    return QStringLiteral("unknown");
}

QString normalizedDeploymentResult(const QString &value)
{
    const QString result = value.trimmed().toLower();
    if (result == QLatin1String("success") || result == QLatin1String("ok")
            || result == QLatin1String("succeeded"))
        return QStringLiteral("success");
    if (result == QLatin1String("failed") || result == QLatin1String("error"))
        return QStringLiteral("failed");
    if (result == QLatin1String("rolledback") || result == QLatin1String("rolled-back")
            || result == QLatin1String("rollback"))
        return QStringLiteral("rolledBack");
    return {};
}

bool readJsonObject(const QString &path, QVariantMap *object, QString *error)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        if (error)
            *error = QStringLiteral("无法读取文件 %1：%2").arg(path, file.errorString());
        return false;
    }
    constexpr qint64 maxBytes = 32LL * 1024 * 1024;
    if (file.size() > maxBytes) {
        if (error)
            *error = QStringLiteral("文件超过 32 MiB 上限：%1").arg(path);
        return false;
    }
    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        if (error) {
            *error = QStringLiteral("JSON 格式无效：%1")
                    .arg(parseError.errorString());
        }
        return false;
    }
    if (object)
        *object = document.object().toVariantMap();
    return true;
}

bool writeJsonObject(const QString &path, const QVariantMap &object, QString *error)
{
    if (!QDir().mkpath(QFileInfo(path).absolutePath())) {
        if (error)
            *error = QStringLiteral("无法创建目录：%1")
                    .arg(QFileInfo(path).absolutePath());
        return false;
    }
    QSaveFile file(path);
    const QByteArray payload =
            QJsonDocument(QJsonObject::fromVariantMap(object))
                .toJson(QJsonDocument::Indented);
    if (!file.open(QIODevice::WriteOnly) || file.write(payload) != payload.size()
            || !file.commit()) {
        if (error)
            *error = QStringLiteral("写入失败 %1：%2").arg(path, file.errorString());
        return false;
    }
    return true;
}

QVariantList sortedByTimeDescending(QVariantList rows, const QString &key)
{
    std::sort(rows.begin(), rows.end(), [&key](const QVariant &left,
                                                const QVariant &right) {
        const QVariantMap a = left.toMap();
        const QVariantMap b = right.toMap();
        const QString aTime = a.value(key).toString();
        const QString bTime = b.value(key).toString();
        if (aTime != bTime)
            return aTime > bTime;
        const qint64 aSequence =
                a.value(QStringLiteral("sequence")).toLongLong();
        const qint64 bSequence =
                b.value(QStringLiteral("sequence")).toLongLong();
        if (aSequence != bSequence)
            return aSequence > bSequence;
        return a.value(QStringLiteral("eventId")).toString()
                < b.value(QStringLiteral("eventId")).toString();
    });
    return rows;
}

QString deploymentIdentity(const QVariantMap &deployment)
{
    const QString recordId = deployment.value(QStringLiteral("recordId")).toString();
    if (!recordId.isEmpty())
        return recordId;
    return QStringList{
        deployment.value(QStringLiteral("stationId")).toString(),
        deployment.value(QStringLiteral("packageId")).toString(),
        deployment.value(QStringLiteral("recipeId")).toString(),
        deployment.value(QStringLiteral("recipeVersion")).toString(),
        deployment.value(QStringLiteral("deployedAt")).toString()
    }.join(QChar(0x1f));
}
}

StationInventoryStore::StationInventoryStore(QObject *parent)
    : QObject(parent)
    , m_storageDirectory(defaultStorageDirectory())
{
    loadAll();
}

QString StationInventoryStore::modeNote() const
{
    return QStringLiteral("本地/离线集中运维基础：工位与部署清单使用本地文件和离线 JSON 文件交换，不提供实时远程服务。");
}

void StationInventoryStore::refresh()
{
    loadAll();
}

bool StationInventoryStore::loadAll()
{
    QDir().mkpath(m_storageDirectory);
    const QString profilePath = m_storageDirectory + QStringLiteral("/station.json");
    const QString auditPath = m_storageDirectory + QStringLiteral("/audit.json");
    const QString deploymentsPath =
            m_storageDirectory + QStringLiteral("/deployments.json");
    const QString fleetPath = m_storageDirectory + QStringLiteral("/fleet.json");

    QString error;
    QVariantMap loadedProfile;
    const bool hadProfile = readJsonObject(profilePath, &loadedProfile, nullptr);
    const QString host = QSysInfo::machineHostName().trimmed();
    const QString defaultStationId = safeComponent(
        qEnvironmentVariable("MACHINEVISION_STATION_ID"),
        QStringLiteral("STN-") + safeComponent(host, QStringLiteral("LOCAL")));
    const QVariantMap fallbackProfile{
        {QStringLiteral("stationId"), defaultStationId},
        {QStringLiteral("stationName"),
         qEnvironmentVariable("MACHINEVISION_STATION_NAME").trimmed().isEmpty()
             ? (host.isEmpty() ? defaultStationId : host)
             : qEnvironmentVariable("MACHINEVISION_STATION_NAME").trimmed()},
        {QStringLiteral("machineName"), host.isEmpty() ? defaultStationId : host},
        {QStringLiteral("installedVersion"),
         QCoreApplication::applicationVersion().isEmpty()
             ? QStringLiteral("dev") : QCoreApplication::applicationVersion()},
        {QStringLiteral("configurationVersion"), QString()},
        {QStringLiteral("recipeId"), QString()},
        {QStringLiteral("recipeVersion"), QString()},
        {QStringLiteral("lastPublishedAt"), QString()},
        {QStringLiteral("healthStatus"), QStringLiteral("unknown")},
        {QStringLiteral("healthSummary"), QString()},
        {QStringLiteral("healthDetails"), QVariantMap{}},
        {QStringLiteral("lastReportedAt"), QString()},
        {QStringLiteral("updatedAt"), nowIso()},
        {QStringLiteral("source"), QStringLiteral("local")}
    };
    m_localProfile = hadProfile ? normalizedStationProfile(loadedProfile)
                                : normalizedStationProfile(fallbackProfile);

    m_localAudit.clear();
    QVariantMap auditObject;
    if (readJsonObject(auditPath, &auditObject, &error)) {
        m_localAudit = auditObject.value(QStringLiteral("events")).toList();
    } else if (QFileInfo::exists(auditPath)) {
        setLastError(error);
    }
    m_localDeployments.clear();
    QVariantMap deploymentObject;
    if (readJsonObject(deploymentsPath, &deploymentObject, &error)) {
        m_localDeployments =
                deploymentObject.value(QStringLiteral("records")).toList();
    } else if (QFileInfo::exists(deploymentsPath)) {
        setLastError(error);
    }

    m_importedProfiles.clear();
    m_importedAudits.clear();
    m_importedDeployments.clear();
    QVariantMap fleetObject;
    if (readJsonObject(fleetPath, &fleetObject, &error)) {
        for (const QVariant &raw : fleetObject.value(QStringLiteral("stations")).toList()) {
            const QVariantMap profile = raw.toMap();
            const QString stationId =
                    profile.value(QStringLiteral("stationId")).toString().trimmed();
            if (!stationId.isEmpty())
                m_importedProfiles.insert(stationId, profile);
        }
        m_importedAudits = fleetObject.value(QStringLiteral("audits")).toList();
        m_importedDeployments =
                fleetObject.value(QStringLiteral("deployments")).toList();
    } else if (QFileInfo::exists(fleetPath)) {
        setLastError(error);
    }

    if (!hadProfile) {
        persistProfile();
        appendLocalAudit(QStringLiteral("station-initialized"),
                         QStringLiteral("local"),
                         QStringLiteral("创建本地工位身份"), {});
    }
    rebuildSnapshots();
    return true;
}

QVariantMap StationInventoryStore::normalizedStationProfile(
        const QVariantMap &source) const
{
    const QString stationId = textValue(
        source, {QStringLiteral("stationId"), QStringLiteral("station_id")});
    const QString resolvedId = stationId.isEmpty()
            ? safeComponent(qEnvironmentVariable("MACHINEVISION_STATION_ID"),
                            QStringLiteral("STN-") + safeComponent(
                                QSysInfo::machineHostName(), QStringLiteral("LOCAL")))
            : stationId;
    return {
        {QStringLiteral("stationId"), resolvedId},
        {QStringLiteral("stationName"), textValue(
             source, {QStringLiteral("stationName"), QStringLiteral("station_name")},
             resolvedId)},
        {QStringLiteral("machineName"), textValue(
             source, {QStringLiteral("machineName"), QStringLiteral("machine_name")},
             QSysInfo::machineHostName())},
        {QStringLiteral("installedVersion"), textValue(
             source, {QStringLiteral("installedVersion"),
                      QStringLiteral("installed_version")})},
        {QStringLiteral("configurationVersion"), textValue(
             source, {QStringLiteral("configurationVersion"),
                      QStringLiteral("configuration_version")})},
        {QStringLiteral("recipeId"), textValue(
             source, {QStringLiteral("recipeId"), QStringLiteral("recipe_id")})},
        {QStringLiteral("recipeVersion"), textValue(
             source, {QStringLiteral("recipeVersion"),
                      QStringLiteral("recipe_version")})},
        {QStringLiteral("lastPublishedAt"), textValue(
             source, {QStringLiteral("lastPublishedAt"),
                      QStringLiteral("last_published_at")})},
        {QStringLiteral("healthStatus"), normalizedHealthStatus(
             source.value(QStringLiteral("healthStatus")).toString())},
        {QStringLiteral("healthSummary"), textValue(
             source, {QStringLiteral("healthSummary"),
                      QStringLiteral("health_summary")})},
        {QStringLiteral("healthDetails"),
         source.value(QStringLiteral("healthDetails")).toMap()},
        {QStringLiteral("lastReportedAt"), textValue(
             source, {QStringLiteral("lastReportedAt"),
                      QStringLiteral("last_reported_at")})},
        {QStringLiteral("updatedAt"), textValue(
             source, {QStringLiteral("updatedAt")}, nowIso())},
        {QStringLiteral("source"), textValue(
             source, {QStringLiteral("source")}, QStringLiteral("local"))},
        {QStringLiteral("importSource"), textValue(
             source, {QStringLiteral("importSource")})}
    };
}

QVariantMap StationInventoryStore::normalizedDeployment(
        const QVariantMap &source, const QString &actor) const
{
    QVariantMap deployment = source;
    QString recordId = textValue(
        source, {QStringLiteral("recordId"), QStringLiteral("record_id")});
    if (recordId.isEmpty())
        recordId = QUuid::createUuid().toString(QUuid::WithoutBraces);
    const QString stationId = textValue(
        source, {QStringLiteral("stationId"), QStringLiteral("station_id")},
        m_localProfile.value(QStringLiteral("stationId")).toString());
    const QString recipeVersion = textValue(
        source, {QStringLiteral("recipeVersion"), QStringLiteral("recipe_version"),
                 QStringLiteral("version")});
    deployment.insert(QStringLiteral("recordId"), recordId);
    deployment.insert(QStringLiteral("stationId"), stationId);
    deployment.insert(QStringLiteral("packageId"), textValue(
        source, {QStringLiteral("packageId"), QStringLiteral("package_id")}));
    deployment.insert(QStringLiteral("packagePath"), textValue(
        source, {QStringLiteral("packagePath"), QStringLiteral("package_path"),
                 QStringLiteral("path")}));
    deployment.insert(QStringLiteral("packageName"), textValue(
        source, {QStringLiteral("packageName"), QStringLiteral("package_name"),
                 QStringLiteral("name"),
                 QStringLiteral("fileName")}));
    deployment.insert(QStringLiteral("recipeId"), textValue(
        source, {QStringLiteral("recipeId"), QStringLiteral("recipe_id"),
                 QStringLiteral("sourceRecipeId")}));
    deployment.insert(QStringLiteral("recipeVersion"), recipeVersion);
    deployment.insert(QStringLiteral("checksum"), textValue(
        source, {QStringLiteral("checksum"), QStringLiteral("recipeChecksum")}));
    deployment.insert(QStringLiteral("deployedAt"), textValue(
        source, {QStringLiteral("deployedAt"), QStringLiteral("deployed_at"),
                 QStringLiteral("createdAt")}, nowIso()));
    deployment.insert(QStringLiteral("deployedBy"), textValue(
        source, {QStringLiteral("deployedBy"), QStringLiteral("deployed_by")},
        actor));
    deployment.insert(QStringLiteral("result"), normalizedDeploymentResult(
        source.value(QStringLiteral("result"),
                     QStringLiteral("success")).toString()));
    deployment.insert(QStringLiteral("notes"), textValue(
        source, {QStringLiteral("notes"), QStringLiteral("note")}));
    deployment.insert(QStringLiteral("configurationVersion"), textValue(
        source, {QStringLiteral("configurationVersion"),
                 QStringLiteral("configuration_version")}));
    deployment.insert(QStringLiteral("installedVersion"), textValue(
        source, {QStringLiteral("installedVersion"),
                 QStringLiteral("installed_version")}));
    deployment.insert(QStringLiteral("source"), textValue(
        source, {QStringLiteral("source")}, QStringLiteral("local")));
    return deployment;
}

void StationInventoryStore::rebuildSnapshots()
{
    QMap<QString, QVariantMap> stations;
    for (auto it = m_importedProfiles.constBegin();
         it != m_importedProfiles.constEnd(); ++it) {
        QVariantMap profile = it.value().toMap();
        profile.insert(QStringLiteral("source"), QStringLiteral("imported"));
        stations.insert(it.key(), profile);
    }
    stations.insert(
        m_localProfile.value(QStringLiteral("stationId")).toString(),
        normalizedStationProfile(m_localProfile));
    QVariantList fleet;
    for (auto it = stations.constBegin(); it != stations.constEnd(); ++it)
        fleet.append(it.value());
    m_fleetStations = fleet;

    const QString currentId = m_localProfile.value(QStringLiteral("stationId")).toString();
    m_auditEvents.clear();
    for (const QVariant &raw : std::as_const(m_localAudit)) {
        const QVariantMap event = raw.toMap();
        if (event.value(QStringLiteral("stationId")).toString() == currentId)
            m_auditEvents.append(event);
    }
    for (const QVariant &raw : std::as_const(m_importedAudits)) {
        const QVariantMap event = raw.toMap();
        if (event.value(QStringLiteral("stationId")).toString() == currentId)
            m_auditEvents.append(event);
    }
    m_auditEvents = sortedByTimeDescending(m_auditEvents, QStringLiteral("timestamp"));

    m_deploymentRecords.clear();
    for (const QVariant &raw : std::as_const(m_localDeployments)) {
        const QVariantMap record = raw.toMap();
        if (record.value(QStringLiteral("stationId")).toString() == currentId)
            m_deploymentRecords.append(record);
    }
    for (const QVariant &raw : std::as_const(m_importedDeployments)) {
        const QVariantMap record = raw.toMap();
        if (record.value(QStringLiteral("stationId")).toString() == currentId)
            m_deploymentRecords.append(record);
    }
    m_deploymentRecords =
            sortedByTimeDescending(m_deploymentRecords, QStringLiteral("deployedAt"));
    emit inventoryChanged();
}

void StationInventoryStore::persistProfile()
{
    m_localProfile.insert(QStringLiteral("schemaVersion"), 1);
    m_localProfile.insert(QStringLiteral("profileType"),
                          QStringLiteral("MachineVisionStationProfile"));
    QString error;
    if (!writeJsonObject(m_storageDirectory + QStringLiteral("/station.json"),
                         m_localProfile, &error)) {
        setLastError(error);
    }
}

void StationInventoryStore::persistAudit()
{
    QString error;
    if (!writeJsonObject(
                m_storageDirectory + QStringLiteral("/audit.json"),
                {{QStringLiteral("schemaVersion"), 1},
                 {QStringLiteral("events"), m_localAudit}},
                &error)) {
        setLastError(error);
    }
}

void StationInventoryStore::persistDeployments()
{
    QString error;
    if (!writeJsonObject(
                m_storageDirectory + QStringLiteral("/deployments.json"),
                {{QStringLiteral("schemaVersion"), 1},
                 {QStringLiteral("records"), m_localDeployments}},
                &error)) {
        setLastError(error);
    }
}

void StationInventoryStore::persistFleet()
{
    QVariantList profiles;
    for (auto it = m_importedProfiles.constBegin();
         it != m_importedProfiles.constEnd(); ++it) {
        profiles.append(it.value());
    }
    QString error;
    if (!writeJsonObject(
                m_storageDirectory + QStringLiteral("/fleet.json"),
                {{QStringLiteral("schemaVersion"), 1},
                 {QStringLiteral("stations"), profiles},
                 {QStringLiteral("audits"), m_importedAudits},
                 {QStringLiteral("deployments"), m_importedDeployments}},
                &error)) {
        setLastError(error);
    }
}

void StationInventoryStore::appendLocalAudit(const QString &action,
                                             const QString &actor,
                                             const QString &note,
                                             const QVariantList &changes,
                                             const QString &stationId)
{
    m_localAudit.append(QVariantMap{
        {QStringLiteral("eventId"),
         QUuid::createUuid().toString(QUuid::WithoutBraces)},
        {QStringLiteral("sequence"), m_localAudit.size() + 1},
        {QStringLiteral("timestamp"), nowIso()},
        {QStringLiteral("stationId"),
         stationId.isEmpty()
             ? m_localProfile.value(QStringLiteral("stationId")).toString()
             : stationId},
        {QStringLiteral("action"), action},
        {QStringLiteral("actor"), actor.trimmed()},
        {QStringLiteral("note"), note.trimmed()},
        {QStringLiteral("changes"), changes},
        {QStringLiteral("exchangeMode"), exchangeMode()}
    });
    persistAudit();
}

QVariantMap StationInventoryStore::applyLocalProfilePatch(
        const QVariantMap &patch, const QString &action,
        const QString &actor, const QString &note)
{
    QVariantMap next = m_localProfile;
    static const QStringList fields{
        QStringLiteral("stationId"), QStringLiteral("stationName"),
        QStringLiteral("machineName"), QStringLiteral("installedVersion"),
        QStringLiteral("configurationVersion"), QStringLiteral("recipeId"),
        QStringLiteral("recipeVersion"), QStringLiteral("lastPublishedAt"),
        QStringLiteral("healthStatus"), QStringLiteral("healthSummary"),
        QStringLiteral("healthDetails"), QStringLiteral("lastReportedAt")
    };
    QVariantList changes;
    for (const QString &field : fields) {
        if (!patch.contains(field))
            continue;
        QVariant nextValue = patch.value(field);
        if (field == QLatin1String("healthStatus"))
            nextValue = normalizedHealthStatus(nextValue.toString());
        if (field == QLatin1String("healthDetails"))
            nextValue = nextValue.toMap();
        const QVariant previousValue = m_localProfile.value(field);
        if (!jsonEqual(previousValue, nextValue)) {
            changes.append(QVariantMap{
                {QStringLiteral("field"), field},
                {QStringLiteral("from"), previousValue},
                {QStringLiteral("to"), nextValue}
            });
        }
        next.insert(field, nextValue);
    }
    const QString stationId = next.value(QStringLiteral("stationId")).toString().trimmed();
    if (stationId.isEmpty()) {
        return failure(QStringLiteral("工位 ID 不能为空"));
    }
    if (changes.isEmpty()) {
        clearError();
        return success({
            {QStringLiteral("changed"), false},
            {QStringLiteral("profile"), m_localProfile}
        });
    }
    next.insert(QStringLiteral("updatedAt"), nowIso());
    next.insert(QStringLiteral("source"), QStringLiteral("local"));
    m_localProfile = normalizedStationProfile(next);
    persistProfile();
    appendLocalAudit(action, actor, note, changes);
    rebuildSnapshots();
    clearError();
    return success({
        {QStringLiteral("changed"), true},
        {QStringLiteral("profile"), m_localProfile},
        {QStringLiteral("changes"), changes}
    });
}

QVariantMap StationInventoryStore::updateStationProfile(
        const QVariantMap &profile, const QString &actor, const QString &note)
{
    return applyLocalProfilePatch(profile, QStringLiteral("profile-updated"),
                                  actor.isEmpty() ? QStringLiteral("local") : actor,
                                  note);
}

QVariantMap StationInventoryStore::recordHealth(
        const QString &status, const QString &summary,
        const QVariantMap &details, const QString &actor, const QString &note)
{
    const QString normalized = normalizedHealthStatus(status);
    if (normalized == QLatin1String("unknown")
            && status.trimmed().toLower() != QLatin1String("unknown")) {
        return failure(QStringLiteral("不支持的健康状态：%1").arg(status));
    }
    return applyLocalProfilePatch({
        {QStringLiteral("healthStatus"), normalized},
        {QStringLiteral("healthSummary"), summary},
        {QStringLiteral("healthDetails"), details},
        {QStringLiteral("lastReportedAt"), nowIso()}
    }, QStringLiteral("health-updated"),
    actor.isEmpty() ? QStringLiteral("local") : actor, note);
}

QVariantMap StationInventoryStore::recordDeployment(
        const QVariantMap &deployment, const QString &actor, const QString &note)
{
    const QString resolvedActor =
            actor.isEmpty() ? QStringLiteral("local") : actor.trimmed();
    QVariantMap normalized = normalizedDeployment(deployment, resolvedActor);
    const QString stationId =
            normalized.value(QStringLiteral("stationId")).toString();
    if (stationId.isEmpty())
        return failure(QStringLiteral("部署记录必须包含工位 ID"));
    if (normalized.value(QStringLiteral("result")).toString().isEmpty()) {
        return failure(QStringLiteral("部署结果必须是 success、failed 或 rolledBack"));
    }
    if (normalized.value(QStringLiteral("packageId")).toString().isEmpty()
            && normalized.value(QStringLiteral("packagePath")).toString().isEmpty()
            && normalized.value(QStringLiteral("recipeId")).toString().isEmpty()) {
        return failure(QStringLiteral("部署记录至少需要部署包 ID、路径或配方 ID"));
    }

    const QString currentId =
            m_localProfile.value(QStringLiteral("stationId")).toString();
    if (stationId == currentId) {
        normalized.insert(QStringLiteral("sequence"),
                          m_localDeployments.size() + 1);
        m_localDeployments.append(normalized);
        persistDeployments();
    } else if (m_importedProfiles.contains(stationId)) {
        m_importedDeployments.append(normalized);
        persistFleet();
    } else {
        return failure(QStringLiteral("未知工位：%1").arg(stationId));
    }
    appendLocalAudit(QStringLiteral("deployment-recorded"),
                     normalized.value(QStringLiteral("deployedBy")).toString(),
                     note, QVariantList{QVariantMap{
                         {QStringLiteral("field"), QStringLiteral("deployment")},
                         {QStringLiteral("from"), QVariant()},
                         {QStringLiteral("to"), QVariantMap{
                             {QStringLiteral("recordId"),
                              normalized.value(QStringLiteral("recordId"))},
                             {QStringLiteral("stationId"), stationId},
                             {QStringLiteral("packageId"),
                              normalized.value(QStringLiteral("packageId"))},
                             {QStringLiteral("recipeId"),
                              normalized.value(QStringLiteral("recipeId"))},
                             {QStringLiteral("recipeVersion"),
                              normalized.value(QStringLiteral("recipeVersion"))},
                             {QStringLiteral("result"),
                              normalized.value(QStringLiteral("result"))}
                         }}
                     }}, stationId);
    rebuildSnapshots();
    clearError();
    return success({
        {QStringLiteral("recordId"),
         normalized.value(QStringLiteral("recordId"))},
        {QStringLiteral("record"), normalized},
        {QStringLiteral("profile"), m_localProfile}
    });
}

QVariantMap StationInventoryStore::recordDeploymentPackage(
        const QVariantMap &packageInfo, const QString &actor, const QString &note)
{
    QVariantMap deployment = packageInfo;
    const QString recipeVersion = textValue(
        packageInfo, {QStringLiteral("recipeVersion"),
                      QStringLiteral("recipe_version"),
                      QStringLiteral("version")});
    deployment.insert(QStringLiteral("recipeVersion"), recipeVersion);
    if (!deployment.contains(QStringLiteral("result")))
        deployment.insert(QStringLiteral("result"), QStringLiteral("success"));
    QVariantMap recorded = recordDeployment(deployment, actor, note);
    if (!recorded.value(QStringLiteral("ok")).toBool())
        return recorded;
    const QString stationId =
            recorded.value(QStringLiteral("record")).toMap()
                .value(QStringLiteral("stationId")).toString();
    if (stationId
            == m_localProfile.value(QStringLiteral("stationId")).toString()) {
        const QVariantMap record = recorded.value(QStringLiteral("record")).toMap();
        QVariantMap patch;
        if (!record.value(QStringLiteral("recipeId")).toString().isEmpty())
            patch.insert(QStringLiteral("recipeId"),
                         record.value(QStringLiteral("recipeId")));
        if (!record.value(QStringLiteral("recipeVersion")).toString().isEmpty())
            patch.insert(QStringLiteral("recipeVersion"),
                         record.value(QStringLiteral("recipeVersion")));
        const QString deployedAt = record.value(QStringLiteral("deployedAt")).toString();
        if (!deployedAt.isEmpty())
            patch.insert(QStringLiteral("lastPublishedAt"), deployedAt);
        if (!record.value(QStringLiteral("configurationVersion")).toString().isEmpty())
            patch.insert(QStringLiteral("configurationVersion"),
                         record.value(QStringLiteral("configurationVersion")));
        if (!record.value(QStringLiteral("installedVersion")).toString().isEmpty())
            patch.insert(QStringLiteral("installedVersion"),
                         record.value(QStringLiteral("installedVersion")));
        if (!patch.isEmpty()) {
            QVariantMap updated =
                    applyLocalProfilePatch(patch, QStringLiteral("deployment-applied"),
                                           actor.isEmpty()
                                               ? record.value(QStringLiteral("deployedBy"))
                                                     .toString()
                                               : actor,
                                           note);
            recorded.insert(QStringLiteral("profile"),
                            updated.value(QStringLiteral("profile")));
        }
    }
    return recorded;
}

QVariantList StationInventoryStore::stationAudit(const QString &stationId) const
{
    const QString currentId =
            m_localProfile.value(QStringLiteral("stationId")).toString();
    const QString target = stationId.trimmed().isEmpty() ? currentId
                                                         : stationId.trimmed();
    QVariantList events;
    QSet<QString> seen;
    auto add = [&events, &seen, &target](const QVariantList &source) {
        for (const QVariant &raw : source) {
            const QVariantMap event = raw.toMap();
            if (target != QLatin1String("*")
                    && event.value(QStringLiteral("stationId")).toString() != target)
                continue;
            const QString eventId = event.value(QStringLiteral("eventId")).toString();
            if (!eventId.isEmpty() && seen.contains(eventId))
                continue;
            if (!eventId.isEmpty())
                seen.insert(eventId);
            events.append(event);
        }
    };
    add(m_localAudit);
    add(m_importedAudits);
    return sortedByTimeDescending(events, QStringLiteral("timestamp"));
}

QVariantList StationInventoryStore::stationDeployments(
        const QString &stationId) const
{
    const QString currentId =
            m_localProfile.value(QStringLiteral("stationId")).toString();
    const QString target = stationId.trimmed().isEmpty() ? currentId
                                                         : stationId.trimmed();
    QVariantList records;
    QSet<QString> seen;
    auto add = [&records, &seen, &target](const QVariantList &source) {
        for (const QVariant &raw : source) {
            const QVariantMap record = raw.toMap();
            if (target != QLatin1String("*")
                    && record.value(QStringLiteral("stationId")).toString() != target)
                continue;
            const QString key = deploymentIdentity(record);
            if (!key.isEmpty() && seen.contains(key))
                continue;
            if (!key.isEmpty())
                seen.insert(key);
            records.append(record);
        }
    };
    add(m_localDeployments);
    add(m_importedDeployments);
    return sortedByTimeDescending(records, QStringLiteral("deployedAt"));
}

QVariantList StationInventoryStore::auditsForStationIds(
        const QStringList &stationIds) const
{
    QVariantList events;
    QSet<QString> seen;
    for (const QString &stationId : stationIds) {
        for (const QVariant &raw : stationAudit(stationId)) {
            const QVariantMap event = raw.toMap();
            const QString eventId = event.value(QStringLiteral("eventId")).toString();
            if (!eventId.isEmpty() && seen.contains(eventId))
                continue;
            if (!eventId.isEmpty())
                seen.insert(eventId);
            events.append(event);
        }
    }
    return sortedByTimeDescending(events, QStringLiteral("timestamp"));
}

QVariantList StationInventoryStore::deploymentsForStationIds(
        const QStringList &stationIds) const
{
    QVariantList records;
    QSet<QString> seen;
    for (const QString &stationId : stationIds) {
        for (const QVariant &raw : stationDeployments(stationId)) {
            const QVariantMap record = raw.toMap();
            const QString key = deploymentIdentity(record);
            if (!key.isEmpty() && seen.contains(key))
                continue;
            if (!key.isEmpty())
                seen.insert(key);
            records.append(record);
        }
    }
    return sortedByTimeDescending(records, QStringLiteral("deployedAt"));
}

QString StationInventoryStore::manifestChecksum(
        const QVariantList &stations, const QVariantList &audits,
        const QVariantList &deployments) const
{
    const QJsonObject object{
        {QStringLiteral("stations"), QJsonArray::fromVariantList(stations)},
        {QStringLiteral("audits"), QJsonArray::fromVariantList(audits)},
        {QStringLiteral("deployments"), QJsonArray::fromVariantList(deployments)}
    };
    return sha256(QJsonDocument(object).toJson(QJsonDocument::Compact));
}

QVariantMap StationInventoryStore::manifestFor(const QString &stationId) const
{
    const QString currentId =
            m_localProfile.value(QStringLiteral("stationId")).toString();
    const QString target = stationId.trimmed().isEmpty() ? currentId
                                                         : stationId.trimmed();
    QVariantList stations;
    for (const QVariant &raw : m_fleetStations) {
        const QVariantMap profile = raw.toMap();
        if (target == QLatin1String("*")
                || profile.value(QStringLiteral("stationId")).toString() == target)
            stations.append(profile);
    }
    QStringList ids;
    for (const QVariant &raw : stations)
        ids.append(raw.toMap().value(QStringLiteral("stationId")).toString());
    const QVariantList audits = auditsForStationIds(ids);
    const QVariantList deployments = deploymentsForStationIds(ids);
    return {
        {QStringLiteral("manifestType"),
         QStringLiteral("MachineVisionStationInventoryManifest")},
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("exchangeMode"), exchangeMode()},
        {QStringLiteral("liveRemoteService"), false},
        {QStringLiteral("note"), modeNote()},
        {QStringLiteral("exportedAt"), nowIso()},
        {QStringLiteral("stations"), stations},
        {QStringLiteral("audits"), audits},
        {QStringLiteral("deployments"), deployments},
        {QStringLiteral("checksum"),
         manifestChecksum(stations, audits, deployments)}
    };
}

QVariantMap StationInventoryStore::exportManifest(const QString &path,
                                                  bool includeFleet)
{
    if (path.trimmed().isEmpty())
        return failure(QStringLiteral("运维清单导出路径为空"));
    QVariantMap manifest = manifestFor(includeFleet ? QStringLiteral("*")
                                                    : m_localProfile
                                                          .value(QStringLiteral("stationId"))
                                                          .toString());
    QString error;
    if (!writeJsonObject(path, manifest, &error))
        return failure(error);
    appendLocalAudit(QStringLiteral("manifest-exported"),
                     m_localProfile.value(QStringLiteral("stationId")).toString(),
                     includeFleet ? QStringLiteral("导出多工位运维清单")
                                  : QStringLiteral("导出当前工位运维清单"),
                     QVariantList{QVariantMap{
                         {QStringLiteral("field"), QStringLiteral("manifestPath")},
                         {QStringLiteral("from"), QVariant()},
                         {QStringLiteral("to"), path}
                     }});
    rebuildSnapshots();
    clearError();
    return success({
        {QStringLiteral("path"), path},
        {QStringLiteral("stationCount"),
         manifest.value(QStringLiteral("stations")).toList().size()},
        {QStringLiteral("auditCount"),
         manifest.value(QStringLiteral("audits")).toList().size()},
        {QStringLiteral("deploymentCount"),
         manifest.value(QStringLiteral("deployments")).toList().size()},
        {QStringLiteral("checksum"), manifest.value(QStringLiteral("checksum"))},
        {QStringLiteral("exchangeMode"), exchangeMode()},
        {QStringLiteral("liveRemoteService"), false}
    });
}

QVariantMap StationInventoryStore::importManifest(const QString &path)
{
    QVariantMap manifest;
    QString error;
    if (!readJsonObject(path, &manifest, &error))
        return failure(error);
    return importManifestData(manifest, path);
}

QVariantMap StationInventoryStore::importManifestData(
        const QVariantMap &manifest, const QString &sourceLabel)
{
    if (manifest.value(QStringLiteral("manifestType")).toString()
            != QLatin1String("MachineVisionStationInventoryManifest")) {
        return failure(QStringLiteral("文件不是 MachineVision 工位运维清单"));
    }
    if (manifest.value(QStringLiteral("schemaVersion")).toInt() != 1)
        return failure(QStringLiteral("运维清单版本不受支持"));
    if (manifest.value(QStringLiteral("liveRemoteService"), false).toBool())
        return failure(QStringLiteral("不支持实时远程服务清单，仅接受本地/离线文件"));

    const QVariantList stations =
            manifest.value(QStringLiteral("stations")).toList();
    if (stations.isEmpty())
        return failure(QStringLiteral("运维清单中缺少工位信息"));
    const QVariantList audits = manifest.value(QStringLiteral("audits")).toList();
    const QVariantList deployments =
            manifest.value(QStringLiteral("deployments")).toList();
    const QString suppliedChecksum =
            manifest.value(QStringLiteral("checksum")).toString().trimmed();
    if (!suppliedChecksum.isEmpty()) {
        const QString actual = manifestChecksum(stations, audits, deployments);
        if (actual != suppliedChecksum) {
            return failure(QStringLiteral("运维清单完整性校验失败"));
        }
    }

    QVariantMap stagedProfiles = m_importedProfiles;
    int stationsImported = 0;
    int stationsUpdated = 0;
    for (const QVariant &raw : stations) {
        QVariantMap profile = normalizedStationProfile(raw.toMap());
        const QString stationId =
                profile.value(QStringLiteral("stationId")).toString();
        if (stationId.isEmpty()) {
            return failure(QStringLiteral("运维清单中存在空工位 ID"));
        }
        profile.insert(QStringLiteral("source"), QStringLiteral("imported"));
        profile.insert(QStringLiteral("importSource"), sourceLabel);
        const bool exists = stagedProfiles.contains(stationId);
        const QString incomingUpdated =
                profile.value(QStringLiteral("updatedAt")).toString();
        const QString existingUpdated = stagedProfiles
                .value(stationId).toMap()
                .value(QStringLiteral("updatedAt")).toString();
        if (!exists || incomingUpdated >= existingUpdated) {
            stagedProfiles.insert(stationId, profile);
            if (exists)
                ++stationsUpdated;
            else
                ++stationsImported;
        }
    }

    QVariantList stagedAudits = m_importedAudits;
    QSet<QString> auditIds;
    for (const QVariant &raw : stagedAudits)
        auditIds.insert(raw.toMap().value(QStringLiteral("eventId")).toString());
    int auditsImported = 0;
    for (const QVariant &raw : audits) {
        QVariantMap event = raw.toMap();
        if (event.value(QStringLiteral("stationId")).toString().trimmed().isEmpty())
            return failure(QStringLiteral("变更审计缺少工位 ID"));
        QString eventId = event.value(QStringLiteral("eventId")).toString();
        if (eventId.isEmpty()) {
            eventId = QUuid::createUuid().toString(QUuid::WithoutBraces);
            event.insert(QStringLiteral("eventId"), eventId);
        }
        if (auditIds.contains(eventId))
            continue;
        auditIds.insert(eventId);
        stagedAudits.append(event);
        ++auditsImported;
    }

    QVariantList stagedDeployments = m_importedDeployments;
    QSet<QString> deploymentIds;
    for (const QVariant &raw : stagedDeployments)
        deploymentIds.insert(deploymentIdentity(raw.toMap()));
    int deploymentsImported = 0;
    for (const QVariant &raw : deployments) {
        QVariantMap record = raw.toMap();
        if (record.value(QStringLiteral("stationId")).toString().trimmed().isEmpty())
            return failure(QStringLiteral("部署记录缺少工位 ID"));
        if (!record.contains(QStringLiteral("result"))
                || normalizedDeploymentResult(
                    record.value(QStringLiteral("result")).toString()).isEmpty())
            return failure(QStringLiteral("部署记录结果无效"));
        record.insert(QStringLiteral("source"), QStringLiteral("imported"));
        const QString identity = deploymentIdentity(record);
        if (identity.isEmpty() || deploymentIds.contains(identity))
            continue;
        deploymentIds.insert(identity);
        stagedDeployments.append(record);
        ++deploymentsImported;
    }

    m_importedProfiles = stagedProfiles;
    m_importedAudits = stagedAudits;
    m_importedDeployments = stagedDeployments;
    persistFleet();
    appendLocalAudit(QStringLiteral("manifest-imported"),
                     QStringLiteral("local"),
                     sourceLabel.isEmpty()
                         ? QStringLiteral("导入离线运维清单")
                         : QStringLiteral("导入离线运维清单：") + sourceLabel,
                     QVariantList{QVariantMap{
                         {QStringLiteral("field"), QStringLiteral("stations")},
                         {QStringLiteral("from"), QVariant()},
                         {QStringLiteral("to"), stationsImported + stationsUpdated}
                     }});
    rebuildSnapshots();
    clearError();
    return success({
        {QStringLiteral("stationsImported"), stationsImported},
        {QStringLiteral("stationsUpdated"), stationsUpdated},
        {QStringLiteral("auditsImported"), auditsImported},
        {QStringLiteral("deploymentsImported"), deploymentsImported},
        {QStringLiteral("totalStations"), m_fleetStations.size()},
        {QStringLiteral("exchangeMode"), exchangeMode()},
        {QStringLiteral("liveRemoteService"), false}
    });
}

QVariantMap StationInventoryStore::failure(const QString &message)
{
    setLastError(message);
    emit lastErrorChanged();
    return {
        {QStringLiteral("ok"), false},
        {QStringLiteral("error"), message}
    };
}

QVariantMap StationInventoryStore::success(const QVariantMap &payload)
{
    QVariantMap result = payload;
    result.insert(QStringLiteral("ok"), true);
    result.insert(QStringLiteral("error"), QString());
    return result;
}

void StationInventoryStore::clearError()
{
    if (m_lastError.isEmpty())
        return;
    m_lastError.clear();
    emit lastErrorChanged();
}

void StationInventoryStore::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}
