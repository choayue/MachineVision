#ifndef ACCEPTANCECHECKLIST_H
#define ACCEPTANCECHECKLIST_H

#include <QHash>
#include <QJsonObject>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class AcceptanceChecklist : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QVariantMap evaluation READ evaluation NOTIFY changed)
    Q_PROPERTY(QVariantList checks READ checks NOTIFY changed)
    Q_PROPERTY(bool releaseReady READ releaseReady NOTIFY changed)
    Q_PROPERTY(QString lastReportPath READ lastReportPath
               NOTIFY lastReportPathChanged)
    Q_PROPERTY(QString storagePath READ storagePath CONSTANT)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    Q_PROPERTY(QString stateWarning READ stateWarning NOTIFY lastErrorChanged)

public:
    explicit AcceptanceChecklist(QObject *parent = nullptr);

    Q_INVOKABLE QVariantMap evaluation() const;
    QVariantList checks() const;
    bool releaseReady() const;
    QString lastReportPath() const { return m_lastReportPath; }
    QString storagePath() const;
    QString stateWarning() const { return m_stateWarning; }
    QString lastError() const
    {
        return m_lastError.isEmpty() ? m_stateWarning : m_lastError;
    }

    Q_INVOKABLE QVariantMap recordResult(const QString &id,
                                         const QVariantMap &result);
    Q_INVOKABLE QString resolveAutomatedScenario(
        const QString &scenario) const;
    Q_INVOKABLE QVariantMap recordAutomatedEvidence(
        const QString &scenario, bool passed,
        const QVariantMap &evidence = {}, const QString &detail = {},
        qint64 durationMs = 0);
    Q_INVOKABLE QVariantMap recordAutomatedStatus(
        const QString &scenario, const QString &status,
        const QVariantMap &evidence = {}, const QString &detail = {},
        qint64 durationMs = 0);
    Q_INVOKABLE bool setRequired(const QString &id, bool required);
    Q_INVOKABLE QVariantMap addCustomCheck(const QVariantMap &definition);
    Q_INVOKABLE QVariantMap updateCustomCheck(
        const QString &id, const QVariantMap &definition);
    Q_INVOKABLE QVariantMap removeCustomCheck(const QString &id);
    Q_INVOKABLE QVariantMap runEnvironmentChecks(
        const QString &workspaceRoot = QString());
    Q_INVOKABLE int resetAcceptanceScenarios();
    Q_INVOKABLE QVariantMap resetAllResults();
    Q_INVOKABLE QVariantMap exportReport(const QString &path = QString());
    Q_INVOKABLE QVariantMap check(const QString &id) const;

signals:
    void changed();
    void lastReportPathChanged();
    void lastErrorChanged();

private:
    struct Check {
        QString id;
        QString label;
        QString category;
        QString description;
        QString status{QStringLiteral("notRun")};
        bool required{false};
        QString detail;
        QString tester;
        QVariantMap evidence;
        QVariantMap metadata;
        qint64 durationMs{0};
        QString updatedAt;
        QString definitionUpdatedAt;
    };

    QVariantMap checkMap(const Check &check) const;
    void registerCheck(const QString &id, const QString &label,
                       const QString &category, bool required,
                       const QString &status = QStringLiteral("notRun"),
                       const QString &detail = QString());
    void applyResult(QHash<QString, Check> &checks, const QString &id,
                     const QString &status, const QString &detail,
                     const QVariantMap &evidence = {}, qint64 durationMs = 0,
                     const QString &tester = QString()) const;
    bool validateCustomDefinition(const QVariantMap &definition,
                                  Check *check, QString *error,
                                  QString *code) const;
    QJsonObject serializedState(const QHash<QString, Check> &checks,
                                const QStringList &order) const;
    bool parseState(const QJsonObject &object,
                    QHash<QString, Check> &checks, QStringList &order,
                    QString *error) const;
    bool persistState(const QHash<QString, Check> &checks,
                      const QStringList &order, QString *error);
    bool loadState();
    QString baseDirectory(const QString &workspaceRoot = QString()) const;
    QStringList manifestCandidates(const QString &workspaceRoot) const;
    QString locateRuntimeManifest(const QString &workspaceRoot,
                                  QVariantMap *manifest = nullptr) const;
    QStringList pluginDirectories(const QString &workspaceRoot) const;
    bool writeFile(const QString &path, const QByteArray &data,
                   QString *error) const;
    QByteArray markdownReport(const QVariantMap &report) const;
    void setLastReportPath(const QString &path);
    void setLastError(const QString &error);
    void setStateWarning(const QString &warning);
    void notifyChanged();

    QHash<QString, Check> m_checks;
    QStringList m_checkOrder;
    QSet<QString> m_builtInIds;
    QString m_lastReportPath;
    QString m_lastError;
    QString m_stateWarning;
    bool m_persistenceBlocked{false};
    quint64 m_revision{0};
};

#endif
