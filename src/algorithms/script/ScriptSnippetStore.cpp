#include "ScriptSnippetStore.h"

#include "configuration/FileConfig.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QUuid>

#include <algorithm>

namespace {

constexpr int kSchemaVersion = 1;
constexpr int kMaxIdLength = 80;

struct SnippetRecord
{
    QString id;
    QString name;
    QString category;
    QString description;
    QString code;
    QString updatedAt;
    QDateTime updated;
};

bool isValidId(const QString &id)
{
    if (id.isEmpty() || id.size() > kMaxIdLength)
        return false;
    for (const QChar character : id) {
        const ushort code = character.unicode();
        const bool isDigit = code >= '0' && code <= '9';
        const bool isUpper = code >= 'A' && code <= 'Z';
        const bool isLower = code >= 'a' && code <= 'z';
        if (!isDigit && !isUpper && !isLower && code != '_' && code != '-')
            return false;
    }
    return true;
}

QDateTime parseTimestamp(const QString &value)
{
    QDateTime stamp = QDateTime::fromString(value, Qt::ISODateWithMs);
    if (!stamp.isValid())
        stamp = QDateTime::fromString(value, Qt::ISODate);
    return stamp.isValid() ? stamp.toUTC() : QDateTime();
}

bool readSnippetFile(const QString &filePath, const QString &expectedId, SnippetRecord &record)
{
    QFile file(filePath);
    if (!file.open(QIODevice::ReadOnly))
        return false;

    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject())
        return false;

    const QJsonObject object = document.object();
    const QJsonValue version = object.value(QStringLiteral("version"));
    if (!version.isUndefined() && version.toInt() != kSchemaVersion)
        return false;

    const QString id = object.value(QStringLiteral("id")).toString();
    if (id != expectedId || !isValidId(id))
        return false;

    const QString name = object.value(QStringLiteral("name")).toString().trimmed();
    if (name.isEmpty())
        return false;

    const QString code = object.value(QStringLiteral("code")).toString();
    if (code.trimmed().isEmpty())
        return false;

    record.id = id;
    record.name = name;
    record.category = object.value(QStringLiteral("category")).toString().trimmed();
    record.description = object.value(QStringLiteral("description")).toString().trimmed();
    record.code = code;
    record.updatedAt = object.value(QStringLiteral("updatedAt")).toString();
    record.updated = parseTimestamp(record.updatedAt);
    return true;
}

QList<SnippetRecord> readSnippets(const QString &dirPath)
{
    QList<SnippetRecord> records;
    const QDir dir(dirPath);
    const QStringList files = dir.entryList(
        QStringList{QStringLiteral("*.json")},
        QDir::Files | QDir::NoDotAndDotDot,
        QDir::Name);
    for (const QString &fileName : files) {
        const QString id = QFileInfo(fileName).completeBaseName();
        if (!isValidId(id))
            continue;
        SnippetRecord record;
        if (readSnippetFile(dir.filePath(fileName), id, record))
            records.append(record);
    }

    std::sort(records.begin(), records.end(),
              [](const SnippetRecord &left, const SnippetRecord &right) {
        if (left.updated.isValid() != right.updated.isValid())
            return left.updated.isValid();
        if (left.updated.isValid() && left.updated != right.updated)
            return left.updated > right.updated;
        const int nameOrder = QString::compare(left.name, right.name, Qt::CaseInsensitive);
        if (nameOrder != 0)
            return nameOrder < 0;
        return left.id < right.id;
    });
    return records;
}

QVariantMap recordToVariantMap(const SnippetRecord &record)
{
    return {
        {QStringLiteral("id"), record.id},
        {QStringLiteral("name"), record.name},
        {QStringLiteral("category"), record.category},
        {QStringLiteral("description"), record.description},
        {QStringLiteral("code"), record.code},
        {QStringLiteral("updatedAt"), record.updatedAt}
    };
}

QVariantMap saveResult(bool ok, const QString &id, const QString &error)
{
    return {
        {QStringLiteral("ok"), ok},
        {QStringLiteral("id"), id},
        {QStringLiteral("error"), error}
    };
}

} // namespace

