#include "ConnectionTypeSchema.h"

#include <QMetaType>
#include <QRegularExpression>
#include <QSet>
#include <QStringList>

#include <cmath>

namespace {

QVariantMap localizedLabels(const QString &zh, const QString &en)
{
    return {
        {QStringLiteral("zh"), zh},
        {QStringLiteral("en"), en}
    };
}

QVariantMap makeOption(const QVariant &value, const QString &zhLabel,
                       const QString &enLabel)
{
    return {
        {QStringLiteral("value"), value},
        {QStringLiteral("label"), zhLabel},
        {QStringLiteral("labels"), localizedLabels(zhLabel, enLabel)}
    };
}

QVariantMap makeOption(const QVariant &value)
{
    const QString text = value.toString();
    return makeOption(value, text, text);
}

class FieldBuilder
{
public:
    FieldBuilder(const QString &key, const QString &type, const QString &label,
                 const QString &enLabel, const QVariant &defaultValue)
    {
        m_field = {
            {QStringLiteral("key"), key},
            {QStringLiteral("type"), type},
            {QStringLiteral("label"), label},
            {QStringLiteral("labels"), localizedLabels(label, enLabel)},
            {QStringLiteral("default"), defaultValue},
            {QStringLiteral("required"), false},
            {QStringLiteral("integer"), false},
            {QStringLiteral("prefixes"), QVariantList{}},
            {QStringLiteral("suggestions"), QVariantList{}},
            {QStringLiteral("options"), QVariantList{}},
            {QStringLiteral("editable"), false},
            {QStringLiteral("refreshable"), false},
            {QStringLiteral("secret"), false},
            {QStringLiteral("site"), false},
            {QStringLiteral("asset"), false},
            {QStringLiteral("runtimeProperty"), key},
            {QStringLiteral("help"), label},
            {QStringLiteral("tooltip"), label}
        };
    }

    FieldBuilder &required(bool value = true)
    {
        m_field.insert(QStringLiteral("required"), value);
        return *this;
    }

    FieldBuilder &editable(bool value = true)
    {
        m_field.insert(QStringLiteral("editable"), value);
        return *this;
    }

    FieldBuilder &refreshable(bool value = true)
    {
        m_field.insert(QStringLiteral("refreshable"), value);
        return *this;
    }

    FieldBuilder &secret(bool value = true)
    {
        m_field.insert(QStringLiteral("secret"), value);
        return *this;
    }

    FieldBuilder &site(bool value = true)
    {
        m_field.insert(QStringLiteral("site"), value);
        return *this;
    }

    FieldBuilder &asset(bool value = true)
    {
        m_field.insert(QStringLiteral("asset"), value);
        return *this;
    }

    FieldBuilder &runtimeProperty(const QString &property)
    {
        m_field.insert(QStringLiteral("runtimeProperty"), property);
        return *this;
    }

    FieldBuilder &minimum(int value)
    {
        m_field.insert(QStringLiteral("min"), value);
        return *this;
    }

    FieldBuilder &maximum(int value)
    {
        m_field.insert(QStringLiteral("max"), value);
        return *this;
    }

    FieldBuilder &integer(bool value = true)
    {
        m_field.insert(QStringLiteral("integer"), value);
        return *this;
    }

    FieldBuilder &prefixes(const QStringList &values)
    {
        QVariantList list;
        for (const QString &value : values)
            list.append(value);
        m_field.insert(QStringLiteral("prefixes"), list);
        return *this;
    }

    FieldBuilder &suggestions(const QVariantList &values)
    {
        m_field.insert(QStringLiteral("suggestions"), values);
        return *this;
    }

    FieldBuilder &options(const QVariantList &values)
    {
        m_field.insert(QStringLiteral("options"), values);
        return *this;
    }

    FieldBuilder &help(const QString &text)
    {
        m_field.insert(QStringLiteral("help"), text);
        return *this;
    }

    FieldBuilder &tooltip(const QString &text)
    {
        m_field.insert(QStringLiteral("tooltip"), text);
        return *this;
    }

