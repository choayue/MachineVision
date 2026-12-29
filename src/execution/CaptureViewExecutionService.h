#ifndef CAPTUREVIEWEXECUTIONSERVICE_H
#define CAPTUREVIEWEXECUTIONSERVICE_H

#include <QHash>
#include <QJSValue>
#include <QObject>
#include <QPointer>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class CaptureJobCoordinator;

// 将多视角采集派发转换为 CameraManager 采集与窗口脚本执行，
// 并把带关联上下文的结果写回 CaptureJobCoordinator。
class CaptureViewExecutionService : public QObject
{
    Q_OBJECT
    Q_PROPERTY(CaptureJobCoordinator *coordinator READ coordinator
               WRITE setCoordinator NOTIFY coordinatorChanged)
    Q_PROPERTY(QObject *cameraManager READ cameraManager
               WRITE setCameraManager NOTIFY cameraManagerChanged)
    Q_PROPERTY(QObject *scriptManager READ scriptManager
               WRITE setScriptManager NOTIFY scriptManagerChanged)
    Q_PROPERTY(QJSValue scriptResolver READ scriptResolver
               WRITE setScriptResolver NOTIFY scriptResolverChanged)
    Q_PROPERTY(QVariantMap scriptSources READ scriptSources
               WRITE setScriptSources NOTIFY scriptSourcesChanged)
    Q_PROPERTY(int pendingCount READ pendingCount
               NOTIFY pendingRequestsChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    QML_ELEMENT

public:
    explicit CaptureViewExecutionService(QObject *parent = nullptr);

    CaptureJobCoordinator *coordinator() const { return m_coordinator.data(); }
    void setCoordinator(CaptureJobCoordinator *coordinator);

    QObject *cameraManager() const { return m_cameraManager.data(); }
    void setCameraManager(QObject *manager);

    QObject *scriptManager() const { return m_scriptManager.data(); }
    void setScriptManager(QObject *manager);

    QJSValue scriptResolver() const { return m_scriptResolver; }
    void setScriptResolver(const QJSValue &resolver);

    QVariantMap scriptSources() const { return m_scriptSources; }
    void setScriptSources(const QVariantMap &sources);

    int pendingCount() const { return m_pendingViews.size(); }
    QString lastError() const { return m_lastError; }

    Q_INVOKABLE void setScriptSource(int index, const QString &source);
    Q_INVOKABLE void clearScriptSources();
    Q_INVOKABLE QVariantList pendingRequests() const;

signals:
    void coordinatorChanged();
    void cameraManagerChanged();
    void scriptManagerChanged();
    void scriptResolverChanged();
    void scriptSourcesChanged();
    void pendingRequestsChanged();
    void lastErrorChanged();
    void viewExecutionError(const QString &jobId, const QString &viewId,
                            const QString &code, const QString &message);

private slots:
    void onViewDispatchRequested(const QString &jobId, const QString &viewId,
                                 const QVariantMap &request);
    void onCameraCaptureFinishedWithContext(
        const QString &name, const QString &imagePath, const QString &error,
        const QVariantMap &result);
    void onWindowScriptFinishedWithContext(
        int index, bool ok, const QVariant &result, const QString &error,
        const QString &verdict, const QString &resultImageUrl,
        const QVariantMap &correlation);

private:
    struct PendingView {
        QVariantMap request;
        QVariantMap correlation;
        QVariantMap capture;
        QString phase;
    };

    void setLastError(const QString &message);
    QVariantMap correlationForRequest(const QVariantMap &request,
                                      const QString &jobId,
                                      const QString &viewId) const;
    QString resolveScriptSource(int scriptIndex, const QString &scriptName,
                                QString *error) const;
    void launchScript(const PendingView &pending);
    void failCapture(const QString &jobId, const QString &viewId,
                     const QVariantMap &correlation, const QVariantMap &capture,
                     const QString &code, const QString &message);
    void failScript(const PendingView &pending, const QString &code,
                    const QString &message);
    void discardPendingForJob(const QString &jobId);
    void reportExecutionError(const QString &jobId, const QString &viewId,
                              const QString &code, const QString &message);

    QPointer<CaptureJobCoordinator> m_coordinator;
    QPointer<QObject> m_cameraManager;
    QPointer<QObject> m_scriptManager;
    QJSValue m_scriptResolver;
    QVariantMap m_scriptSources;
    QHash<QString, PendingView> m_pendingViews;
    QString m_lastError;
};

#endif // CAPTUREVIEWEXECUTIONSERVICE_H
