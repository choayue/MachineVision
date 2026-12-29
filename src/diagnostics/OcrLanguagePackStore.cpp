#include "OcrLanguagePackStore.h"
#include "TessdataResolver.h"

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
#include <QLockFile>
#include <QMap>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QUuid>
#include <QVariant>
#include <QtMath>

#include <algorithm>
#include <cmath>
#include <limits>
#include <utility>

#ifdef MACHINEVISION_WITH_OPENSSL
#include <openssl/bio.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/pem.h>
#endif

#ifdef MACHINEVISION_WITH_TESSERACT
#include <tesseract/baseapi.h>
#endif

namespace {

constexpr qint64 kMaximumPolicyBytes = 4 * 1024 * 1024;
constexpr qint64 kMaximumActiveBytes = 16 * 1024 * 1024;
constexpr qint64 kMaximumManifestBytes = 2 * 1024 * 1024;

const QString kLanguagePattern = QStringLiteral("^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$");
const QString kIdentifierPattern =
        QStringLiteral("^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$");
const QString kLanguageFileNamePattern =
        QStringLiteral("^([A-Za-z0-9][A-Za-z0-9_-]{0,63})\\.traineddata$");

const QStringList kSupportedManifestFeatures{
    QStringLiteral("sha256"),
    QStringLiteral("ed25519"),
    QStringLiteral("detached-ed25519")
};

QString sha256Hex(const QByteArray &bytes)
{
    return QString::fromLatin1(
            QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex());
}

bool isValidIdentifier(const QString &value)
{
    static const QRegularExpression pattern(kIdentifierPattern);
    return pattern.match(value).hasMatch();
}

bool isValidLanguage(const QString &value)
{
    static const QRegularExpression pattern(kLanguagePattern);
    return pattern.match(value).hasMatch();
}

bool isValidRevision(const QString &value)
{
    static const QRegularExpression pattern(QStringLiteral("^(0|[1-9][0-9]*)$"));
    return pattern.match(value).hasMatch() && value.size() <= 128;
}

QString canonicalRevision(const QVariant &value, bool *ok)
{
    if (ok)
        *ok = false;
    if (value.metaType().id() == QMetaType::QString) {
        const QString text = value.toString();
        if (isValidRevision(text)) {
            if (ok)
                *ok = true;
            return text;
        }
        return {};
    }
    const QMetaType type = value.metaType();
    if (type.id() != QMetaType::Int && type.id() != QMetaType::UInt
            && type.id() != QMetaType::LongLong
            && type.id() != QMetaType::ULongLong
            && type.id() != QMetaType::Double) {
        return {};
    }
    bool numberOk = false;
    const double asDouble = value.toDouble(&numberOk);
    if (!numberOk || !std::isfinite(asDouble) || asDouble < 0.0
            || std::floor(asDouble) != asDouble || asDouble > 9.0e18) {
        return {};
    }
    const QString text = QString::number(static_cast<qulonglong>(asDouble));
    if (!isValidRevision(text))
        return {};
    if (ok)
        *ok = true;
    return text;
}

QString incrementRevision(const QString &revision)
{
    QString result = revision.isEmpty() ? QStringLiteral("0") : revision;
    int index = result.size() - 1;
    while (index >= 0 && result.at(index) == QLatin1Char('9')) {
        result[index] = QLatin1Char('0');
        --index;
    }
    if (index >= 0)
        result[index] = QChar(result.at(index).unicode() + 1);
    else
        result.prepend(QLatin1Char('1'));
    return result;
}

bool toIntegralValue(const QVariant &value, qint64 *result)
{
    if (!result)
        return false;
    const QMetaType type = value.metaType();
    if (type.id() == QMetaType::Bool || type.id() == QMetaType::QString)
        return false;
    if (type.id() != QMetaType::Int && type.id() != QMetaType::UInt
            && type.id() != QMetaType::LongLong
            && type.id() != QMetaType::ULongLong
            && type.id() != QMetaType::Double
            && type.id() != QMetaType::Float) {
        return false;
    }
    bool ok = false;
    const double valueAsDouble = value.toDouble(&ok);
    if (!ok || !std::isfinite(valueAsDouble)
            || std::floor(valueAsDouble) != valueAsDouble
            || valueAsDouble < 0.0
            || valueAsDouble > static_cast<double>(std::numeric_limits<qint64>::max())) {
        return false;
    }
    *result = static_cast<qint64>(valueAsDouble);
    return true;
}

bool validPathComponent(const QString &value)
{
    return !value.isEmpty() && value != QLatin1String(".")
            && value != QLatin1String("..")
            && !value.contains(QLatin1Char('/'))
            && !value.contains(QLatin1Char('\\'))
            && QFileInfo(value).fileName() == value
            && QDir::cleanPath(value) == value;
}

bool isPathInside(const QString &root, const QString &candidate)
{
    const QString cleanRoot = QDir::cleanPath(root);
    const QString cleanCandidate = QDir::cleanPath(candidate);
    if (cleanRoot.isEmpty() || cleanCandidate.isEmpty())
        return false;
    if (cleanRoot == cleanCandidate)
        return true;
    const QString prefix = cleanRoot.endsWith(QLatin1Char('/'))
            ? cleanRoot : cleanRoot + QLatin1Char('/');
    return cleanCandidate.startsWith(prefix);
}

// 按词法路径逐段向前探测：先找到与 sourceRoot 规范路径对应的前缀，再检查
// 该前缀之后（含根目录自身）是否经符号链接。这样 macOS 上 /tmp、/var 这类
// 位于来源根目录之上的系统符号链接不会被误判，而根目录内部任何符号链接仍
// 会被拒绝。
bool pathIsInsideRootWithoutSymlink(const QString &canonicalRoot,
                                    const QString &absoluteCandidate)
{
    if (canonicalRoot.isEmpty() || absoluteCandidate.isEmpty())
        return false;
    const QString cleaned = QDir::cleanPath(absoluteCandidate);
    if (cleaned.isEmpty())
        return false;
    const bool absolute = cleaned.startsWith(QLatin1Char('/'));
    const QStringList parts =
            cleaned.split(QLatin1Char('/'), Qt::SkipEmptyParts);
    QString probe;
    // 来源根目录为 "/" 时前缀匹配永远不会命中子路径，必须从根开始判定。
    bool reachedRoot = canonicalRoot == QLatin1String("/")
            && cleaned.startsWith(QLatin1Char('/'));
    for (const QString &part : parts) {
        if (probe.isEmpty())
            probe = absolute ? QLatin1Char('/') + part : part;
        else if (probe == QLatin1String("/"))
            probe += part;
        else
            probe += QLatin1Char('/') + part;
        const QFileInfo info(probe);
        if (reachedRoot) {
            if (info.isSymLink())
                return false;
            continue;
        }
        if (!info.isSymLink() && info.canonicalFilePath() == canonicalRoot)
            reachedRoot = true;
    }
    return reachedRoot;
}

void removeTree(const QString &path)
{
    if (path.isEmpty())
        return;
    const QFileInfo info(path);
    if (info.exists() && !info.isSymLink() && info.isDir())
        QDir(path).removeRecursively();
}

QVariantMap failureData(const QString &code, const QString &error)
{
    return {{QStringLiteral("ok"), false},
            {QStringLiteral("code"), code},
            {QStringLiteral("error"), error}};
}

bool readBoundedFile(const QString &path, qint64 maxBytes, QByteArray *bytes,
                     QString *error)
{
    if (bytes)
        bytes->clear();
    const QFileInfo info(path);
    if (info.isSymLink()) {
        if (error)
            *error = QStringLiteral("拒绝读取符号链接：%1").arg(path);
        return false;
    }
    if (!info.exists()) {
        if (error)
            *error = QStringLiteral("文件不存在：%1").arg(path);
        return false;
    }
    if (!info.isFile()) {
        if (error)
            *error = QStringLiteral("不是普通文件：%1").arg(path);
        return false;
    }
    if (info.size() > maxBytes) {
        if (error)
            *error = QStringLiteral("文件超过大小限制：%1").arg(path);
        return false;
    }
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        if (error)
            *error = QStringLiteral("无法读取文件：%1").arg(file.errorString());
        return false;
    }
    if (bytes)
        *bytes = file.readAll();
    if (file.error() != QFileDevice::NoError) {
        if (error)
            *error = QStringLiteral("读取文件失败：%1").arg(file.errorString());
        return false;
    }
    return true;
}

bool writeJsonFile(const QString &path, const QVariantMap &map,
                   QString *error)
{
    const QByteArray bytes =
            QJsonDocument(QJsonObject::fromVariantMap(map))
                .toJson(QJsonDocument::Indented);
    return OcrLanguagePackStore::writeBytesAtomically(path, bytes, error);
}

bool hashFile(const QString &path, qint64 *size, QString *hash, QString *error)
{
    const QFileInfo info(path);
    if (info.isSymLink()) {
        if (error)
            *error = QStringLiteral("拒绝读取符号链接：%1").arg(path);
        return false;
    }
    if (!info.exists() || !info.isFile()) {
        if (error)
            *error = QStringLiteral("文件不存在或不是普通文件：%1").arg(path);
        return false;
    }
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        if (error)
            *error = QStringLiteral("无法读取文件：%1").arg(file.errorString());
        return false;
    }
    QCryptographicHash digest(QCryptographicHash::Sha256);
    qint64 total = 0;
    while (!file.atEnd()) {
        const QByteArray chunk = file.read(1024 * 1024);
        if (file.error() != QFileDevice::NoError) {
            if (error)
                *error = QStringLiteral("读取文件失败：%1").arg(file.errorString());
            return false;
        }
        total += chunk.size();
        digest.addData(chunk);
    }
    if (size)
        *size = total;
    if (hash)
        *hash = QString::fromLatin1(digest.result().toHex());
    return true;
}

bool copyFileStream(const QString &source, const QString &destination,
                    qint64 maxBytes, QString *error)
{
    const QFileInfo sourceInfo(source);
    if (sourceInfo.isSymLink()) {
        if (error)
            *error = QStringLiteral("拒绝复制符号链接：%1").arg(source);
        return false;
    }
    if (!sourceInfo.exists() || !sourceInfo.isFile()) {
        if (error)
            *error = QStringLiteral("源文件不存在：%1").arg(source);
        return false;
    }
    if (sourceInfo.size() > maxBytes) {
        if (error)
            *error = QStringLiteral("源文件超过大小限制：%1").arg(source);
        return false;
    }
    if (QFileInfo::exists(destination) || QFileInfo(destination).isSymLink()) {
        if (error)
            *error = QStringLiteral("目标文件已存在：%1").arg(destination);
        return false;
    }
    QFile input(source);
    if (!input.open(QIODevice::ReadOnly)) {
        if (error)
            *error = QStringLiteral("无法读取源文件：%1").arg(input.errorString());
        return false;
    }
    QSaveFile output(destination);
    if (!output.open(QIODevice::WriteOnly)) {
        if (error)
            *error = QStringLiteral("无法写入目标文件：%1").arg(output.errorString());
        return false;
    }
    qint64 total = 0;
    while (!input.atEnd()) {
        const QByteArray chunk = input.read(1024 * 1024);
        if (input.error() != QFileDevice::NoError) {
            if (error)
                *error = QStringLiteral("读取源文件失败：%1").arg(input.errorString());
            output.cancelWriting();
            return false;
        }
        total += chunk.size();
        if (total > maxBytes) {
            if (error)
                *error = QStringLiteral("复制超过大小限制：%1").arg(source);
            output.cancelWriting();
            return false;
        }
        if (output.write(chunk) != chunk.size()) {
            if (error)
                *error = QStringLiteral("写入目标文件失败：%1")
                        .arg(output.errorString());
            output.cancelWriting();
            return false;
        }
    }
    if (!output.commit()) {
        if (error)
            *error = QStringLiteral("提交目标文件失败：%1").arg(output.errorString());
        return false;
    }
    return true;
}

QVariantMap normalizeLimits(const QVariantMap &raw, const QVariantMap &defaults,
                            bool requireAllKnown, QString *code, QString *error)
{
    const QVariantMap baseDefaults = defaults.isEmpty()
            ? OcrLanguagePackStore::defaultPolicy()
                  .value(QStringLiteral("limits")).toMap()
            : defaults;
    QVariantMap result = raw;
    struct LimitRange
    {
        const char *key;
        qint64 minimum;
        qint64 maximum;
    };
    const LimitRange ranges[] = {
        {"maxEntries", 1, 1000000},
        {"maxFileBytes", 1, 2000000000},
        {"maxPackageBytes", 1, 2000000000},
        {"maxGenerations", 1, 1000}
    };
    for (const LimitRange &range : ranges) {
        const QString key = QString::fromLatin1(range.key);
        if (!raw.contains(key)) {
            if (requireAllKnown) {
                if (code)
                    *code = QStringLiteral("policy_invalid");
                if (error)
                    *error = QStringLiteral("策略 limits 缺少 %1").arg(key);
                return {};
            }
            result.insert(key, baseDefaults.value(key));
            continue;
        }
        qint64 number = 0;
        if (!toIntegralValue(raw.value(key), &number)
                || number < range.minimum || number > range.maximum) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 limits.%1 超出允许范围").arg(key);
            return {};
        }
        result.insert(key, number);
    }
    const qint64 maxFileBytes = result.value(QStringLiteral("maxFileBytes")).toLongLong();
    const qint64 maxPackageBytes =
            result.value(QStringLiteral("maxPackageBytes")).toLongLong();
    if (maxPackageBytes < maxFileBytes) {
        if (code)
            *code = QStringLiteral("policy_invalid");
        if (error)
            *error = QStringLiteral("策略 limits.maxPackageBytes 不能小于 maxFileBytes");
        return {};
    }
    return result;
}

