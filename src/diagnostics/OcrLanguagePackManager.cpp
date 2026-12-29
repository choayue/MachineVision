#include "OcrLanguagePackManager.h"
#include "TessdataResolver.h"

#include "auth/AuthManager.h"

#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QPointer>
#include <QTimer>
#include <QUuid>
#include <QVariantList>
#include <QtConcurrent/QtConcurrentRun>

#ifdef MACHINEVISION_WITH_TESSERACT
#include <tesseract/baseapi.h>
#endif

#include <algorithm>
#include <utility>

namespace {

constexpr int kPreviewExpiryMinutes = 10;
constexpr int kRetiredTokenLifetimeSeconds = 3600;
constexpr qint64 kMaxTesseractFileBytes = 512 * 1024 * 1024;

struct PreviewTaskResult
{
    bool ok{false};
    QString code;
    QString error;
    OcrLanguagePackStore::PolicyLoad policy;
    OcrLanguagePackStore::ActiveLoad active;
    OcrLanguagePackStore::PreviewResult preview;
};

struct InstallPrepTaskResult
{
    bool ok{false};
    QString code;
    QString error;
    OcrLanguagePackStore::PolicyLoad policy;
    OcrLanguagePackStore::ActiveLoad active;
    OcrLanguagePackStore::InstallPreparation preparation;
};

struct InstallPublishTaskResult
{
    bool ok{false};
    QString code;
    QString error;
    OcrLanguagePackStore::PublishResult publish;
};

QVariantMap previewFailureReport(const QString &code, const QString &error)
{
    return {
        {QStringLiteral("ok"), false},
        {QStringLiteral("ready"), false},
        {QStringLiteral("code"), code},
        {QStringLiteral("error"), error},
        {QStringLiteral("previewToken"), QString()},
        {QStringLiteral("expiresAt"), QString()},
        {QStringLiteral("rows"), QVariantList{}},
        {QStringLiteral("blockers"), QVariantList{}},
        {QStringLiteral("warnings"), QVariantList{}},
        {QStringLiteral("packageId"), QString()},
        {QStringLiteral("release"), QString()},
        {QStringLiteral("manifestSha256"), QString()},
        {QStringLiteral("signerFingerprint"), QString()}
    };
}

QVariantMap installFailureResult(const QString &code, const QString &error)
{
    return {
        {QStringLiteral("ok"), false},
        {QStringLiteral("alreadyInstalled"), false},
        {QStringLiteral("code"), code},
        {QStringLiteral("error"), error},
        {QStringLiteral("changed"), QVariantList{}}
    };
}

bool hashFileForState(const QString &path, qint64 *size, QString *hash)
{
    const QFileInfo info(path);
    if (info.isSymLink() || !info.isFile() || info.size() > kMaxTesseractFileBytes)
        return false;
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return false;
    QCryptographicHash digest(QCryptographicHash::Sha256);
    qint64 total = 0;
    while (!file.atEnd()) {
        const QByteArray chunk = file.read(1024 * 1024);
        if (file.error() != QFileDevice::NoError)
            return false;
        total += chunk.size();
        digest.addData(chunk);
    }
    if (size)
        *size = total;
    if (hash)
        *hash = QString::fromLatin1(digest.result().toHex());
    return true;
}

} // namespace

OcrLanguagePackManager::OcrLanguagePackManager(QObject *parent)
    : QObject(parent),
      m_storageDirectory(OcrLanguagePackStore::defaultStorageDirectory()),
      m_tesseractValidator(defaultTesseractValidator())
{
    QTimer::singleShot(0, this, &OcrLanguagePackManager::syncAuthSession);
}

OcrLanguagePackManager::~OcrLanguagePackManager()
{
    OcrLanguagePackStore store(m_storageDirectory);
    for (auto it = m_previews.constBegin(); it != m_previews.constEnd(); ++it)
        store.removeDirectory(it.value().stagingDirectory);
    m_previews.clear();
}

void OcrLanguagePackManager::setExecutionController(QObject *controller)
{
    if (m_executionController == controller)
        return;
    m_executionController = controller;
    emit executionControllerChanged();
}

void OcrLanguagePackManager::setTesseractValidatorForTesting(
        const OcrLanguagePackStore::TesseractValidator &validator)
{
    m_tesseractValidator = validator;
}

OcrLanguagePackStore::TesseractValidator
OcrLanguagePackManager::defaultTesseractValidator()
{
    return [](const QString &dataDirectory, const QStringList &languages,
              QString *error) {
#ifdef MACHINEVISION_WITH_TESSERACT
        if (languages.isEmpty()) {
            if (error)
                *error = QStringLiteral("没有可验证的 OCR 语言包");
            return false;
        }
        const QByteArray pathBytes = dataDirectory.toUtf8();
        for (const QString &language : languages) {
            tesseract::TessBaseAPI api;
            const QByteArray languageBytes = language.toUtf8();
            if (api.Init(pathBytes.constData(), languageBytes.constData()) != 0) {
                if (error) {
                    *error = QStringLiteral(
                            "Tesseract 无法初始化语言包 %1").arg(language);
                }
                return false;
            }
        }
        if (error)
            error->clear();
        return true;
#else
        Q_UNUSED(dataDirectory);
        Q_UNUSED(languages);
        if (error)
            *error = QStringLiteral("当前构建未启用 Tesseract OCR");
        return false;
#endif
    };
}

