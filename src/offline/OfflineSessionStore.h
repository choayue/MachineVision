#ifndef OFFLINESESSIONSTORE_H
#define OFFLINESESSIONSTORE_H

#include <QObject>
#include <QMap>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class OfflineSessionStore : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QVariantList sessions READ sessions NOTIFY sessionsChanged)
    Q_PROPERTY(QString storageDirectory READ storageDirectory CONSTANT)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)

public:
    explicit OfflineSessionStore(QObject *parent = nullptr);

    QVariantList sessions() const { return m_sessions; }
    QString storageDirectory() const { return m_storageDirectory; }
    QString lastError() const { return m_lastError; }

    Q_INVOKABLE void refresh();
    Q_INVOKABLE QString beginSession(const QString &title,
                                      const QString &recipeId,
                                      const QString &configurationVersion,
                                      const QVariantList &inputs,
                                      const QVariantMap &configurationSnapshot = {},
                                      const QVariantMap &expectedByInput = {},
                                      const QVariantMap &archivedConfiguration = {});
    Q_INVOKABLE QVariantMap recordResult(const QString &sessionId,
                                         const QString &inputId,
                                         const QVariant &actual,
                                         bool ok,
                                         const QString &error,
                                         qint64 elapsedMs,
                                         const QString &resultImagePath = {},
                                         const QVariantMap &details = {});
    Q_INVOKABLE QVariantMap finishSession(const QString &sessionId);
    Q_INVOKABLE QVariantMap loadSession(const QString &sessionId) const;
    Q_INVOKABLE QVariantMap rerunPlan(const QString &sessionId) const;
    Q_INVOKABLE QVariantMap compareSessions(const QString &leftId,
                                            const QString &rightId) const;
    Q_INVOKABLE QString baselineSessionId(const QString &recipeId) const;
    Q_INVOKABLE QVariantMap setBaseline(const QString &sessionId,
                                        bool enabled = true);
    Q_INVOKABLE QVariantList cleanupCandidates(int keepLatest,
                                               bool preserveBaselines,
                                               bool includeOpen) const;
    Q_INVOKABLE QVariantMap pruneSessions(int keepLatest,
                                          bool preserveBaselines,
                                          bool includeOpen);
    Q_INVOKABLE QVariantMap exportSession(const QString &sessionId,
                                          const QString &path);
    Q_INVOKABLE QVariantMap exportSessionsToDirectory(
        const QStringList &sessionIds, const QString &directory);
    Q_INVOKABLE QVariantMap importSession(const QString &path);
    Q_INVOKABLE bool discardSession(const QString &sessionId);

signals:
    void sessionsChanged();
    void lastErrorChanged();

private:
    QString sessionDirectory(const QString &sessionId) const;
    QString sessionFile(const QString &sessionId) const;
    QVariantMap summaryForSession(const QVariantMap &session) const;
    bool writeSession(const QVariantMap &session);
    void loadBaselines();
    bool saveBaselines();
    bool pruneBaselines();
    void setLastError(const QString &message);

    QVariantList m_sessions;
    QString m_storageDirectory;
    QString m_lastError;
    QMap<QString, QString> m_baselines;
};

#endif // OFFLINESESSIONSTORE_H
