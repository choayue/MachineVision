// 文件: ConnectionManager.cpp
// 功能: 实现 ConnectionManager 类——连接管理器，负责 Modbus TCP 和串口连接
//       的创建、删除和查询

#include "ConnectionManager.h"
#include "ConnectionTypeSchema.h"
#include "ModbusRtuClient.h"
#include "ModbusTcpClient.h"
#include "TcpConnection.h"
#include "UdpConnection.h"
#include "WebSocketConnection.h"
#include "HttpConnection.h"
#include "MqttConnection.h"
#ifdef MACHINEVISION_WITH_INDUSTRIAL_PROTOCOLS
#include "OpcUaConnection.h"
#include "EtherNetIpConnection.h"
#endif
#include "SerialConnection.h"
#include <QDebug>
#include <QMetaObject>
#include <QSerialPortInfo>
#include <QTcpSocket>

namespace {

// Modbus 从站地址范围：1-247（0 为广播、248-255 保留）
bool validSlaveId(int slaveId)
{
    return slaveId >= 1 && slaveId <= 247;
}

bool validPort(int port)
{
    return port >= 1 && port <= 65535;
}

QVariantMap normalizedProviderDescriptor(const QVariantMap &raw)
{
    const QString providerId =
            raw.value(QStringLiteral("providerId")).toString().trimmed();
    const QString providerVersion =
            raw.value(QStringLiteral("providerVersion")).toString().trimmed();
    if (providerId.isEmpty() || providerVersion.isEmpty())
        return {};

    QString error;
    QVariantMap descriptor =
            ConnectionTypeSchema::normalizeProviderDescriptor(
                raw, providerId, &error);
    if (descriptor.isEmpty())
        return {};
    descriptor.insert(QStringLiteral("providerVersion"), providerVersion);
    return descriptor;
}

} // namespace

void ConnectionManager::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}

bool ConnectionManager::probeTcpPort(const QString &host, int port, int timeoutMs) const
{
    if (host.trimmed().isEmpty() || !validPort(port))
        return false;
    QTcpSocket socket;
    socket.connectToHost(host, quint16(port));
    const bool connected = socket.waitForConnected(qBound(50, timeoutMs, 5000));
    // 防御部分平台（如 macOS 27 beta）waitForConnected 对被拒连接误报成功：
    // 真实连接的对端端口必等于目标端口，假连接 peerPort 为 0
    const bool valid = connected && socket.peerPort() == quint16(port)
            && socket.state() == QAbstractSocket::ConnectedState;
    if (connected)
        socket.disconnectFromHost();
    return valid;
}

bool ConnectionManager::industrialProtocolsEnabled()
{
#ifdef MACHINEVISION_WITH_INDUSTRIAL_PROTOCOLS
    return true;
#else
    return false;
#endif
}

QString ConnectionManager::validateParameters(const QString &type,
                                              const QVariantMap &params) const
{
    const QVariantMap result = validateConnectionParameters(type, params);
    return result.value(QStringLiteral("ok")).toBool()
            ? QString()
            : result.value(QStringLiteral("error")).toString();
}

QVariantList ConnectionManager::connectionTypes() const
{
    QVariantList result =
            ConnectionTypeSchema::descriptors(industrialProtocolsEnabled());
    if (!m_pluginManager)
        return result;

    QVariantList external;
    if (!QMetaObject::invokeMethod(
                m_pluginManager, "connectionTypeDescriptors",
                Qt::DirectConnection, Q_RETURN_ARG(QVariantList, external))) {
        return result;
    }
    for (const QVariant &entry : std::as_const(external)) {
        const QVariantMap descriptor =
                normalizedProviderDescriptor(entry.toMap());
        if (descriptor.isEmpty())
            continue;
        const QString type =
                descriptor.value(QStringLiteral("type")).toString();
        bool duplicate = false;
        for (const QVariant &existing : std::as_const(result)) {
            if (existing.toMap().value(QStringLiteral("type")).toString()
                    == type) {
                duplicate = true;
                break;
            }
        }
        if (!duplicate)
            result.append(descriptor);
    }
    return result;
}