void OcrLanguagePackManager::ensureAuthConnection()
{
    AuthManager *auth = AuthManager::instance();
    if (!auth)
        return;
    if (!m_authConnection) {
        m_sessionUserId = auth->authenticated() ? auth->currentUserId() : QString();
        m_authConnection = connect(auth, &AuthManager::sessionChanged, this,
                                   &OcrLanguagePackManager::handleSessionChanged);
    }
}

void OcrLanguagePackManager::syncAuthSession()
{
    ensureAuthConnection();
    AuthManager *auth = AuthManager::instance();
    if (auth)
        m_sessionUserId = auth->authenticated() ? auth->currentUserId() : QString();
}

bool OcrLanguagePackManager::executionBlocked() const
{
    if (!m_executionController)
        return false;
    const QVariant mode = m_executionController->property("mode");
    if (!mode.isValid() || mode.isNull())
        return false;
    bool ok = false;
    const int value = mode.toInt(&ok);
    return ok && value != 0;
}

bool OcrLanguagePackManager::sessionMatches(quint64 epoch,
                                            const QString &userId) const
{
    AuthManager *auth = AuthManager::instance();
    return auth && auth->authenticated() && auth->currentUserId() == userId
            && epoch == m_sessionEpoch;
}

bool OcrLanguagePackManager::readPermission() const
{
    AuthManager *auth = AuthManager::instance();
    return auth && auth->authenticated()
            && (auth->can(QStringLiteral("system.diagnose"))
                || auth->can(QStringLiteral("ocr.pack.install"))
                || auth->can(QStringLiteral("ocr.pack.configure")));
}

bool OcrLanguagePackManager::installPermission(const QString &action)
{
    return AuthManager::permit(QStringLiteral("ocr.pack.install"), action);
}

bool OcrLanguagePackManager::configurePermission(const QString &action)
{
    return AuthManager::permit(QStringLiteral("ocr.pack.configure"), action);
}

void OcrLanguagePackManager::audit(const QString &action, bool success,
                                   const QString &capability,
                                   const QString &details) const
{
    AuthManager::auditOutcome(action,
                              success ? QStringLiteral("allowed")
                                      : QStringLiteral("denied"),
                              capability, details);
}

void OcrLanguagePackManager::handleSessionChanged()
{
    ++m_sessionEpoch;
    AuthManager *auth = AuthManager::instance();
    m_sessionUserId = auth && auth->authenticated()
            ? auth->currentUserId() : QString();
    invalidatePreviews(QStringLiteral("session_changed"));
    emit stateChanged();
}

void OcrLanguagePackManager::beginOperation()
{
    ++m_activeOperations;
    if (!m_busy) {
        m_busy = true;
        emit busyChanged();
    }
}

void OcrLanguagePackManager::endOperation()
{
    m_activeOperations = qMax(0, m_activeOperations - 1);
    if (m_activeOperations == 0 && m_busy) {
        m_busy = false;
        emit busyChanged();
    }
}

void OcrLanguagePackManager::rememberRetiredToken(const QString &token,
                                                  const QString &reason)
{
    if (token.isEmpty())
        return;
    pruneRetiredTokens();
    m_retiredTokens.insert(
        token,
        RetiredToken{reason,
                     QDateTime::currentDateTimeUtc().addSecs(
                         kRetiredTokenLifetimeSeconds)});
    if (m_retiredTokens.size() > 64) {
        QList<QPair<QDateTime, QString>> ordered;
        for (auto it = m_retiredTokens.constBegin();
             it != m_retiredTokens.constEnd(); ++it) {
            ordered.append({it.value().expiresAt, it.key()});
        }
        std::sort(ordered.begin(), ordered.end());
        while (m_retiredTokens.size() > 64 && !ordered.isEmpty())
            m_retiredTokens.remove(ordered.takeFirst().second);
    }
}

void OcrLanguagePackManager::pruneRetiredTokens()
{
    const QDateTime now = QDateTime::currentDateTimeUtc();
    for (auto it = m_retiredTokens.begin(); it != m_retiredTokens.end();) {
        if (it.value().expiresAt <= now)
            it = m_retiredTokens.erase(it);
        else
            ++it;
    }
}

void OcrLanguagePackManager::prunePreviewSessions()
{
    const QDateTime now = QDateTime::currentDateTimeUtc();
    for (auto it = m_previews.begin(); it != m_previews.end();) {
        if (it.value().expiresAt <= now) {
            const PreviewSession session = it.value();
            rememberRetiredToken(session.token, QStringLiteral("preview_expired"));
            scheduleStagingCleanup(session.stagingDirectory);
            it = m_previews.erase(it);
        } else {
            ++it;
        }
    }
}

void OcrLanguagePackManager::invalidatePreviews(const QString &reason)
{
    const QList<PreviewSession> sessions = m_previews.values();
    m_previews.clear();
    for (const PreviewSession &session : sessions) {
        rememberRetiredToken(session.token, reason);
        scheduleStagingCleanup(session.stagingDirectory);
    }
}

void OcrLanguagePackManager::scheduleStagingCleanup(
        const QString &stagingDirectory) const
{
    if (stagingDirectory.isEmpty())
        return;
    const QString storage = m_storageDirectory;
    (void)QtConcurrent::run([storage, stagingDirectory]() {
        OcrLanguagePackStore store(storage);
        store.removeDirectory(stagingDirectory);
    });
}

