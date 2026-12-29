#include "AuthManager.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPasswordDigestor>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QSaveFile>
#include <QTimer>
#include <QUuid>
#include <QtQml/QQmlEngine>

#include <algorithm>

namespace {
constexpr int kSchemaVersion = 1;
constexpr int kRolesSchemaVersion = 2;
constexpr int kPasswordIterations = 120000;
constexpr int kMinimumPasswordLength = 8;
constexpr int kMaximumCustomRoles = 64;
constexpr int kMaximumRoleLabelLength = 48;
constexpr int kMaximumRoleDescriptionLength = 240;
constexpr qint64 kMaximumAuditBytes = 5 * 1024 * 1024;

QString timestampNow()
{
    return QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
}

QString auditPathFor(const QString &directory)
{
    return directory + QStringLiteral("/audit.jsonl");
}

QString usersPathFor(const QString &directory)
{
    return directory + QStringLiteral("/users.json");
}

QString rolesPathFor(const QString &directory)
{
    return directory + QStringLiteral("/roles.json");
}

QString corruptBackupSuffix()
{
    return QDateTime::currentDateTimeUtc().toString(QStringLiteral("yyyyMMdd-HHmmss"));
}

QString roleStorageName(AuthManager::Role role)
{
    switch (role) {
    case AuthManager::Admin:
        return QStringLiteral("admin");
    case AuthManager::Engineer:
        return QStringLiteral("engineer");
    case AuthManager::Operator:
        return QStringLiteral("operator");
    case AuthManager::Guest:
        break;
    }
    return QStringLiteral("guest");
}

QString roleIdForLegacyValue(int role)
{
    switch (static_cast<AuthManager::Role>(role)) {
    case AuthManager::Admin:
        return QStringLiteral("admin");
    case AuthManager::Engineer:
        return QStringLiteral("engineer");
    case AuthManager::Operator:
        return QStringLiteral("operator");
    case AuthManager::Guest:
        break;
    }
    return {};
}

QString normalizedRoleLabel(const QString &label)
{
    return label.trimmed().toCaseFolded();
}

bool constantTimeEquals(const QByteArray &left, const QByteArray &right)
{
    if (left.size() != right.size())
        return false;
    unsigned char difference = 0;
    for (qsizetype i = 0; i < left.size(); ++i)
        difference |= static_cast<unsigned char>(left.at(i) ^ right.at(i));
    return difference == 0;
}
}

AuthManager *AuthManager::s_instance = nullptr;
QReadWriteLock AuthManager::s_roleRegistryLock;
QStringList AuthManager::s_assignableRoleIds{
    QStringLiteral("operator"),
    QStringLiteral("engineer"),
    QStringLiteral("admin")
};
QStringList AuthManager::s_knownRolePolicyIds{
    QStringLiteral("operator"),
    QStringLiteral("engineer"),
    QStringLiteral("admin")
};

AuthManager::AuthManager(QObject *parent)
    : QObject(parent)
    , m_idleTimer(new QTimer(this))
{
    s_instance = this;

    const QString overrideDirectory = qEnvironmentVariable("MACHINEVISION_AUTH_DIR").trimmed();
    if (!overrideDirectory.isEmpty()) {
        m_storageDirectory = QDir(overrideDirectory).absolutePath();
    } else {
        const QString baseOverride = qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
        const QString base = QDir::cleanPath(baseOverride.isEmpty()
            ? QCoreApplication::applicationDirPath() + QStringLiteral("/../../..")
            : baseOverride);
        m_storageDirectory = base + QStringLiteral("/Auth");
    }

    m_idleTimer->setSingleShot(true);
    connect(m_idleTimer, &QTimer::timeout, this, &AuthManager::expireSession);

    if (!QDir().mkpath(m_storageDirectory)) {
        setLastError(QStringLiteral("无法创建账号数据目录：%1").arg(m_storageDirectory));
        publishRoleRegistry({});
        return;
    }

    // 角色目录必须先于用户表加载：用户记录以稳定角色 ID 引用角色，
    // 自定义角色在能力判定和 UI 展示时都需要立即可用。
    loadRoles();

    if (!QFileInfo::exists(usersPathFor(m_storageDirectory))) {
        seedBootstrapAdmin();
        if (!saveUsers())
            return;
    } else if (!loadUsers()) {
        return;
    }
}

AuthManager::~AuthManager()
{
    if (s_instance == this) {
        s_instance = nullptr;
        publishRoleRegistry({});
    }
}

AuthManager *AuthManager::instance()
{
    return s_instance;
}

AuthManager *AuthManager::create(QQmlEngine *qmlEngine, QJSEngine *jsEngine)
{
    Q_UNUSED(qmlEngine)
    Q_UNUSED(jsEngine)
    if (s_instance) {
        QQmlEngine::setObjectOwnership(s_instance, QQmlEngine::CppOwnership);
        return s_instance;
    }
    auto *instance = new AuthManager(QCoreApplication::instance());
    QQmlEngine::setObjectOwnership(instance, QQmlEngine::CppOwnership);
    return instance;
}

QString AuthManager::currentRoleName() const
{
    return currentRoleId();
}

QString AuthManager::currentRoleId() const
{
    if (!m_authenticated)
        return QStringLiteral("guest");
    const int index = userIndexById(m_currentUserId);
    if (index < 0)
        return QStringLiteral("guest");
    const QString roleId = m_users.at(index).roleId;
    return roleId.isEmpty() ? QStringLiteral("guest") : roleId;
}

QString AuthManager::currentRoleLabel() const
{
    if (!m_authenticated)
        return roleLabelForId(QStringLiteral("guest"));
    return roleLabelForId(currentRoleId());
}

QString AuthManager::roleStoragePath() const
{
    return rolesPathFor(m_storageDirectory);
}

QVariantList AuthManager::users() const
{
    if (!can(QStringLiteral("users.manage")))
        return {};
    QVariantList result;
    for (const UserRecord &user : m_users) {
        result.append(QVariantMap{
            {QStringLiteral("id"), user.id},
            {QStringLiteral("username"), user.username},
            {QStringLiteral("displayName"), user.displayName},
            {QStringLiteral("roleId"), user.roleId},
            {QStringLiteral("role"), static_cast<int>(legacyRoleForId(user.roleId))},
            {QStringLiteral("roleName"), user.roleId},
            {QStringLiteral("roleLabel"), roleLabelForId(user.roleId)},
            {QStringLiteral("roleBuiltIn"), isBuiltInRoleId(user.roleId)},
            {QStringLiteral("roleMissing"), !roleExists(user.roleId)},
            {QStringLiteral("active"), user.active},
            {QStringLiteral("mustChangePassword"), user.mustChangePassword},
            {QStringLiteral("createdAt"), user.createdAt},
            {QStringLiteral("lastLoginAt"), user.lastLoginAt},
            {QStringLiteral("isCurrent"), user.id == m_currentUserId}
        });
    }
    return result;
}

void AuthManager::setIdleTimeoutMinutes(int minutes)
{
    minutes = qBound(0, minutes, 24 * 60);
    if (m_idleTimeoutMinutes == minutes)
        return;
    m_idleTimeoutMinutes = minutes;
    emit idleTimeoutMinutesChanged();
    if (m_authenticated)
        touchSession();
}

bool AuthManager::login(const QString &username, const QString &password)
{
    const QString normalized = normalizedUsername(username);
    const int index = userIndexByUsername(normalized);
    if (index < 0) {
        setLastError(QStringLiteral("用户名或密码错误"));
        writeAudit(QStringLiteral("session.login"), QStringLiteral("denied"), QString(),
                   QStringLiteral("username=%1").arg(normalized));
        return false;
    }

    const UserRecord &candidate = m_users.at(index);
    if (!candidate.active || !verifyPassword(candidate, password)) {
        setLastError(QStringLiteral("用户名或密码错误"));
        writeAudit(QStringLiteral("session.login"), QStringLiteral("denied"), QString(),
                   QStringLiteral("username=%1").arg(normalized), &candidate);
        return false;
    }

    const QVector<UserRecord> snapshot = m_users;
    const QString snapshotCurrentUserId = m_currentUserId;
    m_currentUserId = candidate.id;
    m_users[index].lastLoginAt = timestampNow();
    if (!persistUsers(snapshot, snapshotCurrentUserId))
        return false;

    m_authenticated = true;
    setLastError(QString());
    writeAudit(QStringLiteral("session.login"), QStringLiteral("allowed"), QString(),
               QStringLiteral("role=%1").arg(candidate.roleId), &candidate);
    emit sessionChanged();
    emit passwordChangeRequiredChanged();
    touchSession();
    return true;
}

