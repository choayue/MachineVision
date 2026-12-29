#include "StateMachineRunner.h"

#include "ExecutionController.h"
#include "StationReadiness.h"
#include "auth/AuthManager.h"
#include "StateMachineActionWorker.h"

#include <QDateTime>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMetaObject>
#include <QSet>
#include <QTimeZone>
#include <algorithm>

#include <utility>

namespace {
QString normalizedFailurePolicy(const QString &value)
{
    if (value == QStringLiteral("pause"))
        return QStringLiteral("pause");
    if (value == QStringLiteral("stop"))
        return QStringLiteral("stop");
    return QStringLiteral("continue");
}

QString documentStartEvent(const QJsonObject &root)
{
    const QString configured = root.value(QStringLiteral("startEvent")).toString().trimmed();
    if (!configured.isEmpty())
        return configured;
    const QJsonArray ioSignals = root.value(QStringLiteral("ioSignals")).toArray();
    for (const QJsonValue &entry : ioSignals) {
        const QJsonObject ioSignal = entry.toObject();
        if (ioSignal.value(QStringLiteral("semantic")).toString().trimmed()
                == QStringLiteral("start")) {
            const QString eventName =
                ioSignal.value(QStringLiteral("eventName")).toString().trimmed();
            if (!eventName.isEmpty())
                return eventName;
        }
    }
    return QStringLiteral("start");
}

QStringList configuredStringList(const QJsonValue &value)
{
    QStringList result;
    const auto append = [&result](const QString &raw) {
        const QString normalized = raw.trimmed();
        if (!normalized.isEmpty() && !result.contains(normalized))
            result.append(normalized);
    };
    if (value.isString()) {
        append(value.toString());
    } else if (value.isArray()) {
        const QJsonArray array = value.toArray();
        for (const QJsonValue &entry : array)
            append(entry.toString());
    }
    return result;
}

QVariantMap normalizedRecordFields(const QVariant &value)
{
    if (value.metaType().id() != QMetaType::QVariantMap)
        return {};
    const QVariantMap source = value.toMap();
    QVariantMap result;
    for (auto it = source.constBegin(); it != source.constEnd(); ++it) {
        const QString key = it.key().trimmed();
        if (key.isEmpty() || key == QStringLiteral("__proto__"))
            continue;
        result.insert(key, it.value());
    }
    return result;
}

}

StateMachineRunner::StateMachineRunner(QObject *parent)
    : QObject(parent)
    , m_actionWorker(new StateMachineActionWorker(this))
{
    m_scanTimer.setSingleShot(true);
    connect(&m_scanTimer, &QTimer::timeout,
            this, &StateMachineRunner::continueArrayScan);
    m_actionTimeoutTimer.setSingleShot(true);
    connect(&m_actionTimeoutTimer, &QTimer::timeout,
            this, &StateMachineRunner::onActionTimeout);
    m_stateTimeoutTimer.setSingleShot(true);
    connect(&m_stateTimeoutTimer, &QTimer::timeout, this, [this]() {
        const StateDefinition state = m_states.value(m_currentStateId);
        if (m_running && !state.timeoutEvent.isEmpty())
            postEvent(state.timeoutEvent, {});
    });
    connect(m_actionWorker, &StateMachineActionWorker::conditionFinished,
            this, &StateMachineRunner::onConditionFinished, Qt::QueuedConnection);
    connect(m_actionWorker, &StateMachineActionWorker::actionFinished,
            this, &StateMachineRunner::onActionFinished, Qt::QueuedConnection);
    connect(m_actionWorker, &StateMachineActionWorker::functionFinished,
            this, &StateMachineRunner::onFunctionFinished, Qt::QueuedConnection);
    connect(m_actionWorker, &StateMachineActionWorker::engineError,
            this, &StateMachineRunner::errorOccurred, Qt::QueuedConnection);
    for (const auto &signal : {
             &StateMachineRunner::loadedChanged,
             &StateMachineRunner::runningChanged,
             &StateMachineRunner::currentStateChanged,
             &StateMachineRunner::faultedChanged,
             &StateMachineRunner::actionBusyChanged,
             &StateMachineRunner::cycleStateChanged}) {
        connect(this, signal, this, &StateMachineRunner::startReadyChanged);
    }
}

StateMachineRunner::~StateMachineRunner()
{
    cancelPendingActions();
    // 析构阶段不能重入事件循环：直接要求动作线程退出，有上限地等待
    m_actionWorker->detachEngine(false);
}

void StateMachineRunner::setStartEvent(const QString &event)
{
    const QString normalized = event.trimmed();
    if (m_startEvent == normalized || normalized.isEmpty())
        return;
    m_startEvent = normalized;
    emit startEventChanged();
    emit startReadyChanged();
}

void StateMachineRunner::setScriptEngine(QObject *engine)
{
    if (m_scriptEngine == engine)
        return;
    cancelPendingActions();
    disconnect(m_resultImageConnection);
    m_actionWorker->detachEngine();
    m_scriptEngine = engine;
    // 引擎随后会被移到动作线程。结果通过参数化信号以 QueuedConnection 传回主线程：
    // 信号参数由 Qt 拷贝，接收端不读引擎属性，也不与动作线程共享对象。
    if (engine) {
        m_resultImageConnection = connect(
            engine, SIGNAL(resultChanged(QString, QString)),
            this, SLOT(updateEngineResult(QString, QString)),
            Qt::QueuedConnection);
    }
    if (m_scriptEngine && !m_actionWorker->attachEngine(m_scriptEngine)) {
        setLastError(QStringLiteral("状态机后台脚本线程启动失败"));
        m_scriptEngine = nullptr;
    }
    emit scriptEngineChanged();
}

QObject *StateMachineRunner::executionController() const
{
    return m_executionController;
}

void StateMachineRunner::setExecutionController(QObject *controller)
{
    auto *execution = qobject_cast<ExecutionController *>(controller);
    if (m_executionController == execution)
        return;

    if (m_executionController)
        disconnect(m_executionController, nullptr, this, nullptr);

    m_executionController = execution;
    if (m_executionController) {
        connect(m_executionController, &ExecutionController::modeChanged,
                this, [this]() {
                    if (!m_executionController)
                        return;
                    if (m_executionController->mode() == ExecutionController::Stopped) {
                        abortCycle(QStringLiteral("执行器已停止"),
                                   QStringLiteral("EXECUTION_STOPPED"));
                        if (m_arrayScanActive) {
                            m_scanTimer.stop();
                            finishArrayScan(false, true);
                        }
                        setRunning(false);
                        return;
                    }
                    if (m_executionController->canExecute())
                        pumpEventQueue();
                });
    }
    emit executionControllerChanged();
}

void StateMachineRunner::setInspectionStore(QObject *store)
{
    if (m_inspectionStore == store)
        return;
    m_inspectionStore = store;
    emit inspectionStoreChanged();
}

void StateMachineRunner::setActionTimeoutMs(int timeoutMs)
{
    const int bounded = qMax(0, timeoutMs);
    if (m_actionTimeoutMs == bounded)
        return;
    m_actionTimeoutMs = bounded;
    emit actionTimeoutMsChanged();
}

void StateMachineRunner::setDryRun(bool dryRun)
{
    if (m_dryRun == dryRun)
        return;
    m_dryRun = dryRun;
    emit dryRunChanged();
}

void StateMachineRunner::setOperationMode(const QString &mode)
{
    const QString normalized = mode.trimmed().toLower();
    const QString value = normalized == QStringLiteral("debug")
            || normalized == QStringLiteral("sample")
            || normalized == QStringLiteral("simulation")
            ? QStringLiteral("debug") : QStringLiteral("production");
    if (m_operationMode == value)
        return;
    m_operationMode = value;
    emit operationModeChanged();
}

void StateMachineRunner::setStepMode(bool stepMode)
{
    if (m_stepMode == stepMode)
        return;
    m_stepMode = stepMode;
    m_stepWaiting = stepMode && m_running;
    emit stepModeChanged();
    emit stepWaitingChanged();
    if (!m_stepMode)
        pumpEventQueue();
}

void StateMachineRunner::step()
{
    if (!m_running || !m_stepMode)
        return;
    m_stepWaiting = false;
    emit stepWaitingChanged();
    pumpEventQueue();
    // 没有待处理事件时重新进入等待，下一个事件仍需要显式单步
    if (!m_processingEvent && m_eventQueue.isEmpty() && !m_arrayScanActive) {
        m_stepWaiting = true;
        emit stepWaitingChanged();
    }
}

void StateMachineRunner::recordStateVisit(const QString &stateId)
{
    if (stateId.isEmpty())
        return;
    m_stateVisitCounts[stateId] = m_stateVisitCounts.value(stateId).toInt() + 1;
    emit countersChanged();
}

void StateMachineRunner::scheduleStateTimeout()
{
    m_stateTimeoutTimer.stop();
    if (!m_running)
        return;
    const StateDefinition state = m_states.value(m_currentStateId);
    if (state.timeoutMs > 0 && !state.timeoutEvent.isEmpty())
        m_stateTimeoutTimer.start(state.timeoutMs);
}

QString StateMachineRunner::currentStateTitle() const
{
    return m_states.value(m_currentStateId).title;
}

bool StateMachineRunner::isWindowScriptStateDriven(int index) const
{
    if (index < 0)
        return false;
    for (const StateDefinition &state : m_states) {
        if (state.windowScriptIndex == index)
            return true;
    }
    return false;
}

QStringList StateMachineRunner::activeStates() const
{
    QStringList result;
    for (const QString &leaf : m_activeLeafIds) {
        const QStringList chain = ancestorChain(leaf);
        for (const QString &stateId : chain) {
            if (!result.contains(stateId))
                result.append(stateId);
        }
    }
    if (result.isEmpty())
        result = ancestorChain(m_currentStateId);
    return result;
}

QStringList StateMachineRunner::ancestorChain(const QString &stateId) const
{
    QStringList chain;
    QString cursor = stateId;
    QSet<QString> guard;
    while (!cursor.isEmpty() && !guard.contains(cursor)) {
        guard.insert(cursor);
        chain.prepend(cursor);
        cursor = m_parentByChild.value(cursor);
    }
    return chain;
}