QVariantMap normalizeSources(const QVariantList &rawSources,
                             QString *code, QString *error)
{
    QVariantList normalized;
    QSet<QString> seenIds;
    for (int index = 0; index < rawSources.size(); ++index) {
        const QVariant entry = rawSources.at(index);
        if (entry.metaType().id() != QMetaType::QVariantMap) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 sources[%1] 必须为对象").arg(index);
            return {};
        }
        QVariantMap source = entry.toMap();
        if (!source.value(QStringLiteral("id")).metaType().isValid()
                || source.value(QStringLiteral("id")).metaType().id()
                        != QMetaType::QString) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 sources[%1].id 必须为字符串").arg(index);
            return {};
        }
        const QString id = source.value(QStringLiteral("id")).toString().trimmed();
        if (!isValidIdentifier(id) || seenIds.contains(id)) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 sources[%1].id 无效或重复").arg(index);
            return {};
        }
        seenIds.insert(id);
        source.insert(QStringLiteral("id"), id);

        QString label;
        if (source.contains(QStringLiteral("label"))) {
            if (source.value(QStringLiteral("label")).metaType().id()
                    != QMetaType::QString) {
                if (code)
                    *code = QStringLiteral("policy_invalid");
                if (error)
                    *error = QStringLiteral("策略 sources[%1].label 必须为字符串")
                            .arg(index);
                return {};
            }
            label = source.value(QStringLiteral("label")).toString();
        }
        source.insert(QStringLiteral("label"), label);

        if (source.value(QStringLiteral("kind")).metaType().id()
                != QMetaType::QString) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 sources[%1].kind 必须为字符串").arg(index);
            return {};
        }
        const QString kind =
                source.value(QStringLiteral("kind")).toString().trimmed();
        if (kind.isEmpty() || kind.size() > 128) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 sources[%1].kind 不能为空").arg(index);
            return {};
        }
        source.insert(QStringLiteral("kind"), kind);

        bool enabled = true;
        if (source.contains(QStringLiteral("enabled"))) {
            if (source.value(QStringLiteral("enabled")).metaType().id()
                    != QMetaType::Bool) {
                if (code)
                    *code = QStringLiteral("policy_invalid");
                if (error)
                    *error = QStringLiteral("策略 sources[%1].enabled 必须为布尔值")
                            .arg(index);
                return {};
            }
            enabled = source.value(QStringLiteral("enabled")).toBool();
        }
        source.insert(QStringLiteral("enabled"), enabled);

        QString rootPath;
        if (source.contains(QStringLiteral("rootPath"))) {
            if (source.value(QStringLiteral("rootPath")).metaType().id()
                    != QMetaType::QString) {
                if (code)
                    *code = QStringLiteral("policy_invalid");
                if (error)
                    *error = QStringLiteral("策略 sources[%1].rootPath 必须为字符串")
                            .arg(index);
                return {};
            }
            rootPath = source.value(QStringLiteral("rootPath")).toString().trimmed();
        }
        if (kind == QLatin1String("localDirectory") && enabled
                && (rootPath.isEmpty() || !QDir::isAbsolutePath(rootPath))) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral(
                        "本机目录来源 sources[%1] 必须填写绝对 rootPath").arg(index);
            return {};
        }
        source.insert(QStringLiteral("rootPath"), rootPath);

        QStringList trustedKeyIds;
        if (source.contains(QStringLiteral("trustedKeyIds"))) {
            const QVariant listValue = source.value(QStringLiteral("trustedKeyIds"));
            const int listType = listValue.metaType().id();
            if (listType != QMetaType::QVariantList
                    && listType != QMetaType::QStringList) {
                if (code)
                    *code = QStringLiteral("policy_invalid");
                if (error)
                    *error = QStringLiteral(
                            "策略 sources[%1].trustedKeyIds 必须为数组").arg(index);
                return {};
            }
            const QVariantList keyIds = listValue.toList();
            for (const QVariant &keyIdValue : keyIds) {
                if (keyIdValue.metaType().id() != QMetaType::QString) {
                    if (code)
                        *code = QStringLiteral("policy_invalid");
                    if (error)
                        *error = QStringLiteral(
                                "策略 sources[%1].trustedKeyIds 条目必须为字符串")
                                .arg(index);
                    return {};
                }
                const QString keyId = keyIdValue.toString().trimmed();
                if (!isValidIdentifier(keyId)) {
                    if (code)
                        *code = QStringLiteral("policy_invalid");
                    if (error)
                        *error = QStringLiteral("策略 sources[%1].trustedKeyIds 无效")
                                .arg(index);
                    return {};
                }
                if (!trustedKeyIds.contains(keyId))
                    trustedKeyIds.append(keyId);
            }
        }
        QVariantList normalizedKeyIds;
        normalizedKeyIds.reserve(trustedKeyIds.size());
        for (const QString &keyId : trustedKeyIds)
            normalizedKeyIds.append(keyId);
        source.insert(QStringLiteral("trustedKeyIds"), normalizedKeyIds);

        QVariantMap metadata;
        if (source.contains(QStringLiteral("metadata"))) {
            if (source.value(QStringLiteral("metadata")).metaType().id()
                    != QMetaType::QVariantMap) {
                if (code)
                    *code = QStringLiteral("policy_invalid");
                if (error)
                    *error = QStringLiteral("策略 sources[%1].metadata 必须为对象")
                            .arg(index);
                return {};
            }
            metadata = source.value(QStringLiteral("metadata")).toMap();
        }
        source.insert(QStringLiteral("metadata"), metadata);
        normalized.append(source);
    }
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("sources"), normalized}};
}

QVariantMap normalizeTrustedKeys(const QVariantList &rawKeys,
                                 QString *code, QString *error)
{
    QVariantList normalized;
    QSet<QString> seenIds;
    for (int index = 0; index < rawKeys.size(); ++index) {
        const QVariant entry = rawKeys.at(index);
        if (entry.metaType().id() != QMetaType::QVariantMap) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 trustedKeys[%1] 必须为对象").arg(index);
            return {};
        }
        QVariantMap key = entry.toMap();
        if (key.value(QStringLiteral("id")).metaType().id() != QMetaType::QString) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 trustedKeys[%1].id 必须为字符串")
                        .arg(index);
            return {};
        }
        const QString id = key.value(QStringLiteral("id")).toString().trimmed();
        if (!isValidIdentifier(id) || seenIds.contains(id)) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 trustedKeys[%1].id 无效或重复")
                        .arg(index);
            return {};
        }
        seenIds.insert(id);
        key.insert(QStringLiteral("id"), id);

        QString label;
        if (key.contains(QStringLiteral("label"))) {
            if (key.value(QStringLiteral("label")).metaType().id()
                    != QMetaType::QString) {
                if (code)
                    *code = QStringLiteral("policy_invalid");
                if (error)
                    *error = QStringLiteral("策略 trustedKeys[%1].label 必须为字符串")
                            .arg(index);
                return {};
            }
            label = key.value(QStringLiteral("label")).toString();
        }
        key.insert(QStringLiteral("label"), label);

        if (key.value(QStringLiteral("publicKey")).metaType().id()
                != QMetaType::QString) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 trustedKeys[%1].publicKey 必须为字符串")
                        .arg(index);
            return {};
        }
        const QString publicKey =
                key.value(QStringLiteral("publicKey")).toString().trimmed();
        QByteArray rawKey;
        QString keyError;
        if (!OcrLanguagePackStore::decodePublicKey(
                    publicKey, &rawKey, &keyError)) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 trustedKeys[%1] 公钥无效：%2")
                        .arg(index).arg(keyError);
            return {};
        }
        key.insert(QStringLiteral("publicKey"), publicKey);

        bool enabled = true;
        if (key.contains(QStringLiteral("enabled"))) {
            if (key.value(QStringLiteral("enabled")).metaType().id()
                    != QMetaType::Bool) {
                if (code)
                    *code = QStringLiteral("policy_invalid");
                if (error)
                    *error = QStringLiteral(
                            "策略 trustedKeys[%1].enabled 必须为布尔值").arg(index);
                return {};
            }
            enabled = key.value(QStringLiteral("enabled")).toBool();
        }
        key.insert(QStringLiteral("enabled"), enabled);
        key.insert(QStringLiteral("fingerprint"),
                   OcrLanguagePackStore::fingerprintForKey(rawKey));

        QVariantMap metadata;
        if (key.contains(QStringLiteral("metadata"))) {
            if (key.value(QStringLiteral("metadata")).metaType().id()
                    != QMetaType::QVariantMap) {
                if (code)
                    *code = QStringLiteral("policy_invalid");
                if (error)
                    *error = QStringLiteral("策略 trustedKeys[%1].metadata 必须为对象")
                            .arg(index);
                return {};
            }
            metadata = key.value(QStringLiteral("metadata")).toMap();
        }
        key.insert(QStringLiteral("metadata"), metadata);
        normalized.append(key);
    }
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("trustedKeys"), normalized}};
}

bool normalizePolicyInternal(const QVariantMap &base,
                             const QVariantMap &input,
                             bool stored,
                             QVariantMap *result,
                             QString *code,
                             QString *error)
{
    if (!result)
        return false;
    QVariantMap normalized = base.isEmpty()
            ? OcrLanguagePackStore::defaultPolicy() : base;

    if (stored) {
        if (!input.contains(QStringLiteral("schemaVersion"))) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略缺少 schemaVersion");
            return false;
        }
        qint64 schemaVersion = 0;
        if (!toIntegralValue(input.value(QStringLiteral("schemaVersion")),
                             &schemaVersion)
                || schemaVersion != 1) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 schemaVersion 必须为 1");
            return false;
        }
        bool revisionOk = false;
        const QString revision =
                canonicalRevision(input.value(QStringLiteral("revision")),
                                  &revisionOk);
        if (!revisionOk) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 revision 必须为十进制数字字符串");
            return false;
        }
        normalized.insert(QStringLiteral("revision"), revision);
    }

    for (auto it = input.constBegin(); it != input.constEnd(); ++it) {
        const QString key = it.key();
        if (key == QStringLiteral("schemaVersion")
                || key == QStringLiteral("revision")
                || key == QStringLiteral("sources")
                || key == QStringLiteral("trustedKeys")
                || key == QStringLiteral("limits")
                || key == QStringLiteral("metadata")) {
            continue;
        }
        normalized.insert(key, it.value());
    }

    if (stored || input.contains(QStringLiteral("sources"))) {
        if (!input.contains(QStringLiteral("sources"))
                || input.value(QStringLiteral("sources")).metaType().id()
                        != QMetaType::QVariantList) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 sources 必须为数组");
            return false;
        }
        const QVariantMap sourcesResult = normalizeSources(
                input.value(QStringLiteral("sources")).toList(), code, error);
        if (!sourcesResult.value(QStringLiteral("ok")).toBool())
            return false;
        normalized.insert(QStringLiteral("sources"),
                          sourcesResult.value(QStringLiteral("sources")));
    }

    if (stored || input.contains(QStringLiteral("trustedKeys"))) {
        if (!input.contains(QStringLiteral("trustedKeys"))
                || input.value(QStringLiteral("trustedKeys")).metaType().id()
                        != QMetaType::QVariantList) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 trustedKeys 必须为数组");
            return false;
        }
        const QVariantMap keysResult = normalizeTrustedKeys(
                input.value(QStringLiteral("trustedKeys")).toList(), code, error);
        if (!keysResult.value(QStringLiteral("ok")).toBool())
            return false;
        normalized.insert(QStringLiteral("trustedKeys"),
                          keysResult.value(QStringLiteral("trustedKeys")));
    }

    if (stored || input.contains(QStringLiteral("limits"))) {
        if (!input.contains(QStringLiteral("limits"))
                || input.value(QStringLiteral("limits")).metaType().id()
                        != QMetaType::QVariantMap) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 limits 必须为对象");
            return false;
        }
        const QVariantMap limits = normalizeLimits(
                input.value(QStringLiteral("limits")).toMap(),
                stored ? QVariantMap{} : base.value(QStringLiteral("limits")).toMap(),
                stored, code, error);
        if (limits.isEmpty())
            return false;
        normalized.insert(QStringLiteral("limits"), limits);
    }

    if (stored || input.contains(QStringLiteral("metadata"))) {
        if (input.contains(QStringLiteral("metadata"))
                && input.value(QStringLiteral("metadata")).metaType().id()
                        != QMetaType::QVariantMap) {
            if (code)
                *code = QStringLiteral("policy_invalid");
            if (error)
                *error = QStringLiteral("策略 metadata 必须为对象");
            return false;
        }
        if (input.contains(QStringLiteral("metadata")))
            normalized.insert(QStringLiteral("metadata"),
                              input.value(QStringLiteral("metadata")));
    }

    normalized.insert(QStringLiteral("schemaVersion"), 1);
    if (!stored) {
        bool revisionOk = false;
        const QString revision =
                canonicalRevision(base.value(QStringLiteral("revision")),
                                  &revisionOk);
        normalized.insert(QStringLiteral("revision"),
                          revisionOk ? revision : QStringLiteral("0"));
    }
    *result = normalized;
    if (code)
        code->clear();
    if (error)
        error->clear();
    return true;
}

struct ManifestEntry
{
    QString language;
    QString file;
    qint64 size{0};
    QString sha256;
    QVariantMap raw;
};

