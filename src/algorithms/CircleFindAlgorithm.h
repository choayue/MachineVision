#ifndef CIRCLEFINDALGORITHM_H
#define CIRCLEFINDALGORITHM_H

#include "AbstractAlgorithm.h"

class CircleFindAlgorithm : public AbstractAlgorithm
{
    Q_OBJECT
    Q_PROPERTY(QVariantMap caliper READ caliper WRITE setCaliper NOTIFY caliperChanged)
    Q_PROPERTY(int gradientThreshold READ gradientThreshold WRITE setGradientThreshold
               NOTIFY gradientThresholdChanged)

public:
    explicit CircleFindAlgorithm(QObject *parent = nullptr);

    QString algorithmType() const override { return QStringLiteral("circleFind"); }

    QVariantMap caliper() const { return m_caliper; }
    void setCaliper(const QVariantMap &caliper);
    int gradientThreshold() const { return m_gradientThreshold; }
    void setGradientThreshold(int threshold);

    QVariantMap process(const QVariantMap &input) override;

signals:
    void caliperChanged();
    void gradientThresholdChanged();

private:
    QVariantMap m_caliper;
    int m_gradientThreshold{20};
};

#endif // CIRCLEFINDALGORITHM_H
