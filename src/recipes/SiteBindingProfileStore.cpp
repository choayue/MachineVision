#include "SiteBindingProfileStore.h"

#include "connections/ConnectionTypeSchema.h"

#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonParseError>
#include <QJsonValue>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QUuid>

namespace {
constexpr int kSiteBindingProfileSchemaVersion = 1;
constexpr QChar kIdentitySeparator = QChar(0x1f);

bool isNullish(const QVariant &value)
{
    return !value.isValid()
            || value.metaType().id() == QMetaType::Nullptr
            || value.metaType().id() == QMetaType::UnknownType;
}

QVariantMap failure(const QString &code, const QString &error,
                    const QVariantMap &extra = {})
{
    QVariantMap result{
        {QStringLiteral("ok"), false},
        {QStringLiteral("code"), code},
        {QStringLiteral("error"), error}
    };
    for (auto it = extra.cbegin(); it != extra.cend(); ++it)
        result.insert(it.key(), it.value());
    return result;
}

QVariantMap fieldByKey(const QVariantMap &descriptor, const QString &key)
{
    const QVariantList fields = descriptor.value(QStringLiteral("fields")).toList();
    for (const QVariant &entry : fields) {
        const QVariantMap field = entry.toMap();
        if (field.value(QStringLiteral("key")).toString() == key)
            return field;
    }
    return {};
}

QVariantMap validateSingleField(const QVariantMap &descriptor,
                                const QVariantMap &field,
                                const QVariant &value)
{
    QVariantMap narrow = descriptor;
    narrow.insert(QStringLiteral("fields"), QVariantList{field});
    QVariantMap params;
    params.insert(field.value(QStringLiteral("key")).toString(), value);
    return ConnectionTypeSchema::validate(narrow, params);
}

bool isDisplayOnlyProfileKey(const QString &key)
{
    static const QSet<QString> keys{
        QStringLiteral("revision"),
        QStringLiteral("fields"),
        QStringLiteral("fieldList"),
        QStringLiteral("bindingCount"),
        QStringLiteral("displayFields")
    };
    return keys.contains(key);
}

bool isDisplayOnlyBindingKey(const QString &key)
{
    static const QSet<QString> keys{
        QStringLiteral("supported"),
        QStringLiteral("opaque"),
        QStringLiteral("fields"),
        QStringLiteral("fieldList")
    };
    return keys.contains(key);
}

QString bindingIdentity(const QJsonObject &binding,
                        const SiteBindingProfileStore::DescriptorLookup &lookup)
{
    const QString name =
            binding.value(QStringLiteral("connectionName")).toString().trimmed();
    const QString type = binding.value(QStringLiteral("type")).toString().trimmed();
    const QVariantMap descriptor = lookup ? lookup(type) : QVariantMap{};
    QVariantMap connection;
    connection.insert(QStringLiteral("providerId"),
                      binding.value(QStringLiteral("providerId")).toString().trimmed());
    const QString provider = SiteBindingProfileStore::resolveProviderId(
            connection, descriptor);
    return name + kIdentitySeparator + type + kIdentitySeparator + provider;
}

void scrubBindingValues(QJsonObject *binding, const QVariantMap &descriptor)
{
    if (!binding || descriptor.isEmpty())
        return;
    QJsonObject values = binding->value(QStringLiteral("values")).toObject();
    for (auto it = values.begin(); it != values.end();) {
        const QVariantMap field = fieldByKey(descriptor, it.key());
        if (!field.isEmpty()
                && (field.value(QStringLiteral("secret")).toBool()
                    || !field.value(QStringLiteral("site")).toBool())) {
            it = values.erase(it);
        } else {
            ++it;
        }
    }
    binding->insert(QStringLiteral("values"), values);
}

bool validateRootObject(const QJsonObject &root, QString *code, QString *error)
{
    auto fail = [code, error](const QString &failureCode,
                              const QString &message) {
        if (code)
            *code = failureCode;
        if (error)
            *error = message;
        return false;
    };
    const QJsonValue versionValue = root.value(QStringLiteral("schemaVersion"));
    if (!versionValue.isDouble()) {
        return fail(QStringLiteral("invalid_schema"),
                    QStringLiteral("现场绑定配置档缺少有效的 schemaVersion"));
    }
    const double rawVersion = versionValue.toDouble();
    const int version = static_cast<int>(rawVersion);
    if (rawVersion != static_cast<double>(version) || version <= 0) {
        return fail(QStringLiteral("invalid_schema"),
                    QStringLiteral("现场绑定配置档 schemaVersion 无效：%1")
                        .arg(QString::number(rawVersion)));
    }
    if (version > kSiteBindingProfileSchemaVersion) {
        return fail(QStringLiteral("unsupported_schema"),
                    QStringLiteral("现场绑定配置档版本不受支持：%1")
                        .arg(version));
    }

    QJsonArray profiles;
    if (root.contains(QStringLiteral("profiles"))) {
        if (!root.value(QStringLiteral("profiles")).isArray()) {
            return fail(QStringLiteral("corrupt"),
                        QStringLiteral("现场绑定配置档 profiles 必须是数组"));
        }
        profiles = root.value(QStringLiteral("profiles")).toArray();
    }

    QSet<QString> ids;
    for (const QJsonValue &entry : profiles) {
        if (!entry.isObject()) {
            return fail(QStringLiteral("corrupt"),
                        QStringLiteral("现场绑定配置档包含无效配置档条目"));
        }
        const QJsonObject profile = entry.toObject();
        const QJsonValue idValue = profile.value(QStringLiteral("id"));
        if (!idValue.isString() || idValue.toString().trimmed().isEmpty()) {
            return fail(QStringLiteral("corrupt"),
                        QStringLiteral("现场绑定配置档缺少有效 id"));
        }
        const QString id = idValue.toString().trimmed();
        if (ids.contains(id)) {
            return fail(QStringLiteral("corrupt"),
                        QStringLiteral("现场绑定配置档存在重复 id：%1").arg(id));
        }
        ids.insert(id);
        if (profile.contains(QStringLiteral("label"))
                && !profile.value(QStringLiteral("label")).isString()) {
            return fail(QStringLiteral("corrupt"),
                        QStringLiteral("现场绑定配置档 label 必须是字符串"));
        }
        if (profile.contains(QStringLiteral("metadata"))
                && !profile.value(QStringLiteral("metadata")).isObject()) {
            return fail(QStringLiteral("corrupt"),
                        QStringLiteral("现场绑定配置档 metadata 必须是对象"));
        }
        if (!profile.contains(QStringLiteral("bindings")))
            continue;
        if (!profile.value(QStringLiteral("bindings")).isArray()) {
            return fail(QStringLiteral("corrupt"),
                        QStringLiteral("现场绑定配置档 bindings 必须是数组"));
        }
        for (const QJsonValue &bindingValue :
             profile.value(QStringLiteral("bindings")).toArray()) {
            if (!bindingValue.isObject()) {
                return fail(QStringLiteral("corrupt"),
                            QStringLiteral("现场绑定配置档包含无效绑定条目"));
            }
            const QJsonObject binding = bindingValue.toObject();
            if (!binding.value(QStringLiteral("connectionName")).isString()
                    || !binding.value(QStringLiteral("type")).isString()) {
                return fail(QStringLiteral("corrupt"),
                            QStringLiteral("现场绑定缺少 connectionName 或 type"));
            }
            if (binding.contains(QStringLiteral("providerId"))
                    && !binding.value(QStringLiteral("providerId")).isString()) {
                return fail(QStringLiteral("corrupt"),
                            QStringLiteral("现场绑定 providerId 必须是字符串"));
            }
            if (binding.contains(QStringLiteral("values"))
                    && !binding.value(QStringLiteral("values")).isObject()) {
                return fail(QStringLiteral("corrupt"),
                            QStringLiteral("现场绑定 values 必须是对象"));
            }
        }
    }
    if (code)
        code->clear();
    if (error)
        error->clear();
    return true;
}
}

