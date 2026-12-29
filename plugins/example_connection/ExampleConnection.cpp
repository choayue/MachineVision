#include "ExampleConnection.h"

ExampleConnection::ExampleConnection(const QString &name, const QString &type,
                                     const QVariantMap &parameters,
                                     QObject *parent)
    : QObject(parent)
    , m_name(name)
    , m_type(type)
    , m_parameters(parameters)
{
}

void ExampleConnection::setName(const QString &name)
{
    if (m_name == name)
        return;
    m_name = name;
    emit nameChanged();
}

void ExampleConnection::connect()
{
    setConnected(true);
    setStatusText(QStringLiteral("Connected"));
}

void ExampleConnection::disconnect()
{
    setConnected(false);
    setStatusText(QStringLiteral("Disconnected"));
}

void ExampleConnection::setConnected(bool connected)
{
    if (m_connected == connected)
        return;
    m_connected = connected;
    emit connectedChanged();
}

void ExampleConnection::setStatusText(const QString &statusText)
{
    if (m_statusText == statusText)
        return;
    m_statusText = statusText;
    emit statusTextChanged();
}