    QVariantMap build() const { return m_field; }

private:
    QVariantMap m_field;
};

QVariantMap makeDescriptor(const QString &type, const QString &label,
                           const QString &enLabel, const QString &summary,
                           const QVariantList &fields)
{
    return {
        {QStringLiteral("type"), type},
        {QStringLiteral("label"), label},
        {QStringLiteral("labels"), localizedLabels(label, enLabel)},
        {QStringLiteral("summary"), summary},
        {QStringLiteral("fields"), fields}
    };
}

QVariantList serialFrameFields(const QString &portHelp, const QString &baudTooltip)
{
    const QVariantList baudSuggestions{
        2400, 4800, 9600, 14400, 19200, 38400, 57600,
        115200, 230400, 460800, 921600
    };
    return {
        FieldBuilder(QStringLiteral("port"), QStringLiteral("serialPort"),
                     QStringLiteral("端口号"), QStringLiteral("Port"),
                     QStringLiteral("COM1"))
            .required()
            .editable()
            .refreshable()
            .site()
            .help(portHelp)
            .tooltip(QStringLiteral("可选择探测到的端口，或直接输入自定义端口路径"))
            .build(),
        FieldBuilder(QStringLiteral("baudRate"), QStringLiteral("number"),
                     QStringLiteral("波特率"), QStringLiteral("Baud Rate"), 115200)
            .editable()
            .minimum(1)
            .maximum(2000000)
            .integer()
            .suggestions(baudSuggestions)
            .tooltip(baudTooltip)
            .build(),
        FieldBuilder(QStringLiteral("dataBits"), QStringLiteral("select"),
                     QStringLiteral("数据位"), QStringLiteral("Data Bits"), 8)
            .minimum(5)
            .maximum(8)
            .integer()
            .options({
                makeOption(5), makeOption(6), makeOption(7), makeOption(8)
            })
            .build(),
        FieldBuilder(QStringLiteral("stopBits"), QStringLiteral("select"),
                     QStringLiteral("停止位"), QStringLiteral("Stop Bits"),
                     QStringLiteral("1"))
            .options({
                makeOption(QStringLiteral("1")),
                makeOption(QStringLiteral("1.5")),
                makeOption(QStringLiteral("2"))
            })
            .build(),
        FieldBuilder(QStringLiteral("parity"), QStringLiteral("select"),
                     QStringLiteral("校验位"), QStringLiteral("Parity"),
                     QStringLiteral("None"))
            .options({
                makeOption(QStringLiteral("None")),
                makeOption(QStringLiteral("Even")),
                makeOption(QStringLiteral("Odd")),
                makeOption(QStringLiteral("Mark")),
                makeOption(QStringLiteral("Space"))
            })
            .build()
    };
}

QVariantList buildDescriptors()
{
    const QString serialPortHelp = QStringLiteral("串口端口");
    const QString baudTooltip =
            QStringLiteral("可选择常用波特率，或直接输入 1 到 2000000 的整数");
    const QString opcSecurityHelp =
            QStringLiteral("安全策略：None（匿名或用户名密码）；加密策略需另装 open62541 加密后端");
    const QString plcTagHelp =
            QStringLiteral("基于 libplctag；标签读写需在脚本/页面里指定标签名（如 MyTag 或 Program:MainProgram.Tag）");

    QVariantList serialFields = serialFrameFields(serialPortHelp, baudTooltip);

    QVariantList modbusRtuFields = serialFields;
    modbusRtuFields.append(
        FieldBuilder(QStringLiteral("slaveId"), QStringLiteral("number"),
                     QStringLiteral("从站 ID"), QStringLiteral("Slave ID"), 1)
            .editable()
            .minimum(1)
            .maximum(247)
            .integer()
            .build());
    modbusRtuFields.append(
        FieldBuilder(QStringLiteral("autoReconnect"), QStringLiteral("boolean"),
                     QStringLiteral("断线自动重连"),
                     QStringLiteral("Auto-reconnect on disconnect"), false)
            .build());

    const QVariantList modbusTcpFields{
        FieldBuilder(QStringLiteral("ip"), QStringLiteral("string"),
                     QStringLiteral("IP 地址"), QStringLiteral("IP Address"),
                     QStringLiteral("127.0.0.1"))
            .required()
            .editable()
            .site()
            .runtimeProperty(QStringLiteral("ipAddress"))
            .build(),
        FieldBuilder(QStringLiteral("port"), QStringLiteral("number"),
                     QStringLiteral("端口号"), QStringLiteral("Port"), 502)
            .required()
            .editable()
            .minimum(1)
            .maximum(65535)
            .integer()
            .site()
            .build(),
        FieldBuilder(QStringLiteral("slaveId"), QStringLiteral("number"),
                     QStringLiteral("从站 ID"), QStringLiteral("Slave ID"), 1)
            .required()
            .editable()
            .minimum(1)
            .maximum(247)
            .integer()
            .build(),
        FieldBuilder(QStringLiteral("autoReconnect"), QStringLiteral("boolean"),
                     QStringLiteral("断线自动重连"),
                     QStringLiteral("Auto-reconnect on disconnect"), false)
            .build()
    };

    const QVariantList tcpFields{
        FieldBuilder(QStringLiteral("ip"), QStringLiteral("string"),
                     QStringLiteral("IP 地址"), QStringLiteral("IP Address"),
                     QStringLiteral("127.0.0.1"))
            .required()
            .editable()
            .site()
            .runtimeProperty(QStringLiteral("ipAddress"))
            .build(),
        FieldBuilder(QStringLiteral("port"), QStringLiteral("number"),
                     QStringLiteral("端口号"), QStringLiteral("Port"), 9000)
            .editable()
            .minimum(1)
            .maximum(65535)
            .integer()
            .site()
            .build(),
        FieldBuilder(QStringLiteral("autoReconnect"), QStringLiteral("boolean"),
                     QStringLiteral("自动重连"), QStringLiteral("Auto reconnect"), false)
            .build()
    };

    const QVariantList udpFields{
        FieldBuilder(QStringLiteral("targetIp"), QStringLiteral("string"),
                     QStringLiteral("目标 IP"), QStringLiteral("Target IP"),
                     QStringLiteral("127.0.0.1"))
            .required()
            .editable()
            .site()
            .build(),
        FieldBuilder(QStringLiteral("targetPort"), QStringLiteral("number"),
                     QStringLiteral("目标端口"), QStringLiteral("Target port"), 9001)
            .editable()
            .minimum(1)
            .maximum(65535)
            .integer()
            .site()
            .build(),
        FieldBuilder(QStringLiteral("localPort"), QStringLiteral("number"),
                     QStringLiteral("本机端口"), QStringLiteral("Local port"), 0)
            .editable()
            .minimum(0)
            .maximum(65535)
            .integer()
            .site()
            .build()
    };

    const QVariantList websocketFields{
        FieldBuilder(QStringLiteral("url"), QStringLiteral("string"),
                     QStringLiteral("地址"), QStringLiteral("Address"),
                     QStringLiteral("ws://127.0.0.1:8080"))
            .required()
            .editable()
            .prefixes({QStringLiteral("ws://"), QStringLiteral("wss://")})
            .site()
            .build(),
        FieldBuilder(QStringLiteral("autoReconnect"), QStringLiteral("boolean"),
                     QStringLiteral("自动重连"), QStringLiteral("Auto reconnect"), false)
            .build()
    };

    const QVariantList opcUaFields{
        FieldBuilder(QStringLiteral("endpoint"), QStringLiteral("string"),
                     QStringLiteral("地址"), QStringLiteral("Address"),
                     QStringLiteral("opc.tcp://127.0.0.1:4840"))
            .required()
            .editable()
            .prefixes({QStringLiteral("opc.tcp://")})
            .site()
            .help(opcSecurityHelp)
            .tooltip(opcSecurityHelp)
            .build(),
        FieldBuilder(QStringLiteral("username"), QStringLiteral("string"),
                     QStringLiteral("用户名"), QStringLiteral("Username"),
                     QString())
            .editable()
            .secret()
            .build(),
        FieldBuilder(QStringLiteral("password"), QStringLiteral("password"),
                     QStringLiteral("密码"), QStringLiteral("Password"),
                     QString())
            .editable()
            .secret()
            .build()
    };

    const QVariantList etherNetIpFields{
        FieldBuilder(QStringLiteral("gateway"), QStringLiteral("string"),
                     QStringLiteral("网关 IP"), QStringLiteral("Gateway IP"),
                     QStringLiteral("192.168.1.10"))
            .required()
            .editable()
            .site()
            .build(),
        FieldBuilder(QStringLiteral("path"), QStringLiteral("string"),
                     QStringLiteral("路径"), QStringLiteral("Path"),
                     QStringLiteral("1,0"))
            .required()
            .editable()
            .help(plcTagHelp)
            .tooltip(plcTagHelp)
            .build(),
        FieldBuilder(QStringLiteral("plcType"), QStringLiteral("select"),
                     QStringLiteral("PLC 类型"), QStringLiteral("PLC type"),
                     QStringLiteral("ControlLogix"))
            .options({
                makeOption(QStringLiteral("ControlLogix")),
                makeOption(QStringLiteral("CompactLogix")),
                makeOption(QStringLiteral("PLC5")),
                makeOption(QStringLiteral("SLC"))
            })
            .build(),
        FieldBuilder(QStringLiteral("timeoutMs"), QStringLiteral("number"),
                     QStringLiteral("超时 ms"), QStringLiteral("Timeout (ms)"), 3000)
            .editable()
            .minimum(100)
            .maximum(60000)
            .integer()
            .build()
    };

    const QVariantList mqttFields{
        FieldBuilder(QStringLiteral("host"), QStringLiteral("string"),
                     QStringLiteral("Broker"), QStringLiteral("Broker"),
                     QStringLiteral("127.0.0.1"))
            .required()
            .editable()
            .site()
            .build(),
        FieldBuilder(QStringLiteral("port"), QStringLiteral("number"),
                     QStringLiteral("端口号"), QStringLiteral("Port"), 1883)
            .editable()
            .minimum(1)
            .maximum(65535)
            .integer()
            .site()
            .build(),
        FieldBuilder(QStringLiteral("clientId"), QStringLiteral("string"),
                     QStringLiteral("Client ID"), QStringLiteral("Client ID"),
                     QStringLiteral("machinevision"))
            .required()
            .editable()
            .build(),
        FieldBuilder(QStringLiteral("username"), QStringLiteral("string"),
                     QStringLiteral("用户名"), QStringLiteral("Username"),
                     QString())
            .editable()
            .secret()
            .build(),
        FieldBuilder(QStringLiteral("password"), QStringLiteral("password"),
                     QStringLiteral("密码"), QStringLiteral("Password"),
                     QString())
            .editable()
            .secret()
            .build(),
        FieldBuilder(QStringLiteral("keepAlive"), QStringLiteral("number"),
                     QStringLiteral("Keep Alive s"), QStringLiteral("Keep alive (s)"), 60)
            .editable()
            .minimum(5)
            .maximum(3600)
            .integer()
            .runtimeProperty(QStringLiteral("keepAliveSeconds"))
            .build()
    };

    const QVariantList httpFields{
        FieldBuilder(QStringLiteral("baseUrl"), QStringLiteral("string"),
                     QStringLiteral("地址"), QStringLiteral("Address"),
                     QStringLiteral("http://127.0.0.1:8080"))
            .required()
            .editable()
            .prefixes({QStringLiteral("http://"), QStringLiteral("https://")})
            .site()
            .build(),
        FieldBuilder(QStringLiteral("timeoutMs"), QStringLiteral("number"),
                     QStringLiteral("超时 ms"), QStringLiteral("Timeout (ms)"), 5000)
            .editable()
            .minimum(100)
            .maximum(60000)
            .integer()
            .build()
    };

    return {
        makeDescriptor(QStringLiteral("serial"), QStringLiteral("串口"),
                       QStringLiteral("Serial Port"),
                       QStringLiteral("{port} · {baudRate}"), serialFields),
        makeDescriptor(QStringLiteral("modbusRtu"), QStringLiteral("Modbus RTU"),
                       QStringLiteral("Modbus RTU"),
                       QStringLiteral("{port} · {baudRate}"), modbusRtuFields),
        makeDescriptor(QStringLiteral("modbusTcp"), QStringLiteral("Modbus TCP"),
                       QStringLiteral("Modbus TCP"),
                       QStringLiteral("{ip}:{port}"), modbusTcpFields),
        makeDescriptor(QStringLiteral("tcp"), QStringLiteral("TCP"),
                       QStringLiteral("TCP"), QStringLiteral("{ip}:{port}"), tcpFields),
        makeDescriptor(QStringLiteral("udp"), QStringLiteral("UDP"),
                       QStringLiteral("UDP"), QStringLiteral("{targetIp}:{targetPort}"),
                       udpFields),
        makeDescriptor(QStringLiteral("websocket"), QStringLiteral("WebSocket"),
                       QStringLiteral("WebSocket"), QStringLiteral("{url}"),
                       websocketFields),
        makeDescriptor(QStringLiteral("opcua"), QStringLiteral("OPC UA"),
                       QStringLiteral("OPC UA"), QStringLiteral("{endpoint}"),
                       opcUaFields),
        makeDescriptor(QStringLiteral("ethernetip"), QStringLiteral("EtherNet/IP"),
                       QStringLiteral("EtherNet/IP"), QStringLiteral("{gateway}"),
                       etherNetIpFields),
        makeDescriptor(QStringLiteral("mqtt"), QStringLiteral("MQTT"),
                       QStringLiteral("MQTT"), QStringLiteral("{host}:{port}"),
                       mqttFields),
        makeDescriptor(QStringLiteral("http"), QStringLiteral("HTTP"),
                       QStringLiteral("HTTP"), QStringLiteral("{baseUrl}"), httpFields)
    };
}

const QVariantList &allDescriptors()
{
    static const QVariantList descriptors = buildDescriptors();
    return descriptors;
}

QVariantMap successResult()
{
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("error"), QString()},
        {QStringLiteral("field"), QString()},
        {QStringLiteral("code"), QString()},
        {QStringLiteral("message"), QString()}
    };
}