SiteBindingProfileStore::SiteBindingProfileStore(const QString &storageDirectory)
    : m_storageDirectory(storageDirectory)
{
}

QString SiteBindingProfileStore::filePath() const
{
    return m_storageDirectory + QStringLiteral("/site-binding-profiles.json");
}

QString SiteBindingProfileStore::revisionFor(const QJsonObject &profile)
{
    const QByteArray data =
            QJsonDocument(profile).toJson(QJsonDocument::Compact);
    return QString::fromLatin1(
            QCryptographicHash::hash(data, QCryptographicHash::Sha256).toHex());
}

QString SiteBindingProfileStore::resolveProviderId(const QVariantMap &connection,
                                                   const QVariantMap &descriptor)
{
    QString providerId =
            connection.value(QStringLiteral("providerId")).toString().trimmed();
    if (providerId.isEmpty()) {
        providerId =
                connection.value(QStringLiteral("pluginId")).toString().trimmed();
    }
    if (providerId.isEmpty()) {
        providerId = descriptor.value(QStringLiteral("providerId"))
                .toString().trimmed();
    }
    return providerId;
}

SiteBindingProfileStore::Document
SiteBindingProfileStore::loadDocument() const
{
    Document document;
    const QString path = filePath();
    if (!QFileInfo::exists(path)) {
        document.ok = true;
        document.exists = false;
        document.root = QJsonObject{
            {QStringLiteral("schemaVersion"), kSiteBindingProfileSchemaVersion},
            {QStringLiteral("profiles"), QJsonArray{}}
        };
        return document;
    }

    QFile file(path);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        document.code = QStringLiteral("io");
        document.error =
                QStringLiteral("无法读取现场绑定配置档：%1").arg(file.errorString());
        return document;
    }
    QJsonParseError parseError{};
    const QJsonDocument json =
            QJsonDocument::fromJson(file.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !json.isObject()) {
        document.code = QStringLiteral("corrupt");
        document.error = QStringLiteral("现场绑定配置档不是有效的 JSON 对象");
        return document;
    }

    const QJsonObject root = json.object();
    if (!validateRootObject(root, &document.code, &document.error))
        return document;

    document.ok = true;
    document.exists = true;
    document.root = root;
    return document;
}

