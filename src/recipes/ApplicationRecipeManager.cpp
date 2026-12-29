#include "ApplicationRecipeManager.h"

#include "SiteBindingProfileStore.h"

#include "auth/AuthManager.h"
#include "connections/ConnectionTypeSchema.h"
#include "diagnostics/RuntimeRequirements.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QJsonValue>
#include <QMap>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QTemporaryFile>
#include <QUuid>

namespace {
constexpr int kRecipeSchemaVersion = 1;
constexpr int kDeploymentPackageSchemaVersion = 2;
const QString kRecipeType = QStringLiteral("MachineVisionApplicationRecipe");

class ConnectionDescriptorLookup
{
public:
    explicit ConnectionDescriptorLookup(QObject *manager)
        : m_manager(manager)
    {
    }

    QVariantMap descriptor(const QString &type) const
    {
        QVariantMap info;
        if (m_manager
                && QMetaObject::invokeMethod(
                    m_manager, "connectionTypeInfo", Qt::DirectConnection,
                    Q_RETURN_ARG(QVariantMap, info),
                    Q_ARG(QString, type))
                && !info.isEmpty()) {
            return info;
        }
        return ConnectionTypeSchema::descriptor(type, true);
    }

    QVariantMap field(const QString &type, const QString &key) const
    {
        const QString normalizedKey = key.trimmed();
        if (normalizedKey.isEmpty())
            return {};
        const QVariantList fields =
                descriptor(type).value(QStringLiteral("fields")).toList();
        for (const QVariant &entry : fields) {
            const QVariantMap candidate = entry.toMap();
            if (candidate.value(QStringLiteral("key")).toString()
                    == normalizedKey) {
                return candidate;
            }
        }
        return {};
    }

private:
    QPointer<QObject> m_manager;
};

QString defaultStorageDirectory()
{
    const QString overridePath = qEnvironmentVariable("MACHINEVISION_APP_RECIPE_DIR");
    if (!overridePath.trimmed().isEmpty())
        return QDir(overridePath).absolutePath();

    const QString baseOverride = qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
    const QString base = QDir::cleanPath(baseOverride.isEmpty()
        ? QCoreApplication::applicationDirPath() + QStringLiteral("/../../..")
        : baseOverride);
    return base + QStringLiteral("/Recipes/Applications");
}

QString normalizedId(const QString &id)
{
    QString value = id.trimmed();
    value.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9_-]")),
                  QStringLiteral("_"));
    return value;
}

QJsonObject readObject(const QString &path)
{
    QFile input(path);
    if (!input.open(QIODevice::ReadOnly | QIODevice::Text))
        return {};
    const QJsonDocument document = QJsonDocument::fromJson(input.readAll());
    return document.isObject() ? document.object() : QJsonObject{};
}

QString sha256Hex(const QByteArray &data)
{
    return QString::fromLatin1(
        QCryptographicHash::hash(data, QCryptographicHash::Sha256).toHex());
}

QJsonObject contentObject(const QJsonObject &recipe)
{
    return {
        {QStringLiteral("name"), recipe.value(QStringLiteral("name"))},
        {QStringLiteral("productCode"), recipe.value(QStringLiteral("productCode"))},
        {QStringLiteral("description"), recipe.value(QStringLiteral("description"))},
        {QStringLiteral("configuration"), recipe.value(QStringLiteral("configuration"))}
    };
}

QString contentFingerprint(const QJsonObject &recipe)
{
    return sha256Hex(QJsonDocument(contentObject(recipe)).toJson(QJsonDocument::Compact));
}

bool writeJsonObject(const QString &path, const QJsonObject &object, QString *error)
{
    if (!QDir().mkpath(QFileInfo(path).absolutePath())) {
        if (error)
            *error = QStringLiteral("无法创建目录：%1").arg(QFileInfo(path).absolutePath());
        return false;
    }
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Text)) {
        if (error)
            *error = file.errorString();
        return false;
    }
    const QByteArray data = QJsonDocument(object).toJson(QJsonDocument::Indented);
    if (file.write(data) != data.size() || !file.commit()) {
        if (error)
            *error = file.errorString();
        return false;
    }
    return true;
}

int latestReleaseVersion(const QString &directory)
{
    int latest = 0;
    const QFileInfoList files = QDir(directory).entryInfoList(
        {QStringLiteral("v*.json")}, QDir::Files, QDir::Name);
    for (const QFileInfo &file : files) {
        bool ok = false;
        const int version = file.completeBaseName().mid(1).toInt(&ok);
        if (ok && version > latest)
            latest = version;
    }
    return latest;
}

QString versionedReleaseName(int version)
{
    return QStringLiteral("v%1.json").arg(version, 6, 10, QLatin1Char('0'));
}

QString uniqueRecipeName(const QVariantList &recipes, const QString &sourceName,
                         const QString &suffix)
{
    QStringList existing;
    for (const QVariant &entry : recipes)
        existing << entry.toMap().value(QStringLiteral("name")).toString();
    QString name = sourceName.trimmed();
    if (name.isEmpty())
        name = QStringLiteral("导入配方");
    if (!existing.contains(name))
        return name;
    const QString base = name + suffix;
    QString candidate = base;
    int index = 2;
    while (existing.contains(candidate)) {
        candidate = base + QStringLiteral(" %1").arg(index);
        ++index;
    }
    return candidate;
}

QString runtimeBaseDirectory()
{
    const QString overridePath = qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
    if (!overridePath.isEmpty())
        return QDir(overridePath).absolutePath();
    return QDir::cleanPath(QCoreApplication::applicationDirPath()
                           + QStringLiteral("/../../.."));
}

bool normalizeProductionRecordConfiguration(
        const QVariantMap &configuration, QVariantMap *normalizedConfiguration,
        QVariantMap *productionRecord, bool *defaulted, QString *error)
{
    if (defaulted)
        *defaulted = false;
    if (error)
        error->clear();
    if (!normalizedConfiguration)
        return false;
    *normalizedConfiguration = configuration;

    const QVariant raw = configuration.value(QStringLiteral("productionRecord"));
    QVariantMap record;
    if (!configuration.contains(QStringLiteral("productionRecord"))
            || raw.isNull()
            || (raw.metaType().id() == QMetaType::QVariantMap
                && raw.toMap().isEmpty())) {
        record = {
            {QStringLiteral("templateId"), QStringLiteral("default.workstation")},
            {QStringLiteral("templateVersion"), 1}
        };
        if (defaulted)
            *defaulted = true;
    } else {
        if (raw.metaType().id() != QMetaType::QVariantMap) {
            if (error)
                *error = QStringLiteral("productionRecord 必须是包含 templateId 和 templateVersion 的对象");
            return false;
        }
        const QVariantMap source = raw.toMap();
        if (!source.contains(QStringLiteral("templateId"))
                || !source.contains(QStringLiteral("templateVersion"))) {
            if (error) {
                *error = QStringLiteral(
                    "productionRecord 必须同时提供 templateId 与 templateVersion");
            }
            return false;
        }
        const QString templateId =
                source.value(QStringLiteral("templateId")).toString().trimmed();
        if (templateId.isEmpty()) {
            if (error)
                *error = QStringLiteral("productionRecord.templateId 不能为空");
            return false;
        }
        const QVariant rawVersion =
                source.value(QStringLiteral("templateVersion"));
        bool versionOk = false;
        const int templateVersion = rawVersion.toInt(&versionOk);
        const bool integral =
                rawVersion.metaType().id() != QMetaType::Double
                || rawVersion.toDouble() == static_cast<double>(templateVersion);
        if (!versionOk || !integral || templateVersion <= 0) {
            if (error) {
                *error = QStringLiteral(
                    "productionRecord.templateVersion 必须是大于 0 的整数");
            }
            return false;
        }
        record = {
            {QStringLiteral("templateId"), templateId},
            {QStringLiteral("templateVersion"), templateVersion}
        };
    }
    normalizedConfiguration->insert(QStringLiteral("productionRecord"), record);
    if (productionRecord)
        *productionRecord = record;
    return true;
}

QVariantMap recipeVariantMapWithDefaultProductionRecord(const QJsonObject &object)
{
    QVariantMap result = object.toVariantMap();
    QVariantMap configuration =
            result.value(QStringLiteral("configuration")).toMap();
    QVariantMap normalizedConfiguration;
    bool defaulted = false;
    if (normalizeProductionRecordConfiguration(
                configuration, &normalizedConfiguration, nullptr, &defaulted,
                nullptr)
            && defaulted) {
        result.insert(QStringLiteral("configuration"),
                      normalizedConfiguration);
    }
    return result;
}

bool fieldNameMayReferenceAsset(const QString &key)
{
    static const QRegularExpression pathKey(
        QStringLiteral("(?:^|_|\\.)(?:path|file|asset)$|(?:Path|File|Asset)$"));
    return pathKey.match(key).hasMatch();
}

bool valueContainsNonEmptyString(const QVariant &value)
{
    if (value.metaType().id() == QMetaType::QString)
        return !value.toString().trimmed().isEmpty();
    if (value.metaType().id() == QMetaType::QVariantMap) {
        const QVariantMap map = value.toMap();
        for (auto it = map.cbegin(); it != map.cend(); ++it) {
            if (valueContainsNonEmptyString(it.value()))
                return true;
        }
        return false;
    }
    if (value.metaType().id() == QMetaType::QVariantList) {
        const QVariantList list = value.toList();
        for (const QVariant &entry : list) {
            if (valueContainsNonEmptyString(entry))
                return true;
        }
    }
    return false;
}

bool connectionHasUnclassifiedString(const QVariantMap &connection)
{
    static const QSet<QString> metadata{
        QStringLiteral("name"), QStringLiteral("type"),
        QStringLiteral("providerId"), QStringLiteral("providerVersion"),
        QStringLiteral("pluginId"), QStringLiteral("pluginVersion"),
        QStringLiteral("autoConnect"), QStringLiteral("createdAt")
    };
    for (auto it = connection.cbegin(); it != connection.cend(); ++it) {
        if (!metadata.contains(it.key())
                && valueContainsNonEmptyString(it.value())) {
            return true;
        }
    }
    return false;
}

bool fieldMayReferenceAssetInContext(const QVariantMap &configuration,
                                      const QString &childPath,
                                      const QString &key,
                                      const ConnectionDescriptorLookup &lookup)
{
    static const QRegularExpression connectionFieldPath(
        QStringLiteral("(?:^|\\.)connections\\[([0-9]+)\\]"
                       "(?:\\.parameters(?:\\.[^\\[\\]]+)*)?"
                       "\\.([^.\\[\\]]+)$"));
    const QRegularExpressionMatch match =
            connectionFieldPath.match(childPath);
    if (!match.hasMatch() || match.captured(2) != key)
        return fieldNameMayReferenceAsset(key);

    bool indexOk = false;
    const int connectionIndex = match.captured(1).toInt(&indexOk);
    const QVariantList connections =
            configuration.value(QStringLiteral("connections")).toList();
    if (!indexOk || connectionIndex < 0 || connectionIndex >= connections.size())
        return fieldNameMayReferenceAsset(key);

    const QString connectionType =
            connections.at(connectionIndex).toMap()
                .value(QStringLiteral("type")).toString().trimmed();
    const QVariantMap field = lookup.field(connectionType, key);
    return field.isEmpty()
            ? fieldNameMayReferenceAsset(key)
            : field.value(QStringLiteral("asset")).toBool();
}

QVariantMap dependencySummary(
        const QVariantMap &configuration,
        const ConnectionDescriptorLookup &lookup)
{
    QStringList cameras;
    QStringList connections;
    QStringList calibrationProfiles;
    QStringList scripts;
    QStringList stateMachines;
    QVariantList cameraRequirements;
    QVariantList connectionRequirements;
    QVariantList calibrationRequirements;
    QVariantList scriptRequirements;
    QVariantList assetReferences;
    QMap<QString, QVariantMap> pluginRequirements;

    auto appendUnique = [](QStringList *values, const QString &value) {
        const QString trimmed = value.trimmed();
        if (!trimmed.isEmpty() && !values->contains(trimmed))
            values->append(trimmed);
    };
    auto addPlugin = [&pluginRequirements, &appendUnique](
            const QString &idValue, const QString &versionValue,
            const QString &kind, const QString &requiredBy) {
        const QString id = idValue.trimmed();
        if (id.isEmpty())
            return;
        QVariantMap requirement = pluginRequirements.value(id);
        if (requirement.isEmpty()) {
            requirement.insert(QStringLiteral("id"), id);
            requirement.insert(QStringLiteral("version"), QString());
            requirement.insert(QStringLiteral("kind"), QString());
            requirement.insert(QStringLiteral("requiredBy"), QStringList{});
        }
        QStringList kinds = requirement.value(QStringLiteral("kind")).toString()
                .split(QLatin1Char(','), Qt::SkipEmptyParts);
        appendUnique(&kinds, kind);
        requirement.insert(QStringLiteral("kind"), kinds.join(QLatin1Char(',')));
        QStringList required = requirement.value(QStringLiteral("requiredBy")).toStringList();
        appendUnique(&required, requiredBy);
        requirement.insert(QStringLiteral("requiredBy"), required);

        const QString version = versionValue.trimmed();
        if (!version.isEmpty()) {
            const QString recorded = requirement.value(QStringLiteral("version")).toString();
            if (recorded.isEmpty()) {
                requirement.insert(QStringLiteral("version"), version);
            } else if (recorded != version) {
                QStringList versions =
                        requirement.value(QStringLiteral("conflictingVersions"))
                            .toStringList();
                appendUnique(&versions, recorded);
                appendUnique(&versions, version);
                versions.sort(Qt::CaseInsensitive);
                requirement.insert(QStringLiteral("conflictingVersions"), versions);
                requirement.insert(QStringLiteral("versionConflict"), true);
            }
        }
        pluginRequirements.insert(id, requirement);
    };

    auto collectDeclaredAssets = [&assetReferences, &configuration, &lookup](
            const auto &self, const QVariant &value,
            const QString &path) -> void {
        if (value.metaType().id() == QMetaType::QVariantMap) {
            const QVariantMap map = value.toMap();
            for (auto it = map.cbegin(); it != map.cend(); ++it) {
                if (path == QLatin1String("configuration")
                        && it.key() == QLatin1String("deploymentRequirements")) {
                    continue;
                }
                const QString childPath =
                        path.isEmpty() ? it.key() : path + QLatin1Char('.') + it.key();
                if (it.value().metaType().id() == QMetaType::QString
                        && fieldMayReferenceAssetInContext(
                            configuration, childPath, it.key(), lookup)) {
                    const QString declared = it.value().toString().trimmed();
                    if (!declared.isEmpty()) {
                        const QFileInfo direct(declared);
                        const QString resolved = direct.isAbsolute()
                                ? direct.absoluteFilePath()
                                : QDir(runtimeBaseDirectory())
                                      .absoluteFilePath(declared);
                        const QFileInfo info(resolved);
                        assetReferences.append(QVariantMap{
                            {QStringLiteral("fieldPath"), childPath},
                            {QStringLiteral("path"), declared},
                            {QStringLiteral("resolvedPath"), resolved},
                            {QStringLiteral("exists"),
                             info.exists() && info.isFile()},
                            {QStringLiteral("size"),
                             info.exists() ? info.size() : 0}
                        });
                    }
                }
                self(self, it.value(), childPath);
            }
            return;
        }
        if (value.metaType().id() == QMetaType::QVariantList) {
            const QVariantList list = value.toList();
            for (int index = 0; index < list.size(); ++index) {
                self(self, list.at(index),
                     QStringLiteral("%1[%2]").arg(path).arg(index));
            }
        }
    };

    const QVariantList cameraList = configuration.value(QStringLiteral("cameras")).toList();
    for (const QVariant &value : cameraList) {
        const QVariantMap camera = value.toMap();
        const QString name = camera.value(QStringLiteral("name")).toString().trimmed();
        if (!name.isEmpty())
            cameras.append(name);
        const QString provider = camera.value(QStringLiteral("providerId")).toString().trimmed();
        QString providerVersion =
                camera.value(QStringLiteral("providerVersion")).toString().trimmed();
        if (providerVersion.isEmpty()) {
            providerVersion =
                    camera.value(QStringLiteral("pluginVersion")).toString().trimmed();
        }
        addPlugin(provider, providerVersion, QStringLiteral("camera"), name);
        if (!name.isEmpty()) {
            cameraRequirements.append(QVariantMap{
                {QStringLiteral("name"), name},
                {QStringLiteral("providerId"), provider},
                {QStringLiteral("providerVersion"), providerVersion},
                {QStringLiteral("deviceId"),
                 camera.value(QStringLiteral("deviceId")).toString().trimmed()},
                {QStringLiteral("autoConnect"),
                 camera.value(QStringLiteral("autoConnect")).toBool()}
            });
        }
    }
    const QVariantList connectionList =
            configuration.value(QStringLiteral("connections")).toList();
    for (const QVariant &value : connectionList) {
        const QVariantMap connection = value.toMap();
        const QString name = connection.value(QStringLiteral("name")).toString().trimmed();
        const QString type =
                connection.value(QStringLiteral("type")).toString().trimmed();
        if (!name.isEmpty())
            connections.append(name);
        if (!name.isEmpty()) {
            const QVariantMap descriptor = lookup.descriptor(type);
            QString provider =
                    connection.value(QStringLiteral("providerId")).toString().trimmed();
            if (provider.isEmpty()) {
                provider = connection.value(QStringLiteral("pluginId"))
                        .toString().trimmed();
            }
            QString providerVersion =
                    connection.value(QStringLiteral("providerVersion"))
                    .toString().trimmed();
            if (providerVersion.isEmpty()) {
                providerVersion = connection.value(QStringLiteral("pluginVersion"))
                        .toString().trimmed();
            }
            if (provider.isEmpty()) {
                provider = descriptor.value(QStringLiteral("providerId"))
                        .toString().trimmed();
            }
            if (providerVersion.isEmpty()) {
                providerVersion = descriptor.value(QStringLiteral("providerVersion"))
                        .toString().trimmed();
            }
            if (provider.isEmpty() && type.contains(QLatin1Char('/'))) {
                provider = type.section(QLatin1Char('/'), 0, 0);
            }
            if (!provider.isEmpty())
                addPlugin(provider, providerVersion,
                          QStringLiteral("connection"), name);
            QVariantMap requirement{
                {QStringLiteral("name"), name},
                {QStringLiteral("type"), type}
            };
            if (!provider.isEmpty()) {
                requirement.insert(QStringLiteral("providerId"), provider);
                requirement.insert(QStringLiteral("providerVersion"),
                                   providerVersion);
            }
            connectionRequirements.append(requirement);
        }
    }
    const QVariantList algorithmList =
            configuration.value(QStringLiteral("algorithms")).toList();
    for (const QVariant &value : algorithmList) {
        const QVariantMap algorithm = value.toMap();
        QString provider = algorithm.value(QStringLiteral("providerId")).toString().trimmed();
        if (provider.isEmpty())
            provider = algorithm.value(QStringLiteral("pluginId")).toString().trimmed();
        QString providerVersion =
                algorithm.value(QStringLiteral("providerVersion")).toString().trimmed();
        if (providerVersion.isEmpty()) {
            providerVersion =
                    algorithm.value(QStringLiteral("pluginVersion")).toString().trimmed();
        }
        addPlugin(provider, providerVersion, QStringLiteral("algorithm"),
                  algorithm.value(QStringLiteral("name")).toString().trimmed());
    }
    const QVariantMap calibration = configuration.value(QStringLiteral("calibration")).toMap();
    const QVariantList profiles = calibration.value(QStringLiteral("profiles")).toList();
    for (const QVariant &value : profiles) {
        const QVariantMap profile = value.toMap();
        const QString name = profile.value(QStringLiteral("name")).toString().trimmed();
        if (!name.isEmpty()) {
            calibrationProfiles.append(name);
            calibrationRequirements.append(QVariantMap{
                {QStringLiteral("name"), name},
                {QStringLiteral("cameraName"),
                 profile.value(QStringLiteral("cameraName")).toString().trimmed()},
                {QStringLiteral("profileId"),
                 profile.value(QStringLiteral("profileId")).toString().trimmed()},
                {QStringLiteral("version"),
                 profile.value(QStringLiteral("version")).toInt()},
                {QStringLiteral("calibrationVersion"),
                 profile.value(QStringLiteral("calibrationVersion")).toString().trimmed()},
                {QStringLiteral("deviceFingerprint"),
                 profile.value(QStringLiteral("deviceFingerprint")).toString().trimmed()},
                {QStringLiteral("verificationStatus"),
                 profile.value(QStringLiteral("verificationStatus")).toString().trimmed()}
            });
        }
    }
    const QVariantMap scriptConfig = configuration.value(QStringLiteral("scripts")).toMap();
    if (!scriptConfig.value(QStringLiteral("global")).toString().trimmed().isEmpty()) {
        scripts.append(QStringLiteral("global"));
        scriptRequirements.append(QVariantMap{
            {QStringLiteral("slot"), QStringLiteral("global")},
            {QStringLiteral("index"), -1},
            {QStringLiteral("fileName"), QStringLiteral("global.js")},
            {QStringLiteral("inline"), true}
        });
    }
    const QVariantList windows = scriptConfig.value(QStringLiteral("windows")).toList();
    for (int index = 0; index < windows.size(); ++index) {
        const QVariantMap window = windows.at(index).toMap();
        const QString fileName = window.value(QStringLiteral("fileName")).toString().trimmed();
        const QString displayName = fileName.isEmpty()
                ? QStringLiteral("window-%1").arg(index + 1) : fileName;
        scripts.append(displayName);
        const int slot = window.value(QStringLiteral("index")).toInt();
        scriptRequirements.append(QVariantMap{
            {QStringLiteral("slot"), slot >= 0 ? slot : index},
            {QStringLiteral("index"), slot >= 0 ? slot : index},
            {QStringLiteral("fileName"), displayName},
            {QStringLiteral("inline"),
             !window.value(QStringLiteral("source")).toString().trimmed().isEmpty()}
        });
    }
    const QVariantMap stateMachine =
            configuration.value(QStringLiteral("stateMachine")).toMap();
    const QString machineName =
            stateMachine.value(QStringLiteral("name")).toString().trimmed();
    if (!machineName.isEmpty())
        stateMachines.append(machineName);
    collectDeclaredAssets(collectDeclaredAssets, configuration,
                          QStringLiteral("configuration"));

    auto normalized = [](QStringList values) {
        values.removeDuplicates();
        values.sort(Qt::CaseInsensitive);
        return values;
    };
    QStringList plugins = pluginRequirements.keys();
    QVariantList pluginList;
    for (auto it = pluginRequirements.cbegin(); it != pluginRequirements.cend(); ++it)
        pluginList.append(it.value());
    QVariantMap normalizedForRecord;
    QVariantMap productionRecord;
    QString productionRecordError;
    const bool productionRecordValid = normalizeProductionRecordConfiguration(
        configuration, &normalizedForRecord, &productionRecord, nullptr,
        &productionRecordError);
    if (!productionRecordValid) {
        productionRecord = {
            {QStringLiteral("templateId"), QStringLiteral("default.workstation")},
            {QStringLiteral("templateVersion"), 1},
            {QStringLiteral("invalid"), true},
            {QStringLiteral("error"), productionRecordError}
        };
    }
    const QVariant rawDeploymentRequirements =
            configuration.value(QStringLiteral("deploymentRequirements"));
    const QVariantMap deploymentRequirementValidation =
            RuntimeRequirements::validateDefinitions(rawDeploymentRequirements);
    QVariantList deploymentRequirements;
    if (deploymentRequirementValidation.value(QStringLiteral("ok")).toBool()) {
        deploymentRequirements = deploymentRequirementValidation
                .value(QStringLiteral("requirements")).toList();
    } else if (rawDeploymentRequirements.metaType().id()
               == QMetaType::QVariantList) {
        deploymentRequirements = rawDeploymentRequirements.toList();
    }
    return {
        {QStringLiteral("plugins"), normalized(plugins)},
        {QStringLiteral("pluginRequirements"), pluginList},
        {QStringLiteral("cameras"), normalized(cameras)},
        {QStringLiteral("cameraRequirements"), cameraRequirements},
        {QStringLiteral("connections"), normalized(connections)},
        {QStringLiteral("connectionRequirements"), connectionRequirements},
        {QStringLiteral("calibrationProfiles"), normalized(calibrationProfiles)},
        {QStringLiteral("calibrationRequirements"), calibrationRequirements},
        {QStringLiteral("scripts"), normalized(scripts)},
        {QStringLiteral("scriptRequirements"), scriptRequirements},
        {QStringLiteral("assetReferences"), assetReferences},
        {QStringLiteral("productionRecord"), productionRecord},
        {QStringLiteral("deploymentRequirements"), deploymentRequirements},
        {QStringLiteral("stateMachines"), normalized(stateMachines)}
    };
}

