#include "PluginManager.h"

#include "auth/AuthManager.h"
#include "connections/ConnectionTypeSchema.h"
#include "plugin_api/AlgorithmPluginApi.h"
#include "plugin_api/CameraPluginApi.h"
#include "plugin_api/ConnectionPluginApi.h"

#include <QCoreApplication>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QLibrary>
#include <QMetaProperty>
#include <QPluginLoader>
#include <QPointer>
#include <QRegularExpression>
#include <QSet>
#include <QStandardPaths>
#include <QThread>
#include <QtDebug>

#include <algorithm>
#include <functional>
#include <mutex>
#include <utility>

namespace {

constexpr int kMaxPluginDependencies = 64;
constexpr int kMaxPluginDependencyIdLength = 128;
constexpr int kMaxPluginVersionLength = 32;
constexpr int kMaxPluginVersionSegments = 8;
constexpr qint64 kMaxPluginVersionSegment = 2147483647LL;

struct PluginVersion
{
    QList<qint64> segments;
};

bool parsePluginVersion(const QString &text, PluginVersion *version)
{
    if (!version || text.isEmpty() || text.size() > kMaxPluginVersionLength)
        return false;

    const QStringList parts = text.split(QLatin1Char('.'));
    if (parts.isEmpty() || parts.size() > kMaxPluginVersionSegments)
        return false;

    PluginVersion parsed;
    for (const QString &part : parts) {
        if (part.isEmpty())
            return false;
        for (const QChar character : part) {
            if (character < QLatin1Char('0') || character > QLatin1Char('9'))
                return false;
        }
        bool ok = false;
        const qint64 value = part.toLongLong(&ok);
        if (!ok || value < 0 || value > kMaxPluginVersionSegment)
            return false;
        parsed.segments.append(value);
    }

    *version = parsed;
    return true;
}

int comparePluginVersions(const PluginVersion &left, const PluginVersion &right)
{
    const qsizetype count = qMax(left.segments.size(), right.segments.size());
    for (qsizetype index = 0; index < count; ++index) {
        const qint64 leftValue = index < left.segments.size() ? left.segments.at(index) : 0;
        const qint64 rightValue = index < right.segments.size() ? right.segments.at(index) : 0;
        if (leftValue < rightValue)
            return -1;
        if (leftValue > rightValue)
            return 1;
    }
    return 0;
}

struct DependencySpec
{
    QString id;
    bool optional{false};
    bool hasVersion{false};
    QString version;
    bool hasMinVersion{false};
    QString minVersion;
    bool hasMaxVersion{false};
    QString maxVersion;
    QVariantMap extensions;
    bool declarationValid{true};
    bool versionSpecValid{true};
    bool duplicate{false};
    QString declarationError;
};

const QSet<QString> &knownDependencyKeys()
{
    static const QSet<QString> keys{
        QStringLiteral("id"),
        QStringLiteral("version"),
        QStringLiteral("minVersion"),
        QStringLiteral("maxVersion"),
        QStringLiteral("optional")
    };
    return keys;
}

void parseDependencyDeclarations(const QJsonValue &value, bool hasKey,
                                 QList<DependencySpec> *specs, QStringList *issues)
{
    if (!hasKey)
        return;
    if (!value.isArray()) {
        issues->append(QStringLiteral("dependencies 必须是数组"));
        return;
    }

    const QJsonArray array = value.toArray();
    if (array.size() > kMaxPluginDependencies) {
        issues->append(QStringLiteral("插件依赖最多允许 %1 项，实际为 %2 项")
                           .arg(kMaxPluginDependencies)
                           .arg(array.size()));
    }
    const int count = static_cast<int>(
        qMin<qsizetype>(array.size(), kMaxPluginDependencies));
    QSet<QString> seenIds;

    for (int index = 0; index < count; ++index) {
        const QJsonValue entry = array.at(index);
        DependencySpec spec;

        if (entry.isString()) {
            spec.id = entry.toString().trimmed();
            if (spec.id.isEmpty() || spec.id.size() > kMaxPluginDependencyIdLength) {
                issues->append(QStringLiteral("依赖 ID 为空或超过 %1 个字符（第 %2 项）")
                                   .arg(kMaxPluginDependencyIdLength)
                                   .arg(index + 1));
                continue;
            }
            if (seenIds.contains(spec.id)) {
                spec.duplicate = true;
                issues->append(QStringLiteral("依赖 ID 重复：%1").arg(spec.id));
            } else {
                seenIds.insert(spec.id);
            }
            specs->append(spec);
            continue;
        }

        if (!entry.isObject()) {
            issues->append(QStringLiteral("第 %1 项依赖声明必须是字符串或对象")
                               .arg(index + 1));
            continue;
        }

        const QJsonObject object = entry.toObject();
        const QSet<QString> &knownKeys = knownDependencyKeys();
        for (const QString &key : object.keys()) {
            if (!knownKeys.contains(key))
                spec.extensions.insert(key, object.value(key).toVariant());
        }

        QStringList specErrors;
        const auto addSpecError = [&](const QString &message) {
            specErrors.append(message);
            issues->append(message);
        };

        const QJsonValue idValue = object.value(QStringLiteral("id"));
        if (!idValue.isString()) {
            issues->append(QStringLiteral("第 %1 项依赖缺少字符串 id")
                               .arg(index + 1));
            continue;
        }
        spec.id = idValue.toString().trimmed();
        if (spec.id.isEmpty() || spec.id.size() > kMaxPluginDependencyIdLength) {
            issues->append(QStringLiteral("依赖 ID 为空或超过 %1 个字符（第 %2 项）")
                               .arg(kMaxPluginDependencyIdLength)
                               .arg(index + 1));
            continue;
        }

        if (object.contains(QStringLiteral("optional"))
            && !object.value(QStringLiteral("optional")).isNull()) {
            const QJsonValue optionalValue = object.value(QStringLiteral("optional"));
            if (!optionalValue.isBool()) {
                addSpecError(QStringLiteral("依赖 %1 的 optional 必须是布尔值").arg(spec.id));
            } else {
                spec.optional = optionalValue.toBool();
            }
        }

        bool versionFieldsValid = true;
        const auto readVersionField =
            [&](const QString &key, bool *present, QString *target) {
                if (!object.contains(key) || object.value(key).isNull())
                    return;
                const QJsonValue raw = object.value(key);
                if (!raw.isString()) {
                    versionFieldsValid = false;
                    addSpecError(QStringLiteral("依赖 %1 的 %2 必须是字符串")
                                     .arg(spec.id, key));
                    return;
                }
                *present = true;
                *target = raw.toString();
                PluginVersion parsed;
                if (!parsePluginVersion(*target, &parsed)) {
                    versionFieldsValid = false;
                    addSpecError(QStringLiteral("依赖 %1 的 %2 格式无效：%3")
                                     .arg(spec.id, key, *target));
                }
            };

        readVersionField(QStringLiteral("version"), &spec.hasVersion, &spec.version);
        readVersionField(QStringLiteral("minVersion"), &spec.hasMinVersion,
                         &spec.minVersion);
        readVersionField(QStringLiteral("maxVersion"), &spec.hasMaxVersion,
                         &spec.maxVersion);

        if (spec.hasVersion && (spec.hasMinVersion || spec.hasMaxVersion)) {
            versionFieldsValid = false;
            addSpecError(QStringLiteral("依赖 %1 不能同时声明 version 与 minVersion/maxVersion")
                             .arg(spec.id));
        }
        if (spec.hasMinVersion && spec.hasMaxVersion) {
            PluginVersion minVersion;
            PluginVersion maxVersion;
            if (parsePluginVersion(spec.minVersion, &minVersion)
                && parsePluginVersion(spec.maxVersion, &maxVersion)
                && comparePluginVersions(minVersion, maxVersion) > 0) {
                versionFieldsValid = false;
                addSpecError(QStringLiteral("依赖 %1 的 minVersion 不能高于 maxVersion")
                                 .arg(spec.id));
            }
        }

        spec.versionSpecValid = versionFieldsValid;
        spec.declarationError = specErrors.join(QStringLiteral("；"));
        spec.declarationValid = specErrors.isEmpty();

        if (seenIds.contains(spec.id)) {
            spec.duplicate = true;
            issues->append(QStringLiteral("依赖 ID 重复：%1").arg(spec.id));
        } else {
            seenIds.insert(spec.id);
        }
        specs->append(spec);
    }
}

QString describeDependencyConstraint(const DependencySpec &spec)
{
    QStringList parts;
    if (spec.hasVersion)
        parts.append(QStringLiteral("= %1").arg(spec.version));
    if (spec.hasMinVersion)
        parts.append(QStringLiteral(">= %1").arg(spec.minVersion));
    if (spec.hasMaxVersion)
        parts.append(QStringLiteral("<= %1").arg(spec.maxVersion));
    return parts.join(QStringLiteral(" 且 "));
}

bool dependencyVersionSatisfies(const DependencySpec &spec,
                                const QString &installedVersion,
                                QString *reason)
{
    if (!spec.hasVersion && !spec.hasMinVersion && !spec.hasMaxVersion)
        return true;

    const QString constraint = describeDependencyConstraint(spec);
    PluginVersion installed;
    if (!parsePluginVersion(installedVersion, &installed)) {
        if (reason) {
            *reason = installedVersion.isEmpty()
                ? QStringLiteral("已安装版本未声明，要求 %1").arg(constraint)
                : QStringLiteral("已安装版本 %1 无效，要求 %2")
                      .arg(installedVersion, constraint);
        }
        return false;
    }

    if (spec.hasVersion) {
        PluginVersion exact;
        if (!parsePluginVersion(spec.version, &exact)
            || comparePluginVersions(installed, exact) != 0) {
            if (reason) {
                *reason = QStringLiteral("已安装 %1，要求 = %2")
                              .arg(installedVersion, spec.version);
            }
            return false;
        }
    }
    if (spec.hasMinVersion) {
        PluginVersion minimum;
        if (!parsePluginVersion(spec.minVersion, &minimum)
            || comparePluginVersions(installed, minimum) < 0) {
            if (reason) {
                *reason = QStringLiteral("已安装 %1，要求 %2")
                              .arg(installedVersion, constraint);
            }
            return false;
        }
    }
    if (spec.hasMaxVersion) {
        PluginVersion maximum;
        if (!parsePluginVersion(spec.maxVersion, &maximum)
            || comparePluginVersions(installed, maximum) > 0) {
            if (reason) {
                *reason = QStringLiteral("已安装 %1，要求 %2")
                              .arg(installedVersion, constraint);
            }
            return false;
        }
    }
    return true;
}

QString dependencyEdgeKey(const QString &from, const QString &to)
{
    return from + QChar(0x1f) + to;
}

class VisitingGuard
{
public:
    VisitingGuard(QSet<QString> *visiting, const QString &id)
        : m_visiting(visiting)
        , m_id(id)
    {
        if (m_visiting)
            m_visiting->insert(m_id);
    }

