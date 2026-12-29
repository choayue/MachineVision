#include "AcceptanceChecklist.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QProcessEnvironment>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QStandardPaths>
#include <QSysInfo>

#include <cmath>
#include <utility>

namespace {
constexpr int kStateSchemaVersion = 1;
const QString kStateFormat =
    QStringLiteral("MachineVisionAcceptanceChecklist");
constexpr qsizetype kCheckIdLimit = 128;
constexpr qsizetype kCheckLabelLimit = 160;
constexpr qsizetype kCheckCategoryLimit = 80;
constexpr qsizetype kCheckDescriptionLimit = 2000;
constexpr qsizetype kCustomCheckLimit = 1000;

QString normalizedStatusValue(const QString &rawStatus)
{
    const QString lower = rawStatus.trimmed().toLower();
    if (lower == QStringLiteral("pass") || lower == QStringLiteral("passed")
            || lower == QStringLiteral("ok")) {
        return QStringLiteral("pass");
    }
    if (lower == QStringLiteral("fail") || lower == QStringLiteral("failed")
            || lower == QStringLiteral("error")) {
        return QStringLiteral("fail");
    }
    if (lower == QStringLiteral("blocked"))
        return QStringLiteral("blocked");
    if (lower == QStringLiteral("warn") || lower == QStringLiteral("warning"))
        return QStringLiteral("warn");
    if (lower == QStringLiteral("notrun") || lower == QStringLiteral("not_run")
            || lower == QStringLiteral("pending")
            || lower == QStringLiteral("skipped")) {
        return QStringLiteral("notRun");
    }
    return {};
}

QString normalizedStatus(const QVariantMap &result)
{
    const QString status = normalizedStatusValue(
        result.value(QStringLiteral("status")).toString());
    if (!status.isEmpty())
        return status;
    if (result.contains(QStringLiteral("ok"))) {
        return result.value(QStringLiteral("ok")).toBool()
                ? QStringLiteral("pass") : QStringLiteral("fail");
    }
    return QStringLiteral("notRun");
}

QString automatedDetail(const QString &status)
{
    if (status == QStringLiteral("pass"))
        return QStringLiteral("自动验收通过");
    if (status == QStringLiteral("fail"))
        return QStringLiteral("自动验收失败");
    if (status == QStringLiteral("blocked"))
        return QStringLiteral("自动验收阻塞");
    if (status == QStringLiteral("warn"))
        return QStringLiteral("自动验收警告");
    return QStringLiteral("自动验收未执行");
}

QJsonValue jsonValue(const QVariant &value);

QJsonObject toJsonObject(const QVariantMap &map)
{
    QJsonObject object;
    for (auto it = map.cbegin(); it != map.cend(); ++it)
        object.insert(it.key(), jsonValue(it.value()));
    return object;
}

QJsonValue jsonValue(const QVariant &value)
{
    if (value.metaType().id() == QMetaType::QVariantMap)
        return toJsonObject(value.toMap());
    if (value.metaType().id() == QMetaType::QVariantList) {
        QJsonArray array;
        for (const QVariant &entry : value.toList())
            array.append(jsonValue(entry));
        return array;
    }
    if (value.metaType().id() == QMetaType::QStringList)
        return QJsonArray::fromStringList(value.toStringList());
    if (value.metaType().id() == QMetaType::Bool)
        return QJsonValue(value.toBool());
    if (value.metaType().id() == QMetaType::Int
            || value.metaType().id() == QMetaType::LongLong
            || value.metaType().id() == QMetaType::UInt
            || value.metaType().id() == QMetaType::ULongLong)
        return QJsonValue(value.toLongLong());
    if (value.metaType().id() == QMetaType::Double)
        return QJsonValue(value.toDouble());
    return QJsonValue(value.toString());
}

QString markdownCell(QString text)
{
    text.replace(QLatin1Char('|'), QStringLiteral("\\|"));
    text.replace(QLatin1Char('\n'), QLatin1Char(' '));
    return text;
}

bool validCheckId(const QString &id)
{
    static const QRegularExpression pattern(
        QStringLiteral("^[A-Za-z0-9._-]+$"));
    return !id.isEmpty() && id.size() <= kCheckIdLimit
            && pattern.match(id).hasMatch();
}

QString normalizedIdKey(const QString &id)
{
    return id.trimmed().toLower();
}

}

AcceptanceChecklist::AcceptanceChecklist(QObject *parent)
    : QObject(parent)
{
    registerCheck(QStringLiteral("environment.application"),
                  QStringLiteral("应用版本可识别"), QStringLiteral("environment"),
                  true);
    registerCheck(QStringLiteral("environment.qt"),
                  QStringLiteral("Qt 运行时完整"), QStringLiteral("environment"),
                  true);
    registerCheck(QStringLiteral("environment.platform"),
                  QStringLiteral("目标操作系统已记录"), QStringLiteral("environment"),
                  true);
    registerCheck(QStringLiteral("environment.runtimeManifest"),
                  QStringLiteral("部署清单存在且可解析"), QStringLiteral("deployment"),
                  true);
    registerCheck(QStringLiteral("environment.storage"),
                  QStringLiteral("运行数据目录可写"), QStringLiteral("environment"),
                  true);
    registerCheck(QStringLiteral("deployment.plugins"),
                  QStringLiteral("已部署插件清单完整"), QStringLiteral("deployment"),
                  true);
    registerCheck(QStringLiteral("deployment.configMigration"),
                  QStringLiteral("配置迁移校验"), QStringLiteral("deployment"),
                  true);
    registerCheck(QStringLiteral("acceptance.cameraCapture"),
                  QStringLiteral("相机采集与帧关联"), QStringLiteral("device"),
                  true);
    registerCheck(QStringLiteral("acceptance.pauseResume"),
                  QStringLiteral("暂停与继续"), QStringLiteral("runtime"),
                  true);
    registerCheck(QStringLiteral("acceptance.emergencyStop"),
                  QStringLiteral("急停、复位与故障确认"), QStringLiteral("safety"),
                  true);
    registerCheck(QStringLiteral("acceptance.offlineRecovery"),
                  QStringLiteral("断网补传与重启恢复"), QStringLiteral("data"),
                  true);
    registerCheck(QStringLiteral("acceptance.recipeRollback"),
                  QStringLiteral("配方换型失败回滚"), QStringLiteral("configuration"),
                  true);
    registerCheck(QStringLiteral("acceptance.backupRestore"),
                  QStringLiteral("指定版本备份与恢复"), QStringLiteral("deployment"),
                  true);
    registerCheck(QStringLiteral("acceptance.upgradeMigration"),
                  QStringLiteral("安装升级与配置迁移"), QStringLiteral("deployment"),
                  true);
    loadState();
}

