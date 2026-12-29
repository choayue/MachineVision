#include "CalibrationManager.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJSEngine>
#include <QJSValue>
#include <QQueue>
#include <QSaveFile>
#include <QUuid>
#include <QFutureWatcher>
#include <QtConcurrent/QtConcurrentRun>

#include <algorithm>
#include <cmath>
#include <utility>
#include <vector>

namespace {
constexpr double kPi = 3.14159265358979323846;
QString baseDirectory()
{
    const QString overridePath = qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
    if (!overridePath.isEmpty())
        return QDir(overridePath).absolutePath();
    return QDir::cleanPath(QCoreApplication::applicationDirPath() + QStringLiteral("/../../.."));
}

struct CalibrationPoint {
    double px = 0.0;
    double py = 0.0;
    double mx = 0.0;
    double my = 0.0;
    double mr = 0.0;
};

bool solveLinearSystem(std::vector<std::vector<double>> matrix,
                       std::vector<double> rhs, std::vector<double> *solution)
{
    const int n = int(matrix.size());
    if (n == 0 || int(rhs.size()) != n || solution == nullptr)
        return false;
    for (int col = 0; col < n; ++col) {
        int pivot = col;
        for (int row = col + 1; row < n; ++row) {
            if (std::abs(matrix[row][col]) > std::abs(matrix[pivot][col]))
                pivot = row;
        }
        if (std::abs(matrix[pivot][col]) < 1e-12)
            return false;
        std::swap(matrix[pivot], matrix[col]);
        std::swap(rhs[pivot], rhs[col]);
        const double divisor = matrix[col][col];
        for (int j = col; j < n; ++j)
            matrix[col][j] /= divisor;
        rhs[col] /= divisor;
        for (int row = 0; row < n; ++row) {
            if (row == col)
                continue;
            const double factor = matrix[row][col];
            if (std::abs(factor) < 1e-18)
                continue;
            for (int j = col; j < n; ++j)
                matrix[row][j] -= factor * matrix[col][j];
            rhs[row] -= factor * rhs[col];
        }
    }
    *solution = rhs;
    return true;
}

bool solveLeastSquares(const std::vector<std::vector<double>> &rows,
                       const std::vector<double> &rhs, int unknowns,
                       std::vector<double> *solution)
{
    std::vector<std::vector<double>> normal(unknowns,
                                            std::vector<double>(unknowns, 0.0));
    std::vector<double> target(unknowns, 0.0);
    for (int r = 0; r < int(rows.size()); ++r) {
        for (int i = 0; i < unknowns; ++i) {
            target[i] += rows[r][i] * rhs[r];
            for (int j = 0; j < unknowns; ++j)
                normal[i][j] += rows[r][i] * rows[r][j];
        }
    }
    return solveLinearSystem(normal, target, solution);
}

std::vector<CalibrationPoint> readPoints(const QVariantList &points)
{
    std::vector<CalibrationPoint> result;
    result.reserve(size_t(points.size()));
    for (const QVariant &value : points) {
        const QVariantMap map = value.toMap();
        CalibrationPoint point;
        point.px = map.value(QStringLiteral("pixelX"),
                             map.value(QStringLiteral("px"))).toDouble();
        point.py = map.value(QStringLiteral("pixelY"),
                             map.value(QStringLiteral("py"))).toDouble();
        point.mx = map.value(QStringLiteral("machineX"),
                             map.value(QStringLiteral("mx"))).toDouble();
        point.my = map.value(QStringLiteral("machineY"),
                             map.value(QStringLiteral("my"))).toDouble();
        point.mr = map.value(QStringLiteral("machineR"),
                             map.value(QStringLiteral("r"))).toDouble();
        if (std::isfinite(point.px) && std::isfinite(point.py)
                && std::isfinite(point.mx) && std::isfinite(point.my))
            result.push_back(point);
    }
    return result;
}

QString modelTypeFor(int pointCount)
{
    if (pointCount == 2)
        return QStringLiteral("similarity");
    return pointCount >= 4 ? QStringLiteral("homography") : QStringLiteral("affine");
}

bool fitSimilarity(const std::vector<CalibrationPoint> &points,
                   std::vector<double> *coefficients)
{
    // u = a*x - b*y + tx, v = b*x + a*y + ty
    std::vector<std::vector<double>> rows;
    std::vector<double> rhs;
    for (const CalibrationPoint &p : points) {
        rows.push_back({p.px, -p.py, 1.0, 0.0});
        rhs.push_back(p.mx);
        rows.push_back({p.py, p.px, 0.0, 1.0});
        rhs.push_back(p.my);
    }
    std::vector<double> solved;
    if (!solveLeastSquares(rows, rhs, 4, &solved))
        return false;
    const double a = solved[0];
    const double b = solved[1];
    *coefficients = {a, -b, solved[2], b, a, solved[3], 0.0, 0.0};
    return true;
}

bool fitAffine(const std::vector<CalibrationPoint> &points, std::vector<double> *coefficients)
{
    std::vector<std::vector<double>> rows;
    std::vector<double> rhsX;
    std::vector<double> rhsY;
    for (const CalibrationPoint &point : points) {
        rows.push_back({point.px, point.py, 1.0});
        rhsX.push_back(point.mx);
        rhsY.push_back(point.my);
    }
    std::vector<double> cx;
    std::vector<double> cy;
    if (!solveLeastSquares(rows, rhsX, 3, &cx)
            || !solveLeastSquares(rows, rhsY, 3, &cy))
        return false;
    *coefficients = {cx[0], cx[1], cx[2], cy[0], cy[1], cy[2], 0.0, 0.0};
    return true;
}

bool fitHomography(const std::vector<CalibrationPoint> &points, std::vector<double> *coefficients)
{
    std::vector<std::vector<double>> rows;
    std::vector<double> rhs;
    for (const CalibrationPoint &p : points) {
        rows.push_back({p.px, p.py, 1.0, 0.0, 0.0, 0.0,
                        -p.px * p.mx, -p.py * p.mx});
        rhs.push_back(p.mx);
        rows.push_back({0.0, 0.0, 0.0, p.px, p.py, 1.0,
                        -p.px * p.my, -p.py * p.my});
        rhs.push_back(p.my);
    }
    return solveLeastSquares(rows, rhs, 8, coefficients);
}

bool fitRotation(const std::vector<CalibrationPoint> &points,
                 std::vector<double> *coefficients)
{
    // 经验旋转模型：u/v = f(px, py, sinR, cosR, 1)，用于带 R 轴的 12 点标定。
    std::vector<std::vector<double>> rowsX;
    std::vector<double> rhsX;
    std::vector<std::vector<double>> rowsY;
    std::vector<double> rhsY;
    for (const CalibrationPoint &p : points) {
        const double radians = p.mr * kPi / 180.0;
        const double sr = std::sin(radians);
        const double cr = std::cos(radians);
        rowsX.push_back({p.px, p.py, sr, cr, 1.0});
        rhsX.push_back(p.mx);
        rowsY.push_back({p.px, p.py, sr, cr, 1.0});
        rhsY.push_back(p.my);
    }
    std::vector<double> cx;
    std::vector<double> cy;
    if (!solveLeastSquares(rowsX, rhsX, 5, &cx)
            || !solveLeastSquares(rowsY, rhsY, 5, &cy))
        return false;
    *coefficients = {cx[0], cx[1], cx[2], cx[3], cx[4],
                     cy[0], cy[1], cy[2], cy[3], cy[4]};
    return true;
}

QVariantList coefficientsToVariant(const std::vector<double> &coefficients)
{
    QVariantList result;
    for (double value : coefficients)
        result.append(value);
    return result;
}

std::vector<double> coefficientsFromVariant(const QVariantList &values)
{
    std::vector<double> result;
    for (const QVariant &value : values)
        result.push_back(value.toDouble());
    return result;
}

bool mapPoint(const std::vector<double> &h, double px, double py,
              double *mx, double *my)
{
    if (h.size() != 8 || mx == nullptr || my == nullptr)
        return false;
    const double denominator = h[6] * px + h[7] * py + 1.0;
    if (std::abs(denominator) < 1e-12)
        return false;
    *mx = (h[0] * px + h[1] * py + h[2]) / denominator;
    *my = (h[3] * px + h[4] * py + h[5]) / denominator;
    return std::isfinite(*mx) && std::isfinite(*my);
}

bool mapRotationPoint(const std::vector<double> &c, double px, double py,
                      double angleDegrees, double *mx, double *my)
{
    if (c.size() != 10 || mx == nullptr || my == nullptr)
        return false;
    const double radians = angleDegrees * kPi / 180.0;
    const double sr = std::sin(radians);
    const double cr = std::cos(radians);
    *mx = c[0] * px + c[1] * py + c[2] * sr + c[3] * cr + c[4];
    *my = c[5] * px + c[6] * py + c[7] * sr + c[8] * cr + c[9];
    return std::isfinite(*mx) && std::isfinite(*my);
}

QVariantMap normalizedProfile(const QVariantMap &source)
{
    QVariantMap profile = source;
    profile.insert(QStringLiteral("name"),
                   source.value(QStringLiteral("name")).toString().trimmed());
    profile.insert(QStringLiteral("cameraName"),
                   source.value(QStringLiteral("cameraName")).toString().trimmed());
    profile.insert(QStringLiteral("modelType"),
                   source.value(QStringLiteral("modelType"), QStringLiteral("homography")).toString());
    return profile;
}

QString sha256Text(const QByteArray &data)
{
    return QString::fromLatin1(
        QCryptographicHash::hash(data, QCryptographicHash::Sha256).toHex());
}

QVariantMap normalizedDeviceState(const QVariantMap &source,
                                  const QString &fallbackCamera = {},
                                  int fallbackWidth = 0,
                                  int fallbackHeight = 0)
{
    QVariantMap state;
    const QString cameraName = source.value(QStringLiteral("cameraName"))
            .toString().trimmed();
    state.insert(QStringLiteral("cameraName"),
                 cameraName.isEmpty() ? fallbackCamera.trimmed() : cameraName);
    const int width = source.value(QStringLiteral("imageWidth"), fallbackWidth).toInt();
    const int height = source.value(QStringLiteral("imageHeight"), fallbackHeight).toInt();
    state.insert(QStringLiteral("imageWidth"), qMax(0, width));
    state.insert(QStringLiteral("imageHeight"), qMax(0, height));

    const QVariantMap roi = source.value(QStringLiteral("roi")).toMap();
    if (!roi.isEmpty()) {
        state.insert(QStringLiteral("roi"), QVariantMap{
            {QStringLiteral("x"), roi.value(QStringLiteral("x")).toDouble()},
            {QStringLiteral("y"), roi.value(QStringLiteral("y")).toDouble()},
            {QStringLiteral("width"), roi.value(QStringLiteral("width")).toDouble()},
            {QStringLiteral("height"), roi.value(QStringLiteral("height")).toDouble()}
        });
    }
    const QString deviceId = source.value(QStringLiteral("deviceId")).toString().trimmed();
    if (!deviceId.isEmpty())
        state.insert(QStringLiteral("deviceId"), deviceId);
    const QString serialNumber =
            source.value(QStringLiteral("serialNumber")).toString().trimmed();
    if (!serialNumber.isEmpty())
        state.insert(QStringLiteral("serialNumber"), serialNumber);
    return state;
}

QString deviceFingerprintForState(const QVariantMap &state)
{
    return sha256Text(QJsonDocument::fromVariant(state).toJson(QJsonDocument::Compact));
}

QString profileVersionFingerprint(const QString &profileId, int version,
                                  const QString &deviceFingerprint)
{
    return profileId + QLatin1Char('@') + QString::number(version)
            + QLatin1Char('#') + deviceFingerprint;
}

void ensureProfileIdentity(QVariantMap *profile)
{
    if (!profile)
        return;
    const QString name = profile->value(QStringLiteral("name")).toString();
    const QString cameraName = profile->value(QStringLiteral("cameraName")).toString();
    QString profileId = profile->value(QStringLiteral("profileId")).toString().trimmed();
    if (profileId.isEmpty()) {
        profileId = QStringLiteral("cal-%1").arg(
            sha256Text((cameraName + QLatin1Char('\n') + name).toUtf8()).left(16));
        profile->insert(QStringLiteral("profileId"), profileId);
    }
    int version = profile->value(QStringLiteral("version")).toInt();
    if (version <= 0) {
        version = 1;
        profile->insert(QStringLiteral("version"), version);
    }
    if (!profile->contains(QStringLiteral("verificationStatus"))
            || profile->value(QStringLiteral("verificationStatus")).toString().isEmpty()) {
        profile->insert(QStringLiteral("verificationStatus"),
                        QStringLiteral("unverified"));
    }
    const QVariantMap deviceState = normalizedDeviceState(
        profile->value(QStringLiteral("deviceState")).toMap(),
        cameraName,
        profile->value(QStringLiteral("imageWidth")).toInt(),
        profile->value(QStringLiteral("imageHeight")).toInt());
    profile->insert(QStringLiteral("deviceState"), deviceState);
    profile->insert(QStringLiteral("deviceFingerprint"),
                    deviceFingerprintForState(deviceState));
    profile->insert(QStringLiteral("calibrationVersion"),
                    profileVersionFingerprint(
                        profileId, version,
                        deviceFingerprintForState(deviceState)));
}

constexpr int kMappingCoefficientCount = 8;

QString normalizedImageKey(const QString &imagePath)
{
    const QString trimmed = imagePath.trimmed();
    if (trimmed.isEmpty())
        return {};
    return QDir::cleanPath(trimmed);
}

bool isNumericVariant(const QVariant &value)
{
    switch (value.metaType().id()) {
    case QMetaType::Double:
    case QMetaType::Float:
    case QMetaType::Int:
    case QMetaType::UInt:
    case QMetaType::LongLong:
    case QMetaType::ULongLong:
        return true;
    default:
        return false;
    }
}

bool validateMappingCoefficients(const QVariantList &values, QVariantList *normalized,
                                 QString *error)
{
    if (values.size() != kMappingCoefficientCount) {
        if (error != nullptr)
            *error = QStringLiteral("映射标定系数无效：需要 8 个有限数值");
        return false;
    }
    QVariantList result;
    result.reserve(kMappingCoefficientCount);
    for (const QVariant &value : values) {
        if (!isNumericVariant(value)) {
            if (error != nullptr)
                *error = QStringLiteral("映射标定系数无效：需要 8 个有限数值");
            return false;
        }
        const double number = value.toDouble();
        if (!std::isfinite(number)) {
            if (error != nullptr)
                *error = QStringLiteral("映射标定系数无效：需要 8 个有限数值");
            return false;
        }
        result.append(number);
    }
    if (normalized != nullptr)
        *normalized = result;
    return true;
}

struct MappingCalibrationFile {
    bool ok = false;
    QString error;
    QString name;
    QString modelType;
    QVariantList coefficients;
};

MappingCalibrationFile readMappingCalibrationFile(const QString &filePath)
{
    MappingCalibrationFile result;
    if (filePath.trimmed().isEmpty()) {
        result.error = QStringLiteral("标定文件路径为空");
        return result;
    }
    const QFileInfo info(filePath);
    if (!info.exists()) {
        result.error = QStringLiteral("标定文件不存在：%1").arg(filePath);
        return result;
    }
    if (!info.isFile()) {
        result.error = QStringLiteral("标定文件路径不是文件：%1").arg(filePath);
        return result;
    }
    QFile file(info.absoluteFilePath());
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        result.error = QStringLiteral("无法读取标定文件：%1").arg(filePath);
        return result;
    }
    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        result.error = QStringLiteral("标定文件 JSON 解析失败：%1")
                .arg(parseError.error != QJsonParseError::NoError
                     ? parseError.errorString() : QStringLiteral("根节点必须为对象"));
        return result;
    }

    const QJsonObject root = document.object();
    const QString fallbackName = info.completeBaseName().isEmpty()
            ? info.fileName() : info.completeBaseName();
    auto parseMappingObject = [&fallbackName](const QJsonObject &object,
                                              MappingCalibrationFile *parsed) -> bool {
        const QVariantMap map = object.toVariantMap();
        const QString type = map.value(QStringLiteral("calibrationType")).toString().trimmed();
        if (type != QStringLiteral("mapping")) {
            parsed->error = QStringLiteral("所选标定不是映射标定：calibrationType 必须为 mapping");
            return false;
        }
        QVariantList normalized;
        QString coefficientError;
        if (!validateMappingCoefficients(
                    map.value(QStringLiteral("coefficients")).toList(),
                    &normalized, &coefficientError)) {
            parsed->error = coefficientError;
            return false;
        }
        parsed->ok = true;
        parsed->name = map.value(QStringLiteral("name")).toString().trimmed();
        if (parsed->name.isEmpty())
            parsed->name = fallbackName;
        if (parsed->name.isEmpty())
            parsed->name = QStringLiteral("mapping");
        parsed->modelType = map.value(QStringLiteral("modelType")).toString().trimmed();
        if (parsed->modelType.isEmpty())
            parsed->modelType = QStringLiteral("homography");
        parsed->coefficients = normalized;
        return true;
    };

    if (root.contains(QStringLiteral("profiles"))) {
        if (!root.value(QStringLiteral("profiles")).isArray()) {
            result.error = QStringLiteral("标定文件格式无效：profiles 必须为数组");
            return result;
        }
        const QJsonArray profiles = root.value(QStringLiteral("profiles")).toArray();
        bool sawMappingCandidate = false;
        QString mappingError;
        for (const QJsonValue &value : profiles) {
            if (!value.isObject())
                continue;
            const QJsonObject candidateObject = value.toObject();
            if (candidateObject.value(QStringLiteral("calibrationType")).toString().trimmed()
                    != QStringLiteral("mapping"))
                continue;
            sawMappingCandidate = true;
            MappingCalibrationFile candidate;
            if (parseMappingObject(candidateObject, &candidate))
                return candidate;
            if (mappingError.isEmpty())
                mappingError = candidate.error;
        }
        result.error = sawMappingCandidate
                ? mappingError
                : QStringLiteral("标定文件不包含映射标定：calibrationType 必须为 mapping");
        return result;
    }

    const QString directType = root.value(QStringLiteral("calibrationType")).toString().trimmed();
    if (directType != QStringLiteral("mapping")) {
        result.error = directType.isEmpty()
                ? QStringLiteral("标定文件缺少 calibrationType：需要 mapping")
                : QStringLiteral("标定文件不是映射标定：calibrationType 必须为 mapping");
        return result;
    }
    MappingCalibrationFile direct;
    if (!parseMappingObject(root, &direct))
        return direct;
    return direct;
}

