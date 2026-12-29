#include "StationHandshake.h"

#include <QDateTime>
#include <QMetaProperty>
#include <QSet>

#include <algorithm>

namespace {
bool propertyBool(const QObject *object, const char *name, bool fallback)
{
    const QVariant value = object ? object->property(name) : QVariant();
    return value.isValid() ? value.toBool() : fallback;
}
}

StationHandshake::StationHandshake(QObject *parent)
    : QObject(parent)
{
    m_timeoutTimer.setSingleShot(true);
    connect(&m_timeoutTimer, &QTimer::timeout, this, &StationHandshake::onTimeout);
    m_ioRetryTimer.setSingleShot(true);
    connect(&m_ioRetryTimer, &QTimer::timeout, this, [this]() {
        if (communicationReady())
            writeOutputs(true);
    });
    refresh();
}

StationHandshake::State StationHandshake::state() const
{
    if (m_faultActive)
        return Fault;
    if (!m_activeJobId.isEmpty())
        return Busy;
    if (!m_pendingResultId.isEmpty())
        return ResultPending;
    if (m_readyAllowed && communicationReady())
        return Ready;
    return Idle;
}

QString StationHandshake::stateText() const
{
    switch (state()) {
    case Idle: return QStringLiteral("未就绪");
    case Ready: return QStringLiteral("等待启动");
    case Busy: return QStringLiteral("检测中");
    case ResultPending: return m_activeResultTimedOut
            ? QStringLiteral("结果等待确认（已超时）")
            : QStringLiteral("结果等待确认");
    case Fault: return QStringLiteral("工位故障");
    }
    return QString();
}

bool StationHandshake::plcConnected() const
{
    return communicationReady();
}

int StationHandshake::transientCount() const
{
    return m_records.size();
}

QString StationHandshake::pendingWorkpieceId() const
{
    if (m_pendingResultId.isEmpty())
        return {};
    return m_records.value(m_pendingResultId)
        .value(QStringLiteral("workpieceId")).toString();
}

QVariantMap StationHandshake::activeResult() const
{
    if (!m_pendingResultId.isEmpty())
        return recordSnapshot(m_pendingResultId);
    if (!m_activeJobId.isEmpty())
        return recordSnapshot(m_activeJobId);
    return m_recordOrder.isEmpty() ? QVariantMap()
                                   : recordSnapshot(m_recordOrder.first());
}

QVariantList StationHandshake::resultHistory() const
{
    QVariantList history;
    history.reserve(m_recordOrder.size());
    for (const QString &jobId : m_recordOrder) {
        if (m_records.contains(jobId))
            history.append(m_records.value(jobId));
    }
    return history;
}

QVariantMap StationHandshake::recordSnapshot(const QString &jobId) const
{
    QVariantMap result = m_records.value(jobId);
    result.insert(QStringLiteral("jobId"), jobId);
    return result;
}

QVariantMap StationHandshake::failure(const QString &code,
                                      const QString &message) const
{
    return {
        {QStringLiteral("ok"), false},
        {QStringLiteral("accepted"), false},
        {QStringLiteral("code"), code},
        {QStringLiteral("error"), message}
    };
}

void StationHandshake::setReadyAllowed(bool allowed)
{
    if (m_readyAllowed == allowed)
        return;
    m_readyAllowed = allowed;
    emit readyAllowedChanged();
    refresh();
}

void StationHandshake::setResultTimeoutMs(int timeoutMs)
{
    const int bounded = qMax(0, timeoutMs);
    if (m_resultTimeoutMs == bounded)
        return;
    m_resultTimeoutMs = bounded;
    emit configurationChanged();
    if (state() == ResultPending) {
        if (m_resultTimeoutMs > 0)
            m_timeoutTimer.start(m_resultTimeoutMs);
        else
            m_timeoutTimer.stop();
    }
}

void StationHandshake::setAcknowledgementRequired(bool required)
{
    if (m_acknowledgementRequired == required)
        return;
    m_acknowledgementRequired = required;
    emit configurationChanged();
    refresh();
}

void StationHandshake::setFaultOnTimeout(bool enabled)
{
    if (m_faultOnTimeout == enabled)
        return;
    m_faultOnTimeout = enabled;
    emit configurationChanged();
}

