// FileConfig.cpp - 文件配置管理实现
// 提供文件读写、目录操作和 JSON 格式设置持久化功能。
// 管理应用脚本目录、连接配置目录和全局设置文件。

#include "FileConfig.h"
#include <QFile>
#include <QImageReader>
#include <QSaveFile>
#include <QTextStream>
#include <QDir>
#include <QJsonDocument>
#include <QJsonObject>
#include <QCoreApplication>
#include <QFileInfo>
#include <QDesktopServices>
#include <QColor>
#include <QFont>
#include <QImage>
#include <QPainter>
#include <QPen>
#include <QUrl>
#include <functional>

FileConfig::FileConfig(QObject *parent)
    : QObject(parent)
{
}

// 读取文本文件内容
// 以只读模式打开文件，返回全部文本内容；失败时返回空字符串
QString FileConfig::readFile(const QString &path) const
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
        return QString();
    return QTextStream(&file).readAll();
}

// 写入文本内容到文件
// 以只写模式打开文件并写入内容，返回操作是否成功
bool FileConfig::writeFile(const QString &path, const QString &content) const
{
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Text))
        return false;
    QTextStream out(&file);
    out << content;
    if (out.status() != QTextStream::Ok) {
        file.cancelWriting();
        return false;
    }
    return file.commit();
}

// 列出指定目录下的所有文件
// 返回按名称排序的文件名列表（不含 . 和 ..）
QStringList FileConfig::listFiles(const QString &dirPath) const
{
    QDir dir(dirPath);
    return dir.entryList(QDir::Files | QDir::NoDotAndDotDot, QDir::Name);
}

// 删除指定路径的文件
// 返回删除操作是否成功
bool FileConfig::deleteFile(const QString &path) const
{
    return QFile::remove(path);
}

// 获取应用基础目录路径
// 基于应用程序所在目录向上三级，即项目根目录
static QString baseDir()
{
    const QString overridePath = qEnvironmentVariable("MACHINEVISION_BASE_DIR");
    if (!overridePath.trimmed().isEmpty())
        return QDir(overridePath).absolutePath();
    return QDir::cleanPath(QCoreApplication::applicationDirPath() + "/../../..");
}

// 获取脚本目录路径
// 返回 <项目根>/Scripts 目录，目录不存在时自动创建
QString FileConfig::scriptDir() const
{
    QString dir = baseDir() + "/Scripts";
    QDir().mkpath(dir);
    return dir;
}

QString FileConfig::dataRoot() const
{
    return baseDir();
}

QString FileConfig::tempDir() const
{
    return QDir::tempPath();
}

QSize FileConfig::imageSize(const QString &path) const
{
    QString localPath = path.trimmed();
    if (localPath.startsWith(QStringLiteral("file://"), Qt::CaseInsensitive))
        localPath = QUrl(localPath).toLocalFile();
    if (localPath.isEmpty() || localPath.contains(QStringLiteral("://")))
        return {};
    QImageReader reader(localPath);
    return reader.canRead() ? reader.size() : QSize();
}

bool FileConfig::revealPath(const QString &path) const
{
    if (path.trimmed().isEmpty())
        return false;
    const QFileInfo info(path);
    const QString target = info.isDir() ? info.absoluteFilePath() : info.absolutePath();
    if (target.isEmpty())
        return false;
    QDir().mkpath(target);
    return QDesktopServices::openUrl(QUrl::fromLocalFile(target));
}

// 获取设置文件的完整路径
static QString settingJsonPath()
{
    return baseDir() + "/Scripts/Setting.json";
}

// 从 JSON 设置文件中读取指定键的值
// 解析 Setting.json 文件，返回对应键的字符串值
QString FileConfig::loadSetting(const QString &key) const
{
    QFile file(settingJsonPath());
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
        return QString();

    const QJsonDocument doc = QJsonDocument::fromJson(file.readAll());
    if (!doc.isObject())
        return QString();
    return doc.object().value(key).toString();
}

// 保存键值对到 JSON 设置文件
// 读取现有设置、合并新值后以格式化 JSON 写回文件
bool FileConfig::saveSetting(const QString &key, const QString &value)
{
    QDir().mkpath(baseDir() + "/Scripts");

    QVariantMap map;
    QFile file(settingJsonPath());
    if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        const QJsonDocument doc = QJsonDocument::fromJson(file.readAll());
        if (!doc.isNull() && doc.isObject())
            map = doc.object().toVariantMap();
        file.close();
    }

    map[key] = value;

    const QJsonDocument doc(QJsonObject::fromVariantMap(map));
    return writeFile(settingJsonPath(), QString::fromUtf8(doc.toJson(QJsonDocument::Indented)));
}

// 获取连接配置目录路径
// 返回 <项目根>/Connections 目录，目录不存在时自动创建
QString FileConfig::connDir() const
{
    QString dir = baseDir() + "/Connections";
    QDir().mkpath(dir);
    return dir;
}