    ~VisitingGuard()
    {
        if (m_visiting)
            m_visiting->remove(m_id);
    }

private:
    QSet<QString> *m_visiting = nullptr;
    QString m_id;
};

struct ManifestData
{
    QString id;
    QString name;
    QString kind;
    QString version;
    QString libraryStem;
    int apiVersion{0};
    int priority{0};
};

bool isSupportedPluginKind(const QString &kind)
{
    return kind == QStringLiteral("camera")
            || kind == QStringLiteral("algorithm")
            || kind == QStringLiteral("connection");
}

bool hasConnectionObjectContract(QObject *connection)
{
    if (!connection || connection->thread() != QThread::currentThread())
        return false;
    const QMetaObject *meta = connection->metaObject();
    const char *propertyNames[] = {
        "name", "connected", "statusText", "connectionType"
    };
    const int expectedTypes[] = {
        QMetaType::QString, QMetaType::Bool,
        QMetaType::QString, QMetaType::QString
    };
    for (qsizetype index = 0; index < 4; ++index) {
        const char *propertyName = propertyNames[index];
        const QMetaProperty property = meta->property(meta->indexOfProperty(propertyName));
        if (!property.isValid() || !property.isReadable()
                || property.metaType().id() != expectedTypes[index]) {
            return false;
        }
    }
    return meta->indexOfMethod("connect()") >= 0
            && meta->indexOfMethod("disconnect()") >= 0
            && meta->indexOfSignal("nameChanged()") >= 0
            && meta->indexOfSignal("connectedChanged()") >= 0
            && meta->indexOfSignal("statusTextChanged()") >= 0;
}

bool readJsonObject(const QString &path, QJsonObject *object, QString *error)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        *error = QStringLiteral("无法读取插件清单：%1").arg(path);
        return false;
    }
    QJsonParseError parseError{};
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        *error = QStringLiteral("插件清单不是有效的 JSON：%1").arg(path);
        return false;
    }
    *object = document.object();
    return true;
}

bool parseManifest(const QString &path, ManifestData *manifest, QString *error)
{
    QJsonObject object;
    if (!readJsonObject(path, &object, error))
        return false;
    if (!object.value(QStringLiteral("plugin")).toBool()) {
        *error = QStringLiteral("插件清单必须声明 plugin=true：%1").arg(path);
        return false;
    }

    manifest->id = object.value(QStringLiteral("id")).toString().trimmed();
    manifest->name = object.value(QStringLiteral("name")).toString(manifest->id);
    manifest->kind = object.value(QStringLiteral("kind")).toString().trimmed();
    manifest->version = object.value(QStringLiteral("version")).toString();
    manifest->libraryStem = object.value(QStringLiteral("libraryStem")).toString().trimmed();
    manifest->apiVersion = object.value(QStringLiteral("apiVersion")).toInt();
    manifest->priority = object.value(QStringLiteral("priority")).toInt();

    if (manifest->id.isEmpty()) {
        *error = QStringLiteral("插件清单缺少 id：%1").arg(path);
        return false;
    }
    if (!isSupportedPluginKind(manifest->kind)) {
        *error = QStringLiteral("不支持的插件类型：%1").arg(manifest->kind);
        return false;
    }
    if (manifest->apiVersion != 1) {
        *error = QStringLiteral("不支持的插件 API 版本：%1").arg(manifest->apiVersion);
        return false;
    }
    if (manifest->libraryStem.isEmpty()) {
        *error = QStringLiteral("插件清单缺少 libraryStem：%1").arg(path);
        return false;
    }
    return true;
}

QString sanitizedDirectoryName(const QString &id)
{
    QString result = id;
    result.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9._-]")),
                   QStringLiteral("_"));
    if (result == QStringLiteral(".") || result == QStringLiteral(".."))
        return {};
    return result;
}

bool pathWithin(const QString &path, const QString &directory)
{
    if (path.isEmpty() || directory.isEmpty())
        return false;
    const QFileInfo directoryInfo(directory);
    const QFileInfo pathInfo(path);
    const QString root = directoryInfo.canonicalFilePath().isEmpty()
        ? QDir(directory).absolutePath()
        : directoryInfo.canonicalFilePath();
    const QString target = pathInfo.canonicalFilePath().isEmpty()
        ? QDir::cleanPath(pathInfo.absoluteFilePath())
        : pathInfo.canonicalFilePath();
    return target == root || target.startsWith(root + QLatin1Char('/'));
}

bool copyDirectoryRecursively(const QString &sourcePath, const QString &targetPath,
                              QString *error)
{
    QDir source(sourcePath);
    if (!source.exists()) {
        *error = QStringLiteral("插件目录不存在：%1").arg(sourcePath);
        return false;
    }
    if (!QDir().mkpath(targetPath)) {
        *error = QStringLiteral("无法创建插件目录：%1").arg(targetPath);
        return false;
    }

    const QFileInfoList entries = source.entryInfoList(
        QDir::NoDotAndDotDot | QDir::AllEntries, QDir::Name);
    for (const QFileInfo &entry : entries) {
        const QString targetEntry = QDir(targetPath).filePath(entry.fileName());
        if (entry.isSymLink()) {
            *error = QStringLiteral("不支持符号链接：%1").arg(entry.absoluteFilePath());
            return false;
        }
        if (entry.isDir()) {
            if (!copyDirectoryRecursively(entry.absoluteFilePath(), targetEntry, error))
                return false;
        } else if (entry.isFile()) {
            if (QFileInfo::exists(targetEntry) && !QFile::remove(targetEntry)) {
                *error = QStringLiteral("无法覆盖文件：%1").arg(targetEntry);
                return false;
            }
            if (!QFile::copy(entry.absoluteFilePath(), targetEntry)) {
                *error = QStringLiteral("无法复制插件文件：%1").arg(entry.fileName());
                return false;
            }
            QFile::setPermissions(targetEntry, QFile::permissions(entry.absoluteFilePath()));
        } else {
            *error = QStringLiteral("不支持的文件类型：%1").arg(entry.absoluteFilePath());
            return false;
        }
    }
    return true;
}

} // namespace

struct PluginManager::PluginEntry
{
    QString manifestPath;
    QString libraryPath;
    QString id;
    QString name;
    QString kind;
    QString version;
    QString libraryStem;
    int apiVersion{0};
    int priority{0};
    bool loadAttempted{false};
    QPluginLoader *loader{nullptr};
    ICameraProvider *provider{nullptr};
    IAlgorithmProvider *algorithmProvider{nullptr};
    IConnectionProvider *connectionProvider{nullptr};
    QVariantMap providerMetadata;
    bool connectionDirectoryReady{false};
    QVariantList connectionDescriptors;
    QList<QPointer<QObject>> activeConnections;
    QList<DependencySpec> dependencySpecs;
    QStringList dependencyDeclarationIssues;
    QVariantList dependencyReport;
    QStringList dependencyIssues;
    QStringList dependents;
    QVariantList dependentRelations;
    bool dependencyBlocked{false};
    QString error;
};

PluginManager::PluginManager(QObject *parent)
    : QObject(parent)
{
    rebuildSearchPaths();
    refresh();
}

PluginManager::~PluginManager()
{
    // 后台枚举可能仍在 SDK 内；析构必须等它结束再卸载插件库。
    QMutexLocker locker(&m_enumerationMutex);
    for (auto *entry : std::as_const(m_entries)) {
        QString ignored;
        releaseConnectionObjects(entry, &ignored);
        for (const QPointer<QObject> &connection :
             std::as_const(entry->activeConnections)) {
            if (!connection.isNull())
                QObject::disconnect(connection, nullptr, this, nullptr);
        }
    }
    // 退出阶段不能手动 delete provider：QPluginLoader 卸载库时会处理根实例，
    // 手动 delete 会双重释放。卸载失败（例如别处还持有同一插件）时把 loader
    // 脱离父对象，交给系统回收，避免析构时再次尝试卸载导致崩溃。
    for (auto *entry : std::as_const(m_entries)) {
        if (entry->loader) {
            QPluginLoader *loader = entry->loader;
            bool hasLiveConnection = false;
            for (const QPointer<QObject> &connection : std::as_const(entry->activeConnections)) {
                if (!connection.isNull()) {
                    hasLiveConnection = true;
                    break;
                }
            }
            if (!hasLiveConnection && loader->unload())
                delete loader;
            else
                loader->setParent(nullptr);
        }
        entry->loader = nullptr;
        entry->provider = nullptr;
        entry->algorithmProvider = nullptr;
        entry->connectionProvider = nullptr;
    }
    qDeleteAll(m_entries);
}

