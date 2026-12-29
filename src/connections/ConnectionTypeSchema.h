#ifndef CONNECTIONTYPESCHEMA_H
#define CONNECTIONTYPESCHEMA_H

#include <QString>
#include <QVariantList>
#include <QVariantMap>

// Declarative connection descriptors shared by the connection manager, recipe
// sanitization and QML. Parameters remain the source of truth; normalization
// fills declared defaults without dropping unknown extension fields.
namespace ConnectionTypeSchema {

QVariantList descriptors(bool industrialEnabled);
QVariantMap descriptor(const QString &type, bool industrialEnabled);
// 校验并补全插件提供的连接描述符。外部类型必须属于 providerId 命名空间，
// 防止覆盖内置类型或与另一个插件发生工厂冲突。未知描述符/字段元数据会保留。
QVariantMap normalizeProviderDescriptor(const QVariantMap &descriptor,
                                        const QString &providerId,
                                        QString *error = nullptr);
QVariantMap normalize(const QVariantMap &descriptor, const QVariantMap &params);
QVariantMap validate(const QVariantMap &descriptor, const QVariantMap &params);
bool fieldIsSecret(const QString &type, const QString &key);
bool fieldIsSite(const QString &type, const QString &key);
QVariantMap fieldDescriptor(const QString &type, const QString &key);

} // namespace ConnectionTypeSchema

#endif // CONNECTIONTYPESCHEMA_H
