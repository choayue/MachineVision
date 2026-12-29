#include "CameraManager.h"

#include "AcquisitionDiagnostics.h"
#include "CameraParameterSchema.h"
#include "CameraPreviewImageProvider.h"
#include "CameraWorker.h"
#include "auth/AuthManager.h"
#include "cameras/PluginManager.h"
#include "cameras/SimulatedCamera.h"

#include <QDateTime>
#include <QImage>
#include <QMetaObject>
#include <QQmlEngine>
#include <QThread>
#include <QtConcurrent/QtConcurrentRun>

namespace {
const QString kTestSimulatorProvider = QStringLiteral("test.simulator");

QVariantMap initialCameraState(const QVariantMap &config)
{
    return {
        {QStringLiteral("available"), true},
        {QStringLiteral("connected"), false},
        {QStringLiteral("statusText"), QStringLiteral("未连接")},
        {QStringLiteral("imagePath"), QString()},
        {QStringLiteral("width"), config.value(QStringLiteral("width"), 0).toInt()},
        {QStringLiteral("height"), config.value(QStringLiteral("height"), 0).toInt()},
        {QStringLiteral("connectionType"), QStringLiteral("camera")},
        {QStringLiteral("parameters"), config},
        {QStringLiteral("error"), QString()}
    };
}

}

CameraManager::CameraManager(QObject *parent)
    : QObject(parent)
{
    m_acquisitionDiagnostics = new AcquisitionDiagnostics(this);
    m_previewProvider = CameraPreviewImageProvider::sharedInstance();
    if (!m_previewProvider) {
        m_previewProvider = new CameraPreviewImageProvider;
        m_ownsPreviewProvider = true;
    }
}

QObject *CameraManager::acquisitionDiagnosticsObject() const
{
    return m_acquisitionDiagnostics;
}

CameraManager::~CameraManager()
{
    // 后台设备枚举可能仍在 SDK 内：等它结束再释放 PluginManager 引用。
    if (m_deviceEnumerationFuture.isRunning())
        m_deviceEnumerationFuture.waitForFinished();

    if (m_previewProvider && m_ownsPreviewProvider && !m_previewProviderAdopted) {
        delete m_previewProvider;
        m_previewProvider = nullptr;
    }
    // 等待所有异步拆卸完成；析构阶段不允许再依赖事件循环
    waitForPendingTeardowns();

    const auto names = m_cameras.keys();
    for (const QString &name : names)
        removeCameraInternal(name, true, false);
}

QVariantList CameraManager::cameras() const
{
    QVariantList result;
    for (QObject *cameraObject : m_cameras)
        result.append(QVariant::fromValue(cameraObject));
    return result;
}

QVariantList CameraManager::cameraProviders() const
{
    QVariantList result;
    if (m_pluginManager)
        result.append(m_pluginManager->cameraProviders());
    return result;
}

QVariantMap CameraManager::cameraCapabilities(const QString &providerId)
{
    QVariantMap capabilities;
    if (m_pluginManager && !providerId.trimmed().isEmpty()) {
        const QVariantMap info = m_pluginManager->providerInfo(providerId);
        capabilities = info.value(QStringLiteral("providerMetadata")).toMap();
    }
    return capabilities;
}

QObject *CameraManager::pluginManager() const
{
    return m_pluginManager;
}

void CameraManager::setPluginManager(QObject *manager)
{
    auto *pluginManager = qobject_cast<PluginManager *>(manager);
    if (m_pluginManager == pluginManager)
        return;

    if (m_pluginManager)
        disconnect(m_pluginManager, nullptr, this, nullptr);

    m_pluginManager = pluginManager;
    if (m_pluginManager) {
        connect(m_pluginManager, &PluginManager::pluginsChanged,
                this, &CameraManager::cameraProvidersChanged);
        connect(m_pluginManager, &PluginManager::pluginsAboutToReload,
                this, &CameraManager::releasePluginCameras, Qt::DirectConnection);
    }
    emit pluginManagerChanged();
    emit cameraProvidersChanged();
}

QString CameraManager::lastError() const
{
    return m_lastError;
}

QObject *CameraManager::createCamera(const QString &name,
                                     const QString &providerId,
                                     const QString &deviceId,
                                     const QVariantMap &config)
{
    if (name.isEmpty()) {
        setLastError(QStringLiteral("Camera name cannot be empty."));
        return nullptr;
    }
    if (m_cameras.contains(name)) {
        setLastError(QStringLiteral("Camera already exists: %1").arg(name));
        return nullptr;
    }

    if (!m_pluginManager) {
        setLastError(QStringLiteral("PluginManager is not available."));
        return nullptr;
    }

    const QVariantMap result = m_pluginManager->createCamera(
        providerId, name, deviceId, config);
    if (!result.value(QStringLiteral("ok")).toBool()) {
        setLastError(result.value(QStringLiteral("error")).toString());
        return nullptr;
    }

    QObject *cameraObject = result.value(QStringLiteral("camera")).value<QObject *>();
    if (!cameraObject || !hasCameraContract(cameraObject)) {
        if (cameraObject)
            m_pluginManager->destroyCamera(providerId, cameraObject);
        setLastError(QStringLiteral("Camera provider returned an invalid camera object."));
        return nullptr;
    }
    if (!registerCameraObject(name, providerId, deviceId, config, cameraObject)) {
        m_pluginManager->destroyCamera(providerId, cameraObject);
        setLastError(QStringLiteral("Unable to start camera I/O thread: %1").arg(name));
        return nullptr;
    }

    setLastError(QString());
    emit camerasChanged();
    return cameraObject;
}

QObject *CameraManager::createSimulatedCamera(const QString &name,
                                              const QVariantMap &config)
{
    return createSimulatedCameraInternal(name, config, true);
}

QObject *CameraManager::createSimulatedCameraWithoutSchema(
    const QString &name, const QVariantMap &config)
{
    return createSimulatedCameraInternal(name, config, false);
}

