#include "OfflineSessionStore.h"

#include "auth/AuthManager.h"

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
#include <QJsonValue>
#include <QMap>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QUuid>

#include <algorithm>
#include <cmath>

namespace {
QString defaultStorageDirectory()
{
    const QString overridePath = qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
    const QString base = overridePath.isEmpty()
            ? QDir::cleanPath(QCoreApplication::applicationDirPath()
                              + QStringLiteral("/../../.."))
            : QDir(overridePath).absolutePath();
    return base + QStringLiteral("/OfflineSessions");
}

QString sha256(const QByteArray &bytes)
{
    return QString::fromLatin1(
        QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex());
}

QString safeComponent(const QString &value, const QString &fallback)
{
    QString result = value.trimmed();
    result.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9._-]")),
                   QStringLiteral("_"));
    result.remove(QRegularExpression(QStringLiteral("^\\.+")));
    return result.isEmpty() ? fallback : result;
}

QByteArray fileBytes(const QString &path, QString *error)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        if (error)
            *error = QStringLiteral("无法读取文件 %1：%2").arg(path, file.errorString());
        return {};
    }
    constexpr qint64 maxBytes = 256LL * 1024 * 1024;
    if (file.size() > maxBytes) {
        if (error)
            *error = QStringLiteral("文件超过 256 MiB 上限：%1").arg(path);
        return {};
    }
    const QByteArray bytes = file.readAll();
    if (file.error() != QFileDevice::NoError) {
        if (error)
            *error = QStringLiteral("读取文件失败 %1：%2").arg(path, file.errorString());
        return {};
    }
    return bytes;
}

bool writeBytes(const QString &path, const QByteArray &bytes, QString *error)
{
    if (!QDir().mkpath(QFileInfo(path).absolutePath())) {
        if (error)
            *error = QStringLiteral("无法创建目录：%1").arg(QFileInfo(path).absolutePath());
        return false;
    }
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly)
            || file.write(bytes) != bytes.size()
            || !file.commit()) {
        if (error)
            *error = QStringLiteral("写入失败 %1：%2").arg(path, file.errorString());
        return false;
    }
    return true;
}

bool copyArtifact(const QString &source, const QString &target, QString *sha,
                  qint64 *size, QString *error)
{
    const QByteArray bytes = fileBytes(source, error);
    if ((error && !error->isEmpty()) || bytes.isNull())
        return false;
    if (!writeBytes(target, bytes, error))
        return false;
    if (sha)
        *sha = sha256(bytes);
    if (size)
        *size = bytes.size();
    return true;
}

bool valuesEqual(const QVariant &left, const QVariant &right)
{
    return QJsonValue::fromVariant(left) == QJsonValue::fromVariant(right);
}

bool isArchiveSecretKey(const QString &key)
{
    QString normalized = key.toLower();
    normalized.remove(QLatin1Char('_'));
    normalized.remove(QLatin1Char('-'));
    static const QSet<QString> secretKeys{
        QStringLiteral("password"), QStringLiteral("passwd"),
        QStringLiteral("secret"), QStringLiteral("clientsecret"),
        QStringLiteral("apikey"), QStringLiteral("token"),
        QStringLiteral("accesstoken"), QStringLiteral("refreshtoken"),
        QStringLiteral("authorization"), QStringLiteral("privatekey")
    };
    return secretKeys.contains(normalized);
}

QVariant redactArchiveValue(const QVariant &value, const QVariantList &path,
                            QVariantList *redactedFields)
{
    const QMetaType type = value.metaType();
    if (type.id() == QMetaType::QVariantMap
            || type.id() == QMetaType::QVariantHash) {
        const QVariantMap source = value.toMap();
        QVariantMap sanitized;
        for (auto it = source.cbegin(); it != source.cend(); ++it) {
            QVariantList fieldPath = path;
            fieldPath.append(it.key());
            if (isArchiveSecretKey(it.key())) {
                sanitized.insert(it.key(), QString());
                redactedFields->append(QVariantMap{
                    {QStringLiteral("path"), fieldPath},
                    {QStringLiteral("field"), it.key()}
                });
            } else {
                sanitized.insert(it.key(),
                                 redactArchiveValue(it.value(), fieldPath,
                                                    redactedFields));
            }
        }
        return sanitized;
    }
    if (type.id() == QMetaType::QVariantList
            || type.id() == QMetaType::QStringList) {
        const QVariantList source = value.toList();
        QVariantList sanitized;
        sanitized.reserve(source.size());
        for (int index = 0; index < source.size(); ++index) {
            QVariantList fieldPath = path;
            fieldPath.append(index);
            sanitized.append(redactArchiveValue(source.at(index), fieldPath,
                                                redactedFields));
        }
        return sanitized;
    }
    return value;
}

QVariantMap sanitizeArchivedConfiguration(const QVariantMap &archive)
{
    if (!archive.contains(QStringLiteral("configuration")))
        return archive;
    const QVariant configuration = archive.value(QStringLiteral("configuration"));
    const int configurationType = configuration.metaType().id();
    if (configurationType != QMetaType::QVariantMap
            && configurationType != QMetaType::QVariantHash) {
        return archive;
    }
    QVariantList redactedFields;
    QVariantMap sanitized = archive;
    sanitized.insert(
                QStringLiteral("configuration"),
                redactArchiveValue(configuration, {}, &redactedFields));
    sanitized.insert(QStringLiteral("schemaVersion"), 1);
    sanitized.insert(QStringLiteral("redactedFields"), redactedFields);
    sanitized.insert(QStringLiteral("credentialsRedacted"),
                     !redactedFields.isEmpty());
    return sanitized;
}

QDateTime parseSessionTimestamp(const QString &value)
{
    QDateTime parsed = QDateTime::fromString(value, Qt::ISODateWithMs);
    if (!parsed.isValid())
        parsed = QDateTime::fromString(value, Qt::ISODate);
    return parsed;
}

bool numericValue(const QVariant &value, double *number)
{
    switch (value.metaType().id()) {
    case QMetaType::Double:
    case QMetaType::Float:
    case QMetaType::Int:
    case QMetaType::UInt:
    case QMetaType::LongLong:
    case QMetaType::ULongLong:
        *number = value.toDouble();
        return std::isfinite(*number);
    default:
        return false;
    }
}

QVariantMap resultDiff(bool hasExpected, const QVariant &expected,
                       const QVariant &actual)
{
    QVariantMap diff{
        {QStringLiteral("expectedPresent"), hasExpected},
        {QStringLiteral("changed"), hasExpected && !valuesEqual(expected, actual)},
        {QStringLiteral("expected"), hasExpected ? expected : QVariant()},
        {QStringLiteral("actual"), actual}
    };
    double expectedNumber = 0.0;
    double actualNumber = 0.0;
    if (hasExpected && numericValue(expected, &expectedNumber)
            && numericValue(actual, &actualNumber)) {
        diff.insert(QStringLiteral("numericDelta"), actualNumber - expectedNumber);
    }
    return diff;
}

struct ConfigurationEntry
{
    bool present{false};
    QVariant value;
};

using ConfigurationEntries = QMap<QString, ConfigurationEntry>;

bool isSafeConfigurationKey(const QString &rawKey)
{
    const QString key = rawKey.trimmed();
    if (key.isEmpty())
        return false;
    const QString lower = key.toLower();
    return lower != QLatin1String("__proto__")
            && lower != QLatin1String("prototype")
            && lower != QLatin1String("constructor");
}

