#include "ExampleConnectionPlugin.h"

#include "ExampleConnection.h"

#include <QThread>

ExampleConnectionPlugin::ExampleConnectionPlugin(QObject *parent)
    : QObject(parent)
{
}

QVariantMap ExampleConnectionPlugin::metadata() const
{
    return {
        {QStringLiteral("name"), QStringLiteral("Example Connection Provider")},
        {QStringLiteral("version"), QStringLiteral("0.1.0")},
        {QStringLiteral("apiVersion"), 1},
        {QStringLiteral("types"),
         QStringList{QStringLiteral("example.connection/demo")}}
    };
}

QVariantList ExampleConnectionPlugin::connectionDescriptors() const
{
    return {
        QVariantMap{
            {QStringLiteral("type"), QStringLiteral("example.connection/demo")},
            {QStringLiteral("label"), QStringLiteral("Example link")},
            {QStringLiteral("summary"),
             QStringLiteral("Demonstrates an extensible connection schema")},
            {QStringLiteral("fields"), QVariantList{
                 QVariantMap{
                     {QStringLiteral("key"), QStringLiteral("endpoint")},
                     {QStringLiteral("type"), QStringLiteral("string")},
                     {QStringLiteral("label"), QStringLiteral("Endpoint")},
                     {QStringLiteral("default"), QStringLiteral("127.0.0.1")},
                     {QStringLiteral("required"), true},
                     {QStringLiteral("editable"), true},
                     {QStringLiteral("site"), true}
                 },
                 QVariantMap{
                     {QStringLiteral("key"), QStringLiteral("accessToken")},
                     {QStringLiteral("type"), QStringLiteral("password")},
                     {QStringLiteral("label"), QStringLiteral("Access token")},
                     {QStringLiteral("default"), QString()},
                     {QStringLiteral("secret"), true}
                 },
                 QVariantMap{
                     {QStringLiteral("key"), QStringLiteral("retries")},
                     {QStringLiteral("type"), QStringLiteral("number")},
                     {QStringLiteral("label"), QStringLiteral("Retries")},
                     {QStringLiteral("default"), 2},
                     {QStringLiteral("min"), 0},
                     {QStringLiteral("max"), 10},
                     {QStringLiteral("integer"), true}
                 },
                 QVariantMap{
                     {QStringLiteral("key"), QStringLiteral("mode")},
                     {QStringLiteral("type"), QStringLiteral("select")},
                     {QStringLiteral("label"), QStringLiteral("Mode")},
                     {QStringLiteral("default"), QStringLiteral("fast")},
                     {QStringLiteral("options"), QVariantList{
                          QVariantMap{
                              {QStringLiteral("value"), QStringLiteral("fast")},
                              {QStringLiteral("label"), QStringLiteral("Fast")}
                          },
                          QVariantMap{
                              {QStringLiteral("value"), QStringLiteral("safe")},
                              {QStringLiteral("label"), QStringLiteral("Safe")}
                          }
                      }}
                 },
                 QVariantMap{
                     {QStringLiteral("key"), QStringLiteral("verifyTls")},
                     {QStringLiteral("type"), QStringLiteral("boolean")},
                     {QStringLiteral("label"), QStringLiteral("Verify TLS")},
                     {QStringLiteral("default"), true}
                 },
                 QVariantMap{
                     {QStringLiteral("key"), QStringLiteral("certificate")},
                     {QStringLiteral("type"), QStringLiteral("string")},
                     {QStringLiteral("label"), QStringLiteral("Certificate")},
                     {QStringLiteral("default"), QString()},
                     {QStringLiteral("asset"), true}
                 }
             }}
        }
    };
}

QVariantMap ExampleConnectionPlugin::createConnection(
    const QString &instanceName, const QString &type, const QVariantMap &params)
{
    if (type != QStringLiteral("example.connection/demo")) {
        m_lastError = QStringLiteral("Unsupported connection type: %1").arg(type);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), m_lastError}};
    }
    if (instanceName.trimmed().isEmpty()) {
        m_lastError = QStringLiteral("Connection name cannot be empty");
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), m_lastError}};
    }
    if (params.value(QStringLiteral("endpoint")).toString().trimmed().isEmpty()) {
        m_lastError = QStringLiteral("Connection endpoint cannot be empty");
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), m_lastError}};
    }

    auto *connection = new ExampleConnection(instanceName, type, params);
    m_lastError.clear();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("connection"), QVariant::fromValue<QObject *>(connection)},
            {QStringLiteral("error"), QString()}};
}

void ExampleConnectionPlugin::destroyConnection(QObject *connection)
{
    if (!connection)
        return;
    if (connection->thread() != QThread::currentThread()) {
        m_lastError =
                QStringLiteral("Connection must be destroyed on its owning thread");
        return;
    }
    delete connection;
    m_lastError.clear();
}