QObject *CameraManager::createSimulatedCameraInternal(
    const QString &name, const QVariantMap &config, bool schemaEnabled)
{
    if (name.isEmpty()) {
        setLastError(QStringLiteral("Camera name cannot be empty."));
        return nullptr;
    }
    if (m_cameras.contains(name)) {
        setLastError(QStringLiteral("Camera already exists: %1").arg(name));
        return nullptr;
    }

    auto *simulator = new SimulatedCamera;
    simulator->setName(name);
    simulator->setParameterSchemaEnabled(schemaEnabled);
    simulator->setConfig(config);
    if (!registerCameraObject(name, kTestSimulatorProvider, QString(), config,
                              simulator)) {
        delete simulator;
        setLastError(QStringLiteral("Unable to start camera I/O thread: %1").arg(name));
        return nullptr;
    }
    setLastError(QString());
    emit camerasChanged();
    return simulator;
}

bool CameraManager::registerCameraObject(const QString &name,
                                         const QString &providerId,
                                         const QString &deviceId,
                                         const QVariantMap &config,
                                         QObject *cameraObject)
{
    if (!cameraObject)
        return false;

    m_cameras.insert(name, cameraObject);
    m_cameraProviders.insert(name, providerId);
    m_cameraDevices.insert(name, deviceId);
    // Only the caller-provided configuration is explicit desired intent.
    // Observed values are runtime state and become visible through
    // resolvedParameters() without being frozen into m_cameraConfigs.
    m_cameraConfigs.insert(name, config);
    m_cameraRuntimeParameters.insert(name, {});
    m_cameraSchemas.insert(name, {});
    m_cameraSchemaSources.insert(name, {});
    m_cameraSchemaRevisions.insert(name, 0);
    m_cameraStates.insert(name, initialCameraState(config));

    // The manager owns camera devices for their whole lifetime. Without this,
    // QML can take JavaScript ownership of a QObject returned by an invokable
    // method and destroy the device while its I/O worker still references it.
    QQmlEngine::setObjectOwnership(cameraObject, QQmlEngine::CppOwnership);

    if (attachCameraWorker(name, cameraObject)) {
        // Read the initial parameters and schema only inside the I/O thread.
        // Doing this via the worker keeps the GUI thread away from device
        // objects even while a plugin is still initialising.
        QVariantMap snapshot;
        CameraWorker *worker = m_cameraWorkers.value(name, nullptr);
        if (readWorkerSnapshot(worker, &snapshot)) {
            const QVariantMap observed =
                snapshot.value(QStringLiteral("parameters")).toMap();
            m_cameraRuntimeParameters.insert(name, observed);
            syncSchemaFromSnapshot(
                name,
                snapshot.value(QStringLiteral("parameterSchema")).toMap(),
                observed);
        } else {
            syncSchemaFromSnapshot(name, {}, {});
        }
        m_cameraStates.insert(
            name, initialCameraState(resolvedParameters(name)));
        if (m_acquisitionDiagnostics) {
            m_acquisitionDiagnostics->recordConnectionState(
                name, false, -1, {{QStringLiteral("reason"),
                                   QStringLiteral("initialized")}});
        }
        return true;
    }
    m_cameras.remove(name);
    m_cameraProviders.remove(name);
    m_cameraDevices.remove(name);
    m_cameraConfigs.remove(name);
    m_cameraRuntimeParameters.remove(name);
    m_cameraSchemas.remove(name);
    m_cameraSchemaSources.remove(name);
    m_cameraSchemaRevisions.remove(name);
    m_latestApplyRequests.remove(name);
    for (auto it = m_pendingApplies.begin(); it != m_pendingApplies.end();) {
        if (it.value().name == name)
            it = m_pendingApplies.erase(it);
        else
            ++it;
    }
    m_cameraStates.remove(name);
    return false;
}

void CameraManager::removeCamera(const QString &name)
{
    removeCameraInternal(name, false, true);
}

void CameraManager::destroyCameraObject(const QString &providerId, QObject *camera)
{
    if (!camera)
        return;
    if (providerId == kTestSimulatorProvider || !m_pluginManager)
        delete camera;
    else
        m_pluginManager->destroyCamera(providerId, camera);
}

void CameraManager::removeCameraInternal(const QString &name, bool synchronous,
                                         bool clearPreview)
{
    QObject *cameraObject = m_cameras.take(name);
    if (!cameraObject)
        return;

    const bool wasConnected =
        m_cameraStates.value(name).value(QStringLiteral("connected")).toBool()
        || (m_acquisitionDiagnostics
            && m_acquisitionDiagnostics->cameraDiagnostics(name)
                   .value(QStringLiteral("connectionState")).toString()
                == QStringLiteral("connected"));
    if (wasConnected && m_acquisitionDiagnostics) {
        m_acquisitionDiagnostics->recordConnectionState(
            name, false, -1, {{QStringLiteral("reason"),
                               QStringLiteral("removed")}});
    }

    const QString providerId = m_cameraProviders.take(name);
    m_cameraDevices.remove(name);
    m_cameraConfigs.remove(name);
    m_cameraRuntimeParameters.remove(name);
    m_cameraSchemas.remove(name);
    m_cameraSchemaSources.remove(name);
    m_cameraSchemaRevisions.remove(name);
    m_latestApplyRequests.remove(name);
    for (auto it = m_pendingApplies.begin(); it != m_pendingApplies.end();) {
        if (it.value().name == name)
            it = m_pendingApplies.erase(it);
        else
            ++it;
    }
    m_cameraStates.remove(name);
    m_previewSequences.remove(name);
    // 析构阶段不访问引擎持有的共享 provider；运行期删除则清掉最后一帧
    if (m_previewProvider && (m_ownsPreviewProvider || clearPreview))
        m_previewProvider->clear(name);

    CameraWorker *worker = m_cameraWorkers.take(name);
    QThread *thread = m_cameraThreads.take(name);
    emit camerasChanged();

    if (!worker || !thread) {
        delete worker;
        delete thread;
        destroyCameraObject(providerId, cameraObject);
        return;
    }

    QThread *homeThread = this->thread();
    if (!thread->isRunning()) {
        worker->moveToThread(homeThread);
        delete worker;
        delete thread;
        destroyCameraObject(providerId, cameraObject);
        return;
    }

    // 让采集线程自己释放设备并退出；不阻塞 GUI 线程
    QMetaObject::invokeMethod(worker, [worker, homeThread]() {
        worker->releaseDevice(homeThread);
        worker->moveToThread(homeThread);
        QThread::currentThread()->quit();
    }, Qt::QueuedConnection);

    if (synchronous) {
        thread->wait();
        delete worker;
        delete thread;
        destroyCameraObject(providerId, cameraObject);
        return;
    }

    const PendingTeardown pending{thread, worker, cameraObject, providerId};
    m_pendingTeardowns.append(pending);
    connect(thread, &QThread::finished, this, [this, pending]() {
        for (int i = m_pendingTeardowns.size() - 1; i >= 0; --i) {
            if (m_pendingTeardowns.at(i).thread == pending.thread)
                m_pendingTeardowns.removeAt(i);
        }
        delete pending.worker;
        delete pending.thread;
        destroyCameraObject(pending.providerId, pending.camera);
    }, Qt::QueuedConnection);
}