void AcceptanceChecklist::registerCheck(const QString &id,
                                        const QString &label,
                                        const QString &category,
                                        bool required,
                                        const QString &status,
                                        const QString &detail)
{
    Check check;
    check.id = id;
    check.label = label;
    check.category = category;
    check.required = required;
    check.status = status;
    check.detail = detail;
    check.updatedAt = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    check.definitionUpdatedAt = check.updatedAt;
    m_checks.insert(id, check);
    m_builtInIds.insert(id);
    if (!m_checkOrder.contains(id))
        m_checkOrder.append(id);
}

QVariantMap AcceptanceChecklist::checkMap(const Check &check) const
{
    return {
        {QStringLiteral("id"), check.id},
        {QStringLiteral("label"), check.label},
        {QStringLiteral("category"), check.category},
        {QStringLiteral("description"), check.description},
        {QStringLiteral("kind"),
         m_builtInIds.contains(check.id) ? QStringLiteral("builtIn")
                                         : QStringLiteral("custom")},
        {QStringLiteral("status"), check.status},
        {QStringLiteral("required"), check.required},
        {QStringLiteral("detail"), check.detail},
        {QStringLiteral("tester"), check.tester},
        {QStringLiteral("evidence"), check.evidence},
        {QStringLiteral("metadata"), check.metadata},
        {QStringLiteral("durationMs"), check.durationMs},
        {QStringLiteral("updatedAt"), check.updatedAt}
    };
}

QVariantList AcceptanceChecklist::checks() const
{
    QVariantList result;
    for (const QString &id : m_checkOrder) {
        if (m_checks.contains(id))
            result.append(checkMap(m_checks.value(id)));
    }
    return result;
}

QVariantMap AcceptanceChecklist::check(const QString &id) const
{
    return m_checks.contains(id) ? checkMap(m_checks.value(id)) : QVariantMap();
}

QVariantMap AcceptanceChecklist::evaluation() const
{
    QVariantList items = checks();
    QVariantMap counts{
        {QStringLiteral("total"), items.size()},
        {QStringLiteral("pass"), 0},
        {QStringLiteral("fail"), 0},
        {QStringLiteral("blocked"), 0},
        {QStringLiteral("warn"), 0},
        {QStringLiteral("notRun"), 0}
    };
    QStringList reasons;
    int requiredPending = 0;
    int requiredFailed = 0;
    for (const QVariant &entry : items) {
        const QVariantMap item = entry.toMap();
        const QString status = item.value(QStringLiteral("status")).toString();
        counts[status] = counts.value(status, 0).toInt() + 1;
        if (!item.value(QStringLiteral("required")).toBool())
            continue;
        if (status == QStringLiteral("pass"))
            continue;
        reasons.append(QStringLiteral("%1：%2")
                           .arg(item.value(QStringLiteral("label")).toString(),
                                status == QStringLiteral("notRun")
                                    ? QStringLiteral("尚未验收")
                                    : item.value(QStringLiteral("detail")).toString()));
        if (status == QStringLiteral("fail")
                || status == QStringLiteral("blocked"))
            ++requiredFailed;
        else
            ++requiredPending;
    }
    counts.insert(QStringLiteral("pending"),
                  counts.value(QStringLiteral("notRun")).toInt()
                      + counts.value(QStringLiteral("blocked")).toInt());
    counts.insert(QStringLiteral("passed"), counts.value(QStringLiteral("pass")));
    counts.insert(QStringLiteral("failed"), counts.value(QStringLiteral("fail")));
    const bool failed = requiredFailed > 0;
    const bool ready = reasons.isEmpty();
    return {
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("generatedAt"),
         QDateTime::currentDateTimeUtc().toString(Qt::ISODate)},
        {QStringLiteral("status"),
         ready ? QStringLiteral("passed")
               : (failed ? QStringLiteral("blocked")
                         : QStringLiteral("incomplete"))},
        {QStringLiteral("releaseReady"), ready},
        {QStringLiteral("requiredPending"), requiredPending},
        {QStringLiteral("requiredFailed"), requiredFailed},
        {QStringLiteral("counts"), counts},
        {QStringLiteral("blockingReasons"), reasons},
        {QStringLiteral("checks"), items},
        {QStringLiteral("revision"), m_revision}
    };
}

bool AcceptanceChecklist::releaseReady() const
{
    return evaluation().value(QStringLiteral("releaseReady")).toBool();
}

QString AcceptanceChecklist::storagePath() const
{
    return QDir(baseDirectory()).absoluteFilePath(
        QStringLiteral("Acceptance/checklist-state.json"));
}

QVariantMap AcceptanceChecklist::recordResult(const QString &id,
                                              const QVariantMap &result)
{
    const QString normalizedId = id.trimmed();
    QString error;
    QString code;
    if (!validCheckId(normalizedId)) {
        error = QStringLiteral("验收项 ID 只能包含字母、数字、点、下划线和连字符，且不超过 128 个字符");
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("INVALID_CHECK_ID")},
                {QStringLiteral("error"), error}};
    }

    QHash<QString, Check> candidateChecks = m_checks;
    QStringList candidateOrder = m_checkOrder;
    if (!candidateChecks.contains(normalizedId)) {
        if (!result.contains(QStringLiteral("label"))
                || result.value(QStringLiteral("label")).toString().trimmed().isEmpty()) {
            const QString unknownError =
                QStringLiteral("验收项不存在：%1；新增自定义项请先填写名称")
                    .arg(normalizedId);
            setLastError(unknownError);
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("code"), QStringLiteral("CHECK_NOT_FOUND")},
                    {QStringLiteral("error"), unknownError}};
        }
        const QString idKey = normalizedIdKey(normalizedId);
        for (auto it = candidateChecks.cbegin();
             it != candidateChecks.cend(); ++it) {
            if (normalizedIdKey(it.key()) != idKey)
                continue;
            const QString conflictError =
                QStringLiteral("验收项 ID 仅为大小写不同：%1").arg(normalizedId);
            setLastError(conflictError);
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("code"),
                     QStringLiteral("CHECK_ID_CONFLICT")},
                    {QStringLiteral("error"), conflictError}};
        }
        QVariantMap definition = result;
        definition.insert(QStringLiteral("id"), normalizedId);
        if (!definition.contains(QStringLiteral("category")))
            definition.insert(QStringLiteral("category"), QStringLiteral("custom"));
        Check custom;
        if (!validateCustomDefinition(definition, &custom, &error, &code)) {
            setLastError(error);
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("code"), code},
                    {QStringLiteral("error"), error}};
        }
        int customCount = 0;
        for (const QString &existingId :
             std::as_const(candidateOrder)) {
            if (!m_builtInIds.contains(existingId))
                ++customCount;
        }
        if (customCount >= kCustomCheckLimit) {
            error = QStringLiteral("自定义验收项数量已达上限：%1")
                .arg(kCustomCheckLimit);
            setLastError(error);
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("code"),
                     QStringLiteral("CUSTOM_CHECK_LIMIT")},
                    {QStringLiteral("error"), error}};
        }
        candidateChecks.insert(custom.id, custom);
        candidateOrder.append(custom.id);
    }
    const QString status = normalizedStatus(result);
    applyResult(candidateChecks, normalizedId, status,
                result.value(QStringLiteral("detail")).toString(),
                result.value(QStringLiteral("evidence")).toMap(),
                result.value(QStringLiteral("durationMs"), 0).toLongLong(),
                result.value(QStringLiteral("tester")).toString());
    if (!persistState(candidateChecks, candidateOrder, &error)) {
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("PERSISTENCE_FAILED")},
                {QStringLiteral("error"), error}};
    }
    m_checks = std::move(candidateChecks);
    m_checkOrder = std::move(candidateOrder);
    setLastError(QString());
    notifyChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("check"), checkMap(m_checks.value(normalizedId))}};
}

