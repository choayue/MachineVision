#include "CameraParameterSchema.h"

#include <QCryptographicHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QMetaType>
#include <QRegularExpression>
#include <QSet>

#include <algorithm>
#include <cmath>
#include <limits>

namespace {

constexpr int kMaxParameters = 128;
constexpr int kMaxGroups = 64;
constexpr int kMaxOptions = 256;
constexpr int kMaxKeyLength = 128;
constexpr int kMaxTextLength = 256;
constexpr int kMaxPatternLength = 256;
constexpr double kEpsilon = 1e-7;
constexpr int kMaxMigrations = 16;
constexpr int kMaxMigrationRules = 128;
constexpr int kMaxMigrationValueMappings = 256;

bool isIntegerType(int typeId)
{
    switch (typeId) {
    case QMetaType::Int:
    case QMetaType::UInt:
    case QMetaType::Long:
    case QMetaType::ULong:
    case QMetaType::LongLong:
    case QMetaType::ULongLong:
    case QMetaType::Short:
    case QMetaType::UShort:
    case QMetaType::Char:
    case QMetaType::SChar:
    case QMetaType::UChar:
        return true;
    default:
        return false;
    }
}

bool isFloatingType(int typeId)
{
    return typeId == QMetaType::Double || typeId == QMetaType::Float;
}

bool isNumericValue(const QVariant &value)
{
    return value.isValid() && !value.isNull()
        && (isIntegerType(value.typeId()) || isFloatingType(value.typeId()));
}

QString normalizedType(const QVariant &value)
{
    const QString type = value.toString().trimmed().toLower();
    if (type == QStringLiteral("number")
        || type == QStringLiteral("integer")
        || type == QStringLiteral("boolean")
        || type == QStringLiteral("string")
        || type == QStringLiteral("enum")) {
        return type;
    }
    return QStringLiteral("unsupported");
}

bool isScalarOptionValue(const QVariant &value)
{
    if (!value.isValid() || value.isNull())
        return false;
    const int type = value.typeId();
    return type == QMetaType::Bool || type == QMetaType::QString
        || isIntegerType(type) || isFloatingType(type);
}

QString boundedText(const QVariant &value, int limit = kMaxTextLength)
{
    const QString text = value.toString();
    return text.size() <= limit ? text : text.left(limit);
}

double numericOrNan(const QVariant &value)
{
    if (!isNumericValue(value))
        return std::numeric_limits<double>::quiet_NaN();
    bool ok = false;
    const double result = value.toDouble(&ok);
    return ok ? result : std::numeric_limits<double>::quiet_NaN();
}

bool validFinite(double value)
{
    return std::isfinite(value);
}

QJsonValue canonicalJsonValue(const QJsonValue &value);

QJsonObject canonicalJsonObject(const QJsonObject &object)
{
    QJsonObject result;
    QStringList keys = object.keys();
    keys.sort();
    for (const QString &key : keys)
        result.insert(key, canonicalJsonValue(object.value(key)));
    return result;
}

QJsonValue canonicalJsonValue(const QJsonValue &value)
{
    if (value.isObject())
        return canonicalJsonObject(value.toObject());
    if (value.isArray()) {
        QJsonArray result;
        const QJsonArray array = value.toArray();
        for (const QJsonValue &item : array)
            result.append(canonicalJsonValue(item));
        return result;
    }
    return value;
}

QString canonicalJson(const QVariant &value)
{
    const QJsonValue json = canonicalJsonValue(QJsonValue::fromVariant(value));
    if (json.isObject()) {
        return QString::fromUtf8(
            QJsonDocument(json.toObject()).toJson(QJsonDocument::Compact));
    }
    if (json.isArray()) {
        return QString::fromUtf8(
            QJsonDocument(json.toArray()).toJson(QJsonDocument::Compact));
    }
    QJsonArray wrapper;
    wrapper.append(json);
    return QString::fromUtf8(
        QJsonDocument(wrapper).toJson(QJsonDocument::Compact));
}

QString optionSortKey(const QVariantMap &option)
{
    return canonicalJson(option.value(QStringLiteral("value")));
}

QVariantMap normalizeOption(const QVariant &raw, bool *ok)
{
    if (ok)
        *ok = false;
    QVariantMap option;
    if (raw.typeId() == QMetaType::QString) {
        const QString value = raw.toString();
        if (value.size() > kMaxTextLength)
            return {};
        option.insert(QStringLiteral("value"), value);
        option.insert(QStringLiteral("label"), value);
    } else if (raw.metaType().id() == QMetaType::QVariantMap) {
        const QVariantMap map = raw.toMap();
        if (!map.contains(QStringLiteral("value")))
            return {};
        const QVariant value = map.value(QStringLiteral("value"));
        if (!isScalarOptionValue(value))
            return {};
        option.insert(QStringLiteral("value"), value);
        const QString label = boundedText(map.value(QStringLiteral("label")));
        if (!label.isEmpty())
            option.insert(QStringLiteral("label"), label);
        const QString labelKey = boundedText(map.value(QStringLiteral("labelKey")),
                                             kMaxKeyLength);
        if (!labelKey.isEmpty())
            option.insert(QStringLiteral("labelKey"), labelKey);
        if (!option.contains(QStringLiteral("label"))
            && !option.contains(QStringLiteral("labelKey"))) {
            option.insert(QStringLiteral("label"), value.toString());
        }
    } else {
        return {};
    }
    if (ok)
        *ok = true;
    return option;
}

QVariantMap fieldError(const QString &code, const QString &message)
{
    return {
        {QStringLiteral("code"), code},
        {QStringLiteral("message"), message}
    };
}

QVariantMap fieldError(const QString &code, const QString &message,
                       const QVariantMap &details)
{
    QVariantMap result = details;
    result.insert(QStringLiteral("code"), code);
    result.insert(QStringLiteral("message"), message);
    return result;
}

bool nearInteger(double value)
{
    return std::abs(value - std::round(value)) <= kEpsilon;
}

bool stringMatches(const QVariantMap &parameter,
                   const QString &value,
                   QVariantMap *error)
{
    const QVariant minLength = parameter.value(QStringLiteral("minLength"));
    const QVariant maxLength = parameter.value(QStringLiteral("maxLength"));
    if (minLength.isValid() && value.size() < minLength.toInt()) {
        *error = fieldError(QStringLiteral("minLength"),
                            QStringLiteral("Text is shorter than the minimum length"),
                            {{QStringLiteral("minimum"), minLength.toInt()}});
        return false;
    }
    if (maxLength.isValid() && value.size() > maxLength.toInt()) {
        *error = fieldError(QStringLiteral("maxLength"),
                            QStringLiteral("Text exceeds the maximum length"),
                            {{QStringLiteral("maximum"), maxLength.toInt()}});
        return false;
    }
    const QString pattern = parameter.value(QStringLiteral("pattern")).toString();
    if (!pattern.isEmpty()) {
        const QRegularExpression expression(pattern);
        if (expression.isValid() && !expression.match(value).hasMatch()) {
            *error = fieldError(QStringLiteral("pattern"),
                                QStringLiteral("Text does not match the required format"));
            return false;
        }
    }
    return true;
}

bool typeCompatible(const QString &type, const QVariant &value)
{
    if (type == QStringLiteral("number") || type == QStringLiteral("integer"))
        return isNumericValue(value) && validFinite(value.toDouble());
    if (type == QStringLiteral("boolean"))
        return value.typeId() == QMetaType::Bool;
    if (type == QStringLiteral("string"))
        return value.typeId() == QMetaType::QString;
    if (type == QStringLiteral("enum"))
        return isScalarOptionValue(value);
    return false;
}

QVariantList normalizedParameters(const QVariantMap &schema)
{
    return schema.value(QStringLiteral("parameters")).toList();
}

bool isScalarMigrationValue(const QVariant &value)
{
    if (!value.isValid() || value.isNull())
        return false;
    const int type = value.metaType().id();
    if (type == QMetaType::Double || type == QMetaType::Float)
        return validFinite(value.toDouble());
    return type == QMetaType::Bool || type == QMetaType::QString
        || isIntegerType(type);
}

void appendIssue(QStringList *issues, const QString &issue)
{
    if (issues && !issues->contains(issue))
        issues->append(issue);
}

QVariantMap normalizedMigrationSource(const QVariantMap &raw, bool *ok)
{
    QVariantMap source;
    bool valid = true;
    bool hasCriterion = false;
    for (auto it = raw.cbegin(); it != raw.cend(); ++it) {
        const QString key = it.key();
        if (key == QStringLiteral("providerId")
            || key == QStringLiteral("deviceId")
            || key == QStringLiteral("schemaId")
            || key == QStringLiteral("schemaFingerprint")) {
            if (it.value().metaType().id() != QMetaType::QString
                || it.value().toString().isEmpty()
                || it.value().toString().size() > kMaxTextLength) {
                valid = false;
                continue;
            }
            source.insert(key, it.value().toString());
            hasCriterion = true;
            continue;
        }
        if (key == QStringLiteral("schemaVersion")) {
            const QVariant value = it.value();
            if (!isNumericValue(value) || !validFinite(value.toDouble())
                || !nearInteger(value.toDouble())
                || value.toDouble() < 0.0
                || value.toDouble() > double((std::numeric_limits<int>::max)())) {
                valid = false;
                continue;
            }
            source.insert(key, int(value.toDouble()));
            hasCriterion = true;
            continue;
        }
        // An unrecognized criterion must not silently broaden rule matching.
        valid = false;
    }
    if (ok)
        *ok = valid && hasCriterion;
    return source;
}

QVariantMap parameterFromList(const QVariantList &parameters, const QString &key)
{
    for (const QVariant &item : parameters) {
        const QVariantMap parameter = item.toMap();
        if (parameter.value(QStringLiteral("key")).toString() == key)
            return parameter;
    }
    return {};
}

QVariantList normalizedMigrations(const QVariant &raw,
                                  const QVariantList &targetParameters,
                                  QStringList *issues)
{
    QVariantList migrations;
    if (!raw.isValid() || raw.isNull())
        return migrations;
    const QVariantList rawMigrations = raw.toList();
    int ruleCount = 0;
    for (int migrationIndex = 0; migrationIndex < rawMigrations.size();
         ++migrationIndex) {
        if (migrations.size() >= kMaxMigrations) {
            appendIssue(issues, QStringLiteral("migration-limit"));
            break;
        }
        if (rawMigrations.at(migrationIndex).metaType().id()
                != QMetaType::QVariantMap) {
            appendIssue(issues, QStringLiteral("migration-invalid-set:%1")
                                    .arg(migrationIndex));
            continue;
        }
        const QVariantMap rawMigration = rawMigrations.at(migrationIndex).toMap();
        bool sourceOk = false;
        const QVariantMap source = normalizedMigrationSource(
            rawMigration.value(QStringLiteral("source")).toMap(), &sourceOk);
        if (!sourceOk) {
            appendIssue(issues, QStringLiteral("migration-invalid-source:%1")
                                    .arg(migrationIndex));
            continue;
        }
        const QVariantList rawRules =
            rawMigration.value(QStringLiteral("rules")).toList();
        if (rawRules.isEmpty()) {
            appendIssue(issues, QStringLiteral("migration-empty-rules:%1")
                                    .arg(migrationIndex));
            continue;
        }
        QVariantList rules;
        for (int ruleIndex = 0; ruleIndex < rawRules.size(); ++ruleIndex) {
            if (ruleCount >= kMaxMigrationRules) {
                appendIssue(issues, QStringLiteral("migration-rule-limit"));
                break;
            }
            const QVariantMap rawRule = rawRules.at(ruleIndex).toMap();
            const QVariant fromValue = rawRule.value(QStringLiteral("from"));
            const QVariant toValue = rawRule.value(QStringLiteral("to"));
            const QString from = fromValue.toString();
            const QString to = toValue.toString();
            if (fromValue.metaType().id() != QMetaType::QString
                || toValue.metaType().id() != QMetaType::QString
                || from.trimmed().isEmpty() || to.trimmed().isEmpty()
                || from.size() > kMaxKeyLength || to.size() > kMaxKeyLength) {
                appendIssue(issues,
                            QStringLiteral("migration-invalid-rule:%1:%2")
                                .arg(migrationIndex).arg(ruleIndex));
                continue;
            }
            if (rawRule.contains(QStringLiteral("values"))
                && (rawRule.contains(QStringLiteral("scale"))
                    || rawRule.contains(QStringLiteral("offset"))
                    || rawRule.contains(QStringLiteral("clamp")))) {
                appendIssue(issues,
                            QStringLiteral("migration-invalid-rule:%1:%2")
                                .arg(migrationIndex).arg(ruleIndex));
                continue;
            }
            QVariantMap rule{
                {QStringLiteral("from"), from},
                {QStringLiteral("to"), to}
            };
            if (rawRule.contains(QStringLiteral("scale"))) {
                const QVariant value = rawRule.value(QStringLiteral("scale"));
                if (!isNumericValue(value) || !validFinite(value.toDouble())) {
                    appendIssue(issues,
                                QStringLiteral("migration-invalid-rule:%1:%2")
                                    .arg(migrationIndex).arg(ruleIndex));
                    continue;
                }
                rule.insert(QStringLiteral("scale"), value.toDouble());
            }
            if (rawRule.contains(QStringLiteral("offset"))) {
                const QVariant value = rawRule.value(QStringLiteral("offset"));
                if (!isNumericValue(value) || !validFinite(value.toDouble())) {
                    appendIssue(issues,
                                QStringLiteral("migration-invalid-rule:%1:%2")
                                    .arg(migrationIndex).arg(ruleIndex));
                    continue;
                }
                rule.insert(QStringLiteral("offset"), value.toDouble());
            }
            if (rawRule.contains(QStringLiteral("clamp"))) {
                if (rawRule.value(QStringLiteral("clamp")).metaType().id()
                        != QMetaType::Bool) {
                    appendIssue(issues,
                                QStringLiteral("migration-invalid-rule:%1:%2")
                                    .arg(migrationIndex).arg(ruleIndex));
                    continue;
                }
                rule.insert(QStringLiteral("clamp"),
                            rawRule.value(QStringLiteral("clamp")).toBool());
            }
            if (rawRule.contains(QStringLiteral("values"))) {
                const QVariant valuesValue =
                    rawRule.value(QStringLiteral("values"));
                const QVariantList rawValues = valuesValue.toList();
                if (valuesValue.metaType().id() != QMetaType::QVariantList
                    || rawValues.isEmpty()
                    || rawValues.size() > kMaxMigrationValueMappings) {
                    appendIssue(issues,
                                QStringLiteral("migration-invalid-rule:%1:%2")
                                    .arg(migrationIndex).arg(ruleIndex));
                    continue;
                }
                QVariantList values;
                bool valuesOk = true;
                for (const QVariant &entry : rawValues) {
                    const QVariantMap mapping = entry.toMap();
                    const QVariant entryFrom =
                        mapping.value(QStringLiteral("from"));
                    const QVariant entryTo =
                        mapping.value(QStringLiteral("to"));
                    if (entry.metaType().id() != QMetaType::QVariantMap
                        || !mapping.contains(QStringLiteral("from"))
                        || !mapping.contains(QStringLiteral("to"))
                        || !isScalarMigrationValue(entryFrom)
                        || !isScalarMigrationValue(entryTo)) {
                        valuesOk = false;
                        break;
                    }
                    values.append(QVariantMap{
                        {QStringLiteral("from"), entryFrom},
                        {QStringLiteral("to"), entryTo}
                    });
                }
                if (!valuesOk) {
                    appendIssue(issues,
                                QStringLiteral("migration-invalid-rule:%1:%2")
                                    .arg(migrationIndex).arg(ruleIndex));
                    continue;
                }
                rule.insert(QStringLiteral("values"), values);
            }
            const QVariantMap targetParameter =
                parameterFromList(targetParameters, to);
            if (targetParameter.isEmpty()) {
                appendIssue(issues,
                            QStringLiteral("migration-unknown-target:%1").arg(to));
            } else if (targetParameter.value(QStringLiteral("readOnly")).toBool()) {
                appendIssue(issues,
                            QStringLiteral("migration-readonly-target:%1").arg(to));
            }
            ++ruleCount;
            rules.append(rule);
        }
        if (rules.isEmpty())
            continue;
        QString id = rawMigration.value(QStringLiteral("id")).toString();
        if (id.isEmpty())
            id = QStringLiteral("migration-%1").arg(migrations.size());
        if (id.size() > kMaxKeyLength)
            id = id.left(kMaxKeyLength);
        migrations.append(QVariantMap{
            {QStringLiteral("id"), id},
            {QStringLiteral("source"), source},
            {QStringLiteral("rules"), rules}
        });
    }
    return migrations;
}

bool isValueCompatibleWithParameter(const QVariantMap &parameter,
                                    const QVariant &value)
{
    if (parameter.value(QStringLiteral("readOnly")).toBool())
        return false;
    if (!value.isValid() || value.isNull())
        return parameter.value(QStringLiteral("nullable")).toBool();
    const QString type = parameter.value(QStringLiteral("type")).toString();
    if (type == QStringLiteral("number")
        || type == QStringLiteral("integer")) {
        if (!typeCompatible(type, value))
            return false;
        const double number = value.toDouble();
        if (type == QStringLiteral("integer") && !nearInteger(number))
            return false;
        if (parameter.contains(QStringLiteral("minimum"))
            && number < parameter.value(QStringLiteral("minimum")).toDouble())
            return false;
        if (parameter.contains(QStringLiteral("maximum"))
            && number > parameter.value(QStringLiteral("maximum")).toDouble())
            return false;
        if (parameter.contains(QStringLiteral("step"))) {
            const double step = parameter.value(QStringLiteral("step")).toDouble();
            const double base =
                parameter.value(QStringLiteral("minimum"), 0.0).toDouble();
            if (step > 0.0 && !nearInteger((number - base) / step))
                return false;
        }
        return true;
    }
    if (type == QStringLiteral("string")) {
        if (value.typeId() != QMetaType::QString)
            return false;
        QVariantMap error;
        return stringMatches(parameter, value.toString(), &error);
    }
    if (type == QStringLiteral("enum")) {
        const QVariantList options =
            parameter.value(QStringLiteral("options")).toList();
        for (const QVariant &option : options) {
            if (CameraParameterSchema::optionValueEquals(
                    option.toMap().value(QStringLiteral("value")), value))
                return true;
        }
        return false;
    }
    return typeCompatible(type, value);
}

} // namespace

