#include "PostgresWorker.h"

#include "ProductionJournal.h"

#include "../auth/AuthManager.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDate>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QJsonDocument>
#include <QJsonArray>
#include <QJsonParseError>
#include <QJsonObject>
#include <QDateTime>
#include <QMap>
#include <QSqlRecord>
#include <QSet>
#include <QSqlError>
#include <QSqlQuery>
#include <QSaveFile>
#include <QRegularExpression>
#include <QStorageInfo>
#include <QTime>
#include <QTimer>
#include <QUrl>
#include <QUuid>

#include <algorithm>
#include <cmath>
#include <limits>

namespace {
constexpr int kMaxQueuedJobs = 20000;
constexpr int kMaximumAttempts = 3;
constexpr int kRetryIntervalMs = 5000;
constexpr int kDefaultMaxPendingJobs = 20000;

QString jsonText(const QVariant &value)
{
    if (value.metaType().id() == QMetaType::QVariantMap)
        return QString::fromUtf8(QJsonDocument(
            QJsonObject::fromVariantMap(value.toMap())).toJson(QJsonDocument::Compact));
    if (value.metaType().id() == QMetaType::QVariantList)
        return QString::fromUtf8(QJsonDocument(
            QJsonArray::fromVariantList(value.toList())).toJson(QJsonDocument::Compact));
    const QString text = value.toString().trimmed();
    return text.isEmpty() ? QStringLiteral("{}") : text;
}

QString timestampOrNow(const QVariantMap &record, const QString &key)
{
    return record.value(key).toString().trimmed();
}

QVariant decodedJsonValue(const QVariant &value)
{
    if (value.metaType().id() == QMetaType::QVariantMap
            || value.metaType().id() == QMetaType::QVariantList)
        return value;
    QByteArray text;
    if (value.metaType().id() == QMetaType::QString)
        text = value.toString().toUtf8();
    else if (value.metaType().id() == QMetaType::QByteArray)
        text = value.toByteArray();
    if (text.trimmed().isEmpty())
        return value;

    QJsonParseError error;
    const QJsonDocument document = QJsonDocument::fromJson(text, &error);
    if (error.error != QJsonParseError::NoError || document.isNull())
        return value;
    return document.toVariant();
}

QHash<QString, QSet<QString>> templateSensitiveRolePolicies(
        QSqlDatabase &database, const QString &templateId, int templateVersion)
{
    QHash<QString, QSet<QString>> policies;
    QSqlQuery query(database);
    query.prepare(QStringLiteral(
        "SELECT schema_json FROM record_templates WHERE template_id = ? AND version = ?"));
    query.addBindValue(templateId.trimmed());
    query.addBindValue(templateVersion);
    if (!query.exec() || !query.next())
        return policies;
    const QVariantMap schema = decodedJsonValue(query.value(0)).toMap();
    const QVariantList fields = schema.value(QStringLiteral("fields")).toList();
    for (const QVariant &rawField : fields) {
        const QVariantMap field = rawField.toMap();
        if (!field.value(QStringLiteral("sensitive")).toBool())
            continue;
        const QString fieldName =
                field.value(QStringLiteral("name")).toString().trimmed();
        if (fieldName.isEmpty())
            continue;
        QSet<QString> roles;
        const QVariantList rawRoles =
                field.value(QStringLiteral("sensitiveRoles")).toList();
        for (const QVariant &rawRole : rawRoles) {
            const QString role = rawRole.toString().trimmed().toLower();
            if (!role.isEmpty())
                roles.insert(role);
        }
        if (!roles.isEmpty())
            policies.insert(fieldName, roles);
    }
    return policies;
}

bool sensitiveFieldAllowed(const QString &field,
                           const QHash<QString, QSet<QString>> &policies,
                           bool includeSensitive, bool baseAllowed,
                           const QString &viewerRole)
{
    if (!includeSensitive)
        return false;
    const auto policy = policies.constFind(field);
    if (policy != policies.constEnd() && !policy->isEmpty())
        return policy->contains(viewerRole);
    return baseAllowed;
}

void maskSensitiveFieldMap(QVariantMap &values,
                           const QSet<QString> &sensitiveFields,
                           const QHash<QString, QSet<QString>> &policies,
                           bool includeSensitive, bool baseAllowed,
                           const QString &viewerRole, QSet<QString> *revealed)
{
    for (auto it = values.begin(); it != values.end(); ++it) {
        if (!sensitiveFields.contains(it.key()) && !policies.contains(it.key()))
            continue;
        if (sensitiveFieldAllowed(it.key(), policies, includeSensitive,
                                  baseAllowed, viewerRole)) {
            if (revealed)
                revealed->insert(it.key());
        } else {
            it.value() = QStringLiteral("***");
        }
    }
}

void maskSensitiveFieldValueRow(QVariantMap &row,
                                const QSet<QString> &sensitiveFields,
                                const QHash<QString, QSet<QString>> &policies,
                                bool includeSensitive, bool baseAllowed,
                                const QString &viewerRole, QSet<QString> *revealed)
{
    QString fieldName = row.value(QStringLiteral("field_name")).toString().trimmed();
    if (fieldName.isEmpty())
        fieldName = row.value(QStringLiteral("name")).toString().trimmed();
    if (fieldName.isEmpty()
            || (!sensitiveFields.contains(fieldName)
                && !policies.contains(fieldName))) {
        return;
    }
    if (sensitiveFieldAllowed(fieldName, policies, includeSensitive,
                              baseAllowed, viewerRole)) {
        if (revealed)
            revealed->insert(fieldName);
        return;
    }
    for (const QString &key : {QStringLiteral("text_value"),
                               QStringLiteral("number_value"),
                               QStringLiteral("bool_value"),
                               QStringLiteral("value")}) {
        if (row.contains(key) && !row.value(key).isNull())
            row.insert(key, QStringLiteral("***"));
    }
}

void maskSensitivePayloadTree(QVariantMap &payload, bool fieldMapContext,
                              const QSet<QString> &sensitiveFields,
                              const QHash<QString, QSet<QString>> &policies,
                              bool includeSensitive, bool baseAllowed,
                              const QString &viewerRole, QSet<QString> *revealed)
{
    auto keyStartsFieldContainer = [](const QString &key) {
        return key.compare(QStringLiteral("fields"), Qt::CaseInsensitive) == 0
                || key.compare(QStringLiteral("dynamicFields"), Qt::CaseInsensitive) == 0
                || key.compare(QStringLiteral("templateFields"), Qt::CaseInsensitive) == 0
                || key.compare(QStringLiteral("_allFields"), Qt::CaseInsensitive) == 0
                || key.compare(QStringLiteral("event"), Qt::CaseInsensitive) == 0
                || key.compare(QStringLiteral("overrides"), Qt::CaseInsensitive) == 0;
    };
    auto keyIsFieldValueRows = [](const QString &key) {
        return key.compare(QStringLiteral("_fieldValues"), Qt::CaseInsensitive) == 0
                || key.compare(QStringLiteral("fieldValues"), Qt::CaseInsensitive) == 0;
    };
    for (auto it = payload.begin(); it != payload.end(); ++it) {
        const bool nestedContext = fieldMapContext || keyStartsFieldContainer(it.key());
        const bool fieldValueRows = keyIsFieldValueRows(it.key());
        if (it.value().metaType().id() == QMetaType::QVariantMap) {
            QVariantMap child = it.value().toMap();
            if (nestedContext)
                maskSensitiveFieldMap(child, sensitiveFields, policies, includeSensitive,
                                      baseAllowed, viewerRole, revealed);
            maskSensitivePayloadTree(child, nestedContext, sensitiveFields, policies,
                                     includeSensitive, baseAllowed, viewerRole, revealed);
            it.value() = child;
        } else if (it.value().metaType().id() == QMetaType::QVariantList) {
            QVariantList list = it.value().toList();
            for (QVariant &entry : list) {
                if (entry.metaType().id() != QMetaType::QVariantMap)
                    continue;
                QVariantMap child = entry.toMap();
                if (fieldValueRows)
                    maskSensitiveFieldValueRow(child, sensitiveFields, policies,
                                               includeSensitive, baseAllowed,
                                               viewerRole, revealed);
                if (nestedContext)
                    maskSensitiveFieldMap(child, sensitiveFields, policies,
                                          includeSensitive, baseAllowed, viewerRole,
                                          revealed);
                maskSensitivePayloadTree(child, nestedContext, sensitiveFields,
                                         policies, includeSensitive, baseAllowed,
                                         viewerRole, revealed);
                entry = child;
            }
            it.value() = list;
        }
    }
}

struct QuerySchema {
    QString table;
    QString timestampColumn;
    QStringList fields;
};

bool querySchemaFor(const QString &dataset, QuerySchema *schema)
{
    if (!schema)
        return false;
    if (dataset == QLatin1String("inspections")) {
        *schema = {QStringLiteral("mv_inspections"), QStringLiteral("measured_at"),
                   {QStringLiteral("id"), QStringLiteral("run_id"),
                    QStringLiteral("machine_name"), QStringLiteral("station_name"),
                    QStringLiteral("recipe_name"), QStringLiteral("product_code"),
                    QStringLiteral("point_id"), QStringLiteral("point_index"),
                    QStringLiteral("x_mm"), QStringLiteral("y_mm"),
                    QStringLiteral("z_mm"), QStringLiteral("verdict"),
                    QStringLiteral("ok"), QStringLiteral("error_message"),
                    QStringLiteral("image_path"), QStringLiteral("measured_at"),
                    QStringLiteral("payload")}};
        return true;
    }
    if (dataset == QLatin1String("runs")) {
        *schema = {QStringLiteral("mv_production_runs"), QStringLiteral("started_at"),
                   {QStringLiteral("run_id"), QStringLiteral("machine_name"),
                    QStringLiteral("station_name"), QStringLiteral("recipe_name"),
                    QStringLiteral("product_code"), QStringLiteral("started_at"),
                    QStringLiteral("finished_at"), QStringLiteral("total_points"),
                    QStringLiteral("ok_points"), QStringLiteral("ng_points"),
                    QStringLiteral("success"), QStringLiteral("aborted")}};
        return true;
    }
    if (dataset == QLatin1String("logs")) {
        *schema = {QStringLiteral("mv_logs"), QStringLiteral("occurred_at"),
                   {QStringLiteral("id"), QStringLiteral("occurred_at"),
                    QStringLiteral("log_level"), QStringLiteral("source"),
                    QStringLiteral("message")}};
        return true;
    }
    if (dataset == QLatin1String("errors")) {
        *schema = {QStringLiteral("mv_errors"), QStringLiteral("occurred_at"),
                   {QStringLiteral("id"), QStringLiteral("occurred_at"),
                    QStringLiteral("source"), QStringLiteral("error_code"),
                    QStringLiteral("message"), QStringLiteral("run_id")}};
        return true;
    }
    return false;
}

QString nowIso()
{
    return QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
}

QString trimmedText(const QVariantMap &record, const QString &key,
                    const QString &fallback = QStringLiteral(""))
{
    const QString value = record.value(key).toString().trimmed();
    const QString resolved = value.isEmpty() ? fallback : value;
    return resolved.isNull() ? QStringLiteral("") : resolved;
}

QString textFrom(const QVariantMap &record, const QString &key,
                 const QString &fallback = QStringLiteral(""))
{
    return trimmedText(record, key, fallback);
}

QString nonNullText(const QString &value)
{
    return value.isNull() ? QStringLiteral("") : value;
}

void bindText(QSqlQuery &query, const QString &placeholder, const QString &value)
{
    query.bindValue(placeholder, nonNullText(value));
}

void addText(QSqlQuery &query, const QString &value)
{
    query.addBindValue(nonNullText(value));
}

QString normalizedVerdict(const QVariantMap &record)
{
    const QString verdict = textFrom(record, QStringLiteral("verdict")).toUpper();
    if (verdict == QLatin1String("OK") || verdict == QLatin1String("NG"))
        return verdict;
    return record.value(QStringLiteral("ok")).toBool() ? QStringLiteral("OK")
                                                       : QStringLiteral("NG");
}

bool recordIsBad(const QVariantMap &record)
{
    return record.contains(QStringLiteral("ok"))
            ? !record.value(QStringLiteral("ok")).toBool()
            : normalizedVerdict(record) == QLatin1String("NG");
}

bool sqlOk(QSqlQuery &query, QString *error)
{
    if (query.lastError().isValid()) {
        if (error)
            *error = query.lastError().text().trimmed();
        return false;
    }
    return true;
}

bool execSql(QSqlDatabase &database, const QString &statement, QString *error = nullptr)
{
    QSqlQuery query(database);
    if (query.exec(statement))
        return true;
    if (error)
        *error = query.lastError().text().trimmed();
    return false;
}

QString resolvedLocalPath(const QVariant &value)
{
    const QString text = value.toString().trimmed();
    if (text.isEmpty())
        return {};
    const QUrl url(text);
    if (url.isLocalFile())
        return QFileInfo(url.toLocalFile()).absoluteFilePath();
    return QFileInfo(text).absoluteFilePath();
}

QString fileDigest(const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    QCryptographicHash hash(QCryptographicHash::Sha256);
    if (!hash.addData(&file))
        return {};
    return QString::fromLatin1(hash.result().toHex());
}

QString safeExtension(const QString &path)
{
    const QString suffix = QFileInfo(path).suffix().toLower();
    if (suffix.isEmpty() || suffix.size() > 10)
        return QStringLiteral("bin");
    for (const QChar character : suffix) {
        if (!character.isLetterOrNumber())
            return QStringLiteral("bin");
    }
    return suffix;
}

bool isUuid(const QString &value)
{
    return !QUuid::fromString(value).isNull();
}

QVariant sqliteValue(const QVariant &value)
{
    if (value.metaType().id() == QMetaType::Bool)
        return value.toBool() ? 1 : 0;
    if (value.metaType().id() == QMetaType::QVariantMap
            || value.metaType().id() == QMetaType::QVariantList)
        return jsonText(value);
    return value;
}

void appendTextConstraint(QString &where, QVariantList &binds, const QString &column,
                          const QVariantMap &options, const QString &option)
{
    const QString value = options.value(option).toString().trimmed();
    if (value.isEmpty())
        return;
    where += QStringLiteral(" AND %1 = ?").arg(column);
    binds.append(value);
}

QString standardColumnForField(const QString &fieldName)
{
    static const QHash<QString, QString> columns{
        {QStringLiteral("jobId"), QStringLiteral("job_id")},
        {QStringLiteral("itemId"), QStringLiteral("item_id")},
        {QStringLiteral("cameraId"), QStringLiteral("camera_id")},
        {QStringLiteral("source"), QStringLiteral("source")},
        {QStringLiteral("serialNumber"), QStringLiteral("serial_number")},
        {QStringLiteral("serial_number"), QStringLiteral("serial_number")},
        {QStringLiteral("batchNumber"), QStringLiteral("batch_number")},
        {QStringLiteral("batch_number"), QStringLiteral("batch_number")},
        {QStringLiteral("machineName"), QStringLiteral("machine_name")},
        {QStringLiteral("stationName"), QStringLiteral("station_name")},
        {QStringLiteral("recipeName"), QStringLiteral("recipe_name")},
        {QStringLiteral("recipeVersion"), QStringLiteral("recipe_version")},
        {QStringLiteral("productCode"), QStringLiteral("product_code")},
        {QStringLiteral("operatorId"), QStringLiteral("operator_id")},
        {QStringLiteral("operatorName"), QStringLiteral("operator_name")},
        {QStringLiteral("imageOrigin"), QStringLiteral("image_origin")}
    };
    return columns.value(fieldName);
}

void appendTimeConstraints(QString &where, QVariantList &binds, const QString &column,
                           const QVariantMap &options)
{
    const QString from = options.value(QStringLiteral("from")).toString().trimmed();
    const QString to = options.value(QStringLiteral("to")).toString().trimmed();
    if (!from.isEmpty()) {
        where += QStringLiteral(" AND julianday(%1) >= julianday(?)").arg(column);
        const QDateTime parsed = QDateTime::fromString(from, Qt::ISODateWithMs);
        binds.append(parsed.isValid()
                     ? parsed.toUTC().toString(Qt::ISODateWithMs) : from);
    }
    if (!to.isEmpty()) {
        where += QStringLiteral(" AND julianday(%1) <= julianday(?)").arg(column);
        const QDateTime parsed = QDateTime::fromString(to, Qt::ISODateWithMs);
        binds.append(parsed.isValid()
                     ? parsed.toUTC().toString(Qt::ISODateWithMs) : to);
    }
}

QString safeSortField(const QVariantMap &options, const QStringList &allowed,
                      const QString &fallback)
{
    const QString requested = options.value(QStringLiteral("sortField")).toString();
    return allowed.contains(requested) ? requested : fallback;
}

int positiveBounded(const QVariantMap &options, const QString &key,
                    int fallback, int maximum)
{
    bool ok = false;
    const int value = options.value(key, fallback).toInt(&ok);
    return qBound(1, ok ? value : fallback, maximum);
}

QVariant queryValueForColumn(const QString &column, const QVariant &value)
{
    if (value.isNull() || !value.isValid())
        return value;
    if (column == QLatin1String("payload") || column == QLatin1String("context")
            || column == QLatin1String("receipt") || column == QLatin1String("dynamic_fields")
            || column == QLatin1String("schema_json")
            || column == QLatin1String("calibration_stamps")
            || column == QLatin1String("configuration"))
        return decodedJsonValue(value);
    if (column == QLatin1String("ok") || column == QLatin1String("success")
            || column == QLatin1String("aborted") || column == QLatin1String("missing")
            || column == QLatin1String("enabled") || column == QLatin1String("queryable")
            || column == QLatin1String("sensitive") || column == QLatin1String("built_in"))
        return value.toInt() != 0;
    return value;
}

double percentile(QList<double> values, double ratio)
{
    if (values.isEmpty())
        return 0.0;
    std::sort(values.begin(), values.end());
    const double position = qBound(0.0, ratio, 1.0) * (values.size() - 1);
    const int lower = static_cast<int>(std::floor(position));
    const int upper = static_cast<int>(std::ceil(position));
    if (lower == upper)
        return values.at(lower);
    const double fraction = position - lower;
    return values.at(lower) * (1.0 - fraction) + values.at(upper) * fraction;
}

constexpr int kMinimumCapabilitySamples = 5;

QString recordTextFromMap(const QVariantMap &record, const QStringList &keys)
{
    for (const QString &key : keys) {
        const QString value = record.value(key).toString().trimmed();
        if (!value.isEmpty())
            return value;
    }
    return {};
}

bool finiteNumberFromKeys(const QVariantMap &record, const QStringList &keys,
                          bool *present, double *value, QString *error,
                          const QString &label)
{
    if (present)
        *present = false;
    if (value)
        *value = 0.0;
    for (const QString &key : keys) {
        if (!record.contains(key))
            continue;
        const QVariant raw = record.value(key);
        if (raw.isNull() || !raw.isValid()
                || (raw.metaType().id() == QMetaType::QString
                    && raw.toString().trimmed().isEmpty())) {
            continue;
        }
        bool ok = false;
        const double number = raw.toDouble(&ok);
        if (!ok || !std::isfinite(number)) {
            if (error) {
                *error = QStringLiteral("测量项 %1 的 %2 不是有效数值")
                        .arg(label, key);
            }
            return false;
        }
        if (present)
            *present = true;
        if (value)
            *value = number;
        return true;
    }
    return true;
}

QVariantList normalizedQualityMetrics(const QVariant &raw, QString *error)
{
    QVariant decoded = decodedJsonValue(raw);
    const QVariantList source = decoded.toList();
    if (source.isEmpty()) {
        if (error)
            *error = QStringLiteral("质量规格至少需要配置一个测量项");
        return {};
    }
    QVariantList metrics;
    QSet<QString> seenIds;
    static const QStringList recognizedKeys{
        QStringLiteral("metricId"), QStringLiteral("id"), QStringLiteral("key"),
        QStringLiteral("metricName"), QStringLiteral("name"), QStringLiteral("label"),
        QStringLiteral("unit"),
        QStringLiteral("target"), QStringLiteral("nominal"),
        QStringLiteral("lowerSpecLimit"), QStringLiteral("lsl"),
        QStringLiteral("lowerLimit"), QStringLiteral("lower"),
        QStringLiteral("upperSpecLimit"), QStringLiteral("usl"),
        QStringLiteral("upperLimit"), QStringLiteral("upper")
    };
    for (int index = 0; index < source.size(); ++index) {
        const QVariantMap metric = source.at(index).toMap();
        QString id = recordTextFromMap(metric,
                                       {QStringLiteral("metricId"),
                                        QStringLiteral("id"),
                                        QStringLiteral("key")});
        QString name = recordTextFromMap(metric,
                                         {QStringLiteral("name"),
                                          QStringLiteral("metricName"),
                                          QStringLiteral("label")});
        if (id.isEmpty())
            id = name;
        if (name.isEmpty())
            name = id;
        if (id.isEmpty() || name.isEmpty()) {
            if (error)
                *error = QStringLiteral("第 %1 个测量项缺少名称或标识").arg(index + 1);
            return {};
        }
        const QString normalizedId = id.toLower();
        if (seenIds.contains(normalizedId)) {
            if (error)
                *error = QStringLiteral("测量项标识重复：%1").arg(id);
            return {};
        }
        seenIds.insert(normalizedId);

        bool hasLower = false;
        bool hasUpper = false;
        bool hasTarget = false;
        double lower = 0.0;
        double upper = 0.0;
        double target = 0.0;
        if (!finiteNumberFromKeys(
                    metric,
                    {QStringLiteral("lowerSpecLimit"), QStringLiteral("lsl"),
                     QStringLiteral("lowerLimit"), QStringLiteral("lower")},
                    &hasLower, &lower, error, name)
                || !finiteNumberFromKeys(
                    metric,
                    {QStringLiteral("upperSpecLimit"), QStringLiteral("usl"),
                     QStringLiteral("upperLimit"), QStringLiteral("upper")},
                    &hasUpper, &upper, error, name)
                || !finiteNumberFromKeys(
                    metric,
                    {QStringLiteral("target"), QStringLiteral("nominal")},
                    &hasTarget, &target, error, name)) {
            return {};
        }
        if (hasLower && hasUpper && lower > upper) {
            if (error) {
                *error = QStringLiteral("测量项 %1 的规格下限不能大于上限").arg(name);
            }
            return {};
        }
        QVariantMap normalized = metric;
        for (const QString &key : recognizedKeys)
            normalized.remove(key);
        normalized.insert(QStringLiteral("id"), id);
        normalized.insert(QStringLiteral("name"), name);
        normalized.insert(QStringLiteral("unit"),
                          recordTextFromMap(metric, {QStringLiteral("unit")}));
        normalized.insert(QStringLiteral("lowerSpecLimit"),
                          hasLower ? QVariant(lower) : QVariant());
        normalized.insert(QStringLiteral("upperSpecLimit"),
                          hasUpper ? QVariant(upper) : QVariant());
        normalized.insert(QStringLiteral("target"),
                          hasTarget ? QVariant(target) : QVariant());
        metrics.append(normalized);
    }
    return metrics;
}

QString qualitySpecChecksum(const QString &specId, int version, const QString &name,
                            const QString &recipeId, const QString &recipeVersion,
                            const QString &productCode, const QString &stationName,
                            const QVariantList &metrics, const QVariantMap &metadata)
{
    QJsonObject object{
        {QStringLiteral("specId"), specId},
        {QStringLiteral("version"), version},
        {QStringLiteral("name"), name},
        {QStringLiteral("recipeId"), recipeId},
        {QStringLiteral("recipeVersion"), recipeVersion},
        {QStringLiteral("productCode"), productCode},
        {QStringLiteral("stationName"), stationName},
        {QStringLiteral("metrics"), QJsonArray::fromVariantList(metrics)}
    };
    if (!metadata.isEmpty())
        object.insert(QStringLiteral("metadata"),
                      QJsonObject::fromVariantMap(metadata));
    return QString::fromLatin1(QCryptographicHash::hash(
        QJsonDocument(object).toJson(QJsonDocument::Compact),
        QCryptographicHash::Sha256).toHex());
}

QVariantMap qualityStatistics(const QList<double> &values,
                              bool hasLowerSpec, double lowerSpec,
                              bool hasUpperSpec, double upperSpec)
{
    const int count = values.size();
    QVariantMap result;
    double mean = 0.0;
    double minimum = 0.0;
    double maximum = 0.0;
    double sigma = 0.0;
    if (count > 0) {
        minimum = values.first();
        maximum = values.first();
        for (double value : values) {
            mean += value;
            minimum = std::min(minimum, value);
            maximum = std::max(maximum, value);
        }
        mean /= count;
        if (count > 1) {
            double squared = 0.0;
            for (double value : values) {
                const double delta = value - mean;
                squared += delta * delta;
            }
            sigma = std::sqrt(squared / (count - 1));
        }
    }

    const bool hasControlLimits = count > 1;
    const double controlLower = hasControlLimits ? mean - 3.0 * sigma : 0.0;
    const double controlUpper = hasControlLimits ? mean + 3.0 * sigma : 0.0;
    const bool noVariation = count > 1 && sigma <= 1e-12;

    QString cpStatus = QStringLiteral("ok");
    QString cpkStatus = QStringLiteral("ok");
    QVariant cp;
    QVariant cpk;
    QString capabilityStatus = QStringLiteral("ok");
    QString capabilityMessage;
    if (count < kMinimumCapabilitySamples) {
        capabilityStatus = QStringLiteral("insufficientSamples");
        cpStatus = capabilityStatus;
        cpkStatus = capabilityStatus;
        capabilityMessage =
                QStringLiteral("样本不足：当前 %1 个，至少需要 %2 个样本，Cp/Cpk 不可算")
                .arg(count).arg(kMinimumCapabilitySamples);
    } else if (noVariation) {
        capabilityStatus = QStringLiteral("noVariation");
        cpStatus = capabilityStatus;
        cpkStatus = capabilityStatus;
        capabilityMessage = QStringLiteral("过程无波动（σ=0），Cp/Cpk 不可算");
    } else if (!hasLowerSpec && !hasUpperSpec) {
        capabilityStatus = QStringLiteral("missingSpecLimits");
        cpStatus = capabilityStatus;
        cpkStatus = capabilityStatus;
        capabilityMessage = QStringLiteral("缺少规格上下限，Cp/Cpk 不可算");
    } else {
        if (hasLowerSpec && hasUpperSpec) {
            const double cpValue = (upperSpec - lowerSpec) / (6.0 * sigma);
            if (std::isfinite(cpValue))
                cp = cpValue;
            double cpkValue = (upperSpec - mean) / (3.0 * sigma);
            if (hasLowerSpec)
                cpkValue = std::min(cpkValue,
                                    (mean - lowerSpec) / (3.0 * sigma));
            if (std::isfinite(cpkValue))
                cpk = cpkValue;
        } else if (hasUpperSpec) {
            cpStatus = QStringLiteral("missingSpecLimits");
            cpkStatus = QStringLiteral("oneSided");
            capabilityStatus = QStringLiteral("oneSided");
            const double cpkValue = (upperSpec - mean) / (3.0 * sigma);
            if (std::isfinite(cpkValue))
                cpk = cpkValue;
            capabilityMessage = QStringLiteral(
                "仅配置上限：Cp 不可算，Cpk 按单侧规格计算");
        } else {
            cpStatus = QStringLiteral("missingSpecLimits");
            cpkStatus = QStringLiteral("oneSided");
            capabilityStatus = QStringLiteral("oneSided");
            const double cpkValue = (mean - lowerSpec) / (3.0 * sigma);
            if (std::isfinite(cpkValue))
                cpk = cpkValue;
            capabilityMessage = QStringLiteral(
                "仅配置下限：Cp 不可算，Cpk 按单侧规格计算");
        }
        if (capabilityStatus == QLatin1String("ok"))
            capabilityMessage = QStringLiteral("规格限充足，Cp/Cpk 可计算");
    }

    result.insert(QStringLiteral("sample_count"), count);
    result.insert(QStringLiteral("mean"), mean);
    result.insert(QStringLiteral("sigma"), sigma);
    result.insert(QStringLiteral("minimum"), minimum);
    result.insert(QStringLiteral("maximum"), maximum);
    result.insert(QStringLiteral("control_limits"), QVariantMap{
        {QStringLiteral("lower"),
         hasControlLimits ? QVariant(controlLower) : QVariant()},
        {QStringLiteral("center"), mean},
        {QStringLiteral("upper"),
         hasControlLimits ? QVariant(controlUpper) : QVariant()},
        {QStringLiteral("sigma_multiplier"), 3},
        {QStringLiteral("available"), hasControlLimits}
    });
    result.insert(QStringLiteral("specification_limits"), QVariantMap{
        {QStringLiteral("lower"), hasLowerSpec ? QVariant(lowerSpec) : QVariant()},
        {QStringLiteral("upper"), hasUpperSpec ? QVariant(upperSpec) : QVariant()},
        {QStringLiteral("lower_available"), hasLowerSpec},
        {QStringLiteral("upper_available"), hasUpperSpec}
    });
    result.insert(QStringLiteral("capability"), QVariantMap{
        {QStringLiteral("minimum_samples"), kMinimumCapabilitySamples},
        {QStringLiteral("status"), capabilityStatus},
        {QStringLiteral("message"), capabilityMessage},
        {QStringLiteral("cp"), cp},
        {QStringLiteral("cpk"), cpk},
        {QStringLiteral("cp_status"), cpStatus},
        {QStringLiteral("cpk_status"), cpkStatus}
    });
    result.insert(QStringLiteral("cp"), cp);
    result.insert(QStringLiteral("cpk"), cpk);
    return result;
}

struct QualitySpecRecord {
    QString specId;
    int version{0};
    QString name;
    QString recipeId;
    QString recipeVersion;
    QString productCode;
    QString stationName;
    QVariantList metrics;
    QVariantMap metadata;
    QString checksum;
    QString createdAt;
};

QVariantMap qualitySpecRecordMap(const QualitySpecRecord &spec)
{
    return {
        {QStringLiteral("spec_id"), spec.specId},
        {QStringLiteral("version"), spec.version},
        {QStringLiteral("name"), spec.name},
        {QStringLiteral("recipe_id"), spec.recipeId},
        {QStringLiteral("recipe_version"), spec.recipeVersion},
        {QStringLiteral("product_code"), spec.productCode},
        {QStringLiteral("station_name"), spec.stationName},
        {QStringLiteral("metrics"), spec.metrics},
        {QStringLiteral("metadata"), spec.metadata},
        {QStringLiteral("metrics_count"), spec.metrics.size()},
        {QStringLiteral("checksum"), spec.checksum},
        {QStringLiteral("created_at"), spec.createdAt}
    };
}

bool loadQualitySpecRecords(QSqlDatabase &database, QList<QualitySpecRecord> *specs,
                            QString *error)
{
    if (specs)
        specs->clear();
    QSqlQuery query(database);
    if (!query.exec(QStringLiteral(
            "SELECT spec_id, version, name, recipe_id, recipe_version, product_code, "
            "station_name, metrics_json, metadata_json, checksum, created_at "
            "FROM quality_specs ORDER BY product_code, spec_id, version DESC"))) {
        if (error)
            *error = query.lastError().text().trimmed();
        return false;
    }
    while (query.next()) {
        QualitySpecRecord spec;
        spec.specId = query.value(0).toString();
        spec.version = query.value(1).toInt();
        spec.name = query.value(2).toString();
        spec.recipeId = query.value(3).toString();
        spec.recipeVersion = query.value(4).toString();
        spec.productCode = query.value(5).toString();
        spec.stationName = query.value(6).toString();
        spec.metrics = decodedJsonValue(query.value(7)).toList();
        spec.metadata = decodedJsonValue(query.value(8)).toMap();
        spec.checksum = query.value(9).toString();
        spec.createdAt = query.value(10).toString();
        if (specs)
            specs->append(spec);
    }
    return true;
}

QString normalizedComparisonKey(const QString &value)
{
    return value.trimmed().toLower();
}

bool payloadNumber(const QVariantMap &payload, const QStringList &keys, int *value)
{
    if (value)
        *value = 0;
    for (const QString &key : keys) {
        if (!payload.contains(key))
            continue;
        const QString text = payload.value(key).toString().trimmed();
        if (text.isEmpty())
            continue;
        QString digits;
        for (const QChar character : text) {
            if (character.isDigit())
                digits.append(character);
        }
        if (digits.isEmpty())
            continue;
        bool ok = false;
        const int parsed = digits.toInt(&ok);
        if (ok && parsed > 0) {
            if (value)
                *value = parsed;
            return true;
        }
    }
    return false;
}

int resolveQualitySpecIndex(const QList<QualitySpecRecord> &specs,
                            const QVariantMap &payload,
                            const QString &recipeName,
                            const QString &recipeVersion,
                            const QString &productCode,
                            const QString &stationName,
                            const QVariantMap &options)
{
    const QString optionSpecId =
            options.value(QStringLiteral("specId")).toString().trimmed();
    const int optionSpecVersion = options.contains(QStringLiteral("specVersion"))
            ? options.value(QStringLiteral("specVersion")).toInt() : 0;

    const QString payloadSpecId = recordTextFromMap(
        payload, {QStringLiteral("qualitySpecId"), QStringLiteral("specId")});
    int payloadSpecVersion = 0;
    payloadNumber(payload,
                  {QStringLiteral("qualitySpecVersion"), QStringLiteral("specVersion")},
                  &payloadSpecVersion);

    const QString rowRecipeName = normalizedComparisonKey(recipeName);
    const QString rowRecipeVersion = normalizedComparisonKey(recipeVersion);
    const QString rowProductCode = normalizedComparisonKey(productCode);
    const QString rowStationName = normalizedComparisonKey(stationName);

    int bestIndex = -1;
    int bestScore = -1;
    int bestVersion = -1;
    for (int index = 0; index < specs.size(); ++index) {
        const QualitySpecRecord &spec = specs.at(index);
        if (!optionSpecId.isEmpty()
                && normalizedComparisonKey(spec.specId)
                    != normalizedComparisonKey(optionSpecId))
            continue;
        if (optionSpecVersion > 0 && spec.version != optionSpecVersion)
            continue;
        if (!payloadSpecId.isEmpty()
                && normalizedComparisonKey(spec.specId)
                    != normalizedComparisonKey(payloadSpecId))
            continue;
        if (payloadSpecVersion > 0 && spec.version != payloadSpecVersion)
            continue;

        const QString specRecipeVersion = normalizedComparisonKey(spec.recipeVersion);
        const QString specProductCode = normalizedComparisonKey(spec.productCode);
        const QString specRecipeId = normalizedComparisonKey(spec.recipeId);
        const QString specStationName = normalizedComparisonKey(spec.stationName);
        int score = 0;

        if (!payloadSpecId.isEmpty()) {
            score += 100;
            if (payloadSpecVersion <= 0 && !specRecipeVersion.isEmpty())
                score += specRecipeVersion == rowRecipeVersion ? 40 : 0;
        } else {
            if (!specStationName.isEmpty() && specStationName != rowStationName)
                continue;
            if (!specRecipeVersion.isEmpty() && specRecipeVersion != rowRecipeVersion)
                continue;

            const bool productMatch = !specProductCode.isEmpty()
                    && specProductCode == rowProductCode;
            const bool recipeMatch = !specRecipeId.isEmpty()
                    && specRecipeId == rowRecipeName;
            if (!specProductCode.isEmpty() || !specRecipeId.isEmpty()) {
                if (!productMatch && !recipeMatch)
                    continue;
                if (productMatch)
                    score += 20;
                if (recipeMatch)
                    score += 20;
            } else if (!rowRecipeVersion.isEmpty() || !rowProductCode.isEmpty()) {
                continue;
            }
            if (!specRecipeVersion.isEmpty())
                score += 30;
            else
                score += 2;
            score += specStationName.isEmpty() ? 1 : 8;
        }
        score += spec.version;
        if (score > bestScore
                || (score == bestScore && spec.version > bestVersion)) {
            bestScore = score;
            bestVersion = spec.version;
            bestIndex = index;
        }
    }
    return bestIndex;
}

bool metricForItem(const QVariantList &metrics, const QVariantMap &item,
                   QVariantMap *matchedMetric)
{
    const QStringList itemKeys{
        recordTextFromMap(item, {QStringLiteral("metricId"), QStringLiteral("id"),
                                 QStringLiteral("key")}),
        recordTextFromMap(item, {QStringLiteral("name"), QStringLiteral("label")})
    };
    for (const QVariant &rawMetric : metrics) {
        const QVariantMap metric = rawMetric.toMap();
        const QString metricId = normalizedComparisonKey(
            recordTextFromMap(metric, {QStringLiteral("id")}));
        const QString metricName = normalizedComparisonKey(
            recordTextFromMap(metric, {QStringLiteral("name")}));
        for (const QString &itemKey : itemKeys) {
            const QString normalized = normalizedComparisonKey(itemKey);
            if (!normalized.isEmpty()
                    && (normalized == metricId || normalized == metricName)) {
                if (matchedMetric)
                    *matchedMetric = metric;
                return true;
            }
        }
    }
    return false;
}

QVariantMap pagedQueryResult(QSqlDatabase &database, const QString &dataset,
                             const QStringList &fields, const QString &table,
                             const QString &where, const QVariantList &binds,
                             const QString &sortField, const QString &sortOrder,
                             const QString &timestampColumn, int page, int pageSize,
                             QString *error)
{
    QVariantMap result{
        {QStringLiteral("dataset"), dataset},
        {QStringLiteral("columns"), fields},
        {QStringLiteral("rows"), QVariantList{}},
        {QStringLiteral("total"), 0},
        {QStringLiteral("page"), page},
        {QStringLiteral("pageSize"), pageSize},
        {QStringLiteral("timestampColumn"), timestampColumn},
        {QStringLiteral("sortField"), sortField},
        {QStringLiteral("sortOrder"), sortOrder.toLower()},
        {QStringLiteral("local"), true}
    };
    QSqlQuery count(database);
    count.prepare(QStringLiteral("SELECT COUNT(*) FROM %1%2").arg(table, where));
    for (const QVariant &value : binds)
        count.addBindValue(value);
    if (!count.exec() || !count.next()) {
        if (error)
            *error = count.lastError().text().trimmed();
        return result;
    }
    result.insert(QStringLiteral("total"), count.value(0).toInt());

    QSqlQuery query(database);
    query.prepare(QStringLiteral(
        "SELECT %1 FROM %2%3 ORDER BY %4 %5 LIMIT ? OFFSET ?")
            .arg(fields.join(QStringLiteral(", ")), table, where, sortField,
                 sortOrder.toLower() == QLatin1String("asc")
                 ? QStringLiteral("ASC") : QStringLiteral("DESC")));
    for (const QVariant &value : binds)
        query.addBindValue(value);
    query.addBindValue(pageSize);
    query.addBindValue((page - 1) * pageSize);
    if (!query.exec()) {
        if (error)
            *error = query.lastError().text().trimmed();
        return result;
    }
    QVariantList rows;
    while (query.next()) {
        QVariantMap row;
        for (int index = 0; index < fields.size(); ++index)
            row.insert(fields.at(index),
                       queryValueForColumn(fields.at(index), query.value(index)));
        rows.append(row);
    }
    result.insert(QStringLiteral("rows"), rows);
    return result;
}

struct LegacyColumnUpgrade {
    const char *table;
    const char *column;
    const char *definition;
};

bool ensureSqliteColumns(QSqlDatabase &database,
                         const QList<LegacyColumnUpgrade> &upgrades,
                         QString *error)
{
    QHash<QString, QSet<QString>> existingColumns;
    for (const LegacyColumnUpgrade &upgrade : upgrades) {
        const QString table = QString::fromLatin1(upgrade.table);
        if (!existingColumns.contains(table)) {
            QSet<QString> columns;
            QSqlQuery info(database);
            if (!info.exec(QStringLiteral("PRAGMA table_info(%1)").arg(table))) {
                if (error)
                    *error = info.lastError().text().trimmed();
                return false;
            }
            while (info.next())
                columns.insert(info.value(1).toString());
            existingColumns.insert(table, columns);
        }
        const QString column = QString::fromLatin1(upgrade.column);
        if (existingColumns.value(table).contains(column))
            continue;
        const QString sql = QStringLiteral("ALTER TABLE %1 ADD COLUMN %2 %3")
                .arg(table, column, QString::fromLatin1(upgrade.definition));
        if (!execSql(database, sql, error))
            return false;
        existingColumns[table].insert(column);
    }
    return true;
}

QList<LegacyColumnUpgrade> legacyWorkpieceColumnUpgrades()
{
    return {
        {"workpieces", "job_id", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "item_id", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "camera_id", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "source", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "idempotency_key", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "template_id", "TEXT NOT NULL DEFAULT 'default.workstation'"},
        {"workpieces", "template_version", "INTEGER NOT NULL DEFAULT 1"},
        {"workpieces", "dynamic_fields", "TEXT NOT NULL DEFAULT '{}'"},
        {"workpieces", "serial_number", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "batch_number", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "machine_name", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "station_name", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "recipe_name", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "recipe_version", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "product_code", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "operator_id", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "operator_name", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "status", "TEXT NOT NULL DEFAULT 'started'"},
        {"workpieces", "verdict", "TEXT NOT NULL DEFAULT 'UNKNOWN'"},
        {"workpieces", "ok", "INTEGER"},
        {"workpieces", "mode", "TEXT NOT NULL DEFAULT 'production'"},
        {"workpieces", "image_origin", "TEXT NOT NULL DEFAULT 'unknown'"},
        {"workpieces", "started_at", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "inspected_at", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "finished_at", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "total_points", "INTEGER NOT NULL DEFAULT 0"},
        {"workpieces", "ok_points", "INTEGER NOT NULL DEFAULT 0"},
        {"workpieces", "ng_points", "INTEGER NOT NULL DEFAULT 0"},
        {"workpieces", "cycle_ms", "INTEGER"},
        {"workpieces", "success", "INTEGER"},
        {"workpieces", "aborted", "INTEGER NOT NULL DEFAULT 0"},
        {"workpieces", "abort_reason", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "rework_of", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "retest_of", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "lineage_root_id", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "payload", "TEXT NOT NULL DEFAULT '{}'"},
        {"workpieces", "revision", "INTEGER NOT NULL DEFAULT 1"},
        {"workpieces", "updated_at", "TEXT NOT NULL DEFAULT ''"}
    };
}

QList<LegacyColumnUpgrade> legacyInspectionColumnUpgrades()
{
    return {
        {"inspections", "inspection_id", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "record_id", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "run_id", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "machine_name", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "station_name", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "recipe_name", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "recipe_version", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "product_code", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "serial_number", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "batch_number", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "point_id", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "point_index", "INTEGER"},
        {"inspections", "x_mm", "REAL"},
        {"inspections", "y_mm", "REAL"},
        {"inspections", "z_mm", "REAL"},
        {"inspections", "verdict", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "ok", "INTEGER NOT NULL DEFAULT 0"},
        {"inspections", "error_message", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "image_path", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "original_image_path", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "overlay_image_path", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "image_origin", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "mode", "TEXT NOT NULL DEFAULT 'production'"},
        {"inspections", "measured_at", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "payload", "TEXT NOT NULL DEFAULT '{}'"}
    };
}

QList<LegacyColumnUpgrade> legacyJournalColumnUpgrades()
{
    QList<LegacyColumnUpgrade> upgrades = legacyWorkpieceColumnUpgrades();
    upgrades.append(legacyInspectionColumnUpgrades());
    upgrades.append({
        {"production_logs", "event_id", "TEXT NOT NULL DEFAULT ''"},
        {"production_logs", "occurred_at", "TEXT NOT NULL DEFAULT ''"},
        {"production_logs", "log_level", "TEXT NOT NULL DEFAULT 'info'"},
        {"production_logs", "source", "TEXT NOT NULL DEFAULT ''"},
        {"production_logs", "message", "TEXT NOT NULL DEFAULT ''"},
        {"production_logs", "run_id", "TEXT NOT NULL DEFAULT ''"},
        {"production_logs", "payload", "TEXT NOT NULL DEFAULT '{}'"},
        {"production_errors", "event_id", "TEXT NOT NULL DEFAULT ''"},
        {"production_errors", "occurred_at", "TEXT NOT NULL DEFAULT ''"},
        {"production_errors", "source", "TEXT NOT NULL DEFAULT ''"},
        {"production_errors", "error_code", "TEXT NOT NULL DEFAULT ''"},
        {"production_errors", "message", "TEXT NOT NULL DEFAULT ''"},
        {"production_errors", "run_id", "TEXT NOT NULL DEFAULT ''"},
        {"production_errors", "payload", "TEXT NOT NULL DEFAULT '{}'"},
        {"outbox", "kind", "INTEGER NOT NULL DEFAULT 0"},
        {"outbox", "record_id", "TEXT NOT NULL DEFAULT ''"},
        {"outbox", "dedupe_key", "TEXT NOT NULL DEFAULT ''"},
        {"outbox", "payload", "TEXT NOT NULL DEFAULT '{}'"},
        {"outbox", "created_at", "TEXT NOT NULL DEFAULT ''"},
        {"outbox", "updated_at", "TEXT NOT NULL DEFAULT ''"},
        {"outbox", "attempts", "INTEGER NOT NULL DEFAULT 0"},
        {"outbox", "next_attempt_at", "TEXT NOT NULL DEFAULT ''"},
        {"outbox", "status", "TEXT NOT NULL DEFAULT 'pending'"},
        {"outbox", "last_error", "TEXT NOT NULL DEFAULT ''"},
        {"sync_receipts", "job_id", "TEXT NOT NULL DEFAULT ''"},
        {"sync_receipts", "kind", "INTEGER NOT NULL DEFAULT 0"},
        {"sync_receipts", "synced_at", "TEXT NOT NULL DEFAULT ''"},
        {"attachments", "record_id", "TEXT NOT NULL DEFAULT ''"},
        {"attachments", "kind", "TEXT NOT NULL DEFAULT ''"},
        {"attachments", "original_path", "TEXT NOT NULL DEFAULT ''"},
        {"attachments", "path", "TEXT NOT NULL DEFAULT ''"},
        {"attachments", "sha256", "TEXT NOT NULL DEFAULT ''"},
        {"attachments", "byte_size", "INTEGER NOT NULL DEFAULT 0"},
        {"attachments", "captured_at", "TEXT NOT NULL DEFAULT ''"},
        {"attachments", "created_at", "TEXT NOT NULL DEFAULT ''"},
        {"attachments", "missing", "INTEGER NOT NULL DEFAULT 0"},
        {"record_templates", "name", "TEXT NOT NULL DEFAULT ''"},
        {"record_templates", "schema_json", "TEXT NOT NULL DEFAULT '{}'"},
        {"record_templates", "checksum", "TEXT NOT NULL DEFAULT ''"},
        {"record_templates", "built_in", "INTEGER NOT NULL DEFAULT 0"},
        {"record_templates", "created_at", "TEXT NOT NULL DEFAULT ''"},
        {"quality_specs", "name", "TEXT NOT NULL DEFAULT ''"},
        {"quality_specs", "recipe_id", "TEXT NOT NULL DEFAULT ''"},
        {"quality_specs", "recipe_version", "TEXT NOT NULL DEFAULT ''"},
        {"quality_specs", "product_code", "TEXT NOT NULL DEFAULT ''"},
        {"quality_specs", "station_name", "TEXT NOT NULL DEFAULT ''"},
        {"quality_specs", "metrics_json", "TEXT NOT NULL DEFAULT '[]'"},
        {"quality_specs", "metadata_json", "TEXT NOT NULL DEFAULT '{}'"},
        {"quality_specs", "checksum", "TEXT NOT NULL DEFAULT ''"},
        {"quality_specs", "created_at", "TEXT NOT NULL DEFAULT ''"},
        {"record_field_values", "field_type", "TEXT NOT NULL DEFAULT 'string'"},
        {"record_field_values", "text_value", "TEXT NOT NULL DEFAULT ''"},
        {"record_field_values", "number_value", "REAL"},
        {"record_field_values", "bool_value", "INTEGER"},
        {"record_field_values", "unit", "TEXT NOT NULL DEFAULT ''"},
        {"record_field_values", "queryable", "INTEGER NOT NULL DEFAULT 1"},
        {"record_field_values", "sensitive", "INTEGER NOT NULL DEFAULT 0"},
        {"record_events", "record_id", "TEXT NOT NULL DEFAULT ''"},
        {"record_events", "event_type", "TEXT NOT NULL DEFAULT ''"},
        {"record_events", "original_record_id", "TEXT NOT NULL DEFAULT ''"},
        {"record_events", "actor", "TEXT NOT NULL DEFAULT ''"},
        {"record_events", "occurred_at", "TEXT NOT NULL DEFAULT ''"},
        {"record_events", "payload", "TEXT NOT NULL DEFAULT '{}'"},
        {"output_targets", "name", "TEXT NOT NULL DEFAULT ''"},
        {"output_targets", "adapter", "TEXT NOT NULL DEFAULT ''"},
        {"output_targets", "configuration", "TEXT NOT NULL DEFAULT '{}'"},
        {"output_targets", "enabled", "INTEGER NOT NULL DEFAULT 1"},
        {"output_targets", "created_at", "TEXT NOT NULL DEFAULT ''"},
        {"output_targets", "updated_at", "TEXT NOT NULL DEFAULT ''"},
        {"output_deliveries", "output_id", "TEXT NOT NULL DEFAULT ''"},
        {"output_deliveries", "record_id", "TEXT NOT NULL DEFAULT ''"},
        {"output_deliveries", "dedupe_key", "TEXT NOT NULL DEFAULT ''"},
        {"output_deliveries", "payload", "TEXT NOT NULL DEFAULT '{}'"},
        {"output_deliveries", "status", "TEXT NOT NULL DEFAULT 'pending'"},
        {"output_deliveries", "attempts", "INTEGER NOT NULL DEFAULT 0"},
        {"output_deliveries", "created_at", "TEXT NOT NULL DEFAULT ''"},
        {"output_deliveries", "updated_at", "TEXT NOT NULL DEFAULT ''"},
        {"output_deliveries", "next_attempt_at", "TEXT NOT NULL DEFAULT ''"},
        {"output_deliveries", "last_attempt_at", "TEXT NOT NULL DEFAULT ''"},
        {"output_deliveries", "receipt", "TEXT NOT NULL DEFAULT '{}'"},
        {"output_deliveries", "last_error", "TEXT NOT NULL DEFAULT ''"},
        {"delivery_events", "delivery_id", "TEXT NOT NULL DEFAULT ''"},
        {"delivery_events", "occurred_at", "TEXT NOT NULL DEFAULT ''"},
        {"delivery_events", "outcome", "TEXT NOT NULL DEFAULT ''"},
        {"delivery_events", "receipt", "TEXT NOT NULL DEFAULT '{}'"},
        {"delivery_events", "error_text", "TEXT NOT NULL DEFAULT ''"}
    });
    return upgrades;
}

bool strictBoolean(const QVariant &value, bool *normalized)
{
    if (normalized)
        *normalized = false;
    if (value.metaType().id() == QMetaType::Bool) {
        if (normalized)
            *normalized = value.toBool();
        return true;
    }
    if (value.metaType().id() == QMetaType::Int
            || value.metaType().id() == QMetaType::LongLong
            || value.metaType().id() == QMetaType::UInt
            || value.metaType().id() == QMetaType::ULongLong) {
        const qlonglong integer = value.toLongLong();
        if (integer != 0 && integer != 1)
            return false;
        if (normalized)
            *normalized = integer == 1;
        return true;
    }
    if (value.metaType().id() == QMetaType::QString) {
        const QString text = value.toString().trimmed().toLower();
        if (text == QLatin1String("true") || text == QLatin1String("1")) {
            if (normalized)
                *normalized = true;
            return true;
        }
        if (text == QLatin1String("false") || text == QLatin1String("0")) {
            if (normalized)
                *normalized = false;
            return true;
        }
    }
    return false;
}

bool normalizeTemplateFieldValue(const QVariantMap &definition, const QVariant &raw,
                                 QVariant *normalized, QString *error,
                                 const QString &context = {})
{
    if (normalized)
        *normalized = {};
    const QString name = definition.value(QStringLiteral("name")).toString();
    const QString label = context.isEmpty() ? name : context;
    const QString type = definition.value(QStringLiteral("type"),
                                          QStringLiteral("string")).toString();
    auto fail = [error](const QString &message) {
        if (error)
            *error = message;
        return false;
    };

    if (type == QLatin1String("number")) {
        if (raw.metaType().id() == QMetaType::Bool
                || raw.metaType().id() == QMetaType::QVariantMap
                || raw.metaType().id() == QMetaType::QVariantList) {
            return fail(QStringLiteral("字段 %1 必须是数值").arg(label));
        }
        bool numberOk = false;
        const double number = raw.toDouble(&numberOk);
        if (!numberOk || !std::isfinite(number))
            return fail(QStringLiteral("字段 %1 必须是数值").arg(label));
        if (definition.contains(QStringLiteral("minimum"))
                && number < definition.value(QStringLiteral("minimum")).toDouble()) {
            return fail(QStringLiteral("字段 %1 低于最小值 %2")
                        .arg(label).arg(definition.value(QStringLiteral("minimum")).toString()));
        }
        if (definition.contains(QStringLiteral("maximum"))
                && number > definition.value(QStringLiteral("maximum")).toDouble()) {
            return fail(QStringLiteral("字段 %1 高于最大值 %2")
                        .arg(label).arg(definition.value(QStringLiteral("maximum")).toString()));
        }
        if (normalized)
            *normalized = number;
        return true;
    }
    if (type == QLatin1String("boolean")) {
        bool value = false;
        if (!strictBoolean(raw, &value))
            return fail(QStringLiteral("字段 %1 必须是布尔值").arg(label));
        if (normalized)
            *normalized = value;
        return true;
    }
    if (type == QLatin1String("datetime")) {
        if (raw.metaType().id() == QMetaType::QVariantMap
                || raw.metaType().id() == QMetaType::QVariantList
                || raw.metaType().id() == QMetaType::Bool) {
            return fail(QStringLiteral("字段 %1 必须是 ISO 日期时间").arg(label));
        }
        const QString text = raw.toString().trimmed();
        QDateTime parsed = QDateTime::fromString(text, Qt::ISODateWithMs);
        if (!parsed.isValid())
            parsed = QDateTime::fromString(text, Qt::ISODate);
        if (!parsed.isValid())
            parsed = QDateTime::fromString(text, QStringLiteral("yyyy-MM-dd HH:mm:ss"));
        if (!parsed.isValid())
            return fail(QStringLiteral("字段 %1 必须是 ISO 日期时间").arg(label));
        if (parsed.timeSpec() == Qt::LocalTime)
            parsed = parsed.toUTC();
        if (definition.contains(QStringLiteral("minimum"))) {
            const QDateTime minimum = QDateTime::fromString(
                definition.value(QStringLiteral("minimum")).toString(), Qt::ISODateWithMs);
            if (minimum.isValid() && parsed < minimum)
                return fail(QStringLiteral("字段 %1 早于允许的最小时间").arg(label));
        }
        if (definition.contains(QStringLiteral("maximum"))) {
            const QDateTime maximum = QDateTime::fromString(
                definition.value(QStringLiteral("maximum")).toString(), Qt::ISODateWithMs);
            if (maximum.isValid() && parsed > maximum)
                return fail(QStringLiteral("字段 %1 晚于允许的最大时间").arg(label));
        }
        if (normalized)
            *normalized = parsed.toUTC().toString(Qt::ISODateWithMs);
        return true;
    }
    if (type == QLatin1String("enum")) {
        if (raw.metaType().id() == QMetaType::QVariantMap
                || raw.metaType().id() == QMetaType::QVariantList) {
            return fail(QStringLiteral("字段 %1 的值必须是标量枚举值").arg(label));
        }
        const QString text = raw.toString();
        const QStringList choices = definition.value(QStringLiteral("enum")).toStringList();
        if (!choices.contains(text))
            return fail(QStringLiteral("字段 %1 的值不在允许的枚举范围内").arg(label));
        if (normalized)
            *normalized = text;
        return true;
    }
    if (type == QLatin1String("json")) {
        QVariant value = raw;
        if (raw.metaType().id() == QMetaType::QString) {
            QJsonParseError parseError;
            const QJsonDocument document = QJsonDocument::fromJson(
                raw.toString().trimmed().toUtf8(), &parseError);
            if (parseError.error != QJsonParseError::NoError || document.isNull()
                    || (!document.isObject() && !document.isArray())) {
                return fail(QStringLiteral("字段 %1 必须是合法的 JSON 对象或数组").arg(label));
            }
            value = document.toVariant();
        }
        if (value.metaType().id() != QMetaType::QVariantMap
                && value.metaType().id() != QMetaType::QVariantList) {
            return fail(QStringLiteral("字段 %1 必须是 JSON 对象或数组").arg(label));
        }
        if (normalized)
            *normalized = value;
        return true;
    }

    if (raw.metaType().id() == QMetaType::QVariantMap
            || raw.metaType().id() == QMetaType::QVariantList
            || raw.metaType().id() == QMetaType::Bool) {
        return fail(QStringLiteral("字段 %1 必须是字符串").arg(label));
    }
    const QString text = raw.toString();
    if (definition.contains(QStringLiteral("minLength"))
            && text.size() < definition.value(QStringLiteral("minLength")).toInt()) {
        return fail(QStringLiteral("字段 %1 长度不能少于 %2")
                    .arg(label).arg(definition.value(QStringLiteral("minLength")).toInt()));
    }
    if (definition.contains(QStringLiteral("maxLength"))
            && text.size() > definition.value(QStringLiteral("maxLength")).toInt()) {
        return fail(QStringLiteral("字段 %1 长度不能超过 %2")
                    .arg(label).arg(definition.value(QStringLiteral("maxLength")).toInt()));
    }
    const QString pattern = definition.value(QStringLiteral("pattern")).toString();
    if (!pattern.isEmpty()) {
        const QRegularExpression expression(pattern);
        if (!expression.isValid()
                || !expression.match(text).hasMatch()) {
            return fail(QStringLiteral("字段 %1 不符合格式要求").arg(label));
        }
    }
    if (normalized)
        *normalized = text;
    return true;
}
}

ProductionJournal::ProductionJournal()
    : m_connectionName(QStringLiteral("machinevision_production_journal_")
                       + QUuid::createUuid().toString(QUuid::WithoutBraces))
{
}

ProductionJournal::~ProductionJournal()
{
    close();
}

bool ProductionJournal::open(const QString &baseDirectory, const QVariantMap &options,
                             QString *error)
{
    if (error)
        error->clear();
    if (isOpen())
        return configure(options, error);
    if (!QSqlDatabase::isDriverAvailable(QStringLiteral("QSQLITE"))) {
        if (error)
            *error = QStringLiteral("Qt SQLite 驱动不可用，无法建立本地生产数据账本");
        return false;
    }

    m_baseDirectory = QDir(baseDirectory).absolutePath();
    const QString productionDirectory = m_baseDirectory + QStringLiteral("/Production");
    m_databasePath = productionDirectory + QStringLiteral("/production.sqlite3");
    m_attachmentDirectory = productionDirectory + QStringLiteral("/Attachments");
    const QFileInfo existingDatabase(m_databasePath);
    m_databaseExisted = existingDatabase.exists() && existingDatabase.size() > 0;
    if (!QDir().mkpath(m_attachmentDirectory)) {
        if (error)
            *error = QStringLiteral("无法创建生产数据目录：%1").arg(productionDirectory);
        return false;
    }

    m_database = QSqlDatabase::addDatabase(QStringLiteral("QSQLITE"), m_connectionName);
    m_database.setDatabaseName(m_databasePath);
    m_database.setConnectOptions(QStringLiteral("QSQLITE_BUSY_TIMEOUT=5000"));
    if (!m_database.open()) {
        if (error)
            *error = m_database.lastError().text().trimmed();
        close();
        return false;
    }
    if (!execSql(m_database, QStringLiteral("PRAGMA journal_mode=WAL"), error)
            || !execSql(m_database, QStringLiteral("PRAGMA synchronous=FULL"), error)
            || !execSql(m_database, QStringLiteral("PRAGMA foreign_keys=ON"), error)) {
        close();
        return false;
    }
    m_options = {
        {QStringLiteral("attachmentPolicy"), QStringLiteral("ngOnly")},
        {QStringLiteral("retentionDays"), 90},
        {QStringLiteral("maxPending"), kDefaultMaxPendingJobs},
        {QStringLiteral("offlinePolicy"), QStringLiteral("warn")},
        {QStringLiteral("shiftStartHour"), 8},
        {QStringLiteral("shiftHours"), 12},
        {QStringLiteral("attachmentWarnFreeMb"), 1024}
    };
    if (!ensureSchema(error) || !configure(options, error)) {
        close();
        return false;
    }
    const QVariantMap defaultTemplate{
        {QStringLiteral("description"),
         QStringLiteral("单工位生产记录的最小通用模板；扩展字段按项目另行发布新版本")},
        {QStringLiteral("fields"), QVariantList{
            QVariantMap{{QStringLiteral("name"), QStringLiteral("serialNumber")},
                        {QStringLiteral("standard"), QStringLiteral("serialNumber")},
                        {QStringLiteral("type"), QStringLiteral("string")},
                        {QStringLiteral("required"), false},
                        {QStringLiteral("queryable"), true}},
            QVariantMap{{QStringLiteral("name"), QStringLiteral("batchNumber")},
                        {QStringLiteral("standard"), QStringLiteral("batchNumber")},
                        {QStringLiteral("type"), QStringLiteral("string")},
                        {QStringLiteral("required"), false},
                        {QStringLiteral("queryable"), true}},
            QVariantMap{{QStringLiteral("name"), QStringLiteral("operatorId")},
                        {QStringLiteral("standard"), QStringLiteral("operatorId")},
                        {QStringLiteral("type"), QStringLiteral("string")},
                        {QStringLiteral("required"), false},
                        {QStringLiteral("queryable"), true}},
            QVariantMap{{QStringLiteral("name"), QStringLiteral("productCode")},
                        {QStringLiteral("standard"), QStringLiteral("productCode")},
                        {QStringLiteral("type"), QStringLiteral("string")},
                        {QStringLiteral("required"), false},
                        {QStringLiteral("queryable"), true}}
        }}
    };
    if (!registerTemplate(QStringLiteral("default.workstation"), 1,
                          QStringLiteral("通用单工位记录"), defaultTemplate, error)) {
        close();
        return false;
    }
    return pruneAttachments(error);
}

void ProductionJournal::close()
{
    if (!m_database.isValid())
        return;
    const QString connectionName = m_connectionName;
    if (m_database.isOpen())
        m_database.close();
    m_database = QSqlDatabase();
    QSqlDatabase::removeDatabase(connectionName);
}

bool ProductionJournal::isOpen() const
{
    return m_database.isValid() && m_database.isOpen();
}

QString ProductionJournal::databasePath() const
{
    return m_databasePath;
}

int ProductionJournal::schemaVersion() const
{
    return m_schemaVersion;
}

QString ProductionJournal::migrationBackupPath() const
{
    return m_migrationBackupPath;
}

bool ProductionJournal::ensureSchema(QString *error)
{
    constexpr int kCurrentSchemaVersion = 3;
    m_schemaVersion = 0;
    m_migrationBackupPath.clear();

    if (!execSql(m_database, QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS schema_migrations (
    version INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    applied_at TEXT NOT NULL
))SQL"), error))
        return false;

    int currentVersion = 0;
    QSqlQuery versions(m_database);
    if (!versions.exec(QStringLiteral(
                "SELECT version FROM schema_migrations ORDER BY version ASC"))) {
        if (error)
            *error = versions.lastError().text().trimmed();
        return false;
    }
    while (versions.next()) {
        const int version = versions.value(0).toInt();
        if (version != currentVersion + 1) {
            if (error) {
                *error = QStringLiteral("生产数据库迁移记录不连续：期望 %1，实际 %2")
                        .arg(currentVersion + 1).arg(version);
            }
            return false;
        }
        currentVersion = version;
    }
    if (currentVersion > kCurrentSchemaVersion) {
        if (error) {
            *error = QStringLiteral("生产数据库结构版本 %1 高于当前程序支持的版本 %2")
                    .arg(currentVersion).arg(kCurrentSchemaVersion);
        }
        return false;
    }
    QSqlQuery userVersionQuery(m_database);
    if (!userVersionQuery.exec(QStringLiteral("PRAGMA user_version"))
            || !userVersionQuery.next()) {
        if (error) {
            *error = userVersionQuery.lastError().isValid()
                    ? userVersionQuery.lastError().text().trimmed()
                    : QStringLiteral("无法读取生产数据库结构版本");
        }
        return false;
    }
    const int declaredVersion = userVersionQuery.value(0).toInt();
    if (declaredVersion > kCurrentSchemaVersion) {
        if (error) {
            *error = QStringLiteral("生产数据库 user_version %1 高于当前程序支持的版本 %2")
                    .arg(declaredVersion).arg(kCurrentSchemaVersion);
        }
        return false;
    }

    if (currentVersion < kCurrentSchemaVersion && m_databaseExisted) {
        execSql(m_database, QStringLiteral("PRAGMA wal_checkpoint(FULL)"));
        const QString backupPath = QStringLiteral("%1.pre-migration-v%2-%3.bak")
                .arg(m_databasePath).arg(currentVersion)
                .arg(QDateTime::currentDateTimeUtc().toString(
                    QStringLiteral("yyyyMMddHHmmss")));
        if (QFile::copy(m_databasePath, backupPath)) {
            m_migrationBackupPath = backupPath;
        } else if (QFileInfo::exists(backupPath)) {
            m_migrationBackupPath = backupPath;
        } else {
            if (error) {
                *error = QStringLiteral("升级旧版生产数据库前无法创建备份：%1")
                        .arg(backupPath);
            }
            return false;
        }
    }

    auto applyMigration = [this, error](int version, const QString &name,
                                        const auto &writer) {
        if (!beginTransaction(error))
            return false;
        if (!writer()) {
            rollbackTransaction();
            return false;
        }
        QSqlQuery record(m_database);
        record.prepare(QStringLiteral(
            "INSERT INTO schema_migrations(version, name, applied_at) VALUES (?, ?, ?)"));
        record.addBindValue(version);
        record.addBindValue(name);
        record.addBindValue(nowIso());
        if (!record.exec()) {
            if (error)
                *error = record.lastError().text().trimmed();
            rollbackTransaction();
            return false;
        }
        if (!commitTransaction(error)) {
            rollbackTransaction();
            return false;
        }
        m_schemaVersion = version;
        return true;
    };

    if (currentVersion < 1) {
        if (!applyMigration(1, QStringLiteral("baseline-production-journal"),
                            [this, error]() {
            return migrateLegacySchema(error);
        }))
            return false;
        currentVersion = 1;
    }
    if (currentVersion < 2) {
        if (!applyMigration(2, QStringLiteral("template-binding-and-calibration"),
                            [this, error]() {
            return migrateBindingAndCalibrationSchema(error);
        }))
            return false;
        currentVersion = 2;
    }
    if (currentVersion < 3) {
        if (!applyMigration(3, QStringLiteral("quality-spec-extensions"),
                            [this, error]() {
            const QList<LegacyColumnUpgrade> upgrades{
                {"quality_specs", "metadata_json",
                 "TEXT NOT NULL DEFAULT '{}'"}
            };
            return ensureSqliteColumns(m_database, upgrades, error);
        }))
            return false;
        currentVersion = 3;
    }
    if (!execSql(m_database,
                 QStringLiteral("PRAGMA user_version = %1").arg(currentVersion),
                 error))
        return false;
    m_schemaVersion = currentVersion;
    return true;
}

bool ProductionJournal::migrateBindingAndCalibrationSchema(QString *error)
{
    const QList<LegacyColumnUpgrade> upgrades{
        {"workpieces", "template_checksum", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "calibration_version", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "calibration_fingerprint", "TEXT NOT NULL DEFAULT ''"},
        {"workpieces", "calibration_stamps", "TEXT NOT NULL DEFAULT '[]'"},
        {"inspections", "calibration_version", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "calibration_fingerprint", "TEXT NOT NULL DEFAULT ''"},
        {"inspections", "calibration_stamps", "TEXT NOT NULL DEFAULT '[]'"}
    };
    if (!ensureSqliteColumns(m_database, upgrades, error))
        return false;
    const QStringList statements{
        QStringLiteral("UPDATE workpieces SET template_id = 'default.workstation' "
                       "WHERE trim(template_id) = ''"),
        QStringLiteral("UPDATE workpieces SET template_version = 1 "
                       "WHERE template_version IS NULL OR template_version < 1"),
        QStringLiteral("UPDATE workpieces SET lineage_root_id = record_id "
                       "WHERE trim(lineage_root_id) = ''"),
        QStringLiteral("UPDATE record_templates SET built_in = 1 "
                       "WHERE template_id = 'default.workstation'"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_workpieces_trace "
                       "ON workpieces(serial_number, batch_number, station_name)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_workpieces_verdict_started "
                       "ON workpieces(verdict, started_at DESC)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_workpieces_recipe_started "
                       "ON workpieces(recipe_name, recipe_version, started_at DESC)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_record_fields_bool "
                       "ON record_field_values(field_name, bool_value)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_attachments_sha "
                       "ON attachments(sha256)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_delivery_events_time "
                       "ON delivery_events(occurred_at DESC)")
    };
    for (const QString &statement : statements) {
        if (!statement.trimmed().startsWith(QStringLiteral("CREATE TABLE")))
            continue;
        if (!execSql(m_database, statement, error))
            return false;
    }
    if (!ensureSqliteColumns(m_database, legacyJournalColumnUpgrades(), error))
        return false;
    for (const QString &statement : statements) {
        if (statement.trimmed().startsWith(QStringLiteral("CREATE TABLE")))
            continue;
        if (!execSql(m_database, statement, error))
            return false;
    }
    const QStringList repairStatements{
        QStringLiteral("UPDATE workpieces SET template_id = 'default.workstation' "
                       "WHERE trim(template_id) = ''"),
        QStringLiteral("UPDATE workpieces SET template_version = 1 "
                       "WHERE template_version IS NULL OR template_version < 1"),
        QStringLiteral("UPDATE workpieces SET lineage_root_id = record_id "
                       "WHERE trim(lineage_root_id) = ''")
    };
    for (const QString &statement : repairStatements) {
        if (!execSql(m_database, statement, error))
            return false;
    }

    QSqlQuery oldTemplates(m_database);
    if (!oldTemplates.exec(QStringLiteral(
            "SELECT template_id, version, schema_json FROM record_templates "
            "WHERE trim(checksum) = ''"))) {
        if (error)
            *error = oldTemplates.lastError().text().trimmed();
        return false;
    }
    QList<QPair<QPair<QString, int>, QString>> missingChecksums;
    while (oldTemplates.next()) {
        const QString schemaJson = oldTemplates.value(2).toString();
        const QString checksum = QString::fromLatin1(QCryptographicHash::hash(
            schemaJson.toUtf8(), QCryptographicHash::Sha256).toHex());
        missingChecksums.append(
            {{oldTemplates.value(0).toString(), oldTemplates.value(1).toInt()},
             checksum});
    }
    for (const auto &entry : missingChecksums) {
        QSqlQuery repair(m_database);
        repair.prepare(QStringLiteral(
            "UPDATE record_templates SET checksum = ? "
            "WHERE template_id = ? AND version = ?"));
        repair.addBindValue(entry.second);
        repair.addBindValue(entry.first.first);
        repair.addBindValue(entry.first.second);
        if (!repair.exec()) {
            if (error)
                *error = repair.lastError().text().trimmed();
            return false;
        }
    }
    return true;
}

bool ProductionJournal::migrateLegacySchema(QString *error)
{
    const QStringList statements{
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS workpieces (
    record_id TEXT PRIMARY KEY,
    run_id TEXT NOT NULL UNIQUE,
    job_id TEXT NOT NULL DEFAULT '',
    item_id TEXT NOT NULL DEFAULT '',
    camera_id TEXT NOT NULL DEFAULT '',
    source TEXT NOT NULL DEFAULT '',
    idempotency_key TEXT NOT NULL DEFAULT '',
    template_id TEXT NOT NULL DEFAULT 'default.workstation',
    template_version INTEGER NOT NULL DEFAULT 1,
    dynamic_fields TEXT NOT NULL DEFAULT '{}',
    serial_number TEXT NOT NULL DEFAULT '',
    batch_number TEXT NOT NULL DEFAULT '',
    machine_name TEXT NOT NULL DEFAULT '',
    station_name TEXT NOT NULL DEFAULT '',
    recipe_name TEXT NOT NULL DEFAULT '',
    recipe_version TEXT NOT NULL DEFAULT '',
    product_code TEXT NOT NULL DEFAULT '',
    operator_id TEXT NOT NULL DEFAULT '',
    operator_name TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'started',
    verdict TEXT NOT NULL DEFAULT 'UNKNOWN',
    ok INTEGER,
    mode TEXT NOT NULL DEFAULT 'production',
    image_origin TEXT NOT NULL DEFAULT 'unknown',
    started_at TEXT NOT NULL,
    inspected_at TEXT NOT NULL DEFAULT '',
    finished_at TEXT NOT NULL DEFAULT '',
    total_points INTEGER NOT NULL DEFAULT 0,
    ok_points INTEGER NOT NULL DEFAULT 0,
    ng_points INTEGER NOT NULL DEFAULT 0,
    cycle_ms INTEGER,
    success INTEGER,
    aborted INTEGER NOT NULL DEFAULT 0,
    abort_reason TEXT NOT NULL DEFAULT '',
    rework_of TEXT NOT NULL DEFAULT '',
    retest_of TEXT NOT NULL DEFAULT '',
    lineage_root_id TEXT NOT NULL,
    payload TEXT NOT NULL DEFAULT '{}',
    revision INTEGER NOT NULL DEFAULT 1,
    updated_at TEXT NOT NULL
))SQL"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_workpieces_started_at ON workpieces(started_at DESC)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_workpieces_serial ON workpieces(serial_number, batch_number)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_workpieces_recipe ON workpieces(recipe_name, recipe_version)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_workpieces_lineage ON workpieces(lineage_root_id)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_workpieces_template ON workpieces(template_id, template_version)"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS inspections (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    inspection_id TEXT NOT NULL UNIQUE,
    record_id TEXT NOT NULL,
    run_id TEXT NOT NULL,
    machine_name TEXT NOT NULL DEFAULT '',
    station_name TEXT NOT NULL DEFAULT '',
    recipe_name TEXT NOT NULL DEFAULT '',
    recipe_version TEXT NOT NULL DEFAULT '',
    product_code TEXT NOT NULL DEFAULT '',
    serial_number TEXT NOT NULL DEFAULT '',
    batch_number TEXT NOT NULL DEFAULT '',
    point_id TEXT NOT NULL DEFAULT '',
    point_index INTEGER,
    x_mm REAL,
    y_mm REAL,
    z_mm REAL,
    verdict TEXT NOT NULL DEFAULT '',
    ok INTEGER NOT NULL,
    error_message TEXT NOT NULL DEFAULT '',
    image_path TEXT NOT NULL DEFAULT '',
    original_image_path TEXT NOT NULL DEFAULT '',
    overlay_image_path TEXT NOT NULL DEFAULT '',
    image_origin TEXT NOT NULL DEFAULT '',
    mode TEXT NOT NULL DEFAULT 'production',
    measured_at TEXT NOT NULL,
    payload TEXT NOT NULL DEFAULT '{}',
    FOREIGN KEY(record_id) REFERENCES workpieces(record_id) ON DELETE CASCADE
))SQL"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_inspections_record ON inspections(record_id)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_inspections_measured_at ON inspections(measured_at DESC)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_inspections_serial ON inspections(serial_number, batch_number)"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS production_logs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    event_id TEXT NOT NULL UNIQUE,
    occurred_at TEXT NOT NULL,
    log_level TEXT NOT NULL DEFAULT 'info',
    source TEXT NOT NULL DEFAULT '',
    message TEXT NOT NULL DEFAULT '',
    run_id TEXT NOT NULL DEFAULT '',
    payload TEXT NOT NULL DEFAULT '{}'
))SQL"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_production_logs_time ON production_logs(occurred_at DESC)"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS production_errors (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    event_id TEXT NOT NULL UNIQUE,
    occurred_at TEXT NOT NULL,
    source TEXT NOT NULL DEFAULT '',
    error_code TEXT NOT NULL DEFAULT '',
    message TEXT NOT NULL DEFAULT '',
    run_id TEXT NOT NULL DEFAULT '',
    payload TEXT NOT NULL DEFAULT '{}'
))SQL"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS outbox (
    job_id TEXT PRIMARY KEY,
    kind INTEGER NOT NULL,
    record_id TEXT NOT NULL DEFAULT '',
    dedupe_key TEXT NOT NULL UNIQUE,
    payload TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    attempts INTEGER NOT NULL DEFAULT 0,
    next_attempt_at TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'pending',
    last_error TEXT NOT NULL DEFAULT ''
))SQL"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_outbox_due ON outbox(status, next_attempt_at, created_at)"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS sync_receipts (
    dedupe_key TEXT PRIMARY KEY,
    job_id TEXT NOT NULL,
    kind INTEGER NOT NULL,
    synced_at TEXT NOT NULL
))SQL"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS attachments (
    attachment_id TEXT PRIMARY KEY,
    record_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    original_path TEXT NOT NULL DEFAULT '',
    path TEXT NOT NULL DEFAULT '',
    sha256 TEXT NOT NULL DEFAULT '',
    byte_size INTEGER NOT NULL DEFAULT 0,
    captured_at TEXT NOT NULL,
    created_at TEXT NOT NULL,
    missing INTEGER NOT NULL DEFAULT 0,
    FOREIGN KEY(record_id) REFERENCES workpieces(record_id) ON DELETE CASCADE
))SQL"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_attachments_record ON attachments(record_id, kind)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_attachments_created ON attachments(created_at)"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS record_templates (
    template_id TEXT NOT NULL,
    version INTEGER NOT NULL,
    name TEXT NOT NULL DEFAULT '',
    schema_json TEXT NOT NULL,
    checksum TEXT NOT NULL,
    built_in INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    PRIMARY KEY(template_id, version)
))SQL"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS quality_specs (
    spec_id TEXT NOT NULL,
    version INTEGER NOT NULL,
    name TEXT NOT NULL DEFAULT '',
    recipe_id TEXT NOT NULL DEFAULT '',
    recipe_version TEXT NOT NULL DEFAULT '',
    product_code TEXT NOT NULL DEFAULT '',
    station_name TEXT NOT NULL DEFAULT '',
    metrics_json TEXT NOT NULL DEFAULT '[]',
    metadata_json TEXT NOT NULL DEFAULT '{}',
    checksum TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL,
    PRIMARY KEY(spec_id, version)
))SQL"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_quality_specs_lookup "
                       "ON quality_specs(product_code, recipe_version, station_name)"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS record_field_values (
    record_id TEXT NOT NULL,
    field_name TEXT NOT NULL,
    field_type TEXT NOT NULL DEFAULT 'string',
    text_value TEXT NOT NULL DEFAULT '',
    number_value REAL,
    bool_value INTEGER,
    unit TEXT NOT NULL DEFAULT '',
    queryable INTEGER NOT NULL DEFAULT 1,
    sensitive INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(record_id, field_name),
    FOREIGN KEY(record_id) REFERENCES workpieces(record_id) ON DELETE CASCADE
))SQL"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_record_fields_name ON record_field_values(field_name, text_value)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_record_fields_number ON record_field_values(field_name, number_value)"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS record_events (
    event_id TEXT PRIMARY KEY,
    record_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    original_record_id TEXT NOT NULL DEFAULT '',
    actor TEXT NOT NULL DEFAULT '',
    occurred_at TEXT NOT NULL,
    payload TEXT NOT NULL DEFAULT '{}'
))SQL"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_record_events_record ON record_events(record_id, occurred_at)"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS output_targets (
    output_id TEXT PRIMARY KEY,
    name TEXT NOT NULL DEFAULT '',
    adapter TEXT NOT NULL,
    configuration TEXT NOT NULL DEFAULT '{}',
    enabled INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
))SQL"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS output_deliveries (
    delivery_id TEXT PRIMARY KEY,
    output_id TEXT NOT NULL,
    record_id TEXT NOT NULL,
    dedupe_key TEXT NOT NULL UNIQUE,
    payload TEXT NOT NULL DEFAULT '{}',
    status TEXT NOT NULL DEFAULT 'pending',
    attempts INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    next_attempt_at TEXT NOT NULL DEFAULT '',
    last_attempt_at TEXT NOT NULL DEFAULT '',
    receipt TEXT NOT NULL DEFAULT '{}',
    last_error TEXT NOT NULL DEFAULT '',
    FOREIGN KEY(record_id) REFERENCES workpieces(record_id) ON DELETE CASCADE
))SQL"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_output_deliveries_due ON output_deliveries(status, next_attempt_at)"),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_output_deliveries_output ON output_deliveries(output_id, status)"),
        QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS delivery_events (
    event_id TEXT PRIMARY KEY,
    delivery_id TEXT NOT NULL,
    occurred_at TEXT NOT NULL,
    outcome TEXT NOT NULL,
    receipt TEXT NOT NULL DEFAULT '{}',
    error_text TEXT NOT NULL DEFAULT ''
))SQL"""),
        QStringLiteral("CREATE INDEX IF NOT EXISTS idx_delivery_events_delivery ON delivery_events(delivery_id, occurred_at)")
    };
    for (const QString &statement : statements) {
        if (!statement.trimmed().startsWith(QStringLiteral("CREATE TABLE")))
            continue;
        if (!execSql(m_database, statement, error))
            return false;
    }
    if (!ensureSqliteColumns(m_database, legacyJournalColumnUpgrades(), error))
        return false;
    for (const QString &statement : statements) {
        if (statement.trimmed().startsWith(QStringLiteral("CREATE TABLE")))
            continue;
        if (!execSql(m_database, statement, error))
            return false;
    }
    return true;
}

bool ProductionJournal::configure(const QVariantMap &options, QString *error)
{
    if (error)
        error->clear();
    if (!isOpen()) {
        if (error)
            *error = QStringLiteral("本地生产数据账本尚未打开");
        return false;
    }
    QVariantMap normalized = m_options;
    for (auto it = options.constBegin(); it != options.constEnd(); ++it)
        normalized.insert(it.key(), it.value());

    const QString attachmentPolicy =
            normalized.value(QStringLiteral("attachmentPolicy")).toString().trimmed();
    static const QStringList attachmentPolicies{
        QStringLiteral("all"), QStringLiteral("ngOnly"), QStringLiteral("off")};
    if (!attachmentPolicies.contains(attachmentPolicy)) {
        if (error)
            *error = QStringLiteral("不支持的图像归档策略：%1").arg(attachmentPolicy);
        return false;
    }

    const QString offlinePolicy =
            normalized.value(QStringLiteral("offlinePolicy")).toString().trimmed();
    if (offlinePolicy != QLatin1String("warn")
            && offlinePolicy != QLatin1String("block")) {
        if (error)
            *error = QStringLiteral("不支持的断网积压策略：%1").arg(offlinePolicy);
        return false;
    }

    normalized.insert(QStringLiteral("attachmentPolicy"), attachmentPolicy);
    normalized.insert(QStringLiteral("offlinePolicy"), offlinePolicy);
    normalized.insert(QStringLiteral("retentionDays"),
                      qBound(0, normalized.value(QStringLiteral("retentionDays"), 90).toInt(), 3650));
    normalized.insert(QStringLiteral("maxPending"),
                      qBound(100, normalized.value(QStringLiteral("maxPending"),
                                                  kDefaultMaxPendingJobs).toInt(), 1000000));
    normalized.insert(QStringLiteral("shiftStartHour"),
                      qBound(0, normalized.value(QStringLiteral("shiftStartHour"), 8).toInt(), 23));
    normalized.insert(QStringLiteral("shiftHours"),
                      qBound(1, normalized.value(QStringLiteral("shiftHours"), 12).toInt(), 24));
    normalized.insert(QStringLiteral("attachmentWarnFreeMb"),
                      qBound(0, normalized.value(
                          QStringLiteral("attachmentWarnFreeMb"), 1024).toInt(),
                          1048576));
    m_options = normalized;
    return true;
}

QVariantMap ProductionJournal::stateCounts() const
{
    QVariantMap result{
        {QStringLiteral("localSaved"), 0},
        {QStringLiteral("pending"), 0},
        {QStringLiteral("failed"), 0},
        {QStringLiteral("synced"), 0},
        {QStringLiteral("limitReached"), false},
        {QStringLiteral("path"), m_databasePath},
        {QStringLiteral("schemaVersion"), m_schemaVersion},
        {QStringLiteral("migrationBackupPath"), m_migrationBackupPath},
        {QStringLiteral("attachmentCount"), 0},
        {QStringLiteral("attachmentBytes"), 0},
        {QStringLiteral("attachmentMissingCount"), 0},
        {QStringLiteral("diskAvailableBytes"), -1},
        {QStringLiteral("attachmentWarnFreeMb"), 1024},
        {QStringLiteral("storageWarning"), false}
    };
    if (!isOpen())
        return result;

    auto scalar = [this](const QString &sql) {
        QSqlQuery query(m_database);
        return query.exec(sql) && query.next() ? query.value(0).toInt() : 0;
    };
    result.insert(QStringLiteral("localSaved"),
                  scalar(QStringLiteral("SELECT COUNT(*) FROM workpieces")));
    result.insert(QStringLiteral("pending"),
                  scalar(QStringLiteral("SELECT COUNT(*) FROM outbox WHERE status='pending'")));
    result.insert(QStringLiteral("failed"),
                  scalar(QStringLiteral("SELECT COUNT(*) FROM outbox WHERE status='failed'")));
    result.insert(QStringLiteral("synced"),
                  scalar(QStringLiteral("SELECT COUNT(*) FROM sync_receipts")));
    const int unsynced = result.value(QStringLiteral("pending")).toInt()
            + result.value(QStringLiteral("failed")).toInt();
    result.insert(QStringLiteral("limitReached"),
                  unsynced >= m_options.value(QStringLiteral("maxPending"),
                                              kDefaultMaxPendingJobs).toInt());
    QSqlQuery attachments(m_database);
    if (attachments.exec(QStringLiteral(
            "SELECT COUNT(*), COALESCE(SUM(byte_size), 0), "
            "COALESCE(SUM(CASE WHEN missing = 1 THEN 1 ELSE 0 END), 0) "
            "FROM attachments"))
            && attachments.next()) {
        result.insert(QStringLiteral("attachmentCount"), attachments.value(0).toInt());
        result.insert(QStringLiteral("attachmentBytes"),
                      attachments.value(1).toLongLong());
        result.insert(QStringLiteral("attachmentMissingCount"),
                      attachments.value(2).toInt());
    }
    const int warnFreeMb = m_options.value(
        QStringLiteral("attachmentWarnFreeMb"), 1024).toInt();
    result.insert(QStringLiteral("attachmentWarnFreeMb"), warnFreeMb);
    const QStorageInfo storage(m_baseDirectory);
    const qint64 availableBytes = storage.isValid() && storage.isReady()
            ? storage.bytesAvailable() : -1;
    result.insert(QStringLiteral("diskAvailableBytes"), availableBytes);
    result.insert(QStringLiteral("storageWarning"),
                  warnFreeMb > 0 && availableBytes >= 0
                  && availableBytes < qint64(warnFreeMb) * 1024 * 1024);
    return result;
}

bool ProductionJournal::beginTransaction(QString *error)
{
    return execSql(m_database, QStringLiteral("BEGIN IMMEDIATE"), error);
}

bool ProductionJournal::commitTransaction(QString *error)
{
    return execSql(m_database, QStringLiteral("COMMIT"), error);
}

void ProductionJournal::rollbackTransaction()
{
    QSqlQuery query(m_database);
    query.exec(QStringLiteral("ROLLBACK"));
}

bool ProductionJournal::enqueueJob(int kind, const QVariantMap &record,
                                   const QString &dedupeKey, const QString &recordId,
                                   QString *jobId, QString *error)
{
    QSqlQuery existing(m_database);
    existing.prepare(QStringLiteral(
        "SELECT job_id FROM outbox WHERE dedupe_key = ? LIMIT 1"));
    existing.addBindValue(dedupeKey);
    if (existing.exec() && existing.next()) {
        if (jobId)
            *jobId = existing.value(0).toString();
        return true;
    }

    QSqlQuery synced(m_database);
    synced.prepare(QStringLiteral(
        "SELECT job_id FROM sync_receipts WHERE dedupe_key = ? LIMIT 1"));
    synced.addBindValue(dedupeKey);
    if (synced.exec() && synced.next()) {
        if (jobId)
            *jobId = synced.value(0).toString();
        return true;
    }

    const QVariantMap counts = stateCounts();
    const int unsynced = counts.value(QStringLiteral("pending")).toInt()
            + counts.value(QStringLiteral("failed")).toInt();
    const int maximum = m_options.value(QStringLiteral("maxPending"),
                                        kDefaultMaxPendingJobs).toInt();
    const bool blocking = m_options.value(QStringLiteral("offlinePolicy")).toString()
            == QLatin1String("block");
    if ((blocking && unsynced >= maximum) || unsynced >= maximum * 10) {
        if (error) {
            *error = blocking
                    ? QStringLiteral("本地待同步记录已达到上限 %1，当前策略禁止新开工")
                          .arg(maximum)
                    : QStringLiteral("本地待同步记录达到硬上限 %1，拒绝继续写入")
                          .arg(maximum * 10);
        }
        return false;
    }

    const QString newJobId = QUuid::createUuid().toString(QUuid::WithoutBraces);
    QVariantMap event = record;
    event.insert(QStringLiteral("_outboxJobId"), newJobId);
    const QString timestamp = nowIso();
    QSqlQuery insert(m_database);
    insert.prepare(QStringLiteral(R"SQL(
INSERT INTO outbox
    (job_id, kind, record_id, dedupe_key, payload, created_at, updated_at,
     attempts, next_attempt_at, status, last_error)
VALUES (?, ?, ?, ?, ?, ?, ?, 0, '', 'pending', '')
)SQL"));
    insert.addBindValue(newJobId);
    insert.addBindValue(kind);
    insert.addBindValue(recordId);
    insert.addBindValue(dedupeKey);
    insert.addBindValue(jsonText(event));
    insert.addBindValue(timestamp);
    insert.addBindValue(timestamp);
    if (!insert.exec()) {
        if (error)
            *error = insert.lastError().text().trimmed();
        return false;
    }
    if (jobId)
        *jobId = newJobId;
    return true;
}

bool ProductionJournal::saveEvent(int kind, const QVariantMap &record,
                                  QString *jobId, QString *error)
{
    if (error)
        error->clear();
    if (!isOpen()) {
        if (error)
            *error = QStringLiteral("本地生产数据账本不可用");
        return false;
    }
    if (kind < RunJob || kind > WorkpieceJob) {
        if (error)
            *error = QStringLiteral("未知的生产事件类型");
        return false;
    }

    QVariantMap event = record;
    QString runId = trimmedText(event, QStringLiteral("runId"));
    QString recordId = trimmedText(event, QStringLiteral("recordId"));
    if (kind != LogJob) {
        if (runId.isEmpty() && recordId.isEmpty()) {
            if (error)
                *error = QStringLiteral("生产事件缺少 runId/recordId");
            return false;
        }
        QString existingRecordId;
        QString existingRunId;
        if (isOpen()) {
            QSqlQuery existing(m_database);
            existing.prepare(QStringLiteral(
                "SELECT record_id, run_id FROM workpieces "
                "WHERE record_id = ? OR run_id = ? LIMIT 2"));
            existing.addBindValue(recordId.isEmpty() ? runId : recordId);
            existing.addBindValue(runId.isEmpty() ? recordId : runId);
            if (!existing.exec()) {
                if (error)
                    *error = existing.lastError().text().trimmed();
                return false;
            }
            while (existing.next()) {
                const QString candidateRecordId = existing.value(0).toString();
                const QString candidateRunId = existing.value(1).toString();
                if ((!recordId.isEmpty() && candidateRecordId == recordId)
                        || (!runId.isEmpty() && candidateRunId == runId)) {
                    existingRecordId = candidateRecordId;
                    existingRunId = candidateRunId;
                    break;
                }
            }
        }
        if (!existingRecordId.isEmpty()) {
            if (!recordId.isEmpty() && recordId != existingRecordId) {
                if (error)
                    *error = QStringLiteral("runId 与 recordId 不属于同一条生产记录");
                return false;
            }
            if (!runId.isEmpty() && runId != existingRunId) {
                if (error)
                    *error = QStringLiteral("recordId 与 runId 不属于同一条生产记录");
                return false;
            }
            recordId = existingRecordId;
            runId = existingRunId;
        } else {
            if (runId.isEmpty())
                runId = recordId;
            if (recordId.isEmpty())
                recordId = runId;
        }
        event.insert(QStringLiteral("runId"), runId);
        event.insert(QStringLiteral("recordId"), recordId);
    }

    QString templateId;
    int templateVersion = 1;
    QString templateChecksumValue;
    QVariantMap dynamicFields;
    QVariantMap standardFields;
    QString dedupeKey;
    QString inspectionId;
    const QString action = textFrom(event, QStringLiteral("mode"),
                                    QStringLiteral("begin")).toLower();
    if (kind != LogJob) {
        if (!applyTemplate(event, recordId, &templateId, &templateVersion,
                           &dynamicFields, &standardFields,
                           &templateChecksumValue, error))
            return false;
        for (auto it = standardFields.constBegin(); it != standardFields.constEnd(); ++it)
            event.insert(it.key(), it.value());
        QVariantMap resolvedFields = dynamicFields;
        for (auto it = standardFields.constBegin(); it != standardFields.constEnd(); ++it)
            resolvedFields.insert(it.key(), it.value());
        event.insert(QStringLiteral("_allFields"), resolvedFields);
        event.insert(QStringLiteral("templateId"), templateId);
        event.insert(QStringLiteral("templateVersion"), templateVersion);
        event.insert(QStringLiteral("templateChecksum"), templateChecksumValue);
        event.insert(QStringLiteral("dynamicFields"), dynamicFields);
        if (trimmedText(event, QStringLiteral("jobId")).isEmpty()) {
            event.insert(QStringLiteral("jobId"),
                         trimmedText(event, QStringLiteral("runId"), recordId));
        }
        if (trimmedText(event, QStringLiteral("itemId")).isEmpty()) {
            event.insert(QStringLiteral("itemId"),
                         trimmedText(event, QStringLiteral("serialNumber"),
                                     trimmedText(event, QStringLiteral("itemId"))));
        }
        if (trimmedText(event, QStringLiteral("source")).isEmpty()) {
            event.insert(QStringLiteral("source"),
                         trimmedText(event, QStringLiteral("imageOrigin"),
                                     QStringLiteral("device")));
        }
        if (trimmedText(event, QStringLiteral("idempotencyKey")).isEmpty())
            event.insert(QStringLiteral("idempotencyKey"), event.value(QStringLiteral("key")));

        if (kind == RunJob) {
            dedupeKey = QStringLiteral("run:%1:%2")
                    .arg(action, textFrom(event, QStringLiteral("idempotencyKey"),
                                          recordId));
        } else if (kind == InspectionJob) {
            inspectionId = trimmedText(event, QStringLiteral("inspectionId"));
            if (inspectionId.isEmpty())
                inspectionId = trimmedText(event, QStringLiteral("eventId"));
            if (inspectionId.isEmpty()) {
                const QByteArray identity = QStringLiteral("%1|%2|%3|%4")
                        .arg(runId,
                             textFrom(event, QStringLiteral("pointId")),
                             QString::number(event.value(QStringLiteral("pointIndex"),
                                                         -1).toInt()),
                             trimmedText(event, QStringLiteral("measuredAt"),
                                         trimmedText(event,
                                                     QStringLiteral("startedAt"),
                                                     nowIso())))
                        .toUtf8();
                inspectionId = QStringLiteral("auto-")
                        + QString::fromLatin1(QCryptographicHash::hash(
                            identity, QCryptographicHash::Sha256).toHex().left(32));
            }
            dedupeKey = QStringLiteral("inspection:")
                    + textFrom(event, QStringLiteral("idempotencyKey"), inspectionId);
        } else {
            dedupeKey = QStringLiteral("workpiece:%1:%2")
                    .arg(textFrom(event, QStringLiteral("idempotencyKey"), recordId),
                         trimmedText(event, QStringLiteral("revision"),
                                     QUuid::createUuid().toString(
                                         QUuid::WithoutBraces)));
        }
    } else {
        const QString eventId = trimmedText(event, QStringLiteral("eventId"));
        if (eventId.isEmpty())
            event.insert(QStringLiteral("eventId"),
                         QUuid::createUuid().toString(QUuid::WithoutBraces));
        dedupeKey = QStringLiteral("log:%1").arg(
            textFrom(event, QStringLiteral("eventId")));
    }

    auto findExistingJob = [this](const QString &key, QString *existingJobId) {
        const QStringList sources{QStringLiteral("outbox"), QStringLiteral("sync_receipts")};
        for (const QString &source : sources) {
            QSqlQuery existing(m_database);
            existing.prepare(QStringLiteral("SELECT job_id FROM %1 WHERE dedupe_key = ? LIMIT 1")
                             .arg(source));
            existing.addBindValue(key);
            if (existing.exec() && existing.next()) {
                if (existingJobId)
                    *existingJobId = existing.value(0).toString();
                return true;
            }
        }
        return false;
    };
    QString existingJobId;
    if (!dedupeKey.isEmpty() && findExistingJob(dedupeKey, &existingJobId)) {
        if (jobId)
            *jobId = existingJobId;
        if (error)
            error->clear();
        return true;
    }

    if (!beginTransaction(error))
        return false;

    QString recordEventType;
    bool accepted = true;

    if (kind == RunJob) {
        accepted = action == QLatin1String("finish")
                ? finalizeWorkpiece(event, error)
                : upsertWorkpieceFromRun(event, &recordId, error);
    } else if (kind == InspectionJob) {
        accepted = upsertInspection(event, &recordId, &inspectionId, error);
    } else if (kind == LogJob) {
        accepted = storeLog(event, error);
    } else {
        accepted = upsertWorkpieceFromRun(event, &recordId, error);
    }
    if (!accepted) {
        rollbackTransaction();
        return false;
    }

    if (kind != LogJob) {
        recordEventType = QStringLiteral("updated");
        if (kind == InspectionJob)
            recordEventType = QStringLiteral("inspection-recorded");
        else if (kind == RunJob)
            recordEventType = textFrom(event, QStringLiteral("mode"), QStringLiteral("begin"))
                    .compare(QStringLiteral("finish"), Qt::CaseInsensitive) == 0
                    ? (event.value(QStringLiteral("aborted")).toBool()
                       ? QStringLiteral("aborted") : QStringLiteral("completed"))
                    : QStringLiteral("started");
        if (!appendRecordEvent(
                    recordId, recordEventType,
                    textFrom(event, QStringLiteral("reworkOf")),
                    textFrom(event, QStringLiteral("operatorId"),
                             QStringLiteral("system")),
                    {{QStringLiteral("runId"), runId},
                     {QStringLiteral("idempotencyKey"),
                      textFrom(event, QStringLiteral("idempotencyKey"))},
                     {QStringLiteral("source"),
                      textFrom(event, QStringLiteral("source"))}},
                    QStringLiteral("record:%1").arg(dedupeKey), error)) {
            rollbackTransaction();
            return false;
        }
        event.insert(QStringLiteral("_recordEventType"), recordEventType);
        event.insert(QStringLiteral("_recordEventId"),
                     QStringLiteral("record:%1").arg(dedupeKey));
    }

    if (kind == InspectionJob) {
        QString archivedPrimaryPath;
        if (!storeAttachments(event, recordId, &archivedPrimaryPath, error)) {
            rollbackTransaction();
            return false;
        }
        if (!archivedPrimaryPath.isEmpty()) {
            QSqlQuery updateImage(m_database);
            updateImage.prepare(QStringLiteral(
                "UPDATE inspections SET image_path = ? WHERE inspection_id = ?"));
            updateImage.addBindValue(archivedPrimaryPath);
            updateImage.addBindValue(inspectionId);
            if (!updateImage.exec()) {
                if (error)
                    *error = updateImage.lastError().text().trimmed();
                rollbackTransaction();
                return false;
            }
            event.insert(QStringLiteral("imagePath"), archivedPrimaryPath);
        }
    }

    event.insert(QStringLiteral("_recordId"), recordId);
    if (!inspectionId.isEmpty())
        event.insert(QStringLiteral("_inspectionId"), inspectionId);
    const QVariantMap workpiece = snapshotWorkpiece(recordId);
    if (!workpiece.isEmpty())
        event.insert(QStringLiteral("_workpiece"), workpiece);
    event.insert(QStringLiteral("_fieldValues"), snapshotFieldValues(recordId));
    event.insert(QStringLiteral("_attachments"), snapshotAttachments(recordId));
    event.insert(QStringLiteral("_recordEvents"), snapshotRecordEvents(recordId));
    if (kind == InspectionJob)
        event.insert(QStringLiteral("_inspection"), snapshotInspection(event));

    if (!enqueueJob(kind, event, dedupeKey, recordId, jobId, error)) {
        rollbackTransaction();
        return false;
    }

    if (kind == RunJob
            && textFrom(event, QStringLiteral("mode")).compare(
                QStringLiteral("finish"), Qt::CaseInsensitive) == 0) {
        if (!createAutomaticMesDelivery(recordId, event, error)) {
            rollbackTransaction();
            return false;
        }
    }

    if (!commitTransaction(error)) {
        rollbackTransaction();
        return false;
    }
    dispatchCsvOutputs(nullptr);
    if (!m_lastPrune.isValid()
            || m_lastPrune.secsTo(QDateTime::currentDateTimeUtc()) > 24 * 60 * 60) {
        pruneAttachments();
        m_lastPrune = QDateTime::currentDateTimeUtc();
    }
    return true;
}

bool ProductionJournal::upsertWorkpieceFromRun(const QVariantMap &record,
                                                QString *recordId, QString *error)
{
    QString runId = trimmedText(record, QStringLiteral("runId"));
    QString requestedRecordId = trimmedText(record, QStringLiteral("recordId"));
    const bool suppliedRecordId = !requestedRecordId.isEmpty();
    const bool suppliedRunId = !runId.isEmpty();
    if (runId.isEmpty())
        runId = requestedRecordId;
    if (requestedRecordId.isEmpty())
        requestedRecordId = runId;
    if (runId.isEmpty() || requestedRecordId.isEmpty()) {
        if (error)
            *error = QStringLiteral("生产记录缺少 runId/recordId");
        return false;
    }

    QString resolvedRecordId = requestedRecordId;
    QString resolvedRunId = runId;
    if (isOpen()) {
        QSqlQuery existing(m_database);
        existing.prepare(QStringLiteral(
            "SELECT record_id, run_id FROM workpieces "
            "WHERE record_id = ? OR run_id = ? LIMIT 2"));
        existing.addBindValue(requestedRecordId);
        existing.addBindValue(runId);
        if (!existing.exec()) {
            if (error)
                *error = existing.lastError().text().trimmed();
            return false;
        }
        bool found = false;
        while (existing.next()) {
            const QString candidateRecordId = existing.value(0).toString();
            const QString candidateRunId = existing.value(1).toString();
            const bool matchesExplicitRecordId =
                    suppliedRecordId && candidateRecordId == requestedRecordId;
            const bool matchesExplicitRunId =
                    suppliedRunId && candidateRunId == runId;
            if ((matchesExplicitRecordId && (!suppliedRunId
                                             || matchesExplicitRunId))
                    || (matchesExplicitRunId && !suppliedRecordId)) {
                resolvedRecordId = candidateRecordId;
                resolvedRunId = candidateRunId;
                found = true;
                break;
            }
            if ((matchesExplicitRecordId || matchesExplicitRunId) && found) {
                if (error)
                    *error = QStringLiteral("runId 与 recordId 不属于同一条生产记录");
                return false;
            }
        }
        if (!found && suppliedRecordId && suppliedRunId) {
            for (const QString &sql : {
                     QStringLiteral("SELECT 1 FROM workpieces WHERE record_id = ?"),
                     QStringLiteral("SELECT 1 FROM workpieces WHERE run_id = ?")}) {
                QSqlQuery conflict(m_database);
                conflict.prepare(sql);
                conflict.addBindValue(sql.contains(QStringLiteral("record_id"))
                                      ? requestedRecordId : runId);
                if (conflict.exec() && conflict.next()) {
                    if (error)
                        *error = QStringLiteral("runId 与 recordId 分属其他生产记录");
                    return false;
                }
            }
        }
    }
    if (recordId)
        *recordId = resolvedRecordId;

    const QString reworkOf = trimmedText(record, QStringLiteral("reworkOf"));
    const QString serialNumber = textFrom(record, QStringLiteral("serialNumber"));
    const QString batchNumber = textFrom(record, QStringLiteral("batchNumber"));
    QString lineageRoot;
    if (!reworkOf.isEmpty()) {
        QSqlQuery parent(m_database);
        parent.prepare(QStringLiteral(
            "SELECT record_id, lineage_root_id FROM workpieces WHERE record_id = ?"));
        parent.addBindValue(reworkOf);
        if (parent.exec() && parent.next()) {
            lineageRoot = parent.value(1).toString().trimmed();
            if (lineageRoot.isEmpty())
                lineageRoot = parent.value(0).toString().trimmed();
        }
    } else if (!serialNumber.isEmpty() || !batchNumber.isEmpty()) {
        QSqlQuery earliest(m_database);
        earliest.prepare(QStringLiteral(
            "SELECT record_id, lineage_root_id FROM workpieces "
            "WHERE record_id <> ? AND %1 ORDER BY started_at ASC, rowid ASC LIMIT 1")
                         .arg(!serialNumber.isEmpty()
                              ? QStringLiteral("serial_number = ?")
                              : QStringLiteral("batch_number = ?")));
        earliest.addBindValue(resolvedRecordId);
        earliest.addBindValue(!serialNumber.isEmpty() ? serialNumber : batchNumber);
        if (earliest.exec() && earliest.next()) {
            lineageRoot = earliest.value(1).toString().trimmed();
            if (lineageRoot.isEmpty())
                lineageRoot = earliest.value(0).toString().trimmed();
        }
    }
    if (lineageRoot.isEmpty())
        lineageRoot = resolvedRecordId;

    const QString startedAt = trimmedText(record, QStringLiteral("startedAt"), nowIso());
    const QString status = trimmedText(record, QStringLiteral("status"),
                                       QStringLiteral("started")).toLower();
    const QString mode = trimmedText(record, QStringLiteral("modeName"),
                                     textFrom(record, QStringLiteral("productionMode"),
                                              QStringLiteral("production")));
    const QString imageOrigin = trimmedText(record, QStringLiteral("imageOrigin"),
                                            QStringLiteral("unknown"));
    const QString verdict = record.contains(QStringLiteral("verdict"))
            ? normalizedVerdict(record) : textFrom(record, QStringLiteral("verdict"),
                                                   QStringLiteral("UNKNOWN")).toUpper();
    const QString payload = jsonText(record.contains(QStringLiteral("payload"))
                                     ? record.value(QStringLiteral("payload"))
                                     : QVariantMap{});

    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(R"SQL(
INSERT INTO workpieces
    (record_id, run_id, job_id, item_id, camera_id, source, idempotency_key,
     template_id, template_version, template_checksum, dynamic_fields,
     calibration_version, calibration_fingerprint, calibration_stamps,
     serial_number, batch_number, machine_name, station_name,
     recipe_name, recipe_version, product_code, operator_id, operator_name,
     status, verdict, ok, mode, image_origin, started_at, finished_at,
     total_points, ok_points, ng_points, aborted, abort_reason, rework_of,
     retest_of, lineage_root_id, payload, revision, updated_at)
VALUES
    (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?)
ON CONFLICT(record_id) DO UPDATE SET
    run_id = CASE WHEN workpieces.run_id = '' THEN excluded.run_id ELSE workpieces.run_id END,
    job_id = CASE WHEN excluded.job_id <> '' THEN excluded.job_id ELSE workpieces.job_id END,
    item_id = CASE WHEN excluded.item_id <> '' THEN excluded.item_id ELSE workpieces.item_id END,
    camera_id = CASE WHEN excluded.camera_id <> '' THEN excluded.camera_id
                     ELSE workpieces.camera_id END,
    source = CASE WHEN excluded.source <> '' THEN excluded.source ELSE workpieces.source END,
    idempotency_key = CASE WHEN excluded.idempotency_key <> ''
                           THEN excluded.idempotency_key ELSE workpieces.idempotency_key END,
    template_checksum = CASE WHEN trim(workpieces.template_checksum) = ''
                                  AND excluded.template_id = workpieces.template_id
                                  AND excluded.template_version = workpieces.template_version
                             THEN excluded.template_checksum
                             ELSE workpieces.template_checksum END,
    dynamic_fields = excluded.dynamic_fields,
    calibration_version = CASE WHEN excluded.calibration_version <> ''
                               THEN excluded.calibration_version
                               ELSE workpieces.calibration_version END,
    calibration_fingerprint = CASE WHEN excluded.calibration_fingerprint <> ''
                                   THEN excluded.calibration_fingerprint
                                   ELSE workpieces.calibration_fingerprint END,
    calibration_stamps = CASE WHEN excluded.calibration_stamps <> '[]'
                              THEN excluded.calibration_stamps
                              ELSE workpieces.calibration_stamps END,
    serial_number = CASE WHEN excluded.serial_number <> '' THEN excluded.serial_number
                         ELSE workpieces.serial_number END,
    batch_number = CASE WHEN excluded.batch_number <> '' THEN excluded.batch_number
                        ELSE workpieces.batch_number END,
    machine_name = CASE WHEN excluded.machine_name <> '' THEN excluded.machine_name
                        ELSE workpieces.machine_name END,
    station_name = CASE WHEN excluded.station_name <> '' THEN excluded.station_name
                        ELSE workpieces.station_name END,
    recipe_name = CASE WHEN excluded.recipe_name <> '' THEN excluded.recipe_name
                       ELSE workpieces.recipe_name END,
    recipe_version = CASE WHEN excluded.recipe_version <> '' THEN excluded.recipe_version
                          ELSE workpieces.recipe_version END,
    product_code = CASE WHEN excluded.product_code <> '' THEN excluded.product_code
                        ELSE workpieces.product_code END,
    operator_id = CASE WHEN excluded.operator_id <> '' THEN excluded.operator_id
                       ELSE workpieces.operator_id END,
    operator_name = CASE WHEN excluded.operator_name <> '' THEN excluded.operator_name
                         ELSE workpieces.operator_name END,
    mode = CASE WHEN excluded.mode <> '' THEN excluded.mode ELSE workpieces.mode END,
    image_origin = CASE WHEN excluded.image_origin <> '' THEN excluded.image_origin
                        ELSE workpieces.image_origin END,
    status = CASE WHEN workpieces.status IN ('completed', 'aborted') THEN workpieces.status
                  WHEN excluded.status = 'started' THEN workpieces.status
                  ELSE excluded.status END,
    verdict = CASE WHEN excluded.verdict IN ('OK', 'NG') THEN excluded.verdict
                   ELSE workpieces.verdict END,
    ok = CASE WHEN excluded.ok IS NOT NULL THEN excluded.ok ELSE workpieces.ok END,
    lineage_root_id = CASE WHEN excluded.lineage_root_id <> ''
                                AND excluded.lineage_root_id <> excluded.record_id
                           THEN excluded.lineage_root_id
                           ELSE workpieces.lineage_root_id END,
    revision = workpieces.revision + 1,
    payload = CASE WHEN excluded.payload <> '{}' THEN excluded.payload ELSE workpieces.payload END,
    updated_at = excluded.updated_at
)SQL"));
    query.addBindValue(resolvedRecordId);
    query.addBindValue(resolvedRunId);
    query.addBindValue(textFrom(record, QStringLiteral("jobId"), resolvedRunId));
    query.addBindValue(textFrom(record, QStringLiteral("itemId"),
                                serialNumber));
    query.addBindValue(textFrom(record, QStringLiteral("cameraId")));
    query.addBindValue(textFrom(record, QStringLiteral("source"),
                                textFrom(record, QStringLiteral("imageOrigin"),
                                         QStringLiteral("device"))));
    query.addBindValue(textFrom(record, QStringLiteral("idempotencyKey")));
    query.addBindValue(textFrom(record, QStringLiteral("templateId"),
                                QStringLiteral("default.workstation")));
    query.addBindValue(qMax(1, record.value(QStringLiteral("templateVersion"), 1).toInt()));
    query.addBindValue(textFrom(record, QStringLiteral("templateChecksum")));
    query.addBindValue(jsonText(record.value(QStringLiteral("dynamicFields"))));
    query.addBindValue(textFrom(record, QStringLiteral("calibrationVersion")));
    query.addBindValue(textFrom(record, QStringLiteral("calibrationFingerprint")));
    query.addBindValue(jsonText(record.contains(QStringLiteral("calibrationStamps"))
                                ? record.value(QStringLiteral("calibrationStamps"))
                                : QVariantList{}));
    query.addBindValue(serialNumber);
    query.addBindValue(batchNumber);
    query.addBindValue(textFrom(record, QStringLiteral("machineName")));
    query.addBindValue(textFrom(record, QStringLiteral("stationName")));
    query.addBindValue(textFrom(record, QStringLiteral("recipeName")));
    query.addBindValue(textFrom(record, QStringLiteral("recipeVersion")));
    query.addBindValue(textFrom(record, QStringLiteral("productCode")));
    query.addBindValue(textFrom(record, QStringLiteral("operatorId")));
    query.addBindValue(textFrom(record, QStringLiteral("operatorName")));
    query.addBindValue(status);
    query.addBindValue(verdict);
    query.addBindValue(record.contains(QStringLiteral("ok"))
                       ? QVariant(record.value(QStringLiteral("ok")).toBool() ? 1 : 0)
                       : QVariant());
    query.addBindValue(mode);
    query.addBindValue(imageOrigin);
    query.addBindValue(startedAt);
    query.addBindValue(trimmedText(record, QStringLiteral("finishedAt")));
    query.addBindValue(record.value(QStringLiteral("totalPoints"), 0));
    query.addBindValue(record.value(QStringLiteral("okPoints"), 0));
    query.addBindValue(record.value(QStringLiteral("ngPoints"), 0));
    query.addBindValue(record.value(QStringLiteral("aborted")).toBool() ? 1 : 0);
    query.addBindValue(textFrom(record, QStringLiteral("abortReason")));
    query.addBindValue(reworkOf);
    query.addBindValue(textFrom(record, QStringLiteral("retestOf")));
    query.addBindValue(lineageRoot);
    query.addBindValue(payload);
    query.addBindValue(nowIso());
    if (!query.exec()) {
        qWarning().noquote() << "dispatch CSV query failed:" << query.lastError().text();
        if (error)
            *error = query.lastError().text().trimmed();
        return false;
    }
    if (!storeDynamicFields(resolvedRecordId,
                            textFrom(record, QStringLiteral("templateId"),
                                     QStringLiteral("default.workstation")),
                            qMax(1, record.value(QStringLiteral("templateVersion"), 1).toInt()),
                            record.contains(QStringLiteral("_allFields"))
                                    ? record.value(QStringLiteral("_allFields")).toMap()
                                    : record.value(QStringLiteral("dynamicFields")).toMap(),
                            error))
        return false;
    return true;
}

bool ProductionJournal::upsertInspection(const QVariantMap &record, QString *recordId,
                                         QString *inspectionId, QString *error)
{
    const QString runId = trimmedText(record, QStringLiteral("runId"));
    if (runId.isEmpty()) {
        if (error)
            *error = QStringLiteral("检测记录缺少 runId");
        return false;
    }
    if (recordId)
        *recordId = trimmedText(record, QStringLiteral("recordId"), runId);

    const QString pointId = textFrom(record, QStringLiteral("pointId"));
    const int pointIndex = record.value(QStringLiteral("pointIndex"), -1).toInt();
    const QString measuredAt = trimmedText(record, QStringLiteral("measuredAt"),
                                           trimmedText(record, QStringLiteral("startedAt"), nowIso()));
    QString resolvedInspectionId = trimmedText(record, QStringLiteral("inspectionId"));
    if (resolvedInspectionId.isEmpty())
        resolvedInspectionId = trimmedText(record, QStringLiteral("eventId"));
    if (resolvedInspectionId.isEmpty()) {
        const QByteArray identity = QStringLiteral("%1|%2|%3|%4")
                .arg(runId, pointId, QString::number(pointIndex), measuredAt).toUtf8();
        resolvedInspectionId = QStringLiteral("auto-")
                + QString::fromLatin1(QCryptographicHash::hash(
                    identity, QCryptographicHash::Sha256).toHex().left(32));
    }
    if (inspectionId)
        *inspectionId = resolvedInspectionId;

    QVariantMap seed = record;
    seed.insert(QStringLiteral("modeName"),
                textFrom(record, QStringLiteral("productionMode"),
                         textFrom(record, QStringLiteral("modeName"),
                                  QStringLiteral("production"))));
    seed.insert(QStringLiteral("imageOrigin"),
                textFrom(record, QStringLiteral("imageOrigin"),
                         QStringLiteral("unknown")));
    QString unusedRecordId;
    if (!upsertWorkpieceFromRun(seed, &unusedRecordId, error))
        return false;
    if (recordId)
        *recordId = unusedRecordId;

    const QString verdict = normalizedVerdict(record);
    const bool ok = !recordIsBad(record);
    const QString imagePath = trimmedText(record, QStringLiteral("imagePath"));
    const QString originalImagePath =
            trimmedText(record, QStringLiteral("originalImagePath"));
    const QString overlayImagePath =
            trimmedText(record, QStringLiteral("overlayImagePath"));
    const QString imageOrigin = textFrom(record, QStringLiteral("imageOrigin"),
                                         QStringLiteral("unknown"));
    const QString mode = textFrom(record, QStringLiteral("productionMode"),
                                  textFrom(record, QStringLiteral("modeName"),
                                           QStringLiteral("production")));

    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(R"SQL(
INSERT INTO inspections
    (inspection_id, record_id, run_id, machine_name, station_name, recipe_name,
     recipe_version, product_code, serial_number, batch_number, point_id,
     point_index, x_mm, y_mm, z_mm, verdict, ok, error_message, image_path,
     original_image_path, overlay_image_path, image_origin, mode,
     calibration_version, calibration_fingerprint, calibration_stamps,
     measured_at, payload)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(inspection_id) DO UPDATE SET
    verdict = excluded.verdict,
    ok = excluded.ok,
    error_message = excluded.error_message,
    image_path = CASE WHEN excluded.image_path <> '' THEN excluded.image_path
                      ELSE inspections.image_path END,
    original_image_path = CASE WHEN excluded.original_image_path <> ''
                               THEN excluded.original_image_path
                               ELSE inspections.original_image_path END,
    overlay_image_path = CASE WHEN excluded.overlay_image_path <> ''
                              THEN excluded.overlay_image_path
                              ELSE inspections.overlay_image_path END,
    image_origin = excluded.image_origin,
    calibration_version = CASE WHEN excluded.calibration_version <> ''
                               THEN excluded.calibration_version
                               ELSE inspections.calibration_version END,
    calibration_fingerprint = CASE WHEN excluded.calibration_fingerprint <> ''
                                   THEN excluded.calibration_fingerprint
                                   ELSE inspections.calibration_fingerprint END,
    calibration_stamps = CASE WHEN excluded.calibration_stamps <> '[]'
                              THEN excluded.calibration_stamps
                              ELSE inspections.calibration_stamps END,
    payload = excluded.payload
)SQL"));
    query.addBindValue(resolvedInspectionId);
    query.addBindValue(recordId ? *recordId : runId);
    query.addBindValue(runId);
    query.addBindValue(textFrom(record, QStringLiteral("machineName")));
    query.addBindValue(textFrom(record, QStringLiteral("stationName")));
    query.addBindValue(textFrom(record, QStringLiteral("recipeName")));
    query.addBindValue(textFrom(record, QStringLiteral("recipeVersion")));
    query.addBindValue(textFrom(record, QStringLiteral("productCode")));
    query.addBindValue(textFrom(record, QStringLiteral("serialNumber")));
    query.addBindValue(textFrom(record, QStringLiteral("batchNumber")));
    query.addBindValue(pointId);
    query.addBindValue(pointIndex >= 0 ? QVariant(pointIndex) : QVariant());
    query.addBindValue(record.value(QStringLiteral("x")));
    query.addBindValue(record.value(QStringLiteral("y")));
    query.addBindValue(record.value(QStringLiteral("z")));
    query.addBindValue(verdict);
    query.addBindValue(ok ? 1 : 0);
    query.addBindValue(textFrom(record, QStringLiteral("error")));
    query.addBindValue(imagePath);
    query.addBindValue(originalImagePath);
    query.addBindValue(overlayImagePath);
    query.addBindValue(imageOrigin);
    query.addBindValue(mode);
    query.addBindValue(textFrom(record, QStringLiteral("calibrationVersion")));
    query.addBindValue(textFrom(record, QStringLiteral("calibrationFingerprint")));
    query.addBindValue(jsonText(record.contains(QStringLiteral("calibrationStamps"))
                                ? record.value(QStringLiteral("calibrationStamps"))
                                : QVariantList{}));
    query.addBindValue(measuredAt);
    query.addBindValue(jsonText(record.value(QStringLiteral("payload"))));
    if (!query.exec()) {
        if (error)
            *error = query.lastError().text().trimmed();
        return false;
    }

    QSqlQuery update(m_database);
    update.prepare(QStringLiteral(R"SQL(
UPDATE workpieces
SET
    serial_number = CASE WHEN ? <> '' THEN ? ELSE serial_number END,
    batch_number = CASE WHEN ? <> '' THEN ? ELSE batch_number END,
    machine_name = CASE WHEN ? <> '' THEN ? ELSE machine_name END,
    station_name = CASE WHEN ? <> '' THEN ? ELSE station_name END,
    recipe_name = CASE WHEN ? <> '' THEN ? ELSE recipe_name END,
    recipe_version = CASE WHEN ? <> '' THEN ? ELSE recipe_version END,
    product_code = CASE WHEN ? <> '' THEN ? ELSE product_code END,
    mode = CASE WHEN ? <> '' THEN ? ELSE mode END,
    image_origin = CASE WHEN ? <> '' THEN ? ELSE image_origin END,
    inspected_at = CASE WHEN inspected_at = '' THEN ? ELSE inspected_at END,
    status = CASE WHEN status IN ('completed', 'aborted') THEN status ELSE 'inspected' END,
    verdict = CASE WHEN status IN ('completed', 'aborted') THEN verdict
                   WHEN verdict = 'NG' OR ? = 'NG' THEN 'NG' ELSE 'OK' END,
    ok = CASE WHEN status IN ('completed', 'aborted') THEN ok ELSE ? END,
    total_points = (SELECT COUNT(*) FROM inspections WHERE record_id = ?),
    ok_points = (SELECT COUNT(*) FROM inspections WHERE record_id = ? AND ok = 1),
    ng_points = (SELECT COUNT(*) FROM inspections WHERE record_id = ? AND ok = 0),
    revision = revision + 1,
    updated_at = ?
WHERE record_id = ?
)SQL"));
    const QStringList identityValues{
        textFrom(record, QStringLiteral("serialNumber")),
        textFrom(record, QStringLiteral("batchNumber")),
        textFrom(record, QStringLiteral("machineName")),
        textFrom(record, QStringLiteral("stationName")),
        textFrom(record, QStringLiteral("recipeName")),
        textFrom(record, QStringLiteral("recipeVersion")),
        textFrom(record, QStringLiteral("productCode"))
    };
    for (const QString &value : identityValues) {
        update.addBindValue(value);
        update.addBindValue(value);
    }
    update.addBindValue(mode);
    update.addBindValue(mode);
    update.addBindValue(imageOrigin);
    update.addBindValue(imageOrigin);
    update.addBindValue(measuredAt);
    update.addBindValue(verdict);
    update.addBindValue(ok ? 1 : 0);
    const QString targetRecordId = recordId ? *recordId : runId;
    update.addBindValue(targetRecordId);
    update.addBindValue(targetRecordId);
    update.addBindValue(targetRecordId);
    update.addBindValue(nowIso());
    update.addBindValue(targetRecordId);
    if (!update.exec()) {
        if (error)
            *error = update.lastError().text().trimmed();
        return false;
    }
    return true;
}

bool ProductionJournal::finalizeWorkpiece(const QVariantMap &record, QString *error)
{
    QString recordId = trimmedText(record, QStringLiteral("recordId"));
    const QString runId = trimmedText(record, QStringLiteral("runId"),
                                      recordId);
    if (recordId.isEmpty())
        recordId = runId;
    if (recordId.isEmpty() || runId.isEmpty()) {
        if (error)
            *error = QStringLiteral("完成记录缺少 runId/recordId");
        return false;
    }

    QSqlQuery existing(m_database);
    existing.prepare(QStringLiteral(
        "SELECT record_id, status, started_at, verdict, ok, revision "
        "FROM workpieces WHERE record_id = ? OR run_id = ? LIMIT 2"));
    existing.addBindValue(recordId);
    existing.addBindValue(runId);
    if (!existing.exec()) {
        if (error)
            *error = existing.lastError().text().trimmed();
        return false;
    }
    QString storedRecordId;
    while (existing.next()) {
        const QString candidate = existing.value(0).toString();
        const QString candidateRun = candidate == recordId ? runId : recordId;
        Q_UNUSED(candidateRun);
        if (candidate == recordId) {
            storedRecordId = candidate;
            break;
        }
        if (storedRecordId.isEmpty())
            storedRecordId = candidate;
    }
    if (storedRecordId.isEmpty()) {
        QVariantMap seed = record;
        seed.insert(QStringLiteral("status"), QStringLiteral("started"));
        QString created;
        if (!upsertWorkpieceFromRun(seed, &created, error))
            return false;
        storedRecordId = created;
        existing.prepare(QStringLiteral(
            "SELECT record_id, status, started_at, verdict, ok, revision "
            "FROM workpieces WHERE record_id = ?"));
        existing.addBindValue(storedRecordId);
        if (!existing.exec() || !existing.next()) {
            if (error)
                *error = existing.lastError().text().trimmed();
            return false;
        }
    } else {
        existing.prepare(QStringLiteral(
            "SELECT record_id, status, started_at, verdict, ok, revision "
            "FROM workpieces WHERE record_id = ?"));
        existing.addBindValue(storedRecordId);
        if (!existing.exec() || !existing.next()) {
            if (error)
                *error = existing.lastError().text().trimmed();
            return false;
        }
    }
    recordId = storedRecordId;
    const QString previousStatus = existing.value(1).toString();
    const QString startedAt = trimmedText(record, QStringLiteral("startedAt"),
                                          existing.value(2).toString());
    if (previousStatus == QLatin1String("completed")
            || previousStatus == QLatin1String("aborted"))
        return true;

    int totalPoints = 0;
    int okPoints = 0;
    int ngPoints = 0;
    QSqlQuery counts(m_database);
    counts.prepare(QStringLiteral(R"SQL(
SELECT COUNT(*), COALESCE(SUM(CASE WHEN ok = 1 THEN 1 ELSE 0 END), 0),
       COALESCE(SUM(CASE WHEN ok = 0 THEN 1 ELSE 0 END), 0)
FROM inspections WHERE record_id = ?
)SQL"));
    counts.addBindValue(recordId);
    if (counts.exec() && counts.next()) {
        totalPoints = counts.value(0).toInt();
        okPoints = counts.value(1).toInt();
        ngPoints = counts.value(2).toInt();
    }
    if (record.contains(QStringLiteral("totalPoints")))
        totalPoints = qMax(0, record.value(QStringLiteral("totalPoints")).toInt());
    if (record.contains(QStringLiteral("okPoints")))
        okPoints = qMax(0, record.value(QStringLiteral("okPoints")).toInt());
    if (record.contains(QStringLiteral("ngPoints")))
        ngPoints = qMax(0, record.value(QStringLiteral("ngPoints")).toInt());

    const bool aborted = record.value(QStringLiteral("aborted")).toBool();
    const bool success = record.contains(QStringLiteral("success"))
            ? record.value(QStringLiteral("success")).toBool()
            : (!aborted && ngPoints == 0);
    const QString verdict = aborted && ngPoints == 0
            ? QStringLiteral("UNKNOWN") : (success ? QStringLiteral("OK")
                                                   : QStringLiteral("NG"));
    const QString finishedAt = trimmedText(record, QStringLiteral("finishedAt"), nowIso());
    const QDateTime started = QDateTime::fromString(startedAt, Qt::ISODateWithMs);
    const QDateTime finished = QDateTime::fromString(finishedAt, Qt::ISODateWithMs);
    const qint64 cycleMs = started.isValid() && finished.isValid()
            ? qMax<qint64>(0, started.msecsTo(finished)) : -1;

    QSqlQuery update(m_database);
    update.prepare(QStringLiteral(R"SQL(
UPDATE workpieces SET
    status = ?, verdict = ?, ok = ?, finished_at = ?, total_points = ?,
    ok_points = ?, ng_points = ?, cycle_ms = ?, success = ?, aborted = ?,
    abort_reason = CASE WHEN ? <> '' THEN ? ELSE abort_reason END,
    serial_number = CASE WHEN ? <> '' THEN ? ELSE serial_number END,
    batch_number = CASE WHEN ? <> '' THEN ? ELSE batch_number END,
    recipe_version = CASE WHEN ? <> '' THEN ? ELSE recipe_version END,
    template_checksum = CASE WHEN trim(template_checksum) = ''
                                  AND ? = template_id AND ? = template_version
                             THEN ? ELSE template_checksum END,
    calibration_version = CASE WHEN ? <> '' THEN ? ELSE calibration_version END,
    calibration_fingerprint = CASE WHEN ? <> '' THEN ?
                                   ELSE calibration_fingerprint END,
    calibration_stamps = CASE WHEN ? <> '[]' THEN ? ELSE calibration_stamps END,
    dynamic_fields = CASE WHEN ? <> '{}' THEN ? ELSE dynamic_fields END,
    payload = CASE WHEN ? <> '{}' THEN ? ELSE payload END,
    revision = revision + 1,
    updated_at = ?
WHERE record_id = ?
)SQL"));
    update.addBindValue(aborted ? QStringLiteral("aborted") : QStringLiteral("completed"));
    update.addBindValue(verdict);
    update.addBindValue(success ? 1 : 0);
    update.addBindValue(finishedAt);
    update.addBindValue(totalPoints);
    update.addBindValue(okPoints);
    update.addBindValue(ngPoints);
    update.addBindValue(cycleMs >= 0 ? QVariant(cycleMs) : QVariant());
    update.addBindValue(success ? 1 : 0);
    update.addBindValue(aborted ? 1 : 0);
    const QString abortReason = textFrom(record, QStringLiteral("abortReason"));
    update.addBindValue(abortReason);
    update.addBindValue(abortReason);
    const QString serialNumber = textFrom(record, QStringLiteral("serialNumber"));
    update.addBindValue(serialNumber);
    update.addBindValue(serialNumber);
    const QString batchNumber = textFrom(record, QStringLiteral("batchNumber"));
    update.addBindValue(batchNumber);
    update.addBindValue(batchNumber);
    const QString recipeVersion = textFrom(record, QStringLiteral("recipeVersion"));
    update.addBindValue(recipeVersion);
    update.addBindValue(recipeVersion);
    const QString templateId = textFrom(record, QStringLiteral("templateId"),
                                        QStringLiteral("default.workstation"));
    const int templateVersionValue =
            qMax(1, record.value(QStringLiteral("templateVersion"), 1).toInt());
    update.addBindValue(templateId);
    update.addBindValue(templateVersionValue);
    update.addBindValue(textFrom(record, QStringLiteral("templateChecksum")));
    const QString calibrationVersion =
            textFrom(record, QStringLiteral("calibrationVersion"));
    update.addBindValue(calibrationVersion);
    update.addBindValue(calibrationVersion);
    const QString calibrationFingerprint =
            textFrom(record, QStringLiteral("calibrationFingerprint"));
    update.addBindValue(calibrationFingerprint);
    update.addBindValue(calibrationFingerprint);
    const QString calibrationStampsJson =
            jsonText(record.contains(QStringLiteral("calibrationStamps"))
                     ? record.value(QStringLiteral("calibrationStamps"))
                     : QVariantList{});
    update.addBindValue(calibrationStampsJson);
    update.addBindValue(calibrationStampsJson);
    const QString dynamicFieldsJson =
            jsonText(record.value(QStringLiteral("dynamicFields")));
    update.addBindValue(dynamicFieldsJson);
    update.addBindValue(dynamicFieldsJson);
    const QString payload = jsonText(record.value(QStringLiteral("payload")));
    update.addBindValue(payload);
    update.addBindValue(payload);
    update.addBindValue(nowIso());
    update.addBindValue(recordId);
    if (!update.exec()) {
        if (error)
            *error = update.lastError().text().trimmed();
        return false;
    }
    if (!storeDynamicFields(
                recordId, templateId, templateVersionValue,
                record.contains(QStringLiteral("_allFields"))
                        ? record.value(QStringLiteral("_allFields")).toMap()
                        : record.value(QStringLiteral("dynamicFields")).toMap(),
                error))
        return false;
    return true;
}

bool ProductionJournal::storeLog(const QVariantMap &record, QString *error)
{
    const QString level = textFrom(record, QStringLiteral("level"),
                                   QStringLiteral("info")).toLower();
    const QString eventId = textFrom(record, QStringLiteral("eventId"),
                                     QUuid::createUuid().toString(QUuid::WithoutBraces));
    const QString occurredAt = textFrom(record, QStringLiteral("timestamp"), nowIso());
    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(R"SQL(
INSERT OR IGNORE INTO production_logs
    (event_id, occurred_at, log_level, source, message, run_id, payload)
VALUES (?, ?, ?, ?, ?, ?, ?)
)SQL"));
    query.addBindValue(eventId);
    query.addBindValue(occurredAt);
    query.addBindValue(level);
    query.addBindValue(textFrom(record, QStringLiteral("source")));
    query.addBindValue(textFrom(record, QStringLiteral("message")));
    query.addBindValue(textFrom(record, QStringLiteral("runId")));
    query.addBindValue(jsonText(record.value(QStringLiteral("context"))));
    if (!query.exec()) {
        if (error)
            *error = query.lastError().text().trimmed();
        return false;
    }
    if (level != QLatin1String("error") && level != QLatin1String("critical"))
        return true;

    query.prepare(QStringLiteral(R"SQL(
INSERT OR IGNORE INTO production_errors
    (event_id, occurred_at, source, error_code, message, run_id, payload)
VALUES (?, ?, ?, ?, ?, ?, ?)
)SQL"));
    query.addBindValue(eventId);
    query.addBindValue(occurredAt);
    query.addBindValue(textFrom(record, QStringLiteral("source")));
    query.addBindValue(textFrom(record, QStringLiteral("errorCode")));
    query.addBindValue(textFrom(record, QStringLiteral("message")));
    query.addBindValue(textFrom(record, QStringLiteral("runId")));
    query.addBindValue(jsonText(record.value(QStringLiteral("context"))));
    if (!query.exec()) {
        if (error)
            *error = query.lastError().text().trimmed();
        return false;
    }
    return true;
}

bool ProductionJournal::registerTemplate(const QString &templateId, int version,
                                         const QString &name,
                                         const QVariantMap &schema, QString *error)
{
    if (error)
        error->clear();
    if (!isOpen()) {
        if (error)
            *error = QStringLiteral("本地生产数据账本尚未打开");
        return false;
    }
    const QString normalizedId = templateId.trimmed();
    if (!QRegularExpression(QStringLiteral("^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$"))
                 .match(normalizedId).hasMatch()
            || version < 1 || name.trimmed().isEmpty()) {
        if (error)
            *error = QStringLiteral("记录模板标识只能包含字母、数字、点、下划线和连字符，"
                                    "且必须有名称和大于 0 的版本号");
        return false;
    }
    if (name.trimmed().size() > 200) {
        if (error)
            *error = QStringLiteral("记录模板名称不能超过 200 个字符");
        return false;
    }
    const QVariantList rawFields = schema.value(QStringLiteral("fields")).toList();
    if (rawFields.isEmpty() || rawFields.size() > 256) {
        if (error)
            *error = QStringLiteral("记录模板必须包含 1 到 256 个字段定义");
        return false;
    }

    static const QStringList kSupportedTypes{
        QStringLiteral("string"), QStringLiteral("number"), QStringLiteral("boolean"),
        QStringLiteral("datetime"), QStringLiteral("enum"), QStringLiteral("json")};
    QSet<QString> names;
    QSet<QString> standardColumns;
    QVariantList normalizedFields;
    auto strictInteger = [](const QVariant &value, int *result) {
        if (value.metaType().id() == QMetaType::Bool || !value.isValid())
            return false;
        bool ok = false;
        const double number = value.toDouble(&ok);
        if (!ok || !std::isfinite(number) || std::floor(number) != number)
            return false;
        if (number < std::numeric_limits<int>::min()
                || number > std::numeric_limits<int>::max())
            return false;
        if (result)
            *result = static_cast<int>(number);
        return true;
    };
    auto strictNumber = [](const QVariant &value, double *result) {
        const int id = value.metaType().id();
        if (id == QMetaType::Bool || id == QMetaType::QString
                || id == QMetaType::QVariantMap || id == QMetaType::QVariantList)
            return false;
        bool ok = false;
        const double number = value.toDouble(&ok);
        if (!ok || !std::isfinite(number))
            return false;
        if (result)
            *result = number;
        return true;
    };
    for (const QVariant &raw : rawFields) {
        if (raw.metaType().id() != QMetaType::QVariantMap) {
            if (error)
                *error = QStringLiteral("模板字段定义必须是对象");
            return false;
        }
        QVariantMap field = raw.toMap();
        const QString fieldName = field.value(QStringLiteral("name")).toString().trimmed();
        if (fieldName.isEmpty() || fieldName.size() > 128
                || names.contains(fieldName.toLower())) {
            if (error)
                *error = QStringLiteral("模板字段名必须非空、不超过 128 字符且忽略大小写唯一：%1")
                        .arg(fieldName);
            return false;
        }
        const QChar first = fieldName.at(0);
        if (!(first.isLetter() || first == QLatin1Char('_'))) {
            if (error)
                *error = QStringLiteral("模板字段名必须以字母或下划线开头：%1").arg(fieldName);
            return false;
        }
        for (int characterIndex = 1; characterIndex < fieldName.size(); ++characterIndex) {
            const QChar character = fieldName.at(characterIndex);
            if (!character.isLetterOrNumber() && character != QLatin1Char('_')
                    && character != QLatin1Char('-') && character != QLatin1Char('.')) {
                if (error)
                    *error = QStringLiteral("模板字段名含非法字符：%1").arg(fieldName);
                return false;
            }
        }
        const QString type = field.value(QStringLiteral("type"),
                                         QStringLiteral("string")).toString().trimmed().toLower();
        if (!kSupportedTypes.contains(type)) {
            if (error)
                *error = QStringLiteral("字段 %1 使用了不支持的类型 %2").arg(fieldName, type);
            return false;
        }

        const QString standard = field.value(QStringLiteral("standard"))
                .toString().trimmed();
        const QString standardColumn = standard.isEmpty()
                ? QString() : standardColumnForField(standard);
        if (!standard.isEmpty() && standardColumn.isEmpty()) {
            if (error)
                *error = QStringLiteral("字段 %1 映射了不存在的标准列 %2")
                        .arg(fieldName, standard);
            return false;
        }
        if (!standardColumn.isEmpty()) {
            if (standardColumns.contains(standardColumn)) {
                if (error)
                    *error = QStringLiteral("多个字段重复映射标准列 %1")
                            .arg(standardColumn);
                return false;
            }
            if (type != QLatin1String("string") && type != QLatin1String("enum")) {
                if (error)
                    *error = QStringLiteral("映射到标准列的字段 %1 只能是 string 或 enum")
                            .arg(fieldName);
                return false;
            }
            standardColumns.insert(standardColumn);
        }

        bool required = false;
        bool queryable = true;
        bool sensitive = false;
        if ((field.contains(QStringLiteral("required"))
             && !strictBoolean(field.value(QStringLiteral("required")), &required))
                || (field.contains(QStringLiteral("queryable"))
                    && !strictBoolean(field.value(QStringLiteral("queryable")), &queryable))
                || (field.contains(QStringLiteral("sensitive"))
                    && !strictBoolean(field.value(QStringLiteral("sensitive")), &sensitive))) {
            if (error)
                *error = QStringLiteral("字段 %1 的 required/queryable/sensitive 必须是布尔值")
                        .arg(fieldName);
            return false;
        }

        field.insert(QStringLiteral("name"), fieldName);
        field.insert(QStringLiteral("type"), type);
        field.insert(QStringLiteral("standard"), standard);
        field.insert(QStringLiteral("unit"),
                     field.value(QStringLiteral("unit")).toString().trimmed());
        field.insert(QStringLiteral("required"), required);
        field.insert(QStringLiteral("queryable"), queryable);
        field.insert(QStringLiteral("sensitive"), sensitive);
        if (!sensitive) {
            field.remove(QStringLiteral("sensitiveRoles"));
        } else if (field.contains(QStringLiteral("sensitiveRoles"))) {
            const QVariant rawSensitiveRoles =
                    field.value(QStringLiteral("sensitiveRoles"));
            const int rawRolesType = rawSensitiveRoles.metaType().id();
            if (rawRolesType != QMetaType::QVariantList
                    && rawRolesType != QMetaType::QStringList) {
                if (error)
                    *error = QStringLiteral("字段 %1 的 sensitiveRoles 必须是角色名列表")
                            .arg(fieldName);
                return false;
            }
            QVariantList rawRoles;
            if (rawRolesType == QMetaType::QStringList) {
                const QStringList roles = rawSensitiveRoles.toStringList();
                for (const QString &role : roles)
                    rawRoles.append(role);
            } else {
                rawRoles = rawSensitiveRoles.toList();
            }
            const QStringList allowedRoles = AuthManager::knownRolePolicyNames();
            QStringList sensitiveRoles;
            for (const QVariant &rawRole : rawRoles) {
                if (rawRole.metaType().id() != QMetaType::QString) {
                    if (error)
                        *error = QStringLiteral("字段 %1 的 sensitiveRoles 必须是角色名列表")
                                .arg(fieldName);
                    return false;
                }
                const QString role = rawRole.toString().trimmed().toLower();
                if (role.isEmpty())
                    continue;
                if (!allowedRoles.contains(role)) {
                    if (error)
                        *error = QStringLiteral("字段 %1 的 sensitiveRoles 含未知角色 %2")
                                .arg(fieldName, role);
                    return false;
                }
                if (!sensitiveRoles.contains(role))
                    sensitiveRoles.append(role);
            }
            sensitiveRoles.sort();
            if (sensitiveRoles.isEmpty())
                field.remove(QStringLiteral("sensitiveRoles"));
            else
                field.insert(QStringLiteral("sensitiveRoles"), sensitiveRoles);
        }
        const QString retentionPolicy = field.value(
            QStringLiteral("retentionPolicy"), QStringLiteral("record"))
                .toString().trimmed();
        if (retentionPolicy.isEmpty() || retentionPolicy.size() > 64) {
            if (error)
                *error = QStringLiteral("字段 %1 的 retentionPolicy 无效").arg(fieldName);
            return false;
        }
        field.insert(QStringLiteral("retentionPolicy"), retentionPolicy);

        if (type == QLatin1String("number")) {
            if (field.contains(QStringLiteral("precision"))) {
                int precision = 0;
                if (!strictInteger(field.value(QStringLiteral("precision")), &precision)
                        || precision < 0 || precision > 12) {
                    if (error)
                        *error = QStringLiteral("数值字段 %1 的 precision 必须是 0 到 12 的整数")
                                .arg(fieldName);
                    return false;
                }
                field.insert(QStringLiteral("precision"), precision);
            }
            bool hasMinimum = false;
            bool hasMaximum = false;
            bool hasTarget = false;
            double minimum = 0.0;
            double maximum = 0.0;
            double target = 0.0;
            const QVariant rawMinimum = field.contains(QStringLiteral("minimum"))
                    ? field.value(QStringLiteral("minimum")) : field.value(QStringLiteral("min"));
            const QVariant rawMaximum = field.contains(QStringLiteral("maximum"))
                    ? field.value(QStringLiteral("maximum")) : field.value(QStringLiteral("max"));
            if (rawMinimum.isValid()) {
                if (!strictNumber(rawMinimum, &minimum)) {
                    if (error)
                        *error = QStringLiteral("数值字段 %1 的 minimum 必须是有限数值")
                                .arg(fieldName);
                    return false;
                }
                hasMinimum = true;
            }
            if (rawMaximum.isValid()) {
                if (!strictNumber(rawMaximum, &maximum)) {
                    if (error)
                        *error = QStringLiteral("数值字段 %1 的 maximum 必须是有限数值")
                                .arg(fieldName);
                    return false;
                }
                hasMaximum = true;
            }
            if (hasMinimum && hasMaximum && minimum > maximum) {
                if (error)
                    *error = QStringLiteral("数值字段 %1 的 minimum 不能大于 maximum")
                            .arg(fieldName);
                return false;
            }
            if (hasMinimum)
                field.insert(QStringLiteral("minimum"), minimum);
            else
                field.remove(QStringLiteral("minimum"));
            if (hasMaximum)
                field.insert(QStringLiteral("maximum"), maximum);
            else
                field.remove(QStringLiteral("maximum"));
            field.remove(QStringLiteral("min"));
            field.remove(QStringLiteral("max"));
            if (field.contains(QStringLiteral("target"))) {
                if (!strictNumber(field.value(QStringLiteral("target")), &target)
                        || (hasMinimum && target < minimum)
                        || (hasMaximum && target > maximum)) {
                    if (error)
                        *error = QStringLiteral("数值字段 %1 的目标值必须在规格上下限之间")
                                .arg(fieldName);
                    return false;
                }
                hasTarget = true;
                field.insert(QStringLiteral("target"), target);
            }
            Q_UNUSED(hasTarget);
        } else if (type == QLatin1String("string")) {
            int minLength = -1;
            int maxLength = -1;
            if (field.contains(QStringLiteral("minLength"))) {
                if (!strictInteger(field.value(QStringLiteral("minLength")), &minLength)
                        || minLength < 0 || minLength > 1000000) {
                    if (error)
                        *error = QStringLiteral("字符串字段 %1 的 minLength 无效").arg(fieldName);
                    return false;
                }
                field.insert(QStringLiteral("minLength"), minLength);
            }
            if (field.contains(QStringLiteral("maxLength"))) {
                if (!strictInteger(field.value(QStringLiteral("maxLength")), &maxLength)
                        || maxLength < 0 || maxLength > 1000000) {
                    if (error)
                        *error = QStringLiteral("字符串字段 %1 的 maxLength 无效").arg(fieldName);
                    return false;
                }
                field.insert(QStringLiteral("maxLength"), maxLength);
            }
            if (minLength >= 0 && maxLength >= 0 && minLength > maxLength) {
                if (error)
                    *error = QStringLiteral("字符串字段 %1 的 minLength 不能大于 maxLength")
                            .arg(fieldName);
                return false;
            }
            if (field.contains(QStringLiteral("pattern"))) {
                const QString pattern = field.value(QStringLiteral("pattern")).toString();
                const QRegularExpression expression(pattern);
                if (pattern.size() > 512 || !expression.isValid()) {
                    if (error)
                        *error = QStringLiteral("字符串字段 %1 的正则表达式无效")
                                .arg(fieldName);
                    return false;
                }
                field.insert(QStringLiteral("pattern"), pattern);
            }
        } else if (type == QLatin1String("enum")) {
            const QVariantList rawChoices = field.value(QStringLiteral("enum")).toList();
            if (rawChoices.isEmpty() || rawChoices.size() > 256) {
                if (error)
                    *error = QStringLiteral("枚举字段 %1 必须定义 1 到 256 个 enum 值")
                            .arg(fieldName);
                return false;
            }
            QStringList enumValues;
            QSet<QString> seenChoices;
            for (const QVariant &entry : rawChoices) {
                if (entry.metaType().id() == QMetaType::QVariantMap
                        || entry.metaType().id() == QMetaType::QVariantList) {
                    if (error)
                        *error = QStringLiteral("枚举字段 %1 的 enum 值必须是标量")
                                .arg(fieldName);
                    return false;
                }
                const QString choice = entry.toString();
                if (choice.isEmpty() || seenChoices.contains(choice)) {
                    if (error)
                        *error = QStringLiteral("枚举字段 %1 的 enum 值不能为空或重复")
                                .arg(fieldName);
                    return false;
                }
                seenChoices.insert(choice);
                enumValues.append(choice);
            }
            field.insert(QStringLiteral("enum"), enumValues);
        } else if (type == QLatin1String("datetime")) {
            for (const QString &bound : {QStringLiteral("minimum"),
                                         QStringLiteral("maximum")}) {
                if (!field.contains(bound))
                    continue;
                const QString text = field.value(bound).toString().trimmed();
                QDateTime parsed = QDateTime::fromString(text, Qt::ISODateWithMs);
                if (!parsed.isValid())
                    parsed = QDateTime::fromString(text, Qt::ISODate);
                if (!parsed.isValid()) {
                    if (error)
                        *error = QStringLiteral("日期时间字段 %1 的 %2 无效")
                                .arg(fieldName, bound);
                    return false;
                }
                if (parsed.timeSpec() == Qt::LocalTime)
                    parsed = parsed.toUTC();
                field.insert(bound, parsed.toUTC().toString(Qt::ISODateWithMs));
            }
            if (field.contains(QStringLiteral("minimum"))
                    && field.contains(QStringLiteral("maximum"))
                    && field.value(QStringLiteral("minimum")).toString()
                        > field.value(QStringLiteral("maximum")).toString()) {
                if (error)
                    *error = QStringLiteral("日期时间字段 %1 的 minimum 不能晚于 maximum")
                            .arg(fieldName);
                return false;
            }
        }

        if (field.contains(QStringLiteral("default"))
                && !field.value(QStringLiteral("default")).isNull()) {
            QVariant defaultValue;
            if (!normalizeTemplateFieldValue(
                        field, field.value(QStringLiteral("default")), &defaultValue,
                        error, QStringLiteral("%1 默认值").arg(fieldName))) {
                return false;
            }
            field.insert(QStringLiteral("default"), defaultValue);
        } else {
            field.remove(QStringLiteral("default"));
        }

        names.insert(fieldName.toLower());
        normalizedFields.append(field);
    }

    QVariantMap normalizedSchema = schema;
    normalizedSchema.insert(QStringLiteral("fields"), normalizedFields);
    const QString schemaJson = QString::fromUtf8(QJsonDocument(
        QJsonObject::fromVariantMap(normalizedSchema)).toJson(QJsonDocument::Compact));
    if (schemaJson.toUtf8().size() > 262144) {
        if (error)
            *error = QStringLiteral("记录模板 schema 超过 256 KB 上限");
        return false;
    }
    const QString checksum = QString::fromLatin1(QCryptographicHash::hash(
        schemaJson.toUtf8(), QCryptographicHash::Sha256).toHex());

    QSqlQuery existing(m_database);
    existing.prepare(QStringLiteral(
        "SELECT checksum FROM record_templates WHERE template_id = ? AND version = ?"));
    existing.addBindValue(normalizedId);
    existing.addBindValue(version);
    if (existing.exec() && existing.next()) {
        if (existing.value(0).toString() == checksum)
            return true;
        if (error)
            *error = QStringLiteral("模板 %1 v%2 已发布且不可修改，请发布新版本")
                    .arg(normalizedId).arg(version);
        return false;
    }

    QSqlQuery insert(m_database);
    insert.prepare(QStringLiteral(R"SQL(
INSERT INTO record_templates
    (template_id, version, name, schema_json, checksum, built_in, created_at)
VALUES (?, ?, ?, ?, ?, ?, ?)
)SQL"));
    insert.addBindValue(normalizedId);
    insert.addBindValue(version);
    insert.addBindValue(name.trimmed());
    insert.addBindValue(schemaJson);
    insert.addBindValue(checksum);
    insert.addBindValue(normalizedId.startsWith(QStringLiteral("default.")) ? 1 : 0);
    insert.addBindValue(nowIso());
    if (!insert.exec()) {
        if (error)
            *error = insert.lastError().text().trimmed();
        return false;
    }
    return true;
}

bool ProductionJournal::registerQualitySpec(const QVariantMap &spec, QString *error)
{
    if (error)
        error->clear();
    if (!isOpen()) {
        if (error)
            *error = QStringLiteral("本地生产数据账本尚未打开");
        return false;
    }
    const QString specId = recordTextFromMap(
        spec, {QStringLiteral("specId"), QStringLiteral("spec_id"),
               QStringLiteral("qualitySpecId")});
    const int version = spec.value(QStringLiteral("version"),
                                   spec.value(QStringLiteral("specVersion"), 0)).toInt();
    const QString recipeId = recordTextFromMap(
        spec, {QStringLiteral("recipeId"), QStringLiteral("recipe_id"),
               QStringLiteral("recipeName")});
    const QString recipeVersion = recordTextFromMap(
        spec, {QStringLiteral("recipeVersion"), QStringLiteral("recipe_version")});
    const QString productCode = recordTextFromMap(
        spec, {QStringLiteral("productCode"), QStringLiteral("product_code")});
    const QString stationName = recordTextFromMap(
        spec, {QStringLiteral("stationName"), QStringLiteral("station_name")});
    QString name = recordTextFromMap(spec, {QStringLiteral("name")});
    if (name.isEmpty())
        name = specId;
    if (specId.isEmpty() || version < 1) {
        if (error)
            *error = QStringLiteral("质量规格必须有非空标识和大于 0 的版本号");
        return false;
    }
    if (recipeId.isEmpty() && productCode.isEmpty()) {
        if (error)
            *error = QStringLiteral("质量规格至少需要指定配方标识或产品料号");
        return false;
    }

    const QVariant rawMetrics = spec.contains(QStringLiteral("metrics"))
            ? spec.value(QStringLiteral("metrics"))
            : spec.value(QStringLiteral("items"));
    const QVariantList metrics = normalizedQualityMetrics(rawMetrics, error);
    if (metrics.isEmpty())
        return false;
    const QVariant decodedMetadata = spec.contains(QStringLiteral("metadata"))
            ? decodedJsonValue(spec.value(QStringLiteral("metadata")))
            : QVariant(QVariantMap{});
    if (decodedMetadata.metaType().id() != QMetaType::QVariantMap) {
        if (error)
            *error = QStringLiteral("质量规格扩展配置 metadata 必须为 JSON 对象");
        return false;
    }
    const QVariantMap metadata = decodedMetadata.toMap();
    const QString checksum = qualitySpecChecksum(
        specId, version, name, recipeId, recipeVersion, productCode,
        stationName, metrics, metadata);

    QSqlQuery existing(m_database);
    existing.prepare(QStringLiteral(
        "SELECT checksum FROM quality_specs WHERE spec_id = ? AND version = ?"));
    existing.addBindValue(specId);
    existing.addBindValue(version);
    if (existing.exec() && existing.next()) {
        if (existing.value(0).toString() == checksum)
            return true;
        if (error) {
            *error = QStringLiteral("质量规格 %1 v%2 已发布且不可修改，请发布新版本")
                    .arg(specId).arg(version);
        }
        return false;
    }

    QSqlQuery insert(m_database);
    insert.prepare(QStringLiteral(R"SQL(
INSERT INTO quality_specs
    (spec_id, version, name, recipe_id, recipe_version, product_code,
     station_name, metrics_json, metadata_json, checksum, created_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
)SQL"));
    insert.addBindValue(nonNullText(specId));
    insert.addBindValue(version);
    insert.addBindValue(nonNullText(name));
    insert.addBindValue(nonNullText(recipeId));
    insert.addBindValue(nonNullText(recipeVersion));
    insert.addBindValue(nonNullText(productCode));
    insert.addBindValue(nonNullText(stationName));
    insert.addBindValue(jsonText(metrics));
    insert.addBindValue(jsonText(metadata));
    insert.addBindValue(checksum);
    insert.addBindValue(nowIso());
    if (!insert.exec()) {
        if (error)
            *error = insert.lastError().text().trimmed();
        return false;
    }
    return true;
}

int ProductionJournal::nextQualitySpecVersion(const QString &specId) const
{
    if (!isOpen())
        return 0;
    const QString normalized = specId.trimmed();
    if (normalized.isEmpty())
        return 1;
    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(
        "SELECT COALESCE(MAX(version), 0) FROM quality_specs WHERE spec_id = ?"));
    query.addBindValue(normalized);
    if (!query.exec() || !query.next())
        return 0;
    return query.value(0).toInt() + 1;
}

QVariantMap ProductionJournal::queryTemplateDataset(const QString &templateId, int version,
                                                    bool *ok, QString *error) const
{
    QVariantMap result{
        {QStringLiteral("dataset"), QStringLiteral("recordTemplates")},
        {QStringLiteral("columns"),
         QStringList{QStringLiteral("template_id"), QStringLiteral("version"),
                     QStringLiteral("name"), QStringLiteral("schema_json"),
                     QStringLiteral("checksum"), QStringLiteral("built_in"),
                     QStringLiteral("created_at")}},
        {QStringLiteral("rows"), QVariantList{}},
        {QStringLiteral("total"), 0},
        {QStringLiteral("page"), 1},
        {QStringLiteral("pageSize"), 100},
        {QStringLiteral("local"), true}
    };
    if (!isOpen()) {
        if (ok)
            *ok = false;
        if (error)
            *error = QStringLiteral("本地生产数据账本不可用");
        return result;
    }
    QSqlQuery query(m_database);
    QString sql = QStringLiteral(
        "SELECT template_id, version, name, schema_json, checksum, built_in, created_at "
        "FROM record_templates");
    QStringList clauses;
    if (!templateId.trimmed().isEmpty()) {
        clauses.append(QStringLiteral("template_id = ?"));
    }
    if (version > 0) {
        clauses.append(QStringLiteral("version = ?"));
    }
    if (!clauses.isEmpty())
        sql += QStringLiteral(" WHERE ") + clauses.join(QStringLiteral(" AND "));
    sql += QStringLiteral(" ORDER BY template_id ASC, version DESC");
    query.prepare(sql);
    if (!templateId.trimmed().isEmpty())
        query.addBindValue(templateId.trimmed());
    if (version > 0)
        query.addBindValue(version);
    if (!query.exec()) {
        if (ok)
            *ok = false;
        if (error)
            *error = query.lastError().text().trimmed();
        return result;
    }
    QVariantList rows;
    while (query.next()) {
        rows.append(QVariantMap{
            {QStringLiteral("template_id"), query.value(0).toString()},
            {QStringLiteral("version"), query.value(1).toInt()},
            {QStringLiteral("name"), query.value(2).toString()},
            {QStringLiteral("schema"), decodedJsonValue(query.value(3))},
            {QStringLiteral("schema_json"), query.value(3).toString()},
            {QStringLiteral("checksum"), query.value(4).toString()},
            {QStringLiteral("built_in"), query.value(5).toInt() != 0},
            {QStringLiteral("created_at"), query.value(6).toString()}
        });
    }
    result.insert(QStringLiteral("rows"), rows);
    result.insert(QStringLiteral("total"), rows.size());
    if (ok)
        *ok = true;
    return result;
}

QVariantMap ProductionJournal::templates(bool *ok, QString *error) const
{
    if (error)
        error->clear();
    return queryTemplateDataset({}, 0, ok, error);
}

QVariantMap ProductionJournal::templateVersion(const QString &templateId, int version,
                                               bool *ok, QString *error) const
{
    if (error)
        error->clear();
    const QVariantMap result = queryTemplateDataset(templateId, version, ok, error);
    const QVariantList rows = result.value(QStringLiteral("rows")).toList();
    return rows.isEmpty() ? QVariantMap{} : rows.first().toMap();
}

QVariantMap ProductionJournal::queryQualitySpecDataset(const QVariantMap &options,
                                                       bool *ok, QString *error) const
{
    QVariantMap result{
        {QStringLiteral("dataset"), QStringLiteral("qualitySpecs")},
        {QStringLiteral("columns"),
         QStringList{QStringLiteral("spec_id"), QStringLiteral("version"),
                     QStringLiteral("name"), QStringLiteral("recipe_id"),
                     QStringLiteral("recipe_version"), QStringLiteral("product_code"),
                     QStringLiteral("station_name"), QStringLiteral("metrics_count"),
                     QStringLiteral("checksum"), QStringLiteral("created_at")}},
        {QStringLiteral("rows"), QVariantList{}},
        {QStringLiteral("total"), 0},
        {QStringLiteral("page"), 1},
        {QStringLiteral("pageSize"), 100},
        {QStringLiteral("local"), true}
    };
    if (!isOpen()) {
        if (ok)
            *ok = false;
        if (error)
            *error = QStringLiteral("本地生产数据账本不可用");
        return result;
    }
    QList<QualitySpecRecord> specs;
    if (!loadQualitySpecRecords(m_database, &specs, error)) {
        if (ok)
            *ok = false;
        return result;
    }
    const QString specId =
            options.value(QStringLiteral("specId")).toString().trimmed();
    const int version = options.contains(QStringLiteral("specVersion"))
            ? options.value(QStringLiteral("specVersion")).toInt()
            : options.value(QStringLiteral("version"), 0).toInt();
    const QString recipeId = options.value(QStringLiteral("recipeId")).toString().trimmed();
    const QString recipeVersion =
            options.value(QStringLiteral("recipeVersion")).toString().trimmed();
    const QString productCode =
            options.value(QStringLiteral("productCode")).toString().trimmed();
    const QString stationName =
            options.value(QStringLiteral("stationName")).toString().trimmed();
    QVariantList rows;
    for (const QualitySpecRecord &spec : specs) {
        if (!specId.isEmpty() && spec.specId != specId)
            continue;
        if (version > 0 && spec.version != version)
            continue;
        if (!recipeId.isEmpty() && spec.recipeId != recipeId)
            continue;
        if (!recipeVersion.isEmpty() && spec.recipeVersion != recipeVersion)
            continue;
        if (!productCode.isEmpty() && spec.productCode != productCode)
            continue;
        if (!stationName.isEmpty() && spec.stationName != stationName)
            continue;
        rows.append(qualitySpecRecordMap(spec));
    }
    result.insert(QStringLiteral("rows"), rows);
    result.insert(QStringLiteral("total"), rows.size());
    if (ok)
        *ok = true;
    return result;
}

QVariantMap ProductionJournal::queryQualityTrend(const QVariantMap &options,
                                                 bool *ok, QString *error) const
{
    QVariantMap result{
        {QStringLiteral("dataset"), QStringLiteral("qualityTrend")},
        {QStringLiteral("groups"), QVariantList{}},
        {QStringLiteral("alerts"), QVariantList{}},
        {QStringLiteral("summary"),
         QVariantMap{{QStringLiteral("group_count"), 0},
                     {QStringLiteral("measurement_count"), 0},
                     {QStringLiteral("alert_count"), 0}}},
        {QStringLiteral("truncated"), false},
        {QStringLiteral("local"), true}
    };
    if (!isOpen()) {
        if (ok)
            *ok = false;
        if (error)
            *error = QStringLiteral("本地生产数据账本不可用");
        return result;
    }
    QList<QualitySpecRecord> specs;
    if (!loadQualitySpecRecords(m_database, &specs, error)) {
        if (ok)
            *ok = false;
        return result;
    }

    QString where = QStringLiteral(" WHERE 1=1");
    QVariantList binds;
    appendTextConstraint(where, binds, QStringLiteral("station_name"), options,
                         QStringLiteral("stationName"));
    appendTextConstraint(where, binds, QStringLiteral("recipe_name"), options,
                         QStringLiteral("recipeName"));
    appendTextConstraint(where, binds, QStringLiteral("recipe_version"), options,
                         QStringLiteral("recipeVersion"));
    appendTextConstraint(where, binds, QStringLiteral("product_code"), options,
                         QStringLiteral("productCode"));
    appendTimeConstraints(where, binds, QStringLiteral("measured_at"), options);

    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(
        "SELECT inspection_id, record_id, run_id, station_name, recipe_name, "
        "recipe_version, product_code, point_id, measured_at, ok, payload "
        "FROM inspections%1 ORDER BY measured_at ASC, id ASC LIMIT 20001")
                      .arg(where));
    for (const QVariant &value : binds)
        query.addBindValue(value);
    if (!query.exec()) {
        if (ok)
            *ok = false;
        if (error)
            *error = query.lastError().text().trimmed();
        return result;
    }

    struct QualityAccumulator {
        QString key;
        QString productCode;
        QString specId;
        int specVersion{0};
        QString specName;
        QString recipeName;
        QString recipeVersion;
        QString stationName;
        QString metricId;
        QString metricName;
        QString unit;
        bool hasLowerSpec{false};
        bool hasUpperSpec{false};
        double lowerSpec{0.0};
        double upperSpec{0.0};
        bool hasTarget{false};
        double target{0.0};
        QVariantList points;
        QList<double> values;
        QVariantList alerts;
    };
    QMap<QString, QualityAccumulator> groups;
    QVariantList allAlerts;
    int rowCount = 0;
    while (query.next()) {
        ++rowCount;
        if (rowCount > 20000)
            break;
        const QString inspectionId = query.value(0).toString();
        const QString recordId = query.value(1).toString();
        const QString runId = query.value(2).toString();
        const QString stationName = query.value(3).toString();
        const QString recipeName = query.value(4).toString();
        const QString recipeVersion = query.value(5).toString();
        const QString productCode = query.value(6).toString();
        const QString pointId = query.value(7).toString();
        const QString measuredAt = query.value(8).toString();
        const bool inspectionOk = query.value(9).toInt() != 0;
        const QVariantMap payload = decodedJsonValue(query.value(10)).toMap();

        QVariant rawItems = payload.value(QStringLiteral("items"));
        if (!rawItems.isValid())
            rawItems = payload.value(QStringLiteral("measurements"));
        if (!rawItems.isValid())
            rawItems = payload.value(QStringLiteral("metrics"));
        const QVariantList items = decodedJsonValue(rawItems).toList();
        if (items.isEmpty())
            continue;

        const int specIndex = resolveQualitySpecIndex(
            specs, payload, recipeName, recipeVersion, productCode,
            stationName, options);
        const QualitySpecRecord *spec = specIndex >= 0 ? &specs.at(specIndex) : nullptr;
        const QString optionSpecId =
                options.value(QStringLiteral("specId")).toString().trimmed();
        if (!optionSpecId.isEmpty() && !spec)
            continue;
        const QString optionMetricId =
                options.value(QStringLiteral("metricId")).toString().trimmed();
        const QString optionMetricName =
                options.value(QStringLiteral("metricName")).toString().trimmed();
        const bool outOfSpecOnly = options.value(QStringLiteral("outOfSpecOnly")).toBool();

        for (const QVariant &rawItem : items) {
            const QVariantMap item = rawItem.toMap();
            if (item.isEmpty())
                continue;
            const QVariant rawValue = item.contains(QStringLiteral("value"))
                    ? item.value(QStringLiteral("value"))
                    : item.value(QStringLiteral("measuredValue"));
            bool numberOk = false;
            const double value = rawValue.toDouble(&numberOk);
            if (!numberOk || !std::isfinite(value))
                continue;

            QString metricId;
            QString metricName;
            QString unit;
            bool hasLowerSpec = false;
            bool hasUpperSpec = false;
            bool hasTarget = false;
            double lowerSpec = 0.0;
            double upperSpec = 0.0;
            double target = 0.0;
            if (spec) {
                QVariantMap metric;
                if (!metricForItem(spec->metrics, item, &metric))
                    continue;
                metricId = recordTextFromMap(metric, {QStringLiteral("id")});
                metricName = recordTextFromMap(metric, {QStringLiteral("name")});
                unit = recordTextFromMap(metric, {QStringLiteral("unit")});
                finiteNumberFromKeys(metric, {QStringLiteral("lowerSpecLimit")},
                                     &hasLowerSpec, &lowerSpec, nullptr, metricName);
                finiteNumberFromKeys(metric, {QStringLiteral("upperSpecLimit")},
                                     &hasUpperSpec, &upperSpec, nullptr, metricName);
                finiteNumberFromKeys(metric, {QStringLiteral("target")},
                                     &hasTarget, &target, nullptr, metricName);
            } else {
                metricId = recordTextFromMap(
                    item, {QStringLiteral("metricId"), QStringLiteral("id"),
                           QStringLiteral("key")});
                metricName = recordTextFromMap(
                    item, {QStringLiteral("name"), QStringLiteral("label")});
                if (metricId.isEmpty())
                    metricId = metricName;
                if (metricName.isEmpty())
                    metricName = metricId;
                unit = recordTextFromMap(item, {QStringLiteral("unit")});
            }
            if (metricId.isEmpty() || metricName.isEmpty())
                continue;
            if (!optionMetricId.isEmpty()
                    && normalizedComparisonKey(metricId)
                        != normalizedComparisonKey(optionMetricId))
                continue;
            if (!optionMetricName.isEmpty()
                    && normalizedComparisonKey(metricName)
                        != normalizedComparisonKey(optionMetricName))
                continue;

            const QString resolvedSpecId = spec ? spec->specId
                                                : (recipeName.isEmpty()
                                                   ? QStringLiteral("unconfigured")
                                                   : recipeName);
            const int resolvedSpecVersion = spec ? spec->version : 0;
            const QString metricKey = metricId.toLower();
            const QString groupKey = QStringList{
                productCode.trimmed(),
                resolvedSpecId.trimmed().toLower(),
                QString::number(resolvedSpecVersion),
                recipeName.trimmed().toLower(),
                recipeVersion.trimmed().toLower(),
                stationName.trimmed().toLower(),
                metricKey
            }.join(QChar(0x1f));
            auto groupIt = groups.find(groupKey);
            if (groupIt == groups.end()) {
                QualityAccumulator accumulator;
                accumulator.key = groupKey;
                accumulator.productCode = productCode;
                accumulator.specId = resolvedSpecId;
                accumulator.specVersion = resolvedSpecVersion;
                accumulator.specName = spec ? spec->name : QString();
                accumulator.recipeName = recipeName;
                accumulator.recipeVersion = recipeVersion;
                accumulator.stationName = stationName;
                accumulator.metricId = metricId;
                accumulator.metricName = metricName;
                accumulator.unit = unit;
                accumulator.hasLowerSpec = hasLowerSpec;
                accumulator.hasUpperSpec = hasUpperSpec;
                accumulator.lowerSpec = lowerSpec;
                accumulator.upperSpec = upperSpec;
                accumulator.hasTarget = hasTarget;
                accumulator.target = target;
                groupIt = groups.insert(groupKey, accumulator);
            }
            QualityAccumulator &group = groupIt.value();
            if (group.unit.isEmpty() && !unit.isEmpty())
                group.unit = unit;
            if (!spec && !unit.isEmpty())
                group.unit = unit;

            QString specSide;
            double violationLimit = 0.0;
            if (hasLowerSpec && value < lowerSpec) {
                specSide = QStringLiteral("below");
                violationLimit = lowerSpec;
            } else if (hasUpperSpec && value > upperSpec) {
                specSide = QStringLiteral("above");
                violationLimit = upperSpec;
            }
            const bool outOfSpec = !specSide.isEmpty();
            if (outOfSpecOnly && !outOfSpec)
                continue;
            const bool itemOk = item.contains(QStringLiteral("ok"))
                    ? item.value(QStringLiteral("ok")).toBool()
                    : inspectionOk;
            QVariantMap point{
                {QStringLiteral("value"), value},
                {QStringLiteral("timestamp"), measuredAt},
                {QStringLiteral("label"), measuredAt},
                {QStringLiteral("inspection_id"), inspectionId},
                {QStringLiteral("record_id"), recordId},
                {QStringLiteral("run_id"), runId},
                {QStringLiteral("point_id"), pointId},
                {QStringLiteral("station_name"), stationName},
                {QStringLiteral("recipe_name"), recipeName},
                {QStringLiteral("recipe_version"), recipeVersion},
                {QStringLiteral("product_code"), productCode},
                {QStringLiteral("spec_id"), resolvedSpecId},
                {QStringLiteral("spec_version"), resolvedSpecVersion},
                {QStringLiteral("metric_id"), metricId},
                {QStringLiteral("metric_name"), metricName},
                {QStringLiteral("unit"), unit},
                {QStringLiteral("out_of_spec"), outOfSpec},
                {QStringLiteral("spec_side"), specSide},
                {QStringLiteral("spec_limit"),
                 outOfSpec ? QVariant(violationLimit) : QVariant()},
                {QStringLiteral("ok"), itemOk && !outOfSpec}
            };
            group.points.append(point);
            group.values.append(value);
            if (outOfSpec) {
                const QString alertId = QStringLiteral("alert:%1:%2")
                        .arg(inspectionId, metricId);
                const QVariantMap alert{
                    {QStringLiteral("alert_id"), alertId},
                    {QStringLiteral("occurred_at"), measuredAt},
                    {QStringLiteral("measured_at"), measuredAt},
                    {QStringLiteral("product_code"), productCode},
                    {QStringLiteral("spec_id"), resolvedSpecId},
                    {QStringLiteral("spec_version"), resolvedSpecVersion},
                    {QStringLiteral("spec_name"), spec ? spec->name : QString()},
                    {QStringLiteral("station_name"), stationName},
                    {QStringLiteral("recipe_name"), recipeName},
                    {QStringLiteral("recipe_version"), recipeVersion},
                    {QStringLiteral("metric_id"), metricId},
                    {QStringLiteral("metric_name"), metricName},
                    {QStringLiteral("value"), value},
                    {QStringLiteral("unit"), unit},
                    {QStringLiteral("lower_spec_limit"),
                     hasLowerSpec ? QVariant(lowerSpec) : QVariant()},
                    {QStringLiteral("upper_spec_limit"),
                     hasUpperSpec ? QVariant(upperSpec) : QVariant()},
                    {QStringLiteral("side"), specSide},
                    {QStringLiteral("limit_value"), violationLimit},
                    {QStringLiteral("record_id"), recordId},
                    {QStringLiteral("run_id"), runId},
                    {QStringLiteral("point_id"), pointId},
                    {QStringLiteral("inspection_id"), inspectionId}
                };
                group.alerts.append(alert);
                allAlerts.append(alert);
            }
        }
    }

    QVariantList groupRows;
    int measurementCount = 0;
    for (auto it = groups.constBegin(); it != groups.constEnd(); ++it) {
        const QualityAccumulator &group = it.value();
        QVariantMap row = qualityStatistics(
            group.values, group.hasLowerSpec, group.lowerSpec,
            group.hasUpperSpec, group.upperSpec);
        row.insert(QStringLiteral("key"), group.key);
        row.insert(QStringLiteral("product_code"), group.productCode);
        row.insert(QStringLiteral("spec_id"), group.specId);
        row.insert(QStringLiteral("spec_version"), group.specVersion);
        row.insert(QStringLiteral("spec_name"), group.specName);
        row.insert(QStringLiteral("spec_configured"), !group.specName.isEmpty()
                                                       || group.specVersion > 0);
        row.insert(QStringLiteral("recipe_name"), group.recipeName);
        row.insert(QStringLiteral("recipe_version"), group.recipeVersion);
        row.insert(QStringLiteral("station_name"), group.stationName);
        row.insert(QStringLiteral("metric_id"), group.metricId);
        row.insert(QStringLiteral("metric_name"), group.metricName);
        row.insert(QStringLiteral("unit"), group.unit);
        row.insert(QStringLiteral("lower_spec_limit"),
                   group.hasLowerSpec ? QVariant(group.lowerSpec) : QVariant());
        row.insert(QStringLiteral("upper_spec_limit"),
                   group.hasUpperSpec ? QVariant(group.upperSpec) : QVariant());
        row.insert(QStringLiteral("target"),
                   group.hasTarget ? QVariant(group.target) : QVariant());
        row.insert(QStringLiteral("specification_out_count"), group.alerts.size());
        row.insert(QStringLiteral("points"), group.points);
        row.insert(QStringLiteral("alerts"), group.alerts);
        row.insert(QStringLiteral("capability_status"),
                   row.value(QStringLiteral("capability")).toMap()
                       .value(QStringLiteral("status")).toString());
        row.insert(QStringLiteral("capability_message"),
                   row.value(QStringLiteral("capability")).toMap()
                       .value(QStringLiteral("message")).toString());
        groupRows.append(row);
        measurementCount += group.values.size();
    }
    std::sort(groupRows.begin(), groupRows.end(),
              [](const QVariant &left, const QVariant &right) {
        const QVariantMap a = left.toMap();
        const QVariantMap b = right.toMap();
        const QStringList keys{
            QStringLiteral("product_code"), QStringLiteral("spec_id"),
            QStringLiteral("station_name"), QStringLiteral("metric_name")
        };
        for (const QString &key : keys) {
            const int comparison = a.value(key).toString().compare(
                b.value(key).toString(), Qt::CaseInsensitive);
            if (comparison != 0)
                return comparison < 0;
        }
        return a.value(QStringLiteral("spec_version")).toInt()
                < b.value(QStringLiteral("spec_version")).toInt();
    });
    std::sort(allAlerts.begin(), allAlerts.end(),
              [](const QVariant &left, const QVariant &right) {
        const QVariantMap a = left.toMap();
        const QVariantMap b = right.toMap();
        const QString aTime = a.value(QStringLiteral("occurred_at")).toString();
        const QString bTime = b.value(QStringLiteral("occurred_at")).toString();
        if (aTime != bTime)
            return aTime > bTime;
        return a.value(QStringLiteral("alert_id")).toString()
                < b.value(QStringLiteral("alert_id")).toString();
    });

    result.insert(QStringLiteral("groups"), groupRows);
    result.insert(QStringLiteral("alerts"), allAlerts);
    result.insert(QStringLiteral("truncated"), rowCount > 20000);
    result.insert(QStringLiteral("summary"), QVariantMap{
        {QStringLiteral("group_count"), groupRows.size()},
        {QStringLiteral("measurement_count"), measurementCount},
        {QStringLiteral("alert_count"), allAlerts.size()}
    });
    if (ok)
        *ok = true;
    return result;
}

QVariantMap ProductionJournal::queryQualityAlertDataset(const QVariantMap &options,
                                                        bool *ok, QString *error) const
{
    QVariantMap base = queryQualityTrend(options, ok, error);
    if (ok && !*ok)
        return base;
    QVariantList alerts = base.value(QStringLiteral("alerts")).toList();
    const QString side = options.value(QStringLiteral("side")).toString().trimmed().toLower();
    if (!side.isEmpty()) {
        QVariantList filtered;
        for (const QVariant &raw : std::as_const(alerts)) {
            const QVariantMap row = raw.toMap();
            if (row.value(QStringLiteral("side")).toString().toLower() == side)
                filtered.append(row);
        }
        alerts = filtered;
    }
    const bool ascending =
            options.value(QStringLiteral("sortOrder"), QStringLiteral("desc"))
                    .toString().toLower() == QLatin1String("asc");
    if (ascending)
        std::reverse(alerts.begin(), alerts.end());
    const int page = positiveBounded(options, QStringLiteral("page"), 1, 100000000);
    const int pageSize = positiveBounded(options, QStringLiteral("pageSize"), 50, 500);
    const int total = alerts.size();
    QVariantList rows;
    const int start = (page - 1) * pageSize;
    for (int index = start; index < total && index < start + pageSize; ++index)
        rows.append(alerts.at(index));
    const QStringList columns{
        QStringLiteral("occurred_at"), QStringLiteral("product_code"),
        QStringLiteral("spec_id"), QStringLiteral("spec_version"),
        QStringLiteral("station_name"), QStringLiteral("recipe_name"),
        QStringLiteral("recipe_version"), QStringLiteral("metric_name"),
        QStringLiteral("value"), QStringLiteral("unit"),
        QStringLiteral("lower_spec_limit"), QStringLiteral("upper_spec_limit"),
        QStringLiteral("side"), QStringLiteral("limit_value"),
        QStringLiteral("record_id"), QStringLiteral("run_id"),
        QStringLiteral("point_id")
    };
    return {
        {QStringLiteral("dataset"), QStringLiteral("qualityAlerts")},
        {QStringLiteral("columns"), columns},
        {QStringLiteral("rows"), rows},
        {QStringLiteral("total"), total},
        {QStringLiteral("page"), page},
        {QStringLiteral("pageSize"), pageSize},
        {QStringLiteral("timestampColumn"), QStringLiteral("occurred_at")},
        {QStringLiteral("sortField"), QStringLiteral("occurred_at")},
        {QStringLiteral("sortOrder"), ascending ? QStringLiteral("asc")
                                                : QStringLiteral("desc")},
        {QStringLiteral("summary"), QVariantMap{
            {QStringLiteral("alert_count"), total},
            {QStringLiteral("out_of_spec_count"), total}
        }},
        {QStringLiteral("local"), true}
    };
}

bool ProductionJournal::applyTemplate(const QVariantMap &record, const QString &recordId,
                                      QString *templateId, int *templateVersion,
                                      QVariantMap *dynamicFields,
                                      QVariantMap *standardFields,
                                      QString *templateChecksum, QString *error)
{
    auto fail = [error](const QString &message) {
        if (error)
            *error = message;
        return false;
    };
    const QString declaredId = record.value(QStringLiteral("templateId"))
            .toString().trimmed();
    bool hasDeclaredVersion = record.contains(QStringLiteral("templateVersion"))
            && !record.value(QStringLiteral("templateVersion")).isNull();
    bool declaredVersionOk = false;
    int declaredVersion = 0;
    if (hasDeclaredVersion) {
        const QVariant rawVersion = record.value(QStringLiteral("templateVersion"));
        if (rawVersion.metaType().id() != QMetaType::QString
                || !rawVersion.toString().trimmed().isEmpty()) {
            declaredVersion = rawVersion.toInt(&declaredVersionOk);
        }
        if (!declaredVersionOk || declaredVersion < 1)
            return fail(QStringLiteral("templateVersion 必须是大于 0 的整数"));
    }
    const bool hasDeclaredBinding = !declaredId.isEmpty() || hasDeclaredVersion;
    if (hasDeclaredBinding && (declaredId.isEmpty() || !hasDeclaredVersion))
        return fail(QStringLiteral("记录模板必须同时提供 templateId 与 templateVersion"));

    QString existingId;
    int existingVersion = 0;
    QString existingChecksum;
    QString existingDynamicJson;
    bool recordExists = false;
    if (isOpen() && !recordId.trimmed().isEmpty()) {
        QSqlQuery existing(m_database);
        existing.prepare(QStringLiteral(
            "SELECT template_id, template_version, template_checksum, dynamic_fields "
            "FROM workpieces WHERE record_id = ?"));
        existing.addBindValue(recordId.trimmed());
        if (!existing.exec())
            return fail(existing.lastError().text().trimmed());
        if (existing.next()) {
            recordExists = true;
            existingId = existing.value(0).toString().trimmed();
            existingVersion = existing.value(1).toInt();
            existingChecksum = existing.value(2).toString().trimmed();
            existingDynamicJson = existing.value(3).toString();
        }
    }

    QString resolvedId;
    int resolvedVersion = 0;
    if (recordExists) {
        resolvedId = existingId.isEmpty() ? QStringLiteral("default.workstation") : existingId;
        resolvedVersion = existingVersion > 0 ? existingVersion : 1;
        if (hasDeclaredBinding
                && (declaredId != resolvedId || declaredVersion != resolvedVersion)) {
            return fail(QStringLiteral("记录 %1 已锁定模板 %2 v%3，不能切换为 %4 v%5")
                        .arg(recordId, resolvedId).arg(resolvedVersion)
                        .arg(declaredId).arg(declaredVersion));
        }
    } else if (hasDeclaredBinding) {
        resolvedId = declaredId;
        resolvedVersion = declaredVersion;
    } else {
        resolvedId = QStringLiteral("default.workstation");
        resolvedVersion = 1;
    }

    const QVariantMap selected = this->templateVersion(
        resolvedId, resolvedVersion, nullptr, nullptr);
    if (selected.isEmpty()) {
        return fail(QStringLiteral("记录模板 %1 v%2 不存在")
                    .arg(resolvedId).arg(resolvedVersion));
    }
    const QString checksum = selected.value(QStringLiteral("checksum")).toString().trimmed();
    if (recordExists && !existingChecksum.isEmpty()
            && !checksum.isEmpty() && existingChecksum != checksum) {
        return fail(QStringLiteral("记录 %1 的模板校验和与已发布模板不一致")
                    .arg(recordId));
    }

    const QVariantList fields = selected.value(QStringLiteral("schema")).toMap()
            .value(QStringLiteral("fields")).toList();
    QSet<QString> recognizedNames;
    for (const QVariant &raw : fields) {
        const QVariantMap definition = raw.toMap();
        recognizedNames.insert(definition.value(QStringLiteral("name"))
                               .toString().trimmed().toLower());
        const QString standard = definition.value(QStringLiteral("standard"))
                .toString().trimmed();
        if (!standard.isEmpty()) {
            recognizedNames.insert(standard.toLower());
            const QString column = standardColumnForField(standard);
            if (!column.isEmpty())
                recognizedNames.insert(column.toLower());
        }
    }
    const QVariantMap suppliedFields = record.value(QStringLiteral("fields")).toMap();
    const QVariantMap suppliedDynamic =
            record.value(QStringLiteral("dynamicFields")).toMap();
    auto validateSuppliedNames = [&recognizedNames, &fail](const QVariantMap &supplied,
                                                           const QString &source) {
        for (auto it = supplied.constBegin(); it != supplied.constEnd(); ++it) {
            if (!recognizedNames.contains(it.key().trimmed().toLower())) {
                return fail(QStringLiteral("%1 包含模板未定义字段：%2")
                            .arg(source, it.key()));
            }
        }
        return true;
    };
    if (!validateSuppliedNames(suppliedFields, QStringLiteral("fields"))
            || !validateSuppliedNames(suppliedDynamic,
                                      QStringLiteral("dynamicFields")))
        return false;

    QVariantMap input;
    if (recordExists) {
        QSqlQuery savedFields(m_database);
        savedFields.prepare(QStringLiteral(
            "SELECT field_name, field_type, text_value, number_value, bool_value "
            "FROM record_field_values WHERE record_id = ?"));
        savedFields.addBindValue(recordId.trimmed());
        if (!savedFields.exec())
            return fail(savedFields.lastError().text().trimmed());
        while (savedFields.next()) {
            const QString name = savedFields.value(0).toString();
            const QString type = savedFields.value(1).toString();
            QVariant value;
            if (type == QLatin1String("number") && !savedFields.value(3).isNull())
                value = savedFields.value(3);
            else if (type == QLatin1String("boolean") && !savedFields.value(4).isNull())
                value = savedFields.value(4).toInt() != 0;
            else if (type == QLatin1String("json"))
                value = decodedJsonValue(savedFields.value(2));
            else
                value = savedFields.value(2).toString();
            input.insert(name, value);
        }
        if (input.isEmpty()) {
            const QVariantMap saved = decodedJsonValue(existingDynamicJson).toMap();
            for (auto it = saved.constBegin(); it != saved.constEnd(); ++it) {
                if (recognizedNames.contains(it.key().trimmed().toLower()))
                    input.insert(it.key(), it.value());
            }
        }
    }
    for (auto it = suppliedFields.constBegin(); it != suppliedFields.constEnd(); ++it)
        input.insert(it.key(), it.value());
    for (auto it = suppliedDynamic.constBegin(); it != suppliedDynamic.constEnd(); ++it)
        input.insert(it.key(), it.value());

    auto lookupInput = [&input](const QStringList &keys, QVariant *value) {
        for (const QString &key : keys) {
            if (key.isEmpty())
                continue;
            for (auto it = input.constBegin(); it != input.constEnd(); ++it) {
                if (it.key().compare(key, Qt::CaseInsensitive) == 0) {
                    if (value)
                        *value = it.value();
                    return true;
                }
            }
        }
        return false;
    };
    auto lookupRecord = [&record](const QStringList &keys, QVariant *value) {
        for (const QString &key : keys) {
            if (key.isEmpty())
                continue;
            for (auto it = record.constBegin(); it != record.constEnd(); ++it) {
                if (it.key().compare(key, Qt::CaseInsensitive) == 0) {
                    if (value)
                        *value = it.value();
                    return true;
                }
            }
        }
        return false;
    };
    auto isEmptyValue = [](const QVariant &value) {
        return !value.isValid() || value.isNull()
                || (value.metaType().id() == QMetaType::QString
                    && value.toString().trimmed().isEmpty())
                || (value.metaType().id() == QMetaType::QVariantList
                    && value.toList().isEmpty())
                || (value.metaType().id() == QMetaType::QVariantMap
                    && value.toMap().isEmpty());
    };

    QVariantMap extensions;
    QVariantMap standards;
    for (const QVariant &raw : fields) {
        const QVariantMap definition = raw.toMap();
        const QString name = definition.value(QStringLiteral("name")).toString();
        const QString standard = definition.value(QStringLiteral("standard")).toString();
        const QString standardColumn = standardColumnForField(standard);
        const QStringList aliases{
            name, standard, standardColumn,
            standard == QLatin1String("serialNumber")
                    ? QStringLiteral("serial_number") : QString(),
            standard == QLatin1String("batchNumber")
                    ? QStringLiteral("batch_number") : QString()
        };
        QVariant value;
        if (!lookupInput(aliases, &value))
            lookupRecord(aliases, &value);
        if (isEmptyValue(value)) {
            if (definition.contains(QStringLiteral("default"))
                    && !definition.value(QStringLiteral("default")).isNull()) {
                value = definition.value(QStringLiteral("default"));
            } else if (definition.value(QStringLiteral("required")).toBool()) {
                return fail(QStringLiteral("模板 %1 v%2 缺少必填字段：%3")
                            .arg(resolvedId).arg(resolvedVersion).arg(name));
            } else {
                continue;
            }
        }
        QVariant converted;
        if (!normalizeTemplateFieldValue(definition, value, &converted, error))
            return false;
        if (!standard.isEmpty())
            standards.insert(standard, converted);
        else
            extensions.insert(name, converted);
    }
    if (templateId)
        *templateId = resolvedId;
    if (templateVersion)
        *templateVersion = resolvedVersion;
    if (dynamicFields)
        *dynamicFields = extensions;
    if (standardFields)
        *standardFields = standards;
    if (templateChecksum)
        *templateChecksum = checksum;
    return true;
}

bool ProductionJournal::storeDynamicFields(const QString &recordId,
                                            const QString &templateId,
                                            int templateVersion,
                                            const QVariantMap &fields,
                                            QString *error)
{
    QSqlQuery clear(m_database);
    clear.prepare(QStringLiteral("DELETE FROM record_field_values WHERE record_id = ?"));
    clear.addBindValue(recordId);
    if (!clear.exec()) {
        if (error)
            *error = clear.lastError().text().trimmed();
        return false;
    }
    const QVariantMap selected = this->templateVersion(
        templateId, templateVersion, nullptr, nullptr);
    const QVariantList definitions = selected.value(QStringLiteral("schema")).toMap()
            .value(QStringLiteral("fields")).toList();
    QHash<QString, QVariantMap> fieldDefinitions;
    for (const QVariant &raw : definitions) {
        const QVariantMap definition = raw.toMap();
        fieldDefinitions.insert(definition.value(QStringLiteral("name")).toString(), definition);
    }

    for (auto it = fields.constBegin(); it != fields.constEnd(); ++it) {
        const QVariantMap definition = fieldDefinitions.value(it.key());
        const QString type = definition.value(QStringLiteral("type"),
                                              QStringLiteral("string")).toString();
        QSqlQuery insert(m_database);
        insert.prepare(QStringLiteral(R"SQL(
INSERT INTO record_field_values
    (record_id, field_name, field_type, text_value, number_value, bool_value,
     unit, queryable, sensitive)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(record_id, field_name) DO UPDATE SET
    field_type = excluded.field_type,
    text_value = excluded.text_value,
    number_value = excluded.number_value,
    bool_value = excluded.bool_value,
    unit = excluded.unit,
    queryable = excluded.queryable,
    sensitive = excluded.sensitive
)SQL"));
        insert.addBindValue(recordId);
        insert.addBindValue(it.key());
        insert.addBindValue(type);
        insert.addBindValue(type == QLatin1String("json") || type == QLatin1String("enum")
                            ? jsonText(it.value()) : it.value().toString());
        insert.addBindValue(type == QLatin1String("number") ? it.value().toDouble() : QVariant());
        insert.addBindValue(type == QLatin1String("boolean")
                            ? QVariant(it.value().toBool() ? 1 : 0) : QVariant());
        insert.addBindValue(definition.value(QStringLiteral("unit")).toString());
        insert.addBindValue(definition.value(QStringLiteral("queryable"), true).toBool() ? 1 : 0);
        insert.addBindValue(definition.value(QStringLiteral("sensitive")).toBool() ? 1 : 0);
        if (!insert.exec()) {
            if (error)
                *error = insert.lastError().text().trimmed();
            return false;
        }
    }
    return true;
}

QVariantMap ProductionJournal::snapshotWorkpiece(const QString &recordId) const
{
    if (!isOpen() || recordId.isEmpty())
        return {};
    QSqlQuery query(m_database);
    query.prepare(QStringLiteral("SELECT * FROM workpieces WHERE record_id = ?"));
    query.addBindValue(recordId);
    if (!query.exec() || !query.next())
        return {};
    QVariantMap result;
    const QSqlRecord record = query.record();
    for (int index = 0; index < record.count(); ++index) {
        const QString column = record.fieldName(index);
        result.insert(column, queryValueForColumn(column, query.value(index)));
    }
    result.insert(QStringLiteral("dynamicFields"),
                  decodedJsonValue(query.value(QStringLiteral("dynamic_fields"))));
    result.remove(QStringLiteral("dynamic_fields"));
    return result;
}

QVariantMap ProductionJournal::snapshotInspection(const QVariantMap &record) const
{
    const QString inspectionId = textFrom(record, QStringLiteral("_inspectionId"));
    if (!isOpen() || inspectionId.isEmpty())
        return {};
    QSqlQuery query(m_database);
    query.prepare(QStringLiteral("SELECT * FROM inspections WHERE inspection_id = ?"));
    query.addBindValue(inspectionId);
    if (!query.exec() || !query.next())
        return {};
    QVariantMap result;
    const QSqlRecord sqlRecord = query.record();
    for (int index = 0; index < sqlRecord.count(); ++index) {
        const QString column = sqlRecord.fieldName(index);
        result.insert(column, queryValueForColumn(column, query.value(index)));
    }
    return result;
}

QVariantList ProductionJournal::snapshotFieldValues(const QString &recordId) const
{
    if (!isOpen() || recordId.isEmpty())
        return {};
    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(
        "SELECT field_name, field_type, text_value, number_value, bool_value, "
        "unit, queryable, sensitive FROM record_field_values "
        "WHERE record_id = ? ORDER BY field_name"));
    query.addBindValue(recordId);
    if (!query.exec())
        return {};
    QVariantList rows;
    while (query.next()) {
        rows.append(QVariantMap{
            {QStringLiteral("field_name"), query.value(0).toString()},
            {QStringLiteral("field_type"), query.value(1).toString()},
            {QStringLiteral("text_value"), query.value(2).toString()},
            {QStringLiteral("number_value"),
             query.value(3).isNull() ? QVariant() : query.value(3)},
            {QStringLiteral("bool_value"),
             query.value(4).isNull() ? QVariant()
                                     : QVariant(query.value(4).toInt() != 0)},
            {QStringLiteral("unit"), query.value(5).toString()},
            {QStringLiteral("queryable"), query.value(6).toInt() != 0},
            {QStringLiteral("sensitive"), query.value(7).toInt() != 0}
        });
    }
    return rows;
}

QVariantList ProductionJournal::snapshotAttachments(const QString &recordId) const
{
    if (!isOpen() || recordId.isEmpty())
        return {};
    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(
        "SELECT attachment_id, record_id, kind, original_path, path, sha256, "
        "byte_size, captured_at, created_at, missing "
        "FROM attachments WHERE record_id = ? ORDER BY created_at"));
    query.addBindValue(recordId);
    if (!query.exec())
        return {};
    QVariantList rows;
    while (query.next()) {
        rows.append(QVariantMap{
            {QStringLiteral("attachment_id"), query.value(0).toString()},
            {QStringLiteral("record_id"), query.value(1).toString()},
            {QStringLiteral("kind"), query.value(2).toString()},
            {QStringLiteral("original_path"), query.value(3).toString()},
            {QStringLiteral("path"), query.value(4).toString()},
            {QStringLiteral("sha256"), query.value(5).toString()},
            {QStringLiteral("byte_size"), query.value(6).toLongLong()},
            {QStringLiteral("captured_at"), query.value(7).toString()},
            {QStringLiteral("created_at"), query.value(8).toString()},
            {QStringLiteral("missing"), query.value(9).toInt() != 0}
        });
    }
    return rows;
}

QVariantList ProductionJournal::snapshotRecordEvents(const QString &recordId) const
{
    if (!isOpen() || recordId.isEmpty())
        return {};
    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(
        "SELECT event_id, record_id, event_type, original_record_id, actor, "
        "occurred_at, payload FROM record_events WHERE record_id = ? "
        "ORDER BY occurred_at, rowid"));
    query.addBindValue(recordId);
    if (!query.exec())
        return {};
    QVariantList rows;
    while (query.next()) {
        rows.append(QVariantMap{
            {QStringLiteral("event_id"), query.value(0).toString()},
            {QStringLiteral("record_id"), query.value(1).toString()},
            {QStringLiteral("event_type"), query.value(2).toString()},
            {QStringLiteral("original_record_id"), query.value(3).toString()},
            {QStringLiteral("actor"), query.value(4).toString()},
            {QStringLiteral("occurred_at"), query.value(5).toString()},
            {QStringLiteral("payload"), decodedJsonValue(query.value(6))}
        });
    }
    return rows;
}

bool ProductionJournal::storeAttachments(const QVariantMap &record,
                                         const QString &recordId,
                                         QString *archivedPrimaryPath,
                                         QString *error)
{
    const QString policy = m_options.value(QStringLiteral("attachmentPolicy")).toString();
    if (policy == QLatin1String("off")
            || (policy == QLatin1String("ngOnly") && !recordIsBad(record))) {
        return true;
    }

    const QVariantMap payload = record.value(QStringLiteral("payload")).toMap();
    auto payloadPath = [&payload](const QString &key) {
        return payload.value(key).toString().trimmed();
    };
    const QString imagePath = textFrom(record, QStringLiteral("imagePath"),
                                       payloadPath(QStringLiteral("imagePath")));
    const QString originalPath = textFrom(
        record, QStringLiteral("originalImagePath"),
        payloadPath(QStringLiteral("originalImagePath")));
    const QString overlayPath = textFrom(
        record, QStringLiteral("overlayImagePath"),
        payloadPath(QStringLiteral("overlayImagePath")));
    QList<QPair<QString, QString>> candidates;
    if (!originalPath.isEmpty())
        candidates.append({QStringLiteral("original"), originalPath});
    if (!overlayPath.isEmpty())
        candidates.append({QStringLiteral("overlay"), overlayPath});
    if (!imagePath.isEmpty()
            && imagePath != originalPath && imagePath != overlayPath)
        candidates.append({QStringLiteral("result"), imagePath});

    QSet<QString> seen;
    for (const auto &candidate : candidates) {
        const QString kind = candidate.first;
        const QString sourcePath = resolvedLocalPath(candidate.second);
        const QString identity = recordId + QLatin1Char('|') + kind
                + QLatin1Char('|') + sourcePath;
        if (sourcePath.isEmpty() || seen.contains(identity))
            continue;
        seen.insert(identity);
        const QFileInfo sourceInfo(sourcePath);
        QString archivedPath;
        QString digest;
        qint64 byteSize = sourceInfo.exists() ? sourceInfo.size() : 0;
        bool missing = !sourceInfo.exists() || !sourceInfo.isFile();
        if (!missing) {
            digest = fileDigest(sourcePath);
            if (digest.isEmpty()) {
                missing = true;
            } else {
                QString segment = recordId;
                for (QChar &character : segment) {
                    if (!character.isLetterOrNumber() && character != QLatin1Char('-')
                            && character != QLatin1Char('_'))
                        character = QLatin1Char('_');
                }
                if (segment.size() > 80)
                    segment = segment.left(80);
                const QString directory =
                        m_attachmentDirectory + QLatin1Char('/') + segment;
                if (!QDir().mkpath(directory)) {
                    if (error)
                        *error = QStringLiteral("无法创建图像归档目录：%1").arg(directory);
                    return false;
                }
                const QString destination = directory + QLatin1Char('/') + kind
                        + QLatin1Char('-') + digest.left(20) + QLatin1Char('.')
                        + safeExtension(sourcePath);
                if (!QFileInfo::exists(destination)) {
                    const QString partial = destination + QStringLiteral(".part");
                    QFile::remove(partial);
                    if (!QFile::copy(sourcePath, partial)
                            || !QFile::rename(partial, destination)) {
                        QFile::remove(partial);
                        if (error) {
                            *error = QStringLiteral("归档图像失败：%1")
                                    .arg(sourcePath);
                        }
                        return false;
                    }
                }
                archivedPath = destination;
            }
        }

        const QString attachmentId = QString::fromLatin1(QCryptographicHash::hash(
            identity.toUtf8(), QCryptographicHash::Sha256).toHex());
        QSqlQuery insert(m_database);
        insert.prepare(QStringLiteral(R"SQL(
INSERT INTO attachments
    (attachment_id, record_id, kind, original_path, path, sha256, byte_size,
     captured_at, created_at, missing)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(attachment_id) DO UPDATE SET
    path = CASE WHEN excluded.path <> '' THEN excluded.path ELSE attachments.path END,
    byte_size = excluded.byte_size,
    missing = excluded.missing
)SQL"));
        insert.addBindValue(attachmentId);
        insert.addBindValue(recordId);
        insert.addBindValue(kind);
        insert.addBindValue(sourcePath);
        insert.addBindValue(archivedPath);
        insert.addBindValue(digest);
        insert.addBindValue(byteSize);
        insert.addBindValue(textFrom(record, QStringLiteral("measuredAt"), nowIso()));
        insert.addBindValue(nowIso());
        insert.addBindValue(missing ? 1 : 0);
        if (!insert.exec()) {
            if (error)
                *error = insert.lastError().text().trimmed();
            return false;
        }
        if (archivedPrimaryPath && !imagePath.isEmpty() && candidate.second == imagePath
                && !archivedPath.isEmpty())
            *archivedPrimaryPath = archivedPath;
    }
    return true;
}

bool ProductionJournal::pruneAttachments(QString *error)
{
    if (!isOpen())
        return true;
    const int retentionDays = m_options.value(QStringLiteral("retentionDays"), 90).toInt();
    if (retentionDays <= 0)
        return true;
    const QDateTime cutoff = QDateTime::currentDateTimeUtc().addDays(-retentionDays);
    QSqlQuery select(m_database);
    select.prepare(QStringLiteral(R"SQL(
SELECT a.attachment_id, a.path
FROM attachments a
WHERE a.created_at < ?
  AND NOT EXISTS (
      SELECT 1 FROM outbox o
      WHERE o.record_id = a.record_id AND o.status IN ('pending', 'failed')
  )
)SQL"));
    select.addBindValue(cutoff.toString(Qt::ISODateWithMs));
    if (!select.exec()) {
        if (error)
            *error = select.lastError().text().trimmed();
        return false;
    }
    const QString canonicalRoot = QFileInfo(m_attachmentDirectory).canonicalFilePath();
    QList<QPair<QString, QString>> expired;
    while (select.next())
        expired.append({select.value(0).toString(), select.value(1).toString()});
    for (const auto &item : expired) {
        const QString canonicalPath = QFileInfo(item.second).canonicalFilePath();
        if (!canonicalPath.isEmpty() && !canonicalRoot.isEmpty()
                && canonicalPath.startsWith(canonicalRoot + QLatin1Char('/')))
            QFile::remove(canonicalPath);
        QSqlQuery remove(m_database);
        remove.prepare(QStringLiteral("DELETE FROM attachments WHERE attachment_id = ?"));
        remove.addBindValue(item.first);
        if (!remove.exec()) {
            if (error)
                *error = remove.lastError().text().trimmed();
            return false;
        }
    }
    return true;
}

bool ProductionJournal::configureOutput(const QString &outputId, const QString &name,
                                        const QString &adapter,
                                        const QVariantMap &configuration,
                                        bool enabled, QString *error)
{
    const QString normalizedId = outputId.trimmed();
    const QString normalizedAdapter = adapter.trimmed().toLower();
    if (normalizedId.isEmpty()) {
        if (error)
            *error = QStringLiteral("输出目标必须提供唯一标识");
        return false;
    }
    if (normalizedAdapter.isEmpty()) {
        if (error)
            *error = QStringLiteral("输出目标必须提供适配器标识");
        return false;
    }
    if (!QRegularExpression(QStringLiteral("^[a-z0-9][a-z0-9._-]{0,127}$"))
             .match(normalizedAdapter).hasMatch()) {
        if (error)
            *error = QStringLiteral("输出适配器标识无效：%1（请使用小写字母、数字、点、下划线和连字符，"
                                    "最多 128 个字符）")
                    .arg(adapter);
        return false;
    }
    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(R"SQL(
INSERT INTO output_targets
    (output_id, name, adapter, configuration, enabled, created_at, updated_at)
VALUES (?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(output_id) DO UPDATE SET
    name = excluded.name,
    adapter = excluded.adapter,
    configuration = excluded.configuration,
    enabled = excluded.enabled,
    updated_at = excluded.updated_at
)SQL"));
    const QString timestamp = nowIso();
    query.addBindValue(normalizedId);
    query.addBindValue(name.trimmed().isEmpty() ? normalizedId : name.trimmed());
    query.addBindValue(normalizedAdapter);
    query.addBindValue(jsonText(configuration));
    query.addBindValue(enabled ? 1 : 0);
    query.addBindValue(timestamp);
    query.addBindValue(timestamp);
    if (!query.exec()) {
        if (error)
            *error = query.lastError().text().trimmed();
        return false;
    }
    return true;
}

bool ProductionJournal::createAutomaticOutputDeliveries(const QString &recordId,
                                                        const QVariantMap &record,
                                                        QString *error)
{
    QSqlQuery targets(m_database);
    targets.prepare(QStringLiteral(
        "SELECT output_id FROM output_targets WHERE enabled = 1 ORDER BY output_id"));
    if (!targets.exec()) {
        if (error)
            *error = targets.lastError().text().trimmed();
        return false;
    }
    QVariantMap snapshot = snapshotWorkpiece(recordId);
    QVariantMap payload = snapshot;
    payload.insert(QStringLiteral("event"), record);
    payload.insert(QStringLiteral("templateFields"),
                   snapshot.value(QStringLiteral("dynamicFields")).toMap());
    const QString timestamp = nowIso();
    while (targets.next()) {
        const QString outputId = targets.value(0).toString();
        const QString deliveryId =
                QUuid::createUuid().toString(QUuid::WithoutBraces);
        QVariantMap targetPayload = payload;
        targetPayload.insert(QStringLiteral("deliveryId"), deliveryId);
        targetPayload.insert(QStringLiteral("recordId"), recordId);
        targetPayload.insert(QStringLiteral("outputId"), outputId);
        targetPayload.insert(QStringLiteral("idempotencyKey"),
                             QStringLiteral("output:%1:%2").arg(outputId, recordId));
        QSqlQuery insert(m_database);
        insert.prepare(QStringLiteral(R"SQL(
INSERT OR IGNORE INTO output_deliveries
    (delivery_id, output_id, record_id, dedupe_key, payload, status, attempts,
     created_at, updated_at, next_attempt_at, last_attempt_at, receipt, last_error)
VALUES (?, ?, ?, ?, ?, 'pending', 0, ?, ?, '', '', '{}', '')
)SQL"));
        insert.addBindValue(deliveryId);
        insert.addBindValue(outputId);
        insert.addBindValue(recordId);
        insert.addBindValue(QStringLiteral("output:%1:%2").arg(outputId, recordId));
        insert.addBindValue(jsonText(targetPayload));
        insert.addBindValue(timestamp);
        insert.addBindValue(timestamp);
        if (!insert.exec()) {
            if (error)
                *error = insert.lastError().text().trimmed();
            return false;
        }
    }
    return true;
}

bool ProductionJournal::createAutomaticMesDelivery(const QString &recordId,
                                                   const QVariantMap &record,
                                                   QString *error)
{
    if (!createAutomaticOutputDeliveries(recordId, record, error))
        return false;
    const QString target = textFrom(record, QStringLiteral("mesTarget"));
    if (target.isEmpty())
        return true;
    const QVariantMap payload = snapshotWorkpiece(recordId);
    return queueMesDelivery(recordId, target, payload, nullptr, error);
}

bool ProductionJournal::queueMesDelivery(const QString &recordId, const QString &target,
                                         const QVariantMap &payload, QString *deliveryId,
                                         QString *error)
{
    const QString normalizedTarget = target.trimmed();
    if (normalizedTarget.isEmpty()) {
        if (error)
            *error = QStringLiteral("MES 目标不能为空");
        return false;
    }
    const QString outputId = QStringLiteral("mes.") + QString::fromLatin1(
        QCryptographicHash::hash(normalizedTarget.toUtf8(),
                                 QCryptographicHash::Sha256).toHex().left(16));
    QSqlQuery targetQuery(m_database);
    targetQuery.prepare(QStringLiteral("SELECT 1 FROM output_targets WHERE output_id = ?"));
    targetQuery.addBindValue(outputId);
    bool targetExists = targetQuery.exec() && targetQuery.next();
    if (!targetExists) {
        if (!configureOutput(outputId, normalizedTarget, QStringLiteral("mes"),
                             {{QStringLiteral("target"), normalizedTarget}}, true, error))
            return false;
    }
    const QString requestedId = payload.value(
        QStringLiteral("_requestedDeliveryId")).toString().trimmed();
    QVariantMap storedPayload = payload;
    storedPayload.remove(QStringLiteral("_requestedDeliveryId"));
    const QString id = requestedId.isEmpty()
            ? QUuid::createUuid().toString(QUuid::WithoutBraces) : requestedId;
    storedPayload.insert(QStringLiteral("deliveryId"), id);
    storedPayload.insert(QStringLiteral("recordId"), recordId);
    storedPayload.insert(QStringLiteral("outputId"), outputId);
    storedPayload.insert(QStringLiteral("idempotencyKey"),
                         QStringLiteral("mes:%1:%2").arg(recordId, outputId));
    const QString timestamp = nowIso();
    QSqlQuery insert(m_database);
    insert.prepare(QStringLiteral(R"SQL(
INSERT OR IGNORE INTO output_deliveries
    (delivery_id, output_id, record_id, dedupe_key, payload, status, attempts,
     created_at, updated_at, next_attempt_at, last_attempt_at, receipt, last_error)
VALUES (?, ?, ?, ?, ?, 'pending', 0, ?, ?, '', '', '{}', '')
)SQL"));
    insert.addBindValue(id);
    insert.addBindValue(outputId);
    insert.addBindValue(recordId);
    insert.addBindValue(QStringLiteral("mes:%1:%2").arg(recordId, outputId));
    insert.addBindValue(jsonText(storedPayload));
    insert.addBindValue(timestamp);
    insert.addBindValue(timestamp);
    if (!insert.exec()) {
        if (error)
            *error = insert.lastError().text().trimmed();
        return false;
    }
    QString resolvedId = id;
    if (insert.numRowsAffected() <= 0) {
        QSqlQuery existing(m_database);
        existing.prepare(QStringLiteral(
            "SELECT delivery_id FROM output_deliveries WHERE dedupe_key = ?"));
        existing.addBindValue(QStringLiteral("mes:%1:%2").arg(recordId, outputId));
        if (existing.exec() && existing.next()) {
            resolvedId = existing.value(0).toString();
        } else {
            if (error)
                *error = QStringLiteral("输出投递标识重复，且不是同一记录的重复请求：%1")
                        .arg(id);
            return false;
        }
    }
    if (deliveryId)
        *deliveryId = resolvedId;
    return true;
}

bool ProductionJournal::recordOutputDeliveryAttempt(const QString &deliveryId,
                                                    bool succeeded,
                                                    const QVariantMap &receipt,
                                                    const QString &errorText,
                                                    int retryDelaySeconds,
                                                    QString *error)
{
    QSqlQuery lookup(m_database);
    lookup.prepare(QStringLiteral(
        "SELECT attempts, record_id FROM output_deliveries WHERE delivery_id = ?"));
    lookup.addBindValue(deliveryId);
    if (!lookup.exec() || !lookup.next()) {
        if (error)
            *error = lookup.lastError().isValid()
                    ? lookup.lastError().text().trimmed()
                    : QStringLiteral("输出投递记录不存在：%1").arg(deliveryId);
        return false;
    }
    const int attempts = lookup.value(0).toInt() + 1;
    const QString recordId = lookup.value(1).toString();
    const QString timestamp = nowIso();
    const QString status = succeeded ? QStringLiteral("acknowledged")
            : (retryDelaySeconds >= 0 ? QStringLiteral("pending")
                                      : QStringLiteral("failed"));
    const QString nextAttempt = retryDelaySeconds >= 0
            ? QDateTime::currentDateTimeUtc().addSecs(retryDelaySeconds)
                  .toString(Qt::ISODateWithMs)
            : QStringLiteral("");
    const QString normalizedError = nonNullText(errorText.trimmed());
    if (!m_database.transaction()) {
        if (error)
            *error = m_database.lastError().text().trimmed();
        return false;
    }
    QSqlQuery update(m_database);
    update.prepare(QStringLiteral(R"SQL(
UPDATE output_deliveries SET
    status = ?, attempts = ?, updated_at = ?, next_attempt_at = ?,
    last_attempt_at = ?, receipt = ?, last_error = ?
WHERE delivery_id = ?
)SQL"));
    update.addBindValue(status);
    update.addBindValue(attempts);
    update.addBindValue(timestamp);
    update.addBindValue(nextAttempt);
    update.addBindValue(timestamp);
    update.addBindValue(jsonText(receipt));
    update.addBindValue(normalizedError);
    update.addBindValue(deliveryId);
    if (!update.exec()) {
        if (error)
            *error = update.lastError().text().trimmed();
        m_database.rollback();
        return false;
    }
    QSqlQuery event(m_database);
    event.prepare(QStringLiteral(R"SQL(
INSERT INTO delivery_events
    (event_id, delivery_id, occurred_at, outcome, receipt, error_text)
VALUES (?, ?, ?, ?, ?, ?)
)SQL"));
    event.addBindValue(QUuid::createUuid().toString(QUuid::WithoutBraces));
    event.addBindValue(deliveryId);
    event.addBindValue(timestamp);
    event.addBindValue(succeeded ? QStringLiteral("acknowledged")
                                 : (retryDelaySeconds >= 0 ? QStringLiteral("retry")
                                                           : QStringLiteral("failed")));
    event.addBindValue(jsonText(receipt));
    event.addBindValue(normalizedError);
    if (!event.exec()) {
        if (error)
            *error = event.lastError().text().trimmed();
        m_database.rollback();
        return false;
    }
    if (!appendRecordEvent(
                recordId, QStringLiteral("delivery-%1").arg(status), {},
                textFrom(receipt, QStringLiteral("actor"), QStringLiteral("system")),
                {{QStringLiteral("deliveryId"), deliveryId},
                 {QStringLiteral("receipt"), receipt},
                 {QStringLiteral("error"), normalizedError}},
                {}, error)) {
        m_database.rollback();
        return false;
    }
    if (!m_database.commit()) {
        if (error)
            *error = m_database.lastError().text().trimmed();
        m_database.rollback();
        return false;
    }
    return true;
}

bool ProductionJournal::recordMesDeliveryAttempt(const QString &deliveryId,
                                                 bool succeeded,
                                                 const QVariantMap &receipt,
                                                 const QString &errorText,
                                                 int retryDelaySeconds,
                                                 QString *error)
{
    return recordOutputDeliveryAttempt(deliveryId, succeeded, receipt, errorText,
                                       retryDelaySeconds, error);
}

bool ProductionJournal::requeueOutputDelivery(const QString &deliveryId,
                                              QString *error)
{
    QSqlQuery update(m_database);
    update.prepare(QStringLiteral(R"SQL(
UPDATE output_deliveries
SET status = 'pending', attempts = 0, next_attempt_at = '', last_error = '',
    updated_at = ?
WHERE delivery_id = ?
)SQL"));
    update.addBindValue(nowIso());
    update.addBindValue(deliveryId);
    if (!update.exec() || update.numRowsAffected() <= 0) {
        if (error)
            *error = update.lastError().isValid()
                    ? update.lastError().text().trimmed()
                    : QStringLiteral("输出投递记录不存在：%1").arg(deliveryId);
        return false;
    }
    return true;
}

int ProductionJournal::requeueFailedOutputDeliveries(QString *error)
{
    if (!isOpen()) {
        if (error)
            *error = QStringLiteral("本地生产数据账本不可用");
        return -1;
    }
    QSqlQuery update(m_database);
    update.prepare(QStringLiteral(R"SQL(
UPDATE output_deliveries
SET status = 'pending', attempts = 0, next_attempt_at = '', last_error = '',
    updated_at = ?
WHERE status = 'failed'
)SQL"));
    update.addBindValue(nowIso());
    if (!update.exec()) {
        if (error)
            *error = update.lastError().text().trimmed();
        return -1;
    }
    return update.numRowsAffected();
}

bool ProductionJournal::requeueMesDelivery(const QString &deliveryId, QString *error)
{
    return requeueOutputDelivery(deliveryId, error);
}

bool ProductionJournal::dispatchCsvOutputs(QString *error)
{
    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(R"SQL(
SELECT d.delivery_id, d.record_id, d.payload, t.configuration
FROM output_deliveries d
JOIN output_targets t ON t.output_id = d.output_id
WHERE d.status = 'pending' AND t.enabled = 1 AND t.adapter = 'csv'
ORDER BY d.created_at, d.rowid
LIMIT 100
)SQL"));
    if (!query.exec()) {
        if (error)
            *error = query.lastError().text().trimmed();
        return false;
    }
    QList<QVariantMap> deliveries;
    while (query.next()) {
        deliveries.append({
            {QStringLiteral("deliveryId"), query.value(0).toString()},
            {QStringLiteral("recordId"), query.value(1).toString()},
            {QStringLiteral("payload"), decodedJsonValue(query.value(2))},
            {QStringLiteral("configuration"), decodedJsonValue(query.value(3))}
        });
    }
    for (const QVariantMap &delivery : deliveries) {
        const QVariantMap configuration = delivery.value(QStringLiteral("configuration")).toMap();
        const QString directory = configuration.value(QStringLiteral("directory")).toString();
        if (directory.trimmed().isEmpty()) {
            recordOutputDeliveryAttempt(delivery.value(QStringLiteral("deliveryId")).toString(),
                                        false, {},
                                        QStringLiteral("CSV 输出目录未配置"), -1);
            continue;
        }
        if (!QDir().mkpath(directory)) {
            recordOutputDeliveryAttempt(delivery.value(QStringLiteral("deliveryId")).toString(),
                                        false, {},
                                        QStringLiteral("无法创建 CSV 输出目录"), -1);
            continue;
        }
        const QVariantMap payload = delivery.value(QStringLiteral("payload")).toMap();
        QString segment = delivery.value(QStringLiteral("recordId")).toString();
        for (QChar &character : segment) {
            if (!character.isLetterOrNumber() && character != QLatin1Char('-')
                    && character != QLatin1Char('_'))
                character = QLatin1Char('_');
        }
        if (segment.isEmpty())
            segment = QStringLiteral("record");
        const QString fileName = configuration.value(
            QStringLiteral("fileNamePattern"), QStringLiteral("{recordId}.csv"))
                .toString().replace(QStringLiteral("{recordId}"), segment);
        if (fileName.trimmed().isEmpty()
                || QFileInfo(fileName).fileName() != fileName
                || fileName == QLatin1String(".") || fileName == QLatin1String("..")) {
            recordOutputDeliveryAttempt(delivery.value(QStringLiteral("deliveryId")).toString(),
                                        false, {},
                                        QStringLiteral("CSV 文件名模板必须生成不含目录的名字"), -1);
            continue;
        }
        const QString outputPath = QDir(directory).absoluteFilePath(fileName);
        QSaveFile file(outputPath);
        if (!file.open(QIODevice::WriteOnly | QIODevice::Text)) {
            recordOutputDeliveryAttempt(delivery.value(QStringLiteral("deliveryId")).toString(),
                                        false, {}, file.errorString(), -1);
            continue;
        }
        auto csv = [](const QVariant &value) {
            const int type = value.metaType().id();
            const bool numeric = type == QMetaType::Int || type == QMetaType::UInt
                    || type == QMetaType::LongLong || type == QMetaType::ULongLong
                    || type == QMetaType::Double || type == QMetaType::Float;
            QString text = value.metaType().id() == QMetaType::QVariantMap
                    || value.metaType().id() == QMetaType::QVariantList
                    ? jsonText(value) : value.toString();
            if (!numeric && !text.isEmpty()
                    && (text.startsWith(QLatin1Char('='))
                        || text.startsWith(QLatin1Char('+'))
                        || text.startsWith(QLatin1Char('-'))
                        || text.startsWith(QLatin1Char('@'))
                        || text.startsWith(QLatin1Char('\t'))
                        || text.startsWith(QLatin1Char('\r'))))
                text.prepend(QLatin1Char('\''));
            text.replace(QLatin1Char('"'), QStringLiteral("\"\""));
            return QLatin1Char('"') + text + QLatin1Char('"');
        };
        const QVariantMap workpiece = payload.value(QStringLiteral("event")).toMap()
                .value(QStringLiteral("_workpiece")).toMap();
        const QString recordId = delivery.value(QStringLiteral("recordId")).toString();
        const QString templateId = workpiece.value(QStringLiteral("template_id")).toString();
        const int templateVersionNumber =
                workpiece.value(QStringLiteral("template_version")).toInt();
        const QVariantMap templateDefinition = this->templateVersion(
            templateId, templateVersionNumber, nullptr, nullptr);
        QHash<QString, QVariantMap> fieldDefinitions;
        QVariantList orderedFieldDefinitions;
        const QVariantList schemaFields = templateDefinition
                .value(QStringLiteral("schema")).toMap()
                .value(QStringLiteral("fields")).toList();
        for (const QVariant &raw : schemaFields) {
            const QVariantMap definition = raw.toMap();
            const QString name = definition.value(QStringLiteral("name")).toString();
            if (name.isEmpty())
                continue;
            fieldDefinitions.insert(name, definition);
            orderedFieldDefinitions.append(definition);
        }
        QHash<QString, QVariant> fieldValues;
        QSqlQuery fieldQuery(m_database);
        fieldQuery.prepare(QStringLiteral(
            "SELECT field_name, field_type, text_value, number_value, bool_value "
            "FROM record_field_values WHERE record_id = ?"));
        fieldQuery.addBindValue(recordId);
        if (fieldQuery.exec()) {
            while (fieldQuery.next()) {
                const QString name = fieldQuery.value(0).toString();
                const QString type = fieldQuery.value(1).toString();
                if (type == QLatin1String("number") && !fieldQuery.value(3).isNull())
                    fieldValues.insert(name, fieldQuery.value(3));
                else if (type == QLatin1String("boolean")
                         && !fieldQuery.value(4).isNull())
                    fieldValues.insert(name, fieldQuery.value(4).toInt() != 0);
                else if (type == QLatin1String("json"))
                    fieldValues.insert(name, decodedJsonValue(fieldQuery.value(2)));
                else
                    fieldValues.insert(name, fieldQuery.value(2).toString());
            }
        }
        const QVariantMap dynamicMap =
                workpiece.value(QStringLiteral("dynamicFields")).toMap();
        for (auto it = dynamicMap.constBegin(); it != dynamicMap.constEnd(); ++it) {
            if (!fieldValues.contains(it.key()))
                fieldValues.insert(it.key(), it.value());
        }

        struct CsvColumn {
            QString token;
            QString header;
        };
        const QStringList defaultColumns{
            QStringLiteral("record_id"), QStringLiteral("job_id"),
            QStringLiteral("item_id"), QStringLiteral("serial_number"),
            QStringLiteral("batch_number"), QStringLiteral("station_name"),
            QStringLiteral("camera_id"), QStringLiteral("recipe_name"),
            QStringLiteral("recipe_version"), QStringLiteral("template_id"),
            QStringLiteral("template_version"),
            QStringLiteral("template_checksum"),
            QStringLiteral("product_code"), QStringLiteral("started_at"),
            QStringLiteral("finished_at"), QStringLiteral("status"),
            QStringLiteral("verdict"), QStringLiteral("source"),
            QStringLiteral("calibration_version"),
            QStringLiteral("calibration_fingerprint"),
            QStringLiteral("idempotency_key"), QStringLiteral("dynamic_fields")
        };
        QList<CsvColumn> columns;
        QSet<QString> explicitDynamicFields;
        auto addColumn = [&columns, &explicitDynamicFields](const QString &token,
                                                              const QString &header) {
            const QString trimmed = token.trimmed();
            if (trimmed.isEmpty())
                return;
            QString fieldName;
            if (trimmed.startsWith(QStringLiteral("dynamic.")))
                fieldName = trimmed.mid(8);
            else if (trimmed.startsWith(QStringLiteral("field:")))
                fieldName = trimmed.mid(6);
            if (!fieldName.isEmpty())
                explicitDynamicFields.insert(fieldName);
            columns.append({trimmed, header.trimmed().isEmpty() ? trimmed : header.trimmed()});
        };
        const QVariantList configuredColumns =
                configuration.value(QStringLiteral("columns")).toList();
        if (configuredColumns.isEmpty()) {
            for (const QString &column : defaultColumns)
                addColumn(column, {});
        } else {
            for (const QVariant &raw : configuredColumns) {
                if (raw.metaType().id() == QMetaType::QVariantMap) {
                    const QVariantMap entry = raw.toMap();
                    addColumn(entry.value(QStringLiteral("field"),
                                          entry.value(QStringLiteral("name"))).toString(),
                              entry.value(QStringLiteral("title"),
                                          entry.value(QStringLiteral("label"))).toString());
                } else {
                    addColumn(raw.toString(), {});
                }
            }
        }
        auto headerFor = [&fieldDefinitions](const QString &token,
                                             const QString &configuredHeader) {
            if (!configuredHeader.isEmpty())
                return configuredHeader;
            if (token.startsWith(QStringLiteral("dynamic."))
                    || token.startsWith(QStringLiteral("field:"))) {
                const QString fieldName = token.startsWith(QStringLiteral("dynamic."))
                        ? token.mid(8) : token.mid(6);
                const QString unit = fieldDefinitions.value(fieldName)
                        .value(QStringLiteral("unit")).toString().trimmed();
                return unit.isEmpty()
                        ? fieldName : QStringLiteral("%1 (%2)").arg(fieldName, unit);
            }
            return token;
        };
        if (configuration.value(QStringLiteral("expandDynamicFields")).toBool()) {
            for (const QVariant &raw : orderedFieldDefinitions) {
                const QVariantMap definition = raw.toMap();
                const QString name = definition.value(QStringLiteral("name")).toString();
                if (name.isEmpty() || explicitDynamicFields.contains(name)
                        || !definition.value(QStringLiteral("standard"))
                                   .toString().trimmed().isEmpty())
                    continue;
                addColumn(QStringLiteral("dynamic.") + name, {});
            }
        }
        auto valueFor = [&fieldValues, &workpiece, &fieldDefinitions](
                const QString &token) -> QVariant {
            QString fieldName;
            if (token.startsWith(QStringLiteral("dynamic.")))
                fieldName = token.mid(8);
            else if (token.startsWith(QStringLiteral("field:")))
                fieldName = token.mid(6);
            if (!fieldName.isEmpty()) {
                if (fieldValues.contains(fieldName))
                    return fieldValues.value(fieldName);
                const QVariantMap dynamic =
                        workpiece.value(QStringLiteral("dynamicFields")).toMap();
                if (dynamic.contains(fieldName))
                    return dynamic.value(fieldName);
                return {};
            }
            if (token == QLatin1String("dynamic_fields"))
                return jsonText(workpiece.value(QStringLiteral("dynamicFields")));
            if (workpiece.contains(token))
                return workpiece.value(token);
            return fieldValues.value(token);
        };
        auto formattedValue = [&fieldDefinitions](const QString &token,
                                                  const QVariant &value) -> QVariant {
            QString fieldName;
            if (token.startsWith(QStringLiteral("dynamic.")))
                fieldName = token.mid(8);
            else if (token.startsWith(QStringLiteral("field:")))
                fieldName = token.mid(6);
            const QVariantMap definition = fieldDefinitions.value(fieldName);
            if (definition.value(QStringLiteral("type")).toString()
                            == QLatin1String("number")
                    && definition.contains(QStringLiteral("precision"))
                    && !value.isNull() && value.isValid()) {
                bool ok = false;
                const double number = value.toDouble(&ok);
                if (ok && std::isfinite(number)) {
                    return QString::number(
                        number, 'f',
                        definition.value(QStringLiteral("precision")).toInt());
                }
            }
            return value;
        };
        QStringList header;
        QStringList row;
        for (const CsvColumn &column : columns) {
            header.append(csv(headerFor(column.token, column.header)));
            row.append(csv(formattedValue(column.token,
                                          valueFor(column.token))));
        }
        file.write((header.join(QLatin1Char(',')) + QLatin1Char('\n')).toUtf8());
        file.write((row.join(QLatin1Char(',')) + QLatin1Char('\n')).toUtf8());
        if (!file.commit()) {
            recordOutputDeliveryAttempt(delivery.value(QStringLiteral("deliveryId")).toString(),
                                        false, {}, file.errorString(), -1);
            continue;
        }
        recordOutputDeliveryAttempt(delivery.value(QStringLiteral("deliveryId")).toString(),
                                    true,
                                    {{QStringLiteral("path"), outputPath},
                                     {QStringLiteral("adapter"), QStringLiteral("csv")}},
                                    {}, -1);
    }
    return true;
}

bool ProductionJournal::appendRecordEvent(const QString &recordId,
                                         const QString &eventType,
                                         const QString &originalRecordId,
                                         const QString &actor,
                                         const QVariantMap &payload,
                                         const QString &eventId, QString *error)
{
    if (!isOpen() || recordId.trimmed().isEmpty()) {
        if (error)
            *error = QStringLiteral("无法写入记录事件：账本未打开或记录号为空");
        return false;
    }
    QSqlQuery event(m_database);
    event.prepare(QStringLiteral(R"SQL(
INSERT OR IGNORE INTO record_events
    (event_id, record_id, event_type, original_record_id, actor, occurred_at, payload)
VALUES (?, ?, ?, ?, ?, ?, ?)
)SQL"));
    event.addBindValue(eventId.trimmed().isEmpty()
                       ? QUuid::createUuid().toString(QUuid::WithoutBraces)
                       : nonNullText(eventId.trimmed()));
    event.addBindValue(nonNullText(recordId.trimmed()));
    event.addBindValue(nonNullText(eventType.trimmed()));
    event.addBindValue(nonNullText(originalRecordId.trimmed()));
    event.addBindValue(nonNullText(actor.trimmed()));
    event.addBindValue(nowIso());
    event.addBindValue(jsonText(payload));
    if (!event.exec()) {
        if (error)
            *error = event.lastError().text().trimmed();
        return false;
    }
    return true;
}

bool ProductionJournal::setWorkpieceIdentity(const QString &recordId,
                                              const QString &serialNumber,
                                              const QString &batchNumber,
                                              QString *error)
{
    if (!isOpen()) {
        if (error)
            *error = QStringLiteral("本地生产数据账本不可用");
        return false;
    }
    if (!beginTransaction(error))
        return false;
    QSqlQuery before(m_database);
    before.prepare(QStringLiteral(
        "SELECT serial_number, batch_number, template_id, template_version, "
        "rework_of, run_id "
        "FROM workpieces WHERE record_id = ?"));
    before.addBindValue(recordId);
    if (!before.exec() || !before.next()) {
        if (error)
            *error = before.lastError().isValid()
                    ? before.lastError().text().trimmed()
                    : QStringLiteral("生产记录不存在：%1").arg(recordId);
        rollbackTransaction();
        return false;
    }
    const QVariantMap beforeValues{
        {QStringLiteral("serialNumber"), before.value(0).toString()},
        {QStringLiteral("batchNumber"), before.value(1).toString()}
    };
    QString lineageRoot;
    const QString reworkOf = before.value(4).toString().trimmed();
    if (!reworkOf.isEmpty()) {
        QSqlQuery parent(m_database);
        parent.prepare(QStringLiteral(
            "SELECT record_id, lineage_root_id FROM workpieces WHERE record_id = ?"));
        parent.addBindValue(reworkOf);
        if (parent.exec() && parent.next()) {
            lineageRoot = parent.value(1).toString().trimmed();
            if (lineageRoot.isEmpty())
                lineageRoot = parent.value(0).toString().trimmed();
        }
    } else if (!serialNumber.trimmed().isEmpty() || !batchNumber.trimmed().isEmpty()) {
        QSqlQuery earliest(m_database);
        earliest.prepare(QStringLiteral(
            "SELECT record_id, lineage_root_id FROM workpieces "
            "WHERE record_id <> ? AND %1 ORDER BY started_at ASC, rowid ASC LIMIT 1")
                         .arg(!serialNumber.trimmed().isEmpty()
                              ? QStringLiteral("serial_number = ?")
                              : QStringLiteral("batch_number = ?")));
        earliest.addBindValue(recordId);
        earliest.addBindValue(!serialNumber.trimmed().isEmpty()
                              ? serialNumber.trimmed() : batchNumber.trimmed());
        if (earliest.exec() && earliest.next()) {
            lineageRoot = earliest.value(1).toString().trimmed();
            if (lineageRoot.isEmpty())
                lineageRoot = earliest.value(0).toString().trimmed();
        }
    }
    if (lineageRoot.isEmpty())
        lineageRoot = recordId;
    QSqlQuery update(m_database);
    update.prepare(QStringLiteral(R"SQL(
UPDATE workpieces SET
    serial_number = ?, batch_number = ?,
    item_id = CASE WHEN ? <> '' THEN ? ELSE item_id END,
    lineage_root_id = ?,
    revision = revision + 1, updated_at = ?
WHERE record_id = ?
)SQL"));
    update.addBindValue(serialNumber.trimmed());
    update.addBindValue(batchNumber.trimmed());
    update.addBindValue(serialNumber.trimmed());
    update.addBindValue(serialNumber.trimmed());
    update.addBindValue(lineageRoot);
    update.addBindValue(nowIso());
    update.addBindValue(recordId);
    if (!update.exec()) {
        if (error)
            *error = update.lastError().text().trimmed();
        rollbackTransaction();
        return false;
    }
    const QVariantMap templateDefinition = templateVersion(
        before.value(2).toString(), before.value(3).toInt(), nullptr, nullptr);
    QSet<QString> serialFieldNames{
        QStringLiteral("serialNumber"), QStringLiteral("serial_number")};
    QSet<QString> batchFieldNames{
        QStringLiteral("batchNumber"), QStringLiteral("batch_number")};
    for (const QVariant &raw : templateDefinition.value(QStringLiteral("schema"))
                 .toMap().value(QStringLiteral("fields")).toList()) {
        const QVariantMap definition = raw.toMap();
        const QString name = definition.value(QStringLiteral("name")).toString();
        const QString standard = definition.value(QStringLiteral("standard")).toString();
        if (standard == QLatin1String("serialNumber"))
            serialFieldNames.insert(name);
        if (standard == QLatin1String("batchNumber"))
            batchFieldNames.insert(name);
    }
    auto updateIdentityField = [this, &recordId, error](
            const QSet<QString> &names, const QString &value) {
        for (const QString &name : names) {
            QSqlQuery fieldUpdate(m_database);
            fieldUpdate.prepare(QStringLiteral(R"SQL(
UPDATE record_field_values SET
    text_value = ?, number_value = NULL, bool_value = NULL
WHERE record_id = ? AND field_name = ?
)SQL"));
            fieldUpdate.addBindValue(nonNullText(value));
            fieldUpdate.addBindValue(recordId);
            fieldUpdate.addBindValue(name);
            if (!fieldUpdate.exec()) {
                if (error)
                    *error = fieldUpdate.lastError().text().trimmed();
                return false;
            }
        }
        return true;
    };
    if (!updateIdentityField(serialFieldNames, serialNumber.trimmed())
            || !updateIdentityField(batchFieldNames, batchNumber.trimmed())) {
        rollbackTransaction();
        return false;
    }
    if (!appendRecordEvent(
                recordId, QStringLiteral("identity-updated"), {},
                QStringLiteral("operator"),
                {{QStringLiteral("before"), beforeValues},
                 {QStringLiteral("after"),
                  QVariantMap{{QStringLiteral("serialNumber"), serialNumber.trimmed()},
                              {QStringLiteral("batchNumber"), batchNumber.trimmed()}}}},
                {}, error)) {
        rollbackTransaction();
        return false;
    }
    QVariantMap event = snapshotWorkpiece(recordId);
    event.insert(QStringLiteral("runId"),
                 event.value(QStringLiteral("run_id")).toString());
    event.insert(QStringLiteral("recordId"), recordId);
    event.insert(QStringLiteral("modeName"), event.value(QStringLiteral("mode")));
    event.insert(QStringLiteral("templateId"), event.value(QStringLiteral("template_id")));
    event.insert(QStringLiteral("templateVersion"),
                 event.value(QStringLiteral("template_version")));
    event.insert(QStringLiteral("templateChecksum"),
                 event.value(QStringLiteral("template_checksum")));
    event.insert(QStringLiteral("dynamicFields"),
                 event.value(QStringLiteral("dynamicFields")).toMap());
    event.insert(QStringLiteral("idempotencyKey"),
                 QStringLiteral("identity:") + QUuid::createUuid().toString(
                     QUuid::WithoutBraces));
    event.insert(QStringLiteral("_workpiece"), snapshotWorkpiece(recordId));
    event.insert(QStringLiteral("_fieldValues"), snapshotFieldValues(recordId));
    event.insert(QStringLiteral("_attachments"), snapshotAttachments(recordId));
    event.insert(QStringLiteral("_recordEvents"), snapshotRecordEvents(recordId));
    if (!enqueueJob(WorkpieceJob, event,
                    QStringLiteral("workpiece:") + event.value(
                        QStringLiteral("idempotencyKey")).toString(),
                    recordId, nullptr, error)) {
        rollbackTransaction();
        return false;
    }
    if (!commitTransaction(error)) {
        rollbackTransaction();
        return false;
    }
    return true;
}

QString ProductionJournal::createRework(const QString &originalRecordId,
                                        const QVariantMap &overrides,
                                        QString *error)
{
    if (!isOpen()) {
        if (error)
            *error = QStringLiteral("本地生产数据账本不可用");
        return {};
    }
    const QString originalId = originalRecordId.trimmed();
    const QVariantMap original = snapshotWorkpiece(originalId);
    if (original.isEmpty()) {
        if (error)
            *error = QStringLiteral("原生产记录不存在：%1").arg(originalId);
        return {};
    }
    QString recordId = overrides.value(QStringLiteral("recordId")).toString().trimmed();
    if (recordId.isEmpty())
        recordId = QUuid::createUuid().toString(QUuid::WithoutBraces);
    QVariantMap event = overrides;
    event.insert(QStringLiteral("runId"), recordId);
    event.insert(QStringLiteral("recordId"), recordId);
    event.insert(QStringLiteral("reworkOf"), originalId);
    event.insert(QStringLiteral("templateId"),
                 overrides.value(QStringLiteral("templateId"),
                                 original.value(QStringLiteral("template_id"))));
    event.insert(QStringLiteral("templateVersion"),
                 overrides.value(QStringLiteral("templateVersion"),
                                 original.value(QStringLiteral("template_version"))));
    event.insert(QStringLiteral("serialNumber"),
                 overrides.value(QStringLiteral("serialNumber"),
                                 original.value(QStringLiteral("serial_number"))));
    event.insert(QStringLiteral("batchNumber"),
                 overrides.value(QStringLiteral("batchNumber"),
                                 original.value(QStringLiteral("batch_number"))));
    event.insert(QStringLiteral("machineName"),
                 overrides.value(QStringLiteral("machineName"),
                                 original.value(QStringLiteral("machine_name"))));
    event.insert(QStringLiteral("stationName"),
                 overrides.value(QStringLiteral("stationName"),
                                 original.value(QStringLiteral("station_name"))));
    event.insert(QStringLiteral("recipeName"),
                 overrides.value(QStringLiteral("recipeName"),
                                 original.value(QStringLiteral("recipe_name"))));
    event.insert(QStringLiteral("recipeVersion"),
                 overrides.value(QStringLiteral("recipeVersion"),
                                 original.value(QStringLiteral("recipe_version"))));
    event.insert(QStringLiteral("productCode"),
                 overrides.value(QStringLiteral("productCode"),
                                 original.value(QStringLiteral("product_code"))));
    event.insert(QStringLiteral("operatorId"),
                 overrides.value(QStringLiteral("operatorId"),
                                 original.value(QStringLiteral("operator_id"))));
    event.insert(QStringLiteral("operatorName"),
                 overrides.value(QStringLiteral("operatorName"),
                                 original.value(QStringLiteral("operator_name"))));
    if (!overrides.contains(QStringLiteral("fields"))) {
        QVariantMap fields =
                original.value(QStringLiteral("dynamicFields")).toMap();
        const QVariantMap overrideFields =
                overrides.value(QStringLiteral("dynamicFields")).toMap();
        for (auto it = overrideFields.constBegin(); it != overrideFields.constEnd(); ++it)
            fields.insert(it.key(), it.value());
        event.insert(QStringLiteral("fields"), fields);
    }
    event.insert(QStringLiteral("status"), QStringLiteral("started"));
    event.insert(QStringLiteral("verdict"), QStringLiteral("UNKNOWN"));
    event.insert(QStringLiteral("ok"), QVariant());
    event.insert(QStringLiteral("aborted"), false);
    event.insert(QStringLiteral("success"), QVariant());
    event.insert(QStringLiteral("startedAt"),
                 textFrom(overrides, QStringLiteral("startedAt"), nowIso()));
    event.insert(QStringLiteral("finishedAt"), QString());
    event.insert(QStringLiteral("modeName"), QStringLiteral("rework"));
    event.insert(QStringLiteral("source"), QStringLiteral("manual"));
    event.insert(QStringLiteral("idempotencyKey"),
                 textFrom(overrides, QStringLiteral("idempotencyKey"), recordId));

    QString templateId;
    int templateVersion = 1;
    QString templateChecksum;
    QVariantMap dynamicFields;
    QVariantMap standardFields;
    if (!applyTemplate(event, recordId, &templateId, &templateVersion,
                       &dynamicFields, &standardFields, &templateChecksum, error))
        return {};
    event.insert(QStringLiteral("templateId"), templateId);
    event.insert(QStringLiteral("templateVersion"), templateVersion);
    event.insert(QStringLiteral("templateChecksum"), templateChecksum);
    event.insert(QStringLiteral("dynamicFields"), dynamicFields);
    for (auto it = standardFields.constBegin(); it != standardFields.constEnd(); ++it)
        event.insert(it.key(), it.value());
    QVariantMap resolvedFields = dynamicFields;
    for (auto it = standardFields.constBegin(); it != standardFields.constEnd(); ++it)
        resolvedFields.insert(it.key(), it.value());
    event.insert(QStringLiteral("_allFields"), resolvedFields);

    if (!beginTransaction(error))
        return {};
    QString resolvedId;
    if (!upsertWorkpieceFromRun(event, &resolvedId, error)) {
        rollbackTransaction();
        return {};
    }
    if (!appendRecordEvent(
                recordId, QStringLiteral("rework-created"), originalId,
                textFrom(event, QStringLiteral("operatorId"),
                         QStringLiteral("operator")),
                {{QStringLiteral("previousVerdict"),
                  original.value(QStringLiteral("verdict"))},
                 {QStringLiteral("overrides"), overrides}},
                {}, error)) {
        rollbackTransaction();
        return {};
    }
    const QVariantMap workpiece = snapshotWorkpiece(recordId);
    event.insert(QStringLiteral("_workpiece"), workpiece);
    event.insert(QStringLiteral("_fieldValues"), snapshotFieldValues(recordId));
    event.insert(QStringLiteral("_attachments"), snapshotAttachments(recordId));
    event.insert(QStringLiteral("_recordEvents"), snapshotRecordEvents(recordId));
    if (!enqueueJob(WorkpieceJob, event,
                    QStringLiteral("rework:") + recordId, recordId, nullptr, error)) {
        rollbackTransaction();
        return {};
    }
    if (!commitTransaction(error)) {
        rollbackTransaction();
        return {};
    }
    return recordId;
}

QVariantMap ProductionJournal::query(const QString &dataset, const QVariantMap &options,
                                     bool *ok, QString *error) const
{
    if (ok)
        *ok = false;
    if (error)
        error->clear();
    if (!isOpen()) {
        if (error)
            *error = QStringLiteral("本地生产数据账本不可用");
        return {};
    }
    if (dataset == QLatin1String("workpieces") || dataset == QLatin1String("runs")
            || dataset == QLatin1String("workpieceChain"))
        return queryWorkpieceDataset(dataset, options, ok, error);
    if (dataset == QLatin1String("workpieceHistory"))
        return queryHistory(options, ok, error);
    if (dataset == QLatin1String("inspections"))
        return queryInspectionDataset(options, ok, error);
    if (dataset == QLatin1String("logs"))
        return queryLogDataset(false, options, ok, error);
    if (dataset == QLatin1String("errors"))
        return queryLogDataset(true, options, ok, error);
    if (dataset == QLatin1String("mesDeliveries")
            || dataset == QLatin1String("outputDeliveries")) {
        QVariantMap scoped = options;
        if (dataset == QLatin1String("mesDeliveries")
                && !scoped.contains(QStringLiteral("adapter")))
            scoped.insert(QStringLiteral("adapter"), QStringLiteral("mes"));
        return queryOutputDataset(scoped, ok, error);
    }
    if (dataset == QLatin1String("outputTargets"))
        return queryOutputTargets(ok, error);
    if (dataset == QLatin1String("deliveryEvents"))
        return queryDeliveryEventDataset(options, ok, error);
    if (dataset == QLatin1String("attachments"))
        return queryAttachmentDataset(options, ok, error);
    if (dataset == QLatin1String("productionStats"))
        return queryStatistics(options, ok, error);
    if (dataset == QLatin1String("recordTemplates"))
        return queryTemplateDataset(options.value(QStringLiteral("templateId")).toString(),
                                    options.value(QStringLiteral("version"), 0).toInt(),
                                    ok, error);
    if (dataset == QLatin1String("recordTemplate")) {
        QVariantMap result = templateVersion(
            options.value(QStringLiteral("templateId")).toString(),
            options.value(QStringLiteral("version"), 0).toInt(), ok, error);
        if (ok && result.isEmpty())
            *ok = false;
        return result;
    }
    if (dataset == QLatin1String("qualitySpecs"))
        return queryQualitySpecDataset(options, ok, error);
    if (dataset == QLatin1String("qualityTrend"))
        return queryQualityTrend(options, ok, error);
    if (dataset == QLatin1String("qualityAlerts"))
        return queryQualityAlertDataset(options, ok, error);
    if (error)
        *error = QStringLiteral("不支持的本地数据集：%1").arg(dataset);
    return {};
}

QVariantMap ProductionJournal::queryWorkpieceDataset(const QString &dataset,
                                                     const QVariantMap &options,
                                                     bool *ok, QString *error) const
{
    const QStringList fields{
        QStringLiteral("record_id"), QStringLiteral("run_id"),
        QStringLiteral("job_id"), QStringLiteral("item_id"),
        QStringLiteral("camera_id"), QStringLiteral("source"),
        QStringLiteral("idempotency_key"), QStringLiteral("template_id"),
        QStringLiteral("template_version"), QStringLiteral("template_checksum"),
        QStringLiteral("dynamic_fields"),
        QStringLiteral("calibration_version"),
        QStringLiteral("calibration_fingerprint"),
        QStringLiteral("calibration_stamps"),
        QStringLiteral("serial_number"), QStringLiteral("batch_number"),
        QStringLiteral("machine_name"), QStringLiteral("station_name"),
        QStringLiteral("recipe_name"), QStringLiteral("recipe_version"),
        QStringLiteral("product_code"), QStringLiteral("operator_id"),
        QStringLiteral("operator_name"), QStringLiteral("status"),
        QStringLiteral("verdict"), QStringLiteral("ok"), QStringLiteral("mode"),
        QStringLiteral("image_origin"), QStringLiteral("started_at"),
        QStringLiteral("inspected_at"), QStringLiteral("finished_at"),
        QStringLiteral("total_points"), QStringLiteral("ok_points"),
        QStringLiteral("ng_points"), QStringLiteral("cycle_ms"),
        QStringLiteral("success"), QStringLiteral("aborted"),
        QStringLiteral("abort_reason"), QStringLiteral("rework_of"),
        QStringLiteral("retest_of"), QStringLiteral("lineage_root_id"),
        QStringLiteral("payload"), QStringLiteral("revision"),
        QStringLiteral("updated_at")
    };
    QString where = QStringLiteral(" WHERE 1=1");
    QVariantList binds;
    appendTextConstraint(where, binds, QStringLiteral("record_id"), options,
                         QStringLiteral("recordId"));
    appendTextConstraint(where, binds, QStringLiteral("run_id"), options,
                         QStringLiteral("runId"));
    appendTextConstraint(where, binds, QStringLiteral("serial_number"), options,
                         QStringLiteral("serialNumber"));
    appendTextConstraint(where, binds, QStringLiteral("batch_number"), options,
                         QStringLiteral("batchNumber"));
    appendTextConstraint(where, binds, QStringLiteral("station_name"), options,
                         QStringLiteral("stationName"));
    appendTextConstraint(where, binds, QStringLiteral("recipe_name"), options,
                         QStringLiteral("recipeName"));
    appendTextConstraint(where, binds, QStringLiteral("recipe_version"), options,
                         QStringLiteral("recipeVersion"));
    appendTextConstraint(where, binds, QStringLiteral("product_code"), options,
                         QStringLiteral("productCode"));
    appendTextConstraint(where, binds, QStringLiteral("template_id"), options,
                         QStringLiteral("templateId"));
    appendTextConstraint(where, binds, QStringLiteral("mode"), options,
                         QStringLiteral("mode"));
    appendTextConstraint(where, binds, QStringLiteral("image_origin"), options,
                         QStringLiteral("imageOrigin"));
    appendTextConstraint(where, binds, QStringLiteral("source"), options,
                         QStringLiteral("source"));
    const QString status = options.value(QStringLiteral("status")).toString().trimmed().toLower();
    if (!status.isEmpty()) {
        where += QStringLiteral(" AND status = ?");
        binds.append(status);
    }
    const QString verdict = options.value(QStringLiteral("verdict")).toString().trimmed().toUpper();
    if (!verdict.isEmpty()) {
        where += QStringLiteral(" AND verdict = ?");
        binds.append(verdict);
    }
    if (options.contains(QStringLiteral("templateVersion"))) {
        where += QStringLiteral(" AND template_version = ?");
        binds.append(options.value(QStringLiteral("templateVersion")).toInt());
    }
    if (options.value(QStringLiteral("hasRework")).toBool()) {
        where += QStringLiteral(" AND rework_of <> ''");
    }
    appendTimeConstraints(where, binds, QStringLiteral("started_at"), options);

    const QVariantMap fieldFilters = options.value(QStringLiteral("fieldFilters")).toMap();
    for (auto it = fieldFilters.constBegin(); it != fieldFilters.constEnd(); ++it) {
        const QString standardColumn = standardColumnForField(it.key());
        if (!standardColumn.isEmpty()) {
            where += QStringLiteral(" AND %1 = ?").arg(standardColumn);
            binds.append(it.value().toString());
            continue;
        }
        where += QStringLiteral(
            " AND EXISTS (SELECT 1 FROM record_field_values rfv "
            "WHERE rfv.record_id = workpieces.record_id AND rfv.field_name = ? "
            "AND rfv.queryable = 1 "
            "AND (rfv.text_value = ? OR rfv.number_value = ? OR rfv.bool_value = ?))");
        binds.append(it.key());
        binds.append(it.value().toString());
        bool numberOk = false;
        const double number = it.value().toDouble(&numberOk);
        binds.append(numberOk && std::isfinite(number)
                     ? number : QVariant());
        binds.append(it.value().typeId() == QMetaType::Bool
                     ? QVariant(it.value().toBool() ? 1 : 0) : QVariant());
    }
    const QVariantMap fieldMin = options.value(QStringLiteral("fieldMin")).toMap();
    for (auto it = fieldMin.constBegin(); it != fieldMin.constEnd(); ++it) {
        where += QStringLiteral(
            " AND EXISTS (SELECT 1 FROM record_field_values rfv "
            "WHERE rfv.record_id = workpieces.record_id AND rfv.field_name = ? "
            "AND rfv.queryable = 1 "
            "AND rfv.number_value >= ?)");
        binds.append(it.key());
        binds.append(it.value().toDouble());
    }
    const QVariantMap fieldMax = options.value(QStringLiteral("fieldMax")).toMap();
    for (auto it = fieldMax.constBegin(); it != fieldMax.constEnd(); ++it) {
        where += QStringLiteral(
            " AND EXISTS (SELECT 1 FROM record_field_values rfv "
            "WHERE rfv.record_id = workpieces.record_id AND rfv.field_name = ? "
            "AND rfv.queryable = 1 "
            "AND rfv.number_value <= ?)");
        binds.append(it.key());
        binds.append(it.value().toDouble());
    }
    if (dataset == QLatin1String("workpieceChain")) {
        const QString recordId = options.value(QStringLiteral("recordId")).toString().trimmed();
        QString root = recordId;
        if (!recordId.isEmpty()) {
            QSqlQuery rootQuery(m_database);
            rootQuery.prepare(QStringLiteral(
                "SELECT lineage_root_id FROM workpieces WHERE record_id = ?"));
            rootQuery.addBindValue(recordId);
            if (rootQuery.exec() && rootQuery.next())
                root = rootQuery.value(0).toString();
        }
        where = QStringLiteral(" WHERE lineage_root_id = ?");
        binds = {root};
    }
    const QString sortField = safeSortField(
        options, fields, QStringLiteral("started_at"));
    const QString sortOrder = options.value(QStringLiteral("sortOrder"), QStringLiteral("desc"))
            .toString().toLower() == QLatin1String("asc")
            ? QStringLiteral("asc") : QStringLiteral("desc");
    const int page = positiveBounded(options, QStringLiteral("page"), 1, 100000000);
    const int pageSize = positiveBounded(options, QStringLiteral("pageSize"), 50, 500);
    QVariantMap result = pagedQueryResult(
        m_database, dataset, fields, QStringLiteral("workpieces"), where, binds,
        sortField, sortOrder, QStringLiteral("started_at"), page, pageSize, error);
    if (error && !error->isEmpty())
        return result;

    QSet<QString> sensitiveFields;
    QSqlQuery sensitive(m_database);
    if (sensitive.exec(QStringLiteral(
            "SELECT DISTINCT field_name FROM record_field_values WHERE sensitive = 1"))) {
        while (sensitive.next())
            sensitiveFields.insert(sensitive.value(0).toString());
    }
    const bool includeSensitive = options.value(QStringLiteral("includeSensitive")).toBool();
    const bool baseSensitiveAllowed =
            options.value(QStringLiteral("baseSensitiveAllowed")).toBool();
    const QString viewerRole =
            options.value(QStringLiteral("viewerRole")).toString().trimmed().toLower();
    // 模板字段可显式声明 sensitiveRoles；未声明时沿用具备
    // production.sensitive.read 能力的默认策略。角色名以 AuthManager 为准。
    QHash<QString, QHash<QString, QSet<QString>>> templateRolePolicies;
    QSet<QString> revealedSensitiveFields;
    QVariantList rows = result.value(QStringLiteral("rows")).toList();
    for (int rowIndex = 0; rowIndex < rows.size(); ++rowIndex) {
        QVariantMap row = rows.at(rowIndex).toMap();
        if (!sensitiveFields.isEmpty()) {
            const QString templateId =
                    row.value(QStringLiteral("template_id")).toString().trimmed();
            const int templateVersion =
                    row.value(QStringLiteral("template_version")).toInt();
            const QString cacheKey =
                    templateId + QLatin1Char('\x1f') + QString::number(templateVersion);
            if (!templateRolePolicies.contains(cacheKey)) {
                templateRolePolicies.insert(
                    cacheKey, templateSensitiveRolePolicies(m_database, templateId,
                                                            templateVersion));
            }
            const QHash<QString, QSet<QString>> policies =
                    templateRolePolicies.value(cacheKey);
            QVariantMap fieldsMap = row.value(QStringLiteral("dynamic_fields")).toMap();
            maskSensitiveFieldMap(fieldsMap, sensitiveFields, policies, includeSensitive,
                                  baseSensitiveAllowed, viewerRole,
                                  &revealedSensitiveFields);
            row.insert(QStringLiteral("dynamic_fields"), fieldsMap);
        }
        rows[rowIndex] = row;
    }
    result.insert(QStringLiteral("rows"), rows);
    QStringList revealedList(revealedSensitiveFields.constBegin(),
                             revealedSensitiveFields.constEnd());
    revealedList.sort();
    result.insert(QStringLiteral("sensitiveAccess"), QVariantMap{
        {QStringLiteral("requested"), includeSensitive},
        {QStringLiteral("role"), viewerRole},
        {QStringLiteral("baseAllowed"), baseSensitiveAllowed},
        {QStringLiteral("fields"), revealedList}
    });
    if (ok)
        *ok = true;
    return result;
}

QVariantMap ProductionJournal::queryInspectionDataset(const QVariantMap &options,
                                                      bool *ok, QString *error) const
{
    const QStringList fields{
        QStringLiteral("id"), QStringLiteral("inspection_id"),
        QStringLiteral("record_id"), QStringLiteral("run_id"),
        QStringLiteral("machine_name"), QStringLiteral("station_name"),
        QStringLiteral("recipe_name"), QStringLiteral("recipe_version"),
        QStringLiteral("product_code"), QStringLiteral("serial_number"),
        QStringLiteral("batch_number"), QStringLiteral("point_id"),
        QStringLiteral("point_index"), QStringLiteral("x_mm"), QStringLiteral("y_mm"),
        QStringLiteral("z_mm"), QStringLiteral("verdict"), QStringLiteral("ok"),
        QStringLiteral("error_message"), QStringLiteral("image_path"),
        QStringLiteral("original_image_path"), QStringLiteral("overlay_image_path"),
        QStringLiteral("image_origin"), QStringLiteral("mode"),
        QStringLiteral("calibration_version"),
        QStringLiteral("calibration_fingerprint"),
        QStringLiteral("calibration_stamps"),
        QStringLiteral("measured_at"), QStringLiteral("payload")
    };
    QString where = QStringLiteral(" WHERE 1=1");
    QVariantList binds;
    appendTextConstraint(where, binds, QStringLiteral("record_id"), options,
                         QStringLiteral("recordId"));
    appendTextConstraint(where, binds, QStringLiteral("run_id"), options,
                         QStringLiteral("runId"));
    appendTextConstraint(where, binds, QStringLiteral("serial_number"), options,
                         QStringLiteral("serialNumber"));
    appendTextConstraint(where, binds, QStringLiteral("batch_number"), options,
                         QStringLiteral("batchNumber"));
    appendTextConstraint(where, binds, QStringLiteral("station_name"), options,
                         QStringLiteral("stationName"));
    appendTextConstraint(where, binds, QStringLiteral("recipe_name"), options,
                         QStringLiteral("recipeName"));
    appendTextConstraint(where, binds, QStringLiteral("recipe_version"), options,
                         QStringLiteral("recipeVersion"));
    appendTextConstraint(where, binds, QStringLiteral("mode"), options,
                         QStringLiteral("mode"));
    appendTextConstraint(where, binds, QStringLiteral("image_origin"), options,
                         QStringLiteral("imageOrigin"));
    const QString verdict = options.value(QStringLiteral("verdict")).toString().trimmed().toUpper();
    if (!verdict.isEmpty()) {
        where += QStringLiteral(" AND verdict = ?");
        binds.append(verdict);
    }
    appendTimeConstraints(where, binds, QStringLiteral("measured_at"), options);
    const QString sortField = safeSortField(
        options, fields, QStringLiteral("measured_at"));
    const QString sortOrder = options.value(QStringLiteral("sortOrder"), QStringLiteral("desc"))
            .toString().toLower() == QLatin1String("asc")
            ? QStringLiteral("asc") : QStringLiteral("desc");
    const int page = positiveBounded(options, QStringLiteral("page"), 1, 100000000);
    const int pageSize = positiveBounded(options, QStringLiteral("pageSize"), 50, 500);
    QVariantMap result = pagedQueryResult(
        m_database, QStringLiteral("inspections"), fields,
        QStringLiteral("inspections"), where, binds, sortField, sortOrder,
        QStringLiteral("measured_at"), page, pageSize, error);
    if (!error || error->isEmpty()) {
        if (ok)
            *ok = true;
    }
    return result;
}

QVariantMap ProductionJournal::queryLogDataset(bool errorsOnly,
                                               const QVariantMap &options,
                                               bool *ok, QString *error) const
{
    const QString table = errorsOnly ? QStringLiteral("production_errors")
                                     : QStringLiteral("production_logs");
    const QString dataset = errorsOnly ? QStringLiteral("errors")
                                       : QStringLiteral("logs");
    const QStringList fields = errorsOnly
            ? QStringList{QStringLiteral("id"), QStringLiteral("event_id"),
                          QStringLiteral("occurred_at"), QStringLiteral("source"),
                          QStringLiteral("error_code"), QStringLiteral("message"),
                          QStringLiteral("run_id"), QStringLiteral("payload")}
            : QStringList{QStringLiteral("id"), QStringLiteral("event_id"),
                          QStringLiteral("occurred_at"), QStringLiteral("log_level"),
                          QStringLiteral("source"), QStringLiteral("message"),
                          QStringLiteral("run_id"), QStringLiteral("payload")};
    QString where = QStringLiteral(" WHERE 1=1");
    QVariantList binds;
    appendTextConstraint(where, binds, QStringLiteral("source"), options,
                         QStringLiteral("source"));
    appendTextConstraint(where, binds, QStringLiteral("run_id"), options,
                         QStringLiteral("runId"));
    if (!errorsOnly)
        appendTextConstraint(where, binds, QStringLiteral("log_level"), options,
                             QStringLiteral("level"));
    else
        appendTextConstraint(where, binds, QStringLiteral("error_code"), options,
                             QStringLiteral("errorCode"));
    appendTimeConstraints(where, binds, QStringLiteral("occurred_at"), options);
    const QString sortField = safeSortField(options, fields, QStringLiteral("occurred_at"));
    const QString sortOrder = options.value(QStringLiteral("sortOrder"), QStringLiteral("desc"))
            .toString().toLower() == QLatin1String("asc")
            ? QStringLiteral("asc") : QStringLiteral("desc");
    const int page = positiveBounded(options, QStringLiteral("page"), 1, 100000000);
    const int pageSize = positiveBounded(options, QStringLiteral("pageSize"), 50, 500);
    QVariantMap result = pagedQueryResult(
        m_database, dataset, fields, table, where, binds, sortField, sortOrder,
        QStringLiteral("occurred_at"), page, pageSize, error);
    if (!error || error->isEmpty()) {
        if (ok)
            *ok = true;
    }
    return result;
}

QVariantMap ProductionJournal::queryOutputDataset(const QVariantMap &options,
                                                  bool *ok, QString *error) const
{
    const QStringList fields{
        QStringLiteral("delivery_id"), QStringLiteral("output_id"),
        QStringLiteral("record_id"), QStringLiteral("dedupe_key"),
        QStringLiteral("payload"), QStringLiteral("status"),
        QStringLiteral("attempts"), QStringLiteral("created_at"),
        QStringLiteral("updated_at"), QStringLiteral("next_attempt_at"),
        QStringLiteral("last_attempt_at"), QStringLiteral("receipt"),
        QStringLiteral("last_error")
    };
    QString where = QStringLiteral(" WHERE 1=1");
    QVariantList binds;
    appendTextConstraint(where, binds, QStringLiteral("output_id"), options,
                         QStringLiteral("outputId"));
    appendTextConstraint(where, binds, QStringLiteral("record_id"), options,
                         QStringLiteral("recordId"));
    const QString status = options.value(QStringLiteral("status")).toString().trimmed().toLower();
    if (status == QLatin1String("retry_due")) {
        where += QStringLiteral(
            " AND status = 'pending' AND (next_attempt_at = '' OR next_attempt_at <= ?)");
        binds.append(nowIso());
    } else if (!status.isEmpty()) {
        where += QStringLiteral(" AND status = ?");
        binds.append(status);
    }
    const QString adapter = options.value(QStringLiteral("adapter")).toString().trimmed();
    if (!adapter.isEmpty()) {
        where += QStringLiteral(
            " AND output_id IN (SELECT output_id FROM output_targets WHERE adapter = ?)");
        binds.append(adapter);
    }
    appendTimeConstraints(where, binds, QStringLiteral("created_at"), options);
    const QString sortField = safeSortField(options, fields, QStringLiteral("updated_at"));
    const QString sortOrder = options.value(QStringLiteral("sortOrder"), QStringLiteral("desc"))
            .toString().toLower() == QLatin1String("asc")
            ? QStringLiteral("asc") : QStringLiteral("desc");
    const int page = positiveBounded(options, QStringLiteral("page"), 1, 100000000);
    const int pageSize = positiveBounded(options, QStringLiteral("pageSize"), 50, 500);
    QVariantMap result = pagedQueryResult(
        m_database, QStringLiteral("outputDeliveries"), fields,
        QStringLiteral("output_deliveries"), where, binds, sortField, sortOrder,
        QStringLiteral("created_at"), page, pageSize, error);
    if (error && !error->isEmpty())
        return result;

    QHash<QString, QVariantMap> targets;
    QSqlQuery targetQuery(m_database);
    if (targetQuery.exec(QStringLiteral(
            "SELECT output_id, name, adapter, configuration, enabled FROM output_targets"))) {
        while (targetQuery.next()) {
            targets.insert(targetQuery.value(0).toString(), {
                {QStringLiteral("name"), targetQuery.value(1).toString()},
                {QStringLiteral("adapter"), targetQuery.value(2).toString()},
                {QStringLiteral("configuration"),
                 decodedJsonValue(targetQuery.value(3)).toMap()},
                {QStringLiteral("enabled"), targetQuery.value(4).toInt() != 0}
            });
        }
    }
    QVariantList rows = result.value(QStringLiteral("rows")).toList();
    const bool includeSensitive =
            options.value(QStringLiteral("includeSensitive")).toBool();
    const bool baseSensitiveAllowed =
            options.value(QStringLiteral("baseSensitiveAllowed")).toBool();
    const QString viewerRole =
            options.value(QStringLiteral("viewerRole")).toString().trimmed().toLower();
    QSet<QString> sensitiveFields;
    QSqlQuery sensitiveQuery(m_database);
    if (sensitiveQuery.exec(QStringLiteral(
            "SELECT DISTINCT field_name FROM record_field_values WHERE sensitive = 1"))) {
        while (sensitiveQuery.next())
            sensitiveFields.insert(sensitiveQuery.value(0).toString());
    }
    QHash<QString, QHash<QString, QSet<QString>>> recordPolicies;
    QHash<QString, QHash<QString, QSet<QString>>> templatePolicies;
    QSet<QString> revealedSensitiveFields;
    for (int index = 0; index < rows.size(); ++index) {
        QVariantMap row = rows.at(index).toMap();
        const QVariantMap target = targets.value(row.value(QStringLiteral("output_id")).toString());
        row.insert(QStringLiteral("target_name"),
                   target.value(QStringLiteral("name")).toString());
        row.insert(QStringLiteral("adapter"),
                   target.value(QStringLiteral("adapter")).toString());
        const QString recordId = row.value(QStringLiteral("record_id")).toString().trimmed();
        if (!recordPolicies.contains(recordId)) {
            QHash<QString, QSet<QString>> policies;
            if (!recordId.isEmpty()) {
                QSqlQuery recordQuery(m_database);
                recordQuery.prepare(QStringLiteral(
                    "SELECT template_id, template_version FROM workpieces "
                    "WHERE record_id = ?"));
                recordQuery.addBindValue(recordId);
                if (recordQuery.exec() && recordQuery.next()) {
                    const QString templateId =
                            recordQuery.value(0).toString().trimmed();
                    const int templateVersion = recordQuery.value(1).toInt();
                    const QString cacheKey =
                            templateId + QLatin1Char('\x1f')
                            + QString::number(templateVersion);
                    if (!templatePolicies.contains(cacheKey)) {
                        templatePolicies.insert(
                            cacheKey, templateSensitiveRolePolicies(
                                m_database, templateId, templateVersion));
                    }
                    policies = templatePolicies.value(cacheKey);
                }
            }
            recordPolicies.insert(recordId, policies);
        }
        const QHash<QString, QSet<QString>> policies =
                recordPolicies.value(recordId);
        if (row.value(QStringLiteral("payload")).metaType().id()
                    == QMetaType::QVariantMap
                && (!sensitiveFields.isEmpty() || !policies.isEmpty())) {
            QVariantMap payload = row.value(QStringLiteral("payload")).toMap();
            maskSensitiveFieldMap(
                payload, sensitiveFields, policies, includeSensitive,
                baseSensitiveAllowed, viewerRole, &revealedSensitiveFields);
            maskSensitivePayloadTree(
                payload, true, sensitiveFields, policies, includeSensitive,
                baseSensitiveAllowed, viewerRole, &revealedSensitiveFields);
            row.insert(QStringLiteral("payload"), payload);
        }
        rows[index] = row;
    }
    result.insert(QStringLiteral("rows"), rows);
    QStringList revealedList(revealedSensitiveFields.constBegin(),
                             revealedSensitiveFields.constEnd());
    revealedList.sort();
    result.insert(QStringLiteral("sensitiveAccess"), QVariantMap{
        {QStringLiteral("requested"), includeSensitive},
        {QStringLiteral("role"), viewerRole},
        {QStringLiteral("baseAllowed"), baseSensitiveAllowed},
        {QStringLiteral("fields"), revealedList}
    });
    QSqlQuery summaryQuery(m_database);
    QVariantMap summary{
        {QStringLiteral("total"), 0},
        {QStringLiteral("pending"), 0},
        {QStringLiteral("acknowledged"), 0},
        {QStringLiteral("failed"), 0},
        {QStringLiteral("retry_due"), 0}
    };
    summaryQuery.prepare(QStringLiteral(R"SQL(
SELECT
    COUNT(*),
    COALESCE(SUM(CASE WHEN status = 'pending' THEN 1 ELSE 0 END), 0),
    COALESCE(SUM(CASE WHEN status = 'acknowledged' THEN 1 ELSE 0 END), 0),
    COALESCE(SUM(CASE WHEN status = 'failed' THEN 1 ELSE 0 END), 0),
    COALESCE(SUM(CASE WHEN status = 'pending'
                           AND (next_attempt_at = '' OR next_attempt_at <= ?)
                      THEN 1 ELSE 0 END), 0)
FROM output_deliveries
)SQL"));
    summaryQuery.addBindValue(nowIso());
    if (summaryQuery.exec() && summaryQuery.next()) {
        summary.insert(QStringLiteral("total"), summaryQuery.value(0).toInt());
        summary.insert(QStringLiteral("pending"), summaryQuery.value(1).toInt());
        summary.insert(QStringLiteral("acknowledged"), summaryQuery.value(2).toInt());
        summary.insert(QStringLiteral("failed"), summaryQuery.value(3).toInt());
        summary.insert(QStringLiteral("retry_due"), summaryQuery.value(4).toInt());
    }
    result.insert(QStringLiteral("summary"), summary);
    if (ok)
        *ok = true;
    return result;
}

QVariantMap ProductionJournal::queryOutputTargets(bool *ok, QString *error) const
{
    QVariantMap result{
        {QStringLiteral("dataset"), QStringLiteral("outputTargets")},
        {QStringLiteral("columns"),
         QStringList{QStringLiteral("output_id"), QStringLiteral("name"),
                     QStringLiteral("adapter"), QStringLiteral("configuration"),
                     QStringLiteral("enabled"), QStringLiteral("created_at"),
                     QStringLiteral("updated_at")}},
        {QStringLiteral("rows"), QVariantList{}},
        {QStringLiteral("total"), 0},
        {QStringLiteral("page"), 1},
        {QStringLiteral("pageSize"), 100},
        {QStringLiteral("local"), true}
    };
    QSqlQuery query(m_database);
    if (!query.exec(QStringLiteral(
            "SELECT output_id, name, adapter, configuration, enabled, created_at, updated_at "
            "FROM output_targets ORDER BY adapter, name"))) {
        if (error)
            *error = query.lastError().text().trimmed();
        return result;
    }
    QVariantList rows;
    while (query.next()) {
        rows.append(QVariantMap{
            {QStringLiteral("output_id"), query.value(0).toString()},
            {QStringLiteral("name"), query.value(1).toString()},
            {QStringLiteral("adapter"), query.value(2).toString()},
            {QStringLiteral("configuration"), decodedJsonValue(query.value(3))},
            {QStringLiteral("enabled"), query.value(4).toInt() != 0},
            {QStringLiteral("created_at"), query.value(5).toString()},
            {QStringLiteral("updated_at"), query.value(6).toString()}
        });
    }
    result.insert(QStringLiteral("rows"), rows);
    result.insert(QStringLiteral("total"), rows.size());
    if (ok)
        *ok = true;
    return result;
}

QVariantMap ProductionJournal::queryDeliveryEventDataset(const QVariantMap &options,
                                                         bool *ok, QString *error) const
{
    const QStringList fields{
        QStringLiteral("event_id"), QStringLiteral("delivery_id"),
        QStringLiteral("output_id"), QStringLiteral("record_id"),
        QStringLiteral("occurred_at"), QStringLiteral("outcome"),
        QStringLiteral("receipt"), QStringLiteral("error_text")
    };
    QVariantMap result{
        {QStringLiteral("dataset"), QStringLiteral("deliveryEvents")},
        {QStringLiteral("columns"), fields},
        {QStringLiteral("rows"), QVariantList{}},
        {QStringLiteral("total"), 0},
        {QStringLiteral("page"), 1},
        {QStringLiteral("pageSize"), 50},
        {QStringLiteral("local"), true}
    };
    const QString requestedSort =
            options.value(QStringLiteral("sortField"),
                          QStringLiteral("occurred_at")).toString();
    if (!fields.contains(requestedSort)) {
        if (error)
            *error = QStringLiteral("不允许的排序字段：%1").arg(requestedSort);
        return result;
    }
    const QString sortOrder =
            options.value(QStringLiteral("sortOrder")).toString().toLower()
            == QLatin1String("asc") ? QStringLiteral("asc") : QStringLiteral("desc");
    const int page = positiveBounded(options, QStringLiteral("page"), 1, 100000000);
    const int pageSize = positiveBounded(options, QStringLiteral("pageSize"), 50, 500);
    QString where = QStringLiteral(" WHERE 1=1");
    QVariantList binds;
    appendTextConstraint(where, binds, QStringLiteral("de.delivery_id"), options,
                         QStringLiteral("deliveryId"));
    appendTextConstraint(where, binds, QStringLiteral("od.output_id"), options,
                         QStringLiteral("outputId"));
    appendTextConstraint(where, binds, QStringLiteral("od.record_id"), options,
                         QStringLiteral("recordId"));
    const QString outcome = options.value(QStringLiteral("outcome"),
                                          options.value(QStringLiteral("status")))
            .toString().trimmed().toLower();
    if (!outcome.isEmpty()) {
        where += QStringLiteral(" AND de.outcome = ?");
        binds.append(outcome);
    }
    appendTimeConstraints(where, binds, QStringLiteral("de.occurred_at"), options);
    auto sortExpression = [](const QString &field) {
        if (field == QLatin1String("output_id"))
            return QStringLiteral("od.output_id");
        if (field == QLatin1String("record_id"))
            return QStringLiteral("od.record_id");
        return QStringLiteral("de.") + field;
    };
    const QString from = QStringLiteral(
        " FROM delivery_events de "
        "LEFT JOIN output_deliveries od ON od.delivery_id = de.delivery_id");

    QSqlQuery count(m_database);
    count.prepare(QStringLiteral("SELECT COUNT(*)") + from + where);
    for (const QVariant &value : std::as_const(binds))
        count.addBindValue(value);
    if (!count.exec() || !count.next()) {
        if (error)
            *error = count.lastError().text().trimmed();
        return result;
    }
    const int total = count.value(0).toInt();

    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(
        "SELECT de.event_id, de.delivery_id, od.output_id, od.record_id, "
        "de.occurred_at, de.outcome, de.receipt, de.error_text")
        + from + where
        + QStringLiteral(" ORDER BY %1 %2 LIMIT ? OFFSET ?")
              .arg(sortExpression(requestedSort),
                   sortOrder == QLatin1String("asc")
                   ? QStringLiteral("ASC") : QStringLiteral("DESC")));
    for (const QVariant &value : std::as_const(binds))
        query.addBindValue(value);
    query.addBindValue(pageSize);
    query.addBindValue((page - 1) * pageSize);
    if (!query.exec()) {
        if (error)
            *error = query.lastError().text().trimmed();
        return result;
    }
    QVariantList rows;
    while (query.next()) {
        QVariantMap row;
        for (int index = 0; index < fields.size(); ++index)
            row.insert(fields.at(index),
                       queryValueForColumn(fields.at(index), query.value(index)));
        rows.append(row);
    }
    result.insert(QStringLiteral("rows"), rows);
    result.insert(QStringLiteral("total"), total);
    result.insert(QStringLiteral("page"), page);
    result.insert(QStringLiteral("pageSize"), pageSize);
    result.insert(QStringLiteral("sortField"), requestedSort);
    result.insert(QStringLiteral("sortOrder"), sortOrder);
    if (ok)
        *ok = true;
    return result;
}

QVariantMap ProductionJournal::queryAttachmentDataset(const QVariantMap &options,
                                                      bool *ok, QString *error) const
{
    const QStringList queryFields{
        QStringLiteral("attachment_id"), QStringLiteral("record_id"),
        QStringLiteral("kind"), QStringLiteral("original_path"),
        QStringLiteral("path"), QStringLiteral("sha256"),
        QStringLiteral("byte_size"), QStringLiteral("captured_at"),
        QStringLiteral("created_at"), QStringLiteral("missing")
    };
    const QStringList resultFields = queryFields + QStringList{
        QStringLiteral("serial_number"), QStringLiteral("batch_number"),
        QStringLiteral("station_name"), QStringLiteral("camera_id"),
        QStringLiteral("recipe_name"), QStringLiteral("recipe_version"),
        QStringLiteral("product_code"), QStringLiteral("template_id"),
        QStringLiteral("template_version"), QStringLiteral("exists_now")
    };
    QString where = QStringLiteral(" WHERE 1=1");
    QVariantList binds;
    appendTextConstraint(where, binds, QStringLiteral("record_id"), options,
                         QStringLiteral("recordId"));
    appendTextConstraint(where, binds, QStringLiteral("kind"), options,
                         QStringLiteral("kind"));
    for (const auto &filter : {
             QPair<QString, QString>{QStringLiteral("serial_number"),
                                     QStringLiteral("serialNumber")},
             QPair<QString, QString>{QStringLiteral("batch_number"),
                                     QStringLiteral("batchNumber")},
             QPair<QString, QString>{QStringLiteral("station_name"),
                                     QStringLiteral("stationName")},
             QPair<QString, QString>{QStringLiteral("camera_id"),
                                     QStringLiteral("cameraId")}}) {
        const QString value = options.value(filter.second).toString().trimmed();
        if (value.isEmpty())
            continue;
        where += QStringLiteral(
            " AND EXISTS (SELECT 1 FROM workpieces w "
            "WHERE w.record_id = attachments.record_id AND w.%1 = ?)")
                .arg(filter.first);
        binds.append(value);
    }
    if (options.contains(QStringLiteral("missing"))) {
        where += QStringLiteral(" AND missing = ?");
        binds.append(options.value(QStringLiteral("missing")).toBool() ? 1 : 0);
    }
    appendTimeConstraints(where, binds, QStringLiteral("captured_at"), options);
    const QString sortField = safeSortField(
        options, queryFields, QStringLiteral("captured_at"));
    const QString sortOrder = options.value(QStringLiteral("sortOrder"), QStringLiteral("desc"))
            .toString().toLower() == QLatin1String("asc")
            ? QStringLiteral("asc") : QStringLiteral("desc");
    const int page = positiveBounded(options, QStringLiteral("page"), 1, 100000000);
    const int pageSize = positiveBounded(options, QStringLiteral("pageSize"), 50, 500);
    QVariantMap result = pagedQueryResult(
        m_database, QStringLiteral("attachments"), queryFields,
        QStringLiteral("attachments"), where, binds, sortField, sortOrder,
        QStringLiteral("captured_at"), page, pageSize, error);
    if (error && !error->isEmpty())
        return result;
    QVariantList rows = result.value(QStringLiteral("rows")).toList();
    for (int index = 0; index < rows.size(); ++index) {
        QVariantMap row = rows.at(index).toMap();
        QSqlQuery recordQuery(m_database);
        recordQuery.prepare(QStringLiteral(
            "SELECT serial_number, batch_number, station_name, camera_id, "
            "recipe_name, recipe_version, product_code, template_id, template_version "
            "FROM workpieces WHERE record_id = ?"));
        recordQuery.addBindValue(row.value(QStringLiteral("record_id")));
        if (recordQuery.exec() && recordQuery.next()) {
            row.insert(QStringLiteral("serial_number"),
                       recordQuery.value(0).toString());
            row.insert(QStringLiteral("batch_number"),
                       recordQuery.value(1).toString());
            row.insert(QStringLiteral("station_name"),
                       recordQuery.value(2).toString());
            row.insert(QStringLiteral("camera_id"),
                       recordQuery.value(3).toString());
            row.insert(QStringLiteral("recipe_name"),
                       recordQuery.value(4).toString());
            row.insert(QStringLiteral("recipe_version"),
                       recordQuery.value(5).toString());
            row.insert(QStringLiteral("product_code"),
                       recordQuery.value(6).toString());
            row.insert(QStringLiteral("template_id"),
                       recordQuery.value(7).toString());
            row.insert(QStringLiteral("template_version"),
                       recordQuery.value(8).toInt());
        }
        const QString path = row.value(QStringLiteral("path")).toString();
        row.insert(QStringLiteral("exists_now"),
                   !path.isEmpty() && QFileInfo::exists(path));
        rows[index] = row;
    }
    result.insert(QStringLiteral("columns"), resultFields);
    result.insert(QStringLiteral("rows"), rows);
    if (ok)
        *ok = true;
    return result;
}

QVariantMap ProductionJournal::queryHistory(const QVariantMap &options,
                                            bool *ok, QString *error) const
{
    const QStringList fields{
        QStringLiteral("event_id"), QStringLiteral("record_id"),
        QStringLiteral("event_type"), QStringLiteral("original_record_id"),
        QStringLiteral("actor"), QStringLiteral("occurred_at"),
        QStringLiteral("payload")
    };
    QString where = QStringLiteral(" WHERE 1=1");
    QVariantList binds;
    const QString recordId = options.value(QStringLiteral("recordId")).toString().trimmed();
    if (!recordId.isEmpty()) {
        QString root = recordId;
        QSqlQuery rootQuery(m_database);
        rootQuery.prepare(QStringLiteral(
            "SELECT lineage_root_id FROM workpieces WHERE record_id = ?"));
        rootQuery.addBindValue(recordId);
        if (rootQuery.exec() && rootQuery.next())
            root = rootQuery.value(0).toString();
        where += QStringLiteral(
            " AND record_id IN (SELECT record_id FROM workpieces WHERE lineage_root_id = ?)");
        binds.append(root);
    }
    appendTextConstraint(where, binds, QStringLiteral("event_type"), options,
                         QStringLiteral("eventType"));
    appendTimeConstraints(where, binds, QStringLiteral("occurred_at"), options);
    const QString sortField = safeSortField(options, fields, QStringLiteral("occurred_at"));
    const int page = positiveBounded(options, QStringLiteral("page"), 1, 100000000);
    const int pageSize = positiveBounded(options, QStringLiteral("pageSize"), 100, 500);
    QVariantMap result = pagedQueryResult(
        m_database, QStringLiteral("workpieceHistory"), fields,
        QStringLiteral("record_events"), where, binds, sortField,
        options.value(QStringLiteral("sortOrder"), QStringLiteral("asc")).toString(),
        QStringLiteral("occurred_at"), page, pageSize, error);
    if (!error || error->isEmpty()) {
        const bool includeSensitive =
                options.value(QStringLiteral("includeSensitive")).toBool();
        const bool baseSensitiveAllowed =
                options.value(QStringLiteral("baseSensitiveAllowed")).toBool();
        const QString viewerRole =
                options.value(QStringLiteral("viewerRole")).toString().trimmed().toLower();
        QSet<QString> sensitiveFields;
        QSqlQuery sensitiveQuery(m_database);
        if (sensitiveQuery.exec(QStringLiteral(
                "SELECT DISTINCT field_name FROM record_field_values WHERE sensitive = 1"))) {
            while (sensitiveQuery.next())
                sensitiveFields.insert(sensitiveQuery.value(0).toString());
        }
        QVariantList rows = result.value(QStringLiteral("rows")).toList();
        QSet<QString> revealedSensitiveFields;
        if (!sensitiveFields.isEmpty()) {
            QHash<QString, QHash<QString, QSet<QString>>> recordPolicies;
            for (int rowIndex = 0; rowIndex < rows.size(); ++rowIndex) {
                QVariantMap row = rows.at(rowIndex).toMap();
                const QString eventRecordId =
                        row.value(QStringLiteral("record_id")).toString().trimmed();
                if (!recordPolicies.contains(eventRecordId)) {
                    QHash<QString, QSet<QString>> policies;
                    QSqlQuery recordQuery(m_database);
                    recordQuery.prepare(QStringLiteral(
                        "SELECT template_id, template_version FROM workpieces "
                        "WHERE record_id = ?"));
                    recordQuery.addBindValue(eventRecordId);
                    if (recordQuery.exec() && recordQuery.next()) {
                        policies = templateSensitiveRolePolicies(
                            m_database, recordQuery.value(0).toString(),
                            recordQuery.value(1).toInt());
                    }
                    recordPolicies.insert(eventRecordId, policies);
                }
                if (row.value(QStringLiteral("payload")).metaType().id()
                        == QMetaType::QVariantMap) {
                    QVariantMap payload =
                            row.value(QStringLiteral("payload")).toMap();
                    maskSensitivePayloadTree(
                        payload, false, sensitiveFields,
                        recordPolicies.value(eventRecordId), includeSensitive,
                        baseSensitiveAllowed, viewerRole, &revealedSensitiveFields);
                    row.insert(QStringLiteral("payload"), payload);
                }
                rows[rowIndex] = row;
            }
        }
        result.insert(QStringLiteral("rows"), rows);
        QStringList revealedList(revealedSensitiveFields.constBegin(),
                                 revealedSensitiveFields.constEnd());
        revealedList.sort();
        result.insert(QStringLiteral("sensitiveAccess"), QVariantMap{
            {QStringLiteral("requested"), includeSensitive},
            {QStringLiteral("role"), viewerRole},
            {QStringLiteral("baseAllowed"), baseSensitiveAllowed},
            {QStringLiteral("fields"), revealedList}
        });
        if (ok)
            *ok = true;
    }
    return result;
}

QVariantMap ProductionJournal::queryStatistics(const QVariantMap &options,
                                               bool *ok, QString *error) const
{
    QVariantMap result{
        {QStringLiteral("dataset"), QStringLiteral("productionStats")},
        {QStringLiteral("columns"),
         QStringList{QStringLiteral("shift_start"), QStringLiteral("started"),
                     QStringLiteral("completed"), QStringLiteral("aborted"),
                     QStringLiteral("ok"), QStringLiteral("ng"),
                     QStringLiteral("yield_percent"), QStringLiteral("avg_cycle_ms"),
                     QStringLiteral("p50_cycle_ms"), QStringLiteral("p95_cycle_ms"),
                     QStringLiteral("min_cycle_ms"), QStringLiteral("max_cycle_ms"),
                     QStringLiteral("downtime_ms"),
                     QStringLiteral("downtime_count"),
                     QStringLiteral("downtime_reasons"),
                     QStringLiteral("top_downtime_reason"),
                     QStringLiteral("product_change_count")}},
        {QStringLiteral("rows"), QVariantList{}},
        {QStringLiteral("summary"), QVariantMap{}},
        {QStringLiteral("total"), 0},
        {QStringLiteral("page"), 1},
        {QStringLiteral("pageSize"), 100},
        {QStringLiteral("local"), true}
    };
    QString where = QStringLiteral(" WHERE 1=1");
    QVariantList binds;
    QString mode = options.value(QStringLiteral("mode")).toString().trimmed();
    if (mode.isEmpty())
        mode = QStringLiteral("production");
    if (mode != QLatin1String("*")) {
        where += QStringLiteral(" AND mode = ?");
        binds.append(mode);
    }
    appendTextConstraint(where, binds, QStringLiteral("station_name"), options,
                         QStringLiteral("stationName"));
    appendTextConstraint(where, binds, QStringLiteral("recipe_name"), options,
                         QStringLiteral("recipeName"));
    appendTextConstraint(where, binds, QStringLiteral("recipe_version"), options,
                         QStringLiteral("recipeVersion"));
    appendTextConstraint(where, binds, QStringLiteral("template_id"), options,
                         QStringLiteral("templateId"));
    appendTimeConstraints(where, binds, QStringLiteral("started_at"), options);
    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(
        "SELECT started_at, finished_at, status, verdict, ok, cycle_ms, aborted, "
        "abort_reason, product_code "
        "FROM workpieces%1 ORDER BY started_at").arg(where));
    for (const QVariant &value : binds)
        query.addBindValue(value);
    if (!query.exec()) {
        if (error)
            *error = query.lastError().text().trimmed();
        return result;
    }

    struct Bucket {
        QString label;
        QDateTime start;
        int started{0};
        int completed{0};
        int aborted{0};
        int ok{0};
        int ng{0};
        QList<double> cycles;
        qint64 downtimeMs{0};
        int downtimeCount{0};
        QMap<QString, int> downtimeReasons;
        int productChanges{0};
        QString lastProductCode;
    };
    const int shiftStartHour = qBound(
        0, options.value(QStringLiteral("shiftStartHour"),
                         m_options.value(QStringLiteral("shiftStartHour"), 8)).toInt(), 23);
    const int shiftHours = qBound(
        1, options.value(QStringLiteral("shiftHours"),
                         m_options.value(QStringLiteral("shiftHours"), 12)).toInt(), 24);
    QMap<QString, Bucket> buckets;
    Bucket summary;
    while (query.next()) {
        QDateTime started = QDateTime::fromString(query.value(0).toString(), Qt::ISODateWithMs);
        if (!started.isValid())
            started = QDateTime::fromString(query.value(0).toString(), Qt::ISODate);
        QDateTime shiftStart;
        QString label;
        if (started.isValid()) {
            const QDateTime local = started.toLocalTime();
            QDateTime anchor(local.date(), QTime(shiftStartHour, 0), local.timeZone());
            if (local < anchor)
                anchor = anchor.addDays(-1);
            const qint64 interval = qint64(shiftHours) * 3600;
            const qint64 slot = qMax<qint64>(0, anchor.secsTo(local)) / interval;
            shiftStart = anchor.addSecs(slot * interval);
            label = shiftStart.toString(QStringLiteral("yyyy-MM-dd HH:mm"));
        } else {
            label = QStringLiteral("unknown");
        }
        Bucket &bucket = buckets[label];
        bucket.label = label;
        bucket.start = shiftStart;
        auto add = [&query](Bucket &target) {
            ++target.started;
            const QString status = query.value(2).toString();
            if (status == QLatin1String("completed"))
                ++target.completed;
            else if (status == QLatin1String("aborted"))
                ++target.aborted;
            const bool completedOk = status == QLatin1String("completed")
                    && (query.value(4).isNull() ? query.value(3).toString()
                                                    == QLatin1String("OK")
                                                : query.value(4).toInt() != 0);
            if (status == QLatin1String("completed")) {
                if (completedOk)
                    ++target.ok;
                else
                    ++target.ng;
                const QVariant cycle = query.value(5);
                if (!cycle.isNull() && cycle.toDouble() >= 0.0)
                    target.cycles.append(cycle.toDouble());
            } else if (status == QLatin1String("aborted")) {
                ++target.downtimeCount;
                const QVariant cycle = query.value(5);
                if (!cycle.isNull() && cycle.toDouble() >= 0.0)
                    target.downtimeMs += cycle.toLongLong();
                QString reason = query.value(7).toString().trimmed();
                if (reason.isEmpty())
                    reason = QStringLiteral("unknown");
                target.downtimeReasons[reason] += 1;
            }
            const QString productCode = query.value(8).toString().trimmed();
            if (!productCode.isEmpty()) {
                if (!target.lastProductCode.isEmpty()
                        && target.lastProductCode != productCode)
                    ++target.productChanges;
                target.lastProductCode = productCode;
            }
        };
        add(bucket);
        add(summary);
    }

    auto rowFor = [](const Bucket &bucket) {
        QList<double> cycles = bucket.cycles;
        double cycleSum = 0.0;
        for (double value : cycles)
            cycleSum += value;
        const int finished = bucket.completed + bucket.aborted;
        const double yield = bucket.completed > 0
                ? 100.0 * bucket.ok / bucket.completed : 0.0;
        QString topDowntimeReason;
        int topDowntimeReasonCount = -1;
        QVariantMap downtimeReasons;
        for (auto it = bucket.downtimeReasons.constBegin();
             it != bucket.downtimeReasons.constEnd(); ++it) {
            downtimeReasons.insert(it.key(), it.value());
            if (it.value() > topDowntimeReasonCount) {
                topDowntimeReason = it.key();
                topDowntimeReasonCount = it.value();
            }
        }
        return QVariantMap{
            {QStringLiteral("shift_start"), bucket.label},
            {QStringLiteral("started"), bucket.started},
            {QStringLiteral("completed"), bucket.completed},
            {QStringLiteral("aborted"), bucket.aborted},
            {QStringLiteral("ok"), bucket.ok},
            {QStringLiteral("ng"), bucket.ng},
            {QStringLiteral("yield_percent"), yield},
            {QStringLiteral("avg_cycle_ms"),
             cycles.isEmpty() ? 0.0 : cycleSum / cycles.size()},
            {QStringLiteral("p50_cycle_ms"), percentile(cycles, 0.50)},
            {QStringLiteral("p95_cycle_ms"), percentile(cycles, 0.95)},
            {QStringLiteral("min_cycle_ms"),
             cycles.isEmpty() ? 0.0 : *std::min_element(cycles.begin(), cycles.end())},
            {QStringLiteral("max_cycle_ms"),
             cycles.isEmpty() ? 0.0 : *std::max_element(cycles.begin(), cycles.end())},
            {QStringLiteral("downtime_ms"), bucket.downtimeMs},
            {QStringLiteral("downtime_count"), bucket.downtimeCount},
            {QStringLiteral("downtime_reasons"), downtimeReasons},
            {QStringLiteral("top_downtime_reason"), topDowntimeReason},
            {QStringLiteral("product_change_count"), bucket.productChanges},
            {QStringLiteral("finished"), finished}
        };
    };
    QVariantList rows;
    for (auto it = buckets.constBegin(); it != buckets.constEnd(); ++it)
        rows.append(rowFor(it.value()));
    result.insert(QStringLiteral("rows"), rows);
    result.insert(QStringLiteral("summary"), rowFor(summary));
    result.insert(QStringLiteral("total"), rows.size());
    result.insert(QStringLiteral("shiftStartHour"), shiftStartHour);
    result.insert(QStringLiteral("shiftHours"), shiftHours);
    if (ok)
        *ok = true;
    return result;
}

QVariantMap ProductionJournal::nextPendingJob(int kind)
{
    if (!isOpen())
        return {};
    QSqlQuery query(m_database);
    QString sql = QStringLiteral(
        "SELECT job_id, kind, record_id, dedupe_key, payload, attempts, created_at "
        "FROM outbox WHERE status = 'pending' "
        "AND (next_attempt_at = '' OR next_attempt_at <= ?)");
    if (kind >= 0)
        sql += QStringLiteral(" AND kind = ?");
    sql += QStringLiteral(" ORDER BY created_at ASC, rowid ASC LIMIT 1");
    query.prepare(sql);
    query.addBindValue(nowIso());
    if (kind >= 0)
        query.addBindValue(kind);
    if (!query.exec() || !query.next())
        return {};
    return {
        {QStringLiteral("jobId"), query.value(0).toString()},
        {QStringLiteral("kind"), query.value(1).toInt()},
        {QStringLiteral("recordId"), query.value(2).toString()},
        {QStringLiteral("dedupeKey"), query.value(3).toString()},
        {QStringLiteral("payload"), decodedJsonValue(query.value(4)).toMap()},
        {QStringLiteral("attempts"), query.value(5).toInt()},
        {QStringLiteral("createdAt"), query.value(6).toString()}
    };
}

bool ProductionJournal::markSynced(const QString &jobId, int kind)
{
    if (!isOpen() || jobId.isEmpty())
        return false;
    if (!beginTransaction())
        return false;
    QSqlQuery select(m_database);
    select.prepare(QStringLiteral("SELECT dedupe_key FROM outbox WHERE job_id = ?"));
    select.addBindValue(jobId);
    if (!select.exec() || !select.next()) {
        rollbackTransaction();
        return false;
    }
    const QString dedupeKey = select.value(0).toString();
    const QString timestamp = nowIso();
    QSqlQuery receipt(m_database);
    receipt.prepare(QStringLiteral(R"SQL(
INSERT OR REPLACE INTO sync_receipts (dedupe_key, job_id, kind, synced_at)
VALUES (?, ?, ?, ?)
)SQL"));
    receipt.addBindValue(dedupeKey);
    receipt.addBindValue(jobId);
    receipt.addBindValue(kind);
    receipt.addBindValue(timestamp);
    if (!receipt.exec()) {
        rollbackTransaction();
        return false;
    }
    QSqlQuery remove(m_database);
    remove.prepare(QStringLiteral("DELETE FROM outbox WHERE job_id = ?"));
    remove.addBindValue(jobId);
    if (!remove.exec()) {
        rollbackTransaction();
        return false;
    }
    if (!commitTransaction()) {
        rollbackTransaction();
        return false;
    }
    return true;
}

bool ProductionJournal::markFailed(const QString &jobId, int kind,
                                   const QString &errorText, bool retryable,
                                   int delayMs)
{
    if (!isOpen() || jobId.isEmpty())
        return false;
    const QString timestamp = nowIso();
    const QString nextAttempt = retryable
            ? QDateTime::currentDateTimeUtc().addMSecs(qMax(0, delayMs))
                  .toString(Qt::ISODateWithMs)
            : QStringLiteral("");
    const QString normalizedError = nonNullText(errorText.trimmed());
    QSqlQuery update(m_database);
    update.prepare(QStringLiteral(R"SQL(
UPDATE outbox SET
    status = ?, attempts = attempts + 1, updated_at = ?,
    next_attempt_at = ?, last_error = ?
WHERE job_id = ? AND kind = ?
)SQL"));
    update.addBindValue(retryable ? QStringLiteral("pending") : QStringLiteral("failed"));
    update.addBindValue(timestamp);
    update.addBindValue(nextAttempt);
    update.addBindValue(normalizedError);
    update.addBindValue(jobId);
    update.addBindValue(kind);
    return update.exec() && update.numRowsAffected() > 0;
}

bool ProductionJournal::retryFailedJobs(QString *error)
{
    if (!isOpen()) {
        if (error)
            *error = QStringLiteral("本地生产数据账本不可用");
        return false;
    }
    QSqlQuery update(m_database);
    update.prepare(QStringLiteral(R"SQL(
UPDATE outbox SET status = 'pending', attempts = 0, next_attempt_at = '',
                  last_error = '', updated_at = ?
WHERE status = 'failed'
)SQL"));
    update.addBindValue(nowIso());
    if (!update.exec()) {
        if (error)
            *error = update.lastError().text().trimmed();
        return false;
    }
    return true;
}

PostgresWorker::PostgresWorker(QObject *parent)
    : QObject(parent)
{
    m_retryTimer = new QTimer(this);
    m_retryTimer->setSingleShot(true);
    connect(m_retryTimer, &QTimer::timeout, this, [this]() {
        if (m_desired && !m_connected)
            connectDatabase(m_settings);
    });
}

PostgresWorker::~PostgresWorker()
{
    closeDatabase();
    if (m_journal) {
        m_journal->close();
        delete m_journal;
        m_journal = nullptr;
    }
}

void PostgresWorker::openJournal(const QString &baseDirectory,
                                 const QVariantMap &options)
{
    if (m_journal) {
        m_journal->close();
        delete m_journal;
        m_journal = nullptr;
    }
    auto *journal = new ProductionJournal;
    QString error;
    if (!journal->open(baseDirectory, options, &error)) {
        emit journalError(error.isEmpty()
                          ? QStringLiteral("无法打开本地生产数据账本") : error);
        delete journal;
        publishJournalState();
        return;
    }
    m_journal = journal;
    publishJournalState();
}

void PostgresWorker::configureJournal(const QVariantMap &options)
{
    if (!m_journal || !m_journal->isOpen())
        return;
    QString error;
    if (!m_journal->configure(options, &error))
        emit journalError(error);
    publishJournalState();
}

void PostgresWorker::registerTemplate(const QString &templateId, int version,
                                      const QString &name,
                                      const QVariantMap &schema)
{
    if (!m_journal || !m_journal->isOpen()) {
        const QString message = QStringLiteral("本地生产数据账本不可用");
        emit journalError(message);
        emit recordTemplateRegistered(false, templateId, version, {}, message);
        return;
    }
    QString error;
    const bool ok = m_journal->registerTemplate(
        templateId, version, name, schema, &error);
    if (!ok)
        emit journalError(error);
    QString checksum;
    if (ok) {
        checksum = m_journal->templateVersion(templateId.trimmed(), version,
                                              nullptr, nullptr)
                .value(QStringLiteral("checksum")).toString();
    }
    emit recordTemplateRegistered(ok, templateId, version, checksum,
                                  ok ? QString() : error);
    if (ok && m_connected && !syncJournalMetadata())
        emit journalError(QStringLiteral("记录模板已发布，但镜像到 PostgreSQL 失败"));
    publishJournalState();
}

void PostgresWorker::registerQualitySpec(const QVariantMap &spec)
{
    const QString specId = recordTextFromMap(
        spec, {QStringLiteral("specId"), QStringLiteral("spec_id"),
               QStringLiteral("qualitySpecId")});
    const int version = spec.value(QStringLiteral("version"),
                                   spec.value(QStringLiteral("specVersion"), 0)).toInt();
    if (!m_journal || !m_journal->isOpen()) {
        const QString message = QStringLiteral("本地生产数据账本不可用");
        emit journalError(message);
        emit qualitySpecRegistered(false, specId, version, message);
        return;
    }
    QString error;
    const bool ok = m_journal->registerQualitySpec(spec, &error);
    if (!ok)
        emit journalError(error);
    emit qualitySpecRegistered(ok, specId, version,
                               ok ? QString() : error);
    if (ok && m_connected && !syncJournalMetadata())
        emit journalError(QStringLiteral("质量规格已发布，但镜像到 PostgreSQL 失败"));
    publishJournalState();
}

int PostgresWorker::nextQualitySpecVersion(const QString &specId)
{
    if (!m_journal || !m_journal->isOpen())
        return 0;
    return m_journal->nextQualitySpecVersion(specId);
}

void PostgresWorker::resolveNextQualitySpecVersion(quint64 requestId,
                                                   const QString &specId)
{
    const int version = nextQualitySpecVersion(specId.trimmed());
    emit qualitySpecNextVersionResolved(requestId, specId, version);
}

void PostgresWorker::configureOutput(const QString &outputId, const QString &name,
                                     const QString &adapter,
                                     const QVariantMap &configuration,
                                     bool enabled)
{
    if (!m_journal || !m_journal->isOpen()) {
        const QString error = QStringLiteral("本地生产数据账本不可用");
        emit journalError(error);
        emit outputTargetConfigured(false, outputId, error);
        return;
    }
    QString error;
    if (!m_journal->configureOutput(outputId, name, adapter, configuration,
                                    enabled, &error)) {
        emit journalError(error);
        emit outputTargetConfigured(false, outputId, error);
        return;
    }
    QString warning;
    if (m_connected && !syncJournalMetadata()) {
        warning = QStringLiteral("输出目标已保存，但镜像到 PostgreSQL 失败");
        emit journalError(warning);
    }
    publishJournalState();
    emit outputTargetConfigured(true, outputId, warning);
}

void PostgresWorker::publishJournalState()
{
    if (!m_journal || !m_journal->isOpen()) {
        emit journalStateChanged(0, 0, 0, 0, false, {});
        emit journalMetadataChanged({});
        emit pendingChanged(m_queue.size());
        return;
    }
    const QVariantMap counts = m_journal->stateCounts();
    const int pending = counts.value(QStringLiteral("pending")).toInt();
    const int failed = counts.value(QStringLiteral("failed")).toInt();
    emit journalStateChanged(counts.value(QStringLiteral("localSaved")).toInt(),
                             pending, failed,
                             counts.value(QStringLiteral("synced")).toInt(),
                             counts.value(QStringLiteral("limitReached")).toBool(),
                             counts.value(QStringLiteral("path")).toString());
    emit journalMetadataChanged(counts);
    emit pendingChanged(pending + failed);
}

void PostgresWorker::connectDatabase(const QVariantMap &settings)
{
    m_desired = settings.value(QStringLiteral("enabled")).toBool();
    m_settings = settings;
    m_retryTimer->stop();
    if (!m_desired) {
        closeDatabase();
        publishConnectionState(false, false, QStringLiteral("生产数据写入未启用"), QString());
        return;
    }

    m_connecting = true;
    publishConnectionState(false, true, QStringLiteral("正在连接 PostgreSQL"), QString());
    if (!openDatabase(settings)) {
        m_connecting = false;
        scheduleReconnect();
        return;
    }
    if (!ensureSchema()) {
        const QString error = m_database.lastError().text().trimmed();
        markConnectionFailure(error.isEmpty()
                              ? QStringLiteral("创建数据表失败") : error);
        return;
    }
    if (m_journal && m_journal->isOpen() && !syncJournalMetadata()) {
        qWarning().noquote()
                << "PostgreSQL metadata mirror failed during connect";
        emit journalError(QStringLiteral("本地账本元数据镜像失败，将在下次连接重试"));
    }

    m_connected = true;
    m_connecting = false;
    publishConnectionState(true, false, QStringLiteral("PostgreSQL 已连接"), QString());
    if (m_journal && m_journal->isOpen())
        flushJournal();
    else
        flushQueue();
}

void PostgresWorker::disconnectDatabase()
{
    m_desired = false;
    m_retryTimer->stop();
    if (!m_journal || !m_journal->isOpen()) {
        while (!m_queue.isEmpty()) {
            const Job dropped = m_queue.dequeue();
            emit jobFailed(dropped.kind,
                           QStringLiteral("PostgreSQL 已断开，未落库记录被丢弃（%1 条待写入）")
                               .arg(m_queue.size() + 1));
        }
        emit pendingChanged(0);
    }
    closeDatabase();
    publishConnectionState(false, false, QStringLiteral("PostgreSQL 已断开"), QString());
    publishJournalState();
}

void PostgresWorker::writeRun(const QVariantMap &record)
{
    if (m_journal && m_journal->isOpen()) {
        QString error;
        const bool ok = m_journal->saveEvent(
            ProductionJournal::RunJob, record, nullptr, &error);
        if (!ok)
            emit journalError(error);
        publishJournalState();
        if (m_connected) {
            if (ok && record.value(QStringLiteral("mode")).toString()
                               == QLatin1String("finish")
                    && !syncJournalMetadata())
                emit journalError(QStringLiteral("投递记录镜像到 PostgreSQL 失败"));
            flushJournal();
        }
        return;
    }
    enqueue({RunJob, record, 0});
}

void PostgresWorker::writeInspection(const QVariantMap &record)
{
    if (m_journal && m_journal->isOpen()) {
        QString error;
        if (!m_journal->saveEvent(ProductionJournal::InspectionJob, record, nullptr, &error))
            emit journalError(error);
        publishJournalState();
        if (m_connected)
            flushJournal();
        return;
    }
    enqueue({InspectionJob, record, 0});
}

void PostgresWorker::writeLog(const QVariantMap &record)
{
    if (m_journal && m_journal->isOpen()) {
        QString error;
        if (!m_journal->saveEvent(ProductionJournal::LogJob, record, nullptr, &error))
            emit journalError(error);
        publishJournalState();
        if (m_connected)
            flushJournal();
        return;
    }
    enqueue({LogJob, record, 0});
}

void PostgresWorker::queryData(quint64 requestId, const QString &dataset,
                               const QVariantMap &options)
{
    if ((m_journal && m_journal->isOpen())
            && (useJournalForQuery(dataset) || !m_connected || !m_database.isOpen())) {
        queryJournal(requestId, dataset, options);
        return;
    }
    QuerySchema schema;
    if (!querySchemaFor(dataset, &schema)) {
        emit queryFinished(requestId, false, {}, QStringLiteral("不支持的数据集：%1").arg(dataset));
        return;
    }
    if (!m_connected || !m_database.isOpen()) {
        emit queryFinished(requestId, false, {}, QStringLiteral("PostgreSQL 未连接"));
        return;
    }

    const QString sortField = options.value(QStringLiteral("sortField"),
                                            schema.timestampColumn).toString();
    if (!schema.fields.contains(sortField)) {
        emit queryFinished(requestId, false, {},
                           QStringLiteral("不允许的排序字段：%1").arg(sortField));
        return;
    }
    const QString sortOrder = options.value(QStringLiteral("sortOrder"), QStringLiteral("desc"))
            .toString().toLower() == QStringLiteral("asc")
            ? QStringLiteral("ASC") : QStringLiteral("DESC");
    const int page = qMax(1, options.value(QStringLiteral("page"), 1).toInt());
    const int pageSize = qBound(1, options.value(QStringLiteral("pageSize"), 50).toInt(), 500);
    const QString from = options.value(QStringLiteral("from")).toString().trimmed();
    const QString to = options.value(QStringLiteral("to")).toString().trimmed();

    QString where;
    QVariantList binds;
    if (!from.isEmpty()) {
        where += QStringLiteral(" WHERE %1 >= ?").arg(schema.timestampColumn);
        binds.append(from);
    }
    if (!to.isEmpty()) {
        where += QString(where.isEmpty() ? QStringLiteral(" WHERE ")
                                         : QStringLiteral(" AND "))
                + QStringLiteral("%1 <= ?").arg(schema.timestampColumn);
        binds.append(to);
    }

    QSqlQuery countQuery(m_database);
    countQuery.prepare(QStringLiteral("SELECT COUNT(*) FROM %1%2")
                           .arg(schema.table, where));
    for (const QVariant &value : std::as_const(binds))
        countQuery.addBindValue(value);
    if (!countQuery.exec() || !countQuery.next()) {
        emit queryFinished(requestId, false, {},
                           countQuery.lastError().text().trimmed());
        return;
    }
    const int total = countQuery.value(0).toInt();

    QSqlQuery query(m_database);
    const QString sql = QStringLiteral("SELECT %1 FROM %2%3 ORDER BY %4 %5 LIMIT ? OFFSET ?")
            .arg(schema.fields.join(QStringLiteral(", ")), schema.table, where,
                 sortField, sortOrder);
    query.prepare(sql);
    for (const QVariant &value : std::as_const(binds))
        query.addBindValue(value);
    query.addBindValue(pageSize);
    query.addBindValue((page - 1) * pageSize);
    if (!query.exec()) {
        emit queryFinished(requestId, false, {}, query.lastError().text().trimmed());
        return;
    }

    QVariantList rows;
    while (query.next()) {
        QVariantMap row;
        for (int i = 0; i < schema.fields.size(); ++i) {
            QVariant value = query.value(i);
            if (value.metaType().id() == QMetaType::QDateTime)
                value = value.toDateTime().toLocalTime().toString(QStringLiteral("yyyy-MM-dd HH:mm:ss"));
            else if (schema.fields.at(i) == QStringLiteral("payload"))
                value = decodedJsonValue(value);
            row.insert(schema.fields.at(i), value);
        }
        rows.append(row);
    }
    QVariantMap result{
        {QStringLiteral("dataset"), dataset},
        {QStringLiteral("columns"), schema.fields},
        {QStringLiteral("rows"), rows},
        {QStringLiteral("total"), total},
        {QStringLiteral("page"), page},
        {QStringLiteral("pageSize"), pageSize},
        {QStringLiteral("timestampColumn"), schema.timestampColumn},
        {QStringLiteral("sortField"), sortField},
        {QStringLiteral("sortOrder"), sortOrder.toLower()}
    };
    emit queryFinished(requestId, true, result, QString());
}

void PostgresWorker::queryJournal(quint64 requestId, const QString &dataset,
                                  const QVariantMap &options)
{
    if (!m_journal || !m_journal->isOpen()) {
        emit queryFinished(requestId, false, {},
                           QStringLiteral("本地生产数据账本不可用"));
        return;
    }
    bool ok = false;
    QString error;
    const QVariantMap result = m_journal->query(dataset, options, &ok, &error);
    emit queryFinished(requestId, ok, result,
                       ok ? QString() : (error.isEmpty()
                                         ? QStringLiteral("本地查询失败") : error));
}

bool PostgresWorker::useJournalForQuery(const QString &dataset) const
{
    static const QSet<QString> localDatasets{
        QStringLiteral("inspections"), QStringLiteral("runs"),
        QStringLiteral("logs"), QStringLiteral("errors"),
        QStringLiteral("workpieces"), QStringLiteral("workpieceChain"),
        QStringLiteral("workpieceHistory"), QStringLiteral("attachments"),
        QStringLiteral("mesDeliveries"), QStringLiteral("outputDeliveries"),
        QStringLiteral("deliveryEvents"),
        QStringLiteral("outputTargets"), QStringLiteral("productionStats"),
        QStringLiteral("recordTemplates"), QStringLiteral("recordTemplate"),
        QStringLiteral("qualitySpecs"), QStringLiteral("qualityTrend"),
        QStringLiteral("qualityAlerts")
    };
    return localDatasets.contains(dataset);
}

void PostgresWorker::setWorkpieceIdentity(const QString &recordId,
                                           const QString &serialNumber,
                                           const QString &batchNumber)
{
    if (!m_journal || !m_journal->isOpen()) {
        emit journalError(QStringLiteral("本地生产数据账本不可用"));
        return;
    }
    QString error;
    if (!m_journal->setWorkpieceIdentity(recordId, serialNumber, batchNumber, &error))
        emit journalError(error);
    publishJournalState();
    if (m_connected)
        flushJournal();
}

void PostgresWorker::createRework(const QString &recordId,
                                  const QString &originalRecordId,
                                  const QVariantMap &overrides)
{
    if (!m_journal || !m_journal->isOpen()) {
        emit journalError(QStringLiteral("本地生产数据账本不可用"));
        return;
    }
    QVariantMap values = overrides;
    values.insert(QStringLiteral("recordId"), recordId);
    QString error;
    const QString created = m_journal->createRework(originalRecordId, values, &error);
    if (created.isEmpty())
        emit journalError(error);
    publishJournalState();
    if (m_connected)
        flushJournal();
}

void PostgresWorker::queueMesDelivery(const QString &deliveryId,
                                      const QString &recordId,
                                      const QString &target,
                                      const QVariantMap &payload)
{
    if (!m_journal || !m_journal->isOpen()) {
        emit journalError(QStringLiteral("本地生产数据账本不可用"));
        return;
    }
    QVariantMap values = payload;
    values.insert(QStringLiteral("_requestedDeliveryId"), deliveryId);
    QString error;
    if (!m_journal->queueMesDelivery(recordId, target, values, nullptr, &error))
        emit journalError(error);
    else if (m_connected && !syncJournalMetadata())
        emit journalError(QStringLiteral("MES 投递记录镜像到 PostgreSQL 失败"));
    publishJournalState();
}

void PostgresWorker::recordMesDeliveryAttempt(const QString &deliveryId,
                                               bool succeeded,
                                               const QVariantMap &receipt,
                                               const QString &errorText,
                                               int retryDelaySeconds)
{
    recordOutputDeliveryAttempt(deliveryId, succeeded, receipt, errorText,
                                retryDelaySeconds);
}

void PostgresWorker::recordOutputDeliveryAttempt(const QString &deliveryId,
                                                 bool succeeded,
                                                 const QVariantMap &receipt,
                                                 const QString &errorText,
                                                 int retryDelaySeconds)
{
    if (!m_journal || !m_journal->isOpen()) {
        emit journalError(QStringLiteral("本地生产数据账本不可用"));
        return;
    }
    QString error;
    if (!m_journal->recordOutputDeliveryAttempt(
                deliveryId, succeeded, receipt, errorText,
                retryDelaySeconds, &error))
        emit journalError(error);
    else if (m_connected && !syncJournalMetadata())
        emit journalError(QStringLiteral("投递回执镜像到 PostgreSQL 失败"));
    publishJournalState();
}

void PostgresWorker::requeueMesDelivery(const QString &deliveryId)
{
    requeueOutputDelivery(deliveryId);
}

void PostgresWorker::requeueOutputDelivery(const QString &deliveryId)
{
    if (!m_journal || !m_journal->isOpen()) {
        emit journalError(QStringLiteral("本地生产数据账本不可用"));
        return;
    }
    QString error;
    if (!m_journal->requeueOutputDelivery(deliveryId, &error))
        emit journalError(error);
    else if (m_connected && !syncJournalMetadata())
        emit journalError(QStringLiteral("投递重试状态镜像到 PostgreSQL 失败"));
    publishJournalState();
}

void PostgresWorker::requeueFailedOutputDeliveries()
{
    if (!m_journal || !m_journal->isOpen()) {
        emit journalError(QStringLiteral("本地生产数据账本不可用"));
        return;
    }
    QString error;
    if (m_journal->requeueFailedOutputDeliveries(&error) < 0)
        emit journalError(error);
    else if (m_connected && !syncJournalMetadata())
        emit journalError(QStringLiteral("批量重投状态镜像到 PostgreSQL 失败"));
    publishJournalState();
}

void PostgresWorker::retryFailedJobs()
{
    if (!m_journal || !m_journal->isOpen()) {
        emit journalError(QStringLiteral("本地生产数据账本不可用"));
        return;
    }
    QString error;
    if (!m_journal->retryFailedJobs(&error))
        emit journalError(error);
    publishJournalState();
    if (m_connected)
        flushJournal();
}

void PostgresWorker::pruneAttachments()
{
    if (!m_journal || !m_journal->isOpen())
        return;
    QString error;
    if (!m_journal->pruneAttachments(&error))
        emit journalError(error);
    publishJournalState();
}

void PostgresWorker::shutdown()
{
    m_desired = false;
    m_retryTimer->stop();
    closeDatabase();
}

bool PostgresWorker::openDatabase(const QVariantMap &settings)
{
    closeDatabase();
    if (!QSqlDatabase::isDriverAvailable(QStringLiteral("QPSQL"))) {
        publishConnectionState(false, false,
                               QStringLiteral("PostgreSQL 驱动不可用"),
                               QStringLiteral("Qt 未加载 QPSQL 驱动，请安装 PostgreSQL 客户端库和 Qt PostgreSQL 驱动"));
        return false;
    }

    m_database = QSqlDatabase::addDatabase(QStringLiteral("QPSQL"), m_connectionName);
    m_database.setHostName(settings.value(QStringLiteral("host")).toString());
    m_database.setPort(settings.value(QStringLiteral("port"), 5432).toInt());
    m_database.setDatabaseName(settings.value(QStringLiteral("database")).toString());
    m_database.setUserName(settings.value(QStringLiteral("user")).toString());
    m_database.setPassword(settings.value(QStringLiteral("password")).toString());
    const int timeout = settings.value(QStringLiteral("connectTimeout"), 5).toInt();
    QString sslMode = settings.value(QStringLiteral("sslMode"),
                                     QStringLiteral("prefer")).toString();
    // 白名单校验，避免把任意字符串拼进 libpq 连接选项（选项注入）
    static const QStringList kSslModes = {
        QStringLiteral("disable"), QStringLiteral("allow"), QStringLiteral("prefer"),
        QStringLiteral("require"), QStringLiteral("verify-ca"), QStringLiteral("verify-full")};
    if (!kSslModes.contains(sslMode))
        sslMode = QStringLiteral("prefer");
    // statement_timeout 限制单条查询时长，避免停滞服务器无限拖住关闭/析构
    m_database.setConnectOptions(
        QStringLiteral("connect_timeout=%1;sslmode=%2")
            .arg(qMax(1, timeout))
            .arg(sslMode));

    if (!m_database.open()) {
        const QString error = m_database.lastError().text().trimmed();
        closeDatabase();
        publishConnectionState(false, false, QStringLiteral("PostgreSQL 连接失败"), error);
        return false;
    }
    QSqlQuery timeoutQuery(m_database);
    if (!timeoutQuery.exec(QStringLiteral("SET statement_timeout = 15000"))) {
        qWarning().noquote() << "PostgreSQL statement_timeout setup failed:"
                             << timeoutQuery.lastError().text().trimmed();
    }
    return true;
}

bool PostgresWorker::ensureSchema()
{
    constexpr int kCurrentSchemaVersion = 3;
    if (!execSql(m_database, QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_schema_migrations (
    version INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
))SQL")))
        return false;
    int currentVersion = 0;
    QSqlQuery versions(m_database);
    if (!versions.exec(QStringLiteral(
            "SELECT version FROM mv_schema_migrations ORDER BY version ASC")))
        return false;
    while (versions.next()) {
        const int version = versions.value(0).toInt();
        if (version != currentVersion + 1)
            return false;
        currentVersion = version;
    }
    if (currentVersion > kCurrentSchemaVersion)
        return false;

    auto applyMigration = [this](int version, const QString &name,
                                 const QStringList &statements) {
        if (!m_database.transaction())
            return false;
        for (const QString &statement : statements) {
            QSqlQuery query(m_database);
            if (!query.exec(statement)) {
                qWarning().noquote() << "PostgreSQL migration failed:"
                                     << query.lastError().text();
                m_database.rollback();
                return false;
            }
        }
        QSqlQuery record(m_database);
        record.prepare(QStringLiteral(
            "INSERT INTO mv_schema_migrations(version, name) VALUES (?, ?)"));
        record.addBindValue(version);
        record.addBindValue(name);
        if (!record.exec() || !m_database.commit()) {
            m_database.rollback();
            return false;
        }
        return true;
    };

    if (currentVersion < 1) {
        const QStringList baseline{
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_production_runs (
    run_id UUID PRIMARY KEY,
    machine_name TEXT NOT NULL DEFAULT '',
    station_name TEXT NOT NULL DEFAULT '',
    recipe_name TEXT NOT NULL DEFAULT '',
    product_code TEXT NOT NULL DEFAULT '',
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    finished_at TIMESTAMPTZ,
    total_points INTEGER NOT NULL DEFAULT 0,
    ok_points INTEGER NOT NULL DEFAULT 0,
    ng_points INTEGER NOT NULL DEFAULT 0,
    success BOOLEAN,
    aborted BOOLEAN NOT NULL DEFAULT FALSE
))SQL"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_production_runs_started_at ON mv_production_runs(started_at DESC)"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_inspections (
    id BIGSERIAL PRIMARY KEY,
    run_id UUID NOT NULL REFERENCES mv_production_runs(run_id) ON DELETE CASCADE,
    machine_name TEXT NOT NULL DEFAULT '',
    station_name TEXT NOT NULL DEFAULT '',
    recipe_name TEXT NOT NULL DEFAULT '',
    product_code TEXT NOT NULL DEFAULT '',
    point_id TEXT NOT NULL DEFAULT '',
    point_index INTEGER,
    x_mm DOUBLE PRECISION,
    y_mm DOUBLE PRECISION,
    z_mm DOUBLE PRECISION,
    verdict TEXT NOT NULL DEFAULT '',
    ok BOOLEAN NOT NULL,
    error_message TEXT NOT NULL DEFAULT '',
    image_path TEXT NOT NULL DEFAULT '',
    measured_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    payload JSONB NOT NULL DEFAULT '{}'::jsonb
))SQL"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_inspections_run_id ON mv_inspections(run_id)"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_inspections_measured_at ON mv_inspections(measured_at DESC)"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_logs (
    id BIGSERIAL PRIMARY KEY,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    log_level VARCHAR(16) NOT NULL DEFAULT 'info',
    source TEXT NOT NULL DEFAULT '',
    message TEXT NOT NULL,
    context JSONB NOT NULL DEFAULT '{}'::jsonb
))SQL"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_logs_occurred_at ON mv_logs(occurred_at DESC)"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_logs_level ON mv_logs(log_level)"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_errors (
    id BIGSERIAL PRIMARY KEY,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    source TEXT NOT NULL DEFAULT '',
    error_code TEXT NOT NULL DEFAULT '',
    message TEXT NOT NULL,
    run_id UUID,
    context JSONB NOT NULL DEFAULT '{}'::jsonb
))SQL"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_errors_occurred_at ON mv_errors(occurred_at DESC)"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_workpieces (
    record_id UUID PRIMARY KEY,
    run_id UUID NOT NULL UNIQUE,
    job_id TEXT NOT NULL DEFAULT '',
    item_id TEXT NOT NULL DEFAULT '',
    camera_id TEXT NOT NULL DEFAULT '',
    source TEXT NOT NULL DEFAULT '',
    idempotency_key TEXT NOT NULL DEFAULT '',
    template_id TEXT NOT NULL DEFAULT '',
    template_version INTEGER NOT NULL DEFAULT 1,
    dynamic_fields JSONB NOT NULL DEFAULT '{}'::jsonb,
    serial_number TEXT NOT NULL DEFAULT '',
    batch_number TEXT NOT NULL DEFAULT '',
    machine_name TEXT NOT NULL DEFAULT '',
    station_name TEXT NOT NULL DEFAULT '',
    recipe_name TEXT NOT NULL DEFAULT '',
    recipe_version TEXT NOT NULL DEFAULT '',
    product_code TEXT NOT NULL DEFAULT '',
    operator_id TEXT NOT NULL DEFAULT '',
    operator_name TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'started',
    verdict TEXT NOT NULL DEFAULT 'UNKNOWN',
    ok BOOLEAN,
    mode TEXT NOT NULL DEFAULT 'production',
    image_origin TEXT NOT NULL DEFAULT '',
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    inspected_at TIMESTAMPTZ,
    finished_at TIMESTAMPTZ,
    total_points INTEGER NOT NULL DEFAULT 0,
    ok_points INTEGER NOT NULL DEFAULT 0,
    ng_points INTEGER NOT NULL DEFAULT 0,
    cycle_ms BIGINT,
    success BOOLEAN,
    aborted BOOLEAN NOT NULL DEFAULT FALSE,
    abort_reason TEXT NOT NULL DEFAULT '',
    rework_of UUID,
    retest_of UUID,
    lineage_root_id UUID,
    payload JSONB NOT NULL DEFAULT '{}'::jsonb,
    revision INTEGER NOT NULL DEFAULT 1,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
))SQL"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_workpieces_started_at ON mv_workpieces(started_at DESC)"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_workpieces_serial ON mv_workpieces(serial_number, batch_number)"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_workpieces_lineage ON mv_workpieces(lineage_root_id)"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_record_events (
    event_id TEXT PRIMARY KEY,
    record_id UUID NOT NULL,
    event_type TEXT NOT NULL,
    original_record_id UUID,
    actor TEXT NOT NULL DEFAULT '',
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    payload JSONB NOT NULL DEFAULT '{}'::jsonb
))SQL"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_output_deliveries (
    delivery_id TEXT PRIMARY KEY,
    output_id TEXT NOT NULL,
    record_id UUID NOT NULL,
    dedupe_key TEXT NOT NULL UNIQUE,
    payload JSONB NOT NULL DEFAULT '{}'::jsonb,
    status TEXT NOT NULL DEFAULT 'pending',
    attempts INTEGER NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    receipt JSONB NOT NULL DEFAULT '{}'::jsonb,
    last_error TEXT NOT NULL DEFAULT ''
))SQL"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS event_id TEXT"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS record_id UUID"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS serial_number TEXT NOT NULL DEFAULT ''"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS batch_number TEXT NOT NULL DEFAULT ''"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS recipe_version TEXT NOT NULL DEFAULT ''"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS template_id TEXT NOT NULL DEFAULT ''"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS template_version INTEGER NOT NULL DEFAULT 1"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS image_origin TEXT NOT NULL DEFAULT ''"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS mode TEXT NOT NULL DEFAULT 'production'"),
            QStringLiteral("CREATE UNIQUE INDEX IF NOT EXISTS idx_mv_inspections_event_id ON mv_inspections(event_id) WHERE event_id IS NOT NULL"),
            QStringLiteral("ALTER TABLE mv_logs ADD COLUMN IF NOT EXISTS event_id TEXT"),
            QStringLiteral("CREATE UNIQUE INDEX IF NOT EXISTS idx_mv_logs_event_id ON mv_logs(event_id) WHERE event_id IS NOT NULL"),
            QStringLiteral("ALTER TABLE mv_errors ADD COLUMN IF NOT EXISTS event_id TEXT"),
            QStringLiteral("CREATE UNIQUE INDEX IF NOT EXISTS idx_mv_errors_event_id ON mv_errors(event_id) WHERE event_id IS NOT NULL")
        };
        if (!applyMigration(1, QStringLiteral("baseline-platform-mirror"), baseline))
            return false;
        currentVersion = 1;
    }
    if (currentVersion < 2) {
        const QStringList collaborative{
            QStringLiteral("ALTER TABLE mv_workpieces ADD COLUMN IF NOT EXISTS template_checksum TEXT NOT NULL DEFAULT ''"),
            QStringLiteral("ALTER TABLE mv_workpieces ADD COLUMN IF NOT EXISTS calibration_version TEXT NOT NULL DEFAULT ''"),
            QStringLiteral("ALTER TABLE mv_workpieces ADD COLUMN IF NOT EXISTS calibration_fingerprint TEXT NOT NULL DEFAULT ''"),
            QStringLiteral("ALTER TABLE mv_workpieces ADD COLUMN IF NOT EXISTS calibration_stamps JSONB NOT NULL DEFAULT '[]'::jsonb"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS calibration_version TEXT NOT NULL DEFAULT ''"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS calibration_fingerprint TEXT NOT NULL DEFAULT ''"),
            QStringLiteral("ALTER TABLE mv_inspections ADD COLUMN IF NOT EXISTS calibration_stamps JSONB NOT NULL DEFAULT '[]'::jsonb"),
            QStringLiteral("ALTER TABLE mv_output_deliveries ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()"),
            QStringLiteral("ALTER TABLE mv_output_deliveries ADD COLUMN IF NOT EXISTS next_attempt_at TIMESTAMPTZ"),
            QStringLiteral("ALTER TABLE mv_output_deliveries ADD COLUMN IF NOT EXISTS last_attempt_at TIMESTAMPTZ"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_record_templates (
    template_id TEXT NOT NULL,
    version INTEGER NOT NULL,
    name TEXT NOT NULL DEFAULT '',
    schema_json JSONB NOT NULL,
    checksum TEXT NOT NULL,
    built_in BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY(template_id, version)
))SQL"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_record_field_values (
    record_id UUID NOT NULL REFERENCES mv_workpieces(record_id) ON DELETE CASCADE,
    field_name TEXT NOT NULL,
    field_type TEXT NOT NULL DEFAULT 'string',
    text_value TEXT NOT NULL DEFAULT '',
    number_value DOUBLE PRECISION,
    bool_value BOOLEAN,
    unit TEXT NOT NULL DEFAULT '',
    queryable BOOLEAN NOT NULL DEFAULT TRUE,
    sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    PRIMARY KEY(record_id, field_name)
))SQL"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_record_fields_name ON mv_record_field_values(field_name, text_value)"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_record_fields_number ON mv_record_field_values(field_name, number_value)"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_attachments (
    attachment_id TEXT PRIMARY KEY,
    record_id UUID NOT NULL,
    kind TEXT NOT NULL,
    original_path TEXT NOT NULL DEFAULT '',
    path TEXT NOT NULL DEFAULT '',
    sha256 TEXT NOT NULL DEFAULT '',
    byte_size BIGINT NOT NULL DEFAULT 0,
    captured_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    missing BOOLEAN NOT NULL DEFAULT FALSE
))SQL"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_attachments_record ON mv_attachments(record_id, kind)"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_attachments_sha ON mv_attachments(sha256)"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_quality_specs (
    spec_id TEXT NOT NULL,
    version INTEGER NOT NULL,
    name TEXT NOT NULL DEFAULT '',
    recipe_id TEXT NOT NULL DEFAULT '',
    recipe_version TEXT NOT NULL DEFAULT '',
    product_code TEXT NOT NULL DEFAULT '',
    station_name TEXT NOT NULL DEFAULT '',
    metrics JSONB NOT NULL DEFAULT '[]'::jsonb,
    checksum TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY(spec_id, version)
))SQL"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_quality_specs_lookup ON mv_quality_specs(product_code, recipe_version, station_name)"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_output_targets (
    output_id TEXT PRIMARY KEY,
    name TEXT NOT NULL DEFAULT '',
    adapter TEXT NOT NULL,
    configuration JSONB NOT NULL DEFAULT '{}'::jsonb,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
))SQL"),
            QStringLiteral(R"SQL(
CREATE TABLE IF NOT EXISTS mv_delivery_events (
    event_id TEXT PRIMARY KEY,
    delivery_id TEXT NOT NULL,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    outcome TEXT NOT NULL,
    receipt JSONB NOT NULL DEFAULT '{}'::jsonb,
    error_text TEXT NOT NULL DEFAULT ''
))SQL"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_delivery_events_delivery ON mv_delivery_events(delivery_id, occurred_at DESC)"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_workpieces_template ON mv_workpieces(template_id, template_version)"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_workpieces_trace ON mv_workpieces(serial_number, batch_number, station_name)"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_record_events_record ON mv_record_events(record_id, occurred_at DESC)"),
            QStringLiteral("CREATE INDEX IF NOT EXISTS idx_mv_output_deliveries_due ON mv_output_deliveries(status, next_attempt_at)")
        };
        if (!applyMigration(2, QStringLiteral("record-templates-fields-delivery"),
                            collaborative))
            return false;
        currentVersion = 2;
    }
    if (currentVersion < 3) {
        const QStringList qualitySpecExtensions{
            QStringLiteral("ALTER TABLE mv_quality_specs "
                           "ADD COLUMN IF NOT EXISTS metadata JSONB "
                           "NOT NULL DEFAULT '{}'::jsonb")
        };
        if (!applyMigration(3, QStringLiteral("quality-spec-extensions"),
                            qualitySpecExtensions))
            return false;
    }
    return true;
}

bool PostgresWorker::syncJournalMetadata()
{
    if (!m_journal || !m_journal->isOpen() || !m_database.isOpen())
        return true;
    if (!m_database.transaction())
        return false;
    auto rollback = [this](const QString &message) {
        if (!message.trimmed().isEmpty()) {
            qWarning().noquote() << "PostgreSQL metadata mirror failed:"
                                 << message.trimmed();
        }
        m_database.rollback();
        return false;
    };

    bool ok = false;
    QString error;
    const QVariantMap templates = m_journal->templates(&ok, &error);
    if (!ok)
        return rollback(error);
    for (const QVariant &raw : templates.value(QStringLiteral("rows")).toList()) {
        const QVariantMap row = raw.toMap();
        QSqlQuery query(m_database);
        query.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_record_templates
    (template_id, version, name, schema_json, checksum, built_in, created_at)
VALUES (?, ?, ?, CAST(? AS jsonb), ?, ?, COALESCE(NULLIF(?, '')::timestamptz, NOW()))
ON CONFLICT(template_id, version) DO NOTHING
)SQL"));
        addText(query, row.value(QStringLiteral("template_id")).toString());
        query.addBindValue(row.value(QStringLiteral("version")).toInt());
        addText(query, row.value(QStringLiteral("name")).toString());
        addText(query, row.value(QStringLiteral("schema_json")).toString());
        addText(query, row.value(QStringLiteral("checksum")).toString());
        query.addBindValue(row.value(QStringLiteral("built_in")).toBool());
        addText(query, row.value(QStringLiteral("created_at")).toString());
        if (!query.exec())
            return rollback(query.lastError().text());
    }

    const QVariantMap specs = m_journal->query(
        QStringLiteral("qualitySpecs"), {{QStringLiteral("pageSize"), 500}},
        &ok, &error);
    if (!ok)
        return rollback(error);
    for (const QVariant &raw : specs.value(QStringLiteral("rows")).toList()) {
        const QVariantMap row = raw.toMap();
        QSqlQuery query(m_database);
        query.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_quality_specs
    (spec_id, version, name, recipe_id, recipe_version, product_code,
     station_name, metrics, metadata, checksum, created_at)
VALUES (?, ?, ?, ?, ?, ?, ?, CAST(? AS jsonb), CAST(? AS jsonb), ?,
        COALESCE(NULLIF(?, '')::timestamptz, NOW()))
ON CONFLICT(spec_id, version) DO NOTHING
)SQL"));
        addText(query, row.value(QStringLiteral("spec_id")).toString());
        query.addBindValue(row.value(QStringLiteral("version")).toInt());
        addText(query, row.value(QStringLiteral("name")).toString());
        addText(query, row.value(QStringLiteral("recipe_id")).toString());
        addText(query, row.value(QStringLiteral("recipe_version")).toString());
        addText(query, row.value(QStringLiteral("product_code")).toString());
        addText(query, row.value(QStringLiteral("station_name")).toString());
        query.addBindValue(jsonText(row.value(QStringLiteral("metrics")).toList()));
        query.addBindValue(jsonText(row.value(QStringLiteral("metadata")).toMap()));
        addText(query, row.value(QStringLiteral("checksum")).toString());
        addText(query, row.value(QStringLiteral("created_at")).toString());
        if (!query.exec())
            return rollback(query.lastError().text());
    }

    const QVariantMap targets = m_journal->query(
        QStringLiteral("outputTargets"), {}, &ok, &error);
    if (!ok)
        return rollback(error);
    for (const QVariant &raw : targets.value(QStringLiteral("rows")).toList()) {
        const QVariantMap row = raw.toMap();
        QSqlQuery query(m_database);
        query.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_output_targets
    (output_id, name, adapter, configuration, enabled, created_at, updated_at)
VALUES (?, ?, ?, CAST(? AS jsonb), ?, COALESCE(NULLIF(?, '')::timestamptz, NOW()),
        COALESCE(NULLIF(?, '')::timestamptz, NOW()))
ON CONFLICT(output_id) DO UPDATE SET
    name = EXCLUDED.name,
    adapter = EXCLUDED.adapter,
    configuration = EXCLUDED.configuration,
    enabled = EXCLUDED.enabled,
    updated_at = EXCLUDED.updated_at
)SQL"));
        addText(query, row.value(QStringLiteral("output_id")).toString());
        addText(query, row.value(QStringLiteral("name")).toString());
        addText(query, row.value(QStringLiteral("adapter")).toString());
        query.addBindValue(jsonText(row.value(QStringLiteral("configuration")).toMap()));
        query.addBindValue(row.value(QStringLiteral("enabled")).toBool());
        addText(query, row.value(QStringLiteral("created_at")).toString());
        addText(query, row.value(QStringLiteral("updated_at")).toString());
        if (!query.exec())
            return rollback(query.lastError().text());
    }

    for (int page = 1; page <= 100; ++page) {
        const QVariantMap deliveries = m_journal->query(
            QStringLiteral("outputDeliveries"),
            {{QStringLiteral("page"), page}, {QStringLiteral("pageSize"), 500}},
            &ok, &error);
        if (!ok)
            return rollback(error);
        const QVariantList rows = deliveries.value(QStringLiteral("rows")).toList();
        for (const QVariant &raw : rows) {
            const QVariantMap row = raw.toMap();
            const QString recordId = row.value(QStringLiteral("record_id")).toString();
            if (!isUuid(recordId))
                continue;
            QSqlQuery query(m_database);
            query.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_output_deliveries
    (delivery_id, output_id, record_id, dedupe_key, payload, status, attempts,
     created_at, updated_at, next_attempt_at, last_attempt_at, receipt, last_error)
VALUES
    (?, ?, CAST(? AS uuid), ?, CAST(? AS jsonb), ?, ?,
     COALESCE(NULLIF(?, '')::timestamptz, NOW()),
     COALESCE(NULLIF(?, '')::timestamptz, NOW()),
     NULLIF(?, '')::timestamptz, NULLIF(?, '')::timestamptz,
     CAST(? AS jsonb), ?)
ON CONFLICT(delivery_id) DO UPDATE SET
    output_id = EXCLUDED.output_id,
    record_id = EXCLUDED.record_id,
    dedupe_key = EXCLUDED.dedupe_key,
    payload = EXCLUDED.payload,
    status = EXCLUDED.status,
    attempts = EXCLUDED.attempts,
    updated_at = EXCLUDED.updated_at,
    next_attempt_at = EXCLUDED.next_attempt_at,
    last_attempt_at = EXCLUDED.last_attempt_at,
    receipt = EXCLUDED.receipt,
    last_error = EXCLUDED.last_error
)SQL"));
            addText(query, row.value(QStringLiteral("delivery_id")).toString());
            addText(query, row.value(QStringLiteral("output_id")).toString());
            query.addBindValue(recordId);
            addText(query, row.value(QStringLiteral("dedupe_key")).toString());
            query.addBindValue(jsonText(row.value(QStringLiteral("payload")).toMap()));
            addText(query, row.value(QStringLiteral("status")).toString());
            query.addBindValue(row.value(QStringLiteral("attempts")).toInt());
            addText(query, row.value(QStringLiteral("created_at")).toString());
            addText(query, row.value(QStringLiteral("updated_at")).toString());
            addText(query, row.value(QStringLiteral("next_attempt_at")).toString());
            addText(query, row.value(QStringLiteral("last_attempt_at")).toString());
            query.addBindValue(jsonText(row.value(QStringLiteral("receipt")).toMap()));
            addText(query, row.value(QStringLiteral("last_error")).toString());
            if (!query.exec())
                return rollback(query.lastError().text());
        }
        if (rows.size() < 500)
            break;
    }

    for (int page = 1; page <= 100; ++page) {
        const QVariantMap events = m_journal->query(
            QStringLiteral("deliveryEvents"),
            {{QStringLiteral("page"), page}, {QStringLiteral("pageSize"), 500}},
            &ok, &error);
        if (!ok)
            return rollback(error);
        const QVariantList rows = events.value(QStringLiteral("rows")).toList();
        for (const QVariant &raw : rows) {
            const QVariantMap row = raw.toMap();
            QSqlQuery query(m_database);
            query.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_delivery_events
    (event_id, delivery_id, occurred_at, outcome, receipt, error_text)
VALUES (?, ?, COALESCE(NULLIF(?, '')::timestamptz, NOW()), ?,
        CAST(? AS jsonb), ?)
ON CONFLICT(event_id) DO NOTHING
)SQL"));
            addText(query, row.value(QStringLiteral("event_id")).toString());
            addText(query, row.value(QStringLiteral("delivery_id")).toString());
            addText(query, row.value(QStringLiteral("occurred_at")).toString());
            addText(query, row.value(QStringLiteral("outcome")).toString());
            query.addBindValue(jsonText(row.value(QStringLiteral("receipt")).toMap()));
            addText(query, row.value(QStringLiteral("error_text")).toString());
            if (!query.exec())
                return rollback(query.lastError().text());
        }
        if (rows.size() < 500)
            break;
    }

    for (int page = 1; page <= 100; ++page) {
        const QVariantMap attachments = m_journal->query(
            QStringLiteral("attachments"),
            {{QStringLiteral("page"), page}, {QStringLiteral("pageSize"), 500}},
            &ok, &error);
        if (!ok)
            return rollback(error);
        const QVariantList rows = attachments.value(QStringLiteral("rows")).toList();
        for (const QVariant &raw : rows) {
            const QVariantMap row = raw.toMap();
            const QString recordId = row.value(QStringLiteral("record_id")).toString();
            if (!isUuid(recordId))
                continue;
            QSqlQuery query(m_database);
            query.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_attachments
    (attachment_id, record_id, kind, original_path, path, sha256, byte_size,
     captured_at, created_at, missing)
VALUES (?, CAST(? AS uuid), ?, ?, ?, ?, ?, NULLIF(?, '')::timestamptz,
        COALESCE(NULLIF(?, '')::timestamptz, NOW()), ?)
ON CONFLICT(attachment_id) DO UPDATE SET
    path = EXCLUDED.path,
    sha256 = EXCLUDED.sha256,
    byte_size = EXCLUDED.byte_size,
    missing = EXCLUDED.missing
)SQL"));
            addText(query, row.value(QStringLiteral("attachment_id")).toString());
            query.addBindValue(recordId);
            addText(query, row.value(QStringLiteral("kind")).toString());
            addText(query, row.value(QStringLiteral("original_path")).toString());
            addText(query, row.value(QStringLiteral("path")).toString());
            addText(query, row.value(QStringLiteral("sha256")).toString());
            query.addBindValue(row.value(QStringLiteral("byte_size")).toLongLong());
            addText(query, row.value(QStringLiteral("captured_at")).toString());
            addText(query, row.value(QStringLiteral("created_at")).toString());
            query.addBindValue(row.value(QStringLiteral("missing")).toBool());
            if (!query.exec())
                return rollback(query.lastError().text());
        }
        if (rows.size() < 500)
            break;
    }
    if (!m_database.commit()) {
        m_database.rollback();
        return false;
    }
    return true;
}

bool PostgresWorker::flushQueue()
{
    if (!m_connected)
        return false;

    while (!m_queue.isEmpty() && m_connected) {
        Job job = m_queue.dequeue();
        emit pendingChanged(m_queue.size());
        if (executeJob(job)) {
            emit jobStored(job.kind);
            continue;
        }

        const QSqlError error = m_database.lastError();
        const bool connectionProblem = error.type() == QSqlError::ConnectionError
                || !m_database.isOpen();

        ++job.attempts;
        if (connectionProblem && job.attempts < kMaximumAttempts) {
            m_queue.prepend(job);
            emit pendingChanged(m_queue.size());
            markConnectionFailure(error.text().trimmed());
            return false;
        }

        // 数据/SQL 错误与连接无关：丢弃这条"毒丸"任务继续处理后续记录，
        // 否则一条非法数据会让健康连接被反复关闭重连、整个队列被阻塞
        emit jobFailed(job.kind, error.text().trimmed());
        if (connectionProblem) {
            markConnectionFailure(error.text().trimmed());
            return false;
        }
    }
    emit pendingChanged(m_queue.size());
    return true;
}

bool PostgresWorker::flushJournal()
{
    if (!m_journal || !m_journal->isOpen() || !m_connected)
        return false;
    while (m_connected) {
        const QVariantMap job = m_journal->nextPendingJob();
        if (job.isEmpty())
            break;
        const QString jobId = job.value(QStringLiteral("jobId")).toString();
        const int kind = job.value(QStringLiteral("kind")).toInt();
        const QVariantMap record = job.value(QStringLiteral("payload")).toMap();
        QSqlError sqlError;
        if (!executeDurableJob(record, kind, &sqlError)) {
            const bool connectionProblem = !m_database.isOpen()
                    || sqlError.type() == QSqlError::ConnectionError;
            const QString error = sqlError.text().trimmed().isEmpty()
                    ? QStringLiteral("PostgreSQL 写入失败") : sqlError.text().trimmed();
            if (connectionProblem) {
                if (!m_journal->markFailed(jobId, kind, error, true, 0)) {
                    emit jobFailed(kind, error);
                    publishJournalState();
                    break;
                }
                publishJournalState();
                markConnectionFailure(error);
                return false;
            }
            if (!m_journal->markFailed(jobId, kind, error, false, 0)) {
                emit jobFailed(kind, error);
                publishJournalState();
                break;
            }
            emit jobFailed(kind, error);
            publishJournalState();
            continue;
        }
        if (!m_journal->markSynced(jobId, kind)) {
            emit jobFailed(kind, QStringLiteral("PostgreSQL 已写入，但本地同步回执保存失败"));
            publishJournalState();
            break;
        }
        emit jobStored(kind);
        publishJournalState();
    }
    return true;
}

bool PostgresWorker::executeJob(const Job &job)
{
    switch (job.kind) {
    case RunJob:
        return writeRunRecord(job.record);
    case InspectionJob:
        return writeInspectionRecord(job.record);
    case LogJob:
        return writeLogRecord(job.record);
    }
    return false;
}

bool PostgresWorker::executeDurableJob(const QVariantMap &record, int kind,
                                       QSqlError *error)
{
    auto transactional = [this, error](const auto &writer) {
        if (!m_database.transaction()) {
            if (error)
                *error = m_database.lastError();
            return false;
        }
        if (!writer()) {
            if (error)
                *error = m_database.lastError();
            m_database.rollback();
            return false;
        }
        if (!m_database.commit()) {
            if (error)
                *error = m_database.lastError();
            m_database.rollback();
            return false;
        }
        return true;
    };
    switch (kind) {
    case ProductionJournal::RunJob:
        return transactional([this, &record]() { return writeRunRecord(record); });
    case ProductionJournal::InspectionJob:
        return transactional([this, &record]() { return writeInspectionRecord(record); });
    case ProductionJournal::LogJob:
        return writeLogRecord(record);
    case ProductionJournal::WorkpieceJob:
        return transactional([this, &record]() { return writeWorkpieceRecord(record); });
    default:
        if (error)
            *error = QSqlError(QStringLiteral("未知的持久化任务类型"),
                               QString::number(kind), QSqlError::UnknownError);
        return false;
    }
}

bool PostgresWorker::writeRunRecord(const QVariantMap &record)
{
    QSqlQuery query(m_database);
    const QString mode = record.value(QStringLiteral("mode"), QStringLiteral("begin")).toString();
    if (mode == QStringLiteral("finish")) {
        query.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_production_runs
    (run_id, machine_name, station_name, recipe_name, product_code,
     started_at, finished_at, total_points, ok_points, ng_points, success, aborted)
VALUES
    (CAST(:run_id AS uuid), :machine_name, :station_name, :recipe_name, :product_code,
     COALESCE(NULLIF(:started_at, '')::timestamptz, NOW()),
     COALESCE(NULLIF(:finished_at, '')::timestamptz, NOW()),
     :total_points, :ok_points, :ng_points, :success, :aborted)
ON CONFLICT (run_id) DO UPDATE SET
    finished_at = EXCLUDED.finished_at,
    total_points = EXCLUDED.total_points,
    ok_points = EXCLUDED.ok_points,
    ng_points = EXCLUDED.ng_points,
    success = EXCLUDED.success,
    aborted = EXCLUDED.aborted
)SQL"));
    } else {
        query.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_production_runs
    (run_id, machine_name, station_name, recipe_name, product_code, started_at)
VALUES
    (CAST(:run_id AS uuid), :machine_name, :station_name, :recipe_name, :product_code,
     COALESCE(NULLIF(:started_at, '')::timestamptz, NOW()))
ON CONFLICT (run_id) DO NOTHING
)SQL"));
    }

    bindText(query, QStringLiteral(":run_id"),
             record.value(QStringLiteral("runId")).toString());
    bindText(query, QStringLiteral(":machine_name"),
             record.value(QStringLiteral("machineName")).toString());
    bindText(query, QStringLiteral(":station_name"),
             record.value(QStringLiteral("stationName")).toString());
    bindText(query, QStringLiteral(":recipe_name"),
             record.value(QStringLiteral("recipeName")).toString());
    bindText(query, QStringLiteral(":product_code"),
             record.value(QStringLiteral("productCode")).toString());
    bindText(query, QStringLiteral(":started_at"),
             timestampOrNow(record, QStringLiteral("startedAt")));
    if (mode == QStringLiteral("finish")) {
        bindText(query, QStringLiteral(":finished_at"),
                 timestampOrNow(record, QStringLiteral("finishedAt")));
        query.bindValue(QStringLiteral(":total_points"), record.value(QStringLiteral("totalPoints"), 0));
        query.bindValue(QStringLiteral(":ok_points"), record.value(QStringLiteral("okPoints"), 0));
        query.bindValue(QStringLiteral(":ng_points"), record.value(QStringLiteral("ngPoints"), 0));
        query.bindValue(QStringLiteral(":success"), record.value(QStringLiteral("success"), false).toBool());
        query.bindValue(QStringLiteral(":aborted"), record.value(QStringLiteral("aborted"), false).toBool());
    }
    if (!query.exec())
        return false;
    return writeWorkpieceRecord(record);
}

bool PostgresWorker::writeWorkpieceRecord(const QVariantMap &record)
{
    QVariantMap piece = record.value(QStringLiteral("_workpiece")).toMap();
    if (piece.isEmpty()) {
        piece = record;
        piece.insert(QStringLiteral("record_id"),
                     record.value(QStringLiteral("recordId"),
                                  record.value(QStringLiteral("runId"))));
        piece.insert(QStringLiteral("run_id"),
                     record.value(QStringLiteral("runId"),
                                  record.value(QStringLiteral("recordId"))));
        piece.insert(QStringLiteral("dynamic_fields"),
                     decodedJsonValue(record.value(QStringLiteral("dynamicFields"))).toMap());
        piece.insert(QStringLiteral("template_checksum"),
                     record.value(QStringLiteral("templateChecksum")));
        piece.insert(QStringLiteral("calibration_version"),
                     record.value(QStringLiteral("calibrationVersion")));
        piece.insert(QStringLiteral("calibration_fingerprint"),
                     record.value(QStringLiteral("calibrationFingerprint")));
        piece.insert(QStringLiteral("calibration_stamps"),
                     record.value(QStringLiteral("calibrationStamps"), QVariantList{}));
    }
    const QString recordId = piece.value(QStringLiteral("record_id")).toString();
    const QString runId = piece.value(QStringLiteral("run_id"), recordId).toString();
    if (!isUuid(recordId) || !isUuid(runId))
        return true;
    const QVariantMap dynamicFields = decodedJsonValue(
        piece.contains(QStringLiteral("dynamicFields"))
        ? piece.value(QStringLiteral("dynamicFields"))
        : piece.value(QStringLiteral("dynamic_fields"))).toMap();
    piece.insert(QStringLiteral("dynamicFields"), dynamicFields);
    for (const QString &column : {
             QStringLiteral("rework_of"), QStringLiteral("retest_of"),
             QStringLiteral("lineage_root_id")}) {
        if (!isUuid(piece.value(column).toString().trimmed())) {
            piece.insert(column, column == QLatin1String("lineage_root_id")
                                 ? recordId : QString());
        }
    }

    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_workpieces
    (record_id, run_id, job_id, item_id, camera_id, source, idempotency_key,
     template_id, template_version, template_checksum, dynamic_fields,
     calibration_version, calibration_fingerprint, calibration_stamps,
     serial_number, batch_number,
     machine_name, station_name, recipe_name, recipe_version, product_code,
     operator_id, operator_name, status, verdict, ok, mode, image_origin,
     started_at, inspected_at, finished_at, total_points, ok_points, ng_points,
     cycle_ms, success, aborted, abort_reason, rework_of, retest_of,
     lineage_root_id, payload, revision, updated_at)
VALUES
    (CAST(:record_id AS uuid), CAST(:run_id AS uuid), :job_id, :item_id,
     :camera_id, :source, :idempotency_key, :template_id, :template_version,
     :template_checksum, CAST(:dynamic_fields AS jsonb),
     :calibration_version, :calibration_fingerprint,
     CAST(:calibration_stamps AS jsonb),
     :serial_number, :batch_number, :machine_name,
     :station_name, :recipe_name, :recipe_version, :product_code, :operator_id,
     :operator_name, :status, :verdict, :ok, :mode, :image_origin,
     COALESCE(NULLIF(:started_at, '')::timestamptz, NOW()),
     NULLIF(:inspected_at, '')::timestamptz, NULLIF(:finished_at, '')::timestamptz,
     :total_points, :ok_points, :ng_points, NULLIF(:cycle_ms, -1), :success,
     :aborted, :abort_reason, NULLIF(:rework_of, '')::uuid,
     NULLIF(:retest_of, '')::uuid, NULLIF(:lineage_root_id, '')::uuid,
     CAST(:payload AS jsonb), :revision,
     COALESCE(NULLIF(:updated_at, '')::timestamptz, NOW()))
ON CONFLICT(record_id) DO UPDATE SET
    job_id = EXCLUDED.job_id, item_id = EXCLUDED.item_id,
    camera_id = EXCLUDED.camera_id, source = EXCLUDED.source,
    idempotency_key = EXCLUDED.idempotency_key,
    template_id = EXCLUDED.template_id,
    template_version = EXCLUDED.template_version,
    template_checksum = EXCLUDED.template_checksum,
    dynamic_fields = EXCLUDED.dynamic_fields,
    calibration_version = EXCLUDED.calibration_version,
    calibration_fingerprint = EXCLUDED.calibration_fingerprint,
    calibration_stamps = EXCLUDED.calibration_stamps,
    serial_number = EXCLUDED.serial_number, batch_number = EXCLUDED.batch_number,
    machine_name = EXCLUDED.machine_name, station_name = EXCLUDED.station_name,
    recipe_name = EXCLUDED.recipe_name, recipe_version = EXCLUDED.recipe_version,
    product_code = EXCLUDED.product_code, operator_id = EXCLUDED.operator_id,
    operator_name = EXCLUDED.operator_name, status = EXCLUDED.status,
    verdict = EXCLUDED.verdict, ok = EXCLUDED.ok, mode = EXCLUDED.mode,
    image_origin = EXCLUDED.image_origin, started_at = EXCLUDED.started_at,
    inspected_at = EXCLUDED.inspected_at, finished_at = EXCLUDED.finished_at,
    total_points = EXCLUDED.total_points, ok_points = EXCLUDED.ok_points,
    ng_points = EXCLUDED.ng_points, cycle_ms = EXCLUDED.cycle_ms,
    success = EXCLUDED.success, aborted = EXCLUDED.aborted,
    abort_reason = EXCLUDED.abort_reason, rework_of = EXCLUDED.rework_of,
    retest_of = EXCLUDED.retest_of, lineage_root_id = EXCLUDED.lineage_root_id,
    payload = EXCLUDED.payload, revision = EXCLUDED.revision,
    updated_at = EXCLUDED.updated_at
)SQL"));
    auto valueOr = [&piece](const QString &key, const QVariant &fallback = QVariant()) {
        return piece.value(key, fallback);
    };
    bindText(query, QStringLiteral(":record_id"), recordId);
    bindText(query, QStringLiteral(":run_id"), runId);
    bindText(query, QStringLiteral(":job_id"),
             valueOr(QStringLiteral("job_id")).toString());
    bindText(query, QStringLiteral(":item_id"),
             valueOr(QStringLiteral("item_id")).toString());
    bindText(query, QStringLiteral(":camera_id"),
             valueOr(QStringLiteral("camera_id")).toString());
    bindText(query, QStringLiteral(":source"),
             valueOr(QStringLiteral("source")).toString());
    bindText(query, QStringLiteral(":idempotency_key"),
             valueOr(QStringLiteral("idempotency_key")).toString());
    bindText(query, QStringLiteral(":template_id"),
             valueOr(QStringLiteral("template_id")).toString());
    query.bindValue(QStringLiteral(":template_version"),
                    valueOr(QStringLiteral("template_version"), 1).toInt());
    bindText(query, QStringLiteral(":template_checksum"),
             valueOr(QStringLiteral("template_checksum")).toString());
    query.bindValue(QStringLiteral(":dynamic_fields"),
                    jsonText(dynamicFields));
    bindText(query, QStringLiteral(":calibration_version"),
             valueOr(QStringLiteral("calibration_version")).toString());
    bindText(query, QStringLiteral(":calibration_fingerprint"),
             valueOr(QStringLiteral("calibration_fingerprint")).toString());
    query.bindValue(QStringLiteral(":calibration_stamps"),
                    jsonText(valueOr(QStringLiteral("calibration_stamps"),
                                     QVariantList{})));
    const QStringList textColumns{
        QStringLiteral("serial_number"), QStringLiteral("batch_number"),
        QStringLiteral("machine_name"), QStringLiteral("station_name"),
        QStringLiteral("recipe_name"), QStringLiteral("recipe_version"),
        QStringLiteral("product_code"), QStringLiteral("operator_id"),
        QStringLiteral("operator_name"), QStringLiteral("status"),
        QStringLiteral("verdict"), QStringLiteral("mode"),
        QStringLiteral("image_origin"), QStringLiteral("started_at"),
        QStringLiteral("inspected_at"), QStringLiteral("finished_at"),
        QStringLiteral("abort_reason"), QStringLiteral("rework_of"),
        QStringLiteral("retest_of"), QStringLiteral("lineage_root_id"),
        QStringLiteral("updated_at")
    };
    for (const QString &column : textColumns)
        bindText(query, QLatin1Char(':') + column,
                 valueOr(column).toString());
    query.bindValue(QStringLiteral(":ok"),
                    piece.value(QStringLiteral("ok")).isNull()
                    ? QVariant() : piece.value(QStringLiteral("ok")).toBool());
    query.bindValue(QStringLiteral(":total_points"), valueOr(QStringLiteral("total_points"), 0));
    query.bindValue(QStringLiteral(":ok_points"), valueOr(QStringLiteral("ok_points"), 0));
    query.bindValue(QStringLiteral(":ng_points"), valueOr(QStringLiteral("ng_points"), 0));
    query.bindValue(QStringLiteral(":cycle_ms"),
                    piece.value(QStringLiteral("cycle_ms")).isNull()
                    ? -1 : piece.value(QStringLiteral("cycle_ms")).toLongLong());
    query.bindValue(QStringLiteral(":success"),
                    piece.value(QStringLiteral("success")).isNull()
                    ? QVariant() : piece.value(QStringLiteral("success")).toBool());
    query.bindValue(QStringLiteral(":aborted"), valueOr(QStringLiteral("aborted"), false).toBool());
    query.bindValue(QStringLiteral(":payload"),
                    jsonText(valueOr(QStringLiteral("payload")).toMap()));
    query.bindValue(QStringLiteral(":revision"), valueOr(QStringLiteral("revision"), 1));
    if (!query.exec())
        return false;

    QVariantList fieldRows = record.value(QStringLiteral("_fieldValues")).toList();
    if (fieldRows.isEmpty()) {
        const QVariantMap allFields = record.value(QStringLiteral("_allFields")).toMap();
        const QVariantMap dynamicFields =
                piece.value(QStringLiteral("dynamicFields")).toMap();
        const QVariantMap source = allFields.isEmpty() ? dynamicFields : allFields;
        for (auto it = source.constBegin(); it != source.constEnd(); ++it) {
            fieldRows.append(QVariantMap{
                {QStringLiteral("field_name"), it.key()},
                {QStringLiteral("field_type"),
                 it.value().metaType().id() == QMetaType::Bool
                         ? QStringLiteral("boolean")
                         : (it.value().metaType().id() == QMetaType::Double
                            || it.value().metaType().id() == QMetaType::Int
                            ? QStringLiteral("number") : QStringLiteral("string"))},
                {QStringLiteral("text_value"), it.value().toString()},
                {QStringLiteral("number_value"), it.value()},
                {QStringLiteral("bool_value"),
                 it.value().metaType().id() == QMetaType::Bool
                         ? QVariant(it.value().toBool()) : QVariant()},
                {QStringLiteral("unit"), QString()},
                {QStringLiteral("queryable"), true},
                {QStringLiteral("sensitive"), false}
            });
        }
    }
    for (const QVariant &raw : fieldRows) {
        const QVariantMap row = raw.toMap();
        QSqlQuery field(m_database);
        field.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_record_field_values
    (record_id, field_name, field_type, text_value, number_value, bool_value,
     unit, queryable, sensitive)
VALUES (CAST(? AS uuid), ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(record_id, field_name) DO UPDATE SET
    field_type = EXCLUDED.field_type,
    text_value = EXCLUDED.text_value,
    number_value = EXCLUDED.number_value,
    bool_value = EXCLUDED.bool_value,
    unit = EXCLUDED.unit,
    queryable = EXCLUDED.queryable,
    sensitive = EXCLUDED.sensitive
)SQL"));
        field.addBindValue(recordId);
        field.addBindValue(nonNullText(
            row.value(QStringLiteral("field_name")).toString()));
        field.addBindValue(nonNullText(
            row.value(QStringLiteral("field_type"),
                      QStringLiteral("string")).toString()));
        field.addBindValue(nonNullText(
            row.value(QStringLiteral("text_value")).toString()));
        field.addBindValue(row.value(QStringLiteral("number_value")).isNull()
                           ? QVariant() : row.value(QStringLiteral("number_value")));
        field.addBindValue(row.value(QStringLiteral("bool_value")).isNull()
                           ? QVariant() : row.value(QStringLiteral("bool_value")).toBool());
        field.addBindValue(nonNullText(
            row.value(QStringLiteral("unit")).toString()));
        field.addBindValue(row.value(QStringLiteral("queryable"), true).toBool());
        field.addBindValue(row.value(QStringLiteral("sensitive"), false).toBool());
        if (!field.exec())
            return false;
    }

    for (const QVariant &raw : record.value(QStringLiteral("_attachments")).toList()) {
        const QVariantMap row = raw.toMap();
        QSqlQuery attachment(m_database);
        attachment.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_attachments
    (attachment_id, record_id, kind, original_path, path, sha256, byte_size,
     captured_at, created_at, missing)
VALUES (?, CAST(? AS uuid), ?, ?, ?, ?, ?, NULLIF(?, '')::timestamptz,
        COALESCE(NULLIF(?, '')::timestamptz, NOW()), ?)
ON CONFLICT(attachment_id) DO UPDATE SET
    path = EXCLUDED.path,
    sha256 = EXCLUDED.sha256,
    byte_size = EXCLUDED.byte_size,
    missing = EXCLUDED.missing
)SQL"));
        attachment.addBindValue(nonNullText(
            row.value(QStringLiteral("attachment_id")).toString()));
        attachment.addBindValue(recordId);
        attachment.addBindValue(nonNullText(
            row.value(QStringLiteral("kind")).toString()));
        attachment.addBindValue(nonNullText(
            row.value(QStringLiteral("original_path")).toString()));
        attachment.addBindValue(nonNullText(
            row.value(QStringLiteral("path")).toString()));
        attachment.addBindValue(nonNullText(
            row.value(QStringLiteral("sha256")).toString()));
        attachment.addBindValue(row.value(QStringLiteral("byte_size")).toLongLong());
        attachment.addBindValue(nonNullText(
            row.value(QStringLiteral("captured_at")).toString()));
        attachment.addBindValue(nonNullText(
            row.value(QStringLiteral("created_at")).toString()));
        attachment.addBindValue(row.value(QStringLiteral("missing")).toBool());
        if (!attachment.exec())
            return false;
    }

    QVariantList events = record.value(QStringLiteral("_recordEvents")).toList();
    if (events.isEmpty()) {
        const QString eventId = record.value(QStringLiteral("_recordEventId")).toString();
        const QString eventType = record.value(QStringLiteral("_recordEventType")).toString();
        if (!eventId.isEmpty() && !eventType.isEmpty()) {
            events.append(QVariantMap{
                {QStringLiteral("event_id"), eventId},
                {QStringLiteral("event_type"), eventType},
                {QStringLiteral("original_record_id"),
                 piece.value(QStringLiteral("rework_of")).toString()},
                {QStringLiteral("actor"),
                 piece.value(QStringLiteral("operator_id")).toString()},
                {QStringLiteral("occurred_at"), nowIso()},
                {QStringLiteral("payload"),
                 QVariantMap{{QStringLiteral("idempotencyKey"),
                              record.value(QStringLiteral("idempotencyKey")).toString()},
                             {QStringLiteral("source"),
                              piece.value(QStringLiteral("source")).toString()}}}
            });
        }
    }
    for (const QVariant &raw : events) {
        const QVariantMap row = raw.toMap();
        const QString originalRecordId =
                row.value(QStringLiteral("original_record_id")).toString();
        QSqlQuery event(m_database);
        event.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_record_events
    (event_id, record_id, event_type, original_record_id, actor, occurred_at, payload)
VALUES (?, CAST(? AS uuid), ?, NULLIF(?, '')::uuid, ?,
        COALESCE(NULLIF(?, '')::timestamptz, NOW()), CAST(? AS jsonb))
ON CONFLICT(event_id) DO NOTHING
)SQL"));
        event.addBindValue(nonNullText(
            row.value(QStringLiteral("event_id")).toString()));
        event.addBindValue(recordId);
        event.addBindValue(nonNullText(
            row.value(QStringLiteral("event_type")).toString()));
        event.addBindValue(nonNullText(
            isUuid(originalRecordId) ? originalRecordId : QString()));
        event.addBindValue(nonNullText(
            row.value(QStringLiteral("actor")).toString()));
        event.addBindValue(nonNullText(
            row.value(QStringLiteral("occurred_at")).toString()));
        event.addBindValue(jsonText(row.value(QStringLiteral("payload")).toMap()));
        if (!event.exec())
            return false;
    }
    return true;
}

bool PostgresWorker::ensureRunExists(const QVariantMap &record)
{
    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_production_runs
    (run_id, machine_name, station_name, recipe_name, product_code, started_at)
VALUES
    (CAST(:run_id AS uuid), :machine_name, :station_name, :recipe_name, :product_code,
     COALESCE(NULLIF(:started_at, '')::timestamptz, NOW()))
ON CONFLICT (run_id) DO NOTHING
)SQL"));
    bindText(query, QStringLiteral(":run_id"),
             record.value(QStringLiteral("runId")).toString());
    bindText(query, QStringLiteral(":machine_name"),
             record.value(QStringLiteral("machineName")).toString());
    bindText(query, QStringLiteral(":station_name"),
             record.value(QStringLiteral("stationName")).toString());
    bindText(query, QStringLiteral(":recipe_name"),
             record.value(QStringLiteral("recipeName")).toString());
    bindText(query, QStringLiteral(":product_code"),
             record.value(QStringLiteral("productCode")).toString());
    bindText(query, QStringLiteral(":started_at"),
             timestampOrNow(record, QStringLiteral("startedAt")));
    return query.exec();
}

bool PostgresWorker::writeInspectionRecord(const QVariantMap &record)
{
    if (!ensureRunExists(record))
        return false;
    const QVariantMap piece = record.value(QStringLiteral("_workpiece")).toMap();

    QSqlQuery query(m_database);
    query.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_inspections
    (event_id, run_id, record_id, machine_name, station_name, recipe_name,
     recipe_version, product_code, serial_number, batch_number, template_id,
     template_version, image_origin, mode,
     calibration_version, calibration_fingerprint, calibration_stamps,
     point_id, point_index, x_mm, y_mm, z_mm, verdict, ok,
     error_message, image_path, measured_at, payload)
VALUES
    (NULLIF(:event_id, ''), CAST(:run_id AS uuid), CAST(:record_id AS uuid),
     :machine_name, :station_name, :recipe_name, :recipe_version, :product_code,
     :serial_number, :batch_number, :template_id, :template_version,
     :image_origin, :mode,
     :calibration_version, :calibration_fingerprint,
     CAST(:calibration_stamps AS jsonb),
     :point_id, NULLIF(:point_index, -1), :x_mm, :y_mm, :z_mm, :verdict, :ok,
     :error_message, :image_path,
     COALESCE(NULLIF(:measured_at, '')::timestamptz, NOW()),
     CAST(:payload AS jsonb))
ON CONFLICT DO NOTHING
)SQL"));
    bindText(query, QStringLiteral(":event_id"),
             record.value(QStringLiteral("_outboxJobId")).toString());
    bindText(query, QStringLiteral(":run_id"),
             record.value(QStringLiteral("runId")).toString());
    bindText(query, QStringLiteral(":record_id"),
             piece.value(QStringLiteral("record_id"),
                         record.value(QStringLiteral("recordId"),
                                      record.value(QStringLiteral("runId"))))
                     .toString());
    bindText(query, QStringLiteral(":machine_name"),
             record.value(QStringLiteral("machineName")).toString());
    bindText(query, QStringLiteral(":station_name"),
             record.value(QStringLiteral("stationName")).toString());
    bindText(query, QStringLiteral(":recipe_name"),
             record.value(QStringLiteral("recipeName")).toString());
    bindText(query, QStringLiteral(":recipe_version"),
             record.value(QStringLiteral("recipeVersion")).toString());
    bindText(query, QStringLiteral(":product_code"),
             record.value(QStringLiteral("productCode")).toString());
    bindText(query, QStringLiteral(":serial_number"),
             record.value(QStringLiteral("serialNumber")).toString());
    bindText(query, QStringLiteral(":batch_number"),
             record.value(QStringLiteral("batchNumber")).toString());
    bindText(query, QStringLiteral(":template_id"),
             record.value(QStringLiteral("templateId")).toString());
    query.bindValue(QStringLiteral(":template_version"),
                    record.value(QStringLiteral("templateVersion"), 1).toInt());
    bindText(query, QStringLiteral(":image_origin"),
             record.value(QStringLiteral("imageOrigin")).toString());
    bindText(query, QStringLiteral(":mode"),
             piece.value(QStringLiteral("mode"),
                         QStringLiteral("production")).toString());
    bindText(query, QStringLiteral(":calibration_version"),
             piece.value(QStringLiteral("calibration_version"),
                         record.value(QStringLiteral("calibrationVersion")))
                     .toString());
    bindText(query, QStringLiteral(":calibration_fingerprint"),
             piece.value(QStringLiteral("calibration_fingerprint"),
                         record.value(QStringLiteral("calibrationFingerprint")))
                     .toString());
    query.bindValue(QStringLiteral(":calibration_stamps"),
                    jsonText(piece.contains(QStringLiteral("calibration_stamps"))
                             ? piece.value(QStringLiteral("calibration_stamps"))
                             : record.value(QStringLiteral("calibrationStamps"),
                                            QVariantList{})));
    bindText(query, QStringLiteral(":point_id"),
             record.value(QStringLiteral("pointId")).toString());
    query.bindValue(QStringLiteral(":point_index"), record.value(QStringLiteral("pointIndex"), -1));
    query.bindValue(QStringLiteral(":x_mm"), record.value(QStringLiteral("x")));
    query.bindValue(QStringLiteral(":y_mm"), record.value(QStringLiteral("y")));
    query.bindValue(QStringLiteral(":z_mm"), record.value(QStringLiteral("z")));
    bindText(query, QStringLiteral(":verdict"),
             record.value(QStringLiteral("verdict")).toString());
    query.bindValue(QStringLiteral(":ok"), record.value(QStringLiteral("ok")).toBool());
    bindText(query, QStringLiteral(":error_message"),
             record.value(QStringLiteral("error")).toString());
    bindText(query, QStringLiteral(":image_path"),
             record.value(QStringLiteral("imagePath")).toString());
    bindText(query, QStringLiteral(":measured_at"),
             timestampOrNow(record, QStringLiteral("measuredAt")));
    query.bindValue(QStringLiteral(":payload"), jsonText(record.value(QStringLiteral("payload"))));
    if (!query.exec())
        return false;
    return writeWorkpieceRecord(record);
}

bool PostgresWorker::writeLogRecord(const QVariantMap &record)
{
    if (!m_database.transaction())
        return false;

    QSqlQuery logQuery(m_database);
    logQuery.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_logs (event_id, occurred_at, log_level, source, message, context)
VALUES
    (NULLIF(:event_id, ''), COALESCE(NULLIF(:occurred_at, '')::timestamptz, NOW()),
     :log_level, :source, :message, CAST(:context AS jsonb))
ON CONFLICT DO NOTHING
)SQL"));
    bindText(logQuery, QStringLiteral(":event_id"),
             record.value(QStringLiteral("_outboxJobId")).toString());
    bindText(logQuery, QStringLiteral(":occurred_at"),
             timestampOrNow(record, QStringLiteral("timestamp")));
    bindText(logQuery, QStringLiteral(":log_level"),
             record.value(QStringLiteral("level"), QStringLiteral("info")).toString());
    bindText(logQuery, QStringLiteral(":source"),
             record.value(QStringLiteral("source")).toString());
    bindText(logQuery, QStringLiteral(":message"),
             record.value(QStringLiteral("message")).toString());
    logQuery.bindValue(QStringLiteral(":context"), jsonText(record.value(QStringLiteral("context"))));
    if (!logQuery.exec()) {
        m_database.rollback();
        return false;
    }

    const QString level = record.value(QStringLiteral("level")).toString().toLower();
    if (level == QStringLiteral("error") || level == QStringLiteral("critical")) {
        QSqlQuery errorQuery(m_database);
        errorQuery.prepare(QStringLiteral(R"SQL(
INSERT INTO mv_errors (event_id, occurred_at, source, error_code, message, run_id, context)
VALUES
    (NULLIF(:event_id, ''), COALESCE(NULLIF(:occurred_at, '')::timestamptz, NOW()),
     :source, :error_code, :message,
     NULLIF(:run_id, '')::uuid,
     CAST(:context AS jsonb))
)SQL"));
        bindText(errorQuery, QStringLiteral(":occurred_at"),
                 timestampOrNow(record, QStringLiteral("timestamp")));
        bindText(errorQuery, QStringLiteral(":event_id"),
                 record.value(QStringLiteral("_outboxJobId")).toString());
        bindText(errorQuery, QStringLiteral(":source"),
                 record.value(QStringLiteral("source")).toString());
        bindText(errorQuery, QStringLiteral(":error_code"),
                 record.value(QStringLiteral("errorCode")).toString());
        bindText(errorQuery, QStringLiteral(":message"),
                 record.value(QStringLiteral("message")).toString());
        bindText(errorQuery, QStringLiteral(":run_id"),
                 record.value(QStringLiteral("runId")).toString());
        errorQuery.bindValue(QStringLiteral(":context"), jsonText(record.value(QStringLiteral("context"))));
        if (!errorQuery.exec()) {
            m_database.rollback();
            return false;
        }
    }

    if (!m_database.commit()) {
        m_database.rollback();
        return false;
    }
    return true;
}

void PostgresWorker::enqueue(const Job &job)
{
    if (!m_desired)
        return;
    while (m_queue.size() >= kMaxQueuedJobs) {
        const Job dropped = m_queue.dequeue();
        emit jobFailed(dropped.kind, QStringLiteral("PostgreSQL 写入队列已满，最旧任务被丢弃"));
    }
    m_queue.enqueue(job);
    emit pendingChanged(m_queue.size());
    if (m_connected)
        flushQueue();
    else if (!m_connecting)
        scheduleReconnect();
}

void PostgresWorker::closeDatabase()
{
    if (!m_database.isValid())
        return;
    m_database.close();
    m_database = QSqlDatabase();
    QSqlDatabase::removeDatabase(m_connectionName);
    m_connected = false;
}

void PostgresWorker::markConnectionFailure(const QString &error)
{
    closeDatabase();
    m_connecting = false;
    publishConnectionState(false, false,
                           QStringLiteral("PostgreSQL 连接中断"), error);
    scheduleReconnect();
}

void PostgresWorker::scheduleReconnect()
{
    if (m_desired && !m_retryTimer->isActive())
        m_retryTimer->start(kRetryIntervalMs);
}

void PostgresWorker::publishConnectionState(bool connected, bool connecting,
                                            const QString &status, const QString &error)
{
    emit connectionStateChanged(connected, connecting, status, error);
}
