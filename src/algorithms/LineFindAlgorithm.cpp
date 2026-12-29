#include "LineFindAlgorithm.h"

#include "VisionTools.h"

namespace {

QVariantMap effectiveCaliper(const QVariantMap &configured,
                             const QVariantMap &input)
{
    QVariantMap effective = configured;
    const QVariantMap nested = input.value(QStringLiteral("caliper")).toMap();
    for (auto it = nested.cbegin(); it != nested.cend(); ++it)
        effective.insert(it.key(), it.value());

    const QStringList directKeys{
        QStringLiteral("x1"), QStringLiteral("y1"),
        QStringLiteral("x2"), QStringLiteral("y2"), QStringLiteral("width")
    };
    for (const QString &key : directKeys) {
        if (input.contains(key))
            effective.insert(key, input.value(key));
    }
    if (input.contains(QStringLiteral("caliperWidth")))
        effective.insert(QStringLiteral("width"),
                         input.value(QStringLiteral("caliperWidth")));
    return effective;
}

} // namespace

LineFindAlgorithm::LineFindAlgorithm(QObject *parent)
    : AbstractAlgorithm(parent)
{
}

void LineFindAlgorithm::setCaliper(const QVariantMap &caliper)
{
    if (m_caliper == caliper)
        return;
    m_caliper = caliper;
    emit caliperChanged();
}

void LineFindAlgorithm::setGradientThreshold(int threshold)
{
    const int bounded = qBound(1, threshold, 255);
    if (m_gradientThreshold == bounded)
        return;
    m_gradientThreshold = bounded;
    emit gradientThresholdChanged();
}

QVariantMap LineFindAlgorithm::process(const QVariantMap &input)
{
    QString imageError;
    const QImage image = VisionTools::imageFromInput(input, &imageError);
    QVariantMap result;
    if (image.isNull()) {
        result = {{QStringLiteral("ok"), false},
                  {QStringLiteral("error"), imageError}};
    } else {
        const QVariant thresholdValue = input.contains(QStringLiteral("gradientThreshold"))
                ? input.value(QStringLiteral("gradientThreshold"))
                : input.value(QStringLiteral("threshold"), m_gradientThreshold);
        bool thresholdOk = false;
        const int inputThreshold = thresholdValue.toInt(&thresholdOk);
        const int threshold = qBound(1, thresholdOk ? inputThreshold
                                                    : m_gradientThreshold, 255);
        result = VisionTools::findLine(image, effectiveCaliper(m_caliper, input),
                                       threshold);
        result.insert(QStringLiteral("gradientThreshold"), threshold);
    }
    result.insert(QStringLiteral("algorithm"), name());
    result.insert(QStringLiteral("algorithmType"), algorithmType());
    return result;
}