QObject *CameraManager::camera(const QString &name) const
{
    return m_cameras.value(name, nullptr);
}

QObject *CameraManager::cameraWorker(const QString &name) const
{
    return m_cameraWorkers.value(name, nullptr);
}

void CameraManager::connectCamera(const QString &name)
{
    CameraWorker *worker = m_cameraWorkers.value(name, nullptr);
    if (!worker) {
        const QString error = QStringLiteral("Camera not found: %1").arg(name);
        setLastError(error);
        emit cameraOperationFinished(name, QStringLiteral("connect"),
                                     {{QStringLiteral("ok"), false},
                                      {QStringLiteral("error"), error}});
        return;
    }
    const quint64 requestId = nextRequestId();
    QMetaObject::invokeMethod(worker, [worker, requestId]() {
        worker->connectCamera(requestId);
    }, Qt::QueuedConnection);
}

void CameraManager::disconnectCamera(const QString &name)
{
    // 断开后不再需要旧预览帧；共享 provider 在运行期是安全的
    if (m_previewProvider)
        m_previewProvider->clear(name);
    m_previewSequences.remove(name);
    CameraWorker *worker = m_cameraWorkers.value(name, nullptr);
    if (!worker) {
        const QString error = QStringLiteral("Camera not found: %1").arg(name);
        setLastError(error);
        emit cameraOperationFinished(name, QStringLiteral("disconnect"),
                                     {{QStringLiteral("ok"), false},
                                      {QStringLiteral("error"), error}});
        return;
    }
    const quint64 requestId = nextRequestId();
    QMetaObject::invokeMethod(worker, [worker, requestId]() {
        worker->disconnectCamera(requestId);
    }, Qt::QueuedConnection);
}

void CameraManager::captureCamera(const QString &name)
{
    captureCameraWithContext(name, {});
}

void CameraManager::captureCameraWithContext(const QString &name,
                                             const QVariantMap &context)
{
    CameraWorker *worker = m_cameraWorkers.value(name, nullptr);
    const quint64 requestId = nextRequestId();
    m_captureContexts.insert(requestId, context);
    if (!worker) {
        const QString error = QStringLiteral("Camera not found: %1").arg(name);
        setLastError(error);
        deliverCaptureResult(
            name, requestId,
            {{QStringLiteral("ok"), false},
             {QStringLiteral("error"), error},
             {QStringLiteral("imagePath"), QString()},
             {QStringLiteral("finishedAtMs"),
              QDateTime::currentMSecsSinceEpoch()}});
        return;
    }

    const bool invoked = QMetaObject::invokeMethod(worker, [worker, requestId]() {
        worker->capture(requestId);
    }, Qt::QueuedConnection);
    if (!invoked) {
        const QString error =
            QStringLiteral("Unable to queue capture request: %1").arg(name);
        setLastError(error);
        deliverCaptureResult(
            name, requestId,
            {{QStringLiteral("ok"), false},
             {QStringLiteral("error"), error},
             {QStringLiteral("imagePath"), QString()},
             {QStringLiteral("finishedAtMs"),
              QDateTime::currentMSecsSinceEpoch()}});
    }
}

void CameraManager::startPreview(const QString &name, int intervalMs)
{
    CameraWorker *worker = m_cameraWorkers.value(name, nullptr);
    if (!worker)
        return;
    QMetaObject::invokeMethod(worker, "startPreview", Qt::QueuedConnection,
                              Q_ARG(int, qMax(20, intervalMs)));
}

void CameraManager::stopPreview(const QString &name)
{
    CameraWorker *worker = m_cameraWorkers.value(name, nullptr);
    if (!worker)
        return;
    QMetaObject::invokeMethod(worker, "stopPreview", Qt::QueuedConnection);
}

bool CameraManager::reloadCameraPlugins()
{
    if (!m_pluginManager)
        return false;
    if (!m_pluginManager->reloadPlugins()) {
        setLastError(m_pluginManager->lastError());
        emit camerasChanged();
        return false;
    }
    setLastError(QString());
    emit camerasChanged();
    return true;
}

void CameraManager::releasePluginCameras()
{
    // 插件库必须在所有插件相机（含等待拆卸的）释放后才能卸载
    waitForPendingTeardowns();

    QStringList pluginCameras;
    for (auto it = m_cameraProviders.cbegin(); it != m_cameraProviders.cend(); ++it) {
        if (it.value() != kTestSimulatorProvider)
            pluginCameras.append(it.key());
    }
    if (m_previewProvider) {
        for (const QString &name : std::as_const(pluginCameras))
            m_previewProvider->clear(name);
    }
    // 卸载插件库前必须同步等待相机线程释放设备
    for (const QString &name : std::as_const(pluginCameras))
        removeCameraInternal(name, true, true);
}

