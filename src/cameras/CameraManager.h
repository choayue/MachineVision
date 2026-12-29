#ifndef CAMERAMANAGER_H
#define CAMERAMANAGER_H

#include <QObject>
#include <QFuture>
#include <QHash>
#include <QList>
#include <QPointer>
#include <QVariant>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class PluginManager;
class CameraWorker;
class CameraPreviewImageProvider;
class AcquisitionDiagnostics;
class QThread;

class CameraManager : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList cameras READ cameras NOTIFY camerasChanged)
    Q_PROPERTY(QVariantList cameraProviders READ cameraProviders NOTIFY cameraProvidersChanged)
    Q_PROPERTY(QObject *pluginManager READ pluginManager WRITE setPluginManager
               NOTIFY pluginManagerChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    Q_PROPERTY(QString enumeratingProviderId READ enumeratingProviderId
               NOTIFY enumeratingProviderIdChanged)
    Q_PROPERTY(QObject *acquisitionDiagnostics READ acquisitionDiagnosticsObject
               CONSTANT)
    QML_ELEMENT

public:
    explicit CameraManager(QObject *parent = nullptr);
    ~CameraManager() override;

    Q_INVOKABLE QVariantList cameras() const;
    QVariantList cameraProviders() const;
    Q_INVOKABLE QVariantMap cameraCapabilities(const QString &providerId);
    QObject *pluginManager() const;
    void setPluginManager(QObject *manager);
    QString lastError() const;
    QString enumeratingProviderId() const { return m_enumeratingProviderId; }
    QObject *acquisitionDiagnosticsObject() const;
    AcquisitionDiagnostics *acquisitionDiagnostics() const
    {
        return m_acquisitionDiagnostics;
    }

    Q_INVOKABLE QObject *createCamera(const QString &name,
                                      const QString &providerId,
                                      const QString &deviceId,
                                      const QVariantMap &config);
    Q_INVOKABLE void removeCamera(const QString &name);
    Q_INVOKABLE QObject *camera(const QString &name) const;

    // 确定性测试替身：仅供自动化测试直接调用，不属于产品相机 provider，
    // 不暴露给 QML，也不会出现在 cameraProviders() 或设备枚举结果中。
    QObject *createSimulatedCamera(const QString &name,
                                   const QVariantMap &config = {});
    QObject *createSimulatedCameraWithoutSchema(
        const QString &name, const QVariantMap &config = {});

    // Requests return immediately; completion is reported by the signals below.
    Q_INVOKABLE void connectCamera(const QString &name);
    Q_INVOKABLE void disconnectCamera(const QString &name);
    Q_INVOKABLE void captureCamera(const QString &name);
    Q_INVOKABLE void captureCameraWithContext(const QString &name,
                                              const QVariantMap &context);
    Q_INVOKABLE void startPreview(const QString &name, int intervalMs);
    Q_INVOKABLE void stopPreview(const QString &name);
    CameraPreviewImageProvider *previewProvider() const { return m_previewProvider; }
    void markPreviewProviderAdopted() { m_previewProviderAdopted = true; }
    // 热重载相机插件：先销毁插件创建的相机，再卸载并重新扫描插件库。
    Q_INVOKABLE bool reloadCameraPlugins();
    Q_INVOKABLE void refreshCameraParameters(const QString &name);
    Q_INVOKABLE quint64 applyCameraParametersAsync(const QString &name,
                                                   const QVariantMap &parameters);
    // 异步枚举：SDK 调用在专用线程池执行，完成/失败通过 devicesEnumerated 通知。
    Q_INVOKABLE bool refreshDevicesForProvider(const QString &providerId);

    // Blocking compatibility API. UI code should not call this directly.
    QVariant capture(const QString &name);
    Q_INVOKABLE QVariantList devicesForProvider(const QString &providerId);
    Q_INVOKABLE QStringList cameraNames() const;
    Q_INVOKABLE QVariantMap cameraInfo(const QString &name) const;
    Q_INVOKABLE QVariantMap cameraParameters(const QString &name);
    Q_INVOKABLE QVariantMap applyCameraParameters(const QString &name,
                                                  const QVariantMap &parameters);
    // Trusted script capture path: run.execute already authorizes execution,
    // while captureWithParams intentionally does not require camera.configure.
    Q_INVOKABLE QVariantMap applyCameraParametersForCapture(
        const QString &name, const QVariantMap &parameters);

    // Used by ScriptApi to wait on the camera I/O thread instead of the UI thread.
    Q_INVOKABLE QObject *cameraWorker(const QString &name) const;

signals:
    void camerasChanged();
    void cameraProvidersChanged();
    void pluginManagerChanged();
    void lastErrorChanged();
    void cameraStateChanged(const QString &name);
    void cameraCaptureFinished(const QString &name, const QString &imagePath,
                               const QString &error);
    void cameraCaptureFinishedWithContext(const QString &name,
                                          const QString &imagePath,
                                          const QString &error,
                                          const QVariantMap &result);
    void cameraOperationFinished(const QString &name, const QString &operation,
                                 const QVariantMap &result);
    void previewFrameReady(const QString &name, quint64 sequence);
    void previewFailed(const QString &name, const QString &error);
    void devicesEnumerated(const QString &providerId, const QVariantList &devices,
                           const QString &error);
    void enumeratingProviderIdChanged();

private:
    struct PendingTeardown {
        QThread *thread{nullptr};
        CameraWorker *worker{nullptr};
        QObject *camera{nullptr};
        QString providerId;
    };
    struct PendingApply {
        QString name;
        QVariantMap base;
        QVariantMap patch;
        quint64 schemaRevision{0};
    };

    quint64 nextRequestId();
    void removeCameraInternal(const QString &name, bool synchronous, bool clearPreview);
    void releasePluginCameras();
    void waitForPendingTeardowns();
    bool registerCameraObject(const QString &name, const QString &providerId,
                              const QString &deviceId, const QVariantMap &config,
                              QObject *cameraObject);
    QObject *createSimulatedCameraInternal(const QString &name,
                                           const QVariantMap &config,
                                           bool schemaEnabled);
    void destroyCameraObject(const QString &providerId, QObject *camera);
    bool attachCameraWorker(const QString &name, QObject *cameraObject);
    bool readWorkerSnapshot(CameraWorker *worker, QVariantMap *snapshot) const;
    bool syncSchemaFromSnapshot(const QString &name,
                                const QVariantMap &rawSchema,
                                const QVariantMap &fallbackValues);
    bool updateSchemaFromState(const QString &name, const QVariantMap &state);
    void mergeRuntimeState(const QString &name, const QVariantMap &state);
    void updateDesiredFromResult(const QString &name, const QVariantMap &patch,
                                 const QVariantMap &reported);
    void updateCameraState(const QString &name, const QVariantMap &state);
    QVariantMap cachedCameraState(const QString &name) const;
    QVariantMap resolvedParameters(const QString &name) const;
    QVariantMap resolveParameterSchema(const QString &providerId,
                                       const QVariantMap &rawSchema,
                                       const QVariantMap &fallbackValues,
                                       QString *source,
                                       const QVariantMap &existingSchema = {},
                                       const QString &existingSource = {}) const;
    QVariantMap validateApply(const QString &name,
                              const QVariantMap &base,
                              const QVariantMap &patch) const;
    QVariantMap applyCameraParametersInternal(const QString &name,
                                              const QVariantMap &parameters);
    void setLastError(const QString &message);
    bool hasCameraContract(QObject *candidate) const;
    void deliverCaptureResult(const QString &name, quint64 internalRequestId,
                              const QVariantMap &result);
    void finishDeviceEnumeration(const QString &providerId, const QVariantList &devices,
                                 const QString &error);

    QHash<QString, QObject *> m_cameras;
    QHash<QString, CameraWorker *> m_cameraWorkers;
    QHash<QString, QThread *> m_cameraThreads;
    QHash<QString, QString> m_cameraProviders;
    QHash<QString, QString> m_cameraDevices;
    // m_cameraConfigs contains only explicitly desired keys (caller config and
    // successful apply intent). Runtime reports live in a separate map so
    // device-side automatic/read-only changes are never masked.
    QHash<QString, QVariantMap> m_cameraConfigs;
    QHash<QString, QVariantMap> m_cameraRuntimeParameters;
    QHash<QString, QVariantMap> m_cameraSchemas;
    QHash<QString, QString> m_cameraSchemaSources;
    QHash<QString, quint64> m_cameraSchemaRevisions;
    QHash<QString, quint64> m_latestApplyRequests;
    QHash<quint64, PendingApply> m_pendingApplies;
    QHash<QString, QVariantMap> m_cameraStates;
    QHash<quint64, QVariantMap> m_captureContexts;
    QPointer<PluginManager> m_pluginManager;
    QString m_lastError;
    quint64 m_requestSequence{0};
    quint64 m_schemaRevisionSequence{0};
    QList<PendingTeardown> m_pendingTeardowns;
    CameraPreviewImageProvider *m_previewProvider{nullptr};
    AcquisitionDiagnostics *m_acquisitionDiagnostics{nullptr};
    bool m_ownsPreviewProvider{false};
    bool m_previewProviderAdopted{false};
    QHash<QString, quint64> m_previewSequences;
    QFuture<void> m_deviceEnumerationFuture;
    QString m_enumeratingProviderId;
};

#endif // CAMERAMANAGER_H