QVariantMap sanitizedImageMappings(const QVariantMap &input)
{
    QVariantMap result;
    for (auto it = input.cbegin(); it != input.cend(); ++it) {
        const QString key = normalizedImageKey(it.key());
        if (key.isEmpty())
            continue;
        const QVariantMap source = it.value().toMap();
        const QString selectionSource = source.value(QStringLiteral("source")).toString();
        if (source.isEmpty()
                || (selectionSource != QStringLiteral("profile")
                    && selectionSource != QStringLiteral("file")))
            continue;
        QVariantMap clean;
        clean.insert(QStringLiteral("enabled"),
                     source.value(QStringLiteral("enabled")).toBool());
        clean.insert(QStringLiteral("source"), selectionSource);
        if (selectionSource == QStringLiteral("profile")) {
            clean.insert(QStringLiteral("profileName"),
                         source.value(QStringLiteral("profileName")).toString().trimmed());
        } else {
            clean.insert(QStringLiteral("filePath"),
                         source.value(QStringLiteral("filePath")).toString());
            clean.insert(QStringLiteral("fileName"),
                         source.value(QStringLiteral("fileName")).toString());
            clean.insert(QStringLiteral("mappingName"),
                         source.value(QStringLiteral("mappingName")).toString());
            clean.insert(QStringLiteral("modelType"),
                         source.value(QStringLiteral("modelType")).toString());
        }
        result.insert(key, clean);
    }
    return result;
}
} // namespace

CalibrationImageApi::CalibrationImageApi(const QImage &image, QObject *parent)
    : QObject(parent)
    , m_image(image.convertToFormat(QImage::Format_Grayscale8))
{
}

int CalibrationImageApi::gray(int x, int y) const
{
    if (x < 0 || y < 0 || x >= m_image.width() || y >= m_image.height())
        return 0;
    return int(m_image.constScanLine(y)[x]);
}