QVariantMap preflightRecipeObject(
        const QJsonObject &object, const ConnectionDescriptorLookup &lookup)
{
    QVariantList blockers;
    QVariantList warnings;
    QVariantList checks;
    auto addBlocker = [&blockers, &checks](const QString &code,
                                           const QString &message,
                                           const QString &section) {
        blockers.append(QVariantMap{
            {QStringLiteral("code"), code},
            {QStringLiteral("message"), message},
            {QStringLiteral("section"), section},
            {QStringLiteral("severity"), QStringLiteral("blocker")}
        });
        checks.append(QVariantMap{
            {QStringLiteral("key"), code},
            {QStringLiteral("status"), QStringLiteral("blocked")},
            {QStringLiteral("section"), section},
            {QStringLiteral("detail"), message}
        });
    };
    auto addWarning = [&warnings, &checks](const QString &code,
                                           const QString &message,
                                           const QString &section) {
        warnings.append(QVariantMap{
            {QStringLiteral("code"), code},
            {QStringLiteral("message"), message},
            {QStringLiteral("section"), section},
            {QStringLiteral("severity"), QStringLiteral("warning")}
        });
        checks.append(QVariantMap{
            {QStringLiteral("key"), code},
            {QStringLiteral("status"), QStringLiteral("warning")},
            {QStringLiteral("section"), section},
            {QStringLiteral("detail"), message}
        });
    };
    auto addPassed = [&checks](const QString &key, const QString &detail,
                               const QString &section) {
        checks.append(QVariantMap{
            {QStringLiteral("key"), key},
            {QStringLiteral("status"), QStringLiteral("passed")},
            {QStringLiteral("section"), section},
            {QStringLiteral("detail"), detail}
        });
    };

    if (object.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        addBlocker(QStringLiteral("recipe.invalid"),
                   QStringLiteral("配方文件格式无效"), QStringLiteral("配方"));
    }
    const int schemaVersion = object.value(QStringLiteral("schemaVersion")).toInt();
    if (schemaVersion <= 0 || schemaVersion > kRecipeSchemaVersion) {
        addBlocker(QStringLiteral("recipe.schema"),
                   QStringLiteral("配方版本不受支持：%1").arg(schemaVersion),
                   QStringLiteral("配方"));
    }
    const QVariantMap configuration =
            object.value(QStringLiteral("configuration")).toObject().toVariantMap();
    if (configuration.isEmpty()) {
        addBlocker(QStringLiteral("configuration.empty"),
                   QStringLiteral("配方配置为空"), QStringLiteral("配置"));
    } else {
        addPassed(QStringLiteral("configuration.present"),
                  QStringLiteral("配置包含 %1 个分区").arg(configuration.size()),
                  QStringLiteral("配置"));
        QVariantMap normalizedConfiguration;
        QVariantMap productionRecord;
        bool defaulted = false;
        QString recordError;
        if (!normalizeProductionRecordConfiguration(
                    configuration, &normalizedConfiguration, &productionRecord,
                    &defaulted, &recordError)) {
            addBlocker(QStringLiteral("productionRecord.invalid"), recordError,
                       QStringLiteral("生产记录"));
        } else if (defaulted) {
            addWarning(QStringLiteral("productionRecord.defaulted"),
                       QStringLiteral("旧配方未指定生产记录模板，将使用 default.workstation v1"),
                       QStringLiteral("生产记录"));
        } else {
            addPassed(
                QStringLiteral("productionRecord.present"),
                QStringLiteral("生产记录模板：%1 v%2")
                    .arg(productionRecord.value(QStringLiteral("templateId")).toString())
                    .arg(productionRecord
                             .value(QStringLiteral("templateVersion")).toInt()),
                QStringLiteral("生产记录"));
        }
    }

    const QVariantMap deploymentRequirementValidation =
            RuntimeRequirements::validateDefinitions(
                configuration.value(QStringLiteral("deploymentRequirements")));
    const QVariantList deploymentRequirementBlockers =
            deploymentRequirementValidation.value(QStringLiteral("blockers")).toList();
    for (const QVariant &value : deploymentRequirementBlockers) {
        const QVariantMap issue = value.toMap();
        addBlocker(issue.value(QStringLiteral("code")).toString(),
                   issue.value(QStringLiteral("message")).toString(),
                   QStringLiteral("运行依赖"));
    }
    if (deploymentRequirementValidation.value(QStringLiteral("ok")).toBool()
            && deploymentRequirementValidation.value(QStringLiteral("count")).toInt() > 0) {
        addPassed(
            QStringLiteral("dependencies.runtime.definitions"),
            QStringLiteral("%1 项可扩展运行依赖定义有效")
                .arg(deploymentRequirementValidation.value(QStringLiteral("count")).toInt()),
            QStringLiteral("运行依赖"));
    }

    auto checkUniqueNames = [&addBlocker, &addPassed](const QVariantList &entries,
                                                       const QString &section,
                                                       const QString &label) {
        QSet<QString> names;
        bool valid = true;
        for (int index = 0; index < entries.size(); ++index) {
            const QString name = entries.at(index).toMap()
                    .value(QStringLiteral("name")).toString().trimmed();
            if (name.isEmpty()) {
                addBlocker(section + QStringLiteral(".name.missing"),
                           QStringLiteral("%1第 %2 项缺少名称").arg(label).arg(index + 1),
                           label);
                valid = false;
                continue;
            }
            if (names.contains(name)) {
                addBlocker(section + QStringLiteral(".name.duplicate"),
                           QStringLiteral("%1名称重复：%2").arg(label, name), label);
                valid = false;
            }
            names.insert(name);
        }
        if (valid)
            addPassed(section + QStringLiteral(".names"),
                      QStringLiteral("%1名称完整且唯一").arg(label), label);
    };
    checkUniqueNames(configuration.value(QStringLiteral("cameras")).toList(),
                     QStringLiteral("cameras"), QStringLiteral("相机"));
    checkUniqueNames(configuration.value(QStringLiteral("connections")).toList(),
                     QStringLiteral("connections"), QStringLiteral("连接"));
    checkUniqueNames(configuration.value(QStringLiteral("algorithms")).toList(),
                     QStringLiteral("algorithms"), QStringLiteral("算法"));
    checkUniqueNames(
            configuration.value(QStringLiteral("calibration")).toMap()
                .value(QStringLiteral("profiles")).toList(),
            QStringLiteral("calibrationProfiles"), QStringLiteral("标定"));

    bool camerasValid = true;
    QStringList unversionedPlugins;
    const QVariantList cameraEntries =
            configuration.value(QStringLiteral("cameras")).toList();
    for (int index = 0; index < cameraEntries.size(); ++index) {
        const QVariantMap camera = cameraEntries.at(index).toMap();
        const QString name =
                camera.value(QStringLiteral("name")).toString().trimmed();
        const QString providerId =
                camera.value(QStringLiteral("providerId")).toString().trimmed();
        if (providerId.isEmpty()) {
            addBlocker(QStringLiteral("cameras.provider.missing"),
                       QStringLiteral("相机 %1 缺少插件类型")
                           .arg(name.isEmpty() ? QString::number(index + 1) : name),
                       QStringLiteral("相机"));
            camerasValid = false;
            continue;
        }
        QString version =
                camera.value(QStringLiteral("providerVersion")).toString().trimmed();
        if (version.isEmpty()) {
            version =
                    camera.value(QStringLiteral("pluginVersion")).toString().trimmed();
        }
        if (version.isEmpty())
            unversionedPlugins.append(providerId);
    }
    if (camerasValid && !cameraEntries.isEmpty()) {
        addPassed(QStringLiteral("cameras.providers"),
                  QStringLiteral("相机插件类型完整"), QStringLiteral("相机"));
    }

    bool algorithmsValid = true;
    const QVariantList algorithmEntries =
            configuration.value(QStringLiteral("algorithms")).toList();
    for (int index = 0; index < algorithmEntries.size(); ++index) {
        const QVariantMap algorithm = algorithmEntries.at(index).toMap();
        const QString name =
                algorithm.value(QStringLiteral("name")).toString().trimmed();
        const QString type =
                algorithm.value(QStringLiteral("type")).toString().trimmed();
        if (type.isEmpty()) {
            addBlocker(QStringLiteral("algorithms.type.missing"),
                       QStringLiteral("算法 %1 缺少类型")
                           .arg(name.isEmpty() ? QString::number(index + 1) : name),
                       QStringLiteral("算法"));
            algorithmsValid = false;
            continue;
        }
        QString providerId =
                algorithm.value(QStringLiteral("providerId")).toString().trimmed();
        if (providerId.isEmpty()) {
            providerId =
                    algorithm.value(QStringLiteral("pluginId")).toString().trimmed();
        }
        if (providerId.isEmpty())
            continue;
        QString version =
                algorithm.value(QStringLiteral("providerVersion")).toString().trimmed();
        if (version.isEmpty()) {
            version =
                    algorithm.value(QStringLiteral("pluginVersion")).toString().trimmed();
        }
        if (version.isEmpty())
            unversionedPlugins.append(providerId);
    }
    if (algorithmsValid && !algorithmEntries.isEmpty()) {
        addPassed(QStringLiteral("algorithms.types"),
                  QStringLiteral("算法类型完整"), QStringLiteral("算法"));
    }

    const QVariantMap scripts = configuration.value(QStringLiteral("scripts")).toMap();
    const QVariantList windows = scripts.value(QStringLiteral("windows")).toList();
    bool scriptsValid = true;
    QSet<int> windowIndexes;
    for (int index = 0; index < windows.size(); ++index) {
        const QVariantMap window = windows.at(index).toMap();
        const QString source = window.value(QStringLiteral("source")).toString();
        const int slot = window.contains(QStringLiteral("index"))
                ? window.value(QStringLiteral("index")).toInt() : index;
        if (slot < 0 || windowIndexes.contains(slot)) {
            addBlocker(QStringLiteral("scripts.window.index"),
                       slot < 0
                       ? QStringLiteral("窗口脚本第 %1 项索引无效").arg(index + 1)
                       : QStringLiteral("窗口脚本索引重复：%1").arg(slot),
                       QStringLiteral("脚本"));
            scriptsValid = false;
            continue;
        }
        windowIndexes.insert(slot);
        if (!source.trimmed().isEmpty())
            continue;
        QString fileName =
                window.value(QStringLiteral("fileName")).toString().trimmed();
        fileName.remove(QRegularExpression(QStringLiteral("(?:\\.js)+$"),
                                           QRegularExpression::CaseInsensitiveOption));
        if (fileName.isEmpty())
            fileName = QStringLiteral("algo%1").arg(slot);
        const QString diskPath = runtimeBaseDirectory()
                + QStringLiteral("/Scripts/") + fileName + QStringLiteral(".js");
        if (!QFileInfo::exists(diskPath)) {
            addBlocker(QStringLiteral("scripts.window.missing"),
                       QStringLiteral("窗口 %1 的脚本 %2.js 既无源码也不存在于工位")
                           .arg(slot).arg(fileName),
                       QStringLiteral("脚本"));
            scriptsValid = false;
        }
    }
    if (scriptsValid)
        addPassed(QStringLiteral("scripts.present"),
                  QStringLiteral("窗口脚本可解析或已内嵌"), QStringLiteral("脚本"));

    const QVariantMap dependencies = dependencySummary(configuration, lookup);
    const QVariantList pluginRequirements =
            dependencies.value(QStringLiteral("pluginRequirements")).toList();
    if (!pluginRequirements.isEmpty()) {
        QStringList descriptions;
        for (const QVariant &value : pluginRequirements) {
            const QVariantMap requirement = value.toMap();
            const QString id =
                    requirement.value(QStringLiteral("id")).toString();
            const QString version =
                    requirement.value(QStringLiteral("version")).toString();
            descriptions.append(version.isEmpty()
                                ? id : id + QLatin1Char('@') + version);
            if (requirement.value(QStringLiteral("versionConflict")).toBool()) {
                addBlocker(
                    QStringLiteral("plugins.versionConflict"),
                    QStringLiteral("插件 %1 在配方中存在冲突版本：%2")
                        .arg(id, requirement
                             .value(QStringLiteral("conflictingVersions"))
                             .toStringList().join(QStringLiteral(", "))),
                    QStringLiteral("依赖"));
            }
        }
        addWarning(QStringLiteral("plugins.targetCheck"),
                   QStringLiteral("需在目标工位核对插件及版本：%1")
                       .arg(descriptions.join(QStringLiteral(", "))),
                   QStringLiteral("依赖"));
        unversionedPlugins.removeDuplicates();
        if (!unversionedPlugins.isEmpty()) {
            addWarning(QStringLiteral("plugins.versionUnpinned"),
                       QStringLiteral("配方未记录插件版本，无法核对目标工位版本：%1")
                           .arg(unversionedPlugins.join(QStringLiteral(", "))),
                       QStringLiteral("依赖"));
        }
    }

    const QVariantList assetReferences =
            dependencies.value(QStringLiteral("assetReferences")).toList();
    bool assetsValid = true;
    for (const QVariant &value : assetReferences) {
        const QVariantMap reference = value.toMap();
        if (!reference.value(QStringLiteral("exists")).toBool()) {
            addBlocker(
                QStringLiteral("assets.missing"),
                QStringLiteral("附件 %1 不存在：%2")
                    .arg(reference.value(QStringLiteral("fieldPath")).toString(),
                         reference.value(QStringLiteral("path")).toString()),
                QStringLiteral("附件"));
            assetsValid = false;
        }
    }
    if (assetsValid && !assetReferences.isEmpty()) {
        addPassed(QStringLiteral("assets.present"),
                  QStringLiteral("附件路径均存在：%1 个")
                      .arg(assetReferences.size()),
                  QStringLiteral("附件"));
    }
    const QStringList cameras = dependencies.value(QStringLiteral("cameras")).toStringList();
    if (!cameras.isEmpty()) {
        addPassed(QStringLiteral("cameras.bindings"),
                  QStringLiteral("逻辑相机：%1")
                      .arg(cameras.join(QStringLiteral(", "))),
                  QStringLiteral("相机"));
    }
    const QStringList calibrations =
            dependencies.value(QStringLiteral("calibrationProfiles")).toStringList();
    if (!calibrations.isEmpty()) {
        addPassed(QStringLiteral("calibration.present"),
                  QStringLiteral("包含 %1 个标定配置").arg(calibrations.size()),
                  QStringLiteral("标定"));
        QStringList legacyProfiles;
        for (const QVariant &value :
             dependencies.value(QStringLiteral("calibrationRequirements")).toList()) {
            const QVariantMap profile = value.toMap();
            if (profile.value(QStringLiteral("deviceFingerprint")).toString().isEmpty()
                    || profile.value(QStringLiteral("calibrationVersion"))
                           .toString().isEmpty()) {
                legacyProfiles.append(
                        profile.value(QStringLiteral("name")).toString());
            }
        }
        legacyProfiles.removeDuplicates();
        if (!legacyProfiles.isEmpty()) {
            addWarning(QStringLiteral("calibration.identity.legacy"),
                       QStringLiteral("以下标定缺少设备指纹或版本，需重新保存并核验：%1")
                           .arg(legacyProfiles.join(QStringLiteral(", "))),
                       QStringLiteral("标定"));
        }
    }

    const int activeVersion = object.value(QStringLiteral("publishedVersion")).toInt();
    return {
        {QStringLiteral("ok"), blockers.isEmpty()},
        {QStringLiteral("recipeId"),
         object.value(QStringLiteral("id")).toString()},
        {QStringLiteral("name"),
         object.value(QStringLiteral("name")).toString()},
        {QStringLiteral("basisVersion"), activeVersion},
        {QStringLiteral("workingFingerprint"), contentFingerprint(object)},
        {QStringLiteral("checks"), checks},
        {QStringLiteral("blockers"), blockers},
        {QStringLiteral("warnings"), warnings},
        {QStringLiteral("dependencies"), dependencies}
    };
}

const QStringList &sensitiveRecipeKeys()
{
    static const QStringList keys{
        QStringLiteral("password"), QStringLiteral("passwd"),
        QStringLiteral("token"), QStringLiteral("secret"),
        QStringLiteral("apikey"), QStringLiteral("privatekey"),
        QStringLiteral("accesskey"), QStringLiteral("passphrase"),
        QStringLiteral("certificate"), QStringLiteral("username")
    };
    return keys;
}

const QStringList &connectionSiteKeys()
{
    static const QStringList keys{
        QStringLiteral("host"), QStringLiteral("ip"),
        QStringLiteral("port"), QStringLiteral("address"),
        QStringLiteral("baseurl"), QStringLiteral("url"),
        QStringLiteral("serialport"), QStringLiteral("devicepath"),
        QStringLiteral("endpoint")
    };
    return keys;
}

QString fieldPath(const QString &prefix, const QString &key)
{
    return prefix.isEmpty() ? key : prefix + QLatin1Char('.') + key;
}

int connectionIndexFromFieldPath(const QString &path)
{
    static const QRegularExpression connectionPath(
        QStringLiteral("(?:^|\\.)connections\\[([0-9]+)\\](?:\\.|$)"));
    const QRegularExpressionMatch match = connectionPath.match(path);
    if (!match.hasMatch())
        return -1;
    bool ok = false;
    const int index = match.captured(1).toInt(&ok);
    return ok ? index : -1;
}

QString connectionTypeFromConfiguration(const QVariantMap &configuration,
                                        const QString &path)
{
    const int index = connectionIndexFromFieldPath(path);
    const QVariantList connections =
            configuration.value(QStringLiteral("connections")).toList();
    if (index < 0 || index >= connections.size())
        return {};
    return connections.at(index).toMap()
            .value(QStringLiteral("type")).toString().trimmed();
}

bool connectionFieldIsSecret(const QString &type, const QString &key,
                             const ConnectionDescriptorLookup &lookup)
{
    const QVariantMap field = lookup.field(type, key);
    return field.isEmpty()
            ? sensitiveRecipeKeys().contains(key.trimmed().toLower())
            : field.value(QStringLiteral("secret")).toBool();
}

bool connectionFieldIsSite(const QString &type, const QString &key,
                           const ConnectionDescriptorLookup &lookup)
{
    const QVariantMap field = lookup.field(type, key);
    return field.isEmpty()
            ? connectionSiteKeys().contains(key.trimmed().toLower())
            : field.value(QStringLiteral("site")).toBool();
}

QString connectionNameFromConfiguration(const QVariantMap &configuration,
                                        const QString &path)
{
    const int index = connectionIndexFromFieldPath(path);
    const QVariantList connections =
            configuration.value(QStringLiteral("connections")).toList();
    if (index < 0 || index >= connections.size())
        return {};
    return connections.at(index).toMap()
            .value(QStringLiteral("name")).toString().trimmed();
}

void enrichCredentialRequirements(const QVariantMap &configuration,
                                  QVariantList *requirements)
{
    for (QVariant &entry : *requirements) {
        QVariantMap requirement = entry.toMap();
        const QString path = requirement.value(QStringLiteral("path")).toString();
        const int connectionIndex = connectionIndexFromFieldPath(path);
        if (connectionIndex >= 0)
            requirement.insert(QStringLiteral("connectionIndex"), connectionIndex);
        if (requirement.value(QStringLiteral("connectionName")).toString().isEmpty()) {
            const QString connectionName =
                    connectionNameFromConfiguration(configuration, path);
            if (!connectionName.isEmpty())
                requirement.insert(QStringLiteral("connectionName"), connectionName);
        }
        entry = requirement;
    }
}

QVariant stripSensitiveValues(const QVariant &value, const QString &path,
                              const QVariantMap &configuration,
                              QVariantList *requirements,
                              const ConnectionDescriptorLookup &lookup)
{
    if (value.metaType().id() == QMetaType::QVariantMap) {
        QVariantMap result;
        const QVariantMap map = value.toMap();
        for (auto it = map.cbegin(); it != map.cend(); ++it) {
            const QString fullPath = fieldPath(path, it.key());
            const QString connectionType =
                    connectionTypeFromConfiguration(configuration, fullPath);
            if (connectionFieldIsSecret(connectionType, it.key(), lookup)) {
                requirements->append(QVariantMap{
                    {QStringLiteral("path"), fullPath},
                    {QStringLiteral("field"), it.key()},
                    {QStringLiteral("reason"), QStringLiteral("credentials.localOnly")}
                });
                continue;
            }
            result.insert(it.key(), stripSensitiveValues(it.value(), fullPath,
                                                         configuration, requirements,
                                                         lookup));
        }
        return result;
    }
    if (value.metaType().id() == QMetaType::QVariantList) {
        QVariantList result;
        const QVariantList list = value.toList();
        for (int index = 0; index < list.size(); ++index) {
            result.append(stripSensitiveValues(
                list.at(index), QStringLiteral("%1[%2]").arg(path).arg(index),
                configuration, requirements, lookup));
        }
        return result;
    }
    return value;
}

QVariantMap connectionSiteBindings(
        const QVariantMap &configuration,
        const ConnectionDescriptorLookup &lookup)
{
    QVariantMap bindings;
    const QVariantList connections =
            configuration.value(QStringLiteral("connections")).toList();
    for (const QVariant &entry : connections) {
        const QVariantMap connection = entry.toMap();
        const QString name = connection.value(QStringLiteral("name")).toString().trimmed();
        if (name.isEmpty())
            continue;
        const QString type = connection.value(QStringLiteral("type")).toString().trimmed();
        QVariantMap fields;
        for (auto it = connection.cbegin(); it != connection.cend(); ++it) {
            if (connectionFieldIsSite(type, it.key(), lookup)
                    || connectionFieldIsSecret(type, it.key(), lookup)) {
                fields.insert(it.key(), it.value());
            }
        }
        if (!fields.isEmpty())
            bindings.insert(name, fields);
    }
    return bindings;
}