void AuthManager::logout()
{
    if (!m_authenticated)
        return;
    writeAudit(QStringLiteral("session.logout"), QStringLiteral("allowed"));
    m_idleTimer->stop();
    m_authenticated = false;
    m_sessionBusy = false;
    m_currentUserId.clear();
    emit sessionChanged();
    emit passwordChangeRequiredChanged();
}

bool AuthManager::changePassword(const QString &currentPassword,
                                 const QString &newPassword)
{
    const int index = userIndexById(m_currentUserId);
    if (!m_authenticated || index < 0) {
        setLastError(QStringLiteral("当前没有登录用户"));
        return false;
    }
    if (!verifyPassword(m_users.at(index), currentPassword)) {
        setLastError(QStringLiteral("当前密码不正确"));
        writeAudit(QStringLiteral("password.change"), QStringLiteral("denied"),
                   QStringLiteral("users.manage"), QStringLiteral("current password rejected"),
                   &m_users.at(index));
        return false;
    }
    if (!validatePassword(newPassword))
        return false;
    if (verifyPassword(m_users.at(index), newPassword)) {
        setLastError(QStringLiteral("新密码不能与当前密码相同"));
        return false;
    }
    const QVector<UserRecord> snapshot = m_users;
    const QString snapshotCurrentUserId = m_currentUserId;
    if (!setPassword(m_users[index], newPassword))
        return false;
    m_users[index].mustChangePassword = false;
    m_users[index].updatedAt = timestampNow();
    if (!persistUsers(snapshot, snapshotCurrentUserId))
        return false;
    setLastError(QString());
    writeAudit(QStringLiteral("password.change"), QStringLiteral("allowed"),
               QStringLiteral("users.manage"), QString(), &m_users.at(index));
    emit usersChanged();
    emit passwordChangeRequiredChanged();
    touchSession();
    return true;
}

bool AuthManager::resetPassword(const QString &userId, const QString &newPassword)
{
    if (!checkPermission(QStringLiteral("users.manage"), QStringLiteral("重置用户密码")))
        return false;
    const int index = userIndexById(userId);
    if (index < 0) {
        setLastError(QStringLiteral("用户不存在"));
        return false;
    }
    if (m_users.at(index).roleId == QStringLiteral("admin")
            && !can(QStringLiteral("roles.manage"))) {
        setLastError(QStringLiteral("只有管理员可以重置管理员账号密码"));
        writeAudit(QStringLiteral("password.reset"), QStringLiteral("denied"),
                   QStringLiteral("users.manage"),
                   QStringLiteral("target=%1 admin account protection").arg(userId));
        return false;
    }
    if (!can(QStringLiteral("roles.manage"))) {
        const QString targetRoleId = m_users.at(index).roleId;
        if (!roleExists(targetRoleId)) {
            setLastError(QStringLiteral("目标账号角色未知或缺失，无法重置密码"));
            writeAudit(QStringLiteral("password.reset"), QStringLiteral("denied"),
                       QStringLiteral("users.manage"),
                       QStringLiteral("target=%1 unknown target role").arg(userId));
            return false;
        }
        if (!roleCapabilitiesContainedInCurrentUser(targetRoleId)) {
            setLastError(QStringLiteral("不能重置能力超出自身范围账号的密码"));
            writeAudit(QStringLiteral("password.reset"), QStringLiteral("denied"),
                       QStringLiteral("users.manage"),
                       QStringLiteral("target=%1 role=%2 capability boundary")
                           .arg(userId, targetRoleId));
            return false;
        }
    }
    if (!validatePassword(newPassword))
        return false;
    const QVector<UserRecord> snapshot = m_users;
    const QString snapshotCurrentUserId = m_currentUserId;
    if (!setPassword(m_users[index], newPassword))
        return false;
    m_users[index].mustChangePassword = true;
    m_users[index].updatedAt = timestampNow();
    if (!persistUsers(snapshot, snapshotCurrentUserId))
        return false;
    setLastError(QString());
    writeAudit(QStringLiteral("password.reset"), QStringLiteral("allowed"),
               QStringLiteral("users.manage"), QStringLiteral("target=%1").arg(userId));
    emit usersChanged();
    if (userId == m_currentUserId)
        emit passwordChangeRequiredChanged();
    return true;
}

bool AuthManager::createUser(const QString &username,
                             const QString &displayName,
                             int role,
                             const QString &password)
{
    if (!checkPermission(QStringLiteral("users.manage"), QStringLiteral("新增用户")))
        return false;
    const QString roleId = roleIdForLegacyValue(role);
    if (roleId.isEmpty()) {
        setLastError(QStringLiteral("请选择有效角色"));
        return false;
    }
    return createUserWithRole(username, displayName, roleId, password);
}

bool AuthManager::createUserWithRole(const QString &username,
                                     const QString &displayName,
                                     const QString &roleId,
                                     const QString &password)
{
    if (!checkPermission(QStringLiteral("users.manage"), QStringLiteral("新增用户")))
        return false;
    const QString normalized = normalizedUsername(username);
    if (normalized.isEmpty()) {
        setLastError(QStringLiteral("用户名不能为空"));
        return false;
    }
    if (userIndexByUsername(normalized) >= 0) {
        setLastError(QStringLiteral("用户名已存在"));
        return false;
    }
    const QString normalizedRoleId = roleId.trimmed().toLower();
    if (normalizedRoleId == QStringLiteral("guest")
            || !roleExists(normalizedRoleId)) {
        setLastError(QStringLiteral("请选择有效角色"));
        return false;
    }
    if (normalizedRoleId == QStringLiteral("admin")
            && !can(QStringLiteral("roles.manage"))) {
        setLastError(QStringLiteral("只有管理员可以分配管理员角色"));
        writeAudit(QStringLiteral("user.create"), QStringLiteral("denied"),
                   QStringLiteral("users.manage"),
                   QStringLiteral("admin role assignment rejected"));
        return false;
    }
    if (!can(QStringLiteral("roles.manage"))
            && !roleCapabilitiesContainedInCurrentUser(normalizedRoleId)) {
        setLastError(QStringLiteral("不能创建能力超出自身范围的角色账号"));
        writeAudit(QStringLiteral("user.create"), QStringLiteral("denied"),
                   QStringLiteral("users.manage"),
                   QStringLiteral("role=%1 capability boundary")
                       .arg(normalizedRoleId));
        return false;
    }
    if (!validatePassword(password))
        return false;

    UserRecord user;
    user.id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    user.username = normalized;
    user.displayName = displayName.trimmed().isEmpty() ? normalized : displayName.trimmed();
    user.roleId = normalizedRoleId;
    user.active = true;
    user.mustChangePassword = true;
    user.createdAt = timestampNow();
    user.updatedAt = user.createdAt;
    if (!setPassword(user, password))
        return false;

    const QVector<UserRecord> snapshot = m_users;
    const QString snapshotCurrentUserId = m_currentUserId;
    m_users.append(user);
    if (!persistUsers(snapshot, snapshotCurrentUserId))
        return false;
    setLastError(QString());
    writeAudit(QStringLiteral("user.create"), QStringLiteral("allowed"),
               QStringLiteral("users.manage"),
               QStringLiteral("target=%1 role=%2").arg(user.id, user.roleId));
    emit usersChanged();
    return true;
}

bool AuthManager::updateUser(const QString &userId,
                             const QString &displayName,
                             int role,
                             bool active)
{
    if (!checkPermission(QStringLiteral("users.manage"), QStringLiteral("修改用户")))
        return false;
    const QString roleId = roleIdForLegacyValue(role);
    if (roleId.isEmpty()) {
        setLastError(QStringLiteral("请选择有效角色"));
        return false;
    }
    return updateUserWithRole(userId, displayName, roleId, active);
}