QString AcceptanceChecklist::resolveAutomatedScenario(
    const QString &scenario) const
{
    const QString normalized = scenario.trimmed();
    if (normalized.isEmpty())
        return {};
    QString candidate = normalized;
    if (!candidate.startsWith(QStringLiteral("acceptance.")))
        candidate.prepend(QStringLiteral("acceptance."));
    return m_checks.contains(candidate) ? candidate : QString();
}

QVariantMap AcceptanceChecklist::recordAutomatedEvidence(
    const QString &scenario, bool passed, const QVariantMap &evidence,
    const QString &detail, qint64 durationMs)
{
    return recordAutomatedStatus(
        scenario, passed ? QStringLiteral("pass") : QStringLiteral("fail"),
        evidence, detail, durationMs);
}

QVariantMap AcceptanceChecklist::recordAutomatedStatus(
    const QString &scenario, const QString &status,
    const QVariantMap &evidence, const QString &detail, qint64 durationMs)
{
    const QString scenarioId = resolveAutomatedScenario(scenario);
    if (scenarioId.isEmpty()) {
        const QString error =
            QStringLiteral("未知的自动验收场景：%1").arg(scenario.trimmed());
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"),
                 QStringLiteral("UNKNOWN_ACCEPTANCE_SCENARIO")},
                {QStringLiteral("error"), error}};
    }
    const QString normalized = normalizedStatusValue(status);
    if (normalized.isEmpty() || normalized == QStringLiteral("notRun")) {
        const QString error =
            QStringLiteral("无效的自动验收状态：%1").arg(status.trimmed());
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"),
                 QStringLiteral("INVALID_ACCEPTANCE_STATUS")},
                {QStringLiteral("scenario"), scenarioId},
                {QStringLiteral("error"), error}};
    }

    QVariantMap recordedEvidence = evidence;
    recordedEvidence.insert(QStringLiteral("source"),
                            QStringLiteral("automated"));
    recordedEvidence.insert(QStringLiteral("scenario"), scenarioId);
    recordedEvidence.insert(
        QStringLiteral("recordedAt"),
        QDateTime::currentDateTimeUtc().toString(Qt::ISODate));
    const QString resolvedDetail = detail.trimmed().isEmpty()
            ? automatedDetail(normalized) : detail.trimmed();
    QHash<QString, Check> candidateChecks = m_checks;
    applyResult(candidateChecks, scenarioId, normalized, resolvedDetail,
                recordedEvidence, durationMs, QStringLiteral("automated"));
    QString error;
    if (!persistState(candidateChecks, m_checkOrder, &error)) {
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("PERSISTENCE_FAILED")},
                {QStringLiteral("scenario"), scenarioId},
                {QStringLiteral("error"), error}};
    }
    m_checks = std::move(candidateChecks);
    setLastError(QString());
    notifyChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("scenario"), scenarioId},
            {QStringLiteral("status"), normalized},
            {QStringLiteral("check"), checkMap(m_checks.value(scenarioId))}};
}

void AcceptanceChecklist::applyResult(QHash<QString, Check> &checks,
                                      const QString &id, const QString &status,
                                      const QString &detail,
                                      const QVariantMap &evidence,
                                      qint64 durationMs,
                                      const QString &tester) const
{
    if (!checks.contains(id))
        return;
    Check &check = checks[id];
    check.status = status;
    check.detail = detail;
    check.evidence = evidence;
    check.durationMs = qMax<qint64>(0, durationMs);
    if (!tester.isEmpty())
        check.tester = tester;
    check.updatedAt = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
}

bool AcceptanceChecklist::setRequired(const QString &id, bool required)
{
    const QString normalizedId = id.trimmed();
    if (!m_checks.contains(normalizedId)) {
        setLastError(QStringLiteral("验收项不存在：%1").arg(normalizedId));
        return false;
    }
    QHash<QString, Check> candidateChecks = m_checks;
    candidateChecks[normalizedId].required = required;
    candidateChecks[normalizedId].definitionUpdatedAt =
        QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    QString error;
    if (!persistState(candidateChecks, m_checkOrder, &error)) {
        setLastError(error);
        return false;
    }
    m_checks = std::move(candidateChecks);
    setLastError(QString());
    notifyChanged();
    return true;
}

QVariantMap AcceptanceChecklist::addCustomCheck(
    const QVariantMap &definition)
{
    Check check;
    QString error;
    QString code;
    if (!validateCustomDefinition(definition, &check, &error, &code)) {
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), code},
                {QStringLiteral("error"), error}};
    }
    int customCount = 0;
    for (const QString &existingId : std::as_const(m_checkOrder)) {
        if (!m_builtInIds.contains(existingId))
            ++customCount;
    }
    if (customCount >= kCustomCheckLimit) {
        error = QStringLiteral("自定义验收项数量已达上限：%1")
            .arg(kCustomCheckLimit);
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"),
                 QStringLiteral("CUSTOM_CHECK_LIMIT")},
                {QStringLiteral("error"), error}};
    }
    const QString idKey = normalizedIdKey(check.id);
    for (auto it = m_checks.cbegin(); it != m_checks.cend(); ++it) {
        if (normalizedIdKey(it.key()) != idKey)
            continue;
        error = m_builtInIds.contains(it.key())
                ? QStringLiteral("验收项 ID 与内置项冲突：%1").arg(check.id)
                : QStringLiteral("验收项 ID 已存在：%1").arg(check.id);
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("CHECK_ID_CONFLICT")},
                {QStringLiteral("error"), error}};
    }

    QHash<QString, Check> candidateChecks = m_checks;
    QStringList candidateOrder = m_checkOrder;
    candidateChecks.insert(check.id, check);
    candidateOrder.append(check.id);
    if (!persistState(candidateChecks, candidateOrder, &error)) {
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("PERSISTENCE_FAILED")},
                {QStringLiteral("error"), error}};
    }
    m_checks = std::move(candidateChecks);
    m_checkOrder = std::move(candidateOrder);
    setLastError(QString());
    notifyChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("check"), checkMap(m_checks.value(check.id))}};
}