void persistSiteBindings(const QString &storageDirectory,
                         const QVariantMap &configuration,
                         const ConnectionDescriptorLookup &lookup)
{
    const QVariantMap currentBindings =
            connectionSiteBindings(configuration, lookup);
    if (currentBindings.isEmpty())
        return;
    const QString path = storageDirectory + QStringLiteral("/site-connections.json");
    QVariantMap existing = readObject(path).toVariantMap();
    for (auto it = currentBindings.cbegin(); it != currentBindings.cend(); ++it) {
        QVariantMap fields = existing.value(it.key()).toMap();
        const QVariantMap updates = it.value().toMap();
        for (auto update = updates.cbegin(); update != updates.cend(); ++update)
            fields.insert(update.key(), update.value());
        existing.insert(it.key(), fields);
    }
    QString error;
    writeJsonObject(path, QJsonObject::fromVariantMap(existing), &error);
    if (error.isEmpty())
        QFile::setPermissions(path, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
}

QVariant stripSiteValuesFromConnection(const QVariant &value,
                                       const QString &type,
                                       const ConnectionDescriptorLookup &lookup,
                                       QStringList *fields,
                                       bool enforceFields = true,
                                       bool topLevel = true)
{
    if (value.metaType().id() == QMetaType::QVariantMap) {
        QVariantMap result;
        const QVariantMap map = value.toMap();
        for (auto it = map.cbegin(); it != map.cend(); ++it) {
            bool declaredSiteField = false;
            if (enforceFields) {
                if (topLevel) {
                    declaredSiteField =
                            connectionFieldIsSite(type, it.key(), lookup);
                } else {
                    const QVariantMap field = lookup.field(type, it.key());
                    declaredSiteField = !field.isEmpty()
                            && field.value(QStringLiteral("site")).toBool();
                }
            }
            if (declaredSiteField) {
                if (!fields->contains(it.key()))
                    fields->append(it.key());
                continue;
            }
            const bool childEnforcesFields =
                    enforceFields && topLevel
                    && it.key() == QStringLiteral("parameters");
            result.insert(it.key(),
                          stripSiteValuesFromConnection(
                              it.value(), type, lookup, fields,
                              childEnforcesFields, false));
        }
        return result;
    }
    if (value.metaType().id() == QMetaType::QVariantList) {
        QVariantList result;
        const QVariantList list = value.toList();
        for (const QVariant &entry : list) {
            result.append(stripSiteValuesFromConnection(
                entry, type, lookup, fields, enforceFields, false));
        }
        return result;
    }
    return value;
}

QVariantMap sanitizeConfigurationForDeployment(const QVariantMap &configuration,
                                               QVariantList *siteRequirements,
                                               QVariantList *credentialRequirements,
                                               const ConnectionDescriptorLookup &lookup)
{
    const bool hasDeploymentRequirements =
            configuration.contains(QStringLiteral("deploymentRequirements"));
    const QVariant deploymentRequirements =
            configuration.value(QStringLiteral("deploymentRequirements"));
    QVariantMap sanitizeInput = configuration;
    sanitizeInput.remove(QStringLiteral("deploymentRequirements"));
    QVariant sanitized = stripSensitiveValues(
        sanitizeInput, QStringLiteral("configuration"), sanitizeInput,
        credentialRequirements, lookup);
    QVariantMap config = sanitized.toMap();
    if (hasDeploymentRequirements) {
        // 运行依赖是随包导出的声明式元数据；其未知字段和 metadata 必须原样保留，
        // 不参与连接凭据推断或附件路径改写。UI 明确提示不要在 metadata 中放凭据。
        config.insert(QStringLiteral("deploymentRequirements"),
                      deploymentRequirements);
    }
    QVariantList connections = config.value(QStringLiteral("connections")).toList();
    for (int index = 0; index < connections.size(); ++index) {
        QVariantMap connection = connections.at(index).toMap();
        const QString type = connection.value(QStringLiteral("type")).toString().trimmed();
        QStringList fields;
        QVariantMap sanitizedConnection =
                stripSiteValuesFromConnection(
                    connection, type, lookup, &fields).toMap();
        if (!fields.isEmpty()) {
            fields.sort(Qt::CaseInsensitive);
            siteRequirements->append(QVariantMap{
                {QStringLiteral("section"), QStringLiteral("connections")},
                {QStringLiteral("name"),
                 connection.value(QStringLiteral("name")).toString()},
                {QStringLiteral("type"),
                 connection.value(QStringLiteral("type")).toString()},
                {QStringLiteral("fields"), fields}
            });
        }
        connections[index] = sanitizedConnection;
    }
    if (config.contains(QStringLiteral("connections")))
        config.insert(QStringLiteral("connections"), connections);
    enrichCredentialRequirements(configuration, credentialRequirements);
    return config;
}

QMap<QString, QSet<QString>> requiredDeploymentBindings(
        const QVariantMap &configuration, const QVariantMap &report)
{
    QMap<QString, QSet<QString>> required;
    const QVariantList siteRequirements =
            report.value(QStringLiteral("siteRequirements")).toList();
    for (const QVariant &entry : siteRequirements) {
        const QVariantMap requirement = entry.toMap();
        const QString name =
                requirement.value(QStringLiteral("name")).toString().trimmed();
        if (name.isEmpty())
            continue;
        QSet<QString> &fields = required[name];
        const QVariantList names = requirement.value(QStringLiteral("fields")).toList();
        for (const QVariant &field : names) {
            const QString clean = field.toString().trimmed();
            if (!clean.isEmpty())
                fields.insert(clean);
        }
    }
    const QVariantList credentialRequirements =
            report.value(QStringLiteral("credentialRequirements")).toList();
    for (const QVariant &entry : credentialRequirements) {
        const QVariantMap requirement = entry.toMap();
        QString name =
                requirement.value(QStringLiteral("connectionName")).toString().trimmed();
        if (name.isEmpty()) {
            name = connectionNameFromConfiguration(
                        configuration,
                        requirement.value(QStringLiteral("path")).toString());
        }
        const QString field =
                requirement.value(QStringLiteral("field")).toString().trimmed();
        if (!name.isEmpty() && !field.isEmpty())
            required[name].insert(field);
    }
    return required;
}

QVariantMap mergeSiteBindings(const QVariantMap &configuration,
                              const QString &storageDirectory,
                              const QVariantMap &explicitBindings,
                              const QMap<QString, QSet<QString>> &requiredFields,
                              QStringList *missing)
{
    QVariantMap local = readObject(
        storageDirectory + QStringLiteral("/site-connections.json")).toVariantMap();
    for (auto it = explicitBindings.cbegin(); it != explicitBindings.cend(); ++it) {
        QVariantMap merged = local.value(it.key()).toMap();
        const QVariantMap incoming = it.value().toMap();
        for (auto field = incoming.cbegin(); field != incoming.cend(); ++field)
            merged.insert(field.key(), field.value());
        local.insert(it.key(), merged);
    }
    QVariantMap result = configuration;
    QVariantList connections = result.value(QStringLiteral("connections")).toList();
    for (int index = 0; index < connections.size(); ++index) {
        QVariantMap connection = connections.at(index).toMap();
        const QString name = connection.value(QStringLiteral("name")).toString().trimmed();
        const QVariantMap bindings = local.value(name).toMap();
        const auto required = requiredFields.constFind(name);
        if (required != requiredFields.cend()) {
            bool complete = true;
            const QSet<QString> fields = required.value();
            for (const QString &field : fields) {
                if (!bindings.contains(field)
                        || bindings.value(field).toString().trimmed().isEmpty()) {
                    complete = false;
                    break;
                }
            }
            if (!complete && !missing->contains(name))
                missing->append(name);
        }
        for (auto it = bindings.cbegin(); it != bindings.cend(); ++it)
            connection.insert(it.key(), it.value());
        connections[index] = connection;
    }
    if (result.contains(QStringLiteral("connections")))
        result.insert(QStringLiteral("connections"), connections);
    return result;
}

void collectFileAssets(const QVariantMap &configuration,
                       const QVariant &value, const QString &path,
                       QVariantList *assets, QSet<QString> *seen,
                       const ConnectionDescriptorLookup &lookup)
{
    if (value.metaType().id() == QMetaType::QVariantMap) {
        const QVariantMap map = value.toMap();
        for (auto it = map.cbegin(); it != map.cend(); ++it) {
            if (path == QLatin1String("configuration")
                    && it.key() == QLatin1String("deploymentRequirements")) {
                continue;
            }
            const QString childPath = fieldPath(path, it.key());
            if (it.value().metaType().id() == QMetaType::QString
                    && fieldMayReferenceAssetInContext(
                        configuration, childPath, it.key(), lookup)) {
                const QString originalPath = it.value().toString().trimmed();
                if (!originalPath.isEmpty()) {
                    const QFileInfo direct(originalPath);
                    const QString resolvedPath = direct.isAbsolute()
                            ? direct.absoluteFilePath()
                            : QDir(runtimeBaseDirectory()).absoluteFilePath(originalPath);
                    const QFileInfo info(resolvedPath);
                    if (info.exists() && info.isFile()
                            && !seen->contains(info.absoluteFilePath())) {
                        seen->insert(info.absoluteFilePath());
                        constexpr qint64 maxAssetBytes = 32LL * 1024 * 1024;
                        QVariantMap asset{
                            {QStringLiteral("fieldPath"), childPath},
                            {QStringLiteral("originalPath"), originalPath},
                            {QStringLiteral("resolvedPath"), info.absoluteFilePath()},
                            {QStringLiteral("fileName"), info.fileName()},
                            {QStringLiteral("size"), info.size()}
                        };
                        if (info.size() > maxAssetBytes) {
                            asset.insert(QStringLiteral("omitted"), true);
                            asset.insert(QStringLiteral("error"),
                                         QStringLiteral("附件超过 32 MiB 上限"));
                        } else {
                            QFile file(info.absoluteFilePath());
                            if (file.open(QIODevice::ReadOnly)) {
                                const QByteArray bytes = file.readAll();
                                asset.insert(QStringLiteral("sha256"), sha256Hex(bytes));
                                asset.insert(QStringLiteral("dataBase64"),
                                             QString::fromLatin1(bytes.toBase64()));
                            } else {
                                asset.insert(QStringLiteral("omitted"), true);
                                asset.insert(QStringLiteral("error"),
                                             QStringLiteral("附件无法读取"));
                            }
                        }
                        assets->append(asset);
                    }
                }
            }
            collectFileAssets(configuration, it.value(), childPath, assets, seen,
                              lookup);
        }
        return;
    }
    if (value.metaType().id() == QMetaType::QVariantList) {
        const QVariantList list = value.toList();
        for (int index = 0; index < list.size(); ++index) {
            collectFileAssets(configuration, list.at(index),
                              QStringLiteral("%1[%2]").arg(path).arg(index),
                              assets, seen, lookup);
        }
    }
}

QVariant replaceAssetPaths(const QVariant &value, const QMap<QString, QString> &replacements)
{
    if (value.metaType().id() == QMetaType::QString) {
        const QString string = value.toString();
        return replacements.contains(string) ? replacements.value(string) : value;
    }
    if (value.metaType().id() == QMetaType::QVariantMap) {
        QVariantMap result;
        const QVariantMap map = value.toMap();
        for (auto it = map.cbegin(); it != map.cend(); ++it)
            result.insert(it.key(), replaceAssetPaths(it.value(), replacements));
        return result;
    }
    if (value.metaType().id() == QMetaType::QVariantList) {
        QVariantList result;
        const QVariantList list = value.toList();
        for (const QVariant &entry : list)
            result.append(replaceAssetPaths(entry, replacements));
        return result;
    }
    return value;
}

bool variantIsNullish(const QVariant &value)
{
    return !value.isValid()
            || value.metaType().id() == QMetaType::Nullptr
            || value.metaType().id() == QMetaType::UnknownType;
}

QVariantMap descriptorFieldByKey(const QVariantMap &descriptor, const QString &key)
{
    const QVariantList fields = descriptor.value(QStringLiteral("fields")).toList();
    for (const QVariant &entry : fields) {
        const QVariantMap field = entry.toMap();
        if (field.value(QStringLiteral("key")).toString() == key)
            return field;
    }
    return {};
}

struct SiteBindingFieldPlan
{
    int connectionIndex{-1};
    QString connectionName;
    QString type;
    QString providerId;
    QVariantMap connectionDescriptor;
    QString field;
    QVariantMap fieldDescriptor;
    bool descriptorKnown{false};
    bool fieldKnown{false};
    bool required{false};
    bool secret{false};
    bool site{false};
    QString status;
    QString source;
    QVariant value;
    bool provided{false};
    bool opaque{false};
    QString message;
};

struct SiteBindingConnectionPlan
{
    int index{-1};
    QString connectionName;
    QString type;
    QString providerId;
    QVariantMap connection;
    QVariantMap descriptor;
    bool descriptorKnown{false};
    bool duplicateName{false};
};

struct SiteBindingPlan
{
    bool ok{true};
    QString error;
    QString code;
    QString profileId;
    QString profileRevision;
    QString profileLabel;
    QVariantList rows;
    QVariantList blockers;
    QVariantList warnings;
    QList<SiteBindingFieldPlan> fields;
    QList<SiteBindingConnectionPlan> connections;
    QVariantList applications;
    int matchedCount{0};
    int manualCount{0};
};

void addBindingIssue(QVariantList *issues, const QString &severity,
                     const QString &code, const QString &message,
                     int connectionIndex = -1,
                     const QString &connectionName = QString(),
                     const QString &type = QString(),
                     const QString &field = QString())
{
    QVariantMap issue{
        {QStringLiteral("code"), code},
        {QStringLiteral("message"), message},
        {QStringLiteral("severity"), severity}
    };
    if (connectionIndex >= 0)
        issue.insert(QStringLiteral("connectionIndex"), connectionIndex);
    if (!connectionName.isEmpty())
        issue.insert(QStringLiteral("connectionName"), connectionName);
    if (!type.isEmpty())
        issue.insert(QStringLiteral("type"), type);
    if (!field.isEmpty())
        issue.insert(QStringLiteral("field"), field);
    issues->append(issue);
}

QVariantMap bindingPlanRow(const SiteBindingFieldPlan &row)
{
    QVariant value;
    if (row.secret)
        value = QString();
    else if (row.opaque)
        value = QVariant();
    else
        value = row.value;
    const QString fieldLabel =
            row.fieldDescriptor.value(QStringLiteral("label")).toString().isEmpty()
            ? row.field
            : row.fieldDescriptor.value(QStringLiteral("label")).toString();
    return {
        {QStringLiteral("connectionName"), row.connectionName},
        {QStringLiteral("connectionIndex"), row.connectionIndex},
        {QStringLiteral("type"), row.type},
        {QStringLiteral("providerId"), row.providerId},
        {QStringLiteral("field"), row.field},
        {QStringLiteral("label"), fieldLabel},
        {QStringLiteral("descriptor"), row.fieldDescriptor},
        {QStringLiteral("required"), row.required},
        {QStringLiteral("secret"), row.secret},
        {QStringLiteral("site"), row.site},
        {QStringLiteral("status"), row.status},
        {QStringLiteral("source"), row.source},
        {QStringLiteral("value"), value},
        {QStringLiteral("provided"), row.provided},
        {QStringLiteral("masked"), row.secret},
        {QStringLiteral("opaque"), row.opaque},
        {QStringLiteral("message"), row.message}
    };
}

void collectPackageRequirementFields(
        const QJsonObject &package, const QVariantList &connections,
        QMap<int, QStringList> *siteFields,
        QMap<int, QStringList> *credentialFields)
{
    auto appendUnique = [](QStringList *list, const QString &field) {
        if (!field.isEmpty() && !list->contains(field))
            list->append(field);
    };

    const QJsonArray siteRequirements =
            package.value(QStringLiteral("siteRequirements")).toArray();
    for (const QJsonValue &value : siteRequirements) {
        const QJsonObject requirement = value.toObject();
        const QString name =
                requirement.value(QStringLiteral("name")).toString().trimmed();
        const QString type =
                requirement.value(QStringLiteral("type")).toString().trimmed();
        QStringList fields;
        for (const QJsonValue &fieldValue :
             requirement.value(QStringLiteral("fields")).toArray()) {
            const QString field = fieldValue.toString().trimmed();
            if (!field.isEmpty() && !fields.contains(field))
                fields.append(field);
        }
        if (name.isEmpty() || fields.isEmpty())
            continue;
        for (int index = 0; index < connections.size(); ++index) {
            const QVariantMap connection = connections.at(index).toMap();
            const QString connectionName =
                    connection.value(QStringLiteral("name")).toString().trimmed();
            const QString connectionType =
                    connection.value(QStringLiteral("type")).toString().trimmed();
            if (connectionName != name)
                continue;
            if (!type.isEmpty() && type != connectionType)
                continue;
            for (const QString &field : fields)
                appendUnique(&(*siteFields)[index], field);
        }
    }

    const QJsonArray credentialRequirements =
            package.value(QStringLiteral("credentialRequirements")).toArray();
    for (const QJsonValue &value : credentialRequirements) {
        const QJsonObject requirement = value.toObject();
        const QString field =
                requirement.value(QStringLiteral("field")).toString().trimmed();
        if (field.isEmpty())
            continue;
        int index = requirement.contains(QStringLiteral("connectionIndex"))
                ? requirement.value(QStringLiteral("connectionIndex")).toInt(-1)
                : -1;
        const QString connectionName =
                requirement.value(QStringLiteral("connectionName")).toString().trimmed();
        const QString path = requirement.value(QStringLiteral("path")).toString();
        const int pathIndex = connectionIndexFromFieldPath(path);
        if (index < 0)
            index = pathIndex;
        if (index >= 0 && index < connections.size()) {
            const QString candidateName = connections.at(index).toMap()
                    .value(QStringLiteral("name")).toString().trimmed();
            if (!connectionName.isEmpty() && candidateName != connectionName)
                index = -1;
        }
        if (index < 0 && !connectionName.isEmpty()) {
            int matchCount = 0;
            int matchedIndex = -1;
            for (int candidate = 0; candidate < connections.size(); ++candidate) {
                if (connections.at(candidate).toMap()
                            .value(QStringLiteral("name")).toString().trimmed()
                        == connectionName) {
                    ++matchCount;
                    matchedIndex = candidate;
                }
            }
            if (matchCount == 1)
                index = matchedIndex;
        }
        if (index >= 0 && index < connections.size())
            appendUnique(&(*credentialFields)[index], field);
    }
}

SiteBindingPlan buildSiteBindingPlan(
        const QJsonObject &package, const QString &storageDirectory,
        const ConnectionDescriptorLookup &lookup, const QString &profileId,
        const QVariantMap &manualBindings)
{
    SiteBindingPlan plan;
    const QString normalizedProfileId = profileId.trimmed();
    plan.profileId = normalizedProfileId;

    QVariantMap profileRaw;
    if (!normalizedProfileId.isEmpty()) {
        SiteBindingProfileStore store(storageDirectory);
        const QVariantMap raw = store.rawProfile(normalizedProfileId);
        if (!raw.value(QStringLiteral("ok")).toBool()) {
            plan.ok = false;
            plan.code = raw.value(QStringLiteral("code")).toString();
            plan.error = raw.value(QStringLiteral("error")).toString();
            return plan;
        }
        profileRaw = raw.value(QStringLiteral("profile")).toMap();
        plan.profileRevision = raw.value(QStringLiteral("revision")).toString();
        plan.profileLabel =
                profileRaw.value(QStringLiteral("label")).toString();
    }

    QHash<QString, QVariantMap> profileByIdentity;
    QSet<QString> duplicateProfileIdentities;
    QHash<QString, QList<QVariantMap>> profileByName;
    if (!profileRaw.isEmpty()) {
        const QVariantList rawBindings =
                profileRaw.value(QStringLiteral("bindings")).toList();
        for (const QVariant &entry : rawBindings) {
            const QVariantMap binding = entry.toMap();
            const QString name =
                    binding.value(QStringLiteral("connectionName")).toString().trimmed();
            const QString type =
                    binding.value(QStringLiteral("type")).toString().trimmed();
            if (name.isEmpty() || type.isEmpty())
                continue;
            const QVariantMap descriptor = lookup.descriptor(type);
            const QString provider = SiteBindingProfileStore::resolveProviderId(
                    binding, descriptor);
            const QString identity =
                    name + QChar(0x1f) + type + QChar(0x1f) + provider;
            profileByName[name].append(binding);
            if (profileByIdentity.contains(identity)) {
                duplicateProfileIdentities.insert(identity);
            } else {
                profileByIdentity.insert(identity, binding);
            }
        }
    }

    const QVariantMap configuration =
            package.value(QStringLiteral("recipe")).toObject()
                .value(QStringLiteral("configuration")).toObject().toVariantMap();
    const QVariantList connectionList =
            configuration.value(QStringLiteral("connections")).toList();

    QMap<int, QStringList> packageSiteFields;
    QMap<int, QStringList> packageCredentialFields;
    collectPackageRequirementFields(package, connectionList, &packageSiteFields,
                                    &packageCredentialFields);

    QHash<QString, int> nameCounts;
    for (const QVariant &entry : connectionList) {
        const QString name =
                entry.toMap().value(QStringLiteral("name")).toString().trimmed();
        if (!name.isEmpty())
            ++nameCounts[name];
    }

    for (int index = 0; index < connectionList.size(); ++index) {
        SiteBindingConnectionPlan connectionPlan;
        connectionPlan.index = index;
        connectionPlan.connection = connectionList.at(index).toMap();
        connectionPlan.connectionName = connectionPlan.connection
                .value(QStringLiteral("name")).toString().trimmed();
        connectionPlan.type = connectionPlan.connection
                .value(QStringLiteral("type")).toString().trimmed();
        connectionPlan.descriptor = lookup.descriptor(connectionPlan.type);
        connectionPlan.descriptorKnown = !connectionPlan.descriptor.isEmpty();
        connectionPlan.providerId = SiteBindingProfileStore::resolveProviderId(
                connectionPlan.connection, connectionPlan.descriptor);
        connectionPlan.duplicateName =
                !connectionPlan.connectionName.isEmpty()
                && nameCounts.value(connectionPlan.connectionName) > 1;
        plan.connections.append(connectionPlan);

        const int connectionIndex = index;
        const QString connectionName = connectionPlan.connectionName;
        const QString type = connectionPlan.type;
        const QString providerId = connectionPlan.providerId;

        QVariantMap manualMap;
        bool manualEntryValid = true;
        if (manualBindings.contains(connectionName)) {
            const QVariant manualValue = manualBindings.value(connectionName);
            if (manualValue.typeId() != QMetaType::QVariantMap) {
                manualEntryValid = false;
            } else {
                manualMap = manualValue.toMap();
            }
        }
        if (!manualEntryValid) {
            addBindingIssue(&plan.blockers, QStringLiteral("blocker"),
                            QStringLiteral("bindings.manual.invalid"),
                            QStringLiteral("连接 %1 的手工绑定必须是对象")
                                .arg(connectionName),
                            connectionIndex, connectionName, type);
        }
        auto hasManualValue = [&manualMap](const QString &key, QVariant *value) {
            if (!manualMap.contains(key))
                return false;
            const QVariant candidate = manualMap.value(key);
            if (variantIsNullish(candidate))
                return false;
            if (value)
                *value = candidate;
            return true;
        };

        const QString identity =
                connectionName + QChar(0x1f) + type + QChar(0x1f) + providerId;
        QList<QVariantMap> mismatchedProfileBindings;
        if (!normalizedProfileId.isEmpty()) {
            const QList<QVariantMap> byName =
                    profileByName.value(connectionName);
            for (const QVariantMap &binding : byName) {
                const QString bindingType =
                        binding.value(QStringLiteral("type")).toString().trimmed();
                const QVariantMap bindingDescriptor =
                        lookup.descriptor(bindingType);
                const QString bindingProvider =
                        SiteBindingProfileStore::resolveProviderId(
                            binding, bindingDescriptor);
                if (bindingType != type || bindingProvider != providerId)
                    mismatchedProfileBindings.append(binding);
            }
        }
        bool hasExactProfileBinding = profileByIdentity.contains(identity);
        const bool profileDuplicate =
                duplicateProfileIdentities.contains(identity);
        if (profileDuplicate) {
            hasExactProfileBinding = false;
            addBindingIssue(
                &plan.blockers, QStringLiteral("blocker"),
                QStringLiteral("bindings.conflict.profileDuplicate"),
                QStringLiteral("现场绑定配置档中连接 %1 存在重复绑定（%2）")
                    .arg(connectionName, type),
                connectionIndex, connectionName, type);
            SiteBindingFieldPlan row;
            row.connectionIndex = connectionIndex;
            row.connectionName = connectionName;
            row.type = type;
            row.providerId = providerId;
            row.connectionDescriptor = connectionPlan.descriptor;
            row.descriptorKnown = connectionPlan.descriptorKnown;
            row.status = QStringLiteral("conflict");
            row.source = QStringLiteral("profile");
            row.message = QStringLiteral("配置档存在重复绑定条目，未应用");
            plan.fields.append(row);
        }
        if (!mismatchedProfileBindings.isEmpty()) {
            hasExactProfileBinding = false;
            for (const QVariantMap &binding : mismatchedProfileBindings) {
                const QString bindingType =
                        binding.value(QStringLiteral("type")).toString().trimmed();
                const QString bindingProvider =
                        SiteBindingProfileStore::resolveProviderId(
                            binding, lookup.descriptor(bindingType));
                const QString message =
                        QStringLiteral("配置档中的连接 %1 类型/Provider 不匹配："
                                       "部署包为 %2@%3，配置档为 %4@%5")
                            .arg(connectionName,
                                 type,
                                 providerId.isEmpty() ? QStringLiteral("（内置）")
                                                      : providerId,
                                 bindingType,
                                 bindingProvider.isEmpty()
                                     ? QStringLiteral("（内置）")
                                     : bindingProvider);
                addBindingIssue(&plan.blockers, QStringLiteral("blocker"),
                                QStringLiteral("bindings.conflict.identity"),
                                message, connectionIndex, connectionName, type);
                SiteBindingFieldPlan row;
                row.connectionIndex = connectionIndex;
                row.connectionName = connectionName;
                row.type = type;
                row.providerId = providerId;
                row.connectionDescriptor = connectionPlan.descriptor;
                row.descriptorKnown = connectionPlan.descriptorKnown;
                row.status = QStringLiteral("conflict");
                row.source = QStringLiteral("profile");
                row.message = message;
                plan.fields.append(row);
            }
        }
        const QVariantMap profileBinding =
                hasExactProfileBinding ? profileByIdentity.value(identity)
                                       : QVariantMap{};
        const QVariantMap profileValues =
                profileBinding.value(QStringLiteral("values")).toMap();

        if (connectionPlan.duplicateName) {
            addBindingIssue(
                &plan.blockers, QStringLiteral("blocker"),
                QStringLiteral("bindings.conflict.duplicateConnection"),
                QStringLiteral("部署包内存在重名连接：%1，无法按名称合并绑定")
                    .arg(connectionName),
                connectionIndex, connectionName, type);
            if (connectionPlan.descriptorKnown) {
                for (const QVariant &entryField :
                     connectionPlan.descriptor.value(QStringLiteral("fields")).toList()) {
                    const QVariantMap field = entryField.toMap();
                    const bool site = field.value(QStringLiteral("site")).toBool();
                    const bool secret = field.value(QStringLiteral("secret")).toBool();
                    if (!site && !secret)
                        continue;
                    SiteBindingFieldPlan row;
                    row.connectionIndex = connectionIndex;
                    row.connectionName = connectionName;
                    row.type = type;
                    row.providerId = providerId;
                    row.connectionDescriptor = connectionPlan.descriptor;
                    row.field = field.value(QStringLiteral("key")).toString();
                    row.fieldDescriptor = field;
                    row.descriptorKnown = true;
                    row.fieldKnown = true;
                    row.required = field.value(QStringLiteral("required")).toBool();
                    row.secret = secret;
                    row.site = site;
                    row.status = QStringLiteral("conflict");
                    row.source = QStringLiteral("none");
                    row.message =
                            QStringLiteral("部署包内存在重名连接，无法按名称合并绑定");
                    plan.fields.append(row);
                }
            }
            if (plan.fields.isEmpty()
                    || plan.fields.last().connectionIndex != connectionIndex) {
                SiteBindingFieldPlan row;
                row.connectionIndex = connectionIndex;
                row.connectionName = connectionName;
                row.type = type;
                row.providerId = providerId;
                row.connectionDescriptor = connectionPlan.descriptor;
                row.descriptorKnown = connectionPlan.descriptorKnown;
                row.status = QStringLiteral("conflict");
                row.source = QStringLiteral("none");
                row.message =
                        QStringLiteral("部署包内存在重名连接，无法按名称合并绑定");
                plan.fields.append(row);
            }
            continue;
        }

        if (connectionPlan.descriptorKnown) {
            QSet<QString> candidateKeys;
            for (const QVariant &entryField :
                 connectionPlan.descriptor.value(QStringLiteral("fields")).toList()) {
                const QVariantMap field = entryField.toMap();
                const QString key = field.value(QStringLiteral("key")).toString();
                if (key.isEmpty())
                    continue;
                const bool site = field.value(QStringLiteral("site")).toBool();
                const bool secret = field.value(QStringLiteral("secret")).toBool();
                if (!site && !secret)
                    continue;
                candidateKeys.insert(key);

                SiteBindingFieldPlan row;
                row.connectionIndex = connectionIndex;
                row.connectionName = connectionName;
                row.type = type;
                row.providerId = providerId;
                row.connectionDescriptor = connectionPlan.descriptor;
                row.field = key;
                row.fieldDescriptor = field;
                row.descriptorKnown = true;
                row.fieldKnown = true;
                row.required = field.value(QStringLiteral("required")).toBool();
                row.secret = secret;
                row.site = site;

                QVariant manualValue;
                const bool manualProvided =
                        hasManualValue(key, &manualValue);
                QVariant chosen;
                bool provided = false;
                if (manualProvided) {
                    chosen = manualValue;
                    provided = true;
                    row.source = QStringLiteral("manual");
                } else if (!secret && hasExactProfileBinding
                           && profileValues.contains(key)) {
                    const QVariant profileValue = profileValues.value(key);
                    if (!variantIsNullish(profileValue)) {
                        chosen = profileValue;
                        provided = true;
                        row.source = QStringLiteral("profile");
                    }
                }
                if (!provided) {
                    row.source = QStringLiteral("none");
                    row.provided = false;
                    row.status = QStringLiteral("missing");
                    if (row.required) {
                        row.message =
                                QStringLiteral("%1 的必填绑定字段 %2 缺失")
                                    .arg(connectionName, key);
                        addBindingIssue(
                            &plan.blockers, QStringLiteral("blocker"),
                            QStringLiteral("bindings.required.missing"),
                            row.message, connectionIndex, connectionName, type,
                            key);
                    } else {
                        row.message =
                                QStringLiteral("%1 的可选绑定字段 %2 未配置")
                                    .arg(connectionName, key);
                        addBindingIssue(
                            &plan.warnings, QStringLiteral("warning"),
                            QStringLiteral("bindings.optional.missing"),
                            row.message, connectionIndex, connectionName, type,
                            key);
                    }
                } else {
                    row.provided = true;
                    row.value = chosen;
                    QVariantMap narrow = connectionPlan.descriptor;
                    narrow.insert(QStringLiteral("fields"),
                                  QVariantList{field});
                    QVariantMap params;
                    params.insert(key, chosen);
                    const QVariantMap validation =
                            ConnectionTypeSchema::validate(narrow, params);
                    if (!validation.value(QStringLiteral("ok")).toBool()) {
                        row.status = QStringLiteral("conflict");
                        row.message =
                                QStringLiteral("%1 的字段 %2 的值无效：%3")
                                    .arg(connectionName, key,
                                         validation.value(QStringLiteral("error"))
                                             .toString());
                        addBindingIssue(
                            &plan.blockers, QStringLiteral("blocker"),
                            QStringLiteral("bindings.value.invalid"),
                            row.message, connectionIndex, connectionName, type,
                            key);
                    } else {
                        row.status = row.source == QLatin1String("manual")
                                ? QStringLiteral("manual")
                                : QStringLiteral("matched");
                        if (row.source == QLatin1String("manual"))
                            ++plan.manualCount;
                        else
                            ++plan.matchedCount;
                        row.message = secret
                                ? QStringLiteral("凭据仅支持手工单次输入，不写入磁盘")
                                : QString();
                    }
                }
                plan.fields.append(row);
            }

            QSet<QString> extraSeen;
            QStringList extraKeys;
            for (const QString &field : packageSiteFields.value(connectionIndex)) {
                if (!extraKeys.contains(field))
                    extraKeys.append(field);
            }
            for (const QString &field :
                 packageCredentialFields.value(connectionIndex)) {
                if (!extraKeys.contains(field))
                    extraKeys.append(field);
            }
            if (hasExactProfileBinding) {
                for (auto it = profileValues.cbegin();
                     it != profileValues.cend(); ++it) {
                    if (!extraKeys.contains(it.key()))
                        extraKeys.append(it.key());
                }
            }
            for (auto it = manualMap.cbegin(); it != manualMap.cend(); ++it) {
                if (!extraKeys.contains(it.key()))
                    extraKeys.append(it.key());
            }
            for (const QString &key : extraKeys) {
                if (key.isEmpty() || candidateKeys.contains(key)
                        || extraSeen.contains(key)) {
                    continue;
                }
                extraSeen.insert(key);
                QVariant manualIgnored;
                const bool hasManual = hasManualValue(key, &manualIgnored);
                const bool hasProfile = hasExactProfileBinding
                        && profileValues.contains(key)
                        && !variantIsNullish(profileValues.value(key));
                SiteBindingFieldPlan row;
                row.connectionIndex = connectionIndex;
                row.connectionName = connectionName;
                row.type = type;
                row.providerId = providerId;
                row.connectionDescriptor = connectionPlan.descriptor;
                row.field = key;
                row.descriptorKnown = true;
                row.fieldKnown = false;
                row.opaque = true;
                row.status = QStringLiteral("unsupported");
                row.source = hasManual ? QStringLiteral("manual")
                        : (hasProfile ? QStringLiteral("profile")
                                      : QStringLiteral("none"));
                row.provided = hasManual || hasProfile;
                row.message =
                        QStringLiteral("字段 %1 未在当前连接描述符中声明，"
                                       "保持 opaque 且不会应用")
                            .arg(key);
                plan.fields.append(row);
                addBindingIssue(
                    &plan.warnings, QStringLiteral("warning"),
                    QStringLiteral("bindings.unsupported.field"), row.message,
                    connectionIndex, connectionName, type, key);
            }
        } else {
            QStringList unknownKeys;
            auto appendKey = [&unknownKeys](const QString &key) {
                if (!key.isEmpty() && !unknownKeys.contains(key))
                    unknownKeys.append(key);
            };
            for (const QString &field : packageSiteFields.value(connectionIndex))
                appendKey(field);
            for (const QString &field :
                 packageCredentialFields.value(connectionIndex)) {
                appendKey(field);
            }
            if (hasExactProfileBinding) {
                for (auto it = profileValues.cbegin();
                     it != profileValues.cend(); ++it) {
                    appendKey(it.key());
                }
            }
            for (auto it = manualMap.cbegin(); it != manualMap.cend(); ++it)
                appendKey(it.key());

            if (unknownKeys.isEmpty()) {
                SiteBindingFieldPlan row;
                row.connectionIndex = connectionIndex;
                row.connectionName = connectionName;
                row.type = type;
                row.providerId = providerId;
                row.descriptorKnown = false;
                row.opaque = true;
                row.status = QStringLiteral("unsupported");
                row.source = QStringLiteral("none");
                row.message =
                        QStringLiteral("当前工位缺少连接类型 %1 的描述符，"
                                       "现场绑定不会应用")
                            .arg(type.isEmpty() ? QStringLiteral("（未指定）") : type);
                plan.fields.append(row);
            } else {
                for (const QString &key : unknownKeys) {
                    QVariant ignored;
                    const bool hasManual = hasManualValue(key, &ignored);
                    const bool hasProfile = hasExactProfileBinding
                            && profileValues.contains(key)
                            && !variantIsNullish(profileValues.value(key));
                    SiteBindingFieldPlan row;
                    row.connectionIndex = connectionIndex;
                    row.connectionName = connectionName;
                    row.type = type;
                    row.providerId = providerId;
                    row.field = key;
                    row.descriptorKnown = false;
                    row.fieldKnown = false;
                    row.opaque = true;
                    row.status = QStringLiteral("unsupported");
                    row.source = hasManual ? QStringLiteral("manual")
                            : (hasProfile ? QStringLiteral("profile")
                                          : QStringLiteral("none"));
                    row.provided = hasManual || hasProfile;
                    row.message =
                            QStringLiteral("当前工位缺少连接类型 %1 的描述符，"
                                           "字段 %2 不会应用")
                                .arg(type.isEmpty() ? QStringLiteral("（未指定）")
                                                    : type,
                                     key);
                    plan.fields.append(row);
                }
            }
            const bool hasPackageRequirements =
                    !packageSiteFields.value(connectionIndex).isEmpty()
                    || !packageCredentialFields.value(connectionIndex).isEmpty();
            const bool hasManual = !manualMap.isEmpty();
            if (hasPackageRequirements || hasExactProfileBinding || hasManual) {
                addBindingIssue(
                    &plan.blockers, QStringLiteral("blocker"),
                    QStringLiteral("bindings.descriptor.unsupported"),
                    QStringLiteral("连接 %1 缺少类型 %2 的描述符，"
                                   "无法校验或应用现场绑定")
                        .arg(connectionName,
                             type.isEmpty() ? QStringLiteral("（未指定）") : type),
                    connectionIndex, connectionName, type);
            } else {
                addBindingIssue(
                    &plan.warnings, QStringLiteral("warning"),
                    QStringLiteral("bindings.descriptor.unsupported"),
                    QStringLiteral("连接 %1 缺少类型 %2 的描述符，现场绑定不会应用")
                        .arg(connectionName,
                             type.isEmpty() ? QStringLiteral("（未指定）") : type),
                    connectionIndex, connectionName, type);
            }
        }
    }

    for (auto it = manualBindings.cbegin(); it != manualBindings.cend(); ++it) {
        const QString name = it.key().trimmed();
        if (it.value().typeId() != QMetaType::QVariantMap) {
            bool reported = false;
            for (const SiteBindingConnectionPlan &connection : plan.connections) {
                if (connection.connectionName == name) {
                    reported = true;
                    break;
                }
            }
            if (!reported) {
                addBindingIssue(
                    &plan.warnings, QStringLiteral("warning"),
                    QStringLiteral("bindings.manual.invalid"),
                    QStringLiteral("手工绑定 %1 不是对象，已忽略").arg(name));
            }
            continue;
        }
        bool knownConnection = false;
        for (const SiteBindingConnectionPlan &connection : plan.connections) {
            if (connection.connectionName == name) {
                knownConnection = true;
                break;
            }
        }
        if (!knownConnection) {
            addBindingIssue(
                &plan.warnings, QStringLiteral("warning"),
                QStringLiteral("bindings.manual.unknownConnection"),
                QStringLiteral("手工绑定包含部署包中不存在的连接：%1").arg(name));
        }
    }

    plan.rows.clear();
    for (const SiteBindingFieldPlan &row : plan.fields)
        plan.rows.append(bindingPlanRow(row));

    plan.applications.clear();
    for (const SiteBindingConnectionPlan &connection : plan.connections) {
        if (connection.duplicateName)
            continue;
        QStringList appliedFields;
        QVariantMap sources;
        for (const SiteBindingFieldPlan &row : plan.fields) {
            if (row.connectionIndex != connection.index)
                continue;
            if (row.status != QLatin1String("matched")
                    && row.status != QLatin1String("manual")) {
                continue;
            }
            appliedFields.append(row.field);
            sources.insert(row.field, row.source);
        }
        if (appliedFields.isEmpty())
            continue;
        plan.applications.append(QVariantMap{
            {QStringLiteral("connectionName"), connection.connectionName},
            {QStringLiteral("type"), connection.type},
            {QStringLiteral("providerId"), connection.providerId},
            {QStringLiteral("fields"), appliedFields},
            {QStringLiteral("sources"), sources}
        });
    }
    return plan;
}

QVariantMap buildBoundConfiguration(const QVariantMap &configuration,
                                    const SiteBindingPlan &plan,
                                    const ConnectionDescriptorLookup &lookup,
                                    QVariantList *validationBlockers)
{
    QVariantMap result = configuration;
    QVariantList connections = result.value(QStringLiteral("connections")).toList();
    for (int index = 0; index < connections.size(); ++index) {
        QVariantMap connection = connections.at(index).toMap();
        SiteBindingConnectionPlan connectionPlan;
        if (index < plan.connections.size())
            connectionPlan = plan.connections.at(index);
        const QVariantMap descriptor = connectionPlan.descriptorKnown
                ? connectionPlan.descriptor
                : lookup.descriptor(connection.value(QStringLiteral("type"))
                                        .toString().trimmed());
        if (descriptor.isEmpty() || connectionPlan.duplicateName)
            continue;

        const QVariantList descriptorFields =
                descriptor.value(QStringLiteral("fields")).toList();
        for (const QVariant &entry : descriptorFields) {
            const QVariantMap field = entry.toMap();
            if (field.value(QStringLiteral("site")).toBool()
                    || field.value(QStringLiteral("secret")).toBool()) {
                connection.remove(field.value(QStringLiteral("key")).toString());
            }
        }
        for (const SiteBindingFieldPlan &row : plan.fields) {
            if (row.connectionIndex != index)
                continue;
            if (row.status == QLatin1String("matched")
                    || row.status == QLatin1String("manual")) {
                connection.insert(row.field, row.value);
            }
        }
        for (const QVariant &entry : descriptorFields) {
            const QVariantMap field = entry.toMap();
            if (field.value(QStringLiteral("site")).toBool()
                    || field.value(QStringLiteral("secret")).toBool()) {
                continue;
            }
            const QString key = field.value(QStringLiteral("key")).toString();
            if (key.isEmpty() || connection.contains(key))
                continue;
            if (field.contains(QStringLiteral("default")))
                connection.insert(key, field.value(QStringLiteral("default")));
        }
        const QVariantMap validation =
                ConnectionTypeSchema::validate(descriptor, connection);
        if (!validation.value(QStringLiteral("ok")).toBool()) {
            if (validationBlockers) {
                validationBlockers->append(QVariantMap{
                    {QStringLiteral("code"),
                     QStringLiteral("bindings.connection.invalid")},
                    {QStringLiteral("message"),
                     QStringLiteral("连接 %1 校验失败：%2")
                         .arg(connectionPlan.connectionName.isEmpty()
                                  ? QStringLiteral("（未命名）")
                                  : connectionPlan.connectionName,
                              validation.value(QStringLiteral("error")).toString())},
                    {QStringLiteral("severity"), QStringLiteral("blocker")},
                    {QStringLiteral("connectionIndex"), index},
                    {QStringLiteral("connectionName"),
                     connectionPlan.connectionName},
                    {QStringLiteral("field"),
                     validation.value(QStringLiteral("field")).toString()}
                });
            }
        }
        connections[index] = connection;
    }
    if (result.contains(QStringLiteral("connections")))
        result.insert(QStringLiteral("connections"), connections);
    return result;
}

QVariantMap stripDeclaredSecretConnectionFields(
        const QVariantMap &configuration,
        const ConnectionDescriptorLookup &lookup)
{
    QVariantMap result = configuration;
    QVariantList connections = result.value(QStringLiteral("connections")).toList();
    for (int index = 0; index < connections.size(); ++index) {
        QVariantMap connection = connections.at(index).toMap();
        const QVariantMap descriptor = lookup.descriptor(
                connection.value(QStringLiteral("type")).toString().trimmed());
        if (descriptor.isEmpty())
            continue;
        for (const QVariant &entry :
             descriptor.value(QStringLiteral("fields")).toList()) {
            const QVariantMap field = entry.toMap();
            if (field.value(QStringLiteral("secret")).toBool())
                connection.remove(field.value(QStringLiteral("key")).toString());
        }
        connections[index] = connection;
    }
    if (result.contains(QStringLiteral("connections")))
        result.insert(QStringLiteral("connections"), connections);
    return result;
}

bool readFileBytes(const QString &path, QByteArray *bytes, QString *error)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        if (error)
            *error = file.errorString();
        return false;
    }
    *bytes = file.readAll();
    if (file.error() != QFileDevice::NoError) {
        if (error)
            *error = file.errorString();
        return false;
    }
    return true;
}