QVariantMap failureResult(const QString &field, const QString &code,
                          const QString &message)
{
    return {
        {QStringLiteral("ok"), false},
        {QStringLiteral("error"), message},
        {QStringLiteral("field"), field},
        {QStringLiteral("code"), code},
        {QStringLiteral("message"), message}
    };
}

QVariantMap fieldByKey(const QVariantMap &descriptor, const QString &key,
                       bool caseInsensitive = false)
{
    const QVariantList fields = descriptor.value(QStringLiteral("fields")).toList();
    for (const QVariant &entry : fields) {
        const QVariantMap field = entry.toMap();
        const QString fieldKey = field.value(QStringLiteral("key")).toString();
        if (fieldKey == key
                || (caseInsensitive
                    && fieldKey.compare(key, Qt::CaseInsensitive) == 0)) {
            return field;
        }
    }
    return {};
}

bool numericValue(const QVariant &value, double *number)
{
    if (!value.isValid() || value.isNull())
        return false;
    const int type = value.typeId();
    if (type == QMetaType::Bool)
        return false;
    if (type == QMetaType::Int || type == QMetaType::UInt
            || type == QMetaType::Long || type == QMetaType::ULong
            || type == QMetaType::LongLong || type == QMetaType::ULongLong
            || type == QMetaType::Double || type == QMetaType::Float) {
        bool ok = false;
        const double parsed = value.toDouble(&ok);
        if (ok && std::isfinite(parsed)) {
            if (number)
                *number = parsed;
            return true;
        }
        return false;
    }
    if (type == QMetaType::QString) {
        const QString text = value.toString().trimmed();
        if (text.isEmpty())
            return false;
        bool ok = false;
        const double parsed = text.toDouble(&ok);
        if (ok && std::isfinite(parsed)) {
            if (number)
                *number = parsed;
            return true;
        }
    }
    return false;
}