void CameraManager::waitForPendingTeardowns()
{
    const QList<PendingTeardown> pending = m_pendingTeardowns;
    m_pendingTeardowns.clear();
    for (const PendingTeardown &item : pending) {
        // 先断开完成回调，避免随后手动删除线程时触发二次清理
        disconnect(item.thread, nullptr, this, nullptr);
        if (item.thread->isRunning())
            item.thread->wait();
        item.worker->moveToThread(this->thread());
        delete item.worker;
        delete item.thread;
        destroyCameraObject(item.providerId, item.camera);
    }
}

void CameraManager::refreshCameraParameters(const QString &name)
{
    CameraWorker *worker = m_cameraWorkers.value(name, nullptr);
    if (!worker) {
        const QString error = QStringLiteral("Camera not found: %1").arg(name);
        setLastError(error);
        emit cameraOperationFinished(name, QStringLiteral("readParameters"),
                                     {{QStringLiteral("ok"), false},
                                      {QStringLiteral("error"), error}});
        return;
    }
    const quint64 requestId = nextRequestId();
    QMetaObject::invokeMethod(worker, [worker, requestId]() {
        worker->readParameters(requestId);
    }, Qt::QueuedConnection);
}

quint64 CameraManager::applyCameraParametersAsync(const QString &name,
                                                  const QVariantMap &parameters)
{
    const quint64 requestId = nextRequestId();
    if (!AuthManager::permit(QStringLiteral("camera.configure"),
                             QStringLiteral("修改相机参数"))) {
        const QString error = QStringLiteral("当前用户无权修改相机参数");
        setLastError(error);
        emit cameraOperationFinished(name, QStringLiteral("applyParameters"),
                                     {{QStringLiteral("ok"), false},
                                      {QStringLiteral("error"), error},
                                      {QStringLiteral("requestId"), requestId}});
        return requestId;
    }
    CameraWorker *worker = m_cameraWorkers.value(name, nullptr);
    if (!worker) {
        const QString error = QStringLiteral("Camera not found: %1").arg(name);
        setLastError(error);
        emit cameraOperationFinished(name, QStringLiteral("applyParameters"),
                                     {{QStringLiteral("ok"), false},
                                      {QStringLiteral("error"), error},
                                      {QStringLiteral("requestId"), requestId}});
        return requestId;
    }

    PendingApply pending;
    pending.name = name;
    pending.base = resolvedParameters(name);
    pending.patch = parameters;
    pending.schemaRevision = m_cameraSchemaRevisions.value(name);

    const QVariantMap errors = validateApply(name, pending.base, parameters);
    if (!errors.isEmpty()) {
        QStringList messages;
        for (auto it = errors.constBegin(); it != errors.constEnd(); ++it) {
            const QVariantMap error = it.value().toMap();
            messages.append(error.value(QStringLiteral("message")).toString());
        }
        const QString message = messages.isEmpty()
            ? QStringLiteral("相机参数校验失败")
            : QStringLiteral("相机参数校验失败：%1")
                  .arg(messages.mid(0, 3).join(QStringLiteral("；")));
        const QVariantMap result{
            {QStringLiteral("ok"), false},
            {QStringLiteral("error"), message},
            {QStringLiteral("fieldErrors"), errors},
            {QStringLiteral("requestId"), requestId}
        };
        QMetaObject::invokeMethod(this, [this, name, result]() {
            if (!m_cameras.contains(name))
                return;
            setLastError(result.value(QStringLiteral("error")).toString());
            emit cameraOperationFinished(name, QStringLiteral("applyParameters"), result);
        }, Qt::QueuedConnection);
        return requestId;
    }

    m_pendingApplies.insert(requestId, pending);
    m_latestApplyRequests.insert(name, requestId);
    const QVariantMap candidate =
        CameraParameterSchema::mergePatch(pending.base, parameters);
    QMetaObject::invokeMethod(worker, [worker, requestId, candidate]() {
        worker->applyParameters(requestId, candidate);
    }, Qt::QueuedConnection);
    return requestId;
}

QVariant CameraManager::capture(const QString &name)
{
    CameraWorker *worker = m_cameraWorkers.value(name, nullptr);
    if (!worker) {
        setLastError(QStringLiteral("Camera not found: %1").arg(name));
        return {};
    }

    QVariantMap result;
    const Qt::ConnectionType connection = worker->thread() == QThread::currentThread()
        ? Qt::DirectConnection : Qt::BlockingQueuedConnection;
    const bool invoked = QMetaObject::invokeMethod(worker, [worker, &result]() {
        result = worker->captureBlocking();
    }, connection);
    if (!invoked) {
        setLastError(QStringLiteral("Camera capture request failed: %1").arg(name));
        return {};
    }

    const QVariantMap state = result.value(QStringLiteral("state")).toMap();
    if (!state.isEmpty())
        updateCameraState(name, state);
    const QString error = result.value(QStringLiteral("error")).toString();
    setLastError(error);

    const QImage image = result.value(QStringLiteral("image")).value<QImage>();
    return image.isNull() ? QVariant() : QVariant::fromValue(image);
}

QVariantList CameraManager::devicesForProvider(const QString &providerId)
{
    if (!m_pluginManager) {
        setLastError(QStringLiteral("PluginManager is not available."));
        return {};
    }

    const QVariantMap info = m_pluginManager->providerInfo(providerId);
    const QVariantMap providerMetadata = info
        .value(QStringLiteral("providerMetadata")).toMap();
    if (providerMetadata.contains(QStringLiteral("sdkConfigured"))
        && !providerMetadata.value(QStringLiteral("sdkConfigured")).toBool()) {
        setLastError(providerMetadata.value(QStringLiteral("status")).toString());
        return {};
    }

    const QVariantList devices = m_pluginManager->enumerateDevices(providerId);
    if (devices.isEmpty()) {
        const QString error = m_pluginManager->lastError();
        if (!error.isEmpty())
            setLastError(error);
        else if (!info.value(QStringLiteral("error")).toString().isEmpty())
            setLastError(info.value(QStringLiteral("error")).toString());
    } else {
        setLastError(QString());
    }
    return devices;
}