QVariantMap SiteBindingProfileStore::validateDocument(const QJsonObject &root)
{
    QString code;
    QString error;
    if (!validateRootObject(root, &code, &error))
        return failure(code, error);
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("error"), QString()}
    };
}

QVariantMap SiteBindingProfileStore::exportDocument() const
{
    const Document document = loadDocument();
    if (!document.ok) {
        return failure(document.code, document.error,
                       {{QStringLiteral("exists"), document.exists},
                        {QStringLiteral("document"), QVariantMap{}}});
    }
    if (!document.exists) {
        return {
            {QStringLiteral("ok"), true},
            {QStringLiteral("error"), QString()},
            {QStringLiteral("exists"), false},
            {QStringLiteral("document"), QVariantMap{}}
        };
    }
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("error"), QString()},
        {QStringLiteral("exists"), true},
        {QStringLiteral("document"), document.root.toVariantMap()}
    };
}

bool SiteBindingProfileStore::writeDocument(const QJsonObject &root,
                                            QString *error) const
{
    if (!QDir().mkpath(m_storageDirectory)) {
        if (error)
            *error = QStringLiteral("无法创建配置档目录：%1").arg(m_storageDirectory);
        return false;
    }
    const QString path = filePath();
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Text)) {
        if (error)
            *error = file.errorString();
        return false;
    }
    const QByteArray data = QJsonDocument(root).toJson(QJsonDocument::Indented);
    if (file.write(data) != data.size()) {
        if (error)
            *error = file.errorString();
        file.cancelWriting();
        return false;
    }
    if (!file.commit()) {
        if (error)
            *error = file.errorString();
        return false;
    }
    QFile::setPermissions(path,
                          QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    return true;
}

QVariantMap SiteBindingProfileStore::listProfiles(
        const DescriptorLookup &lookup) const
{
    const Document document = loadDocument();
    if (!document.ok) {
        return failure(document.code, document.error,
                       {{QStringLiteral("profiles"), QVariantList{}}});
    }
    QVariantList profiles;
    const QJsonArray array =
            document.root.value(QStringLiteral("profiles")).toArray();
    for (const QJsonValue &entry : array) {
        profiles.append(
                publicProfile(entry.toObject(), lookup));
    }
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("error"), QString()},
        {QStringLiteral("profiles"), profiles}
    };
}

QVariantMap SiteBindingProfileStore::profileById(
        const QString &id, const DescriptorLookup &lookup) const
{
    const Document document = loadDocument();
    if (!document.ok)
        return failure(document.code, document.error);
    const QString normalized = id.trimmed();
    const QJsonArray array =
            document.root.value(QStringLiteral("profiles")).toArray();
    for (const QJsonValue &entry : array) {
        const QJsonObject profile = entry.toObject();
        if (profile.value(QStringLiteral("id")).toString() == normalized) {
            return {
                {QStringLiteral("ok"), true},
                {QStringLiteral("error"), QString()},
                {QStringLiteral("profile"), publicProfile(profile, lookup)}
            };
        }
    }
    return failure(QStringLiteral("not_found"),
                   QStringLiteral("现场绑定配置档不存在：%1").arg(normalized));
}

QVariantMap SiteBindingProfileStore::rawProfile(const QString &id) const
{
    const Document document = loadDocument();
    if (!document.ok)
        return failure(document.code, document.error);
    const QString normalized = id.trimmed();
    const QJsonArray array =
            document.root.value(QStringLiteral("profiles")).toArray();
    for (const QJsonValue &entry : array) {
        const QJsonObject profile = entry.toObject();
        if (profile.value(QStringLiteral("id")).toString() == normalized) {
            return {
                {QStringLiteral("ok"), true},
                {QStringLiteral("error"), QString()},
                {QStringLiteral("found"), true},
                {QStringLiteral("profile"), profile.toVariantMap()},
                {QStringLiteral("revision"), revisionFor(profile)}
            };
        }
    }
    return failure(QStringLiteral("not_found"),
                   QStringLiteral("现场绑定配置档不存在：%1").arg(normalized),
                   {{QStringLiteral("found"), false}});
}

