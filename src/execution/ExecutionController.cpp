#include "ExecutionController.h"

#include "StationReadiness.h"
#include "auth/AuthManager.h"

#include <QDeadlineTimer>
#include <QEventLoop>
#include <QTimer>

namespace {
const QString kEmergencyStopReason = QStringLiteral("急停锁存中，请先确认安全并复位");
}

ExecutionController::ExecutionController(QObject *parent)
    : QObject(parent)
{
}

QObject *ExecutionController::stationReadinessObject() const
{
    return m_stationReadiness.data();
}

StationReadiness *ExecutionController::stationReadiness() const
{
    return qobject_cast<StationReadiness *>(m_stationReadiness.data());
}

void ExecutionController::setStationReadiness(QObject *readiness)
{
    auto *typed = qobject_cast<StationReadiness *>(readiness);
    if (m_stationReadiness == typed)
        return;
    m_stationReadiness = typed;
    emit stationReadinessChanged();
}

QString ExecutionController::modeText() const
{
    switch (m_mode) {
    case Stopped:
        return QStringLiteral("已停止");
    case Running:
        return QStringLiteral("运行");
    case Pausing:
        return QStringLiteral("暂停中");
    case Paused:
        return QStringLiteral("已暂停");
    case Resuming:
        return QStringLiteral("恢复中");
    }
    return QString();
}

bool ExecutionController::canExecute() const
{
    return !m_emergencyStopActive
            && m_currentAction.isEmpty()
            && (m_mode == Running || m_mode == Resuming);
}

bool ExecutionController::startAllowed() const
{
    if (m_emergencyStopActive)
        return false;
    StationReadiness *readiness = stationReadiness();
    if (readiness && !readiness->canPerform(QStringLiteral("start")))
        return false;
    return !m_holdActive;
}

QString ExecutionController::startBlockingReason() const
{
    if (m_emergencyStopActive)
        return kEmergencyStopReason;
    StationReadiness *readiness = stationReadiness();
    if (readiness && !readiness->canPerform(QStringLiteral("start"))) {
        const QString reason = readiness->blockingReason(QStringLiteral("start"));
        return reason.isEmpty() ? QStringLiteral("设备未满足开工资格") : reason;
    }
    if (m_holdActive)
        return QStringLiteral("保持条件有效，禁止启动");
    return {};
}

void ExecutionController::setHoldActive(bool active)
{
    if (m_holdActive == active)
        return;

    m_holdActive = active;
    emit holdActiveChanged();

    if (active) {
        m_holdPauseActive = true;
        requestPauseInternal(QStringLiteral("保持条件有效"), true);
        return;
    }

    if (m_holdPauseActive) {
        m_holdPauseActive = false;
        if (m_autoResumeOnHoldClear
                && !m_manualPauseActive
                && (m_mode == Pausing || m_mode == Paused)) {
            requestResume();
        }
    }
}

void ExecutionController::setAutoResumeOnHoldClear(bool enabled)
{
    if (m_autoResumeOnHoldClear == enabled)
        return;
    m_autoResumeOnHoldClear = enabled;
    emit autoResumeOnHoldClearChanged();
}

void ExecutionController::start()
{
    if (m_emergencyStopActive) {
        setPauseReason(kEmergencyStopReason);
        emit actionRejected(QStringLiteral("start"), kEmergencyStopReason);
        return;
    }
    if (!AuthManager::permit(QStringLiteral("run.execute"), QStringLiteral("启动执行"))) {
        setPauseReason(QStringLiteral("当前用户无权启动执行"));
        emit actionRejected(QStringLiteral("start"), pauseReason());
        return;
    }
    StationReadiness *readiness = stationReadiness();
    if (readiness && !readiness->canPerform(QStringLiteral("start"))) {
        const QString reason = readiness->blockingReason(QStringLiteral("start"));
        const QString message = reason.isEmpty()
                ? QStringLiteral("设备未满足开工资格") : reason;
        setPauseReason(message);
        emit actionRejected(QStringLiteral("start"), message);
        return;
    }
    if (m_holdActive) {
        setPauseReason(QStringLiteral("保持条件有效，禁止启动"));
        // 仅当此前确实在运行/暂停时才标记 hold 暂停；从 Stopped 被拒的启动不能
        // 留下 holdPauseActive，否则 hold 解除后 autoResume 会自动把机器带入 Running。
        if (m_mode != Stopped) {
            m_holdPauseActive = true;
            setMode(Paused);
        }
        emit actionRejected(QStringLiteral("start"), pauseReason());
        return;
    }

    if (m_mode == Stopped)
        setMode(Running);

    m_holdPauseActive = false;
    m_manualPauseActive = false;
}

void ExecutionController::requestPause(const QString &reason)
{
    requestPauseInternal(reason.isEmpty()
                         ? QStringLiteral("操作员暂停") : reason,
                         false);
}

void ExecutionController::requestPauseInternal(const QString &reason, bool fromHold)
{
    if (m_mode == Stopped)
        return;

    if (fromHold) {
        m_holdPauseActive = true;
        if (m_manualPauseActive)
            return;
    } else {
        m_manualPauseActive = true;
    }

    m_resumeAfterAction = false;
    setPauseReason(reason);
    setMode(m_currentAction.isEmpty() ? Paused : Pausing);
}

void ExecutionController::setResumeGuard(const QString &reason)
{
    if (m_resumeBlockedReason == reason)
        return;
    m_resumeBlockedReason = reason;
    emit resumeBlockedReasonChanged();
}