bool CameraManager::refreshDevicesForProvider(const QString &providerId)
{
    if (!m_enumeratingProviderId.isEmpty())
        return false;

    m_enumeratingProviderId = providerId;
    emit enumeratingProviderIdChanged();

    if (!m_pluginManager) {
        finishDeviceEnumeration(providerId, {},
                                QStringLiteral("PluginManager is not available."));
        return false;
    }

    // 插件实例必须在 GUI 线程加载；SDK 枚举本身按 CameraProvider 契约在后台执行。
    const QVariantMap info = m_pluginManager->providerInfo(providerId);
    const QVariantMap providerMetadata = info
        .value(QStringLiteral("providerMetadata")).toMap();
    if (providerMetadata.contains(QStringLiteral("sdkConfigured"))
            && !providerMetadata.value(QStringLiteral("sdkConfigured")).toBool()) {
        finishDeviceEnumeration(providerId, {},
                                providerMetadata.value(QStringLiteral("status")).toString());
        return false;
    }
    if (!info.value(QStringLiteral("error")).toString().isEmpty()) {
        finishDeviceEnumeration(providerId, {}, info.value(QStringLiteral("error")).toString());
        return false;
    }
    PluginManager *plugins = m_pluginManager.data();
    m_deviceEnumerationFuture = QtConcurrent::run([this, plugins, providerId]() {
        QVariantList devices;
        QString error;
        if (plugins) {
            const QVariantMap result = plugins->enumerateDevicesForWorker(providerId);
            devices = result.value(QStringLiteral("devices")).toList();
            error = result.value(QStringLiteral("error")).toString();
        } else {
            error = QStringLiteral("PluginManager is not available.");
        }
        QMetaObject::invokeMethod(this, [this, providerId, devices, error]() {
            finishDeviceEnumeration(providerId, devices, error);
        }, Qt::QueuedConnection);
    });
    return true;
}

void CameraManager::finishDeviceEnumeration(const QString &providerId,
                                            const QVariantList &devices,
                                            const QString &error)
{
    if (m_enumeratingProviderId != providerId)
        return;
    m_enumeratingProviderId.clear();
    emit enumeratingProviderIdChanged();
    setLastError(error);
    emit devicesEnumerated(providerId, devices, error);
}

QStringList CameraManager::cameraNames() const
{
    QStringList names = m_cameras.keys();
    names.sort();
    return names;
}

QVariantMap CameraManager::cameraInfo(const QString &name) const
{
    if (!m_cameras.contains(name)) {
        return {
            {QStringLiteral("name"), name},
            {QStringLiteral("available"), false}
        };
    }

    QVariantMap info = cachedCameraState(name);
    info.insert(QStringLiteral("name"), name);
    info.insert(QStringLiteral("providerId"), m_cameraProviders.value(name));
    info.insert(QStringLiteral("deviceId"), m_cameraDevices.value(name));
    info.insert(QStringLiteral("parameters"), resolvedParameters(name));
    const QVariantMap schema = m_cameraSchemas.value(name);
    info.insert(QStringLiteral("parameterSchema"), schema);
    info.insert(QStringLiteral("schemaId"),
                schema.value(QStringLiteral("id")).toString());
    info.insert(QStringLiteral("schemaVersion"),
                schema.value(QStringLiteral("schemaVersion")).toInt());
    info.insert(QStringLiteral("schemaRevision"),
                m_cameraSchemaRevisions.value(name));
    info.insert(QStringLiteral("schemaFingerprint"),
                schema.value(QStringLiteral("schemaFingerprint")).toString());
    info.insert(QStringLiteral("schemaSource"),
                m_cameraSchemaSources.value(name));
    return info;
}

QVariantMap CameraManager::cameraParameters(const QString &name)
{
    if (!m_cameras.contains(name)) {
        setLastError(QStringLiteral("Camera not found: %1").arg(name));
        return {};
    }
    setLastError(QString());
    return resolvedParameters(name);
}

QVariantMap CameraManager::applyCameraParameters(const QString &name,
                                                 const QVariantMap &parameters)
{
    if (!AuthManager::permit(QStringLiteral("camera.configure"),
                             QStringLiteral("修改相机参数"))) {
        setLastError(QStringLiteral("当前用户无权修改相机参数"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), lastError()}};
    }
    return applyCameraParametersInternal(name, parameters);
}

QVariantMap CameraManager::applyCameraParametersForCapture(
    const QString &name, const QVariantMap &parameters)
{
    return applyCameraParametersInternal(name, parameters);
}

