#ifndef IALGORITHMPROVIDER_H
#define IALGORITHMPROVIDER_H

#include <QObject>
#include <QStringList>
#include <QVariantMap>

// Stable application-level interface for algorithm provider plugins.
// Returned algorithms are QObjects with these members:
// properties: name, algorithmType; method: process(QVariantMap)
class IAlgorithmProvider
{
public:
    virtual ~IAlgorithmProvider() = default;

    virtual QVariantMap metadata() const = 0;
    virtual QStringList algorithmTypes() const = 0;
    virtual QVariantMap createAlgorithm(const QString &instanceName,
                                        const QString &type,
                                        const QVariantMap &config) = 0;
    virtual void destroyAlgorithm(QObject *algorithm) = 0;
    virtual QString lastError() const { return {}; }
};

#define MACHINEVISION_ALGORITHM_PROVIDER_IID \
    "com.lcy.machinevision.IAlgorithmProvider/1.0"

#endif // IALGORITHMPROVIDER_H
