#include "IoSignalRouter.h"

#include "ExecutionController.h"

#include <QMetaObject>
#include <QTimer>
#include <QVariantMap>
#include <algorithm>

namespace {
// 一次读取覆盖的地址跨度上限：超过就逐地址读，避免为了一个远地址拉长报文。
constexpr int kMaxBlockSpan = 63;
}

IoSignalRouter::IoSignalRouter(QObject *parent)
    : QObject(parent)
{
    m_pollTimer = new QTimer(this);
    m_pollTimer->setInterval(m_pollIntervalMs);
    connect(m_pollTimer, &QTimer::timeout, this, &IoSignalRouter::pollTimerTick);
}

void IoSignalRouter::setConnectionManager(QObject *manager)
{
    if (m_connectionManager == manager)
        return;
    unwatchConnections({});
    m_connectionManager = manager;
    emit connectionManagerChanged();
}

void IoSignalRouter::setPolling(bool polling)
{
    if (m_polling == polling)
        return;
    m_polling = polling;
    if (m_polling) {
        m_idlePollTicks = 0;
        m_pollTimer->start(m_pollIntervalMs);
        pollNow();
    } else {
        m_pollTimer->stop();
    }
    emit pollingChanged();
}

void IoSignalRouter::setPollIntervalMs(int intervalMs)
{
    const int clamped = qBound(20, intervalMs, 5000);
    if (m_pollIntervalMs == clamped)
        return;
    m_pollIntervalMs = clamped;
    m_idlePollTicks = 0;
    if (m_pollTimer->isActive())
        m_pollTimer->start(m_pollIntervalMs);
    emit pollIntervalMsChanged();
}

void IoSignalRouter::setDelegateRuntimeControl(bool enabled)
{
    if (m_delegateRuntimeControl == enabled)
        return;
    m_delegateRuntimeControl = enabled;
    emit delegateRuntimeControlChanged();
}

QObject *IoSignalRouter::executionController() const
{
    return m_controller;
}

void IoSignalRouter::setExecutionController(QObject *controller)
{
    auto *execution = qobject_cast<ExecutionController *>(controller);
    if (m_controller == execution)
        return;
    m_controller = execution;
    emit executionControllerChanged();
}

void IoSignalRouter::setBindings(const QVariantList &bindings)
{
    m_bindingData = bindings;
    m_bindings.clear();
    m_lastActive.clear();
    m_inputStates.clear();
    scheduleInputStatesChanged();

    for (const QVariant &value : bindings) {
        const QVariantMap data = value.toMap();
        const Binding binding = parseBinding(data);
        if (binding.enabled && !binding.id.isEmpty())
            m_bindings.append(binding);
    }

    // 绑定变了：只保留仍被引用的连接订阅
    QStringList activeNames;
    for (const Binding &binding : std::as_const(m_bindings))
        activeNames << binding.connection;
    unwatchConnections(activeNames);

    emit bindingsChanged();
}

void IoSignalRouter::pollTimerTick()
{
    // 空闲退避：连续一段时间没有输入变化时把轮询降到最多 500ms，
    // 一旦有变化立刻回到配置的间隔，避免长期空转占用总线/CPU。
    constexpr int kIdleTicksBeforeBackoff = 10;
    constexpr int kMaxIdlePollIntervalMs = 500;
    ++m_idlePollTicks;
    if (m_idlePollTicks >= kIdleTicksBeforeBackoff
            && m_pollTimer->interval() != kMaxIdlePollIntervalMs) {
        m_pollTimer->start(qMax(m_pollIntervalMs, kMaxIdlePollIntervalMs));
    }
    pollNow();
}

