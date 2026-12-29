#include "CameraRecipeManager.h"
#include "CameraParameterSchema.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSaveFile>
#include <QUuid>

namespace {
QString defaultStorageDirectory()
{
    const QString overridePath = qEnvironmentVariable("MACHINEVISION_RECIPE_DIR");
    if (!overridePath.trimmed().isEmpty())
        return QDir(overridePath).absolutePath();

    const QString baseOverride = qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
    const QString base = QDir::cleanPath(baseOverride.isEmpty()
        ? QCoreApplication::applicationDirPath() + QStringLiteral("/../../..")
        : baseOverride);
    return base + QStringLiteral("/Recipes/Cameras");
}

QString normalizedId(const QString &id)
{
    QString value = id.trimmed();
    value.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9_-]")),
                  QStringLiteral("_"));
    return value;
}
}

CameraRecipeManager::CameraRecipeManager(QObject *parent)
    : QObject(parent)
    , m_storageDirectory(defaultStorageDirectory())
{
    refresh();
}

QString CameraRecipeManager::storageDirectory() const
{
    return m_storageDirectory;
}

void CameraRecipeManager::refresh()
{
    QDir().mkpath(m_storageDirectory);
    const QFileInfoList files = QDir(m_storageDirectory).entryInfoList(
        {QStringLiteral("*.json")}, QDir::Files, QDir::Time);

    QVariantList recipes;
    for (const QFileInfo &file : files) {
        QFile input(file.absoluteFilePath());
        if (!input.open(QIODevice::ReadOnly))
            continue;
        const QJsonDocument document = QJsonDocument::fromJson(input.readAll());
        if (!document.isObject())
            continue;
        const QJsonObject object = document.object();
        const QString id = object.value(QStringLiteral("id"))
                               .toString(file.completeBaseName());
        recipes.append(QVariantMap{
            {QStringLiteral("id"), id},
            {QStringLiteral("name"),
             object.value(QStringLiteral("name")).toString(id)},
            {QStringLiteral("cameraName"),
             object.value(QStringLiteral("cameraName")).toString()},
            {QStringLiteral("providerId"),
             object.value(QStringLiteral("providerId")).toString()},
            {QStringLiteral("deviceId"),
             object.value(QStringLiteral("deviceId")).toString()},
            {QStringLiteral("schemaId"),
             object.value(QStringLiteral("schemaId")).toString()},
            {QStringLiteral("schemaVersion"),
             object.value(QStringLiteral("schemaVersion")).toInt()},
            {QStringLiteral("schemaFingerprint"),
             object.value(QStringLiteral("schemaFingerprint")).toString()},
            {QStringLiteral("updatedAt"),
             object.value(QStringLiteral("updatedAt")).toString()},
            {QStringLiteral("fileName"), file.fileName()}
        });
    }

    m_recipes = recipes;
    emit recipesChanged();
}