QVariantMap ConnectionManager::connectionTypeInfo(const QString &type) const
{
    const QVariantMap builtin =
            ConnectionTypeSchema::descriptor(type, industrialProtocolsEnabled());
    if (!builtin.isEmpty() || !m_pluginManager)
        return builtin;

    QVariantMap external;
    if (!QMetaObject::invokeMethod(
                m_pluginManager, "connectionTypeInfo", Qt::DirectConnection,
                Q_RETURN_ARG(QVariantMap, external), Q_ARG(QString, type))) {
        return {};
    }
    const QVariantMap normalized = normalizedProviderDescriptor(external);
    return normalized.value(QStringLiteral("type")).toString() == type
            ? normalized
            : QVariantMap{};
}

QVariantMap ConnectionManager::validateConnectionParameters(
        const QString &type, const QVariantMap &params) const
{
    const bool industrialEnabled = industrialProtocolsEnabled();
    const QVariantMap info = connectionTypeInfo(type);
    if (info.isEmpty()) {
        QString message;
        if (!industrialEnabled && type == QLatin1String("opcua")) {
            message = QStringLiteral("当前构建未启用 OPC UA 支持");
        } else if (!industrialEnabled && type == QLatin1String("ethernetip")) {
            message = QStringLiteral("当前构建未启用 EtherNet/IP 支持");
        } else {
            message = QStringLiteral("不支持的连接类型：%1").arg(type);
        }
        return {
            {QStringLiteral("ok"), false},
            {QStringLiteral("error"), message},
            {QStringLiteral("field"), QStringLiteral("type")},
            {QStringLiteral("code"), QStringLiteral("unsupported")},
            {QStringLiteral("message"), message}
        };
    }
    return ConnectionTypeSchema::validate(info, params);
}

QVariantMap ConnectionManager::normalizeConnectionParameters(
        const QString &type, const QVariantMap &params) const
{
    const QVariantMap info = connectionTypeInfo(type);
    if (info.isEmpty())
        return params;

    QVariantMap result = ConnectionTypeSchema::normalize(info, params);
    result.remove(QStringLiteral("pluginId"));
    result.remove(QStringLiteral("pluginVersion"));
    const QString providerId =
            info.value(QStringLiteral("providerId")).toString();
    if (!providerId.isEmpty()) {
        result.insert(QStringLiteral("providerId"), providerId);
        result.insert(QStringLiteral("providerVersion"),
                      info.value(QStringLiteral("providerVersion")));
    } else {
        // Provider metadata is system-owned. Switching a form back to a
        // built-in protocol must not carry a stale plugin dependency.
        result.remove(QStringLiteral("providerId"));
        result.remove(QStringLiteral("providerVersion"));
    }
    return result;
}

// 构造函数：初始化连接管理器
ConnectionManager::ConnectionManager(QObject *parent)
    : QObject(parent)
{
}

// 析构函数：释放所有连接对象
ConnectionManager::~ConnectionManager()
{
    const QList<ManagedConnection> connections = m_connections.values();
    m_connections.clear();
    m_connectionNames.clear();
    for (ManagedConnection connection : connections) {
        QObject *object = connection.object.data();
        if (!object)
            continue;
        QObject::disconnect(connection.stateConnection);
        QObject::disconnect(connection.destroyedConnection);
        if (!connection.providerId.isEmpty() && m_pluginManager) {
            QMetaObject::invokeMethod(
                    m_pluginManager, "destroyConnection", Qt::DirectConnection,
                    Q_ARG(QString, connection.providerId),
                    Q_ARG(QObject *, object));
        }
        if (!connection.object)
            continue;
        delete connection.object.data();
    }
}

