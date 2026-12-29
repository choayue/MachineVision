#ifndef OCRLANGUAGEPACKSTORE_H
#define OCRLANGUAGEPACKSTORE_H

#include <QByteArray>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

#include <functional>

// 签名 OCR 语言包的离线存储、策略持久化、包验证与代际管理。
// 所有耗时文件操作由调用方放入工作线程；本类不依赖 QObject 事件循环。
class OcrLanguagePackStore
{
public:
    using TesseractValidator =
            std::function<bool(const QString &dataDirectory,
                               const QStringList &languages,
                               QString *error)>;

    OcrLanguagePackStore() = default;
    explicit OcrLanguagePackStore(const QString &storageDirectory);

    QString storageDirectory() const { return m_storageDirectory; }
    QString policyPath() const;
    QString activePath() const;
    QString generationsDirectory() const;
    QString stagingDirectory() const;
    QString lockPath() const;

    static QString defaultStorageDirectory();
    static bool verificationAvailable();
    static bool tesseractCompiled();
    static QVariantMap defaultPolicy();

    // 在 base 的基础上应用 patch：省略的顶层键保留旧值；sources/trustedKeys/
    // limits 一旦提供则规范化整体替换，并保留其中的未知字段与 metadata。
    static bool normalizePolicyPatch(const QVariantMap &base,
                                     const QVariantMap &patch,
                                     QVariantMap *result,
                                     QString *code,
                                     QString *error);

    static bool normalizeStoredPolicy(const QVariantMap &stored,
                                      QVariantMap *result,
                                      QString *code,
                                      QString *error);

    // 支持 PEM SubjectPublicKeyInfo 与 base64 raw 32 字节 Ed25519 公钥。
    static bool decodePublicKey(const QString &publicKey,
                                QByteArray *rawKey,
                                QString *error = nullptr);
    static QString fingerprintForKey(const QByteArray &rawKey);
    static QString fingerprintForPublicKey(const QString &publicKey);
    static bool verifyEd25519(const QByteArray &rawKey,
                              const QByteArray &message,
                              const QByteArray &signature,
                              QString *error = nullptr);

    struct PolicyLoad
    {
        bool ok{true};
        bool exists{false};
        QString code;
        QString error;
        QVariantMap policy;
        QStringList warnings;
    };
    PolicyLoad loadPolicy() const;

    struct PolicySave
    {
        bool ok{false};
        QString code;
        QString error;
        QStringList warnings;
        QVariantMap policy;
    };
    PolicySave savePolicyPatch(const QVariantMap &patch,
                               const QString &expectedRevision) const;

    struct ActiveLoad
    {
        bool ok{true};
        bool exists{false};
        QString code;
        QString error;
        QString activeRevision;
        QString generation;
        QString dataPath;
        QVariantList languages;
        QVariantList packages;
        QVariantMap document;
        QStringList warnings;
    };
    ActiveLoad loadActive() const;
    QString dataPathForGeneration(const QString &generation) const;

    struct PreviewResult
    {
        bool ok{false};
        bool ready{false};
        QString code;
        QString error;
        QString previewToken;
        QString expiresAt;
        QString stagingDirectory;
        QVariantMap report;
        QVariantMap manifest;
        QString manifestSha256;
        QString signerFingerprint;
        QStringList packageLanguages;
    };
    PreviewResult preview(const QString &sourceId,
                          const QString &packageDirectory,
                          const PolicyLoad &policy,
                          const ActiveLoad &active) const;

    struct InstallPreparation
    {
        bool ok{false};
        bool alreadyInstalled{false};
        QString code;
        QString error;
        QString activeRevision;
        QString generation;
        QString nextGenerationPath;
        QStringList installedLanguages;
        QVariantList changed;
        QVariantMap nextActiveDocument;
        QStringList warnings;
    };
    InstallPreparation prepareInstall(const QString &stagingDirectory,
                                      const QVariantMap &manifest,
                                      const QString &manifestSha256,
                                      const QString &signerKeyId,
                                      const QString &signerFingerprint,
                                      const QVariantMap &policy,
                                      const ActiveLoad &active,
                                      const QString &expectedPolicyRevision,
                                      const QString &expectedActiveRevision,
                                      const QString &auditId,
                                      const TesseractValidator &validator) const;

    struct PublishResult
    {
        bool ok{false};
        QString code;
        QString error;
        QString activeRevision;
        QString generation;
        QStringList warnings;
    };
    PublishResult publishActive(const QVariantMap &nextActiveDocument,
                                const QString &expectedPolicyRevision,
                                const QString &expectedActiveRevision,
                                int maxGenerations) const;

    static bool writeBytesAtomically(const QString &path,
                                     const QByteArray &bytes,
                                     QString *error = nullptr);
    void removeDirectory(const QString &path) const;
    void pruneGenerations(const QString &keepGeneration, int maxGenerations) const;

private:
    QString m_storageDirectory;
};

#endif // OCRLANGUAGEPACKSTORE_H
