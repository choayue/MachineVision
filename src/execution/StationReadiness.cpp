#include "StationReadiness.h"

#include "ExecutionController.h"
#include "StateMachineRunner.h"

#include <QDateTime>
#include <QRegularExpression>
#include <QSet>

#include <algorithm>

namespace {
const QStringList kStandardActions{
    QStringLiteral("start"),
    QStringLiteral("resume"),
    QStringLiteral("home")
};

const QStringList kKnownStatuses{
    QStringLiteral("pass"),
    QStringLiteral("warn"),
    QStringLiteral("fail"),
    QStringLiteral("unknown")
};

QStringList parsedActions(const QVariant &value)
{
    QStringList actions;
    if (value.metaType().id() == QMetaType::QStringList) {
        actions = value.toStringList();
    } else if (value.metaType().id() == QMetaType::QVariantList) {
        for (const QVariant &entry : value.toList()) {
            const QString action = entry.toString().trimmed();
            if (!action.isEmpty())
                actions.append(action);
        }
    } else {
        const QStringList parts = value.toString().split(
            QRegularExpression(QStringLiteral("[,;\\s]+")), Qt::SkipEmptyParts);
        actions = parts;
    }

    QStringList normalized;
    for (const QString &action : std::as_const(actions)) {
        const QString trimmed = action.trimmed();
        if (!trimmed.isEmpty() && !normalized.contains(trimmed))
            normalized.append(trimmed);
    }
    return normalized;
}

QVariantMap check(const QString &id,
                  const QString &label,
                  const QString &category,
                  const QString &status,
                  const QStringList &actions,
                  const QString &reason,
                  const QString &source,
                  const QString &remediation = QString(),
                  bool blocking = true,
                  int priority = 50)
{
    const QString remediationText = remediation;
    return {
        {QStringLiteral("id"), id},
        {QStringLiteral("title"), label},
        {QStringLiteral("label"), label},
        {QStringLiteral("category"), category},
        {QStringLiteral("status"), status},
        {QStringLiteral("ok"), status == QStringLiteral("pass")},
        {QStringLiteral("blocking"), blocking},
        {QStringLiteral("actions"), actions},
        {QStringLiteral("reason"), reason},
        {QStringLiteral("remediation"), remediation},
        {QStringLiteral("action"), remediationText},
        {QStringLiteral("source"), source},
        {QStringLiteral("priority"), priority}
    };
}
}

StationReadiness::StationReadiness(QObject *parent)
    : QObject(parent)
{
}

QObject *StationReadiness::executionControllerObject() const
{
    return m_executionController.data();
}

ExecutionController *StationReadiness::executionController() const
{
    return qobject_cast<ExecutionController *>(m_executionController.data());
}

void StationReadiness::setExecutionController(QObject *controller)
{
    auto *typed = qobject_cast<ExecutionController *>(controller);
    if (m_executionController.data() == typed)
        return;
    m_executionController = typed;
    connectSources();
    emit executionControllerChanged();
    notifyChanged();
}

QObject *StationReadiness::stateMachineRunnerObject() const
{
    return m_stateMachineRunner.data();
}

StateMachineRunner *StationReadiness::stateMachineRunner() const
{
    return qobject_cast<StateMachineRunner *>(m_stateMachineRunner.data());
}

void StationReadiness::setStateMachineRunner(QObject *runner)
{
    auto *typed = qobject_cast<StateMachineRunner *>(runner);
    if (m_stateMachineRunner.data() == typed)
        return;
    m_stateMachineRunner = typed;
    connectSources();
    emit stateMachineRunnerChanged();
    notifyChanged();
}