// 获取所有连接的列表，以 QVariantList 形式返回，供 QML 侧使用
QVariantList ConnectionManager::connections() const
{
    QVariantList list;
    for (const ManagedConnection &connection : m_connections) {
        if (connection.object)
            list.append(QVariant::fromValue(connection.object.data()));
    }
    return list;
}

void ConnectionManager::setPluginManager(QObject *manager)
{
    if (m_pluginManager == manager)
        return;

    if (m_pluginManager) {
        releasePluginConnections();
        QObject::disconnect(m_pluginManager, nullptr, this, nullptr);
    }
    m_pluginManager = manager;
    if (m_pluginManager) {
        QObject::connect(m_pluginManager, SIGNAL(pluginsChanged()),
                         this, SLOT(onPluginCatalogChanged()));
        QObject::connect(m_pluginManager, SIGNAL(pluginsAboutToReload()),
                         this, SLOT(releasePluginConnections()),
                         Qt::DirectConnection);
    }
    emit pluginManagerChanged();
    emit connectionTypesChanged();
}

// 创建 Modbus TCP 连接：指定名称、IP、端口和从站 ID
QObject *ConnectionManager::createModbusTcp(const QString &name,
                                            const QString &ip,
                                            int port,
                                            int slaveId)
{
    if (name.trimmed().isEmpty()) {
        setLastError(QStringLiteral("连接名称不能为空"));
        return nullptr;
    }
    if (m_connections.contains(name)) {
        setLastError(QStringLiteral("连接名称已存在：%1").arg(name));
        return nullptr;
    }
    if (ip.trimmed().isEmpty()) {
        setLastError(QStringLiteral("IP 地址不能为空"));
        return nullptr;
    }
    if (!validPort(port)) {
        setLastError(QStringLiteral("端口必须在 1-65535 之间"));
        return nullptr;
    }
    if (!validSlaveId(slaveId)) {
        setLastError(QStringLiteral("Modbus 从站地址必须在 1-247 之间"));
        return nullptr;
    }
    setLastError(QString());

    auto *client = new ModbusTcpClient(this);
    client->setName(name);
    client->setIpAddress(ip);
    client->setPort(port);
    client->setSlaveId(slaveId);

    registerConnection(name, client);
    return client;
}

// 根据类型和参数创建连接：支持 modbusTcp、serial 两种类型
QObject *ConnectionManager::createModbusRtu(const QString &name,
                                            const QString &port,
                                            int baudRate,
                                            int slaveId)
{
    if (name.trimmed().isEmpty()) {
        setLastError(QStringLiteral("连接名称不能为空"));
        return nullptr;
    }
    if (m_connections.contains(name)) {
        setLastError(QStringLiteral("连接名称已存在：%1").arg(name));
        return nullptr;
    }
    if (port.trimmed().isEmpty()) {
        setLastError(QStringLiteral("串口设备不能为空"));
        return nullptr;
    }
    if (baudRate <= 0 || baudRate > 2000000) {
        setLastError(QStringLiteral("波特率无效：%1").arg(baudRate));
        return nullptr;
    }
    if (!validSlaveId(slaveId)) {
        setLastError(QStringLiteral("Modbus 从站地址必须在 1-247 之间"));
        return nullptr;
    }
    setLastError(QString());

    auto *client = new ModbusRtuClient(this);
    client->setName(name);
    client->setPort(port);
    client->setBaudRate(baudRate);
    client->setSlaveId(slaveId);

    registerConnection(name, client);
    return client;
}