void IoSignalRouter::pollNow()
{
    if (!m_polling || !m_connectionManager || m_bindings.isEmpty())
        return;

    // 按 连接 + 数据表区域 聚合需要读取的地址，尽量用一次请求覆盖相邻地址。
    struct ReadGroup { QString connection; QString region; QList<int> addresses; };
    QList<ReadGroup> groups;
    for (const Binding &binding : std::as_const(m_bindings)) {
        if (binding.connection.isEmpty())
            continue;
        auto groupIt = std::find_if(groups.begin(), groups.end(),
                                    [&binding](const ReadGroup &group) {
            return group.connection == binding.connection
                    && group.region == binding.region;
        });
        if (groupIt == groups.end()) {
            groups.append(ReadGroup{binding.connection, binding.region, {binding.address}});
        } else if (!groupIt->addresses.contains(binding.address)) {
            groupIt->addresses.append(binding.address);
        }
    }

    for (const ReadGroup &group : std::as_const(groups)) {
        QObject *connection = nullptr;
        if (!QMetaObject::invokeMethod(m_connectionManager, "connection",
                                       Q_RETURN_ARG(QObject *, connection),
                                       Q_ARG(QString, group.connection)))
            continue;
        if (!connection || !connection->property("connected").toBool())
            continue;

        const char *method = "readHoldingRegisters";
        if (group.region == QLatin1String("input"))
            method = "readInputRegisters";
        else if (group.region == QLatin1String("coil"))
            method = "readCoils";
        else if (group.region == QLatin1String("discrete"))
            method = "readDiscreteInputs";
        if (connection->metaObject()->indexOfMethod(
                QByteArray(method) + "(int,int)") < 0)
            continue;

        watchConnection(connection, group.connection);

        const QList<int> addresses = group.addresses;
        const auto [minimum, maximum] = std::minmax_element(addresses.cbegin(),
                                                            addresses.cend());
        if (*maximum - *minimum <= kMaxBlockSpan) {
            QMetaObject::invokeMethod(connection, method,
                                      Q_ARG(int, *minimum),
                                      Q_ARG(int, *maximum - *minimum + 1));
        } else {
            for (int address : addresses)
                QMetaObject::invokeMethod(connection, method,
                                          Q_ARG(int, address), Q_ARG(int, 1));
        }
    }
}

void IoSignalRouter::watchConnection(QObject *connection, const QString &name)
{
    auto it = m_watchedConnections.find(connection);
    if (it != m_watchedConnections.end()) {
        it.value() = name;
        return;
    }
    if (connection->metaObject()->indexOfSignal("registersRead(int,QVariantList)") < 0)
        return;
    connect(connection, SIGNAL(registersRead(int,QVariantList)),
            this, SLOT(handleRegistersRead(int,QVariantList)));
    connect(connection, SIGNAL(inputRegistersRead(int,QVariantList)),
            this, SLOT(handleInputRegistersRead(int,QVariantList)));
    connect(connection, SIGNAL(coilsRead(int,QVariantList)),
            this, SLOT(handleCoilsRead(int,QVariantList)));
    connect(connection, SIGNAL(discreteInputsRead(int,QVariantList)),
            this, SLOT(handleDiscreteInputsRead(int,QVariantList)));
    if (connection->metaObject()->indexOfSignal("operationFailed(QString)") >= 0) {
        connect(connection, SIGNAL(operationFailed(QString)),
                this, SLOT(handleConnectionFailure(QString)));
    }
    m_watchedConnections.insert(connection, name);
    // 连接对象销毁时立即移除，否则表里会留下悬空指针
    connect(connection, &QObject::destroyed, this, [this, connection](QObject *) {
        m_watchedConnections.remove(connection);
    });
}

void IoSignalRouter::unwatchConnections(const QStringList &activeNames)
{
    for (auto it = m_watchedConnections.begin(); it != m_watchedConnections.end();) {
        const bool active = activeNames.contains(it.value());
        if (active) {
            ++it;
            continue;
        }
        if (it.key())
            disconnect(it.key(), nullptr, this, nullptr);
        it = m_watchedConnections.erase(it);
    }
}

void IoSignalRouter::handleRegistersRead(int address, const QVariantList &values)
{
    auto *connection = qobject_cast<QObject *>(sender());
    if (!connection)
        return;
    const QString name = m_watchedConnections.value(connection);
    if (name.isEmpty())
        return;
    setLastPollError(QString());
    for (int i = 0; i < values.size(); ++i) {
        const int registerValue = values.at(i).toInt();
        applyRegionInput(name, QStringLiteral("holding"), address + i, registerValue);
        resetTriggeredInputs(name, address + i, registerValue);
    }
}

void IoSignalRouter::handleInputRegistersRead(int address, const QVariantList &values)
{
    auto *connection = qobject_cast<QObject *>(sender());
    if (!connection)
        return;
    const QString name = m_watchedConnections.value(connection);
    if (name.isEmpty())
        return;
    setLastPollError(QString());
    for (int i = 0; i < values.size(); ++i)
        applyRegionInput(name, QStringLiteral("input"), address + i,
                         values.at(i).toInt());
}

void IoSignalRouter::handleCoilsRead(int address, const QVariantList &values)
{
    auto *connection = qobject_cast<QObject *>(sender());
    if (!connection)
        return;
    const QString name = m_watchedConnections.value(connection);
    if (name.isEmpty())
        return;
    setLastPollError(QString());
    for (int i = 0; i < values.size(); ++i)
        applyRegionInput(name, QStringLiteral("coil"), address + i,
                         values.at(i).toInt() != 0 ? 1 : 0);
}