QString CameraRecipeManager::saveRecipe(const QString &id,
                                        const QString &name,
                                        const QVariantMap &payload)
{
    const QString recipeName = name.trimmed();
    if (recipeName.isEmpty()) {
        setLastError(QStringLiteral("配方名称不能为空"));
        return {};
    }

    QString recipeId = normalizedId(id);
    if (recipeId.isEmpty()) {
        recipeId = QUuid::createUuid().toString(QUuid::WithoutBraces);
    }

    const QString path = filePathForId(recipeId);
    QJsonObject previousObject;
    if (QFile::exists(path)) {
        QFile existing(path);
        if (existing.open(QIODevice::ReadOnly))
            previousObject = QJsonDocument::fromJson(existing.readAll()).object();
    }
    // Preserve top-level extensions and opaque parameter keys when updating a
    // preset; payload fields overlay the previous object key by key.
    QJsonObject object = previousObject;
    const QJsonObject payloadObject = QJsonObject::fromVariantMap(payload);
    for (auto it = payloadObject.constBegin(); it != payloadObject.constEnd(); ++it) {
        if (it.key() == QStringLiteral("parameters") && it.value().isObject()) {
            QJsonObject parameters =
                previousObject.value(QStringLiteral("parameters")).toObject();
            const QJsonObject incoming = it.value().toObject();
            for (auto paramIt = incoming.constBegin();
                 paramIt != incoming.constEnd(); ++paramIt) {
                parameters.insert(paramIt.key(), paramIt.value());
            }
            object.insert(QStringLiteral("parameters"), parameters);
        } else {
            object.insert(it.key(), it.value());
        }
    }
    if (!object.contains(QStringLiteral("parameters")))
        object.insert(QStringLiteral("parameters"), QJsonObject{});
    if (!object.contains(QStringLiteral("createdAt")))
        object.insert(QStringLiteral("createdAt"), QDateTime::currentDateTimeUtc().toString(Qt::ISODate));
    object.insert(QStringLiteral("version"), 1);
    object.insert(QStringLiteral("id"), recipeId);
    object.insert(QStringLiteral("name"), recipeName);
    object.insert(QStringLiteral("updatedAt"),
                  QDateTime::currentDateTimeUtc().toString(Qt::ISODate));

    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly)) {
        setLastError(QStringLiteral("无法写入配方：%1").arg(file.errorString()));
        return {};
    }
    file.write(QJsonDocument(object).toJson(QJsonDocument::Indented));
    if (!file.commit()) {
        setLastError(QStringLiteral("保存配方失败：%1").arg(file.errorString()));
        return {};
    }

    setLastError(QString());
    refresh();
    return recipeId;
}

QVariantMap CameraRecipeManager::loadRecipe(const QString &id)
{
    QFile file(filePathForId(id));
    if (!file.open(QIODevice::ReadOnly)) {
        setLastError(QStringLiteral("配方不存在：%1").arg(id));
        return {};
    }
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
    if (!document.isObject()) {
        setLastError(QStringLiteral("配方内容无效：%1").arg(id));
        return {};
    }
    // 文件可能被手改或来自旧版本：加载前校验必备字段，避免把坏数据应用到相机
    const QJsonObject object = document.object();
    const int version = object.value(QStringLiteral("version")).toInt();
    if (version <= 0 || version > 1) {
        setLastError(QStringLiteral("配方版本不受支持：%1（文件版本 %2）")
                         .arg(id).arg(version));
        return {};
    }
    if (object.value(QStringLiteral("name")).toString().trimmed().isEmpty()) {
        setLastError(QStringLiteral("配方缺少名称：%1").arg(id));
        return {};
    }
    if (!object.value(QStringLiteral("parameters")).isObject()) {
        setLastError(QStringLiteral("配方缺少相机参数：%1").arg(id));
        return {};
    }
    setLastError(QString());
    return object.toVariantMap();
}

bool CameraRecipeManager::deleteRecipe(const QString &id)
{
    const QString path = filePathForId(id);
    if (!QFile::exists(path)) {
        setLastError(QStringLiteral("配方不存在：%1").arg(id));
        return false;
    }
    if (!QFile::remove(path)) {
        setLastError(QStringLiteral("删除配方失败：%1").arg(id));
        return false;
    }
    setLastError(QString());
    refresh();
    return true;
}