QObject *ConnectionManager::createTcp(const QString &name, const QString &ip,
                                      int port, bool autoReconnect)
{
    if (name.trimmed().isEmpty()) {
        setLastError(QStringLiteral("连接名称不能为空"));
        return nullptr;
    }
    const QString error = validateParameters(QStringLiteral("tcp"),
                                             {{QStringLiteral("ip"), ip},
                                              {QStringLiteral("port"), port},
                                              {QStringLiteral("autoReconnect"),
                                               autoReconnect}});
    if (!error.isEmpty()) {
        setLastError(error);
        return nullptr;
    }
    if (m_connections.contains(name)) {
        setLastError(QStringLiteral("连接名称已存在：%1").arg(name));
        return nullptr;
    }
    setLastError(QString());
    auto *connection = new TcpConnection(this);
    connection->setName(name);
    connection->setIpAddress(ip);
    connection->setPort(port);
    connection->setAutoReconnect(autoReconnect);
    registerConnection(name, connection);
    return connection;
}

QObject *ConnectionManager::createUdp(const QString &name, const QString &targetIp,
                                      int targetPort, int localPort)
{
    if (name.trimmed().isEmpty()) {
        setLastError(QStringLiteral("连接名称不能为空"));
        return nullptr;
    }
    const QString error = validateParameters(QStringLiteral("udp"),
                                             {{QStringLiteral("targetIp"), targetIp},
                                              {QStringLiteral("targetPort"), targetPort},
                                              {QStringLiteral("localPort"), localPort}});
    if (!error.isEmpty()) {
        setLastError(error);
        return nullptr;
    }
    if (m_connections.contains(name)) {
        setLastError(QStringLiteral("连接名称已存在：%1").arg(name));
        return nullptr;
    }
    setLastError(QString());
    auto *connection = new UdpConnection(this);
    connection->setName(name);
    connection->setTargetIp(targetIp);
    connection->setTargetPort(targetPort);
    connection->setLocalPort(localPort);
    registerConnection(name, connection);
    return connection;
}

QObject *ConnectionManager::createWebSocket(const QString &name, const QString &url,
                                            bool autoReconnect)
{
    if (name.trimmed().isEmpty()) {
        setLastError(QStringLiteral("连接名称不能为空"));
        return nullptr;
    }
    const QString error = validateParameters(QStringLiteral("websocket"),
                                             {{QStringLiteral("url"), url},
                                              {QStringLiteral("autoReconnect"),
                                               autoReconnect}});
    if (!error.isEmpty()) {
        setLastError(error);
        return nullptr;
    }
    if (m_connections.contains(name)) {
        setLastError(QStringLiteral("连接名称已存在：%1").arg(name));
        return nullptr;
    }
    setLastError(QString());
    auto *connection = new WebSocketConnection(this);
    connection->setName(name);
    connection->setUrl(url);
    connection->setAutoReconnect(autoReconnect);
    registerConnection(name, connection);
    return connection;
}

QObject *ConnectionManager::createOpcUa(const QString &name, const QString &endpoint,
                                       const QString &username, const QString &password)
{
#ifdef MACHINEVISION_WITH_INDUSTRIAL_PROTOCOLS
    if (name.trimmed().isEmpty()) {
        setLastError(QStringLiteral("连接名称不能为空"));
        return nullptr;
    }
    const QString error = validateParameters(QStringLiteral("opcua"),
                                             {{QStringLiteral("endpoint"), endpoint},
                                              {QStringLiteral("username"), username},
                                              {QStringLiteral("password"), password}});
    if (!error.isEmpty() || m_connections.contains(name)) {
        setLastError(error.isEmpty() ? QStringLiteral("连接名称已存在：%1").arg(name) : error);
        return nullptr;
    }
    setLastError(QString());
    auto *connection = new OpcUaConnection(this);
    connection->setName(name);
    connection->setEndpoint(endpoint);
    connection->setUsername(username);
    connection->setPassword(password);
    registerConnection(name, connection);
    return connection;
#else
    Q_UNUSED(name)
    Q_UNUSED(endpoint)
    Q_UNUSED(username)
    Q_UNUSED(password)
    setLastError(QStringLiteral("当前构建未启用 OPC UA 支持"));
    return nullptr;
#endif
}