void IoSignalRouter::handleDiscreteInputsRead(int address, const QVariantList &values)
{
    auto *connection = qobject_cast<QObject *>(sender());
    if (!connection)
        return;
    const QString name = m_watchedConnections.value(connection);
    if (name.isEmpty())
        return;
    setLastPollError(QString());
    for (int i = 0; i < values.size(); ++i)
        applyRegionInput(name, QStringLiteral("discrete"), address + i,
                         values.at(i).toInt() != 0 ? 1 : 0);
}

void IoSignalRouter::resetTriggeredInputs(const QString &connection, int address,
                                          int value)
{
    for (const Binding &binding : std::as_const(m_bindings)) {
        if (!binding.autoReset || binding.connection != connection
                || binding.address != address
                || binding.region != QLatin1String("holding"))
            continue;
        // 只对“刚刚由无效变有效”的输入做复位，避免每个轮询周期重复写
        if (!m_lastActive.value(binding.id))
            continue;
        const int bitIndex = qBound(0, binding.bit, 31);
        const int targetBit = binding.activeHigh ? 0 : 1;
        const int resetValue = (value & ~(1 << bitIndex)) | (targetBit << bitIndex);
        if (resetValue == value)
            continue;

        QObject *conn = nullptr;
        if (!m_connectionManager
                || !QMetaObject::invokeMethod(m_connectionManager, "connection",
                                               Q_RETURN_ARG(QObject *, conn),
                                               Q_ARG(QString, connection))
                || !conn || !conn->property("connected").toBool())
            continue;
        // 在 registersRead 回调里绝不能用同步写等待应答：嵌套事件循环会让
        // QModbus 读/写请求重入并超时，阻塞轮询与状态栏更新。优先使用异步的
        // 单寄存器写，旧连接对象则排队调用批量写。
        if (conn->metaObject()->indexOfMethod("writeHoldingRegister(int,int)") >= 0) {
            QMetaObject::invokeMethod(conn, "writeHoldingRegister",
                                      Qt::QueuedConnection,
                                      Q_ARG(int, address), Q_ARG(int, resetValue));
        } else if (conn->metaObject()->indexOfMethod(
                           "writeRegisters(int,QVariantList)") >= 0) {
            QMetaObject::invokeMethod(conn, "writeRegisters",
                                      Qt::QueuedConnection,
                                      Q_ARG(int, address),
                                      Q_ARG(QVariantList, QVariantList{resetValue}));
        }
        // 不在此处手动 re-arm：下一轮轮询读到已复位的位会由 processBinding 自然
        // 产生下降沿再武装；写失败时位仍有效，保持 m_lastActive=true 避免把仍有效
        // 的物理位当成新上升沿而重复触发（如二次 start）。
    }
}

void IoSignalRouter::handleConnectionFailure(const QString &error)
{
    auto *connection = qobject_cast<QObject *>(sender());
    if (!connection)
        return;
    const QString name = m_watchedConnections.value(connection);
    if (name.isEmpty())
        return;
    setLastPollError(error);
    emit pollFailed(name, error);
}

void IoSignalRouter::setLastPollError(const QString &error)
{
    if (m_lastPollError == error)
        return;
    m_lastPollError = error;
    emit lastPollErrorChanged();
}

void IoSignalRouter::clearInputHistory()
{
    m_lastActive.clear();
    m_inputStates.clear();
    scheduleInputStatesChanged();
}

void IoSignalRouter::applyDigitalInput(const QString &bindingId, bool active)
{
    for (const Binding &binding : std::as_const(m_bindings)) {
        if (binding.id == bindingId)
            processBinding(binding, active);
    }
}

void IoSignalRouter::applyRegisterInput(const QString &connection,
                                        int address, int value)
{
    applyRegionInput(connection, QStringLiteral("holding"), address, value);
}

void IoSignalRouter::applyRegionInput(const QString &connection,
                                      const QString &region, int address,
                                      int value)
{
    for (const Binding &binding : std::as_const(m_bindings)) {
        if (binding.connection != connection || binding.address != address)
            continue;
        if (binding.region != region)
            continue;
        if (region == QLatin1String("coil") || region == QLatin1String("discrete")) {
            processBinding(binding, value != 0);
            continue;
        }
        const int bitIndex = qBound(0, binding.bit, 31);
        const bool raw = ((value >> bitIndex) & 0x1) != 0;
        processBinding(binding, raw);
    }
}