bool isExcludedSnapshotKey(const QString &key)
{
    const QString lower = key.trimmed().toLower();
    return lower == QLatin1String("scriptcode")
            || lower == QLatin1String("scriptfile")
            || lower == QLatin1String("scriptfingerprint")
            || lower == QLatin1String("source")
            || lower == QLatin1String("imagedirectory");
}

void flattenConfiguration(const QVariantMap &source, const QString &prefix,
                          int depth, ConfigurationEntries *entries)
{
    if (!entries)
        return;
    for (auto it = source.constBegin(); it != source.constEnd(); ++it) {
        const QString key = it.key().trimmed();
        if (!isSafeConfigurationKey(key)
                || (depth == 0 && isExcludedSnapshotKey(key))) {
            continue;
        }
        const QString path = prefix.isEmpty() ? key : prefix + QLatin1Char('.') + key;
        const QVariant value = it.value();
        const bool nestedMap = value.metaType().id() == QMetaType::QVariantMap
                && !value.toMap().isEmpty();
        if (nestedMap) {
            flattenConfiguration(value.toMap(), path, depth + 1, entries);
        } else {
            entries->insert(path, ConfigurationEntry{true, value});
        }
    }
}

bool configurationEntryMatches(const ConfigurationEntry &left,
                               const ConfigurationEntry &right)
{
    if (left.present != right.present)
        return false;
    if (!left.present)
        return true;
    return QJsonValue::fromVariant(left.value)
            == QJsonValue::fromVariant(right.value);
}

QString scriptFingerprint(const QString &source)
{
    quint32 hash = 2166136261u;
    for (const QChar character : source) {
        hash ^= quint32(character.unicode());
        hash *= 16777619u;
    }
    return QStringLiteral("%1").arg(hash, 8, 16, QLatin1Char('0'));
}

int scriptLineCount(const QString &source)
{
    if (source.isEmpty())
        return 0;
    int lines = 1;
    for (const QChar character : source) {
        if (character == QLatin1Char('\n'))
            ++lines;
    }
    return lines;
}

struct ScriptComparisonInput
{
    QString code;
    QString file;
    QString fingerprint;
    int lines{0};
    bool hasMetadata{false};
};

ScriptComparisonInput scriptComparisonInput(const QVariantMap &session)
{
    const QVariantMap snapshot =
            session.value(QStringLiteral("configurationSnapshot")).toMap();
    ScriptComparisonInput result;
    result.code = snapshot.value(QStringLiteral("scriptCode")).toString();
    result.file = snapshot.value(QStringLiteral("scriptFile")).toString().trimmed();
    result.fingerprint =
            snapshot.value(QStringLiteral("scriptFingerprint")).toString().trimmed();
    if (result.fingerprint.isEmpty() && !result.code.isEmpty())
        result.fingerprint = scriptFingerprint(result.code);
    result.lines = scriptLineCount(result.code);
    result.hasMetadata = !result.file.isEmpty()
            || !result.fingerprint.isEmpty() || !result.code.isEmpty();
    return result;
}

QJsonObject sessionObjectForChecksum(const QVariantMap &session)
{
    return QJsonObject::fromVariantMap(session);
}
}

OfflineSessionStore::OfflineSessionStore(QObject *parent)
    : QObject(parent)
    , m_storageDirectory(defaultStorageDirectory())
{
    QDir().mkpath(m_storageDirectory);
    loadBaselines();
    refresh();
}

void OfflineSessionStore::refresh()
{
    QVariantList sessions;
    const QFileInfoList directories = QDir(m_storageDirectory).entryInfoList(
        QDir::Dirs | QDir::NoDotAndDotDot, QDir::Time);
    for (const QFileInfo &directory : directories) {
        const QString file = directory.absoluteFilePath()
                + QStringLiteral("/session.json");
        QFile input(file);
        if (!input.open(QIODevice::ReadOnly | QIODevice::Text))
            continue;
        const QJsonDocument document = QJsonDocument::fromJson(input.readAll());
        if (!document.isObject())
            continue;
        const QVariantMap session = document.object().toVariantMap();
        if (session.value(QStringLiteral("sessionType")).toString()
                != QLatin1String("MachineVisionOfflineAcceptanceSession")) {
            continue;
        }
        sessions.append(summaryForSession(session));
    }
    std::sort(sessions.begin(), sessions.end(), [](const QVariant &left,
                                                   const QVariant &right) {
        const QVariantMap leftRow = left.toMap();
        const QVariantMap rightRow = right.toMap();
        const QDateTime leftTime = parseSessionTimestamp(
            leftRow.value(QStringLiteral("updatedAt")).toString());
        const QDateTime rightTime = parseSessionTimestamp(
            rightRow.value(QStringLiteral("updatedAt")).toString());
        if (leftTime.isValid() && rightTime.isValid() && leftTime != rightTime)
            return leftTime > rightTime;
        if (leftTime.isValid() != rightTime.isValid())
            return leftTime.isValid();
        const QString leftId =
                leftRow.value(QStringLiteral("id")).toString();
        const QString rightId =
                rightRow.value(QStringLiteral("id")).toString();
        return leftId > rightId;
    });
    pruneBaselines();
    m_sessions = sessions;
    emit sessionsChanged();
}

