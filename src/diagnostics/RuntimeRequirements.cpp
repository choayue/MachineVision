#include "RuntimeRequirements.h"

#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonValue>
#include <QMetaType>
#include <QRegularExpression>
#include <QSet>

#include <utility>

namespace {

QStringList stringListFromVariant(const QVariant &value)
{
    QStringList result;
    if (value.metaType().id() == QMetaType::QStringList) {
        result = value.toStringList();
    } else if (value.metaType().id() == QMetaType::QVariantList) {
        const QVariantList list = value.toList();
        result.reserve(list.size());
        for (const QVariant &entry : list)
            result.append(entry.toString());
    }
    return result;
}

QVariantMap blocker(const QString &code, const QString &message, int index,
                    const QString &id = QString())
{
    QVariantMap result{
        {QStringLiteral("code"), code},
        {QStringLiteral("message"), message},
        {QStringLiteral("severity"), QStringLiteral("blocker")}
    };
    if (index >= 0)
        result.insert(QStringLiteral("index"), index);
    if (!id.isEmpty())
        result.insert(QStringLiteral("id"), id);
    return result;
}

QVariantMap checkEntry(const QString &id, const QString &status,
                       const QString &detail)
{
    return {
        {QStringLiteral("key"), QStringLiteral("dependencies.runtime.") + id},
        {QStringLiteral("status"), status},
        {QStringLiteral("detail"), detail},
        {QStringLiteral("id"), id}
    };
}

bool validRequirementId(const QString &id)
{
    static const QRegularExpression pattern(
            QStringLiteral("^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$"));
    if (!pattern.match(id).hasMatch())
        return false;
    static const QRegularExpression stablePart(
            QStringLiteral("[A-Za-z0-9]"));
    return stablePart.match(id).hasMatch();
}

bool validOcrLanguage(const QString &language)
{
    static const QRegularExpression pattern(
            QStringLiteral("^[A-Za-z0-9][A-Za-z0-9_.+-]{0,127}$"));
    if (!pattern.match(language).hasMatch())
        return false;
    if (language.contains(QStringLiteral(".."))
            || language == QLatin1String(".")
            || language == QLatin1String("..")) {
        return false;
    }
    return QFileInfo(language).fileName() == language
            && QDir::cleanPath(language) == language;
}

bool validCapabilityTarget(const QString &target)
{
    if (target.isEmpty() || target.size() > 256)
        return false;
    for (const QChar character : target) {
        const ushort code = character.unicode();
        if (code < 0x20 || code == 0x7f)
            return false;
    }
    const QStringList parts = target.split(QLatin1Char('.'));
    for (const QString &part : parts) {
        if (part.trimmed().isEmpty())
            return false;
    }
    return true;
}

bool isNumeric(const QVariant &value)
{
    switch (value.metaType().id()) {
    case QMetaType::Int:
    case QMetaType::UInt:
    case QMetaType::LongLong:
    case QMetaType::ULongLong:
    case QMetaType::Double:
    case QMetaType::Float:
        return true;
    default:
        return false;
    }
}

bool valuesEqual(const QVariant &expected, const QVariant &actual)
{
    if (isNumeric(expected) && isNumeric(actual))
        return expected.toDouble() == actual.toDouble();
    if (expected.metaType().id() == QMetaType::Bool
            || actual.metaType().id() == QMetaType::Bool) {
        return expected.metaType().id() == QMetaType::Bool
                && actual.metaType().id() == QMetaType::Bool
                && expected.toBool() == actual.toBool();
    }
    if (expected.metaType().id() == QMetaType::QString
            || actual.metaType().id() == QMetaType::QString) {
        return expected.metaType().id() == QMetaType::QString
                && actual.metaType().id() == QMetaType::QString
                && expected.toString() == actual.toString();
    }
    return QJsonValue::fromVariant(expected) == QJsonValue::fromVariant(actual);
}

bool isTruthy(const QVariant &value)
{
    if (!value.isValid() || value.isNull())
        return false;
    if (value.metaType().id() == QMetaType::Bool)
        return value.toBool();
    if (isNumeric(value))
        return value.toDouble() != 0.0;
    if (value.metaType().id() == QMetaType::QString)
        return !value.toString().trimmed().isEmpty();
    if (value.metaType().id() == QMetaType::QVariantList)
        return !value.toList().isEmpty();
    if (value.metaType().id() == QMetaType::QVariantMap)
        return !value.toMap().isEmpty();
    if (value.metaType().id() == QMetaType::QStringList)
        return !value.toStringList().isEmpty();
    return true;
}

bool resolveCapability(const QVariantMap &environment, const QString &target,
                       QVariant *actual)
{
    if (environment.contains(target)) {
        if (actual)
            *actual = environment.value(target);
        return true;
    }
    QStringList parts = target.split(QLatin1Char('.'));
    const QString first = parts.takeFirst();
    if (!environment.contains(first))
        return false;
    QVariant current = environment.value(first);
    for (const QString &part : parts) {
        if (current.metaType().id() != QMetaType::QVariantMap)
            return false;
        const QVariantMap map = current.toMap();
        if (!map.contains(part))
            return false;
        current = map.value(part);
    }
    if (actual)
        *actual = current;
    return true;
}

QString hashFile(const QString &path, bool *ok)
{
    if (ok)
        *ok = false;
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    QCryptographicHash hash(QCryptographicHash::Sha256);
    while (!file.atEnd()) {
        const QByteArray chunk = file.read(1024 * 1024);
        if (file.error() != QFileDevice::NoError)
            return {};
        hash.addData(chunk);
    }
    if (ok)
        *ok = true;
    return QString::fromLatin1(hash.result().toHex());
}

QVariantMap evaluateOcrLanguage(const QVariantMap &requirement,
                                const QVariantMap &environment)
{
    QVariantMap result = requirement;
    result.insert(QStringLiteral("status"), QStringLiteral("unverified"));
    result.insert(QStringLiteral("passed"), false);
    const QString target = requirement.value(QStringLiteral("target")).toString();
    if (!environment.contains(QStringLiteral("ocr"))) {
        result.insert(QStringLiteral("message"),
                      QStringLiteral("缺少 OCR 运行环境信息，无法核验语言包：%1")
                          .arg(target));
        return result;
    }
    const QVariantMap ocr = environment.value(QStringLiteral("ocr")).toMap();
    const bool available = ocr.value(QStringLiteral("available")).toBool();
    const bool initialized = !ocr.contains(QStringLiteral("initialized"))
            || ocr.value(QStringLiteral("initialized")).toBool();
    if (!available || !initialized) {
        result.insert(QStringLiteral("status"), QStringLiteral("unavailable"));
        result.insert(QStringLiteral("message"),
                      QStringLiteral("目标工位 OCR 运行环境不可用"));
        return result;
    }
    const QStringList languages =
            stringListFromVariant(ocr.value(QStringLiteral("languages")));
    if (!languages.contains(target)) {
        result.insert(QStringLiteral("status"), QStringLiteral("missing"));
        result.insert(QStringLiteral("message"),
                      QStringLiteral("缺少 OCR 语言包：%1").arg(target));
        return result;
    }

    const QString expectedHash =
            requirement.value(QStringLiteral("sha256")).toString();
    if (expectedHash.isEmpty()) {
        result.insert(QStringLiteral("status"), QStringLiteral("passed"));
        result.insert(QStringLiteral("passed"), true);
        result.insert(QStringLiteral("message"),
                      QStringLiteral("OCR 语言包已安装：%1").arg(target));
        return result;
    }

    const QString dataPath =
            ocr.value(QStringLiteral("dataPath")).toString().trimmed();
    if (dataPath.isEmpty()) {
        result.insert(QStringLiteral("status"), QStringLiteral("unverified"));
        result.insert(QStringLiteral("message"),
                      QStringLiteral("缺少 tessdata 目录，无法校验 %1 的文件哈希")
                          .arg(target));
        return result;
    }
    const QFileInfo directoryInfo(dataPath);
    const QString canonicalDirectory = directoryInfo.canonicalFilePath();
    if (canonicalDirectory.isEmpty() || !directoryInfo.isDir()) {
        result.insert(QStringLiteral("status"), QStringLiteral("unverified"));
        result.insert(QStringLiteral("message"),
                      QStringLiteral("tessdata 目录不存在，无法校验 %1 的文件哈希")
                          .arg(target));
        return result;
    }
    const QString fileName = target + QStringLiteral(".traineddata");
    const QFileInfo fileInfo(QDir(canonicalDirectory).filePath(fileName));
    const QString canonicalFile = fileInfo.canonicalFilePath();
    const QDir canonicalDir(canonicalDirectory);
    if (canonicalFile.isEmpty() || !fileInfo.isFile()
            || !canonicalFile.startsWith(canonicalDir.absolutePath()
                                         + QLatin1Char('/'))) {
        result.insert(QStringLiteral("status"), QStringLiteral("missing"));
        result.insert(QStringLiteral("message"),
                      QStringLiteral("未找到语言包文件：%1").arg(fileName));
        return result;
    }
    bool hashOk = false;
    const QString actualHash = hashFile(canonicalFile, &hashOk);
    if (!hashOk) {
        result.insert(QStringLiteral("status"), QStringLiteral("unverified"));
        result.insert(QStringLiteral("message"),
                      QStringLiteral("无法读取语言包文件：%1").arg(fileName));
        return result;
    }
    result.insert(QStringLiteral("actualSha256"), actualHash);
    if (actualHash != expectedHash.toLower()) {
        result.insert(QStringLiteral("status"), QStringLiteral("mismatch"));
        result.insert(QStringLiteral("message"),
                      QStringLiteral("OCR 语言包哈希不匹配：%1").arg(target));
        return result;
    }
    result.insert(QStringLiteral("status"), QStringLiteral("passed"));
    result.insert(QStringLiteral("passed"), true);
    result.insert(QStringLiteral("message"),
                  QStringLiteral("OCR 语言包及哈希校验通过：%1").arg(target));
    return result;
}

QVariantMap evaluateCapability(const QVariantMap &requirement,
                               const QVariantMap &environment)
{
    QVariantMap result = requirement;
    result.insert(QStringLiteral("status"), QStringLiteral("unverified"));
    result.insert(QStringLiteral("passed"), false);
    const QString target = requirement.value(QStringLiteral("target")).toString();
    if (environment.isEmpty()) {
        result.insert(QStringLiteral("message"),
                      QStringLiteral("缺少目标工位运行环境信息，无法核验能力：%1")
                          .arg(target));
        return result;
    }
    QVariant actual;
    if (!resolveCapability(environment, target, &actual)) {
        result.insert(QStringLiteral("status"), QStringLiteral("missing"));
        result.insert(QStringLiteral("message"),
                      QStringLiteral("目标工位未报告能力：%1").arg(target));
        return result;
    }
    result.insert(QStringLiteral("actual"), actual);
    if (requirement.contains(QStringLiteral("expected"))) {
        const QVariant expected = requirement.value(QStringLiteral("expected"));
        if (!valuesEqual(expected, actual)) {
            result.insert(QStringLiteral("status"), QStringLiteral("mismatch"));
            result.insert(QStringLiteral("message"),
                          QStringLiteral("运行能力 %1 不匹配").arg(target));
            return result;
        }
    } else if (!isTruthy(actual)) {
        result.insert(QStringLiteral("status"), QStringLiteral("unavailable"));
        result.insert(QStringLiteral("message"),
                      QStringLiteral("目标工位能力不可用：%1").arg(target));
        return result;
    }
    result.insert(QStringLiteral("status"), QStringLiteral("passed"));
    result.insert(QStringLiteral("passed"), true);
    result.insert(QStringLiteral("message"),
                  QStringLiteral("运行能力核验通过：%1").arg(target));
    return result;
}

} // namespace

