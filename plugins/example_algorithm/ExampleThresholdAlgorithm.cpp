#include "ExampleThresholdAlgorithm.h"

#include <QImage>

ExampleThresholdAlgorithm::ExampleThresholdAlgorithm(const QString &name,
                                                     double threshold,
                                                     QObject *parent)
    : QObject(parent)
    , m_name(name)
    , m_threshold(threshold)
{
}

void ExampleThresholdAlgorithm::setName(const QString &name)
{
    if (m_name == name)
        return;
    m_name = name;
    emit nameChanged();
}

void ExampleThresholdAlgorithm::setThreshold(double threshold)
{
    if (qFuzzyCompare(m_threshold, threshold))
        return;
    m_threshold = threshold;
    emit thresholdChanged();
}

QVariantMap ExampleThresholdAlgorithm::process(const QVariantMap &input)
{
    const QVariant imageValue = input.value(QStringLiteral("image"));
    if (imageValue.metaType().id() == qMetaTypeId<QImage>()) {
        const QImage source = imageValue.value<QImage>();
        if (source.isNull()) {
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), QStringLiteral("image is null")}};
        }
        const QImage image = source.convertToFormat(QImage::Format_Grayscale8);
        const QVariantMap roi = input.value(QStringLiteral("roi")).toMap();
        QRect rect(roi.value(QStringLiteral("x"), 0).toInt(),
                   roi.value(QStringLiteral("y"), 0).toInt(),
                   roi.value(QStringLiteral("width"), image.width()).toInt(),
                   roi.value(QStringLiteral("height"), image.height()).toInt());
        rect = rect.intersected(image.rect());
        if (rect.isEmpty()) {
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), QStringLiteral("roi is empty")}};
        }

        qint64 sum = 0;
        qint64 foreground = 0;
        int minimum = 255;
        int maximum = 0;
        for (int y = rect.top(); y <= rect.bottom(); ++y) {
            const uchar *line = image.constScanLine(y);
            for (int x = rect.left(); x <= rect.right(); ++x) {
                const int gray = line[x];
                sum += gray;
                foreground += gray >= m_threshold ? 1 : 0;
                minimum = qMin(minimum, gray);
                maximum = qMax(maximum, gray);
            }
        }
        const qint64 count = qint64(rect.width()) * rect.height();
        return {{QStringLiteral("ok"), true},
                {QStringLiteral("threshold"), m_threshold},
                {QStringLiteral("pixelCount"), count},
                {QStringLiteral("foregroundCount"), foreground},
                {QStringLiteral("foregroundRatio"), double(foreground) / double(count)},
                {QStringLiteral("mean"), double(sum) / double(count)},
                {QStringLiteral("min"), minimum},
                {QStringLiteral("max"), maximum},
                {QStringLiteral("roi"), QVariantMap{{QStringLiteral("x"), rect.x()},
                                                    {QStringLiteral("y"), rect.y()},
                                                    {QStringLiteral("width"), rect.width()},
                                                    {QStringLiteral("height"), rect.height()}}}};
    }

    bool hasValue = false;
    const double value = input.value(QStringLiteral("value")).toDouble(&hasValue);
    if (!hasValue) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("input.value is required")}};
    }
    const bool ok = value >= m_threshold;
    return {{QStringLiteral("ok"), ok},
            {QStringLiteral("value"), value},
            {QStringLiteral("threshold"), m_threshold},
            {QStringLiteral("verdict"), ok ? QStringLiteral("OK") : QStringLiteral("NG")}};
}
