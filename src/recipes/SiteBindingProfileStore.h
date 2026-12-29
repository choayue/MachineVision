#ifndef SITEBINDINGPROFILESTORE_H
#define SITEBINDINGPROFILESTORE_H

#include <QJsonObject>
#include <QString>
#include <QVariantList>
#include <QVariantMap>

#include <functional>

// 部署包现场绑定配置档（site-binding-profiles.json）的原子持久化与脱敏视图。
// 与旧的 site-connections.json 完全隔离：配置档只保存描述符声明的非凭据
// site 字段；未知字段、未知描述符与 values 中的未知键按 opaque 原样保留，
// 但不会出现在 QML 返回中。
class SiteBindingProfileStore
{
public:
    using DescriptorLookup = std::function<QVariantMap(const QString &type)>;

    SiteBindingProfileStore() = default;
    explicit SiteBindingProfileStore(const QString &storageDirectory);

    QString storageDirectory() const { return m_storageDirectory; }
    QString filePath() const;

    QVariantMap listProfiles(const DescriptorLookup &lookup) const;
    QVariantMap profileById(const QString &id,
                            const DescriptorLookup &lookup) const;
    QVariantMap saveProfile(const QVariantMap &profile,
                            const QString &expectedRevision,
                            const DescriptorLookup &lookup);
    QVariantMap removeProfile(const QString &id,
                              const QString &expectedRevision);

    // 供整站备份/恢复使用：校验一份配置档文档（schemaVersion + profiles），
    // 不读写磁盘、不接触任何凭据。错误码与读取配置档时一致。
    static QVariantMap validateDocument(const QJsonObject &root);
    // 导出当前磁盘上的配置档文档用于整站备份；文件不存在时 ok=true 且
    // exists=false。损坏或高版本返回 ok=false 且不改写原文件。
    QVariantMap exportDocument() const;

    // 供预览/导入读取原始配置档与修订号；调用方不得把原始值直接暴露给 QML。
    QVariantMap rawProfile(const QString &id) const;

    static QString revisionFor(const QJsonObject &profile);
    static QString resolveProviderId(const QVariantMap &connection,
                                     const QVariantMap &descriptor);
    static QVariantMap publicProfile(const QJsonObject &profile,
                                     const DescriptorLookup &lookup);

private:
    struct Document
    {
        bool ok{false};
        bool exists{false};
        QString error;
        QString code;
        QJsonObject root;
    };

    Document loadDocument() const;
    bool writeDocument(const QJsonObject &root, QString *error) const;

    QString m_storageDirectory;
};

#endif // SITEBINDINGPROFILESTORE_H
