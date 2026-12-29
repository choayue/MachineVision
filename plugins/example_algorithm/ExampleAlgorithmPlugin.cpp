#include "ExampleAlgorithmPlugin.h"

#include "ExampleThresholdAlgorithm.h"

ExampleAlgorithmPlugin::ExampleAlgorithmPlugin(QObject *parent)
    : QObject(parent)
{
}

QVariantMap ExampleAlgorithmPlugin::metadata() const
{
    return {{QStringLiteral("name"), QStringLiteral("Example Algorithm Provider")},
            {QStringLiteral("version"), QStringLiteral("0.1.0")},
            {QStringLiteral("apiVersion"), 1},
            {QStringLiteral("types"), QStringList{QStringLiteral("threshold")}}};
}

QStringList ExampleAlgorithmPlugin::algorithmTypes() const
{
    return {QStringLiteral("threshold")};
}

QVariantMap ExampleAlgorithmPlugin::createAlgorithm(const QString &instanceName,
                                                    const QString &type,
                                                    const QVariantMap &config)
{
    if (type != QStringLiteral("threshold")) {
        m_lastError = QStringLiteral("Unsupported algorithm type: %1").arg(type);
        return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), m_lastError}};
    }
    auto *algorithm = new ExampleThresholdAlgorithm(
        instanceName, config.value(QStringLiteral("threshold"), 128.0).toDouble());
    m_lastError.clear();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("algorithm"), QVariant::fromValue<QObject *>(algorithm)}};
}

void ExampleAlgorithmPlugin::destroyAlgorithm(QObject *algorithm)
{
    delete algorithm;
}