QString OcrLanguagePackManager::newRequestId() const
{
    return QUuid::createUuid().toString(QUuid::WithoutBraces);
}

QString OcrLanguagePackManager::newPreviewToken() const
{
    return QUuid::createUuid().toString(QUuid::WithoutBraces);
}

void OcrLanguagePackManager::queuePreviewFailure(const QString &requestId,
                                                 const QString &code,
                                                 const QString &error)
{
    const QVariantMap report = previewFailureReport(code, error);
    QTimer::singleShot(0, this, [this, requestId, report]() {
        emit previewFinished(requestId, report);
    });
}

void OcrLanguagePackManager::queueInstallFailure(const QString &requestId,
                                                 const QString &code,
                                                 const QString &error)
{
    const QVariantMap result = installFailureResult(code, error);
    QTimer::singleShot(0, this, [this, requestId, result]() {
        emit installFinished(requestId, result);
    });
}

QVariantMap OcrLanguagePackManager::state()
{
    ensureAuthConnection();
    prunePreviewSessions();
    pruneRetiredTokens();
    const OcrLanguagePackStore store(m_storageDirectory);
    QVariantMap result;
    result.insert(QStringLiteral("storageDirectory"), m_storageDirectory);
    result.insert(QStringLiteral("verificationAvailable"),
                  store.verificationAvailable());
    result.insert(QStringLiteral("tesseractAvailable"), store.tesseractCompiled());
    if (!readPermission()) {
        result.insert(QStringLiteral("ok"), false);
        result.insert(QStringLiteral("code"), QStringLiteral("permission"));
        result.insert(QStringLiteral("error"),
                      QStringLiteral("当前账号无权查看 OCR 语言包状态"));
        result.insert(QStringLiteral("available"), false);
        result.insert(QStringLiteral("policy"), QVariantMap{});
        result.insert(QStringLiteral("policyRevision"), QStringLiteral("0"));
        result.insert(QStringLiteral("activeRevision"), QString());
        result.insert(QStringLiteral("managed"), false);
        result.insert(QStringLiteral("dataPath"), QString());
        result.insert(QStringLiteral("installed"), QVariantList{});
        result.insert(QStringLiteral("sources"), QVariantList{});
        result.insert(QStringLiteral("trustedKeys"), QVariantList{});
        result.insert(QStringLiteral("packages"), QVariantList{});
        result.insert(QStringLiteral("limits"), QVariantMap{});
        result.insert(QStringLiteral("warnings"), QVariantList{});
        return result;
    }

    const OcrLanguagePackStore::PolicyLoad policy = store.loadPolicy();
    const OcrLanguagePackStore::ActiveLoad active = store.loadActive();
    const QVariantMap effective = active.exists
            ? QVariantMap{}
            : TessdataResolver::resolveEffectiveTessdata();
    QVariantList installed;
    QString dataPath;
    QStringList warnings = policy.warnings + active.warnings;
    if (active.exists) {
        dataPath = active.ok ? active.dataPath : QString();
        if (active.ok) {
            installed = active.languages;
        } else {
            warnings.append(active.error);
        }
    } else {
        dataPath = effective.value(QStringLiteral("dataPath")).toString();
        const QStringList languages =
                effective.value(QStringLiteral("languages")).toStringList();
        for (const QString &language : languages) {
            QVariantMap entry{
                {QStringLiteral("language"), language},
                {QStringLiteral("inherited"), true},
                {QStringLiteral("packageId"), QString()},
                {QStringLiteral("release"), QString()},
                {QStringLiteral("signerKeyId"), QString()},
                {QStringLiteral("signerFingerprint"), QString()}
            };
            qint64 size = 0;
            QString hash;
            if (hashFileForState(
                        QDir(dataPath).filePath(
                            language + QStringLiteral(".traineddata")),
                        &size, &hash)) {
                entry.insert(QStringLiteral("size"), size);
                entry.insert(QStringLiteral("sha256"), hash);
            }
            installed.append(entry);
        }
    }
    if (!policy.ok)
        warnings.append(policy.error);

    const bool available = store.verificationAvailable()
            && store.tesseractCompiled() && policy.ok && active.ok;
    QString unavailableReason;
    if (!store.verificationAvailable())
        unavailableReason = QStringLiteral("当前构建缺少 Ed25519 验签支持");
    else if (!store.tesseractCompiled())
        unavailableReason = QStringLiteral("当前构建缺少 Tesseract OCR 引擎");
    else if (!policy.ok)
        unavailableReason = policy.error;
    else if (!active.ok)
        unavailableReason = active.error;

    const QVariantMap policyMap = policy.policy;
    result.insert(QStringLiteral("ok"), policy.ok && active.ok);
    result.insert(QStringLiteral("code"),
                  !policy.ok ? policy.code
                             : (!active.ok ? active.code : QString()));
    result.insert(QStringLiteral("error"),
                  !policy.ok ? policy.error
                             : (!active.ok ? active.error : QString()));
    result.insert(QStringLiteral("available"), available);
    result.insert(QStringLiteral("unavailableReason"), unavailableReason);
    result.insert(QStringLiteral("policyPath"), store.policyPath());
    result.insert(QStringLiteral("activePath"), store.activePath());
    result.insert(QStringLiteral("policy"), policyMap);
    result.insert(QStringLiteral("policyRevision"),
                  policyMap.value(QStringLiteral("revision"),
                                  QStringLiteral("0")));
    result.insert(QStringLiteral("activeRevision"), active.activeRevision);
    result.insert(QStringLiteral("managed"), active.exists);
    result.insert(QStringLiteral("dataPath"), dataPath);
    result.insert(QStringLiteral("installed"), installed);
    result.insert(QStringLiteral("sources"),
                  policyMap.value(QStringLiteral("sources"), QVariantList{}));
    result.insert(QStringLiteral("trustedKeys"),
                  policyMap.value(QStringLiteral("trustedKeys"), QVariantList{}));
    result.insert(QStringLiteral("limits"),
                  policyMap.value(QStringLiteral("limits"), QVariantMap{}));
    result.insert(QStringLiteral("metadata"),
                  policyMap.value(QStringLiteral("metadata"), QVariantMap{}));
    result.insert(QStringLiteral("packages"),
                  active.exists ? active.packages : QVariantList{});
    result.insert(QStringLiteral("warnings"), warnings);
    return result;
}