QVariantList CalibrationImageApi::findBlobs(int threshold, int minArea, int maxArea,
                                            bool invert) const
{
    const int width = m_image.width();
    const int height = m_image.height();
    if (width <= 0 || height <= 0)
        return {};
    QVector<int> labels(width * height, -1);
    QQueue<QPoint> queue;
    QVariantList blobs;
    const int safeMin = std::max(1, minArea);
    const int safeMax = std::max(safeMin, maxArea);
    for (int y = 0; y < height; ++y) {
        const uchar *line = m_image.constScanLine(y);
        for (int x = 0; x < width; ++x) {
            const int index = y * width + x;
            if (labels[index] >= 0)
                continue;
            const int value = int(line[x]);
            const bool foreground = invert ? value >= threshold : value < threshold;
            if (!foreground) {
                labels[index] = 0;
                continue;
            }
            labels[index] = 1;
            queue.enqueue(QPoint(x, y));
            qint64 area = 0;
            qint64 sumX = 0;
            qint64 sumY = 0;
            int minX = x;
            int maxX = x;
            int minY = y;
            int maxY = y;
            while (!queue.isEmpty()) {
                const QPoint point = queue.dequeue();
                ++area;
                sumX += point.x();
                sumY += point.y();
                minX = std::min(minX, point.x());
                maxX = std::max(maxX, point.x());
                minY = std::min(minY, point.y());
                maxY = std::max(maxY, point.y());
                const int dx[] = {-1, 1, 0, 0};
                const int dy[] = {0, 0, -1, 1};
                for (int k = 0; k < 4; ++k) {
                    const int nx = point.x() + dx[k];
                    const int ny = point.y() + dy[k];
                    if (nx < 0 || ny < 0 || nx >= width || ny >= height)
                        continue;
                    const int next = ny * width + nx;
                    if (labels[next] >= 0)
                        continue;
                    const int nextValue = int(m_image.constScanLine(ny)[nx]);
                    const bool nextForeground = invert ? nextValue >= threshold
                                                       : nextValue < threshold;
                    if (!nextForeground) {
                        labels[next] = 0;
                        continue;
                    }
                    labels[next] = 1;
                    queue.enqueue(QPoint(nx, ny));
                }
            }
            if (area >= safeMin && area <= safeMax) {
                blobs.append(QVariantMap{
                    {QStringLiteral("id"), QStringLiteral("F%1").arg(blobs.size() + 1)},
                    {QStringLiteral("x"), double(sumX) / double(area)},
                    {QStringLiteral("y"), double(sumY) / double(area)},
                    {QStringLiteral("area"), area},
                    {QStringLiteral("minX"), minX}, {QStringLiteral("maxX"), maxX},
                    {QStringLiteral("minY"), minY}, {QStringLiteral("maxY"), maxY}});
            }
        }
    }
    struct OrderedBlob {
        QVariant value;
        double x{0.0};
        double y{0.0};
        int row{0};
    };
    std::vector<OrderedBlob> ordered;
    ordered.reserve(blobs.size());
    for (const QVariant &blob : std::as_const(blobs)) {
        const QVariantMap map = blob.toMap();
        ordered.push_back({blob, map.value(QStringLiteral("x")).toDouble(),
                           map.value(QStringLiteral("y")).toDouble(), 0});
    }
    // 先建立严格全序，再按相邻 y 固定分行。不能在比较器内使用容差，
    // 否则 A~B、B~C 但 A≁C 会破坏 std::sort 的严格弱序前提。
    std::sort(ordered.begin(), ordered.end(), [](const OrderedBlob &left,
                                                 const OrderedBlob &right) {
        if (left.y != right.y)
            return left.y < right.y;
        if (left.x != right.x)
            return left.x < right.x;
        return left.value.toMap().value(QStringLiteral("id")).toString()
                < right.value.toMap().value(QStringLiteral("id")).toString();
    });
    int row = -1;
    double rowY = 0.0;
    for (OrderedBlob &blob : ordered) {
        if (row < 0 || std::abs(blob.y - rowY) > 2.0) {
            ++row;
            rowY = blob.y;
        }
        blob.row = row;
    }
    std::sort(ordered.begin(), ordered.end(), [](const OrderedBlob &left,
                                                 const OrderedBlob &right) {
        if (left.row != right.row)
            return left.row < right.row;
        if (left.x != right.x)
            return left.x < right.x;
        if (left.y != right.y)
            return left.y < right.y;
        return left.value.toMap().value(QStringLiteral("id")).toString()
                < right.value.toMap().value(QStringLiteral("id")).toString();
    });
    blobs.clear();
    for (const OrderedBlob &blob : ordered)
        blobs.append(blob.value);
    return blobs;
}

QVariantMap CalibrationManager::runFeatureScriptBlocking(const QString &imagePath,
                                                         const QString &script)
{
    const QImage image(imagePath);
    if (image.isNull()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("无法读取标定图像")}};
    }
    QJSEngine engine;
    CalibrationImageApi api(image);
    engine.globalObject().setProperty(QStringLiteral("image"),
                                      engine.newQObject(&api));
    const QJSValue evaluated = engine.evaluate(script, QStringLiteral("calibration-feature.js"));
    if (evaluated.isError()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("脚本错误：%1")
                 .arg(evaluated.toString())}};
    }
    QJSValue function = engine.globalObject().property(QStringLiteral("findFeatures"));
    if (!function.isCallable()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("脚本必须定义 findFeatures()")}};
    }
    QJSValue returned = function.call();
    if (returned.isError()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("findFeatures 执行失败：%1")
                 .arg(returned.toString())}};
    }
    if (returned.isObject() && !returned.isArray()) {
        const QJSValue pointsProperty = returned.property(QStringLiteral("points"));
        if (pointsProperty.isArray()
                || pointsProperty.property(QStringLiteral("length")).toInt() > 0)
            returned = pointsProperty;
    }
    const int length = returned.property(QStringLiteral("length")).toInt();
    if (length <= 0) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("findFeatures 必须返回点数组")}};
    }
    QVariantList points;
    for (int i = 0; i < length; ++i) {
        const QJSValue item = returned.property(quint32(i));
        if (!item.isObject())
            continue;
        const double x = item.property(QStringLiteral("x")).toNumber();
        const double y = item.property(QStringLiteral("y")).toNumber();
        if (!std::isfinite(x) || !std::isfinite(y)
                || x < 0 || y < 0 || x >= image.width() || y >= image.height())
            continue;
        QString id = item.property(QStringLiteral("id")).toString();
        if (id.isEmpty())
            id = QStringLiteral("F%1").arg(i + 1);
        points.append(QVariantMap{
            {QStringLiteral("id"), id},
            {QStringLiteral("x"), x}, {QStringLiteral("y"), y},
            {QStringLiteral("area"), item.property(QStringLiteral("area")).toNumber()}});
    }
    if (points.isEmpty()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("脚本未找到有效特征点")}};
    }
    return {{QStringLiteral("ok"), true}, {QStringLiteral("points"), points}};
}

QVariantMap CalibrationManager::runFeatureScript(const QString &imagePath,
                                                 const QString &script) const
{
    return runFeatureScriptBlocking(imagePath, script);
}

quint64 CalibrationManager::runFeatureScriptAsync(const QString &imagePath,
                                                  const QString &script)
{
    const quint64 requestId = ++m_featureRequestSequence;
    auto *watcher = new QFutureWatcher<QVariantMap>(this);
    connect(watcher, &QFutureWatcher<QVariantMap>::finished, this,
            [this, watcher, requestId]() {
        const QVariantMap result = watcher->result();
        watcher->deleteLater();
        emit featureScriptFinished(requestId,
                                   result.value(QStringLiteral("ok")).toBool(),
                                   result.value(QStringLiteral("error")).toString(),
                                   result.value(QStringLiteral("points")).toList());
    });
    watcher->setFuture(QtConcurrent::run(&CalibrationManager::runFeatureScriptBlocking,
                                         imagePath, script));
    return requestId;
}

CalibrationManager::CalibrationManager(QObject *parent)
    : QObject(parent)
{
    loadConfiguration();
}

QString CalibrationManager::configurationPath() const
{
    return baseDirectory() + QStringLiteral("/Calibration/calibrations.json");
}

bool CalibrationManager::loadConfiguration()
{
    QFile file(configurationPath());
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        setProfiles({});
        setImageMappings({});
        setActiveProfileInternal(QString());
        setVerificationRecords({});
        setDeviceStates({});
        return false;
    }
    QJsonParseError error;
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll(), &error);
    if (error.error != QJsonParseError::NoError || !document.isObject()) {
        setLastError(QStringLiteral("标定配置解析失败：%1").arg(error.errorString()));
        return false;
    }
    QVariantList profiles;
    const QJsonArray array = document.object().value(QStringLiteral("profiles")).toArray();
    for (const QJsonValue &value : array) {
        QVariantMap profile = normalizedProfile(value.toObject().toVariantMap());
        ensureProfileIdentity(&profile);
        const QVariantList coefficients = profile.value(QStringLiteral("coefficients")).toList();
        if (profile.value(QStringLiteral("name")).toString().isEmpty()
                || (coefficients.size() != 8 && coefficients.size() != 10))
            continue;
        profiles.append(profile);
    }
    setProfiles(profiles);
    setImageMappings(sanitizedImageMappings(
        document.object().value(QStringLiteral("imageMappings")).toObject().toVariantMap()));
    setActiveProfileInternal(document.object().value(QStringLiteral("activeProfile")).toString());
    setVerificationRecords(
        document.object().value(QStringLiteral("verificationRecords")).toArray()
            .toVariantList());
    QVariantMap deviceStates;
    const QVariantMap rawStates =
            document.object().value(QStringLiteral("deviceStates")).toObject().toVariantMap();
    for (auto it = rawStates.cbegin(); it != rawStates.cend(); ++it) {
        deviceStates.insert(it.key(),
                            normalizedDeviceState(it.value().toMap(), it.key()));
    }
    setDeviceStates(deviceStates);
    setLastError(QString());
    return true;
}