QVariantList PluginManager::plugins() const
{
    QVariantList result;
    for (const auto *entry : m_entries)
        result.append(entryInfo(entry));
    return result;
}

QVariantList PluginManager::cameraProviders() const
{
    QVariantList result;
    for (const auto *entry : m_entries) {
        if (entry->kind == QStringLiteral("camera"))
            result.append(entryInfo(entry));
    }
    std::stable_sort(result.begin(), result.end(),
                     [](const QVariant &left, const QVariant &right) {
        const QVariantMap leftInfo = left.toMap();
        const QVariantMap rightInfo = right.toMap();
        const int leftPriority = leftInfo.value(QStringLiteral("priority")).toInt();
        const int rightPriority = rightInfo.value(QStringLiteral("priority")).toInt();
        if (leftPriority != rightPriority)
            return leftPriority > rightPriority;
        return leftInfo.value(QStringLiteral("name")).toString()
            < rightInfo.value(QStringLiteral("name")).toString();
    });
    return result;
}

QVariantList PluginManager::algorithmProviders() const
{
    QVariantList result;
    for (const auto *entry : m_entries) {
        if (entry->kind == QStringLiteral("algorithm"))
            result.append(entryInfo(entry));
    }
    return result;
}

QVariantList PluginManager::connectionProviders() const
{
    QVariantList result;
    for (const auto *entry : m_entries) {
        if (entry->kind == QStringLiteral("connection"))
            result.append(entryInfo(entry));
    }
    std::stable_sort(result.begin(), result.end(),
                     [](const QVariant &left, const QVariant &right) {
        const QVariantMap leftInfo = left.toMap();
        const QVariantMap rightInfo = right.toMap();
        const int leftPriority = leftInfo.value(QStringLiteral("priority")).toInt();
        const int rightPriority = rightInfo.value(QStringLiteral("priority")).toInt();
        if (leftPriority != rightPriority)
            return leftPriority > rightPriority;
        return leftInfo.value(QStringLiteral("name")).toString()
            < rightInfo.value(QStringLiteral("name")).toString();
    });
    return result;
}

QStringList PluginManager::searchPaths() const
{
    return m_searchPaths;
}

QString PluginManager::userPluginDirectory() const
{
    return m_userPluginDirectory;
}

QString PluginManager::lastError() const
{
    return m_lastError;
}

void PluginManager::refresh()
{
    std::unique_lock<QMutex> lock(m_enumerationMutex, std::try_to_lock);
    if (!lock.owns_lock()) {
        setLastError(QStringLiteral("相机设备枚举进行中，请稍后再刷新插件。"));
        return;
    }
    for (const auto *entry : m_entries) {
        if (entry->provider || entry->algorithmProvider
                || entry->connectionProvider || entry->loader) {
            setLastError(QStringLiteral("插件已加载，重启应用后才能重新扫描。"));
            return;
        }
    }

    qDeleteAll(m_entries);
    m_entries.clear();
    rebuildSearchPaths();

    QHash<QString, QString> manifestIds;
    for (const QString &path : std::as_const(m_searchPaths))
        scanPluginDirectory(path, manifestIds);
    resolveDependencies();

    emit pluginsChanged();
}

bool PluginManager::reloadPlugins()
{
    if (!ensureManagementPermission(QStringLiteral("重载插件")))
        return false;
    return reloadPluginsInternal();
}

bool PluginManager::reloadPluginsInternal()
{
    std::unique_lock<QMutex> lock(m_enumerationMutex, std::try_to_lock);
    if (!lock.owns_lock()) {
        setLastError(QStringLiteral("相机设备枚举进行中，请稍后再重载插件。"));
        return false;
    }
    emit pluginsAboutToReload();
    if (!unloadAllProviders())
        return false;

    qDeleteAll(m_entries);
    m_entries.clear();
    rebuildSearchPaths();

    QHash<QString, QString> manifestIds;
    for (const QString &path : std::as_const(m_searchPaths))
        scanPluginDirectory(path, manifestIds);
    resolveDependencies();

    setLastError(QString());
    emit pluginsChanged();
    return true;
}

QVariantMap PluginManager::installPlugin(const QString &sourceDirectory)
{
    const auto fail = [this](const QString &message) {
        setLastError(message);
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), message}};
    };

    if (!ensureManagementPermission(QStringLiteral("安装插件")))
        return fail(m_lastError);
    if (sourceDirectory.trimmed().isEmpty() || !QFileInfo(sourceDirectory).isDir())
        return fail(QStringLiteral("插件目录不存在：%1").arg(sourceDirectory));
    if (m_userPluginDirectory.isEmpty())
        return fail(QStringLiteral("用户插件目录不可用。"));

    QDir sourceDir(QFileInfo(sourceDirectory).absoluteFilePath());
    const QFileInfo sourceInfo(sourceDir.absolutePath());
    if (sourceInfo.isSymLink()) {
        return fail(QStringLiteral("插件源目录不能是符号链接：%1")
                        .arg(sourceInfo.absoluteFilePath()));
    }
    QList<QFileInfo> manifests;
    const QFileInfoList jsonFiles = sourceDir.entryInfoList(
        QStringList{QStringLiteral("*.json")}, QDir::Files, QDir::Name);
    for (const QFileInfo &jsonFile : jsonFiles) {
        QJsonObject object;
        QString ignored;
        if (readJsonObject(jsonFile.absoluteFilePath(), &object, &ignored)
            && object.value(QStringLiteral("plugin")).toBool()) {
            manifests.append(jsonFile);
        }
    }
    if (manifests.isEmpty())
        return fail(QStringLiteral("所选目录中没有插件清单（plugin=true 的 JSON）。"));
    if (manifests.size() > 1)
        return fail(QStringLiteral("所选目录包含多个插件清单，请每个插件使用独立目录。"));

    ManifestData manifest;
    QString error;
    if (!parseManifest(manifests.first().absoluteFilePath(), &manifest, &error))
        return fail(error);
    if (entryById(manifest.id))
        return fail(QStringLiteral("插件 ID 已存在：%1").arg(manifest.id));

    PluginEntry probe;
    probe.manifestPath = manifests.first().absoluteFilePath();
    probe.libraryStem = manifest.libraryStem;
    if (findLibraryPath(&probe).isEmpty()) {
        return fail(QStringLiteral("未找到与清单匹配的插件库：%1")
                        .arg(manifest.libraryStem));
    }
    if (pathWithin(sourceDir.absolutePath(), m_userPluginDirectory)
        || pathWithin(m_userPluginDirectory, sourceDir.absolutePath())) {
        return fail(QStringLiteral("所选插件目录与用户插件目录不能互相包含。"));
    }

    const QString directoryName = sanitizedDirectoryName(manifest.id);
    if (directoryName.isEmpty())
        return fail(QStringLiteral("插件 ID 不能作为目录名：%1").arg(manifest.id));
    const QString targetDirectory = QDir(m_userPluginDirectory).filePath(directoryName);
    if (QFileInfo::exists(targetDirectory))
        return fail(QStringLiteral("目标插件目录已存在：%1").arg(targetDirectory));
    if (!copyDirectoryRecursively(sourceDir.absolutePath(), targetDirectory, &error)) {
        QDir(targetDirectory).removeRecursively();
        return fail(error);
    }
    if (!reloadPluginsInternal()) {
        const QString reloadError = m_lastError.isEmpty()
            ? QStringLiteral("插件已复制，但重新加载失败。")
            : m_lastError;
        QDir(targetDirectory).removeRecursively();
        return fail(reloadError);
    }

    PluginEntry *installedEntry = entryById(manifest.id);
    if (!installedEntry || installedEntry->dependencyBlocked) {
        QString problem;
        if (installedEntry && !installedEntry->dependencyIssues.isEmpty())
            problem = installedEntry->dependencyIssues.join(QStringLiteral("；"));
        else if (installedEntry)
            problem = entryErrorText(installedEntry);
        else
            problem = QStringLiteral("安装后未发现插件清单：%1").arg(manifest.id);
        if (problem.isEmpty())
            problem = QStringLiteral("依赖未满足");

        const bool removed = QDir(targetDirectory).removeRecursively();
        reloadPluginsInternal();

        QString message = QStringLiteral("插件依赖检查失败：%1").arg(problem);
        if (!removed)
            message += QStringLiteral("；回滚时无法删除目录：%1").arg(targetDirectory);
        return fail(message);
    }

    setLastError(QString());
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("id"), manifest.id},
        {QStringLiteral("name"), manifest.name},
        {QStringLiteral("kind"), manifest.kind},
        {QStringLiteral("path"), targetDirectory}
    };
}