QVariantMap OcrLanguagePackManager::savePolicyPatch(
        const QVariantMap &patch, const QString &expectedRevision)
{
    ensureAuthConnection();
    prunePreviewSessions();
    auto failure = [](const QString &code, const QString &error,
                      const QString &revision = QString(),
                      const QVariantMap &policy = QVariantMap{}) {
        QVariantMap result{
            {QStringLiteral("ok"), false},
            {QStringLiteral("code"), code},
            {QStringLiteral("error"), error}
        };
        if (!revision.isEmpty())
            result.insert(QStringLiteral("policyRevision"), revision);
        if (!policy.isEmpty())
            result.insert(QStringLiteral("policy"), policy);
        return result;
    };
    if (!configurePermission(QStringLiteral("修改 OCR 语言包策略"))) {
        const QString message = AuthManager::instance()
                ? AuthManager::instance()->lastError()
                : QStringLiteral("当前账号无权配置语言包策略");
        audit(QStringLiteral("ocr.pack.configure"), false,
              QStringLiteral("ocr.pack.configure"),
              QStringLiteral("code=permission"));
        return failure(QStringLiteral("permission"), message);
    }
    if (executionBlocked()) {
        audit(QStringLiteral("ocr.pack.configure"), false,
              QStringLiteral("ocr.pack.configure"),
              QStringLiteral("code=execution_active"));
        return failure(QStringLiteral("execution_active"),
                       QStringLiteral("设备运行中，不能修改语言包策略"));
    }
    OcrLanguagePackStore store(m_storageDirectory);
    const OcrLanguagePackStore::PolicySave save =
            store.savePolicyPatch(patch, expectedRevision);
    if (!save.ok) {
        audit(QStringLiteral("ocr.pack.configure"), false,
              QStringLiteral("ocr.pack.configure"),
              QStringLiteral("code=%1").arg(save.code));
        const QString currentRevision =
                save.policy.value(QStringLiteral("revision")).toString();
        if (save.code == QLatin1String("policy_changed"))
            emit stateChanged();
        return failure(save.code.isEmpty() ? QStringLiteral("policy_invalid")
                                           : save.code,
                       save.error, currentRevision, save.policy);
    }
    invalidatePreviews(QStringLiteral("policy_changed"));
    audit(QStringLiteral("ocr.pack.configure"), true,
          QStringLiteral("ocr.pack.configure"),
          QStringLiteral("revision=%1;keys=%2;sources=%3")
              .arg(save.policy.value(QStringLiteral("revision")).toString())
              .arg(save.policy.value(QStringLiteral("trustedKeys")).toList().size())
              .arg(save.policy.value(QStringLiteral("sources")).toList().size()));
    emit stateChanged();
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("code"), QString()},
        {QStringLiteral("error"), QString()},
        {QStringLiteral("policyRevision"),
         save.policy.value(QStringLiteral("revision")).toString()},
        {QStringLiteral("policy"), save.policy}
    };
}