QVariantMap AcceptanceChecklist::updateCustomCheck(
    const QString &id, const QVariantMap &definition)
{
    const QString normalizedId = id.trimmed();
    if (!m_checks.contains(normalizedId)) {
        const QString error =
            QStringLiteral("验收项不存在：%1").arg(normalizedId);
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("CHECK_NOT_FOUND")},
                {QStringLiteral("error"), error}};
    }
    if (m_builtInIds.contains(normalizedId)) {
        const QString error =
            QStringLiteral("内置验收项不能改名或删除，只能调整必需性");
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"),
                 QStringLiteral("BUILT_IN_CHECK_IMMUTABLE")},
                {QStringLiteral("error"), error}};
    }
    const QString requestedId =
        definition.value(QStringLiteral("id"), normalizedId).toString().trimmed();
    if (requestedId != normalizedId) {
        const QString error = QStringLiteral("验收项 ID 创建后不可修改");
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("CHECK_ID_IMMUTABLE")},
                {QStringLiteral("error"), error}};
    }

    Check updated = m_checks.value(normalizedId);
    if (definition.contains(QStringLiteral("label")))
        updated.label = definition.value(QStringLiteral("label")).toString();
    if (definition.contains(QStringLiteral("category")))
        updated.category = definition.value(QStringLiteral("category")).toString();
    if (definition.contains(QStringLiteral("description")))
        updated.description =
            definition.value(QStringLiteral("description")).toString();
    if (definition.contains(QStringLiteral("required")))
        updated.required = definition.value(QStringLiteral("required")).toBool();
    const QVariant metadataValue =
        definition.contains(QStringLiteral("metadata"))
        ? definition.value(QStringLiteral("metadata"))
        : QVariant(updated.metadata);
    QVariantMap normalizedDefinition{
        {QStringLiteral("id"), updated.id},
        {QStringLiteral("label"), updated.label},
        {QStringLiteral("category"), updated.category},
        {QStringLiteral("description"), updated.description},
        {QStringLiteral("required"), updated.required},
        {QStringLiteral("metadata"), metadataValue}
    };
    Check validated;
    QString error;
    QString code;
    if (!validateCustomDefinition(normalizedDefinition, &validated,
                                  &error, &code)) {
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), code},
                {QStringLiteral("error"), error}};
    }
    validated.status = updated.status;
    validated.detail = updated.detail;
    validated.tester = updated.tester;
    validated.evidence = updated.evidence;
    validated.durationMs = updated.durationMs;
    validated.updatedAt = updated.updatedAt;
    validated.definitionUpdatedAt =
        QDateTime::currentDateTimeUtc().toString(Qt::ISODate);

    QHash<QString, Check> candidateChecks = m_checks;
    candidateChecks.insert(normalizedId, validated);
    if (!persistState(candidateChecks, m_checkOrder, &error)) {
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("PERSISTENCE_FAILED")},
                {QStringLiteral("error"), error}};
    }
    m_checks = std::move(candidateChecks);
    setLastError(QString());
    notifyChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("check"), checkMap(m_checks.value(normalizedId))}};
}

QVariantMap AcceptanceChecklist::removeCustomCheck(const QString &id)
{
    const QString normalizedId = id.trimmed();
    if (!m_checks.contains(normalizedId)) {
        const QString error =
            QStringLiteral("验收项不存在：%1").arg(normalizedId);
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("CHECK_NOT_FOUND")},
                {QStringLiteral("error"), error}};
    }
    if (m_builtInIds.contains(normalizedId)) {
        const QString error = QStringLiteral("内置验收项不能删除");
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"),
                 QStringLiteral("BUILT_IN_CHECK_IMMUTABLE")},
                {QStringLiteral("error"), error}};
    }

    QHash<QString, Check> candidateChecks = m_checks;
    QStringList candidateOrder = m_checkOrder;
    candidateChecks.remove(normalizedId);
    candidateOrder.removeAll(normalizedId);
    QString error;
    if (!persistState(candidateChecks, candidateOrder, &error)) {
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("PERSISTENCE_FAILED")},
                {QStringLiteral("error"), error}};
    }
    m_checks = std::move(candidateChecks);
    m_checkOrder = std::move(candidateOrder);
    setLastError(QString());
    notifyChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("removed"), normalizedId}};
}

bool AcceptanceChecklist::validateCustomDefinition(
    const QVariantMap &definition, Check *check, QString *error,
    QString *code) const
{
    const QString id =
        definition.value(QStringLiteral("id")).toString().trimmed();
    if (!validCheckId(id)) {
        if (code)
            *code = QStringLiteral("INVALID_CHECK_ID");
        if (error)
            *error = QStringLiteral("验收项 ID 只能包含字母、数字、点、下划线和连字符，且不超过 128 个字符");
        return false;
    }
    const QString label =
        definition.value(QStringLiteral("label")).toString().trimmed();
    if (label.isEmpty() || label.size() > kCheckLabelLimit) {
        if (code)
            *code = QStringLiteral("INVALID_CHECK_LABEL");
        if (error) {
            *error = label.isEmpty()
                    ? QStringLiteral("验收项名称不能为空")
                    : QStringLiteral("验收项名称不能超过 160 个字符");
        }
        return false;
    }
    QString category =
        definition.value(QStringLiteral("category")).toString().trimmed();
    if (category.isEmpty())
        category = QStringLiteral("custom");
    if (category.size() > kCheckCategoryLimit) {
        if (code)
            *code = QStringLiteral("INVALID_CHECK_CATEGORY");
        if (error)
            *error = QStringLiteral("验收项分类不能超过 80 个字符");
        return false;
    }
    const QString description =
        definition.value(QStringLiteral("description")).toString().trimmed();
    if (description.size() > kCheckDescriptionLimit) {
        if (code)
            *code = QStringLiteral("INVALID_CHECK_DESCRIPTION");
        if (error)
            *error = QStringLiteral("验收项说明不能超过 2000 个字符");
        return false;
    }
    const QVariant metadataValue =
        definition.value(QStringLiteral("metadata"), QVariantMap{});
    if (definition.contains(QStringLiteral("metadata"))
            && metadataValue.metaType().id() != QMetaType::QVariantMap) {
        if (code)
            *code = QStringLiteral("INVALID_CHECK_METADATA");
        if (error)
            *error = QStringLiteral("验收项扩展属性必须是对象");
        return false;
    }

    if (check) {
        check->id = id;
        check->label = label;
        check->category = category;
        check->description = description;
        check->required =
            definition.value(QStringLiteral("required"), false).toBool();
        check->metadata = metadataValue.toMap();
        check->status = QStringLiteral("notRun");
        check->updatedAt = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
        check->definitionUpdatedAt = check->updatedAt;
    }
    if (code)
        code->clear();
    return true;
}

QString AcceptanceChecklist::baseDirectory(const QString &workspaceRoot) const
{
    const QString overridePath =
        qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
    if (!overridePath.isEmpty())
        return QDir(overridePath).absolutePath();
    if (!workspaceRoot.trimmed().isEmpty())
        return QDir(workspaceRoot).absolutePath();
    return QDir::cleanPath(QCoreApplication::applicationDirPath()
                           + QStringLiteral("/../../.."));
}