void StationReadiness::connectSources()
{
    for (const QMetaObject::Connection &connection : m_sourceConnections)
        disconnect(connection);
    m_sourceConnections.clear();

    if (ExecutionController *controller = executionController()) {
        const auto observe = [this]() { notifyChanged(); };
        for (const QMetaObject::Connection &connection : {
                 connect(controller, &ExecutionController::modeChanged,
                         this, observe),
                 connect(controller, &ExecutionController::executionStateChanged,
                         this, observe),
                 connect(controller, &ExecutionController::holdActiveChanged,
                         this, observe),
                 connect(controller,
                         &ExecutionController::resumeBlockedReasonChanged,
                         this, observe),
                 connect(controller,
                         &ExecutionController::emergencyStopActiveChanged,
                         this, observe)}) {
            m_sourceConnections.append(connection);
        }
    }
    if (StateMachineRunner *runner = stateMachineRunner()) {
        const auto observe = [this]() { notifyChanged(); };
        for (const QMetaObject::Connection &connection : {
                 connect(runner, &StateMachineRunner::loadedChanged,
                         this, observe),
                 connect(runner, &StateMachineRunner::faultedChanged,
                         this, observe),
                 connect(runner, &StateMachineRunner::actionBusyChanged,
                         this, observe),
                 connect(runner, &StateMachineRunner::runningChanged,
                         this, observe),
                 connect(runner, &StateMachineRunner::currentStateChanged,
                         this, observe)}) {
            m_sourceConnections.append(connection);
        }
    }
}

QStringList StationReadiness::normalizeActions(const QVariant &value) const
{
    const QStringList parsed = parsedActions(value);
    return parsed.isEmpty() ? kStandardActions : parsed;
}

QVariantMap StationReadiness::normalizeRequirement(const QString &id,
                                                   const QVariantMap &definition) const
{
    QString status = definition.value(QStringLiteral("status")).toString().trimmed();
    const bool hasOk = definition.contains(QStringLiteral("ok"));
    if (!kKnownStatuses.contains(status))
        status = hasOk ? (definition.value(QStringLiteral("ok")).toBool()
                              ? QStringLiteral("pass")
                              : QStringLiteral("fail"))
                       : QStringLiteral("unknown");

    QString reason = definition.value(QStringLiteral("reason")).toString().trimmed();
    if (status == QStringLiteral("fail") && reason.isEmpty())
        reason = QStringLiteral("检查未通过");
    else if (status == QStringLiteral("unknown") && reason.isEmpty())
        reason = QStringLiteral("尚未验证");

    const QString remediation =
        definition.value(QStringLiteral("action"),
                         definition.value(QStringLiteral("remediation")))
            .toString();
    return {
        {QStringLiteral("id"), id},
        {QStringLiteral("title"),
         definition.value(QStringLiteral("title"),
                          definition.value(QStringLiteral("label"), id))
             .toString().trimmed()},
        {QStringLiteral("label"),
         definition.value(QStringLiteral("label"), id).toString().trimmed()},
        {QStringLiteral("category"),
         definition.value(QStringLiteral("category"), QStringLiteral("general"))
             .toString().trimmed()},
        {QStringLiteral("status"), status},
        {QStringLiteral("ok"), status == QStringLiteral("pass")},
        {QStringLiteral("blocking"),
         definition.value(QStringLiteral("blocking"), true).toBool()},
        {QStringLiteral("actions"), normalizeActions(
             definition.value(QStringLiteral("actions")))},
        {QStringLiteral("reason"), reason},
        {QStringLiteral("remediation"), remediation},
        {QStringLiteral("action"), remediation},
        {QStringLiteral("source"),
         definition.value(QStringLiteral("source"), QStringLiteral("external"))
             .toString().trimmed()},
        {QStringLiteral("priority"),
         definition.value(QStringLiteral("priority"), 50).toInt()},
        {QStringLiteral("updatedAt"),
         definition.value(QStringLiteral("updatedAt"),
                          QDateTime::currentDateTimeUtc().toString(Qt::ISODate))
             .toString()}
    };
}

