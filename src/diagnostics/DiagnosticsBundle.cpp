#include "DiagnosticsBundle.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcessEnvironment>
#include <QSysInfo>

#include <algorithm>
#include <optional>

namespace {
constexpr qint64 kMaxSingleFileBytes = 10 * 1024 * 1024;
constexpr qint64 kMaxLogBytes = 20 * 1024 * 1024;

// 把 QVariant 转成可安全落盘的 JSON 值：只保留标量/字符串/列表/映射，
// 图像等不可序列化值（检测项里可能带结果图）直接丢弃该键，避免快照膨胀或报错。
std::optional<QJsonValue> toJsonValue(const QVariant &value, int depth = 0)
{
    if (depth > 6 || !value.isValid())
        return std::nullopt;
    switch (value.typeId()) {
    case QMetaType::Bool:
        return QJsonValue(value.toBool());
    case QMetaType::Int:
    case QMetaType::LongLong:
        return QJsonValue(value.toLongLong());
    case QMetaType::UInt:
    case QMetaType::ULongLong:
        // QJsonValue 无无符号整型构造；快照里的计数远小于 2^53，double 足够
        return QJsonValue(static_cast<double>(value.toULongLong()));
    case QMetaType::Double:
        return QJsonValue(value.toDouble());
    case QMetaType::QString:
        return QJsonValue(value.toString());
    case QMetaType::QStringList:
        return QJsonArray::fromStringList(value.toStringList());
    case QMetaType::QDateTime:
        return QJsonValue(value.toDateTime().toString(Qt::ISODate));
    case QMetaType::QVariantList: {
        QJsonArray array;
        for (const QVariant &item : value.toList()) {
            if (const auto converted = toJsonValue(item, depth + 1))
                array.append(*converted);
        }
        return array;
    }
    case QMetaType::QVariantMap: {
        QJsonObject object;
        const QVariantMap map = value.toMap();
        for (auto it = map.constBegin(); it != map.constEnd(); ++it) {
            if (const auto converted = toJsonValue(it.value(), depth + 1))
                object.insert(it.key(), *converted);
        }
        return object;
    }
    default:
        return std::nullopt;
    }
}

void insertProperty(QJsonObject &target, const QObject *source, const char *name)
{
    if (!source)
        return;
    if (const auto converted = toJsonValue(source->property(name)))
        target.insert(QString::fromLatin1(name), *converted);
}
}

DiagnosticsBundle::DiagnosticsBundle(QObject *parent)
    : QObject(parent)
{
}

void DiagnosticsBundle::setInspectionStore(QObject *store)
{
    if (m_inspectionStore == store)
        return;
    m_inspectionStore = store;
    emit snapshotSourcesChanged();
}

void DiagnosticsBundle::setStateMachineRunner(QObject *runner)
{
    if (m_stateMachineRunner == runner)
        return;
    m_stateMachineRunner = runner;
    emit snapshotSourcesChanged();
}

void DiagnosticsBundle::setStationReadiness(QObject *readiness)
{
    if (m_stationReadiness == readiness)
        return;
    m_stationReadiness = readiness;
    emit snapshotSourcesChanged();
}

void DiagnosticsBundle::setStationHandshake(QObject *handshake)
{
    if (m_stationHandshake == handshake)
        return;
    m_stationHandshake = handshake;
    emit snapshotSourcesChanged();
}

void DiagnosticsBundle::setAcquisitionDiagnostics(QObject *diagnostics)
{
    if (m_acquisitionDiagnostics == diagnostics)
        return;
    m_acquisitionDiagnostics = diagnostics;
    emit snapshotSourcesChanged();
}

void DiagnosticsBundle::setAcceptanceChecklist(QObject *checklist)
{
    if (m_acceptanceChecklist == checklist)
        return;
    m_acceptanceChecklist = checklist;
    emit snapshotSourcesChanged();
}