struct ManifestInfo
{
    bool ok{false};
    QString code;
    QString error;
    QVariantMap raw;
    QString packageId;
    QString release;
    QList<ManifestEntry> entries;
};

QVariantMap inheritedActiveDocument(const QVariantMap &effective)
{
    QVariantList languages;
    const QString dataPath =
            effective.value(QStringLiteral("dataPath")).toString();
    const QStringList names =
            effective.value(QStringLiteral("languages")).toStringList();
    for (const QString &language : names) {
        const QString filePath =
                QDir(dataPath).filePath(language + QStringLiteral(".traineddata"));
        qint64 size = 0;
        QString hash;
        QString hashError;
        if (!hashFile(filePath, &size, &hash, &hashError))
            continue;
        languages.append(QVariantMap{
            {QStringLiteral("language"), language},
            {QStringLiteral("file"),
             QStringLiteral("traineddata/%1.traineddata").arg(language)},
            {QStringLiteral("size"), size},
            {QStringLiteral("sha256"), hash},
            {QStringLiteral("packageId"), QString()},
            {QStringLiteral("release"), QString()},
            {QStringLiteral("signerKeyId"), QString()},
            {QStringLiteral("signerFingerprint"), QString()},
            {QStringLiteral("inherited"), true}
        });
    }
    return {
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("dataPath"), dataPath},
        {QStringLiteral("languages"), languages},
        {QStringLiteral("packages"), QVariantList{}}
    };
}

QVariantMap currentLanguageMap(const QVariantList &entries)
{
    QVariantMap result;
    for (const QVariant &value : entries) {
        const QVariantMap entry = value.toMap();
        const QString language =
                entry.value(QStringLiteral("language")).toString();
        if (!language.isEmpty())
            result.insert(language, entry);
    }
    return result;
}

int compareReleaseStrings(const QString &left, const QString &right)
{
    auto parts = [](const QString &value) {
        QStringList result;
        const QString main =
                value.section(QLatin1Char('-'), 0, 0)
                    .section(QLatin1Char('+'), 0, 0);
        const QStringList segments = main.split(QLatin1Char('.'));
        for (const QString &segment : segments) {
            bool ok = false;
            const qulonglong number = segment.toULongLong(&ok);
            result.append(ok ? QStringLiteral("%1").arg(
                                   number, 20, 10, QLatin1Char('0'))
                             : QStringLiteral("~%1").arg(segment));
        }
        return result;
    };
    const QStringList leftParts = parts(left);
    const QStringList rightParts = parts(right);
    const int count = std::max(leftParts.size(), rightParts.size());
    for (int i = 0; i < count; ++i) {
        const QString leftPart = i < leftParts.size() ? leftParts.at(i) : QString();
        const QString rightPart = i < rightParts.size() ? rightParts.at(i) : QString();
        const int compared = QString::compare(leftPart, rightPart);
        if (compared != 0)
            return compared < 0 ? -1 : 1;
    }
    return QString::compare(left, right);
}

QVariantMap findPackageRecord(const QVariantList &packages,
                              const QString &packageId)
{
    for (const QVariant &value : packages) {
        const QVariantMap package = value.toMap();
        if (package.value(QStringLiteral("packageId")).toString() == packageId)
            return package;
    }
    return {};
}

struct PackagePlan
{
    bool ok{false};
    QString code;
    QString error;
    bool alreadyInstalled{false};
    QVariantList rows;
    QVariantList blockers;
    QVariantList changed;
    QVariantList warnings;
    QStringList packageLanguages;
};

QVariantMap blockerObject(const QString &code, const QString &message,
                          const QString &language = QString())
{
    QVariantMap result{{QStringLiteral("code"), code},
                       {QStringLiteral("message"), message}};
    if (!language.isEmpty())
        result.insert(QStringLiteral("language"), language);
    return result;
}

PackagePlan buildPackagePlan(const ManifestInfo &manifest,
                             const QString &manifestSha256,
                             const QVariantMap &planningActive,
                             const QString &packageId,
                             const QString &release)
{
    PackagePlan plan;
    plan.ok = true;
    const QVariantList currentLanguages =
            planningActive.value(QStringLiteral("languages")).toList();
    const QVariantList currentPackages =
            planningActive.value(QStringLiteral("packages")).toList();
    const QVariantMap languageMap = currentLanguageMap(currentLanguages);

    QVariantMap existingPackage =
            findPackageRecord(currentPackages, packageId);
    if (existingPackage.isEmpty()) {
        for (const QVariant &value : currentLanguages) {
            const QVariantMap entry = value.toMap();
            if (entry.value(QStringLiteral("inherited")).toBool())
                continue;
            if (entry.value(QStringLiteral("packageId")).toString()
                    == packageId) {
                existingPackage = {
                    {QStringLiteral("packageId"), packageId},
                    {QStringLiteral("release"),
                     entry.value(QStringLiteral("release"))},
                    {QStringLiteral("manifestSha256"),
                     entry.value(QStringLiteral("manifestSha256"))}
                };
                break;
            }
        }
    }

    bool rollbackBlocked = false;
    const bool hadExisting = !existingPackage.isEmpty();
    const QString currentRelease =
            existingPackage.value(QStringLiteral("release")).toString();
    const QString currentManifestSha =
            existingPackage.value(QStringLiteral("manifestSha256")).toString();
    if (hadExisting && !currentRelease.isEmpty()) {
        const int comparison = compareReleaseStrings(release, currentRelease);
        if (comparison < 0) {
            rollbackBlocked = true;
            plan.blockers.append(blockerObject(
                QStringLiteral("rollback_blocked"),
                QStringLiteral("禁止降级安装同一语言包：当前 %1，目标 %2")
                    .arg(currentRelease, release)));
        } else if (comparison == 0 && !currentManifestSha.isEmpty()
                   && currentManifestSha != manifestSha256) {
            rollbackBlocked = true;
            plan.blockers.append(blockerObject(
                QStringLiteral("rollback_blocked"),
                QStringLiteral("同一语言包发布版本对应不同清单，已拒绝安装")));
        }
    }

    QSet<QString> manifestLanguages;
    for (const ManifestEntry &entry : manifest.entries)
        manifestLanguages.insert(entry.language);

    bool allUnchanged = hadExisting && !rollbackBlocked;
    for (const ManifestEntry &entry : manifest.entries) {
        plan.packageLanguages.append(entry.language);
        const QVariantMap current = languageMap.value(entry.language).toMap();
        const bool hasCurrent = !current.isEmpty();
        const bool inherited =
                current.value(QStringLiteral("inherited")).toBool();
        const QString currentPackageId =
                current.value(QStringLiteral("packageId")).toString();
        const QString currentSha =
                current.value(QStringLiteral("sha256")).toString();
        const QString currentReleaseValue =
                current.value(QStringLiteral("release")).toString();
        const qint64 currentSize =
                current.value(QStringLiteral("size")).toLongLong();

        bool packageConflict = false;
        if (hasCurrent && !inherited && !currentPackageId.isEmpty()
                && currentPackageId != packageId) {
            packageConflict = true;
            plan.blockers.append(blockerObject(
                QStringLiteral("package_conflict"),
                QStringLiteral("语言包 %1 已被其他包 %2 占用")
                    .arg(entry.language, currentPackageId),
                entry.language));
        }

        QString action;
        QString message;
        if (rollbackBlocked || packageConflict) {
            action = QStringLiteral("blocked");
            message = packageConflict
                    ? QStringLiteral("与其他语言包冲突")
                    : QStringLiteral("版本或发布清单校验阻止安装");
            allUnchanged = false;
        } else if (!hasCurrent) {
            action = QStringLiteral("install");
            message = QStringLiteral("将安装新语言包");
            allUnchanged = false;
        } else if (inherited) {
            action = currentSha == entry.sha256 && currentSize == entry.size
                    ? QStringLiteral("install")
                    : QStringLiteral("replace");
            message = QStringLiteral("将把当前继承的外部语言包纳入托管");
            allUnchanged = false;
        } else if (currentPackageId == packageId) {
            if (currentSha == entry.sha256 && currentSize == entry.size) {
                action = currentReleaseValue == release
                        ? QStringLiteral("unchanged")
                        : QStringLiteral("retain");
                message = action == QLatin1String("unchanged")
                        ? QStringLiteral("文件与已安装版本一致")
                        : QStringLiteral("文件一致，将更新包发布记录");
            } else {
                action = QStringLiteral("replace");
                message = QStringLiteral("将用新包替换现有语言包");
                allUnchanged = false;
            }
        } else {
            action = QStringLiteral("blocked");
            message = QStringLiteral("语言包归属冲突");
            allUnchanged = false;
        }

        QVariantMap row{
            {QStringLiteral("language"), entry.language},
            {QStringLiteral("action"), action},
            {QStringLiteral("size"), entry.size},
            {QStringLiteral("sha256"), entry.sha256},
            {QStringLiteral("packageId"), packageId},
            {QStringLiteral("release"), release},
            {QStringLiteral("message"), message}
        };
        if (hasCurrent) {
            row.insert(QStringLiteral("currentSha256"), currentSha);
            row.insert(QStringLiteral("currentSize"), currentSize);
            row.insert(QStringLiteral("currentPackageId"), currentPackageId);
            row.insert(QStringLiteral("currentRelease"), currentReleaseValue);
            row.insert(QStringLiteral("inherited"),
                       inherited);
        }
        plan.rows.append(row);
        if (action != QLatin1String("unchanged"))
            plan.changed.append(QVariantMap{
                {QStringLiteral("language"), entry.language},
                {QStringLiteral("action"), action},
                {QStringLiteral("size"), entry.size},
                {QStringLiteral("sha256"), entry.sha256}
            });
    }

    for (auto it = languageMap.constBegin(); it != languageMap.constEnd(); ++it) {
        if (manifestLanguages.contains(it.key()))
            continue;
        const QVariantMap current = it.value().toMap();
        const bool inherited =
                current.value(QStringLiteral("inherited")).toBool();
        plan.rows.append(QVariantMap{
            {QStringLiteral("language"), it.key()},
            {QStringLiteral("action"), QStringLiteral("retain")},
            {QStringLiteral("size"), current.value(QStringLiteral("size"))},
            {QStringLiteral("sha256"), current.value(QStringLiteral("sha256"))},
            {QStringLiteral("packageId"), packageId},
            {QStringLiteral("release"), release},
            {QStringLiteral("currentSha256"),
             current.value(QStringLiteral("sha256"))},
            {QStringLiteral("currentSize"), current.value(QStringLiteral("size"))},
            {QStringLiteral("currentPackageId"),
             current.value(QStringLiteral("packageId"))},
            {QStringLiteral("currentRelease"),
             current.value(QStringLiteral("release"))},
            {QStringLiteral("inherited"), inherited},
            {QStringLiteral("message"),
             inherited ? QStringLiteral("未包含在新包中，将继续继承当前外部语言包")
                       : QStringLiteral("未包含在新包中，将保留当前语言包")}
        });
    }

    plan.alreadyInstalled = allUnchanged && plan.blockers.isEmpty()
            && !manifest.entries.isEmpty();
    plan.ok = plan.blockers.isEmpty();
    if (!plan.ok) {
        const QVariantMap first = plan.blockers.first().toMap();
        plan.code = first.value(QStringLiteral("code")).toString();
        plan.error = first.value(QStringLiteral("message")).toString();
    } else if (plan.alreadyInstalled) {
        plan.code = QStringLiteral("already_installed");
        plan.error.clear();
    }
    return plan;
}

QByteArray encodeManifestForDigest(const QVariantMap &manifest)
{
    return QJsonDocument(QJsonObject::fromVariantMap(manifest))
            .toJson(QJsonDocument::Compact);
}