QString OcrLanguagePackManager::requestPreview(const QString &sourceId,
                                                const QString &packageDirectory)
{
    ensureAuthConnection();
    prunePreviewSessions();
    const QString requestId = newRequestId();
    if (!installPermission(QStringLiteral("预览 OCR 语言包"))) {
        const QString message = AuthManager::instance()
                ? AuthManager::instance()->lastError()
                : QStringLiteral("当前账号无权安装语言包");
        audit(QStringLiteral("ocr.pack.preview"), false,
              QStringLiteral("ocr.pack.install"),
              QStringLiteral("code=permission"));
        queuePreviewFailure(requestId, QStringLiteral("permission"), message);
        return requestId;
    }
    if (executionBlocked()) {
        audit(QStringLiteral("ocr.pack.preview"), false,
              QStringLiteral("ocr.pack.install"),
              QStringLiteral("code=execution_active"));
        queuePreviewFailure(requestId, QStringLiteral("execution_active"),
                            QStringLiteral("设备运行中，不能预览语言包安装"));
        return requestId;
    }
    AuthManager *auth = AuthManager::instance();
    const quint64 epoch = m_sessionEpoch;
    const QString userId = auth ? auth->currentUserId() : QString();
    const QString storage = m_storageDirectory;
    const OcrLanguagePackStore::TesseractValidator validator =
            m_tesseractValidator;
    beginOperation();

    auto *watcher = new QFutureWatcher<PreviewTaskResult>(this);
    connect(watcher, &QFutureWatcher<PreviewTaskResult>::finished, this,
            [this, watcher, requestId, epoch, userId, sourceId,
             packageDirectory]() {
        const PreviewTaskResult task = watcher->result();
        watcher->deleteLater();
        auto finishWithFailure = [&](const QString &code, const QString &error) {
            if (!task.preview.stagingDirectory.isEmpty())
                scheduleStagingCleanup(task.preview.stagingDirectory);
            QVariantMap report = task.preview.report;
            if (!report.contains(QStringLiteral("packageId")))
                report = previewFailureReport(code, error);
            report.insert(QStringLiteral("ok"), false);
            report.insert(QStringLiteral("ready"), false);
            report.insert(QStringLiteral("code"), code);
            report.insert(QStringLiteral("error"), error);
            report.insert(QStringLiteral("previewToken"), QString());
            report.insert(QStringLiteral("expiresAt"), QString());
            audit(QStringLiteral("ocr.pack.preview"), false,
                  QStringLiteral("ocr.pack.install"),
                  QStringLiteral("sourceId=%1;code=%2").arg(sourceId, code));
            endOperation();
            emit previewFinished(requestId, report);
        };
        if (!sessionMatches(epoch, userId)) {
            finishWithFailure(QStringLiteral("session_changed"),
                              QStringLiteral("登录会话已变化，请重新预览"));
            return;
        }
        if (executionBlocked()) {
            finishWithFailure(QStringLiteral("execution_active"),
                              QStringLiteral("设备运行中，请重新预览"));
            return;
        }
        if (!installPermission(QStringLiteral("预览 OCR 语言包"))) {
            finishWithFailure(QStringLiteral("permission"),
                              QStringLiteral("当前账号无权安装语言包"));
            return;
        }
        if (!task.ok || !task.preview.ok) {
            const QString code = !task.code.isEmpty()
                    ? task.code
                    : (!task.preview.code.isEmpty()
                           ? task.preview.code : QStringLiteral("preview_failed"));
            const QString error = !task.error.isEmpty()
                    ? task.error
                    : (!task.preview.error.isEmpty()
                           ? task.preview.error : QStringLiteral("语言包预览失败"));
            finishWithFailure(code, error);
            return;
        }
        const OcrLanguagePackStore store(m_storageDirectory);
        const OcrLanguagePackStore::PolicyLoad latestPolicy = store.loadPolicy();
        const OcrLanguagePackStore::ActiveLoad latestActive = store.loadActive();
        const QString previewPolicyRevision =
                task.policy.policy.value(QStringLiteral("revision")).toString();
        const QString latestPolicyRevision =
                latestPolicy.policy.value(QStringLiteral("revision")).toString();
        if (!latestPolicy.ok || latestPolicyRevision != previewPolicyRevision) {
            finishWithFailure(QStringLiteral("policy_changed"),
                              QStringLiteral("语言包策略已变化，请重新预览"));
            return;
        }
        const QString previewActiveRevision =
                task.active.exists ? task.active.activeRevision : QString();
        const QString latestActiveRevision =
                latestActive.exists ? latestActive.activeRevision : QString();
        if (!latestActive.ok || latestActiveRevision != previewActiveRevision) {
            finishWithFailure(QStringLiteral("active_changed"),
                              QStringLiteral("已安装语言包状态已变化，请重新预览"));
            return;
        }
        QVariantMap report = task.preview.report;
        report.insert(QStringLiteral("previewToken"), QString());
        report.insert(QStringLiteral("expiresAt"), QString());
        if (!task.preview.ready) {
            audit(QStringLiteral("ocr.pack.preview"), false,
                  QStringLiteral("ocr.pack.install"),
                  QStringLiteral("sourceId=%1;code=%2")
                      .arg(sourceId, task.preview.code));
            endOperation();
            emit previewFinished(requestId, report);
            return;
        }

        PreviewSession session;
        session.token = newPreviewToken();
        session.sourceId = sourceId;
        session.packageDirectory = packageDirectory;
        session.stagingDirectory = task.preview.stagingDirectory;
        session.manifest = task.preview.manifest;
        session.manifestSha256 = task.preview.manifestSha256;
        session.signerKeyId =
                task.preview.report.value(QStringLiteral("signerKeyId")).toString();
        session.signerFingerprint = task.preview.signerFingerprint;
        session.policyRevision = previewPolicyRevision;
        session.activeRevision = previewActiveRevision;
        session.userId = userId;
        session.sessionEpoch = epoch;
        session.expiresAt = QDateTime::currentDateTimeUtc().addSecs(
                    kPreviewExpiryMinutes * 60);
        session.packageLanguages = task.preview.packageLanguages;
        m_previews.insert(session.token, session);
        report.insert(QStringLiteral("previewToken"), session.token);
        report.insert(QStringLiteral("expiresAt"),
                      session.expiresAt.toString(Qt::ISODateWithMs));
        audit(QStringLiteral("ocr.pack.preview"), true,
              QStringLiteral("ocr.pack.install"),
              QStringLiteral("sourceId=%1;packageId=%2;release=%3;languages=%4")
                  .arg(sourceId,
                       task.preview.manifest.value(QStringLiteral("packageId")).toString(),
                       task.preview.manifest.value(QStringLiteral("release")).toString())
                  .arg(task.preview.packageLanguages.size()));
        endOperation();
        emit previewFinished(requestId, report);
    });
    watcher->setFuture(QtConcurrent::run(
        [storage, sourceId, packageDirectory, validator]() {
        PreviewTaskResult task;
        OcrLanguagePackStore store(storage);
        task.policy = store.loadPolicy();
        if (!task.policy.ok) {
            task.ok = false;
            task.code = task.policy.code;
            task.error = task.policy.error;
            task.preview = OcrLanguagePackStore::PreviewResult{};
            task.preview.code = task.code;
            task.preview.error = task.error;
            task.preview.report = previewFailureReport(task.code, task.error);
            return task;
        }
        task.active = store.loadActive();
        if (!task.active.ok) {
            task.ok = false;
            task.code = task.active.code;
            task.error = task.active.error;
            task.preview = OcrLanguagePackStore::PreviewResult{};
            task.preview.code = task.code;
            task.preview.error = task.error;
            task.preview.report = previewFailureReport(task.code, task.error);
            return task;
        }
        task.preview = store.preview(sourceId, packageDirectory,
                                     task.policy, task.active);
        if (task.preview.ok && task.preview.ready && validator
                && !task.preview.packageLanguages.isEmpty()) {
            const QString stagingData =
                    QDir(task.preview.stagingDirectory)
                        .filePath(QStringLiteral("traineddata"));
            QStringList validatorLanguages = task.preview.packageLanguages;
            validatorLanguages.sort(Qt::CaseInsensitive);
            QString validationError;
            if (!validator(stagingData, validatorLanguages,
                           &validationError)) {
                store.removeDirectory(task.preview.stagingDirectory);
                task.preview.ok = false;
                task.preview.ready = false;
                task.preview.stagingDirectory.clear();
                task.preview.code = QStringLiteral("validation_failed");
                task.preview.error = validationError.isEmpty()
                        ? QStringLiteral("语言包未能通过 OCR 引擎初始化校验")
                        : validationError;
                task.preview.previewToken.clear();
            }
        }
        task.ok = task.preview.ok;
        task.code = task.preview.code;
        task.error = task.preview.error;
        return task;
    }));
    return requestId;
}

