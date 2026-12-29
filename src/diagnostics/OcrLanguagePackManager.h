#ifndef OCRLANGUAGEPACKMANAGER_H
#define OCRLANGUAGEPACKMANAGER_H

#include "OcrLanguagePackStore.h"

#include <QDateTime>
#include <QHash>
#include <QMetaObject>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class OcrLanguagePackManager : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QObject *executionController READ executionController
               WRITE setExecutionController NOTIFY executionControllerChanged)
    Q_PROPERTY(QString storageDirectory READ storageDirectory CONSTANT)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)

public:
    explicit OcrLanguagePackManager(QObject *parent = nullptr);
    ~OcrLanguagePackManager() override;

    QObject *executionController() const { return m_executionController; }
    void setExecutionController(QObject *controller);
    QString storageDirectory() const { return m_storageDirectory; }
    bool busy() const { return m_busy; }

    Q_INVOKABLE QVariantMap state();
    Q_INVOKABLE QVariantMap savePolicyPatch(const QVariantMap &patch,
                                            const QString &expectedRevision);
    Q_INVOKABLE QString requestPreview(const QString &sourceId,
                                        const QString &packageDirectory);
    Q_INVOKABLE QString requestInstall(const QString &previewToken);
    Q_INVOKABLE void discardPreview(const QString &previewToken);
    Q_INVOKABLE void syncAuthSession();

    void setTesseractValidatorForTesting(
            const OcrLanguagePackStore::TesseractValidator &validator);

signals:
    void previewFinished(const QString &requestId, const QVariantMap &report);
    void installFinished(const QString &requestId, const QVariantMap &result);
    void stateChanged();
    void busyChanged();
    void inventoryChanged(const QString &activeRevision);
    void executionControllerChanged();

private:
    struct PreviewSession
    {
        QString token;
        QString sourceId;
        QString packageDirectory;
        QString stagingDirectory;
        QVariantMap manifest;
        QString manifestSha256;
        QString signerKeyId;
        QString signerFingerprint;
        QString policyRevision;
        QString activeRevision;
        QString userId;
        quint64 sessionEpoch{0};
        QDateTime expiresAt;
        QStringList packageLanguages;
    };

    struct RetiredToken
    {
        QString reason;
        QDateTime expiresAt;
    };

    bool executionBlocked() const;
    void ensureAuthConnection();
    bool sessionMatches(quint64 epoch, const QString &userId) const;
    bool readPermission() const;
    bool installPermission(const QString &action);
    bool configurePermission(const QString &action);
    void audit(const QString &action, bool success,
               const QString &capability, const QString &details) const;
    void handleSessionChanged();
    void beginOperation();
    void endOperation();
    void invalidatePreviews(const QString &reason);
    void rememberRetiredToken(const QString &token, const QString &reason);
    void pruneRetiredTokens();
    void prunePreviewSessions();
    void scheduleStagingCleanup(const QString &stagingDirectory) const;
    void queuePreviewFailure(const QString &requestId, const QString &code,
                             const QString &error);
    void queueInstallFailure(const QString &requestId, const QString &code,
                             const QString &error);
    QString newRequestId() const;
    QString newPreviewToken() const;
    static OcrLanguagePackStore::TesseractValidator defaultTesseractValidator();

    QObject *m_executionController{nullptr};
    QString m_storageDirectory;
    bool m_busy{false};
    int m_activeOperations{0};
    quint64 m_sessionEpoch{0};
    QString m_sessionUserId;
    QMetaObject::Connection m_authConnection;
    QHash<QString, PreviewSession> m_previews;
    QHash<QString, RetiredToken> m_retiredTokens;
    OcrLanguagePackStore::TesseractValidator m_tesseractValidator;
};

#endif // OCRLANGUAGEPACKMANAGER_H