// 获取状态机配置目录路径
// 返回 <项目根>/StateMachines 目录，目录不存在时自动创建
QString FileConfig::stateMachineDir() const
{
    QString dir = baseDir() + "/StateMachines";
    QDir().mkpath(dir);
    return dir;
}

QString FileConfig::ensureDefaultSampleImages() const
{
    const QString root = baseDir() + "/Images/Default";
    const QString calibrationDir = root + "/Calibration";
    const QString inspectionDir = root + "/Inspection";
    QDir().mkpath(calibrationDir);
    QDir().mkpath(inspectionDir);

    const auto writeImage = [](const QString &path, int width, int height,
                               const std::function<void(QPainter &)> &draw) {
        if (QFileInfo::exists(path))
            return true;
        QImage image(width, height, QImage::Format_ARGB32_Premultiplied);
        if (image.isNull())
            return false;
        image.fill(QColor(236, 239, 243));
        QPainter painter(&image);
        painter.setRenderHint(QPainter::Antialiasing, true);
        draw(painter);
        painter.end();
        QSaveFile file(path);
        if (!file.open(QIODevice::WriteOnly))
            return false;
        if (!image.save(&file, "PNG")) {
            file.cancelWriting();
            return false;
        }
        return file.commit();
    };

    const auto drawBackdrop = [](QPainter &painter, int width, int height,
                                 const QString &label) {
        painter.fillRect(QRect(0, 0, width, height), QColor(236, 239, 243));
        QPen grid(QColor(217, 222, 229));
        grid.setWidth(1);
        painter.setPen(grid);
        for (int x = 0; x <= width; x += 80)
            painter.drawLine(x, 0, x, height);
        for (int y = 0; y <= height; y += 80)
            painter.drawLine(0, y, width, y);
        painter.setPen(QColor(151, 159, 169));
        QFont font(QStringLiteral("Sans Serif"));
        font.setPixelSize(16);
        font.setWeight(QFont::DemiBold);
        painter.setFont(font);
        painter.drawText(QRect(28, 22, width - 56, 28),
                         Qt::AlignLeft | Qt::AlignVCenter, label);
    };

    bool ok = true;
    for (int row = 0; row < 3; ++row) {
        for (int column = 0; column < 3; ++column) {
            const int index = row * 3 + column + 1;
            const double machineX = column * 20.0;
            const double machineY = row * 20.0;
            const int pixelX = 360 + column * 120;
            const int pixelY = 440 - row * 120;
            const QString label = QStringLiteral("CAL %1  ·  X %2 mm  ·  Y %3 mm")
                    .arg(index, 2, 10, QLatin1Char('0'))
                    .arg(machineX, 0, 'f', 0)
                    .arg(machineY, 0, 'f', 0);
            ok = writeImage(calibrationDir
                            + QStringLiteral("/calibration-%1.png")
                              .arg(index, 2, 10, QLatin1Char('0')),
                            960, 640, [&](QPainter &painter) {
                drawBackdrop(painter, 960, 640, label);
                painter.setPen(QPen(QColor(155, 163, 173), 2));
                painter.setBrush(Qt::NoBrush);
                painter.drawEllipse(QPointF(pixelX, pixelY), 31.0, 31.0);
                painter.setPen(Qt::NoPen);
                painter.setBrush(QColor(20, 23, 27));
                painter.drawEllipse(QPointF(pixelX, pixelY), 17.0, 17.0);
                painter.setBrush(QColor(75, 81, 89));
                painter.drawEllipse(QPointF(pixelX, pixelY), 4.0, 4.0);
            }) && ok;
        }
    }

    ok = writeImage(inspectionDir + QStringLiteral("/capture.png"),
                    960, 640, [&](QPainter &painter) {
        drawBackdrop(painter, 960, 640,
                     QStringLiteral("DEFAULT SAMPLE  ·  CAPTURE  ·  CIRCLE + LINE"));
        painter.setPen(Qt::NoPen);
        painter.setBrush(QColor(22, 25, 29));
        painter.drawEllipse(QPointF(240, 240), 110.0, 110.0);
        painter.setBrush(QColor(81, 88, 97));
        painter.drawEllipse(QPointF(240, 240), 10.0, 10.0);
        QPen sample(QColor(22, 25, 29), 14, Qt::SolidLine, Qt::RoundCap);
        painter.setPen(sample);
        painter.setBrush(Qt::NoBrush);
        painter.drawLine(QPointF(430, 500), QPointF(860, 260));
        painter.setPen(QPen(QColor(156, 164, 174), 2));
        painter.setBrush(QColor(67, 72, 79));
        painter.drawEllipse(QPointF(430, 500), 5.0, 5.0);
        painter.drawEllipse(QPointF(860, 260), 5.0, 5.0);
    }) && ok;

    return ok ? root : QString();
}