bool AuthManager::updateUserWithRole(const QString &userId,
                                     const QString &displayName,
                                     const QString &roleId,
                                     bool active)
{
    if (!checkPermission(QStringLiteral("users.manage"), QStringLiteral("修改用户")))
        return false;
    const int index = userIndexById(userId);
    if (index < 0) {
        setLastError(QStringLiteral("用户不存在"));
        return false;
    }
    const QString normalizedRoleId = roleId.trimmed().toLower();
    if (normalizedRoleId == QStringLiteral("guest")
            || !roleExists(normalizedRoleId)) {
        setLastError(QStringLiteral("请选择有效角色"));
        return false;
    }

    // 先取快照再取可变引用：否则 COW 共享存储使后续修改同时改了“快照”，回滚失效
    const QVector<UserRecord> snapshot = m_users;
    const QString snapshotCurrentUserId = m_currentUserId;
    UserRecord &user = m_users[index];
    if ((user.roleId == QStringLiteral("admin")
         || normalizedRoleId == QStringLiteral("admin"))
            && !can(QStringLiteral("roles.manage"))) {
        setLastError(QStringLiteral("只有管理员可以管理管理员账号"));
        writeAudit(QStringLiteral("user.update"), QStringLiteral("denied"),
                   QStringLiteral("users.manage"),
                   QStringLiteral("admin account protection"));
        return false;
    }
    if (!can(QStringLiteral("roles.manage"))) {
        if (!roleExists(user.roleId)) {
            setLastError(QStringLiteral("目标账号当前角色未知或缺失，无法管理"));
            writeAudit(QStringLiteral("user.update"), QStringLiteral("denied"),
                       QStringLiteral("users.manage"),
                       QStringLiteral("target=%1 unknown current role").arg(userId));
            return false;
        }
        if (!roleCapabilitiesContainedInCurrentUser(user.roleId)) {
            setLastError(QStringLiteral("不能管理能力超出自身范围的账号"));
            writeAudit(QStringLiteral("user.update"), QStringLiteral("denied"),
                       QStringLiteral("users.manage"),
                       QStringLiteral("target=%1 currentRole=%2 capability boundary")
                           .arg(userId, user.roleId));
            return false;
        }
        if (!roleCapabilitiesContainedInCurrentUser(normalizedRoleId)) {
            setLastError(QStringLiteral("不能将账号分配到能力超出自身范围的角色"));
            writeAudit(QStringLiteral("user.update"), QStringLiteral("denied"),
                       QStringLiteral("users.manage"),
                       QStringLiteral("target=%1 requestedRole=%2 capability boundary")
                           .arg(userId, normalizedRoleId));
            return false;
        }
    }
    const bool self = user.id == m_currentUserId;
    const bool wasAdmin = user.roleId == QStringLiteral("admin");
    if (self && (!active || (wasAdmin && normalizedRoleId != QStringLiteral("admin")))) {
        setLastError(QStringLiteral("不能停用自己或降低自己的管理员角色"));
        writeAudit(QStringLiteral("user.update"), QStringLiteral("denied"),
                   QStringLiteral("users.manage"),
                   QStringLiteral("self role change rejected"));
        return false;
    }

    if (wasAdmin && (!active || normalizedRoleId != QStringLiteral("admin"))) {
        int activeAdmins = 0;
        for (const UserRecord &item : std::as_const(m_users)) {
            if (item.active && item.roleId == QStringLiteral("admin"))
                ++activeAdmins;
        }
        if (activeAdmins <= 1) {
            setLastError(QStringLiteral("系统必须保留至少一个启用的管理员"));
            writeAudit(QStringLiteral("user.update"), QStringLiteral("denied"),
                       QStringLiteral("users.manage"),
                       QStringLiteral("last active administrator protection"));
            return false;
        }
    }

    user.displayName = displayName.trimmed().isEmpty() ? user.username : displayName.trimmed();
    user.roleId = normalizedRoleId;
    user.active = active;
    user.updatedAt = timestampNow();
    if (!persistUsers(snapshot, snapshotCurrentUserId))
        return false;
    setLastError(QString());
    writeAudit(QStringLiteral("user.update"), QStringLiteral("allowed"),
               QStringLiteral("users.manage"),
               QStringLiteral("target=%1 role=%2 active=%3")
                   .arg(user.id, user.roleId)
                   .arg(active ? QStringLiteral("true") : QStringLiteral("false")));
    emit usersChanged();
    return true;
}

bool AuthManager::can(const QString &capability) const
{
    if (!m_authenticated || capability.trimmed().isEmpty())
        return false;
    return capabilitiesForRoleId(currentRoleId()).contains(capability.trimmed());
}

QStringList AuthManager::capabilities() const
{
    QStringList result = capabilitiesForRoleId(currentRoleId()).values();
    result.sort();
    return result;
}

QVariantList AuthManager::roles() const
{
    QVariantList result;
    const QVector<RoleDefinition> definitions = allRoleDefinitions();
    for (const RoleDefinition &role : definitions) {
        if (!role.retired)
            result.append(roleToMap(role));
    }
    return result;
}

QVariantList AuthManager::historicalRoles() const
{
    QVariantList result;
    const QVector<RoleDefinition> definitions = allRoleDefinitions();
    for (const RoleDefinition &role : definitions) {
        if (role.retired)
            result.append(roleToMap(role));
    }
    return result;
}

QVariantList AuthManager::capabilityCatalog() const
{
    return capabilityCatalogEntries();
}

QVariantMap AuthManager::roleById(const QString &roleId) const
{
    const RoleDefinition *role = findRoleDefinition(roleId.trimmed().toLower());
    if (!role)
        return {};
    return roleToMap(*role);
}

QString AuthManager::roleLabelForId(const QString &roleId) const
{
    const QString normalized = roleId.trimmed().toLower();
    if (normalized == QStringLiteral("guest"))
        return QStringLiteral("访客");
    if (const RoleDefinition *role = findRoleDefinition(normalized))
        return role->label;
    return QStringLiteral("未知角色");
}

bool AuthManager::roleExists(const QString &roleId) const
{
    const RoleDefinition *role = findRoleDefinition(roleId.trimmed().toLower());
    return role && !role->retired;
}

QVariantMap AuthManager::createRole(const QString &label,
                                    const QString &description,
                                    const QVariantList &capabilities)
{
    if (!checkPermission(QStringLiteral("roles.manage"), QStringLiteral("新建角色")))
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), m_lastError}};

    QStringList normalizedCapabilities;
    QString error;
    if (!validateRoleFields(label, description, capabilities, QString(),
                            &normalizedCapabilities, &error)) {
        setLastError(error);
        writeAudit(QStringLiteral("role.create"), QStringLiteral("denied"),
                   QStringLiteral("roles.manage"),
                   QStringLiteral("reason=%1").arg(error));
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), error}};
    }
    if (m_customRoles.size() >= kMaximumCustomRoles) {
        error = QStringLiteral("自定义角色数量已达上限（%1）")
                    .arg(kMaximumCustomRoles);
        setLastError(error);
        writeAudit(QStringLiteral("role.create"), QStringLiteral("denied"),
                   QStringLiteral("roles.manage"),
                   QStringLiteral("custom role limit reached"));
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), error}};
    }

    RoleDefinition role;
    role.id = generateRoleId();
    role.label = label.trimmed();
    role.description = description.trimmed();
    role.capabilities = normalizedCapabilities;
    role.builtIn = false;

    const QVector<RoleDefinition> snapshot = m_customRoles;
    const int snapshotRevision = m_rolesRevision;
    m_customRoles.append(role);
    if (!persistRoles(snapshot, snapshotRevision))
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), m_lastError}};

    m_rolesRevision += 1;
    publishRoleRegistry(m_customRoles);
    setLastError(QString());
    writeAudit(QStringLiteral("role.create"), QStringLiteral("allowed"),
               QStringLiteral("roles.manage"),
               QStringLiteral("roleId=%1 capabilities=%2")
                   .arg(role.id, role.capabilities.join(QLatin1Char(','))));
    emit rolesChanged();
    emit sessionChanged();
    return QVariantMap{{QStringLiteral("ok"), true},
                       {QStringLiteral("roleId"), role.id},
                       {QStringLiteral("role"), roleToMap(role)}};
}

