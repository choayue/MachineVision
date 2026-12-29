#ifndef ICONNECTIONPROVIDER_H
#define ICONNECTIONPROVIDER_H

#include <QObject>
#include <QVariant>
#include <QVariantList>
#include <QVariantMap>

// Stable application-level interface for connection provider plugins.
// Only Qt value types and QObject pointers cross the plugin boundary.
class IConnectionProvider
{
public:
    virtual ~IConnectionProvider() = default;

    virtual QVariantMap metadata() const = 0;

    // Descriptor contract is documented in docs/connection-plugins.md.
    // All types must belong to "<provider id>/<local type>".
    virtual QVariantList connectionDescriptors() const = 0;

    // Returns { "ok": bool, "connection": QObject*, "error": QString }.
    // The connection must expose:
    // properties: name, connected, statusText, connectionType
    // methods: connect(), disconnect()
    // signals: nameChanged(), connectedChanged(), statusTextChanged()
    virtual QVariantMap createConnection(const QString &instanceName,
                                         const QString &type,
                                         const QVariantMap &params) = 0;

    // Must destroy a GUI-thread connection synchronously. The provider library
    // can be unloaded immediately after this method returns.
    virtual void destroyConnection(QObject *connection) = 0;

    virtual QString lastError() const { return {}; }
};

#define MACHINEVISION_CONNECTION_PROVIDER_IID \
    "com.lcy.machinevision.IConnectionProvider/1.0"

#endif // ICONNECTIONPROVIDER_H