QObject *ConnectionManager::createEtherNetIp(const QString &name, const QString &gateway,
                                             const QString &path, const QString &plcType,
                                             int timeoutMs)
{
#ifdef MACHINEVISION_WITH_INDUSTRIAL_PROTOCOLS
    if (name.trimmed().isEmpty()) {
        setLastError(QStringLiteral("连接名称不能为空"));
        return nullptr;
    }
    const QString error = validateParameters(
        QStringLiteral("ethernetip"),
        {{QStringLiteral("gateway"), gateway}, {QStringLiteral("path"), path},
         {QStringLiteral("plcType"), plcType},
         {QStringLiteral("timeoutMs"), timeoutMs}});
    if (!error.isEmpty() || m_connections.contains(name)) {
        setLastError(error.isEmpty() ? QStringLiteral("连接名称已存在：%1").arg(name) : error);
        return nullptr;
    }
    setLastError(QString());
    auto *connection = new EtherNetIpConnection(this);
    connection->setName(name);
    connection->setGateway(gateway);
    connection->setPath(path);
    connection->setPlcType(plcType);
    connection->setTimeoutMs(timeoutMs);
    registerConnection(name, connection);
    return connection;
#else
    Q_UNUSED(name)
    Q_UNUSED(gateway)
    Q_UNUSED(path)
    Q_UNUSED(plcType)
    Q_UNUSED(timeoutMs)
    setLastError(QStringLiteral("当前构建未启用 EtherNet/IP 支持"));
    return nullptr;
#endif
}

QObject *ConnectionManager::createMqtt(const QString &name, const QString &host, int port,
                                       const QString &clientId, const QString &username,
                                       const QString &password, int keepAlive)
{
    if (name.trimmed().isEmpty()) {
        setLastError(QStringLiteral("连接名称不能为空"));
        return nullptr;
    }
    const QString error = validateParameters(
        QStringLiteral("mqtt"),
        {{QStringLiteral("host"), host}, {QStringLiteral("port"), port},
         {QStringLiteral("clientId"), clientId},
         {QStringLiteral("username"), username},
         {QStringLiteral("password"), password},
         {QStringLiteral("keepAlive"), keepAlive}});
    if (!error.isEmpty() || m_connections.contains(name)) {
        setLastError(error.isEmpty() ? QStringLiteral("连接名称已存在：%1").arg(name) : error);
        return nullptr;
    }
    setLastError(QString());
    auto *connection = new MqttConnection(this);
    connection->setName(name);
    connection->setHost(host);
    connection->setPort(port);
    connection->setClientId(clientId);
    connection->setUsername(username);
    connection->setPassword(password);
    connection->setKeepAliveSeconds(keepAlive);
    registerConnection(name, connection);
    return connection;
}

QObject *ConnectionManager::createHttp(const QString &name, const QString &baseUrl,
                                       int timeoutMs)
{
    if (name.trimmed().isEmpty()) {
        setLastError(QStringLiteral("连接名称不能为空"));
        return nullptr;
    }
    const QString error = validateParameters(QStringLiteral("http"),
                                             {{QStringLiteral("baseUrl"), baseUrl},
                                              {QStringLiteral("timeoutMs"), timeoutMs}});
    if (!error.isEmpty() || m_connections.contains(name)) {
        setLastError(error.isEmpty() ? QStringLiteral("连接名称已存在：%1").arg(name) : error);
        return nullptr;
    }
    setLastError(QString());
    auto *connection = new HttpConnection(this);
    connection->setName(name);
    connection->setBaseUrl(baseUrl);
    connection->setTimeoutMs(timeoutMs);
    registerConnection(name, connection);
    return connection;
}

