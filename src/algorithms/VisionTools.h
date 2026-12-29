#ifndef VISIONTOOLS_H
#define VISIONTOOLS_H

#include <QImage>
#include <QPointF>
#include <QVariantMap>
#include <QVector>

// 内置直线/圆查找共享的几何内核：脚本 findLine/findCircle 与 AlgorithmManager
// 的 lineFind/circleFind 都走这一套实现，避免两处结果漂移。
namespace VisionTools {

QVariantMap lineCaliper(double x1, double y1, double x2, double y2, double width);
QVariantMap circleCaliper(double cx, double cy, double innerRadius,
                          double outerRadius, double width);

QVariantMap fitLinePoints(const QVector<QPointF> &points);
QVariantMap fitCirclePoints(const QVector<QPointF> &points);

QVariantMap findLine(const QImage &image, const QVariantMap &caliper,
                     int gradientThreshold = 20);
QVariantMap findCircle(const QImage &image, const QVariantMap &caliper,
                       int gradientThreshold = 20);

QImage imageFromInput(const QVariantMap &input, QString *error = nullptr);

} // namespace VisionTools

#endif // VISIONTOOLS_H