QVariantMap StationReadiness::setRequirement(const QString &id,
                                             const QVariantMap &definition)
{
    const QString normalizedId = id.trimmed();
    if (normalizedId.isEmpty()
            || normalizedId.contains(QRegularExpression(QStringLiteral("\\s")))) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("检查标识不能为空或包含空白")}};
    }
    const QVariantMap normalized = normalizeRequirement(normalizedId, definition);
    const bool wasPresent = m_requirements.contains(normalizedId);
    m_requirements.insert(normalizedId, normalized);
    if (!wasPresent)
        m_requirementOrder.append(normalizedId);
    emit requirementsChanged();
    notifyChanged();
    return {{QStringLiteral("ok"), true}, {QStringLiteral("requirement"), normalized}};
}

bool StationReadiness::removeRequirement(const QString &id)
{
    if (!m_requirements.remove(id))
        return false;
    m_requirementOrder.removeAll(id);
    emit requirementsChanged();
    notifyChanged();
    return true;
}

int StationReadiness::clearExternalRequirements(const QString &source)
{
    QStringList removed;
    for (auto it = m_requirements.cbegin(); it != m_requirements.cend(); ++it) {
        if (source.isEmpty()
                || it.value().value(QStringLiteral("source")).toString() == source) {
            removed.append(it.key());
        }
    }
    for (const QString &id : std::as_const(removed)) {
        m_requirements.remove(id);
        m_requirementOrder.removeAll(id);
    }
    if (!removed.isEmpty()) {
        emit requirementsChanged();
        notifyChanged();
    }
    return removed.size();
}

QVariantList StationReadiness::requirements() const
{
    QVariantList result = derivedRequirements();
    QList<QVariantMap> external;
    external.reserve(m_requirementOrder.size());
    for (const QString &id : m_requirementOrder) {
        if (m_requirements.contains(id))
            external.append(m_requirements.value(id));
    }
    std::stable_sort(external.begin(), external.end(),
                     [](const QVariantMap &left, const QVariantMap &right) {
                         return left.value(QStringLiteral("priority")).toInt()
                                 < right.value(QStringLiteral("priority")).toInt();
                     });
    for (const QVariantMap &requirement : std::as_const(external))
        result.append(requirement);
    return result;
}