bool CalibrationManager::persist() const
{
    QDir().mkpath(QFileInfo(configurationPath()).absolutePath());
    QSaveFile file(configurationPath());
    if (!file.open(QIODevice::WriteOnly | QIODevice::Text))
        return false;
    QJsonObject root;
    root.insert(QStringLiteral("schemaVersion"), 1);
    root.insert(QStringLiteral("activeProfile"), m_activeProfile);
    root.insert(QStringLiteral("profiles"), QJsonArray::fromVariantList(m_profiles));
    root.insert(QStringLiteral("imageMappings"), QJsonObject::fromVariantMap(m_imageMappings));
    root.insert(QStringLiteral("verificationRecords"),
                QJsonArray::fromVariantList(m_verificationRecords));
    root.insert(QStringLiteral("deviceStates"),
                QJsonObject::fromVariantMap(m_deviceStates));
    const QByteArray data = QJsonDocument(root).toJson(QJsonDocument::Indented);
    if (file.write(data) != data.size())
        return false;
    if (!file.commit())
        return false;
    QFile::setPermissions(configurationPath(),
                          QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    return true;
}

QVariantMap CalibrationManager::fit(const QVariantList &points) const
{
    return fitForMode(points, QStringLiteral("auto"));
}

QVariantMap CalibrationManager::fitForMode(const QVariantList &points,
                                           const QString &calibrationType) const
{
    const std::vector<CalibrationPoint> values = readPoints(points);
    const QString mode = calibrationType.trimmed().toLower();
    const int minimum = mode == QStringLiteral("affine9") ? 9
                      : mode == QStringLiteral("rotation12") ? 12
                      : mode == QStringLiteral("mapping") ? 4 : 2;
    if (int(values.size()) < minimum) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"),
                 QStringLiteral("该标定模式至少需要 %1 个有效标定点").arg(minimum)}};
    }
    QString modelType = modelTypeFor(int(values.size()));
    if (mode == QStringLiteral("affine9"))
        modelType = QStringLiteral("affine");
    else if (mode == QStringLiteral("rotation12"))
        modelType = QStringLiteral("rotation");
    else if (mode == QStringLiteral("mapping"))
        modelType = QStringLiteral("homography");
    std::vector<double> coefficients;
    bool ok = false;
    if (modelType == QStringLiteral("rotation"))
        ok = fitRotation(values, &coefficients);
    else if (modelType == QStringLiteral("similarity"))
        ok = fitSimilarity(values, &coefficients);
    else if (modelType == QStringLiteral("homography"))
        ok = fitHomography(values, &coefficients);
    if (!ok && modelType != QStringLiteral("rotation")) {
        ok = fitAffine(values, &coefficients);
        if (ok)
            modelType = QStringLiteral("affine");
    }
    if (!ok) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("标定点退化或共线，无法拟合")}};
    }

    double squared = 0.0;
    double maximum = 0.0;
    for (const CalibrationPoint &point : values) {
        double mx = 0.0;
        double my = 0.0;
        const bool mapped = modelType == QStringLiteral("rotation")
                ? mapRotationPoint(coefficients, point.px, point.py, point.mr, &mx, &my)
                : mapPoint(coefficients, point.px, point.py, &mx, &my);
        if (!mapped) {
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), QStringLiteral("标定模型退化")}};
        }
        const double error = std::hypot(mx - point.mx, my - point.my);
        squared += error * error;
        maximum = std::max(maximum, error);
    }
    const double rms = std::sqrt(squared / double(values.size()));
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("modelType"), modelType},
            {QStringLiteral("coefficients"), coefficientsToVariant(coefficients)},
            {QStringLiteral("pointCount"), int(values.size())},
            {QStringLiteral("residualRms"), rms},
            {QStringLiteral("maxResidual"), maximum}};
}

bool CalibrationManager::saveProfile(const QString &name, const QString &cameraName,
                                     const QVariantList &points, int imageWidth,
                                     int imageHeight)
{
    return saveProfileForMode(name, cameraName, points, imageWidth, imageHeight,
                              QStringLiteral("auto"));
}

bool CalibrationManager::saveProfileForMode(const QString &name, const QString &cameraName,
                                            const QVariantList &points, int imageWidth,
                                            int imageHeight, const QString &calibrationType)
{
    return saveProfileForModeWithMapping(name, cameraName, points, imageWidth,
                                         imageHeight, calibrationType, {});
}

bool CalibrationManager::saveProfileForModeWithMapping(
        const QString &name, const QString &cameraName, const QVariantList &points,
        int imageWidth, int imageHeight, const QString &calibrationType,
        const QVariantMap &axisMapping)
{
    QVariantMap deviceState;
    deviceState.insert(QStringLiteral("cameraName"), cameraName.trimmed());
    deviceState.insert(QStringLiteral("imageWidth"), std::max(0, imageWidth));
    deviceState.insert(QStringLiteral("imageHeight"), std::max(0, imageHeight));
    return saveProfileForDevice(name, cameraName, points, imageWidth, imageHeight,
                                deviceState, calibrationType, axisMapping);
}

bool CalibrationManager::saveProfileForDevice(
        const QString &name, const QString &cameraName, const QVariantList &points,
        int imageWidth, int imageHeight, const QVariantMap &deviceState,
        const QString &calibrationType, const QVariantMap &axisMapping)
{
    const QString cleanName = name.trimmed();
    if (cleanName.isEmpty()) {
        setLastError(QStringLiteral("标定名称不能为空"));
        return false;
    }
    const QString cleanType = calibrationType.trimmed().isEmpty()
            ? QStringLiteral("auto") : calibrationType.trimmed();
    const QVariantMap fitted = fitForMode(points, cleanType);
    if (!fitted.value(QStringLiteral("ok")).toBool()) {
        setLastError(fitted.value(QStringLiteral("error")).toString());
        return false;
    }

    QVariantMap existingProfile = profile(cleanName);
    if (!existingProfile.isEmpty())
        ensureProfileIdentity(&existingProfile);
    const QString now = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    QVariantMap profile;
    profile.insert(QStringLiteral("name"), cleanName);
    profile.insert(QStringLiteral("cameraName"), cameraName.trimmed());
    profile.insert(QStringLiteral("imageWidth"), std::max(0, imageWidth));
    profile.insert(QStringLiteral("imageHeight"), std::max(0, imageHeight));
    profile.insert(QStringLiteral("modelType"), fitted.value(QStringLiteral("modelType")));
    profile.insert(QStringLiteral("calibrationType"), cleanType);
    profile.insert(QStringLiteral("targetType"),
                   cleanType == QStringLiteral("mapping")
                   ? QStringLiteral("image") : QStringLiteral("machine"));
    profile.insert(QStringLiteral("coefficients"), fitted.value(QStringLiteral("coefficients")));
    profile.insert(QStringLiteral("pointCount"), fitted.value(QStringLiteral("pointCount")));
    profile.insert(QStringLiteral("residualRms"), fitted.value(QStringLiteral("residualRms")));
    profile.insert(QStringLiteral("maxResidual"), fitted.value(QStringLiteral("maxResidual")));
    profile.insert(QStringLiteral("points"), points);
    if (!axisMapping.isEmpty())
        profile.insert(QStringLiteral("axisMapping"), axisMapping);
    profile.insert(QStringLiteral("createdAt"),
                   existingProfile.value(QStringLiteral("createdAt"), now).toString());
    profile.insert(QStringLiteral("updatedAt"), now);
    profile.insert(QStringLiteral("verificationStatus"),
                   QStringLiteral("unverified"));

    QString profileId;
    int version = 1;
    if (!existingProfile.isEmpty()) {
        profileId = existingProfile.value(QStringLiteral("profileId")).toString();
        version = std::max(1, existingProfile.value(QStringLiteral("version")).toInt()) + 1;
    }
    if (profileId.isEmpty())
        profileId = QUuid::createUuid().toString(QUuid::WithoutBraces);
    profile.insert(QStringLiteral("profileId"), profileId);
    profile.insert(QStringLiteral("version"), version);
    const QVariantMap state = normalizedDeviceState(
        deviceState, cameraName.trimmed(), imageWidth, imageHeight);
    const QString deviceFingerprint = deviceFingerprintForState(state);
    profile.insert(QStringLiteral("deviceState"), state);
    profile.insert(QStringLiteral("deviceFingerprint"), deviceFingerprint);
    profile.insert(QStringLiteral("calibrationVersion"),
                   profileVersionFingerprint(profileId, version, deviceFingerprint));

    QVariantList next = m_profiles;
    bool replaced = false;
    for (int i = 0; i < next.size(); ++i) {
        if (next.at(i).toMap().value(QStringLiteral("name")).toString() == cleanName) {
            next[i] = profile;
            replaced = true;
            break;
        }
    }
    if (!replaced)
        next.append(profile);
    return commitState(next, m_imageMappings, cleanName);
}

bool CalibrationManager::removeProfile(const QString &name)
{
    QVariantList next;
    for (const QVariant &value : std::as_const(m_profiles)) {
        if (value.toMap().value(QStringLiteral("name")).toString() != name)
            next.append(value);
    }
    if (next.size() == m_profiles.size()) {
        setLastError(QStringLiteral("标定不存在：%1").arg(name));
        return false;
    }
    const QString nextActive = m_activeProfile == name
            ? (next.isEmpty() ? QString()
                              : next.first().toMap().value(QStringLiteral("name")).toString())
            : m_activeProfile;
    return commitState(next, m_imageMappings, nextActive);
}

bool CalibrationManager::setActiveProfile(const QString &name)
{
    if (!profile(name).isEmpty()) {
        return commitState(m_profiles, m_imageMappings, name);
    }
    if (name.trimmed().isEmpty())
        return commitState(m_profiles, m_imageMappings, QString());
    setLastError(QStringLiteral("标定不存在：%1").arg(name));
    return false;
}

QVariantMap CalibrationManager::profile(const QString &name) const
{
    for (const QVariant &value : std::as_const(m_profiles)) {
        const QVariantMap item = value.toMap();
        if (item.value(QStringLiteral("name")).toString() == name)
            return item;
    }
    return {};
}

QVariantMap CalibrationManager::profileForCamera(const QString &cameraName) const
{
    const QVariantMap active = profile(m_activeProfile);
    if (!active.isEmpty()
            && active.value(QStringLiteral("cameraName")).toString() == cameraName)
        return active;
    for (const QVariant &value : std::as_const(m_profiles)) {
        const QVariantMap item = value.toMap();
        if (item.value(QStringLiteral("cameraName")).toString() == cameraName)
            return item;
    }
    return {};
}