bool parseManifestBytes(const QByteArray &bytes, const QVariantMap &limits,
                        ManifestInfo *info, QString *code, QString *error)
{
    if (!info)
        return false;
    *info = ManifestInfo{};
    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(bytes, &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        if (code)
            *code = QStringLiteral("manifest_invalid");
        if (error)
            *error = parseError.error != QJsonParseError::NoError
                    ? QStringLiteral("manifest.json 解析失败：%1")
                          .arg(parseError.errorString())
                    : QStringLiteral("manifest.json 顶层必须为对象");
        return false;
    }
    const QVariantMap raw = document.object().toVariantMap();
    qint64 schemaVersion = 0;
    if (!toIntegralValue(raw.value(QStringLiteral("schemaVersion")),
                         &schemaVersion)
            || schemaVersion != 1) {
        if (code)
            *code = QStringLiteral("manifest_invalid");
        if (error)
            *error = QStringLiteral("manifest.json schemaVersion 必须为 1");
        return false;
    }
    const QString packageId =
            raw.value(QStringLiteral("packageId")).toString().trimmed();
    if (!isValidIdentifier(packageId)) {
        if (code)
            *code = QStringLiteral("manifest_invalid");
        if (error)
            *error = QStringLiteral("manifest.json packageId 无效");
        return false;
    }
    const QString release =
            raw.value(QStringLiteral("release")).toString().trimmed();
    if (release.isEmpty() || release.size() > 128
            || release != raw.value(QStringLiteral("release")).toString()) {
        if (code)
            *code = QStringLiteral("manifest_invalid");
        if (error)
            *error = QStringLiteral("manifest.json release 无效");
        return false;
    }
    for (const QChar character : release) {
        if (character.unicode() < 0x20 || character.unicode() == 0x7f) {
            if (code)
                *code = QStringLiteral("manifest_invalid");
            if (error)
                *error = QStringLiteral("manifest.json release 包含控制字符");
            return false;
        }
    }

    if (raw.contains(QStringLiteral("requiredFeatures"))) {
        if (raw.value(QStringLiteral("requiredFeatures")).metaType().id()
                != QMetaType::QVariantList) {
            if (code)
                *code = QStringLiteral("manifest_invalid");
            if (error)
                *error = QStringLiteral("manifest.json requiredFeatures 必须为数组");
            return false;
        }
        const QVariantList features =
                raw.value(QStringLiteral("requiredFeatures")).toList();
        for (const QVariant &featureValue : features) {
            if (featureValue.metaType().id() != QMetaType::QString) {
                if (code)
                    *code = QStringLiteral("manifest_invalid");
                if (error)
                    *error = QStringLiteral(
                            "manifest.json requiredFeatures 条目必须为字符串");
                return false;
            }
            const QString feature = featureValue.toString();
            if (!kSupportedManifestFeatures.contains(feature)) {
                if (code)
                    *code = QStringLiteral("unsupported_feature");
                if (error)
                    *error = QStringLiteral("语言包需要当前不支持的清单特性：%1")
                            .arg(feature);
                return false;
            }
        }
    }

    if (raw.value(QStringLiteral("languages")).metaType().id()
            != QMetaType::QVariantList) {
        if (code)
            *code = QStringLiteral("manifest_invalid");
        if (error)
            *error = QStringLiteral("manifest.json languages 必须为数组");
        return false;
    }
    const QVariantList languageValues =
            raw.value(QStringLiteral("languages")).toList();
    const qint64 maxEntries =
            limits.value(QStringLiteral("maxEntries")).toLongLong();
    const qint64 maxFileBytes =
            limits.value(QStringLiteral("maxFileBytes")).toLongLong();
    if (languageValues.isEmpty() || languageValues.size() > maxEntries) {
        if (code)
            *code = QStringLiteral("limit_exceeded");
        if (error)
            *error = languageValues.isEmpty()
                    ? QStringLiteral("manifest.json languages 不能为空")
                    : QStringLiteral("语言包条目数超过策略上限：%1").arg(maxEntries);
        return false;
    }

    QSet<QString> seenLanguages;
    QList<ManifestEntry> entries;
    for (int index = 0; index < languageValues.size(); ++index) {
        if (languageValues.at(index).metaType().id()
                != QMetaType::QVariantMap) {
            if (code)
                *code = QStringLiteral("manifest_invalid");
            if (error)
                *error = QStringLiteral("manifest.json languages[%1] 必须为对象")
                        .arg(index);
            return false;
        }
        QVariantMap entry = languageValues.at(index).toMap();
        const QString language =
                entry.value(QStringLiteral("language")).toString().trimmed();
        if (!isValidLanguage(language) || seenLanguages.contains(language)) {
            if (code)
                *code = QStringLiteral("manifest_invalid");
            if (error)
                *error = QStringLiteral("manifest.json languages[%1] 无效或重复")
                        .arg(index);
            return false;
        }
        seenLanguages.insert(language);
        const QString expectedFile =
                QStringLiteral("traineddata/%1.traineddata").arg(language);
        if (entry.contains(QStringLiteral("file"))) {
            if (entry.value(QStringLiteral("file")).metaType().id()
                    != QMetaType::QString
                    || entry.value(QStringLiteral("file")).toString()
                            != expectedFile) {
                if (code)
                    *code = QStringLiteral("manifest_invalid");
                if (error)
                    *error = QStringLiteral(
                            "manifest.json 语言 %1 的文件路径必须为 %2")
                            .arg(language, expectedFile);
                return false;
            }
        }
        qint64 size = 0;
        if (!toIntegralValue(entry.value(QStringLiteral("size")), &size)
                || size <= 0 || size > maxFileBytes) {
            if (code)
                *code = QStringLiteral("limit_exceeded");
            if (error)
                *error = QStringLiteral("manifest.json 语言 %1 的大小无效或超限")
                        .arg(language);
            return false;
        }
        const QString sha256 =
                entry.value(QStringLiteral("sha256")).toString().trimmed().toLower();
        static const QRegularExpression shaPattern(
                QStringLiteral("^[0-9a-f]{64}$"));
        if (!shaPattern.match(sha256).hasMatch()) {
            if (code)
                *code = QStringLiteral("manifest_invalid");
            if (error)
                *error = QStringLiteral("manifest.json 语言 %1 缺少有效 sha256")
                        .arg(language);
            return false;
        }
        if (entry.contains(QStringLiteral("metadata"))
                && entry.value(QStringLiteral("metadata")).metaType().id()
                        != QMetaType::QVariantMap) {
            if (code)
                *code = QStringLiteral("manifest_invalid");
            if (error)
                *error = QStringLiteral("manifest.json 语言 %1 metadata 必须为对象")
                        .arg(language);
            return false;
        }
        entry.insert(QStringLiteral("language"), language);
        entry.insert(QStringLiteral("file"), expectedFile);
        entry.insert(QStringLiteral("size"), size);
        entry.insert(QStringLiteral("sha256"), sha256);
        ManifestEntry normalizedEntry;
        normalizedEntry.language = language;
        normalizedEntry.file = expectedFile;
        normalizedEntry.size = size;
        normalizedEntry.sha256 = sha256;
        normalizedEntry.raw = entry;
        entries.append(normalizedEntry);
    }

    info->ok = true;
    info->raw = raw;
    info->packageId = packageId;
    info->release = release;
    info->entries = entries;
    info->code.clear();
    info->error.clear();
    if (code)
        code->clear();
    if (error)
        error->clear();
    return true;
}

struct PackageScan
{
    bool ok{false};
    QString code;
    QString error;
    QString rootCanonical;
    QString packageCanonical;
    QByteArray manifestBytes;
    QByteArray signatureBytes;
    QMap<QString, QString> trainedDataPaths;
    QMap<QString, qint64> trainedDataSizes;
    qint64 totalBytes{0};
};

bool scanPackageTree(const QString &sourceRoot, const QString &packageDirectory,
                     bool enforceContainment, PackageScan *scan,
                     QString *code, QString *error)
{
    if (!scan)
        return false;
    *scan = PackageScan{};
    const QFileInfo packageInfo(packageDirectory);
    if (packageInfo.isSymLink()) {
        if (code)
            *code = QStringLiteral("symlink_rejected");
        if (error)
            *error = QStringLiteral("语言包目录不能是符号链接");
        return false;
    }
    if (!packageInfo.exists() || !packageInfo.isDir()) {
        if (code)
            *code = QStringLiteral("invalid_path");
        if (error)
            *error = QStringLiteral("语言包目录不存在或不是目录：%1")
                    .arg(packageDirectory);
        return false;
    }

    QString rootCanonical;
    if (enforceContainment) {
        const QFileInfo rootInfo(sourceRoot);
        if (rootInfo.isSymLink()) {
            if (code)
                *code = QStringLiteral("symlink_rejected");
            if (error)
                *error = QStringLiteral("来源根目录不能是符号链接");
            return false;
        }
        if (!rootInfo.exists() || !rootInfo.isDir()) {
            if (code)
                *code = QStringLiteral("invalid_path");
            if (error)
                *error = QStringLiteral("来源根目录不存在或不是目录：%1")
                        .arg(sourceRoot);
            return false;
        }
        rootCanonical = rootInfo.canonicalFilePath();
        if (rootCanonical.isEmpty()) {
            if (code)
                *code = QStringLiteral("invalid_path");
            if (error)
                *error = QStringLiteral("无法解析来源根目录");
            return false;
        }
        const QString absolutePackage =
                QDir::cleanPath(packageInfo.absoluteFilePath());
        if (!pathIsInsideRootWithoutSymlink(rootCanonical, absolutePackage)) {
            if (code)
                *code = QStringLiteral("path_escape");
            if (error)
                *error = QStringLiteral("语言包目录必须位于来源根目录内且不能经过符号链接");
            return false;
        }
    }

    const QString packageCanonical = packageInfo.canonicalFilePath();
    if (packageCanonical.isEmpty()) {
        if (code)
            *code = QStringLiteral("invalid_path");
        if (error)
            *error = QStringLiteral("无法解析语言包目录");
        return false;
    }
    if (enforceContainment && !isPathInside(rootCanonical, packageCanonical)) {
        if (code)
            *code = QStringLiteral("path_escape");
        if (error)
            *error = QStringLiteral("语言包目录解析后逃逸出来源根目录");
        return false;
    }

    const QDir packageDir(packageCanonical);
    const QFileInfoList topEntries = packageDir.entryInfoList(
            QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden
                | QDir::System);
    QSet<QString> topNames;
    for (const QFileInfo &info : topEntries) {
        if (info.isSymLink()) {
            if (code)
                *code = QStringLiteral("symlink_rejected");
            if (error)
                *error = QStringLiteral("语言包包含符号链接：%1").arg(info.fileName());
            return false;
        }
        topNames.insert(info.fileName());
    }
    const QSet<QString> expectedTop{
        QStringLiteral("manifest.json"),
        QStringLiteral("manifest.sig"),
        QStringLiteral("traineddata")
    };
    if (topNames != expectedTop) {
        if (code)
            *code = QStringLiteral("unexpected_entry");
        if (error)
            *error = QStringLiteral("语言包目录必须严格包含 manifest.json、manifest.sig 与 traineddata");
        return false;
    }

    const QString manifestPath =
            packageDir.filePath(QStringLiteral("manifest.json"));
    const QString signaturePath =
            packageDir.filePath(QStringLiteral("manifest.sig"));
    const QFileInfo manifestInfo(manifestPath);
    const QFileInfo signatureInfo(signaturePath);
    const QFileInfo trainedDataInfo(
            packageDir.filePath(QStringLiteral("traineddata")));
    if (manifestInfo.isSymLink() || signatureInfo.isSymLink()
            || trainedDataInfo.isSymLink()) {
        if (code)
            *code = QStringLiteral("symlink_rejected");
        if (error)
            *error = QStringLiteral("语言包包含符号链接");
        return false;
    }
    if (!manifestInfo.isFile() || !signatureInfo.isFile()
            || !trainedDataInfo.isDir()) {
        if (code)
            *code = QStringLiteral("unexpected_entry");
        if (error)
            *error = QStringLiteral("语言包目录结构无效");
        return false;
    }

    QString readError;
    if (!readBoundedFile(manifestPath, kMaximumManifestBytes,
                         &scan->manifestBytes, &readError)) {
        if (code)
            *code = QStringLiteral("manifest_invalid");
        if (error)
            *error = readError;
        return false;
    }
    if (!readBoundedFile(signaturePath, 1024, &scan->signatureBytes,
                         &readError)) {
        if (code)
            *code = QStringLiteral("invalid_signature");
        if (error)
            *error = readError;
        return false;
    }
    if (scan->signatureBytes.size() != 64) {
        if (code)
            *code = QStringLiteral("invalid_signature");
        if (error)
            *error = QStringLiteral("manifest.sig 必须为 64 字节 Ed25519 分离签名");
        return false;
    }

    scan->totalBytes = manifestInfo.size() + signatureInfo.size();
    const QDir trainedDataDir(trainedDataInfo.absoluteFilePath());
    const QFileInfoList dataEntries = trainedDataDir.entryInfoList(
            QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden
                | QDir::System);
    static const QRegularExpression fileNamePattern(kLanguageFileNamePattern);
    for (const QFileInfo &info : dataEntries) {
        if (info.isSymLink()) {
            if (code)
                *code = QStringLiteral("symlink_rejected");
            if (error)
                *error = QStringLiteral("traineddata 包含符号链接：%1")
                        .arg(info.fileName());
            return false;
        }
        if (!info.isFile()) {
            if (code)
                *code = QStringLiteral("unexpected_entry");
            if (error)
                *error = QStringLiteral("traineddata 只允许普通 .traineddata 文件");
            return false;
        }
        const QRegularExpressionMatch match =
                fileNamePattern.match(info.fileName());
        if (!match.hasMatch()) {
            if (code)
                *code = QStringLiteral("unexpected_entry");
            if (error)
                *error = QStringLiteral("traineddata 中存在无效条目：%1")
                        .arg(info.fileName());
            return false;
        }
        const QString language = match.captured(1);
        if (scan->trainedDataPaths.contains(language)) {
            if (code)
                *code = QStringLiteral("manifest_invalid");
            if (error)
                *error = QStringLiteral("语言包中存在重复语言文件：%1").arg(language);
            return false;
        }
        scan->trainedDataPaths.insert(language, info.absoluteFilePath());
        scan->trainedDataSizes.insert(language, info.size());
        scan->totalBytes += info.size();
    }
    if (scan->trainedDataPaths.isEmpty()) {
        if (code)
            *code = QStringLiteral("manifest_invalid");
        if (error)
            *error = QStringLiteral("traineddata 目录不能为空");
        return false;
    }

    scan->ok = true;
    scan->rootCanonical = rootCanonical;
    scan->packageCanonical = packageCanonical;
    if (code)
        code->clear();
    if (error)
        error->clear();
    return true;
}