QVariantList StationReadiness::derivedRequirements() const
{
    const QString source = QStringLiteral("runtime");
    QVariantList checks;
    if (ExecutionController *controller = executionController()) {
        if (controller->emergencyStopActive()) {
            checks.append(check(
                QStringLiteral("execution.emergencyStop"),
                QStringLiteral("急停锁存"),
                QStringLiteral("safety"),
                QStringLiteral("fail"),
                {QStringLiteral("start"), QStringLiteral("resume"),
                 QStringLiteral("home")},
                QStringLiteral("急停已锁存，请先确认安全并执行急停复位"),
                source,
                QStringLiteral("执行急停复位"),
                true, 5));
        }
        if (controller->holdActive()) {
            checks.append(check(
                QStringLiteral("execution.hold"),
                QStringLiteral("设备保持"),
                QStringLiteral("safety"),
                QStringLiteral("fail"),
                kStandardActions,
                QStringLiteral("保持条件有效，禁止启动或继续"),
                source,
                QStringLiteral("确认安全条件并解除保持"),
                true, 10));
        }
        if (controller->resumeBlocked()) {
            checks.append(check(
                QStringLiteral("execution.resumeGuard"),
                QStringLiteral("运行告警"),
                QStringLiteral("runtime"),
                QStringLiteral("fail"),
                kStandardActions,
                controller->resumeBlockedReason(),
                source,
                QStringLiteral("先处理未确认告警"),
                true, 15));
        }
        const ExecutionController::Mode mode = controller->mode();
        if (mode == ExecutionController::Pausing
                || mode == ExecutionController::Paused
                || mode == ExecutionController::Resuming) {
            checks.append(check(
                QStringLiteral("execution.mode"),
                QStringLiteral("执行模式"),
                QStringLiteral("runtime"),
                QStringLiteral("fail"),
                {QStringLiteral("start")},
                mode == ExecutionController::Resuming
                    ? QStringLiteral("正在恢复执行")
                    : QStringLiteral("执行已暂停，请使用继续而不是重新启动"),
                source,
                QStringLiteral("使用继续执行"),
                true, 20));
        }
    }

    if (StateMachineRunner *runner = stateMachineRunner()) {
        if (runner->faulted()) {
            const QString detail = runner->lastError().trimmed();
            checks.append(check(
                QStringLiteral("runner.fault"),
                QStringLiteral("流程故障锁存"),
                QStringLiteral("safety"),
                QStringLiteral("fail"),
                kStandardActions,
                detail.isEmpty() ? QStringLiteral("流程处于故障状态，需先确认故障") : detail,
                source,
                QStringLiteral("排除故障后执行故障确认"),
                true, 6));
        }
        if (!runner->loaded()) {
            checks.append(check(
                QStringLiteral("runner.loaded"),
                QStringLiteral("流程已加载"),
                QStringLiteral("configuration"),
                QStringLiteral("fail"),
                {QStringLiteral("start"), QStringLiteral("resume")},
                QStringLiteral("状态机尚未加载"),
                source,
                QStringLiteral("加载已发布流程"),
                true, 30));
        }
        if (runner->actionBusy()) {
            checks.append(check(
                QStringLiteral("runner.actionBusy"),
                QStringLiteral("动作执行中"),
                QStringLiteral("runtime"),
                QStringLiteral("fail"),
                {QStringLiteral("start")},
                QStringLiteral("当前动作尚未结束，不能启动下一周期"),
                source,
                QStringLiteral("等待当前动作完成"),
                true, 25));
        }
    }
    return checks;
}

QVariantList StationReadiness::allChecks() const
{
    return requirements();
}

bool StationReadiness::actionPrecondition(const QString &action, QString *reason) const
{
    const QString normalized = action.trimmed();
    if (normalized == QStringLiteral("resetEmergency")) {
        ExecutionController *controller = executionController();
        if (!controller || !controller->emergencyStopActive()) {
            if (reason)
                *reason = QStringLiteral("当前没有需要复位的急停锁存");
            return false;
        }
    } else if (normalized == QStringLiteral("acknowledgeFault")) {
        StateMachineRunner *runner = stateMachineRunner();
        if (!runner || !runner->faulted()) {
            if (reason)
                *reason = QStringLiteral("当前没有需要确认的流程故障");
            return false;
        }
    }
    return true;
}

QVariantMap StationReadiness::actionEvaluation(const QString &action,
                                               const QVariantList &checks) const
{
    const QString normalized = action.trimmed();
    QVariantList blockers;
    QVariantList warnings;
    QStringList reasons;
    QString preconditionReason;
    if (!actionPrecondition(normalized, &preconditionReason))
        reasons.append(preconditionReason);

    for (const QVariant &entry : checks) {
        const QVariantMap requirement = entry.toMap();
        const QStringList actions = requirement.value(QStringLiteral("actions")).toStringList();
        if (!actions.contains(normalized))
            continue;
        const QString status = requirement.value(QStringLiteral("status")).toString();
        if (status == QStringLiteral("fail")
                || (status == QStringLiteral("unknown")
                    && requirement.value(QStringLiteral("blocking"), true).toBool())) {
            blockers.append(requirement);
            reasons.append(requirement.value(QStringLiteral("reason")).toString());
        } else if (status == QStringLiteral("warn")) {
            warnings.append(requirement);
        }
    }

    reasons.removeAll(QString());
    return {
        {QStringLiteral("action"), normalized},
        {QStringLiteral("allowed"), reasons.isEmpty()},
        {QStringLiteral("reasons"), reasons},
        {QStringLiteral("blockers"), blockers},
        {QStringLiteral("warnings"), warnings}
    };
}