QVariantMap PluginManager::removePlugin(const QString &providerId)
{
    const auto fail = [this](const QString &message) {
        setLastError(message);
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), message}};
    };

    if (!ensureManagementPermission(QStringLiteral("移除插件")))
        return fail(m_lastError);
    auto *entry = entryById(providerId);
    if (!entry)
        return fail(QStringLiteral("插件不存在：%1").arg(providerId));
    if (!pathWithin(entry->manifestPath, m_userPluginDirectory))
        return fail(QStringLiteral("只能移除用户插件目录中安装的插件。"));

    const QString installDirectory = QFileInfo(entry->manifestPath).absolutePath();
    if (!pathWithin(installDirectory, m_userPluginDirectory)
        || QDir::cleanPath(installDirectory) == QDir::cleanPath(m_userPluginDirectory)) {
        return fail(QStringLiteral("插件目录结构无效，无法安全移除：%1")
                        .arg(installDirectory));
    }

    std::unique_lock<QMutex> lock(m_enumerationMutex, std::try_to_lock);
    if (!lock.owns_lock())
        return fail(QStringLiteral("相机设备枚举进行中，请稍后再移除插件。"));

    QStringList requiredDependents;
    for (const auto *candidate : std::as_const(m_entries)) {
        if (!candidate || candidate->id == providerId)
            continue;
        for (const DependencySpec &spec : candidate->dependencySpecs) {
            if (!spec.duplicate && !spec.optional && spec.id == providerId) {
                if (!requiredDependents.contains(candidate->id))
                    requiredDependents.append(candidate->id);
                break;
            }
        }
    }
    if (!requiredDependents.isEmpty()) {
        return fail(QStringLiteral("无法移除插件 %1：仍被以下插件的必需依赖引用：%2")
                        .arg(providerId,
                             requiredDependents.join(QStringLiteral("、"))));
    }

    emit pluginsAboutToReload();
    if (!unloadAllProviders()) {
        emit pluginsChanged();
        return fail(m_lastError.isEmpty() ? QStringLiteral("插件卸载失败。") : m_lastError);
    }

    qDeleteAll(m_entries);
    m_entries.clear();

    const bool removed = QDir(installDirectory).removeRecursively();
    rebuildSearchPaths();
    QHash<QString, QString> manifestIds;
    for (const QString &path : std::as_const(m_searchPaths))
        scanPluginDirectory(path, manifestIds);
    resolveDependencies();
    emit pluginsChanged();

    if (!removed) {
        return fail(QStringLiteral("插件已卸载，但删除文件失败：%1").arg(installDirectory));
    }
    setLastError(QString());
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("id"), providerId}};
}

bool PluginManager::unloadAllProviders()
{
    QList<PluginEntry *> pending;
    for (auto *entry : std::as_const(m_entries)) {
        if (entry->loader)
            pending.append(entry);
    }

    QString firstError;
    while (!pending.isEmpty()) {
        qsizetype selected = -1;
        for (qsizetype index = 0; index < pending.size(); ++index) {
            const PluginEntry *candidate = pending.at(index);
            bool hasLoadedDependent = false;
            for (qsizetype otherIndex = 0; otherIndex < pending.size(); ++otherIndex) {
                if (otherIndex == index)
                    continue;
                const PluginEntry *other = pending.at(otherIndex);
                for (const DependencySpec &spec : other->dependencySpecs) {
                    if (!spec.duplicate && spec.id == candidate->id) {
                        hasLoadedDependent = true;
                        break;
                    }
                }
                if (hasLoadedDependent)
                    break;
            }
            if (!hasLoadedDependent) {
                selected = index;
                break;
            }
        }
        if (selected < 0)
            selected = 0;

        auto *entry = pending.takeAt(selected);
        QString connectionError;
        if (!releaseConnectionObjects(entry, &connectionError)) {
            if (firstError.isEmpty())
                firstError = connectionError;
            break;
        }
        QPluginLoader *loader = entry->loader;
        if (!loader->unload()) {
            if (firstError.isEmpty())
                firstError = loader->errorString();
            break;
        }
        entry->loader = nullptr;
        entry->provider = nullptr;
        entry->algorithmProvider = nullptr;
        entry->connectionProvider = nullptr;
        entry->loadAttempted = false;
        entry->providerMetadata.clear();
        entry->connectionDirectoryReady = false;
        entry->connectionDescriptors.clear();
        delete loader;
    }
    if (!firstError.isEmpty()) {
        setLastError(QStringLiteral("插件卸载失败：%1").arg(firstError));
        return false;
    }
    return true;
}

QVariantMap PluginManager::providerInfo(const QString &providerId)
{
    auto *entry = entryById(providerId);
    if (!entry) {
        setLastError(QStringLiteral("Plugin provider not found: %1").arg(providerId));
        return {};
    }

    if (entry->kind == QStringLiteral("algorithm")) {
        if (!entry->algorithmProvider && !loadAlgorithmProvider(providerId))
            return entryInfo(entry);
    } else if (entry->kind == QStringLiteral("connection")) {
        if (!entry->connectionProvider && !loadConnectionProvider(providerId))
            return entryInfo(entry);
        if (!ensureConnectionDescriptors(entry))
            return entryInfo(entry);
    } else if (!entry->provider && !loadProvider(providerId)) {
        return entryInfo(entry);
    }

    QVariantMap info = entryInfo(entry);
    info.insert(QStringLiteral("providerMetadata"), entry->providerMetadata);
    if (entry->kind == QStringLiteral("connection")) {
        QStringList types;
        for (const QVariant &candidate : std::as_const(entry->connectionDescriptors)) {
            const QString type = candidate.toMap()
                    .value(QStringLiteral("type")).toString();
            if (!type.isEmpty())
                types.append(type);
        }
        info.insert(QStringLiteral("connectionTypes"), types);
    }
    return info;
}

QVariantList PluginManager::enumerateDevices(const QString &providerId)
{
    QMutexLocker locker(&m_enumerationMutex);
    auto *entry = entryById(providerId);
    auto *provider = loadProvider(providerId);
    if (!provider) {
        const QString error = entry ? entryErrorText(entry) : QString();
        if (!error.isEmpty())
            setLastError(error);
        return {};
    }

    QVariantList devices = provider->enumerateDevices();
    if (!provider->lastError().isEmpty())
        setLastError(provider->lastError());
    return devices;
}

QVariantMap PluginManager::enumerateDevicesForWorker(const QString &providerId)
{
    QMutexLocker locker(&m_enumerationMutex);
    auto *entry = entryById(providerId);
    if (!entry || !entry->provider || entry->kind != QStringLiteral("camera")) {
        return {{QStringLiteral("devices"), QVariantList{}},
                {QStringLiteral("error"),
                 QStringLiteral("Camera provider is not preloaded: %1").arg(providerId)}};
    }
    const QVariantList devices = entry->provider->enumerateDevices();
    return {{QStringLiteral("devices"), devices},
            {QStringLiteral("error"), entry->provider->lastError()}};
}

QVariantMap PluginManager::createCamera(const QString &providerId,
                                        const QString &instanceName,
                                        const QString &deviceId,
                                        const QVariantMap &config)
{
    auto *provider = loadProvider(providerId);
    if (!provider) {
        auto *entry = entryById(providerId);
        const QString detail = entry ? entryErrorText(entry) : QString();
        const QString error = !detail.isEmpty()
            ? detail
            : QStringLiteral("Camera provider could not be loaded: %1").arg(providerId);
        setLastError(error);
        return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), error}};
    }

    QVariantMap result = provider->createCamera(instanceName, deviceId, config);
    if (!result.value(QStringLiteral("ok")).toBool()) {
        QString error = result.value(QStringLiteral("error")).toString();
        if (error.isEmpty())
            error = provider->lastError();
        if (error.isEmpty())
            error = QStringLiteral("Camera provider failed to create %1").arg(instanceName);
        result.insert(QStringLiteral("error"), error);
        setLastError(error);
    }
    return result;
}

void PluginManager::destroyCamera(const QString &providerId, QObject *camera)
{
    auto *entry = entryById(providerId);
    if (!entry || !entry->provider) {
        if (camera)
            camera->deleteLater();
        return;
    }
    entry->provider->destroyCamera(camera);
}

QStringList PluginManager::algorithmTypes()
{
    QStringList types;
    for (auto *entry : m_entries) {
        if (entry->kind != QStringLiteral("algorithm"))
            continue;
        auto *provider = loadAlgorithmProvider(entry->id);
        if (!provider)
            continue;
        for (const QString &type : provider->algorithmTypes()) {
            if (!types.contains(type))
                types.append(type);
        }
    }
    types.sort();
    return types;
}

QStringList PluginManager::algorithmTypesForProvider(const QString &providerId)
{
    auto *entry = entryById(providerId);
    if (!entry || entry->kind != QStringLiteral("algorithm"))
        return {};
    auto *provider = loadAlgorithmProvider(providerId);
    return provider ? provider->algorithmTypes() : QStringList{};
}

QVariantMap PluginManager::createAlgorithmByType(const QString &instanceName,
                                                 const QString &type,
                                                 const QVariantMap &config)
{
    if (type.isEmpty()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("Algorithm type is empty")}};
    }

    for (auto *entry : m_entries) {
        if (entry->kind != QStringLiteral("algorithm"))
            continue;
        auto *provider = loadAlgorithmProvider(entry->id);
        if (!provider || !provider->algorithmTypes().contains(type))
            continue;

        QVariantMap result = provider->createAlgorithm(instanceName, type, config);
        result.insert(QStringLiteral("providerId"), entry->id);
        if (!result.value(QStringLiteral("ok")).toBool()) {
            QString error = result.value(QStringLiteral("error")).toString();
            if (error.isEmpty())
                error = provider->lastError();
            if (error.isEmpty()) {
                error = QStringLiteral("Algorithm provider failed to create %1")
                            .arg(instanceName);
            }
            result.insert(QStringLiteral("error"), error);
            setLastError(error);
        }
        return result;
    }

    const QString error = QStringLiteral("No plugin provider supports algorithm type: %1")
                              .arg(type);
    setLastError(error);
    return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), error}};
}