bool validateManifestAgainstScan(const ManifestInfo &manifest,
                                 const PackageScan &scan,
                                 QString *code, QString *error)
{
    if (manifest.entries.size() != scan.trainedDataPaths.size()) {
        if (code)
            *code = QStringLiteral("manifest_mismatch");
        if (error)
            *error = QStringLiteral("manifest.json 与 traineddata 文件清单不一致");
        return false;
    }
    for (const ManifestEntry &entry : manifest.entries) {
        if (!scan.trainedDataPaths.contains(entry.language)
                || scan.trainedDataSizes.value(entry.language) != entry.size) {
            if (code)
                *code = QStringLiteral("manifest_mismatch");
            if (error)
                *error = QStringLiteral("语言 %1 的文件缺失或大小不符")
                        .arg(entry.language);
            return false;
        }
        qint64 actualSize = 0;
        QString actualHash;
        QString hashError;
        if (!hashFile(scan.trainedDataPaths.value(entry.language),
                      &actualSize, &actualHash, &hashError)) {
            if (code)
                *code = QStringLiteral("manifest_mismatch");
            if (error)
                *error = hashError;
            return false;
        }
        if (actualSize != entry.size || actualHash != entry.sha256) {
            if (code)
                *code = QStringLiteral("hash_mismatch");
            if (error)
                *error = QStringLiteral("语言 %1 的文件哈希不匹配")
                        .arg(entry.language);
            return false;
        }
    }
    if (code)
        code->clear();
    if (error)
        error->clear();
    return true;
}

bool resolveSigner(const QVariantMap &policy, const QVariantMap &source,
                   const QByteArray &manifestBytes,
                   const QByteArray &signatureBytes,
                   QString *signerId, QString *signerFingerprint,
                   QString *code, QString *error)
{
    const QVariantList trustedKeys =
            policy.value(QStringLiteral("trustedKeys")).toList();
    QMap<QString, QVariantMap> keysById;
    for (const QVariant &value : trustedKeys) {
        const QVariantMap key = value.toMap();
        keysById.insert(key.value(QStringLiteral("id")).toString(), key);
    }
    const QStringList referencedIds =
            source.value(QStringLiteral("trustedKeyIds")).toStringList();
    if (referencedIds.isEmpty()) {
        if (code)
            *code = QStringLiteral("no_trusted_key");
        if (error)
            *error = QStringLiteral("来源未配置信任密钥");
        return false;
    }
    bool anyEnabled = false;
    for (const QString &keyId : referencedIds) {
        const QVariantMap key = keysById.value(keyId);
        if (key.isEmpty() || key.value(QStringLiteral("enabled")).toBool() == false)
            continue;
        anyEnabled = true;
        QByteArray rawKey;
        QString decodeError;
        if (!OcrLanguagePackStore::decodePublicKey(
                    key.value(QStringLiteral("publicKey")).toString(),
                    &rawKey, &decodeError)) {
            continue;
        }
        if (OcrLanguagePackStore::verifyEd25519(
                    rawKey, manifestBytes, signatureBytes, nullptr)) {
            if (signerId)
                *signerId = keyId;
            if (signerFingerprint) {
                *signerFingerprint =
                        OcrLanguagePackStore::fingerprintForKey(rawKey);
            }
            if (code)
                code->clear();
            if (error)
                error->clear();
            return true;
        }
    }
    if (!anyEnabled) {
        if (code)
            *code = QStringLiteral("no_trusted_key");
        if (error)
            *error = QStringLiteral("来源引用的信任密钥不存在或已停用");
        return false;
    }
    for (const QVariant &value : trustedKeys) {
        const QVariantMap key = value.toMap();
        if (!key.value(QStringLiteral("enabled")).toBool()
                || referencedIds.contains(key.value(QStringLiteral("id")).toString())) {
            continue;
        }
        QByteArray rawKey;
        if (!OcrLanguagePackStore::decodePublicKey(
                    key.value(QStringLiteral("publicKey")).toString(),
                    &rawKey, nullptr)) {
            continue;
        }
        if (OcrLanguagePackStore::verifyEd25519(
                    rawKey, manifestBytes, signatureBytes, nullptr)) {
            if (code)
                *code = QStringLiteral("untrusted_signing_key");
            if (error)
                *error = QStringLiteral("签名密钥不在来源的信任密钥列表中");
            return false;
        }
    }
    if (code)
        *code = QStringLiteral("invalid_signature");
    if (error)
        *error = QStringLiteral("语言包签名验证失败");
    return false;
}

QVariantMap previewReportBase(const ManifestInfo &manifest,
                              const QString &manifestSha256,
                              const QString &signerKeyId,
                              const QString &signerFingerprint,
                              const QVariantMap &source,
                              const QString &sourceId,
                              const QString &packageDirectory,
                              const QVariantList &rows,
                              const QVariantList &blockers,
                              const QVariantList &warnings,
                              bool ready,
                              bool alreadyInstalled)
{
    const QVariantMap firstBlocker =
            blockers.isEmpty() ? QVariantMap{} : blockers.first().toMap();
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("ready"), ready},
        {QStringLiteral("alreadyInstalled"), alreadyInstalled},
        {QStringLiteral("code"),
         firstBlocker.value(QStringLiteral("code")).toString()},
        {QStringLiteral("error"),
         firstBlocker.value(QStringLiteral("message")).toString()},
        {QStringLiteral("sourceId"), sourceId},
        {QStringLiteral("sourceLabel"),
         source.value(QStringLiteral("label")).toString().isEmpty()
             ? sourceId
             : source.value(QStringLiteral("label")).toString()},
        {QStringLiteral("sourceKind"),
         source.value(QStringLiteral("kind")).toString()},
        {QStringLiteral("packageDirectory"), packageDirectory},
        {QStringLiteral("packageId"), manifest.packageId},
        {QStringLiteral("release"), manifest.release},
        {QStringLiteral("manifestSha256"), manifestSha256},
        {QStringLiteral("signerKeyId"), signerKeyId},
        {QStringLiteral("signerFingerprint"), signerFingerprint},
        {QStringLiteral("rows"), rows},
        {QStringLiteral("blockers"), blockers},
        {QStringLiteral("warnings"), warnings},
        {QStringLiteral("manifest"), manifest.raw}
    };
}

} // namespace

OcrLanguagePackStore::OcrLanguagePackStore(const QString &storageDirectory)
    : m_storageDirectory(QDir::cleanPath(storageDirectory))
{
}

QString OcrLanguagePackStore::defaultStorageDirectory()
{
    return TessdataResolver::storageDirectory();
}

QString OcrLanguagePackStore::policyPath() const
{
    return QDir(m_storageDirectory).filePath(QStringLiteral("policy.json"));
}

QString OcrLanguagePackStore::activePath() const
{
    return QDir(m_storageDirectory).filePath(QStringLiteral("active.json"));
}

QString OcrLanguagePackStore::generationsDirectory() const
{
    return QDir(m_storageDirectory).filePath(QStringLiteral("generations"));
}

QString OcrLanguagePackStore::stagingDirectory() const
{
    return QDir(m_storageDirectory).filePath(QStringLiteral("staging"));
}

QString OcrLanguagePackStore::lockPath() const
{
    return QDir(m_storageDirectory).filePath(QStringLiteral(".ocr-pack.lock"));
}

bool OcrLanguagePackStore::verificationAvailable()
{
#ifdef MACHINEVISION_WITH_OPENSSL
    return true;
#else
    return false;
#endif
}

bool OcrLanguagePackStore::tesseractCompiled()
{
#ifdef MACHINEVISION_WITH_TESSERACT
    return true;
#else
    return false;
#endif
}

QVariantMap OcrLanguagePackStore::defaultPolicy()
{
    return {
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("revision"), QStringLiteral("0")},
        {QStringLiteral("sources"), QVariantList{}},
        {QStringLiteral("trustedKeys"), QVariantList{}},
        {QStringLiteral("limits"), QVariantMap{
             {QStringLiteral("maxEntries"), 256},
             {QStringLiteral("maxFileBytes"), 128 * 1024 * 1024LL},
             {QStringLiteral("maxPackageBytes"), 512 * 1024 * 1024LL},
             {QStringLiteral("maxGenerations"), 5}
         }},
        {QStringLiteral("metadata"), QVariantMap{}}
    };
}

bool OcrLanguagePackStore::normalizePolicyPatch(const QVariantMap &base,
                                                const QVariantMap &patch,
                                                QVariantMap *result,
                                                QString *code,
                                                QString *error)
{
    return normalizePolicyInternal(base, patch, false, result, code, error);
}

bool OcrLanguagePackStore::normalizeStoredPolicy(const QVariantMap &stored,
                                                 QVariantMap *result,
                                                 QString *code,
                                                 QString *error)
{
    return normalizePolicyInternal(defaultPolicy(), stored, true,
                                   result, code, error);
}

bool OcrLanguagePackStore::decodePublicKey(const QString &publicKey,
                                           QByteArray *rawKey,
                                           QString *error)
{
    if (rawKey)
        rawKey->clear();
    const QString trimmed = publicKey.trimmed();
    if (trimmed.isEmpty()) {
        if (error)
            *error = QStringLiteral("公钥为空");
        return false;
    }
#ifdef MACHINEVISION_WITH_OPENSSL
    EVP_PKEY *key = nullptr;
    if (trimmed.startsWith(QStringLiteral("-----BEGIN"))) {
        const QByteArray pem = trimmed.toUtf8();
        BIO *bio = BIO_new_mem_buf(pem.constData(), pem.size());
        if (!bio) {
            if (error)
                *error = QStringLiteral("无法分配公钥解析缓冲区");
            return false;
        }
        key = PEM_read_bio_PUBKEY(bio, nullptr, nullptr, nullptr);
        BIO_free(bio);
        if (!key) {
            ERR_clear_error();
            if (error)
                *error = QStringLiteral("PEM 公钥解析失败");
            return false;
        }
        if (!EVP_PKEY_is_a(key, "ED25519")) {
            EVP_PKEY_free(key);
            if (error)
                *error = QStringLiteral("仅支持 Ed25519 公钥");
            return false;
        }
    } else {
        QByteArray compact = trimmed.toLatin1();
        compact.replace("\r", "").replace("\n", "").replace(" ", "");
        while (compact.size() % 4 != 0)
            compact.append('=');
        QByteArray decoded = QByteArray::fromBase64(
                compact, QByteArray::Base64Encoding
                             | QByteArray::AbortOnBase64DecodingErrors);
        if (decoded.size() != 32) {
            if (error)
                *error = QStringLiteral("原始公钥必须为 32 字节 Base64");
            ERR_clear_error();
            return false;
        }
        key = EVP_PKEY_new_raw_public_key(
                EVP_PKEY_ED25519, nullptr,
                reinterpret_cast<const unsigned char *>(decoded.constData()),
                decoded.size());
        if (!key) {
            ERR_clear_error();
            if (error)
                *error = QStringLiteral("Ed25519 公钥无效");
            return false;
        }
    }
    size_t keyLength = 0;
    if (EVP_PKEY_get_raw_public_key(key, nullptr, &keyLength) != 1
            || keyLength != 32) {
        EVP_PKEY_free(key);
        ERR_clear_error();
        if (error)
            *error = QStringLiteral("无法读取 Ed25519 原始公钥");
        return false;
    }
    QByteArray result(32, '\0');
    if (EVP_PKEY_get_raw_public_key(
                key, reinterpret_cast<unsigned char *>(result.data()),
                &keyLength) != 1) {
        EVP_PKEY_free(key);
        ERR_clear_error();
        if (error)
            *error = QStringLiteral("无法读取 Ed25519 原始公钥");
        return false;
    }
    EVP_PKEY_free(key);
    if (rawKey)
        *rawKey = result;
    if (error)
        error->clear();
    return true;
#else
    Q_UNUSED(trimmed);
    if (error)
        *error = QStringLiteral("当前构建未启用 Ed25519 验签");
    return false;
#endif
}

QString OcrLanguagePackStore::fingerprintForKey(const QByteArray &rawKey)
{
    if (rawKey.size() != 32)
        return {};
    return sha256Hex(rawKey);
}

QString OcrLanguagePackStore::fingerprintForPublicKey(const QString &publicKey)
{
    QByteArray rawKey;
    if (!decodePublicKey(publicKey, &rawKey, nullptr))
        return {};
    return fingerprintForKey(rawKey);
}

bool OcrLanguagePackStore::verifyEd25519(const QByteArray &rawKey,
                                         const QByteArray &message,
                                         const QByteArray &signature,
                                         QString *error)
{
    if (rawKey.size() != 32 || signature.size() != 64) {
        if (error)
            *error = QStringLiteral("Ed25519 公钥或签名长度无效");
        return false;
    }
#ifdef MACHINEVISION_WITH_OPENSSL
    EVP_PKEY *key = EVP_PKEY_new_raw_public_key(
        EVP_PKEY_ED25519, nullptr,
        reinterpret_cast<const unsigned char *>(rawKey.constData()),
        rawKey.size());
    if (!key) {
        ERR_clear_error();
        if (error)
            *error = QStringLiteral("无法加载 Ed25519 公钥");
        return false;
    }
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    if (!ctx) {
        EVP_PKEY_free(key);
        if (error)
            *error = QStringLiteral("无法分配验签上下文");
        return false;
    }
    const bool initialized =
            EVP_DigestVerifyInit(ctx, nullptr, nullptr, nullptr, key) == 1;
    const bool verified = initialized
            && EVP_DigestVerify(
                       ctx,
                       reinterpret_cast<const unsigned char *>(signature.constData()),
                       signature.size(),
                       reinterpret_cast<const unsigned char *>(message.constData()),
                       message.size()) == 1;
    EVP_MD_CTX_free(ctx);
    EVP_PKEY_free(key);
    ERR_clear_error();
    if (!verified) {
        if (error)
            *error = QStringLiteral("Ed25519 签名校验失败");
        return false;
    }
    if (error)
        error->clear();
    return true;
#else
    Q_UNUSED(message);
    if (error)
        *error = QStringLiteral("当前构建未启用 Ed25519 验签");
    return false;
#endif
}