void StationHandshake::setHistoryLimit(int limit)
{
    const int bounded = qBound(8, limit, 10000);
    if (m_historyLimit == bounded)
        return;
    m_historyLimit = bounded;
    pruneHistory();
    emit configurationChanged();
}

void StationHandshake::setPlcConnection(QObject *connection)
{
    if (m_plcConnection == connection)
        return;
    m_plcConnection = connection;
    refreshConnectionLinks();
    emit plcConnectionChanged();
    handleConnectionStateChanged();
}

void StationHandshake::setConnectionManager(QObject *manager)
{
    if (m_connectionManager == manager)
        return;
    if (m_managerConnection)
        disconnect(m_managerConnection);
    m_connectionManager = manager;
    if (manager && manager->metaObject()->indexOfSignal("connectionsChanged()") >= 0) {
        m_managerConnection = connect(
            manager, SIGNAL(connectionsChanged()),
            this, SLOT(handleConnectionStateChanged()));
    }
    refreshConnectionLinks();
    emit connectionManagerChanged();
    handleConnectionStateChanged();
}

void StationHandshake::setOutputBindings(const QVariantMap &bindings)
{
    if (m_outputBindings == bindings)
        return;
    m_outputBindings = bindings;
    refreshConnectionLinks();
    emit outputBindingsChanged();
    handleConnectionStateChanged();
}

QVariantMap StationHandshake::configuration() const
{
    return {
        {QStringLiteral("resultTimeoutMs"), m_resultTimeoutMs},
        {QStringLiteral("acknowledgementRequired"), m_acknowledgementRequired},
        {QStringLiteral("faultOnTimeout"), m_faultOnTimeout},
        {QStringLiteral("historyLimit"), m_historyLimit},
        {QStringLiteral("outputBindings"), m_outputBindings}
    };
}

QVariantMap StationHandshake::configure(const QVariantMap &configuration)
{
    bool applied = false;
    if (configuration.contains(QStringLiteral("resultTimeoutMs"))) {
        setResultTimeoutMs(configuration.value(QStringLiteral("resultTimeoutMs")).toInt());
        applied = true;
    }
    if (configuration.contains(QStringLiteral("acknowledgementRequired"))) {
        setAcknowledgementRequired(
            configuration.value(QStringLiteral("acknowledgementRequired")).toBool());
        applied = true;
    }
    if (configuration.contains(QStringLiteral("faultOnTimeout"))) {
        setFaultOnTimeout(
            configuration.value(QStringLiteral("faultOnTimeout")).toBool());
        applied = true;
    }
    if (configuration.contains(QStringLiteral("historyLimit"))) {
        setHistoryLimit(configuration.value(QStringLiteral("historyLimit")).toInt());
        applied = true;
    }
    if (configuration.contains(QStringLiteral("readyAllowed"))) {
        setReadyAllowed(configuration.value(QStringLiteral("readyAllowed")).toBool());
        applied = true;
    }
    if (configuration.contains(QStringLiteral("outputBindings"))) {
        setOutputBindings(configuration.value(QStringLiteral("outputBindings")).toMap());
        applied = true;
    }
    if (!applied) {
        return failure(QStringLiteral("INVALID_CONFIGURATION"),
                       QStringLiteral("配置中没有可识别的工位握手参数"));
    }
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("configuration"), this->configuration()}
    };
}

qint64 StationHandshake::nowMs() const
{
    return QDateTime::currentMSecsSinceEpoch();
}

QString StationHandshake::nextJobId()
{
    ++m_jobSequence;
    return QStringLiteral("%1-%2")
        .arg(nowMs(), 13, 10, QLatin1Char('0'))
        .arg(m_jobSequence, 4, 10, QLatin1Char('0'));
}