QVariantMap AuthManager::updateRole(const QString &roleId,
                                    const QString &label,
                                    const QString &description,
                                    const QVariantList &capabilities)
{
    if (!checkPermission(QStringLiteral("roles.manage"), QStringLiteral("修改角色")))
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), m_lastError}};

    const QString normalizedRoleId = roleId.trimmed().toLower();
    if (isBuiltInRoleId(normalizedRoleId)) {
        const QString error = QStringLiteral("内置角色不可修改");
        setLastError(error);
        writeAudit(QStringLiteral("role.update"), QStringLiteral("denied"),
                   QStringLiteral("roles.manage"),
                   QStringLiteral("roleId=%1 reason=built-in role rejected")
                       .arg(normalizedRoleId));
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), error}};
    }
    int index = -1;
    for (qsizetype i = 0; i < m_customRoles.size(); ++i) {
        if (m_customRoles.at(i).id == normalizedRoleId) {
            index = static_cast<int>(i);
            break;
        }
    }
    if (index < 0) {
        const QString error = QStringLiteral("角色不存在");
        setLastError(error);
        writeAudit(QStringLiteral("role.update"), QStringLiteral("denied"),
                   QStringLiteral("roles.manage"),
                   QStringLiteral("roleId=%1 reason=unknown role")
                       .arg(normalizedRoleId));
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), error}};
    }
    if (m_customRoles.at(index).retired) {
        const QString error = QStringLiteral("已退役角色不可修改");
        setLastError(error);
        writeAudit(QStringLiteral("role.update"), QStringLiteral("denied"),
                   QStringLiteral("roles.manage"),
                   QStringLiteral("roleId=%1 reason=retired role rejected")
                       .arg(normalizedRoleId));
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), error}};
    }

    QStringList normalizedCapabilities;
    QString error;
    if (!validateRoleFields(label, description, capabilities, normalizedRoleId,
                            &normalizedCapabilities, &error)) {
        setLastError(error);
        writeAudit(QStringLiteral("role.update"), QStringLiteral("denied"),
                   QStringLiteral("roles.manage"),
                   QStringLiteral("roleId=%1 reason=%2").arg(normalizedRoleId, error));
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), error}};
    }

    const QVector<RoleDefinition> snapshot = m_customRoles;
    const int snapshotRevision = m_rolesRevision;
    RoleDefinition &role = m_customRoles[index];
    role.label = label.trimmed();
    role.description = description.trimmed();
    role.capabilities = normalizedCapabilities;
    if (!persistRoles(snapshot, snapshotRevision))
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), m_lastError}};

    m_rolesRevision += 1;
    publishRoleRegistry(m_customRoles);
    setLastError(QString());
    writeAudit(QStringLiteral("role.update"), QStringLiteral("allowed"),
               QStringLiteral("roles.manage"),
               QStringLiteral("roleId=%1 capabilities=%2")
                   .arg(role.id, role.capabilities.join(QLatin1Char(','))));
    emit rolesChanged();
    emit usersChanged();
    emit sessionChanged();
    return QVariantMap{{QStringLiteral("ok"), true},
                       {QStringLiteral("roleId"), role.id},
                       {QStringLiteral("role"), roleToMap(role)}};
}

QVariantMap AuthManager::removeRole(const QString &roleId)
{
    if (!checkPermission(QStringLiteral("roles.manage"), QStringLiteral("删除角色")))
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), m_lastError}};

    const QString normalizedRoleId = roleId.trimmed().toLower();
    if (isBuiltInRoleId(normalizedRoleId)) {
        const QString error = QStringLiteral("内置角色不可删除");
        setLastError(error);
        writeAudit(QStringLiteral("role.delete"), QStringLiteral("denied"),
                   QStringLiteral("roles.manage"),
                   QStringLiteral("roleId=%1 reason=built-in role rejected")
                       .arg(normalizedRoleId));
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), error}};
    }
    int index = -1;
    for (qsizetype i = 0; i < m_customRoles.size(); ++i) {
        if (m_customRoles.at(i).id == normalizedRoleId) {
            index = static_cast<int>(i);
            break;
        }
    }
    if (index < 0) {
        const QString error = QStringLiteral("角色不存在");
        setLastError(error);
        writeAudit(QStringLiteral("role.delete"), QStringLiteral("denied"),
                   QStringLiteral("roles.manage"),
                   QStringLiteral("roleId=%1 reason=unknown role")
                       .arg(normalizedRoleId));
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), error}};
    }
    if (m_customRoles.at(index).retired) {
        const QString error = QStringLiteral("角色已退役");
        setLastError(error);
        writeAudit(QStringLiteral("role.delete"), QStringLiteral("denied"),
                   QStringLiteral("roles.manage"),
                   QStringLiteral("roleId=%1 reason=already retired")
                       .arg(normalizedRoleId));
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), error}};
    }
    int usage = 0;
    for (const UserRecord &user : std::as_const(m_users)) {
        if (user.roleId == normalizedRoleId)
            ++usage;
    }
    if (usage > 0) {
        const QString error = QStringLiteral("角色仍被 %1 个账号使用，无法删除")
                                  .arg(usage);
        setLastError(error);
        writeAudit(QStringLiteral("role.delete"), QStringLiteral("denied"),
                   QStringLiteral("roles.manage"),
                   QStringLiteral("roleId=%1 in use=%2").arg(normalizedRoleId).arg(usage));
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), error}};
    }

    const QVector<RoleDefinition> snapshot = m_customRoles;
    const int snapshotRevision = m_rolesRevision;
    m_customRoles[index].retired = true;
    if (!persistRoles(snapshot, snapshotRevision))
        return QVariantMap{{QStringLiteral("ok"), false},
                           {QStringLiteral("error"), m_lastError}};

    m_rolesRevision += 1;
    publishRoleRegistry(m_customRoles);
    setLastError(QString());
    writeAudit(QStringLiteral("role.delete"), QStringLiteral("allowed"),
               QStringLiteral("roles.manage"),
               QStringLiteral("roleId=%1 retired=true").arg(normalizedRoleId));
    emit rolesChanged();
    emit sessionChanged();
    return QVariantMap{{QStringLiteral("ok"), true},
                       {QStringLiteral("roleId"), normalizedRoleId}};
}

QStringList AuthManager::supportedRoleNames()
{
    QReadLocker locker(&s_roleRegistryLock);
    return s_assignableRoleIds;
}

QStringList AuthManager::knownRolePolicyNames()
{
    QReadLocker locker(&s_roleRegistryLock);
    return s_knownRolePolicyIds;
}

QString AuthManager::roleName(int role) const
{
    return roleStorageName(static_cast<Role>(role));
}

QString AuthManager::roleLabel(int role) const
{
    switch (static_cast<Role>(role)) {
    case Admin:
        return QStringLiteral("管理员");
    case Engineer:
        return QStringLiteral("工程师");
    case Operator:
        return QStringLiteral("操作员");
    case Guest:
        break;
    }
    return QStringLiteral("访客");
}

QVariantList AuthManager::recentAudit(int limit) const
{
    if (!can(QStringLiteral("audit.read"))) {
        const_cast<AuthManager *>(this)->setLastError(
            QStringLiteral("当前用户无权查看安全审计"));
        return {};
    }
    limit = qBound(1, limit, 1000);
    QFile file(auditPathFor(m_storageDirectory));
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
        return {};

    QVector<QVariantMap> records;
    while (!file.atEnd()) {
        const QJsonDocument document = QJsonDocument::fromJson(file.readLine().trimmed());
        if (document.isObject())
            records.append(document.object().toVariantMap());
    }
    std::reverse(records.begin(), records.end());
    if (records.size() > limit)
        records.resize(limit);

    QVariantList result;
    result.reserve(records.size());
    for (const QVariantMap &record : std::as_const(records))
        result.append(record);
    return result;
}

void AuthManager::touchSession()
{
    if (!m_authenticated || m_sessionBusy || m_idleTimeoutMinutes <= 0) {
        m_idleTimer->stop();
        return;
    }
    m_idleTimer->start(m_idleTimeoutMinutes * 60 * 1000);
}

void AuthManager::setSessionBusy(bool busy)
{
    if (m_sessionBusy == busy)
        return;
    m_sessionBusy = busy;
    touchSession();
}

bool AuthManager::permit(const QString &capability, const QString &action)
{
    return s_instance && s_instance->checkPermission(capability, action);
}

void AuthManager::auditAccess(const QString &action, const QString &capability,
                              const QString &details)
{
    writeAudit(action, QStringLiteral("allowed"), capability, details);
}

void AuthManager::auditOutcome(const QString &action, const QString &result,
                               const QString &capability, const QString &details)
{
    if (s_instance)
        s_instance->writeAudit(action, result, capability, details);
}

bool AuthManager::checkPermission(const QString &capability, const QString &action)
{
    if (can(capability))
        return true;

    const QString description = action.trimmed().isEmpty()
        ? QStringLiteral("权限校验失败") : action.trimmed();
    setLastError(QStringLiteral("当前用户无权执行：%1").arg(description));
    writeAudit(QStringLiteral("permission.denied"), QStringLiteral("denied"), capability,
               description);
    emit permissionDenied(capability, description);
    return false;
}

AuthManager::UserRecord AuthManager::currentUser() const
{
    const int index = userIndexById(m_currentUserId);
    if (!m_authenticated || index < 0)
        return {};
    return m_users.at(index);
}

int AuthManager::userIndexById(const QString &id) const
{
    if (id.isEmpty())
        return -1;
    for (qsizetype i = 0; i < m_users.size(); ++i) {
        if (m_users.at(i).id == id)
            return static_cast<int>(i);
    }
    return -1;
}

int AuthManager::userIndexByUsername(const QString &username) const
{
    const QString normalized = normalizedUsername(username);
    for (qsizetype i = 0; i < m_users.size(); ++i) {
        if (m_users.at(i).username == normalized)
            return static_cast<int>(i);
    }
    return -1;
}