QStringList StateMachineRunner::entryLeavesFor(const QString &stateId) const
{
    QSet<QString> visiting;
    const auto visit = [&](auto &&self, const QString &current) -> QStringList {
        if (visiting.contains(current))
            return {};
        visiting.insert(current);
        const QStringList children = m_childrenByParent.value(current);
        if (children.isEmpty()) {
            visiting.remove(current);
            return {current};
        }
        const StateDefinition definition = m_states.value(current);
        QStringList leaves;
        if (definition.parallel) {
            for (const QString &child : children)
                leaves.append(self(self, child));
        } else if (children.contains(definition.initialChildId)) {
            leaves = self(self, definition.initialChildId);
        } else {
            leaves = self(self, children.first());
        }
        visiting.remove(current);
        return leaves;
    };
    return visit(visit, stateId);
}

QString StateMachineRunner::combinedEntryActionForLeaves(const QStringList &leaves,
                                                         const QString &commonAncestor) const
{
    QStringList states;
    for (const QString &leaf : leaves) {
        const QStringList chain = ancestorChain(leaf);
        bool belowCommon = commonAncestor.isEmpty();
        for (const QString &stateId : chain) {
            if (!belowCommon) {
                if (stateId == commonAncestor)
                    belowCommon = true;
                continue;
            }
            if (!states.contains(stateId))
                states.append(stateId);
        }
    }
    // 祖先排在子状态之前：按树深度排序
    std::sort(states.begin(), states.end(), [this](const QString &a, const QString &b) {
        return ancestorChain(a).size() < ancestorChain(b).size();
    });
    QStringList actions;
    for (const QString &stateId : states) {
        const QString action = m_states.value(stateId).entryAction;
        if (!action.trimmed().isEmpty())
            actions.append(action);
    }
    return actions.join(QStringLiteral("\n"));
}

QString StateMachineRunner::combinedExitActionForLeaves(const QStringList &leaves,
                                                        const QStringList &targetLeaves) const
{
    QString target = targetLeaves.value(0);
    QStringList states;
    for (const QString &leaf : leaves) {
        QStringList chain = ancestorChain(leaf);
        const QString common = commonAncestor(leaf, target);
        const int commonIndex = chain.indexOf(common);
        if (commonIndex >= 0)
            chain = chain.mid(commonIndex + 1);
        for (int i = chain.size() - 1; i >= 0; --i) {
            if (!states.contains(chain.at(i)))
                states.append(chain.at(i));
        }
    }
    QStringList actions;
    for (const QString &stateId : states) {
        const QString action = m_states.value(stateId).exitAction;
        if (!action.trimmed().isEmpty())
            actions.append(action);
    }
    return actions.join(QStringLiteral("\n"));
}

void StateMachineRunner::setActiveLeaves(const QStringList &leaves)
{
    QStringList normalized;
    for (const QString &leaf : leaves) {
        if (m_states.contains(leaf) && !normalized.contains(leaf))
            normalized.append(leaf);
    }
    if (normalized.isEmpty())
        return;
    const QStringList previousLeaves = m_activeLeafIds;
    m_activeLeafIds = normalized;
    const QString primary = normalized.first();
    const bool primaryChanged = primary != m_currentStateId;
    m_currentStateId = primary;
    if (m_loaded && m_running) {
        for (const QString &leaf : normalized) {
            if (!previousLeaves.contains(leaf))
                recordStateVisit(leaf);
        }
        if (primaryChanged)
            scheduleStateTimeout();
    }
    if (primaryChanged)
        emit currentStateChanged();
    emit activeStatesChanged();
}

QString StateMachineRunner::commonAncestor(const QString &left, const QString &right) const
{
    const QStringList leftChain = ancestorChain(left);
    const QStringList rightChain = ancestorChain(right);
    QString common;
    const int count = qMin(leftChain.size(), rightChain.size());
    for (int i = 0; i < count; ++i) {
        if (leftChain.at(i) != rightChain.at(i))
            break;
        common = leftChain.at(i);
    }
    return common;
}

