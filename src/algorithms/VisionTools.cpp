#include "VisionTools.h"

#include <QColor>
#include <QMetaType>

#include <algorithm>
#include <array>
#include <cmath>

namespace {

QVariantMap errorResult(const QString &error)
{
    return {{QStringLiteral("ok"), false},
            {QStringLiteral("error"), error}};
}

int grayAt(const QImage &image, int x, int y)
{
    if (x < 0 || y < 0 || x >= image.width() || y >= image.height())
        return 0;
    return qGray(image.pixel(x, y));
}

double numberOr(const QVariantMap &values, const QString &key,
                double fallback, bool *valid)
{
    if (!values.contains(key))
        return fallback;
    bool ok = false;
    const double value = values.value(key).toDouble(&ok);
    if (!ok || !std::isfinite(value)) {
        if (valid)
            *valid = false;
        return fallback;
    }
    return value;
}

bool solve3x3(std::array<std::array<double, 4>, 3> matrix,
              std::array<double, 3> *solution)
{
    for (int col = 0; col < 3; ++col) {
        int pivotRow = col;
        for (int row = col + 1; row < 3; ++row) {
            if (std::abs(matrix[row][col]) > std::abs(matrix[pivotRow][col]))
                pivotRow = row;
        }
        double scale = 1.0;
        for (int row = col; row < 3; ++row) {
            for (int column = col; column < 4; ++column)
                scale = std::max(scale, std::abs(matrix[row][column]));
        }
        if (std::abs(matrix[pivotRow][col]) <= 1e-12 * scale)
            return false;
        if (pivotRow != col)
            std::swap(matrix[pivotRow], matrix[col]);

        const double divisor = matrix[col][col];
        for (int column = col; column < 4; ++column)
            matrix[col][column] /= divisor;
        for (int row = 0; row < 3; ++row) {
            if (row == col)
                continue;
            const double factor = matrix[row][col];
            if (std::abs(factor) < 1e-18)
                continue;
            for (int column = col; column < 4; ++column)
                matrix[row][column] -= factor * matrix[col][column];
        }
    }
    for (int row = 0; row < 3; ++row)
        (*solution)[row] = matrix[row][3];
    return true;
}

} // namespace

namespace VisionTools {

QVariantMap lineCaliper(double x1, double y1, double x2, double y2, double width)
{
    if (!std::isfinite(x1) || !std::isfinite(y1)
            || !std::isfinite(x2) || !std::isfinite(y2)
            || !std::isfinite(width) || width <= 0.0) {
        return errorResult(QStringLiteral("直线卡尺参数无效"));
    }
    const double dx = x2 - x1;
    const double dy = y2 - y1;
    const double length = std::hypot(dx, dy);
    const double angle = qRadiansToDegrees(std::atan2(dy, dx));
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("type"), QStringLiteral("lineCaliper")},
            {QStringLiteral("x1"), x1}, {QStringLiteral("y1"), y1},
            {QStringLiteral("x2"), x2}, {QStringLiteral("y2"), y2},
            {QStringLiteral("width"), width},
            {QStringLiteral("length"), length},
            {QStringLiteral("angle"), angle},
            {QStringLiteral("cx"), (x1 + x2) * 0.5},
            {QStringLiteral("cy"), (y1 + y2) * 0.5}};
}

QVariantMap circleCaliper(double cx, double cy, double innerRadius,
                          double outerRadius, double width)
{
    if (!std::isfinite(cx) || !std::isfinite(cy)
            || !std::isfinite(innerRadius) || !std::isfinite(outerRadius)
            || !std::isfinite(width) || innerRadius < 0.0
            || outerRadius <= innerRadius || width <= 0.0) {
        return errorResult(QStringLiteral("圆卡尺参数无效"));
    }
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("type"), QStringLiteral("circleCaliper")},
            {QStringLiteral("cx"), cx}, {QStringLiteral("cy"), cy},
            {QStringLiteral("innerRadius"), innerRadius},
            {QStringLiteral("outerRadius"), outerRadius},
            {QStringLiteral("width"), width}};
}