bool AuthManager::loadUsers()
{
    QFile file(usersPathFor(m_storageDirectory));
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        setLastError(QStringLiteral("无法读取账号文件：%1").arg(file.errorString()));
        return false;
    }

    const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
    if (!document.isObject()
            || document.object().value(QStringLiteral("schemaVersion")).toInt() != kSchemaVersion) {
        setLastError(QStringLiteral("账号文件格式无效或版本不受支持"));
        return false;
    }

    QVector<UserRecord> loaded;
    const QJsonArray users = document.object().value(QStringLiteral("users")).toArray();
    for (const QJsonValue &value : users) {
        const QJsonObject object = value.toObject();
        UserRecord user;
        user.id = object.value(QStringLiteral("id")).toString();
        user.username = normalizedUsername(object.value(QStringLiteral("username")).toString());
        user.displayName = object.value(QStringLiteral("displayName")).toString();
        user.roleId = object.value(QStringLiteral("role")).toString().trimmed().toLower();
        user.passwordHash = object.value(QStringLiteral("passwordHash")).toString();
        user.passwordSalt = object.value(QStringLiteral("passwordSalt")).toString();
        user.passwordIterations = object.value(QStringLiteral("passwordIterations")).toInt();
        user.active = object.value(QStringLiteral("active")).toBool(true);
        user.mustChangePassword = object.value(QStringLiteral("mustChangePassword")).toBool(false);
        user.createdAt = object.value(QStringLiteral("createdAt")).toString();
        user.updatedAt = object.value(QStringLiteral("updatedAt")).toString();
        user.lastLoginAt = object.value(QStringLiteral("lastLoginAt")).toString();
        const bool validRoleId = isBuiltInRoleId(user.roleId)
                || isValidCustomRoleId(user.roleId);
        if (user.id.isEmpty() || user.username.isEmpty() || !validRoleId
                || user.passwordHash.isEmpty() || user.passwordSalt.isEmpty()
                || user.passwordIterations <= 0) {
            setLastError(QStringLiteral("账号文件包含无效用户记录"));
            return false;
        }
        loaded.append(user);
    }
    if (loaded.isEmpty()) {
        setLastError(QStringLiteral("账号文件不包含任何用户"));
        return false;
    }
    m_users = loaded;
    setLastError(QString());
    return true;
}

bool AuthManager::persistUsers(const QVector<UserRecord> &snapshot,
                               const QString &snapshotCurrentUserId)
{
    if (saveUsers())
        return true;
    m_users = snapshot;
    m_currentUserId = snapshotCurrentUserId;
    if (m_lastError.isEmpty())
        setLastError(QStringLiteral("保存账号数据失败"));
    emit usersChanged();
    return false;
}

bool AuthManager::saveUsers() const
{
    QJsonArray users;
    for (const UserRecord &user : m_users) {
        users.append(QJsonObject{
            {QStringLiteral("id"), user.id},
            {QStringLiteral("username"), user.username},
            {QStringLiteral("displayName"), user.displayName},
            {QStringLiteral("role"), user.roleId},
            {QStringLiteral("passwordHash"), user.passwordHash},
            {QStringLiteral("passwordSalt"), user.passwordSalt},
            {QStringLiteral("passwordIterations"), user.passwordIterations},
            {QStringLiteral("active"), user.active},
            {QStringLiteral("mustChangePassword"), user.mustChangePassword},
            {QStringLiteral("createdAt"), user.createdAt},
            {QStringLiteral("updatedAt"), user.updatedAt},
            {QStringLiteral("lastLoginAt"), user.lastLoginAt}
        });
    }

    QSaveFile file(usersPathFor(m_storageDirectory));
    if (!file.open(QIODevice::WriteOnly | QIODevice::Text)) {
        const_cast<AuthManager *>(this)->setLastError(
            QStringLiteral("无法保存账号文件：%1").arg(file.errorString()));
        return false;
    }
    const QJsonObject root{
        {QStringLiteral("schemaVersion"), kSchemaVersion},
        {QStringLiteral("users"), users}
    };
    file.write(QJsonDocument(root).toJson(QJsonDocument::Indented));
    if (!file.commit()) {
        const_cast<AuthManager *>(this)->setLastError(
            QStringLiteral("保存账号文件失败：%1").arg(file.errorString()));
        return false;
    }
    QFile::setPermissions(usersPathFor(m_storageDirectory),
                          QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    return true;
}

void AuthManager::seedBootstrapAdmin()
{
    UserRecord admin;
    admin.id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    admin.username = QStringLiteral("admin");
    admin.displayName = QStringLiteral("系统管理员");
    admin.roleId = QStringLiteral("admin");
    admin.active = true;
    admin.mustChangePassword = true;
    admin.createdAt = timestampNow();
    admin.updatedAt = admin.createdAt;

    // 允许部署时通过环境变量覆盖引导密码；默认密码仅用于首次登录，且强制修改
    QString bootstrapPassword = qEnvironmentVariable("MACHINEVISION_BOOTSTRAP_PASSWORD");
    const bool usingDefaultPassword = bootstrapPassword.trimmed().isEmpty();
    if (usingDefaultPassword)
        bootstrapPassword = QStringLiteral("admin");
    if (!setPassword(admin, bootstrapPassword)) {
        setLastError(QStringLiteral("创建引导管理员失败：无法生成密码哈希"));
        return;
    }
    if (usingDefaultPassword)
        qWarning() << "AuthManager: 已创建默认引导账号 admin/admin，"
                      "首次登录会强制修改密码；生产环境请设置 "
                      "MACHINEVISION_BOOTSTRAP_PASSWORD";
    m_users.append(admin);
}

bool AuthManager::validatePassword(const QString &password, QString *error) const
{
    if (password.size() < kMinimumPasswordLength) {
        const QString message = QStringLiteral("密码至少需要 %1 个字符")
                                    .arg(kMinimumPasswordLength);
        if (error)
            *error = message;
        const_cast<AuthManager *>(this)->setLastError(message);
        return false;
    }
    return true;
}

bool AuthManager::setPassword(UserRecord &user, const QString &password)
{
    QByteArray salt(16, Qt::Uninitialized);
    for (qsizetype i = 0; i < salt.size(); ++i)
        salt[i] = static_cast<char>(QRandomGenerator::system()->bounded(256));
    user.passwordSalt = QString::fromLatin1(salt.toBase64());
    user.passwordIterations = kPasswordIterations;
    const QByteArray hash = QPasswordDigestor::deriveKeyPbkdf2(
        QCryptographicHash::Sha256, password.toUtf8(), salt, user.passwordIterations, 32);
    if (hash.isEmpty()) {
        setLastError(QStringLiteral("密码哈希计算失败"));
        return false;
    }
    user.passwordHash = QString::fromLatin1(hash.toBase64());
    return true;
}

bool AuthManager::verifyPassword(const UserRecord &user, const QString &password) const
{
    const QByteArray salt = QByteArray::fromBase64(user.passwordSalt.toLatin1());
    const QByteArray expected = QByteArray::fromBase64(user.passwordHash.toLatin1());
    const QByteArray actual = QPasswordDigestor::deriveKeyPbkdf2(
        QCryptographicHash::Sha256, password.toUtf8(), salt, user.passwordIterations, 32);
    return constantTimeEquals(expected, actual);
}

void AuthManager::expireSession()
{
    if (!m_authenticated)
        return;
    writeAudit(QStringLiteral("session.timeout"), QStringLiteral("allowed"), QString(),
               QStringLiteral("idleMinutes=%1").arg(m_idleTimeoutMinutes));
    m_authenticated = false;
    m_sessionBusy = false;
    m_currentUserId.clear();
    emit sessionChanged();
    emit passwordChangeRequiredChanged();
    emit sessionExpired();
}

void AuthManager::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}

void AuthManager::setRoleCatalogWarning(const QString &warning)
{
    if (m_roleCatalogWarning == warning)
        return;
    m_roleCatalogWarning = warning;
    emit rolesChanged();
}

