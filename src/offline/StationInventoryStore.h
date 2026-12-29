#ifndef STATIONINVENTORYSTORE_H
#define STATIONINVENTORYSTORE_H

#include <QObject>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class StationInventoryStore : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QVariantMap stationProfile READ stationProfile NOTIFY inventoryChanged)
    Q_PROPERTY(QVariantList fleetStations READ fleetStations NOTIFY inventoryChanged)
    Q_PROPERTY(QVariantList auditEvents READ auditEvents NOTIFY inventoryChanged)
    Q_PROPERTY(QVariantList deploymentRecords READ deploymentRecords NOTIFY inventoryChanged)
    Q_PROPERTY(QString storageDirectory READ storageDirectory CONSTANT)
    Q_PROPERTY(QString exchangeMode READ exchangeMode CONSTANT)
    Q_PROPERTY(bool remoteService READ remoteService CONSTANT)
    Q_PROPERTY(QString modeNote READ modeNote CONSTANT)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)

public:
    explicit StationInventoryStore(QObject *parent = nullptr);

    QVariantMap stationProfile() const { return m_localProfile; }
    QVariantList fleetStations() const { return m_fleetStations; }
    QVariantList auditEvents() const { return m_auditEvents; }
    QVariantList deploymentRecords() const { return m_deploymentRecords; }
    QString storageDirectory() const { return m_storageDirectory; }
    QString exchangeMode() const { return QStringLiteral("local-offline-file"); }
    bool remoteService() const { return false; }
    QString modeNote() const;
    QString lastError() const { return m_lastError; }

    Q_INVOKABLE void refresh();
    Q_INVOKABLE QVariantMap updateStationProfile(const QVariantMap &profile,
                                                 const QString &actor = {},
                                                 const QString &note = {});
    Q_INVOKABLE QVariantMap recordHealth(const QString &status,
                                         const QString &summary,
                                         const QVariantMap &details = {},
                                         const QString &actor = {},
                                         const QString &note = {});
    Q_INVOKABLE QVariantMap recordDeployment(const QVariantMap &deployment,
                                             const QString &actor = {},
                                             const QString &note = {});
    Q_INVOKABLE QVariantMap recordDeploymentPackage(const QVariantMap &packageInfo,
                                                    const QString &actor = {},
                                                    const QString &note = {});
    Q_INVOKABLE QVariantList stationAudit(const QString &stationId = {}) const;
    Q_INVOKABLE QVariantList stationDeployments(const QString &stationId = {}) const;
    Q_INVOKABLE QVariantMap manifestFor(const QString &stationId = {}) const;
    Q_INVOKABLE QVariantMap exportManifest(const QString &path,
                                           bool includeFleet = true);
    Q_INVOKABLE QVariantMap importManifest(const QString &path);
    Q_INVOKABLE QVariantMap importManifestData(const QVariantMap &manifest,
                                               const QString &sourceLabel = {});

signals:
    void inventoryChanged();
    void lastErrorChanged();

private:
    bool loadAll();
    void rebuildSnapshots();
    void persistProfile();
    void persistAudit();
    void persistDeployments();
    void persistFleet();
    QVariantMap applyLocalProfilePatch(const QVariantMap &patch,
                                       const QString &action,
                                       const QString &actor,
                                       const QString &note);
    QVariantMap failure(const QString &message);
    QVariantMap success(const QVariantMap &payload = {});
    void clearError();
    void setLastError(const QString &message);
    void appendLocalAudit(const QString &action, const QString &actor,
                          const QString &note, const QVariantList &changes,
                          const QString &stationId = {});
    QVariantMap normalizedStationProfile(const QVariantMap &source) const;
    QVariantMap normalizedDeployment(const QVariantMap &source,
                                     const QString &actor) const;
    QVariantList auditsForStationIds(const QStringList &stationIds) const;
    QVariantList deploymentsForStationIds(const QStringList &stationIds) const;
    QString manifestChecksum(const QVariantList &stations,
                             const QVariantList &audits,
                             const QVariantList &deployments) const;

    QString m_storageDirectory;
    QVariantMap m_localProfile;
    QVariantList m_localAudit;
    QVariantList m_localDeployments;
    QVariantMap m_importedProfiles;
    QVariantList m_importedAudits;
    QVariantList m_importedDeployments;
    QVariantList m_fleetStations;
    QVariantList m_auditEvents;
    QVariantList m_deploymentRecords;
    QString m_lastError;
};

#endif // STATIONINVENTORYSTORE_H