QStringList AcceptanceChecklist::manifestCandidates(
    const QString &workspaceRoot) const
{
    QStringList roots;
    const QString environmentManifest =
        qEnvironmentVariable("MACHINEVISION_RUNTIME_MANIFEST").trimmed();
    if (!environmentManifest.isEmpty())
        roots.append(QDir::cleanPath(environmentManifest));
    const QDir appDirectory(QCoreApplication::applicationDirPath());
    roots.append(appDirectory.absoluteFilePath(
        QStringLiteral("../Resources/runtime-manifest.json")));
    roots.append(appDirectory.absoluteFilePath(
        QStringLiteral("runtime-manifest.json")));
    roots.append(appDirectory.absoluteFilePath(
        QStringLiteral("../share/machinevision/runtime-manifest.json")));
    roots.append(QDir(baseDirectory(workspaceRoot)).absoluteFilePath(
        QStringLiteral("runtime-manifest.json")));
    if (!workspaceRoot.trimmed().isEmpty()) {
        roots.append(QDir(workspaceRoot).absoluteFilePath(
            QStringLiteral("runtime-manifest.json")));
        roots.append(QDir(workspaceRoot).absoluteFilePath(
            QStringLiteral("build/runtime-manifest.json")));
    }
    QStringList normalized;
    for (const QString &candidate : std::as_const(roots)) {
        const QString absolute = QDir::cleanPath(candidate);
        if (!normalized.contains(absolute))
            normalized.append(absolute);
    }
    return normalized;
}

QString AcceptanceChecklist::locateRuntimeManifest(
    const QString &workspaceRoot, QVariantMap *manifest) const
{
    for (const QString &candidate : manifestCandidates(workspaceRoot)) {
        QFile file(candidate);
        if (!file.open(QIODevice::ReadOnly))
            continue;
        const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
        if (!document.isObject())
            continue;
        if (manifest)
            *manifest = document.object().toVariantMap();
        return QFileInfo(candidate).absoluteFilePath();
    }
    return {};
}

QStringList AcceptanceChecklist::pluginDirectories(
    const QString &workspaceRoot) const
{
    const QDir appDirectory(QCoreApplication::applicationDirPath());
    QStringList candidates{
        appDirectory.absoluteFilePath(QStringLiteral("../PlugIns/MachineVision")),
        appDirectory.absoluteFilePath(QStringLiteral("plugins")),
        QDir(baseDirectory(workspaceRoot)).absoluteFilePath(QStringLiteral("plugins"))
    };
    if (!workspaceRoot.trimmed().isEmpty()) {
        candidates.append(QDir(workspaceRoot).absoluteFilePath(
            QStringLiteral("plugins")));
        candidates.append(QDir(workspaceRoot).absoluteFilePath(
            QStringLiteral("build/plugins")));
    }
    QStringList valid;
    for (const QString &candidate : std::as_const(candidates)) {
        const QString absolute = QDir::cleanPath(candidate);
        if (QDir(absolute).exists() && !valid.contains(absolute))
            valid.append(absolute);
    }
    return valid;
}

QJsonObject AcceptanceChecklist::serializedState(
    const QHash<QString, Check> &checks,
    const QStringList &order) const
{
    QJsonObject builtInRequired;
    QJsonArray customChecks;
    QJsonObject results;
    for (const QString &id : order) {
        if (!checks.contains(id))
            continue;
        const Check &check = checks.value(id);
        if (m_builtInIds.contains(id)) {
            builtInRequired.insert(id, check.required);
        } else {
            QJsonObject object{
                {QStringLiteral("id"), check.id},
                {QStringLiteral("label"), check.label},
                {QStringLiteral("category"), check.category},
                {QStringLiteral("required"), check.required},
                {QStringLiteral("description"), check.description},
                {QStringLiteral("metadata"), toJsonObject(check.metadata)},
                {QStringLiteral("definitionUpdatedAt"),
                 check.definitionUpdatedAt}
            };
            customChecks.append(object);
        }
        results.insert(id, QJsonObject{
            {QStringLiteral("status"), check.status},
            {QStringLiteral("detail"), check.detail},
            {QStringLiteral("tester"), check.tester},
            {QStringLiteral("evidence"), toJsonObject(check.evidence)},
            {QStringLiteral("durationMs"), check.durationMs},
            {QStringLiteral("updatedAt"), check.updatedAt}
        });
    }
    return {
        {QStringLiteral("format"), kStateFormat},
        {QStringLiteral("schemaVersion"), kStateSchemaVersion},
        {QStringLiteral("builtInRequired"), builtInRequired},
        {QStringLiteral("customChecks"), customChecks},
        {QStringLiteral("results"), results}
    };
}