void AuthManager::writeAudit(const QString &action,
                             const QString &result,
                             const QString &capability,
                             const QString &details,
                             const UserRecord *actor)
{
    const UserRecord effectiveActor = actor ? *actor : currentUser();
    QJsonObject record{
        {QStringLiteral("timestamp"), timestampNow()},
        {QStringLiteral("userId"), effectiveActor.id},
        {QStringLiteral("username"), effectiveActor.username},
        {QStringLiteral("displayName"), effectiveActor.displayName},
        {QStringLiteral("role"), effectiveActor.roleId.isEmpty()
                                     ? QStringLiteral("guest")
                                     : effectiveActor.roleId},
        {QStringLiteral("action"), action},
        {QStringLiteral("result"), result},
        {QStringLiteral("capability"), capability},
        {QStringLiteral("details"), details},
        {QStringLiteral("machine"), QDir::cleanPath(QCoreApplication::applicationFilePath())}
    };

    const QString path = auditPathFor(m_storageDirectory);
    const QFileInfo info(path);
    if (info.exists() && info.size() > kMaximumAuditBytes) {
        const QString rotated = path + QStringLiteral(".1");
        QFile::remove(rotated);
        QFile::rename(path, rotated);
    }
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text))
        return;
    file.write(QJsonDocument(record).toJson(QJsonDocument::Compact));
    file.write("\n");
    QFile::setPermissions(path, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
}

QVector<AuthManager::RoleDefinition> AuthManager::builtInRoleDefinitions()
{
    RoleDefinition operatorRole;
    operatorRole.id = QStringLiteral("operator");
    operatorRole.label = QStringLiteral("操作员");
    operatorRole.description =
            QStringLiteral("执行生产、暂停与停止流程，选择已发布配方");
    operatorRole.capabilities = {
        QStringLiteral("run.execute"),
        QStringLiteral("run.pause"),
        QStringLiteral("run.stop"),
        QStringLiteral("production.read"),
        QStringLiteral("recipe.select")
    };
    operatorRole.capabilities.sort();
    operatorRole.builtIn = true;

    RoleDefinition engineerRole;
    engineerRole.id = QStringLiteral("engineer");
    engineerRole.label = QStringLiteral("工程师");
    engineerRole.description =
            QStringLiteral("在操作员能力上增加设备、算法、脚本与状态机配置");
    engineerRole.capabilities = operatorRole.capabilities;
    engineerRole.capabilities.append({
        QStringLiteral("recipe.edit"),
        QStringLiteral("recipe.publish"),
        QStringLiteral("camera.configure"),
        QStringLiteral("calibration.configure"),
        QStringLiteral("motion.configure"),
        QStringLiteral("connection.configure"),
        QStringLiteral("io.configure"),
        QStringLiteral("algorithm.configure"),
        QStringLiteral("layout.configure"),
        QStringLiteral("script.edit"),
        QStringLiteral("stateMachine.edit"),
        QStringLiteral("stateMachine.publish"),
        QStringLiteral("variables.edit"),
        QStringLiteral("system.diagnose"),
        QStringLiteral("production.sensitive.read")
    });
    engineerRole.capabilities.sort();
    engineerRole.builtIn = true;

    RoleDefinition adminRole;
    adminRole.id = QStringLiteral("admin");
    adminRole.label = QStringLiteral("管理员");
    adminRole.description =
            QStringLiteral("拥有全部能力，包括账号、角色与生产数据库管理");
    adminRole.capabilities = validCapabilityIds().values();
    adminRole.capabilities.sort();
    adminRole.builtIn = true;

    return {operatorRole, engineerRole, adminRole};
}

QVariantList AuthManager::capabilityCatalogEntries()
{
    static const QVariantList catalog{
        QVariantMap{{QStringLiteral("id"), QStringLiteral("run.execute")},
                    {QStringLiteral("group"), QStringLiteral("运行控制")},
                    {QStringLiteral("label"), QStringLiteral("启动/继续执行")},
                    {QStringLiteral("description"), QStringLiteral("启动设备并执行当前流程")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("run.pause")},
                    {QStringLiteral("group"), QStringLiteral("运行控制")},
                    {QStringLiteral("label"), QStringLiteral("暂停执行")},
                    {QStringLiteral("description"), QStringLiteral("暂停正在执行的流程")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("run.stop")},
                    {QStringLiteral("group"), QStringLiteral("运行控制")},
                    {QStringLiteral("label"), QStringLiteral("停止执行")},
                    {QStringLiteral("description"), QStringLiteral("停止当前运行并复位流程状态")}},

        QVariantMap{{QStringLiteral("id"), QStringLiteral("production.read")},
                    {QStringLiteral("group"), QStringLiteral("配方与生产")},
                    {QStringLiteral("label"), QStringLiteral("查看生产记录")},
                    {QStringLiteral("description"), QStringLiteral("查看工件、追溯与生产统计数据")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("production.sensitive.read")},
                    {QStringLiteral("group"), QStringLiteral("配方与生产")},
                    {QStringLiteral("label"), QStringLiteral("读取敏感字段")},
                    {QStringLiteral("description"), QStringLiteral("查看模板中被标记为敏感的生产字段原值")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("recipe.select")},
                    {QStringLiteral("group"), QStringLiteral("配方与生产")},
                    {QStringLiteral("label"), QStringLiteral("选择配方")},
                    {QStringLiteral("description"), QStringLiteral("切换当前使用的已发布配方")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("recipe.edit")},
                    {QStringLiteral("group"), QStringLiteral("配方与生产")},
                    {QStringLiteral("label"), QStringLiteral("编辑配方")},
                    {QStringLiteral("description"), QStringLiteral("创建和修改配方草稿与参数")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("recipe.publish")},
                    {QStringLiteral("group"), QStringLiteral("配方与生产")},
                    {QStringLiteral("label"), QStringLiteral("发布配方")},
                    {QStringLiteral("description"), QStringLiteral("发布或回滚不可变的配方版本")}},

        QVariantMap{{QStringLiteral("id"), QStringLiteral("camera.configure")},
                    {QStringLiteral("group"), QStringLiteral("设备与视觉配置")},
                    {QStringLiteral("label"), QStringLiteral("配置相机")},
                    {QStringLiteral("description"), QStringLiteral("管理相机连接、参数与插件")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("calibration.configure")},
                    {QStringLiteral("group"), QStringLiteral("设备与视觉配置")},
                    {QStringLiteral("label"), QStringLiteral("配置标定")},
                    {QStringLiteral("description"), QStringLiteral("编辑标定方案并执行标定核验")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("motion.configure")},
                    {QStringLiteral("group"), QStringLiteral("设备与视觉配置")},
                    {QStringLiteral("label"), QStringLiteral("配置运动")},
                    {QStringLiteral("description"), QStringLiteral("编辑运动轴、点位与回零参数")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("connection.configure")},
                    {QStringLiteral("group"), QStringLiteral("设备与视觉配置")},
                    {QStringLiteral("label"), QStringLiteral("配置连接")},
                    {QStringLiteral("description"), QStringLiteral("编辑串口、Modbus 与其他工业连接")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("io.configure")},
                    {QStringLiteral("group"), QStringLiteral("设备与视觉配置")},
                    {QStringLiteral("label"), QStringLiteral("配置 IO")},
                    {QStringLiteral("description"), QStringLiteral("映射输入输出信号与调试 IO")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("algorithm.configure")},
                    {QStringLiteral("group"), QStringLiteral("设备与视觉配置")},
                    {QStringLiteral("label"), QStringLiteral("配置算法")},
                    {QStringLiteral("description"), QStringLiteral("管理算法参数与算法插件")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("layout.configure")},
                    {QStringLiteral("group"), QStringLiteral("设备与视觉配置")},
                    {QStringLiteral("label"), QStringLiteral("调整运行界面")},
                    {QStringLiteral("description"), QStringLiteral("调整运行页的显示布局与面板")}},

        QVariantMap{{QStringLiteral("id"), QStringLiteral("script.edit")},
                    {QStringLiteral("group"), QStringLiteral("脚本与状态机")},
                    {QStringLiteral("label"), QStringLiteral("编辑脚本")},
                    {QStringLiteral("description"), QStringLiteral("创建、调试与保存算法或窗口脚本")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("stateMachine.edit")},
                    {QStringLiteral("group"), QStringLiteral("脚本与状态机")},
                    {QStringLiteral("label"), QStringLiteral("编辑状态机")},
                    {QStringLiteral("description"), QStringLiteral("编辑状态、迁移与动作")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("stateMachine.publish")},
                    {QStringLiteral("group"), QStringLiteral("脚本与状态机")},
                    {QStringLiteral("label"), QStringLiteral("发布状态机")},
                    {QStringLiteral("description"), QStringLiteral("发布或回滚状态机版本")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("variables.edit")},
                    {QStringLiteral("group"), QStringLiteral("脚本与状态机")},
                    {QStringLiteral("label"), QStringLiteral("编辑全局变量")},
                    {QStringLiteral("description"), QStringLiteral("维护全局变量及其结构化值")}},

        QVariantMap{{QStringLiteral("id"), QStringLiteral("system.diagnose")},
                    {QStringLiteral("group"), QStringLiteral("系统与安全")},
                    {QStringLiteral("label"), QStringLiteral("查看诊断")},
                    {QStringLiteral("description"), QStringLiteral("查看系统诊断、导出故障包与验收报告")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("database.configure")},
                    {QStringLiteral("group"), QStringLiteral("系统与安全")},
                    {QStringLiteral("label"), QStringLiteral("配置生产数据库")},
                    {QStringLiteral("description"), QStringLiteral("修改生产数据存储与数据库连接设置")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("users.manage")},
                    {QStringLiteral("group"), QStringLiteral("系统与安全")},
                    {QStringLiteral("label"), QStringLiteral("管理用户")},
                    {QStringLiteral("description"), QStringLiteral("创建、修改和停用用户账号")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("roles.manage")},
                    {QStringLiteral("group"), QStringLiteral("系统与安全")},
                    {QStringLiteral("label"), QStringLiteral("管理角色")},
                    {QStringLiteral("description"), QStringLiteral("创建、修改和删除自定义角色及能力组合")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("audit.read")},
                    {QStringLiteral("group"), QStringLiteral("系统与安全")},
                    {QStringLiteral("label"), QStringLiteral("查看安全审计")},
                    {QStringLiteral("description"), QStringLiteral("查看并导出安全操作审计记录")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("ocr.pack.install")},
                    {QStringLiteral("group"), QStringLiteral("系统与安全")},
                    {QStringLiteral("label"), QStringLiteral("安装签名语言包")},
                    {QStringLiteral("description"), QStringLiteral("安装并核验已签名的 OCR 语言包")}},
        QVariantMap{{QStringLiteral("id"), QStringLiteral("ocr.pack.configure")},
                    {QStringLiteral("group"), QStringLiteral("系统与安全")},
                    {QStringLiteral("label"), QStringLiteral("配置语言包来源与信任")},
                    {QStringLiteral("description"), QStringLiteral("配置 OCR 语言包来源与信任策略")}}
    };
    return catalog;
}