namespace CameraParameterSchema {

bool isEmpty(const QVariantMap &schema)
{
    return schema.isEmpty();
}

bool isSupported(const QVariantMap &schema)
{
    return !schema.isEmpty() && schema.value(QStringLiteral("supported"), true).toBool();
}

QStringList parameterKeys(const QVariantMap &schema)
{
    QStringList keys;
    const QVariantList parameters = normalizedParameters(schema);
    for (const QVariant &item : parameters) {
        const QVariantMap parameter = item.toMap();
        const QString key = parameter.value(QStringLiteral("key")).toString();
        if (!key.isEmpty())
            keys.append(key);
    }
    return keys;
}

QVariantMap parameterByKey(const QVariantMap &schema, const QString &key)
{
    const QVariantList parameters = normalizedParameters(schema);
    for (const QVariant &item : parameters) {
        const QVariantMap parameter = item.toMap();
        if (parameter.value(QStringLiteral("key")).toString() == key)
            return parameter;
    }
    return {};
}

QVariantMap normalize(const QVariantMap &raw)
{
    if (raw.isEmpty())
        return {};

    QVariantMap schema;
    const QVariant versionValue = raw.value(QStringLiteral("schemaVersion"), 1);
    bool versionOk = false;
    const int requestedVersion = versionValue.toInt(&versionOk);
    const bool supported = versionOk
        && requestedVersion >= 1 && requestedVersion <= CurrentVersion;

    schema.insert(QStringLiteral("schemaVersion"), CurrentVersion);
    schema.insert(QStringLiteral("supported"), supported);
    schema.insert(QStringLiteral("id"),
                  boundedText(raw.value(QStringLiteral("id")),
                              kMaxKeyLength));
    schema.insert(QStringLiteral("revision"),
                  raw.value(QStringLiteral("revision"), 1).toInt());
    schema.insert(QStringLiteral("title"),
                  boundedText(raw.value(QStringLiteral("title"))));
    schema.insert(QStringLiteral("inferred"), false);

    QStringList issues;
    if (!supported) {
        issues.append(QStringLiteral("unsupported-schema-version"));
    }

    QVariantList groups;
    QSet<QString> groupIds;
    const QVariantList rawGroups = raw.value(QStringLiteral("groups")).toList();
    for (const QVariant &item : rawGroups) {
        if (groups.size() >= kMaxGroups)
            break;
        const QVariantMap group = item.toMap();
        QString id = boundedText(group.value(QStringLiteral("id")),
                                 kMaxKeyLength).trimmed();
        if (id.isEmpty() || groupIds.contains(id))
            continue;
        groupIds.insert(id);
        groups.append(QVariantMap{
            {QStringLiteral("id"), id},
            {QStringLiteral("label"),
             boundedText(group.value(QStringLiteral("label")))},
            {QStringLiteral("labelKey"),
             boundedText(group.value(QStringLiteral("labelKey")),
                         kMaxKeyLength)},
            {QStringLiteral("order"),
             group.value(QStringLiteral("order"), 0).toInt()},
            {QStringLiteral("collapsedByDefault"),
             group.value(QStringLiteral("collapsedByDefault"), false).toBool()}
        });
    }
    schema.insert(QStringLiteral("groups"), groups);

    QVariantList parameters;
    QSet<QString> keys;
    const QVariantList rawParameters =
        raw.value(QStringLiteral("parameters")).toList();
    if (rawParameters.size() > kMaxParameters) {
        issues.append(QStringLiteral("parameter-limit"));
    }
    for (const QVariant &item : rawParameters) {
        if (parameters.size() >= kMaxParameters)
            break;
        const QVariantMap source = item.toMap();
        const QString key = source.value(QStringLiteral("key")).toString();
        if (key.trimmed().isEmpty() || key.size() > kMaxKeyLength) {
            issues.append(QStringLiteral("invalid-parameter-key"));
            continue;
        }
        if (keys.contains(key)) {
            issues.append(QStringLiteral("duplicate-parameter-key:%1").arg(key));
            continue;
        }
        keys.insert(key);

        QString type = normalizedType(source.value(QStringLiteral("type")));
        const bool unsupportedType = type == QStringLiteral("unsupported");
        bool readOnly = source.value(QStringLiteral("readOnly"), false).toBool()
            || !supported || unsupportedType;
        QString readOnlyReason = !supported
            ? QStringLiteral("unsupportedSchemaVersion")
            : (unsupportedType
                   ? QStringLiteral("unsupportedType")
                   : (readOnly
                          ? boundedText(
                                source.value(QStringLiteral("readOnlyReason")),
                                kMaxKeyLength)
                          : QString()));

        QVariantMap parameter;
        parameter.insert(QStringLiteral("key"), key);
        parameter.insert(QStringLiteral("type"), type);
        parameter.insert(QStringLiteral("label"),
                         boundedText(source.value(QStringLiteral("label"))));
        parameter.insert(QStringLiteral("labelKey"),
                         boundedText(source.value(QStringLiteral("labelKey")),
                                     kMaxKeyLength));
        parameter.insert(QStringLiteral("description"),
                         boundedText(source.value(QStringLiteral("description"))));
        parameter.insert(QStringLiteral("unit"),
                         boundedText(source.value(QStringLiteral("unit")), 64));
        parameter.insert(QStringLiteral("group"),
                         boundedText(source.value(QStringLiteral("group")),
                                     kMaxKeyLength));
        parameter.insert(QStringLiteral("order"),
                         source.value(QStringLiteral("order"), 0).toInt());
        parameter.insert(QStringLiteral("required"),
                         source.value(QStringLiteral("required"), false).toBool());
        parameter.insert(QStringLiteral("advanced"),
                         source.value(QStringLiteral("advanced"), false).toBool());
        parameter.insert(QStringLiteral("nullable"),
                         source.value(QStringLiteral("nullable"), false).toBool());

        if (type == QStringLiteral("number")
            || type == QStringLiteral("integer")) {
            const double minimum = numericOrNan(
                source.value(QStringLiteral("minimum")));
            const double maximum = numericOrNan(
                source.value(QStringLiteral("maximum")));
            const bool hasMinimum = validFinite(minimum);
            const bool hasMaximum = validFinite(maximum);
            if (source.contains(QStringLiteral("minimum")) && !hasMinimum) {
                readOnly = true;
                readOnlyReason = QStringLiteral("invalidRange");
                issues.append(QStringLiteral("invalid-range:%1").arg(key));
            }
            if (source.contains(QStringLiteral("maximum")) && !hasMaximum) {
                readOnly = true;
                readOnlyReason = QStringLiteral("invalidRange");
                issues.append(QStringLiteral("invalid-range:%1").arg(key));
            }
            if (hasMinimum && hasMaximum && minimum > maximum) {
                readOnly = true;
                readOnlyReason = QStringLiteral("invalidRange");
                issues.append(QStringLiteral("invalid-range:%1").arg(key));
            } else {
                if (hasMinimum)
                    parameter.insert(QStringLiteral("minimum"), minimum);
                if (hasMaximum)
                    parameter.insert(QStringLiteral("maximum"), maximum);
            }

            const double step = numericOrNan(
                source.value(QStringLiteral("step")));
            if (source.contains(QStringLiteral("step"))
                && (!validFinite(step) || step <= 0.0)) {
                issues.append(QStringLiteral("invalid-step:%1").arg(key));
            } else if (validFinite(step)) {
                parameter.insert(QStringLiteral("step"), step);
            }
            const int decimals = std::clamp(
                source.value(QStringLiteral("decimals"),
                             type == QStringLiteral("integer") ? 0 : 3).toInt(),
                0, 9);
            parameter.insert(QStringLiteral("decimals"), decimals);
        }

        if (type == QStringLiteral("string")) {
            const int minLength = std::max(
                0, source.value(QStringLiteral("minLength"), 0).toInt());
            const int maxLength = std::max(
                minLength, source.value(QStringLiteral("maxLength"),
                                        4096).toInt());
            parameter.insert(QStringLiteral("minLength"), minLength);
            parameter.insert(QStringLiteral("maxLength"),
                             std::min(maxLength, 16384));
            const QString pattern =
                source.value(QStringLiteral("pattern")).toString();
            if (!pattern.isEmpty()) {
                if (pattern.size() > kMaxPatternLength
                    || !QRegularExpression(pattern).isValid()) {
                    readOnly = true;
                    readOnlyReason = QStringLiteral("invalidPattern");
                    issues.append(QStringLiteral("invalid-pattern:%1").arg(key));
                } else {
                    parameter.insert(QStringLiteral("pattern"), pattern);
                }
            }
        }

        if (type == QStringLiteral("enum")) {
            QVariantList options;
            const QVariantList rawOptions =
                source.value(QStringLiteral("options")).toList();
            for (const QVariant &rawOption : rawOptions) {
                if (options.size() >= kMaxOptions) {
                    issues.append(QStringLiteral("option-limit:%1").arg(key));
                    break;
                }
                bool optionOk = false;
                const QVariantMap option = normalizeOption(rawOption, &optionOk);
                if (!optionOk) {
                    issues.append(QStringLiteral("invalid-option:%1").arg(key));
                    continue;
                }
                const QVariant optionValue = option.value(QStringLiteral("value"));
                bool duplicate = false;
                for (const QVariant &existing : options) {
                    if (optionValueEquals(existing.toMap().value(
                                              QStringLiteral("value")),
                                          optionValue)) {
                        duplicate = true;
                        break;
                    }
                }
                if (!duplicate)
                    options.append(option);
            }
            if (options.isEmpty()) {
                readOnly = true;
                readOnlyReason = QStringLiteral("noOptions");
            }
            parameter.insert(QStringLiteral("options"), options);
        }

        const QVariant defaultValue = source.value(QStringLiteral("default"));
        if (source.contains(QStringLiteral("default"))) {
            bool defaultValid = typeCompatible(type, defaultValue);
            if (defaultValid && type == QStringLiteral("integer")) {
                defaultValid = isNumericValue(defaultValue)
                    && nearInteger(defaultValue.toDouble());
            }
            if (defaultValid
                && (type == QStringLiteral("number")
                    || type == QStringLiteral("integer"))) {
                const double number = defaultValue.toDouble();
                if (parameter.contains(QStringLiteral("minimum"))
                    && number
                        < parameter.value(QStringLiteral("minimum")).toDouble()) {
                    defaultValid = false;
                }
                if (defaultValid
                    && parameter.contains(QStringLiteral("maximum"))
                    && number
                        > parameter.value(QStringLiteral("maximum")).toDouble()) {
                    defaultValid = false;
                }
                if (defaultValid && parameter.contains(QStringLiteral("step"))) {
                    const double step =
                        parameter.value(QStringLiteral("step")).toDouble();
                    const double base =
                        parameter.value(QStringLiteral("minimum"), 0.0)
                            .toDouble();
                    if (step > 0.0 && !nearInteger((number - base) / step))
                        defaultValid = false;
                }
            }
            if (defaultValid && type == QStringLiteral("string")) {
                QVariantMap error;
                defaultValid =
                    stringMatches(parameter, defaultValue.toString(), &error);
            }
            if (defaultValid && type == QStringLiteral("enum")) {
                defaultValid = false;
                const QVariantList options =
                    parameter.value(QStringLiteral("options")).toList();
                for (const QVariant &option : options) {
                    if (optionValueEquals(
                            option.toMap().value(QStringLiteral("value")),
                            defaultValue)) {
                        defaultValid = true;
                        break;
                    }
                }
            }
            if (defaultValid) {
                parameter.insert(QStringLiteral("default"), defaultValue);
            } else if (type != QStringLiteral("unsupported")) {
                issues.append(QStringLiteral("invalid-default:%1").arg(key));
            }
        }

        if (!parameter.contains(QStringLiteral("default"))) {
            if (type == QStringLiteral("boolean"))
                parameter.insert(QStringLiteral("default"), false);
            else if (type == QStringLiteral("string"))
                parameter.insert(QStringLiteral("default"), QString());
        }

        parameter.insert(QStringLiteral("readOnly"), readOnly);
        if (!readOnlyReason.isEmpty())
            parameter.insert(QStringLiteral("readOnlyReason"), readOnlyReason);
        parameters.append(parameter);
    }

    schema.insert(QStringLiteral("parameters"), parameters);
    schema.insert(QStringLiteral("migrations"),
                  normalizedMigrations(raw.value(QStringLiteral("migrations")),
                                       parameters, &issues));
    schema.insert(QStringLiteral("issues"), issues);
    schema.insert(QStringLiteral("schemaFingerprint"), fingerprint(schema));
    return schema;
}

QVariantMap inferFromValues(const QVariantMap &values)
{
    QVariantList parameters;
    QStringList keys = values.keys();
    keys.sort();
    for (const QString &key : keys) {
        if (key.trimmed().isEmpty() || key.size() > kMaxKeyLength
            || parameters.size() >= kMaxParameters) {
            continue;
        }
        const QVariant value = values.value(key);
        QString type = QStringLiteral("unsupported");
        if (value.typeId() == QMetaType::Bool)
            type = QStringLiteral("boolean");
        else if (isIntegerType(value.typeId()))
            type = QStringLiteral("integer");
        else if (isFloatingType(value.typeId()))
            type = QStringLiteral("number");
        else if (value.typeId() == QMetaType::QString)
            type = QStringLiteral("string");

        QVariantMap parameter{
            {QStringLiteral("key"), key},
            {QStringLiteral("type"), type},
            {QStringLiteral("label"), key},
            {QStringLiteral("labelKey"), QString()},
            {QStringLiteral("description"), QString()},
            {QStringLiteral("unit"), QString()},
            {QStringLiteral("group"), QStringLiteral("inferred")},
            {QStringLiteral("order"), parameters.size()},
            {QStringLiteral("required"), false},
            {QStringLiteral("advanced"), false},
            {QStringLiteral("nullable"), false},
            {QStringLiteral("readOnly"), type == QStringLiteral("unsupported")},
            {QStringLiteral("default"), value}
        };
        if (type == QStringLiteral("number")
            || type == QStringLiteral("integer")) {
            parameter.insert(QStringLiteral("decimals"),
                             type == QStringLiteral("integer") ? 0 : 3);
        }
        if (type == QStringLiteral("unsupported"))
            parameter.insert(QStringLiteral("readOnlyReason"),
                             QStringLiteral("unsupportedType"));
        parameters.append(parameter);
    }

    QVariantMap schema{
        {QStringLiteral("schemaVersion"), CurrentVersion},
        {QStringLiteral("supported"), true},
        {QStringLiteral("id"), QStringLiteral("camera.inferred")},
        {QStringLiteral("revision"), 1},
        {QStringLiteral("title"), QString()},
        {QStringLiteral("inferred"), true},
        {QStringLiteral("groups"), QVariantList{
             QVariantMap{
                 {QStringLiteral("id"), QStringLiteral("inferred")},
                 {QStringLiteral("label"),
                  QStringLiteral("扩展参数")},
                 {QStringLiteral("labelKey"), QString()},
                 {QStringLiteral("order"), 1000},
                 {QStringLiteral("collapsedByDefault"), false}
             }
         }},
        {QStringLiteral("parameters"), parameters},
        {QStringLiteral("migrations"), QVariantList{}},
        {QStringLiteral("issues"), QStringList{}}
    };
    schema.insert(QStringLiteral("schemaFingerprint"), fingerprint(schema));
    return schema;
}

bool optionValueEquals(const QVariant &left, const QVariant &right)
{
    if (isNumericValue(left) && isNumericValue(right))
        return left.toDouble() == right.toDouble();
    if (left.typeId() != right.typeId())
        return false;
    return canonicalJson(left) == canonicalJson(right);
}

QVariantMap mergePatch(const QVariantMap &base, const QVariantMap &patch)
{
    QVariantMap merged = base;
    for (auto it = patch.constBegin(); it != patch.constEnd(); ++it)
        merged.insert(it.key(), it.value());
    return merged;
}

QVariantMap mergeResult(const QVariantMap &base,
                        const QVariantMap &patch,
                        const QVariantMap &reported)
{
    QVariantMap merged = mergePatch(base, patch);
    // A subset response updates only the keys it explicitly reports. Missing
    // keys, including opaque vendor extensions, stay untouched.
    for (auto it = reported.constBegin(); it != reported.constEnd(); ++it)
        merged.insert(it.key(), it.value());
    return merged;
}

QVariantMap filterKnown(const QVariantMap &schema, const QVariantMap &values)
{
    QVariantMap result;
    const QVariantList parameters = normalizedParameters(schema);
    for (const QVariant &item : parameters) {
        const QString key = item.toMap().value(QStringLiteral("key")).toString();
        if (values.contains(key))
            result.insert(key, values.value(key));
    }
    return result;
}

QVariantMap filterCompatible(const QVariantMap &schema,
                             const QVariantMap &values)
{
    QVariantMap result;
    const QVariantList parameters = normalizedParameters(schema);
    for (const QVariant &item : parameters) {
        const QVariantMap parameter = item.toMap();
        const QString key = parameter.value(QStringLiteral("key")).toString();
        if (!values.contains(key))
            continue;
        const QVariant value = values.value(key);
        if (isValueCompatibleWithParameter(parameter, value))
            result.insert(key, value);
    }
    return result;
}

QVariantMap migrationPlan(const QVariantMap &schema,
                          const QVariantMap &sourceIdentity,
                          const QVariantMap &sourceParameters)
{
    QVariantMap plan{
        {QStringLiteral("ok"), true},
        {QStringLiteral("matched"), false},
        {QStringLiteral("migrationIds"), QStringList{}},
        {QStringLiteral("parameters"), QVariantMap{}},
        {QStringLiteral("applied"), QVariantList{}},
        {QStringLiteral("skipped"), QVariantList{}}
    };
    if (schema.isEmpty())
        return plan;

    QVariantMap targetSchema = schema;
    if (!targetSchema.contains(QStringLiteral("schemaFingerprint"))
        || !targetSchema.contains(QStringLiteral("supported"))) {
        targetSchema = normalize(schema);
    }
    if (targetSchema.isEmpty())
        return plan;

    plan.insert(QStringLiteral("ok"),
                targetSchema.value(QStringLiteral("supported"), true).toBool());

    QVariantMap working = sourceParameters;
    QVariantList applied;
    QVariantList skipped;
    QStringList migrationIds;
    QSet<QString> mutatedKeys;
    bool matched = false;

    const QVariantList migrations =
        targetSchema.value(QStringLiteral("migrations")).toList();
    for (const QVariant &migrationValue : migrations) {
        const QVariantMap migration = migrationValue.toMap();
        const QVariantMap source = migration.value(QStringLiteral("source")).toMap();
        if (source.isEmpty())
            continue;
        bool sourceMatches = true;
        for (auto it = source.cbegin(); it != source.cend(); ++it) {
            if (!sourceIdentity.contains(it.key())) {
                sourceMatches = false;
                break;
            }
            if (it.key() == QStringLiteral("schemaVersion")) {
                if (sourceIdentity.value(it.key()).toInt()
                        != it.value().toInt()) {
                    sourceMatches = false;
                    break;
                }
            } else if (sourceIdentity.value(it.key()).toString()
                       != it.value().toString()) {
                sourceMatches = false;
                break;
            }
        }
        if (!sourceMatches)
            continue;
        matched = true;
        const QString migrationId =
            migration.value(QStringLiteral("id")).toString();
        if (!migrationId.isEmpty())
            migrationIds.append(migrationId);

        const QVariantList rules = migration.value(QStringLiteral("rules")).toList();
        for (const QVariant &ruleValue : rules) {
            const QVariantMap rule = ruleValue.toMap();
            const QString from = rule.value(QStringLiteral("from")).toString();
            const QString to = rule.value(QStringLiteral("to")).toString();
            if (!sourceParameters.contains(from) || !working.contains(from))
                continue;
            const QVariant fromValue = working.value(from);
            const bool targetOccupied =
                mutatedKeys.contains(to)
                || (from != to && working.contains(to));
            if (targetOccupied) {
                skipped.append(QVariantMap{
                    {QStringLiteral("from"), from},
                    {QStringLiteral("to"), to},
                    {QStringLiteral("code"), QStringLiteral("target-present")},
                    {QStringLiteral("message"),
                     QStringLiteral("Target parameter already has a value: %1").arg(to)},
                    {QStringLiteral("value"), fromValue}
                });
                continue;
            }
            const QVariantMap targetParameter = parameterByKey(targetSchema, to);
            if (targetParameter.isEmpty()) {
                skipped.append(QVariantMap{
                    {QStringLiteral("from"), from},
                    {QStringLiteral("to"), to},
                    {QStringLiteral("code"), QStringLiteral("missing-target")},
                    {QStringLiteral("message"),
                     QStringLiteral("Target parameter is not declared: %1").arg(to)},
                    {QStringLiteral("value"), fromValue}
                });
                continue;
            }
            if (targetParameter.value(QStringLiteral("readOnly")).toBool()) {
                skipped.append(QVariantMap{
                    {QStringLiteral("from"), from},
                    {QStringLiteral("to"), to},
                    {QStringLiteral("code"), QStringLiteral("readonly-target")},
                    {QStringLiteral("message"),
                     QStringLiteral("Target parameter is read-only: %1").arg(to)},
                    {QStringLiteral("value"), fromValue}
                });
                continue;
            }

            QVariant targetValue = fromValue;
            bool mapped = false;
            if (rule.contains(QStringLiteral("values"))) {
                bool found = false;
                const QVariantList values =
                    rule.value(QStringLiteral("values")).toList();
                for (const QVariant &entry : values) {
                    const QVariantMap mapping = entry.toMap();
                    if (optionValueEquals(mapping.value(QStringLiteral("from")),
                                          fromValue)) {
                        targetValue = mapping.value(QStringLiteral("to"));
                        found = true;
                        mapped = true;
                        break;
                    }
                }
                if (!found) {
                    skipped.append(QVariantMap{
                        {QStringLiteral("from"), from},
                        {QStringLiteral("to"), to},
                        {QStringLiteral("code"), QStringLiteral("unmapped-value")},
                        {QStringLiteral("message"),
                         QStringLiteral("No value mapping found for: %1").arg(from)},
                        {QStringLiteral("value"), fromValue}
                    });
                    continue;
                }
            } else {
                const bool numericTransform =
                    rule.contains(QStringLiteral("scale"))
                    || rule.contains(QStringLiteral("offset"))
                    || rule.value(QStringLiteral("clamp")).toBool();
                if (numericTransform) {
                    const QString targetType =
                        targetParameter.value(QStringLiteral("type")).toString();
                    if (!isNumericValue(fromValue)
                        || (targetType != QStringLiteral("number")
                            && targetType != QStringLiteral("integer"))) {
                        skipped.append(QVariantMap{
                            {QStringLiteral("from"), from},
                            {QStringLiteral("to"), to},
                            {QStringLiteral("code"), QStringLiteral("invalid-result")},
                            {QStringLiteral("message"),
                             QStringLiteral("Numeric conversion is not valid: %1").arg(from)},
                            {QStringLiteral("value"), fromValue}
                        });
                        continue;
                    }
                    double number = fromValue.toDouble();
                    const double scale =
                        rule.value(QStringLiteral("scale"), 1.0).toDouble();
                    const double offset =
                        rule.value(QStringLiteral("offset"), 0.0).toDouble();
                    number = number * scale + offset;
                    if (!validFinite(number)) {
                        skipped.append(QVariantMap{
                            {QStringLiteral("from"), from},
                            {QStringLiteral("to"), to},
                            {QStringLiteral("code"), QStringLiteral("invalid-result")},
                            {QStringLiteral("message"),
                             QStringLiteral("Numeric conversion is not finite: %1").arg(from)},
                            {QStringLiteral("value"), fromValue}
                        });
                        continue;
                    }
                    if (rule.value(QStringLiteral("clamp")).toBool()) {
                        if (targetParameter.contains(QStringLiteral("minimum"))) {
                            number = (std::max)(
                                number,
                                targetParameter.value(QStringLiteral("minimum"))
                                    .toDouble());
                        }
                        if (targetParameter.contains(QStringLiteral("maximum"))) {
                            number = (std::min)(
                                number,
                                targetParameter.value(QStringLiteral("maximum"))
                                    .toDouble());
                        }
                    }
                    if (targetType == QStringLiteral("integer")) {
                        const long double lower =
                            static_cast<long double>(
                                (std::numeric_limits<qlonglong>::min)());
                        const long double upperExclusive = -lower;
                        const long double rounded =
                            std::round(static_cast<long double>(number));
                        if (!std::isfinite(rounded)
                            || rounded < lower || rounded >= upperExclusive) {
                            skipped.append(QVariantMap{
                                {QStringLiteral("from"), from},
                                {QStringLiteral("to"), to},
                                {QStringLiteral("code"),
                                 QStringLiteral("out-of-range")},
                                {QStringLiteral("message"),
                                 QStringLiteral("Converted integer is out of range: %1")
                                     .arg(from)},
                                {QStringLiteral("value"), fromValue}
                            });
                            continue;
                        }
                        targetValue = QVariant(static_cast<qlonglong>(rounded));
                    } else {
                        targetValue = QVariant(number);
                    }
                }
            }

            if (!isValueCompatibleWithParameter(targetParameter, targetValue)) {
                QString code = QStringLiteral("invalid-result");
                const QString targetType =
                    targetParameter.value(QStringLiteral("type")).toString();
                if ((targetType == QStringLiteral("number")
                     || targetType == QStringLiteral("integer"))
                    && isNumericValue(targetValue)) {
                    const double number = targetValue.toDouble();
                    if ((targetParameter.contains(QStringLiteral("minimum"))
                         && number
                                < targetParameter.value(QStringLiteral("minimum"))
                                      .toDouble())
                        || (targetParameter.contains(QStringLiteral("maximum"))
                            && number
                                   > targetParameter.value(QStringLiteral("maximum"))
                                         .toDouble())) {
                        code = QStringLiteral("out-of-range");
                    }
                }
                skipped.append(QVariantMap{
                    {QStringLiteral("from"), from},
                    {QStringLiteral("to"), to},
                    {QStringLiteral("code"), code},
                    {QStringLiteral("message"),
                     QStringLiteral("Converted value is not compatible with %1").arg(to)},
                    {QStringLiteral("value"), fromValue}
                });
                continue;
            }

            working.insert(to, targetValue);
            if (from != to && parameterByKey(targetSchema, from).isEmpty())
                working.remove(from);
            mutatedKeys.insert(to);
            QVariantMap change{
                {QStringLiteral("from"), from},
                {QStringLiteral("to"), to},
                {QStringLiteral("fromValue"), fromValue},
                {QStringLiteral("toValue"), targetValue},
                {QStringLiteral("renamed"), from != to},
                {QStringLiteral("mapped"), mapped}
            };
            if (rule.contains(QStringLiteral("scale")))
                change.insert(QStringLiteral("scale"),
                              rule.value(QStringLiteral("scale")));
            if (rule.contains(QStringLiteral("offset")))
                change.insert(QStringLiteral("offset"),
                              rule.value(QStringLiteral("offset")));
            if (rule.contains(QStringLiteral("clamp")))
                change.insert(QStringLiteral("clamp"),
                              rule.value(QStringLiteral("clamp")));
            applied.append(change);
        }
    }

    QVariantMap parameters;
    const QVariantMap compatible = filterCompatible(targetSchema, working);
    const QStringList keys = working.keys();
    for (const QString &key : keys) {
        if (parameterByKey(targetSchema, key).isEmpty()) {
            parameters.insert(key, working.value(key));
        } else if (compatible.contains(key)) {
            parameters.insert(key, compatible.value(key));
        }
    }

    plan.insert(QStringLiteral("matched"), matched);
    plan.insert(QStringLiteral("migrationIds"), migrationIds);
    plan.insert(QStringLiteral("parameters"), parameters);
    plan.insert(QStringLiteral("applied"), applied);
    plan.insert(QStringLiteral("skipped"), skipped);
    return plan;
}

QVariantMap validate(const QVariantMap &schema,
                     const QVariantMap &values,
                     const QVariantMap &previous)
{
    QVariantMap errors;
    const QVariantList parameters = normalizedParameters(schema);
    for (const QVariant &item : parameters) {
        const QVariantMap parameter = item.toMap();
        const QString key = parameter.value(QStringLiteral("key")).toString();
        const QString type = parameter.value(QStringLiteral("type")).toString();
        if (type == QStringLiteral("unsupported")) {
            const bool unchangedCurrent = previous.contains(key)
                && values.contains(key)
                && optionValueEquals(previous.value(key), values.value(key));
            if (parameter.value(QStringLiteral("readOnly"), false).toBool()
                && values.contains(key) && !unchangedCurrent) {
                errors.insert(key, fieldError(
                    QStringLiteral("readOnly"),
                    QStringLiteral("This parameter is read-only")));
            }
            continue;
        }

        const bool present = values.contains(key);
        if (!present) {
            if (parameter.value(QStringLiteral("required"), false).toBool()) {
                errors.insert(key, fieldError(
                    QStringLiteral("required"),
                    QStringLiteral("This parameter is required")));
            }
            continue;
        }

        const QVariant value = values.value(key);
        if (parameter.value(QStringLiteral("readOnly"), false).toBool()) {
            const bool unchangedCurrent = previous.contains(key)
                && optionValueEquals(previous.value(key), value);
            if (!unchangedCurrent) {
                errors.insert(key, fieldError(
                    QStringLiteral("readOnly"),
                    QStringLiteral("This parameter is read-only")));
            }
            continue;
        }

        if ((!value.isValid() || value.isNull())) {
            if (!parameter.value(QStringLiteral("nullable"), false).toBool()) {
                errors.insert(key, fieldError(
                    QStringLiteral("nullable"),
                    QStringLiteral("This parameter cannot be cleared")));
            }
            continue;
        }

        if (type == QStringLiteral("number")
            || type == QStringLiteral("integer")) {
            if (!isNumericValue(value)) {
                errors.insert(key, fieldError(
                    QStringLiteral("type"),
                    QStringLiteral("Enter a valid number")));
                continue;
            }
            const double number = value.toDouble();
            if (!validFinite(number)) {
                errors.insert(key, fieldError(
                    QStringLiteral("finite"),
                    QStringLiteral("Enter a finite number")));
                continue;
            }
            if (type == QStringLiteral("integer") && !nearInteger(number)) {
                errors.insert(key, fieldError(
                    QStringLiteral("integer"),
                    QStringLiteral("Enter a whole number")));
                continue;
            }
            if (parameter.contains(QStringLiteral("minimum"))
                && number < parameter.value(QStringLiteral("minimum")).toDouble()) {
                errors.insert(key, fieldError(
                    QStringLiteral("minimum"),
                    QStringLiteral("Value is below the minimum"),
                    {{QStringLiteral("minimum"),
                      parameter.value(QStringLiteral("minimum"))},
                     {QStringLiteral("unit"),
                      parameter.value(QStringLiteral("unit"))}}));
                continue;
            }
            if (parameter.contains(QStringLiteral("maximum"))
                && number > parameter.value(QStringLiteral("maximum")).toDouble()) {
                errors.insert(key, fieldError(
                    QStringLiteral("maximum"),
                    QStringLiteral("Value exceeds the maximum"),
                    {{QStringLiteral("maximum"),
                      parameter.value(QStringLiteral("maximum"))},
                     {QStringLiteral("unit"),
                      parameter.value(QStringLiteral("unit"))}}));
                continue;
            }
            if (parameter.contains(QStringLiteral("step"))) {
                const double step =
                    parameter.value(QStringLiteral("step")).toDouble();
                const double base =
                    parameter.value(QStringLiteral("minimum"), 0.0).toDouble();
                if (step > 0.0 && !nearInteger((number - base) / step)) {
                    errors.insert(key, fieldError(
                        QStringLiteral("step"),
                        QStringLiteral("Value does not match the configured step"),
                        {{QStringLiteral("step"), step},
                         {QStringLiteral("unit"),
                          parameter.value(QStringLiteral("unit"))}}));
                }
            }
            continue;
        }

        if (type == QStringLiteral("boolean")) {
            if (value.typeId() != QMetaType::Bool) {
                errors.insert(key, fieldError(
                    QStringLiteral("type"),
                    QStringLiteral("Enter true or false")));
            }
            continue;
        }

        if (type == QStringLiteral("string")) {
            if (value.typeId() != QMetaType::QString) {
                errors.insert(key, fieldError(
                    QStringLiteral("type"),
                    QStringLiteral("Enter text")));
                continue;
            }
            QVariantMap error;
            if (!stringMatches(parameter, value.toString(), &error))
                errors.insert(key, error);
            continue;
        }

        if (type == QStringLiteral("enum")) {
            bool matched = false;
            const QVariantList options =
                parameter.value(QStringLiteral("options")).toList();
            for (const QVariant &option : options) {
                if (optionValueEquals(
                        option.toMap().value(QStringLiteral("value")), value)) {
                    matched = true;
                    break;
                }
            }
            if (!matched) {
                // Preserve an opaque vendor value that is already part of the
                // current configuration; only reject a new unknown option.
                const bool unchangedCurrent = previous.contains(key)
                    && optionValueEquals(previous.value(key), value);
                if (!unchangedCurrent) {
                    errors.insert(key, fieldError(
                        QStringLiteral("option"),
                        QStringLiteral("Choose a supported option")));
                }
            }
        }
    }
    return errors;
}

QString fingerprint(const QVariantMap &schema)
{
    QVariantMap canonical = schema;
    canonical.remove(QStringLiteral("schemaFingerprint"));
    canonical.remove(QStringLiteral("issues"));
    canonical.remove(QStringLiteral("migrations"));

    QVariantList canonicalParameters;
    QVariantList parameters = canonical.value(QStringLiteral("parameters")).toList();
    std::sort(parameters.begin(), parameters.end(),
              [](const QVariant &left, const QVariant &right) {
        const QString leftKey =
            left.toMap().value(QStringLiteral("key")).toString();
        const QString rightKey =
            right.toMap().value(QStringLiteral("key")).toString();
        return leftKey < rightKey;
    });
    for (const QVariant &item : parameters) {
        QVariantMap parameter = item.toMap();
        QVariantList options = parameter.value(QStringLiteral("options")).toList();
        std::sort(options.begin(), options.end(),
                  [](const QVariant &left, const QVariant &right) {
            return optionSortKey(left.toMap()) < optionSortKey(right.toMap());
        });
        if (parameter.contains(QStringLiteral("options")))
            parameter.insert(QStringLiteral("options"), options);
        canonicalParameters.append(parameter);
    }
    canonical.insert(QStringLiteral("parameters"), canonicalParameters);

    QVariantList groups = canonical.value(QStringLiteral("groups")).toList();
    std::sort(groups.begin(), groups.end(),
              [](const QVariant &left, const QVariant &right) {
        return left.toMap().value(QStringLiteral("id")).toString()
            < right.toMap().value(QStringLiteral("id")).toString();
    });
    canonical.insert(QStringLiteral("groups"), groups);

    return QString::fromLatin1(
        QCryptographicHash::hash(canonicalJson(canonical).toUtf8(),
                                 QCryptographicHash::Sha256)
            .toHex());
}

} // namespace CameraParameterSchema