void PluginManager::destroyAlgorithm(const QString &providerId, QObject *algorithm)
{
    auto *entry = entryById(providerId);
    if (!entry || !entry->algorithmProvider) {
        if (algorithm)
            algorithm->deleteLater();
        return;
    }
    entry->algorithmProvider->destroyAlgorithm(algorithm);
}

QVariantList PluginManager::connectionTypeDescriptors()
{
    ++m_pluginNotificationSuppression;
    QVariantList result;
    for (auto *entry : std::as_const(m_entries)) {
        if (entry->kind != QStringLiteral("connection"))
            continue;
        if (!entry->connectionProvider) {
            QSet<QString> visiting;
            loadConnectionProviderInternal(entry, &visiting);
        }
        if (ensureConnectionDescriptors(entry))
            result.append(entry->connectionDescriptors);
    }
    --m_pluginNotificationSuppression;
    if (m_pluginNotificationSuppression == 0 && m_deferredPluginsChanged)
        notifyPluginsChanged();
    return result;
}

QVariantMap PluginManager::connectionTypeInfo(const QString &type)
{
    const QString wanted = type.trimmed();
    if (wanted.isEmpty())
        return {};
    const QVariantList descriptors = connectionTypeDescriptors();
    for (const QVariant &candidate : descriptors) {
        const QVariantMap descriptor = candidate.toMap();
        if (descriptor.value(QStringLiteral("type")).toString() == wanted)
            return descriptor;
    }
    return {};
}

QVariantMap PluginManager::createConnectionByType(
    const QString &instanceName, const QString &type, const QVariantMap &params)
{
    if (instanceName.trimmed().isEmpty()) {
        const QString error = QStringLiteral("连接名称不能为空");
        setLastError(error);
        return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), error}};
    }

    const QVariantList descriptors = connectionTypeDescriptors();
    Q_UNUSED(descriptors)
    PluginEntry *entry = connectionEntryForType(type.trimmed());
    auto *provider = entry ? entry->connectionProvider : nullptr;
    if (!entry || !provider) {
        QString detail = entry ? entryErrorText(entry) : QString();
        const QString error = detail.isEmpty()
                ? QStringLiteral("没有连接 Provider 支持类型：%1").arg(type)
                : detail;
        setLastError(error);
        return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), error}};
    }

    QVariantMap result = provider->createConnection(instanceName, type.trimmed(), params);
    QObject *connection =
            result.value(QStringLiteral("connection")).value<QObject *>();
    const QPointer<QObject> tracked(connection);
    const bool duplicateObject = !tracked.isNull()
            && std::any_of(entry->activeConnections.cbegin(),
                           entry->activeConnections.cend(),
                           [&tracked](const QPointer<QObject> &candidate) {
        return candidate == tracked;
    });
    if (!tracked.isNull() && !duplicateObject) {
        entry->activeConnections.append(tracked);
        connect(connection, &QObject::destroyed, this,
                [this, entry, tracked]() {
            entry->activeConnections.removeAll(tracked);
        });
    }

    if (!result.value(QStringLiteral("ok")).toBool()) {
        QString error = result.value(QStringLiteral("error")).toString();
        if (error.isEmpty())
            error = provider->lastError();
        if (error.isEmpty())
            error = QStringLiteral("连接 Provider 创建失败：%1").arg(instanceName);
        if (!tracked.isNull())
            provider->destroyConnection(connection);
        result.insert(QStringLiteral("connection"), QVariant());
        result.insert(QStringLiteral("error"), error);
        setLastError(error);
        return result;
    }

    if (tracked.isNull()) {
        const QString error =
                QStringLiteral("连接 Provider 未返回连接对象：%1").arg(instanceName);
        result.insert(QStringLiteral("ok"), false);
        result.insert(QStringLiteral("error"), error);
        setLastError(error);
        return result;
    }
    if (duplicateObject) {
        const QString error =
                QStringLiteral("连接 Provider 返回了已被管理的对象：%1").arg(instanceName);
        result.insert(QStringLiteral("ok"), false);
        result.insert(QStringLiteral("connection"), QVariant());
        result.insert(QStringLiteral("error"), error);
        setLastError(error);
        return result;
    }

    const QString objectName =
            connection->property("name").toString();
    const QString objectType =
            connection->property("connectionType").toString();
    if (!hasConnectionObjectContract(connection)
            || objectName != instanceName
            || objectType != type.trimmed()) {
        provider->destroyConnection(connection);
        const QString error =
                QStringLiteral("连接 Provider 返回的对象不符合连接契约：%1")
                    .arg(instanceName);
        result.insert(QStringLiteral("ok"), false);
        result.insert(QStringLiteral("connection"), QVariant());
        result.insert(QStringLiteral("error"), error);
        setLastError(error);
        return result;
    }

    result.insert(QStringLiteral("providerId"), entry->id);
    result.insert(QStringLiteral("providerVersion"), entry->version);
    setLastError(QString());
    return result;
}

void PluginManager::destroyConnection(const QString &providerId, QObject *connection)
{
    if (!connection)
        return;
    PluginEntry *entry = entryById(providerId);
    if (!entry || entry->kind != QStringLiteral("connection")
            || !entry->connectionProvider) {
        const QString error =
                QStringLiteral("连接 Provider 未加载，无法销毁对象：%1")
                    .arg(providerId);
        setLastError(error);
        return;
    }
    const bool owned = std::any_of(
            entry->activeConnections.cbegin(), entry->activeConnections.cend(),
            [connection](const QPointer<QObject> &candidate) {
        return candidate.data() == connection;
    });
    if (!owned) {
        const QString error =
                QStringLiteral("连接对象不属于 Provider：%1").arg(providerId);
        setLastError(error);
        return;
    }

    const QPointer<QObject> tracked(connection);
    entry->connectionProvider->destroyConnection(connection);
    if (!tracked.isNull()) {
        setLastError(
            QStringLiteral("连接 Provider 未同步销毁对象：%1").arg(providerId));
    } else {
        entry->activeConnections.removeAll(tracked);
        setLastError(QString());
    }
}

void PluginManager::rebuildSearchPaths()
{
    const QString previousUserDirectory = m_userPluginDirectory;
    QString userDirectory =
        qEnvironmentVariable("MACHINEVISION_USER_PLUGIN_PATH").trimmed();
    if (userDirectory.isEmpty()) {
        const QString baseDirectory = qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
        if (!baseDirectory.isEmpty()) {
            userDirectory = QDir(baseDirectory).filePath(QStringLiteral("Plugins"));
        } else {
            QString appData = QStandardPaths::writableLocation(
                QStandardPaths::AppDataLocation);
            if (appData.isEmpty())
                appData = QDir::home().filePath(QStringLiteral(".machinevision"));
            userDirectory = QDir(appData).filePath(QStringLiteral("plugins"));
        }
    }
    userDirectory = QDir::cleanPath(QDir(userDirectory).absolutePath());
    if (!userDirectory.isEmpty())
        QDir().mkpath(userDirectory);
    m_userPluginDirectory = userDirectory;

    QStringList paths;
    const QString envPath = qEnvironmentVariable("MACHINEVISION_PLUGIN_PATH");
    if (!envPath.isEmpty()) {
        const auto values = envPath.split(QDir::listSeparator(), Qt::SkipEmptyParts);
        for (const QString &value : values)
            paths.append(QDir::cleanPath(value));
    }
    if (!m_userPluginDirectory.isEmpty())
        paths.append(m_userPluginDirectory);

    const QString appDir = QCoreApplication::applicationDirPath();
#ifdef Q_OS_MACOS
    paths.append(QDir::cleanPath(appDir + QStringLiteral("/../PlugIns/MachineVision")));
#endif
    paths.append(QDir::cleanPath(appDir + QStringLiteral("/plugins")));
    paths.append(QDir::cleanPath(appDir + QStringLiteral("/../../../plugins")));

    QStringList uniquePaths;
    QSet<QString> seen;
    for (const QString &path : paths) {
        const QString absolutePath = QDir(path).absolutePath();
        if (seen.contains(absolutePath) || !QDir(absolutePath).exists())
            continue;
        seen.insert(absolutePath);
        uniquePaths.append(absolutePath);
    }

    if (m_searchPaths != uniquePaths) {
        m_searchPaths = uniquePaths;
        emit searchPathsChanged();
    } else if (previousUserDirectory != m_userPluginDirectory) {
        emit searchPathsChanged();
    }
}

void PluginManager::scanPluginDirectory(const QString &directory,
                                        QHash<QString, QString> &manifestIds)
{
    QDirIterator it(directory, {QStringLiteral("*.json")}, QDir::Files,
                    QDirIterator::Subdirectories);
    while (it.hasNext()) {
        const QString path = it.next();
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly))
            continue;

        QJsonParseError parseError{};
        const QJsonDocument document = QJsonDocument::fromJson(file.readAll(), &parseError);
        if (parseError.error != QJsonParseError::NoError || !document.isObject())
            continue;

        const QJsonObject object = document.object();
        const QString id = object.value(QStringLiteral("id")).toString();
        const QString kind = object.value(QStringLiteral("kind")).toString();
        if (!object.value(QStringLiteral("plugin")).toBool()
            || id.isEmpty()
            || !isSupportedPluginKind(kind)) {
            continue;
        }

        if (manifestIds.contains(id)) {
            qWarning() << "PluginManager: duplicate plugin id" << id << "at" << path;
            continue;
        }

        auto *entry = new PluginEntry;
        entry->manifestPath = QFileInfo(path).absoluteFilePath();
        entry->id = id;
        entry->name = object.value(QStringLiteral("name")).toString(id);
        entry->kind = kind;
        entry->version = object.value(QStringLiteral("version")).toString();
        entry->apiVersion = object.value(QStringLiteral("apiVersion")).toInt();
        entry->libraryStem = object.value(QStringLiteral("libraryStem")).toString();
        entry->priority = object.value(QStringLiteral("priority")).toInt();
        parseDependencyDeclarations(object.value(QStringLiteral("dependencies")),
                                    object.contains(QStringLiteral("dependencies")),
                                    &entry->dependencySpecs,
                                    &entry->dependencyDeclarationIssues);

        if (entry->apiVersion != 1 || entry->libraryStem.isEmpty()) {
            entry->error = QStringLiteral("Unsupported or incomplete plugin manifest: %1").arg(path);
        } else {
            entry->libraryPath = findLibraryPath(entry);
            if (entry->libraryPath.isEmpty())
                entry->error = QStringLiteral("Plugin library not found for %1").arg(entry->libraryStem);
        }

        manifestIds.insert(id, entry->manifestPath);
        m_entries.append(entry);
    }
}