QVariantMap StationHandshake::requestStart(const QString &workpieceId,
                                           const QString &requestId)
{
    setLastError(QString());
    const QString normalizedWorkpiece = workpieceId.trimmed();
    const QString normalizedRequest = requestId.trimmed();
    QString dedupKey;
    if (!normalizedRequest.isEmpty())
        dedupKey = QStringLiteral("request:") + normalizedRequest;
    else if (!normalizedWorkpiece.isEmpty())
        dedupKey = QStringLiteral("workpiece:") + normalizedWorkpiece;

    if (!dedupKey.isEmpty() && m_idempotency.contains(dedupKey)) {
        const QString existingJob = m_idempotency.value(dedupKey);
        QVariantMap duplicate = recordSnapshot(existingJob);
        duplicate.insert(QStringLiteral("ok"), true);
        duplicate.insert(QStringLiteral("accepted"), false);
        duplicate.insert(QStringLiteral("duplicate"), true);
        duplicate.insert(QStringLiteral("error"), QStringLiteral("重复启动已忽略"));
        ++m_duplicateCount;
        emit recordsChanged();
        emit duplicateIgnored(duplicate);
        return duplicate;
    }

    const State current = state();
    if (current != Ready) {
        QString code = QStringLiteral("NOT_READY");
        QString message = QStringLiteral("工位未就绪");
        if (current == Busy) {
            code = QStringLiteral("BUSY");
            message = QStringLiteral("已有工件正在检测");
        } else if (current == ResultPending) {
            code = QStringLiteral("RESULT_PENDING");
            message = QStringLiteral("上一件结果尚未确认");
        } else if (current == Fault) {
            code = QStringLiteral("FAULT");
            message = m_faultMessage.isEmpty()
                    ? QStringLiteral("工位处于故障状态") : m_faultMessage;
        } else if (!m_readyAllowed) {
            code = QStringLiteral("NOT_READY_ALLOWED");
            message = QStringLiteral("开工资格未满足");
        } else if (!communicationReady()) {
            code = QStringLiteral("PLC_DISCONNECTED");
            message = m_lastIoError.isEmpty()
                    ? QStringLiteral("PLC 连接未就绪") : m_lastIoError;
        }
        setLastError(message);
        QVariantMap rejected = failure(code, message);
        emit anomalyDetected(code, message);
        return rejected;
    }

    const QString jobId = nextJobId();
    const qint64 timestamp = nowMs();
    const QVariantMap record{
        {QStringLiteral("jobId"), jobId},
        {QStringLiteral("workpieceId"), normalizedWorkpiece},
        {QStringLiteral("requestId"), normalizedRequest},
        {QStringLiteral("status"), QStringLiteral("processing")},
        {QStringLiteral("ok"), false},
        {QStringLiteral("verdict"), QString()},
        {QStringLiteral("details"), QVariantMap()},
        {QStringLiteral("startedAtMs"), timestamp},
        {QStringLiteral("completedAtMs"), 0},
        {QStringLiteral("acknowledgedAtMs"), 0},
        {QStringLiteral("timedOut"), false},
        {QStringLiteral("attempt"), 1}
    };
    m_records.insert(jobId, record);
    m_recordOrder.prepend(jobId);
    if (!normalizedWorkpiece.isEmpty())
        m_workpieceIndex.insert(normalizedWorkpiece, jobId);
    if (!normalizedRequest.isEmpty())
        m_requestIndex.insert(normalizedRequest, jobId);
    if (!dedupKey.isEmpty())
        m_idempotency.insert(dedupKey, jobId);
    m_activeJobId = jobId;
    m_activeResultTimedOut = false;
    m_timeoutTimer.stop();
    pruneHistory();
    emit workpieceStarted(recordSnapshot(jobId));
    emit recordsChanged();
    refresh();
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("accepted"), true},
        {QStringLiteral("duplicate"), false},
        {QStringLiteral("jobId"), jobId},
        {QStringLiteral("workpieceId"), normalizedWorkpiece}
    };
}