QString OfflineSessionStore::beginSession(
        const QString &title, const QString &recipeId,
        const QString &configurationVersion, const QVariantList &inputs,
        const QVariantMap &configurationSnapshot,
        const QVariantMap &expectedByInput,
        const QVariantMap &archivedConfiguration)
{
    if (!AuthManager::permit(QStringLiteral("recipe.select"),
                             QStringLiteral("执行离线验收"))) {
        setLastError(QStringLiteral("当前用户无权创建离线验收会话"));
        return {};
    }
    if (inputs.isEmpty()) {
        setLastError(QStringLiteral("离线验收会话至少需要一张固定输入图像"));
        return {};
    }
    const QDateTime now = QDateTime::currentDateTimeUtc();
    const QString sessionId = now.toString(QStringLiteral("yyyyMMdd-HHmmss"))
            + QLatin1Char('-')
            + QUuid::createUuid().toString(QUuid::WithoutBraces).left(8);
    const QString directory = sessionDirectory(sessionId);
    QDir().mkpath(directory + QStringLiteral("/artifacts/inputs"));
    QDir().mkpath(directory + QStringLiteral("/artifacts/results"));

    QVariantList normalizedInputs;
    QSet<QString> usedIds;
    for (int index = 0; index < inputs.size(); ++index) {
        QVariantMap source;
        QString originalPath;
        if (inputs.at(index).metaType().id() == QMetaType::QString) {
            originalPath = inputs.at(index).toString().trimmed();
        } else {
            source = inputs.at(index).toMap();
            originalPath = source.value(QStringLiteral("path")).toString().trimmed();
        }
        const QFileInfo info(originalPath);
        if (originalPath.isEmpty() || !info.exists() || !info.isFile()) {
            setLastError(QStringLiteral("固定输入不存在：%1").arg(originalPath));
            QDir(directory).removeRecursively();
            return {};
        }
        QString inputId = safeComponent(
            source.value(QStringLiteral("id")).toString(),
            QStringLiteral("input-%1").arg(index + 1));
        QString baseId = inputId;
        int idSuffix = 2;
        while (usedIds.contains(inputId)) {
            inputId = baseId + QStringLiteral("-%1").arg(idSuffix++);
        }
        usedIds.insert(inputId);

        const QString archivedName = QStringLiteral("%1-%2")
                .arg(index + 1, 4, 10, QLatin1Char('0'))
                .arg(safeComponent(info.fileName(), QStringLiteral("input.bin")));
        const QString archivedAbsolute =
                directory + QStringLiteral("/artifacts/inputs/") + archivedName;
        QString error;
        QString checksum;
        qint64 size = 0;
        if (!copyArtifact(info.absoluteFilePath(), archivedAbsolute,
                          &checksum, &size, &error)) {
            setLastError(error);
            QDir(directory).removeRecursively();
            return {};
        }

        bool hasExpected = source.contains(QStringLiteral("expected"))
                || expectedByInput.contains(inputId)
                || expectedByInput.contains(originalPath);
        QVariant expected;
        if (source.contains(QStringLiteral("expected")))
            expected = source.value(QStringLiteral("expected"));
        else if (expectedByInput.contains(inputId))
            expected = expectedByInput.value(inputId);
        else if (expectedByInput.contains(originalPath))
            expected = expectedByInput.value(originalPath);
        normalizedInputs.append(QVariantMap{
            {QStringLiteral("id"), inputId},
            {QStringLiteral("originalPath"), info.absoluteFilePath()},
            {QStringLiteral("archivedPath"),
             QStringLiteral("artifacts/inputs/") + archivedName},
            {QStringLiteral("sha256"), checksum},
            {QStringLiteral("size"), size},
            {QStringLiteral("hasExpected"), hasExpected},
            {QStringLiteral("expected"), expected},
            {QStringLiteral("notes"),
             source.value(QStringLiteral("notes")).toString()},
            {QStringLiteral("completed"), false}
        });
    }

    const QVariantMap session{
        {QStringLiteral("sessionType"),
         QStringLiteral("MachineVisionOfflineAcceptanceSession")},
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("id"), sessionId},
        {QStringLiteral("title"), title.trimmed().isEmpty()
             ? QStringLiteral("离线验收 %1").arg(now.toString(QStringLiteral("yyyy-MM-dd HH:mm")))
             : title.trimmed()},
        {QStringLiteral("recipeId"), recipeId.trimmed()},
        {QStringLiteral("configurationVersion"), configurationVersion.trimmed()},
        {QStringLiteral("configurationSnapshot"), configurationSnapshot},
        {QStringLiteral("archivedConfiguration"), archivedConfiguration},
        {QStringLiteral("status"), QStringLiteral("open")},
        {QStringLiteral("startedAt"), now.toString(Qt::ISODateWithMs)},
        {QStringLiteral("updatedAt"), now.toString(Qt::ISODateWithMs)},
        {QStringLiteral("finalizedAt"), QString()},
        {QStringLiteral("inputs"), normalizedInputs},
        {QStringLiteral("results"), QVariantList{}}
    };
    if (!writeSession(session)) {
        QDir(directory).removeRecursively();
        return {};
    }
    setLastError(QString());
    refresh();
    return sessionId;
}