QObject *ConnectionManager::createConnection(const QString &name,
                                            const QString &type,
                                            const QVariantMap &params)
{
    const QVariantMap normalized = normalizeConnectionParameters(type, params);
    const QVariantMap validation = validateConnectionParameters(type, normalized);
    if (!validation.value(QStringLiteral("ok")).toBool()) {
        setLastError(validation.value(QStringLiteral("error")).toString());
        return nullptr;
    }

    if (type == "modbusTcp") {
        QObject *mb = createModbusTcp(name,
                               normalized.value(QStringLiteral("ip")).toString(),
                               normalized.value(QStringLiteral("port")).toInt(),
                               normalized.value(QStringLiteral("slaveId")).toInt());
        if (auto *client = qobject_cast<ModbusClientBase *>(mb))
            client->setAutoReconnect(
                normalized.value(QStringLiteral("autoReconnect")).toBool());
        return mb;
    }
    if (type == QLatin1String("modbusRtu")) {
        QObject *conn = createModbusRtu(name,
                               normalized.value(QStringLiteral("port")).toString(),
                               normalized.value(QStringLiteral("baudRate")).toInt(),
                               normalized.value(QStringLiteral("slaveId")).toInt());
        // 应用面板保存的串口帧参数，否则恒跑默认 8N1
        if (auto *rtu = qobject_cast<ModbusRtuClient *>(conn)) {
            rtu->setDataBits(normalized.value(QStringLiteral("dataBits")).toInt());
            rtu->setStopBits(
                normalized.value(QStringLiteral("stopBits")).toString());
            rtu->setParity(
                normalized.value(QStringLiteral("parity")).toString());
            rtu->setAutoReconnect(
                normalized.value(QStringLiteral("autoReconnect")).toBool());
        }
        return conn;
    }

    if (type == "serial") {
        if (name.trimmed().isEmpty()) {
            setLastError(QStringLiteral("连接名称不能为空"));
            return nullptr;
        }
        if (m_connections.contains(name)) {
            setLastError(QStringLiteral("连接名称已存在：%1").arg(name));
            return nullptr;
        }
        setLastError(QString());
        auto *conn = new SerialConnection(this);
        conn->setName(name);
        conn->setPort(normalized.value(QStringLiteral("port")).toString());
        conn->setBaudRate(normalized.value(QStringLiteral("baudRate")).toInt());
        conn->setDataBits(normalized.value(QStringLiteral("dataBits")).toInt());
        conn->setStopBits(normalized.value(QStringLiteral("stopBits")).toString());
        conn->setParity(normalized.value(QStringLiteral("parity")).toString());
        registerConnection(name, conn);
        return conn;
    }

    if (type == QLatin1String("opcua")) {
        return createOpcUa(name,
                           normalized.value(QStringLiteral("endpoint")).toString(),
                           normalized.value(QStringLiteral("username")).toString(),
                           normalized.value(QStringLiteral("password")).toString());
    }
    if (type == QLatin1String("ethernetip")) {
        return createEtherNetIp(name,
                                normalized.value(QStringLiteral("gateway")).toString(),
                                normalized.value(QStringLiteral("path")).toString(),
                                normalized.value(QStringLiteral("plcType")).toString(),
                                normalized.value(QStringLiteral("timeoutMs")).toInt());
    }
    if (type == QLatin1String("mqtt")) {
        return createMqtt(name,
                          normalized.value(QStringLiteral("host")).toString(),
                          normalized.value(QStringLiteral("port")).toInt(),
                          normalized.value(QStringLiteral("clientId")).toString(),
                          normalized.value(QStringLiteral("username")).toString(),
                          normalized.value(QStringLiteral("password")).toString(),
                          normalized.value(QStringLiteral("keepAlive")).toInt());
    }
    if (type == QLatin1String("http")) {
        return createHttp(name,
                          normalized.value(QStringLiteral("baseUrl")).toString(),
                          normalized.value(QStringLiteral("timeoutMs")).toInt());
    }
    if (type == QLatin1String("tcp")) {
        return createTcp(name,
                         normalized.value(QStringLiteral("ip")).toString(),
                         normalized.value(QStringLiteral("port")).toInt(),
                         normalized.value(QStringLiteral("autoReconnect")).toBool());
    }
    if (type == QLatin1String("udp")) {
        return createUdp(name,
                         normalized.value(QStringLiteral("targetIp")).toString(),
                         normalized.value(QStringLiteral("targetPort")).toInt(),
                         normalized.value(QStringLiteral("localPort")).toInt());
    }
    if (type == QLatin1String("websocket")) {
        return createWebSocket(
            name, normalized.value(QStringLiteral("url")).toString(),
            normalized.value(QStringLiteral("autoReconnect")).toBool());
    }

    if (!m_pluginManager) {
        setLastError(QStringLiteral("不支持的连接类型：%1").arg(type));
        return nullptr;
    }
    if (name.trimmed().isEmpty()) {
        setLastError(QStringLiteral("连接名称不能为空"));
        return nullptr;
    }
    if (m_connections.contains(name)) {
        setLastError(QStringLiteral("连接名称已存在：%1").arg(name));
        return nullptr;
    }

    const QVariantMap descriptor = connectionTypeInfo(type);
    const QString providerId =
            descriptor.value(QStringLiteral("providerId")).toString();
    if (providerId.isEmpty()) {
        setLastError(QStringLiteral("不支持的连接类型：%1").arg(type));
        return nullptr;
    }

    QVariantMap result;
    if (!QMetaObject::invokeMethod(
                m_pluginManager, "createConnectionByType", Qt::DirectConnection,
                Q_RETURN_ARG(QVariantMap, result), Q_ARG(QString, name),
                Q_ARG(QString, type), Q_ARG(QVariantMap, normalized))) {
        setLastError(QStringLiteral("连接 Provider 调用失败：%1").arg(providerId));
        return nullptr;
    }
    if (!result.value(QStringLiteral("ok")).toBool()) {
        QString error = result.value(QStringLiteral("error")).toString();
        if (error.isEmpty())
            error = QStringLiteral("连接 Provider 未能创建 %1").arg(name);
        setLastError(error);
        return nullptr;
    }

    QObject *connection =
            result.value(QStringLiteral("connection")).value<QObject *>();
    if (!hasConnectionContract(connection, type, name)) {
        if (connection) {
            QMetaObject::invokeMethod(
                m_pluginManager, "destroyConnection", Qt::DirectConnection,
                Q_ARG(QString, providerId), Q_ARG(QObject *, connection));
        }
        setLastError(QStringLiteral("连接 Provider 返回了不符合契约的对象：%1")
                         .arg(type));
        return nullptr;
    }

    setLastError(QString());
    registerConnection(name, connection, providerId);
    return connection;
}