QVariantMap CalibrationManager::validateProfileForDevice(
        const QString &name, const QVariantMap &deviceState) const
{
    QVariantMap selected = profile(name);
    if (selected.isEmpty()) {
        return {
            {QStringLiteral("ok"), false},
            {QStringLiteral("matchesDevice"), false},
            {QStringLiteral("productionReady"), false},
            {QStringLiteral("status"), QStringLiteral("missing")},
            {QStringLiteral("profileName"), name},
            {QStringLiteral("checks"), QVariantList{}},
            {QStringLiteral("blockers"), QVariantList{QVariantMap{
                 {QStringLiteral("code"), QStringLiteral("calibration.missing")},
                 {QStringLiteral("message"), QStringLiteral("未找到标定：%1").arg(name)}
             }}},
            {QStringLiteral("warnings"), QVariantList{}},
            {QStringLiteral("requiresVerification"), true},
            {QStringLiteral("error"), QStringLiteral("未找到标定：%1").arg(name)}
        };
    }
    ensureProfileIdentity(&selected);
    const QString profileId =
            selected.value(QStringLiteral("profileId")).toString();
    const int profileVersion = selected.value(QStringLiteral("version")).toInt();
    const QString profileName =
            selected.value(QStringLiteral("name")).toString();
    const QString cameraName =
            selected.value(QStringLiteral("cameraName")).toString();
    const QVariantMap expectedState = normalizedDeviceState(
        selected.value(QStringLiteral("deviceState")).toMap(), cameraName,
        selected.value(QStringLiteral("imageWidth")).toInt(),
        selected.value(QStringLiteral("imageHeight")).toInt());

    QVariantMap actualState;
    QString stateSource;
    bool stateKnown = true;
    if (!deviceState.isEmpty()) {
        actualState = normalizedDeviceState(deviceState, cameraName);
        stateSource = QStringLiteral("argument");
    } else if (m_deviceStates.contains(cameraName)) {
        actualState = normalizedDeviceState(
            m_deviceStates.value(cameraName).toMap(), cameraName);
        stateSource = QStringLiteral("cameraReport");
    } else {
        actualState = expectedState;
        stateSource = QStringLiteral("profileBaseline");
        stateKnown = false;
    }
    actualState = normalizedDeviceState(
        actualState, cameraName, expectedState.value(QStringLiteral("imageWidth")).toInt(),
        expectedState.value(QStringLiteral("imageHeight")).toInt());

    QVariantList checks;
    QVariantList blockers;
    QVariantList warnings;
    auto compareField = [&checks, &blockers](const QString &key,
                                             const QString &label,
                                             const QVariant &expected,
                                             const QVariant &actual) {
        const QString expectedText = expected.toString();
        const QString actualText = actual.toString();
        const bool optional = expectedText.isEmpty() && actualText.isEmpty();
        const bool passed = optional || expected == actual
                || (expectedText == actualText && !optional);
        checks.append(QVariantMap{
            {QStringLiteral("key"), key},
            {QStringLiteral("label"), label},
            {QStringLiteral("status"), passed ? QStringLiteral("passed")
                                              : QStringLiteral("blocked")},
            {QStringLiteral("expected"), expected},
            {QStringLiteral("actual"), actual},
            {QStringLiteral("detail"), passed
                 ? QStringLiteral("%1一致").arg(label)
                 : QStringLiteral("%1已变化：记录为 %2，当前为 %3")
                       .arg(label, expectedText, actualText)}
        });
        if (!passed) {
            blockers.append(QVariantMap{
                {QStringLiteral("code"), QStringLiteral("calibration.%1").arg(key)},
                {QStringLiteral("message"),
                 QStringLiteral("%1已变化，需重新核验标定").arg(label)}
            });
        }
    };
    compareField(QStringLiteral("cameraName"), QStringLiteral("相机逻辑名"),
                 expectedState.value(QStringLiteral("cameraName")),
                 actualState.value(QStringLiteral("cameraName")));
    compareField(QStringLiteral("imageWidth"), QStringLiteral("图像宽度"),
                 expectedState.value(QStringLiteral("imageWidth")),
                 actualState.value(QStringLiteral("imageWidth")));
    compareField(QStringLiteral("imageHeight"), QStringLiteral("图像高度"),
                 expectedState.value(QStringLiteral("imageHeight")),
                 actualState.value(QStringLiteral("imageHeight")));

    const QVariantMap expectedRoi = expectedState.value(QStringLiteral("roi")).toMap();
    const QVariantMap actualRoi = actualState.value(QStringLiteral("roi")).toMap();
    if (!expectedRoi.isEmpty() || !actualRoi.isEmpty()) {
        compareField(QStringLiteral("roi"), QStringLiteral("像素 ROI"),
                     QJsonDocument::fromVariant(expectedRoi).toJson(
                         QJsonDocument::Compact),
                     QJsonDocument::fromVariant(actualRoi).toJson(
                         QJsonDocument::Compact));
    } else {
        checks.append(QVariantMap{
            {QStringLiteral("key"), QStringLiteral("roi")},
            {QStringLiteral("label"), QStringLiteral("像素 ROI")},
            {QStringLiteral("status"), QStringLiteral("passed")},
            {QStringLiteral("detail"), QStringLiteral("未配置 ROI 依赖")}
        });
    }
    for (const QString &key : {QStringLiteral("deviceId"),
                               QStringLiteral("serialNumber")}) {
        const QVariant expected = expectedState.value(key);
        const QVariant actual = actualState.value(key);
        if (!expected.toString().isEmpty() || !actual.toString().isEmpty()) {
            compareField(key,
                         key == QLatin1String("deviceId")
                             ? QStringLiteral("设备标识")
                             : QStringLiteral("设备序列号"),
                         expected, actual);
        }
    }

    const QString actualFingerprint = deviceFingerprintForState(actualState);
    const QString expectedFingerprint =
            selected.value(QStringLiteral("deviceFingerprint")).toString();
    QVariantMap acceptedRecord;
    for (auto it = m_verificationRecords.crbegin();
         it != m_verificationRecords.crend(); ++it) {
        const QVariantMap record = it->toMap();
        if (record.value(QStringLiteral("profileId")).toString() == profileId
                && record.value(QStringLiteral("profileVersion")).toInt() == profileVersion
                && record.value(QStringLiteral("deviceFingerprint")).toString()
                       == actualFingerprint
                && record.value(QStringLiteral("accepted")).toBool()) {
            acceptedRecord = record;
            break;
        }
    }
    const bool matchesDevice = blockers.isEmpty();
    const bool requiresVerification = acceptedRecord.isEmpty();
    if (requiresVerification) {
        warnings.append(QVariantMap{
            {QStringLiteral("code"), QStringLiteral("calibration.unverified")},
            {QStringLiteral("message"),
             QStringLiteral("当前标定版本尚未通过独立样本核验")}
        });
    }
    const bool productionReady = matchesDevice && !requiresVerification;
    return {
        {QStringLiteral("ok"), matchesDevice},
        {QStringLiteral("matchesDevice"), matchesDevice},
        {QStringLiteral("productionReady"), productionReady},
        {QStringLiteral("status"), !matchesDevice ? QStringLiteral("stale")
                                                   : (requiresVerification
                                                      ? QStringLiteral("unverified")
                                                      : QStringLiteral("verified"))},
        {QStringLiteral("profileName"), profileName},
        {QStringLiteral("profileId"), profileId},
        {QStringLiteral("profileVersion"), profileVersion},
        {QStringLiteral("calibrationVersion"),
         selected.value(QStringLiteral("calibrationVersion")).toString()},
        {QStringLiteral("expectedFingerprint"), expectedFingerprint},
        {QStringLiteral("deviceFingerprint"), actualFingerprint},
        {QStringLiteral("deviceState"), actualState},
        {QStringLiteral("stateKnown"), stateKnown},
        {QStringLiteral("stateSource"), stateSource},
        {QStringLiteral("checks"), checks},
        {QStringLiteral("blockers"), blockers},
        {QStringLiteral("warnings"), warnings},
        {QStringLiteral("requiresVerification"), requiresVerification},
        {QStringLiteral("verification"), acceptedRecord},
        {QStringLiteral("error"), blockers.isEmpty()
             ? (requiresVerification
                    ? QStringLiteral("标定需要独立样本核验")
                    : QString())
             : blockers.first().toMap().value(QStringLiteral("message")).toString()}
    };
}

QVariantMap CalibrationManager::validateCameraForDevice(
        const QString &cameraName, const QVariantMap &deviceState) const
{
    const QVariantMap selected = profileForCamera(cameraName);
    if (selected.isEmpty()) {
        return validateProfileForDevice(QString(), deviceState);
    }
    QVariantMap result = validateProfileForDevice(
        selected.value(QStringLiteral("name")).toString(), deviceState);
    result.insert(QStringLiteral("cameraName"), cameraName);
    return result;
}

QVariantMap CalibrationManager::updateCameraDeviceState(
        const QString &cameraName, const QVariantMap &deviceState)
{
    const QString cleanCamera = cameraName.trimmed();
    if (cleanCamera.isEmpty()) {
        setLastError(QStringLiteral("相机名不能为空"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("saved"), false},
                {QStringLiteral("error"), lastError()}};
    }
    const QVariantMap normalized =
            normalizedDeviceState(deviceState, cleanCamera);
    QVariantMap nextStates = m_deviceStates;
    const bool changed = nextStates.value(cleanCamera).toMap() != normalized;
    nextStates.insert(cleanCamera, normalized);
    if (changed && !commitStateSnapshot(
                m_profiles, m_imageMappings, m_activeProfile,
                m_verificationRecords, nextStates)) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("saved"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QVariantMap validation = validateCameraForDevice(cleanCamera, normalized);
    validation.insert(QStringLiteral("saved"), true);
    validation.insert(QStringLiteral("changed"), changed);
    validation.insert(QStringLiteral("deviceState"), normalized);
    return validation;
}

QVariantMap CalibrationManager::recordProfileVerification(
        const QString &name, double error, bool accepted,
        const QString &operatorName, const QString &note,
        const QVariantMap &deviceState)
{
    if (!std::isfinite(error) || error < 0.0) {
        setLastError(QStringLiteral("核验误差必须是非负有限数值"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("recorded"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QVariantMap selected = profile(name);
    if (selected.isEmpty()) {
        setLastError(QStringLiteral("未找到标定：%1").arg(name));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("recorded"), false},
                {QStringLiteral("error"), lastError()}};
    }
    ensureProfileIdentity(&selected);
    const QVariantMap validation = validateProfileForDevice(name, deviceState);
    if (accepted && !validation.value(QStringLiteral("matchesDevice")).toBool()) {
        setLastError(QStringLiteral("设备状态已变化，不能用当前样本通过核验"));
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("recorded"), false},
                {QStringLiteral("accepted"), false},
                {QStringLiteral("validation"), validation},
                {QStringLiteral("error"), lastError()}};
    }

    const QString now = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    const QString deviceFingerprint =
            validation.value(QStringLiteral("deviceFingerprint")).toString();
    const QVariantMap record{
        {QStringLiteral("profileName"), selected.value(QStringLiteral("name"))},
        {QStringLiteral("profileId"), selected.value(QStringLiteral("profileId"))},
        {QStringLiteral("profileVersion"), selected.value(QStringLiteral("version"))},
        {QStringLiteral("calibrationVersion"),
         selected.value(QStringLiteral("calibrationVersion"))},
        {QStringLiteral("deviceFingerprint"), deviceFingerprint},
        {QStringLiteral("error"), error},
        {QStringLiteral("accepted"), accepted},
        {QStringLiteral("verifiedAt"), now},
        {QStringLiteral("verifiedBy"), operatorName.trimmed()},
        {QStringLiteral("note"), note.trimmed()}
    };
    QVariantList records = m_verificationRecords;
    records.append(record);
    while (records.size() > 2000)
        records.removeFirst();

    QVariantList profiles = m_profiles;
    for (int index = 0; index < profiles.size(); ++index) {
        if (profiles.at(index).toMap().value(QStringLiteral("name")).toString()
                != name) {
            continue;
        }
        QVariantMap updated = profiles.at(index).toMap();
        ensureProfileIdentity(&updated);
        updated.insert(QStringLiteral("verificationStatus"),
                       accepted ? QStringLiteral("verified")
                                : QStringLiteral("rejected"));
        updated.insert(QStringLiteral("verifiedAt"), now);
        updated.insert(QStringLiteral("verifiedBy"), operatorName.trimmed());
        profiles[index] = updated;
        break;
    }
    if (!commitStateSnapshot(profiles, m_imageMappings, m_activeProfile,
                             records, m_deviceStates)) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("recorded"), false},
                {QStringLiteral("error"), lastError()}};
    }
    QVariantMap after = validateProfileForDevice(name, deviceState);
    return {
        {QStringLiteral("ok"), true},
        {QStringLiteral("recorded"), true},
        {QStringLiteral("accepted"), accepted},
        {QStringLiteral("productionReady"),
         after.value(QStringLiteral("productionReady")).toBool()},
        {QStringLiteral("record"), record},
        {QStringLiteral("validation"), after}
    };
}