QVariantMap StationHandshake::completeWorkpiece(bool ok,
                                                const QVariantMap &details,
                                                const QString &jobId)
{
    setLastError(QString());
    const QString selected = jobId.trimmed().isEmpty() ? m_activeJobId : jobId.trimmed();
    if (selected.isEmpty())
        return failure(QStringLiteral("NO_ACTIVE_WORKPIECE"),
                       QStringLiteral("当前没有正在检测的工件"));
    if (selected != m_activeJobId)
        return failure(QStringLiteral("JOB_MISMATCH"),
                       QStringLiteral("完成结果与当前工件不匹配"));
    if (!m_records.contains(selected))
        return failure(QStringLiteral("UNKNOWN_JOB"), QStringLiteral("工件记录不存在"));

    QVariantMap record = m_records.value(selected);
    const qint64 timestamp = nowMs();
    record.insert(QStringLiteral("ok"), ok);
    record.insert(QStringLiteral("verdict"), ok ? QStringLiteral("OK") : QStringLiteral("NG"));
    record.insert(QStringLiteral("details"), details);
    record.insert(QStringLiteral("completedAtMs"), timestamp);
    record.insert(QStringLiteral("timedOut"), false);
    record.insert(QStringLiteral("status"),
                  m_acknowledgementRequired ? QStringLiteral("pendingAck")
                                            : QStringLiteral("completed"));
    if (!m_acknowledgementRequired)
        record.insert(QStringLiteral("acknowledgedAtMs"), timestamp);
    m_records.insert(selected, record);
    m_activeJobId.clear();
    m_activeResultTimedOut = false;

    if (m_acknowledgementRequired) {
        m_pendingResultId = selected;
        if (m_resultTimeoutMs > 0)
            m_timeoutTimer.start(m_resultTimeoutMs);
    } else {
        if (m_pendingResultId == selected)
            m_pendingResultId.clear();
        m_timeoutTimer.stop();
    }
    emit workpieceCompleted(recordSnapshot(selected));
    emit recordsChanged();
    refresh();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("accepted"), true},
            {QStringLiteral("result"), recordSnapshot(selected)}};
}

QVariantMap StationHandshake::acknowledgeResult(const QString &jobId)
{
    setLastError(QString());
    QString selected = jobId.trimmed().isEmpty()
            ? m_pendingResultId : jobId.trimmed();
    if (!selected.isEmpty() && !m_records.contains(selected)
            && m_workpieceIndex.contains(selected)) {
        selected = m_workpieceIndex.value(selected);
    }
    if (selected.isEmpty())
        return failure(QStringLiteral("NO_PENDING_RESULT"),
                       QStringLiteral("没有等待确认的检测结果"));
    if (!m_records.contains(selected))
        return failure(QStringLiteral("UNKNOWN_JOB"), QStringLiteral("工件记录不存在"));

    QVariantMap record = m_records.value(selected);
    const QString status = record.value(QStringLiteral("status")).toString();
    if (status == QStringLiteral("processing"))
        return failure(QStringLiteral("RESULT_NOT_READY"),
                       QStringLiteral("工件尚未完成检测"));
    if (status == QStringLiteral("acked")
            || status == QStringLiteral("completed")) {
        QVariantMap duplicate = recordSnapshot(selected);
        duplicate.insert(QStringLiteral("ok"), true);
        duplicate.insert(QStringLiteral("accepted"), false);
        duplicate.insert(QStringLiteral("duplicate"), true);
        ++m_duplicateCount;
        emit recordsChanged();
        return duplicate;
    }

    const qint64 timestamp = nowMs();
    record.insert(QStringLiteral("status"), QStringLiteral("acked"));
    record.insert(QStringLiteral("acknowledgedAtMs"), timestamp);
    m_records.insert(selected, record);
    if (m_pendingResultId == selected) {
        m_pendingResultId.clear();
        m_activeResultTimedOut = false;
        m_timeoutTimer.stop();
    }
    emit resultAcknowledged(recordSnapshot(selected));
    emit recordsChanged();
    refresh();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("accepted"), true},
            {QStringLiteral("duplicate"), false},
            {QStringLiteral("result"), recordSnapshot(selected)}};
}