bool hasFatalPackageBlocker(const QVariantList &blockers)
{
    static const QSet<QString> fatalCodes{
        QStringLiteral("package.unreadable"),
        QStringLiteral("package.json"),
        QStringLiteral("package.type"),
        QStringLiteral("package.schema"),
        QStringLiteral("recipe.invalid"),
        QStringLiteral("checksum.recipe"),
        QStringLiteral("asset.missing"),
        QStringLiteral("asset.checksum")
    };
    for (const QVariant &value : blockers) {
        if (fatalCodes.contains(
                    value.toMap().value(QStringLiteral("code")).toString())) {
            return true;
        }
    }
    return false;
}
}

ApplicationRecipeManager::ApplicationRecipeManager(QObject *parent)
    : QObject(parent)
    , m_storageDirectory(defaultStorageDirectory())
{
    refresh();
}

QString ApplicationRecipeManager::storageDirectory() const
{
    return m_storageDirectory;
}

void ApplicationRecipeManager::setConnectionManager(QObject *manager)
{
    if (m_connectionManager == manager)
        return;
    m_connectionManager = manager;
    emit connectionManagerChanged();
}

void ApplicationRecipeManager::refresh()
{
    QDir().mkpath(m_storageDirectory);
    const QFileInfoList files = QDir(m_storageDirectory).entryInfoList(
        {QStringLiteral("*.json")}, QDir::Files, QDir::Time);

    QVariantList recipes;
    for (const QFileInfo &file : files) {
        const QJsonObject object = readObject(file.absoluteFilePath());
        if (object.isEmpty()
            || object.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
            continue;
        }

        const QString id = object.value(QStringLiteral("id"))
                               .toString(file.completeBaseName());
        const QVariantMap configuration = object.value(QStringLiteral("configuration"))
                                              .toObject().toVariantMap();
        int publishedVersion = object.value(QStringLiteral("publishedVersion")).toInt();
        if (publishedVersion <= 0
                && object.value(QStringLiteral("status")).toString()
                       == QStringLiteral("published")) {
            publishedVersion = object.value(QStringLiteral("version")).toInt();
        }
        const QString releaseDir = releaseDirectory(id);
        const QString releaseFile = releasePath(id, publishedVersion);
        if (publishedVersion > 0 && !QFile::exists(releaseFile)) {
            QJsonObject release = object;
            release.insert(QStringLiteral("status"), QStringLiteral("published"));
            release.insert(QStringLiteral("version"), publishedVersion);
            release.insert(QStringLiteral("publishedVersion"), publishedVersion);
            release.insert(QStringLiteral("hasUnpublishedChanges"), false);
            release.insert(QStringLiteral("contentSha256"), contentFingerprint(object));
            QString ignoredError;
            writeJsonObject(releaseFile, release, &ignoredError);
        }

        const QJsonObject activeRelease = publishedVersion > 0
                ? readObject(releaseFile) : QJsonObject{};
        const bool hasPublishedRelease = publishedVersion > 0
                && activeRelease.value(QStringLiteral("recipeType")).toString() == kRecipeType;
        const bool hasUnpublishedChanges = hasPublishedRelease
                && contentFingerprint(object)
                       != activeRelease.value(QStringLiteral("contentSha256")).toString();
        AuthManager *auth = AuthManager::instance();
        if ((!auth || !auth->can(QStringLiteral("recipe.edit")))
                && !hasPublishedRelease) {
            continue;
        }

        recipes.append(QVariantMap{
            {QStringLiteral("id"), id},
            {QStringLiteral("name"),
             object.value(QStringLiteral("name")).toString(id)},
            {QStringLiteral("productCode"),
             object.value(QStringLiteral("productCode")).toString()},
            {QStringLiteral("description"),
             object.value(QStringLiteral("description")).toString()},
            {QStringLiteral("updatedAt"),
             object.value(QStringLiteral("updatedAt")).toString()},
            {QStringLiteral("status"), hasPublishedRelease
                                       ? QStringLiteral("published")
                                       : QStringLiteral("draft")},
            {QStringLiteral("version"), publishedVersion},
            {QStringLiteral("publishedVersion"), publishedVersion},
            {QStringLiteral("hasUnpublishedChanges"), hasUnpublishedChanges},
            {QStringLiteral("releaseCount"),
             QDir(releaseDir).entryList({QStringLiteral("v*.json")}, QDir::Files).size()},
            {QStringLiteral("publishedAt"),
             activeRelease.value(QStringLiteral("publishedAt")).toString()},
            {QStringLiteral("publishedBy"),
             activeRelease.value(QStringLiteral("publishedBy")).toString()},
            {QStringLiteral("createdAt"),
             object.value(QStringLiteral("createdAt")).toString()},
            {QStringLiteral("fileName"), file.fileName()},
            {QStringLiteral("cameraCount"),
             configuration.value(QStringLiteral("cameras")).toList().size()},
            {QStringLiteral("connectionCount"),
             configuration.value(QStringLiteral("connections")).toList().size()},
            {QStringLiteral("algorithmCount"),
             configuration.value(QStringLiteral("algorithms")).toList().size()},
            {QStringLiteral("variableCount"),
             configuration.value(QStringLiteral("variables")).toList().size()}
        });
    }

    m_recipes = recipes;
    emit recipesChanged();
}

QString ApplicationRecipeManager::saveRecipe(const QString &id,
                                             const QString &name,
                                             const QString &productCode,
                                             const QString &description,
                                             const QVariantMap &configuration)
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("保存整机配方"))) {
        setLastError(QStringLiteral("当前用户无权编辑整机配方"));
        return {};
    }
    const QString recipeName = name.trimmed();
    if (recipeName.isEmpty()) {
        setLastError(QStringLiteral("配方名称不能为空"));
        return {};
    }
    if (configuration.isEmpty()) {
        setLastError(QStringLiteral("当前配置为空，无法保存配方"));
        return {};
    }
    QVariantMap normalizedConfiguration;
    QVariantMap productionRecord;
    QString recordError;
    if (!normalizeProductionRecordConfiguration(
                configuration, &normalizedConfiguration, &productionRecord,
                nullptr, &recordError)) {
        setLastError(recordError);
        return {};
    }

    QString recipeId = normalizedId(id);
    if (recipeId.isEmpty())
        recipeId = QUuid::createUuid().toString(QUuid::WithoutBraces);

    const QString path = filePathForId(recipeId);
    QJsonObject object;
    if (QFile::exists(path)) {
        object = readObject(path);
        if (object.value(QStringLiteral("recipeType")).toString() != kRecipeType)
            object = QJsonObject{};
    }

    // 已发布内容保存在 releases/ 中，工作文件可以继续编辑但不能覆盖发布快照。
    const QString previousStatus =
            object.value(QStringLiteral("status")).toString(QStringLiteral("draft"));
    int publishedVersion = object.value(QStringLiteral("publishedVersion")).toInt();
    if (publishedVersion <= 0 && previousStatus == QLatin1String("published"))
        publishedVersion = object.value(QStringLiteral("version")).toInt();

    const QString now = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    if (!object.contains(QStringLiteral("createdAt")))
        object.insert(QStringLiteral("createdAt"), now);
    object.insert(QStringLiteral("schemaVersion"), kRecipeSchemaVersion);
    object.insert(QStringLiteral("recipeType"), kRecipeType);
    object.insert(QStringLiteral("id"), recipeId);
    object.insert(QStringLiteral("name"), recipeName);
    object.insert(QStringLiteral("productCode"), productCode.trimmed());
    object.insert(QStringLiteral("description"), description.trimmed());
    object.insert(QStringLiteral("updatedAt"), now);
    object.insert(QStringLiteral("status"),
                  publishedVersion > 0
                          ? QStringLiteral("published") : QStringLiteral("draft"));
    object.insert(QStringLiteral("version"), publishedVersion);
    object.insert(QStringLiteral("publishedVersion"), publishedVersion);
    object.insert(QStringLiteral("hasUnpublishedChanges"), publishedVersion > 0);
    object.insert(QStringLiteral("configuration"),
                  QJsonObject::fromVariantMap(normalizedConfiguration));

    QString writeError;
    if (!writeJsonObject(path, object, &writeError)) {
        setLastError(QStringLiteral("保存配方失败：%1").arg(writeError));
        return {};
    }
    const ConnectionDescriptorLookup lookup(m_connectionManager);
    persistSiteBindings(m_storageDirectory, normalizedConfiguration, lookup);

    setLastError(QString());
    refresh();
    return recipeId;
}

QVariantMap ApplicationRecipeManager::loadRecipe(const QString &id)
{
    AuthManager *auth = AuthManager::instance();
    if (!auth || !auth->authenticated()) {
        setLastError(QStringLiteral("请先登录"));
        return {};
    }
    const QString normalized = normalizedId(id);
    if (normalized.isEmpty()) {
        setLastError(QStringLiteral("配方编号无效"));
        return {};
    }

    const QJsonObject object = readObject(filePathForId(normalized));
    if (object.isEmpty()) {
        setLastError(QStringLiteral("配方不存在或无法读取：%1").arg(id));
        return {};
    }
    if (object.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        setLastError(QStringLiteral("配方格式无效：%1").arg(id));
        return {};
    }

    const int schemaVersion = object.value(QStringLiteral("schemaVersion")).toInt();
    if (schemaVersion <= 0 || schemaVersion > kRecipeSchemaVersion) {
        setLastError(QStringLiteral("配方版本不受支持：%1").arg(schemaVersion));
        return {};
    }
    if (!auth->can(QStringLiteral("recipe.edit"))) {
        const int version = object.value(QStringLiteral("publishedVersion")).toInt();
        if (version > 0)
            return loadRecipeRelease(normalized, version);
        setLastError(QStringLiteral("操作员只能使用已发布的配方"));
        return {};
    }

    setLastError(QString());
    return recipeVariantMapWithDefaultProductionRecord(object);
}