IoSignalRouter::Binding IoSignalRouter::parseBinding(const QVariantMap &data)
{
    Binding binding;
    binding.id = data.value(QStringLiteral("id")).toString();
    binding.name = data.value(QStringLiteral("name")).toString();
    binding.connection = data.value(QStringLiteral("connection")).toString();
    binding.semantic = data.value(QStringLiteral("semantic")).toString();
    binding.eventName = data.value(QStringLiteral("eventName")).toString().trimmed();
    const QString region = data.value(QStringLiteral("region")).toString().trimmed();
    if (region == QLatin1String("input") || region == QLatin1String("coil")
            || region == QLatin1String("discrete"))
        binding.region = region;
    else
        binding.region = QStringLiteral("holding");
    binding.address = data.value(QStringLiteral("address"), 0).toInt();
    binding.bit = qBound(0, data.value(QStringLiteral("bit"), 0).toInt(), 31);
    binding.activeHigh = data.value(QStringLiteral("activeHigh"), true).toBool();
    binding.enabled = data.value(QStringLiteral("enabled"), true).toBool();
    binding.autoReset = data.value(QStringLiteral("autoReset"), false).toBool();
    binding.autoResume = data.value(QStringLiteral("autoResume"), true).toBool();
    if (binding.semantic == QStringLiteral("safety"))
        binding.semantic = QStringLiteral("hold");
    if (binding.name.isEmpty())
        binding.name = binding.id;
    return binding;
}

void IoSignalRouter::processBinding(const Binding &binding, bool rawActive)
{
    const bool active = binding.activeHigh ? rawActive : !rawActive;
    const auto previousIt = m_lastActive.constFind(binding.id);
    const bool hadPrevious = previousIt != m_lastActive.constEnd();
    const bool wasActive = hadPrevious ? previousIt.value() : false;
    m_lastActive.insert(binding.id, active);
    if (m_inputStates.value(binding.id).toBool() != active
        || !m_inputStates.contains(binding.id)) {
        m_inputStates.insert(binding.id, active);
        scheduleInputStatesChanged();
    }

    if (hadPrevious && wasActive == active)
        return;

    // 有输入变化：立即恢复配置的轮询间隔
    m_idlePollTicks = 0;
    if (m_polling && m_pollTimer->interval() != m_pollIntervalMs)
        m_pollTimer->start(m_pollIntervalMs);

    const bool activeEdge = active && !wasActive;
    const ExecutionController::Mode controllerMode = m_controller
            ? m_controller->mode() : ExecutionController::Stopped;
    // 暂停中的启动输入表示“继续当前流程”，不能同时当作启动事件投递；
    // 否则状态机会把未结算的当前工件误判为重复启动并产生告警，锁住恢复。
    const bool resumePress = activeEdge && m_controller
            && binding.semantic == QStringLiteral("start")
            && (controllerMode == ExecutionController::Pausing
                || controllerMode == ExecutionController::Paused
                || controllerMode == ExecutionController::Resuming);

    emit inputChanged(binding.id, active);
    emit semanticTriggered(binding.id, binding.semantic, active);
    if (!binding.eventName.isEmpty() && !resumePress)
        emit stateEventTriggered(binding.id, binding.eventName, active);
    if (!m_controller)
        return;

    if (binding.semantic == QStringLiteral("start")) {
        if (activeEdge) {
            if (controllerMode == ExecutionController::Pausing
                    || controllerMode == ExecutionController::Paused) {
                // 操作员停止是可恢复暂停；同一个启动输入再次按下应继续当前状态。
                m_controller->requestResume();
            } else {
                m_controller->start();
            }
        }
    } else if (binding.semantic == QStringLiteral("pause")) {
        if (active && !wasActive) {
            if (m_delegateRuntimeControl)
                emit pauseRequested(binding.name);
            else
                m_controller->requestPause(binding.name);
        }
    } else if (binding.semantic == QStringLiteral("resume")) {
        if (active && !wasActive) {
            if (m_delegateRuntimeControl)
                emit resumeRequested();
            else
                m_controller->requestResume();
        }
    } else if (binding.semantic == QStringLiteral("stop")) {
        if (active && !wasActive) {
            if (m_delegateRuntimeControl)
                emit stopRequested();
            else
                m_controller->stop();
        }
    } else if (binding.semantic == QStringLiteral("hold")) {
        m_controller->setAutoResumeOnHoldClear(binding.autoResume);
        m_controller->setHoldActive(active);
    }
}

void IoSignalRouter::scheduleInputStatesChanged()
{
    if (m_inputStatesNotifyPending)
        return;
    m_inputStatesNotifyPending = true;
    QMetaObject::invokeMethod(this, [this]() {
        m_inputStatesNotifyPending = false;
        emit inputStatesChanged();
    }, Qt::QueuedConnection);
}