QVariantMap StationHandshake::setFault(const QString &code, const QString &message)
{
    const QString normalizedCode = code.trimmed().isEmpty()
            ? QStringLiteral("STATION_FAULT") : code.trimmed();
    const QString normalizedMessage = message.trimmed().isEmpty()
            ? QStringLiteral("工位发生故障") : message.trimmed();
    m_faultActive = true;
    m_faultCode = normalizedCode;
    m_faultMessage = normalizedMessage;
    m_timeoutTimer.stop();

    if (!m_activeJobId.isEmpty()) {
        QVariantMap record = m_records.value(m_activeJobId);
        record.insert(QStringLiteral("status"), QStringLiteral("aborted"));
        record.insert(QStringLiteral("ok"), false);
        record.insert(QStringLiteral("verdict"), QStringLiteral("ABORTED"));
        record.insert(QStringLiteral("error"), normalizedMessage);
        record.insert(QStringLiteral("completedAtMs"), nowMs());
        m_records.insert(m_activeJobId, record);
        emit workpieceAborted(recordSnapshot(m_activeJobId));
        m_activeJobId.clear();
    }
    setLastError(normalizedMessage);
    emit faultChanged();
    emit recordsChanged();
    refresh();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("faultCode"), normalizedCode},
            {QStringLiteral("message"), normalizedMessage}};
}

void StationHandshake::clearFault()
{
    if (!m_faultActive)
        return;
    m_faultActive = false;
    m_faultCode.clear();
    m_faultMessage.clear();
    setLastError(QString());
    emit faultChanged();
    refresh();
}

QVariantMap StationHandshake::rejectActive(const QString &code,
                                           const QString &message,
                                           bool latchFault)
{
    if (latchFault)
        return setFault(code, message);
    if (m_activeJobId.isEmpty()) {
        return failure(QStringLiteral("NO_ACTIVE_WORKPIECE"),
                       QStringLiteral("当前没有活动工件"));
    }
    QVariantMap record = m_records.value(m_activeJobId);
    record.insert(QStringLiteral("status"), QStringLiteral("aborted"));
    record.insert(QStringLiteral("ok"), false);
    record.insert(QStringLiteral("verdict"), QStringLiteral("ABORTED"));
    record.insert(QStringLiteral("error"), message);
    record.insert(QStringLiteral("completedAtMs"), nowMs());
    const QString abortedJob = m_activeJobId;
    m_records.insert(abortedJob, record);
    m_activeJobId.clear();
    setLastError(message);
    emit workpieceAborted(recordSnapshot(abortedJob));
    emit recordsChanged();
    refresh();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("accepted"), true},
            {QStringLiteral("jobId"), abortedJob}};
}

QVariantMap StationHandshake::checkTimeout(qint64 timestamp)
{
    if (state() != ResultPending || m_pendingResultId.isEmpty())
        return {{QStringLiteral("ok"), true},
                {QStringLiteral("timedOut"), false}};
    const qint64 evaluatedAt = timestamp >= 0 ? timestamp : nowMs();
    QVariantMap record = m_records.value(m_pendingResultId);
    if (record.value(QStringLiteral("timedOut")).toBool())
        return {{QStringLiteral("ok"), true},
                {QStringLiteral("timedOut"), true},
                {QStringLiteral("alreadyReported"), true},
                {QStringLiteral("jobId"), m_pendingResultId}};
    const qint64 completedAt = record.value(QStringLiteral("completedAtMs")).toLongLong();
    if (m_resultTimeoutMs <= 0
            || evaluatedAt < completedAt + m_resultTimeoutMs) {
        return {{QStringLiteral("ok"), true},
                {QStringLiteral("timedOut"), false}};
    }

    record.insert(QStringLiteral("timedOut"), true);
    record.insert(QStringLiteral("timeoutAtMs"), evaluatedAt);
    m_records.insert(m_pendingResultId, record);
    m_activeResultTimedOut = true;
    const QString timedOutJob = m_pendingResultId;
    emit resultTimedOut(recordSnapshot(timedOutJob));
    emit anomalyDetected(QStringLiteral("RESULT_ACK_TIMEOUT"),
                         QStringLiteral("结果确认超时：%1").arg(timedOutJob));
    emit recordsChanged();
    if (m_faultOnTimeout)
        setFault(QStringLiteral("RESULT_ACK_TIMEOUT"),
                 QStringLiteral("结果确认超时，工位已锁存故障"));
    else
        refresh();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("timedOut"), true},
            {QStringLiteral("jobId"), timedOutJob}};
}

QVariantMap StationHandshake::resultForWorkpiece(const QString &workpieceId) const
{
    const QString jobId = m_workpieceIndex.value(workpieceId.trimmed());
    return jobId.isEmpty() ? QVariantMap() : recordSnapshot(jobId);
}