QVariantMap OfflineSessionStore::recordResult(
        const QString &sessionId, const QString &inputId,
        const QVariant &actual, bool ok, const QString &error,
        qint64 elapsedMs, const QString &resultImagePath,
        const QVariantMap &details)
{
    QVariantMap session = loadSession(sessionId);
    if (session.isEmpty()) {
        setLastError(QStringLiteral("离线会话不存在：%1").arg(sessionId));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    if (session.value(QStringLiteral("status")).toString()
            != QLatin1String("open")) {
        setLastError(QStringLiteral("离线会话已结束，不能继续写入结果"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QVariantList inputs = session.value(QStringLiteral("inputs")).toList();
    QVariantMap selectedInput;
    int inputIndex = -1;
    for (int index = 0; index < inputs.size(); ++index) {
        if (inputs.at(index).toMap().value(QStringLiteral("id")).toString()
                == inputId) {
            selectedInput = inputs.at(index).toMap();
            inputIndex = index;
            break;
        }
    }
    if (inputIndex < 0) {
        setLastError(QStringLiteral("固定输入不存在：%1").arg(inputId));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }

    QVariantList results = session.value(QStringLiteral("results")).toList();
    int existingIndex = -1;
    QVariantMap existingResult;
    for (int index = 0; index < results.size(); ++index) {
        if (results.at(index).toMap().value(QStringLiteral("inputId")).toString()
                == inputId) {
            existingIndex = index;
            existingResult = results.at(index).toMap();
            break;
        }
    }
    const int attempt =
            existingResult.value(QStringLiteral("attempt")).toInt() + 1;
    QString archivedResultImage;
    QString archiveError;
    if (!resultImagePath.trimmed().isEmpty()) {
        const QFileInfo imageInfo(resultImagePath);
        if (!imageInfo.exists() || !imageInfo.isFile()) {
            archiveError = QStringLiteral("结果图不存在：%1").arg(resultImagePath);
        } else {
            const QString resultName =
                    QStringLiteral("%1-%2-attempt%3-%4")
                        .arg(inputIndex + 1, 4, 10, QLatin1Char('0'))
                        .arg(safeComponent(inputId, QStringLiteral("input")))
                        .arg(attempt)
                        .arg(safeComponent(imageInfo.fileName(),
                                           QStringLiteral("result.bin")));
            const QString relative =
                    QStringLiteral("artifacts/results/") + resultName;
            const QString target = sessionDirectory(sessionId)
                    + QLatin1Char('/') + relative;
            QString ignoredSha;
            qint64 ignoredSize = 0;
            QString copyError;
            if (!copyArtifact(imageInfo.absoluteFilePath(), target,
                              &ignoredSha, &ignoredSize, &copyError)) {
                archiveError = copyError;
            } else {
                archivedResultImage = relative;
            }
        }
    }
    const bool hasExpected =
            selectedInput.value(QStringLiteral("hasExpected")).toBool();
    const QVariant expected = selectedInput.value(QStringLiteral("expected"));
    const bool matchesExpected = !hasExpected || valuesEqual(expected, actual);
    const QString now =
            QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
    const qint64 boundedElapsed = qMax<qint64>(0, elapsedMs);
    const QVariantMap result{
        {QStringLiteral("inputId"), inputId},
        {QStringLiteral("attempt"), attempt},
        {QStringLiteral("ok"), ok},
        {QStringLiteral("error"), error},
        {QStringLiteral("elapsedMs"), boundedElapsed},
        {QStringLiteral("actual"), actual},
        {QStringLiteral("expected"), hasExpected ? expected : QVariant()},
        {QStringLiteral("hasExpected"), hasExpected},
        {QStringLiteral("matchesExpected"), matchesExpected},
        {QStringLiteral("diff"),
         resultDiff(hasExpected, expected, actual)},
        {QStringLiteral("resultImageSource"), resultImagePath.trimmed()},
        {QStringLiteral("archivedResultImage"), archivedResultImage},
        {QStringLiteral("archiveError"), archiveError},
        {QStringLiteral("details"), details},
        {QStringLiteral("recordedAt"), now}
    };
    if (existingIndex >= 0)
        results[existingIndex] = result;
    else
        results.append(result);
    QVariantMap updatedInput = inputs.at(inputIndex).toMap();
    updatedInput.insert(QStringLiteral("completed"), true);
    inputs[inputIndex] = updatedInput;
    session.insert(QStringLiteral("results"), results);
    session.insert(QStringLiteral("inputs"), inputs);
    session.insert(QStringLiteral("updatedAt"), now);
    if (!writeSession(session))
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    setLastError(QString());
    refresh();
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("sessionId"), sessionId},
        {QStringLiteral("inputId"), inputId},
        {QStringLiteral("attempt"), attempt},
        {QStringLiteral("matchesExpected"), matchesExpected},
        {QStringLiteral("archivedResultImage"), archivedResultImage},
        {QStringLiteral("archiveError"), archiveError},
        {QStringLiteral("diff"), result.value(QStringLiteral("diff"))}
    };
}

QVariantMap OfflineSessionStore::finishSession(const QString &sessionId)
{
    QVariantMap session = loadSession(sessionId);
    if (session.isEmpty()) {
        setLastError(QStringLiteral("离线会话不存在：%1").arg(sessionId));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QSet<QString> completedInputs;
    const QVariantList results = session.value(QStringLiteral("results")).toList();
    for (const QVariant &value : results) {
        completedInputs.insert(
            value.toMap().value(QStringLiteral("inputId")).toString());
    }
    QStringList missing;
    const QVariantList inputs = session.value(QStringLiteral("inputs")).toList();
    for (const QVariant &value : inputs) {
        const QString id = value.toMap().value(QStringLiteral("id")).toString();
        if (!completedInputs.contains(id))
            missing.append(id);
    }
    if (!missing.isEmpty()) {
        setLastError(QStringLiteral("仍有 %1 个固定输入缺少结果：%2")
                         .arg(missing.size())
                         .arg(missing.join(QStringLiteral(", "))));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()},
                {QStringLiteral("missingInputs"), missing}};
    }

    int passedCount = 0;
    int failedCount = 0;
    int errorCount = 0;
    int mismatchCount = 0;
    qint64 totalElapsedMs = 0;
    for (const QVariant &value : results) {
        const QVariantMap result = value.toMap();
        const bool expectedOk =
                result.value(QStringLiteral("matchesExpected")).toBool();
        const bool ok = result.value(QStringLiteral("ok")).toBool()
                && expectedOk;
        if (ok)
            ++passedCount;
        else if (!result.value(QStringLiteral("error")).toString().isEmpty())
            ++errorCount;
        else
            ++failedCount;
        if (!expectedOk)
            ++mismatchCount;
        totalElapsedMs += result.value(QStringLiteral("elapsedMs")).toLongLong();
    }
    const QDateTime now = QDateTime::currentDateTimeUtc();
    const QDateTime started = parseSessionTimestamp(
        session.value(QStringLiteral("startedAt")).toString());
    session.insert(QStringLiteral("status"), QStringLiteral("completed"));
    session.insert(QStringLiteral("verdict"),
                   passedCount == results.size()
                       ? QStringLiteral("passed") : QStringLiteral("failed"));
    session.insert(QStringLiteral("finalizedAt"), now.toString(Qt::ISODateWithMs));
    session.insert(QStringLiteral("updatedAt"), now.toString(Qt::ISODateWithMs));
    session.insert(QStringLiteral("summary"), QVariantMap{
        {QStringLiteral("total"), results.size()},
        {QStringLiteral("passed"), passedCount},
        {QStringLiteral("failed"), failedCount},
        {QStringLiteral("errors"), errorCount},
        {QStringLiteral("mismatches"), mismatchCount},
        {QStringLiteral("totalElapsedMs"), totalElapsedMs},
        {QStringLiteral("wallElapsedMs"),
         started.isValid() ? started.msecsTo(now) : qint64(-1)}
    });
    if (!writeSession(session))
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    const QString recipeKey =
            session.value(QStringLiteral("recipeId")).toString().trimmed();
    bool baselineAssigned = false;
    if (session.value(QStringLiteral("verdict")).toString()
            == QLatin1String("passed")) {
        const QString currentBaseline = m_baselines.value(recipeKey);
        const bool hasCurrentBaseline = !currentBaseline.isEmpty()
                && QFileInfo::exists(sessionFile(currentBaseline));
        if (!hasCurrentBaseline) {
            m_baselines.insert(recipeKey, sessionId);
            baselineAssigned = saveBaselines();
            if (!baselineAssigned)
                m_baselines.remove(recipeKey);
        }
    }
    setLastError(QString());
    refresh();
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("sessionId"), sessionId},
        {QStringLiteral("verdict"), session.value(QStringLiteral("verdict"))},
        {QStringLiteral("summary"), session.value(QStringLiteral("summary"))},
        {QStringLiteral("baselineAssigned"), baselineAssigned},
        {QStringLiteral("baselineSessionId"), m_baselines.value(recipeKey)}
    };
}

QVariantMap OfflineSessionStore::loadSession(const QString &sessionId) const
{
    const QJsonObject object = [&]() {
        QFile file(sessionFile(sessionId));
        if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
            return QJsonObject{};
        return QJsonDocument::fromJson(file.readAll()).object();
    }();
    if (object.value(QStringLiteral("sessionType")).toString()
            != QLatin1String("MachineVisionOfflineAcceptanceSession")) {
        return {};
    }
    QVariantMap session = object.toVariantMap();
    session.insert(QStringLiteral("directory"), sessionDirectory(sessionId));
    session.insert(QStringLiteral("summary"), summaryForSession(session)
                       .value(QStringLiteral("summary")));
    return session;
}

QVariantMap OfflineSessionStore::rerunPlan(const QString &sessionId) const
{
    QVariantMap session = loadSession(sessionId);
    if (session.isEmpty()) {
        const_cast<OfflineSessionStore *>(this)->setLastError(
            QStringLiteral("离线会话不存在：%1").arg(sessionId));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"),
                 const_cast<OfflineSessionStore *>(this)->lastError()}};
    }
    QVariantList inputs;
    const QString directory = session.value(QStringLiteral("directory")).toString();
    for (const QVariant &value : session.value(QStringLiteral("inputs")).toList()) {
        QVariantMap input = value.toMap();
        const QString archived = directory + QLatin1Char('/')
                + input.value(QStringLiteral("archivedPath")).toString();
        input.insert(QStringLiteral("rerunPath"),
                     QFileInfo::exists(archived)
                         ? archived : input.value(QStringLiteral("originalPath")));
        inputs.append(input);
    }
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("sessionId"), sessionId},
        {QStringLiteral("title"), session.value(QStringLiteral("title"))},
        {QStringLiteral("recipeId"), session.value(QStringLiteral("recipeId"))},
        {QStringLiteral("configurationVersion"),
         session.value(QStringLiteral("configurationVersion"))},
        {QStringLiteral("configurationSnapshot"),
         session.value(QStringLiteral("configurationSnapshot"))},
        {QStringLiteral("archivedConfiguration"),
         session.value(QStringLiteral("archivedConfiguration"))},
        {QStringLiteral("inputs"), inputs}
    };
}