void DiagnosticsBundle::setSnapshotExtras(const QVariantMap &extras)
{
    if (m_snapshotExtras == extras)
        return;
    m_snapshotExtras = extras;
    emit snapshotSourcesChanged();
}

QString DiagnosticsBundle::baseDirectory() const
{
    const QString overridePath = qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
    if (!overridePath.isEmpty())
        return QDir(overridePath).absolutePath();
    return QDir::cleanPath(QCoreApplication::applicationDirPath()
                           + QStringLiteral("/../../.."));
}

void DiagnosticsBundle::setLastError(const QString &error)
{
    if (m_lastError == error)
        return;
    m_lastError = error;
    emit lastErrorChanged();
}

bool DiagnosticsBundle::copyFile(const QString &source, const QString &target,
                                 QString *error)
{
    const QFileInfo info(source);
    if (!info.exists() || !info.isFile())
        return true;
    if (info.size() > kMaxSingleFileBytes) {
        if (error)
            *error = QStringLiteral("文件过大，已跳过：%1").arg(source);
        return false;
    }
    QDir().mkpath(QFileInfo(target).absolutePath());
    if (QFile::exists(target))
        QFile::remove(target);
    if (!QFile::copy(source, target)) {
        if (error)
            *error = QStringLiteral("复制失败：%1").arg(source);
        return false;
    }
    return true;
}

bool DiagnosticsBundle::copyDatabaseConfig(const QString &targetDir, QString *error)
{
    const QString path = baseDirectory() + QStringLiteral("/Database/database.json");
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        if (error)
            *error = QStringLiteral("读取数据库配置失败：%1").arg(file.errorString());
        return false;
    }
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
    file.close();
    if (!document.isObject()) {
        if (error)
            *error = QStringLiteral("数据库配置不是有效 JSON");
        return false;
    }
    QJsonObject object = document.object();
    object.insert(QStringLiteral("password"), QStringLiteral("***"));
    QDir().mkpath(targetDir);
    QFile output(targetDir + QStringLiteral("/database.redacted.json"));
    if (!output.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        if (error)
            *error = output.errorString();
        return false;
    }
    output.write(QJsonDocument(object).toJson(QJsonDocument::Indented));
    return true;
}

int DiagnosticsBundle::copyRecentImages(const QString &targetDir, int limit)
{
    QDir tempDir(QDir::tempPath());
    QFileInfoList entries;
    const QStringList filters{
        QStringLiteral("camera_*.png"), QStringLiteral("camera_*.jpg"),
        QStringLiteral("result_*.png"), QStringLiteral("result_*.jpg"),
        QStringLiteral("result_overlay_*.jpg")
    };
    for (const QString &pattern : filters)
        entries.append(tempDir.entryInfoList({pattern}, QDir::Files, QDir::Time));
    std::sort(entries.begin(), entries.end(), [](const QFileInfo &a, const QFileInfo &b) {
        return a.lastModified() > b.lastModified();
    });
    int copied = 0;
    QDir().mkpath(targetDir);
    for (const QFileInfo &info : entries) {
        if (copied >= limit)
            break;
        QString error;
        if (copyFile(info.absoluteFilePath(), targetDir + QLatin1Char('/') + info.fileName(),
                     &error))
            ++copied;
    }
    return copied;
}