QVariantMap CameraManager::applyCameraParametersInternal(
    const QString &name, const QVariantMap &parameters)
{
    CameraWorker *worker = m_cameraWorkers.value(name, nullptr);
    if (!worker) {
        const QString error = QStringLiteral("Camera not found: %1").arg(name);
        setLastError(error);
        return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), error}};
    }

    const QVariantMap base = resolvedParameters(name);
    const QVariantMap errors = validateApply(name, base, parameters);
    if (!errors.isEmpty()) {
        QStringList messages;
        for (auto it = errors.constBegin(); it != errors.constEnd(); ++it) {
            messages.append(it.value().toMap()
                                .value(QStringLiteral("message")).toString());
        }
        const QString error = messages.isEmpty()
            ? QStringLiteral("相机参数校验失败")
            : QStringLiteral("相机参数校验失败：%1")
                  .arg(messages.mid(0, 3).join(QStringLiteral("；")));
        setLastError(error);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), error},
                {QStringLiteral("fieldErrors"), errors}};
    }

    const QVariantMap candidate =
        CameraParameterSchema::mergePatch(base, parameters);
    QVariantMap result;
    // A synchronous apply becomes the newest configuration intent. Earlier
    // async responses must not be considered current when they arrive later.
    m_latestApplyRequests.remove(name);
    const Qt::ConnectionType connection = worker->thread() == QThread::currentThread()
        ? Qt::DirectConnection : Qt::BlockingQueuedConnection;
    if (!QMetaObject::invokeMethod(worker, [worker, &result, candidate]() {
            result = worker->applyParametersBlocking(candidate);
        }, connection)) {
        const QString error = QStringLiteral("Camera parameter request failed: %1")
                                  .arg(name);
        setLastError(error);
        return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), error}};
    }

    const QVariantMap state = result.value(QStringLiteral("state")).toMap();
    if (!state.isEmpty()) {
        updateSchemaFromState(name, state);
        mergeRuntimeState(name, state);
    }
    const bool ok = result.value(QStringLiteral("ok"), true).toBool();
    if (ok) {
        updateDesiredFromResult(
            name, parameters, result.value(QStringLiteral("values")).toMap());
        setLastError(QString());
    } else {
        setLastError(result.value(QStringLiteral("error")).toString());
    }
    if (!state.isEmpty() || ok) {
        QVariantMap current = state.isEmpty() ? m_cameraStates.value(name)
                                              : state;
        current.insert(QStringLiteral("parameters"), resolvedParameters(name));
        m_cameraStates.insert(name, current);
        emit cameraStateChanged(name);
    }
    return result;
}

void CameraManager::deliverCaptureResult(const QString &name,
                                         quint64 internalRequestId,
                                         const QVariantMap &result)
{
    const QVariantMap correlation = m_captureContexts.take(internalRequestId);
    QVariantMap observation = correlation;
    for (auto it = result.cbegin(); it != result.cend(); ++it) {
        if (it.key() == QStringLiteral("context")
                || it.key() == QStringLiteral("correlation")) {
            continue;
        }
        observation.insert(it.key(), it.value());
    }

    const QVariantMap nestedState =
        result.value(QStringLiteral("state")).toMap();
    const QString error = result.value(QStringLiteral("error")).toString();
    const bool ok = result.value(QStringLiteral("ok"), error.isEmpty()).toBool()
            && error.isEmpty();
    QString imagePath = result.value(QStringLiteral("imagePath")).toString();
    if (imagePath.isEmpty())
        imagePath = nestedState.value(QStringLiteral("imagePath")).toString();
    if (imagePath.isEmpty())
        imagePath = correlation.value(QStringLiteral("imagePath")).toString();
    const qint64 finishedAtMs = result.contains(
                                    QStringLiteral("finishedAtMs"))
            ? result.value(QStringLiteral("finishedAtMs")).toLongLong()
            : QDateTime::currentMSecsSinceEpoch();

    observation.insert(QStringLiteral("cameraName"), name);
    observation.insert(QStringLiteral("captureRequestId"), internalRequestId);
    observation.insert(QStringLiteral("internalRequestId"), internalRequestId);
    if (!observation.contains(QStringLiteral("requestId"))) {
        observation.insert(QStringLiteral("requestId"),
                           QString::number(internalRequestId));
    }
    observation.insert(QStringLiteral("ok"), ok);
    observation.insert(QStringLiteral("error"), error);
    observation.insert(QStringLiteral("imagePath"), imagePath);
    observation.insert(QStringLiteral("finishedAtMs"), finishedAtMs);
    observation.insert(QStringLiteral("correlation"), correlation);
    observation.insert(QStringLiteral("context"), correlation);

    emit cameraCaptureFinished(name, imagePath, error);
    emit cameraCaptureFinishedWithContext(name, imagePath, error, observation);
}

quint64 CameraManager::nextRequestId()
{
    return ++m_requestSequence;
}