QVariantMap fitLinePoints(const QVector<QPointF> &points)
{
    if (points.size() < 2)
        return {};

    double sumX = 0.0;
    double sumY = 0.0;
    for (const QPointF &point : points) {
        sumX += point.x();
        sumY += point.y();
    }
    const double count = double(points.size());
    const double cx = sumX / count;
    const double cy = sumY / count;

    double sumXX = 0.0;
    double sumYY = 0.0;
    double sumXY = 0.0;
    for (const QPointF &point : points) {
        const double dx = point.x() - cx;
        const double dy = point.y() - cy;
        sumXX += dx * dx;
        sumYY += dy * dy;
        sumXY += dx * dy;
    }
    if (sumXX + sumYY < 1e-9)
        return {};

    // 正交最小二乘（PCA）：对垂直线与任意倾角的直线都保持相同精度。
    const double angleRad = 0.5 * std::atan2(2.0 * sumXY, sumXX - sumYY);
    const double dirX = std::cos(angleRad);
    const double dirY = std::sin(angleRad);
    double squared = 0.0;
    for (const QPointF &point : points) {
        const double dx = point.x() - cx;
        const double dy = point.y() - cy;
        const double perpendicular = -dx * dirY + dy * dirX;
        squared += perpendicular * perpendicular;
    }
    const double angleDegrees = qRadiansToDegrees(angleRad);
    const double slope = std::abs(dirX) < 1e-9 ? 1e12 : dirY / dirX;
    const double intercept = cy - slope * cx;
    return {{QStringLiteral("slope"), slope},
            {QStringLiteral("intercept"), intercept},
            {QStringLiteral("angle"), angleDegrees},
            {QStringLiteral("cx"), cx}, {QStringLiteral("cy"), cy},
            {QStringLiteral("rms"), std::sqrt(squared / count)},
            {QStringLiteral("edgeCount"), int(points.size())}};
}

QVariantMap fitCirclePoints(const QVector<QPointF> &points)
{
    if (points.size() < 3)
        return {};

    double meanX = 0.0;
    double meanY = 0.0;
    for (const QPointF &point : points) {
        meanX += point.x();
        meanY += point.y();
    }
    const double count = double(points.size());
    meanX /= count;
    meanY /= count;

    double sumU = 0.0;
    double sumV = 0.0;
    double sumUU = 0.0;
    double sumUV = 0.0;
    double sumVV = 0.0;
    double sumUZ = 0.0;
    double sumVZ = 0.0;
    double sumZ = 0.0;
    for (const QPointF &point : points) {
        const double u = point.x() - meanX;
        const double v = point.y() - meanY;
        const double z = u * u + v * v;
        sumU += u;
        sumV += v;
        sumUU += u * u;
        sumUV += u * v;
        sumVV += v * v;
        sumUZ += u * z;
        sumVZ += v * z;
        sumZ += z;
    }

    // 以质心为原点解 Kasa 最小二乘，避免大图像坐标导致法方程病态。
    const std::array<std::array<double, 4>, 3> matrix{{
        {sumUU, sumUV, sumU, sumUZ},
        {sumUV, sumVV, sumV, sumVZ},
        {sumU, sumV, count, sumZ}
    }};
    std::array<double, 3> solution{};
    if (!solve3x3(matrix, &solution))
        return {};

    const double centerOffsetX = solution[0] * 0.5;
    const double centerOffsetY = solution[1] * 0.5;
    const double cx = meanX + centerOffsetX;
    const double cy = meanY + centerOffsetY;
    const double radiusSquared = solution[2]
            + centerOffsetX * centerOffsetX
            + centerOffsetY * centerOffsetY;
    if (!std::isfinite(cx) || !std::isfinite(cy)
            || !std::isfinite(radiusSquared) || radiusSquared <= 1e-9) {
        return {};
    }
    const double radius = std::sqrt(radiusSquared);
    double squared = 0.0;
    for (const QPointF &point : points) {
        const double error = std::hypot(point.x() - cx, point.y() - cy) - radius;
        squared += error * error;
    }
    return {{QStringLiteral("cx"), cx}, {QStringLiteral("cy"), cy},
            {QStringLiteral("radius"), radius},
            {QStringLiteral("rms"), std::sqrt(squared / count)},
            {QStringLiteral("edgeCount"), int(points.size())}};
}

