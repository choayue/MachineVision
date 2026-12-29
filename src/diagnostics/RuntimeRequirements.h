#ifndef RUNTIMEREQUIREMENTS_H
#define RUNTIMEREQUIREMENTS_H

#include <QStringList>
#include <QVariant>
#include <QVariantList>
#include <QVariantMap>

namespace RuntimeRequirements {

constexpr int kMaxRequirements = 128;

// 校验并规范化配方声明的运行依赖。规范化只调整已知字段和默认值，
// 原始条目中的未知字段、未知 metadata 与未知 kind 均原样保留。
QVariantMap validateDefinitions(const QVariant &rawRequirements);

// 针对目标工位环境评估依赖。runtimeEnvironment 为空表示尚未核验；
// 除人工确认项外，任何机器检查项都不会在缺少环境时自动通过。
QVariantMap evaluate(const QVariant &rawRequirements,
                     const QVariantMap &runtimeEnvironment = {},
                     const QStringList &confirmedIds = {});

} // namespace RuntimeRequirements

#endif // RUNTIMEREQUIREMENTS_H
