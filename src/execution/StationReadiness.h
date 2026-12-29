#ifndef STATIONREADINESS_H
#define STATIONREADINESS_H

#include <QHash>
#include <QMetaObject>
#include <QObject>
#include <QPointer>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class ExecutionController;
class StateMachineRunner;

class StationReadiness : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QObject *executionController READ executionControllerObject
               WRITE setExecutionController NOTIFY executionControllerChanged)
    Q_PROPERTY(QObject *stateMachineRunner READ stateMachineRunnerObject
               WRITE setStateMachineRunner NOTIFY stateMachineRunnerChanged)
    Q_PROPERTY(QVariantList requirements READ requirements
               NOTIFY requirementsChanged)
    Q_PROPERTY(QVariantMap evaluation READ evaluation NOTIFY evaluationChanged)
    Q_PROPERTY(bool ready READ ready NOTIFY evaluationChanged)
    Q_PROPERTY(QString primaryBlockingReason READ primaryBlockingReason
               NOTIFY evaluationChanged)

public:
    explicit StationReadiness(QObject *parent = nullptr);

    QObject *executionControllerObject() const;
    void setExecutionController(QObject *controller);
    ExecutionController *executionController() const;

    QObject *stateMachineRunnerObject() const;
    void setStateMachineRunner(QObject *runner);
    StateMachineRunner *stateMachineRunner() const;

    QVariantList requirements() const;
    QVariantMap evaluation() const;
    bool ready() const;
    QString primaryBlockingReason() const;

    Q_INVOKABLE QVariantMap setRequirement(const QString &id,
                                           const QVariantMap &definition);
    Q_INVOKABLE bool removeRequirement(const QString &id);
    Q_INVOKABLE int clearExternalRequirements(const QString &source = QString());
    Q_INVOKABLE QVariantMap evaluateAction(const QString &action) const;
    Q_INVOKABLE bool canPerform(const QString &action) const;
    Q_INVOKABLE QString blockingReason(const QString &action = QStringLiteral("start")) const;
    Q_INVOKABLE void refresh();

signals:
    void executionControllerChanged();
    void stateMachineRunnerChanged();
    void requirementsChanged();
    void evaluationChanged();

private:
    QStringList normalizeActions(const QVariant &value) const;
    QVariantMap normalizeRequirement(const QString &id,
                                     const QVariantMap &definition) const;
    QVariantList derivedRequirements() const;
    QVariantList allChecks() const;
    QVariantMap actionEvaluation(const QString &action,
                                 const QVariantList &checks) const;
    bool actionPrecondition(const QString &action, QString *reason) const;
    void connectSources();
    void notifyChanged();

    QPointer<QObject> m_executionController;
    QPointer<QObject> m_stateMachineRunner;
    QHash<QString, QVariantMap> m_requirements;
    QStringList m_requirementOrder;
    QList<QMetaObject::Connection> m_sourceConnections;
    quint64 m_revision{0};
};

#endif