// 根据名称删除指定的连接
void ConnectionManager::removeConnection(const QString &name)
{
    removeManagedConnection(name, true);
}

bool ConnectionManager::removeManagedConnection(const QString &name,
                                                bool emitChange)
{
    auto iterator = m_connections.find(name);
    if (iterator == m_connections.end())
        return true;

    ManagedConnection record = iterator.value();
    m_connections.erase(iterator);
    QObject *object = record.object.data();
    if (object) {
        bool destroyedByProvider = false;
        if (!record.providerId.isEmpty()) {
            destroyedByProvider = false;
            if (m_pluginManager) {
                QMetaObject::invokeMethod(
                    m_pluginManager, "destroyConnection",
                    Qt::DirectConnection,
                    Q_ARG(QString, record.providerId),
                    Q_ARG(QObject *, object));
                destroyedByProvider = record.object.isNull();
            }
        } else {
            delete object;
            destroyedByProvider = true;
        }

        if (!destroyedByProvider) {
            // Keep the object addressable if a broken Provider deferred
            // destruction. PluginManager will refuse to unload its library.
            m_connections.insert(name, record);
            if (emitChange)
                emit connectionsChanged();
            setLastError(
                QStringLiteral("连接 Provider 未同步销毁对象：%1")
                    .arg(record.providerId));
            return false;
        }
        QObject::disconnect(record.stateConnection);
        QObject::disconnect(record.destroyedConnection);
        m_connectionNames.remove(object);
    }

    if (emitChange)
        emit connectionsChanged();
    return true;
}