bool isNearInteger(double value)
{
    return std::abs(value - std::round(value)) <= 1e-9;
}

bool optionValueEquals(const QVariant &left, const QVariant &right)
{
    if (left.typeId() == QMetaType::Bool || right.typeId() == QMetaType::Bool)
        return left.typeId() == QMetaType::Bool
                && right.typeId() == QMetaType::Bool
                && left.toBool() == right.toBool();
    double leftNumber = 0.0;
    double rightNumber = 0.0;
    if (numericValue(left, &leftNumber) && numericValue(right, &rightNumber))
        return leftNumber == rightNumber;
    return left.toString() == right.toString();
}

QString compactNumber(const QVariant &value)
{
    double number = 0.0;
    if (numericValue(value, &number) && isNearInteger(number))
        return QString::number(qint64(number));
    return value.toString();
}

QString optionValuesText(const QVariantMap &field)
{
    QStringList values;
    const QVariantList options = field.value(QStringLiteral("options")).toList();
    for (const QVariant &entry : options) {
        const QVariantMap option = entry.toMap();
        values.append(option.value(QStringLiteral("value")).toString());
    }
    if (values.isEmpty())
        return field.value(QStringLiteral("label")).toString();
    if (values.size() == 1)
        return values.first();
    const QString last = values.takeLast();
    return values.join(QStringLiteral("、")) + QStringLiteral(" 或 ") + last;
}

QString descriptorLabel(const QVariantMap &descriptor)
{
    QString label = descriptor.value(QStringLiteral("label")).toString().trimmed();
    if (label.isEmpty())
        label = descriptor.value(QStringLiteral("type")).toString().trimmed();
    return label;
}

QString fieldLabel(const QVariantMap &field)
{
    QString label = field.value(QStringLiteral("label")).toString().trimmed();
    if (label.isEmpty())
        label = field.value(QStringLiteral("key")).toString();
    return label;
}

QString requiredMessage(const QVariantMap &descriptor, const QVariantMap &field)
{
    if (field.value(QStringLiteral("type")).toString()
            == QLatin1String("serialPort")) {
        return QStringLiteral("串口设备不能为空");
    }
    return QStringLiteral("%1 %2不能为空")
            .arg(descriptorLabel(descriptor), fieldLabel(field));
}

QString numberTypeMessage(const QVariantMap &descriptor, const QVariantMap &field)
{
    return QStringLiteral("%1 %2格式无效")
            .arg(descriptorLabel(descriptor), fieldLabel(field));
}

bool strictNumber(const QVariant &value, double *number)
{
    switch (value.typeId()) {
    case QMetaType::Int:
    case QMetaType::UInt:
    case QMetaType::LongLong:
    case QMetaType::ULongLong:
    case QMetaType::Float:
    case QMetaType::Double:
        if (number)
            *number = value.toDouble();
        return true;
    default:
        return false;
    }
}

bool optionalBoolean(const QVariantMap &object, const QString &key,
                     bool defaultValue, bool *value, QString *error,
                     const QString &context)
{
    if (!object.contains(key)) {
        *value = defaultValue;
        return true;
    }
    const QVariant raw = object.value(key);
    if (raw.typeId() != QMetaType::Bool) {
        *error = QStringLiteral("%1 的 %2 必须是布尔值").arg(context, key);
        return false;
    }
    *value = raw.toBool();
    return true;
}

QVariantMap localizedLabelsWithFallback(const QVariant &rawLabels,
                                        const QString &label)
{
    QVariantMap result;
    if (rawLabels.typeId() == QMetaType::QVariantMap)
        result = rawLabels.toMap();
    if (!result.contains(QStringLiteral("zh"))
            || result.value(QStringLiteral("zh")).toString().trimmed().isEmpty()) {
        result.insert(QStringLiteral("zh"), label);
    }
    if (!result.contains(QStringLiteral("en"))
            || result.value(QStringLiteral("en")).toString().trimmed().isEmpty()) {
        result.insert(QStringLiteral("en"), label);
    }
    return result;
}