QString DiagnosticsBundle::createBundle()
{
    setLastError(QString());
    const QDateTime now = QDateTime::currentDateTime();
    const QString root = baseDirectory() + QStringLiteral("/Diagnostics");
    QString folder = root + QStringLiteral("/fault-")
            + now.toString(QStringLiteral("yyyyMMdd-HHmmss-zzz"));
    int suffix = 1;
    while (QDir(folder).exists())
        folder = root + QStringLiteral("/fault-")
                + now.toString(QStringLiteral("yyyyMMdd-HHmmss-zzz"))
                + QStringLiteral("-") + QString::number(++suffix);
    if (!QDir().mkpath(folder)) {
        setLastError(QStringLiteral("无法创建故障包目录：") + folder);
        return {};
    }

    QStringList skipped;
    QString error;
    auto copyIfExists = [&](const QString &source, const QString &target) {
        if (!QFileInfo::exists(source))
            return;
        if (!copyFile(source, folder + QLatin1Char('/') + target, &error))
            skipped.append(source + QStringLiteral(": ") + error);
    };

    copyIfExists(baseDirectory() + QStringLiteral("/Motion/motion.json"),
                 QStringLiteral("Motion/motion.json"));
    copyIfExists(baseDirectory() + QStringLiteral("/Calibration/calibrations.json"),
                 QStringLiteral("Calibration/calibrations.json"));
    copyIfExists(baseDirectory() + QStringLiteral("/Scripts/GlobalVars.json"),
                 QStringLiteral("Scripts/GlobalVars.json"));
    copyIfExists(baseDirectory() + QStringLiteral("/runtime-manifest.json"),
                 QStringLiteral("runtime-manifest.json"));

    for (const QString &subdir : {QStringLiteral("StateMachines"), QStringLiteral("Connections"),
                                  QStringLiteral("Scripts"), QStringLiteral("Auth")}) {
        const QDir dir(baseDirectory() + QLatin1Char('/') + subdir);
        if (!dir.exists())
            continue;
        const QFileInfoList files = dir.entryInfoList(QDir::Files, QDir::Name);
        for (const QFileInfo &info : files) {
            if (subdir == QStringLiteral("Auth")
                    && info.fileName() != QStringLiteral("audit.jsonl"))
                continue;
            copyIfExists(info.absoluteFilePath(), subdir + QLatin1Char('/') + info.fileName());
        }
    }

    if (QFileInfo::exists(baseDirectory() + QStringLiteral("/Database/database.json"))) {
        if (!copyDatabaseConfig(folder + QStringLiteral("/Database"), &error))
            skipped.append(error);
    }

    // 日志目录限制总量，避免故障包无限膨胀
    const QDir logs(baseDirectory() + QStringLiteral("/Logs"));
    qint64 logBytes = 0;
    if (logs.exists()) {
        const QFileInfoList files = logs.entryInfoList(QDir::Files, QDir::Time);
        for (const QFileInfo &info : files) {
            if (logBytes + info.size() > kMaxLogBytes)
                break;
            copyIfExists(info.absoluteFilePath(), QStringLiteral("Logs/") + info.fileName());
            logBytes += info.size();
        }
    }

    const int imageCount = copyRecentImages(folder + QStringLiteral("/Images"), 20);

    // 运行时快照：当前检测结果与状态机状态。离线配置文件回答不了「出事那一刻
    // 机器在哪个状态、刚判了什么」，这部分补上后故障包才可复现。
    const QJsonObject snapshot = buildRuntimeSnapshot();
    QFile snapshotFile(folder + QStringLiteral("/snapshot.json"));
    if (snapshotFile.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        snapshotFile.write(QJsonDocument(snapshot).toJson(QJsonDocument::Indented));
    } else {
        skipped.append(QStringLiteral("snapshot.json: ") + snapshotFile.errorString());
    }

    QJsonObject manifest{
        {QStringLiteral("createdAt"), now.toString(Qt::ISODate)},
        {QStringLiteral("appVersion"), QCoreApplication::applicationVersion()},
        {QStringLiteral("qtVersion"), QString::fromLatin1(qVersion())},
        {QStringLiteral("os"), QSysInfo::prettyProductName()},
        {QStringLiteral("baseDirectory"), baseDirectory()},
        {QStringLiteral("images"), imageCount},
        {QStringLiteral("snapshotFile"), QStringLiteral("snapshot.json")},
        {QStringLiteral("skipped"), QJsonArray::fromStringList(skipped)}
    };
    QFile manifestFile(folder + QStringLiteral("/manifest.json"));
    if (manifestFile.open(QIODevice::WriteOnly | QIODevice::Truncate))
        manifestFile.write(QJsonDocument(manifest).toJson(QJsonDocument::Indented));

    m_lastBundlePath = folder;
    emit lastBundlePathChanged();
    return folder;
}

