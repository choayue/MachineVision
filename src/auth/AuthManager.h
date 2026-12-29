#ifndef AUTHMANAGER_H
#define AUTHMANAGER_H

#include <QObject>
#include <QReadWriteLock>
#include <QSet>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QVector>
#include <QtQml/qqmlregistration.h>

class QQmlEngine;
class QJSEngine;
class QTimer;

class AuthManager : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(bool authenticated READ authenticated NOTIFY sessionChanged)
    Q_PROPERTY(QString currentUserId READ currentUserId NOTIFY sessionChanged)
    Q_PROPERTY(QString currentUsername READ currentUsername NOTIFY sessionChanged)
    Q_PROPERTY(QString currentDisplayName READ currentDisplayName NOTIFY sessionChanged)
    Q_PROPERTY(Role currentRole READ currentRole NOTIFY sessionChanged)
    Q_PROPERTY(QString currentRoleName READ currentRoleName NOTIFY sessionChanged)
    Q_PROPERTY(QString currentRoleId READ currentRoleId NOTIFY sessionChanged)
    Q_PROPERTY(QString currentRoleLabel READ currentRoleLabel NOTIFY sessionChanged)
    Q_PROPERTY(bool passwordChangeRequired READ passwordChangeRequired
               NOTIFY passwordChangeRequiredChanged)
    Q_PROPERTY(QVariantList users READ users NOTIFY usersChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    Q_PROPERTY(QString storageDirectory READ storageDirectory CONSTANT)
    Q_PROPERTY(QString roleStoragePath READ roleStoragePath CONSTANT)
    Q_PROPERTY(int rolesRevision READ rolesRevision NOTIFY rolesChanged)
    Q_PROPERTY(QString roleCatalogWarning READ roleCatalogWarning NOTIFY rolesChanged)
    Q_PROPERTY(int idleTimeoutMinutes READ idleTimeoutMinutes WRITE setIdleTimeoutMinutes
               NOTIFY idleTimeoutMinutesChanged)

public:
    enum Role : int {
        Guest = 0,
        Operator = 1,
        Engineer = 2,
        Admin = 3
    };
    Q_ENUM(Role)

    explicit AuthManager(QObject *parent = nullptr);
    ~AuthManager() override;

    static AuthManager *instance();
    static AuthManager *create(QQmlEngine *qmlEngine, QJSEngine *jsEngine);

    bool authenticated() const { return m_authenticated; }
    QString currentUserId() const { return m_currentUserId; }
    QString currentUsername() const { return currentUser().username; }
    QString currentDisplayName() const { return currentUser().displayName; }
    Role currentRole() const { return legacyRoleForId(currentUser().roleId); }
    QString currentRoleName() const;
    QString currentRoleId() const;
    QString currentRoleLabel() const;
    bool passwordChangeRequired() const { return currentUser().mustChangePassword; }
    QVariantList users() const;
    QString lastError() const { return m_lastError; }
    QString storageDirectory() const { return m_storageDirectory; }
    QString roleStoragePath() const;
    int rolesRevision() const { return m_rolesRevision; }
    QString roleCatalogWarning() const { return m_roleCatalogWarning; }
    int idleTimeoutMinutes() const { return m_idleTimeoutMinutes; }

    void setIdleTimeoutMinutes(int minutes);

    Q_INVOKABLE bool login(const QString &username, const QString &password);
    Q_INVOKABLE void logout();
    Q_INVOKABLE bool changePassword(const QString &currentPassword,
                                    const QString &newPassword);
    Q_INVOKABLE bool resetPassword(const QString &userId, const QString &newPassword);
    Q_INVOKABLE bool createUser(const QString &username,
                                const QString &displayName,
                                int role,
                                const QString &password);
    Q_INVOKABLE bool updateUser(const QString &userId,
                                const QString &displayName,
                                int role,
                                bool active);
    Q_INVOKABLE bool createUserWithRole(const QString &username,
                                        const QString &displayName,
                                        const QString &roleId,
                                        const QString &password);
    Q_INVOKABLE bool updateUserWithRole(const QString &userId,
                                        const QString &displayName,
                                        const QString &roleId,
                                        bool active);
    Q_INVOKABLE bool can(const QString &capability) const;
    Q_INVOKABLE QStringList capabilities() const;
    Q_INVOKABLE QVariantList roles() const;
    Q_INVOKABLE QVariantList historicalRoles() const;
    Q_INVOKABLE QVariantList capabilityCatalog() const;
    Q_INVOKABLE QVariantMap roleById(const QString &roleId) const;
    Q_INVOKABLE QString roleLabelForId(const QString &roleId) const;
    Q_INVOKABLE bool roleExists(const QString &roleId) const;
    Q_INVOKABLE QVariantMap createRole(const QString &label,
                                       const QString &description,
                                       const QVariantList &capabilities);
    Q_INVOKABLE QVariantMap updateRole(const QString &roleId,
                                       const QString &label,
                                       const QString &description,
                                       const QVariantList &capabilities);
    Q_INVOKABLE QVariantMap removeRole(const QString &roleId);
    Q_INVOKABLE QString roleName(int role) const;
    Q_INVOKABLE QString roleLabel(int role) const;
    Q_INVOKABLE QVariantList recentAudit(int limit = 100) const;
    Q_INVOKABLE void touchSession();
    Q_INVOKABLE void setSessionBusy(bool busy);
    void auditAccess(const QString &action, const QString &capability,
                     const QString &details);
    static void auditOutcome(const QString &action, const QString &result,
                             const QString &capability, const QString &details);

    // Business code must use this entry point, not the QML-visible can() helper.
    static bool permit(const QString &capability, const QString &action = {});
    static QStringList supportedRoleNames();
    static QStringList knownRolePolicyNames();
    bool checkPermission(const QString &capability, const QString &action);

signals:
    void sessionChanged();
    void passwordChangeRequiredChanged();
    void usersChanged();
    void rolesChanged();
    void lastErrorChanged();
    void idleTimeoutMinutesChanged();
    void sessionExpired();
    void permissionDenied(const QString &capability, const QString &action);

private:
    struct UserRecord {
        QString id;
        QString username;
        QString displayName;
        QString roleId;
        QString passwordHash;
        QString passwordSalt;
        int passwordIterations{0};
        bool active{true};
        bool mustChangePassword{false};
        QString createdAt;
        QString updatedAt;
        QString lastLoginAt;
    };

    struct RoleDefinition {
        QString id;
        QString label;
        QString description;
        QStringList capabilities;
        QStringList opaqueCapabilities;
        bool builtIn{false};
        bool retired{false};
    };

    UserRecord currentUser() const;
    int userIndexById(const QString &id) const;
    int userIndexByUsername(const QString &username) const;
    bool loadUsers();
    bool saveUsers() const;
    // 保存失败时回滚内存中的用户表与当前用户，保证内存与磁盘一致
    bool persistUsers(const QVector<UserRecord> &snapshot,
                      const QString &snapshotCurrentUserId);
    void seedBootstrapAdmin();
    bool validatePassword(const QString &password, QString *error = nullptr) const;
    bool setPassword(UserRecord &user, const QString &password);
    bool verifyPassword(const UserRecord &user, const QString &password) const;
    void expireSession();
    void setLastError(const QString &message);
    void setRoleCatalogWarning(const QString &warning);
    void writeAudit(const QString &action,
                    const QString &result,
                    const QString &capability = {},
                    const QString &details = {},
                    const UserRecord *actor = nullptr);
    static QVector<RoleDefinition> builtInRoleDefinitions();
    static QVariantList capabilityCatalogEntries();
    static QSet<QString> validCapabilityIds();
    static bool isBuiltInRoleId(const QString &roleId);
    static bool isValidCustomRoleId(const QString &roleId);
    static Role legacyRoleForId(const QString &roleId);
    static void publishRoleRegistry(const QVector<RoleDefinition> &customRoles);
    QVector<RoleDefinition> allRoleDefinitions() const;
    const RoleDefinition *findRoleDefinition(const QString &roleId) const;
    QSet<QString> capabilitiesForRoleId(const QString &roleId) const;
    bool roleCapabilitiesContainedInCurrentUser(const QString &roleId) const;
    bool roleLabelInUse(const QString &label, const QString &excludeRoleId = {}) const;
    QVariantMap roleToMap(const RoleDefinition &role) const;
    bool validateRoleFields(const QString &label,
                            const QString &description,
                            const QVariantList &capabilities,
                            const QString &excludeRoleId,
                            QStringList *normalizedCapabilities,
                            QString *error) const;
    QString generateRoleId() const;
    bool loadRoles();
    bool saveRoles() const;
    bool persistRoles(const QVector<RoleDefinition> &snapshot,
                      int snapshotRevision);
    static QString normalizedUsername(const QString &username);

    static AuthManager *s_instance;
    static QReadWriteLock s_roleRegistryLock;
    static QStringList s_assignableRoleIds;
    static QStringList s_knownRolePolicyIds;

    QVector<UserRecord> m_users;
    QVector<RoleDefinition> m_customRoles;
    QString m_currentUserId;
    QString m_storageDirectory;
    QString m_lastError;
    QString m_roleCatalogWarning;
    bool m_authenticated{false};
    int m_idleTimeoutMinutes{30};
    bool m_sessionBusy{false};
    int m_rolesRevision{0};
    bool m_roleStorageLocked{false};
    QTimer *m_idleTimer{nullptr};
};

#endif // AUTHMANAGER_H
