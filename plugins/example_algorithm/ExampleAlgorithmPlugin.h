#ifndef EXAMPLEALGORITHMPLUGIN_H
#define EXAMPLEALGORITHMPLUGIN_H

#include "plugin_api/AlgorithmPluginApi.h"

#include <QObject>
#include <QtPlugin>

class ExampleAlgorithmPlugin : public QObject, public IAlgorithmProvider
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID MACHINEVISION_ALGORITHM_PROVIDER_IID
                      FILE "example_algorithm.plugin.json")
    Q_INTERFACES(IAlgorithmProvider)

public:
    explicit ExampleAlgorithmPlugin(QObject *parent = nullptr);

    QVariantMap metadata() const override;
    QStringList algorithmTypes() const override;
    QVariantMap createAlgorithm(const QString &instanceName, const QString &type,
                                const QVariantMap &config) override;
    void destroyAlgorithm(QObject *algorithm) override;
    QString lastError() const override { return m_lastError; }

private:
    QString m_lastError;
};

#endif // EXAMPLEALGORITHMPLUGIN_H
