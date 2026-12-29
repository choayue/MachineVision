#ifndef PLUGINMANAGER_H
#define PLUGINMANAGER_H

#include <QObject>
#include <QHash>
#include <QList>
#include <QMutex>
#include <QSet>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class ICameraProvider;
class IAlgorithmProvider;
class IConnectionProvider;
class QPluginLoader;

class PluginManager : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList plugins READ plugins NOTIFY pluginsChanged)
    Q_PROPERTY(QVariantList cameraProviders READ cameraProviders NOTIFY pluginsChanged)
    Q_PROPERTY(QVariantList algorithmProviders READ algorithmProviders NOTIFY pluginsChanged)
    Q_PROPERTY(QVariantList connectionProviders READ connectionProviders NOTIFY pluginsChanged)
    Q_PROPERTY(QStringList searchPaths READ searchPaths NOTIFY searchPathsChanged)
    Q_PROPERTY(QString userPluginDirectory READ userPluginDirectory NOTIFY searchPathsChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    QML_ELEMENT

public:
    explicit PluginManager(QObject *parent = nullptr);
    ~PluginManager() override;

    QVariantList plugins() const;
    QVariantList cameraProviders() const;
    QVariantList algorithmProviders() const;
    Q_INVOKABLE QVariantList connectionProviders() const;
    QStringList searchPaths() const;
    QString userPluginDirectory() const;
    QString lastError() const;

    Q_INVOKABLE void refresh();
    // 卸载已加载的插件并重新扫描（热重载）。卸载前发出 pluginsAboutToReload，
    // 相机/算法/连接管理器据此同步释放插件创建的对象。
    Q_INVOKABLE bool reloadPlugins();
    // 将插件目录（清单 + 动态库及同目录依赖）安装到用户插件目录并重新加载。
    Q_INVOKABLE QVariantMap installPlugin(const QString &sourceDirectory);
    // 移除用户插件目录中安装的插件并释放其运行时资源。
    Q_INVOKABLE QVariantMap removePlugin(const QString &providerId);
    Q_INVOKABLE QVariantMap providerInfo(const QString &providerId);
    Q_INVOKABLE QVariantList enumerateDevices(const QString &providerId);
    // 供 CameraManager 的后台线程调用：provider 必须已在 GUI 线程加载。
    // 返回 {devices, error}，不修改 QObject 状态、不发信号。
    QVariantMap enumerateDevicesForWorker(const QString &providerId);
    QVariantMap createCamera(const QString &providerId,
                             const QString &instanceName,
                             const QString &deviceId,
                             const QVariantMap &config);
    void destroyCamera(const QString &providerId, QObject *camera);
    Q_INVOKABLE QStringList algorithmTypes();
    Q_INVOKABLE QStringList algorithmTypesForProvider(const QString &providerId);
    Q_INVOKABLE QVariantMap createAlgorithmByType(const QString &instanceName,
                                                  const QString &type,
                                                  const QVariantMap &config);
    Q_INVOKABLE void destroyAlgorithm(const QString &providerId, QObject *algorithm);
    Q_INVOKABLE QVariantList connectionTypeDescriptors();
    Q_INVOKABLE QVariantMap connectionTypeInfo(const QString &type);
    Q_INVOKABLE QVariantMap createConnectionByType(
        const QString &instanceName, const QString &type,
        const QVariantMap &params);
    // 连接必须由 GUI 线程 Provider 同步销毁；返回后仍存活会让卸载失败。
    Q_INVOKABLE void destroyConnection(const QString &providerId,
                                       QObject *connection);

signals:
    void pluginsChanged();
    void pluginsAboutToReload();
    void searchPathsChanged();
    void lastErrorChanged();

private:
    struct PluginEntry;

    void rebuildSearchPaths();
    void scanPluginDirectory(const QString &directory,
                             QHash<QString, QString> &manifestIds);
    void resolveDependencies();
    ICameraProvider *loadProvider(const QString &providerId);
    IAlgorithmProvider *loadAlgorithmProvider(const QString &providerId);
    IConnectionProvider *loadConnectionProvider(const QString &providerId);
    ICameraProvider *loadProviderInternal(PluginEntry *entry,
                                          QSet<QString> *visiting);
    IAlgorithmProvider *loadAlgorithmProviderInternal(PluginEntry *entry,
                                                      QSet<QString> *visiting);
    IConnectionProvider *loadConnectionProviderInternal(
        PluginEntry *entry, QSet<QString> *visiting);
    bool ensureDependenciesLoaded(PluginEntry *entry, QSet<QString> *visiting,
                                  QString *failedDependency);
    QString entryStatus(const PluginEntry *entry) const;
    QString entryErrorText(const PluginEntry *entry) const;
    QString findLibraryPath(const PluginEntry *entry) const;
    PluginEntry *entryById(const QString &providerId) const;
    QVariantMap entryInfo(const PluginEntry *entry) const;
    void setLastError(const QString &message);
    bool ensureManagementPermission(const QString &action);
    bool reloadPluginsInternal();
    bool unloadAllProviders();
    bool ensureConnectionDescriptors(PluginEntry *entry);
    PluginEntry *connectionEntryForType(const QString &type);
    bool releaseConnectionObjects(PluginEntry *entry, QString *error);
    void retireConnectionProvider(PluginEntry *entry, const QString &error);
    void notifyPluginsChanged();

    QList<PluginEntry *> m_entries;
    QStringList m_searchPaths;
    QString m_userPluginDirectory;
    QString m_lastError;
    int m_pluginNotificationSuppression{0};
    bool m_deferredPluginsChanged{false};
    // 枚举期间阻止插件刷新/热重载删除 provider；热重载使用 tryLock 失败即报错。
    mutable QMutex m_enumerationMutex;
};

#endif // PLUGINMANAGER_H
