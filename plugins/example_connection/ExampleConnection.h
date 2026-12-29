#ifndef EXAMPLECONNECTION_H
#define EXAMPLECONNECTION_H

#include <QObject>
#include <QVariantMap>

class ExampleConnection : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString name READ name WRITE setName NOTIFY nameChanged)
    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY statusTextChanged)
    Q_PROPERTY(QString connectionType READ connectionType CONSTANT)
    Q_PROPERTY(QVariantMap parameters READ parameters CONSTANT)

public:
    ExampleConnection(const QString &name, const QString &type,
                      const QVariantMap &parameters,
                      QObject *parent = nullptr);

    QString name() const { return m_name; }
    void setName(const QString &name);
    bool connected() const { return m_connected; }
    QString statusText() const { return m_statusText; }
    QString connectionType() const { return m_type; }
    QVariantMap parameters() const { return m_parameters; }

    Q_INVOKABLE void connect();
    Q_INVOKABLE void disconnect();

signals:
    void nameChanged();
    void connectedChanged();
    void statusTextChanged();

private:
    void setConnected(bool connected);
    void setStatusText(const QString &statusText);

    QString m_name;
    QString m_type;
    QVariantMap m_parameters;
    bool m_connected{false};
    QString m_statusText{QStringLiteral("Disconnected")};
};

#endif // EXAMPLECONNECTION_H