bool CameraManager::attachCameraWorker(const QString &name, QObject *cameraObject)
{
    auto *thread = new QThread(this);
    // 先启动线程再迁移对象：启动失败时对象仍在宿主线程，无需跨线程清理
    thread->start();
    if (!thread->isRunning()) {
        delete thread;
        return false;
    }
    auto *worker = new CameraWorker(cameraObject);

    if (cameraObject->parent())
        cameraObject->setParent(nullptr);
    cameraObject->moveToThread(thread);
    worker->moveToThread(thread);

    connect(worker, &CameraWorker::stateChanged, this,
            [this, name, worker](const QVariantMap &state) {
                if (m_cameraWorkers.value(name) != worker)
                    return;
                updateCameraState(name, state);
            });
    connect(worker, &CameraWorker::captureAttemptStarted, this,
            [this, name, worker](quint64 attemptId, qint64 requestedAtMs) {
                if (m_cameraWorkers.value(name) != worker
                        || !m_acquisitionDiagnostics) {
                    return;
                }
                m_acquisitionDiagnostics->recordAttemptStarted(
                    name, attemptId, requestedAtMs);
            });
    connect(worker, &CameraWorker::captureAttemptFinished, this,
            [this, name, worker](quint64 attemptId,
                                 const QVariantMap &result) {
                if (m_cameraWorkers.value(name) != worker
                        || !m_acquisitionDiagnostics) {
                    return;
                }
                m_acquisitionDiagnostics->recordAttemptFinished(
                    name, attemptId, result);
            });
    connect(worker, &CameraWorker::captureFinished, this,
            [this, name, worker](quint64 requestId,
                                 const QVariantMap &result) {
                if (m_cameraWorkers.value(name) != worker) {
                    m_captureContexts.remove(requestId);
                    return;
                }
                QVariantMap state = result.value(QStringLiteral("state")).toMap();
                if (state.isEmpty()) {
                    for (const QString &key :
                         {QStringLiteral("available"),
                          QStringLiteral("connected"),
                          QStringLiteral("statusText"),
                          QStringLiteral("imagePath"),
                          QStringLiteral("width"),
                          QStringLiteral("height"),
                          QStringLiteral("connectionType"),
                          QStringLiteral("parameters"),
                          QStringLiteral("error")}) {
                        if (result.contains(key))
                            state.insert(key, result.value(key));
                    }
                }
                if (!state.isEmpty())
                    updateCameraState(name, state);
                const QString error = result.value(QStringLiteral("error")).toString();
                setLastError(error);
                deliverCaptureResult(name, requestId, result);
            });
    connect(worker, &CameraWorker::previewFrame, this,
            [this, name, worker](const QImage &image) {
                if (m_cameraWorkers.value(name) != worker)
                    return;
                if (m_previewProvider)
                    m_previewProvider->setFrame(name, image);
                const quint64 sequence = ++m_previewSequences[name];
                emit previewFrameReady(name, sequence);
            }, Qt::QueuedConnection);
    connect(worker, &CameraWorker::previewFinished, this,
            [this, name, worker](const QString &error) {
                if (m_cameraWorkers.value(name) != worker)
                    return;
                emit previewFailed(name, error);
            }, Qt::QueuedConnection);
    connect(worker, &CameraWorker::operationFinished, this,
            [this, name, worker](quint64 requestId, const QString &operation,
                                 const QVariantMap &result) {
                if (m_cameraWorkers.value(name) != worker) {
                    m_pendingApplies.remove(requestId);
                    if (operation == QStringLiteral("applyParameters")) {
                        QVariantMap stale = result;
                        stale.insert(QStringLiteral("ok"), false);
                        stale.insert(QStringLiteral("stale"), true);
                        stale.insert(QStringLiteral("error"),
                                     QStringLiteral("相机参数请求已失效"));
                        stale.insert(QStringLiteral("requestId"), requestId);
                        stale.remove(QStringLiteral("state"));
                        emit cameraOperationFinished(name, operation, stale);
                    }
                    return;
                }
                if (operation == QStringLiteral("applyParameters")) {
                    QVariantMap response = result;
                    response.insert(QStringLiteral("requestId"), requestId);
                    const auto pendingIt = m_pendingApplies.find(requestId);
                    if (pendingIt == m_pendingApplies.end()) {
                        QVariantMap stale = response;
                        stale.insert(QStringLiteral("ok"), false);
                        stale.insert(QStringLiteral("stale"), true);
                        stale.insert(QStringLiteral("error"),
                                     QStringLiteral("相机参数请求已失效"));
                        stale.remove(QStringLiteral("state"));
                        emit cameraOperationFinished(name, operation, stale);
                        return;
                    }
                    const PendingApply pending = pendingIt.value();
                    m_pendingApplies.erase(pendingIt);
                    const QVariantMap state =
                        result.value(QStringLiteral("state")).toMap();
                    const bool schemaChanged =
                        !state.isEmpty() && updateSchemaFromState(name, state);
                    const bool sameSchema =
                        pending.schemaRevision == m_cameraSchemaRevisions.value(name);
                    const bool latest =
                        m_latestApplyRequests.value(name) == requestId;
                    if (!sameSchema || !latest) {
                        if (latest)
                            m_latestApplyRequests.remove(name);
                        if (schemaChanged)
                            emit cameraStateChanged(name);
                        QVariantMap stale = response;
                        stale.insert(QStringLiteral("ok"), false);
                        stale.insert(QStringLiteral("stale"), true);
                        stale.insert(QStringLiteral("error"),
                                     QStringLiteral("相机配置上下文已变化，旧结果未写回"));
                        stale.remove(QStringLiteral("state"));
                        setLastError(stale.value(QStringLiteral("error")).toString());
                        emit cameraOperationFinished(name, operation, stale);
                        return;
                    }

                    if (!state.isEmpty())
                        mergeRuntimeState(name, state);
                    const bool ok =
                        result.value(QStringLiteral("ok"), true).toBool();
                    if (ok) {
                        updateDesiredFromResult(
                            name, pending.patch,
                            result.value(QStringLiteral("values")).toMap());
                    }
                    if (!state.isEmpty() || ok) {
                        QVariantMap current = state.isEmpty()
                                ? m_cameraStates.value(name) : state;
                        current.insert(QStringLiteral("parameters"),
                                       resolvedParameters(name));
                        m_cameraStates.insert(name, current);
                        emit cameraStateChanged(name);
                    }
                    m_latestApplyRequests.remove(name);
                    setLastError(result.value(QStringLiteral("error")).toString());
                    emit cameraOperationFinished(name, operation, response);
                    return;
                }

                const QVariantMap state = result.value(QStringLiteral("state")).toMap();
                if (!state.isEmpty())
                    updateCameraState(name, state);
                setLastError(result.value(QStringLiteral("error")).toString());
                emit cameraOperationFinished(name, operation, result);
            });

    m_cameraWorkers.insert(name, worker);
    m_cameraThreads.insert(name, thread);
    return true;
}

void CameraManager::updateCameraState(const QString &name, const QVariantMap &state)
{
    if (!m_cameras.contains(name))
        return;
    if (state.contains(QStringLiteral("connected")) && m_acquisitionDiagnostics) {
        m_acquisitionDiagnostics->recordConnectionState(
            name, state.value(QStringLiteral("connected")).toBool());
    }
    updateSchemaFromState(name, state);
    mergeRuntimeState(name, state);
    QVariantMap resolvedState = state;
    resolvedState.insert(QStringLiteral("parameters"), resolvedParameters(name));
    m_cameraStates.insert(name, resolvedState);
    emit cameraStateChanged(name);
}

QVariantMap CameraManager::cachedCameraState(const QString &name) const
{
    return m_cameraStates.value(name, initialCameraState(m_cameraConfigs.value(name)));
}

QVariantMap CameraManager::resolvedParameters(const QString &name) const
{
    return CameraParameterSchema::mergePatch(
        m_cameraRuntimeParameters.value(name), m_cameraConfigs.value(name));
}