QVariantMap OfflineSessionStore::compareSessions(const QString &leftId,
                                                 const QString &rightId) const
{
    const QVariantMap left = loadSession(leftId);
    const QVariantMap right = loadSession(rightId);
    if (left.isEmpty() || right.isEmpty()) {
        const_cast<OfflineSessionStore *>(this)->setLastError(
            QStringLiteral("用于比较的离线会话不存在"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"),
                 const_cast<OfflineSessionStore *>(this)->lastError()}};
    }
    auto resultsById = [](const QVariantMap &session) {
        QMap<QString, QVariantMap> results;
        for (const QVariant &value : session.value(QStringLiteral("results")).toList())
            results.insert(value.toMap().value(QStringLiteral("inputId")).toString(),
                           value.toMap());
        return results;
    };
    const QMap<QString, QVariantMap> leftResults = resultsById(left);
    const QMap<QString, QVariantMap> rightResults = resultsById(right);
    QMap<QString, QVariantMap> leftInputs;
    QMap<QString, QVariantMap> rightInputs;
    QStringList inputOrder;
    QSet<QString> seenInputs;
    for (const QVariant &value : left.value(QStringLiteral("inputs")).toList()) {
        const QVariantMap input = value.toMap();
        const QString id = input.value(QStringLiteral("id")).toString();
        leftInputs.insert(id, input);
        if (!id.isEmpty() && !seenInputs.contains(id)) {
            seenInputs.insert(id);
            inputOrder.append(id);
        }
    }
    for (const QVariant &value : right.value(QStringLiteral("inputs")).toList())
    {
        const QVariantMap input = value.toMap();
        const QString id = input.value(QStringLiteral("id")).toString();
        rightInputs.insert(id, input);
        if (!id.isEmpty() && !seenInputs.contains(id)) {
            seenInputs.insert(id);
            inputOrder.append(id);
        }
    }

    ConfigurationEntries leftConfiguration;
    ConfigurationEntries rightConfiguration;
    auto addConfigurationField = [](ConfigurationEntries &entries,
                                    const QVariantMap &source,
                                    const QString &key) {
        entries.insert(key, ConfigurationEntry{
            source.contains(key), source.value(key)});
    };
    addConfigurationField(leftConfiguration, left,
                          QStringLiteral("configurationVersion"));
    addConfigurationField(leftConfiguration, left, QStringLiteral("recipeId"));
    addConfigurationField(rightConfiguration, right,
                          QStringLiteral("configurationVersion"));
    addConfigurationField(rightConfiguration, right, QStringLiteral("recipeId"));
    flattenConfiguration(left.value(QStringLiteral("configurationSnapshot")).toMap(),
                         QStringLiteral("configuration"), 0, &leftConfiguration);
    flattenConfiguration(right.value(QStringLiteral("configurationSnapshot")).toMap(),
                         QStringLiteral("configuration"), 0, &rightConfiguration);

    const ScriptComparisonInput leftScript = scriptComparisonInput(left);
    const ScriptComparisonInput rightScript = scriptComparisonInput(right);
    const bool scriptChanged = leftScript.file != rightScript.file
            || leftScript.fingerprint != rightScript.fingerprint
            || leftScript.code != rightScript.code;
    const int scriptLineDelta = rightScript.lines - leftScript.lines;
    if (leftScript.hasMetadata || rightScript.hasMetadata) {
        if (!leftScript.file.isEmpty())
            leftConfiguration.insert(QStringLiteral("configuration.scriptFile"),
                                     ConfigurationEntry{true, leftScript.file});
        if (!rightScript.file.isEmpty())
            rightConfiguration.insert(QStringLiteral("configuration.scriptFile"),
                                      ConfigurationEntry{true, rightScript.file});
        if (!leftScript.fingerprint.isEmpty())
            leftConfiguration.insert(QStringLiteral("configuration.scriptFingerprint"),
                                     ConfigurationEntry{true, leftScript.fingerprint});
        if (!rightScript.fingerprint.isEmpty())
            rightConfiguration.insert(QStringLiteral("configuration.scriptFingerprint"),
                                      ConfigurationEntry{true, rightScript.fingerprint});
        if (!leftScript.code.isEmpty())
            leftConfiguration.insert(QStringLiteral("configuration.scriptLines"),
                                     ConfigurationEntry{true, leftScript.lines});
        if (!rightScript.code.isEmpty())
            rightConfiguration.insert(QStringLiteral("configuration.scriptLines"),
                                      ConfigurationEntry{true, rightScript.lines});
    }

    QSet<QString> configurationKeySet;
    for (auto it = leftConfiguration.constBegin();
         it != leftConfiguration.constEnd(); ++it) {
        configurationKeySet.insert(it.key());
    }
    for (auto it = rightConfiguration.constBegin();
         it != rightConfiguration.constEnd(); ++it) {
        configurationKeySet.insert(it.key());
    }
    QStringList configurationKeys;
    configurationKeys.reserve(configurationKeySet.size());
    for (const QString &key : configurationKeySet)
        configurationKeys.append(key);
    std::sort(configurationKeys.begin(), configurationKeys.end(),
              [](const QString &leftKey, const QString &rightKey) {
        const int order = QString::compare(leftKey, rightKey, Qt::CaseInsensitive);
        return order == 0 ? leftKey < rightKey : order < 0;
    });

    QVariantList configurationRows;
    int changedConfigurationRows = 0;
    bool scriptMetadataChanged = false;
    for (const QString &key : std::as_const(configurationKeys)) {
        const ConfigurationEntry leftEntry =
                leftConfiguration.value(key, ConfigurationEntry{});
        const ConfigurationEntry rightEntry =
                rightConfiguration.value(key, ConfigurationEntry{});
        const bool changed =
                !configurationEntryMatches(leftEntry, rightEntry);
        if (changed) {
            ++changedConfigurationRows;
            if (key.startsWith(QStringLiteral("configuration.script")))
                scriptMetadataChanged = true;
        }
        configurationRows.append(QVariantMap{
            {QStringLiteral("key"), key},
            {QStringLiteral("left"), leftEntry.present
                 ? leftEntry.value : QVariant()},
            {QStringLiteral("right"), rightEntry.present
                 ? rightEntry.value : QVariant()},
            {QStringLiteral("leftPresent"), leftEntry.present},
            {QStringLiteral("rightPresent"), rightEntry.present},
            {QStringLiteral("changed"), changed}
        });
    }
    std::sort(configurationRows.begin(), configurationRows.end(),
              [](const QVariant &leftValue, const QVariant &rightValue) {
        const QVariantMap leftRow = leftValue.toMap();
        const QVariantMap rightRow = rightValue.toMap();
        const bool leftChanged = leftRow.value(QStringLiteral("changed")).toBool();
        const bool rightChanged = rightRow.value(QStringLiteral("changed")).toBool();
        if (leftChanged != rightChanged)
            return leftChanged;
        const QString leftKey = leftRow.value(QStringLiteral("key")).toString();
        const QString rightKey = rightRow.value(QStringLiteral("key")).toString();
        const int order = QString::compare(leftKey, rightKey, Qt::CaseInsensitive);
        return order == 0 ? leftKey < rightKey : order < 0;
    });
    int changedConfigurationCount = changedConfigurationRows;
    if (scriptChanged && !scriptMetadataChanged)
        ++changedConfigurationCount;

    QVariantList rows;
    int changedCount = 0;
    int inputMismatchCount = 0;
    for (const QString &id : std::as_const(inputOrder)) {
        const bool hasLeftInput = leftInputs.contains(id);
        const bool hasRightInput = rightInputs.contains(id);
        const QVariantMap leftInput = leftInputs.value(id);
        const QVariantMap rightInput = rightInputs.value(id);
        const bool inputMatches = hasLeftInput && hasRightInput
                && leftInput.value(QStringLiteral("sha256"))
                       == rightInput.value(QStringLiteral("sha256"));
        if (!inputMatches)
            ++inputMismatchCount;
        const QVariantMap leftResult = leftResults.value(id);
        const QVariantMap rightResult = rightResults.value(id);
        const QVariant leftActual = leftResult.value(QStringLiteral("actual"));
        const QVariant rightActual = rightResult.value(QStringLiteral("actual"));
        const bool actualChanged = !valuesEqual(leftActual, rightActual);
        const bool okChanged = leftResult.value(QStringLiteral("ok")).toBool()
                != rightResult.value(QStringLiteral("ok")).toBool();
        const qint64 elapsedDelta =
                rightResult.value(QStringLiteral("elapsedMs")).toLongLong()
                - leftResult.value(QStringLiteral("elapsedMs")).toLongLong();
        const bool changed = !inputMatches || actualChanged || okChanged;
        if (changed)
            ++changedCount;
        rows.append(QVariantMap{
            {QStringLiteral("inputId"), id},
            {QStringLiteral("hasLeftInput"), hasLeftInput},
            {QStringLiteral("hasRightInput"), hasRightInput},
            {QStringLiteral("inputMatches"), inputMatches},
            {QStringLiteral("leftSha256"),
             leftInput.value(QStringLiteral("sha256")).toString()},
            {QStringLiteral("rightSha256"),
             rightInput.value(QStringLiteral("sha256")).toString()},
            {QStringLiteral("leftActual"), leftActual},
            {QStringLiteral("rightActual"), rightActual},
            {QStringLiteral("actualChanged"), actualChanged},
            {QStringLiteral("leftOk"), leftResult.value(QStringLiteral("ok"))},
            {QStringLiteral("rightOk"), rightResult.value(QStringLiteral("ok"))},
            {QStringLiteral("okChanged"), okChanged},
            {QStringLiteral("elapsedDeltaMs"), elapsedDelta},
            {QStringLiteral("changed"), changed}
        });
    }
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("leftSessionId"), leftId},
        {QStringLiteral("rightSessionId"), rightId},
        {QStringLiteral("sameConfigurationVersion"),
         left.value(QStringLiteral("configurationVersion"))
             == right.value(QStringLiteral("configurationVersion"))},
        {QStringLiteral("configurationChanged"),
         changedConfigurationCount > 0},
        {QStringLiteral("changedConfigurationCount"),
         changedConfigurationCount},
        {QStringLiteral("configurationRows"), configurationRows},
        {QStringLiteral("scriptChanged"), scriptChanged},
        {QStringLiteral("scriptLineDelta"), scriptLineDelta},
        {QStringLiteral("leftScriptLines"), leftScript.lines},
        {QStringLiteral("rightScriptLines"), rightScript.lines},
        {QStringLiteral("leftScriptFingerprint"), leftScript.fingerprint},
        {QStringLiteral("rightScriptFingerprint"), rightScript.fingerprint},
        {QStringLiteral("leftInputCount"), leftInputs.size()},
        {QStringLiteral("rightInputCount"), rightInputs.size()},
        {QStringLiteral("inputsMatch"), inputMismatchCount == 0},
        {QStringLiteral("inputMismatchCount"), inputMismatchCount},
        {QStringLiteral("changedCount"), changedCount},
        {QStringLiteral("rows"), rows},
        {QStringLiteral("leftVerdict"),
         left.value(QStringLiteral("verdict"))},
        {QStringLiteral("rightVerdict"),
         right.value(QStringLiteral("verdict"))},
        {QStringLiteral("leftIsBaseline"),
         baselineSessionId(left.value(QStringLiteral("recipeId")).toString())
                 == leftId},
        {QStringLiteral("rightIsBaseline"),
         baselineSessionId(right.value(QStringLiteral("recipeId")).toString())
                 == rightId}
    };
}