QVariantMap StationHandshake::resultForRequest(const QString &requestId) const
{
    const QString jobId = m_requestIndex.value(requestId.trimmed());
    return jobId.isEmpty() ? QVariantMap() : recordSnapshot(jobId);
}

QVariantMap StationHandshake::resetSession()
{
    if (!m_activeJobId.isEmpty() || !m_pendingResultId.isEmpty()) {
        return failure(QStringLiteral("SESSION_ACTIVE"),
                       QStringLiteral("仍有活动或待确认工件，不能清空握手会话"));
    }
    m_records.clear();
    m_recordOrder.clear();
    m_idempotency.clear();
    m_requestIndex.clear();
    m_workpieceIndex.clear();
    m_duplicateCount = 0;
    m_faultActive = false;
    m_faultCode.clear();
    m_faultMessage.clear();
    m_timeoutTimer.stop();
    setLastError(QString());
    emit faultChanged();
    emit recordsChanged();
    refresh();
    return {{QStringLiteral("ok"), true}};
}

QObject *StationHandshake::resolveConnection(const QString &name) const
{
    if (!name.isEmpty() && m_connectionManager) {
        QObject *resolved = nullptr;
        if (QMetaObject::invokeMethod(
                m_connectionManager, "connection", Qt::DirectConnection,
                Q_RETURN_ARG(QObject *, resolved), Q_ARG(QString, name))) {
            return resolved;
        }
    }
    return name.isEmpty() ? m_plcConnection.data() : nullptr;
}

bool StationHandshake::connectionIsReady(const QString &explicitName) const
{
    const QObject *connection = resolveConnection(explicitName);
    if (!connection)
        return false;
    return propertyBool(connection, "connected", true);
}

bool StationHandshake::communicationReady() const
{
    if (m_outputBindings.isEmpty())
        return !m_plcConnection || propertyBool(m_plcConnection, "connected", true);
    for (auto it = m_outputBindings.cbegin(); it != m_outputBindings.cend(); ++it) {
        const QString name = it.value().toMap()
            .value(QStringLiteral("connection")).toString().trimmed();
        if (!connectionIsReady(name))
            return false;
    }
    return true;
}

void StationHandshake::refreshConnectionLinks()
{
    QSet<QObject *> desired;
    if (m_plcConnection)
        desired.insert(m_plcConnection);
    for (auto it = m_outputBindings.cbegin(); it != m_outputBindings.cend(); ++it) {
        const QString name = it.value().toMap()
            .value(QStringLiteral("connection")).toString().trimmed();
        if (QObject *connection = resolveConnection(name))
            desired.insert(connection);
    }

    for (auto it = m_connectionLinks.begin(); it != m_connectionLinks.end();) {
        if (desired.contains(it.key())) {
            ++it;
            continue;
        }
        for (const QMetaObject::Connection &connection : it.value())
            disconnect(connection);
        it = m_connectionLinks.erase(it);
    }

    for (QObject *connection : std::as_const(desired)) {
        if (!connection || m_connectionLinks.contains(connection))
            continue;
        QList<QMetaObject::Connection> links;
        if (connection->metaObject()->indexOfSignal("connectedChanged()") >= 0) {
            links.append(connect(connection, SIGNAL(connectedChanged()),
                                 this, SLOT(handleConnectionStateChanged())));
        }
        if (connection->metaObject()->indexOfSignal("operationFailed(QString)") >= 0) {
            links.append(connect(connection, SIGNAL(operationFailed(QString)),
                                 this, SLOT(handleIoFailure(QString))));
        }
        links.append(connect(connection, &QObject::destroyed, this,
                             [this, connection]() {
                                 const auto found = m_connectionLinks.find(connection);
                                 if (found != m_connectionLinks.end()) {
                                     for (const QMetaObject::Connection &link : found.value())
                                         disconnect(link);
                                     m_connectionLinks.erase(found);
                                 }
                             }));
        m_connectionLinks.insert(connection, links);
    }
}