QVariantMap StationReadiness::evaluateAction(const QString &action) const
{
    return actionEvaluation(action, allChecks());
}

bool StationReadiness::canPerform(const QString &action) const
{
    return evaluateAction(action).value(QStringLiteral("allowed")).toBool();
}

QString StationReadiness::blockingReason(const QString &action) const
{
    const QVariantMap result = evaluateAction(action);
    return result.value(QStringLiteral("reasons")).toStringList().value(0);
}

QVariantMap StationReadiness::evaluation() const
{
    const QVariantList checks = allChecks();
    QVariantMap actions;
    QStringList actionNames{
        QStringLiteral("start"),
        QStringLiteral("resume"),
        QStringLiteral("home"),
        QStringLiteral("resetEmergency"),
        QStringLiteral("acknowledgeFault")
    };
    for (const QVariant &entry : checks) {
        const QStringList declared = entry.toMap()
            .value(QStringLiteral("actions")).toStringList();
        for (const QString &action : declared) {
            if (!action.isEmpty() && !actionNames.contains(action))
                actionNames.append(action);
        }
    }
    for (const QString &action : std::as_const(actionNames))
        actions.insert(action, actionEvaluation(action, checks));

    const QVariantMap start = actions.value(QStringLiteral("start")).toMap();
    const QVariantMap resume = actions.value(QStringLiteral("resume")).toMap();
    const QVariantMap home = actions.value(QStringLiteral("home")).toMap();
    const QVariantMap resetEmergency =
        actions.value(QStringLiteral("resetEmergency")).toMap();
    const QVariantMap acknowledgeFault =
        actions.value(QStringLiteral("acknowledgeFault")).toMap();

    int passed = 0;
    int failed = 0;
    int warnings = 0;
    int unknown = 0;
    for (const QVariant &entry : checks) {
        const QString status = entry.toMap().value(QStringLiteral("status")).toString();
        if (status == QStringLiteral("pass"))
            ++passed;
        else if (status == QStringLiteral("fail"))
            ++failed;
        else if (status == QStringLiteral("warn"))
            ++warnings;
        else
            ++unknown;
    }

    return {
        {QStringLiteral("ready"), start.value(QStringLiteral("allowed")).toBool()},
        {QStringLiteral("productionReady"),
         start.value(QStringLiteral("allowed")).toBool()},
        {QStringLiteral("canResume"), resume.value(QStringLiteral("allowed")).toBool()},
        {QStringLiteral("canHome"), home.value(QStringLiteral("allowed")).toBool()},
        {QStringLiteral("canResetEmergency"),
         resetEmergency.value(QStringLiteral("allowed")).toBool()},
        {QStringLiteral("canAcknowledgeFault"),
         acknowledgeFault.value(QStringLiteral("allowed")).toBool()},
        {QStringLiteral("blockingReasons"),
         start.value(QStringLiteral("reasons")).toStringList()},
        {QStringLiteral("actions"), actions},
        {QStringLiteral("checks"), checks},
        {QStringLiteral("counts"),
         QVariantMap{{QStringLiteral("pass"), passed},
                     {QStringLiteral("fail"), failed},
                     {QStringLiteral("warn"), warnings},
                     {QStringLiteral("unknown"), unknown}}},
        {QStringLiteral("revision"), m_revision},
        {QStringLiteral("evaluatedAt"),
         QDateTime::currentDateTimeUtc().toString(Qt::ISODate)}
    };
}

bool StationReadiness::ready() const
{
    return canPerform(QStringLiteral("start"));
}

QString StationReadiness::primaryBlockingReason() const
{
    return blockingReason(QStringLiteral("start"));
}

void StationReadiness::refresh()
{
    notifyChanged();
}

void StationReadiness::notifyChanged()
{
    ++m_revision;
    emit evaluationChanged();
}
