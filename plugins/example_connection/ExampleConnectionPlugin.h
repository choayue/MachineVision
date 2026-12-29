#ifndef EXAMPLECONNECTIONPLUGIN_H
#define EXAMPLECONNECTIONPLUGIN_H

#include "plugin_api/ConnectionPluginApi.h"

#include <QObject>
#include <QtPlugin>

class ExampleConnectionPlugin : public QObject, public IConnectionProvider
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID MACHINEVISION_CONNECTION_PROVIDER_IID
                      FILE "example_connection.plugin.json")
    Q_INTERFACES(IConnectionProvider)

public:
    explicit ExampleConnectionPlugin(QObject *parent = nullptr);

    QVariantMap metadata() const override;
    QVariantList connectionDescriptors() const override;
    QVariantMap createConnection(const QString &instanceName,
                                 const QString &type,
                                 const QVariantMap &params) override;
    void destroyConnection(QObject *connection) override;
    QString lastError() const override { return m_lastError; }

private:
    QString m_lastError;
};

#endif // EXAMPLECONNECTIONPLUGIN_H