bool descriptorValueMatchesType(const QString &type, const QVariant &value)
{
    if (type == QLatin1String("number"))
        return strictNumber(value, nullptr);
    if (type == QLatin1String("boolean"))
        return value.typeId() == QMetaType::Bool;
    return value.typeId() == QMetaType::QString;
}

bool selectValueMatchesType(const QVariant &value)
{
    return value.typeId() == QMetaType::QString
            || value.typeId() == QMetaType::Bool
            || strictNumber(value, nullptr);
}

bool normalizeProviderField(const QVariant &rawEntry, QVariantMap *normalized,
                            QString *error)
{
    if (rawEntry.typeId() != QMetaType::QVariantMap) {
        *error = QStringLiteral("连接描述符字段必须是对象");
        return false;
    }

    const QVariantMap raw = rawEntry.toMap();
    QVariantMap field = raw;
    const QString key = raw.value(QStringLiteral("key")).toString().trimmed();
    static const QRegularExpression keyPattern(
        QStringLiteral("^[A-Za-z_][A-Za-z0-9_]*$"));
    if (!keyPattern.match(key).hasMatch()) {
        *error = QStringLiteral("连接描述符字段 key 无效：%1").arg(key);
        return false;
    }
    static const QStringList reservedKeys{
        QStringLiteral("type"), QStringLiteral("name"),
        QStringLiteral("providerId"), QStringLiteral("pluginId"),
        QStringLiteral("providerVersion"), QStringLiteral("pluginVersion"),
        QStringLiteral("autoConnect"), QStringLiteral("createdAt"),
        QStringLiteral("connected"), QStringLiteral("statusText"),
        QStringLiteral("connectionType")
    };
    if (reservedKeys.contains(key)) {
        *error = QStringLiteral("连接描述符字段 key 使用了保留名称：%1").arg(key);
        return false;
    }

    const QString type = raw.value(QStringLiteral("type")).toString().trimmed();
    static const QStringList supportedTypes{
        QStringLiteral("string"), QStringLiteral("password"),
        QStringLiteral("number"), QStringLiteral("boolean"),
        QStringLiteral("select"), QStringLiteral("serialPort")
    };
    if (!supportedTypes.contains(type)) {
        *error = QStringLiteral("连接字段 %1 的类型不受支持：%2").arg(key, type);
        return false;
    }

    QString label = raw.value(QStringLiteral("label")).toString().trimmed();
    if (label.isEmpty())
        label = key;
    const QVariantMap labels =
            localizedLabelsWithFallback(raw.value(QStringLiteral("labels")), label);
    field.insert(QStringLiteral("key"), key);
    field.insert(QStringLiteral("type"), type);
    field.insert(QStringLiteral("label"), label);
    field.insert(QStringLiteral("labels"), labels);

    const QString context = QStringLiteral("连接字段 %1").arg(key);
    const QList<QPair<QString, bool>> booleanFields{
        {QStringLiteral("required"), false},
        {QStringLiteral("editable"), false},
        {QStringLiteral("refreshable"), false},
        {QStringLiteral("secret"), false},
        {QStringLiteral("site"), false},
        {QStringLiteral("asset"), false},
        {QStringLiteral("integer"), false}
    };
    for (const auto &booleanField : booleanFields) {
        bool value = false;
        if (!optionalBoolean(raw, booleanField.first, booleanField.second, &value,
                             error, context)) {
            return false;
        }
        field.insert(booleanField.first, value);
    }

    QVariantList prefixes;
    if (raw.contains(QStringLiteral("prefixes"))) {
        if (raw.value(QStringLiteral("prefixes")).typeId()
                != QMetaType::QVariantList) {
            *error = QStringLiteral("%1 的 prefixes 必须是数组").arg(context);
            return false;
        }
        prefixes = raw.value(QStringLiteral("prefixes")).toList();
        for (const QVariant &prefix : std::as_const(prefixes)) {
            if (prefix.typeId() != QMetaType::QString) {
                *error = QStringLiteral("%1 的 prefixes 只能包含字符串").arg(context);
                return false;
            }
        }
    }
    field.insert(QStringLiteral("prefixes"), prefixes);

    QVariantList suggestions;
    if (raw.contains(QStringLiteral("suggestions"))) {
        if (raw.value(QStringLiteral("suggestions")).typeId()
                != QMetaType::QVariantList) {
            *error = QStringLiteral("%1 的 suggestions 必须是数组").arg(context);
            return false;
        }
        suggestions = raw.value(QStringLiteral("suggestions")).toList();
        for (const QVariant &suggestion : std::as_const(suggestions)) {
            const QMetaType::Type suggestionType =
                    suggestion.typeId() == QMetaType::QString
                    ? QMetaType::QString
                    : strictNumber(suggestion, nullptr)
                        ? QMetaType::Double : QMetaType::UnknownType;
            if (suggestionType == QMetaType::UnknownType) {
                *error = QStringLiteral("%1 的 suggestions 只能包含字符串或数字")
                            .arg(context);
                return false;
            }
        }
    }
    field.insert(QStringLiteral("suggestions"), suggestions);

    QVariantList options;
    if (raw.contains(QStringLiteral("options"))) {
        if (raw.value(QStringLiteral("options")).typeId()
                != QMetaType::QVariantList) {
            *error = QStringLiteral("%1 的 options 必须是数组").arg(context);
            return false;
        }
        const QVariantList rawOptions =
                raw.value(QStringLiteral("options")).toList();
        for (const QVariant &rawOption : rawOptions) {
            if (rawOption.typeId() != QMetaType::QVariantMap) {
                *error = QStringLiteral("%1 的 options 项必须是对象").arg(context);
                return false;
            }
            QVariantMap option = rawOption.toMap();
            if (!option.contains(QStringLiteral("value"))) {
                *error = QStringLiteral("%1 的 options 项缺少 value").arg(context);
                return false;
            }
            const QVariant value = option.value(QStringLiteral("value"));
            const bool valueMatches = type == QLatin1String("select")
                    ? selectValueMatchesType(value)
                    : descriptorValueMatchesType(type, value);
            if (!valueMatches) {
                *error = QStringLiteral("%1 的 option value 与字段类型不匹配")
                            .arg(context);
                return false;
            }
            QString optionLabel =
                    option.value(QStringLiteral("label")).toString().trimmed();
            if (optionLabel.isEmpty())
                optionLabel = value.toString();
            option.insert(
                QStringLiteral("label"), optionLabel);
            option.insert(
                QStringLiteral("labels"),
                localizedLabelsWithFallback(
                    option.value(QStringLiteral("labels")), optionLabel));
            options.append(option);
        }
    }
    if (type == QLatin1String("select") && options.isEmpty()) {
        *error = QStringLiteral("%1 是 select，必须声明非空 options").arg(context);
        return false;
    }
    field.insert(QStringLiteral("options"), options);

    const bool integer = field.value(QStringLiteral("integer")).toBool();
    if (raw.contains(QStringLiteral("min"))) {
        double minimum = 0.0;
        if (!strictNumber(raw.value(QStringLiteral("min")), &minimum)
                || !std::isfinite(minimum)) {
            *error = QStringLiteral("%1 的 min 必须是有限数字").arg(context);
            return false;
        }
        field.insert(QStringLiteral("min"), minimum);
    }
    if (raw.contains(QStringLiteral("max"))) {
        double maximum = 0.0;
        if (!strictNumber(raw.value(QStringLiteral("max")), &maximum)
                || !std::isfinite(maximum)) {
            *error = QStringLiteral("%1 的 max 必须是有限数字").arg(context);
            return false;
        }
        field.insert(QStringLiteral("max"), maximum);
    }
    if (field.contains(QStringLiteral("min"))
            && field.contains(QStringLiteral("max"))
            && field.value(QStringLiteral("min")).toDouble()
                > field.value(QStringLiteral("max")).toDouble()) {
        *error = QStringLiteral("%1 的 min 不能大于 max").arg(context);
        return false;
    }

    QVariant defaultValue;
    if (type == QLatin1String("boolean")) {
        defaultValue = false;
    } else if (type == QLatin1String("number")) {
        defaultValue = 0.0;
    } else if (type == QLatin1String("select")) {
        defaultValue = options.first().toMap().value(QStringLiteral("value"));
    } else {
        defaultValue = QString();
    }
    if (raw.contains(QStringLiteral("default"))) {
        defaultValue = raw.value(QStringLiteral("default"));
        const bool valueMatches = type == QLatin1String("select")
                ? selectValueMatchesType(defaultValue)
                : descriptorValueMatchesType(type, defaultValue);
        if (!valueMatches) {
            *error = QStringLiteral("%1 的 default 与字段类型不匹配").arg(context);
            return false;
        }
    }
    if (type == QLatin1String("number")) {
        double number = 0.0;
        strictNumber(defaultValue, &number);
        if ((!std::isfinite(number)) || (integer && !isNearInteger(number))) {
            *error = QStringLiteral("%1 的 default 不符合数字约束").arg(context);
            return false;
        }
        if ((field.contains(QStringLiteral("min"))
             && number < field.value(QStringLiteral("min")).toDouble())
                || (field.contains(QStringLiteral("max"))
                    && number > field.value(QStringLiteral("max")).toDouble())) {
            *error = QStringLiteral("%1 的 default 超出 min/max") .arg(context);
            return false;
        }
    } else if (type == QLatin1String("select")) {
        bool found = false;
        for (const QVariant &entry : std::as_const(options)) {
            if (optionValueEquals(
                    entry.toMap().value(QStringLiteral("value")), defaultValue)) {
                found = true;
                break;
            }
        }
        if (!found) {
            *error = QStringLiteral("%1 的 default 不在 options 中").arg(context);
            return false;
        }
    }
    field.insert(QStringLiteral("default"), defaultValue);

    QString runtimeProperty =
            raw.value(QStringLiteral("runtimeProperty")).toString().trimmed();
    if (runtimeProperty.isEmpty())
        runtimeProperty = key;
    static const QRegularExpression propertyPattern(
        QStringLiteral("^[A-Za-z_][A-Za-z0-9_]*$"));
    if (!propertyPattern.match(runtimeProperty).hasMatch()) {
        *error = QStringLiteral("%1 的 runtimeProperty 无效").arg(context);
        return false;
    }
    static const QStringList reservedRuntimeProperties{
        QStringLiteral("name"), QStringLiteral("connected"),
        QStringLiteral("statusText"), QStringLiteral("connectionType")
    };
    if (reservedRuntimeProperties.contains(runtimeProperty)) {
        *error = QStringLiteral("%1 的 runtimeProperty 使用了连接对象保留属性：%2")
                     .arg(context, runtimeProperty);
        return false;
    }
    field.insert(QStringLiteral("runtimeProperty"), runtimeProperty);

    for (const QString &textKey : {QStringLiteral("help"),
                                   QStringLiteral("tooltip")}) {
        if (raw.contains(textKey)
                && raw.value(textKey).typeId() != QMetaType::QString) {
            *error = QStringLiteral("%1 的 %2 必须是字符串").arg(context, textKey);
            return false;
        }
        if (!raw.contains(textKey)
                || raw.value(textKey).toString().trimmed().isEmpty()) {
            field.insert(textKey, label);
        }
    }

    *normalized = field;
    return true;
}

} // namespace