void StationHandshake::handleConnectionStateChanged()
{
    refreshConnectionLinks();
    QString error;
    if (!m_outputBindings.isEmpty()) {
        for (auto it = m_outputBindings.cbegin(); it != m_outputBindings.cend(); ++it) {
            const QString name = it.value().toMap()
                .value(QStringLiteral("connection")).toString().trimmed();
            QObject *connection = resolveConnection(name);
            if (!connection) {
                error = QStringLiteral("未找到 PLC 连接%1")
                    .arg(name.isEmpty() ? QString() : QStringLiteral("：") + name);
                break;
            }
            if (!propertyBool(connection, "connected", true)) {
                error = connection->property("statusText").toString();
                if (error.isEmpty())
                    error = QStringLiteral("PLC 连接已断开");
                break;
            }
        }
    } else if (m_plcConnection
               && !propertyBool(m_plcConnection, "connected", true)) {
        error = m_plcConnection->property("statusText").toString();
        if (error.isEmpty())
            error = QStringLiteral("PLC 连接已断开");
    }
    setLastIoError(error);
    emit connectionStateChanged();
    refresh();
    if (error.isEmpty()) {
        m_ioRetryCount = 0;
        writeOutputs(true);
    }
}

void StationHandshake::handleIoFailure(const QString &error)
{
    m_lastWritten.clear();
    setLastIoError(error.trimmed().isEmpty()
                   ? QStringLiteral("PLC 写入失败") : error.trimmed());
    emit anomalyDetected(QStringLiteral("PLC_WRITE_FAILED"), m_lastIoError);
    if (communicationReady() && m_ioRetryCount < 3) {
        ++m_ioRetryCount;
        m_ioRetryTimer.start(500 * m_ioRetryCount);
    }
}

void StationHandshake::onTimeout()
{
    checkTimeout();
}

void StationHandshake::writeOutputs(bool force)
{
    if (m_outputBindings.isEmpty() || !communicationReady())
        return;
    for (auto it = m_outputBindings.cbegin(); it != m_outputBindings.cend(); ++it) {
        const QString key = it.key();
        if (!m_outputs.contains(key))
            continue;
        const QVariant value = m_outputs.value(key);
        if (!force && m_lastWritten.contains(key)
                && m_lastWritten.value(key) == value)
            continue;

        const QVariantMap binding = it.value().toMap();
        const QString connectionName =
            binding.value(QStringLiteral("connection")).toString().trimmed();
        QObject *connection = resolveConnection(connectionName);
        if (!connection || !propertyBool(connection, "connected", true)) {
            setLastIoError(QStringLiteral("PLC 未连接，输出等待恢复"));
            return;
        }
        const QString region =
            binding.value(QStringLiteral("region"), QStringLiteral("coil"))
                .toString().trimmed().toLower();
        const int address = binding.value(QStringLiteral("address"), -1).toInt();
        if (address < 0) {
            setLastIoError(QStringLiteral("输出 %1 的 PLC 地址无效").arg(key));
            continue;
        }
        if (binding.contains(QStringLiteral("bit"))
                && region == QStringLiteral("holding")) {
            setLastIoError(
                QStringLiteral("输出 %1 使用保持寄存器时不能再配置 bit").arg(key));
            continue;
        }

        bool invoked = false;
        if (region == QStringLiteral("holding")) {
            const int numeric = value.metaType().id() == QMetaType::Bool
                    ? (value.toBool() ? 1 : 0) : value.toInt();
            invoked = QMetaObject::invokeMethod(
                connection, "writeHoldingRegister", Qt::QueuedConnection,
                Q_ARG(int, address), Q_ARG(int, numeric));
        } else if (region == QStringLiteral("coil")) {
            const bool active = value.metaType().id() == QMetaType::Bool
                    ? value.toBool() : value.toInt() != 0;
            invoked = QMetaObject::invokeMethod(
                connection, "writeCoils", Qt::QueuedConnection,
                Q_ARG(int, address), Q_ARG(QVariantList, QVariantList{active}));
        } else {
            setLastIoError(QStringLiteral("输出 %1 的 PLC 区域不受支持：%2")
                               .arg(key, region));
            continue;
        }
        if (!invoked) {
            setLastIoError(QStringLiteral("PLC 连接不支持输出 %1 的写入方式").arg(key));
            continue;
        }
        m_lastWritten.insert(key, value);
    }
}