QVariantMap ApplicationRecipeManager::loadRecipeForRun(const QString &id)
{
    if (!AuthManager::permit(QStringLiteral("recipe.select"),
                             QStringLiteral("应用整机配方"))) {
        setLastError(QStringLiteral("当前用户无权应用配方"));
        return {};
    }
    const QString normalized = normalizedId(id);
    const QJsonObject object = readObject(filePathForId(normalized));
    if (object.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        setLastError(QStringLiteral("配方不存在或格式无效"));
        return {};
    }
    const int schemaVersion = object.value(QStringLiteral("schemaVersion")).toInt();
    if (schemaVersion <= 0 || schemaVersion > kRecipeSchemaVersion) {
        setLastError(QStringLiteral("配方版本不受支持：%1").arg(schemaVersion));
        return {};
    }
    int activeVersion = object.value(QStringLiteral("publishedVersion")).toInt();
    if (activeVersion <= 0
            && object.value(QStringLiteral("status")).toString()
                   == QStringLiteral("published")) {
        activeVersion = object.value(QStringLiteral("version")).toInt();
        const QString legacyPath = releasePath(normalized, activeVersion);
        if (activeVersion > 0 && !QFile::exists(legacyPath)) {
            QJsonObject release = object;
            release.insert(QStringLiteral("status"), QStringLiteral("published"));
            release.insert(QStringLiteral("publishedVersion"), activeVersion);
            release.insert(QStringLiteral("version"), activeVersion);
            release.insert(QStringLiteral("hasUnpublishedChanges"), false);
            release.insert(QStringLiteral("contentSha256"), contentFingerprint(object));
            QString writeError;
            if (!writeJsonObject(legacyPath, release, &writeError)) {
                setLastError(QStringLiteral("无法建立发布快照：%1").arg(writeError));
                return {};
            }
        }
    }
    if (activeVersion <= 0) {
        setLastError(QStringLiteral("该配方尚未发布，不能投入生产"));
        return {};
    }
    const QJsonObject release = readObject(releasePath(normalized, activeVersion));
    if (release.value(QStringLiteral("recipeType")).toString() != kRecipeType
            || release.value(QStringLiteral("configuration")).toObject().isEmpty()) {
        setLastError(QStringLiteral("发布快照不存在或配置为空，不能投入生产"));
        return {};
    }
    const QString expectedChecksum =
            release.value(QStringLiteral("contentSha256")).toString();
    if (!expectedChecksum.isEmpty()
            && expectedChecksum != contentFingerprint(release)) {
        setLastError(QStringLiteral("发布快照完整性校验失败，已拒绝投入生产"));
        return {};
    }
    setLastError(QString());
    return recipeVariantMapWithDefaultProductionRecord(release);
}

bool ApplicationRecipeManager::canApplyRecipe(const QString &id) const
{
    AuthManager *auth = AuthManager::instance();
    if (!auth || !auth->can(QStringLiteral("recipe.select")))
        return false;
    const QJsonObject object = readObject(filePathForId(normalizedId(id)));
    if (object.value(QStringLiteral("recipeType")).toString() != kRecipeType)
        return false;
    if (auth->can(QStringLiteral("recipe.edit")))
        return true;
    const int version = object.value(QStringLiteral("publishedVersion")).toInt();
    if (version <= 0)
        return false;
    const QJsonObject release = readObject(releasePath(normalizedId(id), version));
    return release.value(QStringLiteral("recipeType")).toString() == kRecipeType
            && !release.value(QStringLiteral("configuration")).toObject().isEmpty()
            && (release.value(QStringLiteral("contentSha256")).toString().isEmpty()
                || release.value(QStringLiteral("contentSha256")).toString()
                       == contentFingerprint(release));
}

bool ApplicationRecipeManager::publishRecipe(const QString &id)
{
    return publishRecipeVersion(id).value(QStringLiteral("ok")).toBool();
}