bool AcceptanceChecklist::parseState(const QJsonObject &object,
                                     QHash<QString, Check> &checks,
                                     QStringList &order,
                                     QString *error) const
{
    const QJsonValue schemaValue =
        object.value(QStringLiteral("schemaVersion"));
    if (object.value(QStringLiteral("format")).toString() != kStateFormat) {
        if (error)
            *error = QStringLiteral("文件不是 MachineVision 验收配置");
        return false;
    }
    if (!schemaValue.isDouble()
            || schemaValue.toDouble() != kStateSchemaVersion) {
        if (error)
            *error = QStringLiteral("不支持的验收配置版本");
        return false;
    }

    QHash<QString, Check> parsedChecks = checks;
    QStringList parsedOrder = order;
    const QJsonValue requiredValue =
        object.value(QStringLiteral("builtInRequired"));
    if (!requiredValue.isUndefined() && !requiredValue.isObject()) {
        if (error)
            *error = QStringLiteral("内置项必需性字段格式错误");
        return false;
    }
    const QJsonObject required =
        requiredValue.isObject() ? requiredValue.toObject() : QJsonObject{};
    for (auto it = required.constBegin(); it != required.constEnd(); ++it) {
        if (!m_builtInIds.contains(it.key()))
            continue;
        if (!it.value().isBool()) {
            if (error)
                *error = QStringLiteral("内置项必需性必须是布尔值：%1")
                    .arg(it.key());
            return false;
        }
        parsedChecks[it.key()].required = it.value().toBool();
    }

    QSet<QString> seenIds;
    for (auto it = parsedChecks.cbegin(); it != parsedChecks.cend(); ++it)
        seenIds.insert(normalizedIdKey(it.key()));
    const QJsonValue customValue =
        object.value(QStringLiteral("customChecks"));
    if (!customValue.isUndefined() && !customValue.isArray()) {
        if (error)
            *error = QStringLiteral("自定义验收项字段格式错误");
        return false;
    }
    const QJsonArray customChecks =
        customValue.isArray() ? customValue.toArray() : QJsonArray{};
    if (customChecks.size() > kCustomCheckLimit) {
        if (error)
            *error = QStringLiteral("自定义验收项数量超过上限");
        return false;
    }
    for (const QJsonValue &entry : customChecks) {
        if (!entry.isObject()) {
            if (error)
                *error = QStringLiteral("自定义验收项必须是对象");
            return false;
        }
        const QJsonObject source = entry.toObject();
        const QJsonValue requiredOption =
            source.value(QStringLiteral("required"));
        if (!requiredOption.isUndefined() && !requiredOption.isBool()) {
            if (error)
                *error = QStringLiteral("自定义项必需性必须是布尔值");
            return false;
        }
        const QJsonValue metadataValue =
            source.value(QStringLiteral("metadata"));
        if (!metadataValue.isUndefined() && !metadataValue.isObject()) {
            if (error)
                *error = QStringLiteral("自定义项扩展属性必须是对象");
            return false;
        }
        const QJsonValue definitionUpdatedAt =
            source.value(QStringLiteral("definitionUpdatedAt"));
        if (!definitionUpdatedAt.isUndefined()
                && !definitionUpdatedAt.isString()) {
            if (error)
                *error = QStringLiteral("自定义项定义更新时间格式错误");
            return false;
        }
        QVariantMap definition = source.toVariantMap();
        if (!definition.contains(QStringLiteral("required")))
            definition.insert(QStringLiteral("required"), false);
        if (metadataValue.isObject())
            definition.insert(QStringLiteral("metadata"),
                              metadataValue.toObject().toVariantMap());
        Check check;
        QString validationError;
        QString code;
        if (!validateCustomDefinition(definition, &check, &validationError,
                                      &code)) {
            if (error) {
                *error = QStringLiteral("自定义验收项无效（%1）：%2")
                    .arg(code, validationError);
            }
            return false;
        }
        if (definitionUpdatedAt.isString())
            check.definitionUpdatedAt = definitionUpdatedAt.toString();
        const QString normalized = normalizedIdKey(check.id);
        if (seenIds.contains(normalized)) {
            if (error)
                *error = QStringLiteral("验收项 ID 重复：%1").arg(check.id);
            return false;
        }
        seenIds.insert(normalized);
        parsedChecks.insert(check.id, check);
        parsedOrder.append(check.id);
    }

    const QJsonValue resultsValue =
        object.value(QStringLiteral("results"));
    if (!resultsValue.isUndefined() && !resultsValue.isObject()) {
        if (error)
            *error = QStringLiteral("验收结果字段格式错误");
        return false;
    }
    const QJsonObject results =
        resultsValue.isObject() ? resultsValue.toObject() : QJsonObject{};
    for (auto it = results.constBegin(); it != results.constEnd(); ++it) {
        if (!parsedChecks.contains(it.key()))
            continue;
        if (!it.value().isObject()) {
            if (error)
                *error = QStringLiteral("验收结果必须是对象：%1").arg(it.key());
            return false;
        }
        const QJsonObject source = it.value().toObject();
        const QString status = normalizedStatusValue(
            source.value(QStringLiteral("status")).toString());
        if (source.value(QStringLiteral("status")).isUndefined()
                || status.isEmpty()) {
            if (error)
                *error = QStringLiteral("验收结果状态无效：%1").arg(it.key());
            return false;
        }
        const QJsonValue evidenceValue =
            source.value(QStringLiteral("evidence"));
        if (!evidenceValue.isUndefined() && !evidenceValue.isObject()) {
            if (error)
                *error = QStringLiteral("验收证据必须是对象：%1").arg(it.key());
            return false;
        }
        for (const QString &field :
             {QStringLiteral("detail"), QStringLiteral("tester"),
              QStringLiteral("updatedAt")}) {
            const QJsonValue value = source.value(field);
            if (!value.isUndefined() && !value.isString()) {
                if (error)
                    *error = QStringLiteral("验收结果字段格式错误：%1").arg(field);
                return false;
            }
        }
        const QJsonValue durationValue =
            source.value(QStringLiteral("durationMs"));
        const double duration = durationValue.toDouble(-1);
        if (!durationValue.isUndefined()
                && (!durationValue.isDouble() || !std::isfinite(duration)
                    || duration < 0)) {
            if (error)
                *error = QStringLiteral("验收耗时无效：%1").arg(it.key());
            return false;
        }

        Check &check = parsedChecks[it.key()];
        check.status = status;
        check.detail =
            source.value(QStringLiteral("detail")).toString();
        check.tester =
            source.value(QStringLiteral("tester")).toString();
        check.evidence = evidenceValue.isObject()
                ? evidenceValue.toObject().toVariantMap() : QVariantMap{};
        check.durationMs = durationValue.isUndefined()
                ? 0 : static_cast<qint64>(duration);
        if (source.contains(QStringLiteral("updatedAt"))) {
            check.updatedAt =
                source.value(QStringLiteral("updatedAt")).toString();
        }
    }

    checks = std::move(parsedChecks);
    order = std::move(parsedOrder);
    if (error)
        error->clear();
    return true;
}

bool AcceptanceChecklist::persistState(
    const QHash<QString, Check> &checks, const QStringList &order,
    QString *error)
{
    if (m_persistenceBlocked) {
        if (error) {
            *error = QStringLiteral("验收配置处于保护状态，已拒绝覆盖；请处理原文件后重启应用");
        }
        return false;
    }
    const QString path = storagePath();
    const QString directory = QFileInfo(path).absolutePath();
    if (!QDir().mkpath(directory)) {
        if (error)
            *error = QStringLiteral("无法创建验收配置目录：%1").arg(directory);
        return false;
    }
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly)) {
        if (error)
            *error = QStringLiteral("无法写入验收配置：%1").arg(file.errorString());
        return false;
    }
    const QByteArray data =
        QJsonDocument(serializedState(checks, order)).toJson(
            QJsonDocument::Indented);
    if (file.write(data) != data.size()) {
        if (error)
            *error = QStringLiteral("验收配置写入失败：%1").arg(file.errorString());
        file.cancelWriting();
        return false;
    }
    if (!file.commit()) {
        if (error)
            *error = QStringLiteral("验收配置提交失败：%1").arg(file.errorString());
        return false;
    }
    if (error)
        error->clear();
    setStateWarning(QString());
    return true;
}