void ExecutionController::clearResumeGuard()
{
    setResumeGuard(QString());
}

void ExecutionController::requestResume()
{
    if (m_emergencyStopActive) {
        setPauseReason(kEmergencyStopReason);
        emit actionRejected(QStringLiteral("resume"), kEmergencyStopReason);
        return;
    }
    if (!AuthManager::permit(QStringLiteral("run.execute"), QStringLiteral("继续执行"))) {
        setPauseReason(QStringLiteral("当前用户无权继续执行"));
        emit actionRejected(QStringLiteral("resume"), pauseReason());
        return;
    }
    StationReadiness *readiness = stationReadiness();
    if (readiness && !readiness->canPerform(QStringLiteral("resume"))) {
        const QString reason = readiness->blockingReason(QStringLiteral("resume"));
        const QString message = reason.isEmpty()
                ? QStringLiteral("设备未满足继续执行资格") : reason;
        setPauseReason(message);
        emit actionRejected(QStringLiteral("resume"), message);
        return;
    }
    if (!m_resumeBlockedReason.isEmpty()) {
        setPauseReason(m_resumeBlockedReason);
        emit actionRejected(QStringLiteral("resume"), m_resumeBlockedReason);
        return;
    }
    if (m_mode != Pausing && m_mode != Paused)
        return;

    m_manualPauseActive = false;
    if (m_holdActive) {
        m_holdPauseActive = true;
        setPauseReason(QStringLiteral("保持条件仍有效，不能恢复"));
        return;
    }

    setPauseReason(QString());
    m_holdPauseActive = false;
    if (!m_currentAction.isEmpty() && m_mode == Pausing) {
        m_resumeAfterAction = true;
        setMode(Resuming);
        return;
    }

    m_resumeAfterAction = false;
    setMode(Resuming);
    setMode(Running);
}

void ExecutionController::stop()
{
    m_holdPauseActive = false;
    m_manualPauseActive = false;
    m_resumeAfterAction = false;
    setPauseReason(QString());
    if (!m_currentAction.isEmpty()) {
        m_currentAction.clear();
        emit currentActionChanged();
        emit executionStateChanged();
    }
    setMode(Stopped);
}

void ExecutionController::latchEmergencyStop()
{
    if (!m_emergencyStopActive) {
        m_emergencyStopActive = true;
        emit emergencyStopActiveChanged();
        emit executionStateChanged();
    }
    stop();
    setPauseReason(kEmergencyStopReason);
}

void ExecutionController::clearEmergencyStop()
{
    if (!m_emergencyStopActive)
        return;
    StationReadiness *readiness = stationReadiness();
    if (readiness && !readiness->canPerform(QStringLiteral("resetEmergency"))) {
        const QString reason =
            readiness->blockingReason(QStringLiteral("resetEmergency"));
        const QString message = reason.isEmpty()
                ? QStringLiteral("尚不满足急停复位条件") : reason;
        setPauseReason(message);
        emit actionRejected(QStringLiteral("clearEmergencyStop"), message);
        return;
    }
    m_emergencyStopActive = false;
    emit emergencyStopActiveChanged();
    emit executionStateChanged();
    if (m_pauseReason == kEmergencyStopReason)
        setPauseReason(QString());
}

bool ExecutionController::beginAction(const QString &actionName)
{
    if (!AuthManager::permit(QStringLiteral("run.execute"),
                             QStringLiteral("执行设备动作：%1").arg(actionName))) {
        return false;
    }
    if (!canExecute() || actionName.isEmpty())
        return false;

    m_currentAction = actionName;
    emit currentActionChanged();
    emit executionStateChanged();
    return true;
}

void ExecutionController::completeAction()
{
    if (m_currentAction.isEmpty())
        return;

    m_currentAction.clear();
    emit currentActionChanged();
    emit executionStateChanged();

    if (m_resumeAfterAction) {
        m_resumeAfterAction = false;
        setMode(Running);
    } else if (m_mode == Pausing) {
        setMode(Paused);
    }
}

bool ExecutionController::waitForExecute(int timeoutMs)
{
    if (canExecute())
        return true;
    if (m_mode == Stopped)
        return false;

    QDeadlineTimer deadline(QDeadlineTimer::Forever);
    if (timeoutMs >= 0)
        deadline = QDeadlineTimer(timeoutMs, Qt::PreciseTimer);
    while (!canExecute()) {
        if (m_mode == Stopped)
            return false;
        if (timeoutMs >= 0 && deadline.hasExpired())
            return false;

        QEventLoop loop;
        QTimer timer;
        timer.setSingleShot(true);
        connect(this, &ExecutionController::modeChanged,
                &loop, &QEventLoop::quit);
        connect(&timer, &QTimer::timeout, &loop, &QEventLoop::quit);
        const qint64 remaining = deadline.remainingTime();
        timer.start(timeoutMs < 0 ? 100 : static_cast<int>(qMax<qint64>(1, remaining)));
        loop.exec();
    }
    return true;
}

void ExecutionController::setMode(Mode mode)
{
    if (m_mode == mode)
        return;
    m_mode = mode;
    emit modeChanged();
    emit executionStateChanged();
}

void ExecutionController::setPauseReason(const QString &reason)
{
    if (m_pauseReason == reason)
        return;
    m_pauseReason = reason;
    emit pauseReasonChanged();
}