QVariantMap CameraRecipeManager::compatibility(const QVariantMap &recipe,
                                               const QVariantMap &cameraInfo) const
{
    const QString recipeProvider =
        recipe.value(QStringLiteral("providerId")).toString().trimmed();
    const QString recipeDevice =
        recipe.value(QStringLiteral("deviceId")).toString().trimmed();
    const QString cameraProvider =
        cameraInfo.value(QStringLiteral("providerId")).toString().trimmed();
    const QString cameraDevice =
        cameraInfo.value(QStringLiteral("deviceId")).toString().trimmed();
    const QString recipeSchema =
        recipe.value(QStringLiteral("schemaId")).toString().trimmed();
    const QString cameraSchema =
        cameraInfo.value(QStringLiteral("schemaId")).toString().trimmed();
    const int recipeSchemaVersion =
        recipe.value(QStringLiteral("schemaVersion")).toInt();
    const int cameraSchemaVersion =
        cameraInfo.value(QStringLiteral("schemaVersion")).toInt();
    const QString recipeFingerprint =
        recipe.value(QStringLiteral("schemaFingerprint")).toString();
    const QString cameraFingerprint =
        cameraInfo.value(QStringLiteral("schemaFingerprint")).toString();

    if (recipeProvider.isEmpty()) {
        return {
            {QStringLiteral("status"), QStringLiteral("unknownIdentity")},
            {QStringLiteral("compatible"), false},
            {QStringLiteral("reason"), QStringLiteral("旧预设缺少 provider 身份，无法确认兼容性")}
        };
    }
    if (recipeProvider != cameraProvider) {
        return {
            {QStringLiteral("status"), QStringLiteral("differentProvider")},
            {QStringLiteral("compatible"), false},
            {QStringLiteral("reason"), QStringLiteral("预设属于其他相机插件")}
        };
    }
    if (recipeDevice.isEmpty() || recipeDevice != cameraDevice) {
        return {
            {QStringLiteral("status"), QStringLiteral("sameProviderDifferentDevice")},
            {QStringLiteral("compatible"), false},
            {QStringLiteral("reason"), QStringLiteral("相机插件相同，但设备身份不同")}
        };
    }
    const bool schemaIdentityMismatch =
        (!recipeSchema.isEmpty() && !cameraSchema.isEmpty()
         && recipeSchema != cameraSchema)
        || (recipeSchemaVersion > 0 && cameraSchemaVersion > 0
            && recipeSchemaVersion != cameraSchemaVersion)
        || (!recipeFingerprint.isEmpty() && !cameraFingerprint.isEmpty()
            && recipeFingerprint != cameraFingerprint);
    if (schemaIdentityMismatch) {
        return {
            {QStringLiteral("status"), QStringLiteral("schemaChanged")},
            {QStringLiteral("compatible"), false},
            {QStringLiteral("reason"), QStringLiteral("设备 schema 已变化，需要确认兼容项")}
        };
    }
    return {
        {QStringLiteral("status"), QStringLiteral("exact")},
        {QStringLiteral("compatible"), true},
        {QStringLiteral("reason"), QString()}
    };
}

QVariantMap CameraRecipeManager::migrationPlan(
    const QVariantMap &recipe,
    const QVariantMap &cameraInfo) const
{
    const QVariantMap schema = CameraParameterSchema::normalize(
        cameraInfo.value(QStringLiteral("parameterSchema")).toMap());
    const QVariantMap parameters =
        recipe.value(QStringLiteral("parameters")).toMap();
    QVariantMap identity;
    const QStringList textKeys{
        QStringLiteral("providerId"),
        QStringLiteral("deviceId"),
        QStringLiteral("schemaId"),
        QStringLiteral("schemaFingerprint")
    };
    for (const QString &key : textKeys) {
        const QString value = recipe.value(key).toString();
        if (!value.isEmpty())
            identity.insert(key, value);
    }
    bool versionOk = false;
    const int schemaVersion =
        recipe.value(QStringLiteral("schemaVersion")).toInt(&versionOk);
    if (recipe.contains(QStringLiteral("schemaVersion"))
            && versionOk && schemaVersion >= 0) {
        identity.insert(QStringLiteral("schemaVersion"), schemaVersion);
    }
    return CameraParameterSchema::migrationPlan(schema, identity, parameters);
}

QVariantMap CameraRecipeManager::migrateParameters(
    const QVariantMap &recipe,
    const QVariantMap &cameraInfo) const
{
    return migrationPlan(recipe, cameraInfo)
        .value(QStringLiteral("parameters")).toMap();
}

QString CameraRecipeManager::filePathForId(const QString &id) const
{
    return m_storageDirectory + QLatin1Char('/') + normalizedId(id)
        + QStringLiteral(".json");
}

void CameraRecipeManager::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}