void StationHandshake::refresh()
{
    m_ioRetryCount = 0;
    const State computed = state();
    const QVariantMap active = activeResult();
    const bool hasResult = active.contains(QStringLiteral("completedAtMs"))
            && active.value(QStringLiteral("completedAtMs")).toLongLong() > 0;
    const bool resultOk = hasResult && active.value(QStringLiteral("ok")).toBool();
    const int resultCode = computed == Fault ? 3
            : (computed == ResultPending ? (resultOk ? 1 : 2) : 0);
    QString workpieceId = active.value(QStringLiteral("workpieceId")).toString();
    if (computed == Ready)
        workpieceId.clear();
    bool numericWorkpiece = false;
    const qlonglong workpieceNumber = workpieceId.toLongLong(&numericWorkpiece);
    const QVariantMap next{
        {QStringLiteral("state"), static_cast<int>(computed)},
        {QStringLiteral("stateName"), stateText()},
        {QStringLiteral("stateText"), stateText()},
        {QStringLiteral("ready"), computed == Ready},
        {QStringLiteral("busy"), computed == Busy},
        {QStringLiteral("done"), computed == ResultPending},
        {QStringLiteral("ok"), computed == ResultPending && resultOk},
        {QStringLiteral("ng"), computed == ResultPending && hasResult && !resultOk},
        {QStringLiteral("fault"), computed == Fault},
        {QStringLiteral("faultCode"), m_faultCode},
        {QStringLiteral("resultCode"), resultCode},
        {QStringLiteral("workpieceId"), workpieceId},
        {QStringLiteral("workpieceNumber"), numericWorkpiece ? workpieceNumber : 0},
        {QStringLiteral("jobId"),
         computed == Busy ? m_activeJobId : (computed == ResultPending
                                             ? m_pendingResultId : QString())},
        {QStringLiteral("pendingJobId"), m_pendingResultId},
        {QStringLiteral("pendingWorkpieceId"), pendingWorkpieceId()},
        {QStringLiteral("awaitingAck"),
         computed == ResultPending},
        {QStringLiteral("timedOut"),
         computed == ResultPending && m_activeResultTimedOut},
        {QStringLiteral("plcConnected"), communicationReady()},
        {QStringLiteral("lastIoError"), m_lastIoError}
    };
    if (m_outputs != next) {
        const bool stateChangedValue =
                !m_outputs.contains(QStringLiteral("state"))
                || m_outputs.value(QStringLiteral("state")).toInt()
                   != next.value(QStringLiteral("state")).toInt();
        m_outputs = next;
        if (stateChangedValue)
            emit stateChanged();
        emit outputsChanged();
    }
    writeOutputs(false);
}

void StationHandshake::setLastError(const QString &error)
{
    if (m_lastError == error)
        return;
    m_lastError = error;
    emit lastErrorChanged();
}

void StationHandshake::setLastIoError(const QString &error)
{
    if (m_lastIoError == error)
        return;
    m_lastIoError = error;
    emit lastIoErrorChanged();
}

void StationHandshake::pruneHistory()
{
    while (m_recordOrder.size() > m_historyLimit) {
        int removalIndex = -1;
        for (int index = m_recordOrder.size() - 1; index >= 0; --index) {
            const QString candidate = m_recordOrder.at(index);
            if (candidate != m_activeJobId && candidate != m_pendingResultId) {
                removalIndex = index;
                break;
            }
        }
        if (removalIndex < 0)
            break;
        m_records.remove(m_recordOrder.takeAt(removalIndex));
    }
    QSet<QString> retained;
    for (const QString &jobId : std::as_const(m_recordOrder))
        retained.insert(jobId);
    for (auto it = m_idempotency.begin(); it != m_idempotency.end();) {
        if (!retained.contains(it.value()))
            it = m_idempotency.erase(it);
        else
            ++it;
    }
    for (auto it = m_requestIndex.begin(); it != m_requestIndex.end();) {
        if (!retained.contains(it.value()))
            it = m_requestIndex.erase(it);
        else
            ++it;
    }
    for (auto it = m_workpieceIndex.begin(); it != m_workpieceIndex.end();) {
        if (!retained.contains(it.value()))
            it = m_workpieceIndex.erase(it);
        else
            ++it;
    }
}