bool AcceptanceChecklist::loadState()
{
    const QString path = storagePath();
    if (!QFileInfo::exists(path))
        return true;
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        m_persistenceBlocked = true;
        setStateWarning(
            QStringLiteral("验收配置读取失败，已使用内置默认项：%1")
                .arg(file.errorString()));
        return false;
    }
    QJsonParseError parseError;
    const QByteArray data = file.readAll();
    file.close();
    const QJsonDocument document =
        QJsonDocument::fromJson(data, &parseError);
    QString error;
    if (parseError.error != QJsonParseError::NoError
            || !document.isObject()) {
        error = parseError.error != QJsonParseError::NoError
                ? parseError.errorString()
                : QStringLiteral("根节点必须是对象");
    }
    QHash<QString, Check> parsedChecks = m_checks;
    QStringList parsedOrder = m_checkOrder;
    if (!error.isEmpty()
            || !parseState(document.object(), parsedChecks, parsedOrder,
                           &error)) {
        const int fileVersion = document.isObject()
                ? document.object().value(
                      QStringLiteral("schemaVersion")).toInt() : 0;
        if (fileVersion > kStateSchemaVersion) {
            m_persistenceBlocked = true;
            setStateWarning(
                QStringLiteral("验收配置来自更高版本（schema=%1），已使用内置默认项并禁止覆盖")
                    .arg(fileVersion));
            return false;
        }
        const QString backupPath = path + QStringLiteral(".corrupt-")
                + QDateTime::currentDateTimeUtc().toString(
                    QStringLiteral("yyyyMMdd-HHmmss-zzz"));
        if (QFile::rename(path, backupPath)) {
            setStateWarning(
                QStringLiteral("验收配置损坏，已使用内置默认项；原文件保留为 %1：%2")
                    .arg(backupPath, error));
        } else {
            m_persistenceBlocked = true;
            setStateWarning(
                QStringLiteral("验收配置损坏且无法备份，已使用内置默认项并禁止覆盖：%1")
                    .arg(error));
        }
        return false;
    }
    m_checks = std::move(parsedChecks);
    m_checkOrder = std::move(parsedOrder);
    m_persistenceBlocked = false;
    setStateWarning(QString());
    setLastError(QString());
    return true;
}

QVariantMap AcceptanceChecklist::runEnvironmentChecks(
    const QString &workspaceRoot)
{
    QHash<QString, Check> candidateChecks = m_checks;
    QVariantMap manifest;
    const QString manifestPath = locateRuntimeManifest(workspaceRoot, &manifest);
    const QString manifestVersion =
        manifest.value(QStringLiteral("appVersion")).toString().trimmed();
    const QString appVersion = manifestVersion.isEmpty()
            ? QCoreApplication::applicationVersion().trimmed() : manifestVersion;
    applyResult(candidateChecks, QStringLiteral("environment.application"),
                appVersion.isEmpty() ? QStringLiteral("fail")
                                     : QStringLiteral("pass"),
                appVersion.isEmpty()
                    ? QStringLiteral("应用版本或部署清单版本为空")
                    : QStringLiteral("版本 %1").arg(appVersion),
                {{QStringLiteral("version"), appVersion},
                 {QStringLiteral("manifestPath"), manifestPath}});

    applyResult(candidateChecks, QStringLiteral("environment.qt"),
                qVersion() ? QStringLiteral("pass") : QStringLiteral("fail"),
                QStringLiteral("Qt %1").arg(QString::fromLatin1(qVersion())),
                {{QStringLiteral("qtVersion"), QString::fromLatin1(qVersion())}});

    const QString platform = QSysInfo::prettyProductName();
    applyResult(candidateChecks, QStringLiteral("environment.platform"),
                platform.isEmpty() ? QStringLiteral("fail")
                                   : QStringLiteral("pass"),
                platform,
                {{QStringLiteral("platform"), platform},
                 {QStringLiteral("kernel"), QSysInfo::kernelVersion()},
                 {QStringLiteral("cpuArchitecture"), QSysInfo::currentCpuArchitecture()}});

    const int schemaVersion =
        manifest.value(QStringLiteral("schemaVersion")).toInt();
    const bool manifestValid =
        !manifestPath.isEmpty() && schemaVersion > 0 && !appVersion.isEmpty();
    applyResult(candidateChecks, QStringLiteral("environment.runtimeManifest"),
                manifestValid ? QStringLiteral("pass") : QStringLiteral("fail"),
                manifestValid
                    ? QStringLiteral("部署清单有效，schema=%1").arg(schemaVersion)
                    : QStringLiteral("未找到可解析的运行清单"),
                {{QStringLiteral("path"), manifestPath},
                 {QStringLiteral("schemaVersion"), schemaVersion}});

    const QString base = baseDirectory(workspaceRoot);
    const bool baseExists = QDir().mkpath(base);
    const QString probePath = QDir(base).absoluteFilePath(
        QStringLiteral(".machinevision-acceptance-write-test"));
    bool writable = false;
    if (baseExists) {
        QFile probe(probePath);
        writable = probe.open(QIODevice::WriteOnly | QIODevice::Truncate);
        if (writable) {
            probe.write("ok");
            probe.close();
            probe.remove();
        }
    }
    applyResult(candidateChecks, QStringLiteral("environment.storage"),
                writable ? QStringLiteral("pass") : QStringLiteral("fail"),
                writable ? QStringLiteral("数据目录可写")
                         : QStringLiteral("数据目录不存在或不可写"),
                {{QStringLiteral("path"), base}});

    QStringList expectedPlugins;
    const QVariantList configuredPlugins =
        manifest.value(QStringLiteral("plugins")).toList();
    for (const QVariant &entry : configuredPlugins) {
        QString name = entry.toString();
        if (entry.metaType().id() == QMetaType::QVariantMap) {
            name = entry.toMap().value(QStringLiteral("name")).toString();
        }
        name = name.trimmed();
        if (!name.isEmpty())
            expectedPlugins.append(name);
    }
    const QStringList pluginDirs = pluginDirectories(workspaceRoot);
    QStringList deployedManifests;
    for (const QString &directory : pluginDirs) {
        const QFileInfoList files = QDir(directory).entryInfoList(
            {QStringLiteral("*.plugin.json")}, QDir::Files, QDir::Name);
        for (const QFileInfo &file : files) {
            if (!deployedManifests.contains(file.fileName()))
                deployedManifests.append(file.fileName());
        }
    }
    QStringList missingPlugins;
    for (const QString &plugin : std::as_const(expectedPlugins)) {
        const QString manifestName =
            plugin.endsWith(QStringLiteral(".plugin.json"))
                ? plugin : plugin + QStringLiteral(".plugin.json");
        if (!deployedManifests.contains(manifestName))
            missingPlugins.append(manifestName);
    }
    const bool pluginResult = manifestValid && !expectedPlugins.isEmpty()
            && missingPlugins.isEmpty() && !pluginDirs.isEmpty();
    applyResult(candidateChecks, QStringLiteral("deployment.plugins"),
                pluginResult ? QStringLiteral("pass") : QStringLiteral("fail"),
                pluginResult
                    ? QStringLiteral("已部署 %1 个插件清单").arg(expectedPlugins.size())
                    : (expectedPlugins.isEmpty()
                           ? QStringLiteral("部署清单未声明插件")
                           : QStringLiteral("缺少插件：%1")
                                 .arg(missingPlugins.join(QStringLiteral("、")))),
                {{QStringLiteral("directories"), pluginDirs},
                 {QStringLiteral("expected"), expectedPlugins},
                 {QStringLiteral("deployed"), deployedManifests},
                 {QStringLiteral("missing"), missingPlugins}});

    if (candidateChecks.value(QStringLiteral("deployment.configMigration")).status
            == QStringLiteral("notRun")) {
        applyResult(candidateChecks, QStringLiteral("deployment.configMigration"),
                    QStringLiteral("notRun"),
                    QStringLiteral("需要导入旧版配置并保存验收证据"));
    }
    QString persistError;
    if (!persistState(candidateChecks, m_checkOrder, &persistError)) {
        setLastError(persistError);
        QVariantMap failed = evaluation();
        failed.insert(QStringLiteral("ok"), false);
        failed.insert(QStringLiteral("code"),
                      QStringLiteral("PERSISTENCE_FAILED"));
        failed.insert(QStringLiteral("error"), persistError);
        return failed;
    }
    m_checks = std::move(candidateChecks);
    setLastError(QString());
    notifyChanged();
    const QVariantMap result = evaluation();
    QVariantMap response = result;
    response.insert(QStringLiteral("ok"), true);
    return response;
}