namespace RuntimeRequirements {

QVariantMap validateDefinitions(const QVariant &rawRequirements)
{
    QVariantList blockers;
    QVariantList normalized;
    QSet<QString> seenIds;

    bool listLike = false;
    QVariantList entries;
    if (!rawRequirements.isValid() || rawRequirements.isNull()) {
        listLike = true;
    } else if (rawRequirements.metaType().id() == QMetaType::QVariantList) {
        listLike = true;
        entries = rawRequirements.toList();
    } else if (rawRequirements.metaType().id() == QMetaType::QStringList
               && rawRequirements.toStringList().isEmpty()) {
        listLike = true;
    }
    if (!listLike) {
        blockers.append(blocker(
                QStringLiteral("dependencies.runtime.invalidList"),
                QStringLiteral("运行依赖清单必须是数组"), -1));
    }
    if (entries.size() > kMaxRequirements) {
        blockers.append(blocker(
                QStringLiteral("dependencies.runtime.tooMany"),
                QStringLiteral("运行依赖最多允许 %1 项").arg(kMaxRequirements),
                -1));
        while (entries.size() > kMaxRequirements)
            entries.removeLast();
    }

    for (int index = 0; index < entries.size(); ++index) {
        const QVariant entry = entries.at(index);
        if (entry.metaType().id() != QMetaType::QVariantMap) {
            blockers.append(blocker(
                    QStringLiteral("dependencies.runtime.invalidEntry"),
                    QStringLiteral("运行依赖第 %1 项必须是对象").arg(index + 1),
                    index));
            continue;
        }
        QVariantMap requirement = entry.toMap();
        const QVariant idValue = requirement.value(QStringLiteral("id"));
        QString id = idValue.toString().trimmed();
        const QString foldedId = id.toLower();
        if (idValue.metaType().id() != QMetaType::QString
                || id.isEmpty() || !validRequirementId(id)) {
            blockers.append(blocker(
                    QStringLiteral("dependencies.runtime.id.invalid"),
                    QStringLiteral("运行依赖第 %1 项的 id 缺失或格式无效").arg(index + 1),
                    index, id));
            continue;
        }
        if (seenIds.contains(foldedId)) {
            blockers.append(blocker(
                    QStringLiteral("dependencies.runtime.id.duplicate"),
                    QStringLiteral("运行依赖 id 重复：%1").arg(id), index, id));
            continue;
        }

        const QVariant kindValue = requirement.value(QStringLiteral("kind"));
        const QString kind = kindValue.toString().trimmed();
        if (kindValue.metaType().id() != QMetaType::QString
                || !kindValue.isValid() || kindValue.isNull() || kind.isEmpty()
                || kind.size() > 64) {
            blockers.append(blocker(
                    QStringLiteral("dependencies.runtime.kind.invalid"),
                    QStringLiteral("运行依赖 %1 缺少有效 kind").arg(id), index, id));
            continue;
        }

        bool required = true;
        if (requirement.contains(QStringLiteral("required"))
                && !requirement.value(QStringLiteral("required")).isNull()) {
            if (requirement.value(QStringLiteral("required")).metaType().id()
                    == QMetaType::Bool) {
                required = requirement.value(QStringLiteral("required")).toBool();
            } else {
                blockers.append(blocker(
                        QStringLiteral("dependencies.runtime.required.invalid"),
                        QStringLiteral("运行依赖 %1 的 required 必须是布尔值").arg(id),
                        index, id));
                continue;
            }
        }

        const QVariant targetValue = requirement.value(QStringLiteral("target"));
        const QString target = targetValue.toString().trimmed();
        if (kind == QLatin1String("ocrLanguage")) {
            if (targetValue.metaType().id() != QMetaType::QString
                    || target.isEmpty() || !validOcrLanguage(target)) {
                blockers.append(blocker(
                        QStringLiteral("dependencies.runtime.target.invalid"),
                        QStringLiteral("OCR 语言依赖 %1 的 target 不是安全语言名").arg(id),
                        index, id));
                continue;
            }
        } else if (kind == QLatin1String("capability")) {
            if (targetValue.metaType().id() != QMetaType::QString
                    || target.isEmpty() || !validCapabilityTarget(target)) {
                blockers.append(blocker(
                        QStringLiteral("dependencies.runtime.target.invalid"),
                        QStringLiteral("能力依赖 %1 的 target 路径无效").arg(id),
                        index, id));
                continue;
            }
        }

        if (kind == QLatin1String("ocrLanguage")
                && requirement.contains(QStringLiteral("sha256"))
                && !requirement.value(QStringLiteral("sha256")).isNull()) {
            const QVariant hashValue =
                    requirement.value(QStringLiteral("sha256"));
            static const QRegularExpression hashPattern(
                    QStringLiteral("^[A-Fa-f0-9]{64}$"));
            if (hashValue.metaType().id() != QMetaType::QString
                    || (!hashValue.toString().isEmpty()
                        && !hashPattern.match(hashValue.toString()).hasMatch())) {
                blockers.append(blocker(
                        QStringLiteral("dependencies.runtime.sha256.invalid"),
                        QStringLiteral("运行依赖 %1 的 sha256 必须是 64 位十六进制")
                            .arg(id),
                        index, id));
                continue;
            }
            if (hashValue.toString().isEmpty())
                requirement.remove(QStringLiteral("sha256"));
            else
                requirement.insert(QStringLiteral("sha256"),
                                   hashValue.toString().toLower());
        }

        requirement.insert(QStringLiteral("id"), id);
        requirement.insert(QStringLiteral("kind"), kind);
        if (!requirement.contains(QStringLiteral("name"))
                || requirement.value(QStringLiteral("name")).toString().trimmed().isEmpty()) {
            requirement.insert(QStringLiteral("name"), id);
        } else {
            requirement.insert(QStringLiteral("name"),
                               requirement.value(QStringLiteral("name"))
                                   .toString().trimmed());
        }
        requirement.insert(QStringLiteral("required"), required);
        if (targetValue.metaType().id() == QMetaType::QString)
            requirement.insert(QStringLiteral("target"), target);

        seenIds.insert(foldedId);
        normalized.append(requirement);
    }

    return {
        {QStringLiteral("ok"), blockers.isEmpty()},
        {QStringLiteral("requirements"), normalized},
        {QStringLiteral("count"), normalized.size()},
        {QStringLiteral("blockers"), blockers}
    };
}

QVariantMap evaluate(const QVariant &rawRequirements,
                     const QVariantMap &runtimeEnvironment,
                     const QStringList &confirmedIds)
{
    const QVariantMap validated = validateDefinitions(rawRequirements);
    QVariantList blockers = validated.value(QStringLiteral("blockers")).toList();
    QVariantList warnings;
    QVariantList checks;
    QVariantList evaluated;

    for (const QVariant &value : blockers) {
        const QVariantMap issue = value.toMap();
        const QString id = issue.value(QStringLiteral("id")).toString();
        const int issueIndex = issue.value(QStringLiteral("index"), -1).toInt();
        checks.append(checkEntry(
                id.isEmpty()
                ? (issueIndex >= 0 ? QStringLiteral("invalid-%1").arg(issueIndex)
                                   : QStringLiteral("invalid"))
                : id,
                QStringLiteral("blocked"),
                issue.value(QStringLiteral("message")).toString()));
    }

    QSet<QString> confirmed;
    for (const QString &id : confirmedIds) {
        const QString normalized = id.trimmed().toLower();
        if (!normalized.isEmpty())
            confirmed.insert(normalized);
    }

    const QVariantList requirements =
            validated.value(QStringLiteral("requirements")).toList();
    for (int index = 0; index < requirements.size(); ++index) {
        const QVariantMap requirement = requirements.at(index).toMap();
        const QString id = requirement.value(QStringLiteral("id")).toString();
        const QString kind = requirement.value(QStringLiteral("kind")).toString();
        const bool required = requirement.value(QStringLiteral("required")).toBool();

        QVariantMap outcome;
        if (kind == QLatin1String("ocrLanguage")) {
            outcome = evaluateOcrLanguage(requirement, runtimeEnvironment);
        } else if (kind == QLatin1String("capability")) {
            outcome = evaluateCapability(requirement, runtimeEnvironment);
            const QString capabilityStatus =
                    outcome.value(QStringLiteral("status")).toString();
            if (!outcome.value(QStringLiteral("passed")).toBool()
                    && (capabilityStatus == QLatin1String("missing")
                        || capabilityStatus == QLatin1String("unverified"))) {
                const bool confirmedNow = confirmed.contains(id.toLower());
                outcome.insert(QStringLiteral("confirmed"), confirmedNow);
                outcome.insert(QStringLiteral("confirmationRequired"),
                               !confirmedNow);
                if (confirmedNow) {
                    outcome.insert(QStringLiteral("status"),
                                   QStringLiteral("passed"));
                    outcome.insert(QStringLiteral("passed"), true);
                    outcome.insert(QStringLiteral("message"),
                                   QStringLiteral("运行能力已由人工确认：%1")
                                       .arg(requirement
                                                .value(QStringLiteral("target"))
                                                .toString()));
                }
            }
        } else {
            outcome = requirement;
            const bool isManual = kind == QLatin1String("manual");
            const bool confirmedNow = confirmed.contains(id.toLower());
            outcome.insert(QStringLiteral("confirmationRequired"), !confirmedNow);
            outcome.insert(QStringLiteral("confirmed"), confirmedNow);
            if (confirmedNow) {
                outcome.insert(QStringLiteral("status"), QStringLiteral("passed"));
                outcome.insert(QStringLiteral("passed"), true);
                outcome.insert(QStringLiteral("message"),
                               isManual
                               ? QStringLiteral("人工确认已完成：%1")
                                     .arg(requirement.value(QStringLiteral("name"))
                                              .toString())
                               : QStringLiteral("未知运行依赖已人工确认：%1")
                                     .arg(kind));
            } else {
                outcome.insert(QStringLiteral("status"), QStringLiteral("manual"));
                outcome.insert(QStringLiteral("passed"), false);
                outcome.insert(QStringLiteral("message"),
                               isManual
                               ? QStringLiteral("运行依赖需人工确认：%1")
                                     .arg(requirement.value(QStringLiteral("name"))
                                              .toString())
                               : QStringLiteral("未知运行依赖类型 %1，需人工确认")
                                     .arg(kind));
            }
        }

        const bool passed = outcome.value(QStringLiteral("passed")).toBool();
        const bool confirmationRequired =
                outcome.value(QStringLiteral("confirmationRequired")).toBool();
        outcome.insert(QStringLiteral("confirmationRequired"),
                       confirmationRequired && !passed);
        const bool blocking = required && !passed;
        outcome.insert(QStringLiteral("blocking"), blocking);
        const QString status = outcome.value(QStringLiteral("status")).toString();
        const QString message = outcome.value(QStringLiteral("message")).toString();
        evaluated.append(outcome);

        if (passed) {
            checks.append(checkEntry(id, QStringLiteral("passed"), message));
            continue;
        }
        if (required) {
            blockers.append(QVariantMap{
                {QStringLiteral("code"),
                 QStringLiteral("dependencies.runtime.") + status},
                {QStringLiteral("message"), message},
                {QStringLiteral("severity"), QStringLiteral("blocker")},
                {QStringLiteral("id"), id},
                {QStringLiteral("index"), index}
            });
            checks.append(checkEntry(id, QStringLiteral("blocked"), message));
        } else {
            warnings.append(QVariantMap{
                {QStringLiteral("code"),
                 QStringLiteral("dependencies.runtime.optional.") + status},
                {QStringLiteral("message"), message},
                {QStringLiteral("severity"), QStringLiteral("warning")},
                {QStringLiteral("id"), id},
                {QStringLiteral("index"), index}
            });
            checks.append(checkEntry(id, QStringLiteral("warning"), message));
        }
    }

    int passedCount = 0;
    for (const QVariant &value : std::as_const(evaluated)) {
        if (value.toMap().value(QStringLiteral("passed")).toBool())
            ++passedCount;
    }
    return {
        {QStringLiteral("ok"), blockers.isEmpty()},
        {QStringLiteral("requirements"), evaluated},
        {QStringLiteral("count"), evaluated.size()},
        {QStringLiteral("passedCount"), passedCount},
        {QStringLiteral("blockers"), blockers},
        {QStringLiteral("warnings"), warnings},
        {QStringLiteral("checks"), checks}
    };
}

} // namespace RuntimeRequirements