bool CameraManager::readWorkerSnapshot(CameraWorker *worker,
                                       QVariantMap *snapshot) const
{
    if (!worker || !snapshot)
        return false;
    const Qt::ConnectionType connection =
        worker->thread() == QThread::currentThread()
            ? Qt::DirectConnection : Qt::BlockingQueuedConnection;
    return QMetaObject::invokeMethod(
        worker, "readSnapshotBlocking", connection,
        Q_RETURN_ARG(QVariantMap, *snapshot));
}

bool CameraManager::syncSchemaFromSnapshot(
    const QString &name, const QVariantMap &rawSchema,
    const QVariantMap &fallbackValues)
{
    const QString existingSource = m_cameraSchemaSources.value(name);
    const QVariantMap existingSchema = m_cameraSchemas.value(name);
    QString source = existingSource;
    const QVariantMap schema = resolveParameterSchema(
        m_cameraProviders.value(name), rawSchema, fallbackValues, &source,
        existingSchema, existingSource);
    if (schema.isEmpty() && existingSchema.isEmpty())
        return false;
    const QString oldFingerprint =
        existingSchema.value(QStringLiteral("schemaFingerprint")).toString();
    const QString newFingerprint =
        schema.value(QStringLiteral("schemaFingerprint")).toString();
    const bool changed = existingSchema.isEmpty() != schema.isEmpty()
        || oldFingerprint != newFingerprint;
    if (source != existingSource)
        m_cameraSchemaSources.insert(name, source);
    if (!changed)
        return false;
    m_cameraSchemas.insert(name, schema);
    m_cameraSchemaRevisions.insert(name, ++m_schemaRevisionSequence);
    return true;
}

bool CameraManager::updateSchemaFromState(const QString &name,
                                          const QVariantMap &state)
{
    if (!state.contains(QStringLiteral("parameterSchema")))
        return false;
    const QVariantMap fallbackValues = state.contains(QStringLiteral("parameters"))
        ? state.value(QStringLiteral("parameters")).toMap()
        : m_cameraRuntimeParameters.value(name);
    return syncSchemaFromSnapshot(
        name, state.value(QStringLiteral("parameterSchema")).toMap(),
        fallbackValues);
}

void CameraManager::mergeRuntimeState(const QString &name,
                                      const QVariantMap &state)
{
    const QVariantMap parameters =
        state.value(QStringLiteral("parameters")).toMap();
    if (parameters.isEmpty())
        return;
    m_cameraRuntimeParameters.insert(
        name, CameraParameterSchema::mergePatch(
                  m_cameraRuntimeParameters.value(name), parameters));
}

void CameraManager::updateDesiredFromResult(const QString &name,
                                            const QVariantMap &patch,
                                            const QVariantMap &reported)
{
    QVariantMap desired = m_cameraConfigs.value(name);
    for (auto it = patch.constBegin(); it != patch.constEnd(); ++it) {
        desired.insert(it.key(), reported.contains(it.key())
                ? reported.value(it.key()) : it.value());
    }
    // Only keys that were already explicit desired intent may also be updated
    // from a report. Automatic/read-only values that merely appear in the full
    // device snapshot must stay in runtime state.
    const QStringList desiredKeys = desired.keys();
    for (const QString &key : desiredKeys) {
        if (reported.contains(key))
            desired.insert(key, reported.value(key));
    }
    m_cameraConfigs.insert(name, desired);
}

QVariantMap CameraManager::resolveParameterSchema(
    const QString &providerId,
    const QVariantMap &rawSchema,
    const QVariantMap &fallbackValues,
    QString *source,
    const QVariantMap &existingSchema,
    const QString &existingSource) const
{
    if (!rawSchema.isEmpty()) {
        if (source)
            *source = QStringLiteral("device");
        return CameraParameterSchema::normalize(rawSchema);
    }

    if (m_pluginManager && !providerId.trimmed().isEmpty()) {
        const QVariantMap info = m_pluginManager->providerInfo(providerId);
        const QVariantMap providerSchema =
            info.value(QStringLiteral("providerMetadata")).toMap()
                .value(QStringLiteral("parameterSchema")).toMap();
        if (!providerSchema.isEmpty()) {
            if (source)
                *source = QStringLiteral("provider");
            return CameraParameterSchema::normalize(providerSchema);
        }
    }

    // Inferred metadata describes the legacy parameter surface captured when
    // no schema existed. Keep it stable across runtime value changes so an
    // application report does not look like a schema revision.
    if (!existingSchema.isEmpty()
        && existingSource == QStringLiteral("inferred")) {
        if (source)
            *source = QStringLiteral("inferred");
        return existingSchema;
    }

    if (source)
        *source = QStringLiteral("inferred");
    return CameraParameterSchema::inferFromValues(fallbackValues);
}

QVariantMap CameraManager::validateApply(const QString &name,
                                         const QVariantMap &base,
                                         const QVariantMap &patch) const
{
    const QVariantMap candidate = CameraParameterSchema::mergePatch(base, patch);
    return CameraParameterSchema::validate(
        m_cameraSchemas.value(name), candidate, base);
}

void CameraManager::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}

bool CameraManager::hasCameraContract(QObject *candidate) const
{
    const QMetaObject *meta = candidate->metaObject();
    const char *requiredProperties[] = {"name", "connected", "statusText",
                                        "connectionType", "imagePath",
                                        "width", "height"};
    for (const char *propertyName : requiredProperties) {
        if (meta->indexOfProperty(propertyName) < 0)
            return false;
    }
    return meta->indexOfMethod("connect()") >= 0
        && meta->indexOfMethod("disconnect()") >= 0
        && meta->indexOfMethod("capture()") >= 0
        && meta->indexOfMethod("parameterValues()") >= 0
        && meta->indexOfMethod("applyParameters(QVariantMap)") >= 0;
}
