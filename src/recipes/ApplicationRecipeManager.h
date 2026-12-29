#ifndef APPLICATIONRECIPEMANAGER_H
#define APPLICATIONRECIPEMANAGER_H

#include <QObject>
#include <QPointer>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class ApplicationRecipeManager : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QVariantList recipes READ recipes NOTIFY recipesChanged)
    Q_PROPERTY(QString storageDirectory READ storageDirectory
               NOTIFY storageDirectoryChanged)
    Q_PROPERTY(QObject *connectionManager READ connectionManager
               WRITE setConnectionManager NOTIFY connectionManagerChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)

public:
    explicit ApplicationRecipeManager(QObject *parent = nullptr);

    QVariantList recipes() const { return m_recipes; }
    QString storageDirectory() const;
    QObject *connectionManager() const { return m_connectionManager; }
    void setConnectionManager(QObject *manager);
    QString lastError() const { return m_lastError; }

    Q_INVOKABLE void refresh();
    Q_INVOKABLE QString saveRecipe(const QString &id,
                                   const QString &name,
                                   const QString &productCode,
                                   const QString &description,
                                   const QVariantMap &configuration);
    Q_INVOKABLE QVariantMap loadRecipe(const QString &id);
    Q_INVOKABLE QVariantMap loadRecipeForRun(const QString &id);
    Q_INVOKABLE bool canApplyRecipe(const QString &id) const;
    Q_INVOKABLE bool publishRecipe(const QString &id);
    Q_INVOKABLE QVariantMap preflightRecipe(const QString &id) const;
    Q_INVOKABLE QVariantMap publishRecipeVersion(const QString &id);
    Q_INVOKABLE QVariantList recipeReleases(const QString &id) const;
    Q_INVOKABLE QVariantMap loadRecipeRelease(const QString &id, int version) const;
    Q_INVOKABLE QVariantMap rollbackRecipe(const QString &id, int version);
    Q_INVOKABLE bool deleteRecipe(const QString &id);
    Q_INVOKABLE QString duplicateRecipe(const QString &id,
                                        const QString &newName);
    // 导出配方到指定文件，供备份或迁移到其它设备
    Q_INVOKABLE bool exportRecipe(const QString &id, const QString &path);
    Q_INVOKABLE QVariantMap exportDeploymentPackage(const QString &id, int version,
                                                    const QString &path);
    Q_INVOKABLE QVariantMap inspectDeploymentPackage(
        const QString &path, const QStringList &installedProviders = {}) const;
    Q_INVOKABLE QVariantMap inspectDeploymentPackageDetailed(
        const QString &path, const QVariantMap &installedPlugins = {}) const;
    Q_INVOKABLE QVariantMap inspectDeploymentPackageWithRuntime(
        const QString &path, const QVariantMap &installedPlugins,
        const QVariantMap &runtimeEnvironment,
        const QStringList &confirmedRequirementIds) const;
    Q_INVOKABLE QVariantMap importDeploymentPackage(
        const QString &path, const QStringList &installedProviders = {},
        const QVariantMap &siteBindings = {});
    Q_INVOKABLE QVariantMap importDeploymentPackageDetailed(
        const QString &path, const QVariantMap &installedPlugins = {},
        const QVariantMap &siteBindings = {});
    Q_INVOKABLE QVariantMap importDeploymentPackageWithRuntime(
        const QString &path, const QVariantMap &installedPlugins,
        const QVariantMap &siteBindings,
        const QVariantMap &runtimeEnvironment,
        const QStringList &confirmedRequirementIds);
    // 部署包现场绑定配置档（独立于旧 site-connections.json）
    Q_INVOKABLE QVariantMap listSiteBindingProfiles();
    Q_INVOKABLE QVariantMap siteBindingProfile(const QString &id);
    Q_INVOKABLE QVariantMap saveSiteBindingProfile(
        const QVariantMap &profile, const QString &expectedRevision = {});
    Q_INVOKABLE QVariantMap removeSiteBindingProfile(
        const QString &id, const QString &expectedRevision = {});
    Q_INVOKABLE QVariantMap previewDeploymentBindings(
        const QString &path, const QVariantMap &installedPlugins = {},
        const QString &profileId = {}, const QVariantMap &manualBindings = {},
        const QVariantMap &runtimeEnvironment = {},
        const QStringList &confirmedRequirementIds = {});
    Q_INVOKABLE QVariantMap importDeploymentWithProfile(
        const QString &path, const QVariantMap &installedPlugins,
        const QString &profileId, const QVariantMap &manualBindings,
        const QVariantMap &runtimeEnvironment,
        const QStringList &confirmedRequirementIds,
        const QString &expectedPackageChecksum,
        const QString &expectedProfileRevision);
    Q_INVOKABLE QVariantMap backupInstallation(const QString &path);
    Q_INVOKABLE QVariantMap restoreInstallation(const QString &path);
    // 从文件导入配方，导入后一律为草稿；返回新配方 id，失败返回空
    Q_INVOKABLE QString importRecipe(const QString &path);
    // 比较两份整机配置，返回每个顶层分区的差异：
    // [{key, status: same|changed|added|removed, detail}]
    Q_INVOKABLE QVariantList compareConfiguration(const QVariantMap &current,
                                                  const QVariantMap &recipe) const;

signals:
    void recipesChanged();
    void storageDirectoryChanged();
    void connectionManagerChanged();
    void lastErrorChanged();

private:
    QString filePathForId(const QString &id) const;
    QString releaseDirectory(const QString &id) const;
    QString releasePath(const QString &id, int version) const;
    QVariantMap inspectDeploymentPackageInternal(
        const QString &path, const QVariantMap &installedPlugins,
        bool legacyInstalledProviders,
        const QVariantMap &runtimeEnvironment = {},
        const QStringList &confirmedRequirementIds = {}) const;
    QVariantMap importDeploymentPackageInternal(
        const QString &path, const QVariantMap &inspection,
        const QVariantMap &siteBindings);
    void setLastError(const QString &message) const;

    QVariantList m_recipes;
    QString m_storageDirectory;
    QPointer<QObject> m_connectionManager;
    mutable QString m_lastError;
};

#endif // APPLICATIONRECIPEMANAGER_H