QJsonObject DiagnosticsBundle::buildRuntimeSnapshot() const
{
    QJsonObject root;
    root.insert(QStringLiteral("capturedAt"),
                QDateTime::currentDateTime().toString(Qt::ISODate));

    QJsonObject inspection{{QStringLiteral("available"), m_inspectionStore != nullptr}};
    if (m_inspectionStore) {
        insertProperty(inspection, m_inspectionStore, "okCount");
        insertProperty(inspection, m_inspectionStore, "ngCount");
        insertProperty(inspection, m_inspectionStore, "currentPointId");
        insertProperty(inspection, m_inspectionStore, "currentPointIndex");
        // 只保留最近 50 条检测项：完整历史在数据库里，快照重在复现「最近一次」。
        const QVariantList all = m_inspectionStore->property("items").toList();
        const int begin = qMax(0, all.size() - 50);
        QJsonArray recent;
        for (int i = begin; i < all.size(); ++i) {
            if (const auto converted = toJsonValue(all.at(i)))
                recent.append(*converted);
        }
        inspection.insert(QStringLiteral("itemsTotal"), all.size());
        inspection.insert(QStringLiteral("itemsRecent"), recent);
    }
    root.insert(QStringLiteral("inspection"), inspection);

    QJsonObject machine{{QStringLiteral("available"), m_stateMachineRunner != nullptr}};
    if (m_stateMachineRunner) {
        for (const char *name : {"machineName", "loaded", "running", "faulted",
                                 "faultCode", "lastError", "currentState",
                                 "currentStateTitle", "activeStates", "cycleCount",
                                 "verdict", "actionBusy", "currentPointIndex",
                                 "pointCount", "stateVisitCounts"}) {
            insertProperty(machine, m_stateMachineRunner, name);
        }
        const QVariantList scan = m_stateMachineRunner->property("scanResults").toList();
        QJsonArray scanJson;
        const int begin = qMax(0, scan.size() - 200);
        for (int i = begin; i < scan.size(); ++i) {
            if (const auto converted = toJsonValue(scan.at(i)))
                scanJson.append(*converted);
        }
        machine.insert(QStringLiteral("scanResultsRecent"), scanJson);
    }
    root.insert(QStringLiteral("stateMachine"), machine);

    if (m_stationReadiness) {
        if (const auto readiness = toJsonValue(
                m_stationReadiness->property("evaluation"))) {
            root.insert(QStringLiteral("stationReadiness"), *readiness);
        }
    }
    if (m_stationHandshake) {
        QJsonObject handshake;
        for (const char *name : {"state", "stateText", "outputs", "activeResult",
                                 "resultHistory", "pendingWorkpieceId",
                                 "pendingJobId", "duplicateCount", "transientCount",
                                 "plcConnected", "faultCode", "faultMessage",
                                 "lastError", "lastIoError"}) {
            insertProperty(handshake, m_stationHandshake, name);
        }
        root.insert(QStringLiteral("stationHandshake"), handshake);
    }
    if (m_acquisitionDiagnostics) {
        if (const auto acquisition = toJsonValue(
                m_acquisitionDiagnostics->property("snapshot"))) {
            root.insert(QStringLiteral("acquisition"), *acquisition);
        }
    }
    if (m_acceptanceChecklist) {
        if (const auto acceptance = toJsonValue(
                m_acceptanceChecklist->property("evaluation"))) {
            root.insert(QStringLiteral("acceptance"), *acceptance);
        }
    }

    if (!m_snapshotExtras.isEmpty()) {
        if (const auto extras = toJsonValue(m_snapshotExtras))
            root.insert(QStringLiteral("extras"), *extras);
    }
    return root;
}