void PluginManager::resolveDependencies()
{
    QHash<QString, PluginEntry *> byId;
    for (auto *entry : std::as_const(m_entries)) {
        entry->dependencyReport.clear();
        entry->dependencyIssues = entry->dependencyDeclarationIssues;
        entry->dependents.clear();
        entry->dependentRelations.clear();
        entry->dependencyBlocked = !entry->dependencyDeclarationIssues.isEmpty();
        if (!entry->id.isEmpty())
            byId.insert(entry->id, entry);
    }

    QHash<QString, QStringList> edges;
    for (auto *entry : std::as_const(m_entries)) {
        QStringList entryEdges;
        QSet<QString> seenEdges;
        for (const DependencySpec &spec : entry->dependencySpecs) {
            if (spec.duplicate || spec.id.isEmpty())
                continue;
            auto *dependency = byId.value(spec.id, nullptr);
            if (!dependency || seenEdges.contains(spec.id))
                continue;
            seenEdges.insert(spec.id);
            entryEdges.append(spec.id);
            if (dependency != entry && !dependency->dependents.contains(entry->id)) {
                dependency->dependents.append(entry->id);
                QVariantMap relation{
                    {QStringLiteral("id"), entry->id},
                    {QStringLiteral("optional"), spec.optional}
                };
                if (spec.hasVersion)
                    relation.insert(QStringLiteral("version"), spec.version);
                if (spec.hasMinVersion)
                    relation.insert(QStringLiteral("minVersion"), spec.minVersion);
                if (spec.hasMaxVersion)
                    relation.insert(QStringLiteral("maxVersion"), spec.maxVersion);
                dependency->dependentRelations.append(relation);
            }
        }
        edges.insert(entry->id, entryEdges);
    }

    QHash<QString, int> visitState;
    QStringList stack;
    QHash<QString, QStringList> cycleMessages;
    QSet<QString> cycleEdges;
    std::function<void(const QString &)> visit = [&](const QString &id) {
        visitState.insert(id, 1);
        stack.append(id);
        const QStringList dependencies = edges.value(id);
        for (const QString &dependencyId : dependencies) {
            const int state = visitState.value(dependencyId, 0);
            if (state == 0) {
                visit(dependencyId);
            } else if (state == 1) {
                const qsizetype start = stack.indexOf(dependencyId);
                if (start < 0)
                    continue;
                QStringList cyclePath;
                for (qsizetype index = start; index < stack.size(); ++index)
                    cyclePath.append(stack.at(index));
                cyclePath.append(dependencyId);
                const QString cycleMessage = QStringLiteral("依赖循环：%1")
                                                 .arg(cyclePath.join(QStringLiteral(" → ")));
                for (qsizetype index = start; index < stack.size(); ++index) {
                    const QString &from = stack.at(index);
                    const QString &to = index + 1 < stack.size()
                        ? stack.at(index + 1)
                        : dependencyId;
                    cycleEdges.insert(dependencyEdgeKey(from, to));
                    QStringList messages = cycleMessages.value(from);
                    if (!messages.contains(cycleMessage)) {
                        messages.append(cycleMessage);
                        cycleMessages.insert(from, messages);
                    }
                }
            }
        }
        stack.removeLast();
        visitState.insert(id, 2);
    };

    for (const auto *entry : std::as_const(m_entries)) {
        if (visitState.value(entry->id, 0) == 0)
            visit(entry->id);
    }

    for (auto *entry : std::as_const(m_entries)) {
        QVariantList report;
        QStringList issues = entry->dependencyIssues;
        bool blocked = entry->dependencyBlocked;
        const auto appendIssue = [&issues](const QString &message) {
            if (!message.isEmpty() && !issues.contains(message))
                issues.append(message);
        };
        for (const QString &message : cycleMessages.value(entry->id)) {
            appendIssue(message);
            blocked = true;
        }

        for (const DependencySpec &spec : entry->dependencySpecs) {
            if (spec.duplicate)
                continue;

            auto *dependency = byId.value(spec.id, nullptr);
            QString status;
            bool blocking = false;
            QString message;
            const bool selfDependency = spec.id == entry->id;
            const QString edge = dependencyEdgeKey(entry->id, spec.id);

            if (selfDependency) {
                status = QStringLiteral("cycle");
                blocking = true;
                message = QStringLiteral("插件不能依赖自身：%1").arg(spec.id);
                appendIssue(message);
            } else if (cycleEdges.contains(edge)) {
                status = QStringLiteral("cycle");
                blocking = true;
                const QStringList messages = cycleMessages.value(entry->id);
                message = messages.isEmpty()
                    ? QStringLiteral("依赖循环涉及 %1").arg(spec.id)
                    : messages.first();
            } else if (!spec.versionSpecValid) {
                status = QStringLiteral("version-mismatch");
                blocking = true;
                message = QStringLiteral("依赖 %1 的版本规格无效：%2")
                              .arg(spec.id, spec.declarationError);
            } else if (!dependency) {
                if (spec.optional) {
                    status = QStringLiteral("optional-missing");
                    blocking = false;
                    message = QStringLiteral("可选依赖未安装：%1").arg(spec.id);
                } else {
                    status = QStringLiteral("missing");
                    blocking = true;
                    const QString constraint = describeDependencyConstraint(spec);
                    message = constraint.isEmpty()
                        ? QStringLiteral("缺少必需依赖：%1").arg(spec.id)
                        : QStringLiteral("缺少必需依赖：%1（要求 %2）")
                              .arg(spec.id, constraint);
                    appendIssue(message);
                }
            } else {
                QString mismatchReason;
                if (dependencyVersionSatisfies(spec, dependency->version,
                                               &mismatchReason)) {
                    status = QStringLiteral("satisfied");
                    blocking = false;
                } else {
                    status = QStringLiteral("version-mismatch");
                    blocking = true;
                    message = QStringLiteral("依赖版本不满足：%1（%2）")
                                  .arg(spec.id, mismatchReason);
                    appendIssue(message);
                }
            }

            if (!spec.declarationValid) {
                if (!blocking && status == QStringLiteral("satisfied"))
                    status = QStringLiteral("invalid");
                blocking = true;
                if (!spec.declarationError.isEmpty()
                    && !message.contains(spec.declarationError)) {
                    message = message.isEmpty()
                        ? spec.declarationError
                        : message + QStringLiteral("；") + spec.declarationError;
                }
            }
            if (blocking)
                blocked = true;

            QVariantMap item = spec.extensions;
            item.insert(QStringLiteral("id"), spec.id);
            item.insert(QStringLiteral("optional"), spec.optional);
            if (spec.hasVersion)
                item.insert(QStringLiteral("version"), spec.version);
            if (spec.hasMinVersion)
                item.insert(QStringLiteral("minVersion"), spec.minVersion);
            if (spec.hasMaxVersion)
                item.insert(QStringLiteral("maxVersion"), spec.maxVersion);
            item.insert(QStringLiteral("installedVersion"),
                        dependency ? dependency->version : QString());
            item.insert(QStringLiteral("installedStatus"),
                        dependency ? entryStatus(dependency) : QStringLiteral("missing"));
            item.insert(QStringLiteral("status"), status);
            item.insert(QStringLiteral("blocking"), blocking);
            item.insert(QStringLiteral("message"), message);
            report.append(item);
        }

        entry->dependencyIssues = issues;
        entry->dependencyReport = report;
        entry->dependencyBlocked = blocked;
    }

    bool propagated = true;
    while (propagated) {
        propagated = false;
        for (auto *entry : std::as_const(m_entries)) {
            QVariantList report = entry->dependencyReport;
            QStringList issues = entry->dependencyIssues;
            bool entryBlocked = entry->dependencyBlocked;

            for (qsizetype index = 0; index < report.size(); ++index) {
                QVariantMap item = report.at(index).toMap();
                if (item.value(QStringLiteral("blocking")).toBool())
                    continue;

                const QString dependencyId =
                    item.value(QStringLiteral("id")).toString();
                auto *dependency = byId.value(dependencyId, nullptr);
                if (!dependency || dependency == entry
                    || !dependency->dependencyBlocked) {
                    continue;
                }

                QString message =
                    QStringLiteral("依赖插件不可用：%1").arg(dependencyId);
                const QString details = entryErrorText(dependency);
                if (!details.isEmpty())
                    message += QStringLiteral("（%1）").arg(details);

                item.insert(QStringLiteral("status"),
                            QStringLiteral("unavailable"));
                item.insert(QStringLiteral("blocking"), true);
                item.insert(QStringLiteral("message"), message);
                report[index] = item;
                if (!issues.contains(message))
                    issues.append(message);
                entryBlocked = true;
                propagated = true;
            }

            entry->dependencyIssues = issues;
            entry->dependencyReport = report;
            entry->dependencyBlocked = entryBlocked;
        }
    }
}