void ConnectionManager::registerConnection(const QString &name,
                                           QObject *connection,
                                           const QString &providerId)
{
    if (!connection)
        return;

    ManagedConnection managed;
    managed.object = connection;
    managed.providerId = providerId;
    managed.stateConnection = QObject::connect(
        connection, SIGNAL(connectedChanged()), this,
        SLOT(onConnectionConnectedChanged()), Qt::DirectConnection);
    managed.destroyedConnection = QObject::connect(
        connection, &QObject::destroyed, this, [this, connection]() {
        const QString connectionName = m_connectionNames.take(connection);
        if (connectionName.isEmpty())
            return;
        auto iterator = m_connections.find(connectionName);
        if (iterator == m_connections.end()
                || iterator.value().object.data() != connection) {
            return;
        }
        m_connections.erase(iterator);
        emit connectionsChanged();
    });
    m_connections.insert(name, managed);
    m_connectionNames.insert(connection, name);
    emit connectionsChanged();
}

// 根据名称查找并返回连接对象
QObject *ConnectionManager::connection(const QString &name) const
{
    const auto iterator = m_connections.constFind(name);
    return iterator == m_connections.cend()
            ? nullptr : iterator.value().object.data();
}

QStringList ConnectionManager::serialPorts() const
{
    QStringList ports;
    const QList<QSerialPortInfo> infos = QSerialPortInfo::availablePorts();
    for (const QSerialPortInfo &info : infos) {
        const QString location = info.systemLocation();
        if (!location.isEmpty() && !ports.contains(location))
            ports.append(location);
    }
    ports.sort(Qt::CaseInsensitive);
    return ports;
}

bool ConnectionManager::hasConnectionContract(
        QObject *connection, const QString &type, const QString &name) const
{
    if (!connection || connection->thread() != thread())
        return false;
    const QMetaObject *meta = connection->metaObject();
    const char *properties[] = {
        "name", "connected", "statusText", "connectionType"
    };
    for (const char *property : properties) {
        if (meta->indexOfProperty(property) < 0)
            return false;
    }
    if (meta->indexOfSignal("nameChanged()") < 0
            || meta->indexOfSignal("connectedChanged()") < 0
            || meta->indexOfSignal("statusTextChanged()") < 0
            || meta->indexOfMethod("connect()") < 0
            || meta->indexOfMethod("disconnect()") < 0) {
        return false;
    }
    return connection->property("name").toString() == name
            && connection->property("connectionType").toString() == type;
}

void ConnectionManager::onConnectionConnectedChanged()
{
    QObject *connection = sender();
    const QString name = m_connectionNames.value(connection);
    if (!name.isEmpty())
        emit connectionStateChanged(name);
}

void ConnectionManager::onPluginCatalogChanged()
{
    emit connectionTypesChanged();
}

void ConnectionManager::releasePluginConnections()
{
    QStringList names;
    for (auto iterator = m_connections.cbegin();
         iterator != m_connections.cend(); ++iterator) {
        if (!iterator.value().providerId.isEmpty())
            names.append(iterator.key());
    }
    if (names.isEmpty())
        return;

    bool changed = false;
    for (const QString &name : std::as_const(names)) {
        auto iterator = m_connections.find(name);
        if (iterator == m_connections.end()
                || iterator.value().providerId.isEmpty()) {
            continue;
        }
        changed = removeManagedConnection(name, false) || changed;
    }
    if (changed)
        emit connectionsChanged();
}