QVariantMap ApplicationRecipeManager::publishRecipeVersion(const QString &id)
{
    if (!AuthManager::permit(QStringLiteral("recipe.publish"),
                             QStringLiteral("发布整机配方"))) {
        setLastError(QStringLiteral("当前用户无权发布配方"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QString normalized = normalizedId(id);
    const QString path = filePathForId(normalized);
    QJsonObject object = readObject(path);
    if (object.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        setLastError(QStringLiteral("配方不存在或格式无效"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const int schemaVersion = object.value(QStringLiteral("schemaVersion")).toInt();
    if (schemaVersion <= 0 || schemaVersion > kRecipeSchemaVersion) {
        setLastError(QStringLiteral("配方版本不受支持：%1").arg(schemaVersion));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QVariantMap workingConfiguration =
            object.value(QStringLiteral("configuration")).toObject().toVariantMap();
    if (workingConfiguration.isEmpty()) {
        setLastError(QStringLiteral("配方配置为空，不能发布"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QVariantMap normalizedConfiguration;
    QVariantMap productionRecord;
    QString recordError;
    if (!normalizeProductionRecordConfiguration(
                workingConfiguration, &normalizedConfiguration, &productionRecord,
                nullptr, &recordError)) {
        setLastError(recordError);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    object.insert(QStringLiteral("configuration"),
                  QJsonObject::fromVariantMap(normalizedConfiguration));

    const ConnectionDescriptorLookup lookup(m_connectionManager);
    const QVariantMap preflight = preflightRecipeObject(object, lookup);
    if (!preflight.value(QStringLiteral("ok")).toBool()) {
        const QVariantList blockers = preflight.value(QStringLiteral("blockers")).toList();
        setLastError(blockers.isEmpty()
                ? QStringLiteral("发布前检查未通过")
                : blockers.first().toMap().value(QStringLiteral("message")).toString());
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()},
                {QStringLiteral("preflight"), preflight}};
    }

    AuthManager *auth = AuthManager::instance();
    const QString now = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    const int nextVersion = latestReleaseVersion(releaseDirectory(normalized)) + 1;
    QJsonObject release = object;
    release.insert(QStringLiteral("status"), QStringLiteral("published"));
    release.insert(QStringLiteral("version"), nextVersion);
    release.insert(QStringLiteral("publishedVersion"), nextVersion);
    release.insert(QStringLiteral("hasUnpublishedChanges"), false);
    release.insert(QStringLiteral("publishedAt"), now);
    release.insert(QStringLiteral("publishedBy"),
                   auth ? auth->currentDisplayName() : QString());
    release.insert(QStringLiteral("updatedAt"), now);
    release.insert(QStringLiteral("contentSha256"), contentFingerprint(release));

    QString writeError;
    const QString releaseFile = releasePath(normalized, nextVersion);
    if (!writeJsonObject(releaseFile, release, &writeError)) {
        setLastError(QStringLiteral("无法写入发布快照：%1").arg(writeError));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()},
                {QStringLiteral("preflight"), preflight}};
    }

    object.insert(QStringLiteral("status"), QStringLiteral("published"));
    object.insert(QStringLiteral("version"), nextVersion);
    object.insert(QStringLiteral("publishedVersion"), nextVersion);
    object.insert(QStringLiteral("hasUnpublishedChanges"), false);
    object.insert(QStringLiteral("publishedAt"), now);
    object.insert(QStringLiteral("publishedBy"),
                  auth ? auth->currentDisplayName() : QString());
    object.insert(QStringLiteral("updatedAt"), now);
    object.insert(QStringLiteral("contentSha256"),
                  release.value(QStringLiteral("contentSha256")));
    if (!writeJsonObject(path, object, &writeError)) {
        setLastError(QStringLiteral("发布快照已保存，但活动版本写回失败：%1")
                         .arg(writeError));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()},
                {QStringLiteral("releaseVersion"), nextVersion},
                {QStringLiteral("preflight"), preflight}};
    }
    setLastError(QString());
    refresh();
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("recipeId"), normalized},
        {QStringLiteral("version"), nextVersion},
        {QStringLiteral("checksum"), release.value(QStringLiteral("contentSha256"))},
        {QStringLiteral("publishedAt"), now},
        {QStringLiteral("preflight"), preflight}
    };
}

QVariantMap ApplicationRecipeManager::preflightRecipe(const QString &id) const
{
    const QString normalized = normalizedId(id);
    const QJsonObject object = readObject(filePathForId(normalized));
    if (object.isEmpty()) {
        return {
            {QStringLiteral("ok"), false},
            {QStringLiteral("recipeId"), normalized},
            {QStringLiteral("blockers"), QVariantList{QVariantMap{
                 {QStringLiteral("code"), QStringLiteral("recipe.missing")},
                 {QStringLiteral("message"), QStringLiteral("配方不存在")},
                 {QStringLiteral("section"), QStringLiteral("配方")},
                 {QStringLiteral("severity"), QStringLiteral("blocker")}
             }}},
            {QStringLiteral("warnings"), QVariantList{}},
            {QStringLiteral("checks"), QVariantList{}}
        };
    }
    const ConnectionDescriptorLookup lookup(m_connectionManager);
    return preflightRecipeObject(object, lookup);
}

QVariantList ApplicationRecipeManager::recipeReleases(const QString &id) const
{
    const QString normalized = normalizedId(id);
    const QFileInfoList files = QDir(releaseDirectory(normalized)).entryInfoList(
        {QStringLiteral("v*.json")}, QDir::Files, QDir::Name | QDir::Reversed);
    QVariantList releases;
    for (const QFileInfo &file : files) {
        const QJsonObject object = readObject(file.absoluteFilePath());
        if (object.value(QStringLiteral("recipeType")).toString() != kRecipeType)
            continue;
        const int version = object.value(QStringLiteral("version")).toInt();
        const QString expected =
                object.value(QStringLiteral("contentSha256")).toString();
        const bool integrityOk = expected.isEmpty()
                || expected == contentFingerprint(object);
        releases.append(QVariantMap{
            {QStringLiteral("version"), version},
            {QStringLiteral("publishedAt"),
             object.value(QStringLiteral("publishedAt")).toString()},
            {QStringLiteral("publishedBy"),
             object.value(QStringLiteral("publishedBy")).toString()},
            {QStringLiteral("checksum"), expected},
            {QStringLiteral("rollbackSourceVersion"),
             object.value(QStringLiteral("rollbackSourceVersion")).toInt()},
            {QStringLiteral("integrityOk"), integrityOk},
            {QStringLiteral("fileName"), file.fileName()}
        });
    }
    return releases;
}

QVariantMap ApplicationRecipeManager::loadRecipeRelease(const QString &id,
                                                        int version) const
{
    AuthManager *auth = AuthManager::instance();
    if (!auth || !auth->authenticated()) {
        setLastError(QStringLiteral("请先登录"));
        return {};
    }
    const QString normalized = normalizedId(id);
    const QJsonObject working = readObject(filePathForId(normalized));
    if (working.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        setLastError(QStringLiteral("配方不存在或格式无效"));
        return {};
    }
    if (!auth->can(QStringLiteral("recipe.edit"))
            && !auth->can(QStringLiteral("recipe.select"))) {
        setLastError(QStringLiteral("当前用户无权查看发布版本"));
        return {};
    }
    const QJsonObject release = readObject(releasePath(normalized, version));
    if (release.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        setLastError(QStringLiteral("发布版本不存在：v%1").arg(version));
        return {};
    }
    const QString expected = release.value(QStringLiteral("contentSha256")).toString();
    if (!expected.isEmpty() && expected != contentFingerprint(release)) {
        setLastError(QStringLiteral("发布版本 v%1 完整性校验失败").arg(version));
        return {};
    }
    setLastError(QString());
    return recipeVariantMapWithDefaultProductionRecord(release);
}

QVariantMap ApplicationRecipeManager::rollbackRecipe(const QString &id, int version)
{
    if (!AuthManager::permit(QStringLiteral("recipe.publish"),
                             QStringLiteral("回滚整机配方"))) {
        setLastError(QStringLiteral("当前用户无权回滚配方"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QString normalized = normalizedId(id);
    const QJsonObject working = readObject(filePathForId(normalized));
    const QJsonObject target = readObject(releasePath(normalized, version));
    if (working.value(QStringLiteral("recipeType")).toString() != kRecipeType
            || target.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        setLastError(QStringLiteral("配方或目标发布版本不存在"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QString expected = target.value(QStringLiteral("contentSha256")).toString();
    if (!expected.isEmpty() && expected != contentFingerprint(target)) {
        setLastError(QStringLiteral("目标发布版本完整性校验失败"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QJsonObject candidate = working;
    candidate.insert(QStringLiteral("name"), target.value(QStringLiteral("name")));
    candidate.insert(QStringLiteral("productCode"),
                     target.value(QStringLiteral("productCode")));
    candidate.insert(QStringLiteral("description"),
                     target.value(QStringLiteral("description")));
    QVariantMap normalizedConfiguration;
    QVariantMap productionRecord;
    QString recordError;
    if (!normalizeProductionRecordConfiguration(
                target.value(QStringLiteral("configuration")).toObject().toVariantMap(),
                &normalizedConfiguration, &productionRecord, nullptr, &recordError)) {
        setLastError(recordError);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    candidate.insert(QStringLiteral("configuration"),
                     QJsonObject::fromVariantMap(normalizedConfiguration));
    const ConnectionDescriptorLookup lookup(m_connectionManager);
    const QVariantMap preflight = preflightRecipeObject(candidate, lookup);
    if (!preflight.value(QStringLiteral("ok")).toBool()) {
        const QVariantList blockers = preflight.value(QStringLiteral("blockers")).toList();
        setLastError(blockers.isEmpty()
                ? QStringLiteral("回滚前检查未通过")
                : blockers.first().toMap().value(QStringLiteral("message")).toString());
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()},
                {QStringLiteral("preflight"), preflight}};
    }

    AuthManager *auth = AuthManager::instance();
    const QString now = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    const int nextVersion = latestReleaseVersion(releaseDirectory(normalized)) + 1;
    QJsonObject release = candidate;
    release.insert(QStringLiteral("status"), QStringLiteral("published"));
    release.insert(QStringLiteral("version"), nextVersion);
    release.insert(QStringLiteral("publishedVersion"), nextVersion);
    release.insert(QStringLiteral("hasUnpublishedChanges"), false);
    release.insert(QStringLiteral("publishedAt"), now);
    release.insert(QStringLiteral("publishedBy"),
                   auth ? auth->currentDisplayName() : QString());
    release.insert(QStringLiteral("rollbackSourceVersion"), version);
    release.insert(QStringLiteral("updatedAt"), now);
    release.insert(QStringLiteral("contentSha256"), contentFingerprint(release));
    QString writeError;
    if (!writeJsonObject(releasePath(normalized, nextVersion), release, &writeError)) {
        setLastError(QStringLiteral("无法写入回滚快照：%1").arg(writeError));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QJsonObject updatedWorking = candidate;
    updatedWorking.insert(QStringLiteral("status"), QStringLiteral("published"));
    updatedWorking.insert(QStringLiteral("version"), nextVersion);
    updatedWorking.insert(QStringLiteral("publishedVersion"), nextVersion);
    updatedWorking.insert(QStringLiteral("hasUnpublishedChanges"), false);
    updatedWorking.insert(QStringLiteral("publishedAt"), now);
    updatedWorking.insert(QStringLiteral("publishedBy"),
                          auth ? auth->currentDisplayName() : QString());
    updatedWorking.insert(QStringLiteral("rollbackSourceVersion"), version);
    updatedWorking.insert(QStringLiteral("updatedAt"), now);
    updatedWorking.insert(QStringLiteral("contentSha256"),
                          release.value(QStringLiteral("contentSha256")));
    if (!writeJsonObject(filePathForId(normalized), updatedWorking, &writeError)) {
        setLastError(QStringLiteral("回滚快照已保存，但活动版本写回失败：%1")
                         .arg(writeError));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()},
                {QStringLiteral("releaseVersion"), nextVersion}};
    }
    setLastError(QString());
    refresh();
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("recipeId"), normalized},
        {QStringLiteral("sourceVersion"), version},
        {QStringLiteral("version"), nextVersion},
        {QStringLiteral("checksum"), release.value(QStringLiteral("contentSha256"))},
        {QStringLiteral("publishedAt"), now},
        {QStringLiteral("preflight"), preflight}
    };
}

bool ApplicationRecipeManager::deleteRecipe(const QString &id)
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("删除整机配方"))) {
        setLastError(QStringLiteral("当前用户无权删除配方"));
        return false;
    }
    const QString normalized = normalizedId(id);
    const QString path = filePathForId(normalized);
    if (normalized.isEmpty() || !QFile::exists(path)) {
        setLastError(QStringLiteral("配方不存在：%1").arg(id));
        return false;
    }
    if (!QFile::remove(path)) {
        setLastError(QStringLiteral("删除配方失败：%1").arg(id));
        return false;
    }
    QDir releases(releaseDirectory(normalized));
    if (releases.exists())
        releases.removeRecursively();
    setLastError(QString());
    refresh();
    return true;
}

QString ApplicationRecipeManager::duplicateRecipe(const QString &id,
                                                  const QString &newName)
{
    const QVariantMap source = loadRecipe(id);
    if (source.isEmpty())
        return {};
    const QVariantMap configuration = source.value(QStringLiteral("configuration")).toMap();
    return saveRecipe(QString(), newName,
                      source.value(QStringLiteral("productCode")).toString(),
                      source.value(QStringLiteral("description")).toString(),
                      configuration);
}

bool ApplicationRecipeManager::exportRecipe(const QString &id, const QString &path)
{
    AuthManager *auth = AuthManager::instance();
    if (!auth || !auth->can(QStringLiteral("recipe.edit"))) {
        setLastError(QStringLiteral("当前用户无权导出配方"));
        return false;
    }
    if (path.trimmed().isEmpty()) {
        setLastError(QStringLiteral("导出路径为空"));
        return false;
    }

    const QJsonObject object = readObject(filePathForId(normalizedId(id)));
    if (object.isEmpty()
        || object.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        setLastError(QStringLiteral("配方不存在或格式无效"));
        return false;
    }

    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Text)) {
        setLastError(QStringLiteral("无法写入文件：%1").arg(file.errorString()));
        return false;
    }
    file.write(QJsonDocument(object).toJson(QJsonDocument::Indented));
    if (!file.commit()) {
        setLastError(QStringLiteral("导出配方失败：%1").arg(file.errorString()));
        return false;
    }
    setLastError(QString());
    return true;
}

QVariantMap ApplicationRecipeManager::exportDeploymentPackage(const QString &id,
                                                              int version,
                                                              const QString &path)
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("导出部署包"))) {
        setLastError(QStringLiteral("当前用户无权导出部署包"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    if (path.trimmed().isEmpty()) {
        setLastError(QStringLiteral("部署包路径为空"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QString normalized = normalizedId(id);
    const QJsonObject working = readObject(filePathForId(normalized));
    if (working.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        setLastError(QStringLiteral("配方不存在或格式无效"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    if (version <= 0)
        version = working.value(QStringLiteral("publishedVersion")).toInt();
    if (version <= 0) {
        setLastError(QStringLiteral("请选择已发布版本导出部署包"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QJsonObject release = readObject(releasePath(normalized, version));
    if (release.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        setLastError(QStringLiteral("发布版本不存在：v%1").arg(version));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QString releaseChecksum =
            release.value(QStringLiteral("contentSha256")).toString();
    if (!releaseChecksum.isEmpty()
            && releaseChecksum != contentFingerprint(release)) {
        setLastError(QStringLiteral("发布版本完整性校验失败"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }

    QVariantMap originalConfiguration;
    QVariantMap productionRecord;
    QString recordError;
    if (!normalizeProductionRecordConfiguration(
                release.value(QStringLiteral("configuration")).toObject().toVariantMap(),
                &originalConfiguration, &productionRecord, nullptr, &recordError)) {
        setLastError(recordError);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QVariantMap deploymentRequirementValidation =
            RuntimeRequirements::validateDefinitions(
                originalConfiguration.value(QStringLiteral("deploymentRequirements")));
    if (!deploymentRequirementValidation.value(QStringLiteral("ok")).toBool()) {
        const QVariantList issues =
                deploymentRequirementValidation.value(QStringLiteral("blockers")).toList();
        const QString message = issues.isEmpty()
                ? QStringLiteral("运行依赖清单无效")
                : issues.first().toMap().value(QStringLiteral("message")).toString();
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const int runtimeRequirementCount =
            deploymentRequirementValidation.value(QStringLiteral("count")).toInt();
    const ConnectionDescriptorLookup lookup(m_connectionManager);
    const QVariantList exportConnections =
            originalConfiguration.value(QStringLiteral("connections")).toList();
    for (const QVariant &value : exportConnections) {
        const QVariantMap connection = value.toMap();
        const QString name =
                connection.value(QStringLiteral("name")).toString().trimmed();
        const QString type =
                connection.value(QStringLiteral("type")).toString().trimmed();
        if (!lookup.descriptor(type).isEmpty()
                || !connectionHasUnclassifiedString(connection)) {
            continue;
        }
        const QString message =
                QStringLiteral("连接 %1 缺少 Provider 描述符，无法判断字符串参数的敏感性：%2")
                    .arg(name.isEmpty() ? QStringLiteral("（未命名）") : name,
                         type.isEmpty() ? QStringLiteral("（未指定）") : type);
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), message}};
    }
    QVariantList siteRequirements;
    QVariantList credentialRequirements;
    const QVariantMap sanitizedConfiguration = sanitizeConfigurationForDeployment(
        originalConfiguration, &siteRequirements, &credentialRequirements, lookup);

    QVariantList assets;
    QSet<QString> seenAssets;
    collectFileAssets(sanitizedConfiguration,
                      sanitizedConfiguration, QStringLiteral("configuration"),
                      &assets, &seenAssets, lookup);
    qint64 totalAssetBytes = 0;
    QVariantList assetChecksums;
    for (const QVariant &value : std::as_const(assets)) {
        const QVariantMap asset = value.toMap();
        if (asset.value(QStringLiteral("omitted")).toBool()) {
            setLastError(QStringLiteral("附件无法打包：%1（%2）")
                             .arg(asset.value(QStringLiteral("originalPath")).toString(),
                                  asset.value(QStringLiteral("error")).toString()));
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
        const QByteArray bytes = QByteArray::fromBase64(
            asset.value(QStringLiteral("dataBase64")).toString().toLatin1());
        totalAssetBytes += bytes.size();
        assetChecksums.append(QVariantMap{
            {QStringLiteral("fieldPath"),
             asset.value(QStringLiteral("fieldPath"))},
            {QStringLiteral("sha256"), asset.value(QStringLiteral("sha256"))},
            {QStringLiteral("size"), bytes.size()}
        });
    }
    constexpr qint64 maxPackageAssetBytes = 100LL * 1024 * 1024;
    if (totalAssetBytes > maxPackageAssetBytes) {
        setLastError(QStringLiteral("部署包附件总大小超过 100 MiB 上限"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }

    QJsonObject deploymentRecipe = release;
    deploymentRecipe.insert(
        QStringLiteral("configuration"),
        QJsonObject::fromVariantMap(sanitizedConfiguration));
    deploymentRecipe.remove(QStringLiteral("contentSha256"));
    deploymentRecipe.insert(QStringLiteral("sourceReleaseVersion"), version);
    deploymentRecipe.insert(QStringLiteral("sourceContentSha256"), releaseChecksum);
    const QString recipeChecksum = contentFingerprint(deploymentRecipe);

    AuthManager *auth = AuthManager::instance();
    const QDateTime now = QDateTime::currentDateTimeUtc();
    const QJsonObject package{
        {QStringLiteral("packageType"),
         QStringLiteral("MachineVisionDeploymentPackage")},
        {QStringLiteral("schemaVersion"), kDeploymentPackageSchemaVersion},
        {QStringLiteral("packageId"),
         QUuid::createUuid().toString(QUuid::WithoutBraces)},
        {QStringLiteral("createdAt"), now.toString(Qt::ISODate)},
        {QStringLiteral("createdBy"),
         auth ? auth->currentDisplayName() : QString()},
        {QStringLiteral("sourceRecipeId"), normalized},
        {QStringLiteral("sourceReleaseVersion"), version},
        {QStringLiteral("recipe"), deploymentRecipe},
        {QStringLiteral("checksum"),
         QJsonObject{
             {QStringLiteral("recipe"), recipeChecksum},
             {QStringLiteral("assets"),
              QJsonArray::fromVariantList(assetChecksums)}
         }},
        {QStringLiteral("dependencies"),
         QJsonObject::fromVariantMap(
             dependencySummary(sanitizedConfiguration, lookup))},
        {QStringLiteral("siteRequirements"),
         QJsonArray::fromVariantList(siteRequirements)},
        {QStringLiteral("credentialRequirements"),
         QJsonArray::fromVariantList(credentialRequirements)},
        {QStringLiteral("assets"), QJsonArray::fromVariantList(assets)}
    };
    QString writeError;
    if (!writeJsonObject(path, package, &writeError)) {
        setLastError(QStringLiteral("部署包写入失败：%1").arg(writeError));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QFile::setPermissions(path, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    setLastError(QString());
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("path"), path},
        {QStringLiteral("packageId"),
         package.value(QStringLiteral("packageId")).toString()},
        {QStringLiteral("recipeId"), normalized},
        {QStringLiteral("version"), version},
        {QStringLiteral("checksum"), recipeChecksum},
        {QStringLiteral("assetCount"), assets.size()},
        {QStringLiteral("assetBytes"), totalAssetBytes},
        {QStringLiteral("siteRequirementCount"), siteRequirements.size()},
        {QStringLiteral("credentialRequirementCount"), credentialRequirements.size()},
        {QStringLiteral("runtimeRequirementCount"), runtimeRequirementCount},
        {QStringLiteral("dependencies"),
         package.value(QStringLiteral("dependencies")).toObject().toVariantMap()}
    };
}

QVariantMap ApplicationRecipeManager::inspectDeploymentPackage(
        const QString &path, const QStringList &installedProviders) const
{
    QVariantMap installedPlugins;
    for (const QString &provider : installedProviders)
        installedPlugins.insert(provider, QString());
    return inspectDeploymentPackageInternal(path, installedPlugins, true);
}

QVariantMap ApplicationRecipeManager::inspectDeploymentPackageDetailed(
        const QString &path, const QVariantMap &installedPlugins) const
{
    return inspectDeploymentPackageInternal(path, installedPlugins, false);
}

QVariantMap ApplicationRecipeManager::inspectDeploymentPackageWithRuntime(
        const QString &path, const QVariantMap &installedPlugins,
        const QVariantMap &runtimeEnvironment,
        const QStringList &confirmedRequirementIds) const
{
    return inspectDeploymentPackageInternal(
                path, installedPlugins, false, runtimeEnvironment,
                confirmedRequirementIds);
}

QVariantMap ApplicationRecipeManager::inspectDeploymentPackageInternal(
        const QString &path, const QVariantMap &installedPlugins,
        bool legacyInstalledProviders,
        const QVariantMap &runtimeEnvironment,
        const QStringList &confirmedRequirementIds) const
{
    QVariantList blockers;
    QVariantList warnings;
    QVariantList checks;
    auto addBlocker = [&blockers, &checks](const QString &code,
                                           const QString &message) {
        blockers.append(QVariantMap{
            {QStringLiteral("code"), code},
            {QStringLiteral("message"), message},
            {QStringLiteral("severity"), QStringLiteral("blocker")}
        });
        checks.append(QVariantMap{
            {QStringLiteral("key"), code},
            {QStringLiteral("status"), QStringLiteral("blocked")},
            {QStringLiteral("detail"), message}
        });
    };
    auto addWarning = [&warnings, &checks](const QString &code,
                                           const QString &message) {
        warnings.append(QVariantMap{
            {QStringLiteral("code"), code},
            {QStringLiteral("message"), message},
            {QStringLiteral("severity"), QStringLiteral("warning")}
        });
        checks.append(QVariantMap{
            {QStringLiteral("key"), code},
            {QStringLiteral("status"), QStringLiteral("warning")},
            {QStringLiteral("detail"), message}
        });
    };
    auto addPassed = [&checks](const QString &key, const QString &detail) {
        checks.append(QVariantMap{
            {QStringLiteral("key"), key},
            {QStringLiteral("status"), QStringLiteral("passed")},
            {QStringLiteral("detail"), detail}
        });
    };

    QFile file(path);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        const QString message =
                QStringLiteral("无法读取部署包：%1").arg(file.errorString());
        addBlocker(QStringLiteral("package.unreadable"), message);
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("blockers"), blockers},
                {QStringLiteral("warnings"), warnings},
                {QStringLiteral("checks"), checks},
                {QStringLiteral("error"), message}};
    }
    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        const QString message = QStringLiteral("部署包不是有效的 JSON 对象");
        addBlocker(QStringLiteral("package.json"), message);
        setLastError(message);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("blockers"), blockers},
                {QStringLiteral("warnings"), warnings},
                {QStringLiteral("checks"), checks},
                {QStringLiteral("error"), message}};
    }
    const QJsonObject package = document.object();
    if (package.value(QStringLiteral("packageType")).toString()
            != QStringLiteral("MachineVisionDeploymentPackage")) {
        addBlocker(QStringLiteral("package.type"),
                   QStringLiteral("文件不是 MachineVision 部署包"));
    } else {
        addPassed(QStringLiteral("package.type"),
                  QStringLiteral("部署包格式正确"));
    }
    const int packageSchemaVersion =
            package.value(QStringLiteral("schemaVersion")).toInt();
    if (packageSchemaVersion <= 0
            || packageSchemaVersion > kDeploymentPackageSchemaVersion) {
        addBlocker(QStringLiteral("package.schema"),
                   QStringLiteral("部署包版本不受支持：%1")
                       .arg(packageSchemaVersion));
    } else {
        addPassed(QStringLiteral("package.schema"),
                  packageSchemaVersion == 1
                  ? QStringLiteral("兼容 v1 部署包")
                  : QStringLiteral("部署包版本 v%1").arg(packageSchemaVersion));
    }
    const QJsonObject recipe = package.value(QStringLiteral("recipe")).toObject();
    if (recipe.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        addBlocker(QStringLiteral("recipe.invalid"),
                   QStringLiteral("部署包中缺少有效配方"));
    }
    const QJsonObject checksum = package.value(QStringLiteral("checksum")).toObject();
    const QString expectedRecipeChecksum =
            checksum.value(QStringLiteral("recipe")).toString();
    const QString actualRecipeChecksum = contentFingerprint(recipe);
    if (expectedRecipeChecksum.isEmpty()
            || expectedRecipeChecksum != actualRecipeChecksum) {
        addBlocker(QStringLiteral("checksum.recipe"),
                   QStringLiteral("配方校验和不匹配"));
    } else {
        addPassed(QStringLiteral("checksum.recipe"),
                  QStringLiteral("配方校验通过"));
    }

    QMap<QString, QString> expectedAssets;
    const QJsonArray assetChecksums =
            checksum.value(QStringLiteral("assets")).toArray();
    for (const QJsonValue &value : assetChecksums) {
        const QJsonObject item = value.toObject();
        expectedAssets.insert(item.value(QStringLiteral("fieldPath")).toString(),
                              item.value(QStringLiteral("sha256")).toString());
    }
    const QJsonArray assets = package.value(QStringLiteral("assets")).toArray();
    bool assetsOk = true;
    for (const QJsonValue &value : assets) {
        const QJsonObject asset = value.toObject();
        const QString field = asset.value(QStringLiteral("fieldPath")).toString();
        if (asset.value(QStringLiteral("omitted")).toBool()
                || !asset.contains(QStringLiteral("dataBase64"))) {
            addBlocker(QStringLiteral("asset.missing"),
                       QStringLiteral("附件缺失：%1").arg(field));
            assetsOk = false;
            continue;
        }
        const QByteArray bytes = QByteArray::fromBase64(
            asset.value(QStringLiteral("dataBase64")).toString().toLatin1());
        const QString actual = sha256Hex(bytes);
        if (actual != asset.value(QStringLiteral("sha256")).toString()
                || actual != expectedAssets.value(field)) {
            addBlocker(QStringLiteral("asset.checksum"),
                       QStringLiteral("附件校验失败：%1").arg(field));
            assetsOk = false;
        }
    }
    if (assetsOk) {
        addPassed(QStringLiteral("checksum.assets"),
                  QStringLiteral("%1 个附件校验通过").arg(assets.size()));
    }

    const QVariantMap recipeConfiguration =
            recipe.value(QStringLiteral("configuration")).toObject().toVariantMap();
    QVariantMap normalizedRecordConfiguration;
    QVariantMap productionRecord;
    bool productionRecordDefaulted = false;
    QString productionRecordError;
    if (!normalizeProductionRecordConfiguration(
                recipeConfiguration, &normalizedRecordConfiguration,
                &productionRecord, &productionRecordDefaulted,
                &productionRecordError)) {
        addBlocker(QStringLiteral("dependencies.productionRecord.invalid"),
                   productionRecordError);
    } else if (productionRecordDefaulted) {
        addWarning(QStringLiteral("dependencies.productionRecord.defaulted"),
                   QStringLiteral("旧部署包未指定生产记录模板，将使用 default.workstation v1"));
    } else {
        addPassed(
            QStringLiteral("dependencies.productionRecord"),
            QStringLiteral("生产记录模板：%1 v%2")
                .arg(productionRecord.value(QStringLiteral("templateId")).toString())
                .arg(productionRecord
                         .value(QStringLiteral("templateVersion")).toInt()));
    }
    const ConnectionDescriptorLookup descriptorLookup(m_connectionManager);
    const QVariantMap recipeDependencies =
            dependencySummary(recipeConfiguration, descriptorLookup);
    QVariantMap dependencies =
            package.value(QStringLiteral("dependencies")).toObject().toVariantMap();
    const QStringList detailKeys{
        QStringLiteral("pluginRequirements"),
        QStringLiteral("cameraRequirements"),
        QStringLiteral("connectionRequirements"),
        QStringLiteral("calibrationRequirements"),
        QStringLiteral("scriptRequirements"),
        QStringLiteral("assetReferences")
    };
    for (const QString &key : detailKeys) {
        if (!dependencies.contains(key)
                || dependencies.value(key).toList().isEmpty()) {
            dependencies.insert(key, recipeDependencies.value(key));
        }
    }
    const QVariantMap runtimeRequirementEvaluation = RuntimeRequirements::evaluate(
            recipeConfiguration.value(QStringLiteral("deploymentRequirements")),
            runtimeEnvironment, confirmedRequirementIds);
    const QVariantList runtimeRequirements =
            runtimeRequirementEvaluation.value(QStringLiteral("requirements")).toList();
    // 显式运行依赖以配方内容为准，不信任包内可能被单独篡改的冗余摘要。
    dependencies.insert(QStringLiteral("deploymentRequirements"),
                        runtimeRequirements);
    blockers.append(runtimeRequirementEvaluation
                        .value(QStringLiteral("blockers")).toList());
    warnings.append(runtimeRequirementEvaluation
                        .value(QStringLiteral("warnings")).toList());
    checks.append(runtimeRequirementEvaluation
                      .value(QStringLiteral("checks")).toList());

    QVariantList pluginRequirements =
            dependencies.value(QStringLiteral("pluginRequirements")).toList();
    if (pluginRequirements.isEmpty()) {
        const QStringList legacyPlugins =
                dependencies.value(QStringLiteral("plugins")).toStringList();
        for (const QString &id : legacyPlugins) {
            pluginRequirements.append(QVariantMap{
                {QStringLiteral("id"), id},
                {QStringLiteral("version"), QString()},
                {QStringLiteral("kind"), QString()},
                {QStringLiteral("requiredBy"), QStringList{}}
            });
        }
        dependencies.insert(QStringLiteral("pluginRequirements"),
                            pluginRequirements);
    }

    const bool checkInstalledPlugins = !installedPlugins.isEmpty();
    QStringList missingPlugins;
    QStringList failedPlugins;
    QStringList versionUnknownPlugins;
    QStringList mismatchedPlugins;
    QStringList unpinnedPlugins;
    QStringList requirementDescriptions;
    for (const QVariant &value : std::as_const(pluginRequirements)) {
        const QVariantMap requirement = value.toMap();
        const QString id = requirement.value(QStringLiteral("id")).toString().trimmed();
        const QString requiredVersion =
                requirement.value(QStringLiteral("version")).toString().trimmed();
        if (id.isEmpty())
            continue;
        requirementDescriptions.append(
                    requiredVersion.isEmpty()
                    ? id : id + QLatin1Char('@') + requiredVersion);
        if (requirement.value(QStringLiteral("versionConflict")).toBool()) {
            addBlocker(
                QStringLiteral("dependencies.plugins.versionConflict"),
                QStringLiteral("配方中的插件 %1 存在冲突版本：%2")
                    .arg(id, requirement
                         .value(QStringLiteral("conflictingVersions"))
                         .toStringList().join(QStringLiteral(", "))));
        }
        if (!checkInstalledPlugins) {
            if (requiredVersion.isEmpty())
                unpinnedPlugins.append(id);
            continue;
        }
        if (!installedPlugins.contains(id)) {
            missingPlugins.append(id);
            continue;
        }
        const QVariant installed = installedPlugins.value(id);
        QString installedVersion;
        bool installedPresent = true;
        bool failed = false;
        if (installed.metaType().id() == QMetaType::QVariantMap) {
            const QVariantMap info = installed.toMap();
            installedVersion =
                    info.value(QStringLiteral("version")).toString().trimmed();
            const QString status =
                    info.value(QStringLiteral("status")).toString().trimmed();
            failed = status == QLatin1String("failed")
                    || info.value(QStringLiteral("available"), true).toBool() == false;
        } else if (installed.metaType().id() == QMetaType::Bool) {
            installedPresent = installed.toBool();
        } else {
            installedVersion = installed.toString().trimmed();
        }
        if (!installedPresent)
            missingPlugins.append(id);
        else if (failed)
            failedPlugins.append(id);
        if (requiredVersion.isEmpty()) {
            unpinnedPlugins.append(id);
            continue;
        }
        if (failed || !installedPresent)
            continue;
        if (installedVersion.isEmpty()) {
            if (!legacyInstalledProviders)
                versionUnknownPlugins.append(id);
            continue;
        }
        if (installedVersion != requiredVersion) {
            mismatchedPlugins.append(
                        QStringLiteral("%1（需要 %2，当前 %3）")
                            .arg(id, requiredVersion, installedVersion));
        }
    }
    if (checkInstalledPlugins) {
        if (!missingPlugins.isEmpty()) {
            addBlocker(QStringLiteral("dependencies.plugins.missing"),
                       QStringLiteral("目标工位缺少插件：%1")
                           .arg(missingPlugins.join(QStringLiteral(", "))));
        }
        if (!failedPlugins.isEmpty()) {
            addBlocker(QStringLiteral("dependencies.plugins.failed"),
                       QStringLiteral("目标工位插件加载失败：%1")
                           .arg(failedPlugins.join(QStringLiteral(", "))));
        }
        if (!versionUnknownPlugins.isEmpty()) {
            addBlocker(QStringLiteral("dependencies.plugins.versionUnknown"),
                       QStringLiteral("目标工位无法确认插件版本：%1")
                           .arg(versionUnknownPlugins.join(QStringLiteral(", "))));
        }
        if (!mismatchedPlugins.isEmpty()) {
            addBlocker(QStringLiteral("dependencies.plugins.version"),
                       QStringLiteral("目标工位插件版本不匹配：%1")
                           .arg(mismatchedPlugins.join(QStringLiteral("；"))));
        }
        if (!unpinnedPlugins.isEmpty()) {
            addWarning(QStringLiteral("dependencies.plugins.unpinned"),
                       QStringLiteral("部署包未锁定插件版本：%1")
                           .arg(unpinnedPlugins.join(QStringLiteral(", "))));
        }
        if (missingPlugins.isEmpty() && failedPlugins.isEmpty()
                && versionUnknownPlugins.isEmpty()
                && mismatchedPlugins.isEmpty()) {
            addPassed(QStringLiteral("dependencies.plugins"),
                      QStringLiteral("所需插件均已安装且版本满足要求"));
        }
    } else if (!pluginRequirements.isEmpty()) {
        addWarning(QStringLiteral("dependencies.plugins"),
                   QStringLiteral("需在目标工位核对插件及版本：%1")
                       .arg(requirementDescriptions.join(QStringLiteral(", "))));
        if (!unpinnedPlugins.isEmpty()) {
            addWarning(QStringLiteral("dependencies.plugins.unpinned"),
                       QStringLiteral("部署包未锁定插件版本：%1")
                           .arg(unpinnedPlugins.join(QStringLiteral(", "))));
        }
    }

    bool cameraRequirementsValid = true;
    for (const QVariant &value :
         dependencies.value(QStringLiteral("cameraRequirements")).toList()) {
        const QVariantMap camera = value.toMap();
        const QString name = camera.value(QStringLiteral("name")).toString();
        const QString providerId =
                camera.value(QStringLiteral("providerId")).toString();
        if (providerId.isEmpty()) {
            addBlocker(QStringLiteral("dependencies.cameras.providerMissing"),
                       QStringLiteral("相机 %1 缺少插件类型").arg(name));
            cameraRequirementsValid = false;
        }
    }
    if (cameraRequirementsValid) {
        const int cameraCount =
                dependencies.value(QStringLiteral("cameraRequirements")).toList().size();
        addPassed(QStringLiteral("dependencies.cameras"),
                  cameraCount > 0
                  ? QStringLiteral("%1 台逻辑相机依赖完整").arg(cameraCount)
                  : QStringLiteral("部署包未配置相机"));
    }

    bool scriptRequirementsValid = true;
    const QVariantList scriptRequirements =
            dependencies.value(QStringLiteral("scriptRequirements")).toList();
    for (const QVariant &value : scriptRequirements) {
        const QVariantMap script = value.toMap();
        if (script.value(QStringLiteral("inline")).toBool())
            continue;
        QString fileName =
                script.value(QStringLiteral("fileName")).toString().trimmed();
        fileName.remove(QRegularExpression(
                            QStringLiteral("(?:\\.js)+$"),
                            QRegularExpression::CaseInsensitiveOption));
        if (fileName.isEmpty())
            fileName = QStringLiteral("algo%1")
                    .arg(script.value(QStringLiteral("index")).toInt());
        const QString diskPath = runtimeBaseDirectory()
                + QStringLiteral("/Scripts/") + fileName + QStringLiteral(".js");
        if (!QFileInfo::exists(diskPath)) {
            addBlocker(QStringLiteral("dependencies.scripts.missing"),
                       QStringLiteral("脚本 %1.js 既无内嵌源码，也不存在于目标工位")
                           .arg(fileName));
            scriptRequirementsValid = false;
        }
    }
    if (scriptRequirementsValid) {
        addPassed(QStringLiteral("dependencies.scripts"),
                  scriptRequirements.isEmpty()
                  ? QStringLiteral("部署包未配置窗口脚本")
                  : QStringLiteral("%1 个窗口脚本依赖可解析")
                        .arg(scriptRequirements.size()));
    }

    bool calibrationValid = true;
    const QVariantList calibrationRequirements =
            dependencies.value(QStringLiteral("calibrationRequirements")).toList();
    QSet<QString> calibrationNames;
    QStringList legacyCalibrationNames;
    for (const QVariant &value : calibrationRequirements) {
        const QVariantMap profile = value.toMap();
        const QString name = profile.value(QStringLiteral("name")).toString();
        if (name.isEmpty() || calibrationNames.contains(name)) {
            addBlocker(QStringLiteral("dependencies.calibration.invalid"),
                       name.isEmpty()
                       ? QStringLiteral("标定配置存在空名称")
                       : QStringLiteral("标定配置名称重复：%1").arg(name));
            calibrationValid = false;
            continue;
        }
        calibrationNames.insert(name);
        if (profile.value(QStringLiteral("deviceFingerprint")).toString().isEmpty()
                || profile.value(QStringLiteral("calibrationVersion"))
                       .toString().isEmpty()) {
            legacyCalibrationNames.append(name);
        }
    }
    if (calibrationValid) {
        addPassed(QStringLiteral("dependencies.calibration"),
                  calibrationRequirements.isEmpty()
                  ? QStringLiteral("部署包未绑定标定方案")
                  : QStringLiteral("%1 个标定方案依赖完整")
                        .arg(calibrationRequirements.size()));
    }
    legacyCalibrationNames.removeDuplicates();
    if (!legacyCalibrationNames.isEmpty()) {
        addWarning(QStringLiteral("dependencies.calibration.legacy"),
                   QStringLiteral("部署包内标定缺少设备指纹或版本，导入后需重新核验：%1")
                       .arg(legacyCalibrationNames.join(QStringLiteral(", "))));
    }

    QSet<QString> packagedAssetPaths;
    for (const QJsonValue &value : assets) {
        const QJsonObject asset = value.toObject();
        packagedAssetPaths.insert(
                    asset.value(QStringLiteral("originalPath")).toString());
        packagedAssetPaths.insert(
                    asset.value(QStringLiteral("resolvedPath")).toString());
    }
    const QVariantList assetReferences =
            dependencies.value(QStringLiteral("assetReferences")).toList();
    QStringList unpackagedAssets;
    for (const QVariant &value : assetReferences) {
        const QVariantMap reference = value.toMap();
        const QString declared = reference.value(QStringLiteral("path")).toString();
        const QString resolved =
                reference.value(QStringLiteral("resolvedPath")).toString();
        if (!packagedAssetPaths.contains(declared)
                && !packagedAssetPaths.contains(resolved)) {
            unpackagedAssets.append(
                        reference.value(QStringLiteral("fieldPath")).toString());
        }
    }
    if (!unpackagedAssets.isEmpty()) {
        addBlocker(QStringLiteral("dependencies.assets.unpackaged"),
                   QStringLiteral("部署包缺少配置引用的附件：%1")
                       .arg(unpackagedAssets.join(QStringLiteral(", "))));
    } else if (!assetReferences.isEmpty()) {
        addPassed(QStringLiteral("dependencies.assets"),
                  QStringLiteral("%1 处附件引用均已打包")
                      .arg(assetReferences.size()));
    }

    const QVariantList siteRequirements =
            package.value(QStringLiteral("siteRequirements")).toArray().toVariantList();
    QVariantList credentialRequirements =
            package.value(QStringLiteral("credentialRequirements")).toArray().toVariantList();
    enrichCredentialRequirements(
            recipe.value(QStringLiteral("configuration")).toObject().toVariantMap(),
            &credentialRequirements);
    if (!siteRequirements.isEmpty()) {
        addWarning(QStringLiteral("site.bindings"),
                   QStringLiteral("有 %1 个连接的现场端点需单独配置")
                       .arg(siteRequirements.size()));
    }
    if (!credentialRequirements.isEmpty()) {
        addWarning(QStringLiteral("credentials.localOnly"),
                   QStringLiteral("有 %1 项凭据未随包导出，需在目标工位配置")
                       .arg(credentialRequirements.size()));
    }

    const bool ok = blockers.isEmpty();
    setLastError(ok ? QString()
                    : blockers.first().toMap().value(QStringLiteral("message")).toString());
    return {
        {QStringLiteral("ok"), ok},
        {QStringLiteral("path"), path},
        {QStringLiteral("packageId"),
         package.value(QStringLiteral("packageId")).toString()},
        {QStringLiteral("createdAt"),
         package.value(QStringLiteral("createdAt")).toString()},
        {QStringLiteral("createdBy"),
         package.value(QStringLiteral("createdBy")).toString()},
        {QStringLiteral("recipeId"),
         recipe.value(QStringLiteral("id")).toString()},
        {QStringLiteral("name"),
         recipe.value(QStringLiteral("name")).toString()},
        {QStringLiteral("version"),
         package.value(QStringLiteral("sourceReleaseVersion")).toInt()},
        {QStringLiteral("packageSchemaVersion"), packageSchemaVersion},
        {QStringLiteral("checksum"), actualRecipeChecksum},
        {QStringLiteral("assetCount"), assets.size()},
        {QStringLiteral("dependencies"), dependencies},
        {QStringLiteral("pluginRequirements"), pluginRequirements},
        {QStringLiteral("checkedInstalledPlugins"), checkInstalledPlugins},
        {QStringLiteral("checkedRuntimeEnvironment"), !runtimeEnvironment.isEmpty()},
        {QStringLiteral("runtimeRequirements"), runtimeRequirements},
        {QStringLiteral("runtimeRequirementCount"), runtimeRequirements.size()},
        {QStringLiteral("runtimeRequirementPassedCount"),
         runtimeRequirementEvaluation.value(QStringLiteral("passedCount")).toInt()},
        {QStringLiteral("siteRequirements"), siteRequirements},
        {QStringLiteral("credentialRequirements"), credentialRequirements},
        {QStringLiteral("checks"), checks},
        {QStringLiteral("blockers"), blockers},
        {QStringLiteral("warnings"), warnings},
        {QStringLiteral("error"), ok ? QString() : lastError()}
    };
}

QVariantMap ApplicationRecipeManager::importDeploymentPackage(
        const QString &path, const QStringList &installedProviders,
        const QVariantMap &siteBindings)
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("导入部署包"))) {
        setLastError(QStringLiteral("当前用户无权导入部署包"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QVariantMap installedPlugins;
    for (const QString &provider : installedProviders)
        installedPlugins.insert(provider, QString());
    const QVariantMap report =
            inspectDeploymentPackageInternal(path, installedPlugins, true);
    return importDeploymentPackageInternal(path, report, siteBindings);
}

QVariantMap ApplicationRecipeManager::importDeploymentPackageDetailed(
        const QString &path, const QVariantMap &installedPlugins,
        const QVariantMap &siteBindings)
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("导入部署包"))) {
        setLastError(QStringLiteral("当前用户无权导入部署包"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QVariantMap report =
            inspectDeploymentPackageInternal(path, installedPlugins, false);
    return importDeploymentPackageInternal(path, report, siteBindings);
}

QVariantMap ApplicationRecipeManager::importDeploymentPackageWithRuntime(
        const QString &path, const QVariantMap &installedPlugins,
        const QVariantMap &siteBindings,
        const QVariantMap &runtimeEnvironment,
        const QStringList &confirmedRequirementIds)
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("导入部署包"))) {
        setLastError(QStringLiteral("当前用户无权导入部署包"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QVariantMap report =
            inspectDeploymentPackageInternal(
                path, installedPlugins, false, runtimeEnvironment,
                confirmedRequirementIds);
    return importDeploymentPackageInternal(path, report, siteBindings);
}

QVariantMap ApplicationRecipeManager::importDeploymentPackageInternal(
        const QString &path, const QVariantMap &report,
        const QVariantMap &siteBindings)
{
    if (!report.value(QStringLiteral("ok")).toBool()) {
        const QString error =
                report.value(QStringLiteral("error")).toString().isEmpty()
                ? lastError() : report.value(QStringLiteral("error")).toString();
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), error},
                {QStringLiteral("inspection"), report}};
    }
    const QJsonObject package = readObject(path);
    const QJsonObject packageRecipe = package.value(QStringLiteral("recipe")).toObject();
    const QJsonArray assets = package.value(QStringLiteral("assets")).toArray();

    QMap<QString, QString> replacements;
    int restoredAssets = 0;
    for (const QJsonValue &value : assets) {
        const QJsonObject asset = value.toObject();
        const QByteArray bytes = QByteArray::fromBase64(
            asset.value(QStringLiteral("dataBase64")).toString().toLatin1());
        const QString checksum = sha256Hex(bytes);
        QString safeName = QFileInfo(
            asset.value(QStringLiteral("fileName")).toString()).fileName();
        if (safeName.isEmpty())
            safeName = QStringLiteral("asset.bin");
        const QString target = runtimeBaseDirectory()
                + QStringLiteral("/DeploymentAssets/") + checksum
                + QLatin1Char('/') + safeName;
        QString writeError;
        QSaveFile file(target);
        if (!QDir().mkpath(QFileInfo(target).absolutePath())
                || !file.open(QIODevice::WriteOnly)
                || file.write(bytes) != bytes.size()
                || !file.commit()) {
            setLastError(QStringLiteral("附件恢复失败：%1").arg(writeError.isEmpty()
                                                          ? file.errorString()
                                                          : writeError));
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()},
                    {QStringLiteral("inspection"), report}};
        }
        QFile::setPermissions(target, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        replacements.insert(asset.value(QStringLiteral("originalPath")).toString(), target);
        replacements.insert(asset.value(QStringLiteral("resolvedPath")).toString(), target);
        ++restoredAssets;
    }

    QVariantMap configuration =
            packageRecipe.value(QStringLiteral("configuration")).toObject().toVariantMap();
    const bool hasDeploymentRequirements =
            configuration.contains(QStringLiteral("deploymentRequirements"));
    const QVariant deploymentRequirements =
            configuration.value(QStringLiteral("deploymentRequirements"));
    configuration = replaceAssetPaths(configuration, replacements).toMap();
    if (hasDeploymentRequirements) {
        configuration.insert(QStringLiteral("deploymentRequirements"),
                             deploymentRequirements);
    }
    const QMap<QString, QSet<QString>> requiredFields =
            requiredDeploymentBindings(configuration, report);
    QStringList missingSiteBindings;
    configuration = mergeSiteBindings(configuration, m_storageDirectory,
                                      siteBindings, requiredFields,
                                      &missingSiteBindings);
    QVariantMap normalizedConfiguration;
    QVariantMap productionRecord;
    QString recordError;
    if (!normalizeProductionRecordConfiguration(
                configuration, &normalizedConfiguration, &productionRecord,
                nullptr, &recordError)) {
        setLastError(recordError);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()},
                {QStringLiteral("inspection"), report}};
    }
    configuration = normalizedConfiguration;

    const QString recipeId = QUuid::createUuid().toString(QUuid::WithoutBraces);
    const QString name = uniqueRecipeName(
        recipes(), packageRecipe.value(QStringLiteral("name")).toString(),
        QStringLiteral(" (部署)"));
    const QString now = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    QJsonObject imported;
    imported.insert(QStringLiteral("schemaVersion"), kRecipeSchemaVersion);
    imported.insert(QStringLiteral("recipeType"), kRecipeType);
    imported.insert(QStringLiteral("id"), recipeId);
    imported.insert(QStringLiteral("name"), name);
    imported.insert(QStringLiteral("productCode"),
                    packageRecipe.value(QStringLiteral("productCode")));
    imported.insert(QStringLiteral("description"),
                    packageRecipe.value(QStringLiteral("description")));
    imported.insert(QStringLiteral("status"), QStringLiteral("draft"));
    imported.insert(QStringLiteral("version"), 0);
    imported.insert(QStringLiteral("publishedVersion"), 0);
    imported.insert(QStringLiteral("hasUnpublishedChanges"), false);
    imported.insert(QStringLiteral("createdAt"), now);
    imported.insert(QStringLiteral("updatedAt"), now);
    imported.insert(QStringLiteral("configuration"),
                    QJsonObject::fromVariantMap(configuration));
    imported.insert(QStringLiteral("deploymentSource"), QJsonObject{
        {QStringLiteral("packageId"),
         package.value(QStringLiteral("packageId")).toString()},
        {QStringLiteral("sourceRecipeId"),
         package.value(QStringLiteral("sourceRecipeId")).toString()},
        {QStringLiteral("sourceReleaseVersion"),
         package.value(QStringLiteral("sourceReleaseVersion")).toInt()},
        {QStringLiteral("recipeChecksum"),
         package.value(QStringLiteral("checksum")).toObject()
             .value(QStringLiteral("recipe")).toString()}
    });

    const ConnectionDescriptorLookup descriptorLookup(m_connectionManager);
    const QVariantMap preflight = preflightRecipeObject(imported, descriptorLookup);
    QString writeError;
    if (!writeJsonObject(filePathForId(recipeId), imported, &writeError)) {
        setLastError(QStringLiteral("写入导入配方失败：%1").arg(writeError));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()},
                {QStringLiteral("inspection"), report}};
    }
    persistSiteBindings(m_storageDirectory, configuration, descriptorLookup);
    setLastError(QString());
    refresh();
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("recipeId"), recipeId},
        {QStringLiteral("name"), name},
        {QStringLiteral("sourceVersion"),
         package.value(QStringLiteral("sourceReleaseVersion")).toInt()},
        {QStringLiteral("packageId"),
         package.value(QStringLiteral("packageId")).toString()},
        {QStringLiteral("assetsRestored"), restoredAssets},
        {QStringLiteral("missingSiteBindings"), missingSiteBindings},
        {QStringLiteral("warnings"), report.value(QStringLiteral("warnings"))},
        {QStringLiteral("preflight"), preflight},
        {QStringLiteral("inspection"), report}
    };
}

namespace {
struct BindingPreviewEvaluation
{
    bool ok{true};
    bool ready{false};
    QString error;
    QString code;
    QVariantMap inspection;
    QString packageChecksum;
    QString packageId;
    QByteArray packageBytes;
    QJsonObject package;
    QJsonObject packageRecipe;
    SiteBindingPlan plan;
    QVariantList blockers;
    QVariantList warnings;
};

BindingPreviewEvaluation evaluateDeploymentBindings(
        const QString &path, const QByteArray &bytes,
        const QVariantMap &inspection, const QString &storageDirectory,
        const ConnectionDescriptorLookup &lookup, const QString &profileId,
        const QVariantMap &manualBindings)
{
    BindingPreviewEvaluation evaluation;
    evaluation.inspection = inspection;
    evaluation.inspection.insert(QStringLiteral("path"), path);
    evaluation.packageChecksum = sha256Hex(bytes);
    evaluation.packageBytes = bytes;
    evaluation.packageId = inspection.value(QStringLiteral("packageId")).toString();

    QJsonParseError parseError{};
    const QJsonDocument document = QJsonDocument::fromJson(bytes, &parseError);
    if (parseError.error == QJsonParseError::NoError && document.isObject())
        evaluation.package = document.object();
    if (evaluation.packageId.isEmpty()) {
        evaluation.packageId =
                evaluation.package.value(QStringLiteral("packageId")).toString();
    }
    evaluation.packageRecipe =
            evaluation.package.value(QStringLiteral("recipe")).toObject();

    const QVariantList inspectionBlockers =
            inspection.value(QStringLiteral("blockers")).toList();
    const QVariantList inspectionWarnings =
            inspection.value(QStringLiteral("warnings")).toList();
    if (parseError.error != QJsonParseError::NoError || !document.isObject()
            || hasFatalPackageBlocker(inspectionBlockers)) {
        evaluation.ok = false;
        evaluation.ready = false;
        evaluation.code = QStringLiteral("package_invalid");
        evaluation.error =
                inspection.value(QStringLiteral("error")).toString().isEmpty()
                ? QStringLiteral("部署包无效，无法预览现场绑定")
                : inspection.value(QStringLiteral("error")).toString();
        evaluation.blockers = inspectionBlockers;
        evaluation.warnings = inspectionWarnings;
        return evaluation;
    }

    evaluation.plan = buildSiteBindingPlan(
        evaluation.package, storageDirectory, lookup, profileId, manualBindings);
    if (!evaluation.plan.ok) {
        evaluation.ok = false;
        evaluation.ready = false;
        evaluation.code = evaluation.plan.code;
        evaluation.error = evaluation.plan.error;
        evaluation.blockers = inspectionBlockers;
        evaluation.warnings = inspectionWarnings;
        return evaluation;
    }

    QVariantList validationBlockers;
    buildBoundConfiguration(
        evaluation.packageRecipe.value(QStringLiteral("configuration"))
            .toObject().toVariantMap(),
        evaluation.plan, lookup, &validationBlockers);
    evaluation.blockers = inspectionBlockers;
    evaluation.blockers.append(evaluation.plan.blockers);
    evaluation.blockers.append(validationBlockers);
    evaluation.warnings = inspectionWarnings;
    evaluation.warnings.append(evaluation.plan.warnings);
    evaluation.ready = evaluation.blockers.isEmpty();
    evaluation.ok = true;
    evaluation.error =
            evaluation.ready
            ? QString()
            : evaluation.blockers.first().toMap()
                  .value(QStringLiteral("message")).toString();
    return evaluation;
}
}

QVariantMap ApplicationRecipeManager::listSiteBindingProfiles()
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("查看现场绑定配置档"))) {
        setLastError(QStringLiteral("当前用户无权查看现场绑定配置档"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("permission")},
                {QStringLiteral("error"), lastError()},
                {QStringLiteral("profiles"), QVariantList{}}};
    }
    SiteBindingProfileStore store(m_storageDirectory);
    const ConnectionDescriptorLookup lookup(m_connectionManager);
    const QVariantMap result = store.listProfiles(
        [&lookup](const QString &type) { return lookup.descriptor(type); });
    setLastError(result.value(QStringLiteral("ok")).toBool()
                         ? QString()
                         : result.value(QStringLiteral("error")).toString());
    return result;
}