QSet<QString> AuthManager::validCapabilityIds()
{
    QSet<QString> result;
    const QVariantList catalog = capabilityCatalogEntries();
    for (const QVariant &entry : catalog)
        result.insert(entry.toMap().value(QStringLiteral("id")).toString());
    return result;
}

bool AuthManager::isBuiltInRoleId(const QString &roleId)
{
    return roleId == QStringLiteral("operator")
            || roleId == QStringLiteral("engineer")
            || roleId == QStringLiteral("admin");
}

bool AuthManager::isValidCustomRoleId(const QString &roleId)
{
    static const QRegularExpression pattern(
        QStringLiteral("^custom\\.[a-z0-9][a-z0-9._-]{1,55}$"));
    return pattern.match(roleId).hasMatch();
}

AuthManager::Role AuthManager::legacyRoleForId(const QString &roleId)
{
    if (roleId == QStringLiteral("admin"))
        return Admin;
    if (roleId == QStringLiteral("engineer"))
        return Engineer;
    if (roleId == QStringLiteral("operator"))
        return Operator;
    return Guest;
}

void AuthManager::publishRoleRegistry(const QVector<RoleDefinition> &customRoles)
{
    QStringList assignableIds{
        QStringLiteral("operator"),
        QStringLiteral("engineer"),
        QStringLiteral("admin")
    };
    QStringList knownIds = assignableIds;
    for (const RoleDefinition &role : customRoles) {
        if (!isValidCustomRoleId(role.id))
            continue;
        if (!knownIds.contains(role.id))
            knownIds.append(role.id);
        if (!role.retired && !assignableIds.contains(role.id))
            assignableIds.append(role.id);
    }
    QWriteLocker locker(&s_roleRegistryLock);
    s_assignableRoleIds = assignableIds;
    s_knownRolePolicyIds = knownIds;
}

QVector<AuthManager::RoleDefinition> AuthManager::allRoleDefinitions() const
{
    QVector<RoleDefinition> result = builtInRoleDefinitions();
    result += m_customRoles;
    return result;
}

const AuthManager::RoleDefinition *AuthManager::findRoleDefinition(
        const QString &roleId) const
{
    static const QVector<RoleDefinition> builtIns = builtInRoleDefinitions();
    for (const RoleDefinition &role : builtIns) {
        if (role.id == roleId)
            return &role;
    }
    for (const RoleDefinition &role : std::as_const(m_customRoles)) {
        if (role.id == roleId)
            return &role;
    }
    return nullptr;
}

QSet<QString> AuthManager::capabilitiesForRoleId(const QString &roleId) const
{
    if (roleId.isEmpty() || roleId == QStringLiteral("guest"))
        return {};
    const RoleDefinition *role = findRoleDefinition(roleId);
    if (!role)
        return {};
    // 内置管理员始终拥有完整能力目录（包含未来新增能力）。
    if (role->id == QStringLiteral("admin"))
        return validCapabilityIds();
    if (role->retired)
        return {};
    QSet<QString> result;
    for (const QString &capability : role->capabilities) {
        if (capability == QStringLiteral("roles.manage"))
            continue;
        result.insert(capability);
    }
    return result;
}

bool AuthManager::roleCapabilitiesContainedInCurrentUser(const QString &roleId) const
{
    const QString normalized = roleId.trimmed().toLower();
    if (normalized.isEmpty() || normalized == QStringLiteral("guest")
            || !roleExists(normalized)) {
        return false;
    }
    const QSet<QString> actorCapabilities =
            capabilitiesForRoleId(currentRoleId());
    const QSet<QString> targetCapabilities =
            capabilitiesForRoleId(normalized);
    for (const QString &capability : targetCapabilities) {
        if (!actorCapabilities.contains(capability))
            return false;
    }
    return true;
}

bool AuthManager::roleLabelInUse(const QString &label,
                                 const QString &excludeRoleId) const
{
    const QString key = normalizedRoleLabel(label);
    const QString excluded = excludeRoleId.trimmed().toLower();
    const QVector<RoleDefinition> definitions = allRoleDefinitions();
    for (const RoleDefinition &role : definitions) {
        if (!excluded.isEmpty() && role.id == excluded)
            continue;
        if (normalizedRoleLabel(role.label) == key)
            return true;
    }
    return false;
}

QVariantMap AuthManager::roleToMap(const RoleDefinition &role) const
{
    int userCount = 0;
    for (const UserRecord &user : std::as_const(m_users)) {
        if (user.roleId == role.id)
            ++userCount;
    }
    QVariantList capabilities;
    for (const QString &capability : role.capabilities)
        capabilities.append(capability);
    QVariantList opaqueCapabilities;
    for (const QString &capability : role.opaqueCapabilities)
        opaqueCapabilities.append(capability);
    const Role legacy = legacyRoleForId(role.id);
    return QVariantMap{
        {QStringLiteral("id"), role.id},
        {QStringLiteral("roleId"), role.id},
        {QStringLiteral("name"), role.id},
        {QStringLiteral("value"), legacy == Guest ? -1 : static_cast<int>(legacy)},
        {QStringLiteral("label"), role.label},
        {QStringLiteral("description"), role.description},
        {QStringLiteral("capabilities"), capabilities},
        {QStringLiteral("opaqueCapabilities"), opaqueCapabilities},
        {QStringLiteral("builtIn"), role.builtIn},
        {QStringLiteral("retired"), role.retired},
        {QStringLiteral("userCount"), userCount}
    };
}

bool AuthManager::validateRoleFields(const QString &label,
                                     const QString &description,
                                     const QVariantList &capabilities,
                                     const QString &excludeRoleId,
                                     QStringList *normalizedCapabilities,
                                     QString *error) const
{
    const QString trimmedLabel = label.trimmed();
    if (trimmedLabel.isEmpty()) {
        if (error)
            *error = QStringLiteral("角色名称不能为空");
        return false;
    }
    if (trimmedLabel.size() > kMaximumRoleLabelLength) {
        if (error) {
            *error = QStringLiteral("角色名称不能超过 %1 个字符")
                         .arg(kMaximumRoleLabelLength);
        }
        return false;
    }
    if (roleLabelInUse(trimmedLabel, excludeRoleId)) {
        if (error)
            *error = QStringLiteral("角色名称已存在（不区分大小写）");
        return false;
    }
    if (description.trimmed().size() > kMaximumRoleDescriptionLength) {
        if (error) {
            *error = QStringLiteral("角色说明不能超过 %1 个字符")
                         .arg(kMaximumRoleDescriptionLength);
        }
        return false;
    }
    const QSet<QString> valid = validCapabilityIds();
    QStringList normalized;
    for (const QVariant &raw : capabilities) {
        if (raw.metaType().id() != QMetaType::QString) {
            if (error)
                *error = QStringLiteral("能力列表格式无效");
            return false;
        }
        const QString capability = raw.toString().trimmed();
        if (capability.isEmpty())
            continue;
        if (capability == QStringLiteral("roles.manage")) {
            if (error)
                *error = QStringLiteral("角色管理权限只能由内置管理员持有");
            return false;
        }
        if (!valid.contains(capability)) {
            if (error)
                *error = QStringLiteral("未知能力：%1").arg(capability);
            return false;
        }
        if (!normalized.contains(capability))
            normalized.append(capability);
    }
    normalized.sort();
    if (normalizedCapabilities)
        *normalizedCapabilities = normalized;
    return true;
}