QVariantList CalibrationManager::verificationHistory(const QString &name) const
{
    const QVariantMap selected = profile(name);
    const QString profileId =
            selected.value(QStringLiteral("profileId")).toString();
    QVariantList result;
    for (auto it = m_verificationRecords.crbegin();
         it != m_verificationRecords.crend(); ++it) {
        const QVariantMap record = it->toMap();
        if ((!profileId.isEmpty()
             && record.value(QStringLiteral("profileId")).toString() == profileId)
                || record.value(QStringLiteral("profileName")).toString() == name) {
            result.append(record);
        }
    }
    return result;
}

QVariantMap CalibrationManager::productionStamp(const QString &cameraName) const
{
    const QVariantMap selected = profileForCamera(cameraName);
    const QVariantMap validation = validateCameraForDevice(cameraName);
    if (selected.isEmpty()) {
        return {
            {QStringLiteral("ok"), false},
            {QStringLiteral("productionReady"), false},
            {QStringLiteral("cameraName"), cameraName},
            {QStringLiteral("status"), QStringLiteral("missing")},
            {QStringLiteral("blockers"),
             validation.value(QStringLiteral("blockers"))}
        };
    }
    const QVariantMap verification =
            validation.value(QStringLiteral("verification")).toMap();
    return {
        {QStringLiteral("ok"),
         validation.value(QStringLiteral("productionReady")).toBool()},
        {QStringLiteral("productionReady"),
         validation.value(QStringLiteral("productionReady")).toBool()},
        {QStringLiteral("cameraName"), cameraName},
        {QStringLiteral("profileName"),
         validation.value(QStringLiteral("profileName"))},
        {QStringLiteral("profileId"),
         validation.value(QStringLiteral("profileId"))},
        {QStringLiteral("profileVersion"),
         validation.value(QStringLiteral("profileVersion"))},
        {QStringLiteral("calibrationVersion"),
         validation.value(QStringLiteral("calibrationVersion"))},
        {QStringLiteral("deviceFingerprint"),
         validation.value(QStringLiteral("deviceFingerprint"))},
        {QStringLiteral("status"), validation.value(QStringLiteral("status"))},
        {QStringLiteral("stateKnown"),
         validation.value(QStringLiteral("stateKnown"))},
        {QStringLiteral("stateSource"),
         validation.value(QStringLiteral("stateSource"))},
        {QStringLiteral("verifiedAt"),
         verification.value(QStringLiteral("verifiedAt"))},
        {QStringLiteral("verifiedBy"),
         verification.value(QStringLiteral("verifiedBy"))},
        {QStringLiteral("blockers"), validation.value(QStringLiteral("blockers"))},
        {QStringLiteral("warnings"), validation.value(QStringLiteral("warnings"))},
        {QStringLiteral("error"), validation.value(QStringLiteral("error"))}
    };
}

QVariantMap CalibrationManager::productionReadiness(
        const QStringList &cameraNames, bool requireAllCalibrated) const
{
    QStringList requested;
    for (const QString &value : cameraNames) {
        const QString camera = value.trimmed();
        if (!camera.isEmpty() && !requested.contains(camera))
            requested.append(camera);
    }

    QVariantList stamps;
    QVariantList blockers;
    QVariantList warnings;
    QStringList checkedCameras;
    QStringList versionParts;
    QStringList fingerprintParts;

    for (const QString &camera : std::as_const(requested)) {
        const QVariantMap selected = profileForCamera(camera);
        if (selected.isEmpty()) {
            QVariantMap stamp{
                {QStringLiteral("ok"), false},
                {QStringLiteral("productionReady"), false},
                {QStringLiteral("cameraName"), camera},
                {QStringLiteral("status"), QStringLiteral("missing")},
                {QStringLiteral("profileName"), QString()},
                {QStringLiteral("profileId"), QString()},
                {QStringLiteral("profileVersion"), 0},
                {QStringLiteral("calibrationVersion"), QString()},
                {QStringLiteral("deviceFingerprint"), QString()},
                {QStringLiteral("skipped"), !requireAllCalibrated}
            };
            if (requireAllCalibrated) {
                const QVariantMap blocker{
                    {QStringLiteral("cameraName"), camera},
                    {QStringLiteral("code"), QStringLiteral("calibration.missing")},
                    {QStringLiteral("message"),
                     QStringLiteral("相机 %1 未绑定标定方案").arg(camera)}
                };
                blockers.append(blocker);
                stamp.insert(QStringLiteral("blockers"), QVariantList{blocker});
                stamp.insert(QStringLiteral("error"),
                             blocker.value(QStringLiteral("message")));
            } else {
                const QVariantMap warning{
                    {QStringLiteral("cameraName"), camera},
                    {QStringLiteral("code"), QStringLiteral("calibration.skipped")},
                    {QStringLiteral("message"),
                     QStringLiteral("相机 %1 未绑定标定方案，已跳过标定就绪检查")
                         .arg(camera)}
                };
                warnings.append(warning);
                stamp.insert(QStringLiteral("warnings"), QVariantList{warning});
                stamp.insert(QStringLiteral("error"), QString());
            }
            stamps.append(stamp);
            continue;
        }

        checkedCameras.append(camera);
        QVariantMap stamp = productionStamp(camera);
        const QVariantList stampWarnings =
                stamp.value(QStringLiteral("warnings")).toList();
        QVariantList normalizedWarnings;
        for (const QVariant &value : stampWarnings) {
            QVariantMap warning = value.toMap();
            warning.insert(QStringLiteral("cameraName"), camera);
            normalizedWarnings.append(warning);
            warnings.append(warning);
        }
        if (stamp.contains(QStringLiteral("stateKnown"))
                && !stamp.value(QStringLiteral("stateKnown")).toBool()) {
            const QVariantMap warning{
                {QStringLiteral("cameraName"), camera},
                {QStringLiteral("code"), QStringLiteral("calibration.stateUnknown")},
                {QStringLiteral("message"),
                 QStringLiteral("相机 %1 尚未上报设备状态，将按标定基线核对")
                     .arg(camera)}
            };
            normalizedWarnings.append(warning);
            warnings.append(warning);
        }

        QVariantList normalizedBlockers;
        const QVariantList stampBlockers =
                stamp.value(QStringLiteral("blockers")).toList();
        for (const QVariant &value : stampBlockers) {
            QVariantMap blocker = value.toMap();
            blocker.insert(QStringLiteral("cameraName"), camera);
            blocker.insert(QStringLiteral("message"),
                           QStringLiteral("相机 %1：%2")
                               .arg(camera,
                                    blocker.value(QStringLiteral("message"))
                                        .toString()));
            normalizedBlockers.append(blocker);
            blockers.append(blocker);
        }
        if (!stamp.value(QStringLiteral("productionReady")).toBool()
                && normalizedBlockers.isEmpty()) {
            const QString reason =
                    QStringLiteral("标定方案 %1 尚未通过独立样本核验")
                        .arg(stamp.value(QStringLiteral("profileName")).toString());
            const QVariantMap blocker{
                {QStringLiteral("cameraName"), camera},
                {QStringLiteral("code"), QStringLiteral("calibration.unverified")},
                {QStringLiteral("message"),
                 QStringLiteral("相机 %1：%2").arg(camera, reason)}
            };
            normalizedBlockers.append(blocker);
            blockers.append(blocker);
        }
        const bool ready = stamp.value(QStringLiteral("productionReady")).toBool()
                && normalizedBlockers.isEmpty();
        stamp.insert(QStringLiteral("ok"), ready);
        stamp.insert(QStringLiteral("productionReady"), ready);
        stamp.insert(QStringLiteral("blockers"), normalizedBlockers);
        stamp.insert(QStringLiteral("warnings"), normalizedWarnings);
        stamp.insert(QStringLiteral("error"),
                     ready ? QString()
                           : (normalizedBlockers.isEmpty()
                              ? QStringLiteral("标定尚未通过核验")
                              : normalizedBlockers.first().toMap()
                                    .value(QStringLiteral("message")).toString()));
        const QString version =
                stamp.value(QStringLiteral("calibrationVersion")).toString();
        const QString fingerprint =
                stamp.value(QStringLiteral("deviceFingerprint")).toString();
        if (!version.isEmpty())
            versionParts.append(camera + QLatin1Char('=') + version);
        if (!fingerprint.isEmpty())
            fingerprintParts.append(camera + QLatin1Char('=') + fingerprint);
        stamps.append(stamp);
    }

    auto formatStampValues = [&checkedCameras](const QStringList &values) {
        if (values.isEmpty())
            return QString();
        if (checkedCameras.size() == 1 && values.size() == 1) {
            const int separator = values.first().indexOf(QLatin1Char('='));
            return separator >= 0 ? values.first().mid(separator + 1)
                                  : values.first();
        }
        return values.join(QStringLiteral(";"));
    };
    const bool productionReady = blockers.isEmpty();
    const QString status = requested.isEmpty()
            ? QStringLiteral("no-cameras")
            : (productionReady ? QStringLiteral("ready")
                               : QStringLiteral("blocked"));
    const QString error = productionReady
            ? QString()
            : blockers.first().toMap().value(QStringLiteral("message")).toString();
    return {
        {QStringLiteral("ok"), productionReady},
        {QStringLiteral("productionReady"), productionReady},
        {QStringLiteral("status"), status},
        {QStringLiteral("policy"), requireAllCalibrated
             ? QStringLiteral("requireAllCalibrated")
             : QStringLiteral("onlyBoundCameras")},
        {QStringLiteral("requireAllCalibrated"), requireAllCalibrated},
        {QStringLiteral("requestedCameras"), requested},
        {QStringLiteral("checkedCameras"), checkedCameras},
        {QStringLiteral("requestedCameraCount"), requested.size()},
        {QStringLiteral("checkedCameraCount"), checkedCameras.size()},
        {QStringLiteral("stamps"), stamps},
        {QStringLiteral("blockers"), blockers},
        {QStringLiteral("warnings"), warnings},
        {QStringLiteral("calibrationVersion"),
         formatStampValues(versionParts)},
        {QStringLiteral("calibrationFingerprint"),
         formatStampValues(fingerprintParts)},
        {QStringLiteral("error"), error}
    };
}