QVariantMap SiteBindingProfileStore::saveProfile(
        const QVariantMap &input, const QString &expectedRevision,
        const DescriptorLookup &lookup)
{
    const Document document = loadDocument();
    if (!document.ok)
        return failure(document.code, document.error);

    QJsonObject root = document.root;
    QJsonArray profiles =
            root.value(QStringLiteral("profiles")).toArray();

    const QString expected = expectedRevision.trimmed();
    if (input.contains(QStringLiteral("id"))
            && input.value(QStringLiteral("id")).typeId() != QMetaType::QString) {
        return failure(QStringLiteral("invalid"),
                       QStringLiteral("配置档 id 必须是字符串"));
    }
    const QString requestedId =
            input.value(QStringLiteral("id")).toString().trimmed();
    if (!requestedId.isEmpty()) {
        static const QRegularExpression idPattern(
                QStringLiteral("^[A-Za-z0-9._-]{1,128}$"));
        if (!idPattern.match(requestedId).hasMatch()) {
            return failure(QStringLiteral("invalid"),
                           QStringLiteral("配置档 id 格式无效：%1").arg(requestedId));
        }
    }

    int existingIndex = -1;
    for (int index = 0; index < profiles.size(); ++index) {
        if (!requestedId.isEmpty()
                && profiles.at(index).toObject()
                           .value(QStringLiteral("id")).toString()
                        == requestedId) {
            existingIndex = index;
            break;
        }
    }
    QJsonObject existing;
    if (existingIndex >= 0)
        existing = profiles.at(existingIndex).toObject();

    if (existingIndex < 0 && !expected.isEmpty()) {
        return failure(QStringLiteral("stale"),
                       QStringLiteral("配置档不存在或已被删除，修订号已过期"));
    }
    if (existingIndex >= 0 && !expected.isEmpty()) {
        const QString currentRevision = revisionFor(existing);
        if (currentRevision != expected) {
            return failure(
                QStringLiteral("stale"),
                QStringLiteral("现场绑定配置档已被其他操作修改，请刷新后重试"),
                {{QStringLiteral("currentRevision"), currentRevision}});
        }
    }

    const QString id = existingIndex >= 0
            ? requestedId
            : (requestedId.isEmpty()
               ? QUuid::createUuid().toString(QUuid::WithoutBraces)
               : requestedId);
    const bool creating = existingIndex < 0;

    QJsonObject merged = existing;
    merged.insert(QStringLiteral("id"), id);

    if (input.contains(QStringLiteral("label"))) {
        if (input.value(QStringLiteral("label")).typeId() != QMetaType::QString) {
            return failure(QStringLiteral("invalid"),
                           QStringLiteral("配置档名称必须是字符串"));
        }
        const QString label =
                input.value(QStringLiteral("label")).toString().trimmed();
        if (label.isEmpty()) {
            return failure(QStringLiteral("invalid"),
                           QStringLiteral("配置档名称不能为空"));
        }
        merged.insert(QStringLiteral("label"), label);
    } else if (merged.value(QStringLiteral("label")).toString().trimmed().isEmpty()) {
        return failure(QStringLiteral("invalid"),
                       QStringLiteral("配置档名称不能为空"));
    }

    if (input.contains(QStringLiteral("metadata"))) {
        const QVariant metadataValue = input.value(QStringLiteral("metadata"));
        if (!isNullish(metadataValue)
                && metadataValue.typeId() != QMetaType::QVariantMap) {
            return failure(QStringLiteral("invalid"),
                           QStringLiteral("配置档 metadata 必须是对象"));
        }
        QJsonObject metadata = merged.value(QStringLiteral("metadata")).toObject();
        if (metadataValue.typeId() == QMetaType::QVariantMap) {
            const QJsonObject incoming =
                    QJsonObject::fromVariantMap(metadataValue.toMap());
            for (auto it = incoming.constBegin(); it != incoming.constEnd(); ++it) {
                if (it.value().isNull())
                    metadata.remove(it.key());
                else
                    metadata.insert(it.key(), it.value());
            }
        }
        merged.insert(QStringLiteral("metadata"), metadata);
    } else if (!merged.contains(QStringLiteral("metadata"))) {
        merged.insert(QStringLiteral("metadata"), QJsonObject{});
    }

    QJsonArray bindings =
            merged.value(QStringLiteral("bindings")).toArray();
    int removedBindingCount = 0;
    if (input.contains(QStringLiteral("removeBindings"))) {
        const QVariant removalsValue =
                input.value(QStringLiteral("removeBindings"));
        if (!isNullish(removalsValue)
                && removalsValue.typeId() != QMetaType::QVariantList) {
            return failure(QStringLiteral("invalid"),
                           QStringLiteral("配置档 removeBindings 必须是数组"));
        }
        const QVariantList removals =
                removalsValue.typeId() == QMetaType::QVariantList
                ? removalsValue.toList() : QVariantList{};
        QSet<QString> removalIdentities;
        for (const QVariant &entry : removals) {
            if (entry.typeId() != QMetaType::QVariantMap) {
                return failure(QStringLiteral("invalid"),
                               QStringLiteral("removeBindings 条目必须是对象"));
            }
            const QVariantMap removal = entry.toMap();
            if (removal.value(QStringLiteral("connectionName")).typeId()
                        != QMetaType::QString
                    || removal.value(QStringLiteral("type")).typeId()
                        != QMetaType::QString) {
                return failure(
                    QStringLiteral("invalid"),
                    QStringLiteral(
                        "removeBindings 必须包含字符串 connectionName 与 type"));
            }
            const QString connectionName =
                    removal.value(QStringLiteral("connectionName"))
                        .toString().trimmed();
            const QString type =
                    removal.value(QStringLiteral("type")).toString().trimmed();
            if (connectionName.isEmpty() || type.isEmpty()) {
                return failure(
                    QStringLiteral("invalid"),
                    QStringLiteral(
                        "removeBindings 的 connectionName 与 type 不能为空"));
            }
            QString declaredProviderId;
            if (removal.contains(QStringLiteral("providerId"))
                    && !isNullish(removal.value(QStringLiteral("providerId")))) {
                if (removal.value(QStringLiteral("providerId")).typeId()
                        != QMetaType::QString) {
                    return failure(
                        QStringLiteral("invalid"),
                        QStringLiteral("removeBindings providerId 必须是字符串"));
                }
                declaredProviderId =
                        removal.value(QStringLiteral("providerId"))
                            .toString().trimmed();
            }
            const QVariantMap descriptor =
                    lookup ? lookup(type) : QVariantMap{};
            const QString effectiveProviderId = resolveProviderId(
                    QVariantMap{{QStringLiteral("providerId"), declaredProviderId}},
                    descriptor);
            removalIdentities.insert(connectionName + kIdentitySeparator + type
                                     + kIdentitySeparator + effectiveProviderId);
        }
        if (!removalIdentities.isEmpty()) {
            QJsonArray kept;
            for (int index = 0; index < bindings.size(); ++index) {
                const QJsonObject binding = bindings.at(index).toObject();
                if (removalIdentities.contains(bindingIdentity(binding, lookup))) {
                    ++removedBindingCount;
                    continue;
                }
                kept.append(binding);
            }
            bindings = kept;
        }
    }
    if (input.contains(QStringLiteral("bindings"))) {
        const QVariant bindingsValue = input.value(QStringLiteral("bindings"));
        if (!isNullish(bindingsValue)
                && bindingsValue.typeId() != QMetaType::QVariantList) {
            return failure(QStringLiteral("invalid"),
                           QStringLiteral("配置档 bindings 必须是数组"));
        }
        QSet<QString> incomingIdentities;
        const QVariantList incomingList =
                bindingsValue.typeId() == QMetaType::QVariantList
                ? bindingsValue.toList() : QVariantList{};
        for (const QVariant &entry : incomingList) {
            if (entry.typeId() != QMetaType::QVariantMap) {
                return failure(QStringLiteral("invalid"),
                               QStringLiteral("配置档绑定条目必须是对象"));
            }
            const QVariantMap incoming = entry.toMap();
            if (incoming.value(QStringLiteral("connectionName")).typeId()
                        != QMetaType::QString
                    || incoming.value(QStringLiteral("type")).typeId()
                        != QMetaType::QString) {
                return failure(QStringLiteral("invalid"),
                               QStringLiteral("绑定必须包含字符串 connectionName 与 type"));
            }
            const QString connectionName =
                    incoming.value(QStringLiteral("connectionName"))
                        .toString().trimmed();
            const QString type =
                    incoming.value(QStringLiteral("type")).toString().trimmed();
            if (connectionName.isEmpty() || type.isEmpty()) {
                return failure(QStringLiteral("invalid"),
                               QStringLiteral("绑定的 connectionName 与 type 不能为空"));
            }
            QString declaredProviderId;
            if (incoming.contains(QStringLiteral("providerId"))
                    && !isNullish(incoming.value(QStringLiteral("providerId")))) {
                if (incoming.value(QStringLiteral("providerId")).typeId()
                        != QMetaType::QString) {
                    return failure(QStringLiteral("invalid"),
                                   QStringLiteral("绑定 providerId 必须是字符串"));
                }
                declaredProviderId =
                        incoming.value(QStringLiteral("providerId")).toString().trimmed();
            }
            if (incoming.contains(QStringLiteral("values"))
                    && !isNullish(incoming.value(QStringLiteral("values")))
                    && incoming.value(QStringLiteral("values")).typeId()
                        != QMetaType::QVariantMap) {
                return failure(QStringLiteral("invalid"),
                               QStringLiteral("绑定 values 必须是对象"));
            }

            const QVariantMap descriptor =
                    lookup ? lookup(type) : QVariantMap{};
            const bool descriptorKnown = !descriptor.isEmpty();
            const QString effectiveProviderId = resolveProviderId(
                    QVariantMap{{QStringLiteral("providerId"), declaredProviderId}},
                    descriptor);
            const QString identity = connectionName + kIdentitySeparator + type
                    + kIdentitySeparator + effectiveProviderId;
            if (incomingIdentities.contains(identity)) {
                return failure(
                    QStringLiteral("invalid"),
                    QStringLiteral("配置档包含重复绑定：%1（%2）")
                        .arg(connectionName, type));
            }
            incomingIdentities.insert(identity);

            int bindingIndex = -1;
            for (int index = 0; index < bindings.size(); ++index) {
                if (bindingIdentity(bindings.at(index).toObject(), lookup)
                        == identity) {
                    bindingIndex = index;
                    break;
                }
            }
            QJsonObject existingBinding =
                    bindingIndex >= 0 ? bindings.at(bindingIndex).toObject()
                                      : QJsonObject{};
            QJsonObject nextBinding = existingBinding;
            nextBinding.insert(QStringLiteral("connectionName"), connectionName);
            nextBinding.insert(QStringLiteral("type"), type);
            if (!effectiveProviderId.isEmpty()) {
                nextBinding.insert(QStringLiteral("providerId"),
                                   effectiveProviderId);
            } else if (creating && declaredProviderId.isEmpty()) {
                nextBinding.remove(QStringLiteral("providerId"));
            }

            QJsonObject values =
                    existingBinding.value(QStringLiteral("values")).toObject();
            const QVariantMap incomingValues =
                    incoming.value(QStringLiteral("values")).typeId()
                                == QMetaType::QVariantMap
                    ? incoming.value(QStringLiteral("values")).toMap()
                    : QVariantMap{};
            for (auto it = incomingValues.cbegin();
                 it != incomingValues.cend(); ++it) {
                const QVariant &value = it.value();
                if (descriptorKnown) {
                    const QVariantMap field = fieldByKey(descriptor, it.key());
                    if (!field.isEmpty()) {
                        if (field.value(QStringLiteral("secret")).toBool())
                            continue;
                        if (!field.value(QStringLiteral("site")).toBool())
                            continue;
                        if (isNullish(value)) {
                            values.remove(it.key());
                            continue;
                        }
                        const QVariantMap validation =
                                validateSingleField(descriptor, field, value);
                        if (!validation.value(QStringLiteral("ok")).toBool()) {
                            return failure(
                                QStringLiteral("invalid"),
                                QStringLiteral("%1 的字段 %2 无效：%3")
                                    .arg(connectionName, it.key(),
                                         validation.value(QStringLiteral("error"))
                                             .toString()));
                        }
                        values.insert(it.key(), QJsonValue::fromVariant(value));
                    } else if (isNullish(value)) {
                        values.remove(it.key());
                    } else {
                        values.insert(it.key(), QJsonValue::fromVariant(value));
                    }
                } else if (isNullish(value)) {
                    values.remove(it.key());
                } else {
                    values.insert(it.key(), QJsonValue::fromVariant(value));
                }
            }
            nextBinding.insert(QStringLiteral("values"), values);
            if (descriptorKnown)
                scrubBindingValues(&nextBinding, descriptor);

            for (auto it = incoming.cbegin(); it != incoming.cend(); ++it) {
                const QString key = it.key();
                if (key == QLatin1String("connectionName")
                        || key == QLatin1String("type")
                        || key == QLatin1String("providerId")
                        || key == QLatin1String("values")
                        || isDisplayOnlyBindingKey(key)) {
                    continue;
                }
                if (isNullish(it.value()))
                    nextBinding.remove(key);
                else
                    nextBinding.insert(key, QJsonValue::fromVariant(it.value()));
            }

            if (bindingIndex >= 0)
                bindings[bindingIndex] = nextBinding;
            else
                bindings.append(nextBinding);
        }
    }

    for (int index = 0; index < bindings.size(); ++index) {
        QJsonObject binding = bindings.at(index).toObject();
        const QVariantMap descriptor = lookup
                ? lookup(binding.value(QStringLiteral("type")).toString().trimmed())
                : QVariantMap{};
        if (!descriptor.isEmpty())
            scrubBindingValues(&binding, descriptor);
        bindings[index] = binding;
    }
    merged.insert(QStringLiteral("bindings"), bindings);

    for (auto it = input.cbegin(); it != input.cend(); ++it) {
        const QString key = it.key();
        if (key == QLatin1String("id")
                || key == QLatin1String("label")
                || key == QLatin1String("bindings")
                || key == QLatin1String("removeBindings")
                || key == QLatin1String("metadata")
                || isDisplayOnlyProfileKey(key)) {
            continue;
        }
        if (isNullish(it.value()))
            merged.remove(key);
        else
            merged.insert(key, QJsonValue::fromVariant(it.value()));
    }

    if (existingIndex >= 0)
        profiles[existingIndex] = merged;
    else
        profiles.append(merged);
    root.insert(QStringLiteral("schemaVersion"), kSiteBindingProfileSchemaVersion);
    root.insert(QStringLiteral("profiles"), profiles);

    QString writeError;
    if (!writeDocument(root, &writeError)) {
        return failure(QStringLiteral("io"),
                       QStringLiteral("现场绑定配置档写入失败：%1")
                           .arg(writeError));
    }
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("error"), QString()},
        {QStringLiteral("profile"), publicProfile(merged, lookup)},
        {QStringLiteral("revision"), revisionFor(merged)},
        {QStringLiteral("removedBindingCount"), removedBindingCount}
    };
}