QVariantMap ApplicationRecipeManager::siteBindingProfile(const QString &id)
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("查看现场绑定配置档"))) {
        setLastError(QStringLiteral("当前用户无权查看现场绑定配置档"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("permission")},
                {QStringLiteral("error"), lastError()}};
    }
    SiteBindingProfileStore store(m_storageDirectory);
    const ConnectionDescriptorLookup lookup(m_connectionManager);
    const QVariantMap result = store.profileById(
        id, [&lookup](const QString &type) { return lookup.descriptor(type); });
    setLastError(result.value(QStringLiteral("ok")).toBool()
                         ? QString()
                         : result.value(QStringLiteral("error")).toString());
    return result;
}

QVariantMap ApplicationRecipeManager::saveSiteBindingProfile(
        const QVariantMap &profile, const QString &expectedRevision)
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("保存现场绑定配置档"))) {
        setLastError(QStringLiteral("当前用户无权保存现场绑定配置档"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("permission")},
                {QStringLiteral("error"), lastError()}};
    }
    SiteBindingProfileStore store(m_storageDirectory);
    const ConnectionDescriptorLookup lookup(m_connectionManager);
    const QVariantMap result = store.saveProfile(
        profile, expectedRevision,
        [&lookup](const QString &type) { return lookup.descriptor(type); });
    const bool ok = result.value(QStringLiteral("ok")).toBool();
    setLastError(ok ? QString() : result.value(QStringLiteral("error")).toString());
    if (ok) {
        const QVariantMap saved = result.value(QStringLiteral("profile")).toMap();
        if (AuthManager *auth = AuthManager::instance()) {
            auth->auditAccess(
                QStringLiteral("siteBindingProfile.save"),
                QStringLiteral("recipe.edit"),
                QStringLiteral("id=%1;bindings=%2;status=saved")
                    .arg(saved.value(QStringLiteral("id")).toString())
                    .arg(saved.value(QStringLiteral("bindings")).toList().size()));
        }
    }
    return result;
}

QVariantMap ApplicationRecipeManager::removeSiteBindingProfile(
        const QString &id, const QString &expectedRevision)
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("删除现场绑定配置档"))) {
        setLastError(QStringLiteral("当前用户无权删除现场绑定配置档"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("permission")},
                {QStringLiteral("error"), lastError()}};
    }
    SiteBindingProfileStore store(m_storageDirectory);
    const QVariantMap result = store.removeProfile(id, expectedRevision);
    const bool ok = result.value(QStringLiteral("ok")).toBool();
    setLastError(ok ? QString() : result.value(QStringLiteral("error")).toString());
    if (ok) {
        if (AuthManager *auth = AuthManager::instance()) {
            auth->auditAccess(
                QStringLiteral("siteBindingProfile.remove"),
                QStringLiteral("recipe.edit"),
                QStringLiteral("id=%1;status=removed").arg(id.trimmed()));
        }
    }
    return result;
}

QVariantMap ApplicationRecipeManager::previewDeploymentBindings(
        const QString &path, const QVariantMap &installedPlugins,
        const QString &profileId, const QVariantMap &manualBindings,
        const QVariantMap &runtimeEnvironment,
        const QStringList &confirmedRequirementIds)
{
    const QString normalizedProfileId = profileId.trimmed();
    auto baseFailure = [&](const QString &code, const QString &error) {
        QVariantMap result{
            {QStringLiteral("ok"), false},
            {QStringLiteral("ready"), false},
            {QStringLiteral("code"), code},
            {QStringLiteral("error"), error},
            {QStringLiteral("inspection"), QVariantMap{}},
            {QStringLiteral("packageChecksum"), QString()},
            {QStringLiteral("packageId"), QString()},
            {QStringLiteral("profileId"), normalizedProfileId},
            {QStringLiteral("profileRevision"), QString()},
            {QStringLiteral("profileLabel"), QString()},
            {QStringLiteral("rows"), QVariantList{}},
            {QStringLiteral("blockers"), QVariantList{}},
            {QStringLiteral("warnings"), QVariantList{}}
        };
        setLastError(error);
        return result;
    };
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("预览部署包现场绑定"))) {
        return baseFailure(QStringLiteral("permission"),
                           QStringLiteral("当前用户无权预览部署包现场绑定"));
    }

    QByteArray bytes;
    QString readError;
    if (!readFileBytes(path, &bytes, &readError)) {
        return baseFailure(QStringLiteral("package_unreadable"),
                           QStringLiteral("无法读取部署包：%1").arg(readError));
    }

    QTemporaryFile tempFile(
        QDir::tempPath() + QStringLiteral("/mv-deploy-inspect-XXXXXX"));
    QString inspectPath = path;
    if (tempFile.open()) {
        tempFile.write(bytes);
        tempFile.flush();
        inspectPath = tempFile.fileName();
    }
    QVariantMap inspection = inspectDeploymentPackageInternal(
        inspectPath, installedPlugins, false, runtimeEnvironment,
        confirmedRequirementIds);
    inspection.insert(QStringLiteral("path"), path);

    const ConnectionDescriptorLookup lookup(m_connectionManager);
    const BindingPreviewEvaluation evaluation =
            evaluateDeploymentBindings(
                path, bytes, inspection, m_storageDirectory, lookup,
                normalizedProfileId, manualBindings);

    QVariantMap result{
        {QStringLiteral("ok"), evaluation.ok},
        {QStringLiteral("ready"), evaluation.ready},
        {QStringLiteral("code"), evaluation.code},
        {QStringLiteral("error"), evaluation.error},
        {QStringLiteral("inspection"), evaluation.inspection},
        {QStringLiteral("packageChecksum"), evaluation.packageChecksum},
        {QStringLiteral("packageId"), evaluation.packageId},
        {QStringLiteral("profileId"), normalizedProfileId},
        {QStringLiteral("profileRevision"), evaluation.plan.profileRevision},
        {QStringLiteral("profileLabel"), evaluation.plan.profileLabel},
        {QStringLiteral("rows"), evaluation.plan.rows},
        {QStringLiteral("blockers"), evaluation.blockers},
        {QStringLiteral("warnings"), evaluation.warnings},
        {QStringLiteral("matchedCount"), evaluation.plan.matchedCount},
        {QStringLiteral("manualCount"), evaluation.plan.manualCount},
        {QStringLiteral("applications"), evaluation.plan.applications}
    };
    setLastError(evaluation.ok && evaluation.ready
                         ? QString() : evaluation.error);
    if (evaluation.ok) {
        if (AuthManager *auth = AuthManager::instance()) {
            auth->auditAccess(
                QStringLiteral("deployment.previewWithProfile"),
                QStringLiteral("recipe.edit"),
                QStringLiteral("profileId=%1;packageId=%2;rows=%3;matched=%4;manual=%5;blockers=%6")
                    .arg(normalizedProfileId, evaluation.packageId)
                    .arg(evaluation.plan.rows.size())
                    .arg(evaluation.plan.matchedCount)
                    .arg(evaluation.plan.manualCount)
                    .arg(evaluation.blockers.size()));
        }
    }
    return result;
}

QVariantMap ApplicationRecipeManager::importDeploymentWithProfile(
        const QString &path, const QVariantMap &installedPlugins,
        const QString &profileId, const QVariantMap &manualBindings,
        const QVariantMap &runtimeEnvironment,
        const QStringList &confirmedRequirementIds,
        const QString &expectedPackageChecksum,
        const QString &expectedProfileRevision)
{
    auto failureResult = [this](const QString &code, const QString &error,
                                const QVariantMap &extra = {}) {
        setLastError(error);
        QVariantMap result{
            {QStringLiteral("ok"), false},
            {QStringLiteral("code"), code},
            {QStringLiteral("error"), error}
        };
        for (auto it = extra.cbegin(); it != extra.cend(); ++it)
            result.insert(it.key(), it.value());
        return result;
    };
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("按现场绑定配置档导入部署包"))) {
        return failureResult(QStringLiteral("permission"),
                             QStringLiteral("当前用户无权导入部署包"));
    }

    QByteArray bytes;
    QString readError;
    if (!readFileBytes(path, &bytes, &readError)) {
        return failureResult(QStringLiteral("package_unreadable"),
                             QStringLiteral("无法读取部署包：%1").arg(readError));
    }
    const QString packageChecksum = sha256Hex(bytes);
    const QString expectedChecksum = expectedPackageChecksum.trimmed();
    if (expectedChecksum.isEmpty()) {
        return failureResult(
            QStringLiteral("package_changed"),
            QStringLiteral("缺少部署包校验和确认令牌，请先预览现场绑定"));
    }
    if (expectedChecksum != packageChecksum) {
        return failureResult(
            QStringLiteral("package_changed"),
            QStringLiteral("部署包在预览后已发生变化，请重新预览"));
    }

    const QString normalizedProfileId = profileId.trimmed();
    const QString expectedRevision = expectedProfileRevision.trimmed();
    QString profileRevision;
    if (!normalizedProfileId.isEmpty()) {
        SiteBindingProfileStore store(m_storageDirectory);
        const QVariantMap raw = store.rawProfile(normalizedProfileId);
        if (!raw.value(QStringLiteral("ok")).toBool()) {
            return failureResult(raw.value(QStringLiteral("code")).toString(),
                                 raw.value(QStringLiteral("error")).toString());
        }
        profileRevision = raw.value(QStringLiteral("revision")).toString();
        if (expectedRevision.isEmpty() || expectedRevision != profileRevision) {
            return failureResult(
                QStringLiteral("profile_changed"),
                QStringLiteral("现场绑定配置档在预览后已发生变化，请重新预览"),
                {{QStringLiteral("currentRevision"), profileRevision}});
        }
    } else if (!expectedRevision.isEmpty()) {
        return failureResult(
            QStringLiteral("profile_changed"),
            QStringLiteral("未选择现场绑定配置档，但提供了修订号"));
    }

    QTemporaryFile tempFile(
        QDir::tempPath() + QStringLiteral("/mv-deploy-inspect-XXXXXX"));
    QString inspectPath = path;
    if (tempFile.open()) {
        tempFile.write(bytes);
        tempFile.flush();
        inspectPath = tempFile.fileName();
    }
    QVariantMap inspection = inspectDeploymentPackageInternal(
        inspectPath, installedPlugins, false, runtimeEnvironment,
        confirmedRequirementIds);
    inspection.insert(QStringLiteral("path"), path);

    const ConnectionDescriptorLookup lookup(m_connectionManager);
    const BindingPreviewEvaluation evaluation =
            evaluateDeploymentBindings(
                path, bytes, inspection, m_storageDirectory, lookup,
                normalizedProfileId, manualBindings);
    QVariantMap context{
        {QStringLiteral("inspection"), evaluation.inspection},
        {QStringLiteral("packageChecksum"), packageChecksum},
        {QStringLiteral("packageId"), evaluation.packageId},
        {QStringLiteral("profileId"), normalizedProfileId},
        {QStringLiteral("profileRevision"), profileRevision},
        {QStringLiteral("profileLabel"), evaluation.plan.profileLabel},
        {QStringLiteral("rows"), evaluation.plan.rows},
        {QStringLiteral("blockers"), evaluation.blockers},
        {QStringLiteral("warnings"), evaluation.warnings}
    };
    if (!evaluation.ok) {
        return failureResult(evaluation.code, evaluation.error, context);
    }
    if (!evaluation.ready) {
        return failureResult(
            QStringLiteral("not_ready"),
            evaluation.error.isEmpty()
                ? QStringLiteral("现场绑定尚未满足导入条件")
                : evaluation.error,
            context);
    }

    const QJsonObject package = evaluation.package;
    const QJsonObject packageRecipe = evaluation.packageRecipe;
    QVariantMap configuration =
            packageRecipe.value(QStringLiteral("configuration"))
                .toObject().toVariantMap();
    QVariantList validationBlockers;
    QVariantMap mergedConfiguration =
            buildBoundConfiguration(configuration, evaluation.plan, lookup,
                                    &validationBlockers);
    if (!validationBlockers.isEmpty()) {
        const QString error = validationBlockers.first().toMap()
                .value(QStringLiteral("message")).toString();
        context.insert(QStringLiteral("blockers"),
                       [&]() {
                           QVariantList list = evaluation.blockers;
                           list.append(validationBlockers);
                           return list;
                       }());
        return failureResult(QStringLiteral("not_ready"), error, context);
    }

    const QJsonArray assets = package.value(QStringLiteral("assets")).toArray();
    QMap<QString, QString> replacements;
    int restoredAssets = 0;
    for (const QJsonValue &value : assets) {
        const QJsonObject asset = value.toObject();
        const QByteArray assetBytes = QByteArray::fromBase64(
            asset.value(QStringLiteral("dataBase64")).toString().toLatin1());
        const QString checksum = sha256Hex(assetBytes);
        QString safeName = QFileInfo(
            asset.value(QStringLiteral("fileName")).toString()).fileName();
        if (safeName.isEmpty())
            safeName = QStringLiteral("asset.bin");
        const QString target = runtimeBaseDirectory()
                + QStringLiteral("/DeploymentAssets/") + checksum
                + QLatin1Char('/') + safeName;
        QSaveFile file(target);
        if (!QDir().mkpath(QFileInfo(target).absolutePath())
                || !file.open(QIODevice::WriteOnly)
                || file.write(assetBytes) != assetBytes.size()
                || !file.commit()) {
            return failureResult(
                QStringLiteral("asset_restore_failed"),
                QStringLiteral("附件恢复失败：%1").arg(file.errorString()),
                context);
        }
        QFile::setPermissions(
            target, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        replacements.insert(
            asset.value(QStringLiteral("originalPath")).toString(), target);
        replacements.insert(
            asset.value(QStringLiteral("resolvedPath")).toString(), target);
        ++restoredAssets;
    }

    const bool hasDeploymentRequirements =
            mergedConfiguration.contains(QStringLiteral("deploymentRequirements"));
    const QVariant deploymentRequirements =
            mergedConfiguration.value(QStringLiteral("deploymentRequirements"));
    mergedConfiguration =
            replaceAssetPaths(mergedConfiguration, replacements).toMap();
    if (hasDeploymentRequirements) {
        mergedConfiguration.insert(QStringLiteral("deploymentRequirements"),
                                   deploymentRequirements);
    }

    // 新流程绝不把凭据写入任何磁盘文件（包括草稿配方与 site-connections.json）。
    QVariantMap persistConfiguration =
            stripDeclaredSecretConnectionFields(mergedConfiguration, lookup);
    QVariantMap normalizedConfiguration;
    QVariantMap productionRecord;
    QString recordError;
    if (!normalizeProductionRecordConfiguration(
                persistConfiguration, &normalizedConfiguration,
                &productionRecord, nullptr, &recordError)) {
        return failureResult(QStringLiteral("invalid"), recordError, context);
    }
    persistConfiguration = normalizedConfiguration;

    const QString recipeId = QUuid::createUuid().toString(QUuid::WithoutBraces);
    const QString name = uniqueRecipeName(
        recipes(), packageRecipe.value(QStringLiteral("name")).toString(),
        QStringLiteral(" (部署)"));
    const QString now = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    QJsonObject imported;
    imported.insert(QStringLiteral("schemaVersion"), kRecipeSchemaVersion);
    imported.insert(QStringLiteral("recipeType"), kRecipeType);
    imported.insert(QStringLiteral("id"), recipeId);
    imported.insert(QStringLiteral("name"), name);
    imported.insert(QStringLiteral("productCode"),
                    packageRecipe.value(QStringLiteral("productCode")));
    imported.insert(QStringLiteral("description"),
                    packageRecipe.value(QStringLiteral("description")));
    imported.insert(QStringLiteral("status"), QStringLiteral("draft"));
    imported.insert(QStringLiteral("version"), 0);
    imported.insert(QStringLiteral("publishedVersion"), 0);
    imported.insert(QStringLiteral("hasUnpublishedChanges"), false);
    imported.insert(QStringLiteral("createdAt"), now);
    imported.insert(QStringLiteral("updatedAt"), now);
    imported.insert(QStringLiteral("configuration"),
                    QJsonObject::fromVariantMap(persistConfiguration));
    imported.insert(QStringLiteral("deploymentSource"), QJsonObject{
        {QStringLiteral("packageId"),
         package.value(QStringLiteral("packageId")).toString()},
        {QStringLiteral("sourceRecipeId"),
         package.value(QStringLiteral("sourceRecipeId")).toString()},
        {QStringLiteral("sourceReleaseVersion"),
         package.value(QStringLiteral("sourceReleaseVersion")).toInt()},
        {QStringLiteral("recipeChecksum"),
         package.value(QStringLiteral("checksum")).toObject()
             .value(QStringLiteral("recipe")).toString()},
        {QStringLiteral("packageChecksum"), packageChecksum},
        {QStringLiteral("siteBindingProfileId"), normalizedProfileId},
        {QStringLiteral("siteBindingProfileRevision"), profileRevision}
    });

    const QVariantMap preflight =
            preflightRecipeObject(imported, lookup);
    QString writeError;
    if (!writeJsonObject(filePathForId(recipeId), imported, &writeError)) {
        return failureResult(
            QStringLiteral("io"),
            QStringLiteral("写入导入配方失败：%1").arg(writeError), context);
    }
    setLastError(QString());
    refresh();
    if (AuthManager *auth = AuthManager::instance()) {
        auth->auditAccess(
            QStringLiteral("deployment.import.byProfile"),
            QStringLiteral("recipe.edit"),
            QStringLiteral("profileId=%1;packageId=%2;recipeId=%3;matched=%4;manual=%5")
                .arg(normalizedProfileId, evaluation.packageId, recipeId)
                .arg(evaluation.plan.matchedCount)
                .arg(evaluation.plan.manualCount));
    }

    QVariantMap bindingPlan{
        {QStringLiteral("profileId"), normalizedProfileId},
        {QStringLiteral("profileRevision"), profileRevision},
        {QStringLiteral("profileLabel"), evaluation.plan.profileLabel},
        {QStringLiteral("packageChecksum"), packageChecksum},
        {QStringLiteral("matchedCount"), evaluation.plan.matchedCount},
        {QStringLiteral("manualCount"), evaluation.plan.manualCount},
        {QStringLiteral("rows"), evaluation.plan.rows},
        {QStringLiteral("applied"), evaluation.plan.applications},
        {QStringLiteral("secretsPersisted"), false}
    };
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("error"), QString()},
        {QStringLiteral("recipeId"), recipeId},
        {QStringLiteral("name"), name},
        {QStringLiteral("sourceVersion"),
         package.value(QStringLiteral("sourceReleaseVersion")).toInt()},
        {QStringLiteral("packageId"),
         package.value(QStringLiteral("packageId")).toString()},
        {QStringLiteral("profileId"), normalizedProfileId},
        {QStringLiteral("profileRevision"), profileRevision},
        {QStringLiteral("packageChecksum"), packageChecksum},
        {QStringLiteral("assetsRestored"), restoredAssets},
        {QStringLiteral("missingSiteBindings"), QStringList{}},
        {QStringLiteral("warnings"), evaluation.warnings},
        {QStringLiteral("preflight"), preflight},
        {QStringLiteral("inspection"), evaluation.inspection},
        {QStringLiteral("rows"), evaluation.plan.rows},
        {QStringLiteral("bindingPlan"), bindingPlan}
    };
}