int AcceptanceChecklist::resetAcceptanceScenarios()
{
    int reset = 0;
    QHash<QString, Check> candidateChecks = m_checks;
    for (const QString &id : std::as_const(m_checkOrder)) {
        if (!id.startsWith(QStringLiteral("acceptance.")))
            continue;
        Check &entry = candidateChecks[id];
        entry.status = QStringLiteral("notRun");
        entry.detail.clear();
        entry.evidence.clear();
        entry.tester.clear();
        entry.durationMs = 0;
        entry.updatedAt =
            QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
        ++reset;
    }
    if (reset == 0)
        return 0;
    QString error;
    if (!persistState(candidateChecks, m_checkOrder, &error)) {
        setLastError(error);
        return 0;
    }
    m_checks = std::move(candidateChecks);
    setLastError(QString());
    notifyChanged();
    return reset;
}

QVariantMap AcceptanceChecklist::resetAllResults()
{
    QHash<QString, Check> candidateChecks = m_checks;
    int reset = 0;
    const QString now =
        QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    for (const QString &id : std::as_const(m_checkOrder)) {
        Check &entry = candidateChecks[id];
        entry.status = QStringLiteral("notRun");
        entry.detail.clear();
        entry.evidence.clear();
        entry.tester.clear();
        entry.durationMs = 0;
        entry.updatedAt = now;
        ++reset;
    }
    QString error;
    if (!persistState(candidateChecks, m_checkOrder, &error)) {
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("code"), QStringLiteral("PERSISTENCE_FAILED")},
                {QStringLiteral("error"), error}};
    }
    m_checks = std::move(candidateChecks);
    setLastError(QString());
    notifyChanged();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("reset"), reset},
            {QStringLiteral("evaluation"), evaluation()}};
}

bool AcceptanceChecklist::writeFile(const QString &path, const QByteArray &data,
                                    QString *error) const
{
    if (!QDir().mkpath(QFileInfo(path).absolutePath())) {
        if (error)
            *error = QStringLiteral("无法创建目录：%1")
                .arg(QFileInfo(path).absolutePath());
        return false;
    }
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly)) {
        if (error)
            *error = file.errorString();
        return false;
    }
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
    return true;
}

QByteArray AcceptanceChecklist::markdownReport(const QVariantMap &report) const
{
    QString text;
    text += QStringLiteral("# MachineVision 交付验收记录\n\n");
    text += QStringLiteral("- 生成时间：%1\n")
        .arg(report.value(QStringLiteral("generatedAt")).toString());
    text += QStringLiteral("- 状态：`%1`\n")
        .arg(report.value(QStringLiteral("status")).toString());
    text += QStringLiteral("- 可发布：%1\n\n")
        .arg(report.value(QStringLiteral("releaseReady")).toBool()
                 ? QStringLiteral("是") : QStringLiteral("否"));
    text += QStringLiteral("| 验收项 | 分类 | 必需 | 状态 | 验收标准 | 结果说明 |\n");
    text += QStringLiteral("| --- | --- | --- | --- | --- | --- |\n");
    const QVariantList items = report.value(QStringLiteral("checks")).toList();
    for (const QVariant &itemValue : items) {
        const QVariantMap item = itemValue.toMap();
        text += QStringLiteral("| %1 | %2 | %3 | %4 | %5 | %6 |\n")
            .arg(markdownCell(item.value(QStringLiteral("label")).toString()),
                 markdownCell(item.value(QStringLiteral("category")).toString()),
                 item.value(QStringLiteral("required")).toBool()
                     ? QStringLiteral("是") : QStringLiteral("否"),
                 markdownCell(item.value(QStringLiteral("status")).toString()),
                 markdownCell(item.value(
                     QStringLiteral("description")).toString()),
                 markdownCell(item.value(QStringLiteral("detail")).toString()));
    }
    return text.toUtf8();
}

QVariantMap AcceptanceChecklist::exportReport(const QString &path)
{
    setLastError(QString());
    QString target = path.trimmed();
    if (target.isEmpty()) {
        target = QDir(baseDirectory()).absoluteFilePath(
            QStringLiteral("Acceptance/acceptance-%1.json")
                .arg(QDateTime::currentDateTimeUtc().toString(
                    QStringLiteral("yyyyMMdd-HHmmss-zzz"))));
    } else if (!target.endsWith(QStringLiteral(".json"), Qt::CaseInsensitive)) {
        target = QDir(target).absoluteFilePath(
            QStringLiteral("acceptance-report.json"));
    }
    const QVariantMap report = evaluation();
    QJsonObject object = QJsonObject::fromVariantMap(report);
    object.insert(QStringLiteral("reportSchemaVersion"), 1);
    const QByteArray data = QJsonDocument(object).toJson(QJsonDocument::Indented);
    QString error;
    if (!writeFile(target, data, &error)) {
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), error}};
    }
    QString markdownPath = target;
    markdownPath.replace(QRegularExpression(QStringLiteral("\\.json$"),
                                             QRegularExpression::CaseInsensitiveOption),
                         QStringLiteral(".md"));
    if (markdownPath == target)
        markdownPath += QStringLiteral(".md");
    const bool markdownWritten =
        writeFile(markdownPath, markdownReport(report), &error);
    setLastReportPath(QFileInfo(target).absoluteFilePath());
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("jsonPath"), QFileInfo(target).absoluteFilePath()},
            {QStringLiteral("markdownPath"),
             markdownWritten ? QFileInfo(markdownPath).absoluteFilePath()
                             : QString()},
            {QStringLiteral("markdownError"), markdownWritten ? QString() : error},
            {QStringLiteral("evaluation"), report}};
}

void AcceptanceChecklist::setLastReportPath(const QString &path)
{
    if (m_lastReportPath == path)
        return;
    m_lastReportPath = path;
    emit lastReportPathChanged();
}

void AcceptanceChecklist::setLastError(const QString &error)
{
    const QString previous = lastError();
    m_lastError = error;
    if (previous != lastError())
        emit lastErrorChanged();
}

void AcceptanceChecklist::setStateWarning(const QString &warning)
{
    const QString previous = lastError();
    m_stateWarning = warning;
    if (previous != lastError())
        emit lastErrorChanged();
}

void AcceptanceChecklist::notifyChanged()
{
    ++m_revision;
    emit changed();
}