QVariantMap SiteBindingProfileStore::removeProfile(
        const QString &id, const QString &expectedRevision)
{
    const Document document = loadDocument();
    if (!document.ok)
        return failure(document.code, document.error);

    const QString normalized = id.trimmed();
    const QString expected = expectedRevision.trimmed();
    QJsonObject root = document.root;
    QJsonArray profiles =
            root.value(QStringLiteral("profiles")).toArray();
    int index = -1;
    for (int i = 0; i < profiles.size(); ++i) {
        if (profiles.at(i).toObject().value(QStringLiteral("id")).toString()
                == normalized) {
            index = i;
            break;
        }
    }
    if (index < 0) {
        if (!expected.isEmpty()) {
            return failure(QStringLiteral("stale"),
                           QStringLiteral("配置档不存在或已被删除，修订号已过期"));
        }
        return failure(QStringLiteral("not_found"),
                       QStringLiteral("现场绑定配置档不存在：%1").arg(normalized));
    }
    const QJsonObject existing = profiles.at(index).toObject();
    const QString currentRevision = revisionFor(existing);
    if (!expected.isEmpty() && expected != currentRevision) {
        return failure(
            QStringLiteral("stale"),
            QStringLiteral("现场绑定配置档已被其他操作修改，请刷新后重试"),
            {{QStringLiteral("currentRevision"), currentRevision}});
    }
    profiles.removeAt(index);
    root.insert(QStringLiteral("schemaVersion"), kSiteBindingProfileSchemaVersion);
    root.insert(QStringLiteral("profiles"), profiles);

    QString writeError;
    if (!writeDocument(root, &writeError)) {
        return failure(QStringLiteral("io"),
                       QStringLiteral("现场绑定配置档写入失败：%1")
                           .arg(writeError));
    }
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("error"), QString()},
        {QStringLiteral("id"), normalized},
        {QStringLiteral("removed"), true}
    };
}