QVariantMap CalibrationManager::mapPixel(const QString &profileName, double pixelX,
                                         double pixelY) const
{
    const QVariantMap selected = profile(profileName.trimmed().isEmpty()
                                         ? m_activeProfile : profileName);
    if (selected.isEmpty()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("未找到可用标定")}};
    }
    const QString cameraName =
            selected.value(QStringLiteral("cameraName")).toString();
    if (m_deviceStates.contains(cameraName)) {
        const QVariantMap validation = validateProfileForDevice(
            selected.value(QStringLiteral("name")).toString(),
            m_deviceStates.value(cameraName).toMap());
        if (!validation.value(QStringLiteral("matchesDevice")).toBool()) {
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("blocked"), true},
                    {QStringLiteral("error"),
                     validation.value(QStringLiteral("error"))},
                    {QStringLiteral("validation"), validation}};
        }
    }
    const std::vector<double> h = coefficientsFromVariant(
        selected.value(QStringLiteral("coefficients")).toList());
    double x = 0.0;
    double y = 0.0;
    const bool mapped = h.size() == 10
            ? mapRotationPoint(h, pixelX, pixelY, 0.0, &x, &y)
            : mapPoint(h, pixelX, pixelY, &x, &y);
    if (!mapped) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("像素坐标映射失败")}};
    }
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("profile"), selected.value(QStringLiteral("name"))},
            {QStringLiteral("x"), x},
            {QStringLiteral("y"), y}};
}

QVariantMap CalibrationManager::mapPixelWithAngle(const QString &profileName, double pixelX,
                                                  double pixelY, double angleDegrees) const
{
    const QVariantMap selected = profile(profileName.trimmed().isEmpty()
                                         ? m_activeProfile : profileName);
    if (selected.isEmpty()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("未找到可用标定")}};
    }
    const QString cameraName =
            selected.value(QStringLiteral("cameraName")).toString();
    if (m_deviceStates.contains(cameraName)) {
        const QVariantMap validation = validateProfileForDevice(
            selected.value(QStringLiteral("name")).toString(),
            m_deviceStates.value(cameraName).toMap());
        if (!validation.value(QStringLiteral("matchesDevice")).toBool()) {
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("blocked"), true},
                    {QStringLiteral("error"),
                     validation.value(QStringLiteral("error"))},
                    {QStringLiteral("validation"), validation}};
        }
    }
    const std::vector<double> coefficients = coefficientsFromVariant(
        selected.value(QStringLiteral("coefficients")).toList());
    double x = 0.0;
    double y = 0.0;
    const bool mapped = coefficients.size() == 10
            ? mapRotationPoint(coefficients, pixelX, pixelY, angleDegrees, &x, &y)
            : mapPoint(coefficients, pixelX, pixelY, &x, &y);
    if (!mapped) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("像素坐标映射失败")}};
    }
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("profile"), selected.value(QStringLiteral("name"))},
            {QStringLiteral("x"), x}, {QStringLiteral("y"), y},
            {QStringLiteral("angle"), angleDegrees}};
}

QVariantMap CalibrationManager::mapPixelForCamera(const QString &cameraName, double pixelX,
                                                  double pixelY) const
{
    const QVariantMap active = profile(m_activeProfile);
    if (!active.isEmpty() && active.value(QStringLiteral("cameraName")).toString() == cameraName)
        return mapPixel(m_activeProfile, pixelX, pixelY);
    for (const QVariant &value : std::as_const(m_profiles)) {
        const QVariantMap item = value.toMap();
        if (item.value(QStringLiteral("cameraName")).toString() == cameraName)
            return mapPixel(item.value(QStringLiteral("name")).toString(), pixelX, pixelY);
    }
    return {{QStringLiteral("ok"), false},
            {QStringLiteral("error"), QStringLiteral("相机未标定：%1").arg(cameraName)}};
}

QVariantMap CalibrationManager::imageMappingState(const QString &imagePath,
                                                  QVariantList *coefficients) const
{
    if (coefficients != nullptr)
        coefficients->clear();
    QVariantMap state{
        {QStringLiteral("configured"), false},
        {QStringLiteral("enabled"), false},
        {QStringLiteral("source"), QString()},
        {QStringLiteral("profileName"), QString()},
        {QStringLiteral("filePath"), QString()},
        {QStringLiteral("fileName"), QString()},
        {QStringLiteral("mappingName"), QString()},
        {QStringLiteral("modelType"), QString()},
        {QStringLiteral("displayName"), QString()},
        {QStringLiteral("available"), false},
        {QStringLiteral("error"), QString()}
    };
    const QString key = normalizedImageKey(imagePath);
    if (key.isEmpty())
        return state;
    const QVariantMap stored = m_imageMappings.value(key).toMap();
    if (stored.isEmpty())
        return state;

    state.insert(QStringLiteral("configured"), true);
    state.insert(QStringLiteral("enabled"),
                 stored.value(QStringLiteral("enabled")).toBool());
    const QString source = stored.value(QStringLiteral("source")).toString();
    const QString profileName = stored.value(QStringLiteral("profileName")).toString();
    const QString filePath = stored.value(QStringLiteral("filePath")).toString();
    state.insert(QStringLiteral("source"), source);
    state.insert(QStringLiteral("profileName"), profileName);
    state.insert(QStringLiteral("filePath"), filePath);
    state.insert(QStringLiteral("fileName"), stored.value(QStringLiteral("fileName")).toString());
    state.insert(QStringLiteral("mappingName"),
                 stored.value(QStringLiteral("mappingName")).toString());
    state.insert(QStringLiteral("modelType"),
                 stored.value(QStringLiteral("modelType")).toString());

    QString error;
    QVariantList validCoefficients;
    if (source == QStringLiteral("profile")) {
        state.insert(QStringLiteral("displayName"), profileName);
        if (profileName.isEmpty()) {
            error = QStringLiteral("当前图像未选择映射标定");
        } else {
            const QVariantMap selected = profile(profileName);
            if (selected.isEmpty()) {
                error = QStringLiteral("映射标定不存在：%1").arg(profileName);
            } else if (selected.value(QStringLiteral("calibrationType")).toString().trimmed()
                       != QStringLiteral("mapping")) {
                error = QStringLiteral("所选标定不是映射标定：%1").arg(profileName);
            } else {
                QString coefficientError;
                if (!validateMappingCoefficients(
                            selected.value(QStringLiteral("coefficients")).toList(),
                            &validCoefficients, &coefficientError)) {
                    error = coefficientError;
                } else {
                    state.insert(QStringLiteral("available"), true);
                    state.insert(QStringLiteral("mappingName"), profileName);
                    state.insert(QStringLiteral("modelType"),
                                 selected.value(QStringLiteral("modelType")).toString());
                }
            }
        }
    } else if (source == QStringLiteral("file")) {
        QString fileName = state.value(QStringLiteral("fileName")).toString();
        if (fileName.isEmpty())
            fileName = QFileInfo(filePath).fileName();
        state.insert(QStringLiteral("fileName"), fileName);
        state.insert(QStringLiteral("displayName"),
                     fileName.isEmpty() ? filePath : fileName);
        const MappingCalibrationFile parsed = readMappingCalibrationFile(filePath);
        if (!parsed.ok) {
            error = parsed.error;
        } else {
            state.insert(QStringLiteral("available"), true);
            state.insert(QStringLiteral("mappingName"), parsed.name);
            state.insert(QStringLiteral("modelType"), parsed.modelType);
            validCoefficients = parsed.coefficients;
        }
    } else {
        error = QStringLiteral("当前图像未选择映射标定");
    }

    if (state.value(QStringLiteral("available")).toBool()) {
        state.insert(QStringLiteral("error"), QString());
        if (coefficients != nullptr)
            *coefficients = validCoefficients;
    } else {
        state.insert(QStringLiteral("error"),
                     error.isEmpty() ? QStringLiteral("当前图像映射不可用") : error);
    }
    return state;
}

QVariantMap CalibrationManager::imageMapping(const QString &imagePath) const
{
    return imageMappingState(imagePath, nullptr);
}

bool CalibrationManager::setImageMappingEnabled(const QString &imagePath, bool enabled)
{
    const QString key = normalizedImageKey(imagePath);
    if (key.isEmpty()) {
        setLastError(QStringLiteral("缺少图像路径"));
        return false;
    }
    QVariantMap config = m_imageMappings.value(key).toMap();
    if (!enabled) {
        if (config.isEmpty()) {
            setLastError(QString());
            return true;
        }
        config.insert(QStringLiteral("enabled"), false);
        QVariantMap next = m_imageMappings;
        next.insert(key, config);
        return commitImageMappings(next);
    }

    if (config.isEmpty()) {
        setLastError(QStringLiteral("请先为当前图像选择映射标定或映射文件"));
        return false;
    }
    const QString source = config.value(QStringLiteral("source")).toString();
    if (source == QStringLiteral("profile")) {
        const QString profileName = config.value(QStringLiteral("profileName")).toString();
        const QVariantMap selected = profile(profileName);
        if (profileName.isEmpty()) {
            setLastError(QStringLiteral("当前图像未选择映射标定"));
            return false;
        }
        if (selected.isEmpty()) {
            setLastError(QStringLiteral("映射标定不存在：%1").arg(profileName));
            return false;
        }
        if (selected.value(QStringLiteral("calibrationType")).toString().trimmed()
                != QStringLiteral("mapping")) {
            setLastError(QStringLiteral("所选标定不是映射标定：%1").arg(profileName));
            return false;
        }
        QVariantList normalized;
        QString error;
        if (!validateMappingCoefficients(
                    selected.value(QStringLiteral("coefficients")).toList(),
                    &normalized, &error)) {
            setLastError(error);
            return false;
        }
    } else if (source == QStringLiteral("file")) {
        const MappingCalibrationFile parsed = readMappingCalibrationFile(
            config.value(QStringLiteral("filePath")).toString());
        if (!parsed.ok) {
            setLastError(parsed.error);
            return false;
        }
    } else {
        setLastError(QStringLiteral("当前图像未选择映射标定"));
        return false;
    }

    config.insert(QStringLiteral("enabled"), true);
    QVariantMap next = m_imageMappings;
    next.insert(key, config);
    return commitImageMappings(next);
}