QVariantMap ApplicationRecipeManager::backupInstallation(const QString &path)
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("备份工位配方配置"))) {
        setLastError(QStringLiteral("当前用户无权备份工位配置"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    if (path.trimmed().isEmpty()) {
        setLastError(QStringLiteral("备份文件路径为空"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }

    QVariantList backupRecipes;
    QVariantList backupReleases;
    const QFileInfoList files = QDir(m_storageDirectory).entryInfoList(
        {QStringLiteral("*.json")}, QDir::Files, QDir::Name);
    for (const QFileInfo &file : files) {
        if (file.fileName() == QLatin1String("site-connections.json"))
            continue;
        const QJsonObject object = readObject(file.absoluteFilePath());
        if (object.value(QStringLiteral("recipeType")).toString() != kRecipeType)
            continue;
        const QString id = object.value(QStringLiteral("id"))
                               .toString(file.completeBaseName());
        backupRecipes.append(object.toVariantMap());
        const QFileInfoList releases = QDir(releaseDirectory(id)).entryInfoList(
            {QStringLiteral("v*.json")}, QDir::Files, QDir::Name);
        for (const QFileInfo &releaseFile : releases) {
            const QJsonObject release = readObject(releaseFile.absoluteFilePath());
            if (release.value(QStringLiteral("recipeType")).toString() != kRecipeType)
                continue;
            backupReleases.append(QVariantMap{
                {QStringLiteral("recipeId"), id},
                {QStringLiteral("version"), release.value(QStringLiteral("version")).toInt()},
                {QStringLiteral("object"), release.toVariantMap()}
            });
        }
    }

    const QString calibrationPath =
            runtimeBaseDirectory() + QStringLiteral("/Calibration/calibrations.json");
    const QJsonObject calibration = readObject(calibrationPath);
    const QVariantMap siteBindings = readObject(
        m_storageDirectory + QStringLiteral("/site-connections.json")).toVariantMap();
    const QVariantMap exportedProfiles =
            SiteBindingProfileStore(m_storageDirectory).exportDocument();
    if (!exportedProfiles.value(QStringLiteral("ok")).toBool()) {
        setLastError(QStringLiteral("现场绑定配置档无法备份：%1")
                         .arg(exportedProfiles.value(QStringLiteral("error"))
                                  .toString()));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"),
                 exportedProfiles.value(QStringLiteral("code"))},
                {QStringLiteral("error"), lastError()}};
    }
    const QVariantMap siteBindingProfiles =
            exportedProfiles.value(QStringLiteral("document")).toMap();
    const bool siteBindingProfilesIncluded =
            exportedProfiles.value(QStringLiteral("exists")).toBool();
    const QVariantMap payload{
        {QStringLiteral("recipes"), backupRecipes},
        {QStringLiteral("releases"), backupReleases},
        {QStringLiteral("calibrationPresent"), !calibration.isEmpty()},
        {QStringLiteral("calibration"), calibration.toVariantMap()},
        {QStringLiteral("siteBindings"), siteBindings},
        {QStringLiteral("siteBindingProfiles"), siteBindingProfiles}
    };
    const QString checksum = sha256Hex(
        QJsonDocument::fromVariant(payload).toJson(QJsonDocument::Compact));
    const QJsonObject package{
        {QStringLiteral("backupType"),
         QStringLiteral("MachineVisionInstallationBackup")},
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("createdAt"),
         QDateTime::currentDateTimeUtc().toString(Qt::ISODate)},
        {QStringLiteral("applicationVersion"),
         QCoreApplication::applicationVersion()},
        {QStringLiteral("checksum"), checksum},
        {QStringLiteral("payload"), QJsonObject::fromVariantMap(payload)}
    };
    QString writeError;
    if (!writeJsonObject(path, package, &writeError)) {
        setLastError(QStringLiteral("备份写入失败：%1").arg(writeError));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QFile::setPermissions(path, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    setLastError(QString());
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("path"), path},
        {QStringLiteral("checksum"), checksum},
        {QStringLiteral("recipeCount"), backupRecipes.size()},
        {QStringLiteral("releaseCount"), backupReleases.size()},
        {QStringLiteral("calibrationIncluded"), !calibration.isEmpty()},
        {QStringLiteral("siteBindingsIncluded"), !siteBindings.isEmpty()},
        {QStringLiteral("siteBindingProfilesIncluded"),
         siteBindingProfilesIncluded},
        {QStringLiteral("createdAt"),
         package.value(QStringLiteral("createdAt")).toString()}
    };
}

QVariantMap ApplicationRecipeManager::restoreInstallation(const QString &path)
{
    if (!AuthManager::permit(QStringLiteral("recipe.edit"),
                             QStringLiteral("恢复工位配方配置"))) {
        setLastError(QStringLiteral("当前用户无权恢复工位配置"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QFile input(path);
    if (!input.open(QIODevice::ReadOnly | QIODevice::Text)) {
        setLastError(QStringLiteral("无法读取备份：%1").arg(input.errorString()));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QJsonParseError parseError;
    const QJsonDocument document =
            QJsonDocument::fromJson(input.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        setLastError(QStringLiteral("备份文件不是有效的 JSON"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QJsonObject package = document.object();
    if (package.value(QStringLiteral("backupType")).toString()
            != QStringLiteral("MachineVisionInstallationBackup")
            || package.value(QStringLiteral("schemaVersion")).toInt() != 1) {
        setLastError(QStringLiteral("备份格式或版本不受支持"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QJsonObject payload = package.value(QStringLiteral("payload")).toObject();
    const QString expectedChecksum = package.value(QStringLiteral("checksum")).toString();
    const QString actualChecksum = sha256Hex(
        QJsonDocument(payload).toJson(QJsonDocument::Compact));
    if (expectedChecksum.isEmpty() || expectedChecksum != actualChecksum) {
        setLastError(QStringLiteral("备份完整性校验失败"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }

    QMap<QString, QByteArray> pendingWrites;
    const QJsonArray recipes = payload.value(QStringLiteral("recipes")).toArray();
    for (const QJsonValue &value : recipes) {
        const QJsonObject object = value.toObject();
        const QString id = normalizedId(object.value(QStringLiteral("id")).toString());
        if (id.isEmpty()
                || object.value(QStringLiteral("recipeType")).toString() != kRecipeType
                || object.value(QStringLiteral("configuration")).toObject().isEmpty()) {
            setLastError(QStringLiteral("备份包含无效配方"));
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
        pendingWrites.insert(filePathForId(id),
                             QJsonDocument(object).toJson(QJsonDocument::Indented));
    }
    const QJsonArray releases = payload.value(QStringLiteral("releases")).toArray();
    for (const QJsonValue &value : releases) {
        const QJsonObject item = value.toObject();
        const QString id = normalizedId(item.value(QStringLiteral("recipeId")).toString());
        const int version = item.value(QStringLiteral("version")).toInt();
        const QJsonObject object = item.value(QStringLiteral("object")).toObject();
        if (id.isEmpty() || version <= 0
                || object.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
            setLastError(QStringLiteral("备份包含无效发布版本"));
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
        const QString objectChecksum =
                object.value(QStringLiteral("contentSha256")).toString();
        if (!objectChecksum.isEmpty()
                && objectChecksum != contentFingerprint(object)) {
            setLastError(QStringLiteral("备份中的发布版本 v%1 校验失败").arg(version));
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
        pendingWrites.insert(releasePath(id, version),
                             QJsonDocument(object).toJson(QJsonDocument::Indented));
    }

    const bool calibrationPresent =
            payload.value(QStringLiteral("calibrationPresent")).toBool();
    const QJsonObject calibration =
            payload.value(QStringLiteral("calibration")).toObject();
    const QString calibrationPath =
            runtimeBaseDirectory() + QStringLiteral("/Calibration/calibrations.json");
    if (calibrationPresent) {
        if (!calibration.value(QStringLiteral("profiles")).isArray()) {
            setLastError(QStringLiteral("备份中的标定配置无效"));
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
        pendingWrites.insert(calibrationPath,
                             QJsonDocument(calibration).toJson(QJsonDocument::Indented));
    }
    const QJsonObject siteBindings =
            payload.value(QStringLiteral("siteBindings")).toObject();
    if (!siteBindings.isEmpty()) {
        pendingWrites.insert(
            m_storageDirectory + QStringLiteral("/site-connections.json"),
            QJsonDocument(siteBindings).toJson(QJsonDocument::Indented));
    }
    const QString siteBindingProfilesPath =
            m_storageDirectory + QStringLiteral("/site-binding-profiles.json");
    QJsonObject siteBindingProfiles;
    if (payload.contains(QStringLiteral("siteBindingProfiles"))) {
        const QJsonValue profilesValue =
                payload.value(QStringLiteral("siteBindingProfiles"));
        if (!profilesValue.isObject() && !profilesValue.isNull()
                && !profilesValue.isUndefined()) {
            setLastError(QStringLiteral("备份中的现场绑定配置档无效"));
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("code"), QStringLiteral("corrupt")},
                    {QStringLiteral("error"), lastError()}};
        }
        siteBindingProfiles = profilesValue.toObject();
    }
    if (!siteBindingProfiles.isEmpty()) {
        const QVariantMap profileValidation =
                SiteBindingProfileStore::validateDocument(siteBindingProfiles);
        if (!profileValidation.value(QStringLiteral("ok")).toBool()) {
            setLastError(QStringLiteral("备份中的现场绑定配置档无效：%1")
                             .arg(profileValidation
                                      .value(QStringLiteral("error")).toString()));
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("code"),
                     profileValidation.value(QStringLiteral("code"))},
                    {QStringLiteral("error"), lastError()}};
        }
        pendingWrites.insert(
            siteBindingProfilesPath,
            QJsonDocument(siteBindingProfiles).toJson(QJsonDocument::Indented));
    }

    auto snapshotTree = [](const QString &root) {
        QMap<QString, QByteArray> snapshot;
        QDirIterator iterator(root, QDir::Files, QDirIterator::Subdirectories);
        while (iterator.hasNext()) {
            const QString filePath = iterator.next();
            QFile file(filePath);
            if (file.open(QIODevice::ReadOnly))
                snapshot.insert(filePath, file.readAll());
        }
        return snapshot;
    };
    const QMap<QString, QByteArray> previousTree = snapshotTree(m_storageDirectory);
    QFile previousCalibration(calibrationPath);
    const bool hadCalibration = previousCalibration.exists()
            && previousCalibration.open(QIODevice::ReadOnly);
    const QByteArray previousCalibrationBytes =
            hadCalibration ? previousCalibration.readAll() : QByteArray{};
    previousCalibration.close();

    const QFileInfoList existingFiles = QDir(m_storageDirectory).entryInfoList(
        {QStringLiteral("*.json")}, QDir::Files);
    for (const QFileInfo &file : existingFiles) {
        const QJsonObject object = readObject(file.absoluteFilePath());
        if (object.value(QStringLiteral("recipeType")).toString() == kRecipeType
                || file.fileName() == QLatin1String("site-connections.json")) {
            QFile::remove(file.absoluteFilePath());
        }
    }
    QDir(m_storageDirectory + QStringLiteral("/releases")).removeRecursively();

    QString failedPath;
    for (auto it = pendingWrites.cbegin(); it != pendingWrites.cend(); ++it) {
        QDir().mkpath(QFileInfo(it.key()).absolutePath());
        QSaveFile output(it.key());
        if (!output.open(QIODevice::WriteOnly)
                || output.write(it.value()) != it.value().size()
                || !output.commit()) {
            failedPath = it.key();
            break;
        }
        if (it.key() != calibrationPath)
            QFile::setPermissions(it.key(), QFileDevice::ReadOwner
                                             | QFileDevice::WriteOwner);
    }
    if (!failedPath.isEmpty()) {
        QDir(m_storageDirectory + QStringLiteral("/releases")).removeRecursively();
        const QFileInfoList currentFiles = QDir(m_storageDirectory).entryInfoList(
            {QStringLiteral("*.json")}, QDir::Files);
        for (const QFileInfo &file : currentFiles) {
            const QJsonObject object = readObject(file.absoluteFilePath());
            if (object.value(QStringLiteral("recipeType")).toString() == kRecipeType
                    || file.fileName() == QLatin1String("site-connections.json"))
                QFile::remove(file.absoluteFilePath());
        }
        if (!previousTree.contains(siteBindingProfilesPath))
            QFile::remove(siteBindingProfilesPath);
        for (auto it = previousTree.cbegin(); it != previousTree.cend(); ++it) {
            QDir().mkpath(QFileInfo(it.key()).absolutePath());
            QSaveFile rollback(it.key());
            if (rollback.open(QIODevice::WriteOnly))
                rollback.write(it.value());
            rollback.commit();
        }
        if (hadCalibration) {
            QDir().mkpath(QFileInfo(calibrationPath).absolutePath());
            QSaveFile rollback(calibrationPath);
            if (rollback.open(QIODevice::WriteOnly))
                rollback.write(previousCalibrationBytes);
            rollback.commit();
        } else if (pendingWrites.contains(calibrationPath)) {
            QFile::remove(calibrationPath);
        }
        setLastError(QStringLiteral("恢复失败，已回滚到原配置：%1").arg(failedPath));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()},
                {QStringLiteral("rolledBack"), true}};
    }
    if (siteBindingProfiles.isEmpty())
        QFile::remove(siteBindingProfilesPath);

    setLastError(QString());
    refresh();
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("checksum"), actualChecksum},
        {QStringLiteral("recipeCount"), recipes.size()},
        {QStringLiteral("releaseCount"), releases.size()},
        {QStringLiteral("calibrationRestored"), calibrationPresent},
        {QStringLiteral("siteBindingsRestored"), !siteBindings.isEmpty()},
        {QStringLiteral("siteBindingProfilesRestored"),
         !siteBindingProfiles.isEmpty()},
        {QStringLiteral("requiresReload"), true}
    };
}

QString ApplicationRecipeManager::importRecipe(const QString &path)
{
    AuthManager *auth = AuthManager::instance();
    if (!auth || !auth->can(QStringLiteral("recipe.edit"))) {
        setLastError(QStringLiteral("当前用户无权导入配方"));
        return {};
    }

    QFile file(path);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        setLastError(QStringLiteral("无法读取文件：%1").arg(file.errorString()));
        return {};
    }
    QJsonParseError parseError{};
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        setLastError(QStringLiteral("配方文件不是有效的 JSON"));
        return {};
    }

    const QJsonObject object = document.object();
    if (object.value(QStringLiteral("recipeType")).toString() != kRecipeType) {
        setLastError(QStringLiteral("文件不是整机配方"));
        return {};
    }
    const int schemaVersion = object.value(QStringLiteral("schemaVersion")).toInt();
    if (schemaVersion <= 0 || schemaVersion > kRecipeSchemaVersion) {
        setLastError(QStringLiteral("配方版本不受支持：%1").arg(schemaVersion));
        return {};
    }

    const QVariantMap configuration =
        object.value(QStringLiteral("configuration")).toObject().toVariantMap();
    if (configuration.isEmpty()) {
        setLastError(QStringLiteral("配方缺少配置内容"));
        return {};
    }

    QString name = object.value(QStringLiteral("name")).toString().trimmed();
    if (name.isEmpty())
        name = QFileInfo(path).completeBaseName();

    // 重名时加后缀，避免导入后两行同名配方分不清。
    // 连续导入同一份文件时后缀可能重复，这里循环到真正唯一为止。
    QStringList existingNames;
    const QVariantList existing = recipes();
    for (const QVariant &entry : existing)
        existingNames << entry.toMap().value(QStringLiteral("name")).toString();

    if (existingNames.contains(name)) {
        const QString base = name + QStringLiteral(" (导入)");
        QString candidate = base;
        int suffix = 2;
        while (existingNames.contains(candidate)) {
            candidate = base + QStringLiteral(" %1").arg(suffix);
            ++suffix;
        }
        name = candidate;
    }

    return saveRecipe(QString(), name,
                      object.value(QStringLiteral("productCode")).toString(),
                      object.value(QStringLiteral("description")).toString(),
                      configuration);
}

namespace {

QByteArray normalizedJson(const QVariant &value)
{
    return QJsonDocument::fromVariant(value).toJson(QJsonDocument::Compact);
}

// 数组元素按 name/id 做键；没有键的退回按序号比较
QString entryKey(const QVariantMap &entry, int index)
{
    const QString name = entry.value(QStringLiteral("name")).toString();
    if (!name.isEmpty())
        return name;
    const QString id = entry.value(QStringLiteral("id")).toString();
    if (!id.isEmpty())
        return id;
    return QStringLiteral("#%1").arg(index);
}

QString describeDifference(const QVariant &current, const QVariant &recipe)
{
    const QVariantList currentList = current.toList();
    const QVariantList recipeList = recipe.toList();
    if (!currentList.isEmpty() || !recipeList.isEmpty()) {
        QHash<QString, QByteArray> currentEntries;
        QHash<QString, QByteArray> recipeEntries;
        for (int i = 0; i < currentList.size(); ++i)
            currentEntries.insert(entryKey(currentList.at(i).toMap(), i),
                                  normalizedJson(currentList.at(i)));
        for (int i = 0; i < recipeList.size(); ++i)
            recipeEntries.insert(entryKey(recipeList.at(i).toMap(), i),
                                 normalizedJson(recipeList.at(i)));

        int added = 0;
        int removed = 0;
        int modified = 0;
        for (auto it = recipeEntries.cbegin(); it != recipeEntries.cend(); ++it) {
            if (!currentEntries.contains(it.key()))
                ++added;
            else if (currentEntries.value(it.key()) != it.value())
                ++modified;
        }
        for (auto it = currentEntries.cbegin(); it != currentEntries.cend(); ++it) {
            if (!recipeEntries.contains(it.key()))
                ++removed;
        }
        return QStringLiteral("新增 %1，删除 %2，修改 %3")
            .arg(added).arg(removed).arg(modified);
    }

    const QVariantMap currentMap = current.toMap();
    const QVariantMap recipeMap = recipe.toMap();
    if (!currentMap.isEmpty() || !recipeMap.isEmpty()) {
        int added = 0;
        int removed = 0;
        int modified = 0;
        for (auto it = recipeMap.cbegin(); it != recipeMap.cend(); ++it) {
            if (!currentMap.contains(it.key()))
                ++added;
            else if (normalizedJson(currentMap.value(it.key())) != normalizedJson(it.value()))
                ++modified;
        }
        for (auto it = currentMap.cbegin(); it != currentMap.cend(); ++it) {
            if (!recipeMap.contains(it.key()))
                ++removed;
        }
        return QStringLiteral("新增 %1，删除 %2，修改 %3")
            .arg(added).arg(removed).arg(modified);
    }

    return QStringLiteral("值已变化");
}

} // namespace

QVariantList ApplicationRecipeManager::compareConfiguration(const QVariantMap &current,
                                                            const QVariantMap &recipe) const
{
    static const QStringList sectionOrder{
        QStringLiteral("cameras"), QStringLiteral("calibration"),
        QStringLiteral("connections"),
        QStringLiteral("algorithms"), QStringLiteral("variables"),
        QStringLiteral("scripts"), QStringLiteral("productionRecord"),
        QStringLiteral("deploymentRequirements"), QStringLiteral("layout"),
        QStringLiteral("motion"), QStringLiteral("stateMachine"),
        QStringLiteral("execution")
    };

    QStringList orderedKeys = sectionOrder;
    QStringList remainingKeys;
    for (auto it = current.cbegin(); it != current.cend(); ++it) {
        if (!orderedKeys.contains(it.key()))
            remainingKeys.append(it.key());
    }
    for (auto it = recipe.cbegin(); it != recipe.cend(); ++it) {
        if (!orderedKeys.contains(it.key()) && !remainingKeys.contains(it.key()))
            remainingKeys.append(it.key());
    }
    remainingKeys.sort(Qt::CaseInsensitive);
    orderedKeys.append(remainingKeys);

    QVariantList result;
    for (const QString &key : std::as_const(orderedKeys)) {
        const bool inCurrent = current.contains(key);
        const bool inRecipe = recipe.contains(key);
        if (!inCurrent && !inRecipe)
            continue;

        QVariantMap row{{QStringLiteral("key"), key}};
        if (inCurrent && !inRecipe) {
            row.insert(QStringLiteral("status"), QStringLiteral("removed"));
            row.insert(QStringLiteral("detail"), QStringLiteral("配方中没有这一项"));
        } else if (!inCurrent && inRecipe) {
            row.insert(QStringLiteral("status"), QStringLiteral("added"));
            row.insert(QStringLiteral("detail"), QStringLiteral("当前没有这一项"));
        } else if (normalizedJson(current.value(key)) == normalizedJson(recipe.value(key))) {
            row.insert(QStringLiteral("status"), QStringLiteral("same"));
            row.insert(QStringLiteral("detail"), QString());
        } else {
            row.insert(QStringLiteral("status"), QStringLiteral("changed"));
            row.insert(QStringLiteral("detail"),
                       describeDifference(current.value(key), recipe.value(key)));
        }
        result.append(row);
    }
    return result;
}

QString ApplicationRecipeManager::filePathForId(const QString &id) const
{
    return m_storageDirectory + QLatin1Char('/') + normalizedId(id)
        + QStringLiteral(".json");
}

QString ApplicationRecipeManager::releaseDirectory(const QString &id) const
{
    return m_storageDirectory + QStringLiteral("/releases/") + normalizedId(id);
}

QString ApplicationRecipeManager::releasePath(const QString &id, int version) const
{
    if (version <= 0)
        return {};
    return releaseDirectory(id) + QLatin1Char('/')
            + versionedReleaseName(version);
}

void ApplicationRecipeManager::setLastError(const QString &message) const
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit const_cast<ApplicationRecipeManager *>(this)->lastErrorChanged();
}