OcrLanguagePackStore::PolicyLoad OcrLanguagePackStore::loadPolicy() const
{
    PolicyLoad result;
    result.policy = defaultPolicy();
    if (m_storageDirectory.isEmpty()) {
        result.ok = false;
        result.code = QStringLiteral("storage_unavailable");
        result.error = QStringLiteral("语言包存储目录不可用");
        return result;
    }
    const QString path = policyPath();
    const QFileInfo info(path);
    if (info.isSymLink()) {
        result.ok = false;
        result.exists = true;
        result.code = QStringLiteral("policy_invalid");
        result.error = QStringLiteral("policy.json 不能是符号链接");
        return result;
    }
    if (!info.exists()) {
        result.ok = true;
        result.exists = false;
        return result;
    }
    result.exists = true;
    QByteArray bytes;
    QString readError;
    if (!readBoundedFile(path, kMaximumPolicyBytes, &bytes, &readError)) {
        result.ok = false;
        result.code = QStringLiteral("policy_invalid");
        result.error = readError;
        return result;
    }
    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(bytes, &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        result.ok = false;
        result.code = QStringLiteral("policy_invalid");
        result.error = parseError.error != QJsonParseError::NoError
                ? QStringLiteral("policy.json 解析失败：%1")
                      .arg(parseError.errorString())
                : QStringLiteral("policy.json 顶层必须为对象");
        return result;
    }
    QVariantMap normalized;
    QString code;
    QString error;
    if (!normalizeStoredPolicy(document.object().toVariantMap(),
                               &normalized, &code, &error)) {
        result.ok = false;
        result.code = code;
        result.error = error;
        return result;
    }
    result.ok = true;
    result.policy = normalized;
    return result;
}

OcrLanguagePackStore::PolicySave OcrLanguagePackStore::savePolicyPatch(
        const QVariantMap &patch, const QString &expectedRevision) const
{
    PolicySave save;
    if (m_storageDirectory.isEmpty()) {
        save.code = QStringLiteral("storage_unavailable");
        save.error = QStringLiteral("语言包存储目录不可用");
        return save;
    }
    if (!QDir().mkpath(m_storageDirectory)) {
        save.code = QStringLiteral("storage_unavailable");
        save.error = QStringLiteral("无法创建语言包存储目录：%1")
                .arg(m_storageDirectory);
        return save;
    }
    QLockFile lock(lockPath());
    lock.setStaleLockTime(30000);
    if (!lock.tryLock(5000)) {
        save.code = QStringLiteral("locked");
        save.error = QStringLiteral("语言包策略正在被其他操作修改");
        return save;
    }
    const PolicyLoad current = loadPolicy();
    if (!current.ok) {
        save.code = current.code;
        save.error = current.error;
        save.policy = current.policy;
        return save;
    }
    const QString currentRevision =
            current.policy.value(QStringLiteral("revision")).toString();
    const QString expected = expectedRevision.trimmed();
    if (expected != currentRevision) {
        save.code = QStringLiteral("policy_changed");
        save.error = QStringLiteral("语言包策略已被修改，请刷新后重试");
        save.policy = current.policy;
        return save;
    }
    QVariantMap normalized;
    QString code;
    QString error;
    if (!normalizePolicyPatch(current.policy, patch,
                              &normalized, &code, &error)) {
        save.code = code;
        save.error = error;
        save.policy = current.policy;
        return save;
    }
    normalized.insert(QStringLiteral("revision"),
                      incrementRevision(currentRevision));
    normalized.insert(QStringLiteral("schemaVersion"), 1);
    QString writeError;
    if (!writeJsonFile(policyPath(), normalized, &writeError)) {
        save.code = QStringLiteral("io");
        save.error = writeError;
        save.policy = current.policy;
        return save;
    }
    save.ok = true;
    save.policy = normalized;
    return save;
}

OcrLanguagePackStore::ActiveLoad OcrLanguagePackStore::loadActive() const
{
    ActiveLoad result;
    if (m_storageDirectory.isEmpty()) {
        result.ok = false;
        result.code = QStringLiteral("storage_unavailable");
        result.error = QStringLiteral("语言包存储目录不可用");
        return result;
    }
    const QString path = activePath();
    const QFileInfo info(path);
    if (info.isSymLink()) {
        result.ok = false;
        result.exists = true;
        result.code = QStringLiteral("active_invalid");
        result.error = QStringLiteral("active.json 不能是符号链接");
        return result;
    }
    if (!info.exists()) {
        result.ok = true;
        result.exists = false;
        return result;
    }
    result.exists = true;
    QByteArray bytes;
    QString readError;
    if (!readBoundedFile(path, kMaximumActiveBytes, &bytes, &readError)) {
        result.ok = false;
        result.code = QStringLiteral("active_invalid");
        result.error = readError;
        return result;
    }
    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(bytes, &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        result.ok = false;
        result.code = QStringLiteral("active_invalid");
        result.error = parseError.error != QJsonParseError::NoError
                ? QStringLiteral("active.json 解析失败：%1")
                      .arg(parseError.errorString())
                : QStringLiteral("active.json 顶层必须为对象");
        return result;
    }
    const QVariantMap raw = document.object().toVariantMap();
    qint64 schemaVersion = 0;
    if (!toIntegralValue(raw.value(QStringLiteral("schemaVersion")),
                         &schemaVersion)
            || schemaVersion != 1) {
        result.ok = false;
        result.code = QStringLiteral("active_invalid");
        result.error = QStringLiteral("active.json schemaVersion 必须为 1");
        return result;
    }
    const QString generation =
            raw.value(QStringLiteral("generation")).toString().trimmed();
    if (!validPathComponent(generation)) {
        result.ok = false;
        result.code = QStringLiteral("active_invalid");
        result.error = QStringLiteral("active.json generation 无效");
        return result;
    }
    bool revisionOk = false;
    QString revision =
            canonicalRevision(raw.value(QStringLiteral("activeRevision")),
                              &revisionOk);
    if (!revisionOk) {
        if (raw.value(QStringLiteral("activeRevision")).isValid()
                && !raw.value(QStringLiteral("activeRevision")).isNull()) {
            result.ok = false;
            result.code = QStringLiteral("active_invalid");
            result.error = QStringLiteral("active.json activeRevision 无效");
            return result;
        }
        revision = generation;
    }
    const QString dataPath = dataPathForGeneration(generation);
    const QFileInfo dataInfo(dataPath);
    const QFileInfo generationInfo(
            QDir(m_storageDirectory).filePath(
                QStringLiteral("generations/%1").arg(generation)));
    const QString generationsRoot = generationsDirectory();
    if (QFileInfo(generationsRoot).isSymLink()
            || generationInfo.isSymLink() || dataInfo.isSymLink()
            || !dataInfo.exists() || !dataInfo.isDir()) {
        result.ok = false;
        result.code = QStringLiteral("active_corrupt");
        result.error = QStringLiteral("托管语言包数据目录不可用或包含符号链接");
        return result;
    }
    if (raw.value(QStringLiteral("languages")).metaType().id()
            != QMetaType::QVariantList) {
        result.ok = false;
        result.code = QStringLiteral("active_invalid");
        result.error = QStringLiteral("active.json languages 必须为数组");
        return result;
    }
    const QVariantList rawLanguages =
            raw.value(QStringLiteral("languages")).toList();
    QVariantList normalizedLanguages;
    QSet<QString> seen;
    for (int index = 0; index < rawLanguages.size(); ++index) {
        QVariantMap entry;
        QString language;
        if (rawLanguages.at(index).metaType().id() == QMetaType::QString) {
            language = rawLanguages.at(index).toString().trimmed();
            entry.insert(QStringLiteral("language"), language);
        } else if (rawLanguages.at(index).metaType().id()
                   == QMetaType::QVariantMap) {
            entry = rawLanguages.at(index).toMap();
            language =
                    entry.value(QStringLiteral("language")).toString().trimmed();
            entry.insert(QStringLiteral("language"), language);
        } else {
            result.ok = false;
            result.code = QStringLiteral("active_invalid");
            result.error = QStringLiteral("active.json languages[%1] 类型无效")
                    .arg(index);
            return result;
        }
        if (!isValidLanguage(language) || seen.contains(language)) {
            result.ok = false;
            result.code = QStringLiteral("active_invalid");
            result.error = QStringLiteral("active.json languages[%1] 语言无效")
                    .arg(index);
            return result;
        }
        seen.insert(language);
        const QString file =
                QDir(dataPath).filePath(language + QStringLiteral(".traineddata"));
        qint64 actualSize = 0;
        QString actualHash;
        QString hashError;
        if (!hashFile(file, &actualSize, &actualHash, &hashError)) {
            result.ok = false;
            result.code = QStringLiteral("active_corrupt");
            result.error = QStringLiteral("active.json 引用的语言文件不可用：%1")
                    .arg(language);
            return result;
        }
        const QVariant declaredSize = entry.value(QStringLiteral("size"));
        const QString declaredHash =
                entry.value(QStringLiteral("sha256")).toString().toLower();
        if ((declaredSize.isValid()
             && declaredSize.toLongLong() != actualSize)
                || (!declaredHash.isEmpty() && declaredHash != actualHash)) {
            result.ok = false;
            result.code = QStringLiteral("active_corrupt");
            result.error = QStringLiteral("托管语言包文件与 active.json 不一致：%1")
                    .arg(language);
            return result;
        }
        entry.insert(QStringLiteral("file"),
                     QStringLiteral("traineddata/%1.traineddata").arg(language));
        entry.insert(QStringLiteral("size"), actualSize);
        entry.insert(QStringLiteral("sha256"), actualHash);
        normalizedLanguages.append(entry);
    }
    QVariantList packages;
    if (raw.contains(QStringLiteral("packages"))) {
        if (raw.value(QStringLiteral("packages")).metaType().id()
                != QMetaType::QVariantList) {
            result.ok = false;
            result.code = QStringLiteral("active_invalid");
            result.error = QStringLiteral("active.json packages 必须为数组");
            return result;
        }
        packages = raw.value(QStringLiteral("packages")).toList();
    }
    result.ok = true;
    result.exists = true;
    result.activeRevision = revision;
    result.generation = generation;
    result.dataPath = dataPath;
    result.languages = normalizedLanguages;
    result.packages = packages;
    result.document = raw;
    return result;
}

QString OcrLanguagePackStore::dataPathForGeneration(
        const QString &generation) const
{
    if (!validPathComponent(generation) || m_storageDirectory.isEmpty())
        return {};
    return QDir(m_storageDirectory).absoluteFilePath(
                QStringLiteral("generations/%1/traineddata").arg(generation));
}

