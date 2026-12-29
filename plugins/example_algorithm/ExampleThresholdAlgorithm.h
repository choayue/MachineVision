#ifndef EXAMPLETHRESHOLDALGORITHM_H
#define EXAMPLETHRESHOLDALGORITHM_H

#include <QObject>
#include <QVariantMap>

class ExampleThresholdAlgorithm : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString name READ name WRITE setName NOTIFY nameChanged)
    Q_PROPERTY(QString algorithmType READ algorithmType CONSTANT)
    Q_PROPERTY(double threshold READ threshold WRITE setThreshold NOTIFY thresholdChanged)

public:
    explicit ExampleThresholdAlgorithm(const QString &name, double threshold,
                                       QObject *parent = nullptr);

    QString name() const { return m_name; }
    void setName(const QString &name);
    QString algorithmType() const { return QStringLiteral("threshold"); }
    double threshold() const { return m_threshold; }
    void setThreshold(double threshold);

    Q_INVOKABLE QVariantMap process(const QVariantMap &input);

signals:
    void nameChanged();
    void thresholdChanged();

private:
    QString m_name;
    double m_threshold{128.0};
};

#endif // EXAMPLETHRESHOLDALGORITHM_H