QVariantMap findLine(const QImage &image, const QVariantMap &caliper,
                     int gradientThreshold)
{
    if (image.isNull())
        return errorResult(QStringLiteral("图像为空"));

    bool valid = true;
    const double x1 = numberOr(caliper, QStringLiteral("x1"), 0.0, &valid);
    const double y1 = numberOr(caliper, QStringLiteral("y1"), 0.0, &valid);
    const double x2 = numberOr(caliper, QStringLiteral("x2"), 0.0, &valid);
    const double y2 = numberOr(caliper, QStringLiteral("y2"), 0.0, &valid);
    const double width = qMax(1.0, numberOr(caliper, QStringLiteral("width"),
                                             0.0, &valid));
    if (!valid)
        return errorResult(QStringLiteral("直线卡尺参数无效"));

    const double dx = x2 - x1;
    const double dy = y2 - y1;
    const double length = std::hypot(dx, dy);
    if (length < 2.0)
        return errorResult(QStringLiteral("直线卡尺长度无效"));

    const double normalX = -dy / length;
    const double normalY = dx / length;
    const int samples = qBound(8, qRound(length), 256);
    const int threshold = qBound(1, gradientThreshold, 255);
    const int stripSteps = qMax(2, qRound(width));
    QVector<QPointF> edgePoints;
    edgePoints.reserve(samples);

    for (int i = 0; i < samples; ++i) {
        const double t = samples == 1 ? 0.0 : double(i) / double(samples - 1);
        const double baseX = x1 + dx * t;
        const double baseY = y1 + dy * t;
        bool havePrevious = false;
        int previousGray = 0;
        double previousOffset = 0.0;
        int bestGradient = 0;
        double bestOffset = 0.0;

        for (int step = 0; step <= stripSteps; ++step) {
            const double offset = -width * 0.5
                    + width * double(step) / double(stripSteps);
            const int px = qRound(baseX + normalX * offset);
            const int py = qRound(baseY + normalY * offset);
            if (px < 0 || py < 0 || px >= image.width() || py >= image.height()) {
                havePrevious = false;
                continue;
            }
            const int gray = grayAt(image, px, py);
            if (havePrevious) {
                const int gradient = std::abs(gray - previousGray);
                if (gradient > bestGradient) {
                    bestGradient = gradient;
                    bestOffset = (previousOffset + offset) * 0.5;
                }
            }
            previousGray = gray;
            previousOffset = offset;
            havePrevious = true;
        }
        if (bestGradient >= threshold) {
            edgePoints.append(QPointF(baseX + normalX * bestOffset,
                                      baseY + normalY * bestOffset));
        }
    }

    const int minimumEdges = qMax(2, samples / 5);
    if (edgePoints.size() < minimumEdges) {
        return errorResult(
            QStringLiteral("直线卡尺未找到有效边缘（%1 个边缘点，至少需要 %2 个）")
                .arg(edgePoints.size()).arg(minimumEdges));
    }
    QVariantMap fit = fitLinePoints(edgePoints);
    if (fit.isEmpty())
        return errorResult(QStringLiteral("直线卡尺边缘点退化，无法拟合直线"));
    fit.insert(QStringLiteral("ok"), true);
    fit.insert(QStringLiteral("type"), QStringLiteral("line"));
    return fit;
}