ScriptSnippetStore::ScriptSnippetStore(QObject *parent)
    : QObject(parent)
{
}

int ScriptSnippetStore::revision() const
{
    return m_revision;
}

QVariantList ScriptSnippetStore::snippets() const
{
    QVariantList result;
    const QList<SnippetRecord> records = readSnippets(snippetsDir());
    result.reserve(records.size());
    for (const SnippetRecord &record : records)
        result.append(recordToVariantMap(record));
    return result;
}

QVariantMap ScriptSnippetStore::saveSnippet(const QVariantMap &snippet)
{
    const QString suppliedId = snippet.value(QStringLiteral("id")).toString();
    const bool creating = suppliedId.isEmpty();
    if (!creating && !isValidId(suppliedId))
        return saveResult(false, QString(), QStringLiteral("invalidId"));

    const QString errorId = creating ? QString() : suppliedId;
    const QString name = snippet.value(QStringLiteral("name")).toString().trimmed();
    if (name.isEmpty())
        return saveResult(false, errorId, QStringLiteral("nameRequired"));

    const QString code = snippet.value(QStringLiteral("code")).toString();
    if (code.trimmed().isEmpty())
        return saveResult(false, errorId, QStringLiteral("codeRequired"));

    const QString dirPath = snippetsDir();
    QString filePath;
    if (!creating) {
        filePath = QDir(dirPath).filePath(suppliedId + QStringLiteral(".json"));
        if (!QFileInfo::exists(filePath))
            return saveResult(false, suppliedId, QStringLiteral("notFound"));
    }

    const QList<SnippetRecord> existing = readSnippets(dirPath);
    for (const SnippetRecord &record : existing) {
        if (!creating && record.id == suppliedId)
            continue;
        if (QString::compare(record.name, name, Qt::CaseInsensitive) == 0)
            return saveResult(false, errorId, QStringLiteral("duplicateName"));
    }

    const QString id = creating ? QUuid::createUuid().toString(QUuid::WithoutBraces) : suppliedId;
    if (creating)
        filePath = QDir(dirPath).filePath(id + QStringLiteral(".json"));

    const QString category = snippet.value(QStringLiteral("category")).toString().trimmed();
    const QString description = snippet.value(QStringLiteral("description")).toString().trimmed();
    const QString updatedAt = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);

    QJsonObject object;
    object.insert(QStringLiteral("version"), kSchemaVersion);
    object.insert(QStringLiteral("id"), id);
    object.insert(QStringLiteral("name"), name);
    object.insert(QStringLiteral("category"), category);
    object.insert(QStringLiteral("description"), description);
    object.insert(QStringLiteral("code"), code);
    object.insert(QStringLiteral("updatedAt"), updatedAt);

    if (!QDir().mkpath(dirPath))
        return saveResult(false, errorId, QStringLiteral("writeFailed"));

    const QByteArray payload = QJsonDocument(object).toJson(QJsonDocument::Indented);
    QSaveFile file(filePath);
    if (!file.open(QIODevice::WriteOnly))
        return saveResult(false, errorId, QStringLiteral("writeFailed"));
    if (file.write(payload) != payload.size()) {
        file.cancelWriting();
        return saveResult(false, errorId, QStringLiteral("writeFailed"));
    }
    if (!file.commit())
        return saveResult(false, errorId, QStringLiteral("writeFailed"));

    ++m_revision;
    emit revisionChanged();
    return saveResult(true, id, QString());
}

bool ScriptSnippetStore::removeSnippet(const QString &id)
{
    if (!isValidId(id))
        return false;

    const QString filePath = QDir(snippetsDir()).filePath(id + QStringLiteral(".json"));
    if (!QFileInfo::exists(filePath))
        return false;
    if (!QFile::remove(filePath))
        return false;

    ++m_revision;
    emit revisionChanged();
    return true;
}

void ScriptSnippetStore::refresh()
{
    ++m_revision;
    emit revisionChanged();
}

QString ScriptSnippetStore::snippetsDir() const
{
    const QString dir = QDir(FileConfig().scriptDir()).filePath(QStringLiteral("snippets"));
    QDir().mkpath(dir);
    return dir;
}