QString AuthManager::generateRoleId() const
{
    for (int attempt = 0; attempt < 32; ++attempt) {
        QString suffix = QUuid::createUuid().toString(QUuid::WithoutBraces)
                             .remove(QLatin1Char('-')).toLower();
        const QString candidate = QStringLiteral("custom.") + suffix.left(16);
        if (!findRoleDefinition(candidate))
            return candidate;
    }
    return QStringLiteral("custom.")
            + QString::number(QDateTime::currentMSecsSinceEpoch(), 36);
}

bool AuthManager::loadRoles()
{
    m_customRoles.clear();
    m_roleStorageLocked = false;
    if (!m_roleCatalogWarning.isEmpty())
        setRoleCatalogWarning(QString());

    const QString path = rolesPathFor(m_storageDirectory);
    if (!QFileInfo::exists(path)) {
        publishRoleRegistry(m_customRoles);
        return true;
    }

    QFile file(path);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        m_roleStorageLocked = true;
        setRoleCatalogWarning(
            QStringLiteral("无法读取角色文件，已使用内置角色并禁止覆盖：%1")
                .arg(file.errorString()));
        publishRoleRegistry(m_customRoles);
        return false;
    }
    const QByteArray raw = file.readAll();
    file.close();

    const auto fallbackCorrupt = [this, &path]() {
        m_customRoles.clear();
        const QString backupPath = path + QStringLiteral(".corrupt-")
                + corruptBackupSuffix();
        if (QFile::rename(path, backupPath)) {
            setRoleCatalogWarning(
                QStringLiteral("角色文件损坏，已备份为 %1 并回退内置角色")
                    .arg(backupPath));
        } else {
            m_roleStorageLocked = true;
            setRoleCatalogWarning(
                QStringLiteral("角色文件损坏且无法备份，已使用内置角色并禁止覆盖"));
        }
        publishRoleRegistry(m_customRoles);
        return false;
    };

    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(raw, &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject())
        return fallbackCorrupt();
    const QJsonObject root = document.object();
    const int schemaVersion = root.value(QStringLiteral("schemaVersion")).toInt(-1);
    if (schemaVersion > kRolesSchemaVersion) {
        m_roleStorageLocked = true;
        setRoleCatalogWarning(
            QStringLiteral("角色文件版本（%1）高于当前程序支持，已使用内置角色并禁止覆盖")
                .arg(schemaVersion));
        publishRoleRegistry(m_customRoles);
        return false;
    }
    if (root.value(QStringLiteral("format")).toString()
            != QLatin1String("MachineVisionRoles")
            || (schemaVersion != 1 && schemaVersion != kRolesSchemaVersion)
            || !root.value(QStringLiteral("roles")).isArray()) {
        return fallbackCorrupt();
    }

    QVector<RoleDefinition> loaded;
    QSet<QString> seen;
    QSet<QString> seenLabels;
    const QVector<RoleDefinition> builtIns = builtInRoleDefinitions();
    for (const RoleDefinition &role : builtIns)
        seenLabels.insert(normalizedRoleLabel(role.label));
    QStringList preservedCapabilities;
    const QSet<QString> validCapabilities = validCapabilityIds();
    const QJsonArray roles = root.value(QStringLiteral("roles")).toArray();
    if (roles.size() > kMaximumCustomRoles)
        return fallbackCorrupt();
    for (const QJsonValue &value : roles) {
        if (!value.isObject())
            return fallbackCorrupt();
        const QJsonObject object = value.toObject();
        RoleDefinition role;
        role.id = object.value(QStringLiteral("roleId")).toString().trimmed().toLower();
        role.label = object.value(QStringLiteral("label")).toString().trimmed();
        role.description =
                object.value(QStringLiteral("description")).toString().trimmed();
        role.builtIn = false;
        if (object.contains(QStringLiteral("retired"))) {
            if (!object.value(QStringLiteral("retired")).isBool())
                return fallbackCorrupt();
            role.retired = object.value(QStringLiteral("retired")).toBool();
        }
        const QString labelKey = normalizedRoleLabel(role.label);
        if (!isValidCustomRoleId(role.id) || seen.contains(role.id)
                || role.label.isEmpty()
                || role.label.size() > kMaximumRoleLabelLength
                || seenLabels.contains(labelKey)
                || role.description.size() > kMaximumRoleDescriptionLength
                || !object.value(QStringLiteral("capabilities")).isArray()) {
            return fallbackCorrupt();
        }
        const QJsonArray capabilityValues =
                object.value(QStringLiteral("capabilities")).toArray();
        for (const QJsonValue &capabilityValue : capabilityValues) {
            if (!capabilityValue.isString())
                return fallbackCorrupt();
            const QString rawCapability = capabilityValue.toString();
            const QString capability = rawCapability.trimmed();
            if (capability.isEmpty())
                continue;
            if (capability == QStringLiteral("roles.manage")
                    || !validCapabilities.contains(capability)) {
                role.opaqueCapabilities.append(rawCapability);
                if (!preservedCapabilities.contains(capability))
                    preservedCapabilities.append(capability);
                continue;
            }
            if (!role.capabilities.contains(capability))
                role.capabilities.append(capability);
        }
        role.capabilities.sort();
        seen.insert(role.id);
        seenLabels.insert(labelKey);
        loaded.append(role);
    }

    m_customRoles = loaded;
    if (!preservedCapabilities.isEmpty()) {
        preservedCapabilities.sort();
        setRoleCatalogWarning(
            QStringLiteral("角色文件中的未知或未授权能力已保留但不生效：%1")
                .arg(preservedCapabilities.join(QStringLiteral("、"))));
    }
    publishRoleRegistry(m_customRoles);
    return true;
}

bool AuthManager::saveRoles() const
{
    if (m_roleStorageLocked) {
        const_cast<AuthManager *>(this)->setLastError(
            QStringLiteral("角色文件处于只读保护状态，禁止覆盖"));
        return false;
    }
    const QSet<QString> validCapabilities = validCapabilityIds();
    QJsonArray roles;
    for (const RoleDefinition &role : m_customRoles) {
        QJsonArray capabilities;
        for (const QString &capability : role.capabilities) {
            if (capability == QStringLiteral("roles.manage")
                    || !validCapabilities.contains(capability)) {
                continue;
            }
            capabilities.append(capability);
        }
        for (const QString &capability : role.opaqueCapabilities)
            capabilities.append(capability);
        roles.append(QJsonObject{
            {QStringLiteral("roleId"), role.id},
            {QStringLiteral("label"), role.label},
            {QStringLiteral("description"), role.description},
            {QStringLiteral("retired"), role.retired},
            {QStringLiteral("capabilities"), capabilities}
        });
    }

    const QString path = rolesPathFor(m_storageDirectory);
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Text)) {
        const_cast<AuthManager *>(this)->setLastError(
            QStringLiteral("无法保存角色文件：%1").arg(file.errorString()));
        return false;
    }
    const QJsonObject root{
        {QStringLiteral("format"), QStringLiteral("MachineVisionRoles")},
        {QStringLiteral("schemaVersion"), kRolesSchemaVersion},
        {QStringLiteral("roles"), roles}
    };
    file.write(QJsonDocument(root).toJson(QJsonDocument::Indented));
    if (!file.commit()) {
        const_cast<AuthManager *>(this)->setLastError(
            QStringLiteral("保存角色文件失败：%1").arg(file.errorString()));
        return false;
    }
    QFile::setPermissions(path, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    return true;
}

bool AuthManager::persistRoles(const QVector<RoleDefinition> &snapshot,
                               int snapshotRevision)
{
    if (saveRoles()) {
        if (!m_roleCatalogWarning.isEmpty())
            setRoleCatalogWarning(QString());
        return true;
    }
    m_customRoles = snapshot;
    m_rolesRevision = snapshotRevision;
    publishRoleRegistry(m_customRoles);
    if (m_lastError.isEmpty())
        setLastError(QStringLiteral("保存角色数据失败"));
    emit rolesChanged();
    return false;
}

QString AuthManager::normalizedUsername(const QString &username)
{
    return username.trimmed().toLower();
}