bool StateMachineRunner::loadDocument(const QString &json)
{
    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(json.toUtf8(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        setLastError(QStringLiteral("状态机 JSON 解析失败：%1").arg(parseError.errorString()));
        return false;
    }

    const QJsonObject root = document.object();
    QHash<QString, StateDefinition> states;
    QStringList stateOrder;
    const QJsonArray stateArray = root.value(QStringLiteral("states")).toArray();
    for (int i = 0; i < stateArray.size(); ++i) {
        const QJsonObject object = stateArray.at(i).toObject();
        StateDefinition state;
        state.id = object.value(QStringLiteral("id")).toString();
        if (state.id.isEmpty())
            continue;
        state.title = object.value(QStringLiteral("title")).toString(state.id);
        state.entryAction = object.value(QStringLiteral("entryAction")).toString();
        state.exitAction = object.value(QStringLiteral("exitAction")).toString();
        state.parentId = object.value(QStringLiteral("parentId")).toString().trimmed();
        state.initialChildId = object.value(QStringLiteral("initialChildId")).toString().trimmed();
        state.parallel = object.value(QStringLiteral("parallel")).toBool(false);
        state.timeoutMs = qMax(0, object.value(QStringLiteral("timeoutMs")).toInt(0));
        state.timeoutEvent = object.value(QStringLiteral("timeoutEvent")).toString().trimmed();
        state.windowScriptIndex =
                object.value(QStringLiteral("windowScriptIndex")).toInt(-1);
        const QString doneEvent =
                object.value(QStringLiteral("windowScriptDoneEvent")).toString().trimmed();
        state.windowScriptDoneEvent = doneEvent.isEmpty()
                ? QStringLiteral("inspected") : doneEvent;

        const QJsonObject scan = object.value(QStringLiteral("arrayScan")).toObject();
        state.scan.enabled = scan.value(QStringLiteral("enabled")).toBool(false);
        state.scan.settleMs = qMax(0, scan.value(QStringLiteral("settleMs")).toInt(150));
        state.scan.moveAction = scan.value(QStringLiteral("moveAction")).toString();
        state.scan.captureAction = scan.value(QStringLiteral("captureAction")).toString();
        state.scan.failurePolicy = normalizedFailurePolicy(
            scan.value(QStringLiteral("failurePolicy")).toString());
        state.scan.imagePrefix = scan.value(QStringLiteral("imagePrefix"))
                .toString(QStringLiteral("capture"));
        state.scan.points = scan.value(QStringLiteral("points")).toArray().toVariantList();
        state.scan.links = scan.value(QStringLiteral("links")).toArray().toVariantList();

        states.insert(state.id, state);
        stateOrder.append(state.id);
    }
    if (states.isEmpty()) {
        setLastError(QStringLiteral("状态机没有有效状态"));
        return false;
    }

    QList<TransitionDefinition> transitions;
    const QJsonArray transitionArray = root.value(QStringLiteral("transitions")).toArray();
    QSet<QString> usedTransitionIds;
    for (int i = 0; i < transitionArray.size(); ++i) {
        const QJsonObject object = transitionArray.at(i).toObject();
        TransitionDefinition transition;
        // 迁移 id 必须非空且唯一：按 id 去重，空/重复 id 会把不同迁移折叠丢弃
        QString tid = object.value(QStringLiteral("id")).toString().trimmed();
        if (tid.isEmpty())
            tid = QStringLiteral("transition_%1").arg(i + 1);
        QString uniqueId = tid;
        int suffix = 2;
        while (usedTransitionIds.contains(uniqueId))
            uniqueId = tid + QStringLiteral("_%1").arg(suffix++);
        usedTransitionIds.insert(uniqueId);
        transition.id = uniqueId;
        transition.from = object.value(QStringLiteral("from")).toString();
        transition.to = object.value(QStringLiteral("to")).toString();
        transition.event = object.value(QStringLiteral("event")).toString();
        transition.condition = object.value(QStringLiteral("condition")).toString();
        transition.action = object.value(QStringLiteral("action")).toString();
        if ((transition.from == QStringLiteral("*") || states.contains(transition.from))
                && states.contains(transition.to) && !transition.event.isEmpty()) {
            transitions.append(transition);
        }
    }

    // 建立父子关系；parent 不存在的状态按根状态处理
    QHash<QString, QString> parentByChild;
    QHash<QString, QStringList> childrenByParent;
    for (auto it = states.constBegin(); it != states.constEnd(); ++it) {
        const QString child = it.key();
        const QString parent = it.value().parentId;
        if (parent.isEmpty() || !states.contains(parent) || parent == child)
            continue;
        parentByChild.insert(child, parent);
        childrenByParent[parent].append(child);
    }
    // 父子关系必须是森林。多节点环会让入口叶/祖先遍历无法终止，
    // 在替换当前运行文档前直接拒绝。
    for (auto it = parentByChild.constBegin(); it != parentByChild.constEnd(); ++it) {
        QSet<QString> chain;
        QString cursor = it.key();
        while (!cursor.isEmpty()) {
            if (chain.contains(cursor)) {
                setLastError(QStringLiteral("状态父子关系存在循环：%1").arg(cursor));
                return false;
            }
            chain.insert(cursor);
            cursor = parentByChild.value(cursor);
        }
    }
    // 并行状态校验：多个阵列扫描只执行第一个，且同一事件不能跨多个分支，
    // 这两类配置在保存前应被阻止，直接加载 JSON 时也要拒绝。
    for (auto it = states.constBegin(); it != states.constEnd(); ++it) {
        if (!it.value().parallel)
            continue;
        const QString parallelId = it.key();
        int scanCount = 0;
        for (auto stateIt = states.constBegin(); stateIt != states.constEnd(); ++stateIt) {
            if (stateIt.key() == parallelId || !stateIt.value().scan.enabled)
                continue;
            QString cursor = stateIt.key();
            QSet<QString> guard;
            while (!cursor.isEmpty() && !guard.contains(cursor)) {
                guard.insert(cursor);
                const QString parent = parentByChild.value(cursor);
                if (parent == parallelId) {
                    ++scanCount;
                    break;
                }
                cursor = parent;
            }
        }
        if (scanCount > 1) {
            setLastError(QStringLiteral("并行状态 %1 有多个阵列扫描分支，当前不支持")
                         .arg(it.value().title.isEmpty() ? parallelId : it.value().title));
            return false;
        }

        QHash<QString, QSet<QString>> eventBranches;
        for (const TransitionDefinition &transition : std::as_const(transitions)) {
            if (transition.from == QStringLiteral("*") || transition.from == parallelId
                    || transition.from.isEmpty())
                continue;
            QString cursor = transition.from;
            QSet<QString> guard;
            QString branch;
            while (!cursor.isEmpty() && !guard.contains(cursor)) {
                guard.insert(cursor);
                const QString parent = parentByChild.value(cursor);
                if (parent == parallelId) {
                    branch = cursor;
                    break;
                }
                cursor = parent;
            }
            if (branch.isEmpty())
                continue;
            eventBranches[transition.event].insert(branch);
        }
        for (auto eventIt = eventBranches.constBegin(); eventIt != eventBranches.constEnd(); ++eventIt) {
            if (eventIt.value().size() > 1) {
                setLastError(QStringLiteral("并行状态 %1 的事件 %2 同时命中多个分支")
                             .arg(it.value().title.isEmpty() ? parallelId : it.value().title,
                                  eventIt.key()));
                return false;
            }
        }
    }

    CyclePolicy nextCyclePolicy;
    const QJsonObject cycle = root.value(QStringLiteral("cycle")).toObject();
    nextCyclePolicy.enabled =
            cycle.value(QStringLiteral("enabled")).toBool(!cycle.isEmpty());
    if (nextCyclePolicy.enabled) {
        nextCyclePolicy.startEvents = configuredStringList(
            cycle.value(QStringLiteral("startEvents")));
        if (nextCyclePolicy.startEvents.isEmpty())
            nextCyclePolicy.startEvents.append(documentStartEvent(root));
        nextCyclePolicy.inspectionCompleteEvents = configuredStringList(
            cycle.value(QStringLiteral("inspectionCompleteEvents")));
        const QStringList completedEventAlias = configuredStringList(
            cycle.value(QStringLiteral("inspectionCompletedEvents")));
        for (const QString &event : completedEventAlias) {
            if (!nextCyclePolicy.inspectionCompleteEvents.contains(event))
                nextCyclePolicy.inspectionCompleteEvents.append(event);
        }
        nextCyclePolicy.inspectionCompletedStates = configuredStringList(
            cycle.value(QStringLiteral("inspectionCompletedStates")));
        nextCyclePolicy.completeEnteredStates = configuredStringList(
            cycle.value(QStringLiteral("completeEnteredStates")));
    }

    stop();
    setFaulted(false);
    m_scanResults.clear();
    emit scanResultsChanged();
    m_states = std::move(states);
    m_stateOrder = std::move(stateOrder);
    m_parentByChild = std::move(parentByChild);
    m_childrenByParent = std::move(childrenByParent);
    m_transitions = std::move(transitions);
    m_machineName = root.value(QStringLiteral("name")).toString(QStringLiteral("主流程"));
    const bool policyChanged = m_cyclePolicy.enabled != nextCyclePolicy.enabled
            || m_cyclePolicy.startEvents != nextCyclePolicy.startEvents
            || m_cyclePolicy.inspectionCompleteEvents
                    != nextCyclePolicy.inspectionCompleteEvents
            || m_cyclePolicy.inspectionCompletedStates
                    != nextCyclePolicy.inspectionCompletedStates
            || m_cyclePolicy.completeEnteredStates
                    != nextCyclePolicy.completeEnteredStates;
    m_cyclePolicy = std::move(nextCyclePolicy);
    if (policyChanged)
        emit cyclePolicyChanged();
    const QString startEvent = documentStartEvent(root);
    if (m_startEvent != startEvent) {
        m_startEvent = startEvent;
        emit startEventChanged();
    }
    m_initialStateId = root.value(QStringLiteral("initialState")).toString();
    if (!m_states.contains(m_initialStateId))
        m_initialStateId = m_stateOrder.value(0);
    setActiveLeaves(entryLeavesFor(m_initialStateId));
    setLastError(QString());
    setLoaded(true);
    emit loadedChanged();
    return true;
}

bool StateMachineRunner::start()
{
    return startFromState(m_initialStateId);
}

bool StateMachineRunner::acceptsEvent(const QString &event) const
{
    const QString selected = event.trimmed().isEmpty()
            ? m_startEvent : event.trimmed();
    if (selected.isEmpty())
        return false;
    const QStringList leaves = m_activeLeafIds.isEmpty()
            ? QStringList{m_currentStateId} : m_activeLeafIds;
    for (const QString &leaf : leaves) {
        const QStringList chain = ancestorChain(leaf);
        for (const TransitionDefinition &transition : std::as_const(m_transitions)) {
            if (transition.event == selected
                    && (transition.from == QStringLiteral("*")
                        || chain.contains(transition.from))) {
                return true;
            }
        }
    }
    for (const TransitionDefinition &transition : std::as_const(m_transitions)) {
        if (transition.event == selected
                && transition.from == QStringLiteral("*"))
            return true;
    }
    return false;
}

bool StateMachineRunner::startReady() const
{
    if (!m_loaded || m_stopping || m_faulted || m_actionBusy
            || m_processingEvent || !m_eventQueue.isEmpty() || m_activeCycle.active)
        return false;
    if (!m_cyclePolicy.enabled)
        return !m_running;
    return acceptsEvent(m_startEvent)
            && (m_cyclePolicy.startEvents.isEmpty()
                || m_cyclePolicy.startEvents.contains(m_startEvent));
}

QVariantMap StateMachineRunner::cyclePolicy() const
{
    return {
        {QStringLiteral("enabled"), m_cyclePolicy.enabled},
        {QStringLiteral("startEvents"), m_cyclePolicy.startEvents},
        {QStringLiteral("inspectionCompleteEvents"),
         m_cyclePolicy.inspectionCompleteEvents},
        {QStringLiteral("inspectionCompletedStates"),
         m_cyclePolicy.inspectionCompletedStates},
        {QStringLiteral("completeEnteredStates"),
         m_cyclePolicy.completeEnteredStates}
    };
}

bool StateMachineRunner::requestStart(const QString &event,
                                      const QVariantMap &payload)
{
    const QString selected = event.trimmed().isEmpty()
            ? m_startEvent : event.trimmed();
    if (selected.isEmpty()) {
        setLastError(QStringLiteral("启动事件名为空"));
        return false;
    }
    if (m_faulted) {
        setLastError(QStringLiteral("状态机处于故障状态，需先确认故障"));
        return false;
    }
    if (m_activeCycle.active) {
        setLastError(QStringLiteral("当前工件尚未结算，不能启动下一件"));
        return false;
    }
    if (m_processingEvent || !m_eventQueue.isEmpty()) {
        setLastError(QStringLiteral("仍有未处理事件，不能重复启动"));
        return false;
    }
    if (m_cyclePolicy.enabled && !acceptsEvent(selected)) {
        setLastError(QStringLiteral("当前状态不接受启动事件：%1").arg(selected));
        return false;
    }
    if (!m_running && !start())
        return false;
    if (!postEvent(selected, payload)) {
        if (m_executionController)
            setLastError(m_executionController->pauseReason());
        return false;
    }
    return true;
}

bool StateMachineRunner::startFromState(const QString &stateId)
{
    if (!AuthManager::permit(QStringLiteral("run.execute"), QStringLiteral("启动状态机"))) {
        setLastError(QStringLiteral("当前用户无权启动状态机"));
        return false;
    }
    if (!m_loaded || m_states.isEmpty()) {
        setLastError(QStringLiteral("状态机尚未加载"));
        return false;
    }
    if (!m_states.contains(stateId)) {
        setLastError(QStringLiteral("恢复状态不存在：%1").arg(stateId));
        return false;
    }
    if (!m_scriptEngine || !m_actionWorker->isReady()) {
        setLastError(QStringLiteral("状态机脚本引擎未连接"));
        return false;
    }

    if (m_executionController) {
        if (m_executionController->mode() == ExecutionController::Stopped)
            m_executionController->start();
        if (!m_executionController->canExecute()
                || !m_executionController->startAllowed()) {
            QString reason = m_executionController->startBlockingReason().trimmed();
            if (reason.isEmpty())
                reason = m_executionController->pauseReason().trimmed();
            setLastError(reason.isEmpty()
                         ? QStringLiteral("执行未启动或保持条件仍有效") : reason);
            return false;
        }
    }

    cancelPendingActions();
    m_scanTimer.stop();
    setScanStage(ScanStage::Idle);
    m_scanResults.clear();
    m_scanFailed = false;
    m_processingEvent = false;
    m_eventQueue.clear();
    emit scanResultsChanged();
    setLastError(QString());
    setFaulted(false);
    const QStringList startLeaves = entryLeavesFor(stateId);
    setActiveLeaves(startLeaves);
    setRunning(true);
    m_stepWaiting = m_stepMode;
    emit stepWaitingChanged();
    ++m_cycleCount;
    emit cycleCountChanged();
    for (const QString &leaf : startLeaves)
        recordStateVisit(leaf);
    scheduleStateTimeout();
    submitEntryAction(stateId, QString(), ActionPurpose::StartEntry);
    return true;
}

bool StateMachineRunner::startFromStateWithScan(const QString &stateId, int scanIndex,
                                                const QVariantList &previousResults)
{
    m_resumeScanIndex = qMax(0, scanIndex);
    m_resumeScanResults = previousResults;
    if (!startFromState(stateId)) {
        m_resumeScanIndex = -1;
        m_resumeScanResults.clear();
        return false;
    }
    return true;
}

bool StateMachineRunner::startFromActiveLeaves(const QStringList &leaves, int scanIndex,
                                               const QVariantList &previousResults,
                                               const QString &scanPhase)
{
    if (!AuthManager::permit(QStringLiteral("run.execute"), QStringLiteral("恢复状态机"))) {
        setLastError(QStringLiteral("当前用户无权启动状态机"));
        return false;
    }
    if (!m_loaded || m_states.isEmpty()) {
        setLastError(QStringLiteral("状态机尚未加载"));
        return false;
    }
    QStringList validated;
    for (const QString &leaf : leaves) {
        if (m_states.contains(leaf) && !validated.contains(leaf))
            validated.append(leaf);
    }
    if (validated.isEmpty()) {
        setLastError(QStringLiteral("恢复的并行分支为空"));
        return false;
    }
    if (!m_scriptEngine || !m_actionWorker->isReady()) {
        setLastError(QStringLiteral("状态机脚本引擎未连接"));
        return false;
    }
    if (m_executionController) {
        if (m_executionController->mode() == ExecutionController::Stopped)
            m_executionController->start();
        if (!m_executionController->canExecute()
                || !m_executionController->startAllowed()) {
            QString reason = m_executionController->startBlockingReason().trimmed();
            if (reason.isEmpty())
                reason = m_executionController->pauseReason().trimmed();
            setLastError(reason.isEmpty()
                         ? QStringLiteral("执行未启动或保持条件仍有效") : reason);
            return false;
        }
    }
    cancelPendingActions();
    m_scanTimer.stop();
    setScanStage(ScanStage::Idle);
    m_scanResults.clear();
    m_scanFailed = false;
    m_processingEvent = false;
    m_eventQueue.clear();
    emit scanResultsChanged();
    setLastError(QString());
    setFaulted(false);
    setActiveLeaves(validated);
    setRunning(true);
    m_stepWaiting = m_stepMode;
    emit stepWaitingChanged();
    ++m_cycleCount;
    emit cycleCountChanged();
    for (const QString &leaf : validated)
        recordStateVisit(leaf);
    scheduleStateTimeout();
    m_resumeScanIndex = qMax(0, scanIndex);
    m_resumeScanResults = previousResults;
    m_resumeScanPhase = scanPhase;
    submitEntryActionForLeaves(validated, QString(), ActionPurpose::StartEntry);
    return true;
}

bool StateMachineRunner::resumeFromCurrentState()
{
    const QString stateId = m_currentStateId.isEmpty() ? m_initialStateId : m_currentStateId;
    return startFromState(stateId);
}

bool StateMachineRunner::acknowledgeFault()
{
    if (!AuthManager::permit(QStringLiteral("run.execute"), QStringLiteral("故障确认")))
        return false;
    if (m_executionController) {
        StationReadiness *readiness = m_executionController->stationReadiness();
        if (readiness
                && !readiness->canPerform(QStringLiteral("acknowledgeFault"))) {
            const QString reason =
                readiness->blockingReason(QStringLiteral("acknowledgeFault"));
            setLastError(reason.isEmpty()
                         ? QStringLiteral("尚不满足故障确认条件") : reason);
            return false;
        }
    }
    setFaulted(false);
    return true;
}

bool StateMachineRunner::postEvent(const QString &event, const QVariantMap &payload)
{
    if (!m_loaded || event.trimmed().isEmpty())
        return false;
    if (m_stopping)
        return false;
    // 故障锁存后，IO/脚本事件不能自动把设备重新拉起来，必须操作员先确认故障。
    if (m_faulted) {
        setLastError(QStringLiteral("状态机处于故障状态，需先确认故障"));
        return false;
    }
    if (!m_running && !start())
        return false;
    if (m_eventQueue.size() >= 256) {
        setLastError(QStringLiteral("待处理事件过多，已拒绝事件：%1").arg(event));
        return false;
    }
    m_eventQueue.enqueue({event, payload});
    emit startReadyChanged();
    pumpEventQueue();
    return true;
}

bool StateMachineRunner::runControlAction(const QString &purpose,
                                          const QString &action)
{
    const QString code = action.trimmed();
    if (code.isEmpty()) {
        emit controlActionFinished(purpose, true, QString());
        return true;
    }
    if (!m_actionWorker || !m_actionWorker->isReady())
        return false;
    if (m_controlRequestId != 0)
        return false;

    m_controlPurpose = purpose;
    m_controlRequestId = nextRequestId();
    QVariantMap context = machineContext(purpose, {});
    context.insert(QStringLiteral("controlPurpose"), purpose);
    m_actionWorker->runAction(m_epoch, m_controlRequestId, code, context);
    return true;
}

void StateMachineRunner::stop()
{
    m_stopping = true;
    m_resumeScanIndex = -1;
    m_resumeScanResults.clear();
    m_resumeScanPhase.clear();
    m_stepWaiting = false;
    emit stepWaitingChanged();
    m_stateTimeoutTimer.stop();
    cancelPendingActions();
    // 先置不可运行并清队列：waitForIdle 期间处理主线程事件时，pumpEventQueue/
    // postEvent 不再派发新动作，避免停止过程中重入启动停止后仍执行的动作。
    setRunning(false);
    abortCycle(QStringLiteral("运行已停止"), QStringLiteral("STOPPED"));
    m_eventQueue.clear();
    m_processingEvent = false;
    // 等脚本动作收尾（阻塞的运动/采图会响应取消，最多等 3s），
    // 避免调用方/页面随后销毁管理器时脚本线程仍在访问它们。
    if (m_actionWorker)
        m_actionWorker->waitForIdle(3000);
    cancelPendingActions();
    m_scanTimer.stop();
    setScanStage(ScanStage::Idle);
    if (m_inspectionStore) {
        QMetaObject::invokeMethod(m_inspectionStore, "setPointContext",
                                  Qt::DirectConnection, Q_ARG(QString, QString()),
                                  Q_ARG(int, -1));
    }
    if (m_arrayScanActive)
        finishArrayScan(false, true);
    if (m_executionController)
        m_executionController->stop();
    m_stopping = false;
}

void StateMachineRunner::resetToInitialState()
{
    stop();
    m_scanResults.clear();
    emit scanResultsChanged();
    if (!m_initialStateId.isEmpty())
        setActiveLeaves(entryLeavesFor(m_initialStateId));
}

void StateMachineRunner::reset()
{
    resetToInitialState();
    setFaulted(false);
    setLastError(QString());
}

void StateMachineRunner::onActionTimeout()
{
    if (!m_actionBusy || m_activeRequestId == 0)
        return;
    const QString description = m_pending.description.isEmpty()
            ? QStringLiteral("状态机动作") : m_pending.description;
    abortRun(QStringLiteral("动作执行超时（%1 ms）：%2")
             .arg(m_actionTimeoutMs).arg(description),
             QStringLiteral("ACTION_TIMEOUT"));
}

// 故障停机：停止脚本动作、清空队列并退出执行模式。与 stop() 不同，
// 这里不阻塞等待动作线程收尾，避免看门狗在动作卡死时反而卡住主线程。
void StateMachineRunner::abortRun(const QString &message, const QString &code)
{
    m_resumeScanIndex = -1;
    m_resumeScanResults.clear();
    m_resumeScanPhase.clear();
    setLastError(message);
    if (m_faultCode != code) {
        m_faultCode = code;
        emit faultCodeChanged();
    }
    appendFaultHistory(code, message);
    cancelPendingActions();
    m_eventQueue.clear();
    m_processingEvent = false;
    m_scanTimer.stop();
    setScanStage(ScanStage::Idle);
    abortCycle(message, code);
    if (m_arrayScanActive)
        finishArrayScan(false, true);
    setRunning(false);
    m_stepWaiting = false;
    emit stepWaitingChanged();
    m_stateTimeoutTimer.stop();
    setFaulted(true);
    if (m_executionController)
        m_executionController->stop();
    emit errorOccurred(message);
}

void StateMachineRunner::updateEngineResult(const QString &imageUrl,
                                            const QString &verdict)
{
    if (m_resultImageUrl != imageUrl) {
        m_resultImageUrl = imageUrl;
        emit resultImageUrlChanged();
    }
    if (m_verdict != verdict) {
        m_verdict = verdict;
        emit verdictChanged();
    }
}

void StateMachineRunner::cancelPendingActions()
{
    m_actionTimeoutTimer.stop();
    if (m_controlRequestId != 0) {
        const QString purpose = m_controlPurpose;
        m_controlRequestId = 0;
        m_controlPurpose.clear();
        emit controlActionFinished(purpose, false,
                                   QStringLiteral("控制动作已取消"));
    }
    ++m_epoch;
    m_activeRequestId = 0;
    m_actionPurpose = ActionPurpose::None;
    m_processingEvent = false;
    m_pending.resetAll();
    m_actionWorker->cancelPending(m_epoch);
    setActionBusy(false);
}

quint64 StateMachineRunner::nextRequestId()
{
    return ++m_requestSequence;
}

void StateMachineRunner::setLoaded(bool loaded)
{
    if (m_loaded == loaded)
        return;
    m_loaded = loaded;
    emit loadedChanged();
}

void StateMachineRunner::setFaulted(bool faulted)
{
    if (m_faulted == faulted)
        return;
    m_faulted = faulted;
    emit faultedChanged();
}

void StateMachineRunner::appendFaultHistory(const QString &code, const QString &message)
{
    m_faultHistory.prepend(QVariantMap{
        {QStringLiteral("time"), QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss"))},
        {QStringLiteral("code"), code},
        {QStringLiteral("message"), message},
        {QStringLiteral("state"), m_currentStateId}
    });
    while (m_faultHistory.size() > 50)
        m_faultHistory.removeLast();
    emit faultHistoryChanged();
}

void StateMachineRunner::clearFaultHistory()
{
    if (m_faultHistory.isEmpty())
        return;
    m_faultHistory.clear();
    emit faultHistoryChanged();
}

void StateMachineRunner::setRunning(bool running)
{
    if (m_running == running)
        return;
    m_running = running;
    emit runningChanged();
}

void StateMachineRunner::setCurrentState(const QString &stateId)
{
    if (m_currentStateId == stateId)
        return;
    m_currentStateId = stateId;
    if (m_loaded && m_running) {
        recordStateVisit(stateId);
        scheduleStateTimeout();
    }
    emit currentStateChanged();
    emit activeStatesChanged();
}

void StateMachineRunner::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
    if (!message.isEmpty())
        emit errorOccurred(message);
}

void StateMachineRunner::setArrayScanActive(bool active)
{
    if (m_arrayScanActive == active)
        return;
    m_arrayScanActive = active;
    emit arrayScanStateChanged();
}

QString StateMachineRunner::scanPhase() const
{
    switch (m_scanStage) {
    case ScanStage::Move: return QStringLiteral("move");
    case ScanStage::Settle: return QStringLiteral("settle");
    case ScanStage::Capture: return QStringLiteral("capture");
    default: return QStringLiteral("idle");
    }
}

void StateMachineRunner::setScanStage(ScanStage stage)
{
    if (m_scanStage == stage)
        return;
    m_scanStage = stage;
    emit scanPhaseChanged();
}

void StateMachineRunner::setActionBusy(bool busy)
{
    if (m_actionBusy == busy)
        return;
    m_actionBusy = busy;
    emit actionBusyChanged();
}

void StateMachineRunner::submitEntryAction(const QString &stateId,
                                           const QString &previousState,
                                           ActionPurpose purpose,
                                           const QString &commonAncestorState)
{
    submitEntryActionForLeaves(entryLeavesFor(stateId), previousState, purpose,
                               commonAncestorState);
}

void StateMachineRunner::scheduleWindowScriptRequest(const QString &stateId)
{
    const StateDefinition state = m_states.value(stateId);
    if (state.windowScriptIndex < 0)
        return;
    const QString doneEvent = state.windowScriptDoneEvent.isEmpty()
            ? QStringLiteral("inspected") : state.windowScriptDoneEvent;
    const bool dryRun = m_dryRun;
    // 等本次进入动作与事件处理完全退出后再通知 QML，避免同步脚本结果重入状态迁移。
    QTimer::singleShot(0, this, [this, stateId, index = state.windowScriptIndex,
                                 doneEvent, dryRun]() {
        if (!m_running || m_stopping || m_faulted
                || !m_activeLeafIds.contains(stateId))
            return;
        emit windowScriptRequested(index, doneEvent, dryRun);
    });
}

void StateMachineRunner::submitEntryActionForLeaves(const QStringList &leaves,
                                                    const QString &previousState,
                                                    ActionPurpose purpose,
                                                    const QString &commonAncestorState)
{
    if (leaves.isEmpty()) {
        setLastError(QStringLiteral("目标状态不存在"));
        abortCycle(QStringLiteral("目标状态不存在"),
                   QStringLiteral("ENTRY_UNAVAILABLE"));
        setRunning(false);
        return;
    }
    QString scanLeaf = leaves.first();
    for (const QString &leaf : leaves) {
        if (m_states.value(leaf).scan.enabled) {
            scanLeaf = leaf;
            break;
        }
    }
    m_pending.targetState = scanLeaf;
    m_pending.previousState = previousState;
    QVariantMap context = machineContext(QString(), {});
    context.insert(QStringLiteral("previousState"), previousState);
    submitAction(purpose, combinedEntryActionForLeaves(leaves, commonAncestorState),
                 context, QStringLiteral("状态进入动作"));
}

void StateMachineRunner::submitEventTransition()
{
    m_pending.candidates.clear();
    m_pending.index = 0;
    // 层次/并行状态：对每个活动叶状态从叶向父查找迁移；具体优先于通配。
    QSet<QString> seenTransitions;
    const QStringList leaves = m_activeLeafIds.isEmpty()
            ? QStringList{m_currentStateId} : m_activeLeafIds;
    for (const QString &leaf : leaves) {
        const QStringList chain = ancestorChain(leaf);
        for (int i = chain.size() - 1; i >= 0; --i) {
            const QString source = chain.at(i);
            for (const TransitionDefinition &transition : std::as_const(m_transitions)) {
                if (transition.from == source && transition.event == m_pending.event
                        && !seenTransitions.contains(transition.id)) {
                    seenTransitions.insert(transition.id);
                    m_pending.candidates.append(transition);
                }
            }
        }
    }
    for (const TransitionDefinition &transition : std::as_const(m_transitions)) {
        if (transition.from == QStringLiteral("*") && transition.event == m_pending.event
                && !seenTransitions.contains(transition.id)) {
            seenTransitions.insert(transition.id);
            m_pending.candidates.append(transition);
        }
    }
    submitNextTransitionCondition();
}

void StateMachineRunner::submitNextTransitionCondition()
{
    while (m_pending.index < m_pending.candidates.size()) {
        const TransitionDefinition transition =
            m_pending.candidates.at(m_pending.index++);
        QVariantMap context = machineContext(m_pending.event, m_pending.payload);
        context.insert(QStringLiteral("transition"), transition.id);
        m_pending.current = transition;
        m_pending.context = context;
        m_pending.targetState = transition.to;
        submitCondition(transition.condition, context);
        return;
    }

    const QString message = QStringLiteral("状态 %1 没有匹配事件 %2")
            .arg(m_currentStateId, m_pending.event);
    emit logMessage(message);
    finishPendingEvent(false, message);
}

void StateMachineRunner::submitCondition(const QString &condition,
                                         const QVariantMap &context)
{
    m_actionPurpose = ActionPurpose::TransitionCondition;
    m_activeRequestId = nextRequestId();
    setActionBusy(true);
    if (condition.trimmed().isEmpty()) {
        QTimer::singleShot(0, this, [this, requestId = m_activeRequestId]() {
            onConditionFinished(requestId, true, true, QString(), QString());
        });
        return;
    }
    if (m_actionTimeoutMs > 0)
        m_actionTimeoutTimer.start(m_actionTimeoutMs);
    m_actionWorker->evaluateCondition(m_epoch, m_activeRequestId, condition, context,
                                      m_dryRun);
}

void StateMachineRunner::submitAction(ActionPurpose purpose, const QString &action,
                                      const QVariantMap &context,
                                      const QString &description, bool resetVerdict)
{
    m_actionPurpose = purpose;
    m_pending.description = description;
    m_activeRequestId = nextRequestId();
    setActionBusy(true);
    if (action.trimmed().isEmpty()) {
        ActionResult result;
        result.ok = true;
        submitDirectActionResult(purpose, result, description);
        return;
    }
    if (m_actionTimeoutMs > 0)
        m_actionTimeoutTimer.start(m_actionTimeoutMs);
    m_actionWorker->runAction(m_epoch, m_activeRequestId, action, context, resetVerdict,
                              m_dryRun);
}

void StateMachineRunner::submitDirectActionResult(ActionPurpose purpose,
                                                  const ActionResult &result,
                                                  const QString &description)
{
    m_actionPurpose = purpose;
    m_pending.description = description;
    // 分配真实请求 id（避免 0 与 cancelPendingActions 的哨兵相等导致停止后仍投递）
    const quint64 requestId = m_activeRequestId ? m_activeRequestId : nextRequestId();
    m_activeRequestId = requestId;
    setActionBusy(true);
    QTimer::singleShot(0, this, [this, requestId, result]() {
        onActionFinished(requestId, result.ok, result.value, result.error, QString());
    });
}

void StateMachineRunner::pumpEventQueue()
{
    if (!m_running || m_stepWaiting || m_processingEvent || m_actionBusy
            || m_arrayScanActive || m_eventQueue.isEmpty()) {
        return;
    }
    if (m_executionController && !m_executionController->canExecute())
        return;

    const QueuedEvent queuedEvent = m_eventQueue.dequeue();
    m_processingEvent = true;
    m_pending.event = queuedEvent.event;
    m_pending.payload = queuedEvent.payload;
    submitEventTransition();
}

void StateMachineRunner::finishPendingEvent(bool accepted, const QString &message)
{
    const QString event = m_pending.event;
    m_processingEvent = false;
    m_pending.candidates.clear();
    m_pending.index = 0;
    emit eventProcessed(event, accepted, message);
    emit startReadyChanged();
    if (m_stepMode)
        m_stepWaiting = true;
    emit stepWaitingChanged();
    pumpEventQueue();
}

QVariantMap StateMachineRunner::cycleSnapshot(bool includeCompletion) const
{
    QVariantMap result = m_activeCycle.startPayload;
    result.insert(QStringLiteral("cycleId"), m_activeCycle.cycleId);
    result.insert(QStringLiteral("idempotencyKey"), m_activeCycle.idempotencyKey);
    result.insert(QStringLiteral("workpieceId"), m_activeCycle.workpieceId);
    result.insert(QStringLiteral("machineName"), m_machineName);
    result.insert(QStringLiteral("startEvent"), m_activeCycle.startEvent);
    result.insert(QStringLiteral("startedAtMs"), m_activeCycle.startedAtMs);
    result.insert(QStringLiteral("startedAt"),
                  QDateTime::fromMSecsSinceEpoch(m_activeCycle.startedAtMs, QTimeZone::UTC)
                      .toString(Qt::ISODate));
    result.insert(QStringLiteral("dryRun"), m_dryRun);
    result.insert(QStringLiteral("operationMode"),
                  m_dryRun ? QStringLiteral("dryRun") : m_operationMode);
    result.insert(QStringLiteral("inspectionCompleted"),
                  m_activeCycle.inspectionCompleted);
    if (!m_lastImageOrigin.isEmpty())
        result.insert(QStringLiteral("imageOrigin"), m_lastImageOrigin);
    if (!m_activeCycle.inspectionPayload.isEmpty()) {
        const QVariantMap inspection = m_activeCycle.inspectionPayload;
        if (inspection.contains(QStringLiteral("fields"))) {
            QVariantMap fields = inspection.value(QStringLiteral("fields")).toMap();
            const QVariantMap explicitFields =
                    normalizedRecordFields(result.value(QStringLiteral("fields")));
            for (auto it = explicitFields.constBegin();
                 it != explicitFields.constEnd(); ++it) {
                fields.insert(it.key(), it.value());
            }
            if (!fields.isEmpty())
                result.insert(QStringLiteral("fields"), fields);
        }
        for (auto it = inspection.constBegin(); it != inspection.constEnd(); ++it) {
            if (it.key() == QStringLiteral("fields"))
                continue;
            if (!result.contains(it.key())
                    || it.key() == QStringLiteral("ok")
                    || it.key() == QStringLiteral("verdict")
                    || it.key() == QStringLiteral("items")
                    || it.key() == QStringLiteral("resultImageUrl")) {
                result.insert(it.key(), it.value());
            }
        }
    }
    if (includeCompletion && m_activeCycle.active) {
        const qint64 completedAtMs = QDateTime::currentMSecsSinceEpoch();
        result.insert(QStringLiteral("completedAtMs"), completedAtMs);
        result.insert(QStringLiteral("completedAt"),
                      QDateTime::fromMSecsSinceEpoch(completedAtMs, QTimeZone::UTC)
                          .toString(Qt::ISODate));
        result.insert(QStringLiteral("durationMs"),
                      qMax<qint64>(0, completedAtMs - m_activeCycle.startedAtMs));
    }
    return result;
}

QVariantMap StateMachineRunner::collectInspectionPayload(
    const QVariantMap &payload) const
{
    QVariantMap result{
        {QStringLiteral("triggerState"), m_currentStateId},
        {QStringLiteral("dryRun"), m_dryRun},
        {QStringLiteral("operationMode"),
         payload.value(QStringLiteral("operationMode")).toString().isEmpty()
             ? (m_dryRun ? QStringLiteral("dryRun") : m_operationMode)
             : payload.value(QStringLiteral("operationMode")).toString()},
        {QStringLiteral("eventPayload"), payload}
    };
    QVariantList items;
    if (m_inspectionStore) {
        const QVariant value = m_inspectionStore->property("items");
        if (value.isValid())
            items = value.toList();
    }
    bool allItemsOk = !items.isEmpty();
    for (const QVariant &entry : std::as_const(items)) {
        if (!entry.toMap().value(QStringLiteral("ok")).toBool())
            allItemsOk = false;
    }

    bool hasOk = false;
    bool ok = false;
    if (payload.contains(QStringLiteral("ok"))) {
        ok = payload.value(QStringLiteral("ok")).toBool();
        hasOk = true;
    } else if (payload.contains(QStringLiteral("success"))) {
        ok = payload.value(QStringLiteral("success")).toBool();
        hasOk = true;
    }
    if (!hasOk && !items.isEmpty())
        ok = allItemsOk;
    const QString verdict = m_verdict.trimmed().isEmpty()
            ? payload.value(QStringLiteral("verdict")).toString().trimmed()
            : m_verdict.trimmed();
    if (!verdict.isEmpty() && verdict.compare(QStringLiteral("ng"),
                                             Qt::CaseInsensitive) == 0) {
        ok = false;
        hasOk = true;
    } else if (!verdict.isEmpty() && verdict.compare(QStringLiteral("ok"),
                                                    Qt::CaseInsensitive) == 0) {
        ok = true;
        hasOk = true;
    }
    if (!hasOk && m_dryRun && items.isEmpty())
        ok = true;

    result.insert(QStringLiteral("ok"), ok);
    result.insert(QStringLiteral("verdict"), verdict);
    result.insert(QStringLiteral("items"), items);
    const QString imageUrl = !m_resultImageUrl.isEmpty()
            ? m_resultImageUrl
            : payload.value(QStringLiteral("resultImageUrl")).toString();
    result.insert(QStringLiteral("resultImageUrl"), imageUrl);
    const QStringList forwardedKeys{
        QStringLiteral("originalImagePath"),
        QStringLiteral("overlayImagePath"),
        QStringLiteral("imageOrigin"),
        QStringLiteral("captureError"),
        QStringLiteral("attemptId"),
        QStringLiteral("captureSequence"),
        QStringLiteral("frameSequence"),
        QStringLiteral("triggerSequence"),
        QStringLiteral("error")
    };
    for (const QString &key : forwardedKeys) {
        if (payload.contains(key))
            result.insert(key, payload.value(key));
    }
    const QVariantMap fields = normalizedRecordFields(
                payload.value(QStringLiteral("fields")));
    if (!fields.isEmpty())
        result.insert(QStringLiteral("fields"), fields);
    if (payload.contains(QStringLiteral("width")))
        result.insert(QStringLiteral("imageWidth"), payload.value(QStringLiteral("width")));
    if (payload.contains(QStringLiteral("height")))
        result.insert(QStringLiteral("imageHeight"), payload.value(QStringLiteral("height")));
    if (!result.contains(QStringLiteral("imageOrigin"))) {
        result.insert(QStringLiteral("imageOrigin"),
                      m_dryRun ? QStringLiteral("dryRun")
                               : (!m_lastImageOrigin.isEmpty()
                                  ? m_lastImageOrigin
                                  : QStringLiteral("unknown")));
    }
    return result;
}

void StateMachineRunner::beginCycle(const QString &event,
                                    const QVariantMap &payload)
{
    if (!m_cyclePolicy.enabled || m_activeCycle.active)
        return;
    if (!m_lastImageOrigin.isEmpty()) {
        m_lastImageOrigin.clear();
        emit lastImageOriginChanged();
    }
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    m_activeCycle = ActiveCycle{};
    m_activeCycle.active = true;
    m_activeCycle.cycleId = QStringLiteral("cycle-%1-%2")
            .arg(now).arg(++m_cycleSequence);
    m_activeCycle.idempotencyKey = QStringLiteral("cycle:") + m_activeCycle.cycleId;
    m_activeCycle.startEvent = event;
    m_activeCycle.startPayload = payload;
    m_activeCycle.workpieceId =
            payload.value(QStringLiteral("workpieceId")).toString().trimmed();
    if (m_activeCycle.workpieceId.isEmpty()) {
        m_activeCycle.workpieceId =
                payload.value(QStringLiteral("serialNumber")).toString().trimmed();
    }
    if (m_activeCycle.workpieceId.isEmpty())
        m_activeCycle.workpieceId = payload.value(QStringLiteral("id")).toString().trimmed();
    m_activeCycle.startedAtMs = now;
    ++m_workpieceStartedCount;
    const QVariantMap snapshot = cycleSnapshot();
    emit cycleStateChanged();
    emit workpieceStarted(snapshot);
}

void StateMachineRunner::markInspectionCompleted(const QVariantMap &payload,
                                                 const QString &trigger)
{
    if (!m_activeCycle.active || m_activeCycle.inspectionCompleted)
        return;
    QVariantMap inspection = collectInspectionPayload(payload);
    inspection.insert(QStringLiteral("inspectionTrigger"), trigger);
    inspection.insert(QStringLiteral("inspectedAtMs"),
                      QDateTime::currentMSecsSinceEpoch());
    const QString origin = inspection.value(QStringLiteral("imageOrigin")).toString();
    if (!origin.isEmpty() && m_lastImageOrigin != origin) {
        m_lastImageOrigin = origin;
        emit lastImageOriginChanged();
    }
    m_activeCycle.inspectionPayload = inspection;
    m_activeCycle.inspectionCompleted = true;
    emit inspectionCompleted(cycleSnapshot());
}

void StateMachineRunner::finishCycle(const QVariantMap &payload,
                                     const QString &trigger)
{
    if (!m_activeCycle.active)
        return;
    markInspectionCompleted(payload, trigger);
    QVariantMap result = cycleSnapshot(true);
    result.insert(QStringLiteral("status"), QStringLiteral("completed"));
    result.insert(QStringLiteral("completed"), true);
    result.insert(QStringLiteral("completionTrigger"), trigger);
    result.insert(QStringLiteral("completionPayload"), payload);
    m_activeCycle = ActiveCycle{};
    ++m_workpieceCompletedCount;
    emit cycleStateChanged();
    emit workpieceFinished(result);
}

void StateMachineRunner::abortCycle(const QString &reason, const QString &code)
{
    if (!m_activeCycle.active)
        return;
    const qint64 abortedAtMs = QDateTime::currentMSecsSinceEpoch();
    QVariantMap result = cycleSnapshot();
    result.insert(QStringLiteral("status"), QStringLiteral("aborted"));
    result.insert(QStringLiteral("aborted"), true);
    result.insert(QStringLiteral("ok"), false);
    result.insert(QStringLiteral("reason"), reason);
    result.insert(QStringLiteral("code"), code);
    result.insert(QStringLiteral("abortedAtMs"), abortedAtMs);
    result.insert(QStringLiteral("abortedAt"),
                  QDateTime::fromMSecsSinceEpoch(abortedAtMs, QTimeZone::UTC)
                      .toString(Qt::ISODate));
    result.insert(QStringLiteral("durationMs"),
                  qMax<qint64>(0, abortedAtMs - m_activeCycle.startedAtMs));
    m_activeCycle = ActiveCycle{};
    ++m_workpieceAbortedCount;
    emit cycleStateChanged();
    emit workpieceAborted(result);
}

StateMachineRunner::ActionResult StateMachineRunner::actionResult(
    bool invoked, const QVariant &value, const QString &error) const
{
    ActionResult result;
    result.ok = invoked && error.isEmpty();
    result.value = value;
    result.error = error;
    if (!result.ok && result.error.isEmpty())
        result.error = QStringLiteral("脚本执行失败");
    return result;
}

void StateMachineRunner::onConditionFinished(quint64 requestId, bool invoked,
                                             bool result, const QString &error,
                                             const QString &/*verdict*/)
{
    if (requestId != m_activeRequestId
            || m_actionPurpose != ActionPurpose::TransitionCondition) {
        return;
    }
    m_activeRequestId = 0;
    m_actionPurpose = ActionPurpose::None;
    m_actionTimeoutTimer.stop();
    setActionBusy(false);

    if (!invoked) {
        setLastError(QStringLiteral("转换条件执行失败：%1")
                     .arg(error.isEmpty() ? QStringLiteral("脚本执行失败") : error));
        submitNextTransitionCondition();
        return;
    }
    if (!result) {
        submitNextTransitionCondition();
        return;
    }

    m_pending.previousState = m_currentStateId;
    m_pending.targetLeaves = entryLeavesFor(m_pending.current.to);
    m_pending.affectedLeaves.clear();
    for (const QString &leaf : m_activeLeafIds) {
        if (m_pending.current.from == QStringLiteral("*")
                || ancestorChain(leaf).contains(m_pending.current.from))
            m_pending.affectedLeaves.append(leaf);
    }
    if (m_pending.affectedLeaves.isEmpty())
        m_pending.affectedLeaves = QStringList{m_currentStateId};
    submitAction(ActionPurpose::TransitionExit,
                 combinedExitActionForLeaves(m_pending.affectedLeaves,
                                             m_pending.targetLeaves),
                 m_pending.context, QStringLiteral("状态退出动作"));
}

void StateMachineRunner::onActionFinished(quint64 requestId, bool invoked,
                                          const QVariant &value,
                                          const QString &error,
                                          const QString &verdict)
{
    if (requestId != 0 && requestId == m_controlRequestId) {
        const QString purpose = m_controlPurpose;
        m_controlRequestId = 0;
        m_controlPurpose.clear();
        ActionResult result = actionResult(invoked, value, error);
        emit controlActionFinished(purpose, result.ok,
                                   result.ok ? QString() : result.error);
        return;
    }
    if (requestId == 0 || requestId != m_activeRequestId)
        return;

    const ActionPurpose purpose = m_actionPurpose;
    const QString description = m_pending.description;
    ActionResult result = actionResult(invoked, value, error);
    m_activeRequestId = 0;
    m_actionPurpose = ActionPurpose::None;
    m_actionTimeoutTimer.stop();
    setActionBusy(false);

    if (result.ok && result.value.metaType().id() == QMetaType::Bool
            && !result.value.toBool()) {
        result.ok = false;
        result.error = QStringLiteral("返回 false");
    }
    const QVariantMap structuredResult = result.value.toMap();
    if (result.ok && result.value.isValid() && !structuredResult.isEmpty()
            && structuredResult.contains(QStringLiteral("ok"))
            && !structuredResult.value(QStringLiteral("ok")).toBool()) {
        result.ok = false;
        result.error = structuredResult.value(QStringLiteral("error")).toString();
        if (result.error.isEmpty())
            result.error = structuredResult.value(QStringLiteral("message")).toString();
        if (result.error.isEmpty())
            result.error = QStringLiteral("动作返回失败");
    }
    if (!result.ok) {
        const QString message = QStringLiteral("%1失败：%2")
                .arg(description, result.error);
        if (purpose == ActionPurpose::StartEntry) {
            abortRun(message, QStringLiteral("ENTRY_ACTION_FAILED"));
            return;
        }
        if (purpose == ActionPurpose::PointMove || purpose == ActionPurpose::PointCapture) {
            setLastError(message);
            recordPointFailure(m_pending.point,
                               purpose == ActionPurpose::PointMove
                               ? QStringLiteral("move") : QStringLiteral("capture"),
                               result.error);
            applyFailurePolicy(m_pending.point);
            return;
        }
        if (purpose == ActionPurpose::TransitionEntry) {
            // 进入动作失败时不能把设备留在“已进入目标状态”的假象里：
            // 回滚到迁移前状态并按故障停机。
            if (!m_pending.previousLeaves.isEmpty())
                setActiveLeaves(m_pending.previousLeaves);
            else if (!m_pending.previousState.isEmpty())
                setCurrentState(m_pending.previousState);
            abortRun(message, QStringLiteral("ENTRY_ACTION_FAILED"));
            return;
        }
        setLastError(message);
        finishPendingEvent(false, message);
        return;
    }

    switch (purpose) {
    case ActionPurpose::StartEntry: {
        const StateDefinition state = m_states.value(m_pending.targetState);
        if (state.scan.enabled) {
            m_activeScan = state.scan;
            startArrayScan();
        }
        scheduleWindowScriptRequest(m_pending.targetState);
        pumpEventQueue();
        break;
    }
    case ActionPurpose::TransitionExit:
        submitAction(ActionPurpose::TransitionAction, m_pending.current.action,
                     m_pending.context, QStringLiteral("转换动作"));
        break;
    case ActionPurpose::TransitionAction: {
        beginCycle(m_pending.event, m_pending.payload);
        if (m_cyclePolicy.inspectionCompleteEvents.contains(m_pending.event))
            markInspectionCompleted(m_pending.payload, m_pending.event);
        const QStringList targetLeaves = m_pending.targetLeaves.isEmpty()
                ? entryLeavesFor(m_pending.current.to) : m_pending.targetLeaves;
        QStringList nextLeaves;
        for (const QString &leaf : m_activeLeafIds) {
            if (!m_pending.affectedLeaves.contains(leaf))
                nextLeaves.append(leaf);
        }
        for (const QString &leaf : targetLeaves) {
            if (!nextLeaves.contains(leaf))
                nextLeaves.append(leaf);
        }
        const QString common = commonAncestor(
                    m_pending.affectedLeaves.value(0, m_currentStateId),
                    targetLeaves.value(0, m_currentStateId));
        m_pending.previousLeaves = m_activeLeafIds;
        setActiveLeaves(nextLeaves);
        emit transitionTriggered(m_pending.previousState, m_pending.current.to,
                                 m_pending.event);
        submitEntryAction(m_pending.current.to, m_pending.previousState,
                          ActionPurpose::TransitionEntry, common);
        break;
    }
    case ActionPurpose::TransitionEntry: {
        const StateDefinition state = m_states.value(m_pending.targetState);
        if (state.scan.enabled) {
            m_activeScan = state.scan;
            startArrayScan();
        }
        scheduleWindowScriptRequest(m_pending.targetState);
        if (m_cyclePolicy.inspectionCompletedStates.contains(m_pending.targetState))
            markInspectionCompleted(m_pending.payload, m_pending.targetState);
        if (m_cyclePolicy.completeEnteredStates.contains(m_pending.targetState))
            finishCycle(m_pending.payload, m_pending.targetState);
        finishPendingEvent(true, QString());
        break;
    }
    case ActionPurpose::PointMove: {
        bool moveOk = result.ok;
        const QVariantMap moveMap = result.value.toMap();
        if (moveOk && result.value.isValid() && !moveMap.isEmpty()
                && moveMap.contains(QStringLiteral("ok"))) {
            moveOk = moveMap.value(QStringLiteral("ok")).toBool();
        }
        if (!moveOk) {
            const QString moveError = result.error.isEmpty()
                    ? QStringLiteral("移动动作返回失败") : result.error;
            recordPointFailure(m_pending.point, QStringLiteral("move"), moveError);
            applyFailurePolicy(m_pending.point);
            break;
        }
        setScanStage(ScanStage::Settle);
        m_scanTimer.start(m_activeScan.settleMs);
        break;
    }
    case ActionPurpose::PointCapture: {
        bool pointOk = true;
        const QVariantMap captureMap = result.value.toMap();
        if (result.value.isValid() && !captureMap.isEmpty()
                && captureMap.contains(QStringLiteral("ok"))) {
            pointOk = captureMap.value(QStringLiteral("ok")).toBool();
        } else if (result.value.metaType().id() == QMetaType::Bool) {
            pointOk = result.value.toBool();
        }
        if (!m_dryRun && verdict.compare(QStringLiteral("ng"), Qt::CaseInsensitive) == 0)
            pointOk = false;

        const QVariantMap point = m_pending.point;
        QVariantList pointItems;
        if (m_inspectionStore) {
            QMetaObject::invokeMethod(m_inspectionStore, "itemsForPoint",
                                      Qt::DirectConnection,
                                      Q_RETURN_ARG(QVariantList, pointItems),
                                      Q_ARG(QString, point.value(QStringLiteral("id")).toString()),
                                      Q_ARG(int, m_scanIndex));
        }
        QVariantMap pointResult{
            {QStringLiteral("id"), point.value(QStringLiteral("id"))},
            {QStringLiteral("x"), point.value(QStringLiteral("x"))},
            {QStringLiteral("y"), point.value(QStringLiteral("y"))},
            {QStringLiteral("z"), point.value(QStringLiteral("z"))},
            {QStringLiteral("index"), m_scanIndex},
            {QStringLiteral("ok"), pointOk},
            {QStringLiteral("verdict"), verdict},
            {QStringLiteral("value"), result.value},
            {QStringLiteral("error"), result.error},
            {QStringLiteral("imagePath"), captureMap.value(QStringLiteral("imagePath"))},
            {QStringLiteral("imageWidth"), captureMap.value(QStringLiteral("width"))},
            {QStringLiteral("imageHeight"), captureMap.value(QStringLiteral("height"))}
        };
        pointResult.insert(QStringLiteral("items"), pointItems);
        m_scanResults.append(pointResult);
        m_scanFailed = m_scanFailed || !pointOk;
        emit scanResultsChanged();
        emit arrayPointCompleted(pointResult);

        ++m_scanIndex;
        emit arrayScanStateChanged();
        setScanStage(ScanStage::Move);
        if (!pointOk) {
            applyFailurePolicy(point);
            return;
        }
        m_scanTimer.start(0);
        break;
    }
    case ActionPurpose::None:
    case ActionPurpose::TransitionCondition:
        break;
    }
}

void StateMachineRunner::onFunctionFinished(quint64 /*requestId*/, bool invoked,
                                            const QString &error)
{
    if (!invoked && !error.isEmpty())
        emit logMessage(QStringLiteral("状态机结果回写失败：%1").arg(error));
}

QVariantMap StateMachineRunner::machineContext(const QString &event,
                                               const QVariantMap &payload) const
{
    QVariantMap context{
        {QStringLiteral("machineName"), m_machineName},
        {QStringLiteral("state"), m_currentStateId},
        {QStringLiteral("cycleCount"), m_cycleCount},
        {QStringLiteral("visitCount"), m_stateVisitCounts.value(m_currentStateId)},
        {QStringLiteral("dryRun"), m_dryRun},
        {QStringLiteral("stateTitle"), currentStateTitle()},
        {QStringLiteral("event"), event},
        {QStringLiteral("payload"), payload}
    };
    for (auto it = payload.constBegin(); it != payload.constEnd(); ++it) {
        if (!context.contains(it.key()))
            context.insert(it.key(), it.value());
    }
    return context;
}

QVariantMap StateMachineRunner::pointContext(const QVariantMap &point) const
{
    QVariantMap context = machineContext(QStringLiteral("arrayPoint"), point);
    context.insert(QStringLiteral("point"), point);
    context.insert(QStringLiteral("pointIndex"), m_scanIndex);
    context.insert(QStringLiteral("pointCount"), m_scanQueue.size());
    context.insert(QStringLiteral("imagePrefix"), m_activeScan.imagePrefix);
    return context;
}

QVariantList StateMachineRunner::orderedPoints(const ScanConfig &config) const
{
    QHash<QString, QVariantMap> pointById;
    QStringList pointOrder;
    for (const QVariant &value : config.points) {
        QVariantMap point = value.toMap();
        QString id = point.value(QStringLiteral("id")).toString();
        if (id.isEmpty())
            id = QStringLiteral("P%1").arg(pointOrder.size() + 1);
        point.insert(QStringLiteral("id"), id);
        pointById.insert(id, point);
        pointOrder.append(id);
    }

    QHash<QString, QString> next;
    QSet<QString> incoming;
    for (const QVariant &value : config.links) {
        const QVariantMap link = value.toMap();
        const QString from = link.value(QStringLiteral("from"),
                                        link.value(QStringLiteral("fromId"))).toString();
        const QString to = link.value(QStringLiteral("to"),
                                      link.value(QStringLiteral("toId"))).toString();
        if (next.contains(from) || !pointById.contains(from) || !pointById.contains(to))
            continue;
        next.insert(from, to);
        incoming.insert(to);
    }

    QVariantList result;
    QSet<QString> visited;
    auto appendChain = [&](const QString &start) {
        QString current = start;
        while (!current.isEmpty() && !visited.contains(current)) {
            visited.insert(current);
            if (pointById.contains(current))
                result.append(pointById.value(current));
            current = next.value(current);
        }
    };

    for (const QString &id : std::as_const(pointOrder)) {
        if (!incoming.contains(id) && next.contains(id))
            appendChain(id);
    }
    for (const QString &id : std::as_const(pointOrder)) {
        if (!visited.contains(id))
            appendChain(id);
    }
    return result;
}

void StateMachineRunner::startArrayScan()
{
    m_scanQueue = orderedPoints(m_activeScan);
    m_scanResults.clear();
    m_scanIndex = 0;
    if (m_resumeScanIndex > 0 && m_resumeScanIndex < m_scanQueue.size()) {
        m_scanResults = m_resumeScanResults;
        m_scanIndex = m_resumeScanIndex;
        for (const QVariant &result : std::as_const(m_scanResults)) {
            if (!result.toMap().value(QStringLiteral("ok")).toBool())
                m_scanFailed = true;
        }
        emit logMessage(QStringLiteral("从阵列点位 %1/%2 恢复扫描")
                        .arg(m_scanIndex + 1).arg(m_scanQueue.size()));
    } else {
        m_scanFailed = false;
    }
    m_resumeScanIndex = -1;
    m_resumeScanResults.clear();
    setScanStage(ScanStage::Move);
    emit scanResultsChanged();
    emit arrayScanStateChanged();

    if (m_scanQueue.isEmpty()) {
        setLastError(QStringLiteral("阵列扫描没有点位"));
        finishArrayScan(false, true);
        return;
    }
    setArrayScanActive(true);
    emit arrayScanStarted(m_scanQueue.size());
    emit logMessage(QStringLiteral("开始阵列扫描，共 %1 个点位").arg(m_scanQueue.size()));
    const QString resumePhase = m_resumeScanPhase;
    m_resumeScanPhase.clear();
    if (m_scanIndex < m_scanQueue.size()
            && (resumePhase == QStringLiteral("capture") || resumePhase == QStringLiteral("settle"))) {
        m_pending.point = m_scanQueue.at(m_scanIndex).toMap();
        if (resumePhase == QStringLiteral("settle")) {
            setScanStage(ScanStage::Settle);
            m_scanTimer.start(m_activeScan.settleMs);
        } else {
            setScanStage(ScanStage::Capture);
            const quint64 epoch = m_epoch;
            QTimer::singleShot(0, this, [this, epoch]() {
                // 停止/取消可能落在投递与回调之间，需校验 epoch 与运行态
                if (epoch != m_epoch || !m_running)
                    return;
                submitPointCapture();
            });
        }
        return;
    }
    m_scanTimer.start(0);
}
void StateMachineRunner::continueArrayScan()
{
    if (m_scanStage == ScanStage::Idle || m_actionBusy)
        return;
    if (m_executionController) {
        if (m_executionController->mode() == ExecutionController::Stopped) {
            finishArrayScan(false, true);
            return;
        }
        if (m_executionController->mode() == ExecutionController::Pausing
                || m_executionController->mode() == ExecutionController::Paused) {
            m_scanTimer.start(50);
            return;
        }
    }
    if (m_scanIndex >= m_scanQueue.size()) {
        finishArrayScan(!m_scanFailed, false);
        return;
    }

    const QVariantMap point = m_scanQueue.at(m_scanIndex).toMap();
    if (m_scanStage == ScanStage::Move) {
        m_pending.point = point;
        emit arrayPointStarted(point);
        submitPointMove();
        return;
    }

    m_pending.point = point;
    if (m_scanStage == ScanStage::Settle)
        setScanStage(ScanStage::Capture);
    submitPointCapture();
}

void StateMachineRunner::submitPointMove()
{
    const QVariantMap context = pointContext(m_pending.point);
    submitAction(ActionPurpose::PointMove, m_activeScan.moveAction, context,
                 QStringLiteral("阵列移动动作"));
}

void StateMachineRunner::submitPointCapture()
{
    if (m_inspectionStore) {
        QMetaObject::invokeMethod(m_inspectionStore, "setPointContext",
                                  Qt::DirectConnection,
                                  Q_ARG(QString, m_pending.point.value(QStringLiteral("id")).toString()),
                                  Q_ARG(int, m_scanIndex));
    }
    if (m_dryRun) {
        ActionResult result;
        result.ok = true;
        result.value = QVariantMap{{QStringLiteral("dryRun"), true},
                                   {QStringLiteral("skipped"), true}};
        submitDirectActionResult(ActionPurpose::PointCapture, result,
                                 QStringLiteral("阵列拍照动作"));
        return;
    }
    if (m_activeScan.captureAction.trimmed().isEmpty()) {
        ActionResult result;
        result.ok = false;
        result.error = QStringLiteral("阵列拍照动作未配置");
        submitDirectActionResult(ActionPurpose::PointCapture, result,
                                 QStringLiteral("阵列拍照动作"));
        return;
    }
    const QVariantMap context = pointContext(m_pending.point);
    submitAction(ActionPurpose::PointCapture, m_activeScan.captureAction, context,
                 QStringLiteral("阵列拍照动作"), true);
}

void StateMachineRunner::finishArrayScan(bool success, bool aborted)
{
    if (m_scanStage == ScanStage::Idle && !m_arrayScanActive)
        return;
    m_scanTimer.stop();
    setScanStage(ScanStage::Idle);
    setArrayScanActive(false);
    if (m_inspectionStore) {
        QMetaObject::invokeMethod(m_inspectionStore, "setPointContext",
                                  Qt::DirectConnection, Q_ARG(QString, QString()),
                                  Q_ARG(int, -1));
    }
    const QVariantList results = m_scanResults;
    if (m_scriptEngine && m_actionWorker->isReady()) {
        const QVariantList resultArguments{
            QStringLiteral("arrayScan.results"), results
        };
        m_actionWorker->invokeFunction(m_epoch, nextRequestId(),
                                       QStringLiteral("setResult"), resultArguments);
    }
    emit arrayScanFinished(results, success, aborted);
    emit logMessage(aborted
                    ? QStringLiteral("阵列扫描已中止")
                    : QStringLiteral("阵列扫描完成，%1 个点位，%2")
                      .arg(results.size())
                      .arg(success ? QStringLiteral("全部通过") : QStringLiteral("存在失败")));
    if (!aborted && m_running) {
        const quint64 epoch = m_epoch;
        QTimer::singleShot(0, this, [this, results, success, epoch]() {
            if (!m_running || epoch != m_epoch)
                return;
            postEvent(QStringLiteral("arrayScan.completed"), QVariantMap{
                {QStringLiteral("results"), results},
                {QStringLiteral("success"), success}
            });
        });
    }
}

void StateMachineRunner::recordPointFailure(const QVariantMap &point,
                                            const QString &phase,
                                            const QString &error)
{
    QVariantMap result{
        {QStringLiteral("id"), point.value(QStringLiteral("id"))},
        {QStringLiteral("x"), point.value(QStringLiteral("x"))},
        {QStringLiteral("y"), point.value(QStringLiteral("y"))},
        {QStringLiteral("z"), point.value(QStringLiteral("z"))},
        {QStringLiteral("index"), m_scanIndex},
        {QStringLiteral("ok"), false},
        {QStringLiteral("phase"), phase},
        {QStringLiteral("error"), error}
    };
    m_scanResults.append(result);
    m_scanFailed = true;
    ++m_scanIndex;
    emit scanResultsChanged();
    emit arrayPointCompleted(result);
    setLastError(QStringLiteral("点位 %1 %2失败：%3")
                 .arg(point.value(QStringLiteral("id")).toString(),
                      phase, error));
}

void StateMachineRunner::applyFailurePolicy(const QVariantMap &point)
{
    setScanStage(ScanStage::Move);
    if (m_activeScan.failurePolicy == QStringLiteral("pause")) {
        if (m_executionController) {
            m_executionController->requestPause(
                QStringLiteral("点位 %1 检测失败")
                .arg(point.value(QStringLiteral("id")).toString()));
        }
        m_scanTimer.start(50);
        return;
    }
    if (m_activeScan.failurePolicy == QStringLiteral("stop")) {
        abortRun(QStringLiteral("点位 %1 检测失败，阵列扫描已停止")
                 .arg(point.value(QStringLiteral("id")).toString()),
                 QStringLiteral("SCAN_STOPPED"));
        return;
    }
    m_scanTimer.start(0);
}