QString OcrLanguagePackManager::requestInstall(const QString &previewToken)
{
    ensureAuthConnection();
    prunePreviewSessions();
    pruneRetiredTokens();
    const QString requestId = newRequestId();
    if (!installPermission(QStringLiteral("安装 OCR 语言包"))) {
        const QString message = AuthManager::instance()
                ? AuthManager::instance()->lastError()
                : QStringLiteral("当前账号无权安装语言包");
        audit(QStringLiteral("ocr.pack.install"), false,
              QStringLiteral("ocr.pack.install"),
              QStringLiteral("code=permission"));
        queueInstallFailure(requestId, QStringLiteral("permission"), message);
        return requestId;
    }
    if (executionBlocked()) {
        audit(QStringLiteral("ocr.pack.install"), false,
              QStringLiteral("ocr.pack.install"),
              QStringLiteral("code=execution_active"));
        queueInstallFailure(requestId, QStringLiteral("execution_active"),
                            QStringLiteral("设备运行中，不能安装语言包"));
        return requestId;
    }
    auto it = m_previews.find(previewToken);
    if (it == m_previews.end()) {
        const QString retired = m_retiredTokens.value(previewToken).reason;
        const QString code = !retired.isEmpty()
                ? retired : QStringLiteral("preview_invalid");
        const QString message = code == QLatin1String("preview_expired")
                ? QStringLiteral("预览已过期，请重新生成预览")
                : code == QLatin1String("session_changed")
                  ? QStringLiteral("登录会话已变化，请重新生成预览")
                  : code == QLatin1String("policy_changed")
                    ? QStringLiteral("语言包策略已变化，请重新生成预览")
                    : code == QLatin1String("active_changed")
                      ? QStringLiteral("已安装语言包状态已变化，请重新生成预览")
                      : code == QLatin1String("execution_active")
                        ? QStringLiteral("设备运行中，请稍后重新生成预览")
                        : QStringLiteral("预览令牌无效或已使用");
        audit(QStringLiteral("ocr.pack.install"), false,
              QStringLiteral("ocr.pack.install"),
              QStringLiteral("code=%1").arg(code));
        queueInstallFailure(requestId, code, message);
        return requestId;
    }
    const PreviewSession session = it.value();
    m_previews.erase(it);
    rememberRetiredToken(previewToken, QStringLiteral("preview_used"));
    if (session.expiresAt <= QDateTime::currentDateTimeUtc()) {
        rememberRetiredToken(previewToken, QStringLiteral("preview_expired"));
        scheduleStagingCleanup(session.stagingDirectory);
        audit(QStringLiteral("ocr.pack.install"), false,
              QStringLiteral("ocr.pack.install"),
              QStringLiteral("code=preview_expired"));
        queueInstallFailure(requestId, QStringLiteral("preview_expired"),
                            QStringLiteral("预览已过期，请重新生成预览"));
        return requestId;
    }
    if (!sessionMatches(session.sessionEpoch, session.userId)) {
        rememberRetiredToken(previewToken, QStringLiteral("session_changed"));
        scheduleStagingCleanup(session.stagingDirectory);
        audit(QStringLiteral("ocr.pack.install"), false,
              QStringLiteral("ocr.pack.install"),
              QStringLiteral("code=session_changed"));
        queueInstallFailure(requestId, QStringLiteral("session_changed"),
                            QStringLiteral("登录会话已变化，请重新生成预览"));
        return requestId;
    }
    if (executionBlocked()) {
        rememberRetiredToken(previewToken, QStringLiteral("execution_active"));
        scheduleStagingCleanup(session.stagingDirectory);
        audit(QStringLiteral("ocr.pack.install"), false,
              QStringLiteral("ocr.pack.install"),
              QStringLiteral("code=execution_active"));
        queueInstallFailure(requestId, QStringLiteral("execution_active"),
                            QStringLiteral("设备运行中，不能安装语言包"));
        return requestId;
    }

    const QString storage = m_storageDirectory;
    const OcrLanguagePackStore::TesseractValidator validator =
            m_tesseractValidator;
    const QString auditId = newRequestId();
    beginOperation();
    auto *watcher = new QFutureWatcher<InstallPrepTaskResult>(this);
    connect(watcher, &QFutureWatcher<InstallPrepTaskResult>::finished, this,
            [this, watcher, requestId, session, storage, validator,
             auditId]() {
        const InstallPrepTaskResult task = watcher->result();
        watcher->deleteLater();
        auto failInstall = [&](const QString &code, const QString &error,
                               bool cleanupGeneration) {
            OcrLanguagePackStore cleanupStore(storage);
            if (cleanupGeneration
                    && !task.preparation.nextGenerationPath.isEmpty()) {
                cleanupStore.removeDirectory(
                            task.preparation.nextGenerationPath);
            }
            scheduleStagingCleanup(session.stagingDirectory);
            audit(QStringLiteral("ocr.pack.install"), false,
                  QStringLiteral("ocr.pack.install"),
                  QStringLiteral("packageId=%1;release=%2;code=%3")
                      .arg(session.manifest.value(QStringLiteral("packageId")).toString(),
                           session.manifest.value(QStringLiteral("release")).toString(),
                           code));
            endOperation();
            emit installFinished(requestId,
                                 installFailureResult(code, error));
        };
        if (!sessionMatches(session.sessionEpoch, session.userId)) {
            failInstall(QStringLiteral("session_changed"),
                        QStringLiteral("登录会话已变化，安装已取消"), true);
            return;
        }
        if (executionBlocked()) {
            failInstall(QStringLiteral("execution_active"),
                        QStringLiteral("设备运行中，安装已取消"), true);
            return;
        }
        if (!installPermission(QStringLiteral("安装 OCR 语言包"))) {
            failInstall(QStringLiteral("permission"),
                        QStringLiteral("当前账号无权安装语言包"), true);
            return;
        }
        if (!task.ok) {
            failInstall(task.code.isEmpty() ? QStringLiteral("install_failed")
                                            : task.code,
                        task.error, true);
            return;
        }
        const OcrLanguagePackStore store(storage);
        const OcrLanguagePackStore::PolicyLoad latestPolicy = store.loadPolicy();
        const OcrLanguagePackStore::ActiveLoad latestActive = store.loadActive();
        const QString latestPolicyRevision =
                latestPolicy.policy.value(QStringLiteral("revision")).toString();
        const QString latestActiveRevision =
                latestActive.exists ? latestActive.activeRevision : QString();
        if (!latestPolicy.ok
                || latestPolicyRevision != session.policyRevision) {
            failInstall(QStringLiteral("policy_changed"),
                        QStringLiteral("语言包策略已变化，请重新预览"), true);
            return;
        }
        if (!latestActive.ok
                || latestActiveRevision != session.activeRevision) {
            failInstall(QStringLiteral("active_changed"),
                        QStringLiteral("已安装语言包状态已变化，请重新预览"), true);
            return;
        }
        const QString packageId =
                session.manifest.value(QStringLiteral("packageId")).toString();
        const QString release =
                session.manifest.value(QStringLiteral("release")).toString();
        if (task.preparation.alreadyInstalled) {
            scheduleStagingCleanup(session.stagingDirectory);
            audit(QStringLiteral("ocr.pack.install"), true,
                  QStringLiteral("ocr.pack.install"),
                  QStringLiteral("packageId=%1;release=%2;code=already_installed")
                      .arg(packageId, release));
            endOperation();
            emit installFinished(
                        requestId,
                        QVariantMap{
                            {QStringLiteral("ok"), true},
                            {QStringLiteral("alreadyInstalled"), true},
                            {QStringLiteral("code"),
                             QStringLiteral("already_installed")},
                            {QStringLiteral("error"), QString()},
                            {QStringLiteral("activeRevision"),
                             task.preparation.activeRevision},
                            {QStringLiteral("generation"),
                             task.preparation.generation},
                            {QStringLiteral("packageId"), packageId},
                            {QStringLiteral("release"), release},
                            {QStringLiteral("installedLanguages"),
                             task.preparation.installedLanguages},
                            {QStringLiteral("changed"), QVariantList{}}
                        });
            return;
        }

        const QVariantMap nextDocument = task.preparation.nextActiveDocument;
        const QString expectedPolicyRevision = session.policyRevision;
        const QString expectedActiveRevision = session.activeRevision;
        const QVariantList changed = task.preparation.changed;
        const QStringList installedLanguages =
                task.preparation.installedLanguages;
        const int maxGenerations = latestPolicy.policy
                .value(QStringLiteral("limits")).toMap()
                .value(QStringLiteral("maxGenerations")).toInt();

        auto *publishWatcher = new QFutureWatcher<InstallPublishTaskResult>(this);
        connect(publishWatcher,
                &QFutureWatcher<InstallPublishTaskResult>::finished, this,
                [this, publishWatcher, requestId, packageId, release,
                 changed, installedLanguages, stagingDirectory =
                     session.stagingDirectory]() {
            const InstallPublishTaskResult published = publishWatcher->result();
            publishWatcher->deleteLater();
            scheduleStagingCleanup(stagingDirectory);
            if (!published.ok) {
                audit(QStringLiteral("ocr.pack.install"), false,
                      QStringLiteral("ocr.pack.install"),
                      QStringLiteral("packageId=%1;release=%2;code=%3")
                          .arg(packageId, release,
                               published.code.isEmpty()
                                   ? QStringLiteral("publish_failed")
                                   : published.code));
                if (published.code == QLatin1String("policy_changed")
                        || published.code == QLatin1String("active_changed"))
                    emit stateChanged();
                endOperation();
                emit installFinished(
                            requestId,
                            installFailureResult(
                                published.code.isEmpty()
                                    ? QStringLiteral("publish_failed")
                                    : published.code,
                                published.error.isEmpty()
                                    ? QStringLiteral("语言包发布失败")
                                    : published.error));
                return;
            }
            audit(QStringLiteral("ocr.pack.install"), true,
                  QStringLiteral("ocr.pack.install"),
                  QStringLiteral("packageId=%1;release=%2;generation=%3;changed=%4")
                      .arg(packageId, release, published.publish.generation)
                      .arg(changed.size()));
            endOperation();
            emit inventoryChanged(published.publish.activeRevision);
            emit stateChanged();
            emit installFinished(
                        requestId,
                        QVariantMap{
                            {QStringLiteral("ok"), true},
                            {QStringLiteral("alreadyInstalled"), false},
                            {QStringLiteral("code"), QStringLiteral("installed")},
                            {QStringLiteral("error"), QString()},
                            {QStringLiteral("activeRevision"),
                             published.publish.activeRevision},
                            {QStringLiteral("generation"),
                             published.publish.generation},
                            {QStringLiteral("packageId"), packageId},
                            {QStringLiteral("release"), release},
                            {QStringLiteral("installedLanguages"),
                             installedLanguages},
                            {QStringLiteral("changed"), changed}
                        });
        });
        publishWatcher->setFuture(QtConcurrent::run(
            [store, nextDocument, expectedPolicyRevision,
             expectedActiveRevision, maxGenerations]() {
            InstallPublishTaskResult published;
            published.publish = store.publishActive(
                        nextDocument, expectedPolicyRevision,
                        expectedActiveRevision, maxGenerations);
            published.ok = published.publish.ok;
            published.code = published.publish.code;
            published.error = published.publish.error;
            return published;
        }));
    });
    watcher->setFuture(QtConcurrent::run(
        [storage, session, validator, auditId]() {
        InstallPrepTaskResult task;
        OcrLanguagePackStore store(storage);
        task.policy = store.loadPolicy();
        if (!task.policy.ok) {
            task.ok = false;
            task.code = task.policy.code;
            task.error = task.policy.error;
            return task;
        }
        task.active = store.loadActive();
        if (!task.active.ok) {
            task.ok = false;
            task.code = task.active.code;
            task.error = task.active.error;
            return task;
        }
        const QString policyRevision =
                task.policy.policy.value(QStringLiteral("revision")).toString();
        const QString activeRevision =
                task.active.exists ? task.active.activeRevision : QString();
        if (policyRevision != session.policyRevision) {
            task.ok = false;
            task.code = QStringLiteral("policy_changed");
            task.error = QStringLiteral("语言包策略已变化，请重新预览");
            return task;
        }
        if (activeRevision != session.activeRevision) {
            task.ok = false;
            task.code = QStringLiteral("active_changed");
            task.error = QStringLiteral("已安装语言包状态已变化，请重新预览");
            return task;
        }
        task.preparation = store.prepareInstall(
                    session.stagingDirectory, session.manifest,
                    session.manifestSha256, session.signerKeyId,
                    session.signerFingerprint,
                    task.policy.policy, task.active,
                    session.policyRevision, session.activeRevision,
                    auditId, validator);
        task.ok = task.preparation.ok;
        task.code = task.preparation.code;
        task.error = task.preparation.error;
        if (!task.ok && !task.preparation.nextGenerationPath.isEmpty())
            store.removeDirectory(task.preparation.nextGenerationPath);
        return task;
    }));
    return requestId;
}

void OcrLanguagePackManager::discardPreview(const QString &previewToken)
{
    prunePreviewSessions();
    pruneRetiredTokens();
    auto it = m_previews.find(previewToken);
    if (it == m_previews.end())
        return;
    const PreviewSession session = it.value();
    m_previews.erase(it);
    rememberRetiredToken(previewToken, QStringLiteral("preview_discarded"));
    scheduleStagingCleanup(session.stagingDirectory);
}
