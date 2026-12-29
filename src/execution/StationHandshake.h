#ifndef STATIONHANDSHAKE_H
#define STATIONHANDSHAKE_H

#include <QHash>
#include <QMetaObject>
#include <QObject>
#include <QPointer>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class StationHandshake : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(State state READ state NOTIFY stateChanged)
    Q_PROPERTY(QString stateText READ stateText NOTIFY stateChanged)
    Q_PROPERTY(QVariantMap outputs READ outputs NOTIFY outputsChanged)
    Q_PROPERTY(QVariantMap activeResult READ activeResult NOTIFY recordsChanged)
    Q_PROPERTY(QVariantList resultHistory READ resultHistory NOTIFY recordsChanged)
    Q_PROPERTY(bool readyAllowed READ readyAllowed WRITE setReadyAllowed
               NOTIFY readyAllowedChanged)
    Q_PROPERTY(int resultTimeoutMs READ resultTimeoutMs WRITE setResultTimeoutMs
               NOTIFY configurationChanged)
    Q_PROPERTY(bool acknowledgementRequired READ acknowledgementRequired
               WRITE setAcknowledgementRequired NOTIFY configurationChanged)
    Q_PROPERTY(bool faultOnTimeout READ faultOnTimeout WRITE setFaultOnTimeout
               NOTIFY configurationChanged)
    Q_PROPERTY(int historyLimit READ historyLimit WRITE setHistoryLimit
               NOTIFY configurationChanged)
    Q_PROPERTY(QObject *plcConnection READ plcConnectionObject WRITE setPlcConnection
               NOTIFY plcConnectionChanged)
    Q_PROPERTY(QObject *connectionManager READ connectionManagerObject
               WRITE setConnectionManager NOTIFY connectionManagerChanged)
    Q_PROPERTY(QVariantMap outputBindings READ outputBindings WRITE setOutputBindings
               NOTIFY outputBindingsChanged)
    Q_PROPERTY(bool plcConnected READ plcConnected NOTIFY connectionStateChanged)
    Q_PROPERTY(QString faultCode READ faultCode NOTIFY faultChanged)
    Q_PROPERTY(QString faultMessage READ faultMessage NOTIFY faultChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    Q_PROPERTY(QString lastIoError READ lastIoError NOTIFY lastIoErrorChanged)
    Q_PROPERTY(int transientCount READ transientCount NOTIFY recordsChanged)
    Q_PROPERTY(QString pendingWorkpieceId READ pendingWorkpieceId
               NOTIFY recordsChanged)
    Q_PROPERTY(QString pendingJobId READ pendingJobId NOTIFY recordsChanged)
    Q_PROPERTY(int duplicateCount READ duplicateCount NOTIFY recordsChanged)

public:
    enum State : int {
        Idle = 0,
        Ready = 1,
        Busy = 2,
        ResultPending = 3,
        Fault = 4
    };
    Q_ENUM(State)

    explicit StationHandshake(QObject *parent = nullptr);

    State state() const;
    QString stateText() const;
    QVariantMap outputs() const { return m_outputs; }
    QVariantMap activeResult() const;
    QVariantList resultHistory() const;
    bool readyAllowed() const { return m_readyAllowed; }
    int resultTimeoutMs() const { return m_resultTimeoutMs; }
    bool acknowledgementRequired() const { return m_acknowledgementRequired; }
    bool faultOnTimeout() const { return m_faultOnTimeout; }
    int historyLimit() const { return m_historyLimit; }
    QObject *plcConnectionObject() const { return m_plcConnection.data(); }
    QObject *connectionManagerObject() const { return m_connectionManager.data(); }
    QVariantMap outputBindings() const { return m_outputBindings; }
    bool plcConnected() const;
    QString faultCode() const { return m_faultCode; }
    QString faultMessage() const { return m_faultMessage; }
    QString lastError() const { return m_lastError; }
    QString lastIoError() const { return m_lastIoError; }
    int transientCount() const;
    QString pendingWorkpieceId() const;
    QString pendingJobId() const { return m_pendingResultId; }
    int duplicateCount() const { return m_duplicateCount; }

    void setReadyAllowed(bool allowed);
    void setResultTimeoutMs(int timeoutMs);
    void setAcknowledgementRequired(bool required);
    void setFaultOnTimeout(bool enabled);
    void setHistoryLimit(int limit);
    void setPlcConnection(QObject *connection);
    void setConnectionManager(QObject *manager);
    void setOutputBindings(const QVariantMap &bindings);

    Q_INVOKABLE QVariantMap requestStart(const QString &workpieceId,
                                        const QString &requestId = QString());
    Q_INVOKABLE QVariantMap completeWorkpiece(bool ok,
                                              const QVariantMap &details = {},
                                              const QString &jobId = QString());
    Q_INVOKABLE QVariantMap acknowledgeResult(const QString &jobId = QString());
    Q_INVOKABLE QVariantMap setFault(const QString &code,
                                     const QString &message);
    Q_INVOKABLE void clearFault();
    Q_INVOKABLE QVariantMap rejectActive(const QString &code,
                                         const QString &message,
                                         bool latchFault = false);
    Q_INVOKABLE QVariantMap checkTimeout(qint64 nowMs = -1);
    Q_INVOKABLE QVariantMap resultForWorkpiece(const QString &workpieceId) const;
    Q_INVOKABLE QVariantMap resultForRequest(const QString &requestId) const;
    Q_INVOKABLE QVariantMap configuration() const;
    Q_INVOKABLE QVariantMap configure(const QVariantMap &configuration);
    Q_INVOKABLE QVariantMap resetSession();

signals:
    void stateChanged();
    void outputsChanged();
    void recordsChanged();
    void readyAllowedChanged();
    void configurationChanged();
    void plcConnectionChanged();
    void connectionManagerChanged();
    void outputBindingsChanged();
    void connectionStateChanged();
    void faultChanged();
    void lastErrorChanged();
    void lastIoErrorChanged();
    void workpieceStarted(const QVariantMap &result);
    void workpieceCompleted(const QVariantMap &result);
    void resultAcknowledged(const QVariantMap &result);
    void resultTimedOut(const QVariantMap &result);
    void workpieceAborted(const QVariantMap &result);
    void duplicateIgnored(const QVariantMap &result);
    void anomalyDetected(const QString &kind, const QString &message);

private slots:
    void handleConnectionStateChanged();
    void handleIoFailure(const QString &error);
    void onTimeout();

private:
    void setLastError(const QString &error);
    void setLastIoError(const QString &error);
    void refresh();
    void refreshConnectionLinks();
    void writeOutputs(bool force);
    QObject *resolveConnection(const QString &name) const;
    bool connectionIsReady(const QString &explicitName) const;
    bool communicationReady() const;
    void pruneHistory();
    QVariantMap recordSnapshot(const QString &jobId) const;
    QVariantMap failure(const QString &code, const QString &message) const;
    qint64 nowMs() const;
    QString nextJobId();

    QHash<QString, QVariantMap> m_records;
    QStringList m_recordOrder;
    QHash<QString, QString> m_idempotency;
    QHash<QString, QString> m_requestIndex;
    QHash<QString, QString> m_workpieceIndex;
    QString m_activeJobId;
    QString m_pendingResultId;
    bool m_activeResultTimedOut{false};
    bool m_faultActive{false};
    QString m_faultCode;
    QString m_faultMessage;
    bool m_readyAllowed{true};
    int m_resultTimeoutMs{30000};
    bool m_acknowledgementRequired{true};
    bool m_faultOnTimeout{false};
    int m_historyLimit{512};
    QPointer<QObject> m_plcConnection;
    QPointer<QObject> m_connectionManager;
    QVariantMap m_outputBindings;
    QVariantMap m_outputs;
    QHash<QString, QVariant> m_lastWritten;
    QHash<QObject *, QList<QMetaObject::Connection>> m_connectionLinks;
    QMetaObject::Connection m_managerConnection;
    QTimer m_timeoutTimer;
    QTimer m_ioRetryTimer;
    QString m_lastError;
    QString m_lastIoError;
    quint64 m_jobSequence{0};
    quint64 m_duplicateCount{0};
    int m_ioRetryCount{0};
};

#endif