namespace ConnectionTypeSchema {

QVariantList descriptors(bool industrialEnabled)
{
    if (industrialEnabled)
        return allDescriptors();

    QVariantList result;
    for (const QVariant &entry : allDescriptors()) {
        const QVariantMap descriptor = entry.toMap();
        const QString type = descriptor.value(QStringLiteral("type")).toString();
        if (type == QLatin1String("opcua") || type == QLatin1String("ethernetip"))
            continue;
        result.append(descriptor);
    }
    return result;
}

QVariantMap descriptor(const QString &type, bool industrialEnabled)
{
    if (!industrialEnabled
            && (type == QLatin1String("opcua")
                || type == QLatin1String("ethernetip"))) {
        return {};
    }
    for (const QVariant &entry : allDescriptors()) {
        QVariantMap candidate = entry.toMap();
        if (candidate.value(QStringLiteral("type")).toString() == type)
            return candidate;
    }
    return {};
}

QVariantMap normalizeProviderDescriptor(const QVariantMap &descriptor,
                                        const QString &providerId,
                                        QString *error)
{
    const auto fail = [error](const QString &message) {
        if (error)
            *error = message;
        return QVariantMap{};
    };
    if (error)
        error->clear();

    const QString provider = providerId.trimmed();
    if (provider.isEmpty())
        return fail(QStringLiteral("连接 Provider ID 不能为空"));

    QVariantMap result = descriptor;
    const QString type =
            descriptor.value(QStringLiteral("type")).toString().trimmed();
    static const QRegularExpression localTypePattern(
        QStringLiteral("^[A-Za-z0-9][A-Za-z0-9._-]*$"));
    const QString prefix = provider + QLatin1Char('/');
    if (!type.startsWith(prefix)
            || !localTypePattern.match(type.mid(prefix.size())).hasMatch()) {
        return fail(QStringLiteral("连接类型 %1 必须位于插件命名空间 %2/ 下")
                        .arg(type, provider));
    }

    QString label = descriptor.value(QStringLiteral("label")).toString().trimmed();
    if (label.isEmpty())
        label = type.mid(prefix.size());
    result.insert(QStringLiteral("type"), type);
    result.insert(QStringLiteral("label"), label);
    result.insert(QStringLiteral("labels"),
                  localizedLabelsWithFallback(
                      descriptor.value(QStringLiteral("labels")), label));
    if (descriptor.contains(QStringLiteral("summary"))
            && descriptor.value(QStringLiteral("summary")).typeId()
                != QMetaType::QString) {
        return fail(QStringLiteral("连接描述符 summary 必须是字符串"));
    }
    result.insert(QStringLiteral("summary"),
                  descriptor.value(QStringLiteral("summary")).toString());

    if (descriptor.contains(QStringLiteral("fields"))
            && descriptor.value(QStringLiteral("fields")).typeId()
                != QMetaType::QVariantList) {
        return fail(QStringLiteral("连接描述符 fields 必须是数组"));
    }
    QVariantList fields;
    QSet<QString> keys;
    const QVariantList rawFields =
            descriptor.value(QStringLiteral("fields")).toList();
    for (const QVariant &rawField : rawFields) {
        QVariantMap field;
        QString fieldError;
        if (!normalizeProviderField(rawField, &field, &fieldError))
            return fail(fieldError);
        const QString key = field.value(QStringLiteral("key")).toString();
        if (keys.contains(key))
            return fail(QStringLiteral("连接描述符包含重复字段：%1").arg(key));
        keys.insert(key);
        fields.append(field);
    }
    result.insert(QStringLiteral("fields"), fields);
    result.insert(QStringLiteral("providerId"), provider);
    return result;
}

QVariantMap normalize(const QVariantMap &descriptor, const QVariantMap &params)
{
    if (descriptor.isEmpty())
        return params;

    QVariantMap result = params;
    const QVariantList fields = descriptor.value(QStringLiteral("fields")).toList();
    for (const QVariant &entry : fields) {
        const QVariantMap field = entry.toMap();
        const QString key = field.value(QStringLiteral("key")).toString();
        if (key.isEmpty() || result.contains(key))
            continue;
        if (field.contains(QStringLiteral("default")))
            result.insert(key, field.value(QStringLiteral("default")));
    }
    return result;
}

QVariantMap validate(const QVariantMap &descriptor, const QVariantMap &params)
{
    if (descriptor.isEmpty()) {
        const QString message = QStringLiteral("不支持的连接类型");
        return failureResult(QStringLiteral("type"), QStringLiteral("unsupported"),
                             message);
    }

    const QVariantList fields = descriptor.value(QStringLiteral("fields")).toList();
    for (const QVariant &entry : fields) {
        const QVariantMap field = entry.toMap();
        const QString key = field.value(QStringLiteral("key")).toString();
        const QString type = field.value(QStringLiteral("type")).toString();
        const bool required = field.value(QStringLiteral("required"), false).toBool();

        if (!params.contains(key)) {
            if (required) {
                return failureResult(key, QStringLiteral("required"),
                                     requiredMessage(descriptor, field));
            }
            continue;
        }

        const QVariant value = params.value(key);
        if (!value.isValid() || value.isNull()) {
            if (required) {
                return failureResult(key, QStringLiteral("required"),
                                     requiredMessage(descriptor, field));
            }
            continue;
        }

        if (type == QLatin1String("string")
                || type == QLatin1String("password")
                || type == QLatin1String("serialPort")) {
            if (value.typeId() != QMetaType::QString) {
                return failureResult(
                    key, QStringLiteral("type"),
                    QStringLiteral("%1 %2格式无效")
                        .arg(descriptorLabel(descriptor), fieldLabel(field)));
            }
            const QString text = value.toString();
            if (required && text.trimmed().isEmpty()) {
                return failureResult(key, QStringLiteral("required"),
                                     requiredMessage(descriptor, field));
            }
            const QVariantList prefixes =
                    field.value(QStringLiteral("prefixes")).toList();
            if (!prefixes.isEmpty()) {
                const QString trimmed = text.trimmed();
                bool matched = false;
                QStringList prefixTexts;
                for (const QVariant &prefixValue : prefixes) {
                    const QString prefix = prefixValue.toString();
                    prefixTexts.append(prefix);
                    if (!trimmed.isEmpty() && trimmed.startsWith(prefix)) {
                        matched = true;
                        break;
                    }
                }
                if (!matched) {
                    const QString message =
                            QStringLiteral("%1 %2必须以 %3 开头")
                                .arg(descriptorLabel(descriptor), fieldLabel(field),
                                     prefixTexts.join(QStringLiteral(" 或 ")));
                    return failureResult(key, QStringLiteral("prefix"), message);
                }
            }
            continue;
        }

        if (type == QLatin1String("number")) {
            double number = 0.0;
            if (!numericValue(value, &number)) {
                return failureResult(key, QStringLiteral("type"),
                                     numberTypeMessage(descriptor, field));
            }
            if (field.value(QStringLiteral("integer"), false).toBool()
                    && !isNearInteger(number)) {
                return failureResult(
                    key, QStringLiteral("integer"),
                    QStringLiteral("%1 %2必须是整数")
                        .arg(descriptorLabel(descriptor), fieldLabel(field)));
            }
            if (field.contains(QStringLiteral("min"))) {
                const double minimum =
                        field.value(QStringLiteral("min")).toDouble();
                if (number < minimum) {
                    const QString message =
                            field.contains(QStringLiteral("max"))
                            ? QStringLiteral("%1 %2必须在 %3-%4 之间")
                                  .arg(descriptorLabel(descriptor), fieldLabel(field),
                                       compactNumber(field.value(QStringLiteral("min"))),
                                       compactNumber(field.value(QStringLiteral("max"))))
                            : QStringLiteral("%1 %2不能小于 %3")
                                  .arg(descriptorLabel(descriptor), fieldLabel(field),
                                       compactNumber(field.value(QStringLiteral("min"))));
                    return failureResult(key, QStringLiteral("min"), message);
                }
            }
            if (field.contains(QStringLiteral("max"))) {
                const double maximum =
                        field.value(QStringLiteral("max")).toDouble();
                if (number > maximum) {
                    const QString message =
                            field.contains(QStringLiteral("min"))
                            ? QStringLiteral("%1 %2必须在 %3-%4 之间")
                                  .arg(descriptorLabel(descriptor), fieldLabel(field),
                                       compactNumber(field.value(QStringLiteral("min"))),
                                       compactNumber(field.value(QStringLiteral("max"))))
                            : QStringLiteral("%1 %2不能大于 %3")
                                  .arg(descriptorLabel(descriptor), fieldLabel(field),
                                       compactNumber(field.value(QStringLiteral("max"))));
                    return failureResult(key, QStringLiteral("max"), message);
                }
            }
            continue;
        }

        if (type == QLatin1String("select")) {
            double number = 0.0;
            if (numericValue(value, &number)
                    && (field.contains(QStringLiteral("min"))
                        || field.contains(QStringLiteral("max")))) {
                const bool hasMin = field.contains(QStringLiteral("min"));
                const bool hasMax = field.contains(QStringLiteral("max"));
                const bool belowMin =
                        hasMin && number < field.value(QStringLiteral("min")).toDouble();
                const bool aboveMax =
                        hasMax && number > field.value(QStringLiteral("max")).toDouble();
                if (belowMin || aboveMax) {
                    const QString message =
                            hasMin && hasMax
                            ? QStringLiteral("%1 %2必须在 %3-%4 之间")
                                  .arg(descriptorLabel(descriptor), fieldLabel(field),
                                       compactNumber(field.value(QStringLiteral("min"))),
                                       compactNumber(field.value(QStringLiteral("max"))))
                            : QStringLiteral("%1 %2超出允许范围")
                                  .arg(descriptorLabel(descriptor), fieldLabel(field));
                    return failureResult(
                        key, belowMin ? QStringLiteral("min") : QStringLiteral("max"),
                        message);
                }
            }
            bool matched = false;
            const QVariantList options =
                    field.value(QStringLiteral("options")).toList();
            for (const QVariant &optionValue : options) {
                const QVariantMap option = optionValue.toMap();
                if (optionValueEquals(option.value(QStringLiteral("value")), value)) {
                    matched = true;
                    break;
                }
            }
            if (!matched) {
                const QString message =
                        QStringLiteral("%1 %2必须是 %3")
                            .arg(descriptorLabel(descriptor), fieldLabel(field),
                                 optionValuesText(field));
                return failureResult(key, QStringLiteral("option"), message);
            }
            continue;
        }

        if (type == QLatin1String("boolean")) {
            if (value.typeId() != QMetaType::Bool) {
                return failureResult(
                    key, QStringLiteral("type"),
                    QStringLiteral("%1 %2格式无效")
                        .arg(descriptorLabel(descriptor), fieldLabel(field)));
            }
            continue;
        }

        return failureResult(
            key, QStringLiteral("type"),
            QStringLiteral("%1 %2格式无效")
                .arg(descriptorLabel(descriptor), fieldLabel(field)));
    }

    return successResult();
}

bool fieldIsSecret(const QString &type, const QString &key)
{
    if (key.trimmed().isEmpty())
        return false;
    const QVariantMap info = descriptor(type, true);
    if (info.isEmpty())
        return false;
    const QVariantMap field = fieldByKey(info, key.trimmed(), true);
    return field.value(QStringLiteral("secret"), false).toBool();
}

bool fieldIsSite(const QString &type, const QString &key)
{
    if (key.trimmed().isEmpty())
        return false;
    const QVariantMap info = descriptor(type, true);
    if (info.isEmpty())
        return false;
    const QVariantMap field = fieldByKey(info, key.trimmed(), true);
    return field.value(QStringLiteral("site"), false).toBool();
}

QVariantMap fieldDescriptor(const QString &type, const QString &key)
{
    if (key.trimmed().isEmpty())
        return {};
    const QVariantMap info = descriptor(type, true);
    if (info.isEmpty())
        return {};
    return fieldByKey(info, key.trimmed(), true);
}

} // namespace ConnectionTypeSchema