QString OfflineSessionStore::baselineSessionId(const QString &recipeId) const
{
    return m_baselines.value(recipeId.trimmed());
}

QVariantMap OfflineSessionStore::setBaseline(const QString &sessionId,
                                             bool enabled)
{
    const QVariantMap session = loadSession(sessionId);
    if (session.isEmpty()) {
        setLastError(QStringLiteral("离线会话不存在：%1").arg(sessionId));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QString recipeKey =
            session.value(QStringLiteral("recipeId")).toString().trimmed();
    const QString previous = m_baselines.value(recipeKey);
    if (enabled) {
        if (session.value(QStringLiteral("status")).toString()
                != QLatin1String("completed")) {
            setLastError(QStringLiteral("只能将已完成验收的会话设为基线"));
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
        m_baselines.insert(recipeKey, sessionId);
        if (!saveBaselines()) {
            if (previous.isEmpty())
                m_baselines.remove(recipeKey);
            else
                m_baselines.insert(recipeKey, previous);
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
    } else if (previous == sessionId) {
        m_baselines.remove(recipeKey);
        if (!saveBaselines()) {
            m_baselines.insert(recipeKey, previous);
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
    }
    setLastError(QString());
    refresh();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("sessionId"), sessionId},
            {QStringLiteral("recipeId"), recipeKey},
            {QStringLiteral("baselineSessionId"),
             m_baselines.value(recipeKey)}};
}

QVariantList OfflineSessionStore::cleanupCandidates(int keepLatest,
                                                    bool preserveBaselines,
                                                    bool includeOpen) const
{
    QVariantList candidates;
    const int keep = std::max(0, keepLatest);
    for (int index = keep; index < m_sessions.size(); ++index) {
        const QVariantMap row = m_sessions.at(index).toMap();
        if (preserveBaselines && row.value(QStringLiteral("isBaseline")).toBool())
            continue;
        if (!includeOpen
                && row.value(QStringLiteral("status")).toString()
                        == QLatin1String("open")) {
            continue;
        }
        const QString sessionId =
                row.value(QStringLiteral("id")).toString().trimmed();
        if (!sessionId.isEmpty())
            candidates.append(sessionId);
    }
    return candidates;
}

QVariantMap OfflineSessionStore::pruneSessions(int keepLatest,
                                               bool preserveBaselines,
                                               bool includeOpen)
{
    if (keepLatest < 0) {
        setLastError(QStringLiteral("保留数量不能小于 0"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    refresh();
    const QVariantList candidates =
            cleanupCandidates(keepLatest, preserveBaselines, includeOpen);
    QVariantList removedIds;
    QVariantList failedIds;
    for (const QVariant &value : candidates) {
        const QString sessionId = value.toString();
        const QString directory = sessionDirectory(sessionId);
        if (QFileInfo::exists(directory) && QDir(directory).removeRecursively())
            removedIds.append(sessionId);
        else
            failedIds.append(sessionId);
    }
    refresh();
    setLastError(failedIds.isEmpty()
                         ? QString()
                         : QStringLiteral("有 %1 个会话未能删除").arg(failedIds.size()));
    return {
        {QStringLiteral("ok"), failedIds.isEmpty()},
        {QStringLiteral("removedCount"), removedIds.size()},
        {QStringLiteral("removedIds"), removedIds},
        {QStringLiteral("failedIds"), failedIds},
        {QStringLiteral("remainingCount"), m_sessions.size()},
        {QStringLiteral("error"), lastError()}
    };
}

QVariantMap OfflineSessionStore::exportSession(const QString &sessionId,
                                               const QString &path)
{
    const QVariantMap session = loadSession(sessionId);
    if (session.isEmpty()) {
        setLastError(QStringLiteral("离线会话不存在：%1").arg(sessionId));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QString directory = session.value(QStringLiteral("directory")).toString();
    QVariantMap artifacts;
    QJsonArray artifactChecksums;
    QMap<QString, QString> artifactFiles;
    QDirIterator iterator(directory + QStringLiteral("/artifacts"),
                          QDir::Files, QDirIterator::Subdirectories);
    while (iterator.hasNext())
        artifactFiles.insert(QDir(directory).relativeFilePath(iterator.next()), QString());
    QMapIterator<QString, QString> ordered(artifactFiles);
    while (ordered.hasNext()) {
        ordered.next();
        const QString relative = ordered.key();
        const QString filePath = directory + QLatin1Char('/') + relative;
        QString error;
        const QByteArray bytes = fileBytes(filePath, &error);
        if (!error.isEmpty()) {
            setLastError(error);
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
        const QString checksum = sha256(bytes);
        artifacts.insert(relative, QVariantMap{
            {QStringLiteral("sha256"), checksum},
            {QStringLiteral("size"), bytes.size()},
            {QStringLiteral("dataBase64"),
             QString::fromLatin1(bytes.toBase64())}
        });
        artifactChecksums.append(QJsonObject{
            {QStringLiteral("path"), relative},
            {QStringLiteral("sha256"), checksum},
            {QStringLiteral("size"), bytes.size()}
        });
    }
    QVariantMap exportedSession = session;
    exportedSession.remove(QStringLiteral("directory"));
    const QJsonObject checksumSource{
        {QStringLiteral("session"), sessionObjectForChecksum(exportedSession)},
        {QStringLiteral("artifacts"), artifactChecksums}
    };
    const QString checksum = sha256(
        QJsonDocument(checksumSource).toJson(QJsonDocument::Compact));
    const QJsonObject package{
        {QStringLiteral("exportType"),
         QStringLiteral("MachineVisionOfflineSessionExport")},
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("exportedAt"),
         QDateTime::currentDateTimeUtc().toString(Qt::ISODate)},
        {QStringLiteral("checksum"), checksum},
        {QStringLiteral("payload"), QJsonObject{
             {QStringLiteral("session"),
              QJsonObject::fromVariantMap(exportedSession)},
             {QStringLiteral("artifacts"),
              QJsonObject::fromVariantMap(artifacts)}
         }}
    };
    QString error;
    if (!writeBytes(path, QJsonDocument(package).toJson(QJsonDocument::Indented),
                    &error)) {
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QFile::setPermissions(path, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    setLastError(QString());
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("path"), path},
        {QStringLiteral("sessionId"), sessionId},
        {QStringLiteral("artifactCount"), artifacts.size()},
        {QStringLiteral("checksum"), checksum}
    };
}

QVariantMap OfflineSessionStore::exportSessionsToDirectory(
        const QStringList &sessionIds, const QString &directory)
{
    if (directory.trimmed().isEmpty()) {
        setLastError(QStringLiteral("导出目录不能为空"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QString targetDirectory = QDir(directory).absolutePath();
    if (!QDir().mkpath(targetDirectory)) {
        setLastError(QStringLiteral("无法创建导出目录：%1").arg(targetDirectory));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QVariantList files;
    QVariantList failedIds;
    QStringList errors;
    for (const QString &rawId : sessionIds) {
        const QString sessionId = rawId.trimmed();
        if (sessionId.isEmpty())
            continue;
        const QString fileName =
                safeComponent(sessionId, QStringLiteral("session"))
                + QStringLiteral(".json");
        const QString path =
                targetDirectory + QLatin1Char('/') + fileName;
        const QVariantMap exported = exportSession(sessionId, path);
        if (exported.value(QStringLiteral("ok")).toBool()) {
            files.append(QVariantMap{
                {QStringLiteral("sessionId"), sessionId},
                {QStringLiteral("path"), path}
            });
        } else {
            failedIds.append(sessionId);
            const QString error =
                    exported.value(QStringLiteral("error")).toString();
            if (!error.isEmpty())
                errors.append(error);
        }
    }
    if (!failedIds.isEmpty()) {
        setLastError(errors.isEmpty()
                             ? QStringLiteral("部分会话导出失败")
                             : errors.constFirst());
    } else {
        setLastError(QString());
    }
    return {
        {QStringLiteral("ok"), failedIds.isEmpty()},
        {QStringLiteral("exportedCount"), files.size()},
        {QStringLiteral("failedCount"), failedIds.size()},
        {QStringLiteral("failedIds"), failedIds},
        {QStringLiteral("files"), files},
        {QStringLiteral("directory"), targetDirectory},
        {QStringLiteral("error"), lastError()}
    };
}

QVariantMap OfflineSessionStore::importSession(const QString &path)
{
    QFile input(path);
    if (!input.open(QIODevice::ReadOnly | QIODevice::Text)) {
        setLastError(QStringLiteral("无法读取会话归档：%1").arg(input.errorString()));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QJsonParseError parseError;
    const QJsonDocument document =
            QJsonDocument::fromJson(input.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        setLastError(QStringLiteral("会话归档不是有效的 JSON"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QJsonObject package = document.object();
    if (package.value(QStringLiteral("exportType")).toString()
            != QLatin1String("MachineVisionOfflineSessionExport")
            || package.value(QStringLiteral("schemaVersion")).toInt() != 1) {
        setLastError(QStringLiteral("会话归档格式或版本不受支持"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QJsonObject payload = package.value(QStringLiteral("payload")).toObject();
    const QJsonObject sessionObject =
            payload.value(QStringLiteral("session")).toObject();
    const QJsonObject artifacts =
            payload.value(QStringLiteral("artifacts")).toObject();
    QJsonArray checksumArtifacts;
    for (auto it = artifacts.begin(); it != artifacts.end(); ++it) {
        const QJsonObject artifact = it.value().toObject();
        checksumArtifacts.append(QJsonObject{
            {QStringLiteral("path"), it.key()},
            {QStringLiteral("sha256"), artifact.value(QStringLiteral("sha256"))},
            {QStringLiteral("size"), artifact.value(QStringLiteral("size"))}
        });
    }
    const QJsonObject checksumSource{
        {QStringLiteral("session"), sessionObject},
        {QStringLiteral("artifacts"), checksumArtifacts}
    };
    const QString actualChecksum = sha256(
        QJsonDocument(checksumSource).toJson(QJsonDocument::Compact));
    if (package.value(QStringLiteral("checksum")).toString() != actualChecksum) {
        setLastError(QStringLiteral("会话归档完整性校验失败"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }

    const QDateTime now = QDateTime::currentDateTimeUtc();
    const QString newId = now.toString(QStringLiteral("yyyyMMdd-HHmmss"))
            + QLatin1Char('-')
            + QUuid::createUuid().toString(QUuid::WithoutBraces).left(8);
    const QString directory = sessionDirectory(newId);
    QDir().mkpath(directory);
    for (auto it = artifacts.begin(); it != artifacts.end(); ++it) {
        const QString cleaned = QDir::cleanPath(it.key());
        if (QDir::isAbsolutePath(cleaned) || cleaned.startsWith(QStringLiteral(".."))) {
            setLastError(QStringLiteral("会话归档包含不安全路径：%1").arg(it.key()));
            QDir(directory).removeRecursively();
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
        const QJsonObject artifact = it.value().toObject();
        const QByteArray bytes = QByteArray::fromBase64(
            artifact.value(QStringLiteral("dataBase64")).toString().toLatin1());
        if (sha256(bytes) != artifact.value(QStringLiteral("sha256")).toString()) {
            setLastError(QStringLiteral("会话附件校验失败：%1").arg(it.key()));
            QDir(directory).removeRecursively();
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
        QString error;
        if (!writeBytes(directory + QLatin1Char('/') + cleaned, bytes, &error)) {
            setLastError(error);
            QDir(directory).removeRecursively();
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), lastError()}};
        }
    }
    QVariantMap session = sessionObject.toVariantMap();
    session.insert(QStringLiteral("id"), newId);
    session.insert(QStringLiteral("sourceSessionId"),
                   sessionObject.value(QStringLiteral("id")).toString());
    session.insert(QStringLiteral("importedAt"), now.toString(Qt::ISODateWithMs));
    session.insert(QStringLiteral("updatedAt"), now.toString(Qt::ISODateWithMs));
    session.insert(QStringLiteral("directory"), directory);
    if (!writeSession(session)) {
        QDir(directory).removeRecursively();
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    setLastError(QString());
    refresh();
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("sessionId"), newId},
        {QStringLiteral("sourceSessionId"),
         sessionObject.value(QStringLiteral("id")).toString()},
        {QStringLiteral("title"), session.value(QStringLiteral("title"))},
        {QStringLiteral("inputCount"),
         session.value(QStringLiteral("inputs")).toList().size()},
        {QStringLiteral("artifactCount"), artifacts.size()},
        {QStringLiteral("checksum"), actualChecksum}
    };
}

bool OfflineSessionStore::discardSession(const QString &sessionId)
{
    const QString directory = sessionDirectory(sessionId);
    if (!QFileInfo::exists(directory) || !QDir(directory).removeRecursively()) {
        setLastError(QStringLiteral("无法删除离线会话：%1").arg(sessionId));
        return false;
    }
    setLastError(QString());
    refresh();
    return true;
}

QString OfflineSessionStore::sessionDirectory(const QString &sessionId) const
{
    return m_storageDirectory + QLatin1Char('/')
            + safeComponent(sessionId, QStringLiteral("invalid"));
}

QString OfflineSessionStore::sessionFile(const QString &sessionId) const
{
    return sessionDirectory(sessionId) + QStringLiteral("/session.json");
}

QVariantMap OfflineSessionStore::summaryForSession(const QVariantMap &session) const
{
    const QVariantList inputs = session.value(QStringLiteral("inputs")).toList();
    const QVariantList results = session.value(QStringLiteral("results")).toList();
    const QString sessionId =
            session.value(QStringLiteral("id")).toString().trimmed();
    const QString recipeKey =
            session.value(QStringLiteral("recipeId")).toString().trimmed();
    QVariantMap summary = session.value(QStringLiteral("summary")).toMap();
    if (summary.isEmpty()) {
        summary.insert(QStringLiteral("total"), inputs.size());
        summary.insert(QStringLiteral("completed"), results.size());
    }
    return {
        {QStringLiteral("id"), session.value(QStringLiteral("id"))},
        {QStringLiteral("title"), session.value(QStringLiteral("title"))},
        {QStringLiteral("recipeId"), session.value(QStringLiteral("recipeId"))},
        {QStringLiteral("configurationVersion"),
         session.value(QStringLiteral("configurationVersion"))},
        {QStringLiteral("status"), session.value(QStringLiteral("status"))},
        {QStringLiteral("verdict"), session.value(QStringLiteral("verdict"))},
        {QStringLiteral("startedAt"), session.value(QStringLiteral("startedAt"))},
        {QStringLiteral("updatedAt"), session.value(QStringLiteral("updatedAt"))},
        {QStringLiteral("finalizedAt"),
         session.value(QStringLiteral("finalizedAt"))},
        {QStringLiteral("inputCount"), inputs.size()},
        {QStringLiteral("resultCount"), results.size()},
        {QStringLiteral("isBaseline"),
         !sessionId.isEmpty() && m_baselines.value(recipeKey) == sessionId},
        {QStringLiteral("summary"), summary}
    };
}

void OfflineSessionStore::loadBaselines()
{
    m_baselines.clear();
    QFile input(m_storageDirectory + QStringLiteral("/baselines.json"));
    if (!input.open(QIODevice::ReadOnly | QIODevice::Text))
        return;
    const QJsonDocument document = QJsonDocument::fromJson(input.readAll());
    if (!document.isObject())
        return;
    const QJsonArray rows =
            document.object().value(QStringLiteral("baselines")).toArray();
    for (const QJsonValue &value : rows) {
        const QJsonObject row = value.toObject();
        const QString recipeKey =
                row.value(QStringLiteral("recipeId")).toString().trimmed();
        const QString sessionId =
                row.value(QStringLiteral("sessionId")).toString().trimmed();
        if (!sessionId.isEmpty() && !m_baselines.contains(recipeKey))
            m_baselines.insert(recipeKey, sessionId);
    }
}

bool OfflineSessionStore::saveBaselines()
{
    QJsonArray rows;
    for (auto it = m_baselines.cbegin(); it != m_baselines.cend(); ++it) {
        if (it.value().trimmed().isEmpty())
            continue;
        rows.append(QJsonObject{
            {QStringLiteral("recipeId"), it.key()},
            {QStringLiteral("sessionId"), it.value()}
        });
    }
    const QJsonObject root{
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("baselines"), rows}
    };
    const QByteArray bytes =
            QJsonDocument(root).toJson(QJsonDocument::Indented);
    QString error;
    if (!writeBytes(m_storageDirectory + QStringLiteral("/baselines.json"),
                    bytes, &error)) {
        setLastError(error);
        return false;
    }
    return true;
}

bool OfflineSessionStore::pruneBaselines()
{
    bool changed = false;
    for (auto it = m_baselines.begin(); it != m_baselines.end();) {
        const QString sessionId = it.value().trimmed();
        bool valid = false;
        if (!sessionId.isEmpty()) {
            QFile input(sessionFile(sessionId));
            if (input.open(QIODevice::ReadOnly | QIODevice::Text)) {
                const QJsonDocument document =
                        QJsonDocument::fromJson(input.readAll());
                if (document.isObject()) {
                    const QJsonObject session = document.object();
                    valid = session.value(QStringLiteral("sessionType")).toString()
                                    == QLatin1String("MachineVisionOfflineAcceptanceSession")
                            && session.value(QStringLiteral("id")).toString()
                                    == sessionId
                            && session.value(QStringLiteral("status")).toString()
                                    == QLatin1String("completed")
                            && session.value(QStringLiteral("recipeId")).toString()
                                       .trimmed() == it.key();
                }
            }
        }
        if (valid) {
            ++it;
        } else {
            it = m_baselines.erase(it);
            changed = true;
        }
    }
    return changed ? saveBaselines() : false;
}

bool OfflineSessionStore::writeSession(const QVariantMap &session)
{
    const QString id = session.value(QStringLiteral("id")).toString();
    const QString filePath = sessionFile(id);
    QVariantMap persisted = session;
    const QVariant archived =
            persisted.value(QStringLiteral("archivedConfiguration"));
    const int archivedType = archived.metaType().id();
    if (archivedType == QMetaType::QVariantMap
            || archivedType == QMetaType::QVariantHash) {
        persisted.insert(QStringLiteral("archivedConfiguration"),
                         sanitizeArchivedConfiguration(archived.toMap()));
    }
    const QByteArray bytes =
            QJsonDocument(QJsonObject::fromVariantMap(persisted)).toJson(
                QJsonDocument::Indented);
    QString error;
    if (!writeBytes(filePath, bytes, &error)) {
        setLastError(error);
        return false;
    }
    return true;
}

void OfflineSessionStore::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}