bool PluginManager::ensureDependenciesLoaded(PluginEntry *entry,
                                             QSet<QString> *visiting,
                                             QString *failedDependency)
{
    if (!entry)
        return false;
    if (entry->dependencyBlocked) {
        if (failedDependency)
            *failedDependency = entry->id;
        return false;
    }

    QSet<QString> localVisiting;
    if (!visiting)
        visiting = &localVisiting;

    for (const DependencySpec &spec : entry->dependencySpecs) {
        if (spec.duplicate)
            continue;
        auto *dependency = entryById(spec.id);
        if (!dependency) {
            if (spec.optional)
                continue;
            if (failedDependency)
                *failedDependency = spec.id;
            return false;
        }

        bool loaded = false;
        if (dependency->kind == QStringLiteral("camera"))
            loaded = loadProviderInternal(dependency, visiting) != nullptr;
        else if (dependency->kind == QStringLiteral("algorithm"))
            loaded = loadAlgorithmProviderInternal(dependency, visiting) != nullptr;
        else if (dependency->kind == QStringLiteral("connection"))
            loaded = loadConnectionProviderInternal(dependency, visiting) != nullptr;
        if (!loaded) {
            if (failedDependency)
                *failedDependency = dependency->id;
            return false;
        }
    }
    return true;
}

ICameraProvider *PluginManager::loadProvider(const QString &providerId)
{
    auto *entry = entryById(providerId);
    if (!entry || entry->kind != QStringLiteral("camera"))
        return nullptr;
    if (entry->provider)
        return entry->provider;
    QSet<QString> visiting;
    return loadProviderInternal(entry, &visiting);
}

ICameraProvider *PluginManager::loadProviderInternal(PluginEntry *entry,
                                                     QSet<QString> *visiting)
{
    if (!entry || entry->kind != QStringLiteral("camera"))
        return nullptr;
    if (entry->provider)
        return entry->provider;
    if (entry->dependencyBlocked || entry->loadAttempted)
        return nullptr;

    QSet<QString> localVisiting;
    if (!visiting)
        visiting = &localVisiting;
    if (visiting->contains(entry->id)) {
        if (entry->error.isEmpty())
            entry->error = QStringLiteral("检测到插件循环依赖：%1").arg(entry->id);
        return nullptr;
    }

    entry->loadAttempted = true;
    if (!entry->error.isEmpty())
        return nullptr;

    const VisitingGuard visitingGuard(visiting, entry->id);
    QString failedDependency;
    if (!ensureDependenciesLoaded(entry, visiting, &failedDependency)) {
        PluginEntry *failedEntry = entryById(failedDependency);
        const QString detail = failedEntry ? entryErrorText(failedEntry) : QString();
        entry->error = QStringLiteral("依赖加载失败：%1").arg(failedDependency);
        if (!detail.isEmpty())
            entry->error += QStringLiteral("（%1）").arg(detail);
        notifyPluginsChanged();
        return nullptr;
    }

    auto *loader = new QPluginLoader(entry->libraryPath, this);
    QObject *instance = loader->instance();
    if (!instance) {
        entry->error = loader->errorString();
        delete loader;
        notifyPluginsChanged();
        return nullptr;
    }

    auto *provider = qobject_cast<ICameraProvider *>(instance);
    if (!provider) {
        entry->error = QStringLiteral("Plugin does not implement ICameraProvider");
        delete instance;   // QPluginLoader 不拥有根实例，失败分支需自行释放避免泄漏
        loader->unload();
        delete loader;
        notifyPluginsChanged();
        return nullptr;
    }

    const QJsonObject metadata = loader->metaData()
        .value(QStringLiteral("MetaData")).toObject();
    const int embeddedApiVersion = metadata.value(QStringLiteral("apiVersion")).toInt();
    if (embeddedApiVersion > 0 && embeddedApiVersion != entry->apiVersion) {
        entry->error = QStringLiteral("Plugin API version mismatch: manifest=%1, library=%2")
                           .arg(entry->apiVersion)
                           .arg(embeddedApiVersion);
        delete instance;
        loader->unload();
        delete loader;
        notifyPluginsChanged();
        return nullptr;
    }

    entry->loader = loader;
    entry->provider = provider;
    entry->providerMetadata = provider->metadata();
    entry->error.clear();
    setLastError(QString());
    notifyPluginsChanged();
    return provider;
}

IAlgorithmProvider *PluginManager::loadAlgorithmProvider(const QString &providerId)
{
    auto *entry = entryById(providerId);
    if (!entry || entry->kind != QStringLiteral("algorithm"))
        return nullptr;
    if (entry->algorithmProvider)
        return entry->algorithmProvider;
    QSet<QString> visiting;
    return loadAlgorithmProviderInternal(entry, &visiting);
}

IAlgorithmProvider *PluginManager::loadAlgorithmProviderInternal(
    PluginEntry *entry, QSet<QString> *visiting)
{
    if (!entry || entry->kind != QStringLiteral("algorithm"))
        return nullptr;
    if (entry->algorithmProvider)
        return entry->algorithmProvider;
    if (entry->dependencyBlocked || entry->loadAttempted)
        return nullptr;

    QSet<QString> localVisiting;
    if (!visiting)
        visiting = &localVisiting;
    if (visiting->contains(entry->id)) {
        if (entry->error.isEmpty())
            entry->error = QStringLiteral("检测到插件循环依赖：%1").arg(entry->id);
        return nullptr;
    }

    entry->loadAttempted = true;
    if (!entry->error.isEmpty())
        return nullptr;

    const VisitingGuard visitingGuard(visiting, entry->id);
    QString failedDependency;
    if (!ensureDependenciesLoaded(entry, visiting, &failedDependency)) {
        PluginEntry *failedEntry = entryById(failedDependency);
        const QString detail = failedEntry ? entryErrorText(failedEntry) : QString();
        entry->error = QStringLiteral("依赖加载失败：%1").arg(failedDependency);
        if (!detail.isEmpty())
            entry->error += QStringLiteral("（%1）").arg(detail);
        notifyPluginsChanged();
        return nullptr;
    }

    auto *loader = new QPluginLoader(entry->libraryPath, this);
    QObject *instance = loader->instance();
    if (!instance) {
        entry->error = loader->errorString();
        delete loader;
        notifyPluginsChanged();
        return nullptr;
    }

    auto *provider = qobject_cast<IAlgorithmProvider *>(instance);
    if (!provider) {
        entry->error = QStringLiteral("Plugin does not implement IAlgorithmProvider");
        delete instance;
        loader->unload();
        delete loader;
        notifyPluginsChanged();
        return nullptr;
    }

    const QJsonObject metadata = loader->metaData()
        .value(QStringLiteral("MetaData")).toObject();
    const int embeddedApiVersion = metadata.value(QStringLiteral("apiVersion")).toInt();
    if (embeddedApiVersion > 0 && embeddedApiVersion != entry->apiVersion) {
        entry->error = QStringLiteral("Plugin API version mismatch: manifest=%1, library=%2")
                           .arg(entry->apiVersion)
                           .arg(embeddedApiVersion);
        delete instance;
        loader->unload();
        delete loader;
        notifyPluginsChanged();
        return nullptr;
    }

    entry->loader = loader;
    entry->algorithmProvider = provider;
    entry->providerMetadata = provider->metadata();
    entry->error.clear();
    setLastError(QString());
    notifyPluginsChanged();
    return provider;
}

IConnectionProvider *PluginManager::loadConnectionProvider(
    const QString &providerId)
{
    auto *entry = entryById(providerId);
    if (!entry || entry->kind != QStringLiteral("connection"))
        return nullptr;
    if (entry->connectionProvider)
        return entry->connectionProvider;
    QSet<QString> visiting;
    return loadConnectionProviderInternal(entry, &visiting);
}

IConnectionProvider *PluginManager::loadConnectionProviderInternal(
    PluginEntry *entry, QSet<QString> *visiting)
{
    if (!entry || entry->kind != QStringLiteral("connection"))
        return nullptr;
    if (entry->connectionProvider)
        return entry->connectionProvider;
    if (entry->dependencyBlocked || entry->loadAttempted)
        return nullptr;

    QSet<QString> localVisiting;
    if (!visiting)
        visiting = &localVisiting;
    if (visiting->contains(entry->id)) {
        if (entry->error.isEmpty())
            entry->error = QStringLiteral("检测到插件循环依赖：%1").arg(entry->id);
        return nullptr;
    }

    entry->loadAttempted = true;
    if (!entry->error.isEmpty())
        return nullptr;

    const VisitingGuard visitingGuard(visiting, entry->id);
    QString failedDependency;
    if (!ensureDependenciesLoaded(entry, visiting, &failedDependency)) {
        PluginEntry *failedEntry = entryById(failedDependency);
        const QString detail = failedEntry ? entryErrorText(failedEntry) : QString();
        entry->error = QStringLiteral("依赖加载失败：%1").arg(failedDependency);
        if (!detail.isEmpty())
            entry->error += QStringLiteral("（%1）").arg(detail);
        notifyPluginsChanged();
        return nullptr;
    }

    auto *loader = new QPluginLoader(entry->libraryPath, this);
    QObject *instance = loader->instance();
    if (!instance) {
        entry->error = loader->errorString();
        delete loader;
        notifyPluginsChanged();
        return nullptr;
    }

    auto *provider = qobject_cast<IConnectionProvider *>(instance);
    if (!provider) {
        entry->error =
                QStringLiteral("Plugin does not implement IConnectionProvider");
        delete instance;
        loader->unload();
        delete loader;
        notifyPluginsChanged();
        return nullptr;
    }

    const QJsonObject metadata = loader->metaData()
        .value(QStringLiteral("MetaData")).toObject();
    const int embeddedApiVersion =
            metadata.value(QStringLiteral("apiVersion")).toInt();
    if (embeddedApiVersion > 0 && embeddedApiVersion != entry->apiVersion) {
        entry->error =
                QStringLiteral("Plugin API version mismatch: manifest=%1, library=%2")
                    .arg(entry->apiVersion)
                    .arg(embeddedApiVersion);
        delete instance;
        loader->unload();
        delete loader;
        notifyPluginsChanged();
        return nullptr;
    }

    entry->loader = loader;
    entry->connectionProvider = provider;
    entry->providerMetadata = provider->metadata();
    entry->connectionDirectoryReady = false;
    entry->connectionDescriptors.clear();
    entry->error.clear();
    setLastError(QString());
    notifyPluginsChanged();
    return provider;
}