QVariantMap findCircle(const QImage &image, const QVariantMap &caliper,
                       int gradientThreshold)
{
    if (image.isNull())
        return errorResult(QStringLiteral("图像为空"));

    bool valid = true;
    const double cx = numberOr(caliper, QStringLiteral("cx"), 0.0, &valid);
    const double cy = numberOr(caliper, QStringLiteral("cy"), 0.0, &valid);
    const double inner = qMax(0.0, numberOr(caliper, QStringLiteral("innerRadius"),
                                             0.0, &valid));
    const double outer = numberOr(caliper, QStringLiteral("outerRadius"),
                                  0.0, &valid);
    if (!valid || outer <= inner + 1.0)
        return errorResult(QStringLiteral("圆卡尺内外半径无效"));

    const int startRadius = qMax(0, int(std::ceil(inner)));
    const int endRadius = int(std::floor(outer));
    if (endRadius <= startRadius)
        return errorResult(QStringLiteral("圆卡尺扫描范围无效"));

    const int threshold = qBound(1, gradientThreshold, 255);
    QVector<QPointF> edgePoints;
    edgePoints.reserve(180);
    int validRayCount = 0;

    for (int deg = 0; deg < 360; deg += 2) {
        const double angle = qDegreesToRadians(double(deg));
        const double directionX = std::cos(angle);
        const double directionY = std::sin(angle);
        bool havePrevious = false;
        int previousGray = 0;
        int previousRadius = 0;
        int firstValidRadius = -1;
        int lastValidRadius = -1;
        int bestGradient = 0;
        double bestRadius = 0.0;

        for (int radius = startRadius; radius <= endRadius; ++radius) {
            const int px = qRound(cx + directionX * double(radius));
            const int py = qRound(cy + directionY * double(radius));
            if (px < 0 || py < 0 || px >= image.width() || py >= image.height()) {
                havePrevious = false;
                continue;
            }
            if (firstValidRadius < 0)
                firstValidRadius = radius;
            lastValidRadius = radius;
            const int gray = grayAt(image, px, py);
            if (havePrevious) {
                const int gradient = std::abs(gray - previousGray);
                if (gradient > bestGradient) {
                    bestGradient = gradient;
                    bestRadius = (double(previousRadius) + double(radius)) * 0.5;
                }
            }
            previousGray = gray;
            previousRadius = radius;
            havePrevious = true;
        }

        if (firstValidRadius < 0 || lastValidRadius <= firstValidRadius)
            continue;
        ++validRayCount;
        if (bestGradient >= threshold) {
            edgePoints.append(QPointF(cx + directionX * bestRadius,
                                      cy + directionY * bestRadius));
        }
    }

    const int minimumEdges = qMax(6, validRayCount / 5);
    if (validRayCount == 0 || edgePoints.size() < minimumEdges) {
        return errorResult(
            QStringLiteral("圆卡尺未找到有效边缘（%1 个边缘点，至少需要 %2 个）")
                .arg(edgePoints.size()).arg(minimumEdges));
    }
    QVariantMap fit = fitCirclePoints(edgePoints);
    if (fit.isEmpty())
        return errorResult(QStringLiteral("圆卡尺边缘点退化，无法拟合圆"));
    fit.insert(QStringLiteral("ok"), true);
    fit.insert(QStringLiteral("type"), QStringLiteral("circle"));
    return fit;
}

QImage imageFromInput(const QVariantMap &input, QString *error)
{
    const QVariant imageValue = input.value(QStringLiteral("image"));
    if (imageValue.isValid()) {
        if (imageValue.metaType().id() == qMetaTypeId<QImage>()) {
            const QImage image = imageValue.value<QImage>();
            if (!image.isNull())
                return image;
            if (error)
                *error = QStringLiteral("输入图像为空");
            return {};
        }
        if (imageValue.metaType().id() == QMetaType::QString) {
            const QImage image(imageValue.toString());
            if (!image.isNull())
                return image;
            if (error)
                *error = QStringLiteral("无法读取图像：%1")
                        .arg(imageValue.toString());
            return {};
        }
    }
    const QString path = input.value(QStringLiteral("imagePath")).toString();
    if (!path.isEmpty()) {
        const QImage image(path);
        if (!image.isNull())
            return image;
        if (error)
            *error = QStringLiteral("无法读取图像：%1").arg(path);
        return {};
    }
    if (error)
        *error = QStringLiteral("缺少输入图像");
    return {};
}

} // namespace VisionTools