bool CalibrationManager::selectImageMappingProfile(const QString &imagePath,
                                                   const QString &profileName)
{
    const QString key = normalizedImageKey(imagePath);
    if (key.isEmpty()) {
        setLastError(QStringLiteral("缺少图像路径"));
        return false;
    }
    const QString cleanName = profileName.trimmed();
    if (cleanName.isEmpty()) {
        setLastError(QStringLiteral("映射标定名称不能为空"));
        return false;
    }
    const QVariantMap selected = profile(cleanName);
    if (selected.isEmpty()) {
        setLastError(QStringLiteral("映射标定不存在：%1").arg(cleanName));
        return false;
    }
    if (selected.value(QStringLiteral("calibrationType")).toString().trimmed()
            != QStringLiteral("mapping")) {
        setLastError(QStringLiteral("所选标定不是映射标定：%1").arg(cleanName));
        return false;
    }
    QVariantList normalized;
    QString error;
    if (!validateMappingCoefficients(
                selected.value(QStringLiteral("coefficients")).toList(),
                &normalized, &error)) {
        setLastError(error);
        return false;
    }

    QVariantMap config{
        {QStringLiteral("enabled"), true},
        {QStringLiteral("source"), QStringLiteral("profile")},
        {QStringLiteral("profileName"), cleanName}
    };
    QVariantMap next = m_imageMappings;
    next.insert(key, config);
    return commitImageMappings(next);
}

QVariantMap CalibrationManager::selectImageMappingFile(const QString &imagePath,
                                                       const QString &filePath)
{
    QVariantMap result{
        {QStringLiteral("ok"), false},
        {QStringLiteral("error"), QString()},
        {QStringLiteral("filePath"), filePath},
        {QStringLiteral("fileName"), QString()},
        {QStringLiteral("mappingName"), QString()},
        {QStringLiteral("modelType"), QString()}
    };
    const QString key = normalizedImageKey(imagePath);
    if (key.isEmpty()) {
        result.insert(QStringLiteral("error"), QStringLiteral("缺少图像路径"));
        setLastError(result.value(QStringLiteral("error")).toString());
        return result;
    }
    if (filePath.trimmed().isEmpty()) {
        result.insert(QStringLiteral("error"), QStringLiteral("标定文件路径为空"));
        setLastError(result.value(QStringLiteral("error")).toString());
        return result;
    }
    const QFileInfo info(filePath);
    const QString absolutePath = QDir::cleanPath(info.absoluteFilePath());
    result.insert(QStringLiteral("filePath"), absolutePath);
    result.insert(QStringLiteral("fileName"), info.fileName());
    const MappingCalibrationFile parsed = readMappingCalibrationFile(absolutePath);
    if (!parsed.ok) {
        result.insert(QStringLiteral("error"), parsed.error);
        setLastError(parsed.error);
        return result;
    }

    QVariantMap config{
        {QStringLiteral("enabled"), true},
        {QStringLiteral("source"), QStringLiteral("file")},
        {QStringLiteral("filePath"), absolutePath},
        {QStringLiteral("fileName"), info.fileName()},
        {QStringLiteral("mappingName"), parsed.name},
        {QStringLiteral("modelType"), parsed.modelType}
    };
    QVariantMap next = m_imageMappings;
    next.insert(key, config);
    if (!commitImageMappings(next)) {
        result.insert(QStringLiteral("error"), lastError());
        return result;
    }
    result.insert(QStringLiteral("ok"), true);
    result.insert(QStringLiteral("mappingName"), parsed.name);
    result.insert(QStringLiteral("modelType"), parsed.modelType);
    return result;
}

bool CalibrationManager::clearImageMapping(const QString &imagePath)
{
    const QString key = normalizedImageKey(imagePath);
    if (key.isEmpty()) {
        setLastError(QStringLiteral("缺少图像路径"));
        return false;
    }
    if (!m_imageMappings.contains(key)) {
        setLastError(QString());
        return true;
    }
    QVariantMap next = m_imageMappings;
    next.remove(key);
    return commitImageMappings(next);
}

QVariantMap CalibrationManager::mapImagePixel(const QString &imagePath, double pixelX,
                                              double pixelY) const
{
    const QString key = normalizedImageKey(imagePath);
    if (key.isEmpty()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("mapped"), false},
                {QStringLiteral("x"), pixelX},
                {QStringLiteral("y"), pixelY},
                {QStringLiteral("error"), QStringLiteral("缺少图像路径")}};
    }
    const QVariantMap stored = m_imageMappings.value(key).toMap();
    if (stored.isEmpty() || !stored.value(QStringLiteral("enabled")).toBool()) {
        return {{QStringLiteral("ok"), true},
                {QStringLiteral("mapped"), false},
                {QStringLiteral("x"), pixelX},
                {QStringLiteral("y"), pixelY},
                {QStringLiteral("source"), QStringLiteral("none")},
                {QStringLiteral("error"), QString()}};
    }

    QVariantList coefficients;
    const QVariantMap state = imageMappingState(key, &coefficients);
    if (!state.value(QStringLiteral("available")).toBool()
            || coefficients.size() != kMappingCoefficientCount) {
        const QString error = state.value(QStringLiteral("error")).toString();
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("mapped"), false},
                {QStringLiteral("x"), pixelX},
                {QStringLiteral("y"), pixelY},
                {QStringLiteral("source"), state.value(QStringLiteral("source"))},
                {QStringLiteral("error"),
                 error.isEmpty() ? QStringLiteral("当前图像映射不可用") : error}};
    }
    const std::vector<double> h = coefficientsFromVariant(coefficients);
    double x = 0.0;
    double y = 0.0;
    if (!mapPoint(h, pixelX, pixelY, &x, &y)) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("mapped"), false},
                {QStringLiteral("x"), pixelX},
                {QStringLiteral("y"), pixelY},
                {QStringLiteral("source"), state.value(QStringLiteral("source"))},
                {QStringLiteral("error"), QStringLiteral("像素坐标映射失败")}};
    }
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("mapped"), true},
            {QStringLiteral("x"), x},
            {QStringLiteral("y"), y},
            {QStringLiteral("source"), state.value(QStringLiteral("source"))},
            {QStringLiteral("profile"), state.value(QStringLiteral("displayName"))},
            {QStringLiteral("mappingName"), state.value(QStringLiteral("mappingName"))},
            {QStringLiteral("error"), QString()}};
}

QVariantMap CalibrationManager::configuration() const
{
    return {{QStringLiteral("schemaVersion"), 1},
            {QStringLiteral("activeProfile"), m_activeProfile},
            {QStringLiteral("profiles"), m_profiles},
            {QStringLiteral("imageMappings"), m_imageMappings},
            {QStringLiteral("verificationRecords"), m_verificationRecords},
            {QStringLiteral("deviceStates"), m_deviceStates}};
}

bool CalibrationManager::applyConfiguration(const QVariantMap &configuration)
{
    QVariantList profiles;
    const QVariantList input = configuration.value(QStringLiteral("profiles")).toList();
    for (const QVariant &value : input) {
        QVariantMap item = normalizedProfile(value.toMap());
        ensureProfileIdentity(&item);
        if (item.value(QStringLiteral("name")).toString().isEmpty()
                || (item.value(QStringLiteral("coefficients")).toList().size() != 8
                    && item.value(QStringLiteral("coefficients")).toList().size() != 10))
            continue;
        profiles.append(item);
    }
    QVariantMap deviceStates;
    const QVariantMap rawStates =
            configuration.value(QStringLiteral("deviceStates")).toMap();
    for (auto it = rawStates.cbegin(); it != rawStates.cend(); ++it) {
        deviceStates.insert(it.key(),
                            normalizedDeviceState(it.value().toMap(), it.key()));
    }
    return commitStateSnapshot(
        profiles,
        sanitizedImageMappings(configuration.value(QStringLiteral("imageMappings")).toMap()),
        configuration.value(QStringLiteral("activeProfile")).toString(),
        configuration.value(QStringLiteral("verificationRecords")).toList(),
        deviceStates);
}

void CalibrationManager::setProfiles(const QVariantList &profiles)
{
    if (m_profiles == profiles)
        return;
    m_profiles = profiles;
    emit profilesChanged();
}

void CalibrationManager::setImageMappings(const QVariantMap &mappings)
{
    if (m_imageMappings == mappings)
        return;
    m_imageMappings = mappings;
    emit imageMappingsChanged();
}

void CalibrationManager::setVerificationRecords(const QVariantList &records)
{
    if (m_verificationRecords == records)
        return;
    m_verificationRecords = records;
    emit verificationRecordsChanged();
}

void CalibrationManager::setDeviceStates(const QVariantMap &states)
{
    if (m_deviceStates == states)
        return;
    m_deviceStates = states;
    emit deviceStatesChanged();
}

bool CalibrationManager::commitImageMappings(const QVariantMap &mappings)
{
    const QVariantMap previous = m_imageMappings;
    setImageMappings(mappings);
    if (!persist()) {
        setImageMappings(previous);
        setLastError(QStringLiteral("标定配置保存失败：%1").arg(configurationPath()));
        return false;
    }
    setLastError(QString());
    return true;
}

bool CalibrationManager::commitState(const QVariantList &profiles,
                                     const QVariantMap &mappings,
                                     const QString &activeProfile)
{
    return commitStateSnapshot(profiles, mappings, activeProfile,
                               m_verificationRecords, m_deviceStates);
}

bool CalibrationManager::commitStateSnapshot(
        const QVariantList &profiles, const QVariantMap &mappings,
        const QString &activeProfile, const QVariantList &verificationRecords,
        const QVariantMap &deviceStates)
{
    const QVariantList previousProfiles = m_profiles;
    const QVariantMap previousMappings = m_imageMappings;
    const QString previousActiveProfile = m_activeProfile;
    const QVariantList previousRecords = m_verificationRecords;
    const QVariantMap previousDeviceStates = m_deviceStates;
    setProfiles(profiles);
    setImageMappings(mappings);
    setActiveProfileInternal(activeProfile);
    setVerificationRecords(verificationRecords);
    setDeviceStates(deviceStates);
    if (!persist()) {
        setProfiles(previousProfiles);
        setImageMappings(previousMappings);
        setActiveProfileInternal(previousActiveProfile);
        setVerificationRecords(previousRecords);
        setDeviceStates(previousDeviceStates);
        setLastError(QStringLiteral("标定配置保存失败：%1").arg(configurationPath()));
        return false;
    }
    setLastError(QString());
    return true;
}

void CalibrationManager::setActiveProfileInternal(const QString &name)
{
    if (m_activeProfile == name)
        return;
    m_activeProfile = name;
    emit activeProfileChanged();
}

void CalibrationManager::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}