bool PluginManager::ensureConnectionDescriptors(PluginEntry *entry)
{
    if (!entry || entry->kind != QStringLiteral("connection"))
        return false;
    if (entry->connectionDirectoryReady)
        return entry->connectionProvider && entry->error.isEmpty();
    if (!entry->connectionProvider)
        return false;

    entry->connectionDirectoryReady = true;
    entry->connectionDescriptors.clear();
    if (entry->dependencyBlocked) {
        entry->error = entryErrorText(entry);
        return false;
    }

    const QVariantList rawDescriptors =
            entry->connectionProvider->connectionDescriptors();
    if (rawDescriptors.isEmpty()) {
        retireConnectionProvider(
            entry, QStringLiteral("连接 Provider 未声明任何连接类型：%1").arg(entry->id));
        notifyPluginsChanged();
        return false;
    }

    QVariantList normalized;
    QSet<QString> types;
    for (const QVariant &rawEntry : rawDescriptors) {
        if (rawEntry.typeId() != QMetaType::QVariantMap) {
            retireConnectionProvider(
                entry, QStringLiteral("连接 Provider 返回了非对象描述符：%1")
                           .arg(entry->id));
            notifyPluginsChanged();
            return false;
        }
        QString error;
        QVariantMap descriptor = ConnectionTypeSchema::normalizeProviderDescriptor(
            rawEntry.toMap(), entry->id, &error);
        if (descriptor.isEmpty()) {
            retireConnectionProvider(entry, error);
            notifyPluginsChanged();
            return false;
        }
        const QString type =
                descriptor.value(QStringLiteral("type")).toString();
        if (types.contains(type)) {
            retireConnectionProvider(
                entry, QStringLiteral("连接 Provider 声明了重复类型：%1").arg(type));
            notifyPluginsChanged();
            return false;
        }
        types.insert(type);
        descriptor.insert(QStringLiteral("providerId"), entry->id);
        descriptor.insert(QStringLiteral("providerVersion"), entry->version);
        normalized.append(descriptor);
    }

    entry->connectionDescriptors = normalized;
    entry->error.clear();
    return true;
}

PluginManager::PluginEntry *PluginManager::connectionEntryForType(
    const QString &type)
{
    for (auto *entry : std::as_const(m_entries)) {
        if (entry->kind != QStringLiteral("connection")
                || !entry->connectionDirectoryReady
                || !entry->connectionProvider) {
            continue;
        }
        for (const QVariant &candidate : std::as_const(entry->connectionDescriptors)) {
            if (candidate.toMap().value(QStringLiteral("type")).toString() == type)
                return entry;
        }
    }
    return nullptr;
}

bool PluginManager::releaseConnectionObjects(PluginEntry *entry, QString *error)
{
    if (!entry || entry->activeConnections.isEmpty())
        return true;

    const QList<QPointer<QObject>> pending = entry->activeConnections;
    for (const QPointer<QObject> &connection : pending) {
        if (!connection.isNull() && entry->connectionProvider)
            entry->connectionProvider->destroyConnection(connection);
    }

    entry->activeConnections.erase(
        std::remove_if(entry->activeConnections.begin(),
                       entry->activeConnections.end(),
                       [](const QPointer<QObject> &connection) {
        return connection.isNull();
    }), entry->activeConnections.end());
    if (entry->activeConnections.isEmpty())
        return true;

    if (error) {
        *error = entry->connectionProvider
                ? QStringLiteral("连接 Provider 未能同步销毁其对象：%1").arg(entry->id)
                : QStringLiteral("连接 Provider 已不可用，仍有连接对象存活：%1")
                      .arg(entry->id);
    }
    return false;
}

void PluginManager::retireConnectionProvider(PluginEntry *entry,
                                             const QString &error)
{
    if (!entry)
        return;
    entry->connectionDirectoryReady = true;
    entry->connectionDescriptors.clear();
    entry->connectionProvider = nullptr;
    entry->error = error;

    QPluginLoader *loader = entry->loader;
    entry->loader = nullptr;
    if (!loader)
        return;
    if (loader->unload()) {
        delete loader;
    } else {
        // 保留 loader，后续重载或析构时再尝试；connectionProvider 已清空，
        // 因而此插件不会进入连接目录或创建新对象。
        entry->loader = loader;
    }
}

void PluginManager::notifyPluginsChanged()
{
    if (m_pluginNotificationSuppression > 0) {
        m_deferredPluginsChanged = true;
        return;
    }
    m_deferredPluginsChanged = false;
    emit pluginsChanged();
}

QString PluginManager::findLibraryPath(const PluginEntry *entry) const
{
    const QDir directory = QFileInfo(entry->manifestPath).absoluteDir();
    const auto files = directory.entryInfoList(QDir::Files | QDir::NoDotAndDotDot);
    for (const QFileInfo &file : files) {
        if (!QLibrary::isLibrary(file.absoluteFilePath()))
            continue;
        if (file.fileName().contains(entry->libraryStem, Qt::CaseInsensitive))
            return file.absoluteFilePath();
    }
    return {};
}

PluginManager::PluginEntry *PluginManager::entryById(const QString &providerId) const
{
    for (auto *entry : m_entries) {
        if (entry->id == providerId)
            return entry;
    }
    return nullptr;
}

QString PluginManager::entryStatus(const PluginEntry *entry) const
{
    if (!entry)
        return {};
    if (entry->provider || entry->algorithmProvider
            || entry->connectionProvider)
        return QStringLiteral("loaded");
    if (entry->dependencyBlocked)
        return QStringLiteral("blocked");
    if (entry->loadAttempted || !entry->error.isEmpty())
        return QStringLiteral("failed");
    return QStringLiteral("discovered");
}

QString PluginManager::entryErrorText(const PluginEntry *entry) const
{
    if (!entry)
        return {};
    QStringList parts;
    for (const QString &issue : entry->dependencyIssues) {
        if (!issue.isEmpty() && !parts.contains(issue))
            parts.append(issue);
    }
    if (!entry->error.isEmpty() && !parts.contains(entry->error))
        parts.append(entry->error);
    return parts.join(QStringLiteral("；"));
}

QVariantMap PluginManager::entryInfo(const PluginEntry *entry) const
{
    QVariantList dependencies = entry->dependencyReport;
    for (qsizetype index = 0; index < dependencies.size(); ++index) {
        QVariantMap item = dependencies.at(index).toMap();
        const PluginEntry *dependency =
            entryById(item.value(QStringLiteral("id")).toString());
        item.insert(QStringLiteral("installedVersion"),
                    dependency ? dependency->version : QString());
        item.insert(QStringLiteral("installedStatus"),
                    dependency ? entryStatus(dependency)
                               : QStringLiteral("missing"));
        dependencies[index] = item;
    }

    const bool removable = pathWithin(entry->manifestPath, m_userPluginDirectory);

    return {
        {QStringLiteral("id"), entry->id},
        {QStringLiteral("name"), entry->name},
        {QStringLiteral("kind"), entry->kind},
        {QStringLiteral("version"), entry->version},
        {QStringLiteral("apiVersion"), entry->apiVersion},
        {QStringLiteral("priority"), entry->priority},
        {QStringLiteral("status"), entryStatus(entry)},
        {QStringLiteral("error"), entryErrorText(entry)},
        {QStringLiteral("dependencies"), dependencies},
        {QStringLiteral("dependencyIssues"), entry->dependencyIssues},
        {QStringLiteral("dependents"), entry->dependents},
        {QStringLiteral("dependentRelations"), entry->dependentRelations},
        {QStringLiteral("source"), removable ? QStringLiteral("user")
                                             : QStringLiteral("bundled")},
        {QStringLiteral("removable"), removable},
        {QStringLiteral("installDirectory"),
         QFileInfo(entry->manifestPath).absolutePath()},
        {QStringLiteral("manifestPath"), entry->manifestPath},
        {QStringLiteral("libraryPath"), entry->libraryPath}
    };
}

bool PluginManager::ensureManagementPermission(const QString &action)
{
    if (AuthManager::permit(QStringLiteral("camera.configure"), action))
        return true;
    const AuthManager *auth = AuthManager::instance();
    const QString error = auth && !auth->lastError().isEmpty()
        ? auth->lastError()
        : QStringLiteral("当前用户无权执行：%1").arg(action);
    setLastError(error);
    return false;
}

void PluginManager::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}