OcrLanguagePackStore::PreviewResult OcrLanguagePackStore::preview(
        const QString &sourceId, const QString &packageDirectory,
        const PolicyLoad &policy, const ActiveLoad &active) const
{
    PreviewResult result;
    auto fail = [&result](const QString &code, const QString &error) {
        result.ok = false;
        result.ready = false;
        result.code = code;
        result.error = error;
        result.report.clear();
        result.report = failureData(code, error);
        return result;
    };
    if (!verificationAvailable())
        return fail(QStringLiteral("verification_unavailable"),
                    QStringLiteral("当前构建未启用 Ed25519 验签"));
    if (!tesseractCompiled())
        return fail(QStringLiteral("ocr_unavailable"),
                    QStringLiteral("当前构建未启用 Tesseract OCR"));
    if (!policy.ok)
        return fail(policy.code.isEmpty()
                            ? QStringLiteral("policy_invalid") : policy.code,
                    policy.error);
    if (!active.ok)
        return fail(active.code.isEmpty()
                            ? QStringLiteral("active_invalid") : active.code,
                    active.error);
    if (m_storageDirectory.isEmpty())
        return fail(QStringLiteral("storage_unavailable"),
                    QStringLiteral("语言包存储目录不可用"));

    const QVariantMap policyMap = policy.policy;
    QVariantMap source;
    const QVariantList sources =
            policyMap.value(QStringLiteral("sources")).toList();
    for (const QVariant &value : sources) {
        const QVariantMap candidate = value.toMap();
        if (candidate.value(QStringLiteral("id")).toString() == sourceId) {
            source = candidate;
            break;
        }
    }
    if (source.isEmpty())
        return fail(QStringLiteral("source_not_found"),
                    QStringLiteral("未找到所选语言包来源"));
    if (!source.value(QStringLiteral("enabled")).toBool())
        return fail(QStringLiteral("source_disabled"),
                    QStringLiteral("所选语言包来源已停用"));
    if (source.value(QStringLiteral("kind")).toString()
            != QLatin1String("localDirectory")) {
        return fail(QStringLiteral("unsupported_source_kind"),
                    QStringLiteral("当前版本仅支持本机目录语言包来源"));
    }
    const QString sourceRoot =
            source.value(QStringLiteral("rootPath")).toString();
    if (sourceRoot.isEmpty() || !QDir::isAbsolutePath(sourceRoot))
        return fail(QStringLiteral("invalid_path"),
                    QStringLiteral("语言包来源 rootPath 必须为绝对路径"));
    if (packageDirectory.trimmed().isEmpty())
        return fail(QStringLiteral("invalid_path"),
                    QStringLiteral("请填写语言包目录"));

    const QVariantMap limits =
            policyMap.value(QStringLiteral("limits")).toMap();
    const qint64 maxFileBytes =
            limits.value(QStringLiteral("maxFileBytes")).toLongLong();
    const qint64 maxPackageBytes =
            limits.value(QStringLiteral("maxPackageBytes")).toLongLong();

    PackageScan scan;
    QString scanCode;
    QString scanError;
    if (!scanPackageTree(sourceRoot, packageDirectory.trimmed(), true,
                         &scan,
                         &scanCode, &scanError)) {
        return fail(scanCode, scanError);
    }
    if (scan.manifestBytes.size() > maxFileBytes
            || scan.signatureBytes.size() > maxFileBytes) {
        return fail(QStringLiteral("limit_exceeded"),
                    QStringLiteral("清单或签名字节数超过策略上限"));
    }
    if (scan.totalBytes > maxPackageBytes) {
        return fail(QStringLiteral("limit_exceeded"),
                    QStringLiteral("语言包总字节数超过策略上限"));
    }
    for (auto it = scan.trainedDataSizes.constBegin();
         it != scan.trainedDataSizes.constEnd(); ++it) {
        if (it.value() > maxFileBytes) {
            return fail(QStringLiteral("limit_exceeded"),
                        QStringLiteral("语言文件 %1 超过单文件字节上限")
                            .arg(it.key()));
        }
    }

    ManifestInfo manifest;
    QString manifestCode;
    QString manifestError;
    if (!parseManifestBytes(scan.manifestBytes, limits,
                            &manifest, &manifestCode, &manifestError)) {
        return fail(manifestCode, manifestError);
    }
    if (!validateManifestAgainstScan(manifest, scan,
                                     &manifestCode, &manifestError)) {
        return fail(manifestCode, manifestError);
    }

    QString signerId;
    QString signerFingerprint;
    QString signerCode;
    QString signerError;
    if (!resolveSigner(policyMap, source, scan.manifestBytes,
                       scan.signatureBytes, &signerId, &signerFingerprint,
                       &signerCode, &signerError)) {
        return fail(signerCode, signerError);
    }

    const QString manifestSha256 = sha256Hex(scan.manifestBytes);
    QVariantMap planningActive = active.document;
    planningActive.insert(QStringLiteral("languages"), active.languages);
    planningActive.insert(QStringLiteral("packages"), active.packages);
    if (!active.exists) {
        planningActive = inheritedActiveDocument(
                TessdataResolver::resolveEffectiveTessdata());
    }
    const PackagePlan plan = buildPackagePlan(
            manifest, manifestSha256, planningActive,
            manifest.packageId, manifest.release);
    result.ok = true;
    result.ready = plan.ok;
    result.code = plan.code;
    result.error = plan.error;
    result.manifest = manifest.raw;
    result.manifestSha256 = manifestSha256;
    result.signerFingerprint = signerFingerprint;
    result.packageLanguages = plan.packageLanguages;
    result.report = previewReportBase(
            manifest, manifestSha256, signerId, signerFingerprint,
            source, sourceId, packageDirectory.trimmed(),
            plan.rows, plan.blockers, plan.warnings,
            plan.ok, plan.alreadyInstalled);
    result.report.insert(QStringLiteral("signerKeyId"), signerId);
    if (!plan.ok)
        return result;

    if (!QDir().mkpath(stagingDirectory())) {
        return fail(QStringLiteral("staging_failed"),
                    QStringLiteral("无法创建语言包暂存目录"));
    }
    const QFileInfo stagingRootInfo(stagingDirectory());
    if (stagingRootInfo.isSymLink()) {
        return fail(QStringLiteral("staging_failed"),
                    QStringLiteral("语言包暂存目录不能是符号链接"));
    }
    const QString stageName =
            QStringLiteral("stage-%1")
                .arg(QUuid::createUuid().toString(QUuid::WithoutBraces));
    const QString stagePath = QDir(stagingDirectory()).filePath(stageName);
    if (!QDir().mkpath(QDir(stagePath).filePath(QStringLiteral("traineddata")))) {
        return fail(QStringLiteral("staging_failed"),
                    QStringLiteral("无法创建语言包暂存工作区"));
    }
    QString stageError;
    auto cleanupStage = [&stagePath]() { removeTree(stagePath); };
    if (!copyFileStream(scan.packageCanonical
                                + QStringLiteral("/manifest.json"),
                        QDir(stagePath).filePath(QStringLiteral("manifest.json")),
                        kMaximumManifestBytes, &stageError)
            || !copyFileStream(scan.packageCanonical
                                       + QStringLiteral("/manifest.sig"),
                               QDir(stagePath).filePath(QStringLiteral("manifest.sig")),
                               1024, &stageError)) {
        cleanupStage();
        return fail(QStringLiteral("staging_failed"), stageError);
    }
    for (const ManifestEntry &entry : manifest.entries) {
        const QString destination =
                QDir(stagePath).filePath(entry.file);
        if (!copyFileStream(scan.trainedDataPaths.value(entry.language),
                            destination, entry.size, &stageError)) {
            cleanupStage();
            return fail(QStringLiteral("staging_failed"), stageError);
        }
        qint64 copiedSize = 0;
        QString copiedHash;
        if (!hashFile(destination, &copiedSize, &copiedHash, &stageError)
                || copiedSize != entry.size
                || copiedHash != entry.sha256) {
            cleanupStage();
            return fail(QStringLiteral("staging_failed"),
                        QStringLiteral("暂存语言文件校验失败：%1")
                            .arg(entry.language));
        }
    }
    result.stagingDirectory = stagePath;
    result.report.insert(QStringLiteral("stagingReady"), true);
    return result;
}

OcrLanguagePackStore::InstallPreparation OcrLanguagePackStore::prepareInstall(
        const QString &stagingDirectoryPath,
        const QVariantMap &manifestMap,
        const QString &manifestSha256,
        const QString &signerKeyId,
        const QString &signerFingerprint,
        const QVariantMap &policyMap,
        const ActiveLoad &active,
        const QString &expectedPolicyRevision,
        const QString &expectedActiveRevision,
        const QString &auditId,
        const TesseractValidator &validator) const
{
    InstallPreparation prep;
    auto fail = [&prep](const QString &code, const QString &error) {
        prep.ok = false;
        prep.alreadyInstalled = false;
        prep.code = code;
        prep.error = error;
        return prep;
    };
    auto cleanupGeneration = [&prep]() {
        if (!prep.nextGenerationPath.isEmpty())
            removeTree(prep.nextGenerationPath);
        prep.nextGenerationPath.clear();
    };
    if (!verificationAvailable())
        return fail(QStringLiteral("verification_unavailable"),
                    QStringLiteral("当前构建未启用 Ed25519 验签"));
    if (!active.ok)
        return fail(QStringLiteral("active_invalid"), active.error);
    QVariantMap normalizedPolicy;
    QString policyCode;
    QString policyError;
    if (!normalizeStoredPolicy(policyMap, &normalizedPolicy,
                               &policyCode, &policyError)) {
        return fail(policyCode, policyError);
    }
    const QString currentPolicyRevision =
            normalizedPolicy.value(QStringLiteral("revision")).toString();
    if (currentPolicyRevision != expectedPolicyRevision) {
        return fail(QStringLiteral("policy_changed"),
                    QStringLiteral("语言包策略已变化，请重新预览"));
    }
    const QString currentActiveRevision =
            active.exists ? active.activeRevision : QString();
    if (currentActiveRevision != expectedActiveRevision) {
        return fail(QStringLiteral("active_changed"),
                    QStringLiteral("已安装语言包状态已变化，请重新预览"));
    }
    if (stagingDirectoryPath.trimmed().isEmpty()
            || manifestSha256.size() != 64) {
        return fail(QStringLiteral("preview_invalid"),
                    QStringLiteral("安装暂存信息无效"));
    }
    const QFileInfo stageInfo(stagingDirectoryPath);
    if (stageInfo.isSymLink()) {
        return fail(QStringLiteral("preview_invalid"),
                    QStringLiteral("语言包暂存目录不能是符号链接"));
    }
    const QString canonicalStage = stageInfo.canonicalFilePath();
    const QString stagingRoot = QFileInfo(stagingDirectory()).canonicalFilePath();
    if (canonicalStage.isEmpty() || stagingRoot.isEmpty()
            || !isPathInside(stagingRoot, canonicalStage)
            || canonicalStage == stagingRoot) {
        return fail(QStringLiteral("preview_invalid"),
                    QStringLiteral("语言包暂存目录不在受控存储中"));
    }

    PackageScan scan;
    QString scanCode;
    QString scanError;
    if (!scanPackageTree(QString(), canonicalStage, false,
                         &scan,
                         &scanCode, &scanError)) {
        return fail(scanCode, scanError);
    }
    if (sha256Hex(scan.manifestBytes) != manifestSha256.toLower()) {
        return fail(QStringLiteral("preview_changed"),
                    QStringLiteral("暂存清单在预览后发生变化"));
    }

    QVariantMap signerKey;
    const QVariantList keys =
            normalizedPolicy.value(QStringLiteral("trustedKeys")).toList();
    for (const QVariant &value : keys) {
        const QVariantMap key = value.toMap();
        if (key.value(QStringLiteral("id")).toString() == signerKeyId) {
            signerKey = key;
            break;
        }
    }
    if (signerKey.isEmpty() || !signerKey.value(QStringLiteral("enabled")).toBool()) {
        return fail(QStringLiteral("untrusted_signing_key"),
                    QStringLiteral("签名密钥不存在或已停用"));
    }
    QByteArray rawKey;
    QString decodeError;
    if (!decodePublicKey(
                signerKey.value(QStringLiteral("publicKey")).toString(),
                &rawKey, &decodeError)) {
        return fail(QStringLiteral("untested_signing_key"), decodeError);
    }
    const QString actualFingerprint = fingerprintForKey(rawKey);
    if (actualFingerprint != signerFingerprint
            || !verifyEd25519(rawKey, scan.manifestBytes,
                              scan.signatureBytes, nullptr)) {
        return fail(QStringLiteral("invalid_signature"),
                    QStringLiteral("语言包签名校验失败"));
    }

    const QVariantMap limits = normalizedPolicy
            .value(QStringLiteral("limits")).toMap();
    ManifestInfo manifest;
    if (!parseManifestBytes(scan.manifestBytes, limits,
                            &manifest, &scanCode, &scanError))
        return fail(scanCode, scanError);
    if (manifest.packageId != manifestMap.value(QStringLiteral("packageId")).toString()
            || manifest.release != manifestMap.value(QStringLiteral("release")).toString()) {
        return fail(QStringLiteral("preview_changed"),
                    QStringLiteral("暂存清单与预览信息不一致"));
    }
    if (!validateManifestAgainstScan(manifest, scan,
                                     &scanCode, &scanError)) {
        return fail(scanCode, scanError);
    }
    if (scan.manifestBytes.size() > limits.value(QStringLiteral("maxFileBytes")).toLongLong()
            || scan.totalBytes > limits.value(QStringLiteral("maxPackageBytes")).toLongLong()) {
        return fail(QStringLiteral("limit_exceeded"),
                    QStringLiteral("语言包超过策略中的字节上限"));
    }
    for (auto it = scan.trainedDataSizes.constBegin();
         it != scan.trainedDataSizes.constEnd(); ++it) {
        if (it.value() > limits.value(QStringLiteral("maxFileBytes")).toLongLong())
            return fail(QStringLiteral("limit_exceeded"),
                        QStringLiteral("语言文件超过单文件字节上限"));
    }

    QVariantMap planningActive = active.document;
    planningActive.insert(QStringLiteral("languages"), active.languages);
    planningActive.insert(QStringLiteral("packages"), active.packages);
    const QVariantMap inherited = inheritedActiveDocument(
            TessdataResolver::resolveEffectiveTessdata());
    if (!active.exists)
        planningActive = inherited;
    const PackagePlan plan = buildPackagePlan(
            manifest, manifestSha256, planningActive,
            manifest.packageId, manifest.release);
    if (!plan.ok)
        return fail(plan.code, plan.error);
    if (plan.alreadyInstalled) {
        prep.ok = true;
        prep.alreadyInstalled = true;
        prep.code = QStringLiteral("already_installed");
        prep.activeRevision = currentActiveRevision;
        prep.generation = active.generation;
        prep.installedLanguages = plan.packageLanguages;
        prep.changed = {};
        prep.nextActiveDocument = active.document;
        for (const QVariant &warning : plan.warnings)
            prep.warnings.append(warning.toString());
        return prep;
    }

    if (QFileInfo(generationsDirectory()).isSymLink())
        return fail(QStringLiteral("storage_invalid"),
                    QStringLiteral("语言包代际目录不能是符号链接"));
    if (!QDir().mkpath(generationsDirectory()))
        return fail(QStringLiteral("storage_unavailable"),
                    QStringLiteral("无法创建语言包代际目录"));
    const QString generation = QStringLiteral("g-%1-%2")
            .arg(QDateTime::currentMSecsSinceEpoch())
            .arg(QUuid::createUuid().toString(QUuid::WithoutBraces).left(8));
    const QString generationPath =
            QDir(generationsDirectory()).absoluteFilePath(generation);
    const QString dataDirectory =
            QDir(generationPath).filePath(QStringLiteral("traineddata"));
    if (!QDir().mkpath(dataDirectory))
        return fail(QStringLiteral("storage_unavailable"),
                    QStringLiteral("无法创建新语言包代际目录"));
    prep.nextGenerationPath = generationPath;

    QVariantMap finalLanguages = currentLanguageMap(planningActive
            .value(QStringLiteral("languages")).toList());
    QSet<QString> packageLanguages;
    for (const ManifestEntry &entry : manifest.entries)
        packageLanguages.insert(entry.language);

    for (auto it = finalLanguages.constBegin();
         it != finalLanguages.constEnd(); ++it) {
        if (packageLanguages.contains(it.key()))
            continue;
        const QVariantMap entry = it.value().toMap();
        const QString oldFile = active.exists
                ? QDir(active.dataPath).filePath(
                      it.key() + QStringLiteral(".traineddata"))
                : QDir(planningActive.value(QStringLiteral("dataPath")).toString())
                      .filePath(it.key() + QStringLiteral(".traineddata"));
        const QString destination =
                QDir(dataDirectory).filePath(
                    it.key() + QStringLiteral(".traineddata"));
        QString copyError;
        if (!copyFileStream(oldFile, destination,
                            limits.value(QStringLiteral("maxFileBytes")).toLongLong(),
                            &copyError)) {
            cleanupGeneration();
            return fail(QStringLiteral("generation_failed"),
                        QStringLiteral("保留语言 %1 失败：%2")
                            .arg(it.key(), copyError));
        }
        qint64 copiedSize = 0;
        QString copiedHash;
        if (!hashFile(destination, &copiedSize, &copiedHash, &copyError)
                || copiedHash != entry.value(QStringLiteral("sha256")).toString()) {
            cleanupGeneration();
            return fail(QStringLiteral("generation_failed"),
                        QStringLiteral("保留语言 %1 的校验失败").arg(it.key()));
        }
    }

    for (const ManifestEntry &entry : manifest.entries) {
        const QString sourceFile =
                QDir(canonicalStage).filePath(entry.file);
        const QString destination =
                QDir(dataDirectory).filePath(
                    entry.language + QStringLiteral(".traineddata"));
        QString copyError;
        if (!copyFileStream(sourceFile, destination,
                            limits.value(QStringLiteral("maxFileBytes")).toLongLong(),
                            &copyError)) {
            cleanupGeneration();
            return fail(QStringLiteral("generation_failed"), copyError);
        }
        qint64 copiedSize = 0;
        QString copiedHash;
        if (!hashFile(destination, &copiedSize, &copiedHash, &copyError)
                || copiedSize != entry.size
                || copiedHash != entry.sha256) {
            cleanupGeneration();
            return fail(QStringLiteral("generation_failed"),
                        QStringLiteral("安装语言 %1 的校验失败")
                            .arg(entry.language));
        }
        QVariantMap installedEntry = entry.raw;
        installedEntry.insert(QStringLiteral("language"), entry.language);
        installedEntry.insert(QStringLiteral("file"), entry.file);
        installedEntry.insert(QStringLiteral("size"), entry.size);
        installedEntry.insert(QStringLiteral("sha256"), entry.sha256);
        installedEntry.insert(QStringLiteral("packageId"), manifest.packageId);
        installedEntry.insert(QStringLiteral("release"), manifest.release);
        installedEntry.insert(QStringLiteral("signerKeyId"), signerKeyId);
        installedEntry.insert(QStringLiteral("signerFingerprint"),
                              signerFingerprint);
        installedEntry.insert(QStringLiteral("inherited"), false);
        installedEntry.insert(QStringLiteral("manifestSha256"), manifestSha256);
        finalLanguages.insert(entry.language, installedEntry);
    }

    QStringList installedLanguages = finalLanguages.keys();
    installedLanguages.sort(Qt::CaseInsensitive);
    if (validator) {
        QString validationError;
        if (!validator(dataDirectory, installedLanguages, &validationError)) {
            cleanupGeneration();
            return fail(QStringLiteral("validation_failed"),
                        validationError.isEmpty()
                            ? QStringLiteral("语言包未能通过 OCR 引擎初始化校验")
                            : validationError);
        }
    }

    QVariantList finalLanguageList;
    for (const QString &language : std::as_const(installedLanguages))
        finalLanguageList.append(finalLanguages.value(language).toMap());

    QVariantMap nextDocument = active.exists
            ? active.document
            : QVariantMap{{QStringLiteral("schemaVersion"), 1}};
    const QString nextRevision =
            active.activeRevision.isEmpty()
            ? QStringLiteral("1") : incrementRevision(active.activeRevision);
    nextDocument.insert(QStringLiteral("schemaVersion"), 1);
    nextDocument.insert(QStringLiteral("activeRevision"), nextRevision);
    nextDocument.insert(QStringLiteral("generation"), generation);
    nextDocument.insert(QStringLiteral("policyRevision"), currentPolicyRevision);
    nextDocument.insert(QStringLiteral("languages"), finalLanguageList);
    nextDocument.insert(QStringLiteral("installedAt"),
                        QDateTime::currentDateTimeUtc()
                            .toString(Qt::ISODateWithMs));

    QVariantList packages = planningActive
            .value(QStringLiteral("packages")).toList();
    QSet<QString> retainedPackageIds;
    for (auto it = finalLanguages.constBegin();
         it != finalLanguages.constEnd(); ++it) {
        const QString ownerId =
                it.value().toMap().value(QStringLiteral("packageId")).toString();
        if (!ownerId.isEmpty())
            retainedPackageIds.insert(ownerId);
    }
    QVariantList nextPackages;
    for (const QVariant &value : packages) {
        const QVariantMap package = value.toMap();
        const QString packageId =
                package.value(QStringLiteral("packageId")).toString();
        if (packageId != manifest.packageId
                && retainedPackageIds.contains(packageId))
            nextPackages.append(package);
    }
    const QVariantMap packageRecord{
        {QStringLiteral("packageId"), manifest.packageId},
        {QStringLiteral("release"), manifest.release},
        {QStringLiteral("manifestSha256"), manifestSha256},
        {QStringLiteral("signerKeyId"), signerKeyId},
        {QStringLiteral("signerFingerprint"), signerFingerprint},
        {QStringLiteral("installedAt"),
         QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs)},
        {QStringLiteral("auditId"), auditId},
        {QStringLiteral("languages"), plan.packageLanguages},
        {QStringLiteral("manifest"), manifest.raw},
        {QStringLiteral("metadata"),
         manifest.raw.value(QStringLiteral("metadata")).toMap()}
    };
    nextPackages.append(packageRecord);
    nextDocument.insert(QStringLiteral("packages"), nextPackages);

    prep.ok = true;
    prep.alreadyInstalled = false;
    prep.code.clear();
    prep.error.clear();
    prep.activeRevision = nextRevision;
    prep.generation = generation;
    prep.installedLanguages = installedLanguages;
    prep.changed = plan.changed;
    prep.nextActiveDocument = nextDocument;
    for (const QVariant &warning : plan.warnings)
        prep.warnings.append(warning.toString());
    return prep;
}

