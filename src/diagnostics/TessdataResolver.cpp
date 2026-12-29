#include "TessdataResolver.h"
#include "OcrLanguagePackStore.h"

#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QFileInfoList>

#include <utility>

#ifdef MACHINEVISION_WITH_TESSERACT
#include <tesseract/baseapi.h>
#endif

namespace {

QString managedFailure(const QString &message)
{
    return QStringLiteral("托管 OCR 语言包状态错误：%1").arg(message);
}

QVariantMap failureResult(const QString &activeRevision, const QString &message)
{
    return {
        {QStringLiteral("ok"), false},
        {QStringLiteral("managed"), true},
        {QStringLiteral("activeRevision"), activeRevision},
        {QStringLiteral("dataPath"), QString()},
        {QStringLiteral("languages"), QStringList{}},
        {QStringLiteral("error"), managedFailure(message)}
    };
}

QVariantMap resolveManagedTessdata(const QString &storage)
{
    const OcrLanguagePackStore store(storage);
    const OcrLanguagePackStore::ActiveLoad active = store.loadActive();
    if (!active.ok) {
        return failureResult(active.activeRevision,
                             active.error.isEmpty()
                                 ? QStringLiteral("active.json 无效")
                                 : active.error);
    }

    QStringList languages;
    for (const QVariant &value : active.languages) {
        const QString language = value.toMap()
                .value(QStringLiteral("language")).toString().trimmed();
        if (!language.isEmpty() && !languages.contains(language))
            languages.append(language);
    }

    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("managed"), true},
        {QStringLiteral("activeRevision"), active.activeRevision},
        {QStringLiteral("dataPath"), active.dataPath},
        {QStringLiteral("languages"), languages},
        {QStringLiteral("error"), QString()}
    };
}

QVariantMap resolveExternalTessdata()
{
    QString dataPath = qEnvironmentVariable("MACHINEVISION_TESSDATA_PREFIX").trimmed();
    if (dataPath.isEmpty())
        dataPath = qEnvironmentVariable("TESSDATA_PREFIX").trimmed();
    if (!dataPath.isEmpty())
        dataPath = QDir::cleanPath(dataPath);

    if (dataPath.isEmpty()) {
#ifdef MACHINEVISION_WITH_TESSERACT
        // 未显式指定目录时先让 Tesseract 使用其编译期默认目录解析 eng；
        // 若默认 eng 不可用，再探测常见安装位置。
        tesseract::TessBaseAPI api;
        if (api.Init(nullptr, "eng") == 0) {
            const char *resolved = api.GetDatapath();
            if (resolved && *resolved)
                dataPath = QDir::cleanPath(QString::fromLocal8Bit(resolved));
        } else {
            dataPath = TessdataResolver::locateTessdataCandidate();
        }
#else
        dataPath = TessdataResolver::locateTessdataCandidate();
#endif
    }

    const QStringList languages = TessdataResolver::trainedDataLanguages(dataPath);
    QString error;
    if (dataPath.isEmpty()) {
        error = QStringLiteral(
                "未找到 tessdata 目录，请设置 MACHINEVISION_TESSDATA_PREFIX 或 TESSDATA_PREFIX");
    } else if (!QDir(dataPath).exists()) {
        error = QStringLiteral("tessdata 目录不存在：%1").arg(dataPath);
    } else if (languages.isEmpty()) {
        error = QStringLiteral("tessdata 目录中未发现 .traineddata 语言包");
    }

    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("managed"), false},
        {QStringLiteral("activeRevision"), QString()},
        {QStringLiteral("dataPath"), dataPath},
        {QStringLiteral("languages"), languages},
        {QStringLiteral("error"), error}
    };
}

} // namespace

QString TessdataResolver::storageDirectory()
{
    QString storage = qEnvironmentVariable("MACHINEVISION_OCR_PACK_DIR").trimmed();
    if (!storage.isEmpty())
        return QDir::cleanPath(storage);

    QString base = qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
    if (base.isEmpty()) {
        const QString appDir = QCoreApplication::applicationDirPath();
        if (!appDir.isEmpty())
            base = QDir::cleanPath(appDir + QStringLiteral("/../../.."));
    }
    if (base.isEmpty())
        return {};
    return QDir::cleanPath(QDir(base).filePath(QStringLiteral("OcrLanguagePacks")));
}

QStringList TessdataResolver::trainedDataLanguages(const QString &dataPath)
{
    QStringList languages;
    if (dataPath.isEmpty())
        return languages;
    const QFileInfoList files = QDir(dataPath).entryInfoList(
            {QStringLiteral("*.traineddata")}, QDir::Files, QDir::Name);
    for (const QFileInfo &file : files) {
        const QString language = file.completeBaseName().trimmed();
        if (!language.isEmpty() && !languages.contains(language))
            languages.append(language);
    }
    languages.sort(Qt::CaseInsensitive);
    return languages;
}

QString TessdataResolver::locateTessdataCandidate()
{
    QStringList candidates;
    const QString appDir = QCoreApplication::applicationDirPath();
    if (!appDir.isEmpty()) {
        candidates << QDir(appDir).absoluteFilePath(QStringLiteral("tessdata"))
                   << QDir::cleanPath(appDir + QStringLiteral("/../Resources/tessdata"))
                   << QDir::cleanPath(appDir + QStringLiteral("/../../Resources/tessdata"));
    }
    candidates << QDir::current().absoluteFilePath(QStringLiteral("tessdata"))
               << QStringLiteral("/opt/homebrew/share/tessdata")
               << QStringLiteral("/usr/local/share/tessdata")
               << QStringLiteral("/usr/share/tessdata")
               << QStringLiteral("/usr/share/tesseract-ocr/5/tessdata")
               << QStringLiteral("/usr/share/tesseract-ocr/4.00/tessdata")
               << QStringLiteral("/usr/share/tesseract-ocr/tessdata");

    QString firstExisting;
    for (const QString &candidate : candidates) {
        const QDir dir(candidate);
        if (!dir.exists())
            continue;
        if (firstExisting.isEmpty())
            firstExisting = QDir::cleanPath(dir.absolutePath());
        if (!trainedDataLanguages(candidate).isEmpty())
            return QDir::cleanPath(dir.absolutePath());
    }
    return firstExisting;
}

QVariantMap TessdataResolver::resolveEffectiveTessdata()
{
    const QString storage = storageDirectory();
    if (!storage.isEmpty()) {
        const QString activePath = QDir(storage).filePath(QStringLiteral("active.json"));
        const QFileInfo activeInfo(activePath);
        if (activeInfo.exists() || activeInfo.isSymLink())
            return resolveManagedTessdata(storage);
    }
    return resolveExternalTessdata();
}