QVariantMap SiteBindingProfileStore::publicProfile(
        const QJsonObject &profile, const DescriptorLookup &lookup)
{
    const QString id = profile.value(QStringLiteral("id")).toString();
    const QString label = profile.value(QStringLiteral("label")).toString();
    QVariantList displayBindings;
    QVariantList fields;
    const QJsonArray bindings = profile.value(QStringLiteral("bindings")).toArray();
    for (const QJsonValue &entry : bindings) {
        const QJsonObject binding = entry.toObject();
        const QString connectionName =
                binding.value(QStringLiteral("connectionName")).toString().trimmed();
        const QString type =
                binding.value(QStringLiteral("type")).toString().trimmed();
        const QVariantMap descriptor = lookup ? lookup(type) : QVariantMap{};
        const bool descriptorKnown = !descriptor.isEmpty();
        QVariantMap rawConnection;
        rawConnection.insert(QStringLiteral("providerId"),
                             binding.value(QStringLiteral("providerId")).toString().trimmed());
        const QString providerId =
                resolveProviderId(rawConnection, descriptor);
        const QJsonObject rawValues = binding.value(QStringLiteral("values")).toObject();

        QVariantMap displayBinding{
            {QStringLiteral("connectionName"), connectionName},
            {QStringLiteral("type"), type},
            {QStringLiteral("providerId"), providerId},
            {QStringLiteral("supported"), descriptorKnown},
            {QStringLiteral("opaque"), false}
        };
        QVariantMap safeValues;
        bool opaque = false;
        if (descriptorKnown) {
            const QVariantList descriptorFields =
                    descriptor.value(QStringLiteral("fields")).toList();
            for (const QVariant &entryField : descriptorFields) {
                const QVariantMap field = entryField.toMap();
                const QString key = field.value(QStringLiteral("key")).toString();
                if (key.isEmpty())
                    continue;
                if (!field.value(QStringLiteral("site")).toBool()
                        || field.value(QStringLiteral("secret")).toBool()) {
                    continue;
                }
                const bool provided = rawValues.contains(key)
                        && !isNullish(rawValues.value(key).toVariant());
                QVariant value;
                if (provided) {
                    value = rawValues.value(key).toVariant();
                    safeValues.insert(key, value);
                }
                const QString fieldLabel =
                        field.value(QStringLiteral("label")).toString().isEmpty()
                        ? key
                        : field.value(QStringLiteral("label")).toString();
                fields.append(QVariantMap{
                    {QStringLiteral("connectionName"), connectionName},
                    {QStringLiteral("type"), type},
                    {QStringLiteral("providerId"), providerId},
                    {QStringLiteral("field"), key},
                    {QStringLiteral("label"), fieldLabel},
                    {QStringLiteral("descriptor"), field},
                    {QStringLiteral("required"),
                     field.value(QStringLiteral("required")).toBool()},
                    {QStringLiteral("secret"), false},
                    {QStringLiteral("site"), true},
                    {QStringLiteral("value"), value},
                    {QStringLiteral("provided"), provided},
                    {QStringLiteral("opaque"), false},
                    {QStringLiteral("status"),
                     provided ? QStringLiteral("matched")
                              : QStringLiteral("missing")},
                    {QStringLiteral("message"), QString()}
                });
            }
            for (auto it = rawValues.constBegin();
                 it != rawValues.constEnd(); ++it) {
                if (!fieldByKey(descriptor, it.key()).isEmpty())
                    continue;
                opaque = true;
                fields.append(QVariantMap{
                    {QStringLiteral("connectionName"), connectionName},
                    {QStringLiteral("type"), type},
                    {QStringLiteral("providerId"), providerId},
                    {QStringLiteral("field"), it.key()},
                    {QStringLiteral("label"), it.key()},
                    {QStringLiteral("descriptor"), QVariantMap{}},
                    {QStringLiteral("required"), false},
                    {QStringLiteral("secret"), false},
                    {QStringLiteral("site"), false},
                    {QStringLiteral("value"), QVariant()},
                    {QStringLiteral("provided"), true},
                    {QStringLiteral("opaque"), true},
                    {QStringLiteral("status"), QStringLiteral("unsupported")},
                    {QStringLiteral("message"),
                     QStringLiteral("该字段未在当前连接描述符中声明，配置按 opaque 保留且不会应用")}
                });
            }
        } else {
            opaque = !rawValues.isEmpty();
            fields.append(QVariantMap{
                {QStringLiteral("connectionName"), connectionName},
                {QStringLiteral("type"), type},
                {QStringLiteral("providerId"), providerId},
                {QStringLiteral("field"), QString()},
                {QStringLiteral("label"), QString()},
                {QStringLiteral("descriptor"), QVariantMap{}},
                {QStringLiteral("required"), false},
                {QStringLiteral("secret"), false},
                {QStringLiteral("site"), false},
                {QStringLiteral("value"), QVariant()},
                {QStringLiteral("provided"), opaque},
                {QStringLiteral("opaque"), true},
                {QStringLiteral("status"), QStringLiteral("unsupported")},
                {QStringLiteral("message"),
                 QStringLiteral("当前工位缺少该连接类型的描述符，配置按 opaque 保留且不会应用")}
            });
        }
        displayBinding.insert(QStringLiteral("values"), safeValues);
        displayBinding.insert(QStringLiteral("opaque"), opaque);
        displayBindings.append(displayBinding);
    }

    return {
        {QStringLiteral("id"), id},
        {QStringLiteral("label"), label},
        {QStringLiteral("revision"), revisionFor(profile)},
        {QStringLiteral("metadata"),
         profile.value(QStringLiteral("metadata")).toObject().toVariantMap()},
        {QStringLiteral("bindings"), displayBindings},
        {QStringLiteral("bindingCount"), displayBindings.size()},
        {QStringLiteral("fields"), fields}
    };
}