OcrLanguagePackStore::PublishResult OcrLanguagePackStore::publishActive(
        const QVariantMap &nextActiveDocument,
        const QString &expectedPolicyRevision,
        const QString &expectedActiveRevision,
        int maxGenerations) const
{
    PublishResult result;
    auto fail = [&result](const QString &code, const QString &error) {
        result.ok = false;
        result.code = code;
        result.error = error;
        return result;
    };
    const QString generation =
            nextActiveDocument.value(QStringLiteral("generation")).toString();
    if (!validPathComponent(generation) || m_storageDirectory.isEmpty())
        return fail(QStringLiteral("active_invalid"),
                    QStringLiteral("待发布代际名称无效"));
    const QString generationPath =
            QDir(generationsDirectory()).absoluteFilePath(generation);
    const QString dataPath = dataPathForGeneration(generation);
    if (QFileInfo(dataPath).isSymLink() || !QDir(dataPath).exists())
        return fail(QStringLiteral("generation_missing"),
                    QStringLiteral("待发布语言包代际目录不存在"));
    QLockFile lock(lockPath());
    lock.setStaleLockTime(30000);
    if (!lock.tryLock(5000))
        return fail(QStringLiteral("locked"),
                    QStringLiteral("语言包发布正在被其他操作占用"));
    const PolicyLoad policy = loadPolicy();
    if (!policy.ok)
        return fail(policy.code, policy.error);
    if (policy.policy.value(QStringLiteral("revision")).toString()
            != expectedPolicyRevision) {
        removeTree(generationPath);
        return fail(QStringLiteral("policy_changed"),
                    QStringLiteral("语言包策略已变化，发布已取消"));
    }
    const ActiveLoad active = loadActive();
    if (!active.ok) {
        removeTree(generationPath);
        return fail(QStringLiteral("active_invalid"), active.error);
    }
    const QString currentRevision =
            active.exists ? active.activeRevision : QString();
    if (currentRevision != expectedActiveRevision) {
        removeTree(generationPath);
        return fail(QStringLiteral("active_changed"),
                    QStringLiteral("已安装语言包状态已变化，发布已取消"));
    }
    if (nextActiveDocument.value(QStringLiteral("schemaVersion")).toInt() != 1
            || nextActiveDocument.value(QStringLiteral("languages")).metaType().id()
                    != QMetaType::QVariantList) {
        removeTree(generationPath);
        return fail(QStringLiteral("active_invalid"),
                    QStringLiteral("待发布 active.json 内容无效"));
    }
    const QVariantList languages =
            nextActiveDocument.value(QStringLiteral("languages")).toList();
    for (const QVariant &value : languages) {
        const QVariantMap entry = value.toMap();
        const QString language =
                entry.value(QStringLiteral("language")).toString();
        if (!isValidLanguage(language)) {
            removeTree(generationPath);
            return fail(QStringLiteral("active_invalid"),
                        QStringLiteral("待发布语言标识无效"));
        }
        const QString file =
                QDir(dataPath).filePath(language + QStringLiteral(".traineddata"));
        qint64 actualSize = 0;
        QString actualHash;
        if (!hashFile(file, &actualSize, &actualHash, nullptr)
                || actualSize != entry.value(QStringLiteral("size")).toLongLong()
                || actualHash != entry.value(QStringLiteral("sha256")).toString()) {
            removeTree(generationPath);
            return fail(QStringLiteral("generation_corrupt"),
                        QStringLiteral("待发布语言文件校验失败：%1").arg(language));
        }
    }
    QString writeError;
    if (!writeJsonFile(activePath(), nextActiveDocument, &writeError)) {
        removeTree(generationPath);
        return fail(QStringLiteral("io"), writeError);
    }
    const int effectiveMaxGenerations = maxGenerations > 0
            ? maxGenerations
            : policy.policy.value(QStringLiteral("limits")).toMap()
                  .value(QStringLiteral("maxGenerations")).toInt();
    pruneGenerations(generation, qMax(1, effectiveMaxGenerations));
    result.ok = true;
    result.activeRevision =
            nextActiveDocument.value(QStringLiteral("activeRevision")).toString();
    result.generation = generation;
    return result;
}

bool OcrLanguagePackStore::writeBytesAtomically(const QString &path,
                                                const QByteArray &bytes,
                                                QString *error)
{
    if (path.isEmpty()) {
        if (error)
            *error = QStringLiteral("目标路径为空");
        return false;
    }
    const QFileInfo info(path);
    if (info.isSymLink()) {
        if (error)
            *error = QStringLiteral("拒绝写入符号链接：%1").arg(path);
        return false;
    }
    const QDir parent = info.absoluteDir();
    if (!parent.exists() && !QDir().mkpath(parent.absolutePath())) {
        if (error)
            *error = QStringLiteral("无法创建父目录：%1").arg(parent.absolutePath());
        return false;
    }
    QSaveFile file(path);
    file.setDirectWriteFallback(false);
    if (!file.open(QIODevice::WriteOnly)) {
        if (error)
            *error = QStringLiteral("无法打开目标文件：%1").arg(file.errorString());
        return false;
    }
    if (file.write(bytes) != bytes.size()) {
        if (error)
            *error = QStringLiteral("写入目标文件失败：%1").arg(file.errorString());
        file.cancelWriting();
        return false;
    }
    if (!file.commit()) {
        if (error)
            *error = QStringLiteral("提交目标文件失败：%1").arg(file.errorString());
        return false;
    }
    if (error)
        error->clear();
    return true;
}

void OcrLanguagePackStore::removeDirectory(const QString &path) const
{
    if (path.isEmpty() || m_storageDirectory.isEmpty())
        return;
    const QString clean = QDir::cleanPath(QFileInfo(path).absoluteFilePath());
    const QString storage = QDir::cleanPath(
            QFileInfo(m_storageDirectory).absoluteFilePath());
    if (!isPathInside(storage, clean) || clean == storage)
        return;
    removeTree(path);
}

void OcrLanguagePackStore::pruneGenerations(const QString &keepGeneration,
                                            int maxGenerations) const
{
    if (maxGenerations < 1 || !QDir(generationsDirectory()).exists())
        return;
    const QDir root(generationsDirectory());
    const QFileInfoList entries = root.entryInfoList(
            QDir::Dirs | QDir::NoDotAndDotDot | QDir::Hidden
                | QDir::System);
    QList<QFileInfo> removable;
    for (const QFileInfo &entry : entries) {
        if (entry.isSymLink() || !validPathComponent(entry.fileName())
                || entry.fileName() == keepGeneration
                || !entry.fileName().startsWith(QStringLiteral("g-"))) {
            continue;
        }
        removable.append(entry);
    }
    std::sort(removable.begin(), removable.end(),
              [](const QFileInfo &left, const QFileInfo &right) {
                  if (left.lastModified() != right.lastModified())
                      return left.lastModified() < right.lastModified();
                  return left.fileName() < right.fileName();
              });
    const int keepOthers = qMax(0, maxGenerations - 1);
    while (removable.size() > keepOthers) {
        const QFileInfo entry = removable.takeFirst();
        QDir(entry.absoluteFilePath()).removeRecursively();
    }
}
